/* 12_v2_demo_data.sql - realistic, internally consistent demo university (all people are fictional).
   ONLY for an EMPTY v2 database (fresh install: 00-07, 08b, 10, 11, then this file). It refuses to run if any
   course or student already exists, so it can never mix with real data.
   - 3 faculties, 5 departments, 2 bachelor programs (240 ECTS, 40 courses x 6 ECTS, 8-semester curricula)
   - 31 students in 5 cohorts (2022-2026), 11 instructors, 2 registrars, 1 administrator
   - 8 completed semesters (Fall 2022 - Spring 2026): every grade is a Midterm 40% + Final 60% pair whose weighted
     total equals the final score exactly; failed courses are retaken one year later (repeat policy LATEST)
   - current semester Fall 2026: weekly timetable, sessions up to today with attendance, quiz/midterm scores, exam calendar
   - next semester Spring 2027: offerings open for course selection (window relative to the install date)
   - workflows run through the real procedures: graduations (requirements checked), registration requests and
     decisions, a grade-correction request, official transcript requests, one suspension.
   Passwords are placeholders; the installer sets them (the plaintext is never stored). */
USE TranscriptDB;
GO
SET QUOTED_IDENTIFIER ON; SET NOCOUNT ON; SET XACT_ABORT ON;
GO
IF EXISTS (SELECT 1 FROM dbo.Courses) OR EXISTS (SELECT 1 FROM dbo.Students)
    THROW 50999, '12_v2_demo_data.sql runs only on an empty database (courses or students already exist). Nothing was changed.', 1;
GO
/* demo seed is not a user action: no audit rows, no notifications for history */
DISABLE TRIGGER dbo.trg_Audit_Enrollments ON dbo.Enrollments;
DISABLE TRIGGER dbo.trg_Audit_Course_Offerings ON dbo.Course_Offerings;
DISABLE TRIGGER dbo.trg_Audit_Users ON dbo.Users;
DISABLE TRIGGER dbo.trg_Audit_User_Roles ON dbo.User_Roles;
DISABLE TRIGGER dbo.trg_Audit_Students ON dbo.Students;
DISABLE TRIGGER dbo.trg_Notify_FinalGrade ON dbo.Final_Grades;
DISABLE TRIGGER dbo.trg_Notify_Score ON dbo.Assessment_Results;
DISABLE TRIGGER dbo.trg_Notify_Attendance ON dbo.Attendance_Records;
GO
/* ---------------- calendar ---------------- */
INSERT dbo.Academic_Years(year_label, start_date, end_date) VALUES
 ('2022-2023','2022-09-01','2023-08-31'), ('2023-2024','2023-09-01','2024-08-31'), ('2024-2025','2024-09-01','2025-08-31'),
 ('2025-2026','2025-09-01','2026-08-31'), ('2026-2027','2026-09-01','2027-08-31');
INSERT dbo.Semesters(academic_year_id, term_name, start_date, end_date, is_active)
SELECT y.academic_year_id, v.term, v.s, v.e, v.act FROM (VALUES
 ('2022-2023','Fall','2022-09-19','2023-01-13',0), ('2022-2023','Spring','2023-02-13','2023-06-09',0),
 ('2023-2024','Fall','2023-09-18','2024-01-12',0), ('2023-2024','Spring','2024-02-12','2024-06-14',0),
 ('2024-2025','Fall','2024-09-16','2025-01-10',0), ('2024-2025','Spring','2025-02-10','2025-06-13',0),
 ('2025-2026','Fall','2025-09-15','2026-01-09',0), ('2025-2026','Spring','2026-02-09','2026-06-12',0),
 ('2026-2027','Fall','2026-09-21','2027-01-15',1), ('2026-2027','Spring','2027-02-08','2027-06-11',1)) v(yl, term, s, e, act)
JOIN dbo.Academic_Years y ON y.year_label = v.yl;

/* ---------------- organisation ---------------- */
INSERT dbo.Faculties(faculty_code, faculty_name) VALUES
 ('ENG', N'Faculty of Engineering'), ('SCI', N'Faculty of Science'), ('SFL', N'School of Foreign Languages');
INSERT dbo.Departments(department_code, department_name, faculty_id)
SELECT v.c, v.n, f.faculty_id FROM (VALUES
 ('CME', N'Computer Engineering', 'ENG'), ('EEE', N'Electrical and Electronics Engineering', 'ENG'),
 ('MATH', N'Mathematics', 'SCI'), ('PHYS', N'Physics', 'SCI'), ('YDL', N'Modern Languages', 'SFL')) v(c, n, f)
JOIN dbo.Faculties f ON f.faculty_code = v.f;
INSERT dbo.Programs(department_id, program_code, program_name, degree_level, required_credits)
SELECT d.department_id, v.pc, v.pn, 'Bachelor', 240.0 FROM (VALUES
 ('CME', 'CME-BSC', N'B.Sc. Computer Engineering'), ('EEE', 'EEE-BSC', N'B.Sc. Electrical and Electronics Engineering')) v(d, pc, pn)
JOIN dbo.Departments d ON d.department_code = v.d;

/* ---------------- courses and curricula: (code, name, dept, CME plan semester, EEE plan semester, category, weekday) ---------------- */
CREATE TABLE #c (code VARCHAR(12) PRIMARY KEY, name NVARCHAR(150), dept VARCHAR(10), cme TINYINT NULL, eee TINYINT NULL, cat CHAR(1), dow TINYINT);
INSERT #c VALUES
 ('COME101',N'Programming I','CME',1,1,'R',1), ('MATH101',N'Calculus I','MATH',1,1,'R',2), ('PHYS101',N'Physics I','PHYS',1,1,'R',3),
 ('ENG101',N'Academic English I','YDL',1,1,'R',4), ('COME103',N'Introduction to Computer Engineering','CME',1,NULL,'R',5),
 ('EEE101',N'Introduction to Electrical Engineering','EEE',NULL,1,'R',5),
 ('COME102',N'Programming II','CME',2,NULL,'R',1), ('MATH102',N'Calculus II','MATH',2,2,'R',2), ('PHYS102',N'Physics II','PHYS',2,2,'R',3),
 ('ENG102',N'Academic English II','YDL',2,2,'R',4), ('COME104',N'Discrete Mathematics','CME',2,NULL,'R',5),
 ('EEE102',N'Circuit Theory I','EEE',NULL,2,'R',1), ('EEE104',N'Computer-Aided Design','EEE',NULL,2,'R',5),
 ('COME201',N'Data Structures','CME',3,NULL,'R',1), ('MATH201',N'Linear Algebra','MATH',3,3,'R',2), ('COME203',N'Digital Logic Design','CME',3,NULL,'R',3),
 ('COME205',N'Object-Oriented Programming','CME',3,NULL,'R',4), ('MATH203',N'Probability and Statistics','MATH',3,3,'R',5),
 ('EEE201',N'Circuit Theory II','EEE',NULL,3,'R',1), ('EEE203',N'Digital Electronics','EEE',NULL,3,'R',3), ('EEE205',N'Electronic Materials','EEE',NULL,3,'R',4),
 ('COME202',N'Algorithms','CME',4,NULL,'R',1), ('COME204',N'Computer Organization','CME',4,NULL,'R',2), ('COME206',N'Database Systems','CME',4,NULL,'R',3),
 ('MATH202',N'Differential Equations','MATH',4,4,'R',4), ('COME208',N'Software Engineering','CME',4,NULL,'R',5),
 ('EEE202',N'Electronics I','EEE',NULL,4,'R',1), ('EEE204',N'Signals and Systems','EEE',NULL,4,'R',2), ('EEE206',N'Electromagnetic Fields','EEE',NULL,4,'R',3),
 ('EEE208',N'Measurement and Instrumentation','EEE',NULL,4,'R',5),
 ('COME301',N'Operating Systems','CME',5,NULL,'R',1), ('COME303',N'Computer Networks','CME',5,NULL,'R',2), ('COME305',N'Theory of Computation','CME',5,NULL,'R',3),
 ('COME307',N'Web Programming','CME',5,NULL,'R',4), ('COME309',N'Numerical Methods','CME',5,5,'R',5),
 ('EEE301',N'Electronics II','EEE',NULL,5,'R',1), ('EEE303',N'Control Systems','EEE',NULL,5,'R',2), ('EEE305',N'Electrical Machines I','EEE',NULL,5,'R',3),
 ('EEE307',N'Microprocessors','EEE',NULL,5,'R',4),
 ('COME302',N'Artificial Intelligence','CME',6,NULL,'R',1), ('COME304',N'Compiler Design','CME',6,NULL,'R',2), ('COME306',N'Information Security','CME',6,NULL,'R',3),
 ('COME308',N'Mobile Application Development','CME',6,NULL,'R',4), ('COME310',N'Embedded Systems','CME',6,NULL,'R',5),
 ('EEE302',N'Communication Systems','EEE',NULL,6,'R',1), ('EEE304',N'Power Systems','EEE',NULL,6,'R',2), ('EEE306',N'Digital Signal Processing','EEE',NULL,6,'R',3),
 ('EEE308',N'Electrical Machines II','EEE',NULL,6,'R',4), ('EEE310',N'Power Electronics','EEE',NULL,6,'R',5),
 ('COME401',N'Senior Design Project I','CME',7,NULL,'R',1), ('COME403',N'Machine Learning','CME',7,NULL,'R',2), ('COME405',N'Distributed Systems','CME',7,NULL,'R',3),
 ('COME407',N'Cloud Computing','CME',7,NULL,'E',4), ('COME409',N'Computer Graphics','CME',7,NULL,'E',5),
 ('EEE401',N'Senior Project I','EEE',NULL,7,'R',1), ('EEE403',N'Antennas and Propagation','EEE',NULL,7,'R',2), ('EEE405',N'Renewable Energy Systems','EEE',NULL,7,'E',3),
 ('EEE407',N'VLSI Design','EEE',NULL,7,'E',4), ('EEE409',N'Wireless Networks','EEE',NULL,7,'E',5),
 ('COME402',N'Senior Design Project II','CME',8,NULL,'R',1), ('COME404',N'Deep Learning','CME',8,NULL,'E',2), ('COME406',N'Big Data Analytics','CME',8,NULL,'E',3),
 ('COME408',N'Human-Computer Interaction','CME',8,NULL,'E',4), ('COME410',N'Professional Ethics in Computing','CME',8,NULL,'R',5),
 ('EEE402',N'Senior Project II','EEE',NULL,8,'R',1), ('EEE404',N'Robotics','EEE',NULL,8,'E',2), ('EEE406',N'Smart Grids','EEE',NULL,8,'E',3),
 ('EEE408',N'Optoelectronics','EEE',NULL,8,'E',4), ('EEE410',N'Engineering Economics','EEE',NULL,8,'R',5);
INSERT dbo.Courses(department_id, course_code, course_name, credits)
SELECT d.department_id, c.code, c.name, 6.0 FROM #c c JOIN dbo.Departments d ON d.department_code = c.dept;
INSERT dbo.Program_Courses(program_id, course_id, plan_semester, course_category)
SELECT p.program_id, co.course_id, x.k, CASE c.cat WHEN 'E' THEN 'Elective' ELSE 'Required' END
FROM #c c JOIN dbo.Courses co ON co.course_code = c.code
CROSS APPLY (VALUES ('CME-BSC', c.cme), ('EEE-BSC', c.eee)) x(pc, k)
JOIN dbo.Programs p ON p.program_code = x.pc WHERE x.k IS NOT NULL;
INSERT dbo.Course_Prerequisites(course_id, prerequisite_course_id)
SELECT a.course_id, b.course_id FROM (VALUES
 ('COME102','COME101'), ('COME201','COME102'), ('COME202','COME201'), ('COME205','COME102'), ('COME206','COME201'),
 ('COME301','COME201'), ('COME302','COME202'), ('COME304','COME305'), ('COME402','COME401'), ('COME403','MATH203'),
 ('COME404','COME403'), ('MATH102','MATH101'), ('MATH202','MATH102'), ('PHYS102','PHYS101'), ('ENG102','ENG101'),
 ('EEE102','MATH101'), ('EEE201','EEE102'), ('EEE202','EEE201'), ('EEE301','EEE202'), ('EEE306','EEE204'),
 ('EEE308','EEE305'), ('EEE402','EEE401')) v(c, p)
JOIN dbo.Courses a ON a.course_code = v.c JOIN dbo.Courses b ON b.course_code = v.p;

/* ---------------- accounts (placeholder verifiers) ---------------- */
DECLARE @ph VARBINARY(256) = CAST('PLACEHOLDER-set-with-usp_SetPasswordHash' AS VARBINARY(256));
CREATE TABLE #staff (un NVARCHAR(50), email NVARCHAR(255), role NVARCHAR(50), dept VARCHAR(10) NULL, fn NVARCHAR(100) NULL, ln NVARCHAR(100) NULL, title NVARCHAR(50) NULL);
INSERT #staff VALUES
 (N'admin', N'admin@demo-university.edu', N'Administrator', NULL, NULL, NULL, NULL),
 (N'registrar', N'registrar@demo-university.edu', N'Registrar', NULL, NULL, NULL, NULL),
 (N'registrar2', N'registrar2@demo-university.edu', N'Registrar', NULL, NULL, NULL, NULL),
 (N'akara', N'aylin.kara@demo-university.edu', N'Instructor', 'CME', N'Aylin', N'Kara', N'Prof. Dr.'),
 (N'esahin', N'emre.sahin@demo-university.edu', N'Instructor', 'CME', N'Emre', N'Şahin', N'Doç. Dr.'),
 (N'zkoc', N'zeynep.koc@demo-university.edu', N'Instructor', 'CME', N'Zeynep', N'Koç', N'Dr. Öğr. Üyesi'),
 (N'cozturk', N'can.ozturk@demo-university.edu', N'Instructor', 'CME', N'Can', N'Öztürk', N'Dr. Öğr. Üyesi'),
 (N'hyilmaz', N'hakan.yilmaz@demo-university.edu', N'Instructor', 'EEE', N'Hakan', N'Yılmaz', N'Prof. Dr.'),
 (N'eaksoy', N'elif.aksoy@demo-university.edu', N'Instructor', 'EEE', N'Elif', N'Aksoy', N'Doç. Dr.'),
 (N'mtekin', N'murat.tekin@demo-university.edu', N'Instructor', 'EEE', N'Murat', N'Tekin', N'Dr. Öğr. Üyesi'),
 (N'bdemir', N'berk.demir@demo-university.edu', N'Instructor', 'MATH', N'Berk', N'Demir', N'Doç. Dr.'),
 (N'sgunes', N'selin.gunes@demo-university.edu', N'Instructor', 'MATH', N'Selin', N'Güneş', N'Dr. Öğr. Üyesi'),
 (N'ocetin', N'okan.cetin@demo-university.edu', N'Instructor', 'PHYS', N'Okan', N'Çetin', N'Dr. Öğr. Üyesi'),
 (N'darslan', N'deniz.arslan@demo-university.edu', N'Instructor', 'YDL', N'Deniz', N'Arslan', N'Öğr. Gör.');
INSERT dbo.Users(username, email, password_hash, account_status) SELECT un, email, @ph, 'Active' FROM #staff;
INSERT dbo.User_Roles(user_id, role_id) SELECT u.user_id, r.role_id FROM #staff s JOIN dbo.Users u ON u.username = s.un JOIN dbo.Roles r ON r.role_name = s.role;
INSERT dbo.Instructors(user_id, department_id, first_name, last_name, academic_title)
SELECT u.user_id, d.department_id, s.fn, s.ln, s.title FROM #staff s JOIN dbo.Users u ON u.username = s.un JOIN dbo.Departments d ON d.department_code = s.dept
WHERE s.role = N'Instructor';

/* students: (username, first, last, program, admission term index 1=Fall 2022 .. 9=Fall 2026, ability, last term index or NULL, seq) */
CREATE TABLE #s (un NVARCHAR(50), fn NVARCHAR(100), ln NVARCHAR(100), prog VARCHAR(10), adm INT, ability INT, stop_t INT NULL, seq INT, dob DATE);
INSERT #s VALUES
 (N'elif.yildirim',N'Elif',N'Yıldırım','CME-BSC',1,90,8,1,'2004-03-12'), (N'burak.sen',N'Burak',N'Şen','CME-BSC',1,82,8,2,'2004-07-02'),
 (N'kaan.aydogan',N'Kaan',N'Aydoğan','CME-BSC',1,64,NULL,3,'2003-11-21'), (N'zeynep.ates',N'Zeynep',N'Ateş','EEE-BSC',1,85,8,1,'2004-01-30'),
 (N'onur.kilic',N'Onur',N'Kılıç','EEE-BSC',1,70,NULL,2,'2004-05-17'),
 (N'mehmet.ozturk',N'Mehmet',N'Öztürk','CME-BSC',3,76,NULL,1,'2005-02-08'), (N'ayse.yildiz',N'Ayşe',N'Yıldız','CME-BSC',3,88,NULL,2,'2005-06-23'),
 (N'cem.arslan',N'Cem',N'Arslan','CME-BSC',3,61,NULL,3,'2005-09-14'), (N'deniz.polat',N'Deniz',N'Polat','CME-BSC',3,72,NULL,4,'2005-04-03'),
 (N'fatma.celik',N'Fatma',N'Çelik','EEE-BSC',3,67,NULL,1,'2005-12-01'), (N'gokhan.aydin',N'Gökhan',N'Aydın','EEE-BSC',3,79,NULL,2,'2005-08-19'),
 (N'selin.kaya',N'Selin',N'Kaya','CME-BSC',5,84,NULL,1,'2006-01-11'), (N'emre.dogan',N'Emre',N'Doğan','CME-BSC',5,58,NULL,2,'2006-03-27'),
 (N'merve.sahin',N'Merve',N'Şahin','CME-BSC',5,91,NULL,3,'2006-10-05'), (N'baris.koc',N'Barış',N'Koç','CME-BSC',5,73,NULL,4,'2006-06-16'),
 (N'ece.aksoy',N'Ece',N'Aksoy','CME-BSC',5,66,8,5,'2006-02-22'), (N'yusuf.kurt',N'Yusuf',N'Kurt','EEE-BSC',5,75,NULL,1,'2006-07-30'),
 (N'irem.bulut',N'İrem',N'Bulut','EEE-BSC',5,81,NULL,2,'2006-11-09'),
 (N'ahmet.cakir',N'Ahmet',N'Çakır','CME-BSC',7,69,NULL,1,'2007-04-18'), (N'zehra.ozdemir',N'Zehra',N'Özdemir','CME-BSC',7,87,NULL,2,'2007-01-25'),
 (N'can.erdem',N'Can',N'Erdem','CME-BSC',7,77,NULL,3,'2007-08-07'), (N'buse.yalcin',N'Buse',N'Yalçın','CME-BSC',7,62,NULL,4,'2007-05-29'),
 (N'mert.tunc',N'Mert',N'Tunç','CME-BSC',7,80,NULL,5,'2007-03-13'), (N'furkan.aslan',N'Furkan',N'Aslan','EEE-BSC',7,71,NULL,1,'2007-10-21'),
 (N'dilara.korkmaz',N'Dilara',N'Korkmaz','EEE-BSC',7,83,NULL,2,'2007-12-04'),
 (N'berk.guler',N'Berk',N'Güler','CME-BSC',9,74,NULL,1,'2008-02-14'), (N'nisan.ekinci',N'Nisan',N'Ekinci','CME-BSC',9,86,NULL,2,'2008-06-01'),
 (N'arda.ucar',N'Arda',N'Uçar','CME-BSC',9,65,NULL,3,'2008-09-09'), (N'ceren.turk',N'Ceren',N'Türk','CME-BSC',9,79,NULL,4,'2008-04-26'),
 (N'kerem.oral',N'Kerem',N'Oral','EEE-BSC',9,70,NULL,1,'2008-11-15'), (N'melis.acar',N'Melis',N'Acar','EEE-BSC',9,88,NULL,2,'2008-08-03');
INSERT dbo.Users(username, email, password_hash, account_status) SELECT un, CONCAT(un, N'@student.demo-university.edu'), @ph, 'Active' FROM #s;
INSERT dbo.User_Roles(user_id, role_id) SELECT u.user_id, r.role_id FROM #s s JOIN dbo.Users u ON u.username = s.un JOIN dbo.Roles r ON r.role_name = N'Student';

CREATE TABLE #sem (t INT PRIMARY KEY, semester_id INT, start_date DATE, end_date DATE);
INSERT #sem SELECT ROW_NUMBER() OVER (ORDER BY start_date), semester_id, start_date, end_date FROM dbo.Semesters;
INSERT dbo.Students(user_id, student_number, first_name, last_name, date_of_birth, program_id, admission_semester_id, academic_status)
SELECT u.user_id, CONCAT(2021 + (s.adm + 1) / 2, CASE s.prog WHEN 'CME-BSC' THEN '01' ELSE '02' END, RIGHT(CONCAT('00', s.seq), 3)),
       s.fn, s.ln, s.dob, p.program_id, sm.semester_id, 'Active'
FROM #s s JOIN dbo.Users u ON u.username = s.un JOIN dbo.Programs p ON p.program_code = s.prog JOIN #sem sm ON sm.t = s.adm;
GO
/* ---------------- history: Fall 2022 .. Spring 2026 (terms 1..8), then the current term 9 ---------------- */
SET NOCOUNT ON; SET XACT_ABORT ON;
DECLARE @scheme INT = (SELECT grading_scheme_id FROM dbo.Grading_Schemes WHERE scheme_name = N'Standard 4.0 scale' AND version_number = 1);
CREATE TABLE #course (course_id INT PRIMARY KEY, code VARCHAR(12), k TINYINT, dow TINYINT, room NVARCHAR(30), instructor_id INT, instr_user INT, t0 TIME(0), t1 TIME(0));
INSERT #course
SELECT co.course_id, c.code, k.k, c.dow,
       CONCAT(CASE c.dept WHEN 'CME' THEN 'M-' WHEN 'EEE' THEN 'E-' WHEN 'MATH' THEN 'F-3' WHEN 'PHYS' THEN 'F-1' ELSE 'Y-' END, RIGHT(c.code, 3)),
       i.instructor_id, i.user_id,
       CASE WHEN k.k IN (1,2,5,6) THEN '09:00' ELSE '13:00' END, CASE WHEN k.k IN (1,2,5,6) THEN '11:50' ELSE '15:50' END
FROM #c c JOIN dbo.Courses co ON co.course_code = c.code
CROSS APPLY (SELECT COALESCE(c.cme, c.eee) AS k) k
CROSS APPLY (SELECT CASE
        WHEN c.dept = 'CME' THEN CASE (k.k + 1) / 2 WHEN 1 THEN N'akara' WHEN 2 THEN N'esahin' WHEN 3 THEN N'zkoc' ELSE N'cozturk' END
        WHEN c.dept = 'EEE' THEN CASE (k.k + 1) / 2 WHEN 1 THEN N'hyilmaz' WHEN 2 THEN N'eaksoy' WHEN 3 THEN N'mtekin' ELSE N'hyilmaz' END
        WHEN c.dept = 'MATH' THEN CASE WHEN c.code IN ('MATH101','MATH102') THEN N'bdemir' ELSE N'sgunes' END
        WHEN c.dept = 'PHYS' THEN N'ocetin' ELSE N'darslan' END AS un) iu
JOIN dbo.Users u ON u.username = iu.un JOIN dbo.Instructors i ON i.user_id = u.user_id;

CREATE TABLE #stu (student_id INT PRIMARY KEY, user_id INT, program_id INT, adm INT, ability INT, stop_t INT NULL);
INSERT #stu SELECT st.student_id, st.user_id, st.program_id, s.adm, s.ability, s.stop_t
FROM #s s JOIN dbo.Users u ON u.username = s.un JOIN dbo.Students st ON st.user_id = u.user_id;
CREATE TABLE #att (student_id INT, course_id INT, t INT, final_score DECIMAL(5,2), attempt INT);
CREATE TABLE #plan (student_id INT, course_id INT, retake BIT, PRIMARY KEY (student_id, course_id));
CREATE TABLE #off (course_id INT PRIMARY KEY, offering_id INT, mid_id INT NULL, fin_id INT NULL);

DECLARE @t INT = 1, @sid INT, @s0 DATE, @s1 DATE;
WHILE @t <= 8
BEGIN
    SELECT @sid = semester_id, @s0 = start_date, @s1 = end_date FROM #sem WHERE t = @t;
    DELETE #plan; DELETE #off;
    INSERT #plan(student_id, course_id, retake)
    SELECT s.student_id, pc.course_id, 0 FROM #stu s JOIN dbo.Program_Courses pc ON pc.program_id = s.program_id AND pc.plan_semester = @t - s.adm + 1
    WHERE @t >= s.adm AND (s.stop_t IS NULL OR @t <= s.stop_t);
    INSERT #plan(student_id, course_id, retake)
    SELECT a.student_id, a.course_id, 1 FROM #att a JOIN #stu s ON s.student_id = a.student_id
    WHERE a.t = @t - 2 AND a.final_score < 60 AND a.attempt = 1 AND (s.stop_t IS NULL OR @t <= s.stop_t)
      AND NOT EXISTS (SELECT 1 FROM #plan p WHERE p.student_id = a.student_id AND p.course_id = a.course_id);
    -- offerings (Finished), policy, instructor, Midterm 40 + Final 60
    INSERT dbo.Course_Offerings(course_id, semester_id, section_code, grading_scheme_id, credits_at_offering, capacity, registration_opens_at, registration_closes_at, offering_status)
    SELECT DISTINCT p.course_id, @sid, 'A', @scheme, 6.0, NULL, DATEADD(DAY, -30, CAST(@s0 AS DATETIME2)), DATEADD(DAY, 14, CAST(@s0 AS DATETIME2)), 'Finished' FROM #plan p;
    INSERT #off(course_id, offering_id) SELECT course_id, offering_id FROM dbo.Course_Offerings WHERE semester_id = @sid;
    INSERT dbo.Attendance_Policies(offering_id, max_allowed_absences, excused_counts_as_absence) SELECT offering_id, 4, 0 FROM #off;
    INSERT dbo.Offering_Instructors(offering_id, instructor_id, teaching_role) SELECT o.offering_id, c.instructor_id, 'Lecturer' FROM #off o JOIN #course c ON c.course_id = o.course_id;
    INSERT dbo.Offering_Schedule(offering_id, day_of_week, start_time, end_time, room) SELECT o.offering_id, c.dow, c.t0, c.t1, c.room FROM #off o JOIN #course c ON c.course_id = o.course_id;
    INSERT dbo.Assessments(offering_id, assessment_name, assessment_type, weight_percent, max_score, assessment_date)
    SELECT offering_id, v.n, v.ty, v.w, 100, CASE v.ty WHEN 'Midterm' THEN DATEADD(DAY, 52, @s0) ELSE DATEADD(DAY, -4, @s1) END
    FROM #off CROSS JOIN (VALUES (N'Midterm','Midterm',40.00), (N'Final','Final',60.00)) v(n, ty, w);
    UPDATE o SET mid_id = (SELECT assessment_id FROM dbo.Assessments a WHERE a.offering_id = o.offering_id AND a.assessment_type = 'Midterm'),
                 fin_id = (SELECT assessment_id FROM dbo.Assessments a WHERE a.offering_id = o.offering_id AND a.assessment_type = 'Final') FROM #off o;
    -- enrollments and scores: Midterm = target + d, Final = target - 2d/3  ->  0.4 Midterm + 0.6 Final = target
    INSERT dbo.Enrollments(student_id, offering_id, enrolled_at, enrollment_status)
    SELECT p.student_id, o.offering_id, CAST(@s0 AS DATETIME2), 'Registered' FROM #plan p JOIN #off o ON o.course_id = p.course_id;
    CREATE TABLE #g (enrollment_id INT, student_id INT, course_id INT, target DECIMAL(5,2), d DECIMAL(5,2), retake BIT);
    INSERT #g SELECT e.enrollment_id, p.student_id, p.course_id,
           CAST(CASE WHEN v.x > 98 THEN 98 WHEN v.x < 25 THEN 25 ELSE v.x END AS DECIMAL(5,2)),
           ((ABS(CHECKSUM(p.student_id * 13, p.course_id * 7, @t)) % 5) - 2) * 3, p.retake
    FROM #plan p JOIN #stu s ON s.student_id = p.student_id JOIN #off o ON o.course_id = p.course_id
    JOIN dbo.Enrollments e ON e.student_id = p.student_id AND e.offering_id = o.offering_id
    CROSS APPLY (SELECT s.ability + 4 + (ABS(CHECKSUM(p.student_id * 7919, p.course_id * 104729, @t * 31)) % 25) - 12 + CASE WHEN p.retake = 1 THEN 8 ELSE 0 END AS x) v;
    UPDATE #g SET d = 0 WHERE target + d > 100 OR target - d * 2 / 3 > 100;
    INSERT dbo.Assessment_Results(enrollment_id, assessment_id, score, entered_by_user_id, entered_at, is_current)
    SELECT g.enrollment_id, v.aid, v.sc, c.instr_user, v.at, 1
    FROM #g g JOIN #off o ON o.course_id = g.course_id JOIN #course c ON c.course_id = g.course_id
    CROSS APPLY (VALUES (o.mid_id, g.target + g.d, CAST(DATEADD(DAY, 55, @s0) AS DATETIME2)),
                        (o.fin_id, g.target - g.d * 2 / 3, CAST(DATEADD(DAY, -1, @s1) AS DATETIME2))) v(aid, sc, at);
    INSERT dbo.Final_Grades(enrollment_id, final_score, grade_scale_id, calculated_at, calculated_by_user_id, is_current)
    SELECT g.enrollment_id, g.target, gs.grade_scale_id, CAST(@s1 AS DATETIME2), c.instr_user, 1
    FROM #g g JOIN #course c ON c.course_id = g.course_id
    JOIN dbo.Grade_Scales gs ON gs.grading_scheme_id = @scheme AND g.target BETWEEN gs.min_score AND gs.max_score;
    UPDATE e SET enrollment_status = 'Completed' FROM dbo.Enrollments e JOIN #g g ON g.enrollment_id = e.enrollment_id;
    INSERT #att SELECT student_id, course_id, @t, target, CASE WHEN retake = 1 THEN 2 ELSE 1 END FROM #g;
    DROP TABLE #g;
    SET @t += 1;
END

/* ---------------- current term (9 = Fall 2026): in progress ---------------- */
SELECT @sid = semester_id, @s0 = start_date, @s1 = end_date FROM #sem WHERE t = 9;
DELETE #plan; DELETE #off;
INSERT #plan(student_id, course_id, retake)
SELECT s.student_id, pc.course_id, 0 FROM #stu s JOIN dbo.Program_Courses pc ON pc.program_id = s.program_id AND pc.plan_semester = 9 - s.adm + 1
WHERE 9 >= s.adm AND s.stop_t IS NULL;
INSERT #plan(student_id, course_id, retake)
SELECT a.student_id, a.course_id, 1 FROM #att a JOIN #stu s ON s.student_id = a.student_id
WHERE a.t = 7 AND a.final_score < 60 AND a.attempt = 1 AND s.stop_t IS NULL
  AND NOT EXISTS (SELECT 1 FROM #plan p WHERE p.student_id = a.student_id AND p.course_id = a.course_id);
INSERT dbo.Course_Offerings(course_id, semester_id, section_code, grading_scheme_id, credits_at_offering, capacity, registration_opens_at, registration_closes_at, offering_status)
SELECT DISTINCT p.course_id, @sid, 'A', @scheme, 6.0, 60, DATEADD(DAY, -30, CAST(@s0 AS DATETIME2)), DATEADD(DAY, 14, CAST(@s0 AS DATETIME2)), 'Closed' FROM #plan p;
INSERT #off(course_id, offering_id) SELECT course_id, offering_id FROM dbo.Course_Offerings WHERE semester_id = @sid;
INSERT dbo.Attendance_Policies(offering_id, max_allowed_absences, excused_counts_as_absence) SELECT offering_id, 4, 0 FROM #off;
INSERT dbo.Offering_Instructors(offering_id, instructor_id, teaching_role) SELECT o.offering_id, c.instructor_id, 'Lecturer' FROM #off o JOIN #course c ON c.course_id = o.course_id;
INSERT dbo.Offering_Schedule(offering_id, day_of_week, start_time, end_time, room) SELECT o.offering_id, c.dow, c.t0, c.t1, c.room FROM #off o JOIN #course c ON c.course_id = o.course_id;
INSERT dbo.Assessments(offering_id, assessment_name, assessment_type, weight_percent, max_score, assessment_date)
SELECT offering_id, v.n, v.ty, v.w, 100, NULL FROM #off
CROSS JOIN (VALUES (N'Quiz 1','Quiz',20.00), (N'Midterm','Midterm',30.00), (N'Final','Final',50.00)) v(n, ty, w);
INSERT dbo.Enrollments(student_id, offering_id, enrolled_at, enrollment_status)
SELECT p.student_id, o.offering_id, CAST(@s0 AS DATETIME2), 'Registered' FROM #plan p JOIN #off o ON o.course_id = p.course_id;
/* exam calendar for quiz (week 5) and midterm (week 8) at class time; finals 4-15 January */
INSERT dbo.Exam_Schedule(assessment_id, exam_date, start_time, end_time, room)
SELECT a.assessment_id, DATEADD(DAY, CASE a.assessment_type WHEN 'Quiz' THEN 28 ELSE 49 END + c.dow - 1, @s0),
       c.t0, CASE a.assessment_type WHEN 'Quiz' THEN DATEADD(MINUTE, 40, c.t0) ELSE DATEADD(MINUTE, 90, c.t0) END, c.room
FROM #off o JOIN #course c ON c.course_id = o.course_id JOIN dbo.Assessments a ON a.offering_id = o.offering_id AND a.assessment_type IN ('Quiz','Midterm');
/* scores so far: quiz everywhere, midterm except Friday courses (still being graded) */
INSERT dbo.Assessment_Results(enrollment_id, assessment_id, score, entered_by_user_id, entered_at, is_current)
SELECT e.enrollment_id, a.assessment_id,
       CAST(CASE WHEN v.x > 100 THEN 100 WHEN v.x < 10 THEN 10 ELSE v.x END AS DECIMAL(6,2)), c.instr_user,
       CAST(DATEADD(DAY, CASE a.assessment_type WHEN 'Quiz' THEN 33 ELSE 56 END, @s0) AS DATETIME2), 1
FROM dbo.Enrollments e JOIN #off o ON o.offering_id = e.offering_id JOIN #course c ON c.course_id = o.course_id
JOIN #stu s ON s.student_id = e.student_id
JOIN dbo.Assessments a ON a.offering_id = o.offering_id AND (a.assessment_type = 'Quiz' OR (a.assessment_type = 'Midterm' AND c.dow <> 5))
CROSS APPLY (SELECT s.ability + 4 + (ABS(CHECKSUM(e.enrollment_id * 31, a.assessment_id * 17)) % 29) - 14 AS x) v;
/* the students were notified when each score was published */
INSERT dbo.Notifications(user_id, category, message_key, arg1, arg2, created_at, read_at)
SELECT s.user_id, 'Grade', 'N_ScorePosted', c.code, a.assessment_name, r.entered_at,
       CASE WHEN a.assessment_type = 'Quiz' THEN DATEADD(DAY, 1, r.entered_at) END
FROM dbo.Assessment_Results r JOIN dbo.Enrollments e ON e.enrollment_id = r.enrollment_id JOIN #off o ON o.offering_id = e.offering_id
JOIN #course c ON c.course_id = o.course_id JOIN #stu s ON s.student_id = e.student_id JOIN dbo.Assessments a ON a.assessment_id = r.assessment_id;
/* class sessions every week up to today, attendance for all but the last 3 days */
DECLARE @today DATE = CAST(SYSUTCDATETIME() AS DATE);
INSERT dbo.Class_Sessions(offering_id, session_date, start_time, end_time, session_topic)
SELECT o.offering_id, d.dt, c.t0, c.t1, CONCAT(N'Week ', w.n + 1)
FROM #off o JOIN #course c ON c.course_id = o.course_id
CROSS JOIN (VALUES (0),(1),(2),(3),(4),(5),(6),(7),(8),(9),(10),(11),(12),(13),(14),(15)) w(n)
CROSS APPLY (SELECT DATEADD(DAY, 7 * w.n + c.dow - 1, @s0) AS dt) d
WHERE d.dt <= @today AND d.dt <= @s1;
INSERT dbo.Attendance_Records(session_id, enrollment_id, attendance_status, recorded_at)
SELECT cs.session_id, e.enrollment_id,
       CASE WHEN r.x < th.a THEN 'Absent' WHEN r.x < th.a + 3 THEN 'Excused' WHEN r.x < th.a + 8 THEN 'Late' ELSE 'Present' END,
       CAST(cs.session_date AS DATETIME2)
FROM dbo.Class_Sessions cs JOIN #off o ON o.offering_id = cs.offering_id
JOIN dbo.Enrollments e ON e.offering_id = o.offering_id AND e.enrollment_status = 'Registered'
JOIN #stu s ON s.student_id = e.student_id
CROSS APPLY (SELECT ABS(CHECKSUM(cs.session_id * 101, e.enrollment_id * 37)) % 100 AS x) r
CROSS APPLY (SELECT CASE WHEN s.ability < 65 THEN 20 WHEN s.ability < 75 THEN 11 ELSE 5 END AS a) th
WHERE cs.session_date <= DATEADD(DAY, -3, @today);

/* ---------------- next term (10 = Spring 2027): open for course selection ---------------- */
SELECT @sid = semester_id, @s0 = start_date, @s1 = end_date FROM #sem WHERE t = 10;
DELETE #off;
INSERT dbo.Course_Offerings(course_id, semester_id, section_code, grading_scheme_id, credits_at_offering, capacity, registration_opens_at, registration_closes_at, offering_status)
SELECT c.course_id, @sid, 'A', @scheme, 6.0, CASE WHEN c.k >= 7 THEN 30 ELSE 45 END,
       DATEADD(DAY, -3, SYSUTCDATETIME()), DATEADD(DAY, 25, SYSUTCDATETIME()), 'Open'
FROM #course c WHERE c.k IN (2, 4, 6, 8);
INSERT #off(course_id, offering_id) SELECT course_id, offering_id FROM dbo.Course_Offerings WHERE semester_id = @sid;
INSERT dbo.Attendance_Policies(offering_id, max_allowed_absences, excused_counts_as_absence) SELECT offering_id, 4, 0 FROM #off;
INSERT dbo.Offering_Instructors(offering_id, instructor_id, teaching_role) SELECT o.offering_id, c.instructor_id, 'Lecturer' FROM #off o JOIN #course c ON c.course_id = o.course_id;
INSERT dbo.Offering_Schedule(offering_id, day_of_week, start_time, end_time, room) SELECT o.offering_id, c.dow, c.t0, c.t1, c.room FROM #off o JOIN #course c ON c.course_id = o.course_id;
INSERT dbo.Assessments(offering_id, assessment_name, assessment_type, weight_percent, max_score, assessment_date)
SELECT offering_id, v.n, v.ty, v.w, 100, NULL FROM #off CROSS JOIN (VALUES (N'Midterm','Midterm',40.00), (N'Final','Final',60.00)) v(n, ty, w);

/* ---------------- settings ---------------- */
UPDATE dbo.System_Settings SET setting_value = CAST((SELECT semester_id FROM #sem WHERE t = 9) AS NVARCHAR(20)) WHERE setting_key = 'current_semester_id';
UPDATE dbo.System_Settings SET setting_value = CAST((SELECT semester_id FROM #sem WHERE t = 10) AS NVARCHAR(20)) WHERE setting_key = 'registration_semester_id';
GO
ENABLE TRIGGER dbo.trg_Audit_Enrollments ON dbo.Enrollments;
ENABLE TRIGGER dbo.trg_Audit_Course_Offerings ON dbo.Course_Offerings;
ENABLE TRIGGER dbo.trg_Audit_Users ON dbo.Users;
ENABLE TRIGGER dbo.trg_Audit_User_Roles ON dbo.User_Roles;
ENABLE TRIGGER dbo.trg_Audit_Students ON dbo.Students;
ENABLE TRIGGER dbo.trg_Notify_FinalGrade ON dbo.Final_Grades;
ENABLE TRIGGER dbo.trg_Notify_Score ON dbo.Assessment_Results;
ENABLE TRIGGER dbo.trg_Notify_Attendance ON dbo.Attendance_Records;
GO
/* ---------------- workflows through the real procedures ---------------- */
SET NOCOUNT ON;
DECLARE @reg INT = (SELECT user_id FROM dbo.Users WHERE username = N'registrar');
DECLARE @s26 INT = (SELECT semester_id FROM dbo.Semesters s JOIN dbo.Academic_Years y ON y.academic_year_id = s.academic_year_id WHERE y.year_label = '2025-2026' AND s.term_name = 'Spring');
DECLARE @x INT;
-- graduations (usp_GraduateStudent checks credits, CGPA, required courses, nothing in progress)
DECLARE g CURSOR LOCAL FAST_FORWARD FOR SELECT st.student_id FROM dbo.Students st JOIN dbo.Users u ON u.user_id = st.user_id
    WHERE u.username IN (N'elif.yildirim', N'burak.sen', N'zeynep.ates');
OPEN g; FETCH NEXT FROM g INTO @x;
WHILE @@FETCH_STATUS = 0 BEGIN EXEC dbo.usp_GraduateStudent @reg, @x, @s26; FETCH NEXT FROM g INTO @x; END
CLOSE g; DEALLOCATE g;
-- final exam calendar (4-15 January) published by each instructor through usp_ScheduleExam (students are notified)
DECLARE @fa INT, @fu INT, @fd DATE, @f0 TIME(0), @f1 TIME(0), @fr NVARCHAR(30);
DECLARE f CURSOR LOCAL FAST_FORWARD FOR
    SELECT a.assessment_id, i.user_id,
           DATEADD(DAY, os.day_of_week - 1 + CASE WHEN os.start_time >= '12:00' THEN 7 ELSE 0 END, CAST('2027-01-04' AS DATE)),
           CASE WHEN os.start_time >= '12:00' THEN CAST('14:00' AS TIME(0)) ELSE CAST('10:00' AS TIME(0)) END,
           CASE WHEN os.start_time >= '12:00' THEN CAST('16:00' AS TIME(0)) ELSE CAST('12:00' AS TIME(0)) END, os.room
    FROM dbo.Assessments a JOIN dbo.Course_Offerings o ON o.offering_id = a.offering_id AND o.offering_status = 'Closed'
    JOIN dbo.Offering_Schedule os ON os.offering_id = o.offering_id
    JOIN dbo.Offering_Instructors oi ON oi.offering_id = o.offering_id JOIN dbo.Instructors i ON i.instructor_id = oi.instructor_id
    WHERE a.assessment_type = 'Final';
OPEN f; FETCH NEXT FROM f INTO @fa, @fu, @fd, @f0, @f1, @fr;
WHILE @@FETCH_STATUS = 0 BEGIN EXEC dbo.usp_ScheduleExam @fu, @fa, @fd, @f0, @f1, @fr; FETCH NEXT FROM f INTO @fa, @fu, @fd, @f0, @f1, @fr; END
CLOSE f; DEALLOCATE f;
-- suspension (left after Spring 2026)
SET @x = (SELECT st.student_id FROM dbo.Students st JOIN dbo.Users u ON u.user_id = st.user_id WHERE u.username = N'ece.aksoy');
DECLARE @susp VARCHAR(12) = 'Suspended';
EXEC dbo.usp_SetStudentStatus @reg, @x, @susp;
-- course selection for Spring 2027: students request up to two eligible courses of their next plan semester
DECLARE @u INT, @o INT, @rid INT, @n INT;
DECLARE r CURSOR LOCAL FAST_FORWARD FOR
    SELECT u.user_id, o.offering_id
    FROM dbo.Users u JOIN dbo.Students st ON st.user_id = u.user_id
    JOIN dbo.Program_Courses pc ON pc.program_id = st.program_id
    JOIN dbo.Course_Offerings o ON o.course_id = pc.course_id AND o.offering_status = 'Open'
    JOIN dbo.Semesters sm ON sm.semester_id = st.admission_semester_id
    WHERE u.username IN (N'ayse.yildiz', N'mehmet.ozturk', N'selin.kaya', N'merve.sahin', N'zehra.ozdemir', N'can.erdem', N'nisan.ekinci', N'irem.bulut', N'baris.koc')
      AND pc.plan_semester IN (2, 4, 6, 8)
      AND NOT EXISTS (SELECT 1 FROM dbo.fn_PassedCourses(st.student_id) p WHERE p.course_id = pc.course_id)
      AND NOT EXISTS (SELECT 1 FROM dbo.Course_Prerequisites cp WHERE cp.course_id = pc.course_id
                        AND NOT EXISTS (SELECT 1 FROM dbo.fn_PassedCourses(st.student_id) p WHERE p.course_id = cp.prerequisite_course_id))
    ORDER BY u.user_id, pc.plan_semester DESC, pc.course_id;
OPEN r; FETCH NEXT FROM r INTO @u, @o;
WHILE @@FETCH_STATUS = 0
BEGIN
    SELECT @n = COUNT(*) FROM dbo.Registration_Requests rr JOIN dbo.Students st ON st.student_id = rr.student_id WHERE st.user_id = @u;
    IF @n < 2
        BEGIN TRY EXEC dbo.usp_RequestRegistration @u, @o, @rid OUTPUT; END TRY BEGIN CATCH END CATCH
    FETCH NEXT FROM r INTO @u, @o;
END
CLOSE r; DEALLOCATE r;
-- the Registrar decides the two oldest requests (one approval, one rejection with a reason); the rest wait in the queue
DECLARE @first INT = (SELECT MIN(request_id) FROM dbo.Registration_Requests);
DECLARE @second INT = (SELECT MIN(request_id) FROM dbo.Registration_Requests WHERE request_id > @first);
DECLARE @ap VARCHAR(10) = 'Approved', @rj VARCHAR(10) = 'Rejected', @note NVARCHAR(255) = N'Section is reserved for students in their final year; please choose another elective.';
IF @first IS NOT NULL EXEC dbo.usp_DecideRegistrationRequest @reg, @first, @ap, NULL;
IF @second IS NOT NULL EXEC dbo.usp_DecideRegistrationRequest @reg, @second, @rj, @note;
-- a grade-correction request from an instructor (quiz score typed wrong), waiting for the Registrar
DECLARE @iu INT, @enr INT, @aid INT, @cur DECIMAL(6,2), @prop DECIMAL(6,2), @why NVARCHAR(255) = N'Second page of the quiz paper was not counted; rechecked with the student present.', @ty VARCHAR(10) = 'Score';
SELECT TOP 1 @iu = i.user_id, @enr = r.enrollment_id, @aid = r.assessment_id, @cur = r.score
FROM dbo.Assessment_Results r JOIN dbo.Assessments a ON a.assessment_id = r.assessment_id AND a.assessment_type = 'Quiz'
JOIN dbo.Course_Offerings o ON o.offering_id = a.offering_id JOIN dbo.Courses c ON c.course_id = o.course_id AND c.course_code = 'COME301'
JOIN dbo.Offering_Instructors oi ON oi.offering_id = o.offering_id JOIN dbo.Instructors i ON i.instructor_id = oi.instructor_id
WHERE r.is_current = 1 AND r.score <= 90 ORDER BY r.result_id;
SET @prop = @cur + 8;
IF @iu IS NOT NULL EXEC dbo.usp_SubmitCorrectionRequest @iu, @ty, @enr, @aid, @prop, NULL, @why, @rid OUTPUT;
-- official transcripts: one issued, one pending
DECLARE @p1 NVARCHAR(150) = N'Erasmus+ exchange application', @p2 NVARCHAR(150) = N'Scholarship application', @iss VARCHAR(10) = 'Issued';
SET @u = (SELECT user_id FROM dbo.Users WHERE username = N'ayse.yildiz');
EXEC dbo.usp_RequestOfficialTranscript @u, @p1, @rid OUTPUT;
EXEC dbo.usp_DecideTranscriptRequest @reg, @rid, @iss, NULL;
SET @u = (SELECT user_id FROM dbo.Users WHERE username = N'mehmet.ozturk');
EXEC dbo.usp_RequestOfficialTranscript @u, @p2, @rid OUTPUT;
GO
DROP TABLE IF EXISTS #c, #s, #sem, #course, #stu, #att, #plan, #off, #staff;
GO
