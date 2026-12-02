/* 01_schema.sql - 25 tables (24 from Phase 1 + Grade_Correction_Requests, approved decision D1)
   Column sources: Phase 1 DDL / ER+UML figures / report text. Columns whose name or type
   the report does not state are marked  -- [NAME]  (implementation decision, see README). */
USE TranscriptDB;
GO
SET QUOTED_IDENTIFIER ON; SET ANSI_NULLS ON;
GO
/* ---------- Level 0 ---------- */
CREATE TABLE dbo.Roles (
    role_id INT IDENTITY(1,1) PRIMARY KEY,
    role_name NVARCHAR(50) NOT NULL UNIQUE,
    description NVARCHAR(255) NULL                               -- [NAME] type
);
CREATE TABLE dbo.Departments (
    department_id INT IDENTITY(1,1) PRIMARY KEY,
    department_code VARCHAR(10) NOT NULL UNIQUE,
    department_name NVARCHAR(150) NOT NULL UNIQUE                -- [NAME] type
);
CREATE TABLE dbo.Academic_Years (
    academic_year_id INT IDENTITY(1,1) PRIMARY KEY,
    year_label VARCHAR(9) NOT NULL UNIQUE,
    start_date DATE NOT NULL,                                    -- [NAME]
    end_date DATE NOT NULL,                                      -- [NAME]
    CHECK (end_date > start_date)
);
CREATE TABLE dbo.Grading_Schemes (
    grading_scheme_id INT IDENTITY(1,1) PRIMARY KEY,
    scheme_name NVARCHAR(30) NOT NULL,
    version_number INT NOT NULL CHECK (version_number > 0),
    scheme_status VARCHAR(10) NOT NULL
        CHECK (scheme_status IN ('Draft','Published','Retired')),
    UNIQUE (scheme_name, version_number)
);
CREATE TABLE dbo.Difficulty_Bands (
    band_id INT IDENTITY(1,1) PRIMARY KEY,
    band_name VARCHAR(10) NOT NULL UNIQUE,
    min_average DECIMAL(5,2) NOT NULL,
    max_average DECIMAL(5,2) NOT NULL,
    CHECK (min_average >= 0 AND min_average <= max_average AND max_average <= 100)
);
CREATE TABLE dbo.Users (
    user_id INT IDENTITY(1,1) PRIMARY KEY,
    username NVARCHAR(50) NOT NULL UNIQUE,
    email NVARCHAR(255) NOT NULL UNIQUE,
    password_hash VARBINARY(256) NOT NULL,
    account_status VARCHAR(10) NOT NULL
        CHECK (account_status IN ('Active','Locked','Closed')),
    created_at DATETIME2 NOT NULL DEFAULT SYSUTCDATETIME(),
    last_login_at DATETIME2 NULL
);
GO
/* ---------- Level 1 ---------- */
CREATE TABLE dbo.Programs (
    program_id INT IDENTITY(1,1) PRIMARY KEY,
    department_id INT NOT NULL REFERENCES dbo.Departments(department_id),
    program_code VARCHAR(10) NOT NULL UNIQUE,
    program_name NVARCHAR(150) NOT NULL,                         -- [NAME]
    degree_level VARCHAR(15) NOT NULL
        CHECK (degree_level IN ('Associate','Bachelor','Master','Doctorate')),
    required_credits DECIMAL(5,1) NOT NULL CHECK (required_credits > 0)
);
CREATE TABLE dbo.Semesters (
    semester_id INT IDENTITY(1,1) PRIMARY KEY,
    academic_year_id INT NOT NULL REFERENCES dbo.Academic_Years(academic_year_id),
    term_name VARCHAR(10) NOT NULL CHECK (term_name IN ('Fall','Spring','Summer')),
    start_date DATE NOT NULL,
    end_date DATE NOT NULL,                                      -- [NAME]
    is_active BIT NOT NULL DEFAULT 1,
    UNIQUE (academic_year_id, term_name),
    CHECK (end_date > start_date)
);
CREATE TABLE dbo.Courses (
    course_id INT IDENTITY(1,1) PRIMARY KEY,
    department_id INT NOT NULL REFERENCES dbo.Departments(department_id),
    course_code VARCHAR(12) NOT NULL UNIQUE,
    course_name NVARCHAR(150) NOT NULL,
    credits DECIMAL(3,1) NOT NULL CHECK (credits > 0),
    is_active BIT NOT NULL DEFAULT 1
);
CREATE TABLE dbo.Grade_Scales (
    grade_scale_id INT IDENTITY(1,1) PRIMARY KEY,
    grading_scheme_id INT NOT NULL REFERENCES dbo.Grading_Schemes(grading_scheme_id),
    letter_grade VARCHAR(2) NOT NULL,
    min_score DECIMAL(5,2) NOT NULL,
    max_score DECIMAL(5,2) NOT NULL,
    grade_point DECIMAL(3,2) NOT NULL CHECK (grade_point BETWEEN 0 AND 4),
    is_passing BIT NOT NULL,                                     -- used by Phase 1 Q5; missing from figures
    UNIQUE (grading_scheme_id, letter_grade),
    CHECK (min_score >= 0 AND min_score <= max_score AND max_score <= 100),
    CHECK (is_passing = 1 OR grade_point = 0)                    -- failed bands = 0.00
);
CREATE TABLE dbo.User_Roles (
    user_id INT NOT NULL REFERENCES dbo.Users(user_id),
    role_id INT NOT NULL REFERENCES dbo.Roles(role_id),
    assigned_at DATETIME2 NOT NULL DEFAULT SYSUTCDATETIME(),
    PRIMARY KEY (user_id, role_id)
);
CREATE TABLE dbo.System_Settings (
    setting_key VARCHAR(100) NOT NULL PRIMARY KEY,               -- natural PK (Phase 1)
    setting_value NVARCHAR(255) NOT NULL,
    value_type VARCHAR(10) NOT NULL CHECK (value_type IN ('int','decimal','string','bool')),
    description NVARCHAR(255) NULL,
    updated_at DATETIME2 NOT NULL DEFAULT SYSUTCDATETIME(),
    updated_by_user_id INT NULL REFERENCES dbo.Users(user_id)   -- NULL only for bootstrap
);
GO
/* ---------- Level 2 ---------- */
CREATE TABLE dbo.Students (
    student_id INT IDENTITY(1,1) PRIMARY KEY,
    user_id INT NOT NULL UNIQUE REFERENCES dbo.Users(user_id),
    student_number VARCHAR(20) NOT NULL UNIQUE,
    first_name NVARCHAR(100) NOT NULL,
    last_name NVARCHAR(100) NOT NULL,
    date_of_birth DATE NULL,
    program_id INT NOT NULL REFERENCES dbo.Programs(program_id),
    admission_semester_id INT NOT NULL REFERENCES dbo.Semesters(semester_id),
    academic_status VARCHAR(12) NOT NULL
        CHECK (academic_status IN ('Active','Graduated','Withdrawn','Suspended')),
    graduation_semester_id INT NULL REFERENCES dbo.Semesters(semester_id),
    CHECK ((academic_status = 'Graduated' AND graduation_semester_id IS NOT NULL) OR
           (academic_status <> 'Graduated' AND graduation_semester_id IS NULL))
);
CREATE TABLE dbo.Instructors (
    instructor_id INT IDENTITY(1,1) PRIMARY KEY,
    user_id INT NOT NULL UNIQUE REFERENCES dbo.Users(user_id),
    department_id INT NOT NULL REFERENCES dbo.Departments(department_id),
    first_name NVARCHAR(100) NOT NULL,                           -- [NAME] not stated for Instructors
    last_name NVARCHAR(100) NOT NULL,                            -- [NAME]
    academic_title NVARCHAR(50) NULL
);
CREATE TABLE dbo.Course_Prerequisites (
    course_id INT NOT NULL REFERENCES dbo.Courses(course_id),
    prerequisite_course_id INT NOT NULL REFERENCES dbo.Courses(course_id),
    PRIMARY KEY (course_id, prerequisite_course_id),
    CHECK (course_id <> prerequisite_course_id)
);
CREATE TABLE dbo.Course_Offerings (
    offering_id INT IDENTITY(1,1) PRIMARY KEY,
    course_id INT NOT NULL REFERENCES dbo.Courses(course_id),
    semester_id INT NOT NULL REFERENCES dbo.Semesters(semester_id),
    section_code VARCHAR(5) NOT NULL DEFAULT 'A',
    grading_scheme_id INT NOT NULL REFERENCES dbo.Grading_Schemes(grading_scheme_id),
    credits_at_offering DECIMAL(3,1) NOT NULL CHECK (credits_at_offering > 0),
    capacity INT NULL CHECK (capacity > 0),
    registration_opens_at DATETIME2 NOT NULL,
    registration_closes_at DATETIME2 NOT NULL,
    offering_status VARCHAR(10) NOT NULL
        CHECK (offering_status IN ('Planned','Open','Closed','Finished','Cancelled')),
    UNIQUE (course_id, semester_id, section_code),
    CHECK (registration_closes_at > registration_opens_at)
);
GO
/* ---------- Level 3 ---------- */
CREATE TABLE dbo.Offering_Instructors (
    offering_id INT NOT NULL REFERENCES dbo.Course_Offerings(offering_id),
    instructor_id INT NOT NULL REFERENCES dbo.Instructors(instructor_id),
    teaching_role VARCHAR(15) NOT NULL
        CHECK (teaching_role IN ('Lecturer','Assistant','Coordinator')),
    PRIMARY KEY (offering_id, instructor_id)
);
CREATE TABLE dbo.Enrollments (
    enrollment_id INT IDENTITY(1,1) PRIMARY KEY,
    student_id INT NOT NULL REFERENCES dbo.Students(student_id),
    offering_id INT NOT NULL REFERENCES dbo.Course_Offerings(offering_id),
    enrolled_at DATETIME2 NOT NULL DEFAULT SYSUTCDATETIME(),
    enrollment_status VARCHAR(10) NOT NULL
        CHECK (enrollment_status IN ('Registered','Dropped','Withdrawn','Completed')),
    UNIQUE (student_id, offering_id)
);
CREATE TABLE dbo.Assessments (
    assessment_id INT IDENTITY(1,1) PRIMARY KEY,
    offering_id INT NOT NULL REFERENCES dbo.Course_Offerings(offering_id),
    assessment_name NVARCHAR(100) NOT NULL,
    assessment_type VARCHAR(10) NOT NULL
        CHECK (assessment_type IN ('Quiz','Midterm','Project','Lab','Final','Other')),
    weight_percent DECIMAL(5,2) NOT NULL CHECK (weight_percent > 0 AND weight_percent <= 100),
    max_score DECIMAL(6,2) NOT NULL CHECK (max_score > 0),
    assessment_date DATE NULL,
    UNIQUE (offering_id, assessment_name)
);
CREATE TABLE dbo.Attendance_Policies (
    attendance_policy_id INT IDENTITY(1,1) PRIMARY KEY,
    offering_id INT NOT NULL UNIQUE REFERENCES dbo.Course_Offerings(offering_id),
    max_allowed_absences INT NOT NULL CHECK (max_allowed_absences >= 0),
    excused_counts_as_absence BIT NOT NULL DEFAULT 0
);
CREATE TABLE dbo.Class_Sessions (
    session_id INT IDENTITY(1,1) PRIMARY KEY,
    offering_id INT NOT NULL REFERENCES dbo.Course_Offerings(offering_id),
    session_date DATE NOT NULL,
    start_time TIME NOT NULL,
    end_time TIME NOT NULL,
    session_topic NVARCHAR(150) NULL,
    UNIQUE (offering_id, session_date, start_time),
    CHECK (end_time > start_time)
);
GO
/* ---------- Level 4 ---------- */
CREATE TABLE dbo.Assessment_Results (
    result_id INT IDENTITY(1,1) PRIMARY KEY,
    enrollment_id INT NOT NULL REFERENCES dbo.Enrollments(enrollment_id),
    assessment_id INT NOT NULL REFERENCES dbo.Assessments(assessment_id),
    score DECIMAL(6,2) NOT NULL CHECK (score >= 0),
    entered_by_user_id INT NOT NULL REFERENCES dbo.Users(user_id),
    entered_at DATETIME2 NOT NULL DEFAULT SYSUTCDATETIME(),
    is_current BIT NOT NULL DEFAULT 1,
    change_reason NVARCHAR(255) NULL
);
CREATE TABLE dbo.Final_Grades (
    final_grade_id INT IDENTITY(1,1) PRIMARY KEY,
    enrollment_id INT NOT NULL REFERENCES dbo.Enrollments(enrollment_id),
    final_score DECIMAL(5,2) NOT NULL CHECK (final_score BETWEEN 0 AND 100),
    grade_scale_id INT NOT NULL REFERENCES dbo.Grade_Scales(grade_scale_id),
    calculated_at DATETIME2 NOT NULL DEFAULT SYSUTCDATETIME(),
    calculated_by_user_id INT NOT NULL REFERENCES dbo.Users(user_id),
    is_current BIT NOT NULL DEFAULT 1,
    change_reason NVARCHAR(255) NULL
);
CREATE TABLE dbo.Attendance_Records (
    session_id INT NOT NULL REFERENCES dbo.Class_Sessions(session_id),
    enrollment_id INT NOT NULL REFERENCES dbo.Enrollments(enrollment_id),
    attendance_status VARCHAR(8) NOT NULL
        CHECK (attendance_status IN ('Present','Absent','Excused','Late')),
    recorded_at DATETIME2 NOT NULL DEFAULT SYSUTCDATETIME(),
    PRIMARY KEY (session_id, enrollment_id)
);
GO
/* ---------- Table 25: approved design extension (decision D1, option A) ----------
   Instructors submit; Registrars approve/reject. Old grade versions are never touched
   except by the is_current flag. 'Score' = correct one assessment result;
   'FinalGrade' = reissue an official final score.                                      */
CREATE TABLE dbo.Grade_Correction_Requests (
    request_id INT IDENTITY(1,1) PRIMARY KEY,
    request_type VARCHAR(10) NOT NULL CHECK (request_type IN ('Score','FinalGrade')),
    enrollment_id INT NOT NULL REFERENCES dbo.Enrollments(enrollment_id),
    assessment_id INT NULL REFERENCES dbo.Assessments(assessment_id),
    current_result_id INT NULL REFERENCES dbo.Assessment_Results(result_id),
    current_final_grade_id INT NULL REFERENCES dbo.Final_Grades(final_grade_id),
    proposed_score DECIMAL(6,2) NULL CHECK (proposed_score >= 0),
    proposed_final_score DECIMAL(5,2) NULL CHECK (proposed_final_score BETWEEN 0 AND 100),
    request_reason NVARCHAR(255) NOT NULL CHECK (LEN(LTRIM(RTRIM(request_reason))) > 0),
    requested_by_user_id INT NOT NULL REFERENCES dbo.Users(user_id),
    requested_at DATETIME2 NOT NULL DEFAULT SYSUTCDATETIME(),
    request_status VARCHAR(10) NOT NULL DEFAULT 'Pending'
        CHECK (request_status IN ('Pending','Approved','Rejected')),
    decided_by_user_id INT NULL REFERENCES dbo.Users(user_id),
    decided_at DATETIME2 NULL,
    decision_note NVARCHAR(255) NULL,
    applied_result_id INT NULL REFERENCES dbo.Assessment_Results(result_id),
    applied_final_grade_id INT NULL REFERENCES dbo.Final_Grades(final_grade_id),
    CHECK ( (request_type = 'Score' AND assessment_id IS NOT NULL AND current_result_id IS NOT NULL
             AND proposed_score IS NOT NULL AND proposed_final_score IS NULL AND current_final_grade_id IS NULL)
         OR (request_type = 'FinalGrade' AND assessment_id IS NULL AND current_final_grade_id IS NOT NULL
             AND proposed_final_score IS NOT NULL AND proposed_score IS NULL AND current_result_id IS NULL) ),
    CHECK ( (request_status = 'Pending' AND decided_by_user_id IS NULL AND decided_at IS NULL)
         OR (request_status <> 'Pending' AND decided_by_user_id IS NOT NULL AND decided_at IS NOT NULL) ),
    CHECK (request_status = 'Approved' OR (applied_result_id IS NULL AND applied_final_grade_id IS NULL))
);
GO
