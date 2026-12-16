# SmartScript OBS v3 · Windows development build

COME301 Group 9 · Student Information System

SmartScript is the user-visible name of the system. The login screen, header, browser tab title, favicon and official PDF footer use the SmartScript name and the original SmartScript logo (`TranscriptWeb/wwwroot/img/smartscript-logo.png`, unchanged 128×128 PNG). Technical names are unchanged: the `TranscriptDB` database, `TranscriptWeb` project and namespaces, SQL objects, routes and connection settings keep their original names.

The Turkish and English academic center extends the v2 application with course selection, advisor review, teaching, attendance, grading, graduation and verifiable documents. See [verification status](docs/verification.md) for the scope of tested results.

## Run the separate demo on Windows

1. Extract the entire project to a new writable folder. Install SQL Server LocalDB and the .NET prerequisites below. Double-click **OBS.cmd**. On the first launch, choose a local demo password of at least eight characters. Use fictional data and a password you do not use elsewhere.
2. The launcher publishes into `demo-app`, creates a separate `TranscriptDB_Demo_<id>` database using Windows authentication, and opens the login page. Existing TranscriptDB databases are left alone. Subsequent launches reuse that folder and database. Stop the app with Ctrl+C. Use a fresh extraction to try a new build independently.
3. Sign in with one of the examples below and the password you chose. To use an existing local SQL Express instance for the first installation, run `powershell -NoProfile -ExecutionPolicy Bypass -File tools\setup.ps1 -PrivateDemo -Server ".\SQLEXPRESS"` from the project folder and then open **OBS.cmd**.

| Login | Suggested walkthrough |
| --- | --- |
| nova.13 | In **Semester course selection**, use **Select course** for sections A of N1101 and N1102. Review the time conflict warning and use **Submit for advisor approval**. |
| mentor.1 | Review NV100013's registration request as advisor and approve, return or reject it. Open N1101 as the assigned instructor. |
| nova.8 and nova.9 | Compare assessment publication and attendance risk. A make-up result keeps the original final visible and transfers its weight. The default final threshold is 35 and can be changed or disabled. |
| nova.2 and nova.1 | Compare a graduation candidate and a graduate. Review the academic record and document options. |
| registrar | Review program memberships, advisory assignments, academic requests, exceptions and awards. |
| admin | Review structure, curricula, calendar, teaching locations and access. |

The fictional demo uses fixed academic dates. The example course selection is intended for Fall 2026 while registration is open, including 15 December 2026 (the window closes on 23 December 2026). The application checks Istanbul time. Check the relevant windows if a command is unavailable. The student timetable warning allows overlapping classes. Room and instructor conflicts are handled separately.

## Course selection and advisor decisions

The student selects sections in **Akademik merkez → Dönem ders seçimi** (*Semester course selection*) with **Dersi seç** (*Select course*), removes one with **Seçimi kaldır** (*Remove selection*) and sends the **Ders kayıt talebi** (*Registration request*) with **Ders seçimini danışman onayına gönder** (*Submit for advisor approval*). Quota, prerequisite, ECTS and date checks are unchanged. A timetable overlap is still a warning. A submitted request holds its seats but creates no enrollment until the assigned advisor approves it. Internally the request is still stored in `obs.Basket` and `obs.BasketItem`, and the operations keep their names (`add`, `remove`, `submit`, `approve`, `return`, `reject`).

| Advisor decision | Effect | Student |
| --- | --- | --- |
| **Onayla / Approve** | All rules are rechecked. Enrollments and timetable entries are created in one transaction. | Sees the courses in the timetable. |
| **İade et / Return** | The request goes back to the student (`Returned`). No enrollment. Held seats are released. | Can edit and resubmit the same request. All rules are checked again on resubmission. |
| **Reddet / Reject** | The request is closed for good (`Rejected`). No enrollment. Held seats are released. | Cannot edit or resubmit it, but can start a new course selection. |

Return and Reject need a reason. An empty or whitespace-only reason is refused by the browser form, by the web controller and by `obs.ChangeBasket` inside the database transaction (error 51210). The reason is shown on the student's request card and in a separate Return or Reject notification. Only the assigned advisor with the Instructor role can decide. A second decision on the same request is refused (51209). Every decision is kept in the read-only `obs.BasketDecision` history, including a return that is later resubmitted. Migration `014_decisions.sql` adds this. It is backward compatible, safe to run again and backfills earlier decisions that have a reason. The advisor screen explains the difference between Return and Reject in Turkish and English.

## Quota demo (three seat situations)

The university demo installs `demo/University_Quota.sql` after `demo/University.sql`. It uses three existing Fall 2026 sections and gives each a real seat situation. The seats are registered enrollments of existing fictional students (never nova.1 to nova.17). No course, student or other section is created, changed or deleted. The script can be run again safely and only tops sections up to the target.

| Course (section) | Capacity | Taken | Left | What the student sees |
| --- | --- | --- | --- | --- |
| **N1103 / B** Design Research 1 | 40 | 32 | 8 | Available. **Dersi seç / Select course** works. |
| **N1104 / B** Design Materials 1 | 30 | 30 | 0 | Full. The course is listed, the button is disabled and the card says *Kontenjan dolu: bu şube şu anda seçilemez.* / *Section is full: it cannot be selected right now.* |
| **N1105 / B** Design Ethics 1 | 40 | 39 | 1 | Last seat. It can be selected. After one request submits it, it becomes full for everyone else. |

**Presentation account:** sign in as **nova.14** (advisor mentor.2) in Turkish, open **Akademik merkez → Dönem ders seçimi → Ders seçimi** and show the three sections above. Sign in as **nova.15** in English to show the English message and to compete for the last seat of N1105/B: the first request that is submitted holds it, the second is refused. The screen shows the seats left ("Kontenjan 8"); a full section shows "0 · dolu". The interface check is only a convenience. The server and SQL Server refuse to submit a request for a full section (error 51203), and a refused request creates no reservation and no partial enrollment. A request only holds seats once it is submitted and enrollments exist only after advisor approval. The demo is consumed as you use it; rebuild the demo database to reset the numbers.

## Presentation and live role checks

Use [the searchable offline directory](docs/OBS-Sunum.html) or [the Turkish course registration walkthrough](docs/Ders-Kaydi.md). The directory shows the initial 500 fictional NOVA profiles. The Registrar dashboard and graduation list use the Academic center's candidate status for program members and the existing audit for legacy students. The final decision for a program member is handled in **Academic center → Student records → Graduation candidates**.

With the university demo running, launch `Roller.cmd` and enter the shared demo password at the local masked prompt. The launcher records its port, process ID and start time in the ignored demo folder. The role test follows the last demo started from this installation and stops if that process has ended. For older installations with no launch record it defaults to 5080. Check the address printed before entering the password. To select a specific port explicitly, run `Roller.cmd -Port 5081`.

The runner uses independent Edge browser contexts and checks the original demo scenarios. It submits only login and logout forms. Normal login audit records are created. Results are in `logs/roles-*.txt`. Use `Roller.cmd -PublicOnly` for anonymous checks. Edited data or individual password changes can change the expected results.

For an additional experimental graduation and official transcript test on a disposable database, set `TDB_TEST_AWARD=1` for one `Prova.cmd` process. The normal role check never runs this scenario. The opt-in scenario requires its own verification.

## Verify the build

From this folder on Windows, run **Dogrula.cmd**. Double-clicking it also works. The default test server is Windows LocalDB. To use a different local SQL Server instance with Windows authentication, run `Dogrula.cmd -Server ".\SQLEXPRESS"`. The account must be able to create and drop its own test databases.

| Command | What it verifies |
|---|---|
| `Dogrula.cmd -Offline` | SQL input routing, fixture naming, script syntax, Razor compilation and 49 application checks. No database required. |
| `Testler.cmd -SqlOnly` | Original SQL suite, a twice-applied upgrade with five checks, a fresh v2 SQL suite, the OBS v3 decision regression (`tests/decisions.sql`, 34 checks) and the quota demo regression (`tests/quota.sql`, 12 checks) on their own university fixtures. |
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

## Final revision results (15 December 2026)

All suites were re-run on isolated databases. Details, environment and stand-ins are in [verification status](docs/verification.md).

| Check | Result |
| --- | --- |
| `09_tests.sql` (original) | 134 / 134 |
| `13_v2_tests.sql` (v2) | 124 / 124 |
| `tests/decisions.sql` (OBS v3 Approve / Return / Reject) | 34 / 34 |
| `tests/quota.sql` (quota demo: available, full, last seat) | 12 / 12 |
| Offline application checks | 49 / 49 |
| Release build | 0 warnings, 0 errors |
| Razor and PDF rendering, QR matrix | 34 / 34, QR passed |
| Browser: four roles, portal, Return/Reject flow | passed |
| User scenarios | 31 / 31 original (1.3 and 6.4 now verified) and 8 new OBS v3 scenarios |
| Rehearsal: backup, restore, migrations twice, history hashes | passed |
| Live role check (`Roller.cmd` stand-in) | incomplete: public checks and 7 of 9 accounts passed; the Registrar login exceeded the script's 8-second limit on the Linux test machine, as it also did for the unmodified original build |

### Known limitations

- The `.cmd` launchers, LocalDB and Edge need Windows. The final revision was verified on Linux with SQL Server 2022 and Chrome by running the same PowerShell scripts and test files. Run `Prova.cmd` once on the Windows presentation machine before the demo.
- The optional ScriptDom SQL parser check is skipped when the Visual Studio SQL tooling is not installed. SQL Server still executes every script.
- The v3 portal PDFs print the fictional institution name stored in the demo data. The v3 graduation decision writes `obs.Award`, not the legacy `dbo.Graduation_Records` table.

- The Fall 2026 demo registration window closes on 23 December 2026. Later demonstrations need new dates in **Academic center → Calendar and rooms**.

### Package contents

`SmartScript_FINAL_DELIVERY.zip` contains this project folder (source, numbered SQL scripts, migrations 001–014, demo data, SQL and browser tests, launchers and configuration templates), the unchanged Phase 1 report, the updated test document and presentation, the original SmartScript logo and the 15 December 2026 test logs. Build output, dependencies, local settings, passwords and database backups are excluded.

## Working tree

- The numbered SQL scripts and MVC application are retained in their original layout for the baseline. The original v2 test expectations are unchanged.
- [Archived v2 notes](docs/README_v2_original.md) describe the original version. Current Windows commands and observed results are documented here and in the run record.
- The approved ticket list is maintained separately in the project workspace. Future changes must preserve historical records and keep legacy regression fixtures separate from changed v3 expectations.
- Exclude build products, dependencies, local credentials, logs and backups from source control. This project has not been published.
