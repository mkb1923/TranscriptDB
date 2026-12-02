/* 06_security.sql - Phase 1 4.3.1: application identities get no unrestricted direct DML on tables.
   The role below may only EXECUTE procedures/functions and SELECT the read views. Ownership chaining
   (same owner dbo) lets procedures write to tables the role cannot touch directly.
   Create the application login/user yourself, e.g.:
       CREATE LOGIN transcript_app WITH PASSWORD = '<strong password>';
       CREATE USER transcript_app FOR LOGIN transcript_app;  ALTER ROLE app_service ADD MEMBER transcript_app;   */
USE TranscriptDB;
GO
IF DATABASE_PRINCIPAL_ID(N'app_service') IS NULL CREATE ROLE app_service;
GO
DENY INSERT, UPDATE, DELETE ON SCHEMA::dbo TO app_service;
DENY SELECT ON dbo.Users TO app_service;                 -- password verifiers are read only through usp_GetLoginInfo
GRANT EXECUTE ON SCHEMA::dbo TO app_service;
/* FIX (security): the schema-wide EXECUTE grant also exposed the INTERNAL procedure usp_IssueFinalGrade, which has no
   authorization of its own (any caller could reissue any final grade, bypassing Registrar approval). DENY wins over
   the schema GRANT; the authorizing procedures still call it through ownership chaining (all objects owned by dbo). */
DENY EXECUTE ON dbo.usp_IssueFinalGrade TO app_service;
/* FIX (security): no schema or DDL rights for the application identity (defence in depth). */
DENY ALTER, TAKE OWNERSHIP ON SCHEMA::dbo TO app_service;   -- (not CONTROL: denying CONTROL would also deny EXECUTE/SELECT)
DENY CREATE TABLE, CREATE PROCEDURE, CREATE FUNCTION, CREATE VIEW TO app_service;
GRANT SELECT ON dbo.vw_CompletedAttempts TO app_service;
GRANT SELECT ON dbo.vw_AttemptNumbers TO app_service;
GRANT SELECT ON dbo.vw_ClassAverage TO app_service;
GRANT SELECT ON dbo.vw_OfferingDifficulty TO app_service;
GRANT SELECT ON dbo.vw_SemesterStats TO app_service;
GRANT SELECT ON dbo.vw_AttendanceSummary TO app_service;
GRANT SELECT ON dbo.vw_OfferingRoster TO app_service;
GRANT SELECT ON dbo.vw_FinalGradeHistory TO app_service;
GRANT SELECT ON dbo.vw_ResultHistory TO app_service;
GRANT SELECT ON dbo.vw_GraduationReview TO app_service;
/* FIX (missing grants): inline table-valued functions need SELECT, not EXECUTE - without these the application
   could not call the Phase 1 Q5 eligibility query, the prerequisite chain or the GPA functions. */
GRANT SELECT ON dbo.fn_EligibleCourses TO app_service;
GRANT SELECT ON dbo.fn_PrerequisiteChain TO app_service;
GRANT SELECT ON dbo.fn_PassedCourses TO app_service;
GRANT SELECT ON dbo.fn_CountedAttempts TO app_service;
GRANT SELECT ON dbo.fn_CumulativeAt TO app_service;
/* reference tables the UI lists (no sensitive columns) */
GRANT SELECT ON dbo.Departments TO app_service;
GRANT SELECT ON dbo.Programs TO app_service;
GRANT SELECT ON dbo.Courses TO app_service;
GRANT SELECT ON dbo.Semesters TO app_service;
GRANT SELECT ON dbo.Academic_Years TO app_service;
GRANT SELECT ON dbo.Course_Offerings TO app_service;
GRANT SELECT ON dbo.Course_Prerequisites TO app_service;
GRANT SELECT ON dbo.Difficulty_Bands TO app_service;
GRANT SELECT ON dbo.Grading_Schemes TO app_service;
GRANT SELECT ON dbo.Grade_Scales TO app_service;
GRANT SELECT ON dbo.Grade_Correction_Requests TO app_service;
GRANT SELECT ON dbo.Assessments TO app_service;
GRANT SELECT ON dbo.Enrollments TO app_service;
GRANT SELECT ON dbo.Students TO app_service;
GRANT SELECT ON dbo.Instructors TO app_service;
GRANT SELECT ON dbo.Class_Sessions TO app_service;
GRANT SELECT ON dbo.System_Settings TO app_service;
GO
