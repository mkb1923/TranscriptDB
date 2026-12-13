USE TranscriptDB;
GO
SET XACT_ABORT ON;
BEGIN TRAN;
DECLARE @lock int;
EXEC @lock=sys.sp_getapplock @Resource=N'TranscriptDB.migrate',@LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=15000;
IF @lock<0 THROW 51000, 'Migration lock unavailable.', 1;
IF NOT EXISTS(SELECT 1 FROM dbo.Schema_Migrations WHERE migration_id=3) THROW 51001,'Catalog required.',1;
IF OBJECT_ID('dbo.Intake_Plans','U') IS NULL
BEGIN
    CREATE TABLE dbo.Intake_Plans(
        plan_id int IDENTITY PRIMARY KEY,
        program_id int NOT NULL REFERENCES dbo.Programs(program_id),
        intake_year smallint NOT NULL CHECK(intake_year BETWEEN 1900 AND 2200),
        created_by int NOT NULL REFERENCES dbo.Users(user_id),
        published_at datetime2 NULL,
        published_by int NULL REFERENCES dbo.Users(user_id),
        UNIQUE(program_id,intake_year), UNIQUE(plan_id,program_id),
        CHECK((published_at IS NULL AND published_by IS NULL) OR (published_at IS NOT NULL AND published_by IS NOT NULL))
    );
    CREATE TABLE dbo.Elective_Pools(
        pool_id int IDENTITY PRIMARY KEY,
        plan_id int NOT NULL REFERENCES dbo.Intake_Plans(plan_id),
        pool_name nvarchar(100) NOT NULL CHECK(LEN(pool_name)>0),
        minimum_ects decimal(5,1) NOT NULL CHECK(minimum_ects>0),
        UNIQUE(plan_id,pool_id), UNIQUE(plan_id,pool_name)
    );
    CREATE TABLE dbo.Intake_Courses(
        item_id int IDENTITY PRIMARY KEY,
        plan_id int NOT NULL REFERENCES dbo.Intake_Plans(plan_id),
        pool_id int NULL,
        course_id int NOT NULL REFERENCES dbo.Courses(course_id),
        recommended_term tinyint NOT NULL CHECK(recommended_term BETWEEN 1 AND 8),
        course_name nvarchar(150) NOT NULL,
        local_credits decimal(3,1) NOT NULL CHECK(local_credits>0),
        ects decimal(3,1) NOT NULL CHECK(ects>0),
        FOREIGN KEY(plan_id,pool_id) REFERENCES dbo.Elective_Pools(plan_id,pool_id),
        UNIQUE(plan_id,course_id,pool_id)
    );
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_EditIntake
    @actor int, @operation varchar(16), @program int, @year int,
    @pool int=NULL, @name nvarchar(100)=NULL, @minimum decimal(5,1)=NULL,
    @course int=NULL, @term int=NULL, @item int=NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @actor IS NULL OR ISNULL(TRY_CAST(SESSION_CONTEXT(N'actor_user_id') AS int),-1)<>@actor
        OR dbo.fn_HasRole(@actor,N'Administrator')=0 THROW 50001,'Administrator required.',1;
    IF ISNULL(@year,0) NOT BETWEEN 1900 AND 2200 OR NOT EXISTS
        (SELECT 1 FROM dbo.Programs WHERE program_id=@program AND degree_level='Bachelor')
        THROW 51020,'Choose a bachelor program and intake year.',1;
    BEGIN TRAN;
    DECLARE @id int, @published datetime2;
    SELECT @id=plan_id,@published=published_at FROM dbo.Intake_Plans WITH(UPDLOCK,HOLDLOCK)
    WHERE program_id=@program AND intake_year=@year;
    IF @published IS NOT NULL THROW 51021,'A published curriculum is immutable.',1;
    IF @operation='create'
    BEGIN
        IF @id IS NOT NULL THROW 51022,'Draft already exists.',1;
        INSERT dbo.Intake_Plans(program_id,intake_year,created_by) VALUES(@program,@year,@actor);
    END
    ELSE IF @id IS NULL THROW 51020,'Unknown intake.',1;
    ELSE IF @operation='pool'
    BEGIN
        IF NULLIF(TRIM(@name),N'') IS NULL OR ISNULL(@minimum,0)<=0 THROW 51023,'Invalid pool.',1;
        INSERT dbo.Elective_Pools(plan_id,pool_name,minimum_ects) VALUES(@id,TRIM(@name),@minimum);
    END
    ELSE IF @operation='add'
    BEGIN
        IF ISNULL(@term,0) NOT BETWEEN 1 AND 8 OR (@pool IS NOT NULL AND NOT EXISTS
            (SELECT 1 FROM dbo.Elective_Pools WHERE plan_id=@id AND pool_id=@pool)) THROW 51023,'Invalid term or group.',1;
        IF EXISTS (SELECT 1 FROM dbo.Intake_Courses WHERE plan_id=@id AND course_id=@course
            AND (pool_id IS NULL OR @pool IS NULL OR pool_id=@pool)) THROW 51024,'Duplicate course.',1;
        INSERT dbo.Intake_Courses(plan_id,pool_id,course_id,recommended_term,course_name,local_credits,ects)
        SELECT @id,@pool,c.course_id,@term,c.course_name,p.local_credits,p.ects
        FROM dbo.Courses c JOIN dbo.Catalog_Credits p ON p.course_id=c.course_id
        WHERE c.course_id=@course AND c.is_active=1;
        IF @@ROWCOUNT=0 THROW 51013,'Verified course required.',1;
    END
    ELSE IF @operation='remove'
        DELETE dbo.Intake_Courses WHERE plan_id=@id AND item_id=@item;
    ELSE IF @operation='removePool'
    BEGIN
        IF EXISTS(SELECT 1 FROM dbo.Intake_Courses WHERE plan_id=@id AND pool_id=@pool)
            THROW 51025,'Remove alternatives first.',1;
        DELETE dbo.Elective_Pools WHERE plan_id=@id AND pool_id=@pool;
    END
    ELSE IF @operation='publish'
    BEGIN
        -- Refresh all course labels and credit pairs once, under the same transaction as publication.
        DECLARE @n int=(SELECT COUNT(*) FROM dbo.Intake_Courses WHERE plan_id=@id);
        UPDATE i SET course_name=c.course_name,local_credits=p.local_credits,ects=p.ects
        FROM dbo.Intake_Courses i JOIN dbo.Courses c WITH(HOLDLOCK) ON c.course_id=i.course_id
        JOIN dbo.Catalog_Credits p WITH(HOLDLOCK) ON p.course_id=i.course_id
        WHERE i.plan_id=@id AND c.is_active=1;
        IF @@ROWCOUNT<>@n OR @n=0 THROW 51026,'Empty plan or inactive course.',1;
        IF EXISTS(SELECT 1 FROM dbo.Elective_Pools p WHERE p.plan_id=@id AND p.minimum_ects >
            ISNULL((SELECT SUM(i.ects) FROM dbo.Intake_Courses i WHERE i.pool_id=p.pool_id),0))
            THROW 51027,'Pool credits below minimum.',1;
        UPDATE dbo.Intake_Plans SET published_at=SYSUTCDATETIME(),published_by=@actor WHERE plan_id=@id;
    END
    ELSE THROW 51020,'Invalid operation.',1;
    COMMIT;
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_ReadIntake
    @actor int, @program int=NULL, @year int=NULL
AS
BEGIN
    SET NOCOUNT ON;
    IF @actor IS NULL OR ISNULL(TRY_CAST(SESSION_CONTEXT(N'actor_user_id') AS int),-1)<>@actor
        THROW 51003,'Actor mismatch.',1;
    DECLARE @admin bit=0,@id int;
    IF @program IS NOT NULL AND dbo.fn_HasRole(@actor,N'Administrator')=1 SET @admin=1;
    ELSE
    BEGIN
        IF dbo.fn_HasRole(@actor,N'Student')=0 THROW 51003,'Student required.',1;
        SET @program=NULL;
        SELECT @program=s.program_id,@year=YEAR(y.start_date)
        FROM dbo.Students s JOIN dbo.Semesters t ON t.semester_id=s.admission_semester_id
        JOIN dbo.Academic_Years y ON y.academic_year_id=t.academic_year_id WHERE s.user_id=@actor;
    END;
    SELECT TOP(1) @id=plan_id FROM dbo.Intake_Plans WHERE program_id=@program
        AND (@year=intake_year OR (@admin=1 AND @year IS NULL)) AND (@admin=1 OR published_at IS NOT NULL)
        ORDER BY intake_year DESC;
    SELECT p.program_id,p.program_code,p.program_name,ISNULL(v.intake_year,@year) AS intake_year,v.plan_id,v.published_at
    FROM dbo.Programs p LEFT JOIN dbo.Intake_Plans v ON v.plan_id=@id WHERE p.program_id=@program;
    SELECT intake_year FROM dbo.Intake_Plans WHERE @admin=1 AND program_id=@program ORDER BY intake_year DESC;
    SELECT pool_id,pool_name,minimum_ects FROM dbo.Elective_Pools WHERE plan_id=@id ORDER BY pool_id;
    SELECT i.item_id,i.pool_id,i.course_id,i.recommended_term,c.course_code,i.course_name,i.local_credits,i.ects
    FROM dbo.Intake_Courses i JOIN dbo.Courses c ON c.course_id=i.course_id
    WHERE i.plan_id=@id ORDER BY i.recommended_term,c.course_code;
END;
GO
IF NOT EXISTS(SELECT 1 FROM dbo.Schema_Migrations WHERE migration_id=4)
    INSERT dbo.Schema_Migrations(migration_id,migration_name) VALUES(4,'intake-plans');
COMMIT;
GO
