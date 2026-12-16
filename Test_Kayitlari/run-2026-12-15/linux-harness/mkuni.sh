#!/bin/bash
# usage: mkuni.sh <projectdir> <dbname>  -> fresh v3 university fixture (same order as tools/setup.ps1 -PrivateDemo)
set -e
P=$1; DB=$2; S=/home/claude/tools/dsqlcmd; T=$(mktemp -d)
$S -C -b -Q "IF DB_ID('$DB') IS NOT NULL BEGIN ALTER DATABASE [$DB] SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE [$DB]; END; CREATE DATABASE [$DB];" >/dev/null
cd $P
for f in 01_schema.sql 02_indexes.sql 03_functions_views.sql 04_procedures_core.sql 04_procedures_grading.sql 04_procedures_reports.sql 05_triggers.sql 06_security.sql 07_seed_config.sql 08b_audit_logging.sql 10_v2_schema.sql 11_v2_procedures.sql 12_v2_demo_data.sql TranscriptWeb/Tools/create_app_user.sql $(ls migrations/*.sql | sort) demo/University.sql $3; do
  sed -E "s/\bTranscriptDB\b/$DB/g" "$f" > $T/x.sql
  $S -C -I -b -f 65001 -i $T/x.sql > $T/out.log 2>&1 || { tail -20 $T/out.log; echo "FAILED $f"; exit 1; }
done
echo "fixture $DB ready"
