#!/bin/bash
# Last-seat race only (same steps as the rehearsal race), on a fresh university fixture.
set -e
P=/tmp/ss/work; S=/home/claude/tools/dsqlcmd
UNI=TranscriptDB_Test_$(od -An -N16 -tx1 /dev/urandom | tr -d '[:space:]')
echo "== Last-seat race on $UNI $(date -Iseconds)"
bash /tmp/ss/mkuni.sh $P $UNI
q(){ $S -C -I -h-1 -W -Q "SET NOCOUNT ON; USE [$1]; $2" | grep -v "Changed database" || true; }
# Last seat: two sessions submit a two-course request for one remaining seat at the same time.
q $UNI "DECLARE @sid int=(SELECT id FROM obs.Sections WHERE code='N1101' AND section='A');
UPDATE dbo.Course_Offerings SET capacity=1+(SELECT COUNT(*) FROM obs.Seats WHERE section_id=@sid) WHERE offering_id=@sid;
INSERT obs.Basket(member_id,term,state) SELECT m.id,v.term,'Draft' FROM obs.Membership m JOIN dbo.Students s ON s.student_id=m.student CROSS JOIN obs.Sections v WHERE s.student_number IN('NV100016','NV100017') AND v.id=@sid;
INSERT obs.BasketItem(basket,section_id) SELECT b.id,v.id FROM obs.Basket b JOIN obs.Membership m ON b.member_id=m.id JOIN dbo.Students s ON s.student_id=m.student CROSS JOIN obs.Sections v WHERE s.student_number IN('NV100016','NV100017') AND v.code IN('N1101','N1102') AND v.section='A';" >/dev/null
for st in 16 17; do
 ( $S -C -I -h-1 -Q "SET NOCOUNT ON; USE [$UNI]; DECLARE @a int,@p nvarchar(max); SELECT @a=s.user_id,@p=CONCAT('{\"mid\":',b.member_id,',\"id\":',b.id,'}') FROM dbo.Students s JOIN obs.Membership m ON m.student=s.student_id JOIN obs.Basket b ON b.member_id=m.id WHERE s.student_number='NV1000$st'; EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@a; WAITFOR DELAY '00:00:00.250'; BEGIN TRY EXEC obs.ApplyChange @a,'submit',@p; PRINT 'NV1000$st submitted'; END TRY BEGIN CATCH PRINT CONCAT('NV1000$st refused ',ERROR_NUMBER()); END CATCH" > /tmp/ss/harness/race$st.txt 2>&1 ) &
done; wait; cat /tmp/ss/harness/race16.txt /tmp/ss/harness/race17.txt | grep NV
q $UNI "SELECT CASE WHEN (SELECT COUNT(*) FROM obs.Basket b JOIN obs.Membership m ON m.id=b.member_id JOIN dbo.Students s ON s.student_id=m.student WHERE s.student_number IN('NV100016','NV100017') AND b.state='Pending')=1 AND (SELECT COUNT(*) FROM obs.Seats WHERE section_id=(SELECT id FROM obs.Sections WHERE code='N1101' AND section='A'))<=(SELECT capacity FROM dbo.Course_Offerings WHERE offering_id=(SELECT id FROM obs.Sections WHERE code='N1101' AND section='A')) AND (SELECT COUNT(*) FROM obs.Seats t JOIN dbo.Students s ON s.student_id=t.student WHERE s.student_number IN('NV100016','NV100017') AND t.reserved=1)=2 THEN 'PASS last seat: exactly one of two simultaneous requests holds it, no partial hold' ELSE 'FAIL last seat' END" 2>/dev/null || q $UNI "SELECT b.state,COUNT(*) FROM obs.Basket b JOIN obs.Membership m ON m.id=b.member_id JOIN dbo.Students s ON s.student_id=m.student WHERE s.student_number IN('NV100016','NV100017') GROUP BY b.state"
q $UNI "SELECT s.student_number,b.state,(SELECT COUNT(*) FROM obs.BasketItem i WHERE i.basket=b.id) items FROM obs.Basket b JOIN obs.Membership m ON m.id=b.member_id JOIN dbo.Students s ON s.student_id=m.student WHERE s.student_number IN('NV100016','NV100017')"
$S -C -b -Q "ALTER DATABASE [$UNI] SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE [$UNI];" >/dev/null && echo "fixture $UNI dropped"
