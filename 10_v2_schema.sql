/* 10_v2_schema.sql - TranscriptDB v2: ADDITIVE schema extension (never drops or rewrites existing data).
   Safe to run on an existing TranscriptDB (idempotent: every object is created only if missing).
   Adds: faculties, program curricula, weekly timetable, exam calendar, registration approval workflow,
   notifications, official transcript requests, login events + automatic lockout, new system settings.
   Run after 00-08b (or 00-07 + 08b on a fresh v2 install), before 11_v2_procedures.sql. */
USE TranscriptDB;
GO
SET QUOTED_IDENTIFIER ON; SET ANSI_NULLS ON;
GO
/* ---------- organisation: Faculty -> Department -> Program ---------- */
IF OBJECT_ID(N'dbo.Faculties', N'U') IS NULL
CREATE TABLE dbo.Faculties (
    faculty_id INT IDENTITY(1,1) PRIMARY KEY,
    faculty_code VARCHAR(10) NOT NULL UNIQUE,
    faculty_name NVARCHAR(150) NOT NULL UNIQUE
);
GO
IF COL_LENGTH(N'dbo.Departments', N'faculty_id') IS NULL
    ALTER TABLE dbo.Departments ADD faculty_id INT NULL CONSTRAINT FK_Departments_Faculty REFERENCES dbo.Faculties(faculty_id);
GO
/* ---------- curriculum: which courses a program requires and in which plan semester ---------- */
IF OBJECT_ID(N'dbo.Program_Courses', N'U') IS NULL
CREATE TABLE dbo.Program_Courses (
    program_id INT NOT NULL REFERENCES dbo.Programs(program_id),
    course_id INT NOT NULL REFERENCES dbo.Courses(course_id),
    plan_semester TINYINT NOT NULL CHECK (plan_semester BETWEEN 1 AND 12),
    course_category VARCHAR(10) NOT NULL CHECK (course_category IN ('Required','Elective')),
    PRIMARY KEY (program_id, course_id)
);
GO
/* ---------- weekly timetable (one row per weekly meeting of an offering) ---------- */
IF OBJECT_ID(N'dbo.Offering_Schedule', N'U') IS NULL
CREATE TABLE dbo.Offering_Schedule (
    slot_id INT IDENTITY(1,1) PRIMARY KEY,
    offering_id INT NOT NULL REFERENCES dbo.Course_Offerings(offering_id),
    day_of_week TINYINT NOT NULL CHECK (day_of_week BETWEEN 1 AND 7),     -- 1 = Monday (ISO)
    start_time TIME(0) NOT NULL,
    end_time TIME(0) NOT NULL,
    room NVARCHAR(30) NOT NULL,
    UNIQUE (offering_id, day_of_week, start_time),
    CHECK (end_time > start_time)
);
GO
/* ---------- exam calendar (date/time/room of an assessment; the definition itself stays in Assessments) ---------- */
IF OBJECT_ID(N'dbo.Exam_Schedule', N'U') IS NULL
CREATE TABLE dbo.Exam_Schedule (
    assessment_id INT NOT NULL PRIMARY KEY REFERENCES dbo.Assessments(assessment_id),
    exam_date DATE NOT NULL,
    start_time TIME(0) NOT NULL,
    end_time TIME(0) NOT NULL,
    room NVARCHAR(30) NOT NULL,
    CHECK (end_time > start_time)
);
GO
/* ---------- registration approval workflow (student requests -> Registrar decides) ---------- */
IF OBJECT_ID(N'dbo.Registration_Requests', N'U') IS NULL
CREATE TABLE dbo.Registration_Requests (
    request_id INT IDENTITY(1,1) PRIMARY KEY,
    student_id INT NOT NULL REFERENCES dbo.Students(student_id),
    offering_id INT NOT NULL REFERENCES dbo.Course_Offerings(offering_id),
    request_status VARCHAR(10) NOT NULL DEFAULT 'Pending'
        CHECK (request_status IN ('Pending','Approved','Rejected','Cancelled')),
    requested_at DATETIME2 NOT NULL DEFAULT SYSUTCDATETIME(),
    decided_by_user_id INT NULL REFERENCES dbo.Users(user_id),
    decided_at DATETIME2 NULL,
    decision_note NVARCHAR(255) NULL,
    enrollment_id INT NULL REFERENCES dbo.Enrollments(enrollment_id),
    CHECK ((request_status = 'Pending' AND decided_at IS NULL) OR (request_status <> 'Pending' AND decided_at IS NOT NULL)),
    CHECK (request_status = 'Approved' OR enrollment_id IS NULL)
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_RegReq_Pending')
    CREATE UNIQUE NONCLUSTERED INDEX UX_RegReq_Pending ON dbo.Registration_Requests(student_id, offering_id) WHERE request_status = 'Pending';
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_RegReq_Status')
    CREATE NONCLUSTERED INDEX IX_RegReq_Status ON dbo.Registration_Requests(request_status, requested_at);
GO
/* ---------- in-app notifications (localized in the UI by message_key + args) ---------- */
IF OBJECT_ID(N'dbo.Notifications', N'U') IS NULL
CREATE TABLE dbo.Notifications (
    notification_id BIGINT IDENTITY(1,1) PRIMARY KEY,
    user_id INT NOT NULL REFERENCES dbo.Users(user_id),
    category VARCHAR(15) NOT NULL CHECK (category IN ('Grade','Registration','Attendance','Exam','Correction','Transcript','Graduation','System')),
    message_key VARCHAR(60) NOT NULL,
    arg1 NVARCHAR(150) NULL,
    arg2 NVARCHAR(150) NULL,
    created_at DATETIME2 NOT NULL DEFAULT SYSUTCDATETIME(),
    read_at DATETIME2 NULL
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_Notifications_User')
    CREATE NONCLUSTERED INDEX IX_Notifications_User ON dbo.Notifications(user_id, notification_id DESC) INCLUDE (read_at);
GO
/* ---------- official transcript requests (Registrar issues; verification code printed on the PDF) ---------- */
IF OBJECT_ID(N'dbo.Transcript_Requests', N'U') IS NULL
CREATE TABLE dbo.Transcript_Requests (
    request_id INT IDENTITY(1,1) PRIMARY KEY,
    student_id INT NOT NULL REFERENCES dbo.Students(student_id),
    purpose NVARCHAR(150) NOT NULL CHECK (LEN(LTRIM(RTRIM(purpose))) > 0),
    request_status VARCHAR(10) NOT NULL DEFAULT 'Pending' CHECK (request_status IN ('Pending','Issued','Rejected')),
    requested_at DATETIME2 NOT NULL DEFAULT SYSUTCDATETIME(),
    decided_by_user_id INT NULL REFERENCES dbo.Users(user_id),
    decided_at DATETIME2 NULL,
    decision_note NVARCHAR(255) NULL,
    verification_code CHAR(16) NULL,
    cgpa_snapshot DECIMAL(4,2) NULL,
    credits_snapshot DECIMAL(6,1) NULL,
    CHECK ((request_status = 'Issued' AND verification_code IS NOT NULL AND decided_at IS NOT NULL)
        OR (request_status = 'Rejected' AND verification_code IS NULL AND decided_at IS NOT NULL)
        OR (request_status = 'Pending' AND verification_code IS NULL AND decided_at IS NULL))
);
GO
/* v2.1: the full academic content of an issued transcript is frozen at issuance (the official PDF is rendered
   from this snapshot, never from live data). Issued rows are immutable (trg_TranscriptReq_Guard). */
IF COL_LENGTH(N'dbo.Transcript_Requests', N'snapshot_json') IS NULL
    ALTER TABLE dbo.Transcript_Requests ADD snapshot_json NVARCHAR(MAX) NULL;
GO
-- v2.2: at most one pending transcript request per student (created only when existing data already satisfies it)
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_TranscriptReq_Pending')
   AND NOT EXISTS (SELECT student_id FROM dbo.Transcript_Requests WHERE request_status = 'Pending' GROUP BY student_id HAVING COUNT(*) > 1)
    CREATE UNIQUE NONCLUSTERED INDEX UX_TranscriptReq_Pending ON dbo.Transcript_Requests(student_id) WHERE request_status = 'Pending';
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_Transcript_Code')
    CREATE UNIQUE NONCLUSTERED INDEX UX_Transcript_Code ON dbo.Transcript_Requests(verification_code) WHERE verification_code IS NOT NULL;
GO
/* ---------- v2.2: graduation record (frozen at graduation, never updated or deleted) ---------- */
IF OBJECT_ID(N'dbo.Graduation_Records', N'U') IS NULL
CREATE TABLE dbo.Graduation_Records (
    student_id INT NOT NULL PRIMARY KEY REFERENCES dbo.Students(student_id),
    graduation_semester_id INT NOT NULL REFERENCES dbo.Semesters(semester_id),
    graduated_at DATETIME2 NOT NULL DEFAULT SYSUTCDATETIME(),
    graduated_by_user_id INT NOT NULL REFERENCES dbo.Users(user_id),
    program_id INT NOT NULL REFERENCES dbo.Programs(program_id),
    required_credits DECIMAL(6,1) NOT NULL,
    completed_credits DECIMAL(6,1) NOT NULL,
    cumulative_gpa DECIMAL(4,2) NOT NULL,
    min_gpa DECIMAL(4,2) NOT NULL,
    repeat_policy VARCHAR(10) NOT NULL,
    transcript_json NVARCHAR(MAX) NOT NULL CHECK (ISJSON(transcript_json) = 1)
);
GO
CREATE OR ALTER TRIGGER dbo.trg_GraduationRecords_Immutable ON dbo.Graduation_Records INSTEAD OF UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted) THROW 50402, 'Graduation records are permanent historical records.', 1;
END;
GO
/* ---------- security: login events + automatic lockout ---------- */
IF OBJECT_ID(N'dbo.Login_Events', N'U') IS NULL
CREATE TABLE dbo.Login_Events (
    event_id BIGINT IDENTITY(1,1) PRIMARY KEY,
    event_time DATETIME2 NOT NULL DEFAULT SYSUTCDATETIME(),
    username NVARCHAR(50) NOT NULL,
    user_id INT NULL,                       -- NULL for unknown usernames (no FK: log never blocks)
    succeeded BIT NOT NULL,
    client_ip VARCHAR(45) NULL,
    outcome VARCHAR(20) NOT NULL            -- Success / BadPassword / UnknownUser / NotActive / LockedOut
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_Login_Events_Time')
    CREATE NONCLUSTERED INDEX IX_Login_Events_Time ON dbo.Login_Events(event_time DESC) INCLUDE (succeeded, username);
GO
IF COL_LENGTH(N'dbo.Users', N'failed_login_count') IS NULL
    ALTER TABLE dbo.Users ADD failed_login_count INT NOT NULL CONSTRAINT DF_Users_Failed DEFAULT 0;
IF COL_LENGTH(N'dbo.Users', N'locked_until') IS NULL
    ALTER TABLE dbo.Users ADD locked_until DATETIME2 NULL;
GO
/* history must not be hard-deleted (same rule as 05_triggers.sql #13) */
DECLARE @t SYSNAME, @sql NVARCHAR(MAX);
DECLARE c CURSOR LOCAL FAST_FORWARD FOR
    SELECT n FROM (VALUES ('Faculties'),('Registration_Requests'),('Transcript_Requests'),('Login_Events'),('Exam_Schedule')) v(n);
OPEN c; FETCH NEXT FROM c INTO @t;
WHILE @@FETCH_STATUS = 0
BEGIN
    SET @sql = N'CREATE OR ALTER TRIGGER dbo.trg_NoDelete_' + @t + N' ON dbo.' + QUOTENAME(@t) + N' INSTEAD OF DELETE AS
    BEGIN SET NOCOUNT ON; THROW 50330, ''Hard deletion of historical data is prohibited.'', 1; END;';
    EXEC (@sql);
    FETCH NEXT FROM c INTO @t;
END
CLOSE c; DEALLOCATE c;
GO
/* decided registration / transcript requests are immutable */
CREATE OR ALTER TRIGGER dbo.trg_RegReq_Guard ON dbo.Registration_Requests AFTER UPDATE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted d JOIN inserted i ON i.request_id = d.request_id
               WHERE d.request_status <> 'Pending' OR i.student_id <> d.student_id OR i.offering_id <> d.offering_id)
    BEGIN IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION; THROW 50400, 'Decided registration requests are immutable.', 1; END
END;
GO
CREATE OR ALTER TRIGGER dbo.trg_TranscriptReq_Guard ON dbo.Transcript_Requests AFTER UPDATE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted d JOIN inserted i ON i.request_id = d.request_id
               WHERE d.request_status <> 'Pending' OR i.student_id <> d.student_id)
    BEGIN IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION; THROW 50401, 'Decided transcript requests are immutable.', 1; END
END;
GO
/* ---------- audit triggers for the new workflow tables (same format as 08b) ---------- */
CREATE OR ALTER TRIGGER dbo.trg_Audit_Registration_Requests ON dbo.Registration_Requests AFTER INSERT, UPDATE AS
BEGIN
    SET NOCOUNT ON;
    INSERT audit.Audit_Log(table_name, operation, row_key, actor_user_id, old_values, new_values)
    SELECT N'Registration_Requests', CASE WHEN d.request_id IS NULL THEN 'INSERT' ELSE 'UPDATE' END,
           CAST(i.request_id AS NVARCHAR(100)), TRY_CAST(SESSION_CONTEXT(N'actor_user_id') AS INT),
           (SELECT d.student_id, d.offering_id, d.request_status FOR JSON PATH, WITHOUT_ARRAY_WRAPPER),
           (SELECT i.student_id, i.offering_id, i.request_status, i.decision_note, i.enrollment_id FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
    FROM inserted i LEFT JOIN deleted d ON d.request_id = i.request_id;
END;
GO
CREATE OR ALTER TRIGGER dbo.trg_Audit_Transcript_Requests ON dbo.Transcript_Requests AFTER INSERT, UPDATE AS
BEGIN
    SET NOCOUNT ON;
    INSERT audit.Audit_Log(table_name, operation, row_key, actor_user_id, old_values, new_values)
    SELECT N'Transcript_Requests', CASE WHEN d.request_id IS NULL THEN 'INSERT' ELSE 'UPDATE' END,
           CAST(i.request_id AS NVARCHAR(100)), TRY_CAST(SESSION_CONTEXT(N'actor_user_id') AS INT),
           (SELECT d.request_status FOR JSON PATH, WITHOUT_ARRAY_WRAPPER),
           (SELECT i.student_id, i.request_status, i.verification_code FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
    FROM inserted i LEFT JOIN deleted d ON d.request_id = i.request_id;
END;
GO
CREATE OR ALTER TRIGGER dbo.trg_Audit_Students ON dbo.Students AFTER INSERT, UPDATE AS
BEGIN
    SET NOCOUNT ON;
    INSERT audit.Audit_Log(table_name, operation, row_key, actor_user_id, old_values, new_values)
    SELECT N'Students', CASE WHEN d.student_id IS NULL THEN 'INSERT' ELSE 'UPDATE' END,
           CAST(i.student_id AS NVARCHAR(100)), TRY_CAST(SESSION_CONTEXT(N'actor_user_id') AS INT),
           (SELECT d.student_number, d.program_id, d.academic_status, d.graduation_semester_id FOR JSON PATH, WITHOUT_ARRAY_WRAPPER),
           (SELECT i.student_number, i.program_id, i.academic_status, i.graduation_semester_id FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
    FROM inserted i LEFT JOIN deleted d ON d.student_id = i.student_id
    WHERE d.student_id IS NULL OR d.academic_status <> i.academic_status OR d.program_id <> i.program_id;
END;
GO
CREATE OR ALTER TRIGGER dbo.trg_Audit_System_Settings ON dbo.System_Settings AFTER INSERT, UPDATE AS
BEGIN
    SET NOCOUNT ON;
    INSERT audit.Audit_Log(table_name, operation, row_key, actor_user_id, old_values, new_values)
    SELECT N'System_Settings', CASE WHEN d.setting_key IS NULL THEN 'INSERT' ELSE 'UPDATE' END,
           CAST(i.setting_key AS NVARCHAR(100)), TRY_CAST(SESSION_CONTEXT(N'actor_user_id') AS INT),
           (SELECT d.setting_value FOR JSON PATH, WITHOUT_ARRAY_WRAPPER),
           (SELECT i.setting_value FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
    FROM inserted i LEFT JOIN deleted d ON d.setting_key = i.setting_key
    WHERE d.setting_key IS NULL OR d.setting_value <> i.setting_value;
END;
GO
/* ---------- new settings (inserted only when missing: existing values are kept) ---------- */
-- attendance_fail_on_limit: ON for a new installation; an existing database that already has final grades gets OFF
-- (its previous behaviour) and keeps whatever value it already has - the MERGE never overwrites a setting.
DECLARE @att_default NVARCHAR(1) = CASE WHEN EXISTS (SELECT 1 FROM dbo.Final_Grades) THEN N'0' ELSE N'1' END;
MERGE dbo.System_Settings AS t
USING (VALUES
 ('registration_requires_approval', N'1', 'bool', N'Student registrations wait for Registrar approval (1) or are immediate (0)'),
 ('graduation_min_gpa', N'2.00', 'decimal', N'Minimum cumulative GPA required for graduation'),
 ('max_semester_credits', N'42', 'decimal', N'Maximum credits a student may carry in one semester (registered + pending)'),
 ('max_failed_logins', N'5', 'int', N'Failed sign-ins before a temporary lockout'),
 ('lockout_minutes', N'15', 'int', N'Length of the temporary lockout in minutes'),
 ('current_semester_id', N'0', 'int', N'Semester treated as current by dashboards (0 = by date)'),
 ('registration_semester_id', N'0', 'int', N'Semester open for course selection (0 = any open offering)'),
 ('attendance_fail_on_limit', @att_default, 'bool', N'A student over the absence limit receives the lowest failing grade when the grade is finalized (1) or no sanction (0)'),
 ('schema_version', N'2.0', 'string', N'TranscriptDB schema version (set by 10_v2_schema.sql)')
) AS s(k, v, ty, d) ON t.setting_key = s.k
WHEN NOT MATCHED THEN INSERT (setting_key, setting_value, value_type, description, updated_by_user_id) VALUES (s.k, s.v, s.ty, s.d, NULL);
GO
