USE TranscriptDB;
GO
SET XACT_ABORT ON;
BEGIN TRAN;
DECLARE @lock int;
EXEC @lock=sys.sp_getapplock @Resource=N'TranscriptDB.migrate',@LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=15000;
IF @lock<0 THROW 51000,'Migration lock unavailable.',1;
IF NOT EXISTS(SELECT 1 FROM dbo.Schema_Migrations WHERE migration_id=4) THROW 51001,'Missing predecessor.',1;
GO
IF SCHEMA_ID('obs') IS NULL EXEC(N'CREATE SCHEMA obs AUTHORIZATION dbo');
GO
IF OBJECT_ID('obs.Membership','U') IS NULL
BEGIN
CREATE TABLE obs.Membership(
 id int IDENTITY PRIMARY KEY, student int NOT NULL REFERENCES dbo.Students(student_id),
 plan_id int NOT NULL REFERENCES dbo.Intake_Plans(plan_id), admission int NOT NULL REFERENCES dbo.Semesters(semester_id),
 started date NOT NULL, ended date, end_term int REFERENCES dbo.Semesters(semester_id),
 state varchar(12) NOT NULL CHECK(state IN('Active','OnLeave','Suspended','Transferred','Dismissed','Withdrawn','Graduated')),
 CHECK(ended IS NULL OR ended>=started), UNIQUE(id,student));
CREATE UNIQUE INDEX UX_CurrentMember ON obs.Membership(student) WHERE ended IS NULL;
CREATE TABLE obs.Advisor(
 id int IDENTITY PRIMARY KEY, member_id int NOT NULL REFERENCES obs.Membership(id),
 teacher int NOT NULL REFERENCES dbo.Instructors(instructor_id), since datetime2 NOT NULL, until datetime2,
 actor int NOT NULL REFERENCES dbo.Users(user_id), reason nvarchar(300) NOT NULL, CHECK(until IS NULL OR until>since));
CREATE UNIQUE INDEX UX_CurrentAdvisor ON obs.Advisor(member_id) WHERE until IS NULL;
CREATE TABLE obs.Events(
 id bigint IDENTITY PRIMARY KEY, member_id int REFERENCES obs.Membership(id), actor int NOT NULL REFERENCES dbo.Users(user_id),
 happened datetime2 NOT NULL DEFAULT SYSUTCDATETIME(), event_name varchar(30) NOT NULL, details nvarchar(max) NOT NULL CHECK(ISJSON(details)=1));
CREATE TABLE obs.Calendar(
 id int IDENTITY PRIMARY KEY, term int NOT NULL REFERENCES dbo.Semesters(semester_id),
 section_id int REFERENCES dbo.Course_Offerings(offering_id),
 phase varchar(15) NOT NULL CHECK(phase IN('Register','Change','Withdraw','Final','Makeup','Issue')),
 opens datetime2 NOT NULL, closes datetime2 NOT NULL, CHECK(opens<closes), UNIQUE(term,section_id,phase));
CREATE TABLE obs.Room(
 id int IDENTITY PRIMARY KEY, building nvarchar(60) NOT NULL, room nvarchar(40) NOT NULL,
 kind varchar(12) NOT NULL CHECK(kind IN('Classroom','Lab','Hall','Online')), capacity int NOT NULL CHECK(capacity>0), UNIQUE(building,room));
CREATE TABLE obs.Policy(
 id int PRIMARY KEY CHECK(id=1), low_limit int NOT NULL, mid_limit int NOT NULL, high_limit int NOT NULL,
 top_limit int NOT NULL, hours_held int NOT NULL CHECK(hours_held BETWEEN 1 AND 720),
 CHECK(low_limit>0 AND low_limit<=mid_limit AND mid_limit<=high_limit AND high_limit<=top_limit AND top_limit<=100));
INSERT obs.Policy VALUES(1,30,36,39,45,24);
CREATE TABLE obs.Section(
 id int PRIMARY KEY REFERENCES dbo.Offering_Credits(offering_id), published datetime2,
 threshold decimal(5,2) DEFAULT 35 CHECK(threshold BETWEEN 0 AND 100),
 theory int NOT NULL DEFAULT 70, lab int NOT NULL DEFAULT 80, practical int NOT NULL DEFAULT 80,
 excused bit NOT NULL DEFAULT 1, CHECK(theory BETWEEN 0 AND 100 AND lab BETWEEN 0 AND 100 AND practical BETWEEN 0 AND 100));
CREATE TABLE obs.Component(
 id int IDENTITY PRIMARY KEY, section_id int NOT NULL REFERENCES obs.Section(id), title nvarchar(90) NOT NULL,
 kind varchar(15) NOT NULL CHECK(kind IN('Quiz','Midterm','Final','Homework','Presentation','Lab','Project')),
 weight decimal(5,2) NOT NULL CHECK(weight>0 AND weight<=100), maximum decimal(7,2) NOT NULL CHECK(maximum>0),
 UNIQUE(section_id,title), UNIQUE(id,section_id));
CREATE UNIQUE INDEX UX_OneFinal ON obs.Component(section_id) WHERE kind='Final';
CREATE TABLE obs.Booking(
 id int IDENTITY PRIMARY KEY, section_id int NOT NULL REFERENCES obs.Section(id), teacher int NOT NULL,
 room_id int NOT NULL REFERENCES obs.Room(id), kind varchar(10) NOT NULL CHECK(kind IN('Theory','Lab','Practical','Exam','Makeup')),
 dow tinyint NOT NULL CHECK(dow BETWEEN 1 AND 7), starts time(0) NOT NULL, ends time(0) NOT NULL, CHECK(starts<ends),
 exam_day date, component int, FOREIGN KEY(component,section_id) REFERENCES obs.Component(id,section_id),
 FOREIGN KEY(section_id,teacher) REFERENCES dbo.Offering_Instructors(offering_id,instructor_id),
 CHECK((kind IN('Exam','Makeup') AND exam_day IS NOT NULL AND component IS NOT NULL) OR
 (kind NOT IN('Exam','Makeup') AND exam_day IS NULL AND component IS NULL)));
CREATE UNIQUE INDEX UX_Exam ON obs.Booking(component,kind) WHERE component IS NOT NULL;
CREATE TABLE obs.Meeting(
 id int IDENTITY PRIMARY KEY, booking int NOT NULL REFERENCES obs.Booking(id), held_on date NOT NULL, cancelled bit NOT NULL DEFAULT 0, UNIQUE(booking,held_on));
CREATE TABLE obs.Basket(
 id int IDENTITY PRIMARY KEY, member_id int NOT NULL REFERENCES obs.Membership(id), term int NOT NULL REFERENCES dbo.Semesters(semester_id),
 state varchar(10) NOT NULL CHECK(state IN('Draft','Pending','Returned','Rejected','Approved','Expired','Retracted')),
 advisor int REFERENCES obs.Advisor(id), expires datetime2, submitted datetime2, decided datetime2,
 reason nvarchar(300), decided_by int REFERENCES dbo.Users(user_id), live bit NOT NULL DEFAULT 1,
 waive varchar(12) CHECK(waive IN('Date','Load','Advisor')), authorized_by int REFERENCES dbo.Users(user_id), justification nvarchar(300));
CREATE UNIQUE INDEX UX_LiveBasket ON obs.Basket(member_id,term) WHERE live=1;
CREATE TABLE obs.BasketItem(
 basket int NOT NULL REFERENCES obs.Basket(id), section_id int NOT NULL REFERENCES obs.Section(id),
 replaces int REFERENCES dbo.Enrollments(enrollment_id), enrollment int REFERENCES dbo.Enrollments(enrollment_id),
 PRIMARY KEY(basket,section_id));
CREATE TABLE obs.Attempt(
 enrollment int PRIMARY KEY REFERENCES dbo.Enrollments(enrollment_id), member_id int NOT NULL REFERENCES obs.Membership(id),
 joined datetime2 NOT NULL, departed datetime2, CHECK(departed IS NULL OR departed>=joined));
CREATE TABLE obs.Attendance(
 meeting int NOT NULL REFERENCES obs.Meeting(id), enrollment int NOT NULL REFERENCES obs.Attempt(enrollment),
 mark varchar(8) NOT NULL CHECK(mark IN('Absent','Present','Late','Excused')), PRIMARY KEY(meeting,enrollment));
CREATE TABLE obs.Mark(
 id int IDENTITY PRIMARY KEY, enrollment int NOT NULL REFERENCES obs.Attempt(enrollment), component int NOT NULL REFERENCES obs.Component(id),
 makeup bit NOT NULL, score decimal(7,2) CHECK(score>=0), skipped bit NOT NULL DEFAULT 0,
 state char(1) NOT NULL CHECK(state IN('D','P','H')), actor int NOT NULL REFERENCES dbo.Users(user_id),
 entered datetime2 NOT NULL DEFAULT SYSUTCDATETIME(), released datetime2, reason nvarchar(300),
 CHECK((score IS NOT NULL AND skipped=0) OR (score IS NULL AND makeup=1 AND skipped=1)));
CREATE UNIQUE INDEX UX_MarkVersion ON obs.Mark(enrollment,component,makeup,state) WHERE state<>'H';
CREATE TABLE obs.Grade(
 id int IDENTITY PRIMARY KEY, enrollment int NOT NULL REFERENCES obs.Attempt(enrollment), current_version bit NOT NULL,
 score decimal(5,2) NOT NULL CHECK(score BETWEEN 0 AND 100), letter varchar(2) NOT NULL, points decimal(3,2) NOT NULL,
 actor int NOT NULL REFERENCES dbo.Users(user_id), issued datetime2 NOT NULL DEFAULT SYSUTCDATETIME(),reason nvarchar(300));
CREATE UNIQUE INDEX UX_Grade ON obs.Grade(enrollment) WHERE current_version=1;
CREATE TABLE obs.Correction(
 id int IDENTITY PRIMARY KEY, mark_id int NOT NULL REFERENCES obs.Mark(id), proposed decimal(7,2) NOT NULL CHECK(proposed>=0),
 requested_by int NOT NULL REFERENCES dbo.Users(user_id), requested datetime2 NOT NULL DEFAULT SYSUTCDATETIME(), reason nvarchar(300) NOT NULL,
 approved bit, decided_by int REFERENCES dbo.Users(user_id), decided datetime2, reply nvarchar(300));
CREATE UNIQUE INDEX UX_Correction ON obs.Correction(mark_id) WHERE approved IS NULL;
CREATE TABLE obs.Award(
 member_id int PRIMARY KEY REFERENCES obs.Membership(id), term int NOT NULL REFERENCES dbo.Semesters(semester_id),
 actor int NOT NULL REFERENCES dbo.Users(user_id), issued datetime2 NOT NULL DEFAULT SYSUTCDATETIME(),
 snapshot nvarchar(max) NOT NULL CHECK(ISJSON(snapshot)=1));
CREATE TABLE obs.Document(
 id int IDENTITY PRIMARY KEY, member_id int NOT NULL REFERENCES obs.Membership(id),
 requested datetime2 NOT NULL DEFAULT SYSUTCDATETIME(), purpose nvarchar(150) NOT NULL, issued datetime2, rejected datetime2, refusal nvarchar(300),
 actor int REFERENCES dbo.Users(user_id), code char(32), snapshot nvarchar(max) CHECK(ISJSON(snapshot)=1));
CREATE UNIQUE INDEX UX_DocumentPending ON obs.Document(member_id) WHERE issued IS NULL AND rejected IS NULL;
CREATE UNIQUE INDEX UX_Document ON obs.Document(code) WHERE code IS NOT NULL;
CREATE TABLE obs.Band(
 scheme int NOT NULL REFERENCES dbo.Grading_Schemes(grading_scheme_id), minimum decimal(5,2) NOT NULL,letter varchar(2) NOT NULL,
 points decimal(3,2) NOT NULL, PRIMARY KEY(scheme,minimum), UNIQUE(scheme,letter));
INSERT dbo.Grading_Schemes(scheme_name,version_number,scheme_status) VALUES(N'OBS absolute',3,'Draft');
DECLARE @scheme int=SCOPE_IDENTITY();
INSERT obs.Band SELECT @scheme,v.* FROM (VALUES(90,'AA',4.0),(85,'BA',3.5),(80,'BB',3.0),(75,'CB',2.5),
 (70,'CC',2.0),(65,'DC',1.5),(60,'DD',1.0),(50,'FD',0.5),(0,'FF',0.0))v(m,l,p);
UPDATE dbo.Grading_Schemes SET scheme_status='Published' WHERE grading_scheme_id=@scheme;
END;
GO
IF NOT EXISTS(SELECT 1 FROM dbo.Schema_Migrations WHERE migration_id=5) INSERT dbo.Schema_Migrations(migration_id,migration_name) VALUES(5,'academic');
COMMIT;
GO
