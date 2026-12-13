USE TranscriptDB;
GO
SET XACT_ABORT ON;
IF (SELECT COUNT(*) FROM dbo.Faculties) NOT BETWEEN 3 AND 4 OR (SELECT COUNT(*) FROM dbo.Departments) NOT BETWEEN 6 AND 8
 OR (SELECT COUNT(*) FROM dbo.Programs) NOT BETWEEN 6 AND 8 OR (SELECT COUNT(*) FROM dbo.Courses) NOT BETWEEN 200 AND 300
 OR (SELECT COUNT(*) FROM dbo.Instructors) NOT BETWEEN 40 AND 60 OR (SELECT COUNT(*) FROM dbo.Students) NOT BETWEEN 500 AND 1000
 OR (SELECT COUNT(*) FROM dbo.Academic_Years)<>5 OR (SELECT COUNT(*) FROM obs.Room) NOT BETWEEN 30 AND 50
 OR (SELECT COUNT(DISTINCT building) FROM obs.Room) NOT BETWEEN 3 AND 5 THROW 51500,'Demo population.',1;
IF NOT EXISTS(SELECT 1 FROM obs.Progress p JOIN obs.Membership m ON p.member_id=m.id JOIN dbo.Students s ON s.student_id=m.student
 WHERE s.student_number='NV100002' AND p.ects=240 AND p.eligible=1 AND p.cgpa=4) THROW 51501,'Candidate and elective allocation.',1;
IF NOT EXISTS(SELECT 1 FROM obs.Award WHERE JSON_VALUE(snapshot,'$.state')='Graduated') THROW 51502,'Graduate evidence.',1;
IF NOT EXISTS(SELECT 1 FROM obs.Overlaps WHERE exam=0 AND same_teacher=0 AND same_room=0) THROW 51503,'Missing warning scenario.',1;
IF EXISTS(SELECT 1 FROM obs.Overlaps WHERE same_teacher=1 OR same_room=1) THROW 51504,'Unresolved physical conflict.',1;
DECLARE @section int=(SELECT id FROM obs.Sections WHERE code='N1101' AND section='A');
DECLARE @actor int=(SELECT user_id FROM dbo.Users WHERE username='mentor.1');
DECLARE @eid int=(SELECT e.enrollment_id FROM dbo.Enrollments e JOIN dbo.Students s ON e.student_id=s.student_id
 WHERE e.offering_id=@section AND s.student_number='NV100008');
IF @eid IS NULL THROW 51505,'Missing test student.',1;
EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@actor;
BEGIN TRAN;
DECLARE @json nvarchar(max)=CONCAT('{"section":',@section,',"title":"Midterm","kind":"Midterm","weight":40,"maximum":100}');
EXEC obs.ApplyChange @actor,'component',@json;
SET @json=CONCAT('{"section":',@section,',"title":"Final","kind":"Final","weight":60,"maximum":100}');
EXEC obs.ApplyChange @actor,'component',@json;
SET @json=CONCAT('{"section":',@section,'}');
EXEC obs.ApplyChange @actor,'publish',@json;
DECLARE @final int=(SELECT id FROM obs.Component WHERE section_id=@section AND kind='Final');
INSERT obs.Mark(enrollment,component,makeup,score,state,actor)
 SELECT @eid,id,0,CASE WHEN kind='Final' THEN 25 ELSE 70 END,'D',@actor FROM obs.Component WHERE section_id=@section;
IF EXISTS(SELECT 1 FROM obs.Weights WHERE enrollment=@eid AND original IS NOT NULL) THROW 51506,'Draft disclosure.',1;
UPDATE obs.Mark SET state='P' WHERE enrollment=@eid;
IF NOT EXISTS(SELECT 1 FROM obs.Outcome WHERE enrollment=@eid AND score=43 AND needs_makeup=1) THROW 51507,'Original weighting.',1;
INSERT obs.Mark(enrollment,component,makeup,score,state,actor) VALUES(@eid,@final,1,80,'P',@actor);
IF NOT EXISTS(SELECT 1 FROM obs.Outcome WHERE enrollment=@eid AND score=76 AND letter='CB')
 OR NOT EXISTS(SELECT 1 FROM obs.Weights WHERE enrollment=@eid AND component=@final AND original=25 AND original_weight=0 AND makeup_weight=60)
 THROW 51508,'Make-up failed.',1;
UPDATE obs.Mark SET score=0 WHERE enrollment=@eid AND makeup=1;
IF NOT EXISTS(SELECT 1 FROM obs.Outcome WHERE enrollment=@eid AND score=28 AND letter='FF') THROW 51509,'Recorded zero.',1;
UPDATE obs.Mark SET score=NULL,skipped=1 WHERE enrollment=@eid AND makeup=1;
IF NOT EXISTS(SELECT 1 FROM obs.Outcome WHERE enrollment=@eid AND score=43 AND resolved=1) THROW 51510,'Skipped make-up.',1;
UPDATE obs.Mark SET score=100 WHERE enrollment=@eid AND component<>@final;
UPDATE obs.Mark SET score=34.99 WHERE enrollment=@eid AND component=@final AND makeup=0;
IF NOT EXISTS(SELECT 1 FROM obs.Outcome WHERE enrollment=@eid AND letter='FF') THROW 51511,'Threshold below.',1;
UPDATE obs.Mark SET score=35 WHERE enrollment=@eid AND component=@final AND makeup=0;
IF NOT EXISTS(SELECT 1 FROM obs.Outcome WHERE enrollment=@eid AND letter='DD') THROW 51512,'Threshold equality.',1;
UPDATE obs.Section SET threshold=40 WHERE id=@section;
IF NOT EXISTS(SELECT 1 FROM obs.Outcome WHERE enrollment=@eid AND letter='FF') THROW 51530,'Custom threshold.',1;
UPDATE obs.Section SET threshold=NULL WHERE id=@section;
IF NOT EXISTS(SELECT 1 FROM obs.Outcome WHERE enrollment=@eid AND letter='DD') THROW 51531,'Disabled threshold.',1;
UPDATE obs.Section SET threshold=35 WHERE id=@section;
UPDATE obs.Attendance SET mark='Absent' WHERE enrollment=@eid;
IF NOT EXISTS(SELECT 1 FROM obs.Outcome WHERE enrollment=@eid AND letter='DZ' AND needs_makeup=0) THROW 51513,'DZ failed.',1;
ROLLBACK;
GO
-- Rejection tests use their own transactions because a rejected command aborts its transaction.
DECLARE @section int=(SELECT id FROM obs.Sections WHERE code='N1101' AND section='A');
DECLARE @actor int=(SELECT user_id FROM dbo.Users WHERE username='mentor.1');
EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@actor;
BEGIN TRY
 BEGIN TRAN;
 DECLARE @body nvarchar(max)=CONCAT('{"section":',@section,',"title":"Only","kind":"Quiz","weight":40,"maximum":100}');
 EXEC obs.ApplyChange @actor,'component',@body;
 EXEC obs.ApplyChange @actor,'publish',@body;
 THROW 51514,'Partial plan accepted.',1;
END TRY
BEGIN CATCH
 IF XACT_STATE()<>0 ROLLBACK;
 IF ERROR_NUMBER()<>51207 THROW;
END CATCH;
BEGIN TRY
 BEGIN TRAN;
 INSERT obs.Advisor(member_id,teacher,since,actor,reason) SELECT TOP(1) member_id,teacher,since,@actor,'overlap'
 FROM obs.Advisor WHERE until IS NOT NULL;
 THROW 51515,'Advisor overlap accepted.',1;
END TRY
BEGIN CATCH
 IF XACT_STATE()<>0 ROLLBACK;
 IF ERROR_NUMBER()<>51202 THROW;
END CATCH;
GO
