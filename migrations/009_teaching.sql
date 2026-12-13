USE TranscriptDB;
GO
SET XACT_ABORT ON;
BEGIN TRAN;
DECLARE @lock int;
EXEC @lock=sys.sp_getapplock @Resource=N'TranscriptDB.migrate',@LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=15000;
IF @lock<0 THROW 51000,'Migration lock unavailable.',1;
IF NOT EXISTS(SELECT 1 FROM dbo.Schema_Migrations WHERE migration_id=8) THROW 51001,'Missing predecessor.',1;
GO
CREATE OR ALTER PROCEDURE obs.Teach @actor int,@op varchar(30),@j nvarchar(max),@section int,@id int,@reason nvarchar(300) AS
BEGIN
 SET NOCOUNT ON;
 DECLARE @now datetime2=SYSUTCDATETIME(), @published datetime2,@kind varchar(16)=JSON_VALUE(@j,'$.kind'),@component int=TRY_CAST(JSON_VALUE(@j,'$.component') AS int),
 @day date=TRY_CAST(JSON_VALUE(@j,'$.day') AS date),@start time(0)=TRY_CAST(JSON_VALUE(@j,'$.starts') AS time(0)),@finish time(0)=TRY_CAST(JSON_VALUE(@j,'$.ends') AS time(0)),
 @room int=TRY_CAST(JSON_VALUE(@j,'$.room') AS int),@teacher int=TRY_CAST(JSON_VALUE(@j,'$.teacher') AS int),
 @makeup bit=CASE WHEN JSON_VALUE(@j,'$.makeup')='1' THEN 1 ELSE 0 END,@maximum decimal(7,2),@member int;
 IF NOT EXISTS(SELECT 1 FROM obs.Sections WHERE id=@section AND state NOT IN('Finished','Cancelled')) AND @op<>'correct' THROW 51215,'Section closed.',1;
 IF @op='meeting'
 BEGIN
  IF dbo.fn_HasRole(@actor,'Administrator')=0 OR @kind NOT IN('Theory','Lab','Practical') THROW 51200,'Administrator required.',1;
  IF @id IS NULL
   INSERT obs.Booking(section_id,teacher,room_id,kind,dow,starts,ends) VALUES(@section,@teacher,@room,@kind,CONVERT(int,JSON_VALUE(@j,'$.dow')),@start,@finish);
  ELSE
   UPDATE obs.Booking SET room_id=@room,teacher=@teacher,kind=@kind,dow=CONVERT(int,JSON_VALUE(@j,'$.dow')),starts=@start,ends=@finish
   WHERE id=@id AND section_id=@section AND exam_day IS NULL AND NOT EXISTS(SELECT 1 FROM obs.Meeting WHERE booking=@id);
  IF @@ROWCOUNT=0 THROW 51204,'Existing sessions.',1;
  RETURN;
 END;
 IF ISNULL(dbo.fn_IsAssignedInstructor(@actor,@section),0)<>1 THROW 51200,'Instructor required.',1;
 SELECT @published=published FROM obs.Section WHERE id=@section;
 IF @op='component'
 BEGIN
  INSERT obs.Component(section_id,title,kind,weight,maximum) VALUES(@section,JSON_VALUE(@j,'$.title'),@kind,
   CONVERT(decimal(5,2),JSON_VALUE(@j,'$.weight')),CONVERT(decimal(7,2),JSON_VALUE(@j,'$.maximum')));
  IF (SELECT SUM(weight) FROM obs.Component WHERE section_id=@section)>100 THROW 51207,'Weight exceeds 100.',1;
 END
 ELSE IF @op='deleteComponent' DELETE obs.Component WHERE section_id=@section AND id=@id AND NOT EXISTS(SELECT 1 FROM obs.Booking WHERE component=@id);
 ELSE IF @op='publish'
 BEGIN
  IF @published IS NOT NULL OR ISNULL((SELECT SUM(weight) FROM obs.Component WHERE section_id=@section),0)<>100 THROW 51207,'Plan requires 100%.',1;
  UPDATE obs.Section SET published=@now,threshold=CASE WHEN JSON_VALUE(@j,'$.disable')='1' THEN NULL ELSE ISNULL(CONVERT(decimal(5,2),JSON_VALUE(@j,'$.threshold')),35) END,
   theory=ISNULL(CONVERT(int,JSON_VALUE(@j,'$.theory')),70),lab=ISNULL(CONVERT(int,JSON_VALUE(@j,'$.lab')),80),
   practical=ISNULL(CONVERT(int,JSON_VALUE(@j,'$.practical')),80),excused=CASE WHEN JSON_VALUE(@j,'$.excused')='1' THEN 1 ELSE 0 END WHERE id=@section;
 END
 ELSE IF @op='exam'
 BEGIN
  SET @kind=CASE WHEN @makeup=1 THEN 'Makeup' ELSE 'Exam' END;
  SELECT @teacher=instructor_id FROM dbo.Instructors WHERE user_id=@actor;
  DECLARE @exam datetime2=DATEADD(hour,-3,DATEADD(second,DATEDIFF(second,CAST('00:00' AS time),@start),CAST(@day AS datetime2)));
  DECLARE @examEnd datetime2=DATEADD(second,DATEDIFF(second,@start,@finish),@exam);
  IF NOT EXISTS(SELECT 1 FROM obs.Component c JOIN obs.Sections s ON c.section_id=s.id WHERE c.id=@component AND c.section_id=@section AND
   ((@makeup=1 AND c.kind='Final' AND @exam>=s.makeup_start AND @examEnd<=s.makeup_end) OR
    (@makeup=0 AND ((c.kind='Final' AND @exam>=s.final_start AND @examEnd<=s.final_end) OR (c.kind<>'Final' AND @day BETWEEN s.begins AND s.finishes)))))
   THROW 51208,'Exam window.',1;
  IF EXISTS(SELECT 1 FROM obs.Booking WHERE component=@component AND kind=@kind AND starts=@start AND ends=@finish AND room_id=@room AND exam_day=@day) RETURN;
  UPDATE obs.Booking SET room_id=@room,teacher=@teacher,starts=@start,ends=@finish,exam_day=@day,dow=1+DATEDIFF(day,'19000101',@day)%7 WHERE component=@component AND kind=@kind;
  IF @@ROWCOUNT=0 INSERT obs.Booking(section_id,teacher,room_id,kind,dow,starts,ends,exam_day,component)
    VALUES(@section,@teacher,@room,@kind,1+DATEDIFF(day,'19000101',@day)%7,@start,@finish,@day,@component);
  INSERT dbo.Notifications(user_id,category,message_key,arg1,arg2)
  SELECT s.user_id,'Exam','N_ExamScheduled',v.code,CONCAT(c.title,' ',@day,' ',@start) FROM dbo.Enrollments e JOIN dbo.Students s ON s.student_id=e.student_id
  JOIN obs.Sections v ON v.id=e.offering_id JOIN obs.Component c ON c.id=@component WHERE e.offering_id=@section AND e.enrollment_status='Registered';
 END
 ELSE IF @op='session'
 BEGIN
  IF NOT EXISTS(SELECT 1 FROM obs.Booking b JOIN obs.Sections s ON s.id=b.section_id WHERE b.section_id=@section AND b.id=@id AND b.exam_day IS NULL
   AND @day BETWEEN s.begins AND s.finishes AND b.dow=1+DATEDIFF(day,'19000101',@day)%7
   AND DATEADD(second,DATEDIFF(second,CAST('00:00' AS time),b.ends),CAST(@day AS datetime2))<=DATEADD(hour,3,@now)) THROW 51208,'Not a held class.',1;
  INSERT obs.Meeting(booking,held_on) VALUES(@id,@day);
 END
 ELSE IF @op IN('cancel','attendance')
 BEGIN
  IF NOT EXISTS(SELECT 1 FROM obs.Meeting m JOIN obs.Booking b ON b.id=m.booking WHERE m.id=@id AND b.section_id=@section AND m.cancelled=0)
  OR EXISTS(SELECT 1 FROM obs.Grade g JOIN dbo.Enrollments e ON e.enrollment_id=g.enrollment WHERE e.offering_id=@section) THROW 51216,'Attendance locked.',1;
  IF @op='cancel' UPDATE obs.Meeting SET cancelled=1 WHERE id=@id;
  ELSE
  BEGIN
   SELECT TRY_CAST([key] AS int) enrollment,value mark INTO #attendance FROM OPENJSON(@j,'$.values');
   IF EXISTS(SELECT 1 FROM #attendance a WHERE NOT EXISTS(SELECT 1 FROM obs.Taught t WHERE t.enrollment=a.enrollment AND t.meeting=@id))
      THROW 51216,'Ineligible session.',1;
   UPDATE t SET mark=a.mark FROM obs.Attendance t JOIN #attendance a ON a.enrollment=t.enrollment WHERE t.meeting=@id;
   INSERT obs.Attendance(meeting,enrollment,mark) SELECT @id,a.enrollment,a.mark FROM #attendance a WHERE NOT EXISTS(SELECT 1 FROM obs.Attendance t WHERE t.meeting=@id AND t.enrollment=a.enrollment);
   INSERT dbo.Notifications(user_id,category,message_key,arg1,arg2)
   SELECT DISTINCT s.user_id,'Attendance','N_Presence',v.code,CONVERT(nvarchar(20),@section)
   FROM obs.Presence p JOIN dbo.Enrollments e ON p.enrollment=e.enrollment_id JOIN dbo.Students s ON s.student_id=e.student_id JOIN obs.Sections v ON v.id=e.offering_id
   WHERE e.offering_id=@section AND p.state IN('Warning','DZ') AND NOT EXISTS(SELECT 1 FROM dbo.Notifications n WHERE n.user_id=s.user_id AND n.message_key='N_Presence' AND n.arg2=CONVERT(nvarchar(20),@section));
  END;
 END
 ELSE IF @op IN('scores','release')
 BEGIN
  SELECT @maximum=maximum FROM obs.Component WHERE id=@component AND section_id=@section AND (@makeup=0 OR kind='Final');
  IF @published IS NULL OR @maximum IS NULL THROW 51207,'Unpublished or invalid component.',1;
  IF @op='scores'
  BEGIN
   SELECT TRY_CAST([key] AS int) enrollment,TRY_CONVERT(decimal(7,2),value) score,CASE WHEN value='skip' THEN 1 ELSE 0 END skipped INTO #marks FROM OPENJSON(@j,'$.values');
   IF NOT EXISTS(SELECT 1 FROM #marks) OR EXISTS(SELECT 1 FROM #marks k WHERE (k.score IS NULL AND (@makeup=0 OR k.skipped=0)) OR k.score<0 OR k.score>@maximum
    OR NOT EXISTS(SELECT 1 FROM dbo.Enrollments e WHERE e.enrollment_id=k.enrollment AND e.offering_id=@section AND e.enrollment_status='Registered')
    OR (@makeup=1 AND NOT EXISTS(SELECT 1 FROM obs.Outcome o WHERE o.enrollment=k.enrollment AND o.needs_makeup=1))
    OR EXISTS(SELECT 1 FROM obs.Mark m WHERE m.enrollment=k.enrollment AND m.component=@component AND m.makeup=@makeup AND (m.state='P' OR (m.state='D' AND @reason IS NULL))))
     THROW 51217,'Invalid score or draft revision needs reason.',1;
   UPDATE m SET state='H' FROM obs.Mark m JOIN #marks k ON k.enrollment=m.enrollment WHERE m.component=@component AND m.makeup=@makeup AND m.state='D';
   INSERT obs.Mark(enrollment,component,makeup,score,skipped,state,actor,reason)
   SELECT enrollment,@component,@makeup,score,skipped,'D',@actor,@reason FROM #marks;
  END
  ELSE
  BEGIN
   IF EXISTS(SELECT 1 FROM obs.Mark k JOIN dbo.Enrollments e ON e.enrollment_id=k.enrollment
      WHERE k.component=@component AND k.makeup=@makeup AND k.state='D' AND e.enrollment_status<>'Registered') THROW 51217,'Enrollment has ended.',1;
   IF @makeup=1 AND EXISTS(SELECT 1 FROM obs.Mark m WHERE m.component=@component AND m.makeup=1 AND m.state='D' AND NOT EXISTS(
    SELECT 1 FROM obs.Outcome o WHERE o.enrollment=m.enrollment AND o.needs_makeup=1)) THROW 51217,'Not eligible for make-up.',1;
   DECLARE @released TABLE(enrollment int);
   UPDATE obs.Mark SET state='P',released=@now OUTPUT inserted.enrollment INTO @released WHERE component=@component AND makeup=@makeup AND state='D';
   INSERT dbo.Notifications(user_id,category,message_key,arg1,arg2) SELECT s.user_id,'Grade','N_NewMark',v.code,c.title
   FROM @released r JOIN dbo.Enrollments e ON e.enrollment_id=r.enrollment JOIN dbo.Students s ON s.student_id=e.student_id
   JOIN obs.Sections v ON v.id=e.offering_id JOIN obs.Component c ON c.id=@component;
  END;
 END
 ELSE IF @op='correct'
 BEGIN
  DECLARE @proposed decimal(7,2)=TRY_CONVERT(decimal(7,2),JSON_VALUE(@j,'$.score'));
  IF @reason IS NULL OR NOT EXISTS(SELECT 1 FROM obs.Mark m JOIN obs.Component c ON c.id=m.component JOIN obs.Attempt a ON a.enrollment=m.enrollment
   JOIN obs.Membership mm ON mm.id=a.member_id WHERE m.id=@id AND m.state='P' AND c.section_id=@section AND @proposed BETWEEN 0 AND c.maximum AND mm.state<>'Graduated')
   THROW 51217,'Check the score and reason.',1;
  INSERT obs.Correction(mark_id,proposed,requested_by,reason) VALUES(@id,@proposed,@actor,@reason);
  INSERT dbo.Notifications(user_id,category,message_key,arg1) SELECT user_id,'Correction','N_CorrectionNew',CONVERT(nvarchar(20),@section)
    FROM dbo.Users WHERE dbo.fn_HasRole(user_id,'Registrar')=1;
 END
 ELSE IF @op='issue'
 BEGIN
  IF @published IS NULL OR NOT EXISTS(SELECT 1 FROM obs.Sections WHERE id=@section AND @now>=issue_start AND @now<issue_end)
    THROW 51208,'Finalization window.',1;
  IF EXISTS(SELECT 1 FROM dbo.Enrollments e LEFT JOIN obs.Outcome o ON o.enrollment=e.enrollment_id
   WHERE e.offering_id=@section AND e.enrollment_status='Registered' AND (o.score IS NULL OR o.attendance='Incomplete' OR o.needs_makeup=1
   OR EXISTS(SELECT 1 FROM obs.Mark m LEFT JOIN obs.Correction c ON c.mark_id=m.id WHERE m.enrollment=e.enrollment_id AND (m.state='D' OR (c.id IS NOT NULL AND c.approved IS NULL)))))
   THROW 51218,'Missing scores, attendance, correction or make-up.',1;
  INSERT obs.Grade(enrollment,current_version,score,letter,points,actor)
  SELECT o.enrollment,1,o.score,o.letter,o.points,@actor FROM obs.Outcome o JOIN dbo.Enrollments e ON e.enrollment_id=o.enrollment
  WHERE o.section_id=@section AND e.enrollment_status='Registered';
  INSERT dbo.Notifications(user_id,category,message_key,arg1,arg2) SELECT s.user_id,'Grade','N_NewMark',v.code,o.letter FROM obs.Outcome o
   JOIN dbo.Enrollments e ON e.enrollment_id=o.enrollment JOIN dbo.Students s ON s.student_id=e.student_id JOIN obs.Sections v ON v.id=e.offering_id
   WHERE o.section_id=@section AND e.enrollment_status='Registered';
  UPDATE dbo.Enrollments SET enrollment_status='Completed' WHERE offering_id=@section AND enrollment_status='Registered';
  UPDATE dbo.Course_Offerings SET offering_status='Finished' WHERE offering_id=@section;
 END;
END;
GO
IF NOT EXISTS(SELECT 1 FROM dbo.Schema_Migrations WHERE migration_id=9) INSERT dbo.Schema_Migrations(migration_id,migration_name) VALUES(9,'teaching');
COMMIT;
GO
