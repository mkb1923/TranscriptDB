USE TranscriptDB;
GO
SET XACT_ABORT ON;
BEGIN TRAN;
DECLARE @lock int;
EXEC @lock=sys.sp_getapplock @Resource=N'TranscriptDB.migrate',@LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=15000;
IF @lock<0 THROW 51000,'Migration lock unavailable.',1;
IF NOT EXISTS(SELECT 1 FROM dbo.Schema_Migrations WHERE migration_id=11) THROW 51001,'Missing predecessor.',1;
GO
CREATE OR ALTER PROCEDURE obs.Route @actor int,@student int=NULL,@section int=NULL AS
BEGIN
 SET NOCOUNT ON;
 IF ISNULL(TRY_CAST(SESSION_CONTEXT(N'actor_user_id') AS int),-1)<>@actor RETURN;
 IF @section IS NOT NULL
 BEGIN
  SELECT id FROM obs.Section WHERE id=@section;
  RETURN;
 END;
 SELECT TOP(1) m.id FROM obs.Membership m JOIN dbo.Students s ON s.student_id=m.student
 WHERE (@student IS NULL AND s.user_id=@actor) OR (s.student_id=@student AND dbo.fn_HasRole(@actor,'Registrar')=1)
 ORDER BY m.started DESC,m.id DESC;
END;
GO
GRANT EXECUTE ON obs.Route TO app_service;
GO
CREATE OR ALTER TRIGGER dbo.trg_OBSAssessments ON dbo.Assessments AFTER INSERT,UPDATE AS
BEGIN
 IF EXISTS(SELECT 1 FROM inserted i JOIN obs.Section s ON s.id=i.offering_id)
 THROW 51207,'Use the assessment plan.',1;
END;
GO
CREATE OR ALTER TRIGGER dbo.trg_OBSSlots ON dbo.Offering_Schedule AFTER INSERT,UPDATE AS
BEGIN
 IF EXISTS(SELECT 1 FROM inserted i JOIN obs.Section s ON s.id=i.offering_id)
 THROW 51204,'Use the normalized timetable.',1;
END;
GO
CREATE OR ALTER TRIGGER dbo.trg_OBSRegistration ON dbo.Registration_Requests AFTER INSERT,UPDATE AS
BEGIN
 IF EXISTS(SELECT 1 FROM inserted i WHERE i.request_status IN('Pending','Approved') AND
   (EXISTS(SELECT 1 FROM obs.Section s WHERE s.id=i.offering_id) OR EXISTS(SELECT 1 FROM obs.Membership m WHERE m.student=i.student_id)))
 THROW 51205,'Use the semester basket.',1;
END;
GO
CREATE OR ALTER TRIGGER dbo.trg_OBSIssue ON dbo.Final_Grades AFTER INSERT AS
BEGIN
 IF EXISTS(SELECT 1 FROM inserted i JOIN obs.Attempt a ON a.enrollment=i.enrollment_id)
 THROW 51207,'Use section finalization.',1;
END;
GO
CREATE OR ALTER TRIGGER obs.GuardMark ON obs.Mark AFTER INSERT,UPDATE AS
BEGIN
 IF EXISTS(SELECT 1 FROM inserted i JOIN dbo.Enrollments e ON e.enrollment_id=i.enrollment JOIN obs.Component c ON c.id=i.component
 JOIN obs.Section z ON z.id=c.section_id WHERE z.published IS NULL OR c.section_id<>e.offering_id OR i.score>c.maximum OR i.score<0
 OR (i.makeup=1 AND c.kind<>'Final')) THROW 51217,'Invalid score.',1;
END;
GO
CREATE OR ALTER TRIGGER obs.GuardAttendance ON obs.Attendance AFTER INSERT,UPDATE AS
BEGIN
 IF EXISTS(SELECT 1 FROM inserted i WHERE NOT EXISTS(SELECT 1 FROM obs.Taught t WHERE t.enrollment=i.enrollment AND t.meeting=i.meeting))
 THROW 51216,'Outside participation dates.',1;
END;
GO
CREATE OR ALTER TRIGGER obs.GuardBasketLink ON obs.BasketItem AFTER INSERT,UPDATE AS
BEGIN
 IF EXISTS(SELECT 1 FROM inserted i JOIN obs.Basket b ON i.basket=b.id JOIN obs.Membership m ON b.member_id=m.id
 JOIN dbo.Course_Offerings s ON s.offering_id=i.section_id LEFT JOIN dbo.Enrollments e ON e.enrollment_id=i.enrollment
 WHERE s.semester_id<>b.term OR e.student_id<>m.student OR e.offering_id<>i.section_id) THROW 51213,'Invalid basket link.',1;
END;
GO
IF NOT EXISTS(SELECT 1 FROM dbo.Schema_Migrations WHERE migration_id=12) INSERT dbo.Schema_Migrations(migration_id,migration_name) VALUES(12,'integration');
COMMIT;
GO
