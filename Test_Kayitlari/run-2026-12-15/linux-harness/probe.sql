SET NOCOUNT ON;
DECLARE @stu int=(SELECT user_id FROM dbo.Users WHERE username='nova.13');
DECLARE @mid int=(SELECT m.id FROM obs.Membership m JOIN dbo.Students s ON s.student_id=m.student WHERE s.user_id=@stu);
DECLARE @adv int=(SELECT teacher FROM obs.Advisees WHERE member_id=@mid);
SELECT @stu stu,@mid mid,@adv adv,(SELECT username FROM dbo.Users WHERE user_id=@adv) advname;
DECLARE @s1 int=(SELECT id FROM obs.Sections WHERE code='N1101' AND section='A'),@s2 int=(SELECT id FROM obs.Sections WHERE code='N1102' AND section='A');
EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@stu;
DECLARE @j nvarchar(max)=CONCAT('{"mid":',@mid,',"section":',@s1,'}'); EXEC obs.ApplyChange @stu,'add',@j;
SET @j=CONCAT('{"mid":',@mid,',"section":',@s2,'}'); EXEC obs.ApplyChange @stu,'add',@j;
DECLARE @b int=(SELECT id FROM obs.Basket WHERE member_id=@mid AND live=1);
SET @j=CONCAT('{"mid":',@mid,',"id":',@b,'}'); EXEC obs.ApplyChange @stu,'submit',@j;
SELECT id,state,live,expires FROM obs.Basket WHERE id=@b;
SELECT section_id, seats FROM obs.BasketOptions WHERE member_id=@mid AND section_id IN (@s1,@s2);
EXEC sys.sp_set_session_context @key=N'actor_user_id',@value=@adv;
SET @j=CONCAT('{"mid":',@mid,',"id":',@b,',"reason":"\t\n"}');
BEGIN TRY EXEC obs.ApplyChange @adv,'return',@j; PRINT 'BUG: whitespace reason accepted'; END TRY BEGIN CATCH PRINT CONCAT('refused ',ERROR_NUMBER()); END CATCH
SELECT id,state,live,reason,decided FROM obs.Basket WHERE id=@b;
