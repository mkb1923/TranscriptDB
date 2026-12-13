# Ticket 01 verification record

**13 December 2026 · Baseline suites passed · Windows**

The archived v2 input SHA-256 is `e55a99aa28a1655a257ebea9d6c63d766ec8eee841d7e1414d953a0f6fbee0ff`. The working application's original C#, views, assets and SQL test scripts were compared against the source archive. No academic data migration was performed.

| Check | Observed result |
|---|---|
| Toolchain | .NET SDK 9.0.305, ASP.NET Core and .NET runtime 8.0.20, net8.0 reference packs, Windows PowerShell 5.1. A separate SDK 8 install and sqlcmd were absent. |
| Offline project | 33 checks passed, including compilation of 43 Razor templates, TR/EN presence for 777 keys, weighted scores, display formatting, section behavior, role routing and session revocation. This build excludes database services, MVC controllers and PDF generation. |
| SQL parsing | ScriptDom 16 parsed 19 source scripts and 266 corresponding batches including isolated target substitution. Syntax checks cannot establish database semantics. |
| SQL inventory | All 134 original and 124 v2 case identifiers were present. The five upgrade conditions are evaluated as one group by the unchanged script. |
| SQL execution | 134 original and 124 v2 cases passed. Zero failed, skipped or unexecuted. All five upgrade conditions passed as one group. The runner created and removed temporary fixtures. |
| Dependency restore and web build | Release build succeeded with zero warnings and errors after package restore. |
| Full browser journeys | Student, Instructor, Registrar and Administrator each signed in and reloaded their authorized dashboard in a separate browser context. |
| Startup failure handling | A missing published application produced a nonzero exit rather than opening an unresponsive browser tab. |
| Script checks | Windows PowerShell and JavaScript syntax passed. The separate Bash runner passed a syntax check only. |

## Evidence and limits

The complete user-run Windows check ended at 02:16 on 13 December 2026. Local evidence is in baseline-20261213-021527.txt and sql-9aa3201df43c45b08e2051187a6f5a66.json. The SQL-only report omits the build. The parent log records the build and browser stages. The npm update notice was informational.

## Full Windows rehearsal · 13 December 2026, 14:57

Prova.cmd passed offline, SQL, build, browser and rehearsal stages, each with exit code 0. Local evidence is in baseline-20261213-145546.txt, sql-6b133597a89c48bf94ee5f179080a082.json and rehearsal-01c866fc826f4ee3aab6407d948a9137.

- The 134 original and 124 v2 cases passed again with no skipped or unexecuted cases. Both setup modes and startup succeeded. A database without demo users reached the login page.
- The original, restored, twice-upgraded and recovered fixtures retained matching hashes for all 13 historical tables. The browser transcript retained the same 35 rows. The source remained unchanged. Cleanup succeeded.
- Exam rollback, retry, instructor scope, localized announcement recipients, read state, immediate session revocation, remaining-role access and attributed admin audit passed.
- The review report contained 31 advisor and 31 curriculum gaps, 69 unverified catalog pairs, 230 offering snapshots, 740 participation dates and 329 room references. These are unresolved mappings in fictional v2 data. No conversion was inferred.

This run covers migrations 001 and 002. Subsequent migrations require their own run.