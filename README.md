# Student Transcript and Academic Management Database - Phase 2 (SQL Server / T-SQL)

SQL Server database **TranscriptDB** (`00`–`09` scripts in this folder) and the web application **TranscriptWeb**
(ASP.NET Core 8 MVC, folder `TranscriptWeb/`). The current project presentation is
`presentation/TranscriptDB_Phase2_Project_Presentation_Audit_Live.pptx`.

## Status (2026-12-02, as of commit 77c90f2)

**Tested in a separate test database (`TranscriptDB_Verify`, SQL Server 2022)**
- The full script set `00`–`09` of this repository was run into a fresh `TranscriptDB_Verify` database:
  `00`–`08` without errors, and `09_tests.sql` reported **all 120 checks passed**, including the new regression checks
  **T112–T120** for the fixes in "Fix pass 2" below.
- All SQL fixes and tests in this repository are verified there. That database is a test copy only.

**Done on the live `TranscriptDB` database**
- The live database was originally built with `run_all.ps1` (its `09_tests.sql` run then had 111 checks, all passed).
- Of the "Fix pass 2" changes, only two procedures were updated in place with `CREATE OR ALTER`:
  `usp_DecideCorrectionRequest` and `usp_SetOfferingStatus`. Before that, a full copy-only backup was taken.
  Afterwards their definitions were checked read-only: identical to the tested version.
- That procedure update changed no table, data, user, role or permission (checked against a snapshot taken before it).
- Audit logging (`08b_audit_logging.sql`) was applied to the live database on 2026-12-02; see the audit section below.
- `09_tests.sql` was **not** run against the live database (it changes data; it is meant for a fresh load only).

**Web application (TranscriptWeb)**
- Builds with .NET 8 SDK: **0 errors, 0 warnings**. It was started locally at http://localhost:5080 and serves the login page.
- Tested: the offering status transition rules (offline rule tests, all passed).
- **Not tested in the browser:** the "Finalize" button for a **Finished** offering (Fix pass 2). No live offering is
  Finished with Registered students left, so no page shows the button; no test data was created for it.
  The database side of this case is covered by T119–T120.
- The header comment of `00_create_database.sql` still says "not executed"; it describes the state when the scripts
  were first written and is out of date.

**Automated audit logging (added 2026-12-02)**
- Test database: `08b_audit_logging.sql` and checks T121–T134 were run in a fresh `TranscriptDB_Verify` (`00`–`09` incl.
  `08b`): **all 134 checks passed** (T01–T120 unchanged). The `Db.cs` session-context change was tested against
  `TranscriptDB_Verify` with a separate test program (6/6 passed, incl. 20 parallel connections). The web app builds with
  0 errors, 0 warnings.
- Live database: **applied to the live TranscriptDB on 2026-12-02** (sqlcmd exit code 0), after a fresh copy-only backup.
  Checked read-only afterwards: 26 tables (25 `dbo` + `audit.Audit_Log`), 47 procedures, 10 views, 38 triggers; the five
  audit triggers are enabled; `dbo.usp_GetAuditLog` works for an Administrator and refuses other roles; the only permission
  change is the DENY on schema `audit` for `app_service`, which cannot read or write the log.
- **Not yet observed on live:** no audit row has been seen after a real action on the live system yet (the log had 0 rows
  at the last check). The web app was restarted with the `Db.cs` change.

## Requirements
| Component | Version | Used for |
|---|---|---|
| SQL Server | 2017 or later (tested: 2022) | STRING_AGG, CREATE OR ALTER, THROW |
| `sqlcmd` | SQL Server command-line tools (18+ needs the `-C` switch, which `run_all.ps1` passes) | running the scripts |
| .NET SDK | 8.0 | building and running TranscriptWeb |
| Windows account | with access to the SQL Server instance (Windows Authentication) | the app has no SQL password |

Use `sqlcmd -I` (QUOTED_IDENTIFIER ON) - filtered indexes need it.

## Quick start (fresh machine)

> **WARNING - `run_all.ps1` and `run_all.sh` DELETE the database.** Unless you pass `-NoRebuild`, they run
> `DROP DATABASE TranscriptDB` (after forcing other connections off with `ROLLBACK IMMEDIATE`) and rebuild it from the
> scripts. All data in an existing TranscriptDB on that server - grades, accounts, passwords - is lost.
> `09_tests.sql` also changes data (it is meant for a fresh load only). Never run them against a database you want to keep.

1. **Create the database** (empty server, or a TranscriptDB you are willing to lose):
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\run_all.ps1          # localhost, Windows Authentication
   ```
2. **Create the restricted application user** (no login, member of `app_service`):
   ```powershell
   sqlcmd -S localhost -E -C -I -b -i TranscriptWeb\Tools\create_app_user.sql
   ```
   > **Run this again after every `run_all.ps1` / `run_all.sh`.** The user `transcript_app` lives inside TranscriptDB,
   > so dropping the database deletes it too. Without it the web app does not start (it cannot switch to
   > `transcript_app`). Steps 2 and 3 are needed after each rebuild.
3. **Set demo passwords** (the demo data has placeholder verifiers; the password is typed at a hidden prompt and never
   stored in a file). Also needed after every rebuild, because the rebuilt demo data has placeholders again:
   ```powershell
   cd TranscriptWeb
   dotnet run -- set-password admin
   ```
4. **Run the web app:** `dotnet run --launch-profile http` → http://localhost:5080. Details: `TranscriptWeb/README.md`.

### SQL Server Express or another named instance
Replace `localhost` with the instance name (`.\SQLEXPRESS` = instance SQLEXPRESS on this computer) everywhere:
```powershell
powershell -ExecutionPolicy Bypass -File .\run_all.ps1 -Server .\SQLEXPRESS
sqlcmd -S .\SQLEXPRESS -E -C -I -b -i TranscriptWeb\Tools\create_app_user.sql
```
The web app and its `set-password` command read the same connection string, `ConnectionStrings:TranscriptDb`.
Set it once, in one of these ways (no password is involved; Windows Authentication):
- **user-secrets** (per user, outside the repository; recommended):
  ```powershell
  cd TranscriptWeb
  dotnet user-secrets set "ConnectionStrings:TranscriptDb" "Server=.\SQLEXPRESS;Database=TranscriptDB;Integrated Security=True;TrustServerCertificate=True;Application Name=TranscriptWeb"
  ```
- **environment variable** for the current terminal:
  ```powershell
  $env:ConnectionStrings__TranscriptDb = "Server=.\SQLEXPRESS;Database=TranscriptDB;Integrated Security=True;TrustServerCertificate=True;Application Name=TranscriptWeb"
  ```
- **`appsettings.json`**: change `Server=localhost` to `Server=.\\SQLEXPRESS` (in JSON the backslash is written twice).

If the connection fails, check that the instance is running (`Get-Service 'MSSQL$SQLEXPRESS'`) and that the name is right
(`sqlcmd -L` lists instances). The SQL Server Browser service is only needed when connecting from another computer.

## Run order
`00_create_database` -> `01_schema` (25 tables) -> `02_indexes` -> `03_functions_views` -> `04_procedures_core` ->
`04_procedures_grading` -> `04_procedures_reports` -> `05_triggers` -> `06_security` -> `07_seed_config` ->
`08_demo_data` -> `08b_audit_logging` -> `09_tests`. `run_all.ps1` (Windows/PowerShell) and `run_all.sh` do a clean rebuild (drop TranscriptDB) and stop at the
first error. Run the tests once per fresh load. Use `sqlcmd -f 65001` (UTF-8) - `08_demo_data.sql` contains Turkish characters.

    powershell -ExecutionPolicy Bypass -File .\run_all.ps1                       # Windows auth, localhost
    powershell -ExecutionPolicy Bypass -File .\run_all.ps1 -Server .\SQLEXPRESS   # named instance
    powershell -ExecutionPolicy Bypass -File .\run_all.ps1 -SqlUser sa            # SQL auth (password prompted)

## Design (Phase 1 source of truth)
- 24 Phase 1 tables + `Grade_Correction_Requests` (D1, approved). Natural/composite PKs as in the report.
- Grades and scores are **versioned**: old rows are never edited, only `is_current` 1 -> 0; filtered unique indexes guarantee one current row.
- Correction workflow: Instructor submits -> Registrar approves/rejects (requester cannot decide own request) -> new versions applied; requester, approver, reason, decision note and timestamps stored.
- Graduation (D2): Registrar-only `usp_GraduateStudent`; `vw_GraduationReview` shows completed vs required credits, GPA, in-progress enrollments. No auto-graduation, no invented criteria. Graduated students keep their login.
- Statistics: class average, difficulty bands, semester average/GPA, cumulative GPA by LATEST/BEST/ALL recomputed at every endpoint, attendance balances, target-GPA.
- App access (`06_security.sql`): role `app_service` can only EXECUTE and SELECT views/reference tables; no direct DML, no `Users` SELECT.

## Assumptions / decisions made where the Phase 1 report is silent
Columns whose name/type the report does not state are marked `-- [NAME]` in `01_schema.sql`.
- Grading scale in `07_seed_config.sql` (AA..FF) is **illustrative**: Phase 1 only gives AA 90-100 = 4.00 and BA 85-89.99 = 3.50.
- Program `required_credits` = 240 is a demo value; the demo graduate (Mert, 24 credits) is graduated by the Registrar anyway because credits are shown, not enforced (D2).
- Password hashes in the demo data are placeholders; the application must call `usp_SetPasswordHash`.
- Dropped enrollments do not consume capacity; re-registering after a drop reactivates the same row.
- Hard deletes are blocked by INSTEAD OF triggers on history-bearing tables; status columns are used instead.
- Triggers `ROLLBACK` then `THROW` on violations, so tests must not be wrapped in an outer transaction.

## Demo data (08)
6 students, 2 instructors, registrar, admin; 7 semesters; 6 courses with prerequisites; 23 graded enrollments with exact planned
scores (Midterm 40% + Final 60%); repeated courses (Ayse, Burak) that make the three repeat policies differ; attendance for one offering
with `excused_counts_as_absence = 0` and one with `= 1`; F26 offerings left Open for registration tests; Mert graduated.

## Tests (09) - 134 checks (T121–T134: audit logging, need `08b_audit_logging.sql`)
Cover: schema size; exact scores and letters; class averages and difficulty (incl. 70.00 boundary and "Not classified");
LATEST/BEST/ALL cumulative GPA; endpoint progression; attendance for both flag values; graduated student login/view;
graduation Registrar-only and review figures; prerequisite cycle; capacity, A9, window, role and re-entry rules;
scheme immutability; application-role permissions; missing score blocks finalization; correction approval/rejection/self-approval
with full history; immutability of old versions; no hard deletes; and (T112–T120) the Fix pass 2 regressions: a score
correction cannot overwrite an approved final-grade correction, cancelling drops Registered enrollments, a Finished
offering can be finalized. The two-session concurrency test is manual (end of `09_tests.sql`).

## Audit logging (`08b_audit_logging.sql`)
- `audit.Audit_Log` (own schema `audit`, so `dbo` keeps its 25 tables): one row per changed row with time (UTC), table,
  operation (INSERT/UPDATE/DELETE), row key, `actor_user_id`, SQL login, database user, old and new values (JSON).
- Written automatically by AFTER triggers on `Enrollments`, `Course_Offerings`, `Grade_Correction_Requests`,
  `User_Roles` and `Users` (account creation and account status only). No password, password hash, e-mail or login time
  is ever logged. Only committed changes remain (a rolled-back change leaves no row).
- Who: the web app sets `SESSION_CONTEXT('actor_user_id')` to the signed-in user on every connection it opens, read-only
  (`TranscriptWeb/Data/Db.cs`). Changes made outside the web app have `actor_user_id` NULL but keep the SQL login.
- The log cannot be changed or deleted (error 50340, also for sysadmin). `app_service` has no right on schema `audit`;
  Administrators read it with `dbo.usp_GetAuditLog`.
- Not covered yet: grades and corrections' scores (`Assessment_Results`, `Final_Grades` keep their own version history),
  attendance, instructor assignment, student status/graduation, prerequisites, settings, courses and grading schemes,
  failed logins; there is no web page for the log.
- Run order: `08_demo_data` -> `08b_audit_logging` -> `09_tests` (`run_all.ps1` / `run_all.sh`).

## Web application
`TranscriptWeb/` (ASP.NET Core 8 MVC) is the current web application; see `TranscriptWeb/README.md`.
An earlier Flask/pyodbc prototype (`web/`) was superseded by TranscriptWeb; it is not part of the repository or the delivery.

## Fix pass (2026-12-02) - static review
No audit report file was found in the folder, so these fixes come from a fresh static review. Originals are in `_backup_<timestamp>/`.
They were written before any run; the scripts have since been run on SQL Server 2022 and all checks passed (see Status).
- `09_tests.sql`: 38 `EXEC #check` calls passed expressions (CASE, CONCAT, function calls, subqueries) as procedure
  arguments - a T-SQL syntax error that stopped every batch. Each now assigns `@chk_ok` / `@chk_detail` first. A final
  batch raises an error when any check fails, so `sqlcmd -b` / `run_all.ps1` report a failing run. New checks T110, T111.
- `08_demo_data.sql`: `EXEC dbo.usp_AssignInstructor ... CASE ... END` (same syntax error) now uses a variable.
- Security: `usp_IssueFinalGrade` (internal, no authorization) was executable by `app_service` through the schema-wide
  EXECUTE grant - now DENY'd and guarded (must run inside a caller's transaction). Inline TVFs got the SELECT grants they need.
  `usp_DropEnrollment` student path now requires the Student role and an Active account; `usp_SetPasswordHash` self path
  requires an Active account and a non-empty verifier.
- Missing procedures: `usp_RevokeRole`, `usp_CreateDepartment`, `usp_CreateProgram`, `usp_CreateAcademicYear`,
  `usp_CreateSemester`, `usp_SetSemesterActive`, `usp_CreateCourse`, `usp_SetCourseActive`, `usp_CreateStudent`,
  `usp_CreateInstructor`, `usp_UnassignInstructor` (the application role has no direct DML).
- Missing triggers: no-delete triggers also on Attendance_Records, Class_Sessions, Instructors, Programs, Departments,
  Roles; `trg_GCR_Guard` also freezes the referenced current_result_id / current_final_grade_id.

## Fix pass 2 (2026-12-02)
- `04_procedures_grading.sql` / `usp_DecideCorrectionRequest`: approving a **score** correction recalculates the final
  grade. If the current final grade was set by an approved **final-grade** correction, the approval is now refused
  (error 50166) and nothing is written, instead of silently replacing the Registrar's decision. Tests T112–T114.
- `04_procedures_core.sql` / `usp_SetOfferingStatus`: setting an offering to **Cancelled** also sets its Registered
  enrollments to **Dropped** in the same transaction. Completed / Withdrawn enrollments and all grades are unchanged.
  Tests T115–T118.
- A **Finished** offering can still be finalized for students left Registered (the database always allowed it; the web
  app now shows the button). Tests T119–T120.
- An existing database does not need `run_all`: the two procedures can be updated in place with their
  `CREATE OR ALTER PROCEDURE` blocks (no table or data change). Do this only on purpose, after a backup.
  This is how the live TranscriptDB was updated on 2026-12-02 (see Status).
- Verified: all 120 checks in `TranscriptDB_Verify`; on the live database only the two procedure updates (read-only
  definition and permission checks). The web button for Finished offerings was not checked in a browser (see Status).
