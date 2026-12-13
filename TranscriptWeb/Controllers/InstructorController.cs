using System.Data;
using Dapper;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Localization;
using TranscriptWeb.Data;
using TranscriptWeb.Localization;
using TranscriptWeb.Models;
using TranscriptWeb.Security;

namespace TranscriptWeb.Controllers;

/// <summary>Instructor area. Every procedure checks that the actor is assigned to the offering (fn_IsAssignedInstructor).</summary>
[Authorize(Roles = Roles.Instructor)]
public class InstructorController(Db db, IStringLocalizer<SharedResource> l) : AppController(db, l)
{
    public async Task<IActionResult> Index() => View(new InstructorHomeVm
    {
        Offerings = await Db.ProcAsync<InstructorOfferingRow>("dbo.usp_GetInstructorOfferings", new { actor_user_id = Actor }),
        Corrections = await Db.ProcAsync<CorrectionRow>("dbo.usp_GetCorrectionRequests", new { actor_user_id = Actor, pending_only = false }),
        CurrentSemesterId = await Academic.CurrentSemesterAsync(Db),
    });

    public async Task<IActionResult> Course(int id, string? tab, int? session)
    {
        if (await AcademicRoute(section:id) != null) return RedirectToAction("Index","Portal", new {section=id,tab="teaching"});
        var vm = new CourseVm { Tab = tab ?? "gradebook", SessionId = session };
        try
        {
            await Db.MultiAsync("dbo.usp_GetGradebook", new { actor_user_id = Actor, offering_id = id }, async g =>
            {
                vm.Head = await g.ReadFirstOrDefaultAsync<OfferingHead>() ?? new();
                vm.Assessments = (await g.ReadAsync<AssessmentRow>()).AsList();
                vm.Roster = (await g.ReadAsync<RosterRow>()).AsList();
                vm.Scores = (await g.ReadAsync<ScoreCell>()).AsList();
                return 0;
            });
            await Db.MultiAsync("dbo.usp_GetOfferingSessions", new { actor_user_id = Actor, offering_id = id }, async g =>
            {
                vm.Sessions = (await g.ReadAsync<SessionRow>()).AsList();
                vm.Marks = (await g.ReadAsync<SessionMark>()).AsList();
                return 0;
            });
        }
        catch (DbRuleException) { return Forbid(); }
        if (vm.Head.OfferingId == 0) return NotFound();
        vm.Corrections = (await Db.ProcAsync<CorrectionRow>("dbo.usp_GetCorrectionRequests", new { actor_user_id = Actor, pending_only = false }))
            .Where(c => c.CourseCode == vm.Head.CourseCode && c.SectionCode == vm.Head.SectionCode && c.YearLabel == vm.Head.YearLabel && c.TermName == vm.Head.TermName).ToList();
        return View(vm);
    }

    [HttpPost]
    public async Task<IActionResult> CreateAssessment(int id, string? name, string? type, string? weight, string? maxScore, DateTime? date)
    {
        if (!TryDecimal(weight, out var w) || !TryDecimal(maxScore, out var m) || w is null || m is null || string.IsNullOrWhiteSpace(name))
            Fail(L["InvalidInput"]);
        else
        {
            var p = new DynamicParameters(new { actor_user_id = Actor, offering_id = id, assessment_name = name.Trim(), assessment_type = type, weight_percent = w, max_score = m, assessment_date = date });
            p.Add("assessment_id", dbType: DbType.Int32, direction: ParameterDirection.Output);
            await RunAsync(() => Db.ExecAsync("dbo.usp_CreateAssessment", p), "AssessmentCreated");
        }
        return RedirectToAction(nameof(Course), new { id, tab = "assessments" });
    }

    [HttpPost]
    public async Task<IActionResult> ScheduleExam(int id, int assessmentId, DateTime? date, TimeSpan? start, TimeSpan? end, string? room)
    {
        if (date is null || start is null || end is null) Fail(L["InvalidInput"]);
        else await RunAsync(() => Db.ExecAsync("dbo.usp_ScheduleExam", new { actor_user_id = Actor, assessment_id = assessmentId, exam_date = date, start_time = start, end_time = end, room = room?.Trim() }), "ExamScheduled");
        return RedirectToAction(nameof(Course), new { id, tab = "assessments" });
    }

    /// <summary>First-time scores of one assessment for many students, all-or-nothing (one transaction).
    /// Form fields: s_{enrollmentId}. Existing scores are changed only through correction requests.</summary>
    [HttpPost]
    public async Task<IActionResult> SaveScores(int id, int assessmentId, IFormCollection form)
    {
        var items = new List<(int Enrollment, decimal Score)>();
        foreach (var key in form.Keys.Where(k => k.StartsWith("s_")))
        {
            if (string.IsNullOrWhiteSpace(form[key])) continue;
            if (!int.TryParse(key[2..], out var eid) || !TryDecimal(form[key], out var sc) || sc is null)
            {
                Fail(L["InvalidNumber"]);
                return RedirectToAction(nameof(Course), new { id, tab = "gradebook", a = assessmentId });
            }
            items.Add((eid, sc.Value));
        }
        if (items.Count == 0) { Fail(L["NothingToSave"]); return RedirectToAction(nameof(Course), new { id }); }
        await RunAsync(() => Db.InTransactionAsync(async (conn, tx) =>
        {
            foreach (var (eid, sc) in items)
                await Db.ExecAsync(conn, tx, "dbo.usp_RecordAssessmentResult", new { actor_user_id = Actor, enrollment_id = eid, assessment_id = assessmentId, score = sc });
        }), "ScoresSaved", items.Count);
        return RedirectToAction(nameof(Course), new { id });
    }

    [HttpPost]
    public async Task<IActionResult> Finalize(int id)
    {
        try
        {
            var failed = await Db.ProcAsync<FinalizeFailure>("dbo.usp_FinalizeOffering", new { actor_user_id = Actor, offering_id = id });
            if (failed.Count == 0) Success("FinalizeDone");
            else Fail(L["FinalizePartial", failed.Count].Value + " " + string.Join(" · ", failed.Select(f => f.ErrorMessage).Distinct()));
        }
        catch (DbRuleException ex) { Fail(Describe(ex)); }
        return RedirectToAction(nameof(Course), new { id, tab = "analytics" });
    }

    [HttpPost]
    public async Task<IActionResult> CreateSession(int id, DateTime? date, TimeSpan? start, TimeSpan? end, string? topic)
    {
        if (date is null || start is null || end is null) Fail(L["InvalidInput"]);
        else
        {
            var p = new DynamicParameters(new { actor_user_id = Actor, offering_id = id, session_date = date, start_time = start, end_time = end, session_topic = topic?.Trim() });
            p.Add("session_id", dbType: DbType.Int32, direction: ParameterDirection.Output);
            if (await RunAsync(() => Db.ExecAsync("dbo.usp_CreateClassSession", p), "SessionCreated"))
                return RedirectToAction(nameof(Course), new { id, tab = "attendance", session = p.Get<int>("session_id") });
        }
        return RedirectToAction(nameof(Course), new { id, tab = "attendance" });
    }

    /// <summary>Attendance of one session for the whole class in one transaction. Form fields: a_{enrollmentId}.</summary>
    [HttpPost]
    public async Task<IActionResult> SaveAttendance(int id, int sessionId, IFormCollection form)
    {
        var marks = form.Keys.Where(k => k.StartsWith("a_") && int.TryParse(k[2..], out _))
            .Select(k => (Enrollment: int.Parse(k[2..]), Status: form[k].ToString())).Where(x => x.Status.Length > 0).ToList();
        await RunAsync(() => Db.InTransactionAsync(async (conn, tx) =>
        {
            foreach (var (eid, st) in marks)
                await Db.ExecAsync(conn, tx, "dbo.usp_RecordAttendance", new { actor_user_id = Actor, session_id = sessionId, enrollment_id = eid, attendance_status = st });
        }), "AttendanceSaved", marks.Count);
        return RedirectToAction(nameof(Course), new { id, tab = "attendance", session = sessionId });
    }

    [HttpPost]
    public async Task<IActionResult> SubmitCorrection(int id, int enrollmentId, string? type, int? assessmentId, string? proposed, string? reason)
    {
        if (!TryDecimal(proposed, out var value) || value is null) { Fail(L["InvalidNumber"]); return RedirectToAction(nameof(Course), new { id, tab = "corrections" }); }
        var p = new DynamicParameters(new
        {
            actor_user_id = Actor, request_type = type == "FinalGrade" ? "FinalGrade" : "Score", enrollment_id = enrollmentId,
            assessment_id = type == "FinalGrade" ? null : assessmentId,
            proposed_score = type == "FinalGrade" ? null : value, proposed_final_score = type == "FinalGrade" ? value : null, reason = reason?.Trim()
        });
        p.Add("request_id", dbType: DbType.Int32, direction: ParameterDirection.Output);
        await RunAsync(() => Db.ExecAsync("dbo.usp_SubmitCorrectionRequest", p), "CorrectionSubmitted");
        return RedirectToAction(nameof(Course), new { id, tab = "corrections" });
    }
}
