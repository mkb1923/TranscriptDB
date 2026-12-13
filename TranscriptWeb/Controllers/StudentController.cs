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

/// <summary>
/// Student area. Every action works on the signed-in student's own record only (the id comes from the cookie, never from
/// the URL); the procedures check the same rule again (fn_CanViewStudent / fn_StudentIdOfUser).
/// </summary>
[Authorize(Roles = Roles.Student)]
public class StudentController(Db db, IStringLocalizer<SharedResource> l, TranscriptPdf pdf) : AppController(db, l)
{
    public override async Task OnActionExecutionAsync(Microsoft.AspNetCore.Mvc.Filters.ActionExecutingContext context,
        Microsoft.AspNetCore.Mvc.Filters.ActionExecutionDelegate next)
    {
        var action=context.RouteData.Values["action"]?.ToString();
        if(await AcademicRoute() is int mid)
        {
            if(HttpMethods.IsPost(Request.Method)) { context.Result=Forbid(); return; }
            if(Request.Query["legacy"]!="1" && action!="Official")
            {
                if(action=="TranscriptPdf") context.Result=RedirectToAction("Download","Portal",new {mid,kind="record"});
                else context.Result=RedirectToAction("Index","Portal",new {mid,tab=action switch {
                    "Transcript" or "Performance" or "Simulator" or "Graduation"=>"record",
                    "Registration"=>"basket","Schedule" or "Exams" or "Attendance"=>"progress",
                    "Documents"=>"documents",_=>"overview"}});
                return;
            }
        }
        await next();
    }

    private int Sid => User.StudentId() ?? throw new UnauthorizedAccessException();

    public async Task<IActionResult> Index()
    {
        var vm = new StudentDashboardVm { Student = await Academic.HeaderAsync(Db, Sid) ?? new() };
        await Db.MultiAsync("dbo.usp_GetTranscript", new { actor_user_id = Actor, student_id = Sid }, async g =>
        {
            await g.ReadAsync<TranscriptRow>();
            vm.Semesters = (await g.ReadAsync<SemesterStatRow>()).AsList();
            vm.Cumulative = await g.ReadFirstOrDefaultAsync<CumulativeRow>();
            return 0;
        });
        await Db.MultiAsync("dbo.usp_GetStudentStatistics", new { actor_user_id = Actor, student_id = Sid }, async g =>
        {
            await g.ReadAsync(); await g.ReadAsync();
            vm.CgpaTrend = (await g.ReadAsync<CgpaPoint>()).AsList();
            await g.ReadAsync(); await g.ReadAsync();
            vm.Letters = (await g.ReadAsync<LetterCount>()).AsList();
            return 0;
        });
        await LoadCurrentAsync(vm);
        vm.Attendance = await Db.MultiAsync("dbo.usp_GetAttendanceDetail", new { actor_user_id = Actor, student_id = Sid },
            async g => (await g.ReadAsync<AttendanceSummaryRow>()).AsList());
        vm.Graduation = await Academic.AuditAsync(Db, Sid);
        vm.Notifications = await Db.ProcAsync<NotificationRow>("dbo.usp_GetNotifications", new { actor_user_id = Actor, top = 5 });
        vm.SemesterLabel = await Academic.SemesterLabelAsync(Db, null);
        return View(vm);
    }

    private async Task LoadCurrentAsync(StudentDashboardVm vm) =>
        await Db.MultiAsync("dbo.usp_GetStudentCourses", new { actor_user_id = Actor, student_id = Sid }, async g =>
        {
            vm.Courses = (await g.ReadAsync<CurrentCourseRow>()).AsList();
            vm.Scores = (await g.ReadAsync<CourseScoreRow>()).AsList();
            vm.Slots = (await g.ReadAsync<SlotRow>()).AsList();
            return 0;
        });

    public async Task<IActionResult> Transcript() => View(await Academic.TranscriptAsync(Db, Actor, Sid));

    /// <summary>Unofficial transcript as PDF (the official one is issued by the Registrar with a verification code).</summary>
    public async Task<IActionResult> TranscriptPdf()
    {
        var vm = await Academic.TranscriptAsync(Db, Actor, Sid);
        return File(pdf.Render(vm), "application/pdf", $"transcript-{vm.Student.StudentNumber}.pdf");
    }

    public async Task<IActionResult> Performance()
    {
        var vm = new PerformanceVm { Student = await Academic.HeaderAsync(Db, Sid) ?? new() };
        await Db.MultiAsync("dbo.usp_GetStudentStatistics", new { actor_user_id = Actor, student_id = Sid }, async g =>
        {
            var gpa = (await g.ReadAsync<SemesterStatRow>()).AsList();
            var avg = (await g.ReadAsync<SemesterStatRow>()).AsList();
            for (var i = 0; i < gpa.Count && i < avg.Count; i++) gpa[i].SemesterAverage = avg[i].SemesterAverage;
            vm.Semesters = gpa;
            vm.Cgpa = (await g.ReadAsync<CgpaPoint>()).AsList();
            vm.Difficulty = (await g.ReadAsync<DifficultyRow>()).AsList();
            vm.VsClass = (await g.ReadAsync<VsClassRow>()).AsList();
            vm.Letters = (await g.ReadAsync<LetterCount>()).AsList();
            return 0;
        });
        return View(vm);
    }

    public async Task<IActionResult> Simulator()
    {
        var vm = new SimulatorVm();
        await Db.MultiAsync("dbo.usp_GetTranscript", new { actor_user_id = Actor, student_id = Sid }, async g =>
        {
            await g.ReadAsync(); await g.ReadAsync();
            vm.Cumulative = await g.ReadFirstOrDefaultAsync<CumulativeRow>();
            return 0;
        });
        var cur = new StudentDashboardVm();
        await LoadCurrentAsync(cur);
        vm.Courses = cur.Courses.Where(c => c.EnrollmentStatus == "Registered").ToList();
        vm.Bands = await Academic.BandsForStudentAsync(Db, Sid);
        // counted attempts under the configured policy: the grade a repeat would replace (LATEST/BEST)
        vm.Repeatable = await Db.QueryAsync<RepeatCandidate>("""
            SELECT ca.course_id, ca.course_code, ca.credits_at_offering, ca.grade_point, ca.letter_grade
            FROM dbo.fn_CountedAttempts(@id, (SELECT TOP 1 semester_id FROM dbo.Semesters ORDER BY start_date DESC, semester_id DESC), dbo.fn_RepeatPolicy()) ca
            WHERE ca.grade_point < 3.00 ORDER BY ca.grade_point, ca.course_code
            """, new { id = Sid });
        return View(vm);
    }

    /// <summary>Server-side check of the simulator (dbo.usp_TargetGpa, the student's own record only).</summary>
    [HttpPost]
    public async Task<IActionResult> TargetGpa(string? target, string? credits, string? repeats)
    {
        if (!TryDecimal(target, out var t) || t is null || !TryDecimal(credits, out var c))
            return BadRequest(new { error = L["InvalidNumber"].Value });
        try
        {
            var rows = await Db.ProcAsync<TargetGpaRow>("dbo.usp_TargetGpa",
                new { actor_user_id = Actor, student_id = Sid, target = t, new_credits = c ?? 0, repeat_course_ids = string.IsNullOrWhiteSpace(repeats) ? null : repeats });
            return Json(rows);
        }
        catch (DbRuleException ex) { return BadRequest(new { error = Describe(ex) }); }
    }

    public async Task<IActionResult> Registration()
    {
        var vm = new RegistrationVm
        {
            Catalog = await Db.ProcAsync<CatalogRow>("dbo.usp_GetRegistrationCatalog", new { actor_user_id = Actor }),
            Requests = await Db.ProcAsync<RegRequestRow>("dbo.usp_GetMyRegistrationRequests", new { actor_user_id = Actor }),
            MaxCredits = decimal.TryParse(await Academic.SettingAsync(Db, "max_semester_credits"), System.Globalization.NumberStyles.Number, System.Globalization.CultureInfo.InvariantCulture, out var m) ? m : 42,
            RequiresApproval = await Academic.SettingAsync(Db, "registration_requires_approval") == "1",
        };
        if (vm.Catalog.Count > 0 && await Db.QuerySingleAsync<int>(
            "SELECT CASE WHEN OBJECT_ID(N'dbo.Offering_Credits',N'U') IS NULL THEN 0 ELSE 1 END") == 1)
        {
            foreach (var batch in vm.Catalog.Chunk(1000))
            {
                var credits = await Db.QueryAsync<(int OfferingId, decimal Local, decimal Ects)>(
                    "SELECT offering_id, local_credits, ects FROM dbo.Offering_Credits WHERE offering_id IN @ids",
                    new { ids = batch.Select(c => c.OfferingId).ToArray() });
                var pairs = credits.ToDictionary(c => c.OfferingId);
                foreach (var item in batch)
                    if (pairs.TryGetValue(item.OfferingId, out var pair))
                        (item.LocalCredits, item.Ects) = (pair.Local, pair.Ects);
            }
        }
        return View(vm);
    }

    [HttpPost]
    public async Task<IActionResult> Enroll(int offeringId)
    {
        var p = new DynamicParameters(new { actor_user_id = Actor, offering_id = offeringId });
        p.Add("request_id", dbType: DbType.Int32, direction: ParameterDirection.Output);
        await RunAsync(() => Db.ExecAsync("dbo.usp_RequestRegistration", p), "RegRequested");
        return RedirectToAction(nameof(Registration));
    }

    [HttpPost]
    public async Task<IActionResult> CancelRequest(int requestId)
    {
        await RunAsync(() => Db.ExecAsync("dbo.usp_CancelRegistrationRequest", new { actor_user_id = Actor, request_id = requestId }), "RegCancelled");
        return RedirectToAction(nameof(Registration));
    }

    [HttpPost]
    public async Task<IActionResult> Drop(int enrollmentId)
    {
        await RunAsync(() => Db.ExecAsync("dbo.usp_DropEnrollment", new { actor_user_id = Actor, enrollment_id = enrollmentId }), "CourseDropped");
        return RedirectToAction(nameof(Registration));
    }

    public async Task<IActionResult> Schedule()
    {
        var vm = new StudentDashboardVm();
        await LoadCurrentAsync(vm);
        vm.SemesterLabel = await Academic.SemesterLabelAsync(Db, null);
        return View(vm);
    }

    public async Task<IActionResult> Exams()
    {
        var vm = new StudentDashboardVm();
        await LoadCurrentAsync(vm);
        return View(new ExamsVm { Items = vm.Scores, Courses = vm.Courses });
    }

    public async Task<IActionResult> Attendance()
    {
        var vm = new AttendanceVm();
        await Db.MultiAsync("dbo.usp_GetAttendanceDetail", new { actor_user_id = Actor, student_id = Sid }, async g =>
        {
            vm.Summary = (await g.ReadAsync<AttendanceSummaryRow>()).AsList();
            vm.Sessions = (await g.ReadAsync<AttendanceSessionRow>()).AsList();
            return 0;
        });
        return View(vm);
    }

    public async Task<IActionResult> Graduation()
    {
        var vm = new GraduationVm();
        await Db.MultiAsync("dbo.usp_GetGraduationProgress", new { actor_user_id = Actor, student_id = Sid }, async g =>
        {
            vm.Audit = await g.ReadFirstOrDefaultAsync<GraduationAudit>();
            vm.Curriculum = (await g.ReadAsync<CurriculumRow>()).AsList();
            return 0;
        });
        return View(vm);
    }

    public async Task<IActionResult> Documents() =>
        View(await Db.ProcAsync<TranscriptRequestRow>("dbo.usp_GetTranscriptRequests", new { actor_user_id = Actor }));

    [HttpPost]
    public async Task<IActionResult> RequestTranscript(string? purpose)
    {
        var p = new DynamicParameters(new { actor_user_id = Actor, purpose = (purpose ?? "").Trim() });
        p.Add("request_id", dbType: DbType.Int32, direction: ParameterDirection.Output);
        await RunAsync(() => Db.ExecAsync("dbo.usp_RequestOfficialTranscript", p), "TranscriptRequested");
        return RedirectToAction(nameof(Documents));
    }

    /// <summary>Official transcript PDF of an issued request (own requests only; the list procedure filters by actor).</summary>
    public async Task<IActionResult> Official(int id)
    {
        TranscriptVm? vm;
        try { vm = await Academic.OfficialTranscriptAsync(Db, Actor, id); }
        catch (DbRuleException ex) when (ex.Number == 50458) { Fail(Describe(ex)); return RedirectToAction(nameof(Documents)); }
        catch (DbRuleException ex) when (ex.Number == 50457) { return NotFound(); }
        if (vm is null) return NotFound();
        return File(pdf.Render(vm, Url.Action("Verify", "Home", new { code = vm.VerificationCode }, Request.Scheme)), "application/pdf",
            $"official-transcript-{vm.Student.StudentNumber}.pdf");
    }
}
