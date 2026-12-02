/* 05_triggers.sql - integrity rules that CHECK constraints cannot express (Phase 1 Sections 4.4-4.8).
   Pattern: set-based test; on violation ROLLBACK + THROW. Applies to ANY writer, not only the procedures. */
USE TranscriptDB;
GO
SET QUOTED_IDENTIFIER ON; SET ANSI_NULLS ON;
GO
/* 1. Prerequisite cycles: checks the complete post-update graph incl. multi-row changes; serialised by an applock. */
CREATE OR ALTER TRIGGER dbo.trg_CoursePrereq_NoCycle ON dbo.Course_Prerequisites AFTER INSERT, UPDATE AS
BEGIN
    SET NOCOUNT ON;
    EXEC sp_getapplock @Resource = N'prereq_graph', @LockMode = N'Exclusive', @LockOwner = N'Transaction', @LockTimeout = 15000;
    ;WITH walk AS (
        SELECT i.course_id AS origin, i.prerequisite_course_id AS node, 1 AS depth FROM inserted i
        UNION ALL
        SELECT w.origin, cp.prerequisite_course_id, w.depth + 1
        FROM walk w JOIN dbo.Course_Prerequisites cp ON cp.course_id = w.node
        WHERE w.node <> w.origin AND w.depth < 200
    )
    SELECT origin INTO #cyc FROM walk WHERE node = origin OPTION (MAXRECURSION 250);
    IF EXISTS (SELECT 1 FROM #cyc)
    BEGIN
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW 50300, 'Prerequisite cycle rejected.', 1;
    END
END;
GO
/* 2. Graduation chronology */
CREATE OR ALTER TRIGGER dbo.trg_Students_Chronology ON dbo.Students AFTER INSERT, UPDATE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM inserted i JOIN dbo.Semesters a ON a.semester_id = i.admission_semester_id
               JOIN dbo.Semesters g ON g.semester_id = i.graduation_semester_id WHERE g.start_date < a.start_date)
    BEGIN IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION; THROW 50301, 'Graduation semester precedes admission semester.', 1; END
    IF EXISTS (SELECT 1 FROM deleted d JOIN inserted i ON i.student_id = d.student_id
               WHERE d.academic_status = 'Graduated' AND i.academic_status <> 'Graduated')
    BEGIN IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION; THROW 50302, 'A graduated student cannot be reverted.', 1; END
END;
GO
/* 3. Semester dates inside the parent academic year */
CREATE OR ALTER TRIGGER dbo.trg_Semesters_Dates ON dbo.Semesters AFTER INSERT, UPDATE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM inserted i JOIN dbo.Academic_Years y ON y.academic_year_id = i.academic_year_id
               WHERE i.start_date < y.start_date OR i.end_date > y.end_date)
    BEGIN IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION; THROW 50303, 'Semester dates must lie within the academic year.', 1; END
END;
GO
/* 4. Grading schemes: published/retired schemes are immutable (only Published -> Retired allowed) */
CREATE OR ALTER TRIGGER dbo.trg_GradingSchemes_Guard ON dbo.Grading_Schemes AFTER UPDATE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted d JOIN inserted i ON i.grading_scheme_id = d.grading_scheme_id
               WHERE (d.scheme_status = 'Retired')
                  OR (d.scheme_status = 'Published' AND NOT (i.scheme_status = 'Retired' AND i.scheme_name = d.scheme_name AND i.version_number = d.version_number))
                  OR (d.scheme_status = 'Draft' AND i.scheme_status = 'Retired'))
    BEGIN IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION; THROW 50304, 'Published/Retired grading schemes are immutable.', 1; END
END;
GO
CREATE OR ALTER TRIGGER dbo.trg_GradeScales_Guard ON dbo.Grade_Scales AFTER INSERT, UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM (SELECT grading_scheme_id FROM inserted UNION SELECT grading_scheme_id FROM deleted) x
               JOIN dbo.Grading_Schemes s ON s.grading_scheme_id = x.grading_scheme_id WHERE s.scheme_status <> 'Draft')
    BEGIN IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION; THROW 50305, 'Grade bands of a Published/Retired scheme cannot change.', 1; END
    IF EXISTS (SELECT 1 FROM inserted a JOIN dbo.Grade_Scales b ON b.grading_scheme_id = a.grading_scheme_id AND b.grade_scale_id <> a.grade_scale_id
               WHERE a.min_score <= b.max_score AND b.min_score <= a.max_score)
    BEGIN IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION; THROW 50306, 'Grade bands overlap.', 1; END
END;
GO
/* 5. Offering scheme/credits frozen after first enrollment */
CREATE OR ALTER TRIGGER dbo.trg_Offerings_Freeze ON dbo.Course_Offerings AFTER UPDATE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM inserted i JOIN deleted d ON d.offering_id = i.offering_id
               WHERE (i.grading_scheme_id <> d.grading_scheme_id OR i.credits_at_offering <> d.credits_at_offering
                      OR i.course_id <> d.course_id OR i.semester_id <> d.semester_id)
                 AND EXISTS (SELECT 1 FROM dbo.Enrollments e WHERE e.offering_id = i.offering_id))
    BEGIN IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION; THROW 50307, 'Scheme, credits, course and semester are frozen after the first enrollment.', 1; END
END;
GO
/* 6. Enrollment guard: legal transitions, immutability of keys, A9, Completed needs a current final grade */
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
    IF EXISTS (SELECT 1 FROM inserted i WHERE i.enrollment_status = 'Completed'
               AND NOT EXISTS (SELECT 1 FROM dbo.Final_Grades f WHERE f.enrollment_id = i.enrollment_id AND f.is_current = 1))
    BEGIN IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION; THROW 50310, 'A Completed enrollment needs exactly one current final grade.', 1; END
END;
GO
/* 7. Assessment definitions frozen after the first grade */
CREATE OR ALTER TRIGGER dbo.trg_Assessments_Freeze ON dbo.Assessments AFTER INSERT, UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM (SELECT offering_id FROM inserted UNION SELECT offering_id FROM deleted) x
               WHERE EXISTS (SELECT 1 FROM dbo.Assessment_Results r JOIN dbo.Assessments a ON a.assessment_id = r.assessment_id WHERE a.offering_id = x.offering_id))
    BEGIN IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION; THROW 50311, 'Assessment definitions are frozen after the first grade.', 1; END
END;
GO
/* 8. Assessment_Results: same offering, score <= max, correction needs reason, history rows immutable */
CREATE OR ALTER TRIGGER dbo.trg_AssessmentResults_Validate ON dbo.Assessment_Results AFTER INSERT, UPDATE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM inserted i JOIN deleted d ON d.result_id = i.result_id
               WHERE i.enrollment_id <> d.enrollment_id OR i.assessment_id <> d.assessment_id OR i.score <> d.score
                  OR i.entered_by_user_id <> d.entered_by_user_id OR i.entered_at <> d.entered_at
                  OR ISNULL(i.change_reason, N'') <> ISNULL(d.change_reason, N'') OR (d.is_current = 0 AND i.is_current = 1))
    BEGIN IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION; THROW 50312, 'Score versions are immutable; only is_current 1 -> 0 may change.', 1; END
    IF EXISTS (SELECT 1 FROM inserted i JOIN dbo.Assessments a ON a.assessment_id = i.assessment_id
               JOIN dbo.Enrollments e ON e.enrollment_id = i.enrollment_id
               WHERE a.offering_id <> e.offering_id OR i.score > a.max_score)
    BEGIN IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION; THROW 50313, 'Score must belong to the same offering and not exceed the maximum.', 1; END
    IF EXISTS (SELECT 1 FROM inserted i WHERE NOT EXISTS (SELECT 1 FROM deleted d WHERE d.result_id = i.result_id)
               AND EXISTS (SELECT 1 FROM dbo.Assessment_Results p WHERE p.enrollment_id = i.enrollment_id AND p.assessment_id = i.assessment_id AND p.result_id <> i.result_id)
               AND LEN(LTRIM(RTRIM(ISNULL(i.change_reason, N'')))) = 0)
    BEGIN IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION; THROW 50314, 'A correction requires a nonblank reason.', 1; END
END;
GO
/* 9. Final_Grades: band must belong to the offering's scheme; correction reason; history immutable */
CREATE OR ALTER TRIGGER dbo.trg_FinalGrades_Validate ON dbo.Final_Grades AFTER INSERT, UPDATE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM inserted i JOIN deleted d ON d.final_grade_id = i.final_grade_id
               WHERE i.enrollment_id <> d.enrollment_id OR i.final_score <> d.final_score OR i.grade_scale_id <> d.grade_scale_id
                  OR i.calculated_by_user_id <> d.calculated_by_user_id OR i.calculated_at <> d.calculated_at
                  OR ISNULL(i.change_reason, N'') <> ISNULL(d.change_reason, N'') OR (d.is_current = 0 AND i.is_current = 1))
    BEGIN IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION; THROW 50315, 'Final-grade versions are immutable; only is_current 1 -> 0 may change.', 1; END
    IF EXISTS (SELECT 1 FROM inserted i JOIN dbo.Enrollments e ON e.enrollment_id = i.enrollment_id
               JOIN dbo.Course_Offerings o ON o.offering_id = e.offering_id JOIN dbo.Grade_Scales g ON g.grade_scale_id = i.grade_scale_id
               WHERE g.grading_scheme_id <> o.grading_scheme_id OR ROUND(i.final_score, 2) NOT BETWEEN g.min_score AND g.max_score)
    BEGIN IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION; THROW 50316, 'Band must belong to the offering scheme and match the score.', 1; END
    IF EXISTS (SELECT 1 FROM inserted i WHERE NOT EXISTS (SELECT 1 FROM deleted d WHERE d.final_grade_id = i.final_grade_id)
               AND EXISTS (SELECT 1 FROM dbo.Final_Grades p WHERE p.enrollment_id = i.enrollment_id AND p.final_grade_id <> i.final_grade_id)
               AND LEN(LTRIM(RTRIM(ISNULL(i.change_reason, N'')))) = 0)
    BEGIN IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION; THROW 50317, 'A correction requires a nonblank reason.', 1; END
END;
GO
/* 10. Attendance: same offering; policy frozen after first record and never deleted independently */
CREATE OR ALTER TRIGGER dbo.trg_Attendance_SameOffering ON dbo.Attendance_Records AFTER INSERT, UPDATE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM inserted i JOIN dbo.Class_Sessions s ON s.session_id = i.session_id
               JOIN dbo.Enrollments e ON e.enrollment_id = i.enrollment_id WHERE s.offering_id <> e.offering_id)
    BEGIN IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION; THROW 50318, 'Session and enrollment must belong to the same offering.', 1; END
END;
GO
CREATE OR ALTER TRIGGER dbo.trg_AttendancePolicies_Guard ON dbo.Attendance_Policies AFTER UPDATE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM inserted i JOIN deleted d ON d.attendance_policy_id = i.attendance_policy_id
               WHERE (i.max_allowed_absences <> d.max_allowed_absences OR i.excused_counts_as_absence <> d.excused_counts_as_absence OR i.offering_id <> d.offering_id)
                 AND EXISTS (SELECT 1 FROM dbo.Attendance_Records ar JOIN dbo.Class_Sessions cs ON cs.session_id = ar.session_id WHERE cs.offering_id = i.offering_id))
    BEGIN IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION; THROW 50319, 'Attendance policy is frozen after the first attendance record.', 1; END
END;
GO
/* 11. Difficulty bands must not overlap */
CREATE OR ALTER TRIGGER dbo.trg_DifficultyBands_Validate ON dbo.Difficulty_Bands AFTER INSERT, UPDATE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM inserted a JOIN dbo.Difficulty_Bands b ON b.band_id <> a.band_id
               WHERE a.min_average <= b.max_average AND b.min_average <= a.max_average)
    BEGIN IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION; THROW 50320, 'Difficulty bands overlap.', 1; END
END;
GO
/* 12. Correction requests: decided rows immutable; only Pending -> Approved/Rejected */
CREATE OR ALTER TRIGGER dbo.trg_GCR_Guard ON dbo.Grade_Correction_Requests AFTER INSERT, UPDATE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM inserted i WHERE NOT EXISTS (SELECT 1 FROM deleted d WHERE d.request_id = i.request_id) AND i.request_status <> 'Pending')
    BEGIN IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION; THROW 50321, 'A new request must be Pending.', 1; END
    IF EXISTS (SELECT 1 FROM inserted i JOIN deleted d ON d.request_id = i.request_id
               WHERE d.request_status <> 'Pending'
                  OR i.request_type <> d.request_type OR i.enrollment_id <> d.enrollment_id OR ISNULL(i.assessment_id, 0) <> ISNULL(d.assessment_id, 0)
                  OR ISNULL(i.proposed_score, -1) <> ISNULL(d.proposed_score, -1) OR ISNULL(i.proposed_final_score, -1) <> ISNULL(d.proposed_final_score, -1)
                  OR i.request_reason <> d.request_reason OR i.requested_by_user_id <> d.requested_by_user_id OR i.requested_at <> d.requested_at
                  -- FIX: the referenced versions are part of the request and must not be swapped while Pending
                  OR ISNULL(i.current_result_id, 0) <> ISNULL(d.current_result_id, 0)
                  OR ISNULL(i.current_final_grade_id, 0) <> ISNULL(d.current_final_grade_id, 0))
    BEGIN IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION; THROW 50322, 'Correction requests are immutable once decided.', 1; END
    IF EXISTS (SELECT 1 FROM inserted i WHERE i.decided_by_user_id = i.requested_by_user_id)
    BEGIN IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION; THROW 50323, 'Requester cannot decide their own request.', 1; END
END;
GO
/* 13. Hard deletion of history is prohibited for everyone (Phase 1 4.3.1) */
DECLARE @t SYSNAME, @sql NVARCHAR(MAX);
DECLARE c CURSOR LOCAL FAST_FORWARD FOR
    SELECT n FROM (VALUES ('Students'),('Enrollments'),('Assessment_Results'),('Final_Grades'),('Grade_Correction_Requests'),
                          ('Course_Offerings'),('Courses'),('Semesters'),('Academic_Years'),('Users'),('Attendance_Policies'),
                          ('Grading_Schemes'),
                          -- FIX (missing triggers): further history/reference tables were deletable directly
                          ('Attendance_Records'),('Class_Sessions'),('Instructors'),('Programs'),('Departments'),('Roles')) v(n);
                          -- Draft bands/assessments may still be deleted (guarded by their own triggers);
                          -- User_Roles / Offering_Instructors are changed through usp_RevokeRole / usp_UnassignInstructor
OPEN c; FETCH NEXT FROM c INTO @t;
WHILE @@FETCH_STATUS = 0
BEGIN
    SET @sql = N'CREATE OR ALTER TRIGGER dbo.trg_NoDelete_' + @t + N' ON dbo.' + QUOTENAME(@t) + N' INSTEAD OF DELETE AS
    BEGIN SET NOCOUNT ON; THROW 50330, ''Hard deletion of historical data is prohibited.'', 1; END;';
    EXEC (@sql);
    FETCH NEXT FROM c INTO @t;
END
CLOSE c; DEALLOCATE c;
GO
