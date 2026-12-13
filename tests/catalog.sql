USE TranscriptDB;
GO
SET XACT_ABORT ON;
IF EXISTS(SELECT 1 FROM dbo.Departments WHERE department_code='TSTNONE')
    THROW 51110, 'Department was partially created.', 1;
DECLARE @admin int=(SELECT user_id FROM dbo.Users WHERE username=N'admin'), @department int;
BEGIN TRY
    EXEC dbo.usp_CreateDepartment @admin,'TSTNONE',N'Missing faculty',@department OUTPUT,NULL;
    THROW 51111, 'SQL accepted an unassigned department.', 1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER()<>51010 THROW;
END CATCH;

IF (SELECT COUNT(*) FROM dbo.Program_Courses pc
    JOIN dbo.Programs p ON p.program_id=pc.program_id
    JOIN dbo.Departments d ON d.department_id=p.department_id
    JOIN dbo.Courses c ON c.course_id=pc.course_id
    JOIN dbo.Departments owner_dept ON owner_dept.department_id=c.department_id
    WHERE p.program_code IN ('TSTPRG1','TSTPRG2') AND d.department_code='TSTDEP1'
      AND owner_dept.department_code='TSTDEP2' AND c.course_code='TST301' AND c.course_name=N'Updated shared course')<>2
    THROW 51112, 'The programs no longer share a single course.', 1;
IF (SELECT COUNT(*) FROM dbo.Course_Offerings o
    JOIN dbo.Courses c ON c.course_id=o.course_id
    JOIN dbo.Offering_Credits p ON p.offering_id=o.offering_id
    JOIN dbo.Grading_Schemes g ON g.grading_scheme_id=o.grading_scheme_id
    WHERE c.course_code='TST301' AND g.scheme_status='Published' AND o.credits_at_offering=p.ects
    AND ((o.section_code='A' AND p.local_credits=3 AND p.ects=6)
      OR (o.section_code='B' AND p.local_credits=4 AND p.ects=7)))<>2
    THROW 51113, 'Credit snapshots are incorrect.', 1;
IF EXISTS(SELECT 1 FROM dbo.Legacy_Review r JOIN dbo.Offering_Credits p ON p.offering_id=r.entity_id
    WHERE r.entity='Offering') THROW 51114, 'Legacy credits were inferred.', 1;
DECLARE @program int=(SELECT program_id FROM dbo.Programs WHERE program_code='CME-BSC');
IF (SELECT COUNT(*) FROM dbo.Intake_Plans v JOIN dbo.Intake_Courses i ON i.plan_id=v.plan_id
    JOIN dbo.Elective_Pools p ON p.pool_id=i.pool_id
    WHERE v.program_id=@program AND v.intake_year=2023 AND v.published_at IS NOT NULL
      AND p.minimum_ects=12 AND i.ects=6 AND i.local_credits=3 AND i.recommended_term=4)<>6
    THROW 51115,'Earlier intake lost its alternatives or credits.',1;
IF (SELECT COUNT(*) FROM dbo.Intake_Plans v JOIN dbo.Intake_Courses i ON i.plan_id=v.plan_id
    JOIN dbo.Courses c ON c.course_id=i.course_id WHERE v.program_id=@program AND v.intake_year=2026
      AND v.published_at IS NOT NULL AND i.pool_id IS NULL AND c.course_code='TST301')<>1
    THROW 51116,'Later intake missing its compulsory course.',1;
EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@admin;
BEGIN TRY
    EXEC dbo.usp_EditIntake @admin,'pool',@program,2023,@name=N'Late change',@minimum=6;
    THROW 51117,'Published intake was editable.',1;
END TRY
BEGIN CATCH
    IF XACT_STATE()<>0 ROLLBACK;
    IF ERROR_NUMBER()<>51021 THROW;
END CATCH;
GO
