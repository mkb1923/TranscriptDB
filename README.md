# Student Transcript and Academic Management Database - Phase 2 (SQL Server / T-SQL)

SQL Server database **TranscriptDB** (`00`–`09` scripts in this folder) and the web application **TranscriptWeb**
(ASP.NET Core 8 MVC, folder `TranscriptWeb/`). `web/` holds an older Flask prototype that TranscriptWeb replaces.

## Status
- The scripts were run on SQL Server 2022 on 2026-12-02 with `run_all.ps1`; `09_tests.sql` reported **all 111 checks passed**.
- The comments at the top of `00_create_database.sql` and the "Fix pass" section below still say "not executed";
  they describe the state when the scripts were written and are kept unchanged.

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
2. **Create the restricted application user** (once; no login, member of `app_service`):
   ```powershell
   sqlcmd -S localhost -E -C -I -b -i TranscriptWeb\Tools\create_app_user.sql
   ```
3. **Set demo passwords** (the demo data has placeholder verifiers; the password is typed at a hidden prompt and never stored in a file):
   ```powershell
   cd TranscriptWeb
   dotnet run -- set-password admin
   ```
4. **Run the web app:** `dotnet run --launch-profile http` → http://localhost:5080. Details: `TranscriptWeb/README.md`.

## Run order
`00_create_database` -> `01_schema` (25 tables) -> `02_indexes` -> `03_functions_views` -> `04_procedures_core` ->
`04_procedures_grading` -> `04_procedures_reports` -> `05_triggers` -> `06_security` -> `07_seed_config` ->
`08_demo_data` -> `09_tests`. `run_all.ps1` (Windows/PowerShell) and `run_all.sh` do a clean rebuild (drop TranscriptDB) and stop at the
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

## Tests (09) - 111 checks
Cover: schema size; exact scores and letters; class averages and difficulty (incl. 70.00 boundary and "Not classified");
LATEST/BEST/ALL cumulative GPA; endpoint progression; attendance for both flag values; graduated student login/view;
graduation Registrar-only and review figures; prerequisite cycle; capacity, A9, window, role and re-entry rules;
scheme immutability; application-role permissions; missing score blocks finalization; correction approval/rejection/self-approval
with full history; immutability of old versions; no hard deletes. The two-session concurrency test is manual (end of `09_tests.sql`).

## Web application
`TranscriptWeb/` (ASP.NET Core 8 MVC) is the current web application; see `TranscriptWeb/README.md`.
`web/` is an earlier Flask/pyodbc prototype, kept for reference and superseded by TranscriptWeb.

## Fix pass (2026-12-02) - static review, still NOT executed
No audit report file was found in the folder, so these fixes come from a fresh static review. Originals are in `_backup_<timestamp>/`.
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
