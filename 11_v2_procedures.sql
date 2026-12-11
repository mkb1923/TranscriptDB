/* 11_v2_procedures.sql - TranscriptDB v2 business logic. Idempotent (CREATE OR ALTER). Run after 10_v2_schema.sql.
   Every procedure authorizes @actor_user_id itself (decision D4), so role separation holds even if the web layer
   were bypassed. Error numbers 504xx are new; legacy numbers are unchanged.
   Behaviour changes to legacy objects (documented in README "v2 fixes"):
   - fn_CanViewStudent: Administrators no longer read individual academic records (Student self or Registrar only).
   - usp_TargetGpa: personal tool, the student themself only.
   - usp_RegisterStudent: when registration_requires_approval = 1 a student must submit a request (Registrar decides).
   - usp_GraduateStudent: graduation now requires credits, minimum CGPA, no in-progress course, all required courses.
   - usp_RecordAttendance: attendance cannot be recorded for a future session.
   - usp_SetSystemSetting: validates the v2 settings. */
USE TranscriptDB;
GO
SET QUOTED_IDENTIFIER ON; SET ANSI_NULLS ON;
GO
/* ====================================================================== helpers */
CREATE OR ALTER FUNCTION dbo.fn_SettingInt(@key VARCHAR(100), @default INT) RETURNS INT
AS BEGIN
    RETURN ISNULL((SELECT TRY_CAST(setting_value AS INT) FROM dbo.System_Settings WHERE setting_key = @key), @default);
END;
GO
CREATE OR ALTER FUNCTION dbo.fn_SettingDecimal(@key VARCHAR(100), @default DECIMAL(10,4)) RETURNS DECIMAL(10,4)
AS BEGIN
    RETURN ISNULL((SELECT TRY_CAST(setting_value AS DECIMAL(10,4)) FROM dbo.System_Settings WHERE setting_key = @key), @default);
END;
GO
/* Current semester: explicit setting, else the semester containing today, else the latest one that has started. */
CREATE OR ALTER FUNCTION dbo.fn_CurrentSemesterId() RETURNS INT
AS BEGIN
    DECLARE @s INT = dbo.fn_SettingInt('current_semester_id', 0);
    IF @s > 0 AND EXISTS (SELECT 1 FROM dbo.Semesters WHERE semester_id = @s) RETURN @s;
    DECLARE @today DATE = CAST(SYSUTCDATETIME() AS DATE);
    SET @s = (SELECT TOP 1 semester_id FROM dbo.Semesters WHERE @today BETWEEN start_date AND end_date ORDER BY start_date DESC);
    IF @s IS NULL SET @s = (SELECT TOP 1 semester_id FROM dbo.Semesters WHERE start_date <= @today ORDER BY start_date DESC);
    RETURN @s;
END;
GO
CREATE OR ALTER FUNCTION dbo.fn_StudentIdOfUser(@user_id INT) RETURNS INT
AS BEGIN
    RETURN (SELECT s.student_id FROM dbo.Students s JOIN dbo.Users u ON u.user_id = s.user_id
            WHERE s.user_id = @user_id AND u.account_status = 'Active' AND dbo.fn_HasRole(@user_id, N'Student') = 1);
END;
GO
/* FIX (role separation): the Administrator manages the system, not individual academic records. */
CREATE OR ALTER FUNCTION dbo.fn_CanViewStudent(@actor_user_id INT, @student_id INT) RETURNS BIT
AS BEGIN
    RETURN CASE WHEN dbo.fn_HasRole(@actor_user_id, N'Registrar') = 1
                  OR EXISTS (SELECT 1 FROM dbo.Students s JOIN dbo.Users u ON u.user_id = s.user_id
                             WHERE s.student_id = @student_id AND s.user_id = @actor_user_id AND u.account_status = 'Active')
                THEN 1 ELSE 0 END;
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_Notify @user_id INT, @category VARCHAR(15), @key VARCHAR(60), @arg1 NVARCHAR(150) = NULL, @arg2 NVARCHAR(150) = NULL AS
BEGIN
    SET NOCOUNT ON;
    IF @user_id IS NOT NULL
        INSERT dbo.Notifications(user_id, category, message_key, arg1, arg2) VALUES (@user_id, @category, @key, @arg1, @arg2);
END;
GO
/* Offerings whose weekly slots overlap @offering_id among the student's Registered enrollments (+ Pending requests). */
CREATE OR ALTER FUNCTION dbo.fn_ScheduleConflicts(@student_id INT, @offering_id INT, @include_pending BIT)
RETURNS TABLE AS RETURN
SELECT DISTINCT c.course_code
FROM dbo.Offering_Schedule a
JOIN dbo.Course_Offerings ot ON ot.offering_id = a.offering_id
JOIN (SELECT e.offering_id FROM dbo.Enrollments e WHERE e.student_id = @student_id AND e.enrollment_status = 'Registered'
      UNION SELECT r.offering_id FROM dbo.Registration_Requests r
      WHERE @include_pending = 1 AND r.student_id = @student_id AND r.request_status = 'Pending') mine ON 1 = 1
JOIN dbo.Course_Offerings om ON om.offering_id = mine.offering_id AND om.semester_id = ot.semester_id AND om.offering_id <> ot.offering_id
JOIN dbo.Offering_Schedule b ON b.offering_id = om.offering_id AND b.day_of_week = a.day_of_week
                            AND b.start_time < a.end_time AND a.start_time < b.end_time
JOIN dbo.Courses c ON c.course_id = om.course_id
WHERE a.offering_id = @offering_id;
GO
/* ====================================================================== repeat policy (v2.2)
   One rule for GPA, prerequisites, earned credits and graduation: the attempts counted by the configured policy.
     LATEST: only the most recent completed attempt counts. A course is passed only if that attempt passed
             (passing then failing a retake = not passed; credits and prerequisite are lost).
     BEST:   the best completed attempt counts; a course is passed if any attempt passed.
     ALL:    every completed attempt counts in the GPA; a course is passed if any attempt passed; credits once.
   Earned credits for graduation: passed courses that are in the student's program curriculum (Required or Elective
   in Program_Courses), each once (largest credits_at_offering among its counted passing attempts). */
CREATE OR ALTER FUNCTION dbo.fn_PassedCoursesBy(@student_id INT, @policy VARCHAR(10))
RETURNS TABLE AS RETURN
SELECT ca.course_id, MAX(ca.credits_at_offering) AS credits
FROM dbo.fn_CountedAttempts(@student_id, (SELECT TOP 1 semester_id FROM dbo.Semesters ORDER BY start_date DESC, semester_id DESC), @policy) ca
JOIN dbo.vw_CompletedAttempts a ON a.enrollment_id = ca.enrollment_id
WHERE a.is_passing = 1
GROUP BY ca.course_id;
GO
CREATE OR ALTER FUNCTION dbo.fn_PassedCourses(@student_id INT)
RETURNS TABLE AS RETURN
SELECT course_id FROM dbo.fn_PassedCoursesBy(@student_id, dbo.fn_RepeatPolicy());
GO
CREATE OR ALTER VIEW dbo.vw_GraduationReview AS
SELECT s.student_id, s.student_number, s.first_name, s.last_name, s.academic_status,
       p.program_code, p.required_credits,
       ISNULL(pc.completed_credits, 0) AS completed_credits,
       cg.cumulative_gpa,
       ISNULL(ip.in_progress_enrollments, 0) AS in_progress_enrollments
FROM dbo.Students s
JOIN dbo.Programs p ON p.program_id = s.program_id
OUTER APPLY (SELECT SUM(x.credits) AS completed_credits FROM dbo.fn_PassedCoursesBy(s.student_id, dbo.fn_RepeatPolicy()) x
             WHERE EXISTS (SELECT 1 FROM dbo.Program_Courses c WHERE c.program_id = s.program_id AND c.course_id = x.course_id)) pc
OUTER APPLY (SELECT cumulative_gpa FROM dbo.fn_CumulativeAt(s.student_id,
                  (SELECT TOP 1 semester_id FROM dbo.Semesters ORDER BY start_date DESC, semester_id DESC),
                  dbo.fn_RepeatPolicy())) cg
OUTER APPLY (SELECT COUNT(*) AS in_progress_enrollments FROM dbo.Enrollments e
             WHERE e.student_id = s.student_id AND e.enrollment_status = 'Registered') ip;
GO
/* Students whose academic results would change under @new_policy (CGPA, counted credits or passed courses). */
CREATE OR ALTER FUNCTION dbo.fn_RepeatPolicyImpact(@new_policy VARCHAR(10))
RETURNS TABLE AS RETURN
SELECT s.student_id, s.academic_status
FROM dbo.Students s
CROSS APPLY dbo.fn_CumulativeAt(s.student_id, (SELECT TOP 1 semester_id FROM dbo.Semesters ORDER BY start_date DESC, semester_id DESC), dbo.fn_RepeatPolicy()) cur
CROSS APPLY dbo.fn_CumulativeAt(s.student_id, (SELECT TOP 1 semester_id FROM dbo.Semesters ORDER BY start_date DESC, semester_id DESC), @new_policy) nxt
WHERE ISNULL(cur.cumulative_gpa, -1) <> ISNULL(nxt.cumulative_gpa, -1) OR cur.counted_credits <> nxt.counted_credits
   OR EXISTS (SELECT course_id FROM dbo.fn_PassedCoursesBy(s.student_id, dbo.fn_RepeatPolicy()) EXCEPT SELECT course_id FROM dbo.fn_PassedCoursesBy(s.student_id, @new_policy))
   OR EXISTS (SELECT course_id FROM dbo.fn_PassedCoursesBy(s.student_id, @new_policy) EXCEPT SELECT course_id FROM dbo.fn_PassedCoursesBy(s.student_id, dbo.fn_RepeatPolicy()));
GO
CREATE OR ALTER PROCEDURE dbo.usp_PreviewRepeatPolicyChange @actor_user_id INT, @new_policy VARCHAR(10) AS
BEGIN
    SET NOCOUNT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50100, 'Administrator role required.', 1;
    IF @new_policy NOT IN ('LATEST','BEST','ALL') THROW 50103, 'repeat_policy must be LATEST, BEST or ALL.', 1;
    SELECT dbo.fn_RepeatPolicy() AS current_policy, @new_policy AS new_policy, COUNT(*) AS affected_students,
           SUM(CASE WHEN academic_status = 'Graduated' THEN 1 ELSE 0 END) AS affected_graduates
    FROM dbo.fn_RepeatPolicyImpact(@new_policy);
END;
GO
/* ====================================================================== graduation audit */
CREATE OR ALTER VIEW dbo.vw_GraduationAudit AS
SELECT r.student_id, r.student_number, r.first_name, r.last_name, r.academic_status, s.program_id, r.program_code, p.program_name,
       r.required_credits, r.completed_credits, r.cumulative_gpa, r.in_progress_enrollments,
       CAST(dbo.fn_SettingDecimal('graduation_min_gpa', 2.00) AS DECIMAL(4,2)) AS min_gpa,
       ISNULL(m.missing_required, 0) AS missing_required,
       CASE WHEN r.completed_credits >= r.required_credits
             AND ISNULL(r.cumulative_gpa, 0) >= dbo.fn_SettingDecimal('graduation_min_gpa', 2.00)
             AND r.in_progress_enrollments = 0 AND ISNULL(m.missing_required, 0) = 0 THEN 1 ELSE 0 END AS meets_requirements
FROM dbo.vw_GraduationReview r
JOIN dbo.Students s ON s.student_id = r.student_id
JOIN dbo.Programs p ON p.program_id = s.program_id
OUTER APPLY (SELECT COUNT(*) AS missing_required FROM dbo.Program_Courses pc
             WHERE pc.program_id = s.program_id AND pc.course_category = 'Required'
               AND NOT EXISTS (SELECT 1 FROM dbo.fn_PassedCourses(r.student_id) x WHERE x.course_id = pc.course_id)) m;
GO
/* FIX (v2.1): the whole academic content of an official transcript (header, every attempt, semester and cumulative
   figures, graduation audit) is frozen as JSON when it is issued. The official PDF is rendered only from this snapshot,
   so one verification code always stands for one content. Same columns as usp_GetTranscript / vw_GraduationAudit. */
CREATE OR ALTER FUNCTION dbo.fn_TranscriptSnapshot(@student_id INT) RETURNS NVARCHAR(MAX)
AS BEGIN
    DECLARE @last INT = (SELECT TOP 1 semester_id FROM dbo.vw_SemesterStats WHERE student_id = @student_id ORDER BY semester_start DESC, semester_id DESC);
    RETURN (SELECT
        JSON_QUERY((SELECT s.student_id, s.user_id, s.student_number, s.first_name, s.last_name, s.academic_status, s.date_of_birth,
                   p.program_code, p.program_name, p.required_credits, d.department_name, f.faculty_name,
                   CONCAT(y.year_label, ' ', sm.term_name) AS admission_term
            FROM dbo.Students s JOIN dbo.Programs p ON p.program_id = s.program_id JOIN dbo.Departments d ON d.department_id = p.department_id
            LEFT JOIN dbo.Faculties f ON f.faculty_id = d.faculty_id
            JOIN dbo.Semesters sm ON sm.semester_id = s.admission_semester_id JOIN dbo.Academic_Years y ON y.academic_year_id = sm.academic_year_id
            WHERE s.student_id = @student_id FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES)) AS student,
        JSON_QUERY(ISNULL((SELECT y.year_label, s.term_name, c.course_code, c.course_name, o.credits_at_offering, e.enrollment_status,
                   an.attempt_number, f.final_score, g.letter_grade, g.grade_point, s.start_date AS semester_start
            FROM dbo.Enrollments e
            JOIN dbo.Course_Offerings o ON o.offering_id = e.offering_id JOIN dbo.Courses c ON c.course_id = o.course_id
            JOIN dbo.Semesters s ON s.semester_id = o.semester_id JOIN dbo.Academic_Years y ON y.academic_year_id = s.academic_year_id
            JOIN dbo.vw_AttemptNumbers an ON an.enrollment_id = e.enrollment_id
            LEFT JOIN dbo.Final_Grades f ON f.enrollment_id = e.enrollment_id AND f.is_current = 1
            LEFT JOIN dbo.Grade_Scales g ON g.grade_scale_id = f.grade_scale_id
            WHERE e.student_id = @student_id ORDER BY s.start_date, o.semester_id, c.course_code
            FOR JSON PATH, INCLUDE_NULL_VALUES), N'[]')) AS courses,
        JSON_QUERY(ISNULL((SELECT year_label, term_name, credits, semester_average, semester_gpa FROM dbo.vw_SemesterStats
            WHERE student_id = @student_id ORDER BY semester_start, semester_id FOR JSON PATH, INCLUDE_NULL_VALUES), N'[]')) AS semesters,
        JSON_QUERY((SELECT dbo.fn_RepeatPolicy() AS repeat_policy, counted_credits, quality_points, cumulative_gpa
            FROM dbo.fn_CumulativeAt(@student_id, @last, dbo.fn_RepeatPolicy()) FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES)) AS cumulative,
        JSON_QUERY((SELECT student_id, student_number, first_name, last_name, academic_status, program_code, program_name, required_credits,
                   completed_credits, cumulative_gpa, in_progress_enrollments, min_gpa, missing_required, CAST(meets_requirements AS BIT) AS meets_requirements
            FROM dbo.vw_GraduationAudit WHERE student_id = @student_id FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES)) AS graduation
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES);
END;
GO
/* FIX (business rule): graduation is checked against the program's requirements, not only chronology. */
CREATE OR ALTER PROCEDURE dbo.usp_GraduateStudent @actor_user_id INT, @student_id INT, @graduation_semester_id INT AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Registrar') = 0 THROW 50090, 'Registrar role required.', 1;
    BEGIN TRY
        BEGIN TRAN;
        DECLARE @status VARCHAR(12), @adm_start DATE, @user INT;
        SELECT @status = s.academic_status, @adm_start = a.start_date, @user = s.user_id
        FROM dbo.Students s WITH (UPDLOCK) JOIN dbo.Semesters a ON a.semester_id = s.admission_semester_id WHERE s.student_id = @student_id;
        IF @status IS NULL THROW 50091, 'Student not found.', 1;
        IF @status <> 'Active' THROW 50092, 'Only an Active student can be graduated.', 1;
        DECLARE @grad_start DATE = (SELECT start_date FROM dbo.Semesters WHERE semester_id = @graduation_semester_id);
        IF @grad_start IS NULL THROW 50093, 'Graduation semester not found.', 1;
        IF @grad_start < @adm_start THROW 50094, 'Graduation semester precedes admission semester.', 1;
        -- FIX (v2.1): requirements are met only once the last graded course is completed, so the graduation term
        -- cannot be earlier than the latest semester with a completed enrollment.
        IF EXISTS (SELECT 1 FROM dbo.Enrollments e JOIN dbo.Course_Offerings o ON o.offering_id = e.offering_id
                   JOIN dbo.Semesters sm ON sm.semester_id = o.semester_id
                   WHERE e.student_id = @student_id AND e.enrollment_status = 'Completed' AND sm.start_date > @grad_start)
            THROW 50095, 'Graduation semester precedes the completion of the student''s coursework.', 1;
        DECLARE @cc DECIMAL(6,1), @rc DECIMAL(6,1), @g DECIMAL(4,2), @ip INT, @miss INT, @min DECIMAL(4,2);
        SELECT @cc = completed_credits, @rc = required_credits, @g = cumulative_gpa, @ip = in_progress_enrollments,
               @miss = missing_required, @min = min_gpa FROM dbo.vw_GraduationAudit WHERE student_id = @student_id;
        IF @cc < @rc THROW 50410, 'Graduation requirement not met: completed credits are below the program requirement.', 1;
        IF ISNULL(@g, 0) < @min THROW 50411, 'Graduation requirement not met: cumulative GPA is below the minimum.', 1;
        IF @ip > 0 THROW 50412, 'Graduation requirement not met: the student has courses in progress.', 1;
        IF @miss > 0 THROW 50414, 'Graduation requirement not met: required curriculum courses are missing.', 1;
        UPDATE dbo.Students SET academic_status = 'Graduated', graduation_semester_id = @graduation_semester_id WHERE student_id = @student_id;
        -- v2.2: the achievements at graduation are kept as a permanent record (later policy/grade changes do not alter it)
        INSERT dbo.Graduation_Records(student_id, graduation_semester_id, graduated_by_user_id, program_id, required_credits, completed_credits,
                                      cumulative_gpa, min_gpa, repeat_policy, transcript_json)
        SELECT @student_id, @graduation_semester_id, @actor_user_id, program_id, @rc, @cc, @g, @min, dbo.fn_RepeatPolicy(), dbo.fn_TranscriptSnapshot(@student_id)
        FROM dbo.Students WHERE student_id = @student_id;
        EXEC dbo.usp_Notify @user, 'Graduation', 'N_Graduated', NULL, NULL;
        COMMIT;
    END TRY
    BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; THROW; END CATCH
END;
GO
/* ====================================================================== personal tools (student only) */
CREATE OR ALTER PROCEDURE dbo.usp_TargetGpa
    @actor_user_id INT, @student_id INT, @target DECIMAL(4,2), @new_credits DECIMAL(6,1) = 0, @repeat_course_ids NVARCHAR(MAX) = NULL AS
BEGIN
    SET NOCOUNT ON;
    IF ISNULL(dbo.fn_StudentIdOfUser(@actor_user_id), -1) <> @student_id THROW 50230, 'Not permitted: the target-GPA tool is personal to the student.', 1;
    IF @target IS NULL OR @target < 0 OR @target > 4 THROW 50231, 'Target GPA must be between 0.00 and 4.00.', 1;
    IF @new_credits < 0 THROW 50232, 'Credits cannot be negative.', 1;
    DECLARE @policy VARCHAR(10) = dbo.fn_RepeatPolicy();
    DECLARE @last INT = (SELECT TOP 1 semester_id FROM dbo.Semesters ORDER BY start_date DESC, semester_id DESC);
    DECLARE @C DECIMAL(10,2), @P DECIMAL(10,2);
    SELECT @C = counted_credits, @P = quality_points FROM dbo.fn_CumulativeAt(@student_id, @last, @policy);
    DECLARE @rep TABLE (course_id INT PRIMARY KEY);
    IF @repeat_course_ids IS NOT NULL
    BEGIN
        -- FIX (v2.1): every id must be a number and a course with a graded attempt in the student's own history
        IF EXISTS (SELECT 1 FROM STRING_SPLIT(@repeat_course_ids, ',') WHERE LEN(LTRIM(RTRIM(value))) > 0 AND TRY_CAST(value AS INT) IS NULL)
            THROW 50233, 'A repeated course must come from the student''s academic history.', 1;
        INSERT @rep SELECT DISTINCT TRY_CAST(value AS INT) FROM STRING_SPLIT(@repeat_course_ids, ',') WHERE TRY_CAST(value AS INT) IS NOT NULL;
        IF EXISTS (SELECT 1 FROM @rep r WHERE NOT EXISTS (SELECT 1 FROM dbo.fn_CountedAttempts(@student_id, @last, 'ALL') ca WHERE ca.course_id = r.course_id))
            THROW 50233, 'A repeated course must come from the student''s academic history.', 1;
    END
    DECLARE @repCred DECIMAL(10,2) = ISNULL((SELECT SUM(c.credits) FROM dbo.Courses c JOIN @rep r ON r.course_id = c.course_id), 0);
    DECLARE @R DECIMAL(10,2) = ISNULL((SELECT SUM(ca.credits_at_offering) FROM dbo.fn_CountedAttempts(@student_id, @last, @policy) ca JOIN @rep r ON r.course_id = ca.course_id), 0);
    DECLARE @Q DECIMAL(10,2) = ISNULL((SELECT SUM(ca.grade_point * ca.credits_at_offering) FROM dbo.fn_CountedAttempts(@student_id, @last, @policy) ca JOIN @rep r ON r.course_id = ca.course_id), 0);
    DECLARE @N DECIMAL(10,2) = @new_credits + @repCred;
    DECLARE @sc TABLE (scenario VARCHAR(25), removed_credits DECIMAL(10,2), removed_points DECIMAL(10,2));
    IF @policy = 'ALL' INSERT @sc VALUES ('ALL', 0, 0);
    ELSE IF @policy = 'LATEST' INSERT @sc VALUES ('LATEST_REPLACE', @R, @Q);
    ELSE INSERT @sc VALUES ('BEST_REPLACE_IF_IMPROVED', @R, @Q), ('BEST_NO_REPLACEMENT', 0, 0);
    SELECT @policy AS repeat_policy, @C AS counted_credits, @P AS quality_points, s.scenario, @N AS incoming_credits,
           CAST((@target * (@C - s.removed_credits + @N) - (@P - s.removed_points)) / NULLIF(@N, 0) AS DECIMAL(8,4)) AS required_incoming_gpa,
           CASE WHEN @N = 0 THEN CASE WHEN @P / NULLIF(@C, 0) >= @target THEN 'Target already met' ELSE 'Target not met; no incoming credits' END
                WHEN (@target * (@C - s.removed_credits + @N) - (@P - s.removed_points)) / @N > 4.00 THEN 'Unreachable (> 4.00)'
                WHEN (@target * (@C - s.removed_credits + @N) - (@P - s.removed_points)) / @N <= 0 THEN 'No additional positive grade-point requirement'
                ELSE 'Reachable' END AS feasibility
    FROM @sc s;
END;
GO
/* ====================================================================== registration */
/* Serializes every registration operation of ONE student (direct registration, request, approval), so that two
   concurrent calls cannot both pass the credit-limit / timetable checks. Must run inside the caller's transaction. */
CREATE OR ALTER PROCEDURE dbo.usp_LockStudentRegistration @student_id INT AS
BEGIN
    SET NOCOUNT ON;
    IF @@TRANCOUNT = 0 THROW 50432, 'usp_LockStudentRegistration must run inside a transaction.', 1;
    DECLARE @res NVARCHAR(64) = CONCAT(N'TranscriptDB.registration.student.', @student_id), @rc INT;
    EXEC @rc = sys.sp_getapplock @Resource = @res, @LockMode = 'Exclusive', @LockOwner = 'Transaction', @LockTimeout = 15000;
    IF @rc < 0 THROW 50431, 'Another registration of this student is in progress; try again.', 1;
END;
GO
/* FIX: with approval switched on, a student cannot bypass the Registrar by registering directly.
   FIX (v2.1): every registration path (student, Registrar, request approval, automatic request) ends here, so the
   academic limits are enforced in one place: prerequisites, the same course in progress in another semester,
   timetable clashes with registered courses and the semester credit limit (current Registered load). A Registrar may
   override only the registration window, never these limits. The student-level lock serializes concurrent calls. */
CREATE OR ALTER PROCEDURE dbo.usp_RegisterStudent @actor_user_id INT, @student_id INT, @offering_id INT,
    @override_window BIT = 0 AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @stu_user INT = (SELECT user_id FROM dbo.Students WHERE student_id = @student_id);
    IF @stu_user IS NULL THROW 50040, 'Student not found.', 1;
    DECLARE @is_reg BIT = dbo.fn_HasRole(@actor_user_id, N'Registrar');
    IF NOT (@is_reg = 1 OR (@actor_user_id = @stu_user AND dbo.fn_HasRole(@actor_user_id, N'Student') = 1))
        THROW 50041, 'Only the student or a Registrar may register.', 1;
    IF @override_window = 1 AND @is_reg = 0 THROW 50042, 'Only a Registrar may override the registration window.', 1;
    IF @is_reg = 0 AND dbo.fn_SettingInt('registration_requires_approval', 0) = 1 AND ISNULL(CAST(SESSION_CONTEXT(N'v2_request_path') AS INT), 0) = 0
        THROW 50053, 'Registration requires Registrar approval; submit a registration request.', 1;
    BEGIN TRY
        BEGIN TRAN;
        EXEC dbo.usp_LockStudentRegistration @student_id;
        DECLARE @course_id INT, @semester_id INT, @status VARCHAR(10), @cap INT, @opens DATETIME2, @closes DATETIME2, @credits DECIMAL(6,1);
        SELECT @course_id = course_id, @semester_id = semester_id, @status = offering_status, @cap = capacity,
               @opens = registration_opens_at, @closes = registration_closes_at, @credits = credits_at_offering
        FROM dbo.Course_Offerings WITH (UPDLOCK, HOLDLOCK) WHERE offering_id = @offering_id;
        IF @course_id IS NULL THROW 50043, 'Offering not found.', 1;
        IF NOT EXISTS (SELECT 1 FROM dbo.Students WHERE student_id = @student_id AND academic_status = 'Active')
            THROW 50044, 'Student must be Active.', 1;
        IF NOT EXISTS (SELECT 1 FROM dbo.Courses WHERE course_id = @course_id AND is_active = 1)
            THROW 50045, 'Course is not active.', 1;
        IF NOT EXISTS (SELECT 1 FROM dbo.Semesters WHERE semester_id = @semester_id AND is_active = 1)
            THROW 50046, 'Semester is not active.', 1;
        IF @status <> 'Open' THROW 50047, 'Offering is not Open.', 1;
        IF @override_window = 0 AND SYSUTCDATETIME() NOT BETWEEN @opens AND @closes
            THROW 50048, 'Outside the registration window.', 1;
        IF EXISTS (SELECT 1 FROM dbo.Enrollments e JOIN dbo.Course_Offerings o ON o.offering_id = e.offering_id
                   WHERE e.student_id = @student_id AND o.course_id = @course_id AND o.semester_id = @semester_id
                     AND e.enrollment_status <> 'Dropped' AND e.offering_id <> @offering_id)
            THROW 50049, 'Already enrolled in another section of this course this semester (A9).', 1;
        DECLARE @existing INT, @existing_status VARCHAR(10);
        SELECT @existing = enrollment_id, @existing_status = enrollment_status FROM dbo.Enrollments WHERE student_id = @student_id AND offering_id = @offering_id;
        IF @existing IS NOT NULL AND @existing_status <> 'Dropped' THROW 50050, 'Already enrolled in this offering.', 1;
        IF @cap IS NOT NULL AND (SELECT COUNT(*) FROM dbo.Enrollments WHERE offering_id = @offering_id AND enrollment_status <> 'Dropped') >= @cap
            THROW 50051, 'Offering is full.', 1;
        IF EXISTS (SELECT 1 FROM dbo.Course_Prerequisites cp
                   WHERE cp.course_id = @course_id
                     AND NOT EXISTS (SELECT 1 FROM dbo.fn_PassedCourses(@student_id) p WHERE p.course_id = cp.prerequisite_course_id))
            THROW 50052, 'Direct prerequisites not satisfied.', 1;
        IF EXISTS (SELECT 1 FROM dbo.Enrollments e JOIN dbo.Course_Offerings o ON o.offering_id = e.offering_id
                   WHERE e.student_id = @student_id AND o.course_id = @course_id AND o.semester_id <> @semester_id AND e.enrollment_status = 'Registered')
            THROW 50422, 'The course is already in progress in another semester.', 1;
        DECLARE @conf NVARCHAR(400) = (SELECT STRING_AGG(course_code, ', ') FROM dbo.fn_ScheduleConflicts(@student_id, @offering_id, 0));
        IF @conf IS NOT NULL BEGIN DECLARE @m1 NVARCHAR(500) = CONCAT(N'Timetable conflict with: ', @conf); THROW 50423, @m1, 1; END
        DECLARE @load DECIMAL(8,1) = ISNULL((SELECT SUM(o.credits_at_offering) FROM dbo.Enrollments e
              JOIN dbo.Course_Offerings o ON o.offering_id = e.offering_id
              WHERE e.student_id = @student_id AND e.enrollment_status = 'Registered' AND o.semester_id = @semester_id AND o.offering_id <> @offering_id), 0);
        IF @load + @credits > dbo.fn_SettingDecimal('max_semester_credits', 42)
            THROW 50424, 'Semester credit limit exceeded.', 1;
        IF @existing IS NULL
            INSERT dbo.Enrollments(student_id, offering_id, enrollment_status) VALUES (@student_id, @offering_id, 'Registered');
        ELSE
            UPDATE dbo.Enrollments SET enrollment_status = 'Registered', enrolled_at = SYSUTCDATETIME() WHERE enrollment_id = @existing;
        COMMIT;
    END TRY
    BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; THROW; END CATCH
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_RequestRegistration @actor_user_id INT, @offering_id INT, @request_id INT OUTPUT AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @student_id INT = dbo.fn_StudentIdOfUser(@actor_user_id);
    IF @student_id IS NULL THROW 50420, 'Only an active student account can request registration.', 1;
    BEGIN TRY
        BEGIN TRAN;
        EXEC dbo.usp_LockStudentRegistration @student_id;
        DECLARE @course_id INT, @semester_id INT, @status VARCHAR(10), @cap INT, @opens DATETIME2, @closes DATETIME2, @credits DECIMAL(6,1);
        SELECT @course_id = course_id, @semester_id = semester_id, @status = offering_status, @cap = capacity,
               @opens = registration_opens_at, @closes = registration_closes_at, @credits = credits_at_offering
        FROM dbo.Course_Offerings WITH (UPDLOCK, HOLDLOCK) WHERE offering_id = @offering_id;
        IF @course_id IS NULL THROW 50043, 'Offering not found.', 1;
        IF NOT EXISTS (SELECT 1 FROM dbo.Students WHERE student_id = @student_id AND academic_status = 'Active') THROW 50044, 'Student must be Active.', 1;
        IF @status <> 'Open' THROW 50047, 'Offering is not Open.', 1;
        IF SYSUTCDATETIME() NOT BETWEEN @opens AND @closes THROW 50048, 'Outside the registration window.', 1;
        IF NOT EXISTS (SELECT 1 FROM dbo.Courses WHERE course_id = @course_id AND is_active = 1) THROW 50045, 'Course is not active.', 1;
        IF NOT EXISTS (SELECT 1 FROM dbo.Semesters WHERE semester_id = @semester_id AND is_active = 1) THROW 50046, 'Semester is not active.', 1;
        IF EXISTS (SELECT 1 FROM dbo.Enrollments e JOIN dbo.Course_Offerings o ON o.offering_id = e.offering_id
                   WHERE e.student_id = @student_id AND o.course_id = @course_id AND o.semester_id = @semester_id AND e.enrollment_status <> 'Dropped')
            THROW 50049, 'Already enrolled in this course this semester.', 1;
        IF EXISTS (SELECT 1 FROM dbo.Registration_Requests r JOIN dbo.Course_Offerings o ON o.offering_id = r.offering_id
                   WHERE r.student_id = @student_id AND r.request_status = 'Pending' AND o.course_id = @course_id AND o.semester_id = @semester_id)
            THROW 50421, 'A pending request for this course already exists.', 1;
        IF EXISTS (SELECT 1 FROM dbo.Enrollments e JOIN dbo.Course_Offerings o ON o.offering_id = e.offering_id
                   WHERE e.student_id = @student_id AND o.course_id = @course_id AND e.enrollment_status = 'Registered')
            THROW 50422, 'The course is already in progress in another semester.', 1;
        IF @cap IS NOT NULL AND (SELECT COUNT(*) FROM dbo.Enrollments WHERE offering_id = @offering_id AND enrollment_status <> 'Dropped') >= @cap
            THROW 50051, 'Offering is full.', 1;
        IF EXISTS (SELECT 1 FROM dbo.Course_Prerequisites cp WHERE cp.course_id = @course_id
                     AND NOT EXISTS (SELECT 1 FROM dbo.fn_PassedCourses(@student_id) p WHERE p.course_id = cp.prerequisite_course_id))
            THROW 50052, 'Direct prerequisites not satisfied.', 1;
        DECLARE @conf NVARCHAR(400) = (SELECT STRING_AGG(course_code, ', ') FROM dbo.fn_ScheduleConflicts(@student_id, @offering_id, 1));
        IF @conf IS NOT NULL BEGIN DECLARE @m1 NVARCHAR(500) = CONCAT(N'Timetable conflict with: ', @conf); THROW 50423, @m1, 1; END
        DECLARE @load DECIMAL(8,1) = ISNULL((SELECT SUM(o.credits_at_offering) FROM dbo.Course_Offerings o
              WHERE o.semester_id = @semester_id AND (o.offering_id IN (SELECT offering_id FROM dbo.Enrollments WHERE student_id = @student_id AND enrollment_status = 'Registered')
                 OR o.offering_id IN (SELECT offering_id FROM dbo.Registration_Requests WHERE student_id = @student_id AND request_status = 'Pending'))), 0);
        IF @load + @credits > dbo.fn_SettingDecimal('max_semester_credits', 42)
            THROW 50424, 'Semester credit limit exceeded.', 1;
        IF dbo.fn_SettingInt('registration_requires_approval', 0) = 1
        BEGIN
            INSERT dbo.Registration_Requests(student_id, offering_id) VALUES (@student_id, @offering_id);
            SET @request_id = SCOPE_IDENTITY();
        END
        ELSE
        BEGIN
            EXEC sys.sp_set_session_context @key = N'v2_request_path', @value = 1;
            EXEC dbo.usp_RegisterStudent @actor_user_id, @student_id, @offering_id, 0;
            EXEC sys.sp_set_session_context @key = N'v2_request_path', @value = 0;
            INSERT dbo.Registration_Requests(student_id, offering_id, request_status, decided_by_user_id, decided_at, decision_note, enrollment_id)
            SELECT @student_id, @offering_id, 'Approved', @actor_user_id, SYSUTCDATETIME(), N'Automatic (approval not required)', enrollment_id
            FROM dbo.Enrollments WHERE student_id = @student_id AND offering_id = @offering_id;
            SET @request_id = SCOPE_IDENTITY();
        END
        COMMIT;
    END TRY
    BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; THROW; END CATCH
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_CancelRegistrationRequest @actor_user_id INT, @request_id INT AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    UPDATE r SET request_status = 'Cancelled', decided_at = SYSUTCDATETIME(), decided_by_user_id = @actor_user_id
    FROM dbo.Registration_Requests r
    WHERE r.request_id = @request_id AND r.request_status = 'Pending' AND r.student_id = dbo.fn_StudentIdOfUser(@actor_user_id);
    IF @@ROWCOUNT = 0 THROW 50425, 'Pending request not found.', 1;
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_DecideRegistrationRequest @actor_user_id INT, @request_id INT, @decision VARCHAR(10), @decision_note NVARCHAR(255) = NULL AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Registrar') = 0 THROW 50426, 'Registrar role required.', 1;
    IF @decision NOT IN ('Approved','Rejected') THROW 50427, 'Decision must be Approved or Rejected.', 1;
    IF @decision = 'Rejected' AND LEN(LTRIM(RTRIM(ISNULL(@decision_note, N'')))) = 0 THROW 50428, 'A rejection needs a note for the student.', 1;
    BEGIN TRY
        BEGIN TRAN;
        DECLARE @student INT, @offering INT, @status VARCHAR(10);
        SELECT @student = student_id, @offering = offering_id, @status = request_status
        FROM dbo.Registration_Requests WITH (UPDLOCK, HOLDLOCK) WHERE request_id = @request_id;
        IF @status IS NULL THROW 50429, 'Request not found.', 1;
        IF @status <> 'Pending' THROW 50430, 'Request already decided.', 1;
        EXEC dbo.usp_LockStudentRegistration @student;   -- current load / timetable are re-validated by usp_RegisterStudent
        DECLARE @eid INT = NULL;
        IF @decision = 'Approved'
        BEGIN
            DECLARE @conf NVARCHAR(400) = (SELECT STRING_AGG(course_code, ', ') FROM dbo.fn_ScheduleConflicts(@student, @offering, 0));
            IF @conf IS NOT NULL BEGIN DECLARE @m1 NVARCHAR(500) = CONCAT(N'Timetable conflict with: ', @conf); THROW 50423, @m1, 1; END
            EXEC dbo.usp_RegisterStudent @actor_user_id, @student, @offering, 1;   -- window was checked when the request was made
            SET @eid = (SELECT enrollment_id FROM dbo.Enrollments WHERE student_id = @student AND offering_id = @offering);
        END
        UPDATE dbo.Registration_Requests SET request_status = @decision, decided_by_user_id = @actor_user_id, decided_at = SYSUTCDATETIME(),
               decision_note = NULLIF(LTRIM(RTRIM(@decision_note)), N''), enrollment_id = @eid
        WHERE request_id = @request_id;
        DECLARE @u INT = (SELECT user_id FROM dbo.Students WHERE student_id = @student);
        DECLARE @code NVARCHAR(150) = (SELECT c.course_code FROM dbo.Course_Offerings o JOIN dbo.Courses c ON c.course_id = o.course_id WHERE o.offering_id = @offering);
        DECLARE @key VARCHAR(60) = CASE WHEN @decision = 'Approved' THEN 'N_RegApproved' ELSE 'N_RegRejected' END;
        EXEC dbo.usp_Notify @u, 'Registration', @key, @code, @decision_note;
        COMMIT;
    END TRY
    BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; THROW; END CATCH
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_GetRegistrationQueue @actor_user_id INT AS
BEGIN
    SET NOCOUNT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Registrar') = 0 THROW 50426, 'Registrar role required.', 1;
    SELECT r.request_id, r.requested_at, s.student_id, s.student_number, s.first_name, s.last_name, p.program_code,
           c.course_code, c.course_name, o.section_code, o.credits_at_offering, o.capacity, y.year_label, sm.term_name,
           (SELECT COUNT(*) FROM dbo.Enrollments e WHERE e.offering_id = o.offering_id AND e.enrollment_status <> 'Dropped') AS seats_taken,
           (SELECT STRING_AGG(course_code, ', ') FROM dbo.fn_ScheduleConflicts(s.student_id, o.offering_id, 0)) AS conflicts
    FROM dbo.Registration_Requests r
    JOIN dbo.Students s ON s.student_id = r.student_id JOIN dbo.Programs p ON p.program_id = s.program_id
    JOIN dbo.Course_Offerings o ON o.offering_id = r.offering_id JOIN dbo.Courses c ON c.course_id = o.course_id
    JOIN dbo.Semesters sm ON sm.semester_id = o.semester_id JOIN dbo.Academic_Years y ON y.academic_year_id = sm.academic_year_id
    WHERE r.request_status = 'Pending' ORDER BY r.requested_at;
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_GetMyRegistrationRequests @actor_user_id INT AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @sid INT = dbo.fn_StudentIdOfUser(@actor_user_id);
    IF @sid IS NULL THROW 50420, 'Only an active student account can view registration requests.', 1;
    SELECT r.request_id, r.request_status, r.requested_at, r.decided_at, r.decision_note, r.offering_id,
           c.course_code, c.course_name, o.section_code, o.credits_at_offering, y.year_label, sm.term_name
    FROM dbo.Registration_Requests r JOIN dbo.Course_Offerings o ON o.offering_id = r.offering_id
    JOIN dbo.Courses c ON c.course_id = o.course_id JOIN dbo.Semesters sm ON sm.semester_id = o.semester_id
    JOIN dbo.Academic_Years y ON y.academic_year_id = sm.academic_year_id
    WHERE r.student_id = @sid ORDER BY r.request_id DESC;
END;
GO
/* Course selection catalogue for the signed-in student: every Open offering whose window is open, with eligibility. */
CREATE OR ALTER PROCEDURE dbo.usp_GetRegistrationCatalog @actor_user_id INT AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @sid INT = dbo.fn_StudentIdOfUser(@actor_user_id);
    IF @sid IS NULL THROW 50420, 'Only an active student account can view the catalogue.', 1;
    DECLARE @prog INT = (SELECT program_id FROM dbo.Students WHERE student_id = @sid);
    DECLARE @regsem INT = dbo.fn_SettingInt('registration_semester_id', 0);
    SELECT o.offering_id, o.semester_id, y.year_label, sm.term_name, c.course_id, c.course_code, c.course_name, o.section_code,
           o.credits_at_offering, o.capacity, o.registration_opens_at, o.registration_closes_at,
           (SELECT COUNT(*) FROM dbo.Enrollments e WHERE e.offering_id = o.offering_id AND e.enrollment_status <> 'Dropped') AS seats_taken,
           pc.plan_semester, pc.course_category,
           (SELECT STRING_AGG(CONCAT(i.academic_title, N' ', i.first_name, N' ', i.last_name), N', ')
              FROM dbo.Offering_Instructors oi JOIN dbo.Instructors i ON i.instructor_id = oi.instructor_id WHERE oi.offering_id = o.offering_id) AS instructors,
           (SELECT STRING_AGG(CONCAT(os.day_of_week, N'|', CONVERT(CHAR(5), os.start_time, 108), N'|', CONVERT(CHAR(5), os.end_time, 108), N'|', os.room), N';')
              FROM dbo.Offering_Schedule os WHERE os.offering_id = o.offering_id) AS slots,
           (SELECT STRING_AGG(pc2.course_code, ', ') FROM dbo.Course_Prerequisites cp JOIN dbo.Courses pc2 ON pc2.course_id = cp.prerequisite_course_id
              WHERE cp.course_id = c.course_id AND NOT EXISTS (SELECT 1 FROM dbo.fn_PassedCourses(@sid) p WHERE p.course_id = cp.prerequisite_course_id)) AS missing_prereqs,
           CASE WHEN EXISTS (SELECT 1 FROM dbo.fn_PassedCourses(@sid) p WHERE p.course_id = c.course_id) THEN 1 ELSE 0 END AS already_passed,
           (SELECT TOP 1 e.enrollment_status FROM dbo.Enrollments e WHERE e.student_id = @sid AND e.offering_id = o.offering_id AND e.enrollment_status <> 'Dropped') AS my_enrollment,
           (SELECT TOP 1 e.enrollment_id FROM dbo.Enrollments e WHERE e.student_id = @sid AND e.offering_id = o.offering_id AND e.enrollment_status = 'Registered') AS my_enrollment_id,
           (SELECT TOP 1 r.request_id FROM dbo.Registration_Requests r WHERE r.student_id = @sid AND r.offering_id = o.offering_id AND r.request_status = 'Pending') AS pending_request_id
    FROM dbo.Course_Offerings o
    JOIN dbo.Courses c ON c.course_id = o.course_id
    JOIN dbo.Semesters sm ON sm.semester_id = o.semester_id JOIN dbo.Academic_Years y ON y.academic_year_id = sm.academic_year_id
    LEFT JOIN dbo.Program_Courses pc ON pc.program_id = @prog AND pc.course_id = c.course_id
    WHERE o.offering_status = 'Open' AND sm.is_active = 1 AND c.is_active = 1
      AND SYSUTCDATETIME() BETWEEN o.registration_opens_at AND o.registration_closes_at
      AND (@regsem = 0 OR o.semester_id = @regsem)
    ORDER BY ISNULL(pc.plan_semester, 99), c.course_code, o.section_code;
END;
GO
/* ====================================================================== student views */
CREATE OR ALTER PROCEDURE dbo.usp_GetStudentCourses @actor_user_id INT, @student_id INT, @semester_id INT = NULL AS
BEGIN
    SET NOCOUNT ON;
    IF dbo.fn_CanViewStudent(@actor_user_id, @student_id) = 0 THROW 50440, 'Not permitted.', 1;
    SET @semester_id = ISNULL(@semester_id, dbo.fn_CurrentSemesterId());
    SELECT e.enrollment_id, o.offering_id, c.course_code, c.course_name, o.section_code, o.credits_at_offering, e.enrollment_status,
           o.registration_closes_at,
           (SELECT STRING_AGG(CONCAT(i.academic_title, N' ', i.first_name, N' ', i.last_name), N', ')
              FROM dbo.Offering_Instructors oi JOIN dbo.Instructors i ON i.instructor_id = oi.instructor_id WHERE oi.offering_id = o.offering_id) AS instructors
    FROM dbo.Enrollments e JOIN dbo.Course_Offerings o ON o.offering_id = e.offering_id JOIN dbo.Courses c ON c.course_id = o.course_id
    WHERE e.student_id = @student_id AND o.semester_id = @semester_id AND e.enrollment_status <> 'Dropped'
    ORDER BY c.course_code;
    -- assessments with my current score and the exam calendar
    SELECT e.enrollment_id, c.course_code, a.assessment_id, a.assessment_name, a.assessment_type, a.weight_percent, a.max_score,
           r.score, x.exam_date, CONVERT(CHAR(5), x.start_time, 108) AS start_time, CONVERT(CHAR(5), x.end_time, 108) AS end_time, x.room
    FROM dbo.Enrollments e JOIN dbo.Course_Offerings o ON o.offering_id = e.offering_id JOIN dbo.Courses c ON c.course_id = o.course_id
    JOIN dbo.Assessments a ON a.offering_id = o.offering_id
    LEFT JOIN dbo.Assessment_Results r ON r.enrollment_id = e.enrollment_id AND r.assessment_id = a.assessment_id AND r.is_current = 1
    LEFT JOIN dbo.Exam_Schedule x ON x.assessment_id = a.assessment_id
    WHERE e.student_id = @student_id AND o.semester_id = @semester_id AND e.enrollment_status <> 'Dropped'
    ORDER BY c.course_code, ISNULL(x.exam_date, '9999-12-31'), a.assessment_id;
    -- weekly timetable
    SELECT c.course_code, c.course_name, o.section_code, os.day_of_week, CONVERT(CHAR(5), os.start_time, 108) AS start_time,
           CONVERT(CHAR(5), os.end_time, 108) AS end_time, os.room
    FROM dbo.Enrollments e JOIN dbo.Course_Offerings o ON o.offering_id = e.offering_id JOIN dbo.Courses c ON c.course_id = o.course_id
    JOIN dbo.Offering_Schedule os ON os.offering_id = o.offering_id
    WHERE e.student_id = @student_id AND o.semester_id = @semester_id AND e.enrollment_status = 'Registered'
    ORDER BY os.day_of_week, os.start_time;
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_GetAttendanceDetail @actor_user_id INT, @student_id INT, @semester_id INT = NULL AS
BEGIN
    SET NOCOUNT ON;
    IF dbo.fn_CanViewStudent(@actor_user_id, @student_id) = 0 THROW 50441, 'Not permitted.', 1;
    SET @semester_id = ISNULL(@semester_id, dbo.fn_CurrentSemesterId());
    SELECT c.course_code, c.course_name, v.max_allowed_absences, v.used_absences, v.remaining_absences, v.recorded_sessions,
           v.expected_sessions, v.limit_exceeded, v.enrollment_id
    FROM dbo.vw_AttendanceSummary v JOIN dbo.Course_Offerings o ON o.offering_id = v.offering_id JOIN dbo.Courses c ON c.course_id = o.course_id
    WHERE v.student_id = @student_id AND o.semester_id = @semester_id ORDER BY c.course_code;
    SELECT e.enrollment_id, cs.session_date, CONVERT(CHAR(5), cs.start_time, 108) AS start_time, cs.session_topic, ar.attendance_status
    FROM dbo.Enrollments e JOIN dbo.Course_Offerings o ON o.offering_id = e.offering_id
    JOIN dbo.Class_Sessions cs ON cs.offering_id = o.offering_id AND cs.session_date >= CAST(e.enrolled_at AS DATE)
    LEFT JOIN dbo.Attendance_Records ar ON ar.session_id = cs.session_id AND ar.enrollment_id = e.enrollment_id
    WHERE e.student_id = @student_id AND o.semester_id = @semester_id AND e.enrollment_status <> 'Dropped'
    ORDER BY e.enrollment_id, cs.session_date, cs.start_time;
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_GetGraduationProgress @actor_user_id INT, @student_id INT AS
BEGIN
    SET NOCOUNT ON;
    IF dbo.fn_CanViewStudent(@actor_user_id, @student_id) = 0 THROW 50442, 'Not permitted.', 1;
    SELECT * FROM dbo.vw_GraduationAudit WHERE student_id = @student_id;
    SELECT pc.plan_semester, pc.course_category, c.course_id, c.course_code, c.course_name, c.credits,
           CASE WHEN EXISTS (SELECT 1 FROM dbo.fn_PassedCourses(@student_id) p WHERE p.course_id = c.course_id) THEN 'Passed'
                WHEN EXISTS (SELECT 1 FROM dbo.Enrollments e JOIN dbo.Course_Offerings o ON o.offering_id = e.offering_id
                             WHERE e.student_id = @student_id AND o.course_id = c.course_id AND e.enrollment_status = 'Registered') THEN 'InProgress'
                WHEN EXISTS (SELECT 1 FROM dbo.vw_CompletedAttempts a WHERE a.student_id = @student_id AND a.course_id = c.course_id) THEN 'Failed'
                ELSE 'NotTaken' END AS progress,
           (SELECT TOP 1 a.letter_grade FROM dbo.vw_CompletedAttempts a WHERE a.student_id = @student_id AND a.course_id = c.course_id
             ORDER BY a.semester_start DESC, a.enrollment_id DESC) AS last_letter
    FROM dbo.Students s JOIN dbo.Program_Courses pc ON pc.program_id = s.program_id JOIN dbo.Courses c ON c.course_id = pc.course_id
    WHERE s.student_id = @student_id ORDER BY pc.plan_semester, c.course_code;
END;
GO
/* ====================================================================== notifications */
CREATE OR ALTER PROCEDURE dbo.usp_GetNotifications @actor_user_id INT, @top INT = 50 AS
BEGIN
    SET NOCOUNT ON;
    SELECT TOP (CASE WHEN @top BETWEEN 1 AND 500 THEN @top ELSE 50 END)
           notification_id, category, message_key, arg1, arg2, created_at, read_at
    FROM dbo.Notifications WHERE user_id = @actor_user_id ORDER BY notification_id DESC;
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_CountUnreadNotifications @actor_user_id INT AS
BEGIN
    SET NOCOUNT ON;
    SELECT COUNT(*) FROM dbo.Notifications WHERE user_id = @actor_user_id AND read_at IS NULL;
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_MarkNotificationsRead @actor_user_id INT, @notification_id BIGINT = NULL AS
BEGIN
    SET NOCOUNT ON;
    UPDATE dbo.Notifications SET read_at = SYSUTCDATETIME()
    WHERE user_id = @actor_user_id AND read_at IS NULL AND (@notification_id IS NULL OR notification_id = @notification_id);
END;
GO
/* notification triggers: grades, scores, correction decisions, attendance limit */
CREATE OR ALTER TRIGGER dbo.trg_Notify_FinalGrade ON dbo.Final_Grades AFTER INSERT AS
BEGIN
    SET NOCOUNT ON;
    INSERT dbo.Notifications(user_id, category, message_key, arg1, arg2)
    SELECT s.user_id, 'Grade', CASE WHEN i.change_reason IS NULL THEN 'N_GradePosted' ELSE 'N_GradeCorrected' END, c.course_code, g.letter_grade
    FROM inserted i JOIN dbo.Enrollments e ON e.enrollment_id = i.enrollment_id JOIN dbo.Students s ON s.student_id = e.student_id
    JOIN dbo.Course_Offerings o ON o.offering_id = e.offering_id JOIN dbo.Courses c ON c.course_id = o.course_id
    JOIN dbo.Grade_Scales g ON g.grade_scale_id = i.grade_scale_id
    WHERE i.is_current = 1;
END;
GO
CREATE OR ALTER TRIGGER dbo.trg_Notify_Score ON dbo.Assessment_Results AFTER INSERT AS
BEGIN
    SET NOCOUNT ON;
    INSERT dbo.Notifications(user_id, category, message_key, arg1, arg2)
    SELECT s.user_id, 'Grade', 'N_ScorePosted', c.course_code, a.assessment_name
    FROM inserted i JOIN dbo.Enrollments e ON e.enrollment_id = i.enrollment_id JOIN dbo.Students s ON s.student_id = e.student_id
    JOIN dbo.Assessments a ON a.assessment_id = i.assessment_id JOIN dbo.Course_Offerings o ON o.offering_id = e.offering_id
    JOIN dbo.Courses c ON c.course_id = o.course_id
    WHERE i.is_current = 1 AND e.enrollment_status = 'Registered';
END;
GO
CREATE OR ALTER TRIGGER dbo.trg_Notify_Correction ON dbo.Grade_Correction_Requests AFTER UPDATE AS
BEGIN
    SET NOCOUNT ON;
    INSERT dbo.Notifications(user_id, category, message_key, arg1, arg2)
    SELECT i.requested_by_user_id, 'Correction', 'N_CorrectionDecided', CONCAT(N'#', i.request_id, N' ', c.course_code), i.request_status
    FROM inserted i JOIN deleted d ON d.request_id = i.request_id
    JOIN dbo.Enrollments e ON e.enrollment_id = i.enrollment_id JOIN dbo.Course_Offerings o ON o.offering_id = e.offering_id
    JOIN dbo.Courses c ON c.course_id = o.course_id
    WHERE d.request_status = 'Pending' AND i.request_status <> 'Pending';
END;
GO
CREATE OR ALTER TRIGGER dbo.trg_Notify_Attendance ON dbo.Attendance_Records AFTER INSERT, UPDATE AS
BEGIN
    SET NOCOUNT ON;
    INSERT dbo.Notifications(user_id, category, message_key, arg1, arg2)
    SELECT s.user_id, 'Attendance', CASE WHEN v.limit_exceeded = 1 THEN 'N_AttendanceExceeded' ELSE 'N_AttendanceLimit' END,
           c.course_code, CAST(v.offering_id AS NVARCHAR(20))
    FROM (SELECT DISTINCT enrollment_id FROM inserted) x
    JOIN dbo.vw_AttendanceSummary v ON v.enrollment_id = x.enrollment_id
    JOIN dbo.Students s ON s.student_id = v.student_id
    JOIN dbo.Course_Offerings o ON o.offering_id = v.offering_id JOIN dbo.Courses c ON c.course_id = o.course_id
    WHERE v.remaining_absences <= 0
      AND NOT EXISTS (SELECT 1 FROM dbo.Notifications n WHERE n.user_id = s.user_id AND n.category = 'Attendance'
                        AND n.arg2 = CAST(v.offering_id AS NVARCHAR(20))
                        AND n.message_key = CASE WHEN v.limit_exceeded = 1 THEN 'N_AttendanceExceeded' ELSE 'N_AttendanceLimit' END);
END;
GO
/* ====================================================================== official transcripts */
CREATE OR ALTER PROCEDURE dbo.usp_RequestOfficialTranscript @actor_user_id INT, @purpose NVARCHAR(150), @request_id INT OUTPUT AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    -- graduated students keep access to their records, so the account (not academic_status) decides
    DECLARE @sid INT = (SELECT s.student_id FROM dbo.Students s JOIN dbo.Users u ON u.user_id = s.user_id
                        WHERE s.user_id = @actor_user_id AND u.account_status = 'Active');
    IF @sid IS NULL THROW 50450, 'Only a student can request an official transcript.', 1;
    IF LEN(LTRIM(RTRIM(ISNULL(@purpose, N'')))) = 0 THROW 50451, 'Please state the purpose of the transcript.', 1;
    -- FIX (v2.2, concurrency): check and insert in one transaction under a range lock (no duplicate pending requests)
    BEGIN TRY
        BEGIN TRAN;
        IF EXISTS (SELECT 1 FROM dbo.Transcript_Requests WITH (UPDLOCK, HOLDLOCK) WHERE student_id = @sid AND request_status = 'Pending')
            THROW 50452, 'A transcript request is already pending.', 1;
        INSERT dbo.Transcript_Requests(student_id, purpose) VALUES (@sid, LTRIM(RTRIM(@purpose)));
        SET @request_id = SCOPE_IDENTITY();
        COMMIT;
    END TRY
    BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; THROW; END CATCH
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_DecideTranscriptRequest @actor_user_id INT, @request_id INT, @decision VARCHAR(10), @decision_note NVARCHAR(255) = NULL AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Registrar') = 0 THROW 50453, 'Registrar role required.', 1;
    IF @decision NOT IN ('Issued','Rejected') THROW 50454, 'Decision must be Issued or Rejected.', 1;
    IF @decision = 'Rejected' AND LEN(LTRIM(RTRIM(ISNULL(@decision_note, N'')))) = 0 THROW 50428, 'A rejection needs a note for the student.', 1;
    BEGIN TRY
        BEGIN TRAN;
        DECLARE @sid INT = (SELECT student_id FROM dbo.Transcript_Requests WITH (UPDLOCK, HOLDLOCK) WHERE request_id = @request_id AND request_status = 'Pending');
        IF @sid IS NULL THROW 50455, 'Pending transcript request not found.', 1;
        DECLARE @code CHAR(16) = NULL, @g DECIMAL(4,2) = NULL, @cr DECIMAL(6,1) = NULL, @snap NVARCHAR(MAX) = NULL;
        IF @decision = 'Issued'
        BEGIN
            SET @code = CONVERT(CHAR(16), CRYPT_GEN_RANDOM(8), 2);
            SELECT @g = cumulative_gpa, @cr = completed_credits FROM dbo.vw_GraduationReview WHERE student_id = @sid;
            SET @snap = dbo.fn_TranscriptSnapshot(@sid);
            IF @snap IS NULL OR ISJSON(@snap) = 0 THROW 50459, 'The transcript snapshot could not be created.', 1;
        END
        UPDATE dbo.Transcript_Requests SET request_status = @decision, decided_by_user_id = @actor_user_id, decided_at = SYSUTCDATETIME(),
               decision_note = NULLIF(LTRIM(RTRIM(@decision_note)), N''), verification_code = @code, cgpa_snapshot = @g, credits_snapshot = @cr, snapshot_json = @snap
        WHERE request_id = @request_id;
        DECLARE @u INT = (SELECT user_id FROM dbo.Students WHERE student_id = @sid);
        DECLARE @key VARCHAR(60) = CASE WHEN @decision = 'Issued' THEN 'N_TranscriptIssued' ELSE 'N_TranscriptRejected' END;
        EXEC dbo.usp_Notify @u, 'Transcript', @key, @code, @decision_note;
        COMMIT;
    END TRY
    BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; THROW; END CATCH
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_GetTranscriptRequests @actor_user_id INT, @student_id INT = NULL AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @own INT = (SELECT s.student_id FROM dbo.Students s WHERE s.user_id = @actor_user_id);
    IF dbo.fn_HasRole(@actor_user_id, N'Registrar') = 0
    BEGIN
        IF @own IS NULL OR dbo.fn_CanViewStudent(@actor_user_id, @own) = 0 THROW 50456, 'Not permitted.', 1;
        SET @student_id = @own;
    END
    SELECT t.request_id, t.student_id, s.student_number, s.first_name, s.last_name, p.program_code, t.purpose, t.request_status,
           t.requested_at, t.decided_at, t.decision_note, t.verification_code, t.cgpa_snapshot, t.credits_snapshot
    FROM dbo.Transcript_Requests t JOIN dbo.Students s ON s.student_id = t.student_id JOIN dbo.Programs p ON p.program_id = s.program_id
    WHERE @student_id IS NULL OR t.student_id = @student_id
    ORDER BY CASE WHEN t.request_status = 'Pending' THEN 0 ELSE 1 END, t.request_id DESC;
END;
GO
/* Frozen content of an issued official transcript: the Registrar, or the student who owns it. Transcripts issued before
   v2.1 have no snapshot; they cannot be re-printed (their content cannot be proven), the student requests a new one. */
CREATE OR ALTER PROCEDURE dbo.usp_GetOfficialTranscript @actor_user_id INT, @request_id INT AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @sid INT, @snap NVARCHAR(MAX);
    SELECT @sid = t.student_id, @snap = t.snapshot_json FROM dbo.Transcript_Requests t
    WHERE t.request_id = @request_id AND t.request_status = 'Issued'
      AND (dbo.fn_HasRole(@actor_user_id, N'Registrar') = 1
           OR EXISTS (SELECT 1 FROM dbo.Students s JOIN dbo.Users u ON u.user_id = s.user_id
                      WHERE s.student_id = t.student_id AND s.user_id = @actor_user_id AND u.account_status = 'Active'));
    IF @sid IS NULL THROW 50457, 'Issued transcript not found.', 1;
    IF @snap IS NULL THROW 50458, 'This transcript was issued before content snapshots existed; request a new official transcript.', 1;
    SELECT request_id, student_id, verification_code, decided_at, snapshot_json FROM dbo.Transcript_Requests WHERE request_id = @request_id;
END;
GO
/* Public verification of an issued transcript (no sign-in): only what is printed on the document. */
CREATE OR ALTER PROCEDURE dbo.usp_VerifyTranscript @code CHAR(16) AS
BEGIN
    SET NOCOUNT ON;
    SELECT t.request_id, s.student_number, s.first_name, s.last_name, p.program_name, t.decided_at AS issued_at,
           t.cgpa_snapshot, t.credits_snapshot, s.academic_status
    FROM dbo.Transcript_Requests t JOIN dbo.Students s ON s.student_id = t.student_id JOIN dbo.Programs p ON p.program_id = s.program_id
    WHERE t.verification_code = UPPER(@code) AND t.request_status = 'Issued';
END;
GO
/* ====================================================================== accounts and security */
CREATE OR ALTER PROCEDURE dbo.usp_CreateStudentAccount @actor_user_id INT, @username NVARCHAR(50), @email NVARCHAR(255),
    @password_hash VARBINARY(256), @student_number VARCHAR(20), @first_name NVARCHAR(100), @last_name NVARCHAR(100),
    @date_of_birth DATE = NULL, @program_id INT, @admission_semester_id INT, @student_id INT OUTPUT AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Registrar') = 0 THROW 50027, 'Registrar role required.', 1;
    IF LEN(LTRIM(RTRIM(ISNULL(@username, N'')))) < 3 THROW 50460, 'Username must have at least 3 characters.', 1;
    IF @email NOT LIKE N'%_@_%._%' THROW 50461, 'E-mail address is not valid.', 1;
    IF @password_hash IS NULL OR DATALENGTH(@password_hash) = 0 THROW 50005, 'A password verifier is required.', 1;
    BEGIN TRY
        BEGIN TRAN;
        INSERT dbo.Users(username, email, password_hash, account_status) VALUES (LTRIM(RTRIM(@username)), LTRIM(RTRIM(@email)), @password_hash, 'Active');
        DECLARE @uid INT = SCOPE_IDENTITY();
        INSERT dbo.Students(user_id, student_number, first_name, last_name, date_of_birth, program_id, admission_semester_id, academic_status)
        VALUES (@uid, @student_number, @first_name, @last_name, @date_of_birth, @program_id, @admission_semester_id, 'Active');
        SET @student_id = SCOPE_IDENTITY();
        INSERT dbo.User_Roles(user_id, role_id) SELECT @uid, role_id FROM dbo.Roles WHERE role_name = N'Student';
        EXEC dbo.usp_Notify @uid, 'System', 'N_Welcome', @student_number, NULL;
        COMMIT;
    END TRY
    BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; THROW; END CATCH
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_ListUsers @actor_user_id INT, @search NVARCHAR(100) = NULL AS
BEGIN
    SET NOCOUNT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50001, 'Administrator role required.', 1;
    SELECT u.user_id, u.username, u.email, u.account_status, u.created_at, u.last_login_at, u.failed_login_count, u.locked_until,
           (SELECT STRING_AGG(r.role_name, ',') FROM dbo.User_Roles ur JOIN dbo.Roles r ON r.role_id = ur.role_id WHERE ur.user_id = u.user_id) AS roles,
           COALESCE((SELECT CONCAT(s.first_name, N' ', s.last_name) FROM dbo.Students s WHERE s.user_id = u.user_id),
                    (SELECT CONCAT(i.academic_title, N' ', i.first_name, N' ', i.last_name) FROM dbo.Instructors i WHERE i.user_id = u.user_id)) AS display_name,
           CASE WHEN u.password_hash = CAST('PLACEHOLDER-set-with-usp_SetPasswordHash' AS VARBINARY(256)) THEN 1 ELSE 0 END AS needs_password
    FROM dbo.Users u
    WHERE @search IS NULL OR u.username LIKE N'%' + @search + N'%' OR u.email LIKE N'%' + @search + N'%'
    ORDER BY u.user_id;
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_GetLockState @user_id INT AS
BEGIN
    SET NOCOUNT ON;
    SELECT CASE WHEN locked_until > SYSUTCDATETIME() THEN locked_until END AS locked_until FROM dbo.Users WHERE user_id = @user_id;
END;
GO
/* FIX (v2.2, concurrency): the lock check and the failure count were separate steps, so parallel sign-in requests all
   passed the check before any failure was counted (more password guesses than max_failed_logins). Every attempt now
   reserves a slot atomically BEFORE the password is checked; once max_failed_logins attempts are pending or failed,
   further attempts are refused and the account is locked. Returns the lock end time, or NULL when the attempt may go on. */
CREATE OR ALTER PROCEDURE dbo.usp_BeginLoginAttempt @user_id INT AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @max INT = dbo.fn_SettingInt('max_failed_logins', 5), @lu DATETIME2, @cnt INT, @now DATETIME2 = SYSUTCDATETIME();
    BEGIN TRAN;
    SELECT @lu = locked_until, @cnt = failed_login_count FROM dbo.Users WITH (UPDLOCK, HOLDLOCK) WHERE user_id = @user_id;
    IF @lu <= @now SET @lu = NULL;
    IF @lu IS NULL AND @cnt >= @max
    BEGIN
        SET @lu = DATEADD(MINUTE, dbo.fn_SettingInt('lockout_minutes', 15), @now);
        UPDATE dbo.Users SET failed_login_count = 0, locked_until = @lu WHERE user_id = @user_id;
    END
    ELSE IF @lu IS NULL
        UPDATE dbo.Users SET failed_login_count = failed_login_count + 1 WHERE user_id = @user_id;
    COMMIT;
    SELECT @lu AS locked_until;
END;
GO
/* @reserved = 1: the attempt was already counted by usp_BeginLoginAttempt (the web app); 0 = legacy direct call. */
CREATE OR ALTER PROCEDURE dbo.usp_RecordLoginAttempt @username NVARCHAR(50), @user_id INT = NULL, @succeeded BIT,
    @client_ip VARCHAR(45) = NULL, @outcome VARCHAR(20), @reserved BIT = 0 AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    INSERT dbo.Login_Events(username, user_id, succeeded, client_ip, outcome) VALUES (LEFT(ISNULL(@username, N''), 50), @user_id, @succeeded, @client_ip, @outcome);
    IF @user_id IS NULL RETURN;
    IF @succeeded = 1
        UPDATE dbo.Users SET failed_login_count = 0, locked_until = NULL, last_login_at = SYSUTCDATETIME() WHERE user_id = @user_id;
    ELSE IF @reserved = 1 AND @outcome = 'BadPassword'
        UPDATE dbo.Users SET failed_login_count = 0, locked_until = DATEADD(MINUTE, dbo.fn_SettingInt('lockout_minutes', 15), SYSUTCDATETIME())
        WHERE user_id = @user_id AND failed_login_count >= dbo.fn_SettingInt('max_failed_logins', 5);
    ELSE IF @reserved = 1 AND @outcome = 'NotActive'
        UPDATE dbo.Users SET failed_login_count = failed_login_count - 1 WHERE user_id = @user_id AND failed_login_count > 0;   -- correct password, inactive account
    ELSE IF @reserved = 1 RETURN;   -- LockedOut: usp_BeginLoginAttempt counted nothing
    ELSE IF @outcome = 'BadPassword'
    BEGIN
        UPDATE dbo.Users SET failed_login_count = failed_login_count + 1 WHERE user_id = @user_id;
        IF (SELECT failed_login_count FROM dbo.Users WHERE user_id = @user_id) >= dbo.fn_SettingInt('max_failed_logins', 5)
            UPDATE dbo.Users SET failed_login_count = 0, locked_until = DATEADD(MINUTE, dbo.fn_SettingInt('lockout_minutes', 15), SYSUTCDATETIME())
            WHERE user_id = @user_id;
    END
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_UnlockUser @actor_user_id INT, @user_id INT AS
BEGIN
    SET NOCOUNT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50001, 'Administrator role required.', 1;
    UPDATE dbo.Users SET failed_login_count = 0, locked_until = NULL WHERE user_id = @user_id;
    IF @@ROWCOUNT = 0 THROW 50006, 'User not found.', 1;
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_GetLoginEvents @actor_user_id INT, @top INT = 200, @failed_only BIT = 0 AS
BEGIN
    SET NOCOUNT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50001, 'Administrator role required.', 1;
    SELECT TOP (CASE WHEN @top BETWEEN 1 AND 2000 THEN @top ELSE 200 END) event_id, event_time, username, user_id, succeeded, client_ip, outcome
    FROM dbo.Login_Events WHERE @failed_only = 0 OR succeeded = 0 ORDER BY event_id DESC;
END;
GO
/* ====================================================================== organisation, curriculum, timetable (Administrator) */
CREATE OR ALTER PROCEDURE dbo.usp_CreateFaculty @actor_user_id INT, @faculty_code VARCHAR(10), @faculty_name NVARCHAR(150), @faculty_id INT OUTPUT AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50001, 'Administrator role required.', 1;
    INSERT dbo.Faculties(faculty_code, faculty_name) VALUES (UPPER(LTRIM(RTRIM(@faculty_code))), LTRIM(RTRIM(@faculty_name)));
    SET @faculty_id = SCOPE_IDENTITY();
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_SetDepartmentFaculty @actor_user_id INT, @department_id INT, @faculty_id INT AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50001, 'Administrator role required.', 1;
    UPDATE dbo.Departments SET faculty_id = @faculty_id WHERE department_id = @department_id;
    IF @@ROWCOUNT = 0 THROW 50470, 'Department not found.', 1;
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_SetProgramCourse @actor_user_id INT, @program_id INT, @course_id INT, @plan_semester TINYINT, @course_category VARCHAR(10) AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50001, 'Administrator role required.', 1;
    IF EXISTS (SELECT 1 FROM dbo.Program_Courses WHERE program_id = @program_id AND course_id = @course_id)
        UPDATE dbo.Program_Courses SET plan_semester = @plan_semester, course_category = @course_category WHERE program_id = @program_id AND course_id = @course_id;
    ELSE
        INSERT dbo.Program_Courses(program_id, course_id, plan_semester, course_category) VALUES (@program_id, @course_id, @plan_semester, @course_category);
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_RemoveProgramCourse @actor_user_id INT, @program_id INT, @course_id INT AS
BEGIN
    SET NOCOUNT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50001, 'Administrator role required.', 1;
    DELETE dbo.Program_Courses WHERE program_id = @program_id AND course_id = @course_id;
    IF @@ROWCOUNT = 0 THROW 50471, 'Curriculum entry not found.', 1;
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_AddScheduleSlot @actor_user_id INT, @offering_id INT, @day_of_week TINYINT, @start_time TIME(0),
    @end_time TIME(0), @room NVARCHAR(30) AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50001, 'Administrator role required.', 1;
    IF @end_time <= @start_time THROW 50472, 'End time must be after start time.', 1;
    IF LEN(LTRIM(RTRIM(ISNULL(@room, N'')))) = 0 THROW 50473, 'Room is required.', 1;
    DECLARE @sem INT = (SELECT semester_id FROM dbo.Course_Offerings WHERE offering_id = @offering_id);
    IF @sem IS NULL THROW 50030, 'Offering not found.', 1;
    BEGIN TRY
        BEGIN TRAN;
        DECLARE @clash NVARCHAR(200) = (SELECT TOP 1 c.course_code FROM dbo.Offering_Schedule s WITH (UPDLOCK, HOLDLOCK)
            JOIN dbo.Course_Offerings o ON o.offering_id = s.offering_id JOIN dbo.Courses c ON c.course_id = o.course_id
            WHERE o.semester_id = @sem AND o.offering_status <> 'Cancelled' AND s.room = @room AND s.day_of_week = @day_of_week
              AND s.start_time < @end_time AND @start_time < s.end_time);
        IF @clash IS NOT NULL BEGIN DECLARE @m1 NVARCHAR(300) = CONCAT(N'Room is already booked by ', @clash, N'.'); THROW 50474, @m1, 1; END
        SET @clash = (SELECT TOP 1 c.course_code FROM dbo.Offering_Instructors mine
            JOIN dbo.Offering_Instructors other ON other.instructor_id = mine.instructor_id AND other.offering_id <> @offering_id
            JOIN dbo.Course_Offerings o ON o.offering_id = other.offering_id AND o.semester_id = @sem AND o.offering_status <> 'Cancelled'
            JOIN dbo.Offering_Schedule s ON s.offering_id = o.offering_id AND s.day_of_week = @day_of_week AND s.start_time < @end_time AND @start_time < s.end_time
            JOIN dbo.Courses c ON c.course_id = o.course_id
            WHERE mine.offering_id = @offering_id);
        IF @clash IS NOT NULL BEGIN DECLARE @m2 NVARCHAR(300) = CONCAT(N'The instructor already teaches ', @clash, N' at that time.'); THROW 50475, @m2, 1; END
        -- FIX (v2.1): students already registered in this offering must not get a clash with their other courses
        SET @clash = (SELECT STRING_AGG(x.course_code, ', ') FROM (SELECT DISTINCT c.course_code
            FROM dbo.Enrollments mine
            JOIN dbo.Enrollments other ON other.student_id = mine.student_id AND other.offering_id <> @offering_id AND other.enrollment_status = 'Registered'
            JOIN dbo.Course_Offerings o ON o.offering_id = other.offering_id AND o.semester_id = @sem
            JOIN dbo.Offering_Schedule s ON s.offering_id = o.offering_id AND s.day_of_week = @day_of_week AND s.start_time < @end_time AND @start_time < s.end_time
            JOIN dbo.Courses c ON c.course_id = o.course_id
            WHERE mine.offering_id = @offering_id AND mine.enrollment_status = 'Registered') x);
        IF @clash IS NOT NULL BEGIN DECLARE @m3 NVARCHAR(500) = CONCAT(N'Registered students would have a timetable conflict with: ', @clash); THROW 50477, @m3, 1; END
        INSERT dbo.Offering_Schedule(offering_id, day_of_week, start_time, end_time, room) VALUES (@offering_id, @day_of_week, @start_time, @end_time, LTRIM(RTRIM(@room)));
        COMMIT;
    END TRY
    BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; THROW; END CATCH
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_RemoveScheduleSlot @actor_user_id INT, @slot_id INT AS
BEGIN
    SET NOCOUNT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50001, 'Administrator role required.', 1;
    DELETE dbo.Offering_Schedule WHERE slot_id = @slot_id;
    IF @@ROWCOUNT = 0 THROW 50476, 'Timetable slot not found.', 1;
END;
GO
/* ====================================================================== instructor tools */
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
CREATE OR ALTER PROCEDURE dbo.usp_GetInstructorOfferings @actor_user_id INT AS
BEGIN
    SET NOCOUNT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Instructor') = 0 THROW 50490, 'Instructor role required.', 1;
    SELECT o.offering_id, o.semester_id, y.year_label, sm.term_name, sm.start_date AS semester_start, c.course_code, c.course_name, o.section_code,
           o.credits_at_offering, o.capacity, o.offering_status, oi.teaching_role,
           (SELECT COUNT(*) FROM dbo.Enrollments e WHERE e.offering_id = o.offering_id AND e.enrollment_status <> 'Dropped') AS students,
           (SELECT COUNT(*) FROM dbo.Enrollments e WHERE e.offering_id = o.offering_id AND e.enrollment_status = 'Registered') AS registered,
           (SELECT ISNULL(SUM(weight_percent), 0) FROM dbo.Assessments a WHERE a.offering_id = o.offering_id) AS weight_defined,
           ca.class_average,
           (SELECT COUNT(*) FROM dbo.Grade_Correction_Requests g JOIN dbo.Enrollments e ON e.enrollment_id = g.enrollment_id
             WHERE e.offering_id = o.offering_id AND g.request_status = 'Pending') AS pending_corrections,
           (SELECT STRING_AGG(CONCAT(os.day_of_week, N'|', CONVERT(CHAR(5), os.start_time, 108), N'|', CONVERT(CHAR(5), os.end_time, 108), N'|', os.room), N';')
              FROM dbo.Offering_Schedule os WHERE os.offering_id = o.offering_id) AS slots
    FROM dbo.Instructors i JOIN dbo.Offering_Instructors oi ON oi.instructor_id = i.instructor_id
    JOIN dbo.Course_Offerings o ON o.offering_id = oi.offering_id JOIN dbo.Courses c ON c.course_id = o.course_id
    JOIN dbo.Semesters sm ON sm.semester_id = o.semester_id JOIN dbo.Academic_Years y ON y.academic_year_id = sm.academic_year_id
    LEFT JOIN dbo.vw_ClassAverage ca ON ca.offering_id = o.offering_id
    WHERE i.user_id = @actor_user_id
    ORDER BY sm.start_date DESC, c.course_code, o.section_code;
END;
GO
/* Gradebook of one offering: 1 offering, 2 assessments (+exam), 3 roster with final grade and attendance, 4 current scores. */
CREATE OR ALTER PROCEDURE dbo.usp_GetGradebook @actor_user_id INT, @offering_id INT AS
BEGIN
    SET NOCOUNT ON;
    IF NOT (dbo.fn_IsAssignedInstructor(@actor_user_id, @offering_id) = 1 OR dbo.fn_HasRole(@actor_user_id, N'Registrar') = 1)
        THROW 50491, 'Assigned Instructor or Registrar required.', 1;
    SELECT o.offering_id, o.semester_id, c.course_code, c.course_name, o.section_code, o.credits_at_offering, o.capacity, o.offering_status,
           y.year_label, sm.term_name, sm.start_date, sm.end_date, p.max_allowed_absences, p.excused_counts_as_absence, gs.scheme_name
    FROM dbo.Course_Offerings o JOIN dbo.Courses c ON c.course_id = o.course_id
    JOIN dbo.Semesters sm ON sm.semester_id = o.semester_id JOIN dbo.Academic_Years y ON y.academic_year_id = sm.academic_year_id
    LEFT JOIN dbo.Attendance_Policies p ON p.offering_id = o.offering_id JOIN dbo.Grading_Schemes gs ON gs.grading_scheme_id = o.grading_scheme_id
    WHERE o.offering_id = @offering_id;
    SELECT a.assessment_id, a.assessment_name, a.assessment_type, a.weight_percent, a.max_score, a.assessment_date,
           x.exam_date, CONVERT(CHAR(5), x.start_time, 108) AS start_time, CONVERT(CHAR(5), x.end_time, 108) AS end_time, x.room,
           (SELECT COUNT(*) FROM dbo.Assessment_Results r WHERE r.assessment_id = a.assessment_id AND r.is_current = 1) AS graded
    FROM dbo.Assessments a LEFT JOIN dbo.Exam_Schedule x ON x.assessment_id = a.assessment_id
    WHERE a.offering_id = @offering_id ORDER BY ISNULL(x.exam_date, a.assessment_date), a.assessment_id;
    SELECT e.enrollment_id, s.student_id, s.student_number, s.first_name, s.last_name, e.enrollment_status, f.final_score, g.letter_grade,
           v.used_absences, v.remaining_absences, v.limit_exceeded,
           (SELECT COUNT(*) FROM dbo.Grade_Correction_Requests q WHERE q.enrollment_id = e.enrollment_id AND q.request_status = 'Pending') AS pending_corrections
    FROM dbo.Enrollments e JOIN dbo.Students s ON s.student_id = e.student_id
    LEFT JOIN dbo.Final_Grades f ON f.enrollment_id = e.enrollment_id AND f.is_current = 1
    LEFT JOIN dbo.Grade_Scales g ON g.grade_scale_id = f.grade_scale_id
    LEFT JOIN dbo.vw_AttendanceSummary v ON v.enrollment_id = e.enrollment_id
    WHERE e.offering_id = @offering_id AND e.enrollment_status <> 'Dropped'
    ORDER BY s.last_name, s.first_name;
    SELECT r.enrollment_id, r.assessment_id, r.score
    FROM dbo.Assessment_Results r JOIN dbo.Enrollments e ON e.enrollment_id = r.enrollment_id
    WHERE e.offering_id = @offering_id AND r.is_current = 1 AND e.enrollment_status <> 'Dropped';
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_GetOfferingSessions @actor_user_id INT, @offering_id INT AS
BEGIN
    SET NOCOUNT ON;
    IF NOT (dbo.fn_IsAssignedInstructor(@actor_user_id, @offering_id) = 1 OR dbo.fn_HasRole(@actor_user_id, N'Registrar') = 1)
        THROW 50491, 'Assigned Instructor or Registrar required.', 1;
    SELECT cs.session_id, cs.session_date, CONVERT(CHAR(5), cs.start_time, 108) AS start_time, CONVERT(CHAR(5), cs.end_time, 108) AS end_time, cs.session_topic,
           SUM(CASE WHEN ar.attendance_status = 'Present' THEN 1 ELSE 0 END) AS present,
           SUM(CASE WHEN ar.attendance_status = 'Late' THEN 1 ELSE 0 END) AS late,
           SUM(CASE WHEN ar.attendance_status = 'Absent' THEN 1 ELSE 0 END) AS absent,
           SUM(CASE WHEN ar.attendance_status = 'Excused' THEN 1 ELSE 0 END) AS excused,
           COUNT(ar.enrollment_id) AS recorded
    FROM dbo.Class_Sessions cs LEFT JOIN dbo.Attendance_Records ar ON ar.session_id = cs.session_id
    WHERE cs.offering_id = @offering_id
    GROUP BY cs.session_id, cs.session_date, cs.start_time, cs.end_time, cs.session_topic
    ORDER BY cs.session_date DESC, cs.start_time DESC;
    SELECT cs.session_id, ar.enrollment_id, ar.attendance_status
    FROM dbo.Class_Sessions cs JOIN dbo.Attendance_Records ar ON ar.session_id = cs.session_id WHERE cs.offering_id = @offering_id;
END;
GO
/* FIX: attendance cannot be taken for a session that has not happened yet. */
CREATE OR ALTER PROCEDURE dbo.usp_RecordAttendance @actor_user_id INT, @session_id INT, @enrollment_id INT, @attendance_status VARCHAR(8) AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @off INT, @d DATE;
    SELECT @off = offering_id, @d = session_date FROM dbo.Class_Sessions WHERE session_id = @session_id;
    IF @off IS NULL THROW 50180, 'Session not found.', 1;
    IF @attendance_status IS NULL OR @attendance_status NOT IN ('Present','Absent','Excused','Late') THROW 50183, 'Invalid attendance status.', 1;
    IF dbo.fn_IsAssignedInstructor(@actor_user_id, @off) = 0 THROW 50181, 'Assigned Instructor required.', 1;
    IF @d > CAST(SYSUTCDATETIME() AS DATE) THROW 50184, 'Attendance cannot be recorded for a future session.', 1;
    IF NOT EXISTS (SELECT 1 FROM dbo.Enrollments WHERE enrollment_id = @enrollment_id AND offering_id = @off AND enrollment_status <> 'Dropped')
        THROW 50182, 'Enrollment does not belong to this offering or is Dropped.', 1;
    IF EXISTS (SELECT 1 FROM dbo.Attendance_Records WHERE session_id = @session_id AND enrollment_id = @enrollment_id)
        UPDATE dbo.Attendance_Records SET attendance_status = @attendance_status, recorded_at = SYSUTCDATETIME()
        WHERE session_id = @session_id AND enrollment_id = @enrollment_id AND attendance_status <> @attendance_status;
    ELSE
        INSERT dbo.Attendance_Records(session_id, enrollment_id, attendance_status) VALUES (@session_id, @enrollment_id, @attendance_status);
END;
GO
/* Correction queue (Registrar) and the instructor's own requests: human-readable rows. */
CREATE OR ALTER PROCEDURE dbo.usp_GetCorrectionRequests @actor_user_id INT, @pending_only BIT = 1 AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @isReg BIT = dbo.fn_HasRole(@actor_user_id, N'Registrar');
    IF @isReg = 0 AND dbo.fn_HasRole(@actor_user_id, N'Instructor') = 0 THROW 50492, 'Not permitted.', 1;
    SELECT q.request_id, q.request_type, q.request_status, q.request_reason, q.requested_at, q.decided_at, q.decision_note,
           q.proposed_score, q.proposed_final_score, cr.score AS current_score, a.assessment_name, a.max_score,
           cf.final_score AS current_final_score, c.course_code, o.section_code, y.year_label, sm.term_name,
           s.student_number, s.first_name, s.last_name, ru.username AS requested_by, du.username AS decided_by,
           CASE WHEN q.requested_by_user_id = @actor_user_id THEN 1 ELSE 0 END AS is_mine
    FROM dbo.Grade_Correction_Requests q
    JOIN dbo.Enrollments e ON e.enrollment_id = q.enrollment_id JOIN dbo.Students s ON s.student_id = e.student_id
    JOIN dbo.Course_Offerings o ON o.offering_id = e.offering_id JOIN dbo.Courses c ON c.course_id = o.course_id
    JOIN dbo.Semesters sm ON sm.semester_id = o.semester_id JOIN dbo.Academic_Years y ON y.academic_year_id = sm.academic_year_id
    LEFT JOIN dbo.Assessments a ON a.assessment_id = q.assessment_id
    LEFT JOIN dbo.Assessment_Results cr ON cr.result_id = q.current_result_id
    LEFT JOIN dbo.Final_Grades cf ON cf.final_grade_id = q.current_final_grade_id
    OUTER APPLY (SELECT username FROM dbo.Users WHERE user_id = q.requested_by_user_id) ru
    OUTER APPLY (SELECT username FROM dbo.Users WHERE user_id = q.decided_by_user_id) du
    WHERE (@pending_only = 0 OR q.request_status = 'Pending')
      AND (@isReg = 1 OR q.requested_by_user_id = @actor_user_id OR dbo.fn_IsAssignedInstructor(@actor_user_id, o.offering_id) = 1)
    ORDER BY CASE WHEN q.request_status = 'Pending' THEN 0 ELSE 1 END, q.request_id DESC;
END;
GO
/* ====================================================================== dashboards (aggregates) */
CREATE OR ALTER PROCEDURE dbo.usp_GetUniversityStats @actor_user_id INT AS
BEGIN
    SET NOCOUNT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50001, 'Administrator role required.', 1;
    DECLARE @cur INT = dbo.fn_CurrentSemesterId();
    -- 1 KPIs
    SELECT (SELECT COUNT(*) FROM dbo.Students WHERE academic_status = 'Active') AS active_students,
           (SELECT COUNT(*) FROM dbo.Students WHERE academic_status = 'Graduated') AS graduates,
           (SELECT COUNT(*) FROM dbo.Instructors) AS instructors,
           (SELECT COUNT(*) FROM dbo.Courses WHERE is_active = 1) AS active_courses,
           (SELECT COUNT(*) FROM dbo.Course_Offerings WHERE semester_id = @cur AND offering_status <> 'Cancelled') AS current_offerings,
           (SELECT COUNT(*) FROM dbo.Enrollments e JOIN dbo.Course_Offerings o ON o.offering_id = e.offering_id WHERE o.semester_id = @cur AND e.enrollment_status <> 'Dropped') AS current_enrollments,
           (SELECT COUNT(*) FROM dbo.Users WHERE account_status = 'Active') AS active_users,
           (SELECT COUNT(*) FROM dbo.Faculties) AS faculties,
           (SELECT COUNT(*) FROM dbo.Programs) AS programs,
           (SELECT CAST(AVG(cumulative_gpa) AS DECIMAL(4,2)) FROM dbo.vw_GraduationReview WHERE academic_status = 'Active') AS avg_cgpa,
           (SELECT CONCAT(y.year_label, N' ', s.term_name) FROM dbo.Semesters s JOIN dbo.Academic_Years y ON y.academic_year_id = s.academic_year_id WHERE s.semester_id = @cur) AS current_semester;
    -- 2 students by faculty / program / status
    SELECT ISNULL(f.faculty_name, N'-') AS faculty_name, d.department_name, p.program_code, p.program_name,
           SUM(CASE WHEN s.academic_status = 'Active' THEN 1 ELSE 0 END) AS active,
           SUM(CASE WHEN s.academic_status = 'Graduated' THEN 1 ELSE 0 END) AS graduated,
           SUM(CASE WHEN s.academic_status IN ('Withdrawn','Suspended') THEN 1 ELSE 0 END) AS other
    FROM dbo.Programs p JOIN dbo.Departments d ON d.department_id = p.department_id LEFT JOIN dbo.Faculties f ON f.faculty_id = d.faculty_id
    LEFT JOIN dbo.Students s ON s.program_id = p.program_id
    GROUP BY f.faculty_name, d.department_name, p.program_code, p.program_name ORDER BY p.program_code;
    -- 3 enrollments and average semester GPA per semester
    SELECT sm.semester_id, y.year_label, sm.term_name, sm.start_date,
           (SELECT COUNT(*) FROM dbo.Enrollments e JOIN dbo.Course_Offerings o ON o.offering_id = e.offering_id WHERE o.semester_id = sm.semester_id AND e.enrollment_status <> 'Dropped') AS enrollments,
           (SELECT CAST(AVG(st.semester_gpa) AS DECIMAL(4,2)) FROM dbo.vw_SemesterStats st WHERE st.semester_id = sm.semester_id) AS avg_gpa
    FROM dbo.Semesters sm JOIN dbo.Academic_Years y ON y.academic_year_id = sm.academic_year_id
    WHERE sm.start_date <= DATEADD(MONTH, 6, SYSUTCDATETIME())
    ORDER BY sm.start_date;
    -- 4 pass rate and average score per department
    SELECT d.department_code, d.department_name, COUNT(*) AS attempts, SUM(CAST(a.is_passing AS INT)) AS passed,
           CAST(100.0 * SUM(CAST(a.is_passing AS INT)) / NULLIF(COUNT(*), 0) AS DECIMAL(5,1)) AS pass_rate,
           CAST(AVG(a.final_score) AS DECIMAL(5,2)) AS avg_score
    FROM dbo.vw_CompletedAttempts a JOIN dbo.Courses c ON c.course_id = a.course_id JOIN dbo.Departments d ON d.department_id = c.department_id
    GROUP BY d.department_code, d.department_name ORDER BY d.department_code;
    -- 5 letter-grade distribution
    SELECT letter_grade, MAX(grade_point) AS grade_point, COUNT(*) AS attempts FROM dbo.vw_CompletedAttempts GROUP BY letter_grade ORDER BY MAX(grade_point) DESC;
    -- 6 users per role
    SELECT r.role_name, COUNT(ur.user_id) AS users FROM dbo.Roles r LEFT JOIN dbo.User_Roles ur ON ur.role_id = r.role_id GROUP BY r.role_name ORDER BY r.role_name;
    -- 7 sign-ins over the last 14 days
    SELECT CAST(event_time AS DATE) AS day, SUM(CASE WHEN succeeded = 1 THEN 1 ELSE 0 END) AS ok, SUM(CASE WHEN succeeded = 0 THEN 1 ELSE 0 END) AS failed
    FROM dbo.Login_Events WHERE event_time >= DATEADD(DAY, -13, CAST(SYSUTCDATETIME() AS DATE))
    GROUP BY CAST(event_time AS DATE) ORDER BY day;
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_GetRegistrarOverview @actor_user_id INT AS
BEGIN
    SET NOCOUNT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Registrar') = 0 THROW 50080, 'Registrar role required.', 1;
    SELECT (SELECT COUNT(*) FROM dbo.Registration_Requests WHERE request_status = 'Pending') AS pending_registrations,
           (SELECT COUNT(*) FROM dbo.Grade_Correction_Requests WHERE request_status = 'Pending') AS pending_corrections,
           (SELECT COUNT(*) FROM dbo.Transcript_Requests WHERE request_status = 'Pending') AS pending_transcripts,
           (SELECT COUNT(*) FROM dbo.vw_GraduationAudit WHERE academic_status = 'Active' AND meets_requirements = 1) AS graduation_candidates,
           (SELECT COUNT(*) FROM dbo.Students WHERE academic_status = 'Active') AS active_students,
           (SELECT COUNT(*) FROM dbo.vw_AttendanceSummary v JOIN dbo.Course_Offerings o ON o.offering_id = v.offering_id
             WHERE o.semester_id = dbo.fn_CurrentSemesterId() AND v.limit_exceeded = 1) AS attendance_violations;
    SELECT academic_status, COUNT(*) AS students FROM dbo.Students GROUP BY academic_status;
    SELECT CAST(r.requested_at AS DATE) AS day, COUNT(*) AS requests FROM dbo.Registration_Requests r
    WHERE r.requested_at >= DATEADD(DAY, -29, CAST(SYSUTCDATETIME() AS DATE)) GROUP BY CAST(r.requested_at AS DATE) ORDER BY day;
END;
GO
/* ====================================================================== v2.1 overrides of core procedures */
/* FIX (v2.1): instructor assignment checks the instructor's timetable in the same semester (usp_AddScheduleSlot
   already checks it for new slots; a later assignment bypassed it). */
CREATE OR ALTER PROCEDURE dbo.usp_AssignInstructor @actor_user_id INT, @offering_id INT, @instructor_id INT, @teaching_role VARCHAR(15) AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50001, 'Administrator role required.', 1;
    BEGIN TRY
        BEGIN TRAN;
        DECLARE @sem INT = (SELECT semester_id FROM dbo.Course_Offerings WITH (UPDLOCK, HOLDLOCK) WHERE offering_id = @offering_id);
        DECLARE @clash NVARCHAR(400) = (SELECT STRING_AGG(z.course_code, ', ') FROM (SELECT DISTINCT c.course_code
            FROM dbo.Offering_Instructors other WITH (UPDLOCK, HOLDLOCK)
            JOIN dbo.Course_Offerings o ON o.offering_id = other.offering_id AND o.semester_id = @sem AND o.offering_status <> 'Cancelled' AND o.offering_id <> @offering_id
            JOIN dbo.Offering_Schedule s ON s.offering_id = o.offering_id
            JOIN dbo.Offering_Schedule mine ON mine.offering_id = @offering_id AND mine.day_of_week = s.day_of_week
                                           AND mine.start_time < s.end_time AND s.start_time < mine.end_time
            JOIN dbo.Courses c ON c.course_id = o.course_id
            WHERE other.instructor_id = @instructor_id) z);
        IF @clash IS NOT NULL BEGIN DECLARE @m1 NVARCHAR(500) = CONCAT(N'The instructor already teaches ', @clash, N' at that time.'); THROW 50475, @m1, 1; END
        INSERT dbo.Offering_Instructors(offering_id, instructor_id, teaching_role) VALUES (@offering_id, @instructor_id, @teaching_role);
        COMMIT;
    END TRY
    BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; THROW; END CATCH
END;
GO
/* FIX (v2.1): attendance sanction as a configurable academic policy (setting attendance_fail_on_limit, default 0 = no
   sanction, the previous behaviour). When it is 1 and the student is over the absence limit of the offering
   (vw_AttendanceSummary.limit_exceeded), finalization records the scheme's lowest failing band; the score is capped at
   that band's maximum so the band/score rule (trg_FinalGrades_Validate) still holds. Applies to corrections too, since
   every final grade is issued here. Otherwise identical to 04_procedures_grading.sql. */
CREATE OR ALTER PROCEDURE dbo.usp_IssueFinalGrade
    @enrollment_id INT, @author_user_id INT, @reason NVARCHAR(255), @override_final_score DECIMAL(5,2) = NULL,
    @new_final_grade_id INT OUTPUT AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF @@TRANCOUNT = 0 OR @@NESTLEVEL < 2 THROW 50135, 'usp_IssueFinalGrade is internal; use usp_FinalizeEnrollment or the correction workflow.', 1;
    DECLARE @offering INT, @scheme INT, @score DECIMAL(5,2), @sstatus VARCHAR(10), @band INT;
    SELECT @offering = o.offering_id, @scheme = o.grading_scheme_id
    FROM dbo.Enrollments e JOIN dbo.Course_Offerings o ON o.offering_id = e.offering_id WHERE e.enrollment_id = @enrollment_id;
    SET @sstatus = (SELECT scheme_status FROM dbo.Grading_Schemes WHERE grading_scheme_id = @scheme);
    IF @offering IS NULL THROW 50136, 'Enrollment not found.', 1;
    IF @sstatus IS NULL OR @sstatus NOT IN ('Published','Retired') THROW 50130, 'Grading scheme is not Published/Retired.', 1;
    IF @override_final_score IS NOT NULL SET @score = @override_final_score;
    ELSE BEGIN
        IF (SELECT ISNULL(SUM(weight_percent), 0) FROM dbo.Assessments WHERE offering_id = @offering) <> 100
            THROW 50131, 'Assessment weights must total 100.', 1;
        IF EXISTS (SELECT 1 FROM dbo.Assessments a WHERE a.offering_id = @offering
                   AND NOT EXISTS (SELECT 1 FROM dbo.Assessment_Results r WHERE r.enrollment_id = @enrollment_id
                                   AND r.assessment_id = a.assessment_id AND r.is_current = 1))
            THROW 50132, 'A current score is missing for an assessment; finalization blocked (D7).', 1;
        SELECT @score = CAST(ROUND(SUM(CAST(r.score AS DECIMAL(18,6)) / a.max_score * a.weight_percent), 2) AS DECIMAL(5,2))
        FROM dbo.Assessments a JOIN dbo.Assessment_Results r ON r.assessment_id = a.assessment_id AND r.enrollment_id = @enrollment_id AND r.is_current = 1
        WHERE a.offering_id = @offering;
    END
    IF dbo.fn_SettingInt('attendance_fail_on_limit', 0) = 1
       AND EXISTS (SELECT 1 FROM dbo.vw_AttendanceSummary WHERE enrollment_id = @enrollment_id AND limit_exceeded = 1)
    BEGIN
        DECLARE @fmax DECIMAL(5,2);
        SELECT TOP (1) @fmax = max_score FROM dbo.Grade_Scales WHERE grading_scheme_id = @scheme AND is_passing = 0 ORDER BY grade_point, min_score;
        IF @fmax IS NULL THROW 50137, 'The grading scheme has no failing band for the attendance sanction.', 1;
        IF @score > @fmax SET @score = @fmax;
        SET @reason = CASE WHEN LEN(LTRIM(RTRIM(ISNULL(@reason, N'')))) = 0 THEN N'Attendance limit exceeded'
                           ELSE LEFT(CONCAT(@reason, N' (attendance limit exceeded)'), 255) END;
        SELECT TOP (1) @band = grade_scale_id FROM dbo.Grade_Scales WHERE grading_scheme_id = @scheme AND is_passing = 0 AND @score BETWEEN min_score AND max_score ORDER BY grade_point;
    END
    IF @band IS NULL SELECT TOP (1) @band = grade_scale_id FROM dbo.Grade_Scales WHERE grading_scheme_id = @scheme AND @score BETWEEN min_score AND max_score;
    IF @band IS NULL THROW 50133, 'No grade band matches the score.', 1;
    IF EXISTS (SELECT 1 FROM dbo.Final_Grades WHERE enrollment_id = @enrollment_id) AND LEN(LTRIM(RTRIM(ISNULL(@reason, '')))) = 0
        THROW 50134, 'A correction requires a nonblank reason.', 1;
    UPDATE dbo.Final_Grades SET is_current = 0 WHERE enrollment_id = @enrollment_id AND is_current = 1;
    INSERT dbo.Final_Grades(enrollment_id, final_score, grade_scale_id, calculated_by_user_id, is_current, change_reason)
    VALUES (@enrollment_id, @score, @band, @author_user_id, 1, @reason);
    SET @new_final_grade_id = SCOPE_IDENTITY();
END;
GO
/* ====================================================================== settings (validates v2 keys) */
/* v2.2: changing repeat_policy needs @confirm_affected = the number of students it affects (usp_PreviewRepeatPolicyChange). */
CREATE OR ALTER PROCEDURE dbo.usp_SetSystemSetting @actor_user_id INT, @setting_key VARCHAR(100), @setting_value NVARCHAR(255), @confirm_affected INT = NULL AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50100, 'Administrator role required.', 1;
    DECLARE @type VARCHAR(10) = (SELECT value_type FROM dbo.System_Settings WHERE setting_key = @setting_key);
    IF @type IS NULL THROW 50101, 'Unknown setting.', 1;
    SET @setting_value = LTRIM(RTRIM(@setting_value));
    IF @type = 'int' AND TRY_CAST(@setting_value AS INT) IS NULL THROW 50102, 'Value must be int.', 1;
    IF @type = 'decimal' AND TRY_CAST(@setting_value AS DECIMAL(10,4)) IS NULL THROW 50102, 'Value must be decimal.', 1;
    IF @type = 'bool' AND @setting_value NOT IN ('0','1') THROW 50102, 'Value must be 0 or 1.', 1;
    IF @setting_key = 'repeat_policy' AND @setting_value NOT IN ('LATEST','BEST','ALL') THROW 50103, 'repeat_policy must be LATEST, BEST or ALL.', 1;
    IF @setting_key = 'repeat_policy' AND @setting_value <> dbo.fn_RepeatPolicy()
    BEGIN
        DECLARE @affected INT = (SELECT COUNT(*) FROM dbo.fn_RepeatPolicyImpact(@setting_value));
        IF @confirm_affected IS NULL OR @confirm_affected <> @affected
        BEGIN DECLARE @m1 NVARCHAR(300) = CONCAT(N'Changing the repeat policy affects ', @affected, N' students; Administrator confirmation required.'); THROW 50107, @m1, 1; END
    END
    IF @setting_key = 'gpa_max_points' AND TRY_CAST(@setting_value AS DECIMAL(10,4)) <> 4.00 THROW 50104, 'gpa_max_points is fixed at 4.00 in this model.', 1;
    IF @setting_key = 'score_decimal_places' AND TRY_CAST(@setting_value AS INT) <> 2 THROW 50104, 'score_decimal_places is fixed at 2.', 1;
    IF @setting_key = 'schema_version' THROW 50104, 'schema_version is maintained by the installation scripts.', 1;
    IF @setting_key = 'graduation_min_gpa' AND TRY_CAST(@setting_value AS DECIMAL(10,4)) NOT BETWEEN 0 AND 4 THROW 50105, 'graduation_min_gpa must be between 0 and 4.', 1;
    IF @setting_key = 'max_semester_credits' AND TRY_CAST(@setting_value AS DECIMAL(10,4)) NOT BETWEEN 1 AND 80 THROW 50105, 'max_semester_credits must be between 1 and 80.', 1;
    IF @setting_key = 'max_failed_logins' AND TRY_CAST(@setting_value AS INT) NOT BETWEEN 3 AND 20 THROW 50105, 'max_failed_logins must be between 3 and 20.', 1;
    IF @setting_key = 'lockout_minutes' AND TRY_CAST(@setting_value AS INT) NOT BETWEEN 1 AND 1440 THROW 50105, 'lockout_minutes must be between 1 and 1440.', 1;
    IF @setting_key IN ('current_semester_id','registration_semester_id') AND TRY_CAST(@setting_value AS INT) <> 0
       AND NOT EXISTS (SELECT 1 FROM dbo.Semesters WHERE semester_id = TRY_CAST(@setting_value AS INT))
        THROW 50106, 'Semester not found (use 0 for automatic).', 1;
    UPDATE dbo.System_Settings SET setting_value = @setting_value, updated_at = SYSUTCDATETIME(), updated_by_user_id = @actor_user_id
    WHERE setting_key = @setting_key;
END;
GO
/* Account summary of a student for the Registrar (or the student): no password data. */
CREATE OR ALTER PROCEDURE dbo.usp_GetStudentAccount @actor_user_id INT, @student_id INT AS
BEGIN
    SET NOCOUNT ON;
    IF dbo.fn_CanViewStudent(@actor_user_id, @student_id) = 0 THROW 50442, 'Not permitted.', 1;
    SELECT u.username, u.email, u.account_status, u.last_login_at
    FROM dbo.Students s JOIN dbo.Users u ON u.user_id = s.user_id WHERE s.student_id = @student_id;
END;
GO
/* ====================================================================== permissions for the application role */
GRANT SELECT ON dbo.Faculties TO app_service;
GRANT SELECT ON dbo.Program_Courses TO app_service;
GRANT SELECT ON dbo.Offering_Schedule TO app_service;
GRANT SELECT ON dbo.Exam_Schedule TO app_service;
GRANT SELECT ON dbo.Offering_Instructors TO app_service;
GRANT SELECT ON dbo.Attendance_Policies TO app_service;
GRANT SELECT ON dbo.Roles TO app_service;
GRANT SELECT ON dbo.vw_GraduationAudit TO app_service;
GRANT SELECT ON dbo.fn_ScheduleConflicts TO app_service;
-- Notifications, Registration_Requests, Transcript_Requests and Login_Events stay unreadable directly:
-- they are reached only through the procedures above, which check the actor.
DENY SELECT ON dbo.Notifications TO app_service;
DENY SELECT ON dbo.Registration_Requests TO app_service;
DENY SELECT ON dbo.Transcript_Requests TO app_service;
DENY SELECT ON dbo.Login_Events TO app_service;
DENY EXECUTE ON dbo.usp_Notify TO app_service;
GO
