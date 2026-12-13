-- Side-by-side version ledger. The v2 reader and its schema_version remain valid.
USE TranscriptDB;
GO
SET XACT_ABORT ON;
BEGIN TRANSACTION;
DECLARE @lock int;
EXEC @lock = sys.sp_getapplock @Resource=N'TranscriptDB.migrate', @LockMode='Exclusive', @LockOwner='Transaction', @LockTimeout=15000;
IF @lock < 0 THROW 51000, 'Migration lock unavailable.', 1;
IF NOT EXISTS (SELECT 1 FROM dbo.System_Settings WHERE setting_key='schema_version' AND setting_value LIKE N'2.%')
    OR COL_LENGTH(N'dbo.Transcript_Requests',N'snapshot_json') IS NULL
    OR OBJECT_ID(N'audit.Audit_Log',N'U') IS NULL
    THROW 51001, 'Expected the complete v2 schema and audit log.', 1;
IF OBJECT_ID(N'dbo.Schema_Migrations',N'U') IS NULL
    CREATE TABLE dbo.Schema_Migrations(
        migration_id int NOT NULL PRIMARY KEY,
        migration_name varchar(100) NOT NULL UNIQUE,
        applied_at datetime2 NOT NULL DEFAULT SYSUTCDATETIME()
    );
GO
IF NOT EXISTS (SELECT 1 FROM dbo.Schema_Migrations WHERE migration_id=1)
BEGIN
    CREATE TABLE dbo.Legacy_Review(
        entity varchar(30) NOT NULL,
        entity_id int NOT NULL,
        reason varchar(50) NOT NULL,
        CONSTRAINT PK_Legacy_Review PRIMARY KEY(entity,entity_id,reason)
    );
    -- Immutable inventory of unresolved inputs at migration time, not inferred history.
    INSERT dbo.Legacy_Review(entity,entity_id,reason)
    SELECT 'Department',department_id,'NO_FACULTY' FROM dbo.Departments WHERE faculty_id IS NULL
    UNION ALL SELECT 'Course',course_id,'UNVERIFIED_CREDIT_PAIR' FROM dbo.Courses
    UNION ALL SELECT 'Offering',offering_id,'UNVERIFIED_CREDIT_SNAPSHOT' FROM dbo.Course_Offerings
    UNION ALL SELECT 'Student',student_id,'NO_DATED_ADVISOR' FROM dbo.Students
    UNION ALL SELECT 'Student',student_id,'NO_INTAKE_CURRICULUM' FROM dbo.Students
    UNION ALL SELECT 'Student',s.student_id,'NO_AWARD_EVIDENCE' FROM dbo.Students s
        WHERE s.academic_status='Graduated' AND NOT EXISTS(SELECT 1 FROM dbo.Graduation_Records g WHERE g.student_id=s.student_id)
    UNION ALL SELECT 'ClassSlot',slot_id,'UNVERIFIED_ROOM' FROM dbo.Offering_Schedule
    UNION ALL SELECT 'Exam',assessment_id,'UNVERIFIED_ROOM' FROM dbo.Exam_Schedule
    UNION ALL SELECT 'Enrollment',enrollment_id,'UNVERIFIED_PARTICIPATION_DATES' FROM dbo.Enrollments
    UNION ALL SELECT 'Transcript',request_id,'NO_ISSUED_SNAPSHOT' FROM dbo.Transcript_Requests
        WHERE request_status='Issued' AND snapshot_json IS NULL;
    INSERT dbo.Schema_Migrations(migration_id,migration_name) VALUES(1,'legacy-review');
END;
COMMIT;
GO
