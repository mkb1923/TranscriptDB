USE TranscriptDB;
GO
SET XACT_ABORT ON;
BEGIN TRAN;
DECLARE @lock int;
EXEC @lock=sys.sp_getapplock @Resource=N'TranscriptDB.migrate',@LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=15000;
IF @lock<0 THROW 51000,'Migration lock unavailable.',1;
IF NOT EXISTS(SELECT 1 FROM dbo.Schema_Migrations WHERE migration_id=5) THROW 51001,'Missing predecessor.',1;
GO
CREATE OR ALTER VIEW obs.SectionFacts AS
SELECT o.offering_id id,o.course_id course,o.semester_id term,o.grading_scheme_id scheme,c.course_code code,c.course_name title,
 o.section_code section,o.capacity,o.offering_status state,s.start_date begins,s.end_date finishes,s.is_active,c.is_active course_active,
 p.local_credits credits,p.ects, CONCAT(y.year_label,' ',s.term_name) period
FROM obs.Section z JOIN dbo.Course_Offerings o ON z.id=o.offering_id JOIN dbo.Offering_Credits p ON p.offering_id=z.id
JOIN dbo.Courses c ON c.course_id=o.course_id JOIN dbo.Semesters s ON s.semester_id=o.semester_id JOIN dbo.Academic_Years y ON y.academic_year_id=s.academic_year_id;
GO
CREATE OR ALTER VIEW obs.Sections AS
SELECT o.offering_id id,o.course_id course,o.semester_id term,o.grading_scheme_id scheme,c.course_code code,c.course_name title,
 o.section_code section,o.capacity,o.offering_status state,s.start_date begins,s.end_date finishes,s.is_active,c.is_active course_active,
 p.local_credits credits,p.ects, CONCAT(y.year_label,' ',s.term_name) period,
 COALESCE(ro.opens,rt.opens,o.registration_opens_at) opens, COALESCE(ro.closes,rt.closes,o.registration_closes_at) closes,
 COALESCE(co.opens,ct.opens) change_start,COALESCE(co.closes,ct.closes) change_end,
 COALESCE(wo.opens,wt.opens) withdraw_start,COALESCE(wo.closes,wt.closes) withdraw_end,
 COALESCE(io.opens,it.opens) issue_start,COALESCE(io.closes,it.closes) issue_end,
 COALESCE(fo.opens,ft.opens) final_start,COALESCE(fo.closes,ft.closes) final_end,
 COALESCE(mo.opens,mt.opens) makeup_start,COALESCE(mo.closes,mt.closes) makeup_end
FROM obs.Section z JOIN dbo.Course_Offerings o ON z.id=o.offering_id JOIN dbo.Offering_Credits p ON p.offering_id=z.id
JOIN dbo.Courses c ON c.course_id=o.course_id JOIN dbo.Semesters s ON s.semester_id=o.semester_id JOIN dbo.Academic_Years y ON y.academic_year_id=s.academic_year_id
LEFT JOIN obs.Calendar rt ON rt.term=s.semester_id AND rt.section_id IS NULL AND rt.phase='Register'
LEFT JOIN obs.Calendar ro ON ro.term=s.semester_id AND ro.section_id=z.id AND ro.phase='Register'
LEFT JOIN obs.Calendar ct ON ct.term=s.semester_id AND ct.section_id IS NULL AND ct.phase='Change'
LEFT JOIN obs.Calendar co ON co.term=s.semester_id AND co.section_id=z.id AND co.phase='Change'
LEFT JOIN obs.Calendar wt ON wt.term=s.semester_id AND wt.section_id IS NULL AND wt.phase='Withdraw'
LEFT JOIN obs.Calendar wo ON wo.term=s.semester_id AND wo.section_id=z.id AND wo.phase='Withdraw'
LEFT JOIN obs.Calendar it ON it.term=s.semester_id AND it.section_id IS NULL AND it.phase='Issue'
LEFT JOIN obs.Calendar io ON io.term=s.semester_id AND io.section_id=z.id AND io.phase='Issue'
LEFT JOIN obs.Calendar ft ON ft.term=s.semester_id AND ft.section_id IS NULL AND ft.phase='Final'
LEFT JOIN obs.Calendar fo ON fo.term=s.semester_id AND fo.section_id=z.id AND fo.phase='Final'
LEFT JOIN obs.Calendar mt ON mt.term=s.semester_id AND mt.section_id IS NULL AND mt.phase='Makeup'
LEFT JOIN obs.Calendar mo ON mo.term=s.semester_id AND mo.section_id=z.id AND mo.phase='Makeup';
GO
CREATE OR ALTER VIEW obs.Bookings AS
SELECT b.*,s.term,s.code,s.section, r.kind location_type,CONCAT(r.building,' / ',r.room) location,
 CONCAT(i.first_name,' ',i.last_name) instructor,COALESCE(b.exam_day,s.begins) first_day,COALESCE(b.exam_day,s.finishes) last_day
FROM obs.Booking b JOIN obs.SectionFacts s ON s.id=b.section_id JOIN obs.Room r ON r.id=b.room_id
JOIN dbo.Instructors i ON i.instructor_id=b.teacher;
GO
CREATE OR ALTER VIEW obs.Overlaps AS
SELECT a.id booking,b.id other_booking,a.section_id section_id,b.section_id other_section,
 CASE WHEN a.exam_day IS NULL AND b.exam_day IS NULL THEN 0 ELSE 1 END exam,
 CASE WHEN a.room_id=b.room_id AND a.location_type<>'Online' THEN 1 ELSE 0 END same_room,
 CASE WHEN a.teacher=b.teacher OR (a.exam_day IS NOT NULL AND b.exam_day IS NOT NULL AND EXISTS(
 SELECT 1 FROM dbo.Offering_Instructors x JOIN dbo.Offering_Instructors y ON y.instructor_id=x.instructor_id
 WHERE x.offering_id=a.section_id AND y.offering_id=b.section_id)) THEN 1 ELSE 0 END same_teacher
FROM obs.Bookings a JOIN obs.Bookings b ON a.id<>b.id AND a.dow=b.dow AND a.starts<b.ends AND b.starts<a.ends
CROSS APPLY(SELECT CASE WHEN a.first_day>b.first_day THEN a.first_day ELSE b.first_day END d) t
WHERE DATEADD(day,(a.dow-1-DATEDIFF(day,'19000101',t.d)%7+7)%7,t.d)<=a.last_day
AND DATEADD(day,(a.dow-1-DATEDIFF(day,'19000101',t.d)%7+7)%7,t.d)<=b.last_day;
GO
CREATE OR ALTER VIEW obs.Taught AS
SELECT a.member_id,a.enrollment,m.id meeting,b.kind,DATEDIFF(minute,b.starts,b.ends) minutes,ar.mark,
 CASE WHEN ar.mark IN('Present','Late') OR (ar.mark='Excused' AND z.excused=1) THEN DATEDIFF(minute,b.starts,b.ends) ELSE 0 END attended,
 CASE b.kind WHEN 'Theory' THEN z.theory WHEN 'Lab' THEN z.lab ELSE z.practical END minimum
FROM obs.Attempt a JOIN dbo.Enrollments e ON e.enrollment_id=a.enrollment
JOIN obs.Section z ON z.id=e.offering_id JOIN obs.Booking b ON b.section_id=z.id AND b.exam_day IS NULL
JOIN obs.Meeting m ON m.booking=b.id AND m.cancelled=0
LEFT JOIN obs.Attendance ar ON ar.meeting=m.id AND ar.enrollment=a.enrollment
WHERE DATEADD(second,DATEDIFF(second,CAST('00:00' AS time),b.starts),CAST(m.held_on AS datetime2))>=DATEADD(hour,3,a.joined)
 AND (a.departed IS NULL OR DATEADD(second,DATEDIFF(second,CAST('00:00' AS time),b.starts),CAST(m.held_on AS datetime2))<DATEADD(hour,3,a.departed))
 AND DATEADD(second,DATEDIFF(second,CAST('00:00' AS time),b.ends),CAST(m.held_on AS datetime2))<=DATEADD(hour,3,SYSUTCDATETIME());
GO
CREATE OR ALTER VIEW obs.Presence AS
SELECT a.member_id,a.enrollment,k.kind, SUM(ISNULL(t.minutes,0)) minutes,SUM(ISNULL(t.attended,0)) attended,
 SUM(CASE WHEN t.mark IS NOT NULL THEN t.minutes ELSE 0 END) recorded,
 SUM(CASE WHEN t.mark='Absent' THEN t.minutes ELSE 0 END) absent,
 SUM(CASE WHEN t.mark='Late' THEN t.minutes ELSE 0 END) late,
 SUM(CASE WHEN t.mark='Excused' THEN t.minutes ELSE 0 END) excused,
 MAX(t.minimum) minimum,
 CASE WHEN COUNT(t.meeting)=0 OR COUNT(t.mark)<COUNT(t.meeting) THEN 'Incomplete'
 WHEN SUM(t.attended)*100<SUM(t.minutes)*MAX(t.minimum) THEN 'DZ'
 WHEN (SUM(t.minutes)-SUM(t.attended))*100>=SUM(t.minutes)*(100-MAX(t.minimum))*0.8 THEN 'Warning' ELSE 'OK' END state
FROM obs.Attempt a JOIN dbo.Enrollments e ON e.enrollment_id=a.enrollment
JOIN (SELECT DISTINCT section_id,kind FROM obs.Booking WHERE exam_day IS NULL) k ON e.offering_id=k.section_id
LEFT JOIN obs.Taught t ON t.enrollment=a.enrollment AND t.kind=k.kind
GROUP BY a.member_id,a.enrollment,k.kind;
GO
CREATE OR ALTER VIEW obs.Weights AS
SELECT a.member_id,a.enrollment,c.section_id,c.id component,c.title,c.kind,c.maximum,c.weight,m.score original,
 r.score makeup,r.skipped,CASE WHEN r.score IS NOT NULL THEN 0 ELSE c.weight END original_weight,
 CASE WHEN r.score IS NOT NULL THEN c.weight ELSE 0 END makeup_weight,
 COALESCE(r.score,m.score) effective,CASE WHEN r.id IS NOT NULL THEN 1 ELSE 0 END resolved
FROM obs.Attempt a JOIN dbo.Enrollments e ON a.enrollment=e.enrollment_id JOIN obs.Component c ON c.section_id=e.offering_id
LEFT JOIN obs.Mark m ON m.enrollment=a.enrollment AND m.component=c.id AND m.state='P' AND m.makeup=0
LEFT JOIN obs.Mark r ON r.enrollment=a.enrollment AND r.component=c.id AND r.state='P' AND r.makeup=1;
GO
CREATE OR ALTER VIEW obs.Outcome AS
WITH x AS (
 SELECT w.enrollment,w.section_id,
 CASE WHEN COUNT(*)=COUNT(w.original) THEN CONVERT(decimal(5,2),ROUND(SUM(w.effective*w.weight/w.maximum),2)) END score,
 MAX(CASE WHEN w.kind='Final' THEN w.effective*100/w.maximum END) final_percent,
 MAX(CASE WHEN w.kind='Final' THEN 1 ELSE 0 END) has_final,MAX(w.resolved) resolved
 FROM obs.Weights w GROUP BY w.enrollment,w.section_id
), y AS (
 SELECT x.*,s.scheme,z.threshold,
 CASE WHEN NOT EXISTS(SELECT 1 FROM obs.Presence p WHERE p.enrollment=x.enrollment)
 OR EXISTS(SELECT 1 FROM obs.Presence p WHERE p.enrollment=x.enrollment AND p.state='Incomplete') THEN 'Incomplete'
 WHEN EXISTS(SELECT 1 FROM obs.Presence p WHERE p.enrollment=x.enrollment AND p.state='DZ') THEN 'DZ' ELSE 'OK' END attendance
 FROM x JOIN obs.Section z ON z.id=x.section_id JOIN obs.SectionFacts s ON s.id=z.id
)
SELECT y.*,CASE WHEN attendance='DZ' THEN 'DZ' WHEN final_percent<threshold THEN 'FF' ELSE b.letter END letter,
 CASE WHEN attendance='DZ' OR final_percent<threshold THEN 0 ELSE b.points END points,
 CASE WHEN has_final=1 AND resolved=0 AND attendance='OK' AND (b.letter IN('FD','FF') OR final_percent<threshold) THEN 1 ELSE 0 END needs_makeup
FROM y OUTER APPLY(SELECT TOP(1) letter,points FROM obs.Band WHERE scheme=y.scheme AND minimum<=y.score ORDER BY minimum DESC)b;
GO
CREATE OR ALTER FUNCTION obs.RecordAt(@mid int,@cutoff date)
RETURNS TABLE AS RETURN (
 WITH r AS (
 SELECT a.member_id,a.enrollment,s.term,s.begins,s.period,s.course,s.code,s.title,s.section,s.credits,s.ects,
 e.enrollment_status state,g.score,COALESCE(g.letter,CASE e.enrollment_status WHEN 'Withdrawn' THEN 'W' ELSE 'IP' END) letter,g.points,
 ROW_NUMBER() OVER(PARTITION BY s.course ORDER BY s.begins,a.enrollment) attempt,
 ROW_NUMBER() OVER(PARTITION BY s.course ORDER BY CASE WHEN g.points IS NULL THEN 1 ELSE 0 END,s.begins DESC,a.enrollment DESC) recent,
 ROW_NUMBER() OVER(PARTITION BY s.course ORDER BY g.points DESC,s.begins DESC,a.enrollment DESC) best,
 (SELECT setting_value FROM dbo.System_Settings WHERE setting_key='repeat_policy') policy
 FROM obs.Attempt a JOIN dbo.Enrollments e ON e.enrollment_id=a.enrollment JOIN obs.SectionFacts s ON s.id=e.offering_id
 LEFT JOIN obs.Grade g ON g.enrollment=a.enrollment AND g.current_version=1
 WHERE a.member_id=@mid AND e.enrollment_status<>'Dropped' AND s.begins<=@cutoff
 ), f AS (
 SELECT *,CASE WHEN points IS NOT NULL AND (policy='ALL' OR (policy='BEST' AND best=1) OR (policy='LATEST' AND recent=1)) THEN 1 ELSE 0 END included FROM r
 ), t AS (
 SELECT *,CAST(SUM(points*credits*included) OVER()/NULLIF(SUM(credits*included) OVER(),0) AS decimal(5,2)) cgpa,
 CAST(SUM(points*credits) OVER(PARTITION BY term)/NULLIF(SUM(CASE WHEN points IS NOT NULL THEN credits END) OVER(PARTITION BY term),0) AS decimal(5,2)) gpa FROM f
 )
 SELECT *,CASE WHEN points>=2 OR (points>=1 AND cgpa>=2) THEN 1 ELSE 0 END passed FROM t
);
GO
CREATE OR ALTER VIEW obs.Record AS
SELECT r.* FROM obs.Membership m CROSS APPLY obs.RecordAt(m.id,'99991231') r;
GO
CREATE OR ALTER VIEW obs.Earned AS
SELECT r.member_id,r.course,MAX(r.ects) ects FROM obs.Record r JOIN obs.Membership m ON m.id=r.member_id
WHERE r.passed=1 AND r.included=1 AND EXISTS(SELECT 1 FROM dbo.Intake_Courses c WHERE c.plan_id=m.plan_id AND c.course_id=r.course)
GROUP BY r.member_id,r.course;
GO
CREATE OR ALTER VIEW obs.Seats AS
SELECT e.student_id student,e.offering_id section_id,0 reserved,CAST(NULL AS int) basket FROM dbo.Enrollments e
WHERE e.enrollment_status<>'Dropped'
UNION ALL SELECT m.student,i.section_id,1,b.id FROM obs.Basket b JOIN obs.BasketItem i ON i.basket=b.id
JOIN obs.Membership m ON m.id=b.member_id WHERE b.state='Pending' AND b.expires>SYSUTCDATETIME();
GO
CREATE OR ALTER VIEW obs.LoadLimits AS
SELECT m.id member_id,r.cgpa,CASE WHEN r.cgpa IS NULL OR r.cgpa<1.80 THEN p.low_limit WHEN r.cgpa<2.50 THEN p.mid_limit WHEN r.cgpa<3 THEN p.high_limit ELSE p.top_limit END ceiling_ects
FROM obs.Membership m CROSS JOIN obs.Policy p OUTER APPLY(SELECT MAX(cgpa) cgpa FROM obs.RecordAt(m.id,'99991231')) r;
GO
IF NOT EXISTS(SELECT 1 FROM dbo.Schema_Migrations WHERE migration_id=6) INSERT dbo.Schema_Migrations(migration_id,migration_name) VALUES(6,'records');
COMMIT;
GO
