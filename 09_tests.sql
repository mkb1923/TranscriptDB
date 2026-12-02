/* 09_tests.sql - automated checks for the critical requirements. NOT EXECUTED by the author (no SQL Server was
   available when this was written); expected values were computed independently of the database (by hand / throwaway Python model).
   RUN ONCE on a freshly loaded database (00..08), as dbo, with: sqlcmd -S <server> -d TranscriptDB -I -b -i 09_tests.sql
   (-I = QUOTED_IDENTIFIER ON). The tests change data (registrations, corrections), so reload 00..08 before a re-run.
   Do NOT wrap this script in an outer transaction: integrity triggers ROLLBACK and THROW by design.
   Output: one PASS/FAIL row per check, then a summary. Sample report output is printed after the summary.
   The two-session concurrency test is manual (see the last section). */
USE TranscriptDB;
GO
SET QUOTED_IDENTIFIER ON; SET NOCOUNT ON; SET ANSI_NULLS ON;
GO
IF OBJECT_ID('tempdb..#r') IS NOT NULL DROP TABLE #r;
IF OBJECT_ID('tempdb..#id') IS NOT NULL DROP TABLE #id;
CREATE TABLE #r (id INT IDENTITY PRIMARY KEY, test_code VARCHAR(10) NOT NULL, description NVARCHAR(200) NOT NULL, passed BIT NOT NULL, detail NVARCHAR(400) NULL);
CREATE TABLE #id (idx INT IDENTITY PRIMARY KEY, name VARCHAR(80) NOT NULL UNIQUE, val INT NOT NULL);
GO
/* ---- helpers (session-scoped temp procedures). Tokens like {u_admin} in test SQL are replaced from #id ---- */
CREATE PROCEDURE #check @code VARCHAR(10), @desc NVARCHAR(200), @ok BIT, @detail NVARCHAR(400) = NULL AS
    INSERT #r(test_code, description, passed, detail) VALUES (@code, @desc, ISNULL(@ok, 0), @detail);
GO
CREATE PROCEDURE #sub @sql NVARCHAR(MAX) OUTPUT AS
BEGIN
    DECLARE @i INT = 1, @n INT = (SELECT MAX(idx) FROM #id), @nm VARCHAR(80), @v INT;
    WHILE @i <= @n
    BEGIN
        SELECT @nm = name, @v = val FROM #id WHERE idx = @i;
        IF @nm IS NOT NULL SET @sql = REPLACE(@sql, '{' + @nm + '}', CAST(@v AS VARCHAR(20)));
        SET @nm = NULL; SET @i += 1;
    END
END;
GO
CREATE PROCEDURE #expect_error @code VARCHAR(10), @desc NVARCHAR(200), @sql NVARCHAR(MAX), @errno INT = NULL AS
BEGIN
    SET NOCOUNT ON;
    EXEC #sub @sql OUTPUT;
    BEGIN TRY
        EXEC sys.sp_executesql @sql;
        INSERT #r(test_code, description, passed, detail) VALUES (@code, @desc, 0, N'No error was raised.');
    END TRY
    BEGIN CATCH
        INSERT #r(test_code, description, passed, detail)
        VALUES (@code, @desc, CASE WHEN @errno IS NULL OR ERROR_NUMBER() = @errno THEN 1 ELSE 0 END,
                CONCAT(N'Error ', ERROR_NUMBER(), N': ', ERROR_MESSAGE()));
    END CATCH
END;
GO
CREATE PROCEDURE #expect_ok @code VARCHAR(10), @desc NVARCHAR(200), @sql NVARCHAR(MAX) AS
BEGIN
    SET NOCOUNT ON;
    EXEC #sub @sql OUTPUT;
    BEGIN TRY
        EXEC sys.sp_executesql @sql;
        INSERT #r(test_code, description, passed, detail) VALUES (@code, @desc, 1, NULL);
    END TRY
    BEGIN CATCH
        INSERT #r(test_code, description, passed, detail) VALUES (@code, @desc, 0, CONCAT(N'Error ', ERROR_NUMBER(), N': ', ERROR_MESSAGE()));
    END CATCH
END;
GO
/* ---- id registry built from the demo data ---- */
INSERT #id(name, val) SELECT 'u_' + username, user_id FROM dbo.Users;
INSERT #id(name, val) SELECT 'st_' + u.username, s.student_id FROM dbo.Students s JOIN dbo.Users u ON u.user_id = s.user_id;
INSERT #id(name, val) SELECT CASE u.username WHEN 'instr_a' THEN 'i_a' ELSE 'i_b' END, i.instructor_id FROM dbo.Instructors i JOIN dbo.Users u ON u.user_id = i.user_id;
INSERT #id(name, val) SELECT 'c_' + course_code, course_id FROM dbo.Courses;
INSERT #id(name, val)
SELECT 's_' + CASE term_name WHEN 'Fall' THEN 'F' WHEN 'Spring' THEN 'S' ELSE 'U' END + RIGHT(CAST(YEAR(start_date) AS VARCHAR(4)), 2), semester_id FROM dbo.Semesters;
CREATE TABLE #off (offering_id INT PRIMARY KEY, lbl VARCHAR(3), course VARCHAR(12), section VARCHAR(5));
INSERT #off
SELECT o.offering_id, CASE s.term_name WHEN 'Fall' THEN 'F' WHEN 'Spring' THEN 'S' ELSE 'U' END + RIGHT(CAST(YEAR(s.start_date) AS VARCHAR(4)), 2), c.course_code, o.section_code
FROM dbo.Course_Offerings o JOIN dbo.Semesters s ON s.semester_id = o.semester_id JOIN dbo.Courses c ON c.course_id = o.course_id;
INSERT #id(name, val) SELECT 'o_' + lbl + '_' + course + '_' + section, offering_id FROM #off;
INSERT #id(name, val)
SELECT 'e_' + u.username + '_' + f.lbl + '_' + f.course, e.enrollment_id
FROM dbo.Enrollments e JOIN #off f ON f.offering_id = e.offering_id JOIN dbo.Students s ON s.student_id = e.student_id JOIN dbo.Users u ON u.user_id = s.user_id;
GO
/* =========================================================================================================
   A. Demo-data integrity and calculations (read-only)
   ========================================================================================================= */
DECLARE @n INT = (SELECT COUNT(*) FROM sys.tables WHERE schema_id = SCHEMA_ID('dbo'));
DECLARE @chk_ok BIT, @chk_detail NVARCHAR(400);   -- EXEC accepts only constants/variables
SET @chk_ok = CASE WHEN @n = 25 THEN 1 ELSE 0 END;
SET @chk_detail = @n;
EXEC #check 'T01', N'Schema has exactly 25 tables (24 Phase 1 + Grade_Correction_Requests)', @chk_ok, @chk_detail;

-- every graded enrollment has the planned final score and letter (rules: ROUND(SUM(score/max*weight),2), band lookup)
CREATE TABLE #exp (un VARCHAR(20), lbl VARCHAR(3), course VARCHAR(12), score DECIMAL(5,2), letter VARCHAR(2));
INSERT #exp VALUES
 ('mert','F23','COME101',88,'BA'),('mert','F23','MATH101',76,'CB'),('mert','S24','COME102',92,'AA'),('mert','F24','COME201',81,'BB'),('mert','S25','COME301',70,'CC'),('mert','F25','COME302',79,'CB'),
 ('ayse','F24','COME101',95,'AA'),('ayse','S25','COME102',84,'BB'),('ayse','F25','COME201',45,'FF'),('ayse','S26','COME201',78,'CB'),
 ('burak','F24','COME101',85,'BA'),('burak','S25','COME102',86,'BA'),('burak','F25','COME102',62,'DC'),
 ('cem','F25','COME101',60,'DC'),('cem','F25','MATH101',55,'FF'),('cem','S26','COME102',70,'CC'),
 ('fatma','F24','COME101',70,'CC'),('fatma','S25','COME102',65,'DC'),('fatma','F25','COME201',40,'FF'),('fatma','F25','MATH101',62,'DC'),
 ('gokhan','F24','COME101',75,'CB'),('gokhan','S25','COME102',80,'BB'),('gokhan','S26','COME201',62,'DC');
SELECT @n = COUNT(*) FROM #exp x
WHERE EXISTS (SELECT 1 FROM dbo.Enrollments e JOIN #off f ON f.offering_id = e.offering_id
              JOIN dbo.Students s ON s.student_id = e.student_id JOIN dbo.Users u ON u.user_id = s.user_id
              JOIN dbo.Final_Grades fg ON fg.enrollment_id = e.enrollment_id AND fg.is_current = 1
              JOIN dbo.Grade_Scales g ON g.grade_scale_id = fg.grade_scale_id
              WHERE u.username = x.un AND f.lbl = x.lbl AND f.course = x.course AND e.enrollment_status = 'Completed'
                AND fg.final_score = x.score AND g.letter_grade = x.letter);
SET @chk_ok = CASE WHEN @n = 23 THEN 1 ELSE 0 END;
SET @chk_detail = @n;
EXEC #check 'T02', N'All 23 demo final scores and letters match the planned values', @chk_ok, @chk_detail;

-- class average + difficulty (Phase 1: Hard 0-49.99, Medium 50-69.99, Easy 70-100; 70.00 is a boundary case)
CREATE TABLE #expd (lbl VARCHAR(3), course VARCHAR(12), avg_score DECIMAL(5,2), band VARCHAR(20));
INSERT #expd VALUES ('F25','COME201',42.50,'Hard'),('F25','COME101',60.00,'Medium'),('S25','COME102',78.75,'Easy'),('F24','COME101',81.25,'Easy'),
 ('F23','COME101',88.00,'Easy'),('F23','MATH101',76.00,'Easy'),('S24','COME102',92.00,'Easy'),('F24','COME201',81.00,'Easy'),('S25','COME301',70.00,'Easy'),
 ('F25','COME302',79.00,'Easy'),('F25','COME102',62.00,'Medium'),('F25','MATH101',58.50,'Medium'),('S26','COME102',70.00,'Easy'),('S26','COME201',70.00,'Easy');
SELECT @n = COUNT(*) FROM #expd x JOIN #off f ON f.lbl = x.lbl AND f.course = x.course AND f.section = 'A'
JOIN dbo.vw_OfferingDifficulty d ON d.offering_id = f.offering_id
WHERE d.class_average = x.avg_score AND d.difficulty = x.band;
SET @chk_ok = CASE WHEN @n = 14 THEN 1 ELSE 0 END;
SET @chk_detail = @n;
EXEC #check 'T03', N'Class averages and difficulty bands match for all 14 graded offerings (incl. 70.00 boundary = Easy)', @chk_ok, @chk_detail;

DECLARE @nc VARCHAR(20), @ca DECIMAL(5,2), @o INT = (SELECT val FROM #id WHERE name = 'o_F26_COME301_A');
SELECT @nc = difficulty, @ca = class_average FROM dbo.vw_OfferingDifficulty WHERE offering_id = @o;
SET @chk_ok = CASE WHEN @nc = 'Not classified' AND @ca IS NULL THEN 1 ELSE 0 END;
SET @chk_detail = @nc;
EXEC #check 'T04', N'Offering with no grades is "Not classified" with NULL class average', @chk_ok, @chk_detail;

-- cumulative GPA under the three repeat policies (end point = most recent semester)
DECLARE @last INT = (SELECT TOP 1 semester_id FROM dbo.Semesters ORDER BY start_date DESC, semester_id DESC);
DECLARE @ay INT = (SELECT val FROM #id WHERE name = 'st_ayse'), @bu INT = (SELECT val FROM #id WHERE name = 'st_burak'), @me INT = (SELECT val FROM #id WHERE name = 'st_mert');
DECLARE @a1 DECIMAL(4,2), @a2 DECIMAL(4,2), @a3 DECIMAL(4,2), @b1 DECIMAL(4,2), @b2 DECIMAL(4,2), @b3 DECIMAL(4,2), @m1 DECIMAL(4,2), @m2 DECIMAL(4,2), @m3 DECIMAL(4,2), @bc DECIMAL(6,1);
SELECT @a1 = cumulative_gpa FROM dbo.fn_CumulativeAt(@ay, @last, 'LATEST'); SELECT @a2 = cumulative_gpa FROM dbo.fn_CumulativeAt(@ay, @last, 'BEST'); SELECT @a3 = cumulative_gpa FROM dbo.fn_CumulativeAt(@ay, @last, 'ALL');
SELECT @b1 = cumulative_gpa, @bc = counted_credits FROM dbo.fn_CumulativeAt(@bu, @last, 'LATEST'); SELECT @b2 = cumulative_gpa FROM dbo.fn_CumulativeAt(@bu, @last, 'BEST'); SELECT @b3 = cumulative_gpa FROM dbo.fn_CumulativeAt(@bu, @last, 'ALL');
SELECT @m1 = cumulative_gpa FROM dbo.fn_CumulativeAt(@me, @last, 'LATEST'); SELECT @m2 = cumulative_gpa FROM dbo.fn_CumulativeAt(@me, @last, 'BEST'); SELECT @m3 = cumulative_gpa FROM dbo.fn_CumulativeAt(@me, @last, 'ALL');
SET @chk_ok = CASE WHEN @a1 = 3.17 AND @a2 = 3.17 AND @a3 = 2.38 THEN 1 ELSE 0 END;
SET @chk_detail = @a1;
EXEC #check 'T05', N'Repeated course (Ayse): cumulative GPA LATEST 3.17 / BEST 3.17 / ALL 2.38', @chk_ok, @chk_detail;
SET @chk_ok = CASE WHEN @b1 = 2.25 AND @bc = 8 AND @b2 = 3.50 AND @b3 = 2.67 THEN 1 ELSE 0 END;
SET @chk_detail = @b1;
EXEC #check 'T06', N'Repeated course (Burak): LATEST 2.25 (8 credits) / BEST 3.50 / ALL 2.67 - the three policies differ', @chk_ok, @chk_detail;
SET @chk_ok = CASE WHEN @m1 = 2.92 AND @m2 = 2.92 AND @m3 = 2.92 THEN 1 ELSE 0 END;
SET @chk_detail = @m1;
EXEC #check 'T07', N'No repeats (Mert): all three policies give 2.92', @chk_ok, @chk_detail;
-- the configured policy is LATEST
SET @chk_ok = CASE WHEN dbo.fn_RepeatPolicy() = 'LATEST' THEN 1 ELSE 0 END;
SET @chk_detail = dbo.fn_RepeatPolicy();
EXEC #check 'T08', N'System repeat_policy is LATEST and fn_RepeatPolicy reads it', @chk_ok, @chk_detail;

-- cumulative progression is recomputed at each endpoint (not a naive running total)
DECLARE @p1 DECIMAL(4,2), @p2 DECIMAL(4,2), @p3 DECIMAL(4,2), @p4 DECIMAL(4,2);
SELECT @p1 = cumulative_gpa FROM dbo.fn_CumulativeAt(@ay, (SELECT val FROM #id WHERE name = 's_F24'), 'LATEST');
SELECT @p2 = cumulative_gpa FROM dbo.fn_CumulativeAt(@ay, (SELECT val FROM #id WHERE name = 's_S25'), 'LATEST');
SELECT @p3 = cumulative_gpa FROM dbo.fn_CumulativeAt(@ay, (SELECT val FROM #id WHERE name = 's_F25'), 'LATEST');
SELECT @p4 = cumulative_gpa FROM dbo.fn_CumulativeAt(@ay, (SELECT val FROM #id WHERE name = 's_S26'), 'LATEST');
SET @chk_ok = CASE WHEN @p1 = 4.00 AND @p2 = 3.50 AND @p3 = 2.33 AND @p4 = 3.17 THEN 1 ELSE 0 END;
SET @chk_detail = CONCAT(@p1, ' ', @p2, ' ', @p3, ' ', @p4);
EXEC #check 'T09', N'Ayse cumulative progression (LATEST) F24..S26 = 4.00, 3.50, 2.33, 3.17', @chk_ok, @chk_detail;

-- semester average (credit-weighted percentage) and semester GPA
DECLARE @sa DECIMAL(6,2), @sg DECIMAL(4,2), @sa2 DECIMAL(6,2), @sg2 DECIMAL(4,2);
SELECT @sa = semester_average, @sg = semester_gpa FROM dbo.vw_SemesterStats WHERE student_id = @me AND semester_id = (SELECT val FROM #id WHERE name = 's_F23');
SELECT @sa2 = semester_average, @sg2 = semester_gpa FROM dbo.vw_SemesterStats WHERE student_id = (SELECT val FROM #id WHERE name = 'st_cem') AND semester_id = (SELECT val FROM #id WHERE name = 's_F25');
SET @chk_ok = CASE WHEN @sa = 82.00 AND @sg = 3.00 AND @sa2 = 57.50 AND @sg2 = 0.50 THEN 1 ELSE 0 END;
SET @chk_detail = CONCAT(@sa, ' ', @sg, ' ', @sa2, ' ', @sg2);
EXEC #check 'T10', N'Semester stats: Mert F23 avg 82.00 / GPA 3.00; Cem F25 avg 57.50 / GPA 0.50', @chk_ok, @chk_detail;

-- attendance: excused NOT counted (F25 COME201) vs counted (S25 COME102)
DECLARE @u INT, @rem INT, @rec INT, @exp INT, @inc BIT, @lim BIT, @e INT;
SELECT @e = val FROM #id WHERE name = 'e_ayse_F25_COME201';
SELECT @u = used_absences, @rem = remaining_absences, @rec = recorded_sessions, @exp = expected_sessions, @inc = is_incomplete, @lim = limit_exceeded FROM dbo.vw_AttendanceSummary WHERE enrollment_id = @e;
SET @chk_ok = CASE WHEN @u = 2 AND @rem = 1 AND @rec = 5 AND @exp = 6 AND @inc = 1 AND @lim = 0 THEN 1 ELSE 0 END;
SET @chk_detail = CONCAT(@u, ' ', @rem, ' ', @rec, ' ', @exp);
EXEC #check 'T11', N'Attendance, excused_counts=0 (Ayse COME201): used 2, remaining 1, recorded 5 of 6, incomplete, not exceeded', @chk_ok, @chk_detail;
SELECT @e = val FROM #id WHERE name = 'e_fatma_F25_COME201';
SELECT @u = used_absences, @rem = remaining_absences, @lim = limit_exceeded FROM dbo.vw_AttendanceSummary WHERE enrollment_id = @e;
SET @chk_ok = CASE WHEN @u = 4 AND @rem = -1 AND @lim = 1 THEN 1 ELSE 0 END;
SET @chk_detail = CONCAT(@u, ' ', @rem);
EXEC #check 'T12', N'Attendance: Fatma 4 absences vs limit 3 -> remaining -1, limit exceeded', @chk_ok, @chk_detail;
SELECT @e = val FROM #id WHERE name = 'e_burak_S25_COME102';
SELECT @u = used_absences, @rem = remaining_absences, @rec = recorded_sessions, @exp = expected_sessions, @inc = is_incomplete, @lim = limit_exceeded FROM dbo.vw_AttendanceSummary WHERE enrollment_id = @e;
SET @chk_ok = CASE WHEN @u = 2 AND @rem = 0 AND @rec = 4 AND @exp = 4 AND @inc = 0 AND @lim = 0 THEN 1 ELSE 0 END;
SET @chk_detail = CONCAT(@u, ' ', @rem);
EXEC #check 'T13', N'Attendance, excused_counts=1 (Burak COME102): Absent + Excused = 2 used, remaining 0, complete', @chk_ok, @chk_detail;
-- the same raw rows give a different balance depending on the flag
DECLARE @abs INT, @excd INT;
SELECT @abs = SUM(CASE WHEN attendance_status = 'Absent' THEN 1 ELSE 0 END), @excd = SUM(CASE WHEN attendance_status = 'Excused' THEN 1 ELSE 0 END)
FROM dbo.Attendance_Records WHERE enrollment_id = @e;
SET @chk_ok = CASE WHEN @abs = 1 AND @excd = 1 THEN 1 ELSE 0 END;
SET @chk_detail = CONCAT(@abs, ' ', @excd);
EXEC #check 'T14', N'Flag matters: Burak raw Absent=1, Excused=1; flag 1 counts both, flag 0 would count only 1', @chk_ok, @chk_detail;
GO
/* =========================================================================================================
   B. Graduated student, graduation review, graduation permissions
   ========================================================================================================= */
DECLARE @me INT = (SELECT val FROM #id WHERE name = 'st_mert'), @um INT = (SELECT val FROM #id WHERE name = 'u_mert');
DECLARE @login TABLE (user_id INT, username NVARCHAR(50), password_hash VARBINARY(256), account_status VARCHAR(10), roles NVARCHAR(400), student_id INT, instructor_id INT);
INSERT @login EXEC dbo.usp_GetLoginInfo N'mert';
DECLARE @acct VARCHAR(10), @stat VARCHAR(12) = (SELECT academic_status FROM dbo.Students WHERE student_id = @me);
SELECT @acct = account_status FROM @login;
DECLARE @chk_ok BIT, @chk_detail NVARCHAR(400);   -- EXEC accepts only constants/variables
SET @chk_ok = CASE WHEN @stat = 'Graduated' AND @acct = 'Active' THEN 1 ELSE 0 END;
SET @chk_detail = CONCAT(@stat, ' ', @acct);
EXEC #check 'T15', N'Graduated student: academic_status Graduated, account still Active (login data returned)', @chk_ok, @chk_detail;
SET @chk_ok = CASE WHEN dbo.fn_CanViewStudent(@um, @me) = 1 THEN 1 ELSE 0 END;
SET @chk_detail = NULL;
EXEC #check 'T16', N'Graduated student can still view own transcript (fn_CanViewStudent = 1)', @chk_ok, @chk_detail;
SET @chk_ok = CASE WHEN dbo.fn_CanViewStudent(@um, (SELECT val FROM #id WHERE name = 'st_ayse')) = 0 THEN 1 ELSE 0 END;
SET @chk_detail = NULL;
EXEC #check 'T17', N'A student cannot view another student''s transcript', @chk_ok, @chk_detail;
EXEC #expect_ok 'T18', N'Graduated student: usp_GetTranscript runs for the student themself', N'EXEC dbo.usp_GetTranscript {u_mert}, {st_mert};';
DECLARE @cc DECIMAL(6,1), @rc DECIMAL(5,1), @g DECIMAL(4,2), @ip INT;
SELECT @cc = completed_credits, @rc = required_credits, @g = cumulative_gpa, @ip = in_progress_enrollments FROM dbo.vw_GraduationReview WHERE student_id = @me;
SET @chk_ok = CASE WHEN @cc = 24 AND @rc = 240 AND @g = 2.92 AND @ip = 0 THEN 1 ELSE 0 END;
SET @chk_detail = CONCAT(@cc, ' ', @rc, ' ', @g, ' ', @ip);
EXEC #check 'T19', N'Graduation review (Mert): 24 completed credits, 240 required, GPA 2.92, 0 in progress', @chk_ok, @chk_detail;
SELECT @cc = completed_credits, @ip = in_progress_enrollments FROM dbo.vw_GraduationReview WHERE student_id = (SELECT val FROM #id WHERE name = 'st_ayse');
SET @chk_ok = CASE WHEN @cc = 12 THEN 1 ELSE 0 END;
SET @chk_detail = @cc;
EXEC #check 'T20', N'Graduation review (Ayse): 12 completed credits (COME101, COME102, COME201 once each)', @chk_ok, @chk_detail;
EXEC #expect_error 'T21', N'Instructor cannot graduate a student', N'EXEC dbo.usp_GraduateStudent {u_instr_a}, {st_ayse}, {s_S26};', 50090;
EXEC #expect_error 'T22', N'Administrator cannot graduate a student (Registrar only)', N'EXEC dbo.usp_GraduateStudent {u_admin}, {st_ayse}, {s_S26};', 50090;
EXEC #expect_error 'T23', N'The student cannot graduate themself', N'EXEC dbo.usp_GraduateStudent {u_ayse}, {st_ayse}, {s_S26};', 50090;
EXEC #expect_error 'T24', N'An already Graduated student cannot be graduated again', N'EXEC dbo.usp_GraduateStudent {u_registrar1}, {st_mert}, {s_F25};', 50092;
EXEC #expect_error 'T25', N'Graduation semester before admission semester is rejected (chronology)', N'EXEC dbo.usp_GraduateStudent {u_registrar1}, {st_cem}, {s_F24};', 50094;
DECLARE @still VARCHAR(12) = (SELECT academic_status FROM dbo.Students WHERE student_id = (SELECT val FROM #id WHERE name = 'st_ayse'));
SET @chk_ok = CASE WHEN @still = 'Active' THEN 1 ELSE 0 END;
SET @chk_detail = @still;
EXEC #check 'T26', N'No auto-graduation: failed attempts left Ayse Active', @chk_ok, @chk_detail;
GO
/* =========================================================================================================
   C. Prerequisites, registration rules (capacity, A9, window, role), re-entry
   ========================================================================================================= */
DECLARE @n INT;
EXEC #expect_error 'T27', N'Prerequisite cycle COME101 <- COME302 is rejected', N'EXEC dbo.usp_AddPrerequisite {u_admin}, {c_COME101}, {c_COME302};';
SELECT @n = COUNT(*) FROM dbo.Course_Prerequisites WHERE course_id = (SELECT val FROM #id WHERE name = 'c_COME101');
DECLARE @chk_ok BIT, @chk_detail NVARCHAR(400);   -- EXEC accepts only constants/variables
SET @chk_ok = CASE WHEN @n = 0 THEN 1 ELSE 0 END;
SET @chk_detail = @n;
EXEC #check 'T28', N'The rejected cyclic prerequisite row was not stored', @chk_ok, @chk_detail;
EXEC #expect_error 'T29', N'A course cannot be its own prerequisite', N'EXEC dbo.usp_AddPrerequisite {u_admin}, {c_COME201}, {c_COME201};';
EXEC #expect_ok 'T30', N'A valid acyclic prerequisite can be added (COME301 needs MATH101)', N'EXEC dbo.usp_AddPrerequisite {u_admin}, {c_COME301}, {c_MATH101};';
EXEC #expect_ok 'T31', N'...and removed again', N'EXEC dbo.usp_RemovePrerequisite {u_admin}, {c_COME301}, {c_MATH101};';
EXEC #expect_error 'T32', N'A non-Administrator cannot change prerequisites', N'EXEC dbo.usp_AddPrerequisite {u_registrar1}, {c_COME301}, {c_MATH101};', 50001;

-- registration
EXEC #expect_ok    'T33', N'Burak (passed COME102) registers for COME201 (capacity 1)', N'EXEC dbo.usp_RegisterStudent {u_burak}, {st_burak}, {o_F26_COME201_A};';
EXEC #expect_error 'T34', N'Cem is rejected: offering is full (capacity)', N'EXEC dbo.usp_RegisterStudent {u_cem}, {st_cem}, {o_F26_COME201_A};', 50051;
EXEC #expect_error 'T35', N'Gokhan is rejected for COME302: MATH101 prerequisite not passed', N'EXEC dbo.usp_RegisterStudent {u_gokhan}, {st_gokhan}, {o_F26_COME302_A};', 50052;
EXEC #expect_error 'T36', N'Graduated student cannot register (must be Active)', N'EXEC dbo.usp_RegisterStudent {u_mert}, {st_mert}, {o_F26_COME101_A};', 50044;
EXEC #expect_error 'T37', N'A student cannot register someone else', N'EXEC dbo.usp_RegisterStudent {u_cem}, {st_burak}, {o_F26_COME101_A};', 50041;
EXEC #expect_error 'T38', N'A student cannot override the registration window', N'EXEC dbo.usp_RegisterStudent {u_ayse}, {st_ayse}, {o_F26_COME301_A}, 1;', 50042;
EXEC #expect_ok    'T39', N'Ayse registers for COME301 section A (COME201 passed on retake)', N'EXEC dbo.usp_RegisterStudent {u_ayse}, {st_ayse}, {o_F26_COME301_A};';
EXEC #expect_error 'T40', N'A9: Ayse cannot also register for COME301 section B in the same semester', N'EXEC dbo.usp_RegisterStudent {u_ayse}, {st_ayse}, {o_F26_COME301_B};', 50049;
EXEC #expect_error 'T41', N'Registering twice for the same offering is rejected', N'EXEC dbo.usp_RegisterStudent {u_ayse}, {st_ayse}, {o_F26_COME301_A};', 50050;

-- Dropped rows free the place; re-entry; capacity again
DECLARE @e INT = (SELECT enrollment_id FROM dbo.Enrollments WHERE student_id = (SELECT val FROM #id WHERE name = 'st_burak') AND offering_id = (SELECT val FROM #id WHERE name = 'o_F26_COME201_A'));
DECLARE @sql NVARCHAR(200) = CONCAT(N'EXEC dbo.usp_DropEnrollment {u_burak}, ', @e, N';');
EXEC #expect_ok    'T42', N'Burak drops his enrollment inside the window (no results yet)', @sql;
EXEC #expect_ok    'T43', N'Cem can now take the freed place (Dropped rows do not consume capacity)', N'EXEC dbo.usp_RegisterStudent {u_cem}, {st_cem}, {o_F26_COME201_A};';
EXEC #expect_error 'T44', N'Burak re-entering is rejected again: full', N'EXEC dbo.usp_RegisterStudent {u_burak}, {st_burak}, {o_F26_COME201_A};', 50051;
DECLARE @n2 INT = (SELECT COUNT(*) FROM dbo.Enrollments WHERE enrollment_id = @e AND enrollment_status = 'Dropped');
EXEC #check 'T45', N'The Dropped enrollment row still exists (soft state, history kept)', @n2, NULL;

-- registration window: an Open offering whose window already closed
DECLARE @admin INT = (SELECT val FROM #id WHERE name = 'u_admin'), @ia INT = (SELECT val FROM #id WHERE name = 'i_a'), @sch INT = (SELECT TOP 1 grading_scheme_id FROM dbo.Grading_Schemes WHERE scheme_status = 'Published');
DECLARE @oc INT, @w1 DATETIME2 = DATEADD(DAY, -30, SYSUTCDATETIME()), @w2 DATETIME2 = DATEADD(DAY, -10, SYSUTCDATETIME());
DECLARE @c102 INT = (SELECT val FROM #id WHERE name = 'c_COME102'), @sF26 INT = (SELECT val FROM #id WHERE name = 's_F26'), @c101 INT = (SELECT val FROM #id WHERE name = 'c_COME101');
EXEC dbo.usp_CreateOffering @admin, @c102, @sF26, 'A', @sch, 10, @w1, @w2, 4, 0, @oc OUTPUT;
EXEC dbo.usp_AssignInstructor @admin, @oc, @ia, 'Lecturer';
EXEC dbo.usp_SetOfferingStatus @admin, @oc, 'Open';
INSERT #id(name, val) VALUES ('o_F26_COME102_A', @oc);
EXEC #expect_error 'T46', N'Registration outside the window is rejected for the student', N'EXEC dbo.usp_RegisterStudent {u_gokhan}, {st_gokhan}, {o_F26_COME102_A};', 50048;
EXEC #expect_ok    'T47', N'The Registrar may override the window', N'EXEC dbo.usp_RegisterStudent {u_registrar1}, {st_gokhan}, {o_F26_COME102_A}, 1;';
-- an offering with no instructor cannot be opened
DECLARE @oz INT;
EXEC dbo.usp_CreateOffering @admin, @c101, @sF26, 'Z', @sch, 5, @w1, @w2, 4, 0, @oz OUTPUT;
INSERT #id(name, val) VALUES ('o_F26_COME101_Z', @oz);
EXEC #expect_error 'T48', N'Opening an offering without an instructor is rejected', N'EXEC dbo.usp_SetOfferingStatus {u_admin}, {o_F26_COME101_Z}, ''Open'';', 50032;
GO
/* =========================================================================================================
   D. Grading schemes, role checks, application-role security
   ========================================================================================================= */
EXEC #expect_error 'T49', N'Only an Administrator creates offerings', N'DECLARE @x INT; EXEC dbo.usp_CreateOffering {u_registrar1}, {c_COME101}, {s_F26}, ''Q'', 1, 5, NULL, NULL, 4, 0, @x OUTPUT;', 50001;
EXEC #expect_error 'T50', N'Draft scheme with a gap (50 -> 60) cannot be published',
    N'DECLARE @s INT; EXEC dbo.usp_CreateGradingScheme {u_admin}, N''Gap test'', 1, @s OUTPUT;
      EXEC dbo.usp_AddGradeBand {u_admin}, @s, ''FF'', 0, 50, 0, 0; EXEC dbo.usp_AddGradeBand {u_admin}, @s, ''AA'', 60, 100, 4, 1;
      EXEC dbo.usp_PublishGradingScheme {u_admin}, @s;', 50011;
DECLARE @pub INT = (SELECT grading_scheme_id FROM dbo.Grading_Schemes WHERE scheme_name = N'Standard 4.0 scale' AND version_number = 1);
DECLARE @s2 NVARCHAR(400) = CONCAT(N'UPDATE dbo.Grade_Scales SET grade_point = 1.00 WHERE grading_scheme_id = ', @pub, N' AND letter_grade = ''AA'';');
EXEC #expect_error 'T51', N'A Published scheme''s bands cannot be edited', @s2;
SET @s2 = CONCAT(N'UPDATE dbo.Grading_Schemes SET scheme_status = ''Draft'' WHERE grading_scheme_id = ', @pub, N';');
EXEC #expect_error 'T52', N'A Published scheme cannot go back to Draft', @s2;
SET @s2 = CONCAT(N'EXEC dbo.usp_AddGradeBand {u_admin}, ', @pub, N', ''ZZ'', 0, 0, 0, 0;');
EXEC #expect_error 'T53', N'A band cannot be added to a Published scheme', @s2;
DECLARE @gp DECIMAL(3,2) = (SELECT grade_point FROM dbo.Grade_Scales WHERE grading_scheme_id = @pub AND letter_grade = 'AA');
DECLARE @chk_ok BIT, @chk_detail NVARCHAR(400);   -- EXEC accepts only constants/variables
SET @chk_ok = CASE WHEN @gp = 4.00 THEN 1 ELSE 0 END;
SET @chk_detail = @gp;
EXEC #check 'T54', N'AA is still worth 4.00 after the blocked edits', @chk_ok, @chk_detail;
EXEC #expect_error 'T55', N'Only an Administrator can change system settings', N'EXEC dbo.usp_SetSystemSetting {u_instr_a}, ''repeat_policy'', N''BEST'';', 50100;

-- application role: no direct DML, no password hashes, procedures still work (ownership chaining)
IF DATABASE_PRINCIPAL_ID(N'app_test') IS NOT NULL DROP USER app_test;
CREATE USER app_test WITHOUT LOGIN;
ALTER ROLE app_service ADD MEMBER app_test;
DECLARE @e1 INT, @e2 INT, @e3 INT, @e4 INT, @e5 INT, @proc_ok BIT = 0, @x VARBINARY(256), @fgx INT;
DECLARE @t TABLE (user_id INT, username NVARCHAR(50), password_hash VARBINARY(256), account_status VARCHAR(10), roles NVARCHAR(400), student_id INT, instructor_id INT);
EXECUTE AS USER = 'app_test';
BEGIN TRY INSERT dbo.Roles(role_name) VALUES (N'Hacker'); END TRY BEGIN CATCH SET @e1 = ERROR_NUMBER(); END CATCH
BEGIN TRY UPDATE dbo.Final_Grades SET final_score = 100; END TRY BEGIN CATCH SET @e2 = ERROR_NUMBER(); END CATCH
BEGIN TRY SELECT TOP (1) @x = password_hash FROM dbo.Users; END TRY BEGIN CATCH SET @e3 = ERROR_NUMBER(); END CATCH
BEGIN TRY DELETE dbo.Enrollments; END TRY BEGIN CATCH SET @e4 = ERROR_NUMBER(); END CATCH
BEGIN TRY EXEC dbo.usp_IssueFinalGrade 1, 1, N'bypass', 100, @fgx OUTPUT; END TRY BEGIN CATCH SET @e5 = ERROR_NUMBER(); END CATCH
BEGIN TRY INSERT @t EXEC dbo.usp_GetLoginInfo N'ayse'; IF EXISTS (SELECT 1 FROM @t) SET @proc_ok = 1; END TRY BEGIN CATCH SET @proc_ok = 0; END CATCH
REVERT;
SET @chk_ok = CASE WHEN @e1 = 229 THEN 1 ELSE 0 END;
SET @chk_detail = @e1;
EXEC #check 'T56', N'app_service: direct INSERT denied (229)', @chk_ok, @chk_detail;
SET @chk_ok = CASE WHEN @e2 = 229 THEN 1 ELSE 0 END;
SET @chk_detail = @e2;
EXEC #check 'T57', N'app_service: direct UPDATE of grades denied (229)', @chk_ok, @chk_detail;
SET @chk_ok = CASE WHEN @e3 = 229 THEN 1 ELSE 0 END;
SET @chk_detail = @e3;
EXEC #check 'T58', N'app_service: cannot SELECT password hashes from Users (229)', @chk_ok, @chk_detail;
SET @chk_ok = CASE WHEN @e4 = 229 THEN 1 ELSE 0 END;
SET @chk_detail = @e4;
EXEC #check 'T59', N'app_service: direct DELETE denied (229)', @chk_ok, @chk_detail;
EXEC #check 'T60', N'app_service: stored procedures still work through ownership chaining', @proc_ok, NULL;
-- added with the security fix in 06_security.sql / usp_IssueFinalGrade
SET @chk_ok = CASE WHEN @e5 = 229 THEN 1 ELSE 0 END;
SET @chk_detail = @e5;
EXEC #check 'T110', N'app_service: the internal usp_IssueFinalGrade cannot be executed directly (229)', @chk_ok, @chk_detail;
EXEC #expect_error 'T111', N'usp_IssueFinalGrade refuses to run outside an authorizing caller''s transaction', N'DECLARE @f INT; EXEC dbo.usp_IssueFinalGrade {e_cem_F25_COME101}, {u_admin}, N''bypass'', 100, @f OUTPUT;', 50135;
DROP USER app_test;
GO
/* =========================================================================================================
   E. Missing scores block finalization; score validation; weights
   ========================================================================================================= */
DECLARE @n INT;
EXEC #expect_ok 'T61', N'Fatma registers for COME101 (F26)', N'EXEC dbo.usp_RegisterStudent {u_fatma}, {st_fatma}, {o_F26_COME101_A};';
DECLARE @oF INT = (SELECT val FROM #id WHERE name = 'o_F26_COME101_A');
DECLARE @eF INT = (SELECT enrollment_id FROM dbo.Enrollments WHERE student_id = (SELECT val FROM #id WHERE name = 'st_fatma') AND offering_id = @oF);
DECLARE @aM INT = (SELECT assessment_id FROM dbo.Assessments WHERE offering_id = @oF AND assessment_name = N'Midterm');
DECLARE @aF INT = (SELECT assessment_id FROM dbo.Assessments WHERE offering_id = @oF AND assessment_name = N'Final');
INSERT #id(name, val) VALUES ('e_fatma_F26_COME101', @eF), ('a_F26_mid', @aM), ('a_F26_fin', @aF);
EXEC #expect_error 'T62', N'Score above the assessment maximum is rejected', N'EXEC dbo.usp_RecordAssessmentResult {u_instr_a}, {e_fatma_F26_COME101}, {a_F26_mid}, 101;';
SELECT @n = COUNT(*) FROM dbo.Assessment_Results WHERE enrollment_id = @eF;
DECLARE @chk_ok BIT, @chk_detail NVARCHAR(400);   -- EXEC accepts only constants/variables
SET @chk_ok = CASE WHEN @n = 0 THEN 1 ELSE 0 END;
SET @chk_detail = @n;
EXEC #check 'T63', N'...and nothing was stored', @chk_ok, @chk_detail;
EXEC #expect_error 'T64', N'Another instructor (instr_b) cannot enter scores for this offering', N'EXEC dbo.usp_RecordAssessmentResult {u_instr_b}, {e_fatma_F26_COME101}, {a_F26_mid}, 70;', 50121;
EXEC #expect_ok 'T65', N'Assigned instructor enters the midterm (70)', N'EXEC dbo.usp_RecordAssessmentResult {u_instr_a}, {e_fatma_F26_COME101}, {a_F26_mid}, 70;';
EXEC #expect_error 'T66', N'Finalization is blocked while the Final score is missing', N'EXEC dbo.usp_FinalizeEnrollment {u_instr_a}, {e_fatma_F26_COME101};';
DECLARE @st VARCHAR(10) = (SELECT enrollment_status FROM dbo.Enrollments WHERE enrollment_id = @eF);
SELECT @n = COUNT(*) FROM dbo.Final_Grades WHERE enrollment_id = @eF;
SET @chk_ok = CASE WHEN @st = 'Registered' AND @n = 0 THEN 1 ELSE 0 END;
SET @chk_detail = @st;
EXEC #check 'T67', N'...enrollment stays Registered and no final grade exists', @chk_ok, @chk_detail;
EXEC #expect_error 'T68', N'A second initial score for the same assessment is rejected (must be a correction request)', N'EXEC dbo.usp_RecordAssessmentResult {u_instr_a}, {e_fatma_F26_COME101}, {a_F26_mid}, 75;', 50124;
EXEC #expect_ok 'T69', N'Final score entered (90)', N'EXEC dbo.usp_RecordAssessmentResult {u_instr_a}, {e_fatma_F26_COME101}, {a_F26_fin}, 90;';
EXEC #expect_ok 'T70', N'Finalization now succeeds', N'EXEC dbo.usp_FinalizeEnrollment {u_instr_a}, {e_fatma_F26_COME101};';
DECLARE @fs DECIMAL(5,2), @lt VARCHAR(2);
SELECT @fs = f.final_score, @lt = g.letter_grade FROM dbo.Final_Grades f JOIN dbo.Grade_Scales g ON g.grade_scale_id = f.grade_scale_id WHERE f.enrollment_id = @eF AND f.is_current = 1;
SET @chk_ok = CASE WHEN @fs = 82.00 AND @lt = 'BB' THEN 1 ELSE 0 END;
SET @chk_detail = CONCAT(@fs, ' ', @lt);
EXEC #check 'T71', N'Final score = 70*0.40 + 90*0.60 = 82.00 -> BB', @chk_ok, @chk_detail;
SET @st = (SELECT enrollment_status FROM dbo.Enrollments WHERE enrollment_id = @eF);
SET @chk_ok = CASE WHEN @st = 'Completed' THEN 1 ELSE 0 END;
SET @chk_detail = @st;
EXEC #check 'T72', N'Enrollment is now Completed', @chk_ok, @chk_detail;
-- assessment definitions freeze once grades exist (weights total 100 already; direct insert hits the freeze trigger)
EXEC #expect_error 'T73', N'Assessment definitions are frozen after the first grade (trigger)',
    N'INSERT dbo.Assessments(offering_id, assessment_name, assessment_type, weight_percent, max_score) VALUES ({o_F26_COME101_A}, N''Late quiz'', ''Quiz'', 1, 10);', 50311;
EXEC #expect_error 'T74', N'Assessment weights cannot exceed 100 in total', N'DECLARE @x INT; EXEC dbo.usp_CreateAssessment {u_instr_a}, {o_F26_COME301_A}, N''Extra'', ''Quiz'', 10, 100, NULL, @x OUTPUT;', 50111;
GO
/* =========================================================================================================
   F. Grade corrections: Instructor requests, Registrar approves, full history kept
   ========================================================================================================= */
DECLARE @n INT, @rq INT;
DECLARE @oS INT = (SELECT val FROM #id WHERE name = 'o_S25_COME102_A');
DECLARE @eG INT = (SELECT val FROM #id WHERE name = 'e_gokhan_S25_COME102');
DECLARE @aMid INT = (SELECT assessment_id FROM dbo.Assessments WHERE offering_id = @oS AND assessment_name = N'Midterm');
DECLARE @uAdmin INT = (SELECT val FROM #id WHERE name = 'u_admin');
DECLARE @uA INT = (SELECT val FROM #id WHERE name = 'u_instr_a'), @uB INT = (SELECT val FROM #id WHERE name = 'u_instr_b'), @uR INT = (SELECT val FROM #id WHERE name = 'u_registrar1');
INSERT #id(name, val) VALUES ('a_S25_mid', @aMid);

EXEC #expect_error 'T75', N'An instructor not assigned to the offering cannot request a correction', N'DECLARE @r INT; EXEC dbo.usp_SubmitCorrectionRequest {u_instr_b}, ''Score'', {e_gokhan_S25_COME102}, {a_S25_mid}, 96, NULL, N''Appeal'', @r OUTPUT;', 50151;
EXEC #expect_error 'T76', N'A blank reason is rejected', N'DECLARE @r INT; EXEC dbo.usp_SubmitCorrectionRequest {u_instr_a}, ''Score'', {e_gokhan_S25_COME102}, {a_S25_mid}, 96, NULL, N''   '', @r OUTPUT;', 50152;
EXEC dbo.usp_SubmitCorrectionRequest @uA, 'Score', @eG, @aMid, 96, NULL, N'Re-marked after student appeal', @rq OUTPUT;
INSERT #id(name, val) VALUES ('rq_gokhan', @rq);
DECLARE @cur DECIMAL(6,2) = (SELECT score FROM dbo.Assessment_Results WHERE enrollment_id = @eG AND assessment_id = @aMid AND is_current = 1);
DECLARE @stt VARCHAR(10) = (SELECT request_status FROM dbo.Grade_Correction_Requests WHERE request_id = @rq);
DECLARE @chk_ok BIT, @chk_detail NVARCHAR(400);   -- EXEC accepts only constants/variables
SET @chk_ok = CASE WHEN @stt = 'Pending' AND @cur = 86 THEN 1 ELSE 0 END;
SET @chk_detail = CONCAT(@stt, ' ', @cur);
EXEC #check 'T77', N'A submitted request is Pending and changes no grade (score still 86)', @chk_ok, @chk_detail;
EXEC #expect_error 'T78', N'A second pending request for the same score is rejected', N'DECLARE @r INT; EXEC dbo.usp_SubmitCorrectionRequest {u_instr_a}, ''Score'', {e_gokhan_S25_COME102}, {a_S25_mid}, 90, NULL, N''Again'', @r OUTPUT;', 50156;
EXEC #expect_error 'T79', N'The requesting instructor cannot approve (not a Registrar)', N'EXEC dbo.usp_DecideCorrectionRequest {u_instr_a}, {rq_gokhan}, ''Approved'', NULL;', 50160;
EXEC #expect_error 'T80', N'An Administrator cannot approve (Registrar only)', N'EXEC dbo.usp_DecideCorrectionRequest {u_admin}, {rq_gokhan}, ''Approved'', NULL;', 50160;
EXEC #expect_ok 'T81', N'Registrar approves', N'EXEC dbo.usp_DecideCorrectionRequest {u_registrar1}, {rq_gokhan}, ''Approved'', N''Verified against the exam paper'';';

-- history: old row preserved, new row current, authors/reasons/timestamps stored
DECLARE @oldS DECIMAL(6,2), @oldCur BIT, @oldBy INT, @oldReason NVARCHAR(255), @newS DECIMAL(6,2), @newCur BIT, @newReason NVARCHAR(255), @newAt DATETIME2;
SELECT @n = COUNT(*) FROM dbo.Assessment_Results WHERE enrollment_id = @eG AND assessment_id = @aMid;
SELECT @oldS = score, @oldCur = is_current, @oldBy = entered_by_user_id, @oldReason = change_reason FROM dbo.Assessment_Results WHERE enrollment_id = @eG AND assessment_id = @aMid AND score = 86;
SELECT @newS = score, @newCur = is_current, @newReason = change_reason, @newAt = entered_at FROM dbo.Assessment_Results WHERE enrollment_id = @eG AND assessment_id = @aMid AND is_current = 1;
SET @chk_ok = CASE WHEN @n = 2 AND @oldS = 86 AND @oldCur = 0 AND @oldBy = @uA AND @oldReason IS NULL AND @newS = 96 AND @newCur = 1 AND @newReason IS NOT NULL AND @newAt IS NOT NULL THEN 1 ELSE 0 END;
SET @chk_detail = CONCAT(@n, ' ', @newReason);
EXEC #check 'T82', N'Score history: two versions kept; old = 86, not current, original author, no reason; new = 96, current, with reason and timestamp', @chk_ok, @chk_detail;
DECLARE @fo DECIMAL(5,2), @foc BIT, @fn DECIMAL(5,2), @fnc BIT, @fnr NVARCHAR(255), @fl VARCHAR(2);
SELECT @n = COUNT(*) FROM dbo.Final_Grades WHERE enrollment_id = @eG;
SELECT @fo = final_score, @foc = is_current FROM dbo.Final_Grades WHERE enrollment_id = @eG AND is_current = 0;
SELECT @fn = f.final_score, @fnc = f.is_current, @fnr = f.change_reason, @fl = g.letter_grade FROM dbo.Final_Grades f JOIN dbo.Grade_Scales g ON g.grade_scale_id = f.grade_scale_id WHERE f.enrollment_id = @eG AND f.is_current = 1;
SET @chk_ok = CASE WHEN @n = 2 AND @fo = 80.00 AND @foc = 0 AND @fn = 84.00 AND @fnc = 1 AND @fnr LIKE N'Recalculated%' AND @fl = 'BB' THEN 1 ELSE 0 END;
SET @chk_detail = CONCAT(@fo, ' ', @fn);
EXEC #check 'T83', N'Final grade reissued: v1 80.00 kept (not current); v2 = 96*0.40 + 76*0.60 = 84.00 BB with reason', @chk_ok, @chk_detail;
DECLARE @rs VARCHAR(10), @rby INT, @dby INT, @dat DATETIME2, @ar INT, @af INT, @rat DATETIME2;
SELECT @rs = request_status, @rby = requested_by_user_id, @dby = decided_by_user_id, @dat = decided_at, @ar = applied_result_id, @af = applied_final_grade_id, @rat = requested_at
FROM dbo.Grade_Correction_Requests WHERE request_id = @rq;
SET @chk_ok = CASE WHEN @rs = 'Approved' AND @rby = @uA AND @dby = @uR AND @dat IS NOT NULL AND @rat IS NOT NULL AND @ar IS NOT NULL AND @af IS NOT NULL THEN 1 ELSE 0 END;
SET @chk_detail = @rs;
EXEC #check 'T84', N'Request record: Approved; requester = instructor, approver = Registrar, both timestamps and applied versions stored', @chk_ok, @chk_detail;
EXEC #expect_error 'T85', N'An already decided request cannot be decided again', N'EXEC dbo.usp_DecideCorrectionRequest {u_registrar1}, {rq_gokhan}, ''Rejected'', NULL;', 50163;
EXEC #expect_ok 'T86', N'Correction history can be read by the Registrar', N'EXEC dbo.usp_GetCorrectionHistory {u_registrar1}, {e_gokhan_S25_COME102};';
-- old versions are immutable
DECLARE @oldRes INT = (SELECT result_id FROM dbo.Assessment_Results WHERE enrollment_id = @eG AND assessment_id = @aMid AND is_current = 0);
DECLARE @oldFin INT = (SELECT final_grade_id FROM dbo.Final_Grades WHERE enrollment_id = @eG AND is_current = 0);
DECLARE @q NVARCHAR(300) = CONCAT(N'UPDATE dbo.Assessment_Results SET score = 50 WHERE result_id = ', @oldRes, N';');
EXEC #expect_error 'T87', N'An old score version cannot be edited', @q;
SET @q = CONCAT(N'UPDATE dbo.Final_Grades SET final_score = 99 WHERE final_grade_id = ', @oldFin, N';');
EXEC #expect_error 'T88', N'An old final-grade version cannot be edited', @q;
SET @q = CONCAT(N'UPDATE dbo.Assessment_Results SET is_current = 1 WHERE result_id = ', @oldRes, N';');
EXEC #expect_error 'T89', N'An old score version cannot be made current again (only one current row)', @q;

-- self-approval: a user who is both Instructor (assigned) and Registrar
DECLARE @dual INT, @dualI INT, @rq2 INT;
DECLARE @ph VARBINARY(256) = CAST('PLACEHOLDER' AS VARBINARY(256));
INSERT dbo.Users(username, email, password_hash, account_status) VALUES (N'dual_role', N'dual@demo.edu', @ph, 'Active');
SET @dual = SCOPE_IDENTITY();
INSERT dbo.User_Roles(user_id, role_id) SELECT @dual, role_id FROM dbo.Roles WHERE role_name IN (N'Instructor', N'Registrar');
INSERT dbo.Instructors(user_id, department_id, first_name, last_name) VALUES (@dual, (SELECT department_id FROM dbo.Departments WHERE department_code = 'CME'), N'Dual', N'Role');
SET @dualI = SCOPE_IDENTITY();
EXEC dbo.usp_AssignInstructor @uAdmin, @oS, @dualI, 'Assistant';
INSERT #id(name, val) VALUES ('u_dual', @dual);
DECLARE @eFat INT = (SELECT val FROM #id WHERE name = 'e_fatma_S25_COME102');
EXEC dbo.usp_SubmitCorrectionRequest @dual, 'Score', @eFat, @aMid, 80, NULL, N'Possible marking error', @rq2 OUTPUT;
INSERT #id(name, val) VALUES ('rq_fatma', @rq2);
EXEC #expect_error 'T90', N'Self-approval: a Registrar who is also the requesting instructor cannot decide their own request', N'EXEC dbo.usp_DecideCorrectionRequest {u_dual}, {rq_fatma}, ''Approved'', NULL;', 50164;
EXEC #expect_error 'T91', N'...not even to reject it', N'EXEC dbo.usp_DecideCorrectionRequest {u_dual}, {rq_fatma}, ''Rejected'', NULL;', 50164;
EXEC #expect_ok 'T92', N'A different Registrar account (registrar1) rejects it', N'EXEC dbo.usp_DecideCorrectionRequest {u_registrar1}, {rq_fatma}, ''Rejected'', N''Marking verified, no error'';';
SELECT @n = COUNT(*) FROM dbo.Assessment_Results WHERE enrollment_id = @eFat AND assessment_id = @aMid;
DECLARE @fsc DECIMAL(6,2) = (SELECT score FROM dbo.Assessment_Results WHERE enrollment_id = @eFat AND assessment_id = @aMid AND is_current = 1);
SET @stt = (SELECT request_status FROM dbo.Grade_Correction_Requests WHERE request_id = @rq2);
SET @chk_ok = CASE WHEN @stt = 'Rejected' AND @n = 1 AND @fsc = 71 THEN 1 ELSE 0 END;
SET @chk_detail = CONCAT(@stt, ' ', @n, ' ', @fsc);
EXEC #check 'T93', N'Rejected request: status Rejected, no new score version, score unchanged (71)', @chk_ok, @chk_detail;

-- FinalGrade-type correction (official final score reissued with a reason)
DECLARE @eCem INT = (SELECT val FROM #id WHERE name = 'e_cem_F25_COME101'), @rq3 INT;
EXEC dbo.usp_SubmitCorrectionRequest @uA, 'FinalGrade', @eCem, NULL, NULL, 70.00, N'Grade scale review after committee decision', @rq3 OUTPUT;
INSERT #id(name, val) VALUES ('rq_cem', @rq3);
EXEC #expect_ok 'T94', N'Registrar approves the final-grade correction', N'EXEC dbo.usp_DecideCorrectionRequest {u_registrar1}, {rq_cem}, ''Approved'', NULL;';
SELECT @n = COUNT(*) FROM dbo.Final_Grades WHERE enrollment_id = @eCem;
SELECT @fo = final_score FROM dbo.Final_Grades WHERE enrollment_id = @eCem AND is_current = 0;
SELECT @fn = f.final_score, @fl = g.letter_grade, @fnr = f.change_reason FROM dbo.Final_Grades f JOIN dbo.Grade_Scales g ON g.grade_scale_id = f.grade_scale_id WHERE f.enrollment_id = @eCem AND f.is_current = 1;
SET @chk_ok = CASE WHEN @n = 2 AND @fo = 60.00 AND @fn = 70.00 AND @fl = 'CC' AND @fnr = N'Grade scale review after committee decision' THEN 1 ELSE 0 END;
SET @chk_detail = CONCAT(@fo, ' ', @fn, ' ', @fl);
EXEC #check 'T95', N'Cem COME101: v1 60.00 kept, v2 70.00 CC current with the stated reason', @chk_ok, @chk_detail;
GO
/* =========================================================================================================
   F2. Regression tests for the 2026-12-02 fixes
   ========================================================================================================= */
-- (a) a later approved SCORE correction must not silently overwrite an approved FINAL-GRADE correction (Cem COME101 F25, see T94/T95)
DECLARE @chk_ok BIT, @chk_detail NVARCHAR(400);
DECLARE @uA INT = (SELECT val FROM #id WHERE name = 'u_instr_a');
DECLARE @eCem INT = (SELECT val FROM #id WHERE name = 'e_cem_F25_COME101'), @oCem INT = (SELECT val FROM #id WHERE name = 'o_F25_COME101_A');
DECLARE @aCem INT = (SELECT assessment_id FROM dbo.Assessments WHERE offering_id = @oCem AND assessment_name = N'Midterm');
DECLARE @sBefore DECIMAL(6,2) = (SELECT score FROM dbo.Assessment_Results WHERE enrollment_id = @eCem AND assessment_id = @aCem AND is_current = 1);
DECLARE @fBefore INT = (SELECT final_grade_id FROM dbo.Final_Grades WHERE enrollment_id = @eCem AND is_current = 1);
DECLARE @nRes INT = (SELECT COUNT(*) FROM dbo.Assessment_Results WHERE enrollment_id = @eCem), @nFin INT = (SELECT COUNT(*) FROM dbo.Final_Grades WHERE enrollment_id = @eCem);
DECLARE @rq4 INT, @newScore DECIMAL(6,2) = CASE WHEN @sBefore >= 99 THEN @sBefore - 1 ELSE @sBefore + 1 END;
EXEC dbo.usp_SubmitCorrectionRequest @uA, 'Score', @eCem, @aCem, @newScore, NULL, N'Midterm re-marked after the final-grade decision', @rq4 OUTPUT;
INSERT #id(name, val) VALUES ('rq_cem_score', @rq4);
EXEC #expect_error 'T112', N'Approving a score correction after an approved final-grade correction is refused (50166)', N'EXEC dbo.usp_DecideCorrectionRequest {u_registrar1}, {rq_cem_score}, ''Approved'', NULL;', 50166;
DECLARE @sAfter DECIMAL(6,2) = (SELECT score FROM dbo.Assessment_Results WHERE enrollment_id = @eCem AND assessment_id = @aCem AND is_current = 1);
DECLARE @fAfter INT, @fScore DECIMAL(5,2);
SELECT @fAfter = final_grade_id, @fScore = final_score FROM dbo.Final_Grades WHERE enrollment_id = @eCem AND is_current = 1;
DECLARE @st4 VARCHAR(10) = (SELECT request_status FROM dbo.Grade_Correction_Requests WHERE request_id = @rq4);
SET @chk_ok = CASE WHEN @sAfter = @sBefore AND @fAfter = @fBefore AND @fScore = 70.00 AND @st4 = 'Pending'
                    AND (SELECT COUNT(*) FROM dbo.Assessment_Results WHERE enrollment_id = @eCem) = @nRes
                    AND (SELECT COUNT(*) FROM dbo.Final_Grades WHERE enrollment_id = @eCem) = @nFin THEN 1 ELSE 0 END;
SET @chk_detail = CONCAT(@sBefore, '->', @sAfter, ' final ', @fScore, ' ', @st4);
EXEC #check 'T113', N'...nothing written: score, current final grade (70.00 CC), row counts unchanged, request still Pending', @chk_ok, @chk_detail;
EXEC #expect_ok 'T114', N'The Registrar can still reject that score request', N'EXEC dbo.usp_DecideCorrectionRequest {u_registrar1}, {rq_cem_score}, ''Rejected'', N''Final grade was set by an approved correction'';';

-- (b) cancelling an offering drops its Registered enrollments; other states are untouched; the change is atomic
DECLARE @admin INT = (SELECT val FROM #id WHERE name = 'u_admin'), @uReg INT = (SELECT val FROM #id WHERE name = 'u_registrar1');
DECLARE @ib INT = (SELECT val FROM #id WHERE name = 'i_b'), @sch INT = (SELECT TOP 1 grading_scheme_id FROM dbo.Grading_Schemes WHERE scheme_status = 'Published');
DECLARE @cM INT = (SELECT val FROM #id WHERE name = 'c_MATH101'), @sF26 INT = (SELECT val FROM #id WHERE name = 's_F26');
DECLARE @w1 DATETIME2 = DATEADD(DAY, -1, SYSUTCDATETIME()), @w2 DATETIME2 = DATEADD(DAY, 30, SYSUTCDATETIME()), @oX INT;
EXEC dbo.usp_CreateOffering @admin, @cM, @sF26, 'X', @sch, 10, @w1, @w2, 4, 0, @oX OUTPUT;
EXEC dbo.usp_AssignInstructor @admin, @oX, @ib, 'Lecturer';
EXEC dbo.usp_SetOfferingStatus @admin, @oX, 'Open';
INSERT #id(name, val) VALUES ('o_F26_MATH101_X', @oX);
DECLARE @sb INT = (SELECT val FROM #id WHERE name = 'st_burak');
EXEC dbo.usp_RegisterStudent @uReg, @sb, @oX, 1;
DECLARE @sc INT = (SELECT val FROM #id WHERE name = 'st_cem');
EXEC dbo.usp_RegisterStudent @uReg, @sc, @oX, 1;
DECLARE @eBx INT = (SELECT enrollment_id FROM dbo.Enrollments WHERE offering_id = @oX AND student_id = @sb);
DECLARE @eCx INT = (SELECT enrollment_id FROM dbo.Enrollments WHERE offering_id = @oX AND student_id = @sc);
EXEC dbo.usp_WithdrawEnrollment @uReg, @eCx;
EXEC #expect_error 'T115', N'A non-Administrator cannot cancel; enrollments stay Registered', N'EXEC dbo.usp_SetOfferingStatus {u_registrar1}, {o_F26_MATH101_X}, ''Cancelled'';', 50001;
EXEC #expect_ok 'T116', N'Administrator cancels an offering that has a Registered and a Withdrawn enrollment', N'EXEC dbo.usp_SetOfferingStatus {u_admin}, {o_F26_MATH101_X}, ''Cancelled'';';
DECLARE @stO VARCHAR(10) = (SELECT offering_status FROM dbo.Course_Offerings WHERE offering_id = @oX);
DECLARE @stB VARCHAR(10) = (SELECT enrollment_status FROM dbo.Enrollments WHERE enrollment_id = @eBx);
DECLARE @stC VARCHAR(10) = (SELECT enrollment_status FROM dbo.Enrollments WHERE enrollment_id = @eCx);
SET @chk_ok = CASE WHEN @stO = 'Cancelled' AND @stB = 'Dropped' AND @stC = 'Withdrawn'
                    AND NOT EXISTS (SELECT 1 FROM dbo.Enrollments WHERE offering_id = @oX AND enrollment_status = 'Registered') THEN 1 ELSE 0 END;
SET @chk_detail = CONCAT(@stO, ' burak=', @stB, ' cem=', @stC);
EXEC #check 'T117', N'After cancel: offering Cancelled, Registered -> Dropped, Withdrawn unchanged, no Registered left', @chk_ok, @chk_detail;
EXEC #expect_error 'T118', N'A dropped student cannot re-register in the cancelled offering', N'EXEC dbo.usp_RegisterStudent {u_registrar1}, {st_burak}, {o_F26_MATH101_X}, 1;', 50047;

-- (c) a Finished offering can still be finalized for students left Registered (the web app now offers it)
DECLARE @oY INT, @aY INT, @ibU INT = (SELECT val FROM #id WHERE name = 'u_instr_b'), @sg INT = (SELECT val FROM #id WHERE name = 'st_gokhan');
EXEC dbo.usp_CreateOffering @admin, @cM, @sF26, 'Y', @sch, 10, @w1, @w2, 4, 0, @oY OUTPUT;
EXEC dbo.usp_AssignInstructor @admin, @oY, @ib, 'Lecturer';
EXEC dbo.usp_SetOfferingStatus @admin, @oY, 'Open';
EXEC dbo.usp_CreateAssessment @ibU, @oY, N'Final', 'Final', 100.00, 100.00, NULL, @aY OUTPUT;
EXEC dbo.usp_RegisterStudent @uReg, @sg, @oY, 1;
DECLARE @eGy INT = (SELECT enrollment_id FROM dbo.Enrollments WHERE offering_id = @oY AND student_id = @sg);
EXEC dbo.usp_RecordAssessmentResult @ibU, @eGy, @aY, 88;
EXEC dbo.usp_SetOfferingStatus @admin, @oY, 'Finished';
INSERT #id(name, val) VALUES ('o_F26_MATH101_Y', @oY);
EXEC #expect_ok 'T119', N'The assigned instructor finalizes a Finished offering with a Registered student', N'EXEC dbo.usp_FinalizeOffering {u_instr_b}, {o_F26_MATH101_Y};';
DECLARE @stG VARCHAR(10) = (SELECT enrollment_status FROM dbo.Enrollments WHERE enrollment_id = @eGy);
DECLARE @fG DECIMAL(5,2) = (SELECT final_score FROM dbo.Final_Grades WHERE enrollment_id = @eGy AND is_current = 1);
SET @chk_ok = CASE WHEN @stG = 'Completed' AND @fG = 88.00 THEN 1 ELSE 0 END;
SET @chk_detail = CONCAT(@stG, ' ', @fG);
EXEC #check 'T120', N'...the student is Completed with final score 88.00', @chk_ok, @chk_detail;
GO
/* =========================================================================================================
   F3. Automated audit logging (08b_audit_logging.sql)
   The web application sets SESSION_CONTEXT('actor_user_id') on every connection (read-only there). Here it is set
   without read_only, because this one session acts as several users; it is cleared at the end of the batch.
   ========================================================================================================= */
DECLARE @chk_ok BIT, @chk_detail NVARCHAR(400);
DECLARE @admin INT = (SELECT val FROM #id WHERE name = 'u_admin'), @uReg INT = (SELECT val FROM #id WHERE name = 'u_registrar1');
DECLARE @ib INT = (SELECT val FROM #id WHERE name = 'i_b'), @sch INT = (SELECT TOP 1 grading_scheme_id FROM dbo.Grading_Schemes WHERE scheme_status = 'Published');
DECLARE @cM INT = (SELECT val FROM #id WHERE name = 'c_MATH101'), @sF26 INT = (SELECT val FROM #id WHERE name = 's_F26');
DECLARE @sb INT = (SELECT val FROM #id WHERE name = 'st_burak'), @sf INT = (SELECT val FROM #id WHERE name = 'st_fatma');
DECLARE @uF INT = (SELECT val FROM #id WHERE name = 'u_fatma');
DECLARE @w1 DATETIME2 = DATEADD(DAY, -1, SYSUTCDATETIME()), @w2 DATETIME2 = DATEADD(DAY, 30, SYSUTCDATETIME()), @oW INT;
DECLARE @nil INT = NULL;

-- T121 structure and rights: own schema (dbo still has 25 tables, see T01); the application role cannot touch the log
DECLARE @nDbo INT = (SELECT COUNT(*) FROM sys.tables WHERE schema_id = SCHEMA_ID('dbo'));
SET @chk_ok = CASE WHEN OBJECT_ID(N'audit.Audit_Log', N'U') IS NOT NULL AND @nDbo = 25
                    AND (SELECT COUNT(*) FROM sys.triggers WHERE name LIKE N'trg[_]Audit[_]%' AND parent_class = 1) = 6 THEN 1 ELSE 0 END;
SET @chk_detail = CONCAT(N'dbo tables=', @nDbo, N' audit triggers=', (SELECT COUNT(*) FROM sys.triggers WHERE name LIKE N'trg[_]Audit[_]%' AND parent_class = 1));
EXEC #check 'T121', N'Audit: audit.Audit_Log exists in its own schema, 5 audited tables + immutability trigger, dbo still 25 tables', @chk_ok, @chk_detail;
IF DATABASE_PRINCIPAL_ID(N'audit_test') IS NOT NULL DROP USER audit_test;
CREATE USER audit_test WITHOUT LOGIN;
ALTER ROLE app_service ADD MEMBER audit_test;
DECLARE @a1 INT, @a2 INT, @a3 INT, @a4 INT, @cntX BIGINT;
EXECUTE AS USER = 'audit_test';
BEGIN TRY SELECT @cntX = COUNT(*) FROM audit.Audit_Log; END TRY BEGIN CATCH SET @a1 = ERROR_NUMBER(); END CATCH
BEGIN TRY INSERT audit.Audit_Log(table_name, operation, row_key) VALUES (N'x', 'INSERT', N'x'); END TRY BEGIN CATCH SET @a2 = ERROR_NUMBER(); END CATCH
BEGIN TRY UPDATE audit.Audit_Log SET row_key = N'x'; END TRY BEGIN CATCH SET @a3 = ERROR_NUMBER(); END CATCH
BEGIN TRY DELETE audit.Audit_Log; END TRY BEGIN CATCH SET @a4 = ERROR_NUMBER(); END CATCH
REVERT;
SET @chk_ok = CASE WHEN @a1 = 229 AND @a2 = 229 AND @a3 = 229 AND @a4 = 229 THEN 1 ELSE 0 END;
SET @chk_detail = CONCAT(@a1, ' ', @a2, ' ', @a3, ' ', @a4);
EXEC #check 'T122', N'Audit: app_service cannot SELECT / INSERT / UPDATE / DELETE the audit log directly (229)', @chk_ok, @chk_detail;

-- setup (no actor set: the setup rows must carry actor NULL)
EXEC sys.sp_set_session_context @key = N'actor_user_id', @value = @nil;
EXEC dbo.usp_CreateOffering @admin, @cM, @sF26, 'W', @sch, 10, @w1, @w2, 4, 0, @oW OUTPUT;
EXEC dbo.usp_AssignInstructor @admin, @oW, @ib, 'Lecturer';
EXEC dbo.usp_SetOfferingStatus @admin, @oW, 'Open';
INSERT #id(name, val) VALUES ('o_F26_MATH101_W', @oW);

-- T123 INSERT through the application role, actor = Registrar
DECLARE @before BIGINT = (SELECT MAX(audit_id) FROM audit.Audit_Log);
EXEC sys.sp_set_session_context @key = N'actor_user_id', @value = @uReg;
EXECUTE AS USER = 'audit_test';
EXEC dbo.usp_RegisterStudent @uReg, @sb, @oW, 1;
EXEC dbo.usp_RegisterStudent @uReg, @sf, @oW, 1;
REVERT;
DECLARE @eB INT = (SELECT enrollment_id FROM dbo.Enrollments WHERE offering_id = @oW AND student_id = @sb);
DECLARE @eF INT = (SELECT enrollment_id FROM dbo.Enrollments WHERE offering_id = @oW AND student_id = @sf);
SET @chk_ok = CASE WHEN (SELECT COUNT(*) FROM audit.Audit_Log WHERE audit_id > @before) = 2
                    AND EXISTS (SELECT 1 FROM audit.Audit_Log WHERE audit_id > @before AND table_name = N'Enrollments' AND operation = 'INSERT'
                                AND row_key = CAST(@eF AS NVARCHAR(100)) AND actor_user_id = @uReg AND db_user = N'audit_test'
                                AND old_values IS NULL AND JSON_VALUE(new_values, '$.enrollment_status') = 'Registered'
                                AND JSON_VALUE(new_values, '$.student_id') = CAST(@sf AS NVARCHAR(20))) THEN 1 ELSE 0 END;
SET @chk_detail = CONCAT(N'rows=', (SELECT COUNT(*) FROM audit.Audit_Log WHERE audit_id > @before));
EXEC #check 'T123', N'Audit INSERT: a registration through app_service logs 1 row per enrollment with actor (Registrar), db user and new values', @chk_ok, @chk_detail;

-- T124 UPDATE: withdraw (Registrar), old and new status
SET @before = (SELECT MAX(audit_id) FROM audit.Audit_Log);
EXEC dbo.usp_WithdrawEnrollment @uReg, @eF;
SET @chk_ok = CASE WHEN (SELECT COUNT(*) FROM audit.Audit_Log WHERE audit_id > @before) = 1
                    AND EXISTS (SELECT 1 FROM audit.Audit_Log WHERE audit_id > @before AND table_name = N'Enrollments' AND operation = 'UPDATE'
                                AND row_key = CAST(@eF AS NVARCHAR(100)) AND actor_user_id = @uReg
                                AND JSON_VALUE(old_values, '$.enrollment_status') = 'Registered'
                                AND JSON_VALUE(new_values, '$.enrollment_status') = 'Withdrawn') THEN 1 ELSE 0 END;
SET @chk_detail = CONCAT(N'rows=', (SELECT COUNT(*) FROM audit.Audit_Log WHERE audit_id > @before));
EXEC #check 'T124', N'Audit UPDATE: withdrawal logs old status Registered and new status Withdrawn with the Registrar as actor', @chk_ok, @chk_detail;

-- T125 UPDATE (multi-table): Administrator cancels -> offering row + Registered->Dropped row, same actor, nothing for Withdrawn
SET @before = (SELECT MAX(audit_id) FROM audit.Audit_Log);
EXEC sys.sp_set_session_context @key = N'actor_user_id', @value = @admin;
EXEC dbo.usp_SetOfferingStatus @admin, @oW, 'Cancelled';
SET @chk_ok = CASE WHEN (SELECT COUNT(*) FROM audit.Audit_Log WHERE audit_id > @before) = 2
                    AND NOT EXISTS (SELECT 1 FROM audit.Audit_Log WHERE audit_id > @before AND ISNULL(actor_user_id, -1) <> @admin)
                    AND EXISTS (SELECT 1 FROM audit.Audit_Log WHERE audit_id > @before AND table_name = N'Course_Offerings' AND operation = 'UPDATE'
                                AND row_key = CAST(@oW AS NVARCHAR(100)) AND JSON_VALUE(old_values, '$.offering_status') = 'Open'
                                AND JSON_VALUE(new_values, '$.offering_status') = 'Cancelled')
                    AND EXISTS (SELECT 1 FROM audit.Audit_Log WHERE audit_id > @before AND table_name = N'Enrollments' AND operation = 'UPDATE'
                                AND row_key = CAST(@eB AS NVARCHAR(100)) AND JSON_VALUE(new_values, '$.enrollment_status') = 'Dropped') THEN 1 ELSE 0 END;
SET @chk_detail = CONCAT(N'rows=', (SELECT COUNT(*) FROM audit.Audit_Log WHERE audit_id > @before));
EXEC #check 'T125', N'Audit UPDATE: cancelling logs Open->Cancelled and the Registered->Dropped enrollment, both with the Administrator as actor', @chk_ok, @chk_detail;

-- T126 DELETE: role granted then revoked -> INSERT row, then DELETE row with the old values
SET @before = (SELECT MAX(audit_id) FROM audit.Audit_Log);
EXEC dbo.usp_AssignRole @admin, @uF, N'Instructor';
EXEC dbo.usp_RevokeRole @admin, @uF, N'Instructor';
DECLARE @rI INT = (SELECT role_id FROM dbo.Roles WHERE role_name = N'Instructor');
DECLARE @urKey NVARCHAR(100) = CONCAT(@uF, N':', @rI);
SET @chk_ok = CASE WHEN EXISTS (SELECT 1 FROM audit.Audit_Log WHERE audit_id > @before AND table_name = N'User_Roles' AND operation = 'INSERT' AND row_key = @urKey AND actor_user_id = @admin)
                    AND EXISTS (SELECT 1 FROM audit.Audit_Log WHERE audit_id > @before AND table_name = N'User_Roles' AND operation = 'DELETE' AND row_key = @urKey
                                AND actor_user_id = @admin AND new_values IS NULL AND JSON_VALUE(old_values, '$.role_id') = CAST(@rI AS NVARCHAR(20)))
                    AND NOT EXISTS (SELECT 1 FROM dbo.User_Roles WHERE user_id = @uF AND role_id = @rI) THEN 1 ELSE 0 END;
SET @chk_detail = CONCAT(N'key=', @urKey, N' rows=', (SELECT COUNT(*) FROM audit.Audit_Log WHERE audit_id > @before));
EXEC #check 'T126', N'Audit DELETE: revoking a role logs a DELETE row with the old values (after the INSERT row of the grant)', @chk_ok, @chk_detail;

-- T127 identity: account status change by the Administrator is attributed to them; without a session value the actor is NULL
SET @before = (SELECT MAX(audit_id) FROM audit.Audit_Log);
EXEC dbo.usp_SetAccountStatus @admin, @uF, 'Locked';
EXEC sys.sp_set_session_context @key = N'actor_user_id', @value = @nil;
EXEC dbo.usp_SetAccountStatus @admin, @uF, 'Active';
SET @chk_ok = CASE WHEN EXISTS (SELECT 1 FROM audit.Audit_Log WHERE audit_id > @before AND table_name = N'Users' AND operation = 'UPDATE'
                                AND row_key = CAST(@uF AS NVARCHAR(100)) AND actor_user_id = @admin
                                AND JSON_VALUE(old_values, '$.account_status') = 'Active' AND JSON_VALUE(new_values, '$.account_status') = 'Locked')
                    AND EXISTS (SELECT 1 FROM audit.Audit_Log WHERE audit_id > @before AND table_name = N'Users' AND operation = 'UPDATE'
                                AND row_key = CAST(@uF AS NVARCHAR(100)) AND actor_user_id IS NULL AND db_login = ORIGINAL_LOGIN()
                                AND JSON_VALUE(new_values, '$.account_status') = 'Active') THEN 1 ELSE 0 END;
SET @chk_detail = CONCAT(N'rows=', (SELECT COUNT(*) FROM audit.Audit_Log WHERE audit_id > @before));
EXEC #check 'T127', N'Audit identity: actor = session user (Administrator); with no session user the actor is NULL and the SQL login is stored', @chk_ok, @chk_detail;

-- T128 no authentication data: a password change writes no audit row, and no row contains a password field
SET @before = (SELECT MAX(audit_id) FROM audit.Audit_Log);
DECLARE @newHash VARBINARY(256) = 0x0102030405060708090A;
DECLARE @oldHash VARBINARY(256) = (SELECT password_hash FROM dbo.Users WHERE user_id = @uF);
EXEC dbo.usp_SetPasswordHash @admin, @uF, @newHash;
EXEC dbo.usp_SetPasswordHash @admin, @uF, @oldHash;
SET @chk_ok = CASE WHEN (SELECT COUNT(*) FROM audit.Audit_Log WHERE audit_id > @before) = 0
                    AND NOT EXISTS (SELECT 1 FROM audit.Audit_Log WHERE ISNULL(old_values, N'') LIKE N'%password%' OR ISNULL(new_values, N'') LIKE N'%password%'
                                                              OR ISNULL(old_values, N'') LIKE N'%email%' OR ISNULL(new_values, N'') LIKE N'%email%') THEN 1 ELSE 0 END;
SET @chk_detail = CONCAT(N'new rows=', (SELECT COUNT(*) FROM audit.Audit_Log WHERE audit_id > @before));
EXEC #check 'T128', N'Audit: password changes are not logged and no audit row contains password, hash or e-mail data', @chk_ok, @chk_detail;

-- T129 / T130 a rolled-back change leaves no audit row; audit rows cannot be changed or deleted (even by sysadmin)
DECLARE @n0 BIGINT = (SELECT COUNT(*) FROM audit.Audit_Log);
INSERT #id(name, val) VALUES ('e_fatma_F26_MATH101_W', @eF);
EXEC #expect_error 'T129', N'Audit: an illegal direct change (Withdrawn -> Registered) is rolled back by the guard trigger...', N'UPDATE dbo.Enrollments SET enrollment_status = ''Registered'' WHERE enrollment_id = {e_fatma_F26_MATH101_W};', 50309;
EXEC #expect_error 'T130', N'Audit: UPDATE of an audit row is refused (50340)', N'UPDATE audit.Audit_Log SET row_key = N''tampered'';', 50340;
EXEC #expect_error 'T131', N'Audit: DELETE of audit rows is refused (50340)', N'DELETE audit.Audit_Log;', 50340;
SET @chk_ok = CASE WHEN (SELECT COUNT(*) FROM audit.Audit_Log) = @n0 AND NOT EXISTS (SELECT 1 FROM audit.Audit_Log WHERE row_key = N'tampered') THEN 1 ELSE 0 END;
SET @chk_detail = CONCAT(@n0, N' -> ', (SELECT COUNT(*) FROM audit.Audit_Log));
EXEC #check 'T132', N'...the log is unchanged: no row from the rolled-back change, nothing changed or deleted', @chk_ok, @chk_detail;

-- T133 reading the log is Administrator-only
EXEC #expect_ok 'T133', N'Audit: the Administrator can read the log (usp_GetAuditLog)', N'EXEC dbo.usp_GetAuditLog {u_admin}, N''Enrollments'', NULL, NULL, NULL, 10;';
EXEC #expect_error 'T134', N'Audit: a Registrar cannot read the log (50001)', N'EXEC dbo.usp_GetAuditLog {u_registrar1};', 50001;

EXEC sys.sp_set_session_context @key = N'actor_user_id', @value = @nil;
DROP USER audit_test;
GO
/* =========================================================================================================
   G. No hard deletes (INSTEAD OF DELETE triggers); row counts must not change
   ========================================================================================================= */
CREATE TABLE #cnt (tbl SYSNAME, before_n INT);
INSERT #cnt VALUES (N'Students', (SELECT COUNT(*) FROM dbo.Students)), (N'Enrollments', (SELECT COUNT(*) FROM dbo.Enrollments)),
 (N'Final_Grades', (SELECT COUNT(*) FROM dbo.Final_Grades)), (N'Assessment_Results', (SELECT COUNT(*) FROM dbo.Assessment_Results)),
 (N'Grade_Correction_Requests', (SELECT COUNT(*) FROM dbo.Grade_Correction_Requests)), (N'Course_Offerings', (SELECT COUNT(*) FROM dbo.Course_Offerings)),
 (N'Courses', (SELECT COUNT(*) FROM dbo.Courses)), (N'Users', (SELECT COUNT(*) FROM dbo.Users)), (N'Semesters', (SELECT COUNT(*) FROM dbo.Semesters)),
 (N'Grading_Schemes', (SELECT COUNT(*) FROM dbo.Grading_Schemes)), (N'Attendance_Policies', (SELECT COUNT(*) FROM dbo.Attendance_Policies)),
 (N'Academic_Years', (SELECT COUNT(*) FROM dbo.Academic_Years));
EXEC #expect_error 'T96',  N'DELETE on Students is blocked',                  N'DELETE FROM dbo.Students;';
EXEC #expect_error 'T97',  N'DELETE on Enrollments is blocked',               N'DELETE FROM dbo.Enrollments;';
EXEC #expect_error 'T98',  N'DELETE on Final_Grades is blocked',              N'DELETE FROM dbo.Final_Grades;';
EXEC #expect_error 'T99',  N'DELETE on Assessment_Results is blocked',        N'DELETE FROM dbo.Assessment_Results;';
EXEC #expect_error 'T100', N'DELETE on Grade_Correction_Requests is blocked', N'DELETE FROM dbo.Grade_Correction_Requests;';
EXEC #expect_error 'T101', N'DELETE on Course_Offerings is blocked',          N'DELETE FROM dbo.Course_Offerings;';
EXEC #expect_error 'T102', N'DELETE on Courses is blocked',                   N'DELETE FROM dbo.Courses;';
EXEC #expect_error 'T103', N'DELETE on Users is blocked',                     N'DELETE FROM dbo.Users;';
EXEC #expect_error 'T104', N'DELETE on Semesters is blocked',                 N'DELETE FROM dbo.Semesters;';
EXEC #expect_error 'T105', N'DELETE on Grading_Schemes is blocked',           N'DELETE FROM dbo.Grading_Schemes;';
EXEC #expect_error 'T106', N'DELETE on Attendance_Policies is blocked',       N'DELETE FROM dbo.Attendance_Policies;';
EXEC #expect_error 'T107', N'DELETE on Academic_Years is blocked',            N'DELETE FROM dbo.Academic_Years;';
DECLARE @bad INT = (SELECT COUNT(*) FROM #cnt c WHERE c.before_n <> CASE c.tbl
    WHEN N'Students' THEN (SELECT COUNT(*) FROM dbo.Students) WHEN N'Enrollments' THEN (SELECT COUNT(*) FROM dbo.Enrollments)
    WHEN N'Final_Grades' THEN (SELECT COUNT(*) FROM dbo.Final_Grades) WHEN N'Assessment_Results' THEN (SELECT COUNT(*) FROM dbo.Assessment_Results)
    WHEN N'Grade_Correction_Requests' THEN (SELECT COUNT(*) FROM dbo.Grade_Correction_Requests) WHEN N'Course_Offerings' THEN (SELECT COUNT(*) FROM dbo.Course_Offerings)
    WHEN N'Courses' THEN (SELECT COUNT(*) FROM dbo.Courses) WHEN N'Users' THEN (SELECT COUNT(*) FROM dbo.Users)
    WHEN N'Semesters' THEN (SELECT COUNT(*) FROM dbo.Semesters) WHEN N'Grading_Schemes' THEN (SELECT COUNT(*) FROM dbo.Grading_Schemes)
    WHEN N'Attendance_Policies' THEN (SELECT COUNT(*) FROM dbo.Attendance_Policies) WHEN N'Academic_Years' THEN (SELECT COUNT(*) FROM dbo.Academic_Years) END);
DECLARE @chk_ok BIT, @chk_detail NVARCHAR(400);   -- EXEC accepts only constants/variables
SET @chk_ok = CASE WHEN @bad = 0 THEN 1 ELSE 0 END;
SET @chk_detail = @bad;
EXEC #check 'T108', N'Row counts are unchanged after all blocked deletes', @chk_ok, @chk_detail;
-- one current row per enrollment / per (enrollment, assessment) (filtered unique indexes)
DECLARE @dupF INT = (SELECT COUNT(*) FROM (SELECT enrollment_id FROM dbo.Final_Grades WHERE is_current = 1 GROUP BY enrollment_id HAVING COUNT(*) > 1) x);
DECLARE @dupR INT = (SELECT COUNT(*) FROM (SELECT enrollment_id, assessment_id FROM dbo.Assessment_Results WHERE is_current = 1 GROUP BY enrollment_id, assessment_id HAVING COUNT(*) > 1) x);
DECLARE @noF INT = (SELECT COUNT(*) FROM dbo.Enrollments e WHERE e.enrollment_status = 'Completed' AND NOT EXISTS (SELECT 1 FROM dbo.Final_Grades f WHERE f.enrollment_id = e.enrollment_id AND f.is_current = 1));
SET @chk_ok = CASE WHEN @dupF = 0 AND @dupR = 0 AND @noF = 0 THEN 1 ELSE 0 END;
SET @chk_detail = CONCAT(@dupF, ' ', @dupR, ' ', @noF);
EXEC #check 'T109', N'Invariant: at most one current row per grade, and every Completed enrollment has a current final grade', @chk_ok, @chk_detail;
GO
/* =========================================================================================================
   Summary
   ========================================================================================================= */
SELECT test_code, CASE passed WHEN 1 THEN 'PASS' ELSE 'FAIL' END AS result, description, detail FROM #r ORDER BY id;
SELECT COUNT(*) AS total_checks, SUM(CAST(passed AS INT)) AS passed, SUM(1 - CAST(passed AS INT)) AS failed FROM #r;
SELECT test_code, description, detail AS failure_detail FROM #r WHERE passed = 0 ORDER BY id;
GO
/* Sample report output (not counted above; for eyeballing against expected.py) */
DECLARE @reg INT = (SELECT val FROM #id WHERE name = 'u_registrar1'), @ay INT = (SELECT val FROM #id WHERE name = 'st_ayse');
EXEC dbo.usp_GetTranscript @reg, @ay;
EXEC dbo.usp_GetStudentStatistics @reg, @ay;
EXEC dbo.usp_GetAttendanceSummary @reg, @ay;
EXEC dbo.usp_TargetGpa @reg, @ay, 3.50, 8, NULL;
SELECT * FROM dbo.vw_GraduationReview ORDER BY student_number;
GO
/* =========================================================================================================
   H. MANUAL concurrency test (cannot be automated in one session)
   Setup: after this script, offering o_F26_COME301_B has capacity 5. Make it capacity 1 with a Registrar/Admin
   UPDATE of Course_Offerings.capacity (allowed while no enrollment exists), then open two sqlcmd windows:
     Window 1:  BEGIN TRAN; EXEC dbo.usp_RegisterStudent <u_cem>,   <st_cem>,   <offering>;  -- do NOT commit yet
     Window 2:  EXEC dbo.usp_RegisterStudent <u_gokhan>, <st_gokhan>, <offering>;           -- blocks (UPDLOCK/HOLDLOCK)
     Window 1:  COMMIT;                                                                      -- Window 2 now fails with 50051
   Expected: exactly one Registered enrollment for the offering. Not run by the author.
   ========================================================================================================= */

/* Exit status for run_all.ps1 / sqlcmd -b: a FAIL row must not look like success. */
DECLARE @failed INT = (SELECT COUNT(*) FROM #r WHERE passed = 0), @total INT = (SELECT COUNT(*) FROM #r);
IF @failed > 0 OR @total = 0
    RAISERROR(N'09_tests.sql: %d of %d checks FAILED (see the FAIL rows above).', 16, 1, @failed, @total);
ELSE
    PRINT CONCAT(N'09_tests.sql: all ', @total, N' checks passed.');
GO
