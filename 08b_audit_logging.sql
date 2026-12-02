/* 08b_audit_logging.sql - automated audit logging (run after 08_demo_data, before 09_tests).
   - audit.Audit_Log: one row per changed row (who, when, table, operation, key, old/new values as JSON).
     Own schema "audit", so the dbo table count (25, test T01) is unchanged. Owner dbo: triggers on dbo tables write to
     it through ownership chaining; app_service has no right on the schema (explicit DENY below).
   - Who: actor_user_id = SESSION_CONTEXT('actor_user_id'), set by the web application on every connection it opens
     (TranscriptWeb/Data/Db.cs, read-only for that session). NULL when a change does not come from a signed-in web user
     (e.g. a direct SQL change); db_login (ORIGINAL_LOGIN) and db_user (USER_NAME) are always stored.
   - Audited tables: Enrollments, Course_Offerings, Grade_Correction_Requests, User_Roles, Users (account status only).
     No password, password hash or other authentication data is ever written (Users: only user_id, username, account_status).
   - Rows are immutable: UPDATE and DELETE on audit.Audit_Log are refused for everyone (error 50340).
   - Only committed changes remain: when another trigger or the procedure rolls back, its audit rows roll back too. */
USE TranscriptDB;
GO
SET QUOTED_IDENTIFIER ON; SET ANSI_NULLS ON;
GO
IF SCHEMA_ID(N'audit') IS NULL EXEC (N'CREATE SCHEMA audit AUTHORIZATION dbo;');
GO
IF OBJECT_ID(N'audit.Audit_Log', N'U') IS NULL
CREATE TABLE audit.Audit_Log (
    audit_id BIGINT IDENTITY(1,1) PRIMARY KEY,
    event_time DATETIME2 NOT NULL DEFAULT SYSUTCDATETIME(),
    table_name SYSNAME NOT NULL,
    operation VARCHAR(6) NOT NULL CHECK (operation IN ('INSERT','UPDATE','DELETE')),
    row_key NVARCHAR(100) NOT NULL,
    actor_user_id INT NULL,                       -- no FK: the log must never block or depend on Users
    db_login NVARCHAR(128) NOT NULL DEFAULT ORIGINAL_LOGIN(),
    db_user NVARCHAR(128) NOT NULL DEFAULT USER_NAME(),
    old_values NVARCHAR(MAX) NULL,
    new_values NVARCHAR(MAX) NULL
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_Audit_Log_Table_Key' AND object_id = OBJECT_ID(N'audit.Audit_Log'))
    CREATE NONCLUSTERED INDEX IX_Audit_Log_Table_Key ON audit.Audit_Log(table_name, row_key, audit_id);
GO
/* immutable log */
CREATE OR ALTER TRIGGER audit.trg_Audit_Log_Immutable ON audit.Audit_Log INSTEAD OF UPDATE, DELETE AS
BEGIN SET NOCOUNT ON; THROW 50340, 'Audit log rows cannot be changed or deleted.', 1; END;
GO
/* the application role gets nothing on the audit schema (it reads the log only through usp_GetAuditLog) */
DENY SELECT, INSERT, UPDATE, DELETE, ALTER ON SCHEMA::audit TO app_service;
GO
/* ---------------- audit triggers (AFTER: only rows that were really written) ---------------- */
CREATE OR ALTER TRIGGER dbo.trg_Audit_Enrollments ON dbo.Enrollments AFTER INSERT, UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    INSERT audit.Audit_Log(table_name, operation, row_key, actor_user_id, old_values, new_values)
    SELECT N'Enrollments', x.op, x.k, TRY_CAST(SESSION_CONTEXT(N'actor_user_id') AS INT), x.o, x.n
    FROM (SELECT CASE WHEN i.enrollment_id IS NULL THEN 'DELETE' WHEN d.enrollment_id IS NULL THEN 'INSERT' ELSE 'UPDATE' END AS op,
                 CAST(COALESCE(i.enrollment_id, d.enrollment_id) AS NVARCHAR(100)) AS k,
                 (SELECT d2.enrollment_id, d2.student_id, d2.offering_id, d2.enrolled_at, d2.enrollment_status
                  FROM deleted d2 WHERE d2.enrollment_id = d.enrollment_id FOR JSON PATH, WITHOUT_ARRAY_WRAPPER) AS o,
                 (SELECT i2.enrollment_id, i2.student_id, i2.offering_id, i2.enrolled_at, i2.enrollment_status
                  FROM inserted i2 WHERE i2.enrollment_id = i.enrollment_id FOR JSON PATH, WITHOUT_ARRAY_WRAPPER) AS n
          FROM inserted i FULL JOIN deleted d ON d.enrollment_id = i.enrollment_id) x
    WHERE x.o IS NULL OR x.n IS NULL OR x.o <> x.n;          -- an UPDATE that changed nothing is not logged
END;
GO
CREATE OR ALTER TRIGGER dbo.trg_Audit_Course_Offerings ON dbo.Course_Offerings AFTER INSERT, UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    INSERT audit.Audit_Log(table_name, operation, row_key, actor_user_id, old_values, new_values)
    SELECT N'Course_Offerings', x.op, x.k, TRY_CAST(SESSION_CONTEXT(N'actor_user_id') AS INT), x.o, x.n
    FROM (SELECT CASE WHEN i.offering_id IS NULL THEN 'DELETE' WHEN d.offering_id IS NULL THEN 'INSERT' ELSE 'UPDATE' END AS op,
                 CAST(COALESCE(i.offering_id, d.offering_id) AS NVARCHAR(100)) AS k,
                 (SELECT d2.* FROM deleted d2 WHERE d2.offering_id = d.offering_id FOR JSON PATH, WITHOUT_ARRAY_WRAPPER) AS o,
                 (SELECT i2.* FROM inserted i2 WHERE i2.offering_id = i.offering_id FOR JSON PATH, WITHOUT_ARRAY_WRAPPER) AS n
          FROM inserted i FULL JOIN deleted d ON d.offering_id = i.offering_id) x
    WHERE x.o IS NULL OR x.n IS NULL OR x.o <> x.n;
END;
GO
CREATE OR ALTER TRIGGER dbo.trg_Audit_Grade_Correction_Requests ON dbo.Grade_Correction_Requests AFTER INSERT, UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    INSERT audit.Audit_Log(table_name, operation, row_key, actor_user_id, old_values, new_values)
    SELECT N'Grade_Correction_Requests', x.op, x.k, TRY_CAST(SESSION_CONTEXT(N'actor_user_id') AS INT), x.o, x.n
    FROM (SELECT CASE WHEN i.request_id IS NULL THEN 'DELETE' WHEN d.request_id IS NULL THEN 'INSERT' ELSE 'UPDATE' END AS op,
                 CAST(COALESCE(i.request_id, d.request_id) AS NVARCHAR(100)) AS k,
                 (SELECT d2.* FROM deleted d2 WHERE d2.request_id = d.request_id FOR JSON PATH, WITHOUT_ARRAY_WRAPPER) AS o,
                 (SELECT i2.* FROM inserted i2 WHERE i2.request_id = i.request_id FOR JSON PATH, WITHOUT_ARRAY_WRAPPER) AS n
          FROM inserted i FULL JOIN deleted d ON d.request_id = i.request_id) x
    WHERE x.o IS NULL OR x.n IS NULL OR x.o <> x.n;
END;
GO
CREATE OR ALTER TRIGGER dbo.trg_Audit_User_Roles ON dbo.User_Roles AFTER INSERT, UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    INSERT audit.Audit_Log(table_name, operation, row_key, actor_user_id, old_values, new_values)
    SELECT N'User_Roles', x.op, x.k, TRY_CAST(SESSION_CONTEXT(N'actor_user_id') AS INT), x.o, x.n
    FROM (SELECT CASE WHEN i.user_id IS NULL THEN 'DELETE' WHEN d.user_id IS NULL THEN 'INSERT' ELSE 'UPDATE' END AS op,
                 CONCAT(COALESCE(i.user_id, d.user_id), N':', COALESCE(i.role_id, d.role_id)) AS k,
                 (SELECT d2.user_id, d2.role_id, d2.assigned_at FROM deleted d2
                  WHERE d2.user_id = d.user_id AND d2.role_id = d.role_id FOR JSON PATH, WITHOUT_ARRAY_WRAPPER) AS o,
                 (SELECT i2.user_id, i2.role_id, i2.assigned_at FROM inserted i2
                  WHERE i2.user_id = i.user_id AND i2.role_id = i.role_id FOR JSON PATH, WITHOUT_ARRAY_WRAPPER) AS n
          FROM inserted i FULL JOIN deleted d ON d.user_id = i.user_id AND d.role_id = i.role_id) x
    WHERE x.o IS NULL OR x.n IS NULL OR x.o <> x.n;
END;
GO
/* Users: account creation and account_status changes only. password_hash, email and last_login_at are never logged,
   so password changes and logins create no row here (no authentication data in the log). */
CREATE OR ALTER TRIGGER dbo.trg_Audit_Users ON dbo.Users AFTER INSERT, UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    INSERT audit.Audit_Log(table_name, operation, row_key, actor_user_id, old_values, new_values)
    SELECT N'Users', x.op, x.k, TRY_CAST(SESSION_CONTEXT(N'actor_user_id') AS INT), x.o, x.n
    FROM (SELECT CASE WHEN i.user_id IS NULL THEN 'DELETE' WHEN d.user_id IS NULL THEN 'INSERT' ELSE 'UPDATE' END AS op,
                 CAST(COALESCE(i.user_id, d.user_id) AS NVARCHAR(100)) AS k,
                 (SELECT d2.user_id, d2.username, d2.account_status FROM deleted d2
                  WHERE d2.user_id = d.user_id FOR JSON PATH, WITHOUT_ARRAY_WRAPPER) AS o,
                 (SELECT i2.user_id, i2.username, i2.account_status FROM inserted i2
                  WHERE i2.user_id = i.user_id FOR JSON PATH, WITHOUT_ARRAY_WRAPPER) AS n
          FROM inserted i FULL JOIN deleted d ON d.user_id = i.user_id) x
    WHERE x.o IS NULL OR x.n IS NULL OR x.o <> x.n;
END;
GO
/* ---------------- reading the log: Administrator only ---------------- */
CREATE OR ALTER PROCEDURE dbo.usp_GetAuditLog
    @actor_user_id INT, @table_name SYSNAME = NULL, @row_key NVARCHAR(100) = NULL,
    @from_utc DATETIME2 = NULL, @to_utc DATETIME2 = NULL, @top INT = 200 AS
BEGIN
    SET NOCOUNT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Administrator') = 0 THROW 50001, 'Administrator role required.', 1;
    SELECT TOP (CASE WHEN @top BETWEEN 1 AND 5000 THEN @top ELSE 200 END)
           a.audit_id, a.event_time, a.table_name, a.operation, a.row_key, a.actor_user_id, u.username AS actor_username,
           a.db_login, a.db_user, a.old_values, a.new_values
    FROM audit.Audit_Log a LEFT JOIN dbo.Users u ON u.user_id = a.actor_user_id
    WHERE (@table_name IS NULL OR a.table_name = @table_name) AND (@row_key IS NULL OR a.row_key = @row_key)
      AND (@from_utc IS NULL OR a.event_time >= @from_utc) AND (@to_utc IS NULL OR a.event_time < @to_utc)
    ORDER BY a.audit_id DESC;
END;
GO
