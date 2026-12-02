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
/// Administrator panel: courses (+ prerequisites), students (account + student record), offerings (+ instructor
/// assignment, status) and system settings. Every write is a usp_* procedure that checks the Administrator role itself.
/// </summary>
[Authorize(Roles = Roles.Administrator)]
public class AdminController(Db db, IStringLocalizer<SharedResource> l, ServerSessionStore sessions, ILogger<AdminController> log)
    : AppController(db, l)
{
    // ---------------- courses ----------------
    public async Task<IActionResult> Courses() => View(new AdminCoursesViewModel
    {
        Courses = await Db.QueryAsync<CourseRow>("""
            SELECT c.course_id, c.department_id, d.department_code, c.course_code, c.course_name, c.credits, c.is_active,
                   (SELECT STRING_AGG(pc.course_code, ', ') FROM dbo.Course_Prerequisites cp
                      JOIN dbo.Courses pc ON pc.course_id = cp.prerequisite_course_id WHERE cp.course_id = c.course_id) AS prerequisites
            FROM dbo.Courses c JOIN dbo.Departments d ON d.department_id = c.department_id ORDER BY c.course_code
            """),
        Departments = await Db.QueryAsync<Ref>("SELECT department_id AS id, department_code AS code, department_name AS name FROM dbo.Departments ORDER BY department_code")
    });

    [HttpPost]
    public async Task<IActionResult> CreateCourse(int departmentId, string courseCode, string courseName, string credits)
    {
        if (!TryDecimal(credits, out var c) || c is null) Fail(L["InvalidNumber", credits ?? ""]);
        else await RunAsync(() => Db.ExecAsync("dbo.usp_CreateCourse", new
        {
            actor_user_id = Actor, department_id = departmentId, course_code = courseCode?.Trim().ToUpperInvariant(),
            course_name = courseName?.Trim(), credits = c, course_id = (int?)null
        }), "CourseCreated");
        return RedirectToAction(nameof(Courses));
    }

    [HttpPost]
    public async Task<IActionResult> SetCourseActive(int courseId, bool isActive)
    {
        await RunAsync(() => Db.ExecAsync("dbo.usp_SetCourseActive", new { actor_user_id = Actor, course_id = courseId, is_active = isActive }), "Saved");
        return RedirectToAction(nameof(Courses));
    }

    [HttpPost]
    public async Task<IActionResult> AddPrerequisite(int courseId, int prerequisiteCourseId)
    {
        await RunAsync(() => Db.ExecAsync("dbo.usp_AddPrerequisite",
            new { actor_user_id = Actor, course_id = courseId, prerequisite_course_id = prerequisiteCourseId }), "Saved");
        return RedirectToAction(nameof(Courses));
    }

    [HttpPost]
    public async Task<IActionResult> RemovePrerequisite(int courseId, int prerequisiteCourseId)
    {
        // usp_RemovePrerequisite succeeds silently when the row does not exist; do not report that as "Saved".
        var exists = await Db.QuerySingleAsync<int?>(
            "SELECT 1 FROM dbo.Course_Prerequisites WHERE course_id = @courseId AND prerequisite_course_id = @prerequisiteCourseId",
            new { courseId, prerequisiteCourseId });
        if (exists is null)
        {
            Fail(L["PrerequisiteNotFound"]);
            return RedirectToAction(nameof(Courses));
        }
        await RunAsync(() => Db.ExecAsync("dbo.usp_RemovePrerequisite",
            new { actor_user_id = Actor, course_id = courseId, prerequisite_course_id = prerequisiteCourseId }), "Saved");
        return RedirectToAction(nameof(Courses));
    }

    // ---------------- students ----------------
    public async Task<IActionResult> Students() => View(new AdminStudentsViewModel
    {
        Students = await Db.QueryAsync<StudentListRow>("""
            SELECT s.student_id, s.student_number, s.first_name, s.last_name, s.academic_status, p.program_code
            FROM dbo.Students s JOIN dbo.Programs p ON p.program_id = s.program_id ORDER BY s.student_number
            """),
        Programs = await Db.QueryAsync<Ref>("SELECT program_id AS id, program_code AS code, program_name AS name FROM dbo.Programs ORDER BY program_code"),
        Semesters = await RegistrarController.SemestersAsync(Db)
    });

    /// <summary>
    /// usp_CreateUser then usp_CreateStudent. The database has no single procedure for both, so both calls run in one
    /// transaction on one connection: if the student record fails, the user account is rolled back too (no orphan account).
    /// </summary>
    [HttpPost]
    public async Task<IActionResult> CreateStudent(string username, string email, string password, string studentNumber,
        string firstName, string lastName, DateTime? dateOfBirth, int programId, int admissionSemesterId)
    {
        if (new[] { username, email, studentNumber, firstName, lastName }.Any(string.IsNullOrWhiteSpace)
            || programId <= 0 || admissionSemesterId <= 0)
        {
            Fail(L["RequiredFields"]);
            return RedirectToAction(nameof(Students));
        }
        if ((password ?? "").Length < 8) { Fail(L["NewPasswordRules"]); return RedirectToAction(nameof(Students)); }

        var userParams = new DynamicParameters(new
        {
            actor_user_id = Actor, username = username.Trim(), email = email.Trim(), password_hash = PasswordHasher.Hash(password!)
        });
        userParams.Add("new_user_id", dbType: System.Data.DbType.Int32, direction: System.Data.ParameterDirection.Output);
        try
        {
            await Db.InTransactionAsync(async (conn, tx) =>
            {
                await Db.ExecAsync(conn, tx, "dbo.usp_CreateUser", userParams);
                await Db.ExecAsync(conn, tx, "dbo.usp_CreateStudent", new
                {
                    actor_user_id = Actor, user_id = userParams.Get<int>("new_user_id"), student_number = studentNumber.Trim(),
                    first_name = firstName.Trim(), last_name = lastName.Trim(), date_of_birth = dateOfBirth, program_id = programId,
                    admission_semester_id = admissionSemesterId, student_id = (int?)null
                });
            });
            Success("StudentCreated");
            log.LogWarning("AUDIT student-created actor_user_id={Actor} username={Username} new_user_id={NewUser}",
                Actor, username.Trim(), userParams.Get<int>("new_user_id"));
        }
        catch (DbRuleException ex)
        {
            Fail(L["StudentCreateFailed", Describe(ex)].Value);
        }
        return RedirectToAction(nameof(Students));
    }

    [HttpPost]
    public async Task<IActionResult> SetAccountStatus(int studentId, string status)
    {
        var userId = await Db.QuerySingleAsync<int?>("SELECT user_id FROM dbo.Students WHERE student_id = @studentId", new { studentId });
        if (userId is null) return NotFound();
        if (await RunAsync(() => Db.ExecAsync("dbo.usp_SetAccountStatus", new { actor_user_id = Actor, user_id = userId, status }), "Saved"))
        {
            // A locked/closed account loses its open sessions now (not only at the next 60 s re-check).
            var ended = status == "Active" ? 0 : sessions.RevokeUser(userId.Value);
            log.LogWarning("AUDIT account-status actor_user_id={Actor} target_user_id={Target} student_id={Student} status={Status} sessions_ended={Ended}",
                Actor, userId, studentId, status, ended);
        }
        return RedirectToAction(nameof(Students));
    }

    [HttpPost]
    public async Task<IActionResult> ResetPassword(int studentId, string password)
    {
        var userId = await Db.QuerySingleAsync<int?>("SELECT user_id FROM dbo.Students WHERE student_id = @studentId", new { studentId });
        if (userId is null) return NotFound();
        if ((password ?? "").Length < 8) Fail(L["NewPasswordRules"]);
        else if (await RunAsync(() => Db.ExecAsync("dbo.usp_SetPasswordHash",
            new { actor_user_id = Actor, user_id = userId, password_hash = PasswordHasher.Hash(password!) }), "PasswordChanged"))
        {
            var ended = sessions.RevokeUser(userId.Value);   // the old password's sessions end now
            log.LogWarning("AUDIT password-reset actor_user_id={Actor} target_user_id={Target} student_id={Student} sessions_ended={Ended}",
                Actor, userId, studentId, ended);   // never the password or its hash
        }
        return RedirectToAction(nameof(Students));
    }

    // ---------------- offerings ----------------
    public async Task<IActionResult> Offerings() => View(new AdminOfferingsViewModel
    {
        Offerings = await Db.QueryAsync<OfferingRow>("""
            SELECT o.offering_id, c.course_code, c.course_name, o.section_code, y.year_label, sm.term_name, o.offering_status,
                   o.capacity, o.registration_opens_at, o.registration_closes_at,
                   (SELECT COUNT(*) FROM dbo.Enrollments e WHERE e.offering_id = o.offering_id AND e.enrollment_status <> 'Dropped') AS enrolled,
                   (SELECT COUNT(*) FROM dbo.Enrollments e WHERE e.offering_id = o.offering_id AND e.enrollment_status = 'Registered') AS registered,
                   gs.scheme_name, gs.version_number
            FROM dbo.Course_Offerings o
            JOIN dbo.Courses c ON c.course_id = o.course_id
            JOIN dbo.Semesters sm ON sm.semester_id = o.semester_id
            JOIN dbo.Academic_Years y ON y.academic_year_id = sm.academic_year_id
            JOIN dbo.Grading_Schemes gs ON gs.grading_scheme_id = o.grading_scheme_id
            ORDER BY sm.start_date DESC, c.course_code, o.section_code
            """),
        Courses = await Db.QueryAsync<CourseRow>("SELECT course_id, course_code, course_name, is_active FROM dbo.Courses WHERE is_active = 1 ORDER BY course_code"),
        Semesters = (await RegistrarController.SemestersAsync(Db)).Where(s => s.IsActive).ToList(),
        Schemes = await Db.QueryAsync<Ref>("""
            SELECT grading_scheme_id AS id, scheme_name AS name, CONCAT('v', version_number) AS code
            FROM dbo.Grading_Schemes WHERE scheme_status = 'Published' ORDER BY scheme_name, version_number
            """),
        Instructors = await Db.QueryAsync<Ref>("""
            SELECT instructor_id AS id, ISNULL(academic_title + N' ', N'') + first_name + N' ' + last_name AS name, '' AS code
            FROM dbo.Instructors ORDER BY last_name, first_name
            """)
    });

    [HttpPost]
    public async Task<IActionResult> CreateOffering(int courseId, int semesterId, string sectionCode, int gradingSchemeId,
        int? capacity, DateTime registrationOpensAt, DateTime registrationClosesAt, int maxAllowedAbsences, bool excusedCountsAsAbsence)
    {
        // The form takes local times; the database compares against SYSUTCDATETIME().
        await RunAsync(() => Db.ExecAsync("dbo.usp_CreateOffering", new
        {
            actor_user_id = Actor, course_id = courseId, semester_id = semesterId, section_code = sectionCode?.Trim().ToUpperInvariant(),
            grading_scheme_id = gradingSchemeId, capacity,
            registration_opens_at = DateTime.SpecifyKind(registrationOpensAt, DateTimeKind.Local).ToUniversalTime(),
            registration_closes_at = DateTime.SpecifyKind(registrationClosesAt, DateTimeKind.Local).ToUniversalTime(),
            max_allowed_absences = maxAllowedAbsences, excused_counts_as_absence = excusedCountsAsAbsence, offering_id = (int?)null
        }), "OfferingCreated");
        return RedirectToAction(nameof(Offerings));
    }

    [HttpPost]
    public async Task<IActionResult> AssignInstructor(int offeringId, int instructorId, string teachingRole)
    {
        await RunAsync(() => Db.ExecAsync("dbo.usp_AssignInstructor",
            new { actor_user_id = Actor, offering_id = offeringId, instructor_id = instructorId, teaching_role = teachingRole }), "Saved");
        return RedirectToAction(nameof(Offerings));
    }

    [HttpPost]
    public async Task<IActionResult> SetOfferingStatus(int offeringId, string newStatus, bool confirmed)
    {
        // Transition rules (Data/OfferingStatusRules.cs) are checked here before anything is written.
        var cur = await Db.QuerySingleAsync<OfferingRow>("""
            SELECT o.offering_id, o.offering_status,
                   (SELECT COUNT(*) FROM dbo.Enrollments e WHERE e.offering_id = o.offering_id AND e.enrollment_status <> 'Dropped') AS enrolled,
                   (SELECT COUNT(*) FROM dbo.Enrollments e WHERE e.offering_id = o.offering_id AND e.enrollment_status = 'Registered') AS registered
            FROM dbo.Course_Offerings o WHERE o.offering_id = @offeringId
            """, new { offeringId });
        if (cur is null) return NotFound();

        string S(string? s) => s is not null && OfferingStatusRules.All.Contains(s) ? L["Off_" + s].Value : (s ?? "");
        switch (OfferingStatusRules.Check(cur.OfferingStatus, newStatus, cur.Enrolled, confirmed))
        {
            case OfferingStatusRules.Outcome.NoChange:
                TempData["Info"] = L["StatusUnchanged"].Value;
                return RedirectToAction(nameof(Offerings));
            case OfferingStatusRules.Outcome.UnknownStatus:
                Fail(L["StatusInvalid"]);
                return RedirectToAction(nameof(Offerings));
            case OfferingStatusRules.Outcome.Final:
                Fail(L["StatusFinal", S(cur.OfferingStatus)]);
                return RedirectToAction(nameof(Offerings));
            case OfferingStatusRules.Outcome.NotAllowed:
                Fail(L["StatusTransitionNotAllowed", S(cur.OfferingStatus), S(newStatus)]);
                return RedirectToAction(nameof(Offerings));
            case OfferingStatusRules.Outcome.HasStudents:
                Fail(L["StatusBackToPlannedHasStudents", cur.Enrolled]);
                return RedirectToAction(nameof(Offerings));
            case OfferingStatusRules.Outcome.NeedsConfirmation:
                Fail(L["StatusConfirmRequired", S(newStatus), cur.Enrolled]);
                return RedirectToAction(nameof(Offerings));
        }

        if (await RunAsync(() => Db.ExecAsync("dbo.usp_SetOfferingStatus",
                new { actor_user_id = Actor, offering_id = offeringId, new_status = newStatus }), "Saved"))
            log.LogInformation("AUDIT offering-status actor_user_id={Actor} offering_id={OfferingId} from={From} to={To} students={Students} registered={Registered} confirmed={Confirmed}",
                Actor, offeringId, cur.OfferingStatus, newStatus, cur.Enrolled, cur.Registered, confirmed);
        return RedirectToAction(nameof(Offerings));
    }

    // ---------------- settings ----------------
    public async Task<IActionResult> Settings() =>
        View(await Db.QueryAsync<SettingRow>("SELECT setting_key, setting_value, value_type, description, updated_at FROM dbo.System_Settings ORDER BY setting_key"));

    [HttpPost]
    public async Task<IActionResult> SaveSetting(string settingKey, string settingValue)
    {
        await RunAsync(() => Db.ExecAsync("dbo.usp_SetSystemSetting",
            new { actor_user_id = Actor, setting_key = settingKey, setting_value = settingValue?.Trim() }), "Saved");
        return RedirectToAction(nameof(Settings));
    }
}
