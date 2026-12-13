using System.Data;
using Dapper;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Localization;
using TranscriptWeb.Data;
using TranscriptWeb.Localization;
using TranscriptWeb.Models;
using TranscriptWeb.Security;
using TranscriptWeb.Services;

namespace TranscriptWeb.Controllers;

/// <summary>Student affairs (Registrar): official records, approvals, graduation, official transcripts.</summary>
[Authorize(Roles = Roles.Registrar)]
public class RegistrarController(Db db, IStringLocalizer<SharedResource> l, TranscriptPdf pdf) : AppController(db, l)
{
    private async Task<RegistrarGraduation> GraduationReview()
    {
        var portal = await LoadPortal();
        return new RegistrarGraduation(portal);
    }

    public async Task<IActionResult> Index()
    {
        var vm = new RegistrarHomeVm();
        await Db.MultiAsync("dbo.usp_GetRegistrarOverview", new { actor_user_id = Actor }, async g =>
        {
            vm.Overview = await g.ReadFirstAsync<RegistrarOverview>();
            vm.Statuses = (await g.ReadAsync<(string, int)>()).Select(x => new LabelCount { Label = x.Item1, Value = x.Item2 }).ToList();
            vm.Requests = (await g.ReadAsync<DayCount>()).AsList();
            return 0;
        });
        var review = await GraduationReview();
        if (review.HasMemberships)
            vm.Overview.GraduationCandidates = review.CountEligible(await Db.QueryAsync<int>(
                "SELECT student_id FROM dbo.vw_GraduationAudit WHERE academic_status='Active' AND meets_requirements=1"));
        vm.Queue = (await Db.ProcAsync<RegQueueRow>("dbo.usp_GetRegistrationQueue", new { actor_user_id = Actor })).Take(6).ToList();
        vm.Corrections = await Db.ProcAsync<CorrectionRow>("dbo.usp_GetCorrectionRequests", new { actor_user_id = Actor, pending_only = true });
        return View(vm);
    }

    public async Task<IActionResult> Students(string? q, string? status, string? program)
    {
        ViewData["Review"] = await GraduationReview();
        ViewBag.Q = q; ViewBag.Status = status; ViewBag.Program = program;
        ViewBag.Programs = await Db.QueryAsync<string>("SELECT program_code FROM dbo.Programs ORDER BY program_code");
        return View(await Db.QueryAsync<StudentListRow>("""
            SELECT r.student_id, r.student_number, r.first_name, r.last_name, r.academic_status, r.program_code, r.cumulative_gpa, r.completed_credits,
                   CONCAT(y.year_label, ' ', sm.term_name) AS admission_term
            FROM dbo.vw_GraduationReview r JOIN dbo.Students s ON s.student_id = r.student_id
            JOIN dbo.Semesters sm ON sm.semester_id = s.admission_semester_id JOIN dbo.Academic_Years y ON y.academic_year_id = sm.academic_year_id
            WHERE (@q IS NULL OR r.student_number LIKE '%' + @q + '%' OR r.first_name + ' ' + r.last_name LIKE '%' + @q + '%')
              AND (@status IS NULL OR r.academic_status = @status) AND (@program IS NULL OR r.program_code = @program)
            ORDER BY r.student_number
            """, new { q = string.IsNullOrWhiteSpace(q) ? null : q.Trim(), status = string.IsNullOrWhiteSpace(status) ? null : status, program = string.IsNullOrWhiteSpace(program) ? null : program }));
    }

    public async Task<IActionResult> NewStudent() => View(new StudentCreateVm
    {
        Programs = await Db.QueryAsync<Option>("SELECT program_id AS id, CONCAT(program_code, ' · ', program_name) AS text FROM dbo.Programs ORDER BY program_code"),
        Semesters = await Db.QueryAsync<Option>("SELECT s.semester_id AS id, CONCAT(y.year_label, ' ', s.term_name) AS text FROM dbo.Semesters s JOIN dbo.Academic_Years y ON y.academic_year_id = s.academic_year_id WHERE s.is_active = 1 ORDER BY s.start_date"),
    });

    [HttpPost]
    public async Task<IActionResult> NewStudent(string? username, string? email, string? password, string? studentNumber, string? firstName, string? lastName,
        DateTime? dateOfBirth, int programId, int admissionSemesterId)
    {
        if ((password ?? "").Length < 8) { Fail(L["NewPasswordRules"]); return RedirectToAction(nameof(NewStudent)); }
        var p = new DynamicParameters(new
        {
            actor_user_id = Actor, username = username?.Trim(), email = email?.Trim(), password_hash = PasswordHasher.Hash(password!),
            student_number = studentNumber?.Trim(), first_name = firstName?.Trim(), last_name = lastName?.Trim(), date_of_birth = dateOfBirth,
            program_id = programId, admission_semester_id = admissionSemesterId
        });
        p.Add("student_id", dbType: DbType.Int32, direction: ParameterDirection.Output);
        if (await RunAsync(() => Db.ExecAsync("dbo.usp_CreateStudentAccount", p), "StudentCreated"))
            return RedirectToAction(nameof(Student), new { id = p.Get<int>("student_id") });
        return RedirectToAction(nameof(NewStudent));
    }

    public async Task<IActionResult> Student(int id)
    {
        if (Request.Query["legacy"]!="1" && await AcademicRoute(student:id) is int mid)
            return RedirectToAction("Index","Portal",new {mid,tab="registry"});
        var head = await Academic.HeaderAsync(Db, id);
        if (head is null) return NotFound();
        var acc = (await Db.ProcAsync<StudentHeader>("dbo.usp_GetStudentAccount", new { actor_user_id = Actor, student_id = id })).FirstOrDefault();
        head.Username = acc?.Username; head.Email = acc?.Email;
        var vm = new StudentRecordVm
        {
            Student = head,
            Transcript = await Academic.TranscriptAsync(Db, Actor, id),
            Audit = await Academic.AuditAsync(Db, id),
            Enrollments = await Db.QueryAsync<EnrollmentRow>("""
                SELECT e.enrollment_id, o.offering_id, c.course_code, c.course_name, o.section_code, y.year_label, sm.term_name, o.credits_at_offering,
                       e.enrollment_status, o.offering_status
                FROM dbo.Enrollments e JOIN dbo.Course_Offerings o ON o.offering_id = e.offering_id JOIN dbo.Courses c ON c.course_id = o.course_id
                JOIN dbo.Semesters sm ON sm.semester_id = o.semester_id JOIN dbo.Academic_Years y ON y.academic_year_id = sm.academic_year_id
                WHERE e.student_id = @id AND e.enrollment_status IN ('Registered','Withdrawn','Dropped') ORDER BY sm.start_date DESC, c.course_code
                """, new { id }),
            OpenOfferings = await Db.QueryAsync<Option>("""
                SELECT o.offering_id AS id, CONCAT(c.course_code, ' ', o.section_code, ' · ', c.course_name, ' (', y.year_label, ' ', sm.term_name, ')') AS text
                FROM dbo.Course_Offerings o JOIN dbo.Courses c ON c.course_id = o.course_id JOIN dbo.Semesters sm ON sm.semester_id = o.semester_id
                JOIN dbo.Academic_Years y ON y.academic_year_id = sm.academic_year_id
                WHERE o.offering_status = 'Open' ORDER BY sm.start_date, c.course_code
                """),
            TranscriptRequests = await Db.ProcAsync<TranscriptRequestRow>("dbo.usp_GetTranscriptRequests", new { actor_user_id = Actor, student_id = id }),
        };
        return View(vm);
    }

    [HttpPost]
    public async Task<IActionResult> SetStatus(int id, string? status)
    {
        await RunAsync(() => Db.ExecAsync("dbo.usp_SetStudentStatus", new { actor_user_id = Actor, student_id = id, new_status = status }), "StatusChanged");
        return RedirectToAction(nameof(Student), new { id });
    }

    [HttpPost]
    public async Task<IActionResult> Register(int id, int offeringId, bool overrideWindow)
    {
        await RunAsync(() => Db.ExecAsync("dbo.usp_RegisterStudent", new { actor_user_id = Actor, student_id = id, offering_id = offeringId, override_window = overrideWindow }), "StudentRegistered");
        return RedirectToAction(nameof(Student), new { id });
    }

    [HttpPost]
    public async Task<IActionResult> Withdraw(int id, int enrollmentId)
    {
        await RunAsync(() => Db.ExecAsync("dbo.usp_WithdrawEnrollment", new { actor_user_id = Actor, enrollment_id = enrollmentId }), "EnrollmentWithdrawn");
        return RedirectToAction(nameof(Student), new { id });
    }

    public async Task<IActionResult> TranscriptPdf(int id)
    {
        var vm = await Academic.TranscriptAsync(Db, Actor, id);
        return File(pdf.Render(vm), "application/pdf", $"transcript-{vm.Student.StudentNumber}.pdf");
    }

    public async Task<IActionResult> Registrations() => View(await Db.ProcAsync<RegQueueRow>("dbo.usp_GetRegistrationQueue", new { actor_user_id = Actor }));

    /// <summary>Approves or rejects one or more requests; each decision is its own transaction, so one failure (e.g. a full
    /// section) does not undo the others. The outcome of every request is reported.</summary>
    [HttpPost]
    public async Task<IActionResult> DecideRegistrations(int[] ids, string? decision, string? note)
    {
        if (ids.Length == 0) { Fail(L["NothingSelected"]); return RedirectToAction(nameof(Registrations)); }
        int ok = 0; var errors = new List<string>();
        foreach (var rid in ids)
        {
            try { await Db.ExecAsync("dbo.usp_DecideRegistrationRequest", new { actor_user_id = Actor, request_id = rid, decision = decision == "Rejected" ? "Rejected" : "Approved", decision_note = note }); ok++; }
            catch (DbRuleException ex) { errors.Add($"#{rid}: {Describe(ex)}"); }
        }
        if (ok > 0) Success("DecisionsSaved", ok);
        if (errors.Count > 0) Fail(string.Join(" · ", errors));
        return RedirectToAction(nameof(Registrations));
    }

    public async Task<IActionResult> Corrections() =>
        View(await Db.ProcAsync<CorrectionRow>("dbo.usp_GetCorrectionRequests", new { actor_user_id = Actor, pending_only = false }));

    [HttpPost]
    public async Task<IActionResult> DecideCorrection(int id, string? decision, string? note)
    {
        await RunAsync(() => Db.ExecAsync("dbo.usp_DecideCorrectionRequest", new { actor_user_id = Actor, request_id = id, decision = decision == "Rejected" ? "Rejected" : "Approved", decision_note = note?.Trim() }), "DecisionsSaved", 1);
        return RedirectToAction(nameof(Corrections));
    }

    public async Task<IActionResult> Graduation()
    {
        ViewData["Review"] = await GraduationReview();
        ViewBag.Semesters = await Db.QueryAsync<Option>("SELECT s.semester_id AS id, CONCAT(y.year_label, ' ', s.term_name) AS text FROM dbo.Semesters s JOIN dbo.Academic_Years y ON y.academic_year_id = s.academic_year_id WHERE s.start_date <= SYSUTCDATETIME() ORDER BY s.start_date DESC");
        return View(await Db.QueryAsync<GraduationAudit>("SELECT * FROM dbo.vw_GraduationAudit WHERE academic_status = 'Active' ORDER BY meets_requirements DESC, completed_credits DESC, student_number"));
    }

    [HttpPost]
    public async Task<IActionResult> Graduate(int id, int semesterId)
    {
        // A bookmarked legacy form must never issue a v2 award for a v3 membership.
        if (await AcademicRoute(student:id) is int mid)
            return RedirectToAction("Index", "Portal", new { mid, tab="registry" }, $"candidate-{mid}");
        await RunAsync(() => Db.ExecAsync("dbo.usp_GraduateStudent", new { actor_user_id = Actor, student_id = id, graduation_semester_id = semesterId }), "StudentGraduated");
        return RedirectToAction(nameof(Graduation));
    }

    public async Task<IActionResult> Transcripts() => View(await Db.ProcAsync<TranscriptRequestRow>("dbo.usp_GetTranscriptRequests", new { actor_user_id = Actor }));

    [HttpPost]
    public async Task<IActionResult> DecideTranscript(int id, string? decision, string? note)
    {
        await RunAsync(() => Db.ExecAsync("dbo.usp_DecideTranscriptRequest", new { actor_user_id = Actor, request_id = id, decision = decision == "Rejected" ? "Rejected" : "Issued", decision_note = note?.Trim() }), "DecisionsSaved", 1);
        return RedirectToAction(nameof(Transcripts));
    }

    public async Task<IActionResult> Official(int id)
    {
        TranscriptVm? vm;
        try { vm = await Academic.OfficialTranscriptAsync(Db, Actor, id); }
        catch (DbRuleException ex) when (ex.Number == 50458) { Fail(Describe(ex)); return RedirectToAction(nameof(Transcripts)); }
        catch (DbRuleException ex) when (ex.Number == 50457) { return NotFound(); }
        if (vm is null) return NotFound();
        return File(pdf.Render(vm, Url.Action("Verify", "Home", new { code = vm.VerificationCode }, Request.Scheme)), "application/pdf", $"official-transcript-{vm.Student.StudentNumber}.pdf");
    }
}
