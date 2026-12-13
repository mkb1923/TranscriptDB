USE TranscriptDB;
GO
SET XACT_ABORT ON;
BEGIN TRANSACTION;
DECLARE @lock int;
EXEC @lock=sys.sp_getapplock @Resource=N'TranscriptDB.migrate',@LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=15000;
IF @lock<0 THROW 51000, 'Migration lock unavailable.', 1;
IF NOT EXISTS(SELECT 1 FROM dbo.Schema_Migrations WHERE migration_id=2) THROW 51001, 'Missing migration 002.', 1;

-- Preserve unidentified legacy departments. Reject every new unassigned row.
IF OBJECT_ID('dbo.CK_Departments_FacultyRequired','C') IS NULL
    ALTER TABLE dbo.Departments WITH NOCHECK ADD CONSTRAINT CK_Departments_FacultyRequired CHECK(faculty_id IS NOT NULL);
IF NOT EXISTS(SELECT 1 FROM dbo.Departments WHERE faculty_id IS NULL)
    ALTER TABLE dbo.Departments WITH CHECK CHECK CONSTRAINT CK_Departments_FacultyRequired;

-- A missing extension row means no verified pair. Existing v2 values remain untouched.
IF OBJECT_ID('dbo.Catalog_Credits','U') IS NULL
BEGIN
    CREATE TABLE dbo.Catalog_Credits(
        course_id int PRIMARY KEY REFERENCES dbo.Courses(course_id),
        local_credits decimal(3,1) NOT NULL CHECK(local_credits>0),
        ects decimal(3,1) NOT NULL CHECK(ects>0),
        verified_by int NOT NULL REFERENCES dbo.Users(user_id),
        verified_at datetime2 NOT NULL DEFAULT SYSUTCDATETIME()
    );
    GRANT SELECT ON dbo.Catalog_Credits TO app_service;
END;
IF OBJECT_ID('dbo.Offering_Credits','U') IS NULL
BEGIN
    CREATE TABLE dbo.Offering_Credits(
        offering_id int PRIMARY KEY REFERENCES dbo.Course_Offerings(offering_id),
        local_credits decimal(3,1) NOT NULL CHECK(local_credits>0),
        ects decimal(3,1) NOT NULL CHECK(ects>0)
    );
    GRANT SELECT ON dbo.Offering_Credits TO app_service;
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_CreateDepartment
    @actor_user_id int, @department_code varchar(10), @department_name nvarchar(150),
    @department_id int OUTPUT, @faculty_id int=NULL AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id,N'Administrator')=0 THROW 50001, 'Administrator role required.', 1;
    IF NOT EXISTS(SELECT 1 FROM dbo.Faculties WHERE faculty_id=@faculty_id)
        THROW 51010, 'Choose a faculty.', 1;
    INSERT dbo.Departments(department_code,department_name,faculty_id)
        VALUES(@department_code,@department_name,@faculty_id);
    SET @department_id=SCOPE_IDENTITY();
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_SaveCatalogCourse
    @actor_user_id int, @course_name nvarchar(150), @local_credits decimal(3,1), @ects decimal(3,1),
    @course_id int=NULL, @department_id int=NULL, @course_code varchar(12)=NULL AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id,N'Administrator')=0 THROW 50001, 'Administrator role required.', 1;
    IF NULLIF(TRIM(@course_name),N'') IS NULL OR ISNULL(@local_credits,0)<=0 OR ISNULL(@ects,0)<=0
        THROW 51011, 'Enter a name and both credit values.', 1;
    BEGIN TRAN;
    IF @course_id IS NULL
    BEGIN
        IF NULLIF(TRIM(@course_code),'') IS NULL OR NOT EXISTS
            (SELECT 1 FROM dbo.Departments WHERE department_id=@department_id AND faculty_id IS NOT NULL)
            THROW 51012, 'A code and an assigned department are required.', 1;
        INSERT dbo.Courses(department_id,course_code,course_name,credits)
            VALUES(@department_id,@course_code,TRIM(@course_name),@ects);
        SET @course_id=SCOPE_IDENTITY();
    END
    ELSE
    BEGIN
        -- Keep v2 workload and program readers on ECTS. Never rewrite prior offering values.
        UPDATE dbo.Courses SET course_name=TRIM(@course_name),credits=@ects WHERE course_id=@course_id;
        IF @@ROWCOUNT=0 THROW 51012, 'Unknown course.', 1;
    END;
    UPDATE dbo.Catalog_Credits SET local_credits=@local_credits,ects=@ects,
        verified_at=SYSUTCDATETIME(),verified_by=@actor_user_id WHERE course_id=@course_id;
    IF @@ROWCOUNT=0
        INSERT dbo.Catalog_Credits(course_id,local_credits,ects,verified_by)
            VALUES(@course_id,@local_credits,@ects,@actor_user_id);
    COMMIT;
END;
GO
-- Keep creation atomic with the v2 offering and attendance-policy transaction.
CREATE OR ALTER TRIGGER dbo.trg_CaptureOfferingCredits ON dbo.Course_Offerings AFTER INSERT AS
BEGIN
    SET NOCOUNT ON;
    INSERT dbo.Offering_Credits(offering_id,local_credits,ects)
        SELECT i.offering_id,p.local_credits,p.ects FROM inserted i
        JOIN dbo.Catalog_Credits p WITH(HOLDLOCK) ON p.course_id=i.course_id AND p.ects=i.credits_at_offering
        JOIN dbo.Grading_Schemes g ON g.grading_scheme_id=i.grading_scheme_id AND g.scheme_status='Published';
    IF @@ROWCOUNT<>(SELECT COUNT(*) FROM inserted) THROW 51013, 'Verify both course credits and the published scheme first.', 1;
END;
GO
CREATE OR ALTER TRIGGER dbo.trg_KeepOfferingCredits ON dbo.Offering_Credits AFTER UPDATE,DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS(SELECT 1 FROM deleted) THROW 51014, 'Offering credit snapshots are immutable.', 1;
END;
GO
CREATE OR ALTER TRIGGER dbo.trg_KeepOfferingScheme ON dbo.Course_Offerings AFTER UPDATE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS(SELECT 1 FROM inserted i JOIN deleted d ON d.offering_id=i.offering_id
        JOIN dbo.Offering_Credits p ON p.offering_id=i.offering_id
        WHERE i.grading_scheme_id<>d.grading_scheme_id OR i.course_id<>d.course_id
           OR i.semester_id<>d.semester_id OR i.credits_at_offering<>p.ects)
        THROW 51014, 'Offering scheme and credits are immutable.', 1;
END;
GO
DENY EXECUTE ON dbo.usp_CreateCourse TO app_service;
IF NOT EXISTS(SELECT 1 FROM dbo.Schema_Migrations WHERE migration_id=3)
    INSERT dbo.Schema_Migrations(migration_id,migration_name) VALUES(3,'catalog');
COMMIT;
GO
