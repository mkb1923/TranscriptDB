/* 03_functions_views.sql - derived values (Phase 1 Section 4.9). Nothing here stores data. */
USE TranscriptDB;
GO
SET QUOTED_IDENTIFIER ON; SET ANSI_NULLS ON;
GO
CREATE OR ALTER FUNCTION dbo.fn_RepeatPolicy() RETURNS VARCHAR(10)
AS BEGIN
    DECLARE @p NVARCHAR(255) = (SELECT setting_value FROM dbo.System_Settings WHERE setting_key = 'repeat_policy');
    RETURN CASE WHEN @p IN ('LATEST','BEST','ALL') THEN CAST(@p AS VARCHAR(10)) ELSE 'LATEST' END;
END;
GO
/* Completed attempts with a current final grade (A4). One row per counted enrollment. */
CREATE OR ALTER VIEW dbo.vw_CompletedAttempts AS
SELECT e.enrollment_id, e.student_id, e.offering_id, o.course_id, c.course_code, c.course_name,
       o.semester_id, s.start_date AS semester_start, s.term_name, y.year_label,
       o.credits_at_offering, f.final_grade_id, f.final_score,
       g.letter_grade, g.grade_point, g.is_passing
FROM dbo.Enrollments e
JOIN dbo.Course_Offerings o ON o.offering_id = e.offering_id
JOIN dbo.Courses c ON c.course_id = o.course_id
JOIN dbo.Semesters s ON s.semester_id = o.semester_id
JOIN dbo.Academic_Years y ON y.academic_year_id = s.academic_year_id
JOIN dbo.Final_Grades f ON f.enrollment_id = e.enrollment_id AND f.is_current = 1
JOIN dbo.Grade_Scales g ON g.grade_scale_id = f.grade_scale_id
WHERE e.enrollment_status = 'Completed';
GO
/* Attempt numbers: Dropped excluded; ROW_NUMBER partitioned by student+course, ordered by
   semester start_date, semester_id, enrollment_id (Phase 1 Section 3.4). */
CREATE OR ALTER VIEW dbo.vw_AttemptNumbers AS
SELECT e.enrollment_id, e.student_id, o.course_id, o.semester_id, e.enrollment_status,
       ROW_NUMBER() OVER (PARTITION BY e.student_id, o.course_id
                          ORDER BY s.start_date, o.semester_id, e.enrollment_id) AS attempt_number
FROM dbo.Enrollments e
JOIN dbo.Course_Offerings o ON o.offering_id = e.offering_id
JOIN dbo.Semesters s ON s.semester_id = o.semester_id
WHERE e.enrollment_status <> 'Dropped';
GO
CREATE OR ALTER VIEW dbo.vw_ClassAverage AS
SELECT a.offering_id, COUNT(*) AS graded_students,
       CAST(ROUND(AVG(a.final_score), 2) AS DECIMAL(5,2)) AS class_average
FROM dbo.vw_CompletedAttempts a
GROUP BY a.offering_id;
GO
/* Offering difficulty: LEFT JOINs so an offering without grades is 'Not classified' (never arbitrary). */
CREATE OR ALTER VIEW dbo.vw_OfferingDifficulty AS
SELECT o.offering_id, o.course_id, o.semester_id, o.section_code,
       ca.graded_students, ca.class_average,
       COALESCE(b.band_name, 'Not classified') AS difficulty
FROM dbo.Course_Offerings o
LEFT JOIN dbo.vw_ClassAverage ca ON ca.offering_id = o.offering_id
LEFT JOIN dbo.Difficulty_Bands b ON ca.class_average BETWEEN b.min_average AND b.max_average;
GO
/* Semester percentage average and GPA (all completed attempts of that semester count). */
CREATE OR ALTER VIEW dbo.vw_SemesterStats AS
SELECT a.student_id, a.semester_id, a.semester_start, a.term_name, a.year_label,
       SUM(a.credits_at_offering) AS credits,
       CAST(SUM(a.final_score * a.credits_at_offering) / NULLIF(SUM(a.credits_at_offering), 0) AS DECIMAL(5,2)) AS semester_average,
       CAST(SUM(a.grade_point * a.credits_at_offering) / NULLIF(SUM(a.credits_at_offering), 0) AS DECIMAL(4,2)) AS semester_gpa
FROM dbo.vw_CompletedAttempts a
GROUP BY a.student_id, a.semester_id, a.semester_start, a.term_name, a.year_label;
GO
/* Attendance balance (A5, A10). Expected sessions = sessions on/after enrollment date (decision D8). */
CREATE OR ALTER VIEW dbo.vw_AttendanceSummary AS
SELECT e.enrollment_id, e.student_id, e.offering_id, p.max_allowed_absences, p.excused_counts_as_absence,
       u.used_absences,
       p.max_allowed_absences - u.used_absences AS remaining_absences,
       ISNULL(r.recorded_sessions, 0) AS recorded_sessions,
       x.expected_sessions,
       CASE WHEN ISNULL(r.recorded_sessions, 0) < x.expected_sessions THEN 1 ELSE 0 END AS is_incomplete,
       CASE WHEN u.used_absences > p.max_allowed_absences THEN 1 ELSE 0 END AS limit_exceeded
FROM dbo.Enrollments e
JOIN dbo.Attendance_Policies p ON p.offering_id = e.offering_id
OUTER APPLY (SELECT COUNT(*) AS expected_sessions
             FROM dbo.Class_Sessions cs
             WHERE cs.offering_id = e.offering_id AND cs.session_date >= CAST(e.enrolled_at AS DATE)) x
-- FIX Msg 8124: an aggregate may not mix inner columns (ar.*) with an outer reference (p.*).
-- Count Absent and Excused separately here; apply the excused_counts_as_absence flag outside the aggregate (u).
OUTER APPLY (SELECT COUNT(*) AS recorded_sessions,
                    SUM(CASE WHEN ar.attendance_status = 'Absent' THEN 1 ELSE 0 END) AS absent_count,
                    SUM(CASE WHEN ar.attendance_status = 'Excused' THEN 1 ELSE 0 END) AS excused_count
             FROM dbo.Attendance_Records ar
             JOIN dbo.Class_Sessions cs ON cs.session_id = ar.session_id
             WHERE ar.enrollment_id = e.enrollment_id AND cs.session_date >= CAST(e.enrolled_at AS DATE)) r
CROSS APPLY (SELECT ISNULL(r.absent_count, 0)
                    + CASE WHEN p.excused_counts_as_absence = 1 THEN ISNULL(r.excused_count, 0) ELSE 0 END AS used_absences) u
WHERE e.enrollment_status <> 'Dropped';
GO
CREATE OR ALTER VIEW dbo.vw_OfferingRoster AS
SELECT e.offering_id, e.enrollment_id, s.student_id, s.student_number, s.first_name, s.last_name, e.enrollment_status
FROM dbo.Enrollments e JOIN dbo.Students s ON s.student_id = e.student_id;
GO
/* Full grade history incl. corrections (never filtered by is_current). */
CREATE OR ALTER VIEW dbo.vw_FinalGradeHistory AS
SELECT f.final_grade_id, f.enrollment_id, f.final_score, g.letter_grade, g.grade_point, f.is_current,
       f.calculated_at, f.calculated_by_user_id, u.username AS calculated_by, f.change_reason
FROM dbo.Final_Grades f
JOIN dbo.Grade_Scales g ON g.grade_scale_id = f.grade_scale_id
JOIN dbo.Users u ON u.user_id = f.calculated_by_user_id;
GO
CREATE OR ALTER VIEW dbo.vw_ResultHistory AS
SELECT r.result_id, r.enrollment_id, r.assessment_id, a.assessment_name, r.score, a.max_score, r.is_current,
       r.entered_at, r.entered_by_user_id, u.username AS entered_by, r.change_reason
FROM dbo.Assessment_Results r
JOIN dbo.Assessments a ON a.assessment_id = r.assessment_id
JOIN dbo.Users u ON u.user_id = r.entered_by_user_id;
GO
/* ---------- Counted attempts for cumulative GPA under LATEST / BEST / ALL ----------
   Restricts to the end semester AND earlier first, then applies the policy (Phase 1 4.9). */
CREATE OR ALTER FUNCTION dbo.fn_CountedAttempts(@student_id INT, @end_semester_id INT, @policy VARCHAR(10))
RETURNS TABLE AS RETURN
WITH lim AS (SELECT start_date, semester_id FROM dbo.Semesters WHERE semester_id = @end_semester_id),
base AS (
    SELECT a.* FROM dbo.vw_CompletedAttempts a CROSS JOIN lim
    WHERE a.student_id = @student_id
      AND (a.semester_start < lim.start_date OR (a.semester_start = lim.start_date AND a.semester_id <= lim.semester_id))
),
ranked AS (
    SELECT b.*, ROW_NUMBER() OVER (PARTITION BY b.course_id
        ORDER BY CASE WHEN @policy = 'BEST' THEN b.grade_point END DESC,
                 b.semester_start DESC, b.semester_id DESC, b.enrollment_id DESC) AS rn
    FROM base b
)
SELECT enrollment_id, course_id, course_code, semester_id, credits_at_offering, final_score, grade_point, letter_grade
FROM ranked WHERE @policy = 'ALL' OR rn = 1;
GO
/* Cumulative totals at one endpoint. */
CREATE OR ALTER FUNCTION dbo.fn_CumulativeAt(@student_id INT, @end_semester_id INT, @policy VARCHAR(10))
RETURNS TABLE AS RETURN
SELECT ISNULL(SUM(credits_at_offering), 0) AS counted_credits,
       ISNULL(SUM(grade_point * credits_at_offering), 0) AS quality_points,
       CAST(SUM(grade_point * credits_at_offering) / NULLIF(SUM(credits_at_offering), 0) AS DECIMAL(4,2)) AS cumulative_gpa
FROM dbo.fn_CountedAttempts(@student_id, @end_semester_id, @policy);
GO
/* Courses the student has passed (any completed attempt with current passing grade - Phase 1 4.5). */
CREATE OR ALTER FUNCTION dbo.fn_PassedCourses(@student_id INT)
RETURNS TABLE AS RETURN
SELECT DISTINCT course_id FROM dbo.vw_CompletedAttempts WHERE student_id = @student_id AND is_passing = 1;
GO
/* Phase 1 Q5: active, not yet passed, all direct prerequisites passed. */
CREATE OR ALTER FUNCTION dbo.fn_EligibleCourses(@student_id INT)
RETURNS TABLE AS RETURN
SELECT c.course_id, c.course_code, c.course_name, c.credits
FROM dbo.Courses c
WHERE c.is_active = 1
  AND NOT EXISTS (SELECT 1 FROM dbo.fn_PassedCourses(@student_id) p WHERE p.course_id = c.course_id)
  AND NOT EXISTS (SELECT 1 FROM dbo.Course_Prerequisites cp
                  WHERE cp.course_id = c.course_id
                    AND NOT EXISTS (SELECT 1 FROM dbo.fn_PassedCourses(@student_id) p WHERE p.course_id = cp.prerequisite_course_id));
GO
/* Direct + indirect prerequisites (recursive CTE, cycle-guarded by path string). */
CREATE OR ALTER FUNCTION dbo.fn_PrerequisiteChain(@course_id INT)
RETURNS TABLE AS RETURN
WITH chain AS (
    SELECT cp.course_id, cp.prerequisite_course_id, 1 AS depth,
           CAST('/' + CONVERT(VARCHAR(11), cp.course_id) + '/' + CONVERT(VARCHAR(11), cp.prerequisite_course_id) + '/' AS VARCHAR(4000)) AS visited
    FROM dbo.Course_Prerequisites cp WHERE cp.course_id = @course_id
    UNION ALL
    SELECT p.course_id, cp.prerequisite_course_id, p.depth + 1,
           CAST(p.visited + CONVERT(VARCHAR(11), cp.prerequisite_course_id) + '/' AS VARCHAR(4000))
    FROM chain p JOIN dbo.Course_Prerequisites cp ON cp.course_id = p.prerequisite_course_id
    WHERE CHARINDEX('/' + CONVERT(VARCHAR(11), cp.prerequisite_course_id) + '/', p.visited) = 0
)
SELECT c.course_id, c.course_code, c.course_name, MIN(ch.depth) AS depth
FROM chain ch JOIN dbo.Courses c ON c.course_id = ch.prerequisite_course_id
GROUP BY c.course_id, c.course_code, c.course_name;
GO
/* Graduation review (decision D2): information only, never decides. */
CREATE OR ALTER VIEW dbo.vw_GraduationReview AS
SELECT s.student_id, s.student_number, s.first_name, s.last_name, s.academic_status,
       p.program_code, p.required_credits,
       ISNULL(pc.completed_credits, 0) AS completed_credits,
       cg.cumulative_gpa,
       ISNULL(ip.in_progress_enrollments, 0) AS in_progress_enrollments
FROM dbo.Students s
JOIN dbo.Programs p ON p.program_id = s.program_id
OUTER APPLY (SELECT SUM(x.credits_at_offering) AS completed_credits
             FROM (SELECT course_id, MAX(credits_at_offering) AS credits_at_offering
                   FROM dbo.vw_CompletedAttempts WHERE student_id = s.student_id AND is_passing = 1
                   GROUP BY course_id) x) pc
OUTER APPLY (SELECT cumulative_gpa FROM dbo.fn_CumulativeAt(s.student_id,
                  (SELECT TOP 1 semester_id FROM dbo.Semesters ORDER BY start_date DESC, semester_id DESC),
                  dbo.fn_RepeatPolicy())) cg
OUTER APPLY (SELECT COUNT(*) AS in_progress_enrollments FROM dbo.Enrollments e
             WHERE e.student_id = s.student_id AND e.enrollment_status = 'Registered') ip;
GO
