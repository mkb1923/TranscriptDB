# TranscriptWeb: Student Transcript and Academic Management System

ASP.NET Core MVC (.NET 8, C#) web app on top of the existing **TranscriptDB** (SQL Server 2022). It does not create,
alter or drop the database, and the SQL files in the parent folder are untouched.

## Run

Requirements: .NET 8 SDK, SQL Server with TranscriptDB already created (see the root `README.md`; note that
`run_all.ps1` **drops and recreates** the database), and `Tools/create_app_user.sql` run against that database.
**After every `run_all.ps1` / `run_all.sh`, run `Tools/create_app_user.sql` and `set-password` again**: dropping the
database also deletes the `transcript_app` user and the passwords. For SQL Server Express (`.\SQLEXPRESS`) see
"SQL Server Express or another named instance" in the root `README.md`.

```powershell
cd TranscriptWeb          # from the repository root
dotnet build
dotnet run --launch-profile http        # http://localhost:5080
```

### First login: set demo passwords (writes Users.password_hash)

`08_demo_data.sql` ships placeholder password verifiers, so nobody can sign in until a password is set.
The command calls `dbo.usp_SetPasswordHash` (Administrator path, actor `admin`) and asks for the password without echo:

```powershell
dotnet run -- set-password admin
dotnet run -- set-password ayse
```

Demo users: `admin` (Administrator), `registrar1` (Registrar), `instr_a`, `instr_b` (Instructor),
`mert` (graduated), `ayse`, `burak`, `cem`, `fatma`, `gokhan` (Student).

## Configuration (no secrets in code)

| Key | Where | Default |
|---|---|---|
| `ConnectionStrings:TranscriptDb` | `appsettings.json`, or user-secrets / env `ConnectionStrings__TranscriptDb` | `Server=localhost;Database=TranscriptDB;Integrated Security=True;TrustServerCertificate=True` |
| `Database:ImpersonateUser` | same | `transcript_app` |
| `Database:RequireRestrictedUser` | same | `true` |
| `Auth:RevalidateSeconds` | same | `60` (how often a signed-in user's status, password and roles are re-read) |
| `ShowDetailedErrors` | same, Development only | `false` (generic error page; `true` shows the developer page with stack trace) |

Windows Authentication only, so no password exists in any file. To override locally without editing the file:
`dotnet user-secrets set "ConnectionStrings:TranscriptDb" "Server=.\SQLEXPRESS;Database=TranscriptDB;Integrated Security=True;TrustServerCertificate=True"`.

## Security model

- **Database identity:** after connecting, every connection runs `EXECUTE AS USER = 'transcript_app' WITH NO REVERT`
  (`Tools/create_app_user.sql`: user without login, member of `app_service`). It has EXECUTE on the procedures
  (except `usp_IssueFinalGrade`), SELECT on the granted views and reference tables, no table DML, and no SELECT on `Users`.
  `NO REVERT` means nothing later on the connection can return to the Windows login's rights, so pooling is off for
  these connections. At startup the app checks the effective identity and **refuses to run** if it is sysadmin or db_owner.
- **Remaining caveat:** the Windows login that opens the connection is still yours. For a non-admin *login* as well,
  run the app under a dedicated non-admin Windows account with its own SQL login mapped to `transcript_app`
  (server-level change, not done; see `docs/non-admin-login-plan.md`).
- **Writes:** only through `usp_*` procedures, each of which re-checks the actor's role (`@actor_user_id`).
  `usp_IssueFinalGrade` is never called; final grades come from `usp_FinalizeOffering` / `usp_FinalizeEnrollment` and
  from Registrar-approved corrections (`usp_SubmitCorrectionRequest` → `usp_DecideCorrectionRequest`).
- **Authentication:** cookie auth (HttpOnly, SameSite=Lax, 2 h sliding). Roles come from `usp_GetLoginInfo`.
  Passwords are hashed in the app (PBKDF2-SHA256, 600,000 iterations, 16-byte salt); plaintext never reaches SQL Server.
  Same timing for unknown users (no username enumeration). Antiforgery tokens on every POST.
  Every 60 s (`Auth:RevalidateSeconds`) the cookie is checked against `usp_GetLoginInfo`: a locked/closed account or a
  changed/reset password signs the session out; changed roles are applied to the cookie (`Security/CookieRevalidation.cs`).
- **Server-side sessions** (`Security/ServerSessionStore.cs`): the cookie holds only a random session key; the
  ticket lives in app memory. Logout deletes it, so a copied cookie stops working at once. An Administrator locking an
  account or resetting a password, a user changing their own password, and a failed 60 s re-check end **all** of that
  user's sessions. The store is in memory: restarting the app ends every session (everyone signs in again). Changes
  made directly in the database (or via `set-password`) take effect at the next 60 s re-check. One app instance only.
- **Audit log:** account status changes, password resets and student creation write an `AUDIT ...` line to the app log
  (actor, target, ids; never a password). `set-password` prints the same kind of line to the console.
- **Offering status transitions** (`Data/OfferingStatusRules.cs`, checked in the app before `usp_SetOfferingStatus`):
  Planned → Open/Cancelled; Open → Closed/Finished/Cancelled, or Planned only without students; Closed → Open/Finished/
  Cancelled; Finished and Cancelled are final. "Students" = enrollments that are not Dropped. Finishing or cancelling an
  offering with students needs an explicit confirmation (`confirmed=true`, sent only after the browser dialog's OK);
  without it the server writes nothing. Each change writes an `AUDIT offering-status` log line.
- **UI gating:** buttons are shown only where the request can succeed (grade entry / assessments / sessions for the
  assigned instructor; finalize only while Registered students remain; register/drop only for the student themselves or
  a Registrar, drop for students only before the deadline). The server and procedures still check every request.
- **Errors:** procedure rules (THROW 50xxx) and constraint violations (duplicate 2627/2601, CHECK/FK 547, NULL 515,
  too long 2628/8152, bad value 245/8114) become a localized message on the page. Anything else is logged and shows a
  generic error page in every environment; SQL text and stack traces are never shown unless `ShowDetailedErrors=true`.
- **Authorization:** `[Authorize(Roles=...)]` per controller/action, plus ownership checks (a student sees only their
  own record, mirroring `fn_CanViewStudent`; instructors only their offerings via `fn_IsAssignedInstructor`).

## Features (role → screens → database objects)

| Role | Screen | Uses |
|---|---|---|
| Student | Dashboard, transcript, GPA + semester GPA | `usp_GetTranscript`, `vw_GraduationReview` |
| Student | Statistics (LATEST/BEST/ALL) | `usp_GetStudentStatistics` |
| Student | Attendance | `usp_GetAttendanceSummary` |
| Student | Enrollments, register, drop | `Enrollments`, `fn_EligibleCourses`, `usp_RegisterStudent`, `usp_DropEnrollment` |
| Student | Target GPA | `usp_TargetGpa` |
| All | Course catalogue, prerequisite chain | `Courses`, `fn_PrerequisiteChain`, `fn_PassedCourses` |
| Instructor | My offerings, grade sheet, first-time scores | `fn_IsAssignedInstructor`, `vw_OfferingRoster`, `vw_ResultHistory`, `usp_RecordAssessmentResult` |
| Instructor | Assessments, finalize, correction request | `usp_CreateAssessment`, `usp_FinalizeOffering`, `usp_SubmitCorrectionRequest` |
| Instructor | Class sessions, attendance | `usp_CreateClassSession`, `usp_RecordAttendance` |
| Registrar | Correction requests (approve/reject) | `Grade_Correction_Requests`, `usp_DecideCorrectionRequest` |
| Registrar | Graduation review, graduate, status | `vw_GraduationReview`, `usp_GraduateStudent`, `usp_SetStudentStatus` |
| Registrar | Register/withdraw on behalf of a student (window override) | `usp_RegisterStudent`, `usp_WithdrawEnrollment` |
| Admin | Students: create (account + record), account status, password reset | `usp_CreateUser`, `usp_CreateStudent`, `usp_SetAccountStatus`, `usp_SetPasswordHash` |
| Admin | Courses: create, (de)activate, prerequisites | `usp_CreateCourse`, `usp_SetCourseActive`, `usp_AddPrerequisite`, `usp_RemovePrerequisite` |
| Admin | Offerings: create, assign instructor, status | `usp_CreateOffering`, `usp_AssignInstructor`, `usp_SetOfferingStatus` |
| Admin | Settings (repeat policy) | `System_Settings`, `usp_SetSystemSetting` |

UI: Bootstrap 5 (CDN), responsive; Turkish / English switch in the top bar (`Resources/i18n.json`, culture cookie).

## Missing in the database (not invented)

- **No user listing:** `Users` is closed to `app_service` and no procedure lists users or returns an account status,
  so the admin screen cannot show current account status or manage non-student users.
- **No per-session attendance read:** `Attendance_Records` is not granted; only `vw_AttendanceSummary` totals exist.
  Attendance can be recorded but not shown back per session.
- **Create student is two calls:** `usp_CreateUser` then `usp_CreateStudent` (no single procedure). The app runs both
  in one transaction on one connection (`Db.InTransactionAsync`), so if the second fails the account is rolled back too.
- **Not in the MVP** (procedures exist): departments, programs, academic years/semesters, grading schemes, instructors.
