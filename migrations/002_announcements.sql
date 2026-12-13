USE TranscriptDB;
GO
SET XACT_ABORT ON;
BEGIN TRANSACTION;
DECLARE @lock int;
EXEC @lock = sys.sp_getapplock @Resource=N'TranscriptDB.migrate', @LockMode='Exclusive', @LockOwner='Transaction', @LockTimeout=15000;
IF @lock < 0 THROW 51000, 'Migration lock unavailable.', 1;
IF NOT EXISTS (SELECT 1 FROM dbo.Schema_Migrations WHERE migration_id=1) THROW 51001, 'Missing legacy review.', 1;
IF OBJECT_ID(N'dbo.Announcements',N'U') IS NULL
BEGIN
    CREATE TABLE dbo.Announcements(
        actor_user_id int NOT NULL REFERENCES dbo.Users(user_id),
        request_key uniqueidentifier NOT NULL,
        offering_id int NULL REFERENCES dbo.Course_Offerings(offering_id),
        body nvarchar(150) NOT NULL CHECK (LEN(body)>0),
        published_at datetime2 NOT NULL DEFAULT SYSUTCDATETIME(),
        PRIMARY KEY (actor_user_id,request_key)
    );
    DENY SELECT, INSERT, UPDATE, DELETE ON dbo.Announcements TO app_service;
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_AnnouncementAudience @actor_user_id int AS
BEGIN
    SET NOCOUNT ON;
    IF ISNULL(TRY_CAST(SESSION_CONTEXT(N'actor_user_id') AS int),-1) <> @actor_user_id OR @actor_user_id IS NULL
        THROW 51003, 'Actor mismatch.', 1;
    SELECT o.offering_id AS id, CONCAT(c.course_code,N' / ',o.section_code,N' · ',c.course_name,N' (',y.year_label,N' ',s.term_name,N')') AS [text]
    FROM dbo.Course_Offerings o
    JOIN dbo.Courses c ON c.course_id=o.course_id
    JOIN dbo.Semesters s ON s.semester_id=o.semester_id
    JOIN dbo.Academic_Years y ON y.academic_year_id=s.academic_year_id
    WHERE dbo.fn_IsAssignedInstructor(@actor_user_id,o.offering_id)=1
      AND EXISTS(SELECT 1 FROM dbo.Enrollments e WHERE e.offering_id=o.offering_id AND e.enrollment_status='Registered')
    ORDER BY s.start_date DESC,c.course_code,o.section_code;
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_PublishAnnouncement
    @actor_user_id int, @request_key uniqueidentifier, @offering_id int, @body nvarchar(max)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET @body=LTRIM(RTRIM(@body));
    IF @actor_user_id IS NULL OR ISNULL(TRY_CAST(SESSION_CONTEXT(N'actor_user_id') AS int),-1) <> @actor_user_id
        THROW 51003, 'Actor mismatch.', 1;
    IF @request_key IS NULL OR NULLIF(@body,N'') IS NULL OR DATALENGTH(@body)>300
        OR LEN(REPLACE(REPLACE(REPLACE(@body,CHAR(9),''),CHAR(13),''),CHAR(10),''))=0
        THROW 51004, 'Enter a message of up to 150 characters.', 1;
    BEGIN TRANSACTION;
    IF (@offering_id IS NULL AND dbo.fn_HasRole(@actor_user_id,N'Administrator')=0)
        OR (@offering_id IS NOT NULL AND dbo.fn_IsAssignedInstructor(@actor_user_id,@offering_id)=0)
        THROW 51003, 'Audience not permitted.', 1;
    IF EXISTS (SELECT 1 FROM dbo.Announcements WITH(UPDLOCK,HOLDLOCK) WHERE actor_user_id=@actor_user_id AND request_key=@request_key)
    BEGIN
        IF NOT EXISTS (SELECT 1 FROM dbo.Announcements WHERE actor_user_id=@actor_user_id AND request_key=@request_key
            AND (offering_id=@offering_id OR (offering_id IS NULL AND @offering_id IS NULL))
            AND CONVERT(varbinary(max),body)=CONVERT(varbinary(max),@body))
            THROW 51005, 'Conflicting submission.', 1;
        COMMIT;
        RETURN;
    END;
    INSERT dbo.Announcements(actor_user_id,request_key,offering_id,body) VALUES(@actor_user_id,@request_key,@offering_id,@body);
    IF @offering_id IS NULL
        INSERT dbo.Notifications(user_id,category,message_key,arg1)
        SELECT user_id,'System','N_UniversityNotice',@body FROM dbo.Users WHERE account_status='Active';
    ELSE
    BEGIN
        INSERT dbo.Notifications(user_id,category,message_key,arg1,arg2)
        SELECT s.user_id,'System','N_SectionNotice',@body,CONCAT(c.course_code,N' / ',o.section_code)
        FROM dbo.Enrollments e JOIN dbo.Students s ON s.student_id=e.student_id
        JOIN dbo.Course_Offerings o ON o.offering_id=e.offering_id
        JOIN dbo.Courses c ON c.course_id=o.course_id
        WHERE e.offering_id=@offering_id AND e.enrollment_status='Registered' AND dbo.fn_HasRole(s.user_id,N'Student')=1;
        IF @@ROWCOUNT=0 THROW 51006, 'No active recipients.', 1;
    END;
    COMMIT;
END;
GO
-- Preserve v2 exam scheduling rules. A retry of the current schedule must not notify twice.
CREATE OR ALTER PROCEDURE dbo.usp_ScheduleExam @actor_user_id INT, @assessment_id INT, @exam_date DATE, @start_time TIME(0),
    @end_time TIME(0), @room NVARCHAR(30) AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @off INT = (SELECT offering_id FROM dbo.Assessments WHERE assessment_id = @assessment_id);
    IF @off IS NULL THROW 50480, 'Assessment not found.', 1;
    IF dbo.fn_IsAssignedInstructor(@actor_user_id, @off) = 0 THROW 50110, 'Assigned Instructor required.', 1;
    IF @end_time <= @start_time THROW 50472, 'End time must be after start time.', 1;
    IF LEN(LTRIM(RTRIM(ISNULL(@room, N'')))) = 0 THROW 50473, 'Room is required.', 1;
    IF NOT EXISTS (SELECT 1 FROM dbo.Course_Offerings o JOIN dbo.Semesters s ON s.semester_id = o.semester_id
                   WHERE o.offering_id = @off AND @exam_date BETWEEN s.start_date AND DATEADD(DAY, 21, s.end_date))
        THROW 50481, 'Exam date must fall within the semester (or its exam period).', 1;
    BEGIN TRY
        BEGIN TRAN;
        IF EXISTS (SELECT 1 FROM dbo.Exam_Schedule WITH(UPDLOCK,HOLDLOCK)
                   WHERE assessment_id=@assessment_id AND exam_date=@exam_date AND start_time=@start_time
                   AND end_time=@end_time AND room=LTRIM(RTRIM(@room)))
        BEGIN
            COMMIT;
            RETURN;
        END;
        DECLARE @clash NVARCHAR(100) = (SELECT TOP 1 c.course_code FROM dbo.Exam_Schedule x WITH (UPDLOCK, HOLDLOCK)
            JOIN dbo.Assessments a ON a.assessment_id = x.assessment_id JOIN dbo.Course_Offerings o ON o.offering_id = a.offering_id
            JOIN dbo.Courses c ON c.course_id = o.course_id
            WHERE x.assessment_id <> @assessment_id AND x.room = @room AND x.exam_date = @exam_date
              AND x.start_time < @end_time AND @start_time < x.end_time);
        IF @clash IS NOT NULL BEGIN DECLARE @m1 NVARCHAR(300) = CONCAT(N'Room is already booked by the ', @clash, N' exam.'); THROW 50482, @m1, 1; END
        -- FIX (v2.1): no registered student of this offering may have another exam at the same time
        SET @clash = (SELECT STRING_AGG(z.course_code, ', ') FROM (SELECT DISTINCT c.course_code
            FROM dbo.Enrollments mine
            JOIN dbo.Enrollments other ON other.student_id = mine.student_id AND other.enrollment_status IN ('Registered','Completed')
            JOIN dbo.Assessments a ON a.offering_id = other.offering_id AND a.assessment_id <> @assessment_id
            JOIN dbo.Exam_Schedule x ON x.assessment_id = a.assessment_id AND x.exam_date = @exam_date AND x.start_time < @end_time AND @start_time < x.end_time
            JOIN dbo.Course_Offerings o ON o.offering_id = other.offering_id JOIN dbo.Courses c ON c.course_id = o.course_id
            WHERE mine.offering_id = @off AND mine.enrollment_status = 'Registered') z);
        IF @clash IS NOT NULL BEGIN DECLARE @m2 NVARCHAR(500) = CONCAT(N'Registered students already have an exam at that time: ', @clash); THROW 50483, @m2, 1; END
        -- FIX (v2.1): no instructor of this offering may have another exam (other offering or assessment) at the same time
        SET @clash = (SELECT STRING_AGG(z.course_code, ', ') FROM (SELECT DISTINCT c.course_code
            FROM dbo.Offering_Instructors mine
            JOIN dbo.Offering_Instructors other ON other.instructor_id = mine.instructor_id
            JOIN dbo.Assessments a ON a.offering_id = other.offering_id AND a.assessment_id <> @assessment_id
            JOIN dbo.Exam_Schedule x ON x.assessment_id = a.assessment_id AND x.exam_date = @exam_date AND x.start_time < @end_time AND @start_time < x.end_time
            JOIN dbo.Course_Offerings o ON o.offering_id = other.offering_id JOIN dbo.Courses c ON c.course_id = o.course_id
            WHERE mine.offering_id = @off) z);
        IF @clash IS NOT NULL BEGIN DECLARE @m3 NVARCHAR(500) = CONCAT(N'An instructor of this course already has an exam at that time: ', @clash); THROW 50484, @m3, 1; END
        IF EXISTS (SELECT 1 FROM dbo.Exam_Schedule WHERE assessment_id = @assessment_id)
            UPDATE dbo.Exam_Schedule SET exam_date = @exam_date, start_time = @start_time, end_time = @end_time, room = LTRIM(RTRIM(@room)) WHERE assessment_id = @assessment_id;
        ELSE
            INSERT dbo.Exam_Schedule(assessment_id, exam_date, start_time, end_time, room) VALUES (@assessment_id, @exam_date, @start_time, @end_time, LTRIM(RTRIM(@room)));
        INSERT dbo.Notifications(user_id, category, message_key, arg1, arg2)
        SELECT s.user_id, 'Exam', 'N_ExamScheduled', c.course_code, CONCAT(a.assessment_name, N' · ', CONVERT(CHAR(10), @exam_date, 104), N' ', CONVERT(CHAR(5), @start_time, 108), N' · ', @room)
        FROM dbo.Enrollments e JOIN dbo.Students s ON s.student_id = e.student_id JOIN dbo.Assessments a ON a.assessment_id = @assessment_id
        JOIN dbo.Course_Offerings o ON o.offering_id = e.offering_id JOIN dbo.Courses c ON c.course_id = o.course_id
        WHERE e.offering_id = @off AND e.enrollment_status = 'Registered';
        COMMIT;
    END TRY
    BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; THROW; END CATCH
END;
GO
IF NOT EXISTS(SELECT 1 FROM dbo.Schema_Migrations WHERE migration_id=2)
    INSERT dbo.Schema_Migrations(migration_id,migration_name) VALUES(2,'announcements');
COMMIT;
GO
