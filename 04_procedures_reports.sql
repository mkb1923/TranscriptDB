/* 04_procedures_reports.sql - read procedures: transcript, the six student statistics, target-GPA inputs.
   Authorization: the student themselves, a Registrar, or an Administrator (decision). */
USE TranscriptDB;
GO
SET QUOTED_IDENTIFIER ON; SET ANSI_NULLS ON;
GO
CREATE OR ALTER FUNCTION dbo.fn_CanViewStudent(@actor_user_id INT, @student_id INT) RETURNS BIT
AS BEGIN
    RETURN CASE WHEN dbo.fn_HasRole(@actor_user_id, N'Registrar') = 1 OR dbo.fn_HasRole(@actor_user_id, N'Administrator') = 1
                  OR EXISTS (SELECT 1 FROM dbo.Students s JOIN dbo.Users u ON u.user_id = s.user_id
                             WHERE s.student_id = @student_id AND s.user_id = @actor_user_id AND u.account_status = 'Active')
                THEN 1 ELSE 0 END;     -- graduated students still pass: only Users.account_status matters
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_GetTranscript @actor_user_id INT, @student_id INT AS
BEGIN
    SET NOCOUNT ON;
    IF dbo.fn_CanViewStudent(@actor_user_id, @student_id) = 0 THROW 50200, 'Not permitted.', 1;
    -- 1: every non-Dropped attempt (all attempts remain visible), with current grade if any
    SELECT y.year_label, s.term_name, c.course_code, c.course_name, o.credits_at_offering, e.enrollment_status,
           an.attempt_number, f.final_score, g.letter_grade, g.grade_point, s.start_date AS semester_start
    FROM dbo.Enrollments e
    JOIN dbo.Course_Offerings o ON o.offering_id = e.offering_id
    JOIN dbo.Courses c ON c.course_id = o.course_id
    JOIN dbo.Semesters s ON s.semester_id = o.semester_id
    JOIN dbo.Academic_Years y ON y.academic_year_id = s.academic_year_id
    JOIN dbo.vw_AttemptNumbers an ON an.enrollment_id = e.enrollment_id
    LEFT JOIN dbo.Final_Grades f ON f.enrollment_id = e.enrollment_id AND f.is_current = 1
    LEFT JOIN dbo.Grade_Scales g ON g.grade_scale_id = f.grade_scale_id
    WHERE e.student_id = @student_id
    ORDER BY s.start_date, o.semester_id, c.course_code;
    -- 2: semester percentage average and GPA
    SELECT year_label, term_name, credits, semester_average, semester_gpa FROM dbo.vw_SemesterStats
    WHERE student_id = @student_id ORDER BY semester_start, semester_id;
    -- 3: cumulative under the configured policy
    DECLARE @last INT = (SELECT TOP 1 semester_id FROM dbo.vw_SemesterStats WHERE student_id = @student_id ORDER BY semester_start DESC, semester_id DESC);
    SELECT dbo.fn_RepeatPolicy() AS repeat_policy, counted_credits, quality_points, cumulative_gpa
    FROM dbo.fn_CumulativeAt(@student_id, @last, dbo.fn_RepeatPolicy());
END;
GO
/* The six student statistics (Phase 1 Table 11). Six result sets, in this order:
   1 semester GPA trend, 2 semester percentage trend, 3 cumulative GPA progression (endpoint-based),
   4 difficulty distribution, 5 score vs class average, 6 letter-grade distribution. */
CREATE OR ALTER PROCEDURE dbo.usp_GetStudentStatistics @actor_user_id INT, @student_id INT, @policy VARCHAR(10) = NULL AS
BEGIN
    SET NOCOUNT ON;
    IF dbo.fn_CanViewStudent(@actor_user_id, @student_id) = 0 THROW 50210, 'Not permitted.', 1;
    SET @policy = ISNULL(@policy, dbo.fn_RepeatPolicy());
    IF @policy NOT IN ('LATEST','BEST','ALL') THROW 50211, 'Invalid policy.', 1;
    SELECT year_label, term_name, semester_gpa FROM dbo.vw_SemesterStats WHERE student_id = @student_id ORDER BY semester_start, semester_id;
    SELECT year_label, term_name, semester_average FROM dbo.vw_SemesterStats WHERE student_id = @student_id ORDER BY semester_start, semester_id;
    SELECT st.year_label, st.term_name, cu.counted_credits, cu.cumulative_gpa, @policy AS policy
    FROM dbo.vw_SemesterStats st
    CROSS APPLY dbo.fn_CumulativeAt(@student_id, st.semester_id, @policy) cu
    WHERE st.student_id = @student_id ORDER BY st.semester_start, st.semester_id;
    -- difficulty is computed over ALL completed students of each offering BEFORE restricting to this student
    SELECT od.difficulty, COUNT(*) AS offerings_taken
    FROM dbo.Enrollments e
    JOIN dbo.vw_OfferingDifficulty od ON od.offering_id = e.offering_id
    WHERE e.student_id = @student_id AND e.enrollment_status = 'Completed'
    GROUP BY od.difficulty;
    SELECT a.course_code, a.year_label, a.term_name, a.final_score AS my_score, ca.class_average, ca.graded_students
    FROM dbo.vw_CompletedAttempts a JOIN dbo.vw_ClassAverage ca ON ca.offering_id = a.offering_id
    WHERE a.student_id = @student_id ORDER BY a.semester_start, a.course_code;   -- aggregate only; no other student's score
    SELECT letter_grade, COUNT(*) AS attempts FROM dbo.vw_CompletedAttempts WHERE student_id = @student_id GROUP BY letter_grade;
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_GetAttendanceSummary @actor_user_id INT, @student_id INT AS
BEGIN
    SET NOCOUNT ON;
    IF dbo.fn_CanViewStudent(@actor_user_id, @student_id) = 0 THROW 50220, 'Not permitted.', 1;
    SELECT c.course_code, o.section_code, v.max_allowed_absences, v.used_absences, v.remaining_absences,
           v.recorded_sessions, v.expected_sessions, v.is_incomplete, v.limit_exceeded
    FROM dbo.vw_AttendanceSummary v
    JOIN dbo.Course_Offerings o ON o.offering_id = v.offering_id JOIN dbo.Courses c ON c.course_id = o.course_id
    WHERE v.student_id = @student_id;
END;
GO
/* Target-GPA calculator (Phase 1 4.9.1). Scenarios: ALL -> new-course formula; LATEST -> replacement formula;
   BEST -> both (REPLACE_IF_IMPROVED / NO_REPLACEMENT). Repeat credits use the current catalogue credits
   (the new offering's snapshot is not known yet - assumption). */
CREATE OR ALTER PROCEDURE dbo.usp_TargetGpa
    @actor_user_id INT, @student_id INT, @target DECIMAL(4,2), @new_credits DECIMAL(6,1) = 0, @repeat_course_ids NVARCHAR(MAX) = NULL AS
BEGIN
    SET NOCOUNT ON;
    IF dbo.fn_CanViewStudent(@actor_user_id, @student_id) = 0 THROW 50230, 'Not permitted.', 1;
    DECLARE @policy VARCHAR(10) = dbo.fn_RepeatPolicy();
    DECLARE @last INT = (SELECT TOP 1 semester_id FROM dbo.Semesters ORDER BY start_date DESC, semester_id DESC);
    DECLARE @C DECIMAL(10,2), @P DECIMAL(10,2);
    SELECT @C = counted_credits, @P = quality_points FROM dbo.fn_CumulativeAt(@student_id, @last, @policy);
    DECLARE @rep TABLE (course_id INT PRIMARY KEY);
    IF @repeat_course_ids IS NOT NULL INSERT @rep SELECT DISTINCT TRY_CAST(value AS INT) FROM STRING_SPLIT(@repeat_course_ids, ',') WHERE TRY_CAST(value AS INT) IS NOT NULL;
    DECLARE @repCred DECIMAL(10,2) = ISNULL((SELECT SUM(c.credits) FROM dbo.Courses c JOIN @rep r ON r.course_id = c.course_id), 0);
    DECLARE @R DECIMAL(10,2) = ISNULL((SELECT SUM(ca.credits_at_offering) FROM dbo.fn_CountedAttempts(@student_id, @last, @policy) ca JOIN @rep r ON r.course_id = ca.course_id), 0);
    DECLARE @Q DECIMAL(10,2) = ISNULL((SELECT SUM(ca.grade_point * ca.credits_at_offering) FROM dbo.fn_CountedAttempts(@student_id, @last, @policy) ca JOIN @rep r ON r.course_id = ca.course_id), 0);
    DECLARE @N DECIMAL(10,2) = @new_credits + @repCred;
    DECLARE @sc TABLE (scenario VARCHAR(25), removed_credits DECIMAL(10,2), removed_points DECIMAL(10,2));
    IF @policy = 'ALL' INSERT @sc VALUES ('ALL', 0, 0);
    ELSE IF @policy = 'LATEST' INSERT @sc VALUES ('LATEST_REPLACE', @R, @Q);
    ELSE INSERT @sc VALUES ('BEST_REPLACE_IF_IMPROVED', @R, @Q), ('BEST_NO_REPLACEMENT', 0, 0);
    SELECT @policy AS repeat_policy, @C AS counted_credits, @P AS quality_points, s.scenario, @N AS incoming_credits,
           CAST((@target * (@C - s.removed_credits + @N) - (@P - s.removed_points)) / NULLIF(@N, 0) AS DECIMAL(8,4)) AS required_incoming_gpa,
           CASE WHEN @N = 0 THEN CASE WHEN @P / NULLIF(@C, 0) >= @target THEN 'Target already met' ELSE 'Target not met; no incoming credits' END
                WHEN (@target * (@C - s.removed_credits + @N) - (@P - s.removed_points)) / @N > 4.00 THEN 'Unreachable (> 4.00)'
                WHEN (@target * (@C - s.removed_credits + @N) - (@P - s.removed_points)) / @N <= 0 THEN 'No additional positive grade-point requirement'
                ELSE 'Reachable' END AS feasibility
    FROM @sc s;
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_GetCorrectionHistory @actor_user_id INT, @enrollment_id INT AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @off INT = (SELECT offering_id FROM dbo.Enrollments WHERE enrollment_id = @enrollment_id);
    IF NOT (dbo.fn_HasRole(@actor_user_id, N'Registrar') = 1 OR dbo.fn_HasRole(@actor_user_id, N'Administrator') = 1
            OR dbo.fn_IsAssignedInstructor(@actor_user_id, @off) = 1) THROW 50240, 'Not permitted.', 1;
    SELECT * FROM dbo.vw_ResultHistory WHERE enrollment_id = @enrollment_id ORDER BY assessment_id, result_id;
    SELECT * FROM dbo.vw_FinalGradeHistory WHERE enrollment_id = @enrollment_id ORDER BY final_grade_id;
    SELECT request_id, request_type, request_status, request_reason, requested_by_user_id, requested_at, decided_by_user_id, decided_at, decision_note,
           proposed_score, proposed_final_score, applied_result_id, applied_final_grade_id
    FROM dbo.Grade_Correction_Requests WHERE enrollment_id = @enrollment_id ORDER BY request_id;
END;
GO
