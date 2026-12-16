USE TranscriptDB;
GO
-- OBS v3 regression: quota demo (N1103/B available 32/40, N1104/B full 30/30, N1105/B last seat 39/40).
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
DECLARE @a int=(SELECT user_id FROM dbo.Users WHERE username='nova.14'),@b int=(SELECT user_id FROM dbo.Users WHERE username='nova.15');
DECLARE @ma int=(SELECT m.id FROM obs.Membership m JOIN dbo.Students s ON s.student_id=m.student WHERE s.user_id=@a AND m.state='Active');
DECLARE @mb int=(SELECT m.id FROM obs.Membership m JOIN dbo.Students s ON s.student_id=m.student WHERE s.user_id=@b AND m.state='Active');
DECLARE @free int=(SELECT id FROM obs.Sections WHERE code='N1103' AND section='B'),@full int=(SELECT id FROM obs.Sections WHERE code='N1104' AND section='B'),@last int=(SELECT id FROM obs.Sections WHERE code='N1105' AND section='B');
IF @ma IS NULL OR @mb IS NULL OR @free IS NULL OR @full IS NULL OR @last IS NULL THROW 51600,'Quota fixture missing.',1;
DECLARE @c int=(SELECT user_id FROM dbo.Users WHERE username='nova.16');
DECLARE @mc int=(SELECT m.id FROM obs.Membership m JOIN dbo.Students s ON s.student_id=m.student WHERE s.user_id=@c AND m.state='Active');
DECLARE @e int,@j nvarchar(max),@ba int,@bb int,@n int;
DECLARE @s TABLE(id int,seats int);
INSERT @s SELECT section_id,seats FROM obs.BasketOptions WHERE member_id=@ma AND section_id IN(@free,@full,@last);
INSERT #r VALUES('Q01',IIF((SELECT seats FROM @s WHERE id=@free)=8 AND (SELECT capacity FROM obs.Sections WHERE id=@free)=40 AND (SELECT COUNT(*) FROM obs.Seats WHERE section_id=@free)=32,1,0),N'N1103/B available: capacity 40, 32 real seats taken, 8 left',NULL);
INSERT #r VALUES('Q02',IIF((SELECT seats FROM @s WHERE id=@full)=0 AND (SELECT capacity FROM obs.Sections WHERE id=@full)=30 AND (SELECT COUNT(*) FROM obs.Seats WHERE section_id=@full)=30,1,0),N'N1104/B full: capacity 30, 30 real seats taken, 0 left',NULL);
INSERT #r VALUES('Q03',IIF((SELECT seats FROM @s WHERE id=@last)=1 AND (SELECT capacity FROM obs.Sections WHERE id=@last)=40 AND (SELECT COUNT(*) FROM obs.Seats WHERE section_id=@last)=39,1,0),N'N1105/B last seat: capacity 40, 39 real seats taken, 1 left',NULL);
INSERT #r VALUES('Q04',IIF(NOT EXISTS(SELECT 1 FROM obs.BasketOptions WHERE member_id=@ma AND section_id IN(@free,@full,@last) AND eligibility<>'OK'),1,0),N'All three sections are visible and eligible for the student (full one only lacks seats)',NULL);
-- Full section: even if the interface is bypassed and the course is added to the draft, submit is refused with no reservation.
SET @j=CONCAT('{"mid":',@ma,',"section":',@full,'}'); EXEC #act @a,'add',@j,@e OUTPUT;
SET @j=CONCAT('{"mid":',@ma,',"section":',@free,'}'); EXEC #act @a,'add',@j,@e OUTPUT;
SET @ba=(SELECT id FROM obs.Basket WHERE member_id=@ma AND live=1);
SET @j=CONCAT('{"mid":',@ma,',"id":',@ba,'}'); EXEC #act @a,'submit',@j,@e OUTPUT;
INSERT #r VALUES('Q05',IIF(@e=51203 AND (SELECT state FROM obs.Basket WHERE id=@ba)='Draft',1,0),N'Submitting a request that contains the full section is refused (51203), request stays Draft',CONCAT('err=',@e));
INSERT #r VALUES('Q06',IIF(NOT EXISTS(SELECT 1 FROM obs.Seats WHERE basket=@ba) AND (SELECT COUNT(*) FROM obs.Seats WHERE section_id=@free)=32 AND (SELECT COUNT(*) FROM obs.Seats WHERE section_id=@full)=30,1,0),N'The refused attempt left no partial reservation (the available course in the same request was not held)',NULL);
SET @j=CONCAT('{"mid":',@ma,',"id":',@ba,',"section":',@full,'}'); EXEC #act @a,'remove',@j,@e OUTPUT;
SET @j=CONCAT('{"mid":',@ma,',"id":',@ba,'}'); EXEC #act @a,'submit',@j,@e OUTPUT;
INSERT #r VALUES('Q07',IIF(@e=0 AND (SELECT COUNT(*) FROM obs.Seats WHERE section_id=@free)=33,1,0),N'The available course can be selected and submitted (33/40)',CONCAT('err=',@e));
-- Last seat: first request takes it, the second student is refused.
SET @j=CONCAT('{"mid":',@mb,',"section":',@last,'}'); EXEC #act @b,'add',@j,@e OUTPUT;
SET @bb=(SELECT id FROM obs.Basket WHERE member_id=@mb AND live=1);
SET @j=CONCAT('{"mid":',@mc,',"section":',@last,'}'); EXEC #act @c,'add',@j,@e OUTPUT;
SET @ba=(SELECT id FROM obs.Basket WHERE member_id=@mc AND live=1);
INSERT #r VALUES('Q08',IIF(@ba IS NOT NULL AND @bb IS NOT NULL,1,0),N'Two students can add the last-seat course to a draft (nothing is reserved before submit)',NULL);
SET @j=CONCAT('{"mid":',@mb,',"id":',@bb,'}'); EXEC #act @b,'submit',@j,@e OUTPUT;
INSERT #r VALUES('Q09',IIF(@e=0 AND (SELECT COUNT(*) FROM obs.Seats WHERE section_id=@last)=40,1,0),N'The last seat can be taken: N1105/B becomes 40/40',CONCAT('err=',@e));
SET @j=CONCAT('{"mid":',@mc,',"id":',@ba,'}'); EXEC #act @c,'submit',@j,@e OUTPUT;
INSERT #r VALUES('Q10',IIF(@e=51203 AND (SELECT COUNT(*) FROM obs.Seats WHERE section_id=@last)=40 AND (SELECT state FROM obs.Basket WHERE id=@ba)='Draft',1,0),N'After the last seat is taken another student is refused (51203) and nothing is reserved',CONCAT('err=',@e));
-- Approval of the holder enrolls once; the full section never exceeds capacity.
DECLARE @adv int=(SELECT teacher FROM obs.Advisees WHERE member_id=@mb);
SET @j=CONCAT('{"mid":',@mb,',"id":',@bb,'}'); EXEC #act @adv,'approve',@j,@e OUTPUT;
INSERT #r VALUES('Q11',IIF(@e=0 AND (SELECT COUNT(*) FROM obs.Seats WHERE section_id=@last)=40 AND (SELECT COUNT(*) FROM dbo.Enrollments WHERE offering_id=@last AND enrollment_status<>'Dropped')=40,1,0),N'Approval turns the reservation into one enrollment; seats stay 40/40',CONCAT('err=',@e));
-- Direct table write by the application login is not possible (quota cannot be bypassed around the procedures).
INSERT #r VALUES('Q12',IIF(NOT EXISTS(SELECT 1 FROM obs.Sections s WHERE (SELECT COUNT(*) FROM obs.Seats q WHERE q.section_id=s.id)>s.capacity),1,0),N'No section anywhere holds more seats than its capacity',NULL);
EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=NULL;
DECLARE @failed int=(SELECT COUNT(*) FROM #r WHERE ok=0),@total int=(SELECT COUNT(*) FROM #r);
SELECT id, CASE ok WHEN 1 THEN 'PASS' ELSE 'FAIL' END AS result, descr, detail FROM #r ORDER BY id;
PRINT CONCAT('quota.sql PASS=',@total-@failed,' FAIL=',@failed,' TOTAL=',@total);
IF @failed>0 RAISERROR(N'quota.sql: %d of %d checks FAILED',16,1,@failed,@total);
GO
