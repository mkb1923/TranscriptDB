-- Quota demo for the university fixture: three existing Fall 2026 sections get different seat situations.
--   N1103 / B  capacity 40, 32 taken  -> 8 seats left   (available)
--   N1104 / B  capacity 30, 30 taken  -> 0 seats left   (full)
--   N1105 / B  capacity 40, 39 taken  -> 1 seat left    (last seat)
-- Seats are real: registered enrollments of existing fictional students (never the scripted nova.1 to nova.17 accounts). Nothing is deleted or changed
-- in any other section. Safe to run again: it tops each section up to its target and never removes enrollments.
USE TranscriptDB;
GO
SET XACT_ABORT ON;
IF NOT EXISTS(SELECT 1 FROM dbo.Programs WHERE program_code='NOVA1') RETURN;
BEGIN TRAN;
DECLARE @lock int;
EXEC @lock=sys.sp_getapplock @Resource='obs.write',@LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=15000;
IF @lock<0 THROW 51219,'Demo installation busy.',1;
DECLARE @now datetime2=SYSUTCDATETIME();
DECLARE @t TABLE(code varchar(20),section varchar(5),cap int,taken int,skip int);
INSERT @t VALUES('N1103','B',40,32,0),('N1104','B',30,30,40),('N1105','B',40,39,80);
DECLARE @code varchar(20),@sec varchar(5),@cap int,@taken int,@skip int,@sid int,@have int,@need int;
DECLARE c CURSOR LOCAL FAST_FORWARD FOR SELECT code,section,cap,taken,skip FROM @t;
OPEN c; FETCH NEXT FROM c INTO @code,@sec,@cap,@taken,@skip;
WHILE @@FETCH_STATUS=0
BEGIN
 SELECT @sid=id FROM obs.Sections WHERE code=@code AND section=@sec AND state='Open' AND term=(SELECT term FROM obs.Sections WHERE code='N1101' AND section='A');
 IF @sid IS NULL THROW 51410,'Quota demo section missing.',1;
 SELECT @have=COUNT(*) FROM obs.Seats WHERE section_id=@sid;
 IF @have>@taken THROW 51411,'Section already holds more seats than the demo target.',1;
 SET @need=@taken-@have;
 IF @need>0
 BEGIN
  INSERT dbo.Enrollments(student_id,offering_id,enrolled_at,enrollment_status)
  SELECT TOP(@need) s.student_id,@sid,@now,'Registered'
  FROM (SELECT m.student student_id,ROW_NUMBER() OVER(ORDER BY m.student) rn FROM obs.Membership m JOIN dbo.Students st ON st.student_id=m.student
        JOIN dbo.Users u ON u.user_id=st.user_id WHERE m.state='Active' AND u.username NOT IN('nova.1','nova.2','nova.3','nova.4','nova.5','nova.6','nova.7','nova.8','nova.9','nova.10','nova.11','nova.12','nova.13','nova.14','nova.15','nova.16','nova.17')) s
  WHERE s.rn>@skip AND NOT EXISTS(SELECT 1 FROM dbo.Enrollments e WHERE e.student_id=s.student_id AND e.offering_id=@sid)
  ORDER BY s.rn;
  INSERT obs.Attempt(enrollment,member_id,joined)
  SELECT e.enrollment_id,m.id,@now FROM dbo.Enrollments e JOIN obs.Membership m ON m.student=e.student_id AND m.state='Active'
  WHERE e.offering_id=@sid AND NOT EXISTS(SELECT 1 FROM obs.Attempt a WHERE a.enrollment=e.enrollment_id);
 END;
 UPDATE dbo.Course_Offerings SET capacity=@cap WHERE offering_id=@sid AND capacity<>@cap;
 IF (SELECT COUNT(*) FROM obs.Seats WHERE section_id=@sid)<>@taken THROW 51412,'Quota demo count mismatch.',1;
 FETCH NEXT FROM c INTO @code,@sec,@cap,@taken,@skip;
END;
CLOSE c; DEALLOCATE c;
COMMIT;
GO
