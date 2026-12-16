#!/bin/bash
# Linux stand-in for the SQL parts of tools/rehearse.ps1 (Prova.cmd), which needs Windows (LocalDB, Windows auth, powershell.exe).
# Uses only TranscriptDB_Test_<hex> fixtures and drops them at the end.
set -e
P=${1:-/tmp/ss/work}; S=/home/claude/tools/dsqlcmd; T=$(mktemp -d); OWN=()
new(){ echo TranscriptDB_Test_$(od -An -N16 -tx1 /dev/urandom | tr -d '[:space:]'); }
run(){ sed -E "s/\bTranscriptDB\b/$1/g" "$P/$2" > $T/x.sql; $S -C -I -b -f 65001 -i $T/x.sql > $T/out.log 2>&1 || { tail -20 $T/out.log; echo "FAILED $2 on $1"; exit 1; }; }
q(){ $S -C -I -h-1 -W -Q "SET NOCOUNT ON; USE [$1]; $2" | grep -v "Changed database" || true; }
cleanup(){ for d in "${OWN[@]}"; do $S -C -Q "IF DB_ID('$d') IS NOT NULL BEGIN ALTER DATABASE [$d] SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE [$d]; END" >/dev/null; done; echo "cleanup: ${#OWN[@]} fixtures dropped"; }
trap cleanup EXIT
DEMO="01_schema.sql 02_indexes.sql 03_functions_views.sql 04_procedures_core.sql 04_procedures_grading.sql 04_procedures_reports.sql 05_triggers.sql 06_security.sql 07_seed_config.sql 08b_audit_logging.sql 10_v2_schema.sql 11_v2_procedures.sql 12_v2_demo_data.sql TranscriptWeb/Tools/create_app_user.sql"
MIG=$(cd $P; ls migrations/*.sql | sort)
hashes(){ for t in "dbo.Students student_id" "dbo.Enrollments enrollment_id" "dbo.Courses course_id" "dbo.Course_Offerings offering_id" "dbo.Assessment_Results result_id" "dbo.Final_Grades final_grade_id" "dbo.Grade_Scales grade_scale_id" "dbo.Attendance_Records session_id,enrollment_id" "dbo.Graduation_Records student_id" "dbo.Registration_Requests request_id" "dbo.Grade_Correction_Requests request_id" "dbo.Transcript_Requests request_id" "audit.Audit_Log audit_id"; do set -- $t; echo "$1 $(q $2 "SELECT CONVERT(varchar(64),HASHBYTES('SHA2_256',(SELECT * FROM $1 ORDER BY $2 FOR JSON PATH, INCLUDE_NULL_VALUES)),2)")"; done; }
echo "== Rehearsal (Linux SQL stand-in) $(date -Iseconds)"
SRC=$(new); OWN+=($SRC); $S -C -b -Q "CREATE DATABASE [$SRC]" >/dev/null
for f in $DEMO; do run $SRC $f; done
echo "source v2 database installed: $SRC"
export SECRET=$(od -An -N16 -tx1 /dev/urandom | tr -d '[:space:]'); EVD=$T/evidence; mkdir -p $EVD
(cd /tmp/ss/pub && ConnectionStrings__TranscriptDb="Server=localhost;Initial Catalog=$SRC;User ID=sa;Password=${SQLCMDPASSWORD};TrustServerCertificate=True" Database__ImpersonateUser=transcript_app TDB_DEMO_PASSWORD=$SECRET dotnet TranscriptWeb.dll seed-demo-passwords)
STAGE=before TDB_EVIDENCE=$EVD /tmp/ss/harness/browser.sh $P /tmp/ss/pub $SRC 5096
q $SRC "SELECT CASE WHEN EXISTS(SELECT 1 FROM dbo.Graduation_Records) AND EXISTS(SELECT 1 FROM dbo.Transcript_Requests WHERE request_status='Issued' AND snapshot_json IS NOT NULL) AND EXISTS(SELECT 1 FROM dbo.Registration_Requests WHERE decided_at IS NOT NULL) AND EXISTS(SELECT 1 FROM dbo.Final_Grades) AND EXISTS(SELECT 1 FROM audit.Audit_Log) THEN 'PASS source has historical evidence' ELSE 'FAIL source lacks history' END"
hashes $SRC > $T/before.txt
BAK=/var/opt/mssql/data/rehearsal-$SRC.bak
$S -C -b -Q "BACKUP DATABASE [$SRC] TO DISK=N'$BAK' WITH COPY_ONLY,CHECKSUM" >/dev/null
$S -C -b -Q "RESTORE VERIFYONLY FROM DISK=N'$BAK' WITH CHECKSUM" | tail -1
restore(){ local n=$(new); OWN+=($n); RESTORED=$n; $S -C -b -Q "RESTORE DATABASE [$n] FROM DISK=N'$BAK' WITH CHECKSUM,RECOVERY, MOVE N'$SRC' TO N'/var/opt/mssql/data/$n.mdf', MOVE N'${SRC}_log' TO N'/var/opt/mssql/data/$n.ldf'" >/dev/null; }
restore; COPY=$RESTORED; hashes $COPY | diff -q $T/before.txt - >/dev/null && echo "PASS restored-before - all 13 historical hashes agree"
for round in 1 2; do
  for f in $MIG; do run $COPY $f; done
  hashes $COPY | diff -q $T/before.txt - >/dev/null && echo "PASS upgrade-$round (migrations 001-014) - all 13 historical hashes agree" || { echo "FAIL upgrade-$round history changed"; exit 1; }
  q $COPY "SELECT (SELECT * FROM dbo.Schema_Migrations ORDER BY migration_id FOR JSON PATH)+(SELECT * FROM dbo.Legacy_Review ORDER BY entity,entity_id,reason FOR JSON PATH)" | sed 's/"applied[^,]*,//g' > $T/manifest$round.txt
done
cmp -s $T/manifest1.txt $T/manifest2.txt && echo "PASS migration manifest and legacy review identical on retry" || echo "FAIL migration changed on retry"
echo "migrations recorded: $(q $COPY "SELECT STRING_AGG(migration_id,',') WITHIN GROUP (ORDER BY migration_id) FROM dbo.Schema_Migrations")"
echo "legacy review entries: $(q $COPY "SELECT COUNT(*) FROM dbo.Legacy_Review")"
run $COPY tests/notices.sql && echo "PASS notices.sql: exam commit, rollback, retry and instructor scope"
export TDB_AUDIENCE=$(q $COPY "SELECT (SELECT TOP(1) iu.username AS instructor, su.username AS recipient, e.offering_id AS offering, outsider.username AS outsider, outsider.student_id AS otherStudent FROM dbo.Enrollments e JOIN dbo.Students s ON s.student_id=e.student_id JOIN dbo.Users su ON su.user_id=s.user_id JOIN dbo.Offering_Instructors oi ON oi.offering_id=e.offering_id JOIN dbo.Instructors i ON i.instructor_id=oi.instructor_id JOIN dbo.Users iu ON iu.user_id=i.user_id CROSS APPLY (SELECT TOP(1) u.username,t.student_id FROM dbo.Students t JOIN dbo.Users u ON u.user_id=t.user_id WHERE dbo.fn_HasRole(t.user_id,N'Student')=1 AND NOT EXISTS(SELECT 1 FROM dbo.Enrollments other WHERE other.offering_id=e.offering_id AND other.student_id=t.student_id) ORDER BY t.student_id) outsider WHERE e.enrollment_status='Registered' AND dbo.fn_HasRole(s.user_id,N'Student')=1 AND dbo.fn_IsAssignedInstructor(i.user_id,e.offering_id)=1 AND dbo.fn_HasRole(i.user_id,N'Registrar')=0 ORDER BY e.offering_id,e.student_id,i.instructor_id FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)")
STAGE=upgraded TDB_EVIDENCE=$EVD POST="TDB_SMOKE_URL=http://127.0.0.1:5097 TDB_DEMO_PASSWORD=$SECRET TDB_STAGE=catalog TDB_BROWSER=chrome node role-smoke.mjs" /tmp/ss/harness/browser.sh $P /tmp/ss/pub $COPY 5097
hashes $COPY | grep -v '^audit' | diff -q <(grep -v '^audit' $T/before.txt) - >/dev/null && echo "PASS academic history retained after role changes (non-audit hashes agree)"
run $COPY tests/catalog.sql
SNAP="SELECT (SELECT o.offering_id,o.grading_scheme_id,p.local_credits,p.ects FROM dbo.Course_Offerings o JOIN dbo.Offering_Credits p ON p.offering_id=o.offering_id ORDER BY o.offering_id FOR JSON PATH)"
q $COPY "$SNAP" > $T/snap1; run $COPY migrations/003_catalog.sql; run $COPY migrations/004_intake.sql; run $COPY tests/catalog.sql; q $COPY "$SNAP" > $T/snap2
cmp -s $T/snap1 $T/snap2 && echo "PASS catalog.sql twice; catalog constraints and credit snapshots after repeated migration"
for build in 1 2; do
  restore; U=$RESTORED
  for f in $MIG; do [ $build = 2 ] && [ $(basename $f) = 013_access_paths.sql ] && continue; run $U $f; done
  run $U demo/University.sql
  [ $build = 2 ] && run $U migrations/013_access_paths.sql && echo "PASS build 2: 014 before 013, then 013 (index-only) applied"
  run $U tests/academic.sql
  q $U "SELECT (SELECT s.student_number,m.state,p.cgpa,p.ects,p.eligible FROM obs.Progress p JOIN obs.Membership m ON m.id=p.member_id JOIN dbo.Students s ON s.student_id=m.student WHERE s.student_number BETWEEN 'NV100001' AND 'NV100012' ORDER BY s.student_number FOR JSON PATH)" > $T/sum$build
  echo "build $build: $(q $U "SELECT CONCAT((SELECT COUNT(*) FROM dbo.Students),' students, ',(SELECT COUNT(*) FROM dbo.Courses),' courses')")"
done
cmp -s $T/sum1 $T/sum2 && echo "PASS two independent demo builds, population, candidate and grading boundaries (academic.sql)"
UNI=$U
(cd /tmp/ss/pub && ConnectionStrings__TranscriptDb="Server=localhost;Initial Catalog=$UNI;User ID=sa;Password=${SQLCMDPASSWORD};TrustServerCertificate=True" Database__ImpersonateUser=transcript_app TDB_DEMO_PASSWORD=$SECRET dotnet TranscriptWeb.dll seed-demo-passwords) | tail -1
STAGE=university AWARD=1 /tmp/ss/harness/browser.sh $P /tmp/ss/pub $UNI 5098
# Last seat: two sessions submit a two-course request for one remaining seat at the same time.
q $UNI "DECLARE @sid int=(SELECT id FROM obs.Sections WHERE code='N1101' AND section='A');
UPDATE dbo.Course_Offerings SET capacity=1+(SELECT COUNT(*) FROM obs.Seats WHERE section_id=@sid) WHERE offering_id=@sid;
INSERT obs.Basket(member_id,term,state) SELECT m.id,v.term,'Draft' FROM obs.Membership m JOIN dbo.Students s ON s.student_id=m.student CROSS JOIN obs.Sections v WHERE s.student_number IN('NV100016','NV100017') AND v.id=@sid;
INSERT obs.BasketItem(basket,section_id) SELECT b.id,v.id FROM obs.Basket b JOIN obs.Membership m ON b.member_id=m.id JOIN dbo.Students s ON s.student_id=m.student CROSS JOIN obs.Sections v WHERE s.student_number IN('NV100016','NV100017') AND v.code IN('N1101','N1102') AND v.section='A';" >/dev/null
for st in 16 17; do
 ( $S -C -I -h-1 -Q "SET NOCOUNT ON; USE [$UNI]; DECLARE @a int,@p nvarchar(max); SELECT @a=s.user_id,@p=CONCAT('{\"mid\":',b.member_id,',\"id\":',b.id,'}') FROM dbo.Students s JOIN obs.Membership m ON m.student=s.student_id JOIN obs.Basket b ON b.member_id=m.id WHERE s.student_number='NV1000$st'; EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@a; WAITFOR DELAY '00:00:00.250'; BEGIN TRY EXEC obs.ApplyChange @a,'submit',@p; PRINT 'NV1000$st submitted'; END TRY BEGIN CATCH PRINT CONCAT('NV1000$st refused ',ERROR_NUMBER()); END CATCH" > $T/race$st.txt 2>&1 ) &
done; wait; cat $T/race16.txt $T/race17.txt | grep NV
q $UNI "SELECT CASE WHEN (SELECT COUNT(*) FROM obs.Basket b JOIN obs.Membership m ON m.id=b.member_id JOIN dbo.Students s ON s.student_id=m.student WHERE s.student_number IN('NV100016','NV100017') AND b.state='Pending')=1 AND (SELECT COUNT(*) FROM obs.Seats WHERE section_id=(SELECT id FROM obs.Sections WHERE code='N1101' AND section='A'))<=(SELECT capacity FROM dbo.Course_Offerings WHERE offering_id=(SELECT id FROM obs.Sections WHERE code='N1101' AND section='A')) AND (SELECT COUNT(*) FROM obs.Seats t JOIN dbo.Students s ON s.student_id=t.student WHERE s.student_number IN('NV100016','NV100017') AND t.reserved=1)=2 THEN 'PASS last seat: exactly one of two simultaneous requests holds it, no partial hold' ELSE 'FAIL last seat' END" 2>/dev/null || q $UNI "SELECT b.state,COUNT(*) FROM obs.Basket b JOIN obs.Membership m ON m.id=b.member_id JOIN dbo.Students s ON s.student_id=m.student WHERE s.student_number IN('NV100016','NV100017') GROUP BY b.state"
# Simultaneous advisor decisions on one request: exactly one wins.
restore; D=$RESTORED; for f in $MIG; do run $D $f; done; run $D demo/University.sql
q $D "DECLARE @stu int=(SELECT user_id FROM dbo.Users WHERE username='nova.11'); DECLARE @mid int=(SELECT m.id FROM obs.Membership m JOIN dbo.Students s ON s.student_id=m.student WHERE s.user_id=@stu AND m.state='Active'); DECLARE @s int=(SELECT id FROM obs.Sections WHERE code='N1103' AND section='A'),@j nvarchar(max);
EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@stu; SET @j=CONCAT('{\"mid\":',@mid,',\"section\":',@s,'}'); EXEC obs.ApplyChange @stu,'add',@j;
DECLARE @b int=(SELECT id FROM obs.Basket WHERE member_id=@mid AND live=1); SET @j=CONCAT('{\"mid\":',@mid,',\"id\":',@b,'}'); EXEC obs.ApplyChange @stu,'submit',@j;" >/dev/null
for op in approve reject return; do
 ( $S -C -I -h-1 -Q "SET NOCOUNT ON; USE [$D]; DECLARE @stu int=(SELECT user_id FROM dbo.Users WHERE username='nova.11'); DECLARE @mid int=(SELECT m.id FROM obs.Membership m JOIN dbo.Students s ON s.student_id=m.student WHERE s.user_id=@stu AND m.state='Active'); DECLARE @adv int=(SELECT teacher FROM obs.Advisees WHERE member_id=@mid); DECLARE @b int=(SELECT id FROM obs.Basket WHERE member_id=@mid AND state='Pending'); DECLARE @j nvarchar(max)=CONCAT('{\"mid\":',@mid,',\"id\":',@b,',\"reason\":\"concurrent $op\"}'); EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@adv; WAITFOR DELAY '00:00:00.300'; BEGIN TRY EXEC obs.ApplyChange @adv,'$op',@j; PRINT '$op succeeded'; END TRY BEGIN CATCH PRINT CONCAT('$op refused ',ERROR_NUMBER()); END CATCH" > $T/dec-$op.txt 2>&1 ) &
done; wait; cat $T/dec-*.txt | grep -E "succeeded|refused"
q $D "DECLARE @mid int=(SELECT m.id FROM obs.Membership m JOIN dbo.Students s ON s.student_id=m.student JOIN dbo.Users u ON u.user_id=s.user_id WHERE u.username='nova.11' AND m.state='Active');
SELECT CASE WHEN (SELECT COUNT(*) FROM obs.BasketDecision d JOIN obs.Basket b ON b.id=d.basket WHERE b.member_id=@mid)=1 AND (SELECT COUNT(*) FROM obs.Basket WHERE member_id=@mid AND state IN('Approved','Rejected','Returned'))=1
 AND (SELECT COUNT(*) FROM dbo.Enrollments e JOIN obs.Membership m ON m.student=e.student_id WHERE m.id=@mid AND e.offering_id=(SELECT id FROM obs.Sections WHERE code='N1103' AND section='A'))=(SELECT COUNT(*) FROM obs.Basket WHERE member_id=@mid AND state='Approved')
 THEN 'PASS simultaneous approve/reject/return: exactly one decision recorded, enrollment matches it' ELSE 'FAIL simultaneous decisions' END"
restore; REC=$RESTORED; hashes $REC | diff -q $T/before.txt - >/dev/null && echo "PASS recovery: separate restore of the backup, all 13 historical hashes agree"
hashes $SRC | diff -q $T/before.txt - >/dev/null && echo "PASS source-after: untouched source unchanged"
E=$(new); OWN+=($E); $S -C -b -Q "CREATE DATABASE [$E]" >/dev/null
for f in $(echo $DEMO | sed 's/12_v2_demo_data.sql//'); do run $E $f; done; for f in $MIG; do run $E $f; done
echo "PASS empty (no demo) install with all migrations: users=$(q $E "SELECT COUNT(*) FROM dbo.Users"), migrations=$(q $E "SELECT COUNT(*) FROM dbo.Schema_Migrations")"
docker exec sql rm -f $BAK 2>/dev/null || true
echo "== Rehearsal finished $(date -Iseconds)"
