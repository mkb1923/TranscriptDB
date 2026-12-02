/* 07_seed_config.sql - required reference/configuration data (run once, as dbo).
   Bootstrap rows use updated_by_user_id = NULL (Phase 1 4.8). */
USE TranscriptDB;
GO
SET QUOTED_IDENTIFIER ON;
GO
INSERT dbo.Roles(role_name, description) VALUES
 (N'Student', N'Own transcript, statistics, registration'),
 (N'Instructor', N'Assigned offerings: assessments, scores, attendance, correction requests'),
 (N'Registrar', N'Official records, registration exceptions, correction approval, graduation'),
 (N'Administrator', N'Accounts, structure, schemes, settings; audit of grades');
INSERT dbo.System_Settings(setting_key, setting_value, value_type, description, updated_by_user_id) VALUES
 ('repeat_policy', N'LATEST', 'string', N'Cumulative GPA repeat rule: LATEST, BEST or ALL (A3)', NULL),
 ('gpa_max_points', N'4.00', 'decimal', N'Maximum grade point; fixed in this model', NULL),
 ('score_decimal_places', N'2', 'int', N'Score precision; fixed at 2 (A2)', NULL);
-- one statement so the overlap trigger sees a consistent set; ranges are complete and disjoint at 0.01
INSERT dbo.Difficulty_Bands(band_name, min_average, max_average) VALUES
 ('Hard', 0.00, 49.99), ('Medium', 50.00, 69.99), ('Easy', 70.00, 100.00);
/* Demo grading scale (decision D11): ILLUSTRATIVE, not an official university regulation.
   Phase 1 gives only AA 90-100 = 4.00 and BA 85-89.99 = 3.50; the rest is extrapolated. */
INSERT dbo.Grading_Schemes(scheme_name, version_number, scheme_status) VALUES (N'Standard 4.0 scale', 1, 'Draft');
DECLARE @s INT = SCOPE_IDENTITY();
INSERT dbo.Grade_Scales(grading_scheme_id, letter_grade, min_score, max_score, grade_point, is_passing) VALUES
 (@s,'AA',90.00,100.00,4.00,1), (@s,'BA',85.00,89.99,3.50,1), (@s,'BB',80.00,84.99,3.00,1),
 (@s,'CB',75.00,79.99,2.50,1), (@s,'CC',70.00,74.99,2.00,1), (@s,'DC',60.00,69.99,1.00,1),
 (@s,'FF',0.00,59.99,0.00,0);
UPDATE dbo.Grading_Schemes SET scheme_status = 'Published' WHERE grading_scheme_id = @s;
GO
