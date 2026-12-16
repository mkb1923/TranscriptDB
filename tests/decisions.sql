USE TranscriptDB;
GO
-- OBS v3 regression: advisor decisions on registration requests (Approve / Return / Reject).
-- Runs on a disposable demo university (demo/University.sql applied after all migrations).
-- Every case goes through obs.ApplyChange, the same entry point the web portal uses.
SET NOCOUNT ON;
IF OBJECT_ID('tempdb..#r') IS NOT NULL DROP TABLE #r;
CREATE TABLE #r(id varchar(4) PRIMARY KEY, ok bit NOT NULL, descr nvarchar(200) NOT NULL, detail nvarchar(400) NULL);
GO
CREATE OR ALTER PROCEDURE #act @actor int,@op varchar(30),@j nvarchar(max),@err int OUTPUT AS
BEGIN
 SET @err=0;
 EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@actor;
 BEGIN TRY EXEC obs.ApplyChange @actor,@op,@j; END TRY
 BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK; SET @err=ERROR_NUMBER(); END CATCH;
END;
GO
DECLARE @stu int=(SELECT user_id FROM dbo.Users WHERE username='nova.13');
DECLARE @mid int=(SELECT m.id FROM obs.Membership m JOIN dbo.Students s ON s.student_id=m.student WHERE s.user_id=@stu AND m.state='Active');
DECLARE @student int=(SELECT student FROM obs.Membership WHERE id=@mid);
DECLARE @adv int=(SELECT teacher FROM obs.Advisees WHERE member_id=@mid);
DECLARE @other int=(SELECT TOP 1 a.teacher FROM obs.Advisees a WHERE a.teacher<>@adv AND dbo.fn_HasRole(a.teacher,'Instructor')=1 ORDER BY a.teacher);
DECLARE @s1 int=(SELECT id FROM obs.Sections WHERE code='N1101' AND section='A'),@s2 int=(SELECT id FROM obs.Sections WHERE code='N1102' AND section='A');
IF @mid IS NULL OR @adv IS NULL OR @other IS NULL OR @s1 IS NULL OR @s2 IS NULL THROW 51600,'Decision fixture missing.',1;
DECLARE @e int,@j nvarchar(max),@b int,@b2 int,@b3 int,@seat0 int,@seat1 int,@enr0 int,@n int;
SET @enr0=(SELECT COUNT(*) FROM dbo.Enrollments WHERE student_id=@student);
SET @seat0=(SELECT seats FROM obs.BasketOptions WHERE member_id=@mid AND section_id=@s1);

-- Build and submit a request with two courses.
SET @j=CONCAT('{"mid":',@mid,',"section":',@s1,'}'); EXEC #act @stu,'add',@j,@e OUTPUT;
SET @j=CONCAT('{"mid":',@mid,',"section":',@s2,'}'); EXEC #act @stu,'add',@j,@e OUTPUT;
SET @b=(SELECT id FROM obs.Basket WHERE member_id=@mid AND live=1);
SET @j=CONCAT('{"mid":',@mid,',"id":',@b,'}'); EXEC #act @stu,'submit',@j,@e OUTPUT;
SET @seat1=(SELECT seats FROM obs.BasketOptions WHERE member_id=@mid AND section_id=@s1);
INSERT #r VALUES('D01',IIF(@e=0 AND (SELECT state FROM obs.Basket WHERE id=@b)='Pending' AND @seat1=@seat0-1,1,0),
 N'Submitted request is Pending and reserves one seat',CONCAT('err=',@e,' seats ',@seat0,'->',@seat1));

-- Reasons: missing, empty, whitespace-only (space/tab/newline/NBSP) are refused for Return and Reject.
SET @j=CONCAT('{"mid":',@mid,',"id":',@b,'}'); EXEC #act @adv,'return',@j,@e OUTPUT;
INSERT #r VALUES('D02',IIF(@e=51210,1,0),N'Return without a reason is refused (51210)',CONCAT('err=',@e));
SET @j=CONCAT('{"mid":',@mid,',"id":',@b,',"reason":""}'); EXEC #act @adv,'reject',@j,@e OUTPUT;
INSERT #r VALUES('D03',IIF(@e=51210,1,0),N'Reject with an empty reason is refused (51210)',CONCAT('err=',@e));
SET @j=CONCAT('{"mid":',@mid,',"id":',@b,',"reason":"  \t\r\n  "}'); EXEC #act @adv,'return',@j,@e OUTPUT;
INSERT #r VALUES('D04',IIF(@e=51210,1,0),N'Return with a whitespace-only reason (space, tab, CR, LF) is refused',CONCAT('err=',@e));
SET @j=CONCAT('{"mid":',@mid,',"id":',@b,',"reason":"',NCHAR(160),NCHAR(160),'"}'); EXEC #act @adv,'reject',@j,@e OUTPUT;
INSERT #r VALUES('D05',IIF(@e=51210,1,0),N'Reject with a non-breaking-space reason is refused',CONCAT('err=',@e));
INSERT #r VALUES('D06',IIF((SELECT state FROM obs.Basket WHERE id=@b)='Pending' AND NOT EXISTS(SELECT 1 FROM obs.BasketDecision WHERE basket=@b),1,0),
 N'Refused decisions leave the request Pending with no history row',NULL);

-- Authorization: another instructor and the student themself cannot decide.
SET @j=CONCAT('{"mid":',@mid,',"id":',@b,'}'); EXEC #act @other,'approve',@j,@e OUTPUT;
INSERT #r VALUES('D07',IIF(@e=51200,1,0),N'An advisor who is not assigned cannot approve (51200)',CONCAT('err=',@e));
SET @j=CONCAT('{"mid":',@mid,',"id":',@b,',"reason":"not mine"}'); EXEC #act @other,'reject',@j,@e OUTPUT;
INSERT #r VALUES('D08',IIF(@e=51200,1,0),N'An advisor who is not assigned cannot reject (51200)',CONCAT('err=',@e));
SET @j=CONCAT('{"mid":',@mid,',"id":',@b,'}'); EXEC #act @stu,'approve',@j,@e OUTPUT;
INSERT #r VALUES('D09',IIF(@e=51200,1,0),N'A student cannot approve their own request (51200)',CONCAT('err=',@e));
EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@stu;
BEGIN TRY EXEC obs.ApplyChange @adv,'approve',@j; SET @e=0; END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK; SET @e=ERROR_NUMBER(); END CATCH;
INSERT #r VALUES('D10',IIF(@e<>0 AND (SELECT state FROM obs.Basket WHERE id=@b)='Pending',1,0),N'A session cannot act under another user''s id',CONCAT('err=',@e));

-- Return with a reason.
SET @j=CONCAT('{"mid":',@mid,',"id":',@b,',"reason":"Please replace N1102 with a departmental elective"}'); EXEC #act @adv,'return',@j,@e OUTPUT;
INSERT #r VALUES('D11',IIF(@e=0 AND EXISTS(SELECT 1 FROM obs.Basket WHERE id=@b AND state='Returned' AND live=1 AND reason LIKE N'Please replace%'),1,0),
 N'Return with a reason: request goes back to the student (Returned, editable)',CONCAT('err=',@e));
INSERT #r VALUES('D12',IIF((SELECT COUNT(*) FROM dbo.Enrollments WHERE student_id=@student)=@enr0
 AND (SELECT seats FROM obs.BasketOptions WHERE member_id=@mid AND section_id=@s1)=@seat0,1,0),N'Return creates no enrollment and releases the reserved seat',NULL);
INSERT #r VALUES('D13',IIF(EXISTS(SELECT 1 FROM dbo.Notifications WHERE user_id=@stu AND message_key='N_PlanReturned' AND arg1=CONVERT(nvarchar(15),@b) AND arg2 LIKE N'Please replace%'),1,0),
 N'Student is notified of the return with the reason',NULL);
SET @j=CONCAT('{"mid":',@mid,',"id":',@b,',"reason":"again"}'); EXEC #act @adv,'return',@j,@e OUTPUT;
INSERT #r VALUES('D14',IIF(@e=51209,1,0),N'A second decision on a returned request is refused (51209)',CONCAT('err=',@e));

-- Student edits and resubmits; the rules are checked again.
SET @j=CONCAT('{"mid":',@mid,',"id":',@b,',"section":',@s2,'}'); EXEC #act @stu,'remove',@j,@e OUTPUT;
INSERT #r VALUES('D15',IIF(@e=0 AND NOT EXISTS(SELECT 1 FROM obs.BasketItem WHERE basket=@b AND section_id=@s2),1,0),N'Student can edit a returned request (remove a course)',CONCAT('err=',@e));
SET @j=CONCAT('{"mid":',@mid,',"id":',@b,',"section":',@s1,'}'); EXEC #act @stu,'remove',@j,@e OUTPUT;
SET @j=CONCAT('{"mid":',@mid,',"id":',@b,'}'); EXEC #act @stu,'submit',@j,@e OUTPUT;
INSERT #r VALUES('D16',IIF(@e=51212 AND (SELECT state FROM obs.Basket WHERE id=@b)='Returned',1,0),N'Resubmit re-checks the rules (an empty request is refused)',CONCAT('err=',@e));
SET @j=CONCAT('{"mid":',@mid,',"section":',@s1,'}'); EXEC #act @stu,'add',@j,@e OUTPUT;
INSERT #r VALUES('D17',IIF(@e=0 AND EXISTS(SELECT 1 FROM obs.BasketItem WHERE basket=@b AND section_id=@s1),1,0),N'Student can add a course to the returned request (same request reused)',CONCAT('err=',@e));
SET @j=CONCAT('{"mid":',@mid,',"id":',@b,'}'); EXEC #act @stu,'submit',@j,@e OUTPUT;
INSERT #r VALUES('D18',IIF(@e=0 AND (SELECT state FROM obs.Basket WHERE id=@b)='Pending',1,0),N'Resubmit after return succeeds once the rules pass',CONCAT('err=',@e));
INSERT #r VALUES('D19',IIF(EXISTS(SELECT 1 FROM obs.BasketDecision WHERE basket=@b AND decision='Returned' AND reason LIKE N'Please replace%'),1,0),
 N'Return history (reason, advisor, time) is kept after resubmit',NULL);

-- Reject with a reason.
SET @j=CONCAT('{"mid":',@mid,',"id":',@b,',"reason":"Course load not suitable for this term"}'); EXEC #act @adv,'reject',@j,@e OUTPUT;
INSERT #r VALUES('D20',IIF(@e=0 AND EXISTS(SELECT 1 FROM obs.Basket WHERE id=@b AND state='Rejected' AND live=0),1,0),N'Reject with a reason closes the request (Rejected, not live)',CONCAT('err=',@e));
INSERT #r VALUES('D21',IIF((SELECT COUNT(*) FROM dbo.Enrollments WHERE student_id=@student)=@enr0
 AND (SELECT seats FROM obs.BasketOptions WHERE member_id=@mid AND section_id=@s1)=@seat0,1,0),N'Reject creates no enrollment and releases the reserved seat',NULL);
INSERT #r VALUES('D22',IIF(EXISTS(SELECT 1 FROM dbo.Notifications WHERE user_id=@stu AND message_key='N_PlanRejected' AND arg1=CONVERT(nvarchar(15),@b) AND arg2 LIKE N'Course load%'),1,0),
 N'Student is notified of the rejection with the reason',NULL);
SET @j=CONCAT('{"mid":',@mid,',"id":',@b,',"section":',@s1,'}'); EXEC #act @stu,'remove',@j,@e OUTPUT;
INSERT #r VALUES('D23',IIF(@e=51209 AND EXISTS(SELECT 1 FROM obs.BasketItem WHERE basket=@b AND section_id=@s1),1,0),N'A rejected request cannot be edited (51209)',CONCAT('err=',@e));
SET @j=CONCAT('{"mid":',@mid,',"id":',@b,'}'); EXEC #act @stu,'submit',@j,@e OUTPUT;
INSERT #r VALUES('D24',IIF(@e=51209 AND (SELECT state FROM obs.Basket WHERE id=@b)='Rejected',1,0),N'A rejected request cannot be resubmitted (51209)',CONCAT('err=',@e));
SET @j=CONCAT('{"mid":',@mid,',"id":',@b,'}'); EXEC #act @adv,'approve',@j,@e OUTPUT;
INSERT #r VALUES('D25',IIF(@e=51209 AND (SELECT COUNT(*) FROM dbo.Enrollments WHERE student_id=@student)=@enr0,1,0),N'A rejected request cannot be approved later (51209)',CONCAT('err=',@e));

-- A new request is allowed after rejection; approve it.
SET @j=CONCAT('{"mid":',@mid,',"section":',@s1,'}'); EXEC #act @stu,'add',@j,@e OUTPUT;
SET @b2=(SELECT id FROM obs.Basket WHERE member_id=@mid AND live=1);
INSERT #r VALUES('D26',IIF(@e=0 AND @b2 IS NOT NULL AND @b2<>@b AND (SELECT state FROM obs.Basket WHERE id=@b2)='Draft',1,0),N'Student can start a new request after rejection',CONCAT('err=',@e,' new=',@b2));
SET @j=CONCAT('{"mid":',@mid,',"id":',@b2,'}'); EXEC #act @stu,'submit',@j,@e OUTPUT;
SET @j=CONCAT('{"mid":',@mid,',"id":',@b2,'}'); EXEC #act @adv,'approve',@j,@e OUTPUT;
INSERT #r VALUES('D27',IIF(@e=0 AND (SELECT state FROM obs.Basket WHERE id=@b2)='Approved'
 AND EXISTS(SELECT 1 FROM dbo.Enrollments WHERE student_id=@student AND offering_id=@s1 AND enrollment_status='Registered')
 AND EXISTS(SELECT 1 FROM obs.Attempt a JOIN dbo.Enrollments en ON en.enrollment_id=a.enrollment WHERE a.member_id=@mid AND en.offering_id=@s1),1,0),
 N'Approve (no reason needed) enrolls the course and adds it to the student record',CONCAT('err=',@e));
SET @j=CONCAT('{"mid":',@mid,',"id":',@b2,'}'); EXEC #act @adv,'approve',@j,@e OUTPUT;
SET @n=(SELECT COUNT(*) FROM dbo.Enrollments WHERE student_id=@student AND offering_id=@s1);
INSERT #r VALUES('D28',IIF(@e=51209 AND @n=1,1,0),N'A duplicate approval is refused and does not enroll twice',CONCAT('err=',@e,' rows=',@n));
SET @j=CONCAT('{"mid":',@mid,',"id":',@b2,',"reason":"late"}'); EXEC #act @adv,'reject',@j,@e OUTPUT;
INSERT #r VALUES('D29',IIF(@e=51209 AND (SELECT state FROM obs.Basket WHERE id=@b2)='Approved',1,0),N'An approved request cannot be rejected afterwards',CONCAT('err=',@e));
INSERT #r VALUES('D30',IIF((SELECT COUNT(*) FROM obs.BasketDecision WHERE basket IN(@b,@b2))=3
 AND EXISTS(SELECT 1 FROM obs.BasketDecision WHERE basket=@b AND decision='Rejected')
 AND EXISTS(SELECT 1 FROM obs.BasketDecision WHERE basket=@b2 AND decision='Approved' AND decided_by=@adv),1,0),N'Decision history holds Returned, Rejected and Approved rows in order',NULL);

-- The database boundary itself: history is read-only and rejects blank reasons.
BEGIN TRY UPDATE obs.BasketDecision SET reason=N'x' WHERE basket=@b; SET @e=0; END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK; SET @e=ERROR_NUMBER(); END CATCH;
INSERT #r VALUES('D31',IIF(@e=51230,1,0),N'Decision history cannot be changed',CONCAT('err=',@e));
BEGIN TRY DELETE obs.BasketDecision WHERE basket=@b; SET @e=0; END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK; SET @e=ERROR_NUMBER(); END CATCH;
INSERT #r VALUES('D32',IIF(@e=51230 AND (SELECT COUNT(*) FROM obs.BasketDecision WHERE basket=@b)=2,1,0),N'Decision history cannot be deleted',CONCAT('err=',@e));
BEGIN TRY INSERT obs.BasketDecision(basket,decision,reason,decided_by,decided) VALUES(@b,'Rejected',CONCAT(NCHAR(9),NCHAR(10),N' '),@adv,SYSUTCDATETIME()); SET @e=0; END TRY
BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK; SET @e=ERROR_NUMBER(); END CATCH;
INSERT #r VALUES('D33',IIF(@e=547,1,0),N'A blank Return/Reject reason is refused by a table constraint too',CONCAT('err=',@e));
INSERT #r VALUES('D34',IIF(obs.HasText(NULL)=0 AND obs.HasText(N'')=0 AND obs.HasText(CONCAT(NCHAR(9),NCHAR(13),NCHAR(10),NCHAR(160),N' '))=0 AND obs.HasText(N' a ')=1,1,0),
 N'obs.HasText treats only real text as a reason',NULL);
EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=NULL;

DECLARE @failed int=(SELECT COUNT(*) FROM #r WHERE ok=0),@total int=(SELECT COUNT(*) FROM #r);
SELECT id, CASE ok WHEN 1 THEN 'PASS' ELSE 'FAIL' END AS result, descr, detail FROM #r ORDER BY id;
PRINT CONCAT('decisions.sql PASS=',@total-@failed,' FAIL=',@failed,' TOTAL=',@total);
IF @failed>0 RAISERROR(N'decisions.sql: %d of %d checks FAILED',16,1,@failed,@total);
GO
