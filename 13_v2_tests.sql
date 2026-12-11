/* =====================================================================
   13_v2_tests.sql  -  TranscriptDB v2: role, authorization and business-rule tests
   Runs on a FRESH v2 build (00..07, 08b, 10, 11, 12 + create_app_user). It changes data,
   so run it on a test copy (tools\run_tests.ps1 / run_tests.sh build TranscriptDB_Test).
   Each check is recorded in #r; the script ends with RAISERROR when any check fails.
   ===================================================================== */
USE TranscriptDB;
GO
SET NOCOUNT ON;
IF OBJECT_ID('tempdb..#r') IS NOT NULL DROP TABLE #r;
CREATE TABLE #r (id VARCHAR(10), descr NVARCHAR(200), ok BIT, detail NVARCHAR(400));
GO
-- runs @sql and expects THROW/raise number @errno
CREATE OR ALTER PROCEDURE #expect_error @id VARCHAR(10), @descr NVARCHAR(200), @sql NVARCHAR(MAX), @errno INT AS
BEGIN
    BEGIN TRY
        EXEC sp_executesql @sql;
        INSERT #r VALUES (@id, @descr, 0, N'no error raised');
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        INSERT #r VALUES (@id, @descr, CASE WHEN ERROR_NUMBER() = @errno THEN 1 ELSE 0 END,
                          CONCAT(N'error ', ERROR_NUMBER(), N': ', ERROR_MESSAGE()));
    END CATCH
END;
GO
CREATE OR ALTER PROCEDURE #expect_ok @id VARCHAR(10), @descr NVARCHAR(200), @sql NVARCHAR(MAX) AS
BEGIN
    BEGIN TRY
        EXEC sp_executesql @sql;
        INSERT #r VALUES (@id, @descr, 1, NULL);
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        INSERT #r VALUES (@id, @descr, 0, CONCAT(N'error ', ERROR_NUMBER(), N': ', ERROR_MESSAGE()));
    END CATCH
END;
GO
/* ---------------------------------------------------------------- actors */
DECLARE @admin INT = (SELECT user_id FROM dbo.Users WHERE username = 'admin');
DECLARE @reg INT = (SELECT user_id FROM dbo.Users WHERE username = 'registrar');
DECLARE @reg2 INT = (SELECT user_id FROM dbo.Users WHERE username = 'registrar2');
DECLARE @akara INT = (SELECT user_id FROM dbo.Users WHERE username = 'akara');
DECLARE @esahin INT = (SELECT user_id FROM dbo.Users WHERE username = 'esahin');
DECLARE @ayse INT = (SELECT user_id FROM dbo.Users WHERE username = 'ayse.yildiz');
DECLARE @ayseSid INT = (SELECT student_id FROM dbo.Students WHERE user_id = @ayse);
DECLARE @emre INT = (SELECT user_id FROM dbo.Users WHERE username = 'emre.dogan');
DECLARE @emreSid INT = (SELECT student_id FROM dbo.Students WHERE user_id = @emre);
DECLARE @onurSid INT = (SELECT TOP 1 student_id FROM dbo.Students WHERE first_name = N'Onur');
DECLARE @elifSid INT = (SELECT TOP 1 student_id FROM dbo.Students WHERE academic_status = 'Graduated');
DECLARE @sem INT = (SELECT TOP 1 semester_id FROM dbo.Semesters ORDER BY start_date DESC);
DECLARE @s NVARCHAR(MAX);

INSERT #r SELECT 'V00', N'actors exist', CASE WHEN @admin IS NOT NULL AND @reg IS NOT NULL AND @reg2 IS NOT NULL AND @akara IS NOT NULL AND @ayse IS NOT NULL AND @emre IS NOT NULL AND @onurSid IS NOT NULL THEN 1 ELSE 0 END, NULL;

/* ---------------------------------------------------------------- role separation: personal student tools */
SET @s = CONCAT(N'EXEC dbo.usp_TargetGpa ', @admin, N', ', @ayseSid, N', 3.00, 30;');
EXEC #expect_error 'V01', N'Administrator cannot use the student''s target-GPA tool', @s, 50230;
SET @s = CONCAT(N'EXEC dbo.usp_TargetGpa ', @reg, N', ', @ayseSid, N', 3.00, 30;');
EXEC #expect_error 'V02', N'Registrar cannot use the student''s target-GPA tool', @s, 50230;
SET @s = CONCAT(N'EXEC dbo.usp_TargetGpa ', @emre, N', ', @ayseSid, N', 3.00, 30;');
EXEC #expect_error 'V03', N'A student cannot run the tool on another student', @s, 50230;
SET @s = CONCAT(N'EXEC dbo.usp_TargetGpa ', @ayse, N', ', @ayseSid, N', 4.50, 30;');
EXEC #expect_error 'V04', N'Target outside 0-4 is rejected', @s, 50231;

DECLARE @tg TABLE (repeat_policy VARCHAR(10), counted_credits DECIMAL(10,2), quality_points DECIMAL(10,2), scenario VARCHAR(25),
                   incoming_credits DECIMAL(10,2), required_incoming_gpa DECIMAL(8,4), feasibility VARCHAR(60));
INSERT @tg EXEC dbo.usp_TargetGpa @ayse, @ayseSid, 3.00, 30;
DECLARE @C DECIMAL(10,2), @P DECIMAL(10,2);
SELECT @C = counted_credits, @P = quality_points FROM dbo.fn_CumulativeAt(@ayseSid, @sem, dbo.fn_RepeatPolicy());
INSERT #r SELECT 'V05', N'Target GPA formula = (T*(C+N)-P)/N', (SELECT CASE WHEN ABS(required_incoming_gpa - (3.00 * (@C + 30) - @P) / 30) < 0.001 THEN 1 ELSE 0 END FROM @tg), NULL;

/* ---------------------------------------------------------------- student records visibility */
SET @s = CONCAT(N'EXEC dbo.usp_GetGraduationProgress ', @admin, N', ', @ayseSid, N';');
EXEC #expect_error 'V06', N'Administrator does not browse individual student records', @s, 50442;
SET @s = CONCAT(N'EXEC dbo.usp_GetGraduationProgress ', @emre, N', ', @ayseSid, N';');
EXEC #expect_error 'V07', N'A student cannot read another student''s graduation audit', @s, 50442;
SET @s = CONCAT(N'EXEC dbo.usp_GetGraduationProgress ', @reg, N', ', @ayseSid, N';');
EXEC #expect_ok 'V08', N'Registrar reads a student''s graduation audit', @s;
SET @s = CONCAT(N'EXEC dbo.usp_GetUniversityStats ', @reg, N';');
EXEC #expect_error 'V09', N'University statistics are for Administrators only', @s, 50001;
SET @s = CONCAT(N'EXEC dbo.usp_GetRegistrarOverview ', @akara, N';');
EXEC #expect_error 'V10', N'Instructor cannot open the Registrar overview', @s, 50080;

/* ---------------------------------------------------------------- registration requests */
DECLARE @o1 INT = (SELECT TOP 1 o.offering_id FROM dbo.Course_Offerings o JOIN dbo.Courses c ON c.course_id = o.course_id
                   WHERE o.offering_status = 'Open' AND c.course_code = 'COME410');
DECLARE @cand TABLE (offering_id INT PRIMARY KEY);
INSERT @cand SELECT o.offering_id FROM dbo.Course_Offerings o
WHERE o.offering_status = 'Open' AND o.offering_id <> @o1
  AND NOT EXISTS (SELECT 1 FROM dbo.Course_Prerequisites cp WHERE cp.course_id = o.course_id
                  AND NOT EXISTS (SELECT 1 FROM dbo.fn_PassedCourses(@ayseSid) pc WHERE pc.course_id = cp.prerequisite_course_id))
  AND NOT EXISTS (SELECT 1 FROM dbo.fn_PassedCourses(@ayseSid) pc WHERE pc.course_id = o.course_id)
  AND NOT EXISTS (SELECT 1 FROM dbo.Enrollments e JOIN dbo.Course_Offerings x ON x.offering_id = e.offering_id
                  WHERE e.student_id = @ayseSid AND x.course_id = o.course_id AND e.enrollment_status IN ('Registered','Completed'))
  AND NOT EXISTS (SELECT 1 FROM dbo.Offering_Instructors a JOIN dbo.Offering_Instructors b ON b.instructor_id = a.instructor_id
                  WHERE a.offering_id = o.offering_id AND b.offering_id = @o1)
  AND NOT EXISTS (SELECT 1 FROM dbo.Registration_Requests r WHERE r.offering_id = o.offering_id AND r.student_id = @ayseSid AND r.request_status = 'Pending');
DECLARE @o2 INT, @o3 INT;   -- @o2: gets a clashing slot later; @o3: no clash with the student's registered courses
SELECT @o3 = MAX(c.offering_id) FROM @cand c
WHERE NOT EXISTS (SELECT 1 FROM dbo.Offering_Schedule a JOIN dbo.Offering_Schedule b ON b.day_of_week = a.day_of_week AND a.start_time < b.end_time AND b.start_time < a.end_time
                  JOIN dbo.Enrollments e ON e.offering_id = b.offering_id AND e.student_id = @ayseSid AND e.enrollment_status = 'Registered'
                  WHERE a.offering_id = c.offering_id);
SET @o2 = (SELECT MIN(offering_id) FROM @cand WHERE offering_id <> @o3);
INSERT #r SELECT 'V11', N'open offerings for registration tests exist', CASE WHEN @o1 IS NOT NULL AND @o2 IS NOT NULL AND @o3 <> @o2 THEN 1 ELSE 0 END, NULL;

SET @s = CONCAT(N'EXEC dbo.usp_RegisterStudent ', @ayse, N', ', @ayseSid, N', ', @o1, N';');
EXEC #expect_error 'V12', N'Direct self-registration is blocked while approval is required', @s, 50053;

DECLARE @rid INT;
BEGIN TRY EXEC dbo.usp_RequestRegistration @ayse, @o1, @rid OUTPUT; END TRY BEGIN CATCH SET @rid = NULL; END CATCH
INSERT #r SELECT 'V13', N'Student submits a registration request', CASE WHEN @rid IS NOT NULL THEN 1 ELSE 0 END, NULL;
SET @s = CONCAT(N'DECLARE @x INT; EXEC dbo.usp_RequestRegistration ', @ayse, N', ', @o1, N', @x OUTPUT;');
EXEC #expect_error 'V14', N'A second pending request for the same course is rejected', @s, 50421;
SET @s = CONCAT(N'EXEC dbo.usp_DecideRegistrationRequest ', @akara, N', ', @rid, N', ''Approved'';');
EXEC #expect_error 'V15', N'Instructor cannot decide registration requests', @s, 50426;
SET @s = CONCAT(N'EXEC dbo.usp_DecideRegistrationRequest ', @ayse, N', ', @rid, N', ''Approved'';');
EXEC #expect_error 'V16', N'Student cannot approve their own request', @s, 50426;
SET @s = CONCAT(N'EXEC dbo.usp_DecideRegistrationRequest ', @reg, N', ', @rid, N', ''Rejected'';');
EXEC #expect_error 'V17', N'Rejection without a note for the student is refused', @s, 50428;
SET @s = CONCAT(N'EXEC dbo.usp_DecideRegistrationRequest ', @reg, N', ', @rid, N', ''Approved'';');
EXEC #expect_ok 'V18', N'Registrar approves the request', @s;
INSERT #r SELECT 'V19', N'Approval created a Registered enrollment', CASE WHEN EXISTS (SELECT 1 FROM dbo.Enrollments WHERE student_id = @ayseSid AND offering_id = @o1 AND enrollment_status = 'Registered') THEN 1 ELSE 0 END, NULL;
INSERT #r SELECT 'V20', N'Approval notified the student', CASE WHEN EXISTS (SELECT 1 FROM dbo.Notifications WHERE user_id = @ayse AND message_key = 'N_RegApproved') THEN 1 ELSE 0 END, NULL;
SET @s = CONCAT(N'EXEC dbo.usp_DecideRegistrationRequest ', @reg, N', ', @rid, N', ''Rejected'', N''late'';');
EXEC #expect_error 'V21', N'A decided request cannot be decided again', @s, 50430;
SET @s = CONCAT(N'DELETE dbo.Registration_Requests WHERE request_id = ', @rid, N';');
EXEC #expect_error 'V22', N'Registration requests cannot be deleted', @s, 50330;

-- timetable clash: give @o2 a slot overlapping @o1, then request it
DECLARE @d TINYINT, @st TIME(0), @en TIME(0);
SELECT TOP 1 @d = day_of_week, @st = start_time, @en = end_time FROM dbo.Offering_Schedule WHERE offering_id = @o1;
DECLARE @clashOk BIT = 0, @clashErr NVARCHAR(400), @cnd INT = 0;
WHILE @clashOk = 0 AND @cnd IS NOT NULL
BEGIN   -- first candidate whose instructor is free at that time gets an overlapping slot in a new room
    SET @cnd = (SELECT MIN(offering_id) FROM @cand WHERE offering_id > @cnd AND offering_id <> @o3);
    IF @cnd IS NULL BREAK;
    BEGIN TRY EXEC dbo.usp_AddScheduleSlot @admin, @cnd, @d, @st, @en, N'TEST-ROOM-1'; SET @clashOk = 1; SET @o2 = @cnd; END TRY
    BEGIN CATCH SET @clashErr = ERROR_MESSAGE(); END CATCH
END
INSERT #r SELECT 'V23', N'Admin adds an overlapping slot in another room', @clashOk, @clashErr;
SET @s = CONCAT(N'DECLARE @x INT; EXEC dbo.usp_RequestRegistration ', @ayse, N', ', @o2, N', @x OUTPUT;');
EXEC #expect_error 'V24', N'Request that clashes with the student''s timetable is refused', @s, 50423;
SET @s = CONCAT(N'EXEC dbo.usp_AddScheduleSlot ', @admin, N', ', @o2, N', ', @d, N', ''', CONVERT(CHAR(5), @st, 108), N''', ''', CONVERT(CHAR(5), @en, 108), N''', N''',
                (SELECT TOP 1 room FROM dbo.Offering_Schedule WHERE offering_id = @o1), N''';');
EXEC #expect_error 'V25', N'Double-booking a room is refused', @s, 50474;
SET @s = CONCAT(N'EXEC dbo.usp_AddScheduleSlot ', @reg, N', ', @o2, N', 5, ''17:00'', ''18:00'', N''X-1'';');
EXEC #expect_error 'V26', N'Only Administrators edit the timetable', @s, 50001;

-- credit limit
DECLARE @lim NVARCHAR(255) = (SELECT setting_value FROM dbo.System_Settings WHERE setting_key = 'max_semester_credits');
EXEC dbo.usp_SetSystemSetting @admin, 'max_semester_credits', N'6';
SET @s = CONCAT(N'DECLARE @x INT; EXEC dbo.usp_RequestRegistration ', @ayse, N', ', @o3, N', @x OUTPUT;');
EXEC #expect_error 'V27', N'Semester ECTS limit is enforced', @s, 50424;
EXEC dbo.usp_SetSystemSetting @admin, 'max_semester_credits', @lim;

/* ---------------------------------------------------------------- settings */
SET @s = CONCAT(N'EXEC dbo.usp_SetSystemSetting ', @admin, N', ''graduation_min_gpa'', N''5'';');
EXEC #expect_error 'V28', N'Invalid minimum GPA is refused', @s, 50105;
SET @s = CONCAT(N'EXEC dbo.usp_SetSystemSetting ', @reg, N', ''repeat_policy'', N''BEST'';');
EXEC #expect_error 'V29', N'Only Administrators change settings', @s, 50100;

/* ---------------------------------------------------------------- graduation */
SET @s = CONCAT(N'EXEC dbo.usp_GraduateStudent ', @reg, N', ', @onurSid, N', ', @sem, N';');
EXEC #expect_error 'V30', N'Graduation blocked when CGPA is below the minimum', @s, 50411;
SET @s = CONCAT(N'EXEC dbo.usp_GraduateStudent ', @reg, N', ', @ayseSid, N', ', @sem, N';');
EXEC #expect_error 'V31', N'Graduation blocked when credits are missing', @s, 50410;
SET @s = CONCAT(N'EXEC dbo.usp_GraduateStudent ', @admin, N', ', @emreSid, N', ', @sem, N';');
EXEC #expect_error 'V32', N'Administrator cannot graduate students', @s, 50090;
SET @s = CONCAT(N'EXEC dbo.usp_SetStudentStatus ', @reg, N', ', @elifSid, N', ''Active'';');
EXEC #expect_error 'V33', N'A graduated student cannot be reverted', @s, 50082;

/* ---------------------------------------------------------------- official transcripts */
DECLARE @tr INT;
BEGIN TRY EXEC dbo.usp_RequestOfficialTranscript @emre, N'Burs başvurusu', @tr OUTPUT; END TRY BEGIN CATCH SET @tr = NULL; END CATCH
INSERT #r SELECT 'V34', N'Student requests an official transcript', CASE WHEN @tr IS NOT NULL THEN 1 ELSE 0 END, NULL;
SET @s = CONCAT(N'DECLARE @x INT; EXEC dbo.usp_RequestOfficialTranscript ', @emre, N', N''ikinci'', @x OUTPUT;');
EXEC #expect_error 'V35', N'Only one pending transcript request per student', @s, 50452;
SET @s = CONCAT(N'DECLARE @x INT; EXEC dbo.usp_RequestOfficialTranscript ', @reg, N', N''x'', @x OUTPUT;');
EXEC #expect_error 'V36', N'Staff cannot request a student transcript', @s, 50450;
SET @s = CONCAT(N'EXEC dbo.usp_DecideTranscriptRequest ', @akara, N', ', @tr, N', ''Issued'';');
EXEC #expect_error 'V37', N'Instructor cannot issue transcripts', @s, 50453;
SET @s = CONCAT(N'EXEC dbo.usp_DecideTranscriptRequest ', @reg, N', ', @tr, N', ''Issued'';');
EXEC #expect_ok 'V38', N'Registrar issues the transcript', @s;
DECLARE @code CHAR(16) = (SELECT verification_code FROM dbo.Transcript_Requests WHERE request_id = @tr);
INSERT #r SELECT 'V39', N'Issued transcript has a 16-hex verification code and a CGPA snapshot', CASE WHEN @code LIKE '[0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F]'
           AND (SELECT cgpa_snapshot FROM dbo.Transcript_Requests WHERE request_id = @tr) IS NOT NULL THEN 1 ELSE 0 END, @code;
DECLARE @v TABLE (request_id INT, student_number VARCHAR(20), first_name NVARCHAR(50), last_name NVARCHAR(50), program_name NVARCHAR(150),
                  issued_at DATETIME2, cgpa_snapshot DECIMAL(4,2), credits_snapshot DECIMAL(6,1), academic_status VARCHAR(10));
INSERT @v EXEC dbo.usp_VerifyTranscript @code;
INSERT #r SELECT 'V40', N'Public verification finds the issued transcript', CASE WHEN (SELECT COUNT(*) FROM @v) = 1 THEN 1 ELSE 0 END, NULL;
SET @s = CONCAT(N'UPDATE dbo.Transcript_Requests SET decision_note = N''changed'' WHERE request_id = ', @tr, N';');
EXEC #expect_error 'V41', N'Issued transcript requests are immutable', @s, 50401;

/* ---------------------------------------------------------------- instructors, exams, attendance */
DECLARE @off INT = (SELECT TOP 1 oi.offering_id FROM dbo.Offering_Instructors oi JOIN dbo.Instructors i ON i.instructor_id = oi.instructor_id
                    JOIN dbo.Course_Offerings o ON o.offering_id = oi.offering_id
                    WHERE i.user_id = @akara AND o.offering_status = 'Closed' ORDER BY oi.offering_id DESC);
DECLARE @asm INT = (SELECT TOP 1 assessment_id FROM dbo.Assessments WHERE offering_id = @off ORDER BY assessment_id DESC);
SET @s = CONCAT(N'EXEC dbo.usp_GetGradebook ', @esahin, N', ', @off, N';');
EXEC #expect_error 'V42', N'An instructor cannot open another instructor''s gradebook', @s, 50491;
SET @s = CONCAT(N'EXEC dbo.usp_ScheduleExam ', @esahin, N', ', @asm, N', ''', CONVERT(CHAR(10), DATEADD(DAY, 3, SYSUTCDATETIME()), 23), N''', ''10:00'', ''12:00'', N''A-1'';');
EXEC #expect_error 'V43', N'Only the assigned instructor schedules the exam', @s, 50110;
SET @s = CONCAT(N'EXEC dbo.usp_ScheduleExam ', @akara, N', ', @asm, N', ''2001-01-01'', ''10:00'', ''12:00'', N''A-1'';');
EXEC #expect_error 'V44', N'Exam date outside the semester is refused', @s, 50481;
DECLARE @fut INT;
DECLARE @futDate DATE = DATEADD(DAY, 2, CAST(SYSUTCDATETIME() AS DATE));
IF @futDate > (SELECT sm.end_date FROM dbo.Course_Offerings o JOIN dbo.Semesters sm ON sm.semester_id = o.semester_id WHERE o.offering_id = @off)
    SET @futDate = NULL;
IF @futDate IS NOT NULL
BEGIN
    BEGIN TRY EXEC dbo.usp_CreateClassSession @akara, @off, @futDate, '07:00', '07:50', N'test', @fut OUTPUT; END TRY BEGIN CATCH SET @fut = NULL; END CATCH
    SET @s = CONCAT(N'EXEC dbo.usp_RecordAttendance ', @akara, N', ', ISNULL(@fut, 0), N', ',
                    (SELECT TOP 1 enrollment_id FROM dbo.Enrollments WHERE offering_id = @off AND enrollment_status = 'Registered'), N', ''Present'';');
    EXEC #expect_error 'V45', N'Attendance cannot be recorded for a future session', @s, 50184;
END
ELSE INSERT #r SELECT 'V45', N'Attendance cannot be recorded for a future session (skipped: semester ends within 2 days)', 1, NULL;

/* ---------------------------------------------------------------- accounts and security */
SET @s = CONCAT(N'DECLARE @x INT; EXEC dbo.usp_CreateStudentAccount ', @akara, N', N''tst.user'', N''tst@x.edu'', 0x01, ''209999001'', N''T'', N''U'', NULL, 1, ', @sem, N', @x OUTPUT;');
EXEC #expect_error 'V46', N'Only the Registrar creates student accounts', @s, 50027;
DECLARE @zkoc INT = (SELECT user_id FROM dbo.Users WHERE username = 'zkoc');
DECLARE @i INT = 0, @max INT = CAST((SELECT setting_value FROM dbo.System_Settings WHERE setting_key = 'max_failed_logins') AS INT);
WHILE @i < @max BEGIN EXEC dbo.usp_RecordLoginAttempt N'zkoc', @zkoc, 0, '127.0.0.1', 'BadPassword'; SET @i += 1; END
INSERT #r SELECT 'V47', N'Repeated failed sign-ins lock the account temporarily', CASE WHEN (SELECT locked_until FROM dbo.Users WHERE user_id = @zkoc) > SYSUTCDATETIME() THEN 1 ELSE 0 END, NULL;
SET @s = CONCAT(N'EXEC dbo.usp_UnlockUser ', @reg, N', ', @zkoc, N';');
EXEC #expect_error 'V48', N'Only Administrators unlock accounts', @s, 50001;
SET @s = CONCAT(N'EXEC dbo.usp_UnlockUser ', @admin, N', ', @zkoc, N';');
EXEC #expect_ok 'V49', N'Administrator unlocks the account', @s;
INSERT #r SELECT 'V50', N'Unlock clears the lock and the failure counter', CASE WHEN (SELECT locked_until FROM dbo.Users WHERE user_id = @zkoc) IS NULL AND (SELECT failed_login_count FROM dbo.Users WHERE user_id = @zkoc) = 0 THEN 1 ELSE 0 END, NULL;
INSERT #r SELECT 'V51', N'Failed sign-ins are logged', CASE WHEN (SELECT COUNT(*) FROM dbo.Login_Events WHERE user_id = @zkoc AND succeeded = 0) >= @max THEN 1 ELSE 0 END, NULL;
GO
/* application database user: least privilege */
EXECUTE AS USER = 'transcript_app';
BEGIN TRY SELECT TOP 1 1 AS x FROM dbo.Notifications; INSERT #r VALUES ('V52', N'App user cannot read Notifications directly', 0, N'select succeeded'); END TRY
BEGIN CATCH INSERT #r VALUES ('V52', N'App user cannot read Notifications directly', CASE WHEN ERROR_NUMBER() = 229 THEN 1 ELSE 0 END, ERROR_MESSAGE()); END CATCH
BEGIN TRY SELECT TOP 1 password_hash FROM dbo.Users; INSERT #r VALUES ('V53', N'App user cannot read password hashes', 0, N'select succeeded'); END TRY
BEGIN CATCH INSERT #r VALUES ('V53', N'App user cannot read password hashes', CASE WHEN ERROR_NUMBER() = 229 THEN 1 ELSE 0 END, ERROR_MESSAGE()); END CATCH
BEGIN TRY EXEC dbo.usp_Notify 1, 'System', 'N_Welcome'; INSERT #r VALUES ('V54', N'App user cannot create notifications directly', 0, N'exec succeeded'); END TRY
BEGIN CATCH INSERT #r VALUES ('V54', N'App user cannot create notifications directly', CASE WHEN ERROR_NUMBER() = 229 THEN 1 ELSE 0 END, ERROR_MESSAGE()); END CATCH
BEGIN TRY UPDATE dbo.System_Settings SET setting_value = N'ALL' WHERE setting_key = 'repeat_policy'; INSERT #r VALUES ('V55', N'App user cannot update tables directly', 0, N'update succeeded'); END TRY
BEGIN CATCH INSERT #r VALUES ('V55', N'App user cannot update tables directly', CASE WHEN ERROR_NUMBER() = 229 THEN 1 ELSE 0 END, ERROR_MESSAGE()); END CATCH
REVERT;
GO
/* demo data consistency */
INSERT #r SELECT 'V56', N'No registered student has a timetable clash', CASE WHEN NOT EXISTS (
        SELECT 1 FROM dbo.Enrollments e1 JOIN dbo.Enrollments e2 ON e2.student_id = e1.student_id AND e2.enrollment_id > e1.enrollment_id
        JOIN dbo.Course_Offerings o1 ON o1.offering_id = e1.offering_id JOIN dbo.Course_Offerings o2 ON o2.offering_id = e2.offering_id AND o2.semester_id = o1.semester_id
        JOIN dbo.Offering_Schedule s1 ON s1.offering_id = o1.offering_id JOIN dbo.Offering_Schedule s2 ON s2.offering_id = o2.offering_id
        WHERE e1.enrollment_status = 'Registered' AND e2.enrollment_status = 'Registered' AND s1.day_of_week = s2.day_of_week
          AND s1.start_time < s2.end_time AND s2.start_time < s1.end_time
          AND s1.room <> N'TEST-ROOM-1' AND s2.room <> N'TEST-ROOM-1') THEN 1 ELSE 0 END, NULL;
INSERT #r SELECT 'V57', N'Every graduate meets the graduation requirements', CASE WHEN NOT EXISTS (SELECT 1 FROM dbo.vw_GraduationAudit a JOIN dbo.Students s ON s.student_id = a.student_id
                           WHERE s.academic_status = 'Graduated' AND (a.completed_credits < a.required_credits OR a.cumulative_gpa < a.min_gpa)) THEN 1 ELSE 0 END, NULL;
INSERT #r SELECT 'V58', N'Every Completed enrollment has exactly one current final grade', CASE WHEN NOT EXISTS (SELECT 1 FROM dbo.Enrollments e WHERE e.enrollment_status = 'Completed'
                           AND (SELECT COUNT(*) FROM dbo.Final_Grades g WHERE g.enrollment_id = e.enrollment_id AND g.is_current = 1) <> 1) THEN 1 ELSE 0 END, NULL;
GO
/* ---------------------------------------------------------------- v2.1 regression: registration rules on every path
   Own fixture (fresh student + test courses), so these checks do not depend on demo data. */
DECLARE @reg INT = (SELECT user_id FROM dbo.Users WHERE username = 'registrar');
DECLARE @admin INT = (SELECT user_id FROM dbo.Users WHERE username = 'admin');
DECLARE @lim NVARCHAR(255) = (SELECT setting_value FROM dbo.System_Settings WHERE setting_key = 'max_semester_credits');
DECLARE @s10 INT = (SELECT TOP 1 semester_id FROM dbo.Semesters WHERE is_active = 1 ORDER BY start_date DESC);
DECLARE @s9 INT = (SELECT TOP 1 semester_id FROM dbo.Semesters WHERE is_active = 1 AND semester_id <> @s10 ORDER BY start_date DESC);
DECLARE @dep INT = (SELECT TOP 1 department_id FROM dbo.Courses);
DECLARE @gs INT = (SELECT TOP 1 grading_scheme_id FROM dbo.Course_Offerings);
DECLARE @now DATETIME2 = SYSUTCDATETIME(), @s NVARCHAR(MAX);
INSERT dbo.Users(username, email, password_hash, account_status) VALUES ('rt.student', 'rt.student@test.local', 0x00, 'Active');
DECLARE @tu INT = SCOPE_IDENTITY();
INSERT dbo.User_Roles(user_id, role_id) SELECT @tu, role_id FROM dbo.Roles WHERE role_name = N'Student';
INSERT dbo.Students(user_id, student_number, first_name, last_name, program_id, admission_semester_id, academic_status)
SELECT @tu, '209999001', N'Reg', N'Test', (SELECT TOP 1 program_id FROM dbo.Students), @s9, 'Active';
DECLARE @ts INT = SCOPE_IDENTITY();
DECLARE @crs TABLE (code VARCHAR(10), id INT);
INSERT dbo.Courses(department_id, course_code, course_name, credits)
OUTPUT inserted.course_code, inserted.course_id INTO @crs
VALUES (@dep,'RGT101',N'Reg test A',6),(@dep,'RGT102',N'Reg test B',6),(@dep,'RGT103',N'Reg test C',6),(@dep,'RGT104',N'Reg test D',6),
       (@dep,'RGT105',N'Reg test E',6),(@dep,'RGT106',N'Reg test F',6),(@dep,'RGT107',N'Reg test G',6),(@dep,'RGT108',N'Reg test H',6);
INSERT dbo.Course_Prerequisites(course_id, prerequisite_course_id) SELECT b.id, a.id FROM @crs a, @crs b WHERE a.code = 'RGT101' AND b.code = 'RGT102';
DECLARE @off TABLE (code VARCHAR(10), sem INT, id INT);
INSERT dbo.Course_Offerings(course_id, semester_id, section_code, grading_scheme_id, credits_at_offering, capacity, registration_opens_at, registration_closes_at, offering_status)
OUTPUT inserted.course_id, inserted.semester_id, inserted.offering_id INTO @off(code, sem, id)
SELECT id, CASE WHEN code = 'RGT101' AND n = 1 THEN @s9 ELSE @s10 END, 'R', @gs, 6, 40,
       CASE WHEN n = 1 AND code = 'RGT101' THEN DATEADD(DAY, -200, @now) ELSE DATEADD(DAY, -1, @now) END,
       CASE WHEN n = 1 AND code = 'RGT101' THEN DATEADD(DAY, -100, @now) ELSE DATEADD(DAY, 30, @now) END, 'Open'
FROM @crs CROSS JOIN (VALUES (1),(2)) v(n) WHERE n = 2 OR code = 'RGT101';
UPDATE o SET code = c.code FROM @off o JOIN @crs c ON c.id = CAST(o.code AS INT);
DECLARE @a9 INT = (SELECT id FROM @off WHERE code = 'RGT101' AND sem = @s9), @a10 INT = (SELECT id FROM @off WHERE code = 'RGT101' AND sem = @s10),
        @b10 INT = (SELECT id FROM @off WHERE code = 'RGT102'), @c10 INT = (SELECT id FROM @off WHERE code = 'RGT103'),
        @d10 INT = (SELECT id FROM @off WHERE code = 'RGT104'), @e10 INT = (SELECT id FROM @off WHERE code = 'RGT105'),
        @f10 INT = (SELECT id FROM @off WHERE code = 'RGT106'), @g10 INT = (SELECT id FROM @off WHERE code = 'RGT107'),
        @h10 INT = (SELECT id FROM @off WHERE code = 'RGT108');
INSERT dbo.Offering_Schedule(offering_id, day_of_week, start_time, end_time, room) VALUES
    (@c10, 6, '09:00', '11:00', N'RGT-R1'), (@d10, 6, '10:00', '12:00', N'RGT-R2'),
    (@g10, 7, '09:00', '11:00', N'RGT-R1'), (@h10, 7, '10:00', '12:00', N'RGT-R2');
INSERT #r SELECT 'V59', N'Regression fixture created', CASE WHEN @ts IS NOT NULL AND @a9 IS NOT NULL AND @h10 IS NOT NULL AND @s9 IS NOT NULL THEN 1 ELSE 0 END, NULL;

-- concurrency guard
SET @s = CONCAT(N'EXEC dbo.usp_LockStudentRegistration ', @ts, N';');
EXEC #expect_error 'V60', N'Student registration lock requires a transaction', @s, 50432;
DECLARE @lockMode NVARCHAR(32);
BEGIN TRAN; EXEC dbo.usp_LockStudentRegistration @ts;
SET @lockMode = APPLOCK_MODE('public', CONCAT(N'TranscriptDB.registration.student.', @ts), 'Transaction');
ROLLBACK;
INSERT #r SELECT 'V61', N'Registration takes an exclusive per-student lock', CASE WHEN @lockMode = 'Exclusive' THEN 1 ELSE 0 END, @lockMode;

-- same course in progress in another semester (Registrar direct path, window override)
BEGIN TRY EXEC dbo.usp_RegisterStudent @reg, @ts, @a9, 1; INSERT #r VALUES ('V62', N'Registrar registers a course (window override)', 1, NULL); END TRY
BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; INSERT #r VALUES ('V62', N'Registrar registers a course (window override)', 0, ERROR_MESSAGE()); END CATCH
SET @s = CONCAT(N'EXEC dbo.usp_RegisterStudent ', @reg, N', ', @ts, N', ', @a10, N', 1;');
EXEC #expect_error 'V63', N'Registrar cannot register a course already in progress in another semester', @s, 50422;
-- prerequisites on the Registrar path (even with window override)
SET @s = CONCAT(N'EXEC dbo.usp_RegisterStudent ', @reg, N', ', @ts, N', ', @b10, N', 1;');
EXEC #expect_error 'V64', N'Registrar direct registration still enforces prerequisites', @s, 50052;
-- timetable clash on the Registrar path
BEGIN TRY EXEC dbo.usp_RegisterStudent @reg, @ts, @c10, 0; INSERT #r VALUES ('V65', N'Registrar registers a non-clashing course', 1, NULL); END TRY
BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; INSERT #r VALUES ('V65', N'Registrar registers a non-clashing course', 0, ERROR_MESSAGE()); END CATCH
SET @s = CONCAT(N'EXEC dbo.usp_RegisterStudent ', @reg, N', ', @ts, N', ', @d10, N', 1;');
EXEC #expect_error 'V66', N'Registrar direct registration with a timetable clash is refused', @s, 50423;
-- credit limit on the Registrar path (current semester load = 6)
EXEC dbo.usp_SetSystemSetting @admin, 'max_semester_credits', N'10';
SET @s = CONCAT(N'EXEC dbo.usp_RegisterStudent ', @reg, N', ', @ts, N', ', @e10, N', 1;');
EXEC #expect_error 'V67', N'Registrar direct registration cannot exceed the ECTS limit', @s, 50424;
-- approval re-validates the current load: request fits (6+6=12), Registrar then adds another course, approval must fail
EXEC dbo.usp_SetSystemSetting @admin, 'max_semester_credits', N'12';
DECLARE @rq INT;
BEGIN TRY EXEC dbo.usp_RequestRegistration @tu, @e10, @rq OUTPUT; END TRY BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; SET @rq = NULL; END CATCH
INSERT #r SELECT 'V68', N'Request within the ECTS limit is accepted', CASE WHEN @rq IS NOT NULL THEN 1 ELSE 0 END, NULL;
BEGIN TRY EXEC dbo.usp_RegisterStudent @reg, @ts, @f10, 0; END TRY BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; END CATCH
SET @s = CONCAT(N'EXEC dbo.usp_DecideRegistrationRequest ', @reg, N', ', ISNULL(@rq, -1), N', ''Approved'';');
EXEC #expect_error 'V69', N'Approval re-checks the current ECTS load', @s, 50424;
INSERT #r SELECT 'V70', N'Request stays Pending and no enrollment is created after a failed approval',
       CASE WHEN EXISTS (SELECT 1 FROM dbo.Registration_Requests WHERE request_id = @rq AND request_status = 'Pending')
             AND NOT EXISTS (SELECT 1 FROM dbo.Enrollments WHERE student_id = @ts AND offering_id = @e10) THEN 1 ELSE 0 END, NULL;
UPDATE dbo.Registration_Requests SET request_status = 'Cancelled', decided_at = SYSUTCDATETIME(), decided_by_user_id = @tu WHERE request_id = @rq;
EXEC dbo.usp_SetSystemSetting @admin, 'max_semester_credits', @lim;
-- approval re-checks the timetable (clashing course registered after the request was made)
SET @rq = NULL;
BEGIN TRY EXEC dbo.usp_RequestRegistration @tu, @g10, @rq OUTPUT; END TRY BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; SET @rq = NULL; END CATCH
BEGIN TRY EXEC dbo.usp_RegisterStudent @reg, @ts, @h10, 0; END TRY BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; END CATCH
SET @s = CONCAT(N'EXEC dbo.usp_DecideRegistrationRequest ', @reg, N', ', ISNULL(@rq, -1), N', ''Approved'';');
EXEC #expect_error 'V71', N'Approval re-checks timetable clashes', @s, 50423;
UPDATE dbo.Registration_Requests SET request_status = 'Cancelled', decided_at = SYSUTCDATETIME(), decided_by_user_id = @tu WHERE request_id = @rq;
-- prerequisites on the student request path and on the approval path
SET @s = CONCAT(N'DECLARE @x INT; EXEC dbo.usp_RequestRegistration ', @tu, N', ', @b10, N', @x OUTPUT;');
EXEC #expect_error 'V72', N'Request without prerequisites is refused', @s, 50052;
INSERT dbo.Registration_Requests(student_id, offering_id) VALUES (@ts, @b10);   -- e.g. prerequisite grade corrected after the request
SET @rq = SCOPE_IDENTITY();
SET @s = CONCAT(N'EXEC dbo.usp_DecideRegistrationRequest ', @reg, N', ', @rq, N', ''Approved'';');
EXEC #expect_error 'V73', N'Approval re-checks prerequisites', @s, 50052;
UPDATE dbo.Registration_Requests SET request_status = 'Cancelled', decided_at = SYSUTCDATETIME(), decided_by_user_id = @tu WHERE request_id = @rq;
-- automatic path (approval switched off) goes through the same checks
DECLARE @appr NVARCHAR(255) = (SELECT setting_value FROM dbo.System_Settings WHERE setting_key = 'registration_requires_approval');
EXEC dbo.usp_SetSystemSetting @admin, 'registration_requires_approval', N'0';
SET @s = CONCAT(N'EXEC dbo.usp_RegisterStudent ', @tu, N', ', @ts, N', ', @a10, N';');
EXEC #expect_error 'V74', N'Student self-registration cannot take a course in progress elsewhere', @s, 50422;
SET @s = CONCAT(N'EXEC dbo.usp_RegisterStudent ', @tu, N', ', @ts, N', ', @b10, N';');
EXEC #expect_error 'V75', N'Student self-registration enforces prerequisites', @s, 50052;
EXEC dbo.usp_SetSystemSetting @admin, 'registration_requires_approval', @appr;
INSERT #r SELECT 'V76', N'Settings restored after regression tests',
       CASE WHEN (SELECT setting_value FROM dbo.System_Settings WHERE setting_key = 'max_semester_credits') = @lim
             AND (SELECT setting_value FROM dbo.System_Settings WHERE setting_key = 'registration_requires_approval') = @appr THEN 1 ELSE 0 END, NULL;
GO
/* ---------------------------------------------------------------- v2.1 regression: audit findings (transcript snapshot,
   attendance sanction, graduation term, exam / timetable / instructor clashes, simulator input). Reuses the rt.student fixture. */
DECLARE @reg INT = (SELECT user_id FROM dbo.Users WHERE username = 'registrar');
DECLARE @admin INT = (SELECT user_id FROM dbo.Users WHERE username = 'admin');
DECLARE @ayse INT = (SELECT user_id FROM dbo.Users WHERE username = 'ayse.yildiz');
DECLARE @ayseSid INT = (SELECT student_id FROM dbo.Students WHERE user_id = @ayse);
DECLARE @tu INT = (SELECT user_id FROM dbo.Users WHERE username = 'rt.student');
DECLARE @ts INT = (SELECT student_id FROM dbo.Students WHERE user_id = @tu);
DECLARE @s NVARCHAR(MAX), @x INT, @tmp NVARCHAR(MAX);
DECLARE @c10 INT = (SELECT o.offering_id FROM dbo.Course_Offerings o JOIN dbo.Courses c ON c.course_id = o.course_id WHERE c.course_code = 'RGT103'),
        @d10 INT = (SELECT o.offering_id FROM dbo.Course_Offerings o JOIN dbo.Courses c ON c.course_id = o.course_id WHERE c.course_code = 'RGT104'),
        @e10 INT = (SELECT o.offering_id FROM dbo.Course_Offerings o JOIN dbo.Courses c ON c.course_id = o.course_id WHERE c.course_code = 'RGT105'),
        @f10 INT = (SELECT o.offering_id FROM dbo.Course_Offerings o JOIN dbo.Courses c ON c.course_id = o.course_id WHERE c.course_code = 'RGT106'),
        @h10 INT = (SELECT o.offering_id FROM dbo.Course_Offerings o JOIN dbo.Courses c ON c.course_id = o.course_id WHERE c.course_code = 'RGT108');

/* 1. official transcript content is frozen at issuance */
DECLARE @tr INT, @snap1 NVARCHAR(MAX), @snap2 NVARCHAR(MAX);
EXEC dbo.usp_RequestOfficialTranscript @tu, N'Regression', @tr OUTPUT;
EXEC dbo.usp_DecideTranscriptRequest @reg, @tr, 'Issued', NULL;
SET @snap1 = (SELECT snapshot_json FROM dbo.Transcript_Requests WHERE request_id = @tr);
INSERT #r SELECT 'V77', N'Issued transcript stores its full content (header, attempts, totals, audit)',
       CASE WHEN ISJSON(@snap1) = 1 AND JSON_VALUE(@snap1, '$.student.student_number') = '209999001'
             AND (SELECT COUNT(*) FROM OPENJSON(@snap1, '$.courses')) = (SELECT COUNT(*) FROM dbo.Enrollments WHERE student_id = @ts)
             AND JSON_QUERY(@snap1, '$.cumulative') IS NOT NULL AND JSON_QUERY(@snap1, '$.graduation') IS NOT NULL THEN 1 ELSE 0 END, LEFT(@snap1, 300);
-- the live record changes after issuance (new registration, new name); the official content must not
EXEC dbo.usp_RegisterStudent @reg, @ts, @e10, 0;
UPDATE dbo.Students SET last_name = N'Changed' WHERE student_id = @ts;
CREATE TABLE #off (request_id INT, student_id INT, verification_code CHAR(16), decided_at DATETIME2, snapshot_json NVARCHAR(MAX));
INSERT #off EXEC dbo.usp_GetOfficialTranscript @tu, @tr;
SET @snap2 = (SELECT snapshot_json FROM #off);
INSERT #r SELECT 'V78', N'Official transcript content does not follow later record changes',
       CASE WHEN @snap2 = @snap1 AND JSON_VALUE(@snap2, '$.student.last_name') = N'Test'
             AND NOT EXISTS (SELECT 1 FROM OPENJSON(@snap2, '$.courses') WITH (course_code VARCHAR(20)) WHERE course_code = 'RGT105') THEN 1 ELSE 0 END, NULL;
DELETE #off;
INSERT #off EXEC dbo.usp_GetOfficialTranscript @reg, @tr;
INSERT #r SELECT 'V79', N'Registrar reads the same frozen content', CASE WHEN (SELECT snapshot_json FROM #off) = @snap1 THEN 1 ELSE 0 END, NULL;
DROP TABLE #off;
UPDATE dbo.Students SET last_name = N'Test' WHERE student_id = @ts;
BEGIN TRY UPDATE dbo.Transcript_Requests SET snapshot_json = N'{}' WHERE request_id = @tr; INSERT #r VALUES ('V80', N'Frozen transcript content cannot be edited', 0, N'update succeeded'); END TRY
BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; INSERT #r VALUES ('V80', N'Frozen transcript content cannot be edited', CASE WHEN ERROR_NUMBER() = 50401 THEN 1 ELSE 0 END, ERROR_MESSAGE()); END CATCH
SET @s = CONCAT(N'EXEC dbo.usp_GetOfficialTranscript ', @ayse, N', ', @tr, N';');
EXEC #expect_error 'V81', N'Another student cannot open the official transcript', @s, 50457;
INSERT dbo.Transcript_Requests(student_id, purpose, request_status, decided_by_user_id, decided_at, verification_code)
VALUES (@ts, N'Legacy', 'Issued', @reg, SYSUTCDATETIME(), 'LEGACY0000000001');
SET @s = CONCAT(N'EXEC dbo.usp_GetOfficialTranscript ', @reg, N', ', SCOPE_IDENTITY(), N';');
EXEC #expect_error 'V82', N'A pre-snapshot transcript is not re-rendered from live data', @s, 50458;

/* 3. graduation term cannot precede completed coursework */
DECLARE @adm INT = (SELECT admission_semester_id FROM dbo.Students WHERE student_id = @ayseSid);
SET @s = CONCAT(N'EXEC dbo.usp_GraduateStudent ', @reg, N', ', @ayseSid, N', ', @adm, N';');
INSERT #r SELECT 'V83', N'Fixture: student has completed work after the admission term',
       CASE WHEN EXISTS (SELECT 1 FROM dbo.Enrollments e JOIN dbo.Course_Offerings o ON o.offering_id = e.offering_id JOIN dbo.Semesters sm ON sm.semester_id = o.semester_id
                         WHERE e.student_id = @ayseSid AND e.enrollment_status = 'Completed'
                           AND sm.start_date > (SELECT start_date FROM dbo.Semesters WHERE semester_id = @adm)) THEN 1 ELSE 0 END, NULL;
EXEC #expect_error 'V84', N'Graduation term before the last completed courses is refused', @s, 50095;

/* 7. simulator: repeated courses must come from the student's history */
DECLARE @never INT = (SELECT TOP 1 c.course_id FROM dbo.Courses c WHERE NOT EXISTS (SELECT 1 FROM dbo.Enrollments e JOIN dbo.Course_Offerings o ON o.offering_id = e.offering_id
                      WHERE e.student_id = @ayseSid AND o.course_id = c.course_id));
DECLARE @taken INT = (SELECT TOP 1 ca.course_id FROM dbo.fn_CountedAttempts(@ayseSid, (SELECT TOP 1 semester_id FROM dbo.Semesters ORDER BY start_date DESC), 'ALL') ca);
SET @s = CONCAT(N'EXEC dbo.usp_TargetGpa ', @ayse, N', ', @ayseSid, N', 3.00, 6, N''', @never, N''';');
EXEC #expect_error 'V85', N'Simulator refuses a repeat of a course never taken', @s, 50233;
SET @s = CONCAT(N'EXEC dbo.usp_TargetGpa ', @ayse, N', ', @ayseSid, N', 3.00, 6, N''', @taken, N',abc'';');
EXEC #expect_error 'V86', N'Simulator refuses malformed course ids', @s, 50233;
SET @s = CONCAT(N'EXEC dbo.usp_TargetGpa ', @ayse, N', ', @ayseSid, N', 3.00, 6, N''', @taken, N''';');
EXEC #expect_ok 'V87', N'Simulator accepts a repeat from the student''s history', @s;

/* 5. a new timetable slot is checked against registered students' other courses (rt.student: RGT103 Sat 09-11) */
SET @s = CONCAT(N'EXEC dbo.usp_AddScheduleSlot ', @admin, N', ', @f10, N', 6, ''10:00'', ''11:00'', N''RGT-R9'';');
EXEC #expect_error 'V88', N'New slot clashing with registered students'' courses is refused', @s, 50477;
SET @s = CONCAT(N'EXEC dbo.usp_AddScheduleSlot ', @admin, N', ', @f10, N', 6, ''13:00'', ''14:00'', N''RGT-R9'';');
EXEC #expect_ok 'V89', N'Non-clashing slot is accepted', @s;

/* 6. instructor assignment is checked against the instructor's timetable */
DECLARE @i1 INT = (SELECT TOP 1 i.instructor_id FROM dbo.Instructors i WHERE NOT EXISTS (SELECT 1 FROM dbo.Offering_Instructors oi JOIN dbo.Offering_Schedule s ON s.offering_id = oi.offering_id
                   WHERE oi.instructor_id = i.instructor_id AND s.day_of_week IN (6,7)) ORDER BY i.instructor_id);
DECLARE @i2 INT = (SELECT TOP 1 i.instructor_id FROM dbo.Instructors i WHERE i.instructor_id <> @i1 AND NOT EXISTS (SELECT 1 FROM dbo.Offering_Instructors oi JOIN dbo.Offering_Schedule s ON s.offering_id = oi.offering_id
                   WHERE oi.instructor_id = i.instructor_id AND s.day_of_week IN (6,7)) ORDER BY i.instructor_id);
DECLARE @u1 INT = (SELECT user_id FROM dbo.Instructors WHERE instructor_id = @i1);
SET @s = CONCAT(N'EXEC dbo.usp_AssignInstructor ', @admin, N', ', @c10, N', ', @i1, N', ''Lecturer'';');
EXEC #expect_ok 'V90', N'Instructor assignment without a clash succeeds', @s;
SET @s = CONCAT(N'EXEC dbo.usp_AssignInstructor ', @admin, N', ', @d10, N', ', @i1, N', ''Lecturer'';');
EXEC #expect_error 'V91', N'Assigning an instructor to a clashing course is refused', @s, 50475;
EXEC dbo.usp_AssignInstructor @admin, @h10, @i2, 'Lecturer';
EXEC dbo.usp_AssignInstructor @admin, @e10, @i1, 'Lecturer';

/* 4. exam planning checks students and instructors */
DECLARE @d DATE = (SELECT DATEADD(DAY, 14, s.start_date) FROM dbo.Course_Offerings o JOIN dbo.Semesters s ON s.semester_id = o.semester_id WHERE o.offering_id = @c10);
DECLARE @aC INT, @aH INT, @aE INT;
INSERT dbo.Assessments(offering_id, assessment_name, assessment_type, weight_percent, max_score) VALUES (@c10, N'Final', 'Final', 100, 100); SET @aC = SCOPE_IDENTITY();
INSERT dbo.Assessments(offering_id, assessment_name, assessment_type, weight_percent, max_score) VALUES (@h10, N'Final', 'Final', 100, 100); SET @aH = SCOPE_IDENTITY();
INSERT dbo.Assessments(offering_id, assessment_name, assessment_type, weight_percent, max_score) VALUES (@e10, N'Final', 'Final', 100, 100); SET @aE = SCOPE_IDENTITY();
INSERT dbo.Exam_Schedule(assessment_id, exam_date, start_time, end_time, room) VALUES (@aH, @d, '10:00', '12:00', N'RGT-E1');
INSERT dbo.Exam_Schedule(assessment_id, exam_date, start_time, end_time, room) VALUES (@aE, DATEADD(DAY, 1, @d), '14:00', '16:00', N'RGT-E2');
SET @x = (SELECT enrollment_id FROM dbo.Enrollments WHERE student_id = @ts AND offering_id = @e10);
EXEC dbo.usp_DropEnrollment @reg, @x;   -- RGT105 must not hold rt.student for the instructor case
SET @s = CONCAT(N'EXEC dbo.usp_ScheduleExam ', @u1, N', ', @aC, N', ''', CONVERT(CHAR(10), @d, 23), N''', ''11:00'', ''12:00'', N''RGT-E3'';');
EXEC #expect_error 'V92', N'Exam clashing with a registered student''s other exam is refused', @s, 50483;
SET @s = CONCAT(N'EXEC dbo.usp_ScheduleExam ', @u1, N', ', @aC, N', ''', CONVERT(CHAR(10), DATEADD(DAY, 1, @d), 23), N''', ''15:00'', ''16:00'', N''RGT-E3'';');
EXEC #expect_error 'V93', N'Exam clashing with the instructor''s other exam is refused', @s, 50484;
SET @s = CONCAT(N'EXEC dbo.usp_ScheduleExam ', @u1, N', ', @aC, N', ''', CONVERT(CHAR(10), DATEADD(DAY, 2, @d), 23), N''', ''09:00'', ''10:00'', N''RGT-E3'';');
EXEC #expect_ok 'V94', N'Exam without clashes is scheduled', @s;

/* 2. attendance sanction is a configurable policy applied at finalization */
DECLARE @eC INT = (SELECT enrollment_id FROM dbo.Enrollments WHERE student_id = @ts AND offering_id = @c10),
        @eH INT = (SELECT enrollment_id FROM dbo.Enrollments WHERE student_id = @ts AND offering_id = @h10), @sess INT;
INSERT dbo.Assessment_Results(enrollment_id, assessment_id, score, entered_by_user_id) VALUES (@eC, @aC, 85, @u1), (@eH, @aH, 85, @u1);
INSERT dbo.Attendance_Policies(offering_id, max_allowed_absences) VALUES (@c10, 0), (@h10, 0);
INSERT dbo.Class_Sessions(offering_id, session_date, start_time, end_time) VALUES (@c10, CAST(SYSUTCDATETIME() AS DATE), '09:00', '11:00'); SET @sess = SCOPE_IDENTITY();
INSERT dbo.Attendance_Records(session_id, enrollment_id, attendance_status) VALUES (@sess, @eC, 'Absent');
INSERT dbo.Class_Sessions(offering_id, session_date, start_time, end_time) VALUES (@h10, CAST(SYSUTCDATETIME() AS DATE), '10:00', '12:00'); SET @sess = SCOPE_IDENTITY();
INSERT dbo.Attendance_Records(session_id, enrollment_id, attendance_status) VALUES (@sess, @eH, 'Absent');
DECLARE @att NVARCHAR(255) = (SELECT setting_value FROM dbo.System_Settings WHERE setting_key = 'attendance_fail_on_limit');
INSERT #r SELECT 'V95', N'Attendance sanction is on by default in a new installation', CASE WHEN @att = N'1' THEN 1 ELSE 0 END, @att;
EXEC dbo.usp_SetSystemSetting @admin, 'attendance_fail_on_limit', N'0';
EXEC dbo.usp_FinalizeEnrollment @reg, @eH;
INSERT #r SELECT 'V96', N'Without the sanction the earned grade stands',
       CASE WHEN (SELECT g.is_passing FROM dbo.Final_Grades f JOIN dbo.Grade_Scales g ON g.grade_scale_id = f.grade_scale_id WHERE f.enrollment_id = @eH AND f.is_current = 1) = 1 THEN 1 ELSE 0 END, NULL;
EXEC dbo.usp_SetSystemSetting @admin, 'attendance_fail_on_limit', N'1';
EXEC dbo.usp_FinalizeEnrollment @reg, @eC;
SELECT @tmp = CONCAT(g.letter_grade, N' ', f.final_score, N' ', f.change_reason) FROM dbo.Final_Grades f JOIN dbo.Grade_Scales g ON g.grade_scale_id = f.grade_scale_id WHERE f.enrollment_id = @eC AND f.is_current = 1;
INSERT #r SELECT 'V97', N'With the sanction on, a student over the absence limit gets the failing grade at finalization',
       CASE WHEN EXISTS (SELECT 1 FROM dbo.Final_Grades f JOIN dbo.Grade_Scales g ON g.grade_scale_id = f.grade_scale_id
                         WHERE f.enrollment_id = @eC AND f.is_current = 1 AND g.is_passing = 0 AND f.change_reason LIKE N'Attendance limit exceeded%') THEN 1 ELSE 0 END, @tmp;
EXEC dbo.usp_SetSystemSetting @admin, 'attendance_fail_on_limit', @att;
SET @s = CONCAT(N'EXEC dbo.usp_SetSystemSetting ', @admin, N', ''attendance_fail_on_limit'', N''2'';');
EXEC #expect_error 'V98', N'Attendance sanction setting accepts only 0/1', @s, 50102;
GO
/* ---------------------------------------------------------------- v2.2 regression: academic policies
   repeat policy consistency, curriculum-only graduation credits, graduation records, policy-change confirmation */
DECLARE @reg INT = (SELECT user_id FROM dbo.Users WHERE username = 'registrar');
DECLARE @admin INT = (SELECT user_id FROM dbo.Users WHERE username = 'admin');
DECLARE @tu INT = (SELECT user_id FROM dbo.Users WHERE username = 'rt.student');
DECLARE @ts INT = (SELECT student_id FROM dbo.Students WHERE user_id = @tu);
DECLARE @prog INT = (SELECT program_id FROM dbo.Students WHERE student_id = @ts);
DECLARE @s NVARCHAR(MAX), @n INT, @tmp NVARCHAR(400);
DECLARE @pv TABLE (current_policy VARCHAR(10), new_policy VARCHAR(10), affected_students INT, affected_graduates INT);
DECLARE @pol NVARCHAR(255) = (SELECT setting_value FROM dbo.System_Settings WHERE setting_key = 'repeat_policy');

/* graduation records */
INSERT #r SELECT 'V99', N'Every graduation by the procedure leaves a graduation record',
       CASE WHEN EXISTS (SELECT 1 FROM dbo.Graduation_Records) AND NOT EXISTS (SELECT 1 FROM dbo.Students s WHERE s.academic_status = 'Graduated'
             AND NOT EXISTS (SELECT 1 FROM dbo.Graduation_Records g WHERE g.student_id = s.student_id)) THEN 1 ELSE 0 END, NULL;
DECLARE @gs INT = (SELECT TOP 1 student_id FROM dbo.Graduation_Records ORDER BY student_id);
DECLARE @gGpa DECIMAL(4,2) = (SELECT cumulative_gpa FROM dbo.Graduation_Records WHERE student_id = @gs),
        @gCr DECIMAL(6,1) = (SELECT completed_credits FROM dbo.Graduation_Records WHERE student_id = @gs);
INSERT #r SELECT 'V100', N'Graduation record holds the achievements at graduation',
       CASE WHEN g.cumulative_gpa >= g.min_gpa AND g.completed_credits >= g.required_credits AND ISJSON(g.transcript_json) = 1 THEN 1 ELSE 0 END, NULL
FROM dbo.Graduation_Records g WHERE g.student_id = @gs;
BEGIN TRY UPDATE dbo.Graduation_Records SET cumulative_gpa = 4.00 WHERE student_id = @gs; INSERT #r VALUES ('V101', N'Graduation record cannot be updated', 0, N'update succeeded'); END TRY
BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; INSERT #r VALUES ('V101', N'Graduation record cannot be updated', CASE WHEN ERROR_NUMBER() = 50402 THEN 1 ELSE 0 END, ERROR_MESSAGE()); END CATCH
BEGIN TRY DELETE dbo.Graduation_Records WHERE student_id = @gs; INSERT #r VALUES ('V102', N'Graduation record cannot be deleted', 0, N'delete succeeded'); END TRY
BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; INSERT #r VALUES ('V102', N'Graduation record cannot be deleted', CASE WHEN ERROR_NUMBER() = 50402 THEN 1 ELSE 0 END, ERROR_MESSAGE()); END CATCH

/* fixture: RGT109 passed (DC) and later failed (FF) in a retake; RGT110 requires RGT109 */
DECLARE @dep INT = (SELECT TOP 1 department_id FROM dbo.Courses), @sch INT = (SELECT TOP 1 grading_scheme_id FROM dbo.Course_Offerings);
DECLARE @p1 INT = (SELECT semester_id FROM dbo.Semesters WHERE start_date = (SELECT MAX(start_date) FROM dbo.Semesters WHERE is_active = 0 AND start_date < (SELECT MAX(start_date) FROM dbo.Semesters WHERE is_active = 0))),
        @p2 INT = (SELECT TOP 1 semester_id FROM dbo.Semesters WHERE is_active = 0 ORDER BY start_date DESC);
DECLARE @s10 INT = (SELECT TOP 1 semester_id FROM dbo.Semesters WHERE is_active = 1 ORDER BY start_date DESC);
INSERT dbo.Courses(department_id, course_code, course_name, credits) VALUES (@dep, 'RGT109', N'Reg test I', 6), (@dep, 'RGT110', N'Reg test J', 6);
DECLARE @k9 INT = (SELECT course_id FROM dbo.Courses WHERE course_code = 'RGT109'), @k10 INT = (SELECT course_id FROM dbo.Courses WHERE course_code = 'RGT110');
INSERT dbo.Course_Prerequisites(course_id, prerequisite_course_id) VALUES (@k10, @k9);
INSERT dbo.Course_Offerings(course_id, semester_id, section_code, grading_scheme_id, credits_at_offering, capacity, registration_opens_at, registration_closes_at, offering_status)
VALUES (@k9, @p1, 'R', @sch, 6, 40, '2020-01-01', '2020-01-02', 'Finished'), (@k9, @p2, 'R', @sch, 6, 40, '2020-01-01', '2020-01-02', 'Finished'),
       (@k10, @s10, 'R', @sch, 6, 40, DATEADD(DAY, -1, SYSUTCDATETIME()), DATEADD(DAY, 30, SYSUTCDATETIME()), 'Open');
DECLARE @o1 INT = (SELECT offering_id FROM dbo.Course_Offerings WHERE course_id = @k9 AND semester_id = @p1),
        @o2 INT = (SELECT offering_id FROM dbo.Course_Offerings WHERE course_id = @k9 AND semester_id = @p2),
        @o10 INT = (SELECT offering_id FROM dbo.Course_Offerings WHERE course_id = @k10);
DECLARE @e1 INT, @e2 INT;
INSERT dbo.Enrollments(student_id, offering_id, enrollment_status) VALUES (@ts, @o1, 'Registered'); SET @e1 = SCOPE_IDENTITY();
INSERT dbo.Enrollments(student_id, offering_id, enrollment_status) VALUES (@ts, @o2, 'Registered'); SET @e2 = SCOPE_IDENTITY();
INSERT dbo.Final_Grades(enrollment_id, final_score, grade_scale_id, calculated_by_user_id, is_current)
SELECT @e1, 65, grade_scale_id, @reg, 1 FROM dbo.Grade_Scales WHERE grading_scheme_id = @sch AND 65 BETWEEN min_score AND max_score;
INSERT dbo.Final_Grades(enrollment_id, final_score, grade_scale_id, calculated_by_user_id, is_current)
SELECT @e2, 30, grade_scale_id, @reg, 1 FROM dbo.Grade_Scales WHERE grading_scheme_id = @sch AND 30 BETWEEN min_score AND max_score;
UPDATE dbo.Enrollments SET enrollment_status = 'Completed' WHERE enrollment_id IN (@e1, @e2);
INSERT dbo.Program_Courses(program_id, course_id, plan_semester, course_category) VALUES (@prog, @k9, 1, 'Elective');

/* policy-change confirmation */
SET @s = CONCAT(N'EXEC dbo.usp_PreviewRepeatPolicyChange ', @reg, N', ''BEST'';');
EXEC #expect_error 'V103', N'Only Administrators preview a repeat-policy change', @s, 50100;
SET @s = CONCAT(N'EXEC dbo.usp_SetSystemSetting ', @admin, N', ''repeat_policy'', N''BEST'';');
EXEC #expect_error 'V104', N'Repeat-policy change without confirmation is refused', @s, 50107;
INSERT @pv EXEC dbo.usp_PreviewRepeatPolicyChange @admin, 'BEST';
SET @n = (SELECT affected_students FROM @pv);
INSERT #r SELECT 'V105', N'Preview counts the affected students (fixture student included)',
       CASE WHEN @n >= 1 AND EXISTS (SELECT 1 FROM dbo.fn_RepeatPolicyImpact('BEST') WHERE student_id = @ts) THEN 1 ELSE 0 END, CONCAT(@n, N' affected');
SET @s = CONCAT(N'EXEC dbo.usp_SetSystemSetting ', @admin, N', ''repeat_policy'', N''BEST'', ', @n + 1, N';');
EXEC #expect_error 'V106', N'Confirmation with a wrong count is refused', @s, 50107;

/* LATEST: the failed retake is the counted attempt -> not passed, no credit, prerequisite missing */
INSERT #r SELECT 'V107', N'LATEST: passed-then-failed course is not passed',
       CASE WHEN @pol = 'LATEST' AND NOT EXISTS (SELECT 1 FROM dbo.fn_PassedCourses(@ts) WHERE course_id = @k9) THEN 1 ELSE 0 END, @pol;
INSERT #r SELECT 'V108', N'LATEST: no graduation credit for it', CASE WHEN (SELECT completed_credits FROM dbo.vw_GraduationReview WHERE student_id = @ts) = 0 THEN 1 ELSE 0 END,
       (SELECT CONCAT(completed_credits, N'') FROM dbo.vw_GraduationReview WHERE student_id = @ts);
SET @s = CONCAT(N'EXEC dbo.usp_RegisterStudent ', @reg, N', ', @ts, N', ', @o10, N', 1;');
EXEC #expect_error 'V109', N'LATEST: prerequisite is not satisfied by the failed retake', @s, 50052;

/* BEST (confirmed): the passing attempt counts */
EXEC dbo.usp_SetSystemSetting @admin, 'repeat_policy', N'BEST', @n;
INSERT #r SELECT 'V110', N'Confirmed repeat-policy change is saved', CASE WHEN dbo.fn_RepeatPolicy() = 'BEST' THEN 1 ELSE 0 END, NULL;
INSERT #r SELECT 'V111', N'BEST: course passed and its curriculum credit earned',
       CASE WHEN EXISTS (SELECT 1 FROM dbo.fn_PassedCourses(@ts) WHERE course_id = @k9)
             AND (SELECT completed_credits FROM dbo.vw_GraduationReview WHERE student_id = @ts) = 6 THEN 1 ELSE 0 END,
       (SELECT CONCAT(completed_credits, N'') FROM dbo.vw_GraduationReview WHERE student_id = @ts);
INSERT #r SELECT 'V112', N'Passed courses outside the curriculum earn no graduation credit',
       CASE WHEN EXISTS (SELECT 1 FROM dbo.fn_PassedCourses(@ts) p WHERE NOT EXISTS (SELECT 1 FROM dbo.Program_Courses pc WHERE pc.program_id = @prog AND pc.course_id = p.course_id))
             AND (SELECT completed_credits FROM dbo.vw_GraduationReview WHERE student_id = @ts) = 6 THEN 1 ELSE 0 END, NULL;
INSERT #r SELECT 'V113', N'Graduation record does not follow a policy change',
       CASE WHEN (SELECT cumulative_gpa FROM dbo.Graduation_Records WHERE student_id = @gs) = @gGpa
             AND (SELECT completed_credits FROM dbo.Graduation_Records WHERE student_id = @gs) = @gCr THEN 1 ELSE 0 END, NULL;
BEGIN TRY EXEC dbo.usp_RegisterStudent @reg, @ts, @o10, 1; INSERT #r VALUES ('V114', N'BEST: prerequisite satisfied by the passing attempt', 1, NULL); END TRY
BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; INSERT #r VALUES ('V114', N'BEST: prerequisite satisfied by the passing attempt', 0, ERROR_MESSAGE()); END CATCH

/* ALL: every attempt in the GPA, the course passed once */
DELETE @pv; INSERT @pv EXEC dbo.usp_PreviewRepeatPolicyChange @admin, 'ALL';
SET @n = (SELECT affected_students FROM @pv);
EXEC dbo.usp_SetSystemSetting @admin, 'repeat_policy', N'ALL', @n;
INSERT #r SELECT 'V115', N'ALL: both attempts counted in the GPA, the course passed and credited once',
       CASE WHEN (SELECT COUNT(*) FROM dbo.fn_CountedAttempts(@ts, (SELECT TOP 1 semester_id FROM dbo.Semesters ORDER BY start_date DESC), 'ALL') WHERE course_id = @k9) = 2
             AND EXISTS (SELECT 1 FROM dbo.fn_PassedCourses(@ts) WHERE course_id = @k9)
             AND (SELECT completed_credits FROM dbo.vw_GraduationReview WHERE student_id = @ts) = 6 THEN 1 ELSE 0 END, NULL;
DELETE @pv; INSERT @pv EXEC dbo.usp_PreviewRepeatPolicyChange @admin, @pol;
SET @n = (SELECT affected_students FROM @pv);
EXEC dbo.usp_SetSystemSetting @admin, 'repeat_policy', @pol, @n;
INSERT #r SELECT 'V116', N'Repeat policy restored', CASE WHEN dbo.fn_RepeatPolicy() = @pol THEN 1 ELSE 0 END, NULL;
GO
/* ---------------------------------------------------------------- v2.2 regression: sign-in lockout under concurrency, pending transcript uniqueness */
DECLARE @admin INT = (SELECT user_id FROM dbo.Users WHERE username = 'admin');
DECLARE @z INT = (SELECT user_id FROM dbo.Users WHERE username = 'zkoc');
DECLARE @max INT = dbo.fn_SettingInt('max_failed_logins', 5), @i INT = 0;
DECLARE @lk TABLE (locked_until DATETIME2);
EXEC dbo.usp_UnlockUser @admin, @z;
-- @max attempts in flight at the same time (reserved, password not checked yet): the next one must be refused
WHILE @i < @max BEGIN INSERT @lk EXEC dbo.usp_BeginLoginAttempt @z; SET @i += 1; END
INSERT #r SELECT 'V117', N'Up to max_failed_logins attempts may be in progress', CASE WHEN NOT EXISTS (SELECT 1 FROM @lk WHERE locked_until IS NOT NULL) THEN 1 ELSE 0 END, NULL;
DELETE @lk; INSERT @lk EXEC dbo.usp_BeginLoginAttempt @z;
INSERT #r SELECT 'V118', N'A parallel attempt beyond the limit is refused and locks the account',
       CASE WHEN (SELECT locked_until FROM @lk) > SYSUTCDATETIME() AND (SELECT locked_until FROM dbo.Users WHERE user_id = @z) > SYSUTCDATETIME() THEN 1 ELSE 0 END, NULL;
EXEC dbo.usp_RecordLoginAttempt N'zkoc', @z, 0, '127.0.0.1', 'LockedOut', 1;
INSERT #r SELECT 'V119', N'A refused attempt does not change the counter', CASE WHEN (SELECT failed_login_count FROM dbo.Users WHERE user_id = @z) = 0 THEN 1 ELSE 0 END, NULL;
-- sequential app path: max reserved bad passwords lock the account
EXEC dbo.usp_UnlockUser @admin, @z; SET @i = 0;
WHILE @i < @max BEGIN DELETE @lk; INSERT @lk EXEC dbo.usp_BeginLoginAttempt @z; EXEC dbo.usp_RecordLoginAttempt N'zkoc', @z, 0, '127.0.0.1', 'BadPassword', 1; SET @i += 1; END
INSERT #r SELECT 'V120', N'max_failed_logins wrong passwords lock the account (web app path)', CASE WHEN (SELECT locked_until FROM dbo.Users WHERE user_id = @z) > SYSUTCDATETIME() THEN 1 ELSE 0 END, NULL;
-- a success resets the counter
EXEC dbo.usp_UnlockUser @admin, @z;
DELETE @lk; INSERT @lk EXEC dbo.usp_BeginLoginAttempt @z; EXEC dbo.usp_RecordLoginAttempt N'zkoc', @z, 0, '127.0.0.1', 'BadPassword', 1;
DELETE @lk; INSERT @lk EXEC dbo.usp_BeginLoginAttempt @z; EXEC dbo.usp_RecordLoginAttempt N'zkoc', @z, 1, '127.0.0.1', 'Success', 1;
INSERT #r SELECT 'V121', N'A successful sign-in clears the counter', CASE WHEN (SELECT failed_login_count FROM dbo.Users WHERE user_id = @z) = 0 AND (SELECT locked_until FROM dbo.Users WHERE user_id = @z) IS NULL THEN 1 ELSE 0 END, NULL;
-- at most one pending transcript request per student, even for writes that bypass the procedure's check
DECLARE @tu INT = (SELECT user_id FROM dbo.Users WHERE username = 'rt.student'), @ts INT, @tr INT;
SET @ts = (SELECT student_id FROM dbo.Students WHERE user_id = @tu);
EXEC dbo.usp_RequestOfficialTranscript @tu, N'Pending one', @tr OUTPUT;
BEGIN TRY INSERT dbo.Transcript_Requests(student_id, purpose) VALUES (@ts, N'Duplicate'); INSERT #r VALUES ('V122', N'A second pending transcript request cannot exist', 0, N'insert succeeded'); END TRY
BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; INSERT #r VALUES ('V122', N'A second pending transcript request cannot exist', CASE WHEN ERROR_NUMBER() IN (2601, 2627) THEN 1 ELSE 0 END, ERROR_MESSAGE()); END CATCH
DECLARE @s NVARCHAR(MAX) = CONCAT(N'DECLARE @x INT; EXEC dbo.usp_RequestOfficialTranscript ', @tu, N', N''Again'', @x OUTPUT;');
EXEC #expect_error 'V123', N'The procedure refuses a second pending request', @s, 50452;
GO
SELECT id, CASE ok WHEN 1 THEN 'PASS' ELSE 'FAIL' END AS result, descr, detail FROM #r ORDER BY id;
DECLARE @failed INT = (SELECT COUNT(*) FROM #r WHERE ok = 0), @total INT = (SELECT COUNT(*) FROM #r);
IF @failed > 0 RAISERROR(N'13_v2_tests.sql: %d of %d checks FAILED', 16, 1, @failed, @total);
ELSE PRINT CONCAT(N'13_v2_tests.sql: all ', @total, N' checks passed');
GO
