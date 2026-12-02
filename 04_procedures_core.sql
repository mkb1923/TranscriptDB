/* 04_procedures_core.sql - accounts, structure, grading schemes, offerings, registration.
   Conventions: every write procedure takes @actor_user_id and authorizes it through User_Roles
   (decision D4 - the application uses one SQL login). Errors use THROW 50xxx. */
USE TranscriptDB;
GO
SET QUOTED_IDENTIFIER ON; SET ANSI_NULLS ON;
GO
CREATE OR ALTER FUNCTION dbo.fn_HasRole(@user_id INT, @role_name NVARCHAR(50)) RETURNS BIT
AS BEGIN
    RETURN CASE WHEN EXISTS (SELECT 1 FROM dbo.Users u
                             JOIN dbo.User_Roles ur ON ur.user_id = u.user_id
                             JOIN dbo.Roles r ON r.role_id = ur.role_id
                             WHERE u.user_id = @user_id AND u.account_status = 'Active' AND r.role_name = @role_name)
                THEN 1 ELSE 0 END;
END;
GO
CREATE OR ALTER FUNCTION dbo.fn_IsAssignedInstructor(@user_id INT, @offering_id INT) RETURNS BIT
AS BEGIN
    RETURN CASE WHEN dbo.fn_HasRole(@user_id, N'Instructor') = 1 AND EXISTS (
                SELECT 1 FROM dbo.Instructors i JOIN dbo.Offering_Instructors oi ON oi.instructor_id = i.instructor_id
                WHERE i.user_id = @user_id AND oi.offering_id = @offering_id) THEN 1 ELSE 0 END;
END;
GO
/* ---------------- accounts ---------------- */
CREATE OR ALTER PROCEDURE dbo.usp_GetLoginInfo @username NVARCHAR(50) AS
BEGIN
    SET NOCOUNT ON;
    SELECT u.user_id, u.username, u.password_hash, u.account_status,
           (SELECT STRING_AGG(r.role_name, ',') FROM dbo.User_Roles ur JOIN dbo.Roles r ON r.role_id = ur.role_id WHERE ur.user_id = u.user_id) AS roles,
           (SELECT s.student_id FROM dbo.Students s WHERE s.user_id = u.user_id) AS student_id,
           (SELECT i.instructor_id FROM dbo.Instructors i WHERE i.user_id = u.user_id) AS instructor_id
    FROM dbo.Users u WHERE u.username = @username;
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_RecordLogin @user_id INT AS
BEGIN
    SET NOCOUNT ON;
    UPDATE dbo.Users SET last_login_at = SYSUTCDATETIME() WHERE user_id = @user_id AND account_status = 'Active';
END;
GO
/* Sets a password verifier (the application hashes; plaintext never reaches SQL Server - D3). */
CREATE OR ALTER PROCEDURE dbo.usp_SetPasswordHash @actor_user_id INT, @user_id INT, @password_hash VARBINARY(256) AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    -- FIX (security): the self-service path requires an Active account (a Locked/Closed user could otherwise
    -- reset their own verifier); empty verifiers are rejected; an unknown user is reported.
    IF NOT ((@actor_user_id = @user_id AND EXISTS (SELECT 1 FROM dbo.Users WHERE user_id = @actor_user_id AND account_status = 'Active'))
            OR dbo.fn_HasRole(@actor_user_id, N'Administrator') = 1) THROW 50004, 'Not permitted.', 1;
    IF @password_hash IS NULL OR DATALENGTH(@password_hash) = 0 THROW 50005, 'A password verifier is required.', 1;
    UPDATE dbo.Users SET password_hash = @password_hash WHERE user_id = @user_id;
    IF @@ROWCOUNT = 0 THROW 50006, 'User not found.', 1;
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_CreateUser
    @actor_user_id INT, @username NVARCHAR(50), @email NVARCHAR(255), @password_hash VARBINARY(256),
    @new_user_id INT OUTPUT AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50001, 'Administrator role required.', 1;
    INSERT dbo.Users(username, email, password_hash, account_status) VALUES (@username, @email, @password_hash, 'Active');
    SET @new_user_id = SCOPE_IDENTITY();
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_AssignRole @actor_user_id INT, @user_id INT, @role_name NVARCHAR(50) AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50001, 'Administrator role required.', 1;
    DECLARE @rid INT = (SELECT role_id FROM dbo.Roles WHERE role_name = @role_name);
    IF @rid IS NULL THROW 50002, 'Unknown role.', 1;
    IF NOT EXISTS (SELECT 1 FROM dbo.User_Roles WHERE user_id = @user_id AND role_id = @rid)
        INSERT dbo.User_Roles(user_id, role_id) VALUES (@user_id, @rid);
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_SetAccountStatus @actor_user_id INT, @user_id INT, @status VARCHAR(10) AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50001, 'Administrator role required.', 1;
    IF @status NOT IN ('Active','Locked','Closed') THROW 50003, 'Invalid account status.', 1;
    UPDATE dbo.Users SET account_status = @status WHERE user_id = @user_id;   -- academic data untouched
END;
GO
/* FIX (missing procedure): roles could be granted but never revoked through the API. */
CREATE OR ALTER PROCEDURE dbo.usp_RevokeRole @actor_user_id INT, @user_id INT, @role_name NVARCHAR(50) AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50001, 'Administrator role required.', 1;
    IF @actor_user_id = @user_id AND @role_name = N'Administrator' THROW 50007, 'An administrator cannot revoke their own Administrator role.', 1;
    DELETE ur FROM dbo.User_Roles ur JOIN dbo.Roles r ON r.role_id = ur.role_id
    WHERE ur.user_id = @user_id AND r.role_name = @role_name;
    IF @@ROWCOUNT = 0 THROW 50008, 'The user does not have this role.', 1;
END;
GO
/* ---------------- structure ---------------- */
/* FIX (missing procedures): app_service has no direct DML (06_security.sql), so every reference/master
   table the application maintains needs a procedure. Administrator for structure; Registrar or
   Administrator for student records (official records). */
CREATE OR ALTER PROCEDURE dbo.usp_CreateDepartment @actor_user_id INT, @department_code VARCHAR(10), @department_name NVARCHAR(150),
    @department_id INT OUTPUT AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50001, 'Administrator role required.', 1;
    INSERT dbo.Departments(department_code, department_name) VALUES (@department_code, @department_name);
    SET @department_id = SCOPE_IDENTITY();
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_CreateProgram @actor_user_id INT, @department_id INT, @program_code VARCHAR(10),
    @program_name NVARCHAR(150), @degree_level VARCHAR(15), @required_credits DECIMAL(5,1), @program_id INT OUTPUT AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50001, 'Administrator role required.', 1;
    INSERT dbo.Programs(department_id, program_code, program_name, degree_level, required_credits)
    VALUES (@department_id, @program_code, @program_name, @degree_level, @required_credits);
    SET @program_id = SCOPE_IDENTITY();
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_CreateAcademicYear @actor_user_id INT, @year_label VARCHAR(9), @start_date DATE, @end_date DATE,
    @academic_year_id INT OUTPUT AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50001, 'Administrator role required.', 1;
    INSERT dbo.Academic_Years(year_label, start_date, end_date) VALUES (@year_label, @start_date, @end_date);
    SET @academic_year_id = SCOPE_IDENTITY();
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_CreateSemester @actor_user_id INT, @academic_year_id INT, @term_name VARCHAR(10),
    @start_date DATE, @end_date DATE, @semester_id INT OUTPUT AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50001, 'Administrator role required.', 1;
    INSERT dbo.Semesters(academic_year_id, term_name, start_date, end_date) VALUES (@academic_year_id, @term_name, @start_date, @end_date); -- trigger: inside the year
    SET @semester_id = SCOPE_IDENTITY();
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_SetSemesterActive @actor_user_id INT, @semester_id INT, @is_active BIT AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50001, 'Administrator role required.', 1;
    UPDATE dbo.Semesters SET is_active = @is_active WHERE semester_id = @semester_id;
    IF @@ROWCOUNT = 0 THROW 50025, 'Semester not found.', 1;
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_CreateCourse @actor_user_id INT, @department_id INT, @course_code VARCHAR(12),
    @course_name NVARCHAR(150), @credits DECIMAL(3,1), @course_id INT OUTPUT AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50001, 'Administrator role required.', 1;
    INSERT dbo.Courses(department_id, course_code, course_name, credits) VALUES (@department_id, @course_code, @course_name, @credits);
    SET @course_id = SCOPE_IDENTITY();
END;
GO
/* Courses are never deleted (trg_NoDelete_Courses); they are deactivated. Offerings keep their credit snapshot (A8). */
CREATE OR ALTER PROCEDURE dbo.usp_SetCourseActive @actor_user_id INT, @course_id INT, @is_active BIT AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50001, 'Administrator role required.', 1;
    UPDATE dbo.Courses SET is_active = @is_active WHERE course_id = @course_id;
    IF @@ROWCOUNT = 0 THROW 50026, 'Course not found.', 1;
END;
GO
/* Creates the Students row for an existing user and gives the user the Student role (one transaction). */
CREATE OR ALTER PROCEDURE dbo.usp_CreateStudent @actor_user_id INT, @user_id INT, @student_number VARCHAR(20),
    @first_name NVARCHAR(100), @last_name NVARCHAR(100), @date_of_birth DATE = NULL, @program_id INT, @admission_semester_id INT,
    @student_id INT OUTPUT AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF NOT (dbo.fn_HasRole(@actor_user_id, N'Registrar') = 1 OR dbo.fn_HasRole(@actor_user_id, N'Administrator') = 1)
        THROW 50027, 'Registrar or Administrator role required.', 1;
    BEGIN TRY
        BEGIN TRAN;
        INSERT dbo.Students(user_id, student_number, first_name, last_name, date_of_birth, program_id, admission_semester_id, academic_status)
        VALUES (@user_id, @student_number, @first_name, @last_name, @date_of_birth, @program_id, @admission_semester_id, 'Active');
        SET @student_id = SCOPE_IDENTITY();
        INSERT dbo.User_Roles(user_id, role_id)
        SELECT @user_id, r.role_id FROM dbo.Roles r
        WHERE r.role_name = N'Student' AND NOT EXISTS (SELECT 1 FROM dbo.User_Roles ur WHERE ur.user_id = @user_id AND ur.role_id = r.role_id);
        COMMIT;
    END TRY
    BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; THROW; END CATCH
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_CreateInstructor @actor_user_id INT, @user_id INT, @department_id INT,
    @first_name NVARCHAR(100), @last_name NVARCHAR(100), @academic_title NVARCHAR(50) = NULL, @instructor_id INT OUTPUT AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50001, 'Administrator role required.', 1;
    BEGIN TRY
        BEGIN TRAN;
        INSERT dbo.Instructors(user_id, department_id, first_name, last_name, academic_title)
        VALUES (@user_id, @department_id, @first_name, @last_name, @academic_title);
        SET @instructor_id = SCOPE_IDENTITY();
        INSERT dbo.User_Roles(user_id, role_id)
        SELECT @user_id, r.role_id FROM dbo.Roles r
        WHERE r.role_name = N'Instructor' AND NOT EXISTS (SELECT 1 FROM dbo.User_Roles ur WHERE ur.user_id = @user_id AND ur.role_id = r.role_id);
        COMMIT;
    END TRY
    BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; THROW; END CATCH
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_AddPrerequisite @actor_user_id INT, @course_id INT, @prerequisite_course_id INT AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50001, 'Administrator role required.', 1;
    INSERT dbo.Course_Prerequisites(course_id, prerequisite_course_id) VALUES (@course_id, @prerequisite_course_id); -- trigger rejects cycles
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_RemovePrerequisite @actor_user_id INT, @course_id INT, @prerequisite_course_id INT AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50001, 'Administrator role required.', 1;
    DELETE dbo.Course_Prerequisites WHERE course_id = @course_id AND prerequisite_course_id = @prerequisite_course_id;
END;
GO
/* ---------------- grading schemes ---------------- */
CREATE OR ALTER PROCEDURE dbo.usp_CreateGradingScheme @actor_user_id INT, @scheme_name NVARCHAR(30), @version_number INT,
    @grading_scheme_id INT OUTPUT AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50001, 'Administrator role required.', 1;
    INSERT dbo.Grading_Schemes(scheme_name, version_number, scheme_status) VALUES (@scheme_name, @version_number, 'Draft');
    SET @grading_scheme_id = SCOPE_IDENTITY();
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_AddGradeBand @actor_user_id INT, @grading_scheme_id INT, @letter_grade VARCHAR(2),
    @min_score DECIMAL(5,2), @max_score DECIMAL(5,2), @grade_point DECIMAL(3,2), @is_passing BIT AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50001, 'Administrator role required.', 1;
    INSERT dbo.Grade_Scales(grading_scheme_id, letter_grade, min_score, max_score, grade_point, is_passing)
    VALUES (@grading_scheme_id, @letter_grade, @min_score, @max_score, @grade_point, @is_passing);  -- trigger: Draft only
END;
GO
/* Publish: bands must be disjoint and gap-free at 0.01 precision, covering 0.00-100.00. */
CREATE OR ALTER PROCEDURE dbo.usp_PublishGradingScheme @actor_user_id INT, @grading_scheme_id INT AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50001, 'Administrator role required.', 1;
    BEGIN TRY
        BEGIN TRAN;
        IF NOT EXISTS (SELECT 1 FROM dbo.Grading_Schemes WITH (UPDLOCK, HOLDLOCK) WHERE grading_scheme_id = @grading_scheme_id AND scheme_status = 'Draft')
            THROW 50010, 'Only a Draft scheme can be published.', 1;
        DECLARE @bad INT;
        ;WITH b AS (SELECT min_score, max_score, LAG(max_score) OVER (ORDER BY min_score) AS prev_max
                    FROM dbo.Grade_Scales WHERE grading_scheme_id = @grading_scheme_id)
        SELECT @bad = COUNT(*) FROM b WHERE (prev_max IS NULL AND min_score <> 0) OR (prev_max IS NOT NULL AND min_score <> prev_max + 0.01);
        IF @bad > 0 OR NOT EXISTS (SELECT 1 FROM dbo.Grade_Scales WHERE grading_scheme_id = @grading_scheme_id)
            THROW 50011, 'Bands must start at 0.00 and be gap-free and disjoint at 0.01 precision.', 1;
        IF (SELECT MAX(max_score) FROM dbo.Grade_Scales WHERE grading_scheme_id = @grading_scheme_id) <> 100
            THROW 50012, 'Bands must end at 100.00.', 1;
        UPDATE dbo.Grading_Schemes SET scheme_status = 'Published' WHERE grading_scheme_id = @grading_scheme_id;
        COMMIT;
    END TRY
    BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; THROW; END CATCH
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_RetireGradingScheme @actor_user_id INT, @grading_scheme_id INT AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50001, 'Administrator role required.', 1;
    UPDATE dbo.Grading_Schemes SET scheme_status = 'Retired' WHERE grading_scheme_id = @grading_scheme_id AND scheme_status = 'Published';
    IF @@ROWCOUNT = 0 THROW 50013, 'Only a Published scheme can be retired.', 1;
END;
GO
/* ---------------- offerings ---------------- */
CREATE OR ALTER PROCEDURE dbo.usp_CreateOffering
    @actor_user_id INT, @course_id INT, @semester_id INT, @section_code VARCHAR(5), @grading_scheme_id INT,
    @capacity INT, @registration_opens_at DATETIME2, @registration_closes_at DATETIME2,
    @max_allowed_absences INT, @excused_counts_as_absence BIT = 0, @offering_id INT OUTPUT AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50001, 'Administrator role required.', 1;
    BEGIN TRY
        BEGIN TRAN;
        IF NOT EXISTS (SELECT 1 FROM dbo.Grading_Schemes WHERE grading_scheme_id = @grading_scheme_id AND scheme_status = 'Published')
            THROW 50020, 'Offering requires a Published grading scheme.', 1;
        IF NOT EXISTS (SELECT 1 FROM dbo.Courses WHERE course_id = @course_id AND is_active = 1)
            THROW 50021, 'Course is not active.', 1;
        IF NOT EXISTS (SELECT 1 FROM dbo.Semesters WHERE semester_id = @semester_id AND is_active = 1)
            THROW 50022, 'Semester is not active.', 1;
        INSERT dbo.Course_Offerings(course_id, semester_id, section_code, grading_scheme_id, credits_at_offering, capacity,
                                    registration_opens_at, registration_closes_at, offering_status)
        SELECT @course_id, @semester_id, @section_code, @grading_scheme_id, c.credits, @capacity,
               @registration_opens_at, @registration_closes_at, 'Planned'
        FROM dbo.Courses c WHERE c.course_id = @course_id;      -- credit snapshot (A8)
        SET @offering_id = SCOPE_IDENTITY();
        INSERT dbo.Attendance_Policies(offering_id, max_allowed_absences, excused_counts_as_absence)
        VALUES (@offering_id, @max_allowed_absences, @excused_counts_as_absence);   -- same transaction (A7)
        COMMIT;
    END TRY
    BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; THROW; END CATCH
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_AssignInstructor @actor_user_id INT, @offering_id INT, @instructor_id INT, @teaching_role VARCHAR(15) AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50001, 'Administrator role required.', 1;
    INSERT dbo.Offering_Instructors(offering_id, instructor_id, teaching_role) VALUES (@offering_id, @instructor_id, @teaching_role);
END;
GO
/* FIX (missing procedure): instructor assignments could be added but not removed. Kept once grades exist. */
CREATE OR ALTER PROCEDURE dbo.usp_UnassignInstructor @actor_user_id INT, @offering_id INT, @instructor_id INT AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50001, 'Administrator role required.', 1;
    IF EXISTS (SELECT 1 FROM dbo.Assessment_Results r JOIN dbo.Enrollments e ON e.enrollment_id = r.enrollment_id WHERE e.offering_id = @offering_id)
        THROW 50033, 'Instructor assignments are kept once grades exist (audit trail).', 1;
    IF (SELECT offering_status FROM dbo.Course_Offerings WHERE offering_id = @offering_id) = 'Open'
       AND (SELECT COUNT(*) FROM dbo.Offering_Instructors WHERE offering_id = @offering_id) = 1
        THROW 50034, 'An Open offering must keep at least one instructor.', 1;
    DELETE dbo.Offering_Instructors WHERE offering_id = @offering_id AND instructor_id = @instructor_id;
    IF @@ROWCOUNT = 0 THROW 50035, 'Assignment not found.', 1;
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_SetOfferingStatus @actor_user_id INT, @offering_id INT, @new_status VARCHAR(10) AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50001, 'Administrator role required.', 1;
    DECLARE @old VARCHAR(10) = (SELECT offering_status FROM dbo.Course_Offerings WHERE offering_id = @offering_id);
    IF @old IS NULL THROW 50030, 'Offering not found.', 1;
    IF @new_status NOT IN ('Planned','Open','Closed','Finished','Cancelled') THROW 50031, 'Invalid status.', 1;
    IF @new_status = 'Open' AND NOT EXISTS (SELECT 1 FROM dbo.Offering_Instructors WHERE offering_id = @offering_id)
        THROW 50032, 'At least one instructor is required before opening.', 1;
    -- FIX (2026-12-02): cancelling an offering also ends its Registered enrollments (-> Dropped: no transcript line,
    -- no capacity, no re-registration because the offering is no longer Open). Completed / Withdrawn enrollments
    -- and all grades stay as they are. Both changes happen in one transaction.
    BEGIN TRY
        BEGIN TRAN;
        UPDATE dbo.Course_Offerings SET offering_status = @new_status WHERE offering_id = @offering_id;
        IF @new_status = 'Cancelled'
            UPDATE dbo.Enrollments SET enrollment_status = 'Dropped'
            WHERE offering_id = @offering_id AND enrollment_status = 'Registered';
        COMMIT;
    END TRY
    BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; THROW; END CATCH
END;
GO
/* ---------------- registration ---------------- */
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
    BEGIN TRY
        BEGIN TRAN;
        -- serialise competing registrations for this offering (capacity / duplicates)
        DECLARE @course_id INT, @semester_id INT, @status VARCHAR(10), @cap INT, @opens DATETIME2, @closes DATETIME2;
        SELECT @course_id = course_id, @semester_id = semester_id, @status = offering_status, @cap = capacity,
               @opens = registration_opens_at, @closes = registration_closes_at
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
        -- A9: one non-Dropped enrollment per student, course and semester across sections
        IF EXISTS (SELECT 1 FROM dbo.Enrollments e JOIN dbo.Course_Offerings o ON o.offering_id = e.offering_id
                   WHERE e.student_id = @student_id AND o.course_id = @course_id AND o.semester_id = @semester_id
                     AND e.enrollment_status <> 'Dropped' AND e.offering_id <> @offering_id)
            THROW 50049, 'Already enrolled in another section of this course this semester (A9).', 1;
        DECLARE @existing INT, @existing_status VARCHAR(10);
        SELECT @existing = enrollment_id, @existing_status = enrollment_status FROM dbo.Enrollments WHERE student_id = @student_id AND offering_id = @offering_id;
        IF @existing IS NOT NULL AND @existing_status <> 'Dropped' THROW 50050, 'Already enrolled in this offering.', 1;
        -- capacity: Dropped rows do not consume places
        IF @cap IS NOT NULL AND (SELECT COUNT(*) FROM dbo.Enrollments WHERE offering_id = @offering_id AND enrollment_status <> 'Dropped') >= @cap
            THROW 50051, 'Offering is full.', 1;
        -- direct prerequisites passed (any completed attempt with a current passing grade)
        IF EXISTS (SELECT 1 FROM dbo.Course_Prerequisites cp
                   WHERE cp.course_id = @course_id
                     AND NOT EXISTS (SELECT 1 FROM dbo.fn_PassedCourses(@student_id) p WHERE p.course_id = cp.prerequisite_course_id))
            THROW 50052, 'Direct prerequisites not satisfied.', 1;
        IF @existing IS NULL
            INSERT dbo.Enrollments(student_id, offering_id, enrollment_status) VALUES (@student_id, @offering_id, 'Registered');
        ELSE
            UPDATE dbo.Enrollments SET enrollment_status = 'Registered', enrolled_at = SYSUTCDATETIME() WHERE enrollment_id = @existing;  -- re-entry reactivates (D8)
        COMMIT;
    END TRY
    BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; THROW; END CATCH
END;
GO
/* Student drop inside the window -> Dropped. (D6) */
CREATE OR ALTER PROCEDURE dbo.usp_DropEnrollment @actor_user_id INT, @enrollment_id INT AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @stu_user INT, @status VARCHAR(10), @closes DATETIME2;
    SELECT @stu_user = s.user_id, @status = e.enrollment_status, @closes = o.registration_closes_at
    FROM dbo.Enrollments e JOIN dbo.Students s ON s.student_id = e.student_id JOIN dbo.Course_Offerings o ON o.offering_id = e.offering_id
    WHERE e.enrollment_id = @enrollment_id;
    IF @stu_user IS NULL THROW 50060, 'Enrollment not found.', 1;
    DECLARE @is_reg BIT = dbo.fn_HasRole(@actor_user_id, N'Registrar');
    -- FIX (security): same rule as usp_RegisterStudent - the student path needs an Active account with the Student role
    IF NOT (@is_reg = 1 OR (@actor_user_id = @stu_user AND dbo.fn_HasRole(@actor_user_id, N'Student') = 1)) THROW 50061, 'Not permitted.', 1;
    IF @status <> 'Registered' THROW 50062, 'Only a Registered enrollment can be dropped.', 1;
    IF @is_reg = 0 AND SYSUTCDATETIME() > @closes THROW 50063, 'Drop window has closed; ask the Registrar to withdraw.', 1;
    IF EXISTS (SELECT 1 FROM dbo.Assessment_Results WHERE enrollment_id = @enrollment_id)
        THROW 50064, 'Enrollment already has results; use Withdraw.', 1;
    UPDATE dbo.Enrollments SET enrollment_status = 'Dropped' WHERE enrollment_id = @enrollment_id;
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_WithdrawEnrollment @actor_user_id INT, @enrollment_id INT AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Registrar') = 0 THROW 50070, 'Registrar role required.', 1;
    UPDATE dbo.Enrollments SET enrollment_status = 'Withdrawn' WHERE enrollment_id = @enrollment_id AND enrollment_status = 'Registered';
    IF @@ROWCOUNT = 0 THROW 50071, 'Only a Registered enrollment can be withdrawn.', 1;
END;
GO
/* ---------------- student status / graduation (decision D2) ---------------- */
CREATE OR ALTER PROCEDURE dbo.usp_SetStudentStatus @actor_user_id INT, @student_id INT, @new_status VARCHAR(12) AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Registrar') = 0 THROW 50080, 'Registrar role required.', 1;
    IF @new_status NOT IN ('Active','Withdrawn','Suspended') THROW 50081, 'Use usp_GraduateStudent to graduate.', 1;
    UPDATE dbo.Students SET academic_status = @new_status WHERE student_id = @student_id AND academic_status <> 'Graduated';
    IF @@ROWCOUNT = 0 THROW 50082, 'Student not found or already Graduated.', 1;
END;
GO
/* Registrar-only. Checks chronology (Phase 1) and that the student is Active; credits/GPA are shown
   in vw_GraduationReview for the Registrar's decision - no other criteria are invented. */
CREATE OR ALTER PROCEDURE dbo.usp_GraduateStudent @actor_user_id INT, @student_id INT, @graduation_semester_id INT AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Registrar') = 0 THROW 50090, 'Registrar role required.', 1;
    BEGIN TRY
        BEGIN TRAN;
        DECLARE @status VARCHAR(12), @adm_start DATE;
        SELECT @status = s.academic_status, @adm_start = a.start_date
        FROM dbo.Students s WITH (UPDLOCK) JOIN dbo.Semesters a ON a.semester_id = s.admission_semester_id WHERE s.student_id = @student_id;
        IF @status IS NULL THROW 50091, 'Student not found.', 1;
        IF @status <> 'Active' THROW 50092, 'Only an Active student can be graduated.', 1;
        DECLARE @grad_start DATE = (SELECT start_date FROM dbo.Semesters WHERE semester_id = @graduation_semester_id);
        IF @grad_start IS NULL THROW 50093, 'Graduation semester not found.', 1;
        IF @grad_start < @adm_start THROW 50094, 'Graduation semester precedes admission semester.', 1;
        UPDATE dbo.Students SET academic_status = 'Graduated', graduation_semester_id = @graduation_semester_id WHERE student_id = @student_id;
        COMMIT;
    END TRY
    BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; THROW; END CATCH
END;
GO
/* ---------------- settings ---------------- */
CREATE OR ALTER PROCEDURE dbo.usp_SetSystemSetting @actor_user_id INT, @setting_key VARCHAR(100), @setting_value NVARCHAR(255) AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50100, 'Administrator role required.', 1;
    DECLARE @type VARCHAR(10) = (SELECT value_type FROM dbo.System_Settings WHERE setting_key = @setting_key);
    IF @type IS NULL THROW 50101, 'Unknown setting.', 1;
    IF @type = 'int' AND TRY_CAST(@setting_value AS INT) IS NULL THROW 50102, 'Value must be int.', 1;
    IF @type = 'decimal' AND TRY_CAST(@setting_value AS DECIMAL(10,4)) IS NULL THROW 50102, 'Value must be decimal.', 1;
    IF @type = 'bool' AND @setting_value NOT IN ('0','1') THROW 50102, 'Value must be 0 or 1.', 1;
    IF @setting_key = 'repeat_policy' AND @setting_value NOT IN ('LATEST','BEST','ALL') THROW 50103, 'repeat_policy must be LATEST, BEST or ALL.', 1;
    IF @setting_key = 'gpa_max_points' AND TRY_CAST(@setting_value AS DECIMAL(10,4)) <> 4.00 THROW 50104, 'gpa_max_points is fixed at 4.00 in this model.', 1;
    IF @setting_key = 'score_decimal_places' AND TRY_CAST(@setting_value AS INT) <> 2 THROW 50104, 'score_decimal_places is fixed at 2.', 1;
    UPDATE dbo.System_Settings SET setting_value = @setting_value, updated_at = SYSUTCDATETIME(), updated_by_user_id = @actor_user_id
    WHERE setting_key = @setting_key;
END;
GO
