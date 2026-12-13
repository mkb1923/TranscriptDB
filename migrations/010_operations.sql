USE TranscriptDB;
GO
SET XACT_ABORT ON;
BEGIN TRAN;
DECLARE @lock int;
EXEC @lock=sys.sp_getapplock @Resource=N'TranscriptDB.migrate',@LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=15000;
IF @lock<0 THROW 51000,'Migration lock unavailable.',1;
IF NOT EXISTS(SELECT 1 FROM dbo.Schema_Migrations WHERE migration_id=9) THROW 51001,'Missing predecessor.',1;
GO
CREATE OR ALTER PROCEDURE obs.Snapshot @mid int,@data nvarchar(max) OUTPUT AS
BEGIN
 SET NOCOUNT ON;
 SELECT @data=(SELECT N'Demo University' university,f.faculty_name faculty,d.department_name department,p.program_name program,
 s.student_number number,CONCAT(s.first_name,' ',s.last_name) student,v.intake_year intake,m.state,m.ended,m.end_term,
 g.cgpa,g.ects,g.required_missing,g.pool_missing,g.ongoing,g.pending,g.eligible,240 required_ects,
 (SELECT setting_value FROM dbo.System_Settings WHERE setting_key='repeat_policy') policy,
 JSON_QUERY((SELECT r.* FROM obs.RecordAt(m.id,'99991231') r ORDER BY begins,code FOR JSON PATH)) courses,
 JSON_QUERY((SELECT * FROM obs.PoolStatus(m.id) FOR JSON PATH)) pools,
 JSON_QUERY((SELECT i.course_name,i.ects,i.local_credits,i.pool_id,i.course_id,i.recommended_term,
  CASE WHEN e.course IS NOT NULL THEN 1 ELSE 0 END passed FROM dbo.Intake_Courses i LEFT JOIN obs.Earned e ON e.course=i.course_id AND e.member_id=m.id
  WHERE i.plan_id=m.plan_id ORDER BY recommended_term FOR JSON PATH)) requirements,
 JSON_QUERY((SELECT t.period,t.gpa,(SELECT MAX(cgpa) FROM obs.RecordAt(m.id,t.begins)) cgpa
  FROM (SELECT DISTINCT period,begins,gpa FROM obs.RecordAt(m.id,'99991231')) t ORDER BY t.begins FOR JSON PATH)) trend
 FROM obs.Membership m JOIN dbo.Students s ON s.student_id=m.student JOIN dbo.Intake_Plans v ON v.plan_id=m.plan_id
 JOIN dbo.Programs p ON p.program_id=v.program_id JOIN dbo.Departments d ON d.department_id=p.department_id
 LEFT JOIN dbo.Faculties f ON f.faculty_id=d.faculty_id JOIN obs.Progress g ON g.member_id=m.id WHERE m.id=@mid FOR JSON PATH,WITHOUT_ARRAY_WRAPPER);
END;
GO
CREATE OR ALTER PROCEDURE obs.ApplyChange @actor int,@op varchar(30),@j nvarchar(max) AS
BEGIN
 SET NOCOUNT ON; SET XACT_ABORT ON;
 IF @actor IS NULL OR @actor<>ISNULL(TRY_CAST(SESSION_CONTEXT(N'actor_user_id') AS int),-1) OR NOT EXISTS(
 SELECT 1 FROM dbo.Users WHERE user_id=@actor AND account_status='Active') THROW 51200,'Session mismatch.',1;
 DECLARE @mid int=TRY_CAST(JSON_VALUE(@j,'$.mid') AS int),@section int=TRY_CAST(JSON_VALUE(@j,'$.section') AS int),
 @term int=TRY_CAST(JSON_VALUE(@j,'$.term') AS int),@id int=TRY_CAST(JSON_VALUE(@j,'$.id') AS int),
 @reason nvarchar(300)=NULLIF(TRIM(JSON_VALUE(@j,'$.reason')),N''),@state varchar(15)=JSON_VALUE(@j,'$.state'),
 @lock int,@student int,@owner int,@data nvarchar(max),@start date,@plan int,@teacher int,@enrollment int,
 @admin bit=dbo.fn_HasRole(@actor,'Administrator'),@registrar bit=dbo.fn_HasRole(@actor,'Registrar');
 BEGIN TRY
  BEGIN TRAN;
  EXEC @lock=sys.sp_getapplock @Resource='obs.write',@LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=15000;
  IF @lock<0 THROW 51219,'Retry transaction.',1;
  DECLARE @now datetime2=SYSUTCDATETIME();
  UPDATE obs.Basket SET state='Expired',live=0,decided=@now WHERE state='Pending' AND expires<=@now;
  SELECT @student=m.student,@owner=s.user_id FROM obs.Membership m JOIN dbo.Students s ON m.student=s.student_id WHERE m.id=@mid;
  IF @op IN('room','limits','calendar') SET @mid=NULL;
  IF @op IN('add','remove','drop','withdraw','submit','retract','approve','reject','return','exception')
   EXEC obs.ChangeBasket @actor,@op,@j,@mid,@section,@term,@id,@reason;
  ELSE IF @op IN('meeting','component','deleteComponent','publish','exam','session','cancel','attendance','scores','release','correct','issue')
  BEGIN
   SET @mid=NULL;
   EXEC obs.Teach @actor,@op,@j,@section,@id,@reason;
  END
  ELSE IF @op='room' AND @admin=1
   INSERT obs.Room(building,room,kind,capacity) VALUES(JSON_VALUE(@j,'$.building'),JSON_VALUE(@j,'$.room'),JSON_VALUE(@j,'$.kind'),CONVERT(int,JSON_VALUE(@j,'$.capacity')));
  ELSE IF @op='limits' AND @admin=1
   UPDATE obs.Policy SET low_limit=CONVERT(int,JSON_VALUE(@j,'$.low')),mid_limit=CONVERT(int,JSON_VALUE(@j,'$.medium')),
    high_limit=CONVERT(int,JSON_VALUE(@j,'$.high')),top_limit=CONVERT(int,JSON_VALUE(@j,'$.top')),hours_held=CONVERT(int,JSON_VALUE(@j,'$.hours'));
  ELSE IF @op='calendar' AND @admin=1
  BEGIN
   DECLARE @phase varchar(15)=JSON_VALUE(@j,'$.phase'),@from datetime2=DATEADD(hour,-3,TRY_CONVERT(datetime2,JSON_VALUE(@j,'$.opens'),126)),
    @until datetime2=DATEADD(hour,-3,TRY_CONVERT(datetime2,JSON_VALUE(@j,'$.closes'),126));
   IF @section IS NOT NULL AND NOT EXISTS(SELECT 1 FROM obs.Sections WHERE id=@section AND term=@term) THROW 51208,'Term mismatch.',1;
   IF @from IS NULL OR @until IS NULL OR @from>=@until THROW 51208,'Invalid interval.',1;
   IF @section IS NOT NULL AND EXISTS(SELECT 1 FROM obs.Calendar WHERE term=@term AND section_id IS NULL AND phase=@phase AND (opens>@from OR closes<@until))
    THROW 51208,'Override must fit the semester window.',1;
   IF @section IS NULL AND EXISTS(SELECT 1 FROM obs.Calendar WHERE term=@term AND section_id IS NOT NULL AND phase=@phase AND (opens<@from OR closes>@until))
    THROW 51208,'An existing override falls outside these dates.',1;
   UPDATE obs.Calendar SET opens=@from,closes=@until WHERE term=@term AND ISNULL(section_id,0)=ISNULL(@section,0) AND phase=@phase;
   IF @@ROWCOUNT=0 INSERT obs.Calendar(term,section_id,phase,opens,closes) VALUES(@term,@section,@phase,@from,@until);
   IF EXISTS(SELECT 1 FROM obs.Sections WHERE term=@term AND withdraw_start<change_end AND withdraw_end>change_start)
    THROW 51208,'Change and withdrawal windows overlap.',1;
  END
  ELSE IF @op='admit' AND @registrar=1
  BEGIN
   SET @student=TRY_CAST(JSON_VALUE(@j,'$.student') AS int);
   SET @plan=TRY_CAST(JSON_VALUE(@j,'$.plan') AS int);
   SELECT @start=start_date FROM dbo.Semesters WHERE semester_id=@term;
   IF @reason IS NULL OR @start IS NULL OR NOT EXISTS(SELECT 1 FROM dbo.Students WHERE student_id=@student AND academic_status<>'Graduated')
    OR EXISTS(SELECT 1 FROM obs.Membership WHERE student=@student AND ended IS NULL) THROW 51201,'End existing membership first.',1;
   INSERT obs.Membership(student,plan_id,admission,started,state) VALUES(@student,@plan,@term,@start,'Active');
   SET @mid=SCOPE_IDENTITY();
   UPDATE dbo.Students SET program_id=(SELECT program_id FROM dbo.Intake_Plans WHERE plan_id=@plan),admission_semester_id=@term,academic_status='Active' WHERE student_id=@student;
  END
  ELSE IF @op IN('advisor','status','graduate') AND @registrar=1
  BEGIN
   IF @student IS NULL OR NOT EXISTS(SELECT 1 FROM obs.Membership WHERE id=@mid AND ended IS NULL) THROW 51201,'Closed membership.',1;
   IF @reason IS NULL THROW 51210,'Reason required.',1;
   IF @op='advisor'
   BEGIN
    SET @teacher=TRY_CAST(JSON_VALUE(@j,'$.teacher') AS int);
    IF NOT EXISTS(SELECT 1 FROM dbo.Instructors WHERE instructor_id=@teacher AND dbo.fn_HasRole(user_id,'Instructor')=1) THROW 51211,'Active teacher required.',1;
    UPDATE obs.Advisor SET until=@now WHERE member_id=@mid AND until IS NULL;
    INSERT obs.Advisor(member_id,teacher,since,actor,reason) VALUES(@mid,@teacher,@now,@actor,@reason);
    UPDATE obs.Basket SET advisor=SCOPE_IDENTITY() WHERE member_id=@mid AND state='Pending';
    INSERT dbo.Notifications(user_id,category,message_key,arg1)
    SELECT t.user_id,'Registration','N_PlanWait',CONVERT(nvarchar(20),b.id) FROM obs.Basket b CROSS JOIN dbo.Instructors t
    WHERE b.member_id=@mid AND b.state='Pending' AND t.instructor_id=@teacher;
   END
   ELSE
   BEGIN
    IF @op='graduate'
    BEGIN
     IF NOT EXISTS(SELECT 1 FROM obs.Progress WHERE member_id=@mid AND eligible=1) THROW 51220,'Requirements incomplete.',1;
     IF EXISTS(SELECT 1 FROM dbo.Grade_Correction_Requests c JOIN dbo.Enrollments e ON e.enrollment_id=c.enrollment_id
      WHERE e.student_id=@student AND c.request_status='Pending') THROW 51220,'Pending legacy correction.',1;
     SET @state='Graduated';
    END
    ELSE IF @state IS NULL OR @state NOT IN('Active','OnLeave','Suspended','Transferred','Dismissed','Withdrawn') THROW 51201,'Invalid state.',1;
    IF @state IN('Transferred','Dismissed','Withdrawn','Graduated')
    BEGIN
     SELECT @start=end_date FROM dbo.Semesters WHERE semester_id=@term;
     IF @start IS NULL OR EXISTS(SELECT 1 FROM obs.RecordAt(@mid,'99991231') WHERE begins>@start OR state='Registered') THROW 51201,'Check final term.',1;
     UPDATE obs.Advisor SET until=@now WHERE member_id=@mid AND until IS NULL;
     UPDATE obs.Membership SET ended=@start,end_term=@term,state=@state WHERE id=@mid;
    END
    ELSE UPDATE obs.Membership SET state=@state WHERE id=@mid;
    IF @state<>'Active' UPDATE obs.Basket SET state='Rejected',decided=@now,live=0,decided_by=@actor,reason=@reason WHERE member_id=@mid AND live=1;
    UPDATE dbo.Students SET academic_status=CASE WHEN @state IN('Suspended','OnLeave') THEN 'Suspended' WHEN @state IN('Active','Graduated') THEN @state ELSE 'Withdrawn' END,
     graduation_semester_id=CASE WHEN @state='Graduated' THEN @term END WHERE student_id=@student;
    IF @op='graduate'
    BEGIN
     EXEC obs.Snapshot @mid,@data OUTPUT;
     INSERT obs.Award(member_id,term,actor,snapshot) VALUES(@mid,@term,@actor,@data);
     INSERT dbo.Notifications(user_id,category,message_key) VALUES(@owner,'Graduation','N_Graduated');
    END;
   END;
  END
  ELSE IF @op IN('acceptCorrection','denyCorrection') AND @registrar=1
  BEGIN
   DECLARE @mark int;
   SELECT @mark=k.id,@enrollment=k.enrollment,@mid=a.member_id,@owner=s.user_id
   FROM obs.Correction c JOIN obs.Mark k ON c.mark_id=k.id JOIN obs.Attempt a ON a.enrollment=k.enrollment JOIN obs.Membership m ON m.id=a.member_id
   JOIN dbo.Students s ON s.student_id=m.student WHERE c.id=@id AND c.approved IS NULL AND k.state='P' AND m.state<>'Graduated';
   IF @reason IS NULL OR @mark IS NULL THROW 51210,'Invalid correction.',1;
   IF @op='acceptCorrection'
   BEGIN
    UPDATE obs.Mark SET state='H' WHERE id=@mark;
    INSERT obs.Mark(enrollment,component,makeup,score,skipped,state,actor,released,reason)
     SELECT k.enrollment,k.component,k.makeup,c.proposed,0,'P',@actor,@now,@reason FROM obs.Mark k JOIN obs.Correction c ON c.mark_id=k.id WHERE c.id=@id;
    UPDATE obs.Grade SET current_version=0 WHERE enrollment=@enrollment AND current_version=1;
    IF @@ROWCOUNT=1 INSERT obs.Grade(enrollment,current_version,score,letter,points,actor,reason)
     SELECT enrollment,1,score,letter,points,@actor,@reason FROM obs.Outcome WHERE enrollment=@enrollment;
   END;
   UPDATE obs.Correction SET decided_by=@actor,decided=@now,reply=@reason,approved=CASE WHEN @op='acceptCorrection' THEN 1 ELSE 0 END WHERE id=@id;
   INSERT dbo.Notifications(user_id,category,message_key,arg1) VALUES(@owner,'Correction','N_Resolved',LEFT(@reason,150));
  END
  ELSE IF @op='request' AND @actor=@owner AND dbo.fn_HasRole(@actor,'Student')=1 AND @reason IS NOT NULL
  BEGIN
   IF NOT EXISTS(SELECT 1 FROM obs.Document WHERE member_id=@mid AND issued IS NULL AND rejected IS NULL)
    INSERT obs.Document(member_id,purpose) VALUES(@mid,LEFT(@reason,150));
  END
  ELSE IF @op='refuseDocument' AND @registrar=1
  BEGIN
   IF @reason IS NULL THROW 51210,'Rejection reason required.',1;
   UPDATE obs.Document SET rejected=@now,actor=@actor,refusal=@reason WHERE member_id=@mid AND id=@id AND issued IS NULL AND rejected IS NULL;
   IF @@ROWCOUNT=0 THROW 51206,'Document already decided.',1;
   INSERT dbo.Notifications(user_id,category,message_key,arg1) VALUES(@owner,'Transcript','N_Refused',LEFT(@reason,150));
  END
  ELSE IF @op='document' AND @registrar=1
  BEGIN
   IF NOT EXISTS(SELECT 1 FROM obs.Document WHERE id=@id AND member_id=@mid AND issued IS NULL AND rejected IS NULL) THROW 51206,'Already issued.',1;
   SELECT @data=snapshot FROM obs.Award WHERE member_id=@mid;
   IF @data IS NULL EXEC obs.Snapshot @mid,@data OUTPUT;
   UPDATE obs.Document SET snapshot=@data,actor=@actor,issued=@now,code=CONVERT(char(32),CRYPT_GEN_RANDOM(16),2) WHERE id=@id;
   INSERT dbo.Notifications(user_id,category,message_key) VALUES(@owner,'Transcript','N_Ready');
  END
  ELSE THROW 51200,'Unauthorized operation.',1;
  INSERT obs.Events(member_id,actor,event_name,details) VALUES(@mid,@actor,@op,@j);
  IF @op IN('issue','acceptCorrection','denyCorrection','drop','withdraw','status')
  BEGIN
   INSERT dbo.Notifications(user_id,category,message_key,arg1,arg2)
   SELECT u.user_id,'Graduation','N_Eligible',s.student_number,CONVERT(nvarchar(15),m.id)
   FROM obs.Progress p JOIN obs.Membership m ON p.member_id=m.id JOIN dbo.Students s ON s.student_id=m.student
   JOIN dbo.Users u ON u.user_id=s.user_id OR dbo.fn_HasRole(u.user_id,'Registrar')=1
   WHERE p.eligible=1 AND NOT EXISTS(SELECT 1 FROM dbo.Notifications n WHERE n.user_id=u.user_id AND n.message_key='N_Eligible' AND n.arg2=CONVERT(nvarchar(15),m.id));
  END;
  COMMIT;
 END TRY
 BEGIN CATCH
  IF XACT_STATE()<>0 ROLLBACK;
  THROW;
 END CATCH;
END;
GO
GRANT EXECUTE ON obs.ApplyChange TO app_service;
GO
CREATE OR ALTER PROCEDURE obs.Verify @code varchar(32) AS
BEGIN
 SET NOCOUNT ON;
 SELECT issued,RIGHT(code,6) suffix FROM obs.Document WHERE code=@code AND issued IS NOT NULL;
END;
GO
GRANT EXECUTE ON obs.Verify TO app_service;
GO
IF NOT EXISTS(SELECT 1 FROM dbo.Schema_Migrations WHERE migration_id=10) INSERT dbo.Schema_Migrations(migration_id,migration_name) VALUES(10,'operations');
COMMIT;
GO
