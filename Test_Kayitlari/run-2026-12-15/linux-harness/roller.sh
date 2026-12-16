#!/bin/bash
# Linux stand-in for Roller.cmd: university fixture + app on localhost:5085, then tests/roles-live.mjs (read-only) with the fixture password on stdin.
set -e
DB=TranscriptDB_Test_$(od -An -N16 -tx1 /dev/urandom | tr -d '[:space:]')
echo "== Roller (Linux stand-in) on $DB $(date -Iseconds)"
bash /tmp/ss/mkuni.sh ${PROJ:-/tmp/ss/work} $DB
export Demo__ShowAccounts=true Demo__Academic=true  # as written by tools/setup.ps1 for the OBS.cmd demo
SCRIPT="roles-live.mjs http://localhost:5085 --public" POST='echo "$SECRET" | TDB_BROWSER=chrome node roles-live.mjs http://localhost:5085; cp ../logs/roles-*.txt /tmp/ss/runlogs/ 2>/dev/null || true' /tmp/ss/harness/browser.sh ${PROJ:-/tmp/ss/work} ${PUBD:-/tmp/ss/pub} $DB 5085 || rc=$?
/home/claude/tools/dsqlcmd -C -b -Q "ALTER DATABASE [$DB] SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE [$DB];" >/dev/null && echo "fixture $DB dropped"
exit ${rc:-0}
