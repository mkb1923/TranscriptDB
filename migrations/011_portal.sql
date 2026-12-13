USE TranscriptDB;
GO
SET XACT_ABORT ON;
BEGIN TRAN;
DECLARE @lock int;
EXEC @lock=sys.sp_getapplock @Resource=N'TranscriptDB.migrate',@LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=15000;
IF @lock<0 THROW 51000,'Migration lock unavailable.',1;
IF NOT EXISTS(SELECT 1 FROM dbo.Schema_Migrations WHERE migration_id=10) THROW 51001,'Missing predecessor.',1;
GO
CREATE OR ALTER PROCEDURE obs.Portal @actor int,@mid int=NULL,@section int=NULL,@doc int=NULL AS
BEGIN
 SET NOCOUNT ON;
 IF @actor IS NULL OR ISNULL(TRY_CAST(SESSION_CONTEXT(N'actor_user_id') AS int),-1)<>@actor THROW 51200,'Session mismatch.',1;
 DECLARE @feed TABLE(kind varchar(30),data nvarchar(max));
 DECLARE @admin bit=dbo.fn_HasRole(@actor,'Administrator'),@reg bit=dbo.fn_HasRole(@actor,'Registrar'),
 @teacher bit=dbo.fn_HasRole(@actor,'Instructor'),@student bit=dbo.fn_HasRole(@actor,'Student'),@now datetime2=SYSUTCDATETIME(),
 @mine bit=0,@snapshot nvarchar(max),@sid int;
 SELECT @sid=student_id FROM dbo.Students WHERE user_id=@actor AND @student=1;
 IF @doc IS NOT NULL
 BEGIN
  SELECT @snapshot=d.snapshot FROM obs.Document d JOIN obs.Membership m ON m.id=d.member_id WHERE d.id=@doc AND (m.student=@sid OR @reg=1);
  IF @snapshot IS NULL THROW 51200,'Unavailable.',1;
  SELECT 'record' kind,CONCAT(N'[',@snapshot,N']') data UNION ALL SELECT 'issued',(SELECT issued,code FROM obs.Document WHERE id=@doc FOR JSON PATH);
  RETURN;
 END;
 IF @mid IS NULL AND @sid IS NOT NULL SELECT TOP(1) @mid=id FROM obs.Membership WHERE student=@sid ORDER BY started DESC,id DESC;
 IF @mid IS NOT NULL
 BEGIN
  IF EXISTS(SELECT 1 FROM obs.Membership WHERE id=@mid AND student=@sid) SET @mine=1;
  IF @mine=0 AND @reg=0 AND (@teacher=0 OR NOT EXISTS(SELECT 1 FROM obs.Advisees WHERE member_id=@mid AND teacher=@actor)) THROW 51200,'Not assigned.',1;
 END;
 IF @section IS NOT NULL AND @admin=0 AND dbo.fn_IsAssignedInstructor(@actor,@section)=0 THROW 51200,'Not assigned.',1;
 INSERT @feed VALUES('terms',(SELECT s.semester_id id,CONCAT(y.year_label,' ',s.term_name) label,s.start_date,s.end_date FROM dbo.Semesters s JOIN dbo.Academic_Years y ON y.academic_year_id=s.academic_year_id ORDER BY s.start_date DESC FOR JSON PATH));
 INSERT @feed VALUES('members',(SELECT m.id,m.student,CONCAT(s.student_number,' · ',s.first_name,' ',s.last_name,' / ',p.program_code,' ',ip.intake_year) label,
 m.state,m.started,m.ended,CONCAT(i.first_name,' ',i.last_name) advisor,
 (SELECT COUNT(*) FROM obs.Basket b WHERE b.member_id=m.id AND b.live=1) baskets
 FROM obs.Membership m JOIN dbo.Students s ON s.student_id=m.student JOIN dbo.Intake_Plans ip ON ip.plan_id=m.plan_id
 JOIN dbo.Programs p ON p.program_id=ip.program_id LEFT JOIN obs.Advisees a ON a.member_id=m.id LEFT JOIN dbo.Instructors i ON i.instructor_id=a.instructor
 WHERE @reg=1 OR m.student=@sid OR (@teacher=1 AND a.teacher=@actor) ORDER BY baskets DESC,m.id FOR JSON PATH));
 INSERT @feed VALUES('sections',(SELECT s.*,CONCAT(s.code,' / ',s.section,' · ',s.period) label,(SELECT COUNT(*) FROM obs.Seats h WHERE h.section_id=s.id) seats
 FROM obs.Sections s WHERE @admin=1 OR (@teacher=1 AND dbo.fn_IsAssignedInstructor(@actor,s.id)=1) ORDER BY s.begins DESC,s.code FOR JSON PATH));
 INSERT @feed VALUES('documents',(SELECT d.id,d.member_id,d.requested,d.issued,d.rejected,d.refusal,d.purpose,s.student_number FROM obs.Document d JOIN obs.Membership m ON m.id=d.member_id JOIN dbo.Students s ON s.student_id=m.student WHERE @reg=1 OR m.student=@sid ORDER BY d.id DESC FOR JSON PATH));
 IF @admin=1 OR @teacher=1
 BEGIN
 INSERT @feed VALUES('rooms',(SELECT id,CONCAT(building,' / ',room,' · ',capacity) label,kind FROM obs.Room ORDER BY building,room FOR JSON PATH));
 END;
 IF @reg=1 OR @admin=1
 BEGIN
 INSERT @feed VALUES('teachers',(SELECT instructor_id id,CONCAT(first_name,' ',last_name) label FROM dbo.Instructors WHERE dbo.fn_HasRole(user_id,'Instructor')=1 ORDER BY last_name FOR JSON PATH));
 END;
 IF @admin=1
 BEGIN
 INSERT @feed VALUES('windows',(SELECT term,section_id,phase,opens,closes FROM obs.Calendar ORDER BY term DESC,phase FOR JSON PATH));
 INSERT @feed VALUES('limits',(SELECT * FROM obs.Policy FOR JSON PATH));
 INSERT @feed VALUES('events',(SELECT TOP(40) e.event_name,e.happened,u.username FROM obs.Events e JOIN dbo.Users u ON u.user_id=e.actor ORDER BY e.id DESC FOR JSON PATH));
 END;
 IF @reg=1
 BEGIN
 INSERT @feed VALUES('students',(SELECT s.student_id id,CONCAT(s.student_number,' · ',s.first_name,' ',s.last_name) label FROM dbo.Students s WHERE s.academic_status<>'Graduated' AND NOT EXISTS(SELECT 1 FROM obs.Membership m WHERE m.student=s.student_id AND m.ended IS NULL) ORDER BY s.student_number FOR JSON PATH));
 INSERT @feed VALUES('plans',(SELECT v.plan_id id,CONCAT(p.program_code,' / ',v.intake_year) label FROM dbo.Intake_Plans v JOIN dbo.Programs p ON v.program_id=p.program_id WHERE v.published_at IS NOT NULL FOR JSON PATH));
 INSERT @feed VALUES('corrections',(SELECT c.id,c.reason,c.proposed,k.score,k.enrollment,x.title,c.requested,c.requested_by FROM obs.Correction c JOIN obs.Mark k ON k.id=c.mark_id JOIN obs.Component x ON x.id=k.component WHERE c.approved IS NULL FOR JSON PATH));
 INSERT @feed VALUES('candidates',(SELECT p.member_id,p.cgpa,p.ects,s.student_number FROM obs.Progress p JOIN obs.Membership m ON m.id=p.member_id JOIN dbo.Students s ON s.student_id=m.student WHERE p.eligible=1 FOR JSON PATH));
 END;
 IF @mid IS NOT NULL
 BEGIN
  SELECT @snapshot=snapshot FROM obs.Award WHERE member_id=@mid;
  IF @snapshot IS NULL EXEC obs.Snapshot @mid,@snapshot OUTPUT;
  INSERT @feed VALUES('record',CONCAT('[',@snapshot,']'));
 INSERT @feed VALUES('scope',(SELECT @mid id,@mine mine,l.cgpa,l.ceiling_ects,a.teacher advisor FROM obs.LoadLimits l LEFT JOIN obs.Advisees a ON a.member_id=l.member_id WHERE l.member_id=@mid FOR JSON PATH));
 INSERT @feed VALUES('history',(SELECT a.since,a.until,CONCAT(i.first_name,' ',i.last_name) teacher,u.username,a.reason FROM obs.Advisor a JOIN dbo.Instructors i ON i.instructor_id=a.teacher JOIN dbo.Users u ON u.user_id=a.actor WHERE a.member_id=@mid ORDER BY a.since DESC FOR JSON PATH));
 INSERT @feed VALUES('changes',(SELECT e.event_name,e.happened,u.username,JSON_VALUE(e.details,'$.state') state,JSON_VALUE(e.details,'$.reason') reason FROM obs.Events e JOIN dbo.Users u ON u.user_id=e.actor WHERE e.member_id=@mid ORDER BY e.id DESC FOR JSON PATH));
 INSERT @feed VALUES('enrollments',(SELECT a.enrollment id,CONCAT(s.code,' / ',s.section,' · ',s.period) label,e.enrollment_status state,s.id section_id,s.term,s.ects,s.change_start,s.change_end,s.withdraw_start,s.withdraw_end,a.joined,a.departed FROM obs.Attempt a JOIN dbo.Enrollments e ON e.enrollment_id=a.enrollment JOIN obs.Sections s ON s.id=e.offering_id WHERE a.member_id=@mid ORDER BY a.joined DESC FOR JSON PATH));
 INSERT @feed VALUES('presence',(SELECT p.* FROM obs.Presence p WHERE p.member_id=@mid FOR JSON PATH));
 INSERT @feed VALUES('weights',(SELECT w.*,v.code FROM obs.Weights w JOIN obs.Sections v ON v.id=w.section_id WHERE w.member_id=@mid FOR JSON PATH));
 INSERT @feed VALUES('schedule',(SELECT b.* FROM obs.Bookings b JOIN dbo.Enrollments e ON e.offering_id=b.section_id JOIN obs.Attempt a ON a.enrollment=e.enrollment_id WHERE a.member_id=@mid AND e.enrollment_status='Registered' ORDER BY b.exam_day,b.dow,b.starts FOR JSON PATH));
 INSERT @feed VALUES('baskets',(SELECT b.id,b.term,CASE WHEN b.state='Pending' AND b.expires<=@now THEN 'Expired' ELSE b.state END state,b.reason,b.expires,b.waive,b.justification,b.decided_by,
 ISNULL((SELECT SUM(s.ects) FROM obs.BasketItem i JOIN obs.Sections s ON i.section_id=s.id WHERE i.basket=b.id),0)
 +ISNULL((SELECT SUM(s.ects) FROM obs.Attempt a JOIN dbo.Enrollments e ON e.enrollment_id=a.enrollment JOIN obs.Sections s ON s.id=e.offering_id WHERE a.member_id=@mid AND s.term=b.term AND e.enrollment_status IN('Registered','Completed') AND NOT EXISTS(SELECT 1 FROM obs.BasketItem i WHERE i.basket=b.id AND i.replaces=a.enrollment)),0) load_ects
 FROM obs.Basket b WHERE b.member_id=@mid ORDER BY b.id DESC FOR JSON PATH));
 INSERT @feed VALUES('items',(SELECT i.basket,i.section_id,s.code,s.section,s.ects,i.replaces,i.enrollment FROM obs.BasketItem i JOIN obs.Basket b ON i.basket=b.id JOIN obs.Sections s ON s.id=i.section_id WHERE b.member_id=@mid FOR JSON PATH));
 INSERT @feed VALUES('warnings',(SELECT DISTINCT b.id basket,x.section_id,x.other_section,x.exam FROM obs.Basket b JOIN obs.BasketItem i ON i.basket=b.id JOIN obs.Overlaps x ON x.section_id=i.section_id JOIN obs.Membership m ON m.id=b.member_id WHERE b.member_id=@mid AND b.live=1 AND (EXISTS(SELECT 1 FROM obs.BasketItem j WHERE j.basket=b.id AND j.section_id=x.other_section) OR EXISTS(SELECT 1 FROM obs.Seats h WHERE h.student=m.student AND h.section_id=x.other_section)) FOR JSON PATH));
  IF @mine=1
  BEGIN
 INSERT @feed VALUES('options',(SELECT q.*,s.period, (SELECT STRING_AGG(CONCAT(b.dow,' ',CONVERT(varchar(5),b.starts,108),' ',b.location),' / ') FROM obs.Bookings b WHERE b.section_id=q.section_id) meetings,
 (SELECT STRING_AGG(c.course_code,', ') FROM dbo.Course_Prerequisites cp JOIN dbo.Courses c ON c.course_id=cp.prerequisite_course_id WHERE cp.course_id=q.course) prerequisites
 FROM obs.BasketOptions q JOIN obs.Sections s ON s.id=q.section_id WHERE q.member_id=@mid AND q.eligibility<>'Inactive' AND ((@now>=q.opens AND @now<q.closes) OR (@now>=q.change_start AND @now<q.change_end)) ORDER BY q.code FOR JSON PATH));
  END;
 END;
 IF @section IS NOT NULL
 BEGIN
 INSERT @feed VALUES('staff',(SELECT i.instructor_id id,CONCAT(i.first_name,' ',i.last_name) label FROM dbo.Offering_Instructors a JOIN dbo.Instructors i ON i.instructor_id=a.instructor_id WHERE a.offering_id=@section FOR JSON PATH));
 INSERT @feed VALUES('bookings',(SELECT b.*,CONCAT(b.kind,' · ',b.dow,' ',b.starts,' / ',b.location) label FROM obs.Bookings b WHERE b.section_id=@section FOR JSON PATH));
 INSERT @feed VALUES('components',(SELECT *,title label FROM obs.Component WHERE section_id=@section FOR JSON PATH));
 INSERT @feed VALUES('config',(SELECT * FROM obs.Section WHERE id=@section FOR JSON PATH));
  IF dbo.fn_IsAssignedInstructor(@actor,@section)=1
  BEGIN
 INSERT @feed VALUES('roster',(SELECT e.enrollment_id id,CONCAT(s.student_number,' · ',s.first_name,' ',s.last_name) label,e.enrollment_status state,o.score,o.letter,o.final_percent,o.threshold,o.attendance,o.needs_makeup
 FROM dbo.Enrollments e JOIN dbo.Students s ON s.student_id=e.student_id LEFT JOIN obs.Outcome o ON o.enrollment=e.enrollment_id WHERE e.offering_id=@section AND e.enrollment_status IN('Registered','Completed') FOR JSON PATH));
 INSERT @feed VALUES('marks',(SELECT m.id,m.enrollment,m.component,m.makeup,m.skipped,m.score,m.state,m.actor,m.entered,m.reason FROM obs.Mark m JOIN obs.Component c ON m.component=c.id WHERE c.section_id=@section ORDER BY m.id DESC FOR JSON PATH));
 INSERT @feed VALUES('sessions',(SELECT m.id,m.held_on,m.cancelled,CONCAT(m.held_on,' / ',b.kind,' ',b.starts) label FROM obs.Meeting m JOIN obs.Booking b ON b.id=m.booking WHERE b.section_id=@section ORDER BY held_on DESC FOR JSON PATH));
 INSERT @feed VALUES('attending',(SELECT t.meeting,t.enrollment,t.mark,t.kind FROM obs.Taught t JOIN dbo.Enrollments e ON e.enrollment_id=t.enrollment WHERE e.offering_id=@section FOR JSON PATH));
 INSERT @feed VALUES('classStats',(SELECT a.mean_score,a.students,d.band_name FROM (SELECT CAST(AVG(g.score) AS decimal(5,2)) mean_score,COUNT(*) students FROM obs.Grade g JOIN dbo.Enrollments e ON g.enrollment=e.enrollment_id WHERE g.current_version=1 AND e.offering_id=@section AND e.enrollment_status='Completed') a LEFT JOIN dbo.Difficulty_Bands d ON a.mean_score BETWEEN d.min_average AND d.max_average FOR JSON PATH));
  END;
 END;
 SELECT kind,COALESCE(data,N'[]') data FROM @feed;
END;
GO
GRANT EXECUTE ON obs.Portal TO app_service;
GO
IF NOT EXISTS(SELECT 1 FROM dbo.Schema_Migrations WHERE migration_id=11) INSERT dbo.Schema_Migrations(migration_id,migration_name) VALUES(11,'portal');
COMMIT;
GO
