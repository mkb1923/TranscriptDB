# OBS v3 verification

## Live role checks on 13 December 2026

`Roller.cmd` exercised the running university demo from 21:02:02 to 21:02:42 Istanbul time. Nine accounts passed login, page reload and logout checks, with zero reported failures. The login page loaded and six protected URLs redirected anonymous users to sign in. The run made no changes to grades, enrollment or graduation.

| Accounts | Observed in the live run |
| --- | --- |
| nova.13, nova.1, nova.2, nova.9, nova.12 | Four PDF downloads, graduate certificate restriction, denial of another student's record, candidate at 4.00 and 240 ECTS, DZ and unassigned advisor |
| mentor.1, mentor.2 | Advisor and section isolation, N1101/A roster, four meetings, 240 of 480 minutes for NV100009, 70 percent minimum and DZ |
| registrar, admin | Student records and advisor controls, candidate figures, document queue, room and calendar settings and cross-role denials |

Local log `logs/roles-2026-12-13T18-02-02-060Z.txt` uses UTC in its filename. SHA-256 `12da2e9e25839a0fdb6402a0018123d13fef9bab969692e070e40abcefa42476`. The additional opt-in award and official transcript write test is outside this result.

## Windows rehearsal passed on 13 December 2026

`Prova.cmd` ran from 20:07:05 to 20:10:37 Istanbul time. The offline, SQL, Release build, rendering, browser and rehearsal stages each returned exit code 0. This run used SQL Server 2019 LocalDB 15.0.4382.1, .NET SDK 9.0.305 and the .NET 8 runtime. The earlier [baseline](baseline.md) remains a separate record for migrations 001 and 002.

| Scope | Result | Coverage |
| --- | --- | --- |
| Regression | Passed | 134 original and 124 v2 SQL checks with no failures, skips or unexecuted checks. The five upgrade checks passed as a group. |
| Source and rendering | Passed | 44 offline checks, zero build warnings or errors, 30 bilingual Razor and PDF checks and an independent QR matrix comparison. |
| Browser and permissions | Passed | Four role dashboards, targeted announcements, role revocation, mobile TR/EN navigation, time-conflict warning, advisor approval, denied access and PDF downloads. |
| Catalog and university | Passed | Shared course edits, frozen credits, 2023 and 2026 cohorts, electives, two demo builds, candidate and grading checks. Two simultaneous sessions competed for the last seat with no partial hold. |
| Upgrade and recovery | Passed | Migrations through 013 applied twice. All 13 historical hashes matched on the restored copy, after each upgrade, on the untouched source and after recovery. The original 35-row transcript remained consistent. No-demo startup and fixture cleanup passed. |

The automated run covers selected flows from the [specification](TranscriptDB-v3-Spec.md). Individual acceptance criteria outside those flows remain open. The test used isolated databases. Deployment against a working v2 database was outside its scope.

### Legacy mapping review

The source inventory contained 1,430 review entries across seven categories. There were 69 unverified local-credit and ECTS pairs, 230 offering credit snapshots, 740 enrollment date ranges, 230 class locations and 99 exam locations. For 31 students the advisor history and intake curriculum were both missing, producing 62 entries. These are missing facts in the legacy source. A data owner must supply authoritative values before those records can be treated as fully mapped. The original history remains available.

### Query observations

The second demo contained 531 students, 245 courses and 105 academic attempts. Query results were identical before and after migration 013. The table gives median client elapsed milliseconds for three measured calls following one warm-up per query.

| Query | Before indexes (ms) | After indexes (ms) |
| --- | ---: | ---: |
| Registration options | 4.223 | 3.985 |
| Transcript | 29.735 | 4.825 |
| Graduation | 42.460 | 16.709 |

These observations describe one local run. Cache state and measurement order can affect the results.

Local evidence comes from `logs/baseline-20261213-200705.txt` (SHA-256 `c743edd18efba73c991b4bd9e3272b324402617a3667fea7343236b43f25a69a`) and `logs/rehearsal-749b7891458e440891be495216690559`. Raw logs are excluded from the source archive.

## Reproduce locally

1. Start from a new extraction. Install the prerequisites in the [setup guide](../README.md). Use an account able to create and back up local test databases. The SQL process needs access to the backup folder. Run `Prova.cmd` once from the project directory. Use `Prova.cmd -Server ".\SQLEXPRESS"` for a local named Windows instance.
2. Check the last baseline log and the corresponding rehearsal directory under `logs`. Inspect failures, skips and the mapping inventory individually. Confirm historical hashes after a repeated upgrade, the unchanged source and a separate restore. Empty fixtures and baseline checks are distinct from the expanded university fixture.
3. The rehearsal builds the same fictional university on two restored copies. Population bounds and selected student outcomes are checked in SQL. Calendar-dependent scenarios use the Fall 2026 fixture with Istanbul time. The registration example is in the open window on 13 December 2026. Beyond the configured dates, review calendar and section windows before interpreting a closed registration or grading period as a defect.
4. Review the registration, transcript and graduation samples in `queries-before.json` and `queries-after.json`. The second copy receives migration 013 between these samples. Each query has one warm-up followed by three client elapsed times in milliseconds, including connection and result handling. A result mismatch fails the run. Do not infer a speedup from three timings. Check the database engine version, row counts and actual execution plans when investigating a regression.
5. Review advisor access, student schedule warnings, PDF downloads, grade boundaries and the competing last-seat test. Check any uncovered acceptance scenarios manually, especially older documents, simultaneous role changes, calendar boundaries and event recipients. Successful rendering cannot establish database authorization or concurrency.

The project preserves the original v2 representation for old readers. Missing academic mappings remain explicit for human review. Keep backups, generated files, local settings, passwords and rehearsal evidence out of Git.
