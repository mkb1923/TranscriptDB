USE TranscriptDB;
GO
SET XACT_ABORT ON;
BEGIN TRAN;
DECLARE @lock int;
EXEC @lock=sys.sp_getapplock @Resource=N'TranscriptDB.migrate',@LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=15000;
IF @lock<0 THROW 51000,'Migration lock unavailable.',1;
IF NOT EXISTS(SELECT 1 FROM dbo.Schema_Migrations WHERE migration_id=6) THROW 51001,'Missing predecessor.',1;
GO
CREATE OR ALTER TRIGGER dbo.trg_OBSSection ON dbo.Offering_Credits AFTER INSERT AS
BEGIN
 SET NOCOUNT ON;
 INSERT obs.Section(id) SELECT i.offering_id FROM inserted i JOIN dbo.Course_Offerings o ON i.offering_id=o.offering_id
 WHERE EXISTS(SELECT 1 FROM obs.Band b WHERE b.scheme=o.grading_scheme_id);
END;
GO
CREATE OR ALTER TRIGGER obs.GuardMember ON obs.Membership AFTER INSERT,UPDATE AS
BEGIN
 SET NOCOUNT ON;
 IF EXISTS(SELECT 1 FROM inserted i JOIN dbo.Intake_Plans p ON p.plan_id=i.plan_id
 JOIN dbo.Semesters s ON s.semester_id=i.admission JOIN dbo.Academic_Years y ON y.academic_year_id=s.academic_year_id
 WHERE p.published_at IS NULL OR p.intake_year<>YEAR(y.start_date) OR i.started<s.start_date OR
 (i.ended IS NULL AND i.state NOT IN('Active','Suspended','OnLeave')) OR
 EXISTS(SELECT 1 FROM obs.Membership m WITH(UPDLOCK,HOLDLOCK) WHERE m.student=i.student AND i.id<>m.id
 AND i.started<ISNULL(m.ended,'99991231') AND m.started<ISNULL(i.ended,'99991231')))
 THROW 51201,'Invalid membership or intake.',1;
 IF EXISTS(SELECT 1 FROM deleted d JOIN inserted i ON i.id=d.id WHERE d.ended IS NOT NULL OR i.student<>d.student
 OR i.started<>d.started OR i.plan_id<>d.plan_id OR i.admission<>d.admission)
 THROW 51201,'Historical membership.',1;
END;
GO
CREATE OR ALTER TRIGGER obs.GuardAdvisor ON obs.Advisor AFTER INSERT,UPDATE AS
BEGIN
 IF EXISTS(SELECT 1 FROM inserted i JOIN obs.Advisor a WITH(UPDLOCK,HOLDLOCK) ON i.member_id=a.member_id AND i.id<>a.id
 AND i.since<ISNULL(a.until,'99991231') AND a.since<ISNULL(i.until,'99991231'))
 THROW 51202,'Overlapping advisors.',1;
END;
GO
CREATE OR ALTER TRIGGER dbo.trg_OBSOffering ON dbo.Course_Offerings AFTER UPDATE AS
BEGIN
 IF EXISTS(SELECT 1 FROM inserted i JOIN obs.Section z ON z.id=i.offering_id
 WHERE (i.offering_status IN('Finished','Cancelled') AND (EXISTS(SELECT 1 FROM dbo.Enrollments e WHERE e.offering_id=z.id AND e.enrollment_status='Registered')
 OR EXISTS(SELECT 1 FROM obs.Seats h WHERE h.section_id=z.id AND h.reserved=1)))
 OR (i.offering_status='Open' AND (i.capacity IS NULL OR NOT EXISTS(SELECT 1 FROM dbo.Offering_Instructors t WHERE t.offering_id=z.id)))
 OR i.capacity<(SELECT COUNT(*) FROM obs.Seats h WHERE h.section_id=z.id)
 OR EXISTS(SELECT 1 FROM obs.Booking b JOIN obs.Room r ON b.room_id=r.id WHERE b.section_id=z.id AND r.kind<>'Online' AND i.capacity>r.capacity))
 THROW 51203,'Unresolved roster or invalid capacity.',1;
END;
GO
CREATE OR ALTER TRIGGER dbo.trg_OBSInstructor ON dbo.Offering_Instructors AFTER INSERT,UPDATE AS
BEGIN
 IF EXISTS(SELECT 1 FROM inserted i JOIN obs.Overlaps c ON c.section_id=i.offering_id WHERE c.same_teacher=1)
 THROW 51204,'Instructor conflict.',1;
END;
GO
CREATE OR ALTER TRIGGER dbo.trg_OBSLegacyEnrollment ON dbo.Enrollments AFTER INSERT,UPDATE AS
BEGIN
 IF ISNULL(APPLOCK_MODE('public','obs.write','Transaction'),'')<>'Exclusive' AND EXISTS(
 SELECT 1 FROM inserted i WHERE EXISTS(SELECT 1 FROM obs.Section s WHERE s.id=i.offering_id) OR
 (i.enrollment_status='Registered' AND EXISTS(SELECT 1 FROM obs.Membership m WHERE m.student=i.student_id)))
 THROW 51205,'Use the semester basket.',1;
END;
GO
CREATE OR ALTER TRIGGER dbo.trg_OBSStudent ON dbo.Students AFTER UPDATE AS
BEGIN
 IF ISNULL(APPLOCK_MODE('public','obs.write','Transaction'),'')<>'Exclusive' AND EXISTS(
 SELECT 1 FROM inserted i JOIN deleted d ON d.student_id=i.student_id JOIN obs.Membership m ON m.student=i.student_id
 WHERE i.academic_status<>d.academic_status OR i.program_id<>d.program_id OR i.admission_semester_id<>d.admission_semester_id)
 THROW 51201,'Use membership history.',1;
END;
GO
CREATE OR ALTER TRIGGER obs.GuardAttempt ON obs.Attempt AFTER INSERT,UPDATE AS
BEGIN
 IF EXISTS(SELECT 1 FROM inserted i JOIN obs.Membership m ON i.member_id=m.id JOIN dbo.Enrollments e ON i.enrollment=e.enrollment_id
 JOIN dbo.Course_Offerings o ON o.offering_id=e.offering_id JOIN dbo.Semesters t ON t.semester_id=o.semester_id
 WHERE m.student<>e.student_id OR m.started>t.end_date OR i.joined<m.started OR (m.ended IS NOT NULL AND i.joined>=m.ended)
 OR NOT EXISTS(SELECT 1 FROM obs.Section z WHERE z.id=o.offering_id))
 THROW 51201,'Attempt outside membership.',1;
END;
GO
CREATE OR ALTER TRIGGER obs.GuardAward ON obs.Award AFTER UPDATE,DELETE AS
BEGIN
 IF EXISTS(SELECT 1 FROM deleted) THROW 51206,'Award frozen.',1;
END;
GO
CREATE OR ALTER TRIGGER obs.GuardDocument ON obs.Document AFTER UPDATE,DELETE AS
BEGIN
 IF EXISTS(SELECT 1 FROM deleted WHERE issued IS NOT NULL OR rejected IS NOT NULL) THROW 51206,'Document frozen.',1;
END;
GO
CREATE OR ALTER TRIGGER obs.GuardPlan ON obs.Component AFTER INSERT,UPDATE,DELETE AS
BEGIN
 IF EXISTS(SELECT 1 FROM obs.Section WHERE published IS NOT NULL AND id IN
 (SELECT section_id FROM inserted UNION SELECT section_id FROM deleted)) THROW 51207,'Published assessment plan.',1;
END;
GO
CREATE OR ALTER TRIGGER obs.GuardBookings ON obs.Booking AFTER INSERT,UPDATE AS
BEGIN
 IF EXISTS(SELECT 1 FROM inserted i JOIN obs.Sections s ON i.section_id=s.id JOIN obs.Room r ON r.id=i.room_id
 WHERE (r.kind<>'Online' AND (s.capacity IS NULL OR r.capacity<s.capacity)) OR (i.kind='Lab' AND r.kind NOT IN('Lab','Online')))
 THROW 51203,'Room type or capacity.',1;
 IF EXISTS(SELECT 1 FROM inserted i JOIN obs.Overlaps v ON i.id=v.booking
 WHERE v.same_teacher=1 OR v.same_room=1 OR (v.exam=1 AND (v.section_id=v.other_section OR EXISTS(
 SELECT 1 FROM obs.Seats a JOIN obs.Seats b ON b.student=a.student WHERE a.section_id=v.section_id AND b.section_id=v.other_section))))
 THROW 51204,'Booking conflict.',1;
END;
GO
CREATE OR ALTER TRIGGER dbo.trg_Enrollments_Guard ON dbo.Enrollments AFTER INSERT, UPDATE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM inserted i JOIN dbo.Course_Offerings o ON o.offering_id = i.offering_id
               JOIN dbo.Enrollments e ON e.student_id = i.student_id AND e.enrollment_id <> i.enrollment_id
               JOIN dbo.Course_Offerings o2 ON o2.offering_id = e.offering_id
               WHERE i.enrollment_status <> 'Dropped' AND e.enrollment_status <> 'Dropped'
                 AND o2.course_id = o.course_id AND o2.semester_id = o.semester_id)
    BEGIN IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION; THROW 50308, 'A9: one non-Dropped enrollment per student, course and semester.', 1; END
    IF EXISTS (SELECT 1 FROM inserted i LEFT JOIN deleted d ON d.enrollment_id = i.enrollment_id
               WHERE (d.enrollment_id IS NULL AND i.enrollment_status <> 'Registered')
                  OR (d.enrollment_id IS NOT NULL AND (i.student_id <> d.student_id OR i.offering_id <> d.offering_id))
                  OR (d.enrollment_id IS NOT NULL AND d.enrollment_status <> i.enrollment_status
                      AND NOT ( (d.enrollment_status = 'Registered' AND i.enrollment_status IN ('Dropped','Withdrawn','Completed'))
                             OR (d.enrollment_status = 'Dropped' AND i.enrollment_status = 'Registered') )))
    BEGIN IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION; THROW 50309, 'Illegal enrollment status transition or key change.', 1; END
    IF EXISTS (SELECT 1 FROM inserted i WHERE i.enrollment_status = 'Completed' AND NOT EXISTS (SELECT 1 FROM obs.Grade g WHERE g.enrollment=i.enrollment_id AND g.current_version=1)
               AND NOT EXISTS (SELECT 1 FROM dbo.Final_Grades f WHERE f.enrollment_id = i.enrollment_id AND f.is_current = 1))
    BEGIN IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION; THROW 50310, 'A Completed enrollment needs exactly one current final grade.', 1; END
END;
GO
CREATE OR ALTER VIEW obs.Advisees AS
SELECT a.member_id,a.id assignment,i.user_id teacher,a.teacher instructor FROM obs.Advisor a JOIN dbo.Instructors i ON i.instructor_id=a.teacher
JOIN obs.Membership m ON m.id=a.member_id WHERE a.since<=SYSUTCDATETIME() AND (a.until IS NULL OR a.until>SYSUTCDATETIME()) AND m.ended IS NULL;
GO
CREATE OR ALTER VIEW obs.BasketOptions AS
SELECT m.id member_id,s.id section_id,s.term,s.course,s.ects,s.code,s.title,s.section,s.credits,s.opens,s.closes,s.change_start,s.change_end,
 s.capacity-(SELECT COUNT(*) FROM obs.Seats q WHERE q.section_id=s.id) seats,
 CASE WHEN EXISTS(SELECT 1 FROM obs.RecordAt(m.id,'99991231') r WHERE r.course=s.course) THEN 1 ELSE 0 END repeated,
 CASE WHEN m.ended IS NOT NULL OR m.state<>'Active' OR m.started>s.finishes OR s.is_active=0 OR s.course_active=0 OR s.state<>'Open' THEN 'Inactive'
 WHEN EXISTS(SELECT 1 FROM dbo.Course_Prerequisites pre WHERE pre.course_id=s.course AND NOT EXISTS(
 SELECT 1 FROM obs.RecordAt(m.id,'99991231') r WHERE r.course=pre.prerequisite_course_id AND r.passed=1 AND r.begins<s.begins AND EXISTS(SELECT 1 FROM dbo.Semesters done WHERE done.semester_id=r.term AND done.end_date<CAST(DATEADD(hour,3,SYSUTCDATETIME()) AS date)))) THEN 'Prerequisite'
 WHEN k.recommended_term>lv.level_no AND (ISNULL(l.cgpa,0)<3 OR EXISTS(
 SELECT 1 FROM dbo.Intake_Courses c WHERE c.plan_id=m.plan_id AND c.pool_id IS NULL AND c.recommended_term<lv.level_no
 AND EXISTS(SELECT 1 FROM obs.RecordAt(m.id,'99991231') r WHERE r.course=c.course_id AND r.state='Completed')
 AND NOT EXISTS(SELECT 1 FROM obs.RecordAt(m.id,'99991231') r WHERE r.course=c.course_id AND r.passed=1))) THEN 'Advanced'
 ELSE 'OK' END eligibility
FROM obs.Membership m JOIN dbo.Semesters adm ON adm.semester_id=m.admission
JOIN (SELECT plan_id,course_id,MIN(recommended_term) recommended_term FROM dbo.Intake_Courses GROUP BY plan_id,course_id)k ON k.plan_id=m.plan_id
JOIN obs.Sections s ON k.course_id=s.course JOIN obs.LoadLimits l ON l.member_id=m.id
CROSS APPLY(SELECT 1+COUNT(*) level_no FROM dbo.Semesters t WHERE t.start_date>=adm.start_date AND t.start_date<s.begins AND t.term_name<>'Summer') lv;
GO
CREATE OR ALTER FUNCTION obs.PoolStatus(@member int)
RETURNS @out TABLE(pool_id int,pool_name nvarchar(100),minimum_ects decimal(5,1),earned decimal(6,1))
AS
BEGIN
 -- Explore alternative assignments only for shared electives. Collapse equal capped totals after each course.
 DECLARE @choices TABLE(course int,pool int,ects decimal(4,1));
 INSERT @choices SELECT e.course,c.pool_id,e.ects FROM obs.Earned e JOIN obs.Membership m ON m.id=e.member_id
 JOIN dbo.Intake_Courses c ON m.plan_id=c.plan_id AND c.course_id=e.course WHERE m.id=@member AND c.pool_id IS NOT NULL;
 INSERT @out SELECT p.pool_id,p.pool_name,p.minimum_ects,0 FROM dbo.Elective_Pools p JOIN obs.Membership m ON p.plan_id=m.plan_id WHERE m.id=@member;
 DECLARE @states TABLE(totals nvarchar(max)); DECLARE @next TABLE(totals nvarchar(max));
 INSERT @states VALUES(N'{}');
 DECLARE @course int=0,@winner nvarchar(max);
 WHILE EXISTS(SELECT 1 FROM @choices WHERE course>@course)
 BEGIN
  SELECT @course=MIN(course) FROM @choices WHERE course>@course;
  DELETE @next;
  INSERT @next SELECT DISTINCT JSON_MODIFY(s.totals,q.path,CASE WHEN v.val>p.minimum_ects THEN p.minimum_ects ELSE v.val END)
  FROM @states s CROSS JOIN @choices c JOIN @out p ON p.pool_id=c.pool
  CROSS APPLY(SELECT CONCAT('$.p',c.pool) path)q
  CROSS APPLY(SELECT ISNULL(CONVERT(decimal(6,1),JSON_VALUE(s.totals,q.path)),0)+c.ects val)v WHERE c.course=@course;
  DELETE @states;
  INSERT @states SELECT totals FROM @next;
 END;
 SELECT TOP(1) @winner=s.totals FROM @states s CROSS JOIN @out p
 GROUP BY s.totals ORDER BY SUM(ISNULL(CONVERT(decimal(6,1),JSON_VALUE(s.totals,CONCAT('$.p',p.pool_id))),0)) DESC,s.totals;
 UPDATE @out SET earned=ISNULL(CONVERT(decimal(6,1),JSON_VALUE(@winner,CONCAT('$.p',pool_id))),0);
 RETURN;
END;
GO
CREATE OR ALTER VIEW obs.Progress AS
SELECT m.id member_id,m.state,r.cgpa,ISNULL(e.ects,0) ects,c.required_missing,p.pool_missing,x.ongoing,h.pending,
 CASE WHEN m.state='Active' AND r.cgpa>=2 AND e.ects>=240 AND c.required_missing+p.pool_missing+x.ongoing+h.pending=0 THEN 1 ELSE 0 END eligible
FROM obs.Membership m
OUTER APPLY(SELECT MAX(cgpa) cgpa FROM obs.RecordAt(m.id,'99991231')) r
OUTER APPLY(SELECT SUM(ects) ects FROM obs.Earned WHERE member_id=m.id)e
CROSS APPLY(SELECT COUNT(*) required_missing FROM dbo.Intake_Courses i WHERE i.plan_id=m.plan_id AND i.pool_id IS NULL
 AND NOT EXISTS(SELECT 1 FROM obs.Earned a WHERE a.member_id=m.id AND a.course=i.course_id))c
CROSS APPLY(SELECT COUNT(*) pool_missing FROM obs.PoolStatus(m.id) WHERE earned<minimum_ects)p
CROSS APPLY(SELECT COUNT(*) ongoing FROM obs.Attempt a JOIN dbo.Enrollments en ON a.enrollment=enrollment_id WHERE a.member_id=m.id AND en.enrollment_status='Registered')x
CROSS APPLY(SELECT COUNT(*) pending FROM obs.Correction b JOIN obs.Mark k ON k.id=b.mark_id JOIN obs.Attempt a ON a.enrollment=k.enrollment
 WHERE a.member_id=m.id AND b.approved IS NULL)h;
GO
IF NOT EXISTS(SELECT 1 FROM dbo.Schema_Migrations WHERE migration_id=7) INSERT dbo.Schema_Migrations(migration_id,migration_name) VALUES(7,'integrity');
COMMIT;
GO
