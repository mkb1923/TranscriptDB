USE TranscriptDB;
GO
-- 014: advisor decisions on registration requests (Approve / Return / Reject).
-- Backward compatible and safe to run again: adds a decision history table, refuses blank or
-- whitespace-only reasons inside the database and sends distinct Return / Reject notices.
-- obs.ChangeBasket is the 008 procedure with only those three changes.
-- Predecessor is 012 (the procedures this replaces); 013 only adds indexes and may run before or after.
SET XACT_ABORT ON;
BEGIN TRAN;
DECLARE @lock int;
EXEC @lock=sys.sp_getapplock @Resource=N'TranscriptDB.migrate',@LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=15000;
IF @lock<0 THROW 51000,'Migration lock unavailable.',1;
IF NOT EXISTS(SELECT 1 FROM dbo.Schema_Migrations WHERE migration_id=12) THROW 51001,'Missing predecessor.',1;
GO
CREATE OR ALTER FUNCTION obs.HasText(@s nvarchar(max)) RETURNS bit WITH SCHEMABINDING AS
BEGIN
 RETURN CASE WHEN @s IS NULL OR TRIM(NCHAR(32)+NCHAR(9)+NCHAR(10)+NCHAR(13)+NCHAR(160)+NCHAR(11)+NCHAR(12) FROM @s)=N'' THEN 0 ELSE 1 END;
END;
GO
IF OBJECT_ID(N'obs.BasketDecision',N'U') IS NULL
CREATE TABLE obs.BasketDecision(
 id int IDENTITY PRIMARY KEY,
 basket int NOT NULL REFERENCES obs.Basket(id),
 decision varchar(10) NOT NULL CHECK(decision IN('Approved','Returned','Rejected')),
 reason nvarchar(300), decided_by int REFERENCES dbo.Users(user_id), decided datetime2 NOT NULL,
 CONSTRAINT CK_BasketDecision_Reason CHECK(decision='Approved' OR (reason IS NOT NULL AND
  TRIM(NCHAR(32)+NCHAR(9)+NCHAR(10)+NCHAR(13)+NCHAR(160)+NCHAR(11)+NCHAR(12) FROM reason)<>N'')));
GO
IF NOT EXISTS(SELECT 1 FROM sys.indexes WHERE name=N'IX_BasketDecision_Basket' AND object_id=OBJECT_ID(N'obs.BasketDecision'))
 CREATE INDEX IX_BasketDecision_Basket ON obs.BasketDecision(basket,decided);
GO
CREATE OR ALTER TRIGGER obs.TR_BasketDecision_Immutable ON obs.BasketDecision INSTEAD OF UPDATE,DELETE AS
BEGIN
 SET NOCOUNT ON;
 IF EXISTS(SELECT 1 FROM deleted) THROW 51230,'Decision history is read-only.',1;
END;
GO
-- Keep the latest decision of requests decided before this migration (only reasons with text count as Return/Reject history).
INSERT obs.BasketDecision(basket,decision,reason,decided_by,decided)
SELECT b.id,b.state,b.reason,b.decided_by,b.decided FROM obs.Basket b
WHERE b.decided IS NOT NULL AND b.state IN('Approved','Returned','Rejected')
 AND (b.state='Approved' OR obs.HasText(b.reason)=1)
 AND NOT EXISTS(SELECT 1 FROM obs.BasketDecision d WHERE d.basket=b.id AND d.decision=b.state AND d.decided=b.decided);
GO
CREATE OR ALTER PROCEDURE obs.ChangeBasket @actor int,@op varchar(30),@j nvarchar(max),@mid int,@section int,@term int,@id int,@reason nvarchar(300) AS
BEGIN
 SET NOCOUNT ON;
 DECLARE @now datetime2=SYSUTCDATETIME(),@student int,@owner int,@state varchar(12),@teacher int,@assignment int,@advisor int,
 @replaces int=TRY_CAST(JSON_VALUE(@j,'$.replaces') AS int),@waive varchar(12),@expires datetime2,@current int;
 SELECT @student=m.student,@owner=s.user_id,@state=m.state FROM obs.Membership m JOIN dbo.Students s ON s.student_id=m.student WHERE m.id=@mid;
 IF @student IS NULL THROW 51200,'Not authorized.',1;
 IF @op IN('add','remove','submit','retract','drop','withdraw') AND (@actor<>@owner OR dbo.fn_HasRole(@actor,'Student')=0)
 THROW 51200,'Not authorized.',1;
 SELECT @teacher=teacher,@assignment=assignment FROM obs.Advisees WHERE member_id=@mid;
 IF @op IN('drop','withdraw')
 BEGIN
  IF NOT EXISTS(SELECT 1 FROM obs.Attempt a JOIN dbo.Enrollments e ON e.enrollment_id=a.enrollment JOIN obs.Sections s ON s.id=e.offering_id
    WHERE a.member_id=@mid AND e.enrollment_id=@id AND e.enrollment_status='Registered' AND @state='Active'
    AND ((@op='drop' AND @now>=s.change_start AND @now<s.change_end) OR (@op='withdraw' AND @now>=s.withdraw_start AND @now<s.withdraw_end)))
   THROW 51208,'Outside change window.',1;
  UPDATE dbo.Enrollments SET enrollment_status=CASE WHEN @op='drop' THEN 'Dropped' ELSE 'Withdrawn' END WHERE enrollment_id=@id;
  UPDATE obs.Attempt SET departed=@now WHERE enrollment=@id;
  RETURN;
 END;
 IF @op='add'
 BEGIN
  SELECT @term=term FROM obs.Sections WHERE id=@section;
  IF NOT EXISTS(SELECT 1 FROM obs.BasketOptions WHERE member_id=@mid AND section_id=@section AND eligibility<>'Inactive'
    AND ((opens<=@now AND @now<closes) OR (change_start<=@now AND @now<change_end))) THROW 51208,'Closed.',1;
  SET @id=NULL;
  SELECT @id=id FROM obs.Basket WHERE member_id=@mid AND term=@term AND live=1;
  IF @id IS NULL
  BEGIN
   INSERT obs.Basket(member_id,term,state) VALUES(@mid,@term,'Draft'); SET @id=SCOPE_IDENTITY();
  END;
  IF EXISTS(SELECT 1 FROM obs.Basket WHERE id=@id AND state='Pending') THROW 51209,'Already submitted.',1;
  IF EXISTS(SELECT 1 FROM obs.BasketItem WHERE basket=@id AND section_id=@section) RETURN;
  INSERT obs.BasketItem(basket,section_id,replaces) VALUES(@id,@section,@replaces);
  RETURN;
 END;
 IF NOT EXISTS(SELECT 1 FROM obs.Basket WHERE id=@id AND member_id=@mid AND live=1) THROW 51209,'Closed basket.',1;
 SELECT @term=term,@advisor=advisor,@waive=waive,@expires=expires FROM obs.Basket WHERE id=@id;
 IF @op IN('approve','reject','return','retract')
 BEGIN
  IF NOT EXISTS(SELECT 1 FROM obs.Basket WHERE id=@id AND state='Pending' AND expires>@now)
   THROW 51209,'Not pending.',1;
  IF @op<>'retract' AND (ISNULL(@assignment,-1)<>ISNULL(@advisor,0) OR @actor<>@teacher OR dbo.fn_HasRole(@actor,'Instructor')=0)
   THROW 51200,'Not assigned.',1;
  IF @op<>'approve'
  BEGIN
   IF @op<>'retract' AND obs.HasText(@reason)=0 THROW 51210,'Reason required.',1;
   UPDATE obs.Basket SET state=CASE @op WHEN 'reject' THEN 'Rejected' WHEN 'return' THEN 'Returned' ELSE 'Retracted' END,
     live=CASE WHEN @op='return' THEN 1 ELSE 0 END,decided=@now,decided_by=@actor,reason=@reason WHERE id=@id;
   IF @op<>'retract'
   BEGIN
    INSERT obs.BasketDecision(basket,decision,reason,decided_by,decided) VALUES(@id,CASE @op WHEN 'reject' THEN 'Rejected' ELSE 'Returned' END,@reason,@actor,@now);
    INSERT dbo.Notifications(user_id,category,message_key,arg1,arg2) VALUES(@owner,'Registration',CASE @op WHEN 'reject' THEN 'N_PlanRejected' ELSE 'N_PlanReturned' END,CONVERT(nvarchar(15),@id),LEFT(@reason,150));
   END;
   RETURN;
  END;
 END
 ELSE
 BEGIN
  IF NOT EXISTS(SELECT 1 FROM obs.Basket WHERE id=@id AND state IN('Draft','Returned')) THROW 51209,'Basket is locked.',1;
  IF @op='remove'
  BEGIN
   DELETE obs.BasketItem WHERE basket=@id AND section_id=@section; RETURN;
  END;
  SET @waive=NULL;
  UPDATE obs.Basket SET waive=NULL,authorized_by=NULL,justification=NULL WHERE id=@id;
  IF @op='exception'
  BEGIN
   SET @waive=JSON_VALUE(@j,'$.waive');
   IF dbo.fn_HasRole(@actor,'Registrar')=0 OR @reason IS NULL OR @waive IS NULL OR @waive NOT IN('Date','Load','Advisor')
     THROW 51210,'Justified scope required.',1;
   IF @waive='Advisor' AND @assignment IS NOT NULL THROW 51200,'Advisor available.',1;
  END;
  IF @assignment IS NULL AND ISNULL(@waive,'')<>'Advisor' THROW 51211,'Advisor needed.',1;
 END;
 IF @state<>'Active' OR dbo.fn_HasRole(@owner,'Student')=0 OR (ISNULL(@waive,'')<>'Advisor' AND dbo.fn_HasRole(@teacher,'Instructor')=0) THROW 51201,'Student inactive.',1;
 SELECT i.section_id,i.replaces,s.term,s.course,s.ects,s.opens,s.closes,s.change_start,s.change_end,s.seats,s.eligibility
 INTO #desired FROM obs.BasketItem i JOIN obs.BasketOptions s ON s.member_id=@mid AND s.section_id=i.section_id WHERE i.basket=@id;
 IF NOT EXISTS(SELECT 1 FROM #desired) OR (SELECT COUNT(*) FROM #desired)<>(SELECT COUNT(*) FROM obs.BasketItem WHERE basket=@id)
 OR EXISTS(SELECT 1 FROM #desired WHERE eligibility<>'OK' OR term<>@term) THROW 51212,'Check prerequisites and level.',1;
 IF EXISTS(SELECT course FROM #desired GROUP BY course HAVING COUNT(*)>1)
 OR EXISTS(SELECT 1 FROM #desired d JOIN dbo.Course_Offerings o ON o.course_id=d.course JOIN dbo.Enrollments e ON e.offering_id=o.offering_id
 WHERE e.student_id=@student AND e.enrollment_id<>ISNULL(d.replaces,-1) AND (e.enrollment_status='Registered' OR (o.semester_id=@term AND e.enrollment_status<>'Dropped')))
 OR EXISTS(SELECT 1 FROM #desired d WHERE d.replaces IS NOT NULL AND NOT EXISTS(SELECT 1 FROM obs.Attempt a JOIN dbo.Enrollments e ON e.enrollment_id=a.enrollment
 JOIN obs.Sections s ON s.id=e.offering_id WHERE a.enrollment=d.replaces AND a.member_id=@mid AND e.enrollment_status='Registered'
 AND s.course=d.course AND s.term=@term AND s.id<>d.section_id AND @now>=s.change_start AND @now<s.change_end))
 THROW 51213,'Invalid repeat or swap.',1;
 IF EXISTS(SELECT 1 FROM #desired d WHERE ISNULL(d.seats,0)+CASE WHEN @op='approve' THEN 1 ELSE 0 END<1
 OR NOT EXISTS(SELECT 1 FROM dbo.Offering_Instructors t WHERE t.offering_id=d.section_id))
 THROW 51203,'Section full or unstaffed.',1;
 IF ISNULL(@waive,'')<>'Date' AND EXISTS(SELECT 1 FROM #desired WHERE
   (replaces IS NOT NULL OR NOT (@now>=opens AND @now<closes)) AND
   (change_start IS NULL OR @now<change_start OR @now>=change_end))
 THROW 51208,'Outside window.',1;
 IF EXISTS(SELECT 1 FROM obs.Overlaps x JOIN #desired d ON d.section_id=x.section_id WHERE x.exam=1 AND
 (EXISTS(SELECT 1 FROM #desired d2 WHERE d2.section_id=x.other_section) OR EXISTS(
 SELECT 1 FROM obs.Seats t WHERE t.student=@student AND t.section_id=x.other_section AND ISNULL(t.basket,-1)<>@id
 AND NOT EXISTS(SELECT 1 FROM #desired w JOIN dbo.Enrollments e ON e.enrollment_id=w.replaces WHERE e.offering_id=t.section_id))))
 THROW 51204,'Exam conflict.',1;
 DECLARE @total decimal(8,1)=(SELECT SUM(ects) FROM #desired);
 SELECT @total=@total+ISNULL(SUM(o.credits_at_offering),0) FROM dbo.Enrollments e JOIN dbo.Course_Offerings o ON o.offering_id=e.offering_id
 WHERE e.student_id=@student AND o.semester_id=@term AND e.enrollment_status IN('Registered','Completed')
 AND NOT EXISTS(SELECT 1 FROM #desired d WHERE d.replaces=e.enrollment_id);
 IF ISNULL(@waive,'')<>'Load' AND @total>(SELECT ceiling_ects FROM obs.LoadLimits WHERE member_id=@mid) THROW 51214,'Over credit limit.',1;
 IF @op='exception' UPDATE obs.Basket SET waive=@waive,authorized_by=@actor,justification=@reason WHERE id=@id;
 IF @op='submit' OR (@op='exception' AND @waive<>'Advisor')
 BEGIN
  SET @expires=DATEADD(hour,(SELECT hours_held FROM obs.Policy),@now);
  IF ISNULL(@waive,'')<>'Date'
   SELECT @expires=MIN(deadline) FROM (SELECT @expires deadline UNION ALL SELECT CASE WHEN replaces IS NULL AND @now>=opens AND @now<closes THEN closes ELSE change_end END FROM #desired) x;
  UPDATE obs.Basket SET state='Pending',submitted=@now,advisor=@assignment,expires=@expires,decided=NULL,decided_by=NULL,reason=NULL,
   waive=@waive WHERE id=@id;
  INSERT dbo.Notifications(user_id,category,message_key,arg1) VALUES(@teacher,'Registration','N_PlanWait',CONVERT(nvarchar(15),@id));
  RETURN;
 END;
 UPDATE e SET enrollment_status='Dropped' FROM dbo.Enrollments e JOIN #desired d ON d.replaces=e.enrollment_id;
 UPDATE a SET departed=@now FROM obs.Attempt a JOIN #desired d ON d.replaces=a.enrollment;
 UPDATE e SET enrollment_status='Registered',enrolled_at=@now FROM dbo.Enrollments e JOIN #desired d ON d.section_id=e.offering_id
 WHERE e.student_id=@student AND e.enrollment_status='Dropped' AND NOT EXISTS(SELECT 1 FROM obs.Mark k WHERE k.enrollment=e.enrollment_id)
 AND NOT EXISTS(SELECT 1 FROM obs.Attempt a WHERE a.enrollment=e.enrollment_id AND a.member_id<>@mid);
 INSERT dbo.Enrollments(student_id,offering_id,enrolled_at,enrollment_status)
 SELECT @student,d.section_id,@now,'Registered' FROM #desired d WHERE NOT EXISTS(
 SELECT 1 FROM dbo.Enrollments e WHERE e.student_id=@student AND e.offering_id=d.section_id);
 UPDATE i SET enrollment=e.enrollment_id FROM obs.BasketItem i JOIN dbo.Enrollments e ON e.offering_id=i.section_id AND e.student_id=@student
 WHERE i.basket=@id AND e.enrollment_status='Registered';
 IF EXISTS(SELECT 1 FROM obs.BasketItem WHERE basket=@id AND enrollment IS NULL) THROW 51213,'Cannot restore graded enrollment.',1;
 UPDATE a SET joined=@now,departed=NULL FROM obs.Attempt a JOIN obs.BasketItem i ON i.enrollment=a.enrollment WHERE i.basket=@id AND a.member_id=@mid;
 INSERT obs.Attempt(enrollment,member_id,joined) SELECT enrollment,@mid,@now FROM obs.BasketItem i WHERE basket=@id
 AND NOT EXISTS(SELECT 1 FROM obs.Attempt a WHERE a.enrollment=i.enrollment);
 UPDATE obs.Basket SET state='Approved',live=0,decided=@now,decided_by=@actor WHERE id=@id;
 INSERT obs.BasketDecision(basket,decision,reason,decided_by,decided) VALUES(@id,'Approved',@reason,@actor,@now);
 INSERT dbo.Notifications(user_id,category,message_key,arg1) VALUES(@owner,'Registration','N_PlanOK',CONVERT(nvarchar(15),@id));
END;
GO
IF NOT EXISTS(SELECT 1 FROM dbo.Schema_Migrations WHERE migration_id=14) INSERT dbo.Schema_Migrations(migration_id,migration_name) VALUES(14,'registration decisions');
COMMIT;
GO
