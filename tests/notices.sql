USE TranscriptDB;
GO
-- Only the disposable upgraded fixture. Require a real published exam and an enrolled student.
SET XACT_ABORT ON;
DECLARE @actor int, @aid int, @off int, @date date, @start time(0), @finish time(0), @n int, @audience int;
SELECT TOP (1) @actor=i.user_id, @aid=a.assessment_id, @off=a.offering_id,
    @date=x.exam_date, @start=x.start_time, @finish=x.end_time
FROM dbo.Exam_Schedule x
JOIN dbo.Assessments a ON a.assessment_id=x.assessment_id
JOIN dbo.Offering_Instructors oi ON oi.offering_id=a.offering_id
JOIN dbo.Instructors i ON i.instructor_id=oi.instructor_id
WHERE EXISTS (SELECT 1 FROM dbo.Enrollments e WHERE e.offering_id=a.offering_id AND e.enrollment_status='Registered')
  AND dbo.fn_IsAssignedInstructor(i.user_id,a.offering_id)=1
ORDER BY x.exam_date DESC,a.assessment_id,i.user_id;
IF @aid IS NULL THROW 51100, 'No exam fixture.', 1;
SELECT @audience=COUNT(*) FROM dbo.Enrollments WHERE offering_id=@off AND enrollment_status='Registered';
SELECT @n=COUNT(*) FROM dbo.Notifications WHERE message_key='N_ExamScheduled';
EXEC sys.sp_set_session_context @key=N'actor_user_id', @value=@actor;
BEGIN TRAN;
EXEC dbo.usp_ScheduleExam @actor,@aid,@date,@start,@finish,N'Rollback-301';
IF (SELECT COUNT(*) FROM dbo.Notifications WHERE message_key='N_ExamScheduled')<>@n+@audience
    THROW 51101, 'Wrong exam audience.', 1;
ROLLBACK;
IF (SELECT COUNT(*) FROM dbo.Notifications WHERE message_key='N_ExamScheduled')<>@n
    THROW 51102, 'Rolled-back exam sent a notice.', 1;
EXEC dbo.usp_ScheduleExam @actor,@aid,@date,@start,@finish,N'Exam-301';
EXEC dbo.usp_ScheduleExam @actor,@aid,@date,@start,@finish,N'Exam-301';
IF (SELECT COUNT(*) FROM dbo.Notifications WHERE message_key='N_ExamScheduled')<>@n+@audience
    THROW 51103, 'Exam retry sent duplicate notices.', 1;

DECLARE @foreign int=(SELECT MIN(offering_id) FROM dbo.Course_Offerings WHERE dbo.fn_IsAssignedInstructor(@actor,offering_id)=0);
DECLARE @key uniqueidentifier=NEWID();
IF @foreign IS NULL THROW 51104, 'Missing unassigned section.', 1;
BEGIN TRY
    EXEC dbo.usp_PublishAnnouncement @actor,@key,@foreign,N'Forbidden';
    THROW 51105, 'Instructor could send to a foreign section.', 1;
END TRY
BEGIN CATCH
    IF XACT_STATE()<>0 ROLLBACK;
    IF ERROR_NUMBER()<>51003 THROW;
END CATCH;
IF EXISTS(SELECT 1 FROM dbo.Announcements WHERE request_key=@key) THROW 51106, 'Rejected notice persisted.', 1;
GO
