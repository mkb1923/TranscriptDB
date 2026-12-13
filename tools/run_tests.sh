#!/usr/bin/env bash
# Runs the database test suites on a throw-away copy with a unique name (never touches TranscriptDB).
#   1) legacy suite: 00..08 + 08b + 09_tests.sql (original 134 checks), then the v2 upgrade (10, 11) applied twice on top
#   2) v2 suite:     00..07 + 08b + 10 + 11 + 12 (v2 demo data) + create_app_user + 13_v2_tests.sql
# Usage: SQLCMD="sqlcmd -S localhost -U sa -P ..." tools/run_tests.sh      (default: sqlcmd -S localhost -E)
set -euo pipefail
cd "$(dirname "$0")/.."
SQLCMD=${SQLCMD:-"sqlcmd -S localhost -E"}
TMP=$(mktemp -d)
DB=
release_fixture() {
  if [[ "$DB" =~ ^TranscriptDB_Test_[0-9a-f]{32}$ ]]; then
    $SQLCMD -C -b -d master -Q "DROP DATABASE [$DB];" || { echo "Cleanup failed for $DB" >&2; return 1; }
    DB=
  fi
}
new_fixture() {
  local name
  name="TranscriptDB_Test_$(od -An -N16 -tx1 /dev/urandom | tr -d '[:space:]')"
  [[ "$name" =~ ^TranscriptDB_Test_[0-9a-f]{32}$ ]] || return 1
  $SQLCMD -C -b -d master -Q "CREATE DATABASE [$name];"
  DB="$name"
}
trap 'release_fixture' EXIT
run() { for f in "$@"; do
          sed -E "s/\bTranscriptDB\b/$DB/g" "$f" > "$TMP/$(basename "$f")"
          echo ">>> $f"
          $SQLCMD -C -I -b -f 65001 -i "$TMP/$(basename "$f")" > "$TMP/out.log" 2>&1 || { cat "$TMP/out.log"; echo "FAILED: $f"; exit 1; }
          grep -E "checks passed|FAILED|PASS|FAIL" "$TMP/out.log" | grep -vE "^V[0-9]+ +PASS" | tail -3 || true
        done; }
BASE="01_schema.sql 02_indexes.sql 03_functions_views.sql 04_procedures_core.sql 04_procedures_grading.sql 04_procedures_reports.sql 05_triggers.sql 06_security.sql 07_seed_config.sql"
echo "== legacy suite (original tests) + v2 upgrade on top"
new_fixture; run $BASE 08_demo_data.sql 08b_audit_logging.sql 09_tests.sql 10_v2_schema.sql 11_v2_procedures.sql 10_v2_schema.sql 11_v2_procedures.sql tools/upgrade_checks.sql
echo "== v2 suite"
release_fixture; new_fixture; run $BASE 08b_audit_logging.sql 10_v2_schema.sql 11_v2_procedures.sql 12_v2_demo_data.sql TranscriptWeb/Tools/create_app_user.sql 13_v2_tests.sql
release_fixture; rm -rf "$TMP"; echo "ALL DATABASE TESTS PASSED"
