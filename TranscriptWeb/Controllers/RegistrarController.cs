using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Localization;
using TranscriptWeb.Data;
using TranscriptWeb.Localization;
using TranscriptWeb.Models;
using TranscriptWeb.Security;

namespace TranscriptWeb.Controllers;

/// <summary>
/// Registrar panel: grade correction requests (usp_DecideCorrectionRequest) and graduation review
/// (vw_GraduationReview, usp_GraduateStudent, usp_SetStudentStatus). Administrators can view, only Registrars decide.
/// </summary>
[Authorize(Roles = Roles.RegistrarOrAdmin)]
public class RegistrarController(Db db, IStringLocalizer<SharedResource> l) : AppController(db, l)
{
    public async Task<IActionResult> Corrections()
    {
        var rows = await Db.QueryAsync<CorrectionRow>("""
            SELECT r.request_id, r.request_type, r.request_status, r.request_reason, r.requested_at, r.decided_at, r.decision_note,
                   r.proposed_score, r.proposed_final_score, r.requested_by_user_id, r.enrollment_id, o.offering_id,
                   a.assessment_name, a.max_score,
                   cur.score AS current_score, fg.final_score AS current_final_score, fg.letter_grade AS current_letter,
                   st.student_number, st.first_name, st.last_name,
                   c.course_code, o.section_code, y.year_label, sm.term_name,
                   ri.first_name + N' ' + ri.last_name AS requested_by_name
            FROM dbo.Grade_Correction_Requests r
            JOIN dbo.Enrollments e ON e.enrollment_id = r.enrollment_id
            JOIN dbo.Students st ON st.student_id = e.student_id
            JOIN dbo.Course_Offerings o ON o.offering_id = e.offering_id
            JOIN dbo.Courses c ON c.course_id = o.course_id
            JOIN dbo.Semesters sm ON sm.semester_id = o.semester_id
            JOIN dbo.Academic_Years y ON y.academic_year_id = sm.academic_year_id
            LEFT JOIN dbo.Assessments a ON a.assessment_id = r.assessment_id
            LEFT JOIN dbo.vw_ResultHistory cur ON cur.enrollment_id = r.enrollment_id AND cur.assessment_id = r.assessment_id AND cur.is_current = 1
            LEFT JOIN dbo.vw_FinalGradeHistory fg ON fg.enrollment_id = r.enrollment_id AND fg.is_current = 1
            LEFT JOIN dbo.Instructors ri ON ri.user_id = r.requested_by_user_id
            ORDER BY CASE r.request_status WHEN 'Pending' THEN 0 ELSE 1 END, r.request_id DESC
            """);
        return View(new CorrectionsViewModel
        {
            Pending = rows.Where(r => r.RequestStatus == "Pending").ToList(),
            Decided = rows.Where(r => r.RequestStatus != "Pending").ToList(),
            Me = Actor
        });
    }

    [HttpPost, Authorize(Roles = Roles.Registrar)]
    public async Task<IActionResult> Decide(int requestId, string decision, string? decisionNote)
    {
        if (decision is "Approved" or "Rejected")
            await RunAsync(() => Db.ExecAsync("dbo.usp_DecideCorrectionRequest", new
            {
                actor_user_id = Actor, request_id = requestId, decision,
                decision_note = string.IsNullOrWhiteSpace(decisionNote) ? null : decisionNote
            }), decision == "Approved" ? "CorrectionApproved" : "CorrectionRejected");
        return RedirectToAction(nameof(Corrections));
    }

    public async Task<IActionResult> Graduation() => View(new GraduationViewModel
    {
        Rows = await Db.QueryAsync<GraduationRow>("SELECT * FROM dbo.vw_GraduationReview ORDER BY student_number"),
        Semesters = await SemestersAsync(Db)
    });

    [HttpPost, Authorize(Roles = Roles.Registrar)]
    public async Task<IActionResult> Graduate(int studentId, int semesterId)
    {
        await RunAsync(() => Db.ExecAsync("dbo.usp_GraduateStudent",
            new { actor_user_id = Actor, student_id = studentId, graduation_semester_id = semesterId }), "Graduated");
        return RedirectToAction(nameof(Graduation));
    }

    [HttpPost, Authorize(Roles = Roles.Registrar)]
    public async Task<IActionResult> SetStatus(int studentId, string newStatus)
    {
        await RunAsync(() => Db.ExecAsync("dbo.usp_SetStudentStatus",
            new { actor_user_id = Actor, student_id = studentId, new_status = newStatus }), "StatusUpdated");
        return RedirectToAction(nameof(Graduation));
    }

    internal static Task<List<SemesterRef>> SemestersAsync(Db db) => db.QueryAsync<SemesterRef>("""
        SELECT sm.semester_id, y.year_label, sm.term_name, sm.is_active FROM dbo.Semesters sm
        JOIN dbo.Academic_Years y ON y.academic_year_id = sm.academic_year_id ORDER BY sm.start_date DESC
        """);
}
