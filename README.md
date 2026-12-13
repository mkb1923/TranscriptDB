# TranscriptDB v3 · Windows development build

COME301 Group 9 · Student Information System

The Turkish and English academic center extends the v2 application with course selection, advisor review, teaching, attendance, grading, graduation and verifiable documents. See [verification status](docs/verification.md) for the scope of tested results.

## Run the separate demo on Windows

1. Extract the entire project to a new writable folder. Install SQL Server LocalDB and the .NET prerequisites below. Double-click **OBS.cmd**. On the first launch, choose a local demo password of at least eight characters. Use fictional data and a password you do not use elsewhere.
2. The launcher publishes into `demo-app`, creates a separate `TranscriptDB_Demo_<id>` database using Windows authentication, and opens the login page. Existing TranscriptDB databases are left alone. Subsequent launches reuse that folder and database. Stop the app with Ctrl+C. Use a fresh extraction to try a new build independently.
3. Sign in with one of the examples below and the password you chose. To use an existing local SQL Express instance for the first installation, run `powershell -NoProfile -ExecutionPolicy Bypass -File tools\setup.ps1 -PrivateDemo -Server ".\SQLEXPRESS"` from the project folder and then open **OBS.cmd**.

| Login | Suggested walkthrough |
| --- | --- |
| nova.13 | In the basket, select sections A of N1101 and N1102. Review the time conflict warning and submit both courses. |
| mentor.1 | Review NV100013 as advisor. Open N1101 as the assigned instructor. |
| nova.8 and nova.9 | Compare assessment publication and attendance risk. A make-up result keeps the original final visible and transfers its weight. The default final threshold is 35 and can be changed or disabled. |
| nova.2 and nova.1 | Compare a graduation candidate and a graduate. Review the academic record and document options. |
| registrar | Review program memberships, advisory assignments, academic requests, exceptions and awards. |
| admin | Review structure, curricula, calendar, teaching locations and access. |

The fictional demo uses fixed academic dates. The example basket is intended for Fall 2026 while registration is open, including 13 December 2026. The application checks Istanbul time. Check the relevant windows if a command is unavailable. The student timetable warning allows overlapping classes. Room and instructor conflicts are handled separately.

## Presentation and live role checks

Use [the printable student shortlist and test sheet](docs/OBS-Sunum.pdf), [the searchable offline directory](docs/OBS-Sunum.html) or [the Turkish course registration walkthrough](docs/Ders-Kaydi.md). The directory shows the initial 500 fictional NOVA profiles. The Registrar dashboard and graduation list use the Academic center's candidate status for program members and the existing audit for legacy students. The final decision for a program member is handled in **Academic center → Student records → Graduation candidates**.

With the university demo running, launch `Roller.cmd` and enter the shared demo password at the local masked prompt. The launcher records its port, process ID and start time in the ignored demo folder. The role test follows the last demo started from this installation and stops if that process has ended. For older installations with no launch record it defaults to 5080. Check the address printed before entering the password. To select a specific port explicitly, run `Roller.cmd -Port 5081`.

The runner uses independent Edge browser contexts and checks the original demo scenarios. It submits only login and logout forms. Normal login audit records are created. Results are in `logs/roles-*.txt`. Use `Roller.cmd -PublicOnly` for anonymous checks. Edited data or individual password changes can change the expected results.

For an additional experimental graduation and official transcript test on a disposable database, set `TDB_TEST_AWARD=1` for one `Prova.cmd` process. The normal role check never runs this scenario. The opt-in scenario requires its own verification.

## Verify the build

From this folder on Windows, run **Dogrula.cmd**. Double-clicking it also works. The default test server is Windows LocalDB. To use a different local SQL Server instance with Windows authentication, run `Dogrula.cmd -Server ".\SQLEXPRESS"`. The account must be able to create and drop its own test databases.

| Command | What it verifies |
|---|---|
| `Dogrula.cmd -Offline` | SQL input routing, fixture naming, script syntax, Razor compilation and 49 application checks. No database required. |
| `Testler.cmd -SqlOnly` | Original SQL suite, a twice-applied upgrade with five checks, and a fresh v2 SQL suite. |
| `Dogrula.cmd` | Offline checks, isolated SQL tests, full web build and four browser sessions against a separate fresh fixture. |
| `Prova.cmd` | Full baseline, repeated migrations, restore, no-demo setup, two university builds, query samples, grade rules, mobile browser flows and a last-seat race. |
| `Testler.cmd` | Isolated SQL tests and a web build. No browser dependency. |

Each run records its summary in the local logs directory. SQL reports distinguish passed, failed, skipped and unexecuted checks. An incomplete stage returns a nonzero exit code. Set `TDB_NO_PAUSE=1` for unattended command execution.

### Prerequisites

- Windows PowerShell 5.1, the .NET 8 SDK or a compatible newer SDK, .NET 8 and ASP.NET Core 8 runtimes and targeting packs. The web target remains net8.0.
- SQL Server 2019 or newer with a compatible database level. SQL Server 2022 is the original maintainer's reported baseline. On Windows these scripts use the SQL client in PowerShell. The separate shell scripts still use sqlcmd.
- A configured NuGet source or local cache containing Dapper, Microsoft.Data.SqlClient, QuestPDF and their dependencies. The offline test project references the installed framework and selected application sources directly.
- For browser tests use Node.js 20 or newer with npm and Microsoft Edge. The first complete verification installs the pinned playwright-core package in the tests project with lifecycle scripts disabled. Set `TDB_BROWSER=chrome` to use an installed Chrome browser. With Node available the offline run also checks JavaScript syntax.
- Optional SQL syntax checks use the Visual Studio SQL tooling installation of ScriptDom with its SQL Server 2022 parser. If unavailable, the offline report explicitly marks the parser step as skipped.

### Isolation

The Windows runner creates separate databases named TranscriptDB_Test_ followed by a random 32-character identifier. It never pre-clears a shared database. Each fixture uses its own connection target. The runner keeps session-local tables across batches of the same script. On exit it drops only the fixture it created. If the database is unexpectedly busy, the run reports cleanup failure instead of terminating other connections.

The browser stage publishes a private build, creates another disposable database, initializes the demo accounts with a random temporary password and serves the app on a loopback port. It verifies login and dashboard reload for Student, Instructor, Registrar and Administrator. No stored working credentials are needed. Browser checks run only when prerequisites pass.

## Rehearse an upgrade

Run **Prova.cmd** on Windows with LocalDB. It uses random demo credentials for the duration of the run. It does not need an existing installation. For local SQL Server Express the SQL service account must be able to write the rehearsal directory under logs. The rehearsal uses local file paths and is intended for a local instance.

1. Use setup and startup against a new populated v2 fixture. Capture hashes of the rendered transcript and 13 historical tables, including grade versions, decisions, graduation records, issued snapshots and audit rows.
2. Create a copy-only backup with checksums and restore under another name and file paths. Apply the numbered SQL migrations twice. Check the table hashes and compare the migration ledger and exception inventory across reruns.
3. Inspect `review.json` in the new rehearsal log directory. Each row identifies an entity, its ID and a missing mapping. The ledger records the original migration time. Neither the old credit field nor the v2 schema setting is reinterpreted.
4. Exercise the upgraded copy. The suite checks exam rollback and retries, notification recipients and read state, a temporary Registrar role for an instructor, immediate session revocation and preservation of the instructor's original role.
5. Create a faculty, two departments, two programs and one shared course on the upgraded copy. Open a 3-local-credit, 6-ECTS section, change the catalog to 4 and 7, and verify the earlier values remain visible. Reapply the catalog migration and check both snapshots.
6. Build the university twice from isolated copies. Check grading and graduation, compare indexed queries, run mobile portal flows and compete for one seat.
7. Verify the source still has its original historical hashes. Restore the backup to a third database and repeat the original logins and transcript check. Test setup without demo data. Remove the disposable databases and their temporary backup.

Each run leaves local evidence under logs. The final rehearsal stage must report PASS before treating these checks as verified. A failed backup or restore is a failed rehearsal. Never substitute a working database for a fixture.

## Optional installation into the named TranscriptDB database

1. Run `Kurulum.cmd -Server "(localdb)\MSSQLLocalDB"` or select your SQL instance explicitly. Use `-NoDemo` for a fresh database without demo data. Only choose a server where you intend to install or update TranscriptDB.
2. On a fresh demo installation, choose the local demo password when prompted. For unattended installation it can be provided as `TDB_DEMO_PASSWORD`. Do not commit passwords, settings overrides or connection strings.
3. Run `Baslat.cmd`. It checks the login response before opening the browser. Add `-NoBrowser` to suppress automatic browser launch. Stop with Ctrl+C.

| Demo login | Workspace |
|---|---|
| ayse.yildiz | Student |
| akara | Instructor |
| registrar | Registrar |
| admin | Administrator |

New installations include the migrations. Existing v2 databases retain their academic representation and inbox. Setup does not opt them into the v3 migrations automatically. Rehearse changes on a separate copy first. Setup stages the build before modifying SQL data and verifies a copy-only backup before updating an existing installation. Avoid the destructive rebuild option for ordinary setup. Prefer Windows authentication. SQL authentication stores the connection in a local configuration override that must remain private.

In Notifications, an Administrator can send a university announcement to all active accounts. An Instructor can choose an assigned offering with registered students. Each message is limited to 150 characters. The publisher's request ID makes a repeated submission safe. The same exam schedule submitted twice produces one event. Message text is displayed as written, with localized labels in Turkish and English.

## Catalog and credit pairs

In Academic structure, select a faculty before creating a department. The administrator can assign legacy departments from the unassigned list. Use one course code across programs. Each program selects that same course from the catalog, so name changes propagate to both.

For a legacy course, use Edit course and confirm local credits and ECTS from an authoritative source before opening a new section. Both fields accept one decimal place. The v2 demo does not establish the missing pairs. You can create a new course to test the full flow. New offerings freeze local credits, ECTS and the published grading scheme when created. The administration and registration screens use the offering snapshot.

The two extension tables preserve existing v2 rows. A missing pair stays explicitly unresolved. The v2 compatibility credit on newly verified catalog records equals ECTS for workload calculations. The migration does not change final grade history, convert the legacy transcript, or implement the later local-credit GPA rules.

## Intake curricula

Open a bachelor program under Academic structure and choose Intake curriculum. Create one draft per admission year. Add verified courses as required subjects or place them in a named elective pool with a minimum ECTS target. Publishing freezes the course names, credits and requirements. Published plans cannot be edited. A new intake starts with its own draft.

Students see the published plan for their program and the start year of their admission academic year. The choice preview checks distinct electives and does not enroll the student. The preview is separate from the dated membership and graduation audit in the academic center. The rehearsal tests two cohorts, a six-option pool with a 12-ECTS target and a later catalog change.

## Working tree

- The numbered SQL scripts and MVC application are retained in their original layout for the baseline. The original v2 test expectations are unchanged.
- [Archived v2 notes](docs/README_v2_original.md) describe the original version. Current Windows commands and observed results are documented here and in the run record.
- The approved ticket list is maintained separately in the project workspace. Future changes must preserve historical records and keep legacy regression fixtures separate from changed v3 expectations.
- Exclude build products, dependencies, local credentials, logs and backups from source control. This project has not been published.
