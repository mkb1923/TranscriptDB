#!/bin/bash
# 1) other sections unchanged by demo/University_Quota.sql  2) concurrent race for the last seat of N1105/B
S=/home/claude/tools/dsqlcmd; P=/tmp/ss/work
DB=TranscriptDB_Test_$(od -An -N16 -tx1 /dev/urandom | tr -d '[:space:]')
echo "== quota checks $(date -Iseconds) on $DB"
bash /tmp/ss/mkuni.sh $P $DB >/dev/null
q(){ $S -C -I -h-1 -W -Q "SET NOCOUNT ON; USE [$DB]; $1" | grep -v "Changed database" || true; }
SNAP="SELECT o.offering_id,o.capacity,o.credits_at_offering,o.offering_status,o.section_code,o.course_id,o.semester_id,
 (SELECT COUNT(*) FROM dbo.Enrollments e WHERE e.offering_id=o.offering_id) enr,
 (SELECT COUNT(*) FROM obs.Attempt a JOIN dbo.Enrollments e ON e.enrollment_id=a.enrollment WHERE e.offering_id=o.offering_id) att,
 (SELECT COUNT(*) FROM dbo.Assessment_Results r JOIN dbo.Enrollments e ON e.enrollment_id=r.enrollment_id WHERE e.offering_id=o.offering_id) res,
 (SELECT COUNT(*) FROM dbo.Final_Grades g JOIN dbo.Enrollments e ON e.enrollment_id=g.enrollment_id WHERE e.offering_id=o.offering_id) fin,
 (SELECT COUNT(*) FROM dbo.Offering_Instructors i WHERE i.offering_id=o.offering_id) ins,
 (SELECT COUNT(*) FROM obs.Booking b WHERE b.section_id=o.offering_id) mtg
 FROM dbo.Course_Offerings o WHERE NOT EXISTS(SELECT 1 FROM obs.Sections s WHERE s.id=o.offering_id AND s.code IN('N1103','N1104','N1105') AND s.section='B' AND s.term=(SELECT term FROM obs.Sections WHERE code='N1101' AND section='A'))"
HASH="SELECT CONVERT(varchar(64),HASHBYTES('SHA2_256',(SELECT * FROM ($SNAP) x ORDER BY offering_id FOR JSON PATH)),2),(SELECT COUNT(*) FROM ($SNAP) y)"
TOT="SELECT (SELECT COUNT(*) FROM dbo.Courses),(SELECT COUNT(*) FROM dbo.Students),(SELECT COUNT(*) FROM dbo.Course_Offerings),(SELECT COUNT(*) FROM dbo.Final_Grades),(SELECT COUNT(*) FROM dbo.Assessment_Results)"
B1=$(q "$HASH"); T1=$(q "$TOT"); echo "before (hash, other offerings): $B1"; echo "before totals courses/students/offerings/grades/results: $T1"
sed -E "s/\bTranscriptDB\b/$DB/g" $P/demo/University_Quota.sql > /tmp/ss/qq.sql; $S -C -I -b -f 65001 -i /tmp/ss/qq.sql >/dev/null && echo "quota script applied"
B2=$(q "$HASH"); T2=$(q "$TOT"); echo "after  (hash, other offerings): $B2"; echo "after  totals: $T2"
[ "$B1" = "$B2" ] && echo "PASS all other offerings unchanged (capacity, credits, status, instructors, meetings, enrollments, attempts, results, final grades)" || echo "FAIL other offerings changed"
echo "expected deltas: enrollments +101 only in the 3 demo sections: $(q "SELECT SUM(x) FROM (SELECT COUNT(*) x FROM dbo.Enrollments e JOIN obs.Sections s ON s.id=e.offering_id WHERE s.code IN('N1103','N1104','N1105') AND s.section='B') z")"
# 2) concurrent last-seat race on N1105/B
q "DECLARE @sid int=(SELECT id FROM obs.Sections WHERE code='N1105' AND section='B'),@j nvarchar(max);
DECLARE @u TABLE(n varchar(10));INSERT @u VALUES('nova.14'),('nova.15');
DECLARE @n varchar(10),@a int,@m int; DECLARE c CURSOR FOR SELECT n FROM @u; OPEN c; FETCH NEXT FROM c INTO @n;
WHILE @@FETCH_STATUS=0 BEGIN SELECT @a=user_id FROM dbo.Users WHERE username=@n; SELECT @m=m.id FROM obs.Membership m JOIN dbo.Students s ON s.student_id=m.student WHERE s.user_id=@a AND m.state='Active';
EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@a; SET @j=CONCAT('{\"mid\":',@m,',\"section\":',@sid,'}'); EXEC obs.ApplyChange @a,'add',@j; FETCH NEXT FROM c INTO @n; END; CLOSE c; DEALLOCATE c;" >/dev/null
for n in nova.14 nova.15; do
 ( $S -C -I -h-1 -Q "SET NOCOUNT ON; USE [$DB]; DECLARE @a int=(SELECT user_id FROM dbo.Users WHERE username='$n'),@p nvarchar(max); SELECT @p=CONCAT('{\"mid\":',b.member_id,',\"id\":',b.id,'}') FROM obs.Basket b JOIN obs.Membership m ON m.id=b.member_id JOIN dbo.Students s ON s.student_id=m.student WHERE s.user_id=@a AND b.live=1; EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@a; WAITFOR DELAY '00:00:00.300'; BEGIN TRY EXEC obs.ApplyChange @a,'submit',@p; PRINT '$n submitted'; END TRY BEGIN CATCH PRINT CONCAT('$n refused ',ERROR_NUMBER()); END CATCH" > /tmp/ss/harness/qrace-$n.txt 2>&1 ) &
done; wait; cat /tmp/ss/harness/qrace-nova.1[45].txt | grep nova
q "SELECT CASE WHEN (SELECT COUNT(*) FROM obs.Seats WHERE section_id=(SELECT id FROM obs.Sections WHERE code='N1105' AND section='B'))=40 AND (SELECT COUNT(*) FROM obs.Basket b JOIN obs.Membership m ON m.id=b.member_id JOIN dbo.Students s ON s.student_id=m.student JOIN dbo.Users u ON u.user_id=s.user_id WHERE u.username IN('nova.14','nova.15') AND b.state='Pending')=1 AND (SELECT COUNT(*) FROM obs.Basket b JOIN obs.Membership m ON m.id=b.member_id JOIN dbo.Students s ON s.student_id=m.student JOIN dbo.Users u ON u.user_id=s.user_id WHERE u.username IN('nova.14','nova.15') AND b.state='Draft')=1 THEN 'PASS concurrent last seat N1105/B: exactly one of two requests holds it (40/40), the other stays Draft with no reservation' ELSE 'FAIL concurrent last seat' END"
$S -C -b -Q "ALTER DATABASE [$DB] SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE [$DB];" >/dev/null && echo "fixture dropped"
