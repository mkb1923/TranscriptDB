/* OPTIONAL, one-time. Creates a database user without a login and puts it in app_service (06_security.sql),
   so the web app can switch to it after connecting (appsettings.json: "Database": { "ImpersonateUser": "transcript_app" }).
   Then every query runs under app_service: EXECUTE on procedures, SELECT on the granted views/tables only,
   no direct INSERT/UPDATE/DELETE, no SELECT on Users, no EXECUTE on usp_IssueFinalGrade.

   The Windows login running the app must be allowed to impersonate it. A sysadmin / db_owner already is;
   for a non-admin Windows login also run:  GRANT IMPERSONATE ON USER::transcript_app TO [DOMAIN\user];

   Run after every database (re)build - run_all.ps1 drops TranscriptDB and this user with it:
       sqlcmd -S localhost -E -C -I -b -i Tools\create_app_user.sql        (named instance: -S .\SQLEXPRESS)   */
USE TranscriptDB;
GO
IF DATABASE_PRINCIPAL_ID(N'transcript_app') IS NULL
    CREATE USER transcript_app WITHOUT LOGIN;
GO
IF IS_ROLEMEMBER(N'app_service', N'transcript_app') = 0
    ALTER ROLE app_service ADD MEMBER transcript_app;
GO
