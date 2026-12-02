using Dapper;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Localization;
using TranscriptWeb.Data;
using TranscriptWeb.Localization;
using TranscriptWeb.Models;
using TranscriptWeb.Security;

namespace TranscriptWeb.Controllers;

/// <summary>
/// Student pages. A student sees only their own record; Registrar / Administrator can open any student
/// (same rule as dbo.fn_CanViewStudent, which the report procedures enforce again).
/// </summary>
[Authorize]
public class StudentController(Db db, IStringLocalizer<SharedResource> l) : AppController(db, l)
{
    private const string StudentSql = """
        SELECT s.student_id, s.user_id, s.student_number, s.first_name, s.last_name, s.academic_status,
               p.program_code, p.program_name, p.required_credits
        FROM dbo.Students s JOIN dbo.Programs p ON p.program_id = s.program_id
        WHERE s.student_id = @id
        """;

    private const string EnrollmentSql = """
        SELECT e.enrollment_id, e.offering_id, c.course_code, c.course_name, o.section_code, y.year_label, sm.term_name,
               o.credits_at_offering, e.enrollment_status, e.enrolled_at, o.registration_closes_at
        FROM dbo.Enrollments e
        JOIN dbo.Course_Offerings o ON o.offering_id = e.offering_id
        JOIN dbo.Courses c ON c.course_id = o.course_id
        JOIN dbo.Semesters sm ON sm.semester_id = o.semester_id
        JOIN dbo.Academic_Years y ON y.academic_year_id = sm.academic_year_id
        WHERE e.student_id = @id AND e.enrollment_status = 'Registered'
        ORDER BY sm.start_date, c.course_code
        """;

    private async Task<StudentInfo?> LoadAsync(int id) =>
        User.CanViewStudent(id) ? await Db.QuerySingleAsync<StudentInfo>(StudentSql, new { id }) : null;

    private IActionResult Missing(int id) => User.CanViewStudent(id) ? NotFound() : Forbid();

    [Authorize(Roles = Roles.Student)]
    public IActionResult Me() => User.StudentId() is int sid ? RedirectToAction(nameof(Dashboard), new { id = sid }) : NotFound();

    [Authorize(Roles = Roles.RegistrarOrAdmin)]
    public async Task<IActionResult> Index() => View(await Db.QueryAsync<StudentListRow>("""
        SELECT s.student_id, s.student_number, s.first_name, s.last_name, s.academic_status, p.program_code
        FROM dbo.Students s JOIN dbo.Programs p ON p.program_id = s.program_id ORDER BY s.student_number
        """));

    public async Task<IActionResult> Dashboard(int id)
    {
        var stu = await LoadAsync(id);
        if (stu is null) return Missing(id);
        var vm = new StudentDashboardViewModel { Student = stu };
        await Db.MultiAsync("dbo.usp_GetTranscript", new { actor_user_id = Actor, student_id = id }, async g =>
        {
            await g.ReadAsync<TranscriptRow>();
            vm.Semesters = (await g.ReadAsync<SemesterStatRow>()).AsList();
            vm.Cumulative = await g.ReadFirstOrDefaultAsync<CumulativeRow>();
            return 0;
        });
        vm.Current = await Db.QueryAsync<EnrollmentRow>(EnrollmentSql, new { id });
        vm.Attendance = await Db.ProcAsync<AttendanceRow>("dbo.usp_GetAttendanceSummary", new { actor_user_id = Actor, student_id = id });
        vm.CompletedCredits = await Db.QuerySingleAsync<decimal?>(
            "SELECT completed_credits FROM dbo.vw_GraduationReview WHERE student_id = @id", new { id }) ?? 0;
        return View(vm);
    }

    public async Task<IActionResult> Transcript(int id)
    {
        var stu = await LoadAsync(id);
        if (stu is null) return Missing(id);
        var vm = new TranscriptViewModel { Student = stu };
        await Db.MultiAsync("dbo.usp_GetTranscript", new { actor_user_id = Actor, student_id = id }, async g =>
        {
            vm.Courses = (await g.ReadAsync<TranscriptRow>()).AsList();
            vm.Semesters = (await g.ReadAsync<SemesterStatRow>()).AsList();
            vm.Cumulative = await g.ReadFirstOrDefaultAsync<CumulativeRow>();
            return 0;
        });
        return View(vm);
    }

    public async Task<IActionResult> Statistics(int id, string? policy)
    {
        var stu = await LoadAsync(id);
        if (stu is null) return Missing(id);
        if (policy is not ("LATEST" or "BEST" or "ALL")) policy = null;
        var vm = new StatisticsViewModel { Student = stu };
        await Db.MultiAsync("dbo.usp_GetStudentStatistics", new { actor_user_id = Actor, student_id = id, policy }, async g =>
        {
            vm.GpaTrend = (await g.ReadAsync<SemesterStatRow>()).AsList();
            vm.AverageTrend = (await g.ReadAsync<SemesterStatRow>()).AsList();
            vm.Cumulative = (await g.ReadAsync<SemesterStatRow>()).AsList();
            vm.Difficulty = (await g.ReadAsync<DifficultyRow>()).AsList();
            vm.VsClass = (await g.ReadAsync<VsClassRow>()).AsList();
            vm.Letters = (await g.ReadAsync<LetterRow>()).OrderBy(x => x.LetterGrade).ToList();
            return 0;
        });
        vm.Policy = vm.Cumulative.FirstOrDefault()?.Policy
                    ?? policy ?? await Db.QuerySingleAsync<string>("SELECT dbo.fn_RepeatPolicy()") ?? "LATEST";
        return View(vm);
    }

    public async Task<IActionResult> Attendance(int id)
    {
        var stu = await LoadAsync(id);
        if (stu is null) return Missing(id);
        return View(new AttendanceViewModel
        {
            Student = stu,
            Rows = await Db.ProcAsync<AttendanceRow>("dbo.usp_GetAttendanceSummary", new { actor_user_id = Actor, student_id = id })
        });
    }

    public async Task<IActionResult> TargetGpa(int id, string? target, string? newCredits, List<int>? repeat)
    {
        var stu = await LoadAsync(id);
        if (stu is null) return Missing(id);
        var vm = new TargetGpaViewModel
        {
            Student = stu, Target = target, NewCredits = newCredits ?? "0", Repeat = repeat ?? [],
            Completed = await Db.QueryAsync<CourseRow>("""
                SELECT DISTINCT course_id, course_code, course_name FROM dbo.vw_CompletedAttempts
                WHERE student_id = @id ORDER BY course_code
                """, new { id })
        };
        if (!string.IsNullOrWhiteSpace(target))
        {
            if (!TryDecimal(target, out var t) || t is null or < 0 or > 4 || !TryDecimal(vm.NewCredits, out var nc) || nc < 0)
                vm.Error = L["TargetGpaInvalid"];
            else
                vm.Result = await Db.ProcAsync<TargetGpaRow>("dbo.usp_TargetGpa", new
                {
                    actor_user_id = Actor, student_id = id, target = t, new_credits = nc ?? 0,
                    repeat_course_ids = vm.Repeat.Count > 0 ? string.Join(",", vm.Repeat) : null
                });
        }
        return View(vm);
    }

    public async Task<IActionResult> Registration(int id)
    {
        var stu = await LoadAsync(id);
        if (stu is null) return Missing(id);
        return View(new RegistrationViewModel
        {
            Student = stu,
            IsRegistrar = User.IsInRole(Roles.Registrar),
            // usp_RegisterStudent / usp_DropEnrollment accept only the student themselves or a Registrar.
            CanRegister = User.IsInRole(Roles.Registrar) || (User.IsInRole(Roles.Student) && User.StudentId() == id),
            Current = await Db.QueryAsync<EnrollmentRow>(EnrollmentSql, new { id }),
            Offerings = await Db.QueryAsync<OfferingRow>("""
                SELECT o.offering_id, c.course_id, c.course_code, c.course_name, o.section_code, y.year_label, sm.term_name,
                       o.credits_at_offering, o.capacity, o.registration_opens_at, o.registration_closes_at,
                       (SELECT COUNT(*) FROM dbo.Enrollments e WHERE e.offering_id = o.offering_id AND e.enrollment_status <> 'Dropped') AS enrolled,
                       CASE WHEN SYSUTCDATETIME() BETWEEN o.registration_opens_at AND o.registration_closes_at THEN 1 ELSE 0 END AS window_open,
                       CASE WHEN EXISTS (SELECT 1 FROM dbo.fn_EligibleCourses(@id) ec WHERE ec.course_id = c.course_id) THEN 1 ELSE 0 END AS eligible,
                       CASE WHEN EXISTS (SELECT 1 FROM dbo.fn_PassedCourses(@id) pc WHERE pc.course_id = c.course_id) THEN 1 ELSE 0 END AS passed,
                       (SELECT STRING_AGG(pc.course_code, ', ') FROM dbo.Course_Prerequisites cp
                          JOIN dbo.Courses pc ON pc.course_id = cp.prerequisite_course_id WHERE cp.course_id = c.course_id) AS prerequisites
                FROM dbo.Course_Offerings o
                JOIN dbo.Courses c ON c.course_id = o.course_id
                JOIN dbo.Semesters sm ON sm.semester_id = o.semester_id
                JOIN dbo.Academic_Years y ON y.academic_year_id = sm.academic_year_id
                WHERE o.offering_status = 'Open'
                ORDER BY sm.start_date, c.course_code, o.section_code
                """, new { id })
        });
    }

    [HttpPost]
    public async Task<IActionResult> Register(int id, int offeringId, bool overrideWindow)
    {
        if (!User.CanViewStudent(id)) return Forbid();
        var ov = overrideWindow && User.IsInRole(Roles.Registrar);
        await RunAsync(() => Db.ExecAsync("dbo.usp_RegisterStudent",
            new { actor_user_id = Actor, student_id = id, offering_id = offeringId, override_window = ov }), "Registered");
        return RedirectToAction(nameof(Registration), new { id });
    }

    [HttpPost]
    public async Task<IActionResult> Drop(int id, int enrollmentId)
    {
        if (!User.CanViewStudent(id)) return Forbid();
        await RunAsync(() => Db.ExecAsync("dbo.usp_DropEnrollment", new { actor_user_id = Actor, enrollment_id = enrollmentId }), "Dropped");
        return RedirectToAction(nameof(Registration), new { id });
    }

    [HttpPost, Authorize(Roles = Roles.Registrar)]
    public async Task<IActionResult> Withdraw(int id, int enrollmentId)
    {
        await RunAsync(() => Db.ExecAsync("dbo.usp_WithdrawEnrollment", new { actor_user_id = Actor, enrollment_id = enrollmentId }), "Withdrawn");
        return RedirectToAction(nameof(Registration), new { id });
    }
}
