#!/usr/bin/env bash
# Runs every script in order against a SQL Server instance (SQL authentication).
# WARNING: drops and recreates TranscriptDB - all existing data in it is lost.
# Usage: SERVER=localhost USER_NAME=sa ./run_all.sh      (the -I switch is required: QUOTED_IDENTIFIER ON)
# The password is asked once at a hidden prompt. It is never put on a command line (-P) or written to a file;
# it is handed to sqlcmd through the SQLCMDPASSWORD environment variable of this process only.
set -euo pipefail
S="${SERVER:-localhost}"; U="${USER_NAME:-sa}"
if [ -z "${SQLCMDPASSWORD:-}" ]; then
  read -r -s -p "SQL Server password for $U on $S: " SQLCMDPASSWORD; echo
fi
export SQLCMDPASSWORD
trap 'unset SQLCMDPASSWORD' EXIT
run() { echo ">>> $1"; sqlcmd -S "$S" -U "$U" -C -I -b -f 65001 -i "$1"; }   # -f 65001: files are UTF-8 (Turkish names in 08)
# v2 safety: this developer script deletes TranscriptDB; ask first (tools/run_tests.sh uses a separate TranscriptDB_Test copy)
read -r -p "run_all.sh DROPS TranscriptDB and reloads the legacy demo data. Type SIL to continue: " ok
[ "$ok" = "SIL" ] || { echo "Cancelled; TranscriptDB was not touched."; exit 1; }
sqlcmd -S "$S" -U "$U" -C -Q "IF DB_ID(N'TranscriptDB') IS NOT NULL BEGIN ALTER DATABASE TranscriptDB SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE TranscriptDB; END"
for f in 00_create_database 01_schema 02_indexes 03_functions_views 04_procedures_core 04_procedures_grading 04_procedures_reports \
         05_triggers 06_security 07_seed_config 08_demo_data 08b_audit_logging 09_tests; do
  run "$f.sql"
done
