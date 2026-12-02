/* 02_indexes.sql - indexes from Phase 1 Section 8 plus the 25th table. PK/UQ indexes are automatic. */
USE TranscriptDB;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE UNIQUE NONCLUSTERED INDEX UX_Assessment_Results_Current
    ON dbo.Assessment_Results(enrollment_id, assessment_id) WHERE is_current = 1;
CREATE UNIQUE NONCLUSTERED INDEX UX_Final_Grades_Current
    ON dbo.Final_Grades(enrollment_id) INCLUDE (final_score, grade_scale_id) WHERE is_current = 1;
CREATE NONCLUSTERED INDEX IX_Course_Offerings_Semester ON dbo.Course_Offerings(semester_id) INCLUDE (course_id);
CREATE NONCLUSTERED INDEX IX_Enrollments_Offering ON dbo.Enrollments(offering_id) INCLUDE (student_id, enrollment_status);
CREATE NONCLUSTERED INDEX IX_Courses_Department ON dbo.Courses(department_id) INCLUDE (course_code, course_name);
CREATE NONCLUSTERED INDEX IX_Prerequisites_Reverse ON dbo.Course_Prerequisites(prerequisite_course_id, course_id);
CREATE NONCLUSTERED INDEX IX_Attendance_Enrollment ON dbo.Attendance_Records(enrollment_id, session_id) INCLUDE (attendance_status);
/* additional, not in Phase 1 (implementation choice): approval queue + history lookups */
CREATE NONCLUSTERED INDEX IX_GCR_Status ON dbo.Grade_Correction_Requests(request_status, requested_at);
CREATE NONCLUSTERED INDEX IX_GCR_Enrollment ON dbo.Grade_Correction_Requests(enrollment_id);
CREATE NONCLUSTERED INDEX IX_Final_Grades_Enrollment_History ON dbo.Final_Grades(enrollment_id, final_grade_id);
GO
