USE TranscriptDB;
GO
SET XACT_ABORT ON;
BEGIN TRAN;
DECLARE @lock int;
EXEC @lock=sys.sp_getapplock @Resource=N'TranscriptDB.migrate',@LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=15000;
IF @lock<0 THROW 51000,'Migration lock unavailable.',1;
IF NOT EXISTS(SELECT 1 FROM dbo.Schema_Migrations WHERE migration_id=12) THROW 51001,'Missing predecessor.',1;
IF NOT EXISTS(SELECT 1 FROM dbo.Schema_Migrations WHERE migration_id=13)
BEGIN
 CREATE INDEX IX_Attempt_Member ON obs.Attempt(member_id,enrollment) INCLUDE(joined,departed);
 CREATE INDEX IX_BasketItem_Section ON obs.BasketItem(section_id,basket) INCLUDE(replaces,enrollment);
 CREATE INDEX IX_Booking_Section ON obs.Booking(section_id,kind) INCLUDE(teacher,room_id,dow,starts,ends);
 CREATE INDEX IX_Grade_History ON obs.Grade(enrollment,issued DESC,id DESC) INCLUDE(letter,points,score,current_version);
 INSERT dbo.Schema_Migrations(migration_id,migration_name) VALUES(13,'academic access paths');
END;
COMMIT;
GO
