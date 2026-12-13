-- Only for a fresh v3 demo. Seed dates follow the original five-year academic calendar.
USE TranscriptDB;
GO
SET XACT_ABORT ON;
IF EXISTS(SELECT 1 FROM dbo.Programs WHERE program_code='NOVA1') RETURN;
BEGIN TRAN;
DECLARE @lock int;
EXEC @lock=sys.sp_getapplock @Resource='obs.write',@LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=15000;
IF @lock<0 THROW 51219,'Demo installation busy.',1;
DECLARE @admin int=(SELECT user_id FROM dbo.Users WHERE username='admin'), @reg int=(SELECT user_id FROM dbo.Users WHERE username='registrar'),
 @scheme int=(SELECT scheme FROM obs.Band WHERE minimum=0),
 @ph varbinary(256)=CAST('PLACEHOLDER-set-with-usp_SetPasswordHash' AS varbinary(256));
IF @admin IS NULL OR @reg IS NULL THROW 51400,'Run the original fictional demonstration first.',1;
SELECT TOP(500) CONVERT(int,ROW_NUMBER() OVER(ORDER BY a.n,b.n,c.n)) n INTO #n
FROM (VALUES(0),(1),(2),(3),(4),(5),(6),(7),(8),(9)) a(n)
CROSS JOIN (VALUES(0),(1),(2),(3),(4),(5),(6),(7),(8),(9)) b(n)
CROSS JOIN (VALUES(0),(1),(2),(3),(4),(5),(6),(7),(8),(9)) c(n)
ORDER BY a.n,b.n,c.n;
INSERT dbo.Faculties(faculty_code,faculty_name) VALUES('NOVA',N'Faculty of Creative Sciences');
DECLARE @faculty int=SCOPE_IDENTITY();
INSERT dbo.Departments(department_code,department_name,faculty_id)
 SELECT CONCAT('NV',n),d,@faculty FROM (VALUES(1,'Digital Design'),(2,'Urban Studies'),(3,'Computational Arts')) x(n,d);
INSERT dbo.Programs(department_id,program_code,program_name,degree_level,required_credits)
 SELECT d.department_id,CONCAT('NOVA',n),title,'Bachelor',240 FROM
 (VALUES(1,'Interaction Design'),(2,'Sustainable Cities'),(3,'Creative Coding'),(4,'Visual Communication')) v(n,title)
 JOIN dbo.Departments d ON d.department_code=CONCAT('NV',1+(n-1)%3);
SELECT n,p.program_id,p.department_id INTO #program FROM #n JOIN dbo.Programs p ON p.program_code=CONCAT('NOVA',n);
SELECT ROW_NUMBER() OVER(ORDER BY start_date) idx,semester_id,start_date,end_date INTO #terms FROM dbo.Semesters
 WHERE term_name IN('Fall','Spring') AND start_date BETWEEN '20220901' AND '20270831';
IF (SELECT COUNT(*) FROM #terms)<>10 THROW 51401,'Expected ten regular terms.',1;
DECLARE @fall int=(SELECT semester_id FROM #terms WHERE idx=9);
INSERT obs.Room(building,room,kind,capacity) SELECT CONCAT('Campus ',1+(n-1)/10),CONCAT('R',100+n),
 CASE WHEN n%10=0 THEN 'Lab' WHEN n%9=0 THEN 'Hall' ELSE 'Classroom' END,80 FROM #n WHERE n<=40;
INSERT dbo.Users(username,email,password_hash,account_status)
 SELECT CONCAT('nova.',n),CONCAT('nova.',n,'@example.invalid'),@ph,'Active' FROM #n
 UNION ALL SELECT CONCAT('mentor.',n),CONCAT('mentor.',n,'@example.invalid'),@ph,'Active' FROM #n WHERE n<=40;
INSERT dbo.User_Roles(user_id,role_id)
 SELECT user_id,role_id FROM dbo.Users u JOIN dbo.Roles r ON r.role_name=CASE WHEN u.username LIKE 'nova.%' THEN 'Student' ELSE 'Instructor' END
 WHERE u.username LIKE 'nova.%' OR u.username LIKE 'mentor.%';
INSERT dbo.Instructors(user_id,department_id,first_name,last_name,academic_title)
 SELECT u.user_id,p.department_id,CHOOSE((k.n-1)%5+1,N'Güneş',N'Deniz',N'Eren',N'Kumru',N'Rüzgar'),CONCAT('Atlas ',k.n),'Dr.'
 FROM #n k JOIN dbo.Users u ON u.username=CONCAT('mentor.',k.n) JOIN #program p ON p.n=1+(k.n-1)/10;
INSERT dbo.Students(user_id,student_number,first_name,last_name,date_of_birth,program_id,admission_semester_id,academic_status)
 SELECT u.user_id,CONCAT('NV',100000+k.n),CHOOSE(1+(k.n-1)%8,N'Ada',N'Barış',N'Cem',N'Duru',N'Emre',N'Eylül',N'Lale',N'Bora'),
 CONCAT(CHOOSE(1+(k.n-1)%7,N'Kuzey',N'Yel',N'Gök',N'Ay',N'Su',N'Tuna',N'Bulut'),' ',k.n),DATEADD(day,k.n,'20030101'),
 p.program_id,t.semester_id,CASE WHEN k.n=7 THEN 'Suspended' ELSE 'Active' END
 FROM #n k JOIN dbo.Users u ON u.username=CONCAT('nova.',k.n) JOIN #program p ON p.n=1+(k.n-1)/125
 JOIN #terms t ON t.idx=CASE WHEN k.n<=6 THEN 1 ELSE 9 END;
SELECT p.n faculty_no,k.n,CONCAT('N',p.n,100+k.n) code,p.department_id,p.program_id,
 CONCAT(CHOOSE(p.n,'Design','Urban','Creative','Media'),' ',CHOOSE(1+(k.n-1)%11,'Studio','Methods','Research','Materials','Ethics','History','Practice','Systems','Culture','Technology','Seminar'),' ',1+(k.n-1)/11) title
 INTO #subjects FROM #program p CROSS JOIN #n k WHERE k.n<=44;
INSERT dbo.Courses(department_id,course_code,course_name,credits) SELECT department_id,code,title,6 FROM #subjects;
INSERT dbo.Catalog_Credits(course_id,local_credits,ects,verified_by)
 SELECT c.course_id,CASE WHEN k.n%5=0 THEN 2 WHEN k.n%3=0 THEN 4 ELSE 3 END,6,@admin FROM #subjects k JOIN dbo.Courses c ON c.course_code=k.code;
INSERT dbo.Intake_Plans(program_id,intake_year,created_by,published_at,published_by)
 SELECT p.program_id,y,@admin,DATEFROMPARTS(y,8,1),@admin FROM #program p CROSS JOIN (VALUES(2022),(2026))t(y);
INSERT dbo.Elective_Pools(plan_id,pool_name,minimum_ects)
 SELECT v.plan_id,'Studio electives',12 FROM dbo.Intake_Plans v JOIN #program p ON p.program_id=v.program_id;
INSERT dbo.Intake_Courses(plan_id,pool_id,course_id,recommended_term,course_name,local_credits,ects)
 SELECT v.plan_id,CASE WHEN k.n>38 THEN g.pool_id END,c.course_id,CASE WHEN k.n>38 THEN 8 ELSE 1+(k.n-1)/5 END,c.course_name,p.local_credits,p.ects
 FROM #subjects k JOIN dbo.Intake_Plans v ON v.program_id=k.program_id JOIN dbo.Elective_Pools g ON g.plan_id=v.plan_id
 JOIN dbo.Courses c ON c.course_code=CASE WHEN k.n=44 THEN 'N1144' ELSE k.code END JOIN dbo.Catalog_Credits p ON p.course_id=c.course_id;
INSERT obs.Membership(student,plan_id,admission,started,state)
 SELECT s.student_id,v.plan_id,t.semester_id,t.start_date,CASE WHEN s.academic_status='Suspended' THEN 'OnLeave' ELSE 'Active' END
 FROM dbo.Students s JOIN #program p ON s.program_id=p.program_id JOIN #terms t ON t.semester_id=s.admission_semester_id
 JOIN dbo.Intake_Plans v ON v.program_id=s.program_id AND v.intake_year=YEAR(t.start_date);
SELECT k.n,m.id mid,m.student,s.user_id INTO #people FROM #n k JOIN dbo.Users u ON u.username=CONCAT('nova.',k.n)
 JOIN dbo.Students s ON s.user_id=u.user_id JOIN obs.Membership m ON m.student=s.student_id;
INSERT obs.Advisor(member_id,teacher,since,actor,reason)
 SELECT a.mid,i.instructor_id,m.started,@reg,'Initial demo assignment' FROM #people a JOIN obs.Membership m ON m.id=a.mid
 JOIN dbo.Users u ON u.username=CONCAT('mentor.',1+(a.n-1)/13) JOIN dbo.Instructors i ON i.user_id=u.user_id WHERE a.n<>12;
INSERT obs.Calendar(term,phase,opens,closes)
 SELECT @fall,phase,CAST(lo AS datetime2),CAST(hi AS datetime2) FROM (VALUES
 ('Register','20260801','20261223'),('Change','20261201','20261223'),('Withdraw','20261223','20270104'),
 ('Final','20261201','20270116'),('Makeup','20261201','20270130'),('Issue','20261201','20270201'))w(phase,lo,hi);
-- 40 past sections, two parallel first-term sections per course, and a repeat.
SELECT k.*,c.course_id,t.idx,t.semester_id,t.start_date,t.end_date,
 CASE WHEN t.idx<9 THEN 'H' ELSE x.letter END section_code,1+(k.faculty_no-1)*10+(k.n-1)%10 staff_no
 INTO #offers FROM #subjects k JOIN dbo.Courses c ON c.course_code=k.code JOIN #terms t ON
 (t.idx=1+(k.n-1)/5 AND k.faculty_no=1 AND k.n<=40) OR (t.idx=9 AND k.n<=5)
 CROSS JOIN (VALUES('A'),('B'))x(letter) WHERE t.idx=9 OR x.letter='A';
INSERT dbo.Course_Offerings(course_id,semester_id,section_code,grading_scheme_id,credits_at_offering,capacity,registration_opens_at,registration_closes_at,offering_status)
 SELECT course_id,semester_id,section_code,@scheme,6,80,DATEADD(day,-20,start_date),CASE WHEN idx=9 THEN '20261223' ELSE DATEADD(day,5,start_date) END,'Planned' FROM #offers;
SELECT x.*,o.offering_id sid,i.instructor_id teacher,u.user_id actor,r.id room_id INTO #section
 FROM #offers x JOIN dbo.Course_Offerings o ON o.course_id=x.course_id AND o.semester_id=x.semester_id AND o.section_code=x.section_code
 JOIN dbo.Users u ON u.username=CONCAT('mentor.',x.staff_no) JOIN dbo.Instructors i ON i.user_id=u.user_id
 JOIN obs.Room r ON r.room=CONCAT('R',100+x.staff_no);
INSERT dbo.Attendance_Policies(offering_id,max_allowed_absences) SELECT sid,4 FROM #section;
INSERT dbo.Offering_Instructors(offering_id,instructor_id,teaching_role) SELECT sid,teacher,'Lecturer' FROM #section;
UPDATE o SET offering_status=CASE WHEN v.idx=9 THEN 'Open' ELSE 'Closed' END FROM dbo.Course_Offerings o JOIN #section v ON o.offering_id=v.sid;
INSERT obs.Booking(section_id,teacher,room_id,kind,dow,starts,ends)
 SELECT sid,teacher,room_id,'Theory',CASE WHEN n=2 AND idx=9 THEN 1 ELSE 1+(n-1)%5 END,
 CASE WHEN section_code='B' THEN '13:00' ELSE '09:00' END,CASE WHEN section_code='B' THEN '15:00' ELSE '11:00' END FROM #section;
INSERT obs.Component(section_id,title,kind,weight,maximum)
 SELECT sid,'Project','Project',100,100 FROM #section WHERE idx<9;
UPDATE z SET published=v.start_date FROM obs.Section z JOIN #section v ON z.id=v.sid WHERE v.idx<9;
INSERT dbo.Enrollments(student_id,offering_id,enrolled_at,enrollment_status)
 SELECT p.student,v.sid,v.start_date,'Registered' FROM #people p CROSS JOIN #section v
 WHERE (v.idx<9 AND ((p.n IN(1,2)) OR (p.n IN(3,4,5,6) AND v.n<=5)))
 OR (v.idx=9 AND v.faculty_no=1 AND v.n=1 AND v.section_code='A' AND p.n IN(5,8,9,10,11));
INSERT obs.Attempt(enrollment,member_id,joined) SELECT e.enrollment_id,p.mid,e.enrolled_at FROM dbo.Enrollments e
 JOIN #people p ON p.student=e.student_id JOIN #section v ON v.sid=e.offering_id;
INSERT obs.Meeting(booking,held_on)
 SELECT b.id,DATEADD(day,(b.dow-1-DATEDIFF(day,'19000101',s.start_date)%7+7)%7+7*k.n,s.start_date)
 FROM obs.Booking b JOIN #section s ON s.sid=b.section_id CROSS JOIN #n k
 WHERE (s.idx<9 AND k.n=1) OR (s.idx=9 AND s.n=1 AND s.faculty_no=1 AND s.section_code='A' AND k.n<=4);
INSERT obs.Attendance(meeting,enrollment,mark)
 SELECT t.meeting,t.enrollment,CASE WHEN p.n=9 AND ROW_NUMBER() OVER(PARTITION BY t.enrollment ORDER BY mt.held_on,t.meeting)%2=0 THEN 'Absent' ELSE 'Present' END
 FROM obs.Taught t JOIN obs.Meeting mt ON mt.id=t.meeting JOIN #people p ON p.mid=t.member_id;
INSERT obs.Mark(enrollment,component,makeup,score,actor,state,entered,released)
 SELECT e.enrollment_id,c.id,0,CASE WHEN p.n IN(4,5) AND s.n=1 THEN 40 WHEN p.n IN(2,3) THEN 95 ELSE 72 END,s.actor,'P',s.end_date,s.end_date
 FROM dbo.Enrollments e JOIN #section s ON e.offering_id=s.sid JOIN #people p ON p.student=e.student_id JOIN obs.Component c ON c.section_id=s.sid WHERE s.idx<9;
INSERT obs.Grade(enrollment,current_version,score,letter,points,actor,issued)
 SELECT v.enrollment,1,v.score,v.letter,v.points,s.actor,s.end_date FROM obs.Outcome v JOIN #section s ON s.sid=v.section_id WHERE s.idx<9;
UPDATE e SET enrollment_status='Completed' FROM dbo.Enrollments e JOIN #section s ON s.sid=e.offering_id WHERE s.idx<9;
UPDATE o SET offering_status='Finished' FROM dbo.Course_Offerings o JOIN #section s ON s.sid=o.offering_id WHERE s.idx<9;
DECLARE @mid int=(SELECT mid FROM #people WHERE n=1),@last int=(SELECT semester_id FROM #terms WHERE idx=8),@snapshot nvarchar(max);
IF NOT EXISTS(SELECT 1 FROM obs.Progress WHERE member_id=@mid AND eligible=1) THROW 51402,'Graduation scenario inconsistent.',1;
UPDATE obs.Advisor SET until='20260701' WHERE member_id=@mid;
UPDATE obs.Membership SET state='Graduated',ended='20260701',end_term=@last WHERE id=@mid;
UPDATE s SET academic_status='Graduated',graduation_semester_id=@last FROM dbo.Students s JOIN #people p ON s.student_id=p.student WHERE p.n=1;
EXEC obs.Snapshot @mid,@snapshot OUTPUT;
INSERT obs.Award(member_id,term,actor,issued,snapshot) VALUES(@mid,@last,@reg,'20260701',@snapshot);
COMMIT;
GO
