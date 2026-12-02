using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Localization;
using TranscriptWeb.Data;
using TranscriptWeb.Localization;
using TranscriptWeb.Models;
using TranscriptWeb.Security;

namespace TranscriptWeb.Controllers;

/// <summary>
/// Instructor panel: own offerings, grade grid and first-time score entry, assessments, finalization,
/// correction requests, class sessions and attendance. Assignment is checked with dbo.fn_IsAssignedInstructor
/// (scalar function, covered by the EXECUTE grant), so Offering_Instructors is never read directly.
/// Registrar / Administrator can open the same pages read-only.
/// </summary>
[Authorize(Roles = Roles.StaffAny)]
public class InstructorController(Db db, IStringLocalizer<SharedResource> l) : AppController(db, l)
{
    public static readonly string[] AssessmentTypes = ["Quiz", "Midterm", "Project", "Lab", "Final", "Other"];
    public static readonly string[] AttendanceStatuses = ["Present", "Absent", "Excused", "Late"];

    private async Task<bool> IsAssignedAsync(int offeringId) =>
        await Db.QuerySingleAsync<bool?>("SELECT dbo.fn_IsAssignedInstructor(@u, @o)", new { u = Actor, o = offeringId }) == true;

    private bool IsStaffReader => User.IsInRole(Roles.Registrar) || User.IsInRole(Roles.Administrator);

    public async Task<IActionResult> Index()
    {
        var mineOnly = !IsStaffReader;
        ViewBag.MineOnly = mineOnly;
        return View(await Db.QueryAsync<OfferingRow>($"""
            SELECT o.offering_id, c.course_code, c.course_name, o.section_code, y.year_label, sm.term_name, o.offering_status,
                   d.graded_students, d.class_average, d.difficulty,
                   dbo.fn_IsAssignedInstructor(@u, o.offering_id) AS assigned,
                   (SELECT COUNT(*) FROM dbo.Enrollments e WHERE e.offering_id = o.offering_id AND e.enrollment_status = 'Registered') AS registered
            FROM dbo.Course_Offerings o
            JOIN dbo.Courses c ON c.course_id = o.course_id
            JOIN dbo.Semesters sm ON sm.semester_id = o.semester_id
            JOIN dbo.Academic_Years y ON y.academic_year_id = sm.academic_year_id
            JOIN dbo.vw_OfferingDifficulty d ON d.offering_id = o.offering_id
            {(mineOnly ? "WHERE dbo.fn_IsAssignedInstructor(@u, o.offering_id) = 1" : "")}
            ORDER BY sm.start_date DESC, c.course_code, o.section_code
            """, new { u = Actor }));
    }

    public async Task<IActionResult> Offering(int id)
    {
        var assigned = await IsAssignedAsync(id);
        if (!assigned && !IsStaffReader) return Forbid();
        var off = await Db.QuerySingleAsync<OfferingRow>("""
            SELECT o.offering_id, o.course_id, c.course_code, c.course_name, o.section_code, y.year_label, sm.term_name,
                   sm.start_date, sm.end_date, o.offering_status, o.credits_at_offering, o.capacity,
                   gs.scheme_name, gs.version_number, d.graded_students, d.class_average, d.difficulty
            FROM dbo.Course_Offerings o
            JOIN dbo.Courses c ON c.course_id = o.course_id
            JOIN dbo.Semesters sm ON sm.semester_id = o.semester_id
            JOIN dbo.Academic_Years y ON y.academic_year_id = sm.academic_year_id
            JOIN dbo.Grading_Schemes gs ON gs.grading_scheme_id = o.grading_scheme_id
            JOIN dbo.vw_OfferingDifficulty d ON d.offering_id = o.offering_id
            WHERE o.offering_id = @id
            """, new { id });
        if (off is null) return NotFound();

        var scores = await Db.QueryAsync<ScoreRow>("""
            SELECT h.enrollment_id, h.assessment_id, h.score
            FROM dbo.vw_ResultHistory h JOIN dbo.Enrollments e ON e.enrollment_id = h.enrollment_id
            WHERE e.offering_id = @id AND h.is_current = 1
            """, new { id });
        var finals = await Db.QueryAsync<FinalGradeRow>("""
            SELECT f.enrollment_id, f.final_score, f.letter_grade, f.grade_point
            FROM dbo.vw_FinalGradeHistory f JOIN dbo.Enrollments e ON e.enrollment_id = f.enrollment_id
            WHERE e.offering_id = @id AND f.is_current = 1
            """, new { id });
        var attendance = await Db.QueryAsync<AttendanceRow>("""
            SELECT enrollment_id, max_allowed_absences, used_absences, remaining_absences, recorded_sessions,
                   expected_sessions, is_incomplete, limit_exceeded
            FROM dbo.vw_AttendanceSummary WHERE offering_id = @id
            """, new { id });

        return View(new OfferingDetailViewModel
        {
            Offering = off,
            Assigned = assigned,
            Assessments = await Db.QueryAsync<AssessmentRow>("""
                SELECT assessment_id, assessment_name, assessment_type, weight_percent, max_score, assessment_date
                FROM dbo.Assessments WHERE offering_id = @id ORDER BY assessment_date, assessment_id
                """, new { id }),
            Roster = await Db.QueryAsync<RosterRow>("""
                SELECT enrollment_id, student_id, student_number, first_name, last_name, enrollment_status
                FROM dbo.vw_OfferingRoster WHERE offering_id = @id AND enrollment_status <> 'Dropped' ORDER BY student_number
                """, new { id }),
            Scores = scores.ToDictionary(s => (s.EnrollmentId, s.AssessmentId), s => s.Score),
            Finals = finals.ToDictionary(f => f.EnrollmentId),
            Attendance = attendance.ToDictionary(a => a.EnrollmentId),
            Sessions = await Db.QueryAsync<SessionRow>("""
                SELECT session_id, session_date, start_time, end_time, session_topic
                FROM dbo.Class_Sessions WHERE offering_id = @id ORDER BY session_date DESC, start_time DESC
                """, new { id }),
            Requests = await Db.QueryAsync<CorrectionRow>("""
                SELECT r.request_id, r.request_type, r.enrollment_id, a.assessment_name, r.proposed_score, r.proposed_final_score,
                       r.request_reason, r.request_status, r.requested_at, r.decided_at, r.decision_note, st.student_number
                FROM dbo.Grade_Correction_Requests r
                JOIN dbo.Enrollments e ON e.enrollment_id = r.enrollment_id
                JOIN dbo.Students st ON st.student_id = e.student_id
                LEFT JOIN dbo.Assessments a ON a.assessment_id = r.assessment_id
                WHERE e.offering_id = @id ORDER BY r.request_id DESC
                """, new { id }),
        });
    }

    /// <summary>First-time scores only (usp_RecordAssessmentResult). Form fields: score_{enrollmentId}_{assessmentId}.</summary>
    [HttpPost, Authorize(Roles = Roles.Instructor)]
    public async Task<IActionResult> SaveScores(int id, IFormCollection form)
    {
        if (!await IsAssignedAsync(id)) return Forbid();
        int saved = 0;
        var errors = new List<string>();
        foreach (var (key, value) in form)
        {
            if (!key.StartsWith("score_") || string.IsNullOrWhiteSpace(value)) continue;
            var parts = key.Split('_');
            if (parts.Length != 3 || !int.TryParse(parts[1], out var enr) || !int.TryParse(parts[2], out var asm)) continue;
            if (!TryDecimal(value, out var score) || score is null) { errors.Add(L["InvalidNumber", value.ToString()]); continue; }
            try
            {
                await Db.ExecAsync("dbo.usp_RecordAssessmentResult",
                    new { actor_user_id = Actor, enrollment_id = enr, assessment_id = asm, score });
                saved++;
            }
            catch (DbRuleException ex) { errors.Add(Describe(ex)); }
        }
        if (saved > 0) Success("ScoresSaved", saved);
        else if (errors.Count == 0) TempData["Info"] = L["NothingToSave"].Value;
        if (errors.Count > 0) Fail(string.Join(" · ", errors.Distinct()));
        return RedirectToAction(nameof(Offering), new { id });
    }

    [HttpPost, Authorize(Roles = Roles.Instructor)]
    public async Task<IActionResult> AddAssessment(int id, string assessmentName, string assessmentType, string weightPercent,
        string maxScore, DateTime? assessmentDate)
    {
        if (!await IsAssignedAsync(id)) return Forbid();
        if (!TryDecimal(weightPercent, out var w) || w is null || !TryDecimal(maxScore, out var m) || m is null)
            Fail(L["InvalidNumber", $"{weightPercent} / {maxScore}"]);
        else
            await RunAsync(() => Db.ExecAsync("dbo.usp_CreateAssessment", new
            {
                actor_user_id = Actor, offering_id = id, assessment_name = assessmentName?.Trim(), assessment_type = assessmentType,
                weight_percent = w, max_score = m, assessment_date = assessmentDate, assessment_id = (int?)null
            }), "AssessmentAdded");
        return RedirectToAction(nameof(Offering), new { id });
    }

    /// <summary>usp_FinalizeOffering: issues final grades for every Registered enrollment; returns the ones that failed.</summary>
    [HttpPost, Authorize(Roles = Roles.Instructor + "," + Roles.Registrar)]
    public async Task<IActionResult> Finalize(int id)
    {
        // Same rule as dbo.usp_FinalizeEnrollment (assigned Instructor or Registrar), checked before calling the
        // procedure so that nobody gets a misleading "done" message for an offering they may not finalize.
        var status = await Db.QuerySingleAsync<string?>("SELECT offering_status FROM dbo.Course_Offerings WHERE offering_id = @id", new { id });
        if (status is null) return NotFound();
        if (!User.IsInRole(Roles.Registrar) && !await IsAssignedAsync(id)) return Forbid();
        var registered = await Db.QuerySingleAsync<int>(
            "SELECT COUNT(*) FROM dbo.Enrollments WHERE offering_id = @id AND enrollment_status = 'Registered'", new { id });
        if (registered == 0)
        {
            TempData["Info"] = L["NothingToFinalize"].Value;
            return RedirectToAction(nameof(Offering), new { id });
        }
        try
        {
            var failed = await Db.ProcAsync<FinalizeFailure>("dbo.usp_FinalizeOffering", new { actor_user_id = Actor, offering_id = id });
            if (failed.Count == 0) Success("FinalizeDone");
            else if (failed.Count < registered) { Success("FinalizePartial", registered - failed.Count, registered); Fail(string.Join(" · ", failed.Select(f => $"#{f.EnrollmentId}: {f.ErrorMessage}"))); }
            else Fail(string.Join(" · ", failed.Select(f => $"#{f.EnrollmentId}: {f.ErrorMessage}")));
        }
        catch (DbRuleException ex) { Fail(Describe(ex)); }
        return RedirectToAction(nameof(Offering), new { id });
    }

    [HttpPost, Authorize(Roles = Roles.Instructor)]
    public async Task<IActionResult> RequestCorrection(int id, int enrollmentId, string requestType, int? assessmentId,
        string proposed, string reason)
    {
        if (!await IsAssignedAsync(id)) return Forbid();
        if (!TryDecimal(proposed, out var p) || p is null)
            Fail(L["InvalidNumber", proposed ?? ""]);
        else
            await RunAsync(() => Db.ExecAsync("dbo.usp_SubmitCorrectionRequest", new
            {
                actor_user_id = Actor, request_type = requestType, enrollment_id = enrollmentId,
                assessment_id = requestType == "Score" ? assessmentId : null,
                proposed_score = requestType == "Score" ? p : null,
                proposed_final_score = requestType == "FinalGrade" ? p : null,
                reason, request_id = (int?)null
            }), "CorrectionSubmitted");
        return RedirectToAction(nameof(Offering), new { id });
    }

    [HttpPost, Authorize(Roles = Roles.Instructor)]
    public async Task<IActionResult> AddSession(int id, DateTime sessionDate, TimeSpan startTime, TimeSpan endTime, string? sessionTopic)
    {
        if (!await IsAssignedAsync(id)) return Forbid();
        await RunAsync(() => Db.ExecAsync("dbo.usp_CreateClassSession", new
        {
            actor_user_id = Actor, offering_id = id, session_date = sessionDate.Date, start_time = startTime, end_time = endTime,
            session_topic = string.IsNullOrWhiteSpace(sessionTopic) ? null : sessionTopic, session_id = (int?)null
        }), "SessionAdded");
        return RedirectToAction(nameof(Offering), new { id });
    }

    /// <summary>Form fields: att_{enrollmentId} = Present/Absent/Excused/Late (blank = unchanged).</summary>
    [HttpPost, Authorize(Roles = Roles.Instructor)]
    public async Task<IActionResult> RecordAttendance(int id, int sessionId, IFormCollection form)
    {
        if (!await IsAssignedAsync(id)) return Forbid();
        int saved = 0;
        var errors = new List<string>();
        foreach (var (key, value) in form)
        {
            if (!key.StartsWith("att_") || string.IsNullOrWhiteSpace(value) || !int.TryParse(key[4..], out var enr)) continue;
            try
            {
                await Db.ExecAsync("dbo.usp_RecordAttendance",
                    new { actor_user_id = Actor, session_id = sessionId, enrollment_id = enr, attendance_status = value.ToString() });
                saved++;
            }
            catch (DbRuleException ex) { errors.Add(Describe(ex)); }
        }
        if (saved > 0) Success("AttendanceSaved", saved);
        if (errors.Count > 0) Fail(string.Join(" · ", errors.Distinct()));
        return RedirectToAction(nameof(Offering), new { id });
    }

    public class FinalizeFailure { public int EnrollmentId { get; set; } public string ErrorMessage { get; set; } = ""; }
}
