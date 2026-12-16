#!/bin/bash
# usage: scenario.sh <1.3|6.4> <port>   -> fresh isolated fixture, app, browser scenario, DB + QR evidence
set -e
SC=$1; PORT=$2; P=/tmp/ss/work; S=/home/claude/tools/dsqlcmd
DB=TranscriptDB_Test_$(od -An -N16 -tx1 /dev/urandom | tr -d '[:space:]')
EV=/tmp/ss/evidence/$SC; rm -rf $EV; mkdir -p $EV
echo "== Scenario $SC on isolated fixture $DB  $(date -Iseconds)"
bash /tmp/ss/mkuni.sh $P $DB
q(){ $S -C -h-1 -W -Q "SET NOCOUNT ON; USE $DB; $1" | grep -v "Changed database"; }
if [ $SC = 1.3 ]; then
  echo "-- before: status / candidates / graduation records"
  q "SELECT s.student_number,s.academic_status,p.ects,p.cgpa,p.eligible FROM dbo.Students s JOIN obs.Membership m ON m.student=s.student_id JOIN obs.Progress p ON p.member_id=m.id WHERE s.student_number='NV100002'"
  q "SELECT 'candidates',COUNT(*) FROM obs.Progress p JOIN obs.Membership m ON m.id=p.member_id WHERE p.eligible=1 AND m.state='Active'"
  q "SELECT 'graduation_records',COUNT(*) FROM dbo.Graduation_Records g JOIN dbo.Students s ON s.student_id=g.student_id WHERE s.student_number='NV100002'"
  q "SELECT 'awards',COUNT(*) FROM obs.Award a JOIN obs.Membership m ON m.id=a.member_id JOIN dbo.Students s ON s.student_id=m.student WHERE s.student_number='NV100002'"
fi
cd /tmp/ss/harness
POSTCMD=""; [ $SC = 6.4 ] && POSTCMD="python3 /tmp/ss/harness/check64.py $EV $PORT"
SCRIPT=scenarios.mjs TDB_SCENARIO=$SC TDB_EVIDENCE=$EV POST="$POSTCMD" /tmp/ss/harness/browser.sh $P /tmp/ss/pub $DB $PORT
if [ $SC = 1.3 ]; then
  echo "-- after"
  q "SELECT s.student_number,s.academic_status,s.graduation_semester_id,m.state,m.end_term FROM dbo.Students s JOIN obs.Membership m ON m.student=s.student_id WHERE s.student_number='NV100002'"
  q "SELECT 'candidates',COUNT(*) FROM obs.Progress p JOIN obs.Membership m ON m.id=p.member_id WHERE p.eligible=1 AND m.state='Active'"
  q "SELECT 'graduation_records',COUNT(*) FROM dbo.Graduation_Records g JOIN dbo.Students s ON s.student_id=g.student_id WHERE s.student_number='NV100002'"
  q "SELECT 'awards',COUNT(*),MAX(JSON_VALUE(a.snapshot,'\$.state')) FROM obs.Award a JOIN obs.Membership m ON m.id=a.member_id JOIN dbo.Students s ON s.student_id=m.student WHERE s.student_number='NV100002'"
fi
$S -C -b -Q "ALTER DATABASE [$DB] SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE [$DB];" >/dev/null && echo "fixture $DB dropped"
