/* Run by tools/run_tests.* right after the v2 upgrade (10 + 11, twice) of the legacy database that already holds grades.
   Upgrading must not switch on new academic sanctions by itself, nor invent graduation records. */
USE TranscriptDB;
GO
SET NOCOUNT ON;
DECLARE @f NVARCHAR(400) = N'';
IF (SELECT setting_value FROM dbo.System_Settings WHERE setting_key = 'attendance_fail_on_limit') <> N'0'
    SET @f += N'attendance_fail_on_limit must stay 0 on an upgraded database; ';
IF OBJECT_ID(N'dbo.Graduation_Records', N'U') IS NULL SET @f += N'Graduation_Records missing; ';
ELSE IF EXISTS (SELECT 1 FROM dbo.Graduation_Records) SET @f += N'no graduation record may be fabricated for earlier graduates; ';
IF COL_LENGTH(N'dbo.Transcript_Requests', N'snapshot_json') IS NULL SET @f += N'snapshot_json missing; ';
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_TranscriptReq_Pending') SET @f += N'UX_TranscriptReq_Pending missing; ';
IF LEN(@f) > 0 RAISERROR(N'upgrade_checks.sql FAILED: %s', 16, 1, @f);
ELSE PRINT N'upgrade_checks.sql: all 5 checks passed';
GO
