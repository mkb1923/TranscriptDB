/* 04_procedures_grading.sql - assessments, scores, finalization, correction workflow (Registrar approval),
   attendance. History rows are never edited: a correction clears is_current on the old row and inserts a new one. */
USE TranscriptDB;
GO
SET QUOTED_IDENTIFIER ON; SET ANSI_NULLS ON;
GO
CREATE OR ALTER PROCEDURE dbo.usp_CreateAssessment
    @actor_user_id INT, @offering_id INT, @assessment_name NVARCHAR(100), @assessment_type VARCHAR(10),
    @weight_percent DECIMAL(5,2), @max_score DECIMAL(6,2), @assessment_date DATE = NULL, @assessment_id INT OUTPUT AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_IsAssignedInstructor(@actor_user_id, @offering_id) = 0 THROW 50110, 'Assigned Instructor required.', 1;
    BEGIN TRY
        BEGIN TRAN;
        IF (SELECT ISNULL(SUM(weight_percent), 0) FROM dbo.Assessments WITH (UPDLOCK, HOLDLOCK) WHERE offering_id = @offering_id) + @weight_percent > 100
            THROW 50111, 'Total assessment weight would exceed 100.', 1;
        INSERT dbo.Assessments(offering_id, assessment_name, assessment_type, weight_percent, max_score, assessment_date)
        VALUES (@offering_id, @assessment_name, @assessment_type, @weight_percent, @max_score, @assessment_date);  -- trigger: frozen after first grade
        SET @assessment_id = SCOPE_IDENTITY();
        COMMIT;
    END TRY
    BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; THROW; END CATCH
END;
GO
/* Initial score only. A second entry for the same (enrollment, assessment) must go through the correction workflow. */
CREATE OR ALTER PROCEDURE dbo.usp_RecordAssessmentResult
    @actor_user_id INT, @enrollment_id INT, @assessment_id INT, @score DECIMAL(6,2) AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @offering INT, @status VARCHAR(10);
    SELECT @offering = offering_id, @status = enrollment_status FROM dbo.Enrollments WHERE enrollment_id = @enrollment_id;
    IF @offering IS NULL THROW 50120, 'Enrollment not found.', 1;
    IF dbo.fn_IsAssignedInstructor(@actor_user_id, @offering) = 0 THROW 50121, 'Assigned Instructor required.', 1;
    IF @status <> 'Registered' THROW 50122, 'Scores can only be entered for Registered enrollments.', 1;
    IF NOT EXISTS (SELECT 1 FROM dbo.Assessments WHERE assessment_id = @assessment_id AND offering_id = @offering)
        THROW 50123, 'Assessment does not belong to this offering.', 1;
    IF EXISTS (SELECT 1 FROM dbo.Assessment_Results WHERE enrollment_id = @enrollment_id AND assessment_id = @assessment_id)
        THROW 50124, 'A score already exists; submit a correction request.', 1;
    INSERT dbo.Assessment_Results(enrollment_id, assessment_id, score, entered_by_user_id, is_current, change_reason)
    VALUES (@enrollment_id, @assessment_id, @score, @actor_user_id, 1, NULL);   -- trigger checks score <= max_score
END;
GO
/* INTERNAL (no transaction of its own; callers wrap it). Issues a new current Final_Grades version. */
CREATE OR ALTER PROCEDURE dbo.usp_IssueFinalGrade
    @enrollment_id INT, @author_user_id INT, @reason NVARCHAR(255), @override_final_score DECIMAL(5,2) = NULL,
    @new_final_grade_id INT OUTPUT AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    -- FIX (security): internal helper - it does no authorization of its own. It must only run inside the
    -- transaction of an authorizing caller (usp_FinalizeEnrollment / usp_DecideCorrectionRequest);
    -- 06_security.sql also DENYs EXECUTE on it to app_service (callers still reach it via ownership chaining).
    IF @@TRANCOUNT = 0 OR @@NESTLEVEL < 2 THROW 50135, 'usp_IssueFinalGrade is internal; use usp_FinalizeEnrollment or the correction workflow.', 1;
    DECLARE @offering INT, @scheme INT, @score DECIMAL(5,2), @sstatus VARCHAR(10), @band INT;
    SELECT @offering = o.offering_id, @scheme = o.grading_scheme_id
    FROM dbo.Enrollments e JOIN dbo.Course_Offerings o ON o.offering_id = e.offering_id WHERE e.enrollment_id = @enrollment_id;
    SET @sstatus = (SELECT scheme_status FROM dbo.Grading_Schemes WHERE grading_scheme_id = @scheme);
    IF @offering IS NULL THROW 50136, 'Enrollment not found.', 1;
    IF @sstatus IS NULL OR @sstatus NOT IN ('Published','Retired') THROW 50130, 'Grading scheme is not Published/Retired.', 1;
    IF @override_final_score IS NOT NULL SET @score = @override_final_score;
    ELSE BEGIN
        IF (SELECT ISNULL(SUM(weight_percent), 0) FROM dbo.Assessments WHERE offering_id = @offering) <> 100
            THROW 50131, 'Assessment weights must total 100.', 1;
        IF EXISTS (SELECT 1 FROM dbo.Assessments a WHERE a.offering_id = @offering
                   AND NOT EXISTS (SELECT 1 FROM dbo.Assessment_Results r WHERE r.enrollment_id = @enrollment_id
                                   AND r.assessment_id = a.assessment_id AND r.is_current = 1))
            THROW 50132, 'A current score is missing for an assessment; finalization blocked (D7).', 1;
        SELECT @score = CAST(ROUND(SUM(CAST(r.score AS DECIMAL(18,6)) / a.max_score * a.weight_percent), 2) AS DECIMAL(5,2))
        FROM dbo.Assessments a JOIN dbo.Assessment_Results r ON r.assessment_id = a.assessment_id AND r.enrollment_id = @enrollment_id AND r.is_current = 1
        WHERE a.offering_id = @offering;
    END
    SELECT TOP (1) @band = grade_scale_id FROM dbo.Grade_Scales WHERE grading_scheme_id = @scheme AND @score BETWEEN min_score AND max_score;
    IF @band IS NULL THROW 50133, 'No grade band matches the score.', 1;
    IF EXISTS (SELECT 1 FROM dbo.Final_Grades WHERE enrollment_id = @enrollment_id) AND LEN(LTRIM(RTRIM(ISNULL(@reason, '')))) = 0
        THROW 50134, 'A correction requires a nonblank reason.', 1;
    UPDATE dbo.Final_Grades SET is_current = 0 WHERE enrollment_id = @enrollment_id AND is_current = 1;
    INSERT dbo.Final_Grades(enrollment_id, final_score, grade_scale_id, calculated_by_user_id, is_current, change_reason)
    VALUES (@enrollment_id, @score, @band, @author_user_id, 1, @reason);
    SET @new_final_grade_id = SCOPE_IDENTITY();
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_FinalizeEnrollment @actor_user_id INT, @enrollment_id INT AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @offering INT = (SELECT offering_id FROM dbo.Enrollments WHERE enrollment_id = @enrollment_id);
    IF @offering IS NULL THROW 50140, 'Enrollment not found.', 1;
    IF NOT (dbo.fn_IsAssignedInstructor(@actor_user_id, @offering) = 1 OR dbo.fn_HasRole(@actor_user_id, N'Registrar') = 1)
        THROW 50141, 'Assigned Instructor or Registrar required.', 1;
    BEGIN TRY
        BEGIN TRAN;
        DECLARE @st VARCHAR(10) = (SELECT enrollment_status FROM dbo.Enrollments WITH (UPDLOCK, HOLDLOCK) WHERE enrollment_id = @enrollment_id);
        IF @st <> 'Registered' THROW 50142, 'Only a Registered enrollment can be finalized.', 1;
        IF (SELECT offering_status FROM dbo.Course_Offerings WHERE offering_id = @offering) IN ('Planned','Cancelled')
            THROW 50143, 'Offering is Planned or Cancelled.', 1;
        DECLARE @fg INT;
        EXEC dbo.usp_IssueFinalGrade @enrollment_id, @actor_user_id, NULL, NULL, @fg OUTPUT;
        UPDATE dbo.Enrollments SET enrollment_status = 'Completed' WHERE enrollment_id = @enrollment_id;
        COMMIT;
    END TRY
    BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; THROW; END CATCH
END;
GO
/* Finalizes every Registered enrollment that can be; returns the ones that could not (with reason). */
CREATE OR ALTER PROCEDURE dbo.usp_FinalizeOffering @actor_user_id INT, @offering_id INT AS
BEGIN
    SET NOCOUNT ON;
    CREATE TABLE #todo (enrollment_id INT PRIMARY KEY);
    CREATE TABLE #failed (enrollment_id INT, error_message NVARCHAR(400));
    INSERT #todo SELECT enrollment_id FROM dbo.Enrollments WHERE offering_id = @offering_id AND enrollment_status = 'Registered';
    DECLARE @id INT;
    WHILE EXISTS (SELECT 1 FROM #todo)
    BEGIN
        SELECT TOP (1) @id = enrollment_id FROM #todo ORDER BY enrollment_id;
        BEGIN TRY EXEC dbo.usp_FinalizeEnrollment @actor_user_id, @id; END TRY
        BEGIN CATCH INSERT #failed VALUES (@id, ERROR_MESSAGE()); END CATCH
        DELETE #todo WHERE enrollment_id = @id;
    END
    SELECT enrollment_id, error_message FROM #failed ORDER BY enrollment_id;
END;
GO
/* ---------------- correction workflow ---------------- */
CREATE OR ALTER PROCEDURE dbo.usp_SubmitCorrectionRequest
    @actor_user_id INT, @request_type VARCHAR(10), @enrollment_id INT, @assessment_id INT = NULL,
    @proposed_score DECIMAL(6,2) = NULL, @proposed_final_score DECIMAL(5,2) = NULL, @reason NVARCHAR(255),
    @request_id INT OUTPUT AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @offering INT = (SELECT offering_id FROM dbo.Enrollments WHERE enrollment_id = @enrollment_id);
    IF @offering IS NULL THROW 50150, 'Enrollment not found.', 1;
    IF dbo.fn_IsAssignedInstructor(@actor_user_id, @offering) = 0 THROW 50151, 'Assigned Instructor required.', 1;
    IF LEN(LTRIM(RTRIM(ISNULL(@reason, '')))) = 0 THROW 50152, 'A nonblank correction reason is mandatory.', 1;
    BEGIN TRY
        BEGIN TRAN;
        IF @request_type = 'Score'
        BEGIN
            DECLARE @rid INT, @old DECIMAL(6,2), @max DECIMAL(6,2);
            SELECT @rid = r.result_id, @old = r.score, @max = a.max_score
            FROM dbo.Assessment_Results r JOIN dbo.Assessments a ON a.assessment_id = r.assessment_id
            WHERE r.enrollment_id = @enrollment_id AND r.assessment_id = @assessment_id AND r.is_current = 1 AND a.offering_id = @offering;
            IF @rid IS NULL THROW 50153, 'No current score exists to correct.', 1;
            IF @proposed_score IS NULL OR @proposed_score < 0 OR @proposed_score > @max THROW 50154, 'Proposed score must be between 0 and the assessment maximum.', 1;
            IF @proposed_score = @old THROW 50155, 'Proposed score equals the current score.', 1;
            IF EXISTS (SELECT 1 FROM dbo.Grade_Correction_Requests WITH (UPDLOCK, HOLDLOCK) WHERE current_result_id = @rid AND request_status = 'Pending')
                THROW 50156, 'A pending request already exists for this score.', 1;
            INSERT dbo.Grade_Correction_Requests(request_type, enrollment_id, assessment_id, current_result_id, proposed_score, request_reason, requested_by_user_id)
            VALUES ('Score', @enrollment_id, @assessment_id, @rid, @proposed_score, @reason, @actor_user_id);
        END
        ELSE IF @request_type = 'FinalGrade'
        BEGIN
            DECLARE @fid INT = (SELECT final_grade_id FROM dbo.Final_Grades WHERE enrollment_id = @enrollment_id AND is_current = 1);
            IF @fid IS NULL THROW 50157, 'No current final grade exists to correct.', 1;
            IF @proposed_final_score IS NULL THROW 50158, 'Proposed final score required.', 1;
            IF EXISTS (SELECT 1 FROM dbo.Grade_Correction_Requests WITH (UPDLOCK, HOLDLOCK) WHERE current_final_grade_id = @fid AND request_status = 'Pending')
                THROW 50156, 'A pending request already exists for this final grade.', 1;
            INSERT dbo.Grade_Correction_Requests(request_type, enrollment_id, current_final_grade_id, proposed_final_score, request_reason, requested_by_user_id)
            VALUES ('FinalGrade', @enrollment_id, @fid, @proposed_final_score, @reason, @actor_user_id);
        END
        ELSE THROW 50159, 'request_type must be Score or FinalGrade.', 1;
        SET @request_id = SCOPE_IDENTITY();
        COMMIT;
    END TRY
    BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; THROW; END CATCH
END;
GO
/* Registrar approves/rejects. Approval applies the change as NEW versions (old rows keep value, author, timestamp, reason). */
CREATE OR ALTER PROCEDURE dbo.usp_DecideCorrectionRequest
    @actor_user_id INT, @request_id INT, @decision VARCHAR(10), @decision_note NVARCHAR(255) = NULL AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_HasRole(@actor_user_id, N'Registrar') = 0 THROW 50160, 'Registrar role required.', 1;
    IF @decision NOT IN ('Approved','Rejected') THROW 50161, 'Decision must be Approved or Rejected.', 1;
    BEGIN TRY
        BEGIN TRAN;
        DECLARE @type VARCHAR(10), @enr INT, @asm INT, @cur_res INT, @cur_fg INT, @p_score DECIMAL(6,2), @p_final DECIMAL(5,2),
                @reason NVARCHAR(255), @requester INT, @status VARCHAR(10);
        SELECT @type = request_type, @enr = enrollment_id, @asm = assessment_id, @cur_res = current_result_id, @cur_fg = current_final_grade_id,
               @p_score = proposed_score, @p_final = proposed_final_score, @reason = request_reason, @requester = requested_by_user_id, @status = request_status
        FROM dbo.Grade_Correction_Requests WITH (UPDLOCK, HOLDLOCK) WHERE request_id = @request_id;
        IF @status IS NULL THROW 50162, 'Request not found.', 1;
        IF @status <> 'Pending' THROW 50163, 'Request already decided.', 1;
        IF @requester = @actor_user_id THROW 50164, 'The requester cannot decide their own request.', 1;
        IF @decision = 'Rejected'
        BEGIN
            UPDATE dbo.Grade_Correction_Requests SET request_status = 'Rejected', decided_by_user_id = @actor_user_id,
                   decided_at = SYSUTCDATETIME(), decision_note = @decision_note WHERE request_id = @request_id;
        END
        ELSE
        BEGIN
            DECLARE @new_res INT = NULL, @new_fg INT = NULL;
            IF @type = 'Score'
            BEGIN
                IF NOT EXISTS (SELECT 1 FROM dbo.Assessment_Results WHERE result_id = @cur_res AND is_current = 1)
                    THROW 50165, 'The score was superseded since the request; submit a new request.', 1;
                -- FIX (2026-12-02): an approved score correction recalculates the final grade from the scores. If the
                -- current final grade was set by an approved FinalGrade correction, that recalculation would silently
                -- overwrite the Registrar's decision, so the approval is refused and nothing is written.
                IF EXISTS (SELECT 1 FROM dbo.Grade_Correction_Requests g
                           JOIN dbo.Final_Grades f ON f.final_grade_id = g.applied_final_grade_id AND f.is_current = 1
                           WHERE g.enrollment_id = @enr AND g.request_type = 'FinalGrade' AND g.request_status = 'Approved')
                    THROW 50166, 'The current final grade was set by an approved final-grade correction; a score correction would overwrite it. Reject this request and, if needed, submit a new final-grade correction.', 1;
                UPDATE dbo.Assessment_Results SET is_current = 0 WHERE result_id = @cur_res;
                INSERT dbo.Assessment_Results(enrollment_id, assessment_id, score, entered_by_user_id, is_current, change_reason)
                VALUES (@enr, @asm, @p_score, @requester, 1, @reason);
                SET @new_res = SCOPE_IDENTITY();
                IF EXISTS (SELECT 1 FROM dbo.Enrollments WHERE enrollment_id = @enr AND enrollment_status = 'Completed')
                BEGIN
                    DECLARE @why NVARCHAR(255) = LEFT(N'Recalculated after approved score correction #' + CAST(@request_id AS NVARCHAR(10)) + N': ' + @reason, 255);
                    EXEC dbo.usp_IssueFinalGrade @enr, @requester, @why, NULL, @new_fg OUTPUT;
                END
            END
            ELSE
            BEGIN
                IF NOT EXISTS (SELECT 1 FROM dbo.Final_Grades WHERE final_grade_id = @cur_fg AND is_current = 1)
                    THROW 50165, 'The final grade was superseded since the request; submit a new request.', 1;
                EXEC dbo.usp_IssueFinalGrade @enr, @requester, @reason, @p_final, @new_fg OUTPUT;
            END
            UPDATE dbo.Grade_Correction_Requests SET request_status = 'Approved', decided_by_user_id = @actor_user_id,
                   decided_at = SYSUTCDATETIME(), decision_note = @decision_note,
                   applied_result_id = @new_res, applied_final_grade_id = @new_fg WHERE request_id = @request_id;
        END
        COMMIT;
    END TRY
    BEGIN CATCH IF @@TRANCOUNT > 0 ROLLBACK; THROW; END CATCH
END;
GO
/* ---------------- attendance ---------------- */
CREATE OR ALTER PROCEDURE dbo.usp_CreateClassSession
    @actor_user_id INT, @offering_id INT, @session_date DATE, @start_time TIME, @end_time TIME, @session_topic NVARCHAR(150) = NULL,
    @session_id INT OUTPUT AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF dbo.fn_IsAssignedInstructor(@actor_user_id, @offering_id) = 0 THROW 50170, 'Assigned Instructor required.', 1;
    IF NOT EXISTS (SELECT 1 FROM dbo.Course_Offerings o JOIN dbo.Semesters s ON s.semester_id = o.semester_id
                   WHERE o.offering_id = @offering_id AND @session_date BETWEEN s.start_date AND s.end_date)
        THROW 50171, 'Session date is outside the semester.', 1;
    INSERT dbo.Class_Sessions(offering_id, session_date, start_time, end_time, session_topic) VALUES (@offering_id, @session_date, @start_time, @end_time, @session_topic);
    SET @session_id = SCOPE_IDENTITY();
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_RecordAttendance @actor_user_id INT, @session_id INT, @enrollment_id INT, @attendance_status VARCHAR(8) AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @off INT = (SELECT offering_id FROM dbo.Class_Sessions WHERE session_id = @session_id);
    IF @off IS NULL THROW 50180, 'Session not found.', 1;
    IF @attendance_status IS NULL OR @attendance_status NOT IN ('Present','Absent','Excused','Late') THROW 50183, 'Invalid attendance status.', 1;
    IF dbo.fn_IsAssignedInstructor(@actor_user_id, @off) = 0 THROW 50181, 'Assigned Instructor required.', 1;
    IF NOT EXISTS (SELECT 1 FROM dbo.Enrollments WHERE enrollment_id = @enrollment_id AND offering_id = @off AND enrollment_status <> 'Dropped')
        THROW 50182, 'Enrollment does not belong to this offering or is Dropped.', 1;
    IF EXISTS (SELECT 1 FROM dbo.Attendance_Records WHERE session_id = @session_id AND enrollment_id = @enrollment_id)
        UPDATE dbo.Attendance_Records SET attendance_status = @attendance_status, recorded_at = SYSUTCDATETIME()
        WHERE session_id = @session_id AND enrollment_id = @enrollment_id;
    ELSE
        INSERT dbo.Attendance_Records(session_id, enrollment_id, attendance_status) VALUES (@session_id, @enrollment_id, @attendance_status);
END;
GO
