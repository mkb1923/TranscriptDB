/* 08_demo_data.sql - realistic demo data (all people are fictional). Run once after 07_seed_config.sql, as dbo.
   Historical enrollments are inserted directly (their registration windows are in the past) and then graded
   through the real procedures, so the data exercises usp_CreateOffering / usp_CreateAssessment /
   usp_RecordAssessmentResult / usp_FinalizeEnrollment. Passwords are PLACEHOLDERS - the application must
   call usp_SetPasswordHash (D3). Final scores are built so each target score is hit exactly:
   Midterm 40% + Final 60%, e.g. target 88 -> midterm 94, final 84 -> 37.6 + 50.4 = 88.00. */
USE TranscriptDB;
GO
SET QUOTED_IDENTIFIER ON; SET NOCOUNT ON;
GO
/* ---- calendar ---- */
INSERT dbo.Academic_Years(year_label, start_date, end_date) VALUES
 ('2023-2024','2023-09-01','2024-08-31'), ('2024-2025','2024-09-01','2025-08-31'),
 ('2025-2026','2025-09-01','2026-08-31'), ('2026-2027','2026-09-01','2027-08-31');
INSERT dbo.Semesters(academic_year_id, term_name, start_date, end_date)
SELECT y.academic_year_id, v.term, v.s, v.e FROM (VALUES
 ('2023-2024','Fall','2023-09-18','2024-01-12'), ('2023-2024','Spring','2024-02-12','2024-06-14'),
 ('2024-2025','Fall','2024-09-16','2025-01-10'), ('2024-2025','Spring','2025-02-10','2025-06-13'),
 ('2025-2026','Fall','2025-09-15','2026-01-09'), ('2025-2026','Spring','2026-02-09','2026-06-12'),
 ('2026-2027','Fall','2026-09-21','2027-01-15')) v(yl, term, s, e)
JOIN dbo.Academic_Years y ON y.year_label = v.yl;
/* ---- structure ---- */
INSERT dbo.Departments(department_code, department_name) VALUES ('CME', N'Computer Engineering'), ('MATH', N'Mathematics');
INSERT dbo.Programs(department_id, program_code, program_name, degree_level, required_credits)
SELECT department_id, 'CME-BSC', N'B.Sc. Computer Engineering', 'Bachelor', 240.0 FROM dbo.Departments WHERE department_code = 'CME';
INSERT dbo.Courses(department_id, course_code, course_name, credits)
SELECT d.department_id, v.code, v.name, 4.0 FROM (VALUES
 ('CME','COME101',N'Programming I'), ('CME','COME102',N'Programming II'), ('CME','COME201',N'Data Structures'),
 ('CME','COME301',N'Algorithms'), ('CME','COME302',N'Database Management Systems'), ('MATH','MATH101',N'Calculus I')) v(dep, code, name)
JOIN dbo.Departments d ON d.department_code = v.dep;
-- chain: Programming I -> Programming II -> Data Structures -> Algorithms ; COME302 needs COME201 and MATH101
INSERT dbo.Course_Prerequisites(course_id, prerequisite_course_id)
SELECT c.course_id, p.course_id FROM (VALUES
 ('COME102','COME101'), ('COME201','COME102'), ('COME301','COME201'), ('COME302','COME201'), ('COME302','MATH101')) v(c, p)
JOIN dbo.Courses c ON c.course_code = v.c JOIN dbo.Courses p ON p.course_code = v.p;
/* ---- accounts (placeholder hashes) ---- */
DECLARE @ph VARBINARY(256) = CAST('PLACEHOLDER-set-with-usp_SetPasswordHash' AS VARBINARY(256));
INSERT dbo.Users(username, email, password_hash, account_status) VALUES
 (N'admin', N'admin@demo.edu', @ph, 'Active'), (N'registrar1', N'registrar@demo.edu', @ph, 'Active'),
 (N'instr_a', N'a.kara@demo.edu', @ph, 'Active'), (N'instr_b', N'b.demir@demo.edu', @ph, 'Active'),
 (N'mert', N'mert.kaya@demo.edu', @ph, 'Active'), (N'ayse', N'ayse.yildiz@demo.edu', @ph, 'Active'),
 (N'burak', N'burak.demir@demo.edu', @ph, 'Active'), (N'cem', N'cem.arslan@demo.edu', @ph, 'Active'),
 (N'fatma', N'fatma.celik@demo.edu', @ph, 'Active'), (N'gokhan', N'gokhan.aydin@demo.edu', @ph, 'Active');
INSERT dbo.User_Roles(user_id, role_id)
SELECT u.user_id, r.role_id FROM dbo.Users u JOIN dbo.Roles r ON r.role_name =
   CASE WHEN u.username = 'admin' THEN N'Administrator' WHEN u.username = 'registrar1' THEN N'Registrar'
        WHEN u.username LIKE 'instr[_]%' THEN N'Instructor' ELSE N'Student' END;
INSERT dbo.Instructors(user_id, department_id, first_name, last_name, academic_title)
SELECT u.user_id, d.department_id, v.fn, v.ln, v.t FROM (VALUES
 (N'instr_a','CME',N'Aylin',N'Kara',N'Assoc. Prof.'), (N'instr_b','MATH',N'Berk',N'Demir',N'Dr.')) v(un, dep, fn, ln, t)
JOIN dbo.Users u ON u.username = v.un JOIN dbo.Departments d ON d.department_code = v.dep;
INSERT dbo.Students(user_id, student_number, first_name, last_name, program_id, admission_semester_id, academic_status)
SELECT u.user_id, v.sn, v.fn, v.ln, p.program_id, sm.semester_id, 'Active' FROM (VALUES
 (N'mert','S2301',N'Mert',N'Kaya','2023-2024','Fall'), (N'ayse','S2401',N'Ayşe',N'Yıldız','2024-2025','Fall'),
 (N'burak','S2402',N'Burak',N'Demir','2024-2025','Fall'), (N'cem','S2501',N'Cem',N'Arslan','2025-2026','Fall'),
 (N'fatma','S2403',N'Fatma',N'Çelik','2024-2025','Fall'), (N'gokhan','S2404',N'Gökhan',N'Aydın','2024-2025','Fall')) v(un, sn, fn, ln, yl, term)
JOIN dbo.Users u ON u.username = v.un
JOIN dbo.Programs p ON p.program_code = 'CME-BSC'
JOIN dbo.Academic_Years y ON y.year_label = v.yl JOIN dbo.Semesters sm ON sm.academic_year_id = y.academic_year_id AND sm.term_name = v.term;
GO
/* ---- offerings, assessments, enrollments, grades ---- */
DECLARE @admin INT = (SELECT user_id FROM dbo.Users WHERE username = 'admin');
DECLARE @iaU INT = (SELECT user_id FROM dbo.Users WHERE username = 'instr_a');
DECLARE @ibU INT = (SELECT user_id FROM dbo.Users WHERE username = 'instr_b');
DECLARE @ia INT = (SELECT instructor_id FROM dbo.Instructors WHERE user_id = @iaU);
DECLARE @ib INT = (SELECT instructor_id FROM dbo.Instructors WHERE user_id = @ibU);
DECLARE @scheme INT = (SELECT grading_scheme_id FROM dbo.Grading_Schemes WHERE scheme_name = N'Standard 4.0 scale' AND version_number = 1);

CREATE TABLE #sem (lbl VARCHAR(3) PRIMARY KEY, yl VARCHAR(9), term VARCHAR(10));
INSERT #sem VALUES ('F23','2023-2024','Fall'),('S24','2023-2024','Spring'),('F24','2024-2025','Fall'),('S25','2024-2025','Spring'),
                   ('F25','2025-2026','Fall'),('S26','2025-2026','Spring'),('F26','2026-2027','Fall');
CREATE TABLE #enr (n INT IDENTITY PRIMARY KEY, lbl VARCHAR(3), un NVARCHAR(50), course VARCHAR(12), target DECIMAL(5,2));
INSERT #enr(lbl, un, course, target) VALUES
 ('F23','mert','COME101',88),('F23','mert','MATH101',76),('S24','mert','COME102',92),('F24','mert','COME201',81),('S25','mert','COME301',70),('F25','mert','COME302',79),
 ('F24','ayse','COME101',95),('S25','ayse','COME102',84),('F25','ayse','COME201',45),('S26','ayse','COME201',78),
 ('F24','burak','COME101',85),('S25','burak','COME102',86),('F25','burak','COME102',62),
 ('F25','cem','COME101',60),('F25','cem','MATH101',55),('S26','cem','COME102',70),
 ('F24','fatma','COME101',70),('S25','fatma','COME102',65),('F25','fatma','COME201',40),('F25','fatma','MATH101',62),
 ('F24','gokhan','COME101',75),('S25','gokhan','COME102',80),('S26','gokhan','COME201',62);

-- 1) offerings (Admin procedures), Open -> Finished
DECLARE @lbl VARCHAR(3), @course VARCHAR(12), @cid INT, @sid INT, @oid INT, @st DATE, @maxabs INT, @exc BIT, @aid INT;
DECLARE co CURSOR LOCAL FAST_FORWARD FOR SELECT DISTINCT lbl, course FROM #enr;
OPEN co; FETCH NEXT FROM co INTO @lbl, @course;
WHILE @@FETCH_STATUS = 0
BEGIN
    SELECT @cid = course_id FROM dbo.Courses WHERE course_code = @course;
    SELECT @sid = sm.semester_id, @st = sm.start_date FROM #sem s JOIN dbo.Academic_Years y ON y.year_label = s.yl
        JOIN dbo.Semesters sm ON sm.academic_year_id = y.academic_year_id AND sm.term_name = s.term WHERE s.lbl = @lbl;
    SET @maxabs = 4; SET @exc = 0;
    IF @lbl = 'F25' AND @course = 'COME201' BEGIN SET @maxabs = 3; SET @exc = 0; END      -- excused NOT counted
    IF @lbl = 'S25' AND @course = 'COME102' BEGIN SET @maxabs = 2; SET @exc = 1; END      -- excused counted
    DECLARE @o DATETIME2 = DATEADD(DAY, -30, CAST(@st AS DATETIME2)), @c DATETIME2 = DATEADD(DAY, 14, CAST(@st AS DATETIME2));
    EXEC dbo.usp_CreateOffering @admin, @cid, @sid, 'A', @scheme, NULL, @o, @c, @maxabs, @exc, @oid OUTPUT;
    -- FIX: EXEC arguments must be constants or variables (a CASE expression is a syntax error)
    DECLARE @instr INT = CASE WHEN @course = 'MATH101' THEN @ib ELSE @ia END;
    EXEC dbo.usp_AssignInstructor @admin, @oid, @instr, 'Lecturer';
    EXEC dbo.usp_SetOfferingStatus @admin, @oid, 'Open';
    EXEC dbo.usp_SetOfferingStatus @admin, @oid, 'Finished';
    DECLARE @iu INT = CASE WHEN @course = 'MATH101' THEN @ibU ELSE @iaU END;
    EXEC dbo.usp_CreateAssessment @iu, @oid, N'Midterm', 'Midterm', 40.00, 100.00, NULL, @aid OUTPUT;
    EXEC dbo.usp_CreateAssessment @iu, @oid, N'Final', 'Final', 60.00, 100.00, NULL, @aid OUTPUT;
    FETCH NEXT FROM co INTO @lbl, @course;
END
CLOSE co; DEALLOCATE co;

-- 2) enrollments (enrolled_at = semester start) then scores + finalization through the procedures
DECLARE @n INT, @un NVARCHAR(50), @tg DECIMAL(5,2), @stu INT, @eid INT, @mid DECIMAL(6,2), @fin DECIMAL(6,2), @iu2 INT;
DECLARE @mA INT, @fA INT;
DECLARE ce CURSOR LOCAL FAST_FORWARD FOR SELECT n, lbl, un, course, target FROM #enr ORDER BY n;
OPEN ce; FETCH NEXT FROM ce INTO @n, @lbl, @un, @course, @tg;
WHILE @@FETCH_STATUS = 0
BEGIN
    SELECT @oid = o.offering_id, @st = sm.start_date
    FROM #sem s JOIN dbo.Academic_Years y ON y.year_label = s.yl
    JOIN dbo.Semesters sm ON sm.academic_year_id = y.academic_year_id AND sm.term_name = s.term
    JOIN dbo.Course_Offerings o ON o.semester_id = sm.semester_id AND o.section_code = 'A'
    JOIN dbo.Courses c ON c.course_id = o.course_id AND c.course_code = @course WHERE s.lbl = @lbl;
    SELECT @stu = st.student_id FROM dbo.Students st JOIN dbo.Users u ON u.user_id = st.user_id WHERE u.username = @un;
    INSERT dbo.Enrollments(student_id, offering_id, enrolled_at, enrollment_status) VALUES (@stu, @oid, CAST(@st AS DATETIME2), 'Registered');
    SET @eid = SCOPE_IDENTITY();
    IF @tg >= 90 BEGIN SET @mid = @tg - 6; SET @fin = @tg + 4; END ELSE BEGIN SET @mid = @tg + 6; SET @fin = @tg - 4; END
    SET @iu2 = CASE WHEN @course = 'MATH101' THEN @ibU ELSE @iaU END;
    SELECT @mA = assessment_id FROM dbo.Assessments WHERE offering_id = @oid AND assessment_name = N'Midterm';
    SELECT @fA = assessment_id FROM dbo.Assessments WHERE offering_id = @oid AND assessment_name = N'Final';
    EXEC dbo.usp_RecordAssessmentResult @iu2, @eid, @mA, @mid;
    EXEC dbo.usp_RecordAssessmentResult @iu2, @eid, @fA, @fin;
    EXEC dbo.usp_FinalizeEnrollment @iu2, @eid;
    FETCH NEXT FROM ce INTO @n, @lbl, @un, @course, @tg;
END
CLOSE ce; DEALLOCATE ce;

-- 3) attendance: F25 COME201 (excused NOT counted, max 3) and S25 COME102 (excused counted, max 2)
DECLARE @o1 INT = (SELECT o.offering_id FROM dbo.Course_Offerings o JOIN dbo.Courses c ON c.course_id = o.course_id JOIN dbo.Semesters s ON s.semester_id = o.semester_id
                   WHERE c.course_code = 'COME201' AND s.start_date = '2025-09-15');
DECLARE @o2 INT = (SELECT o.offering_id FROM dbo.Course_Offerings o JOIN dbo.Courses c ON c.course_id = o.course_id JOIN dbo.Semesters s ON s.semester_id = o.semester_id
                   WHERE c.course_code = 'COME102' AND s.start_date = '2025-02-10');
CREATE TABLE #sess (offering_id INT, no INT, session_id INT);
DECLARE @k INT = 1, @d DATE, @sx INT;
WHILE @k <= 6 BEGIN
    SET @d = DATEADD(DAY, 7 * (@k - 1), '2025-09-22');
    EXEC dbo.usp_CreateClassSession @iaU, @o1, @d, '10:00', '11:50', N'Lecture', @sx OUTPUT; INSERT #sess VALUES (@o1, @k, @sx); SET @k += 1;
END
SET @k = 1;
WHILE @k <= 4 BEGIN
    SET @d = DATEADD(DAY, 7 * (@k - 1), '2025-02-17');
    EXEC dbo.usp_CreateClassSession @iaU, @o2, @d, '13:00', '14:50', N'Lecture', @sx OUTPUT; INSERT #sess VALUES (@o2, @k, @sx); SET @k += 1;
END
CREATE TABLE #att (offering_id INT, un NVARCHAR(50), no INT, status VARCHAR(8));
INSERT #att VALUES
 (@o1,'ayse',1,'Absent'),(@o1,'ayse',2,'Absent'),(@o1,'ayse',3,'Excused'),(@o1,'ayse',4,'Present'),(@o1,'ayse',5,'Late'),   -- session 6 unrecorded
 (@o1,'fatma',1,'Absent'),(@o1,'fatma',2,'Absent'),(@o1,'fatma',3,'Absent'),(@o1,'fatma',4,'Absent'),(@o1,'fatma',5,'Present'),(@o1,'fatma',6,'Present'),
 (@o2,'burak',1,'Absent'),(@o2,'burak',2,'Excused'),(@o2,'burak',3,'Present'),(@o2,'burak',4,'Present'),
 (@o2,'ayse',1,'Present'),(@o2,'ayse',2,'Present'),(@o2,'ayse',3,'Present'),(@o2,'ayse',4,'Present'),
 (@o2,'gokhan',1,'Present'),(@o2,'gokhan',2,'Present'),(@o2,'gokhan',3,'Present'),(@o2,'gokhan',4,'Present');
DECLARE @sess INT, @enr INT, @status VARCHAR(8);
DECLARE ca CURSOR LOCAL FAST_FORWARD FOR
    SELECT se.session_id, e.enrollment_id, a.status FROM #att a
    JOIN #sess se ON se.offering_id = a.offering_id AND se.no = a.no
    JOIN dbo.Users u ON u.username = a.un JOIN dbo.Students st ON st.user_id = u.user_id
    JOIN dbo.Enrollments e ON e.student_id = st.student_id AND e.offering_id = a.offering_id;
OPEN ca; FETCH NEXT FROM ca INTO @sess, @enr, @status;
WHILE @@FETCH_STATUS = 0 BEGIN EXEC dbo.usp_RecordAttendance @iaU, @sess, @enr, @status; FETCH NEXT FROM ca INTO @sess, @enr, @status; END
CLOSE ca; DEALLOCATE ca;

-- 4) current semester (F26): open offerings for registration tests (windows are relative to "now")
DECLARE @f26 INT = (SELECT sm.semester_id FROM dbo.Semesters sm WHERE sm.start_date = '2026-09-21');
DECLARE @w1 DATETIME2 = DATEADD(DAY, -60, SYSUTCDATETIME()), @w2 DATETIME2 = DATEADD(DAY, 60, SYSUTCDATETIME());
CREATE TABLE #f26 (course VARCHAR(12), sec VARCHAR(5), cap INT);
INSERT #f26 VALUES ('COME101','A',30), ('COME201','A',1), ('COME301','A',5), ('COME301','B',5), ('COME302','A',5);
DECLARE @cc VARCHAR(12), @sc VARCHAR(5), @cp INT;
DECLARE cf CURSOR LOCAL FAST_FORWARD FOR SELECT course, sec, cap FROM #f26;
OPEN cf; FETCH NEXT FROM cf INTO @cc, @sc, @cp;
WHILE @@FETCH_STATUS = 0 BEGIN
    SELECT @cid = course_id FROM dbo.Courses WHERE course_code = @cc;
    EXEC dbo.usp_CreateOffering @admin, @cid, @f26, @sc, @scheme, @cp, @w1, @w2, 4, 0, @oid OUTPUT;
    EXEC dbo.usp_AssignInstructor @admin, @oid, @ia, 'Lecturer';
    EXEC dbo.usp_SetOfferingStatus @admin, @oid, 'Open';
    EXEC dbo.usp_CreateAssessment @iaU, @oid, N'Midterm', 'Midterm', 40.00, 100.00, NULL, @aid OUTPUT;
    EXEC dbo.usp_CreateAssessment @iaU, @oid, N'Final', 'Final', 60.00, 100.00, NULL, @aid OUTPUT;
    FETCH NEXT FROM cf INTO @cc, @sc, @cp;
END
CLOSE cf; DEALLOCATE cf;

-- 5) Mert is graduated by the Registrar procedure (demo of requirement: graduates keep login + history).
--    NOTE: his 24 credits are far below the 240 required; Phase 1 does not make credits a hard gate (decision D2).
DECLARE @reg INT = (SELECT user_id FROM dbo.Users WHERE username = 'registrar1');
DECLARE @mertS INT = (SELECT s.student_id FROM dbo.Students s JOIN dbo.Users u ON u.user_id = s.user_id WHERE u.username = 'mert');
DECLARE @f25 INT = (SELECT semester_id FROM dbo.Semesters WHERE start_date = '2025-09-15');
EXEC dbo.usp_GraduateStudent @reg, @mertS, @f25;
GO
