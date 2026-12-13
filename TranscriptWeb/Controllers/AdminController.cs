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

/// <summary>System administration: university-wide statistics (aggregates only), accounts and roles, organisation,
/// terms, offerings and timetable, settings, audit and security. No access to individual academic records.</summary>
[Authorize(Roles = Roles.Administrator)]
public class AdminController(Db db, IStringLocalizer<SharedResource> l, ServerSessionStore sessions) : AppController(db, l)
{
    public async Task<IActionResult> Index()
    {
        var vm = new AdminHomeVm();
        await Db.MultiAsync("dbo.usp_GetUniversityStats", new { actor_user_id = Actor }, async g =>
        {
            vm.Kpi = await g.ReadFirstAsync<UniversityKpi>();
            vm.Programs = (await g.ReadAsync<ProgramStatRow>()).AsList();
            vm.Trend = (await g.ReadAsync<SemesterTrendRow>()).AsList();
            vm.Departments = (await g.ReadAsync<DeptPassRow>()).AsList();
            vm.Letters = (await g.ReadAsync<LetterCount>()).AsList();
            vm.Roles = (await g.ReadAsync<RoleCount>()).AsList();
            vm.Logins = (await g.ReadAsync<LoginDay>()).AsList();
            return 0;
        });
        return View(vm);
    }

    // ---------------------------------------------------------------- users and roles
    public async Task<IActionResult> Users(string? q)
    {
        ViewBag.Q = q;
        ViewBag.Departments = await Db.QueryAsync<Option>("SELECT department_id AS id, CONCAT(department_code, ' · ', department_name) AS text FROM dbo.Departments ORDER BY department_code");
        return View(await Db.ProcAsync<UserRow>("dbo.usp_ListUsers", new { actor_user_id = Actor, search = string.IsNullOrWhiteSpace(q) ? null : q.Trim() }));
    }

    [HttpPost]
    public async Task<IActionResult> CreateUser(string? username, string? email, string? password, string? role, int? departmentId, string? firstName, string? lastName, string? title)
    {
        if ((password ?? "").Length < 8) { Fail(L["NewPasswordRules"]); return RedirectToAction(nameof(Users)); }
        if (role is not ("Administrator" or "Registrar" or "Instructor")) { Fail(L["InvalidInput"]); return RedirectToAction(nameof(Users)); }
        if (role == "Instructor" && (departmentId is null || string.IsNullOrWhiteSpace(firstName) || string.IsNullOrWhiteSpace(lastName)))
        { Fail(L["InstructorFieldsRequired"]); return RedirectToAction(nameof(Users)); }
        await RunAsync(() => Db.InTransactionAsync(async (conn, tx) =>
        {
            var p = new DynamicParameters(new { actor_user_id = Actor, username = username?.Trim(), email = email?.Trim(), password_hash = PasswordHasher.Hash(password!) });
            p.Add("new_user_id", dbType: DbType.Int32, direction: ParameterDirection.Output);
            await Db.ExecAsync(conn, tx, "dbo.usp_CreateUser", p);
            var uid = p.Get<int>("new_user_id");
            if (role == "Instructor")
            {
                var q = new DynamicParameters(new { actor_user_id = Actor, user_id = uid, department_id = departmentId, first_name = firstName!.Trim(), last_name = lastName!.Trim(), academic_title = string.IsNullOrWhiteSpace(title) ? null : title.Trim() });
                q.Add("instructor_id", dbType: DbType.Int32, direction: ParameterDirection.Output);
                await Db.ExecAsync(conn, tx, "dbo.usp_CreateInstructor", q);
            }
            else await Db.ExecAsync(conn, tx, "dbo.usp_AssignRole", new { actor_user_id = Actor, user_id = uid, role_name = role });
        }), "UserCreated");
        return RedirectToAction(nameof(Users));
    }

    [HttpPost]
    public async Task<IActionResult> Role(int id, string? role, bool grant)
    {
        if (role is "Student" or "Instructor" && grant) { Fail(L["RoleNeedsRecord"]); return RedirectToAction(nameof(Users)); }
        if (await RunAsync(() => Db.ExecAsync(grant ? "dbo.usp_AssignRole" : "dbo.usp_RevokeRole", new { actor_user_id = Actor, user_id = id, role_name = role }), "RolesChanged"))
            sessions.RevokeUser(id);
        return RedirectToAction(nameof(Users));
    }

    [HttpPost]
    public async Task<IActionResult> AccountStatus(int id, string? status)
    {
        if (id == Actor && status != "Active") { Fail(L["CannotLockSelf"]); return RedirectToAction(nameof(Users)); }
        if (await RunAsync(() => Db.ExecAsync("dbo.usp_SetAccountStatus", new { actor_user_id = Actor, user_id = id, status }), "StatusChanged") && status != "Active")
            sessions.RevokeUser(id);
        return RedirectToAction(nameof(Users));
    }

    [HttpPost]
    public async Task<IActionResult> Unlock(int id)
    {
        await RunAsync(() => Db.ExecAsync("dbo.usp_UnlockUser", new { actor_user_id = Actor, user_id = id }), "UserUnlocked");
        return RedirectToAction(nameof(Users));
    }

    [HttpPost]
    public async Task<IActionResult> ResetPassword(int id, string? password)
    {
        if ((password ?? "").Length < 8) { Fail(L["NewPasswordRules"]); return RedirectToAction(nameof(Users)); }
        if (await RunAsync(() => Db.ExecAsync("dbo.usp_SetPasswordHash", new { actor_user_id = Actor, user_id = id, password_hash = PasswordHasher.Hash(password!) }), "PasswordReset"))
            sessions.RevokeUser(id);
        return RedirectToAction(nameof(Users));
    }

    // ---------------------------------------------------------------- organisation and curricula
    private async Task<bool> HasCatalogAsync() =>
        await Db.QuerySingleAsync<int>("SELECT CASE WHEN OBJECT_ID(N'dbo.Catalog_Credits', N'U') IS NOT NULL THEN 1 ELSE 0 END") == 1;

    public async Task<IActionResult> Structure()
    {
        var verified = await HasCatalogAsync();
        ViewBag.CreditPairs = verified;
        return View(new StructureVm
        {
            Faculties = await Db.QueryAsync<FacultyRow>("SELECT f.faculty_id, f.faculty_code, f.faculty_name, (SELECT COUNT(*) FROM dbo.Departments d WHERE d.faculty_id = f.faculty_id) AS departments FROM dbo.Faculties f ORDER BY f.faculty_code"),
            Departments = await Db.QueryAsync<DepartmentRow>("""
                SELECT d.department_id, d.department_code, d.department_name, d.faculty_id, f.faculty_name,
                       (SELECT COUNT(*) FROM dbo.Programs p WHERE p.department_id = d.department_id) AS programs,
                       (SELECT COUNT(*) FROM dbo.Courses c WHERE c.department_id = d.department_id) AS courses,
                       (SELECT COUNT(*) FROM dbo.Instructors i WHERE i.department_id = d.department_id) AS instructors
                FROM dbo.Departments d LEFT JOIN dbo.Faculties f ON f.faculty_id = d.faculty_id ORDER BY d.department_code
                """),
            Programs = await Db.QueryAsync<ProgramRow>(ProgramSql + " ORDER BY p.program_code"),
            Courses = await Db.QueryAsync<CourseRow>($"""
                SELECT c.course_id, c.course_code, c.course_name, c.credits, c.is_active, d.department_code,
                       {(verified ? "p.local_credits, p.ects," : "")}
                       (SELECT STRING_AGG(pc.course_code, ', ') FROM dbo.Course_Prerequisites cp JOIN dbo.Courses pc ON pc.course_id = cp.prerequisite_course_id WHERE cp.course_id = c.course_id) AS prerequisites
                FROM dbo.Courses c JOIN dbo.Departments d ON d.department_id = c.department_id
                {(verified ? "LEFT JOIN dbo.Catalog_Credits p ON p.course_id=c.course_id" : "")}
                ORDER BY c.course_code
                """),
        });
    }

    private const string ProgramSql = """
        SELECT p.program_id, p.program_code, p.program_name, p.degree_level, p.required_credits, d.department_code,
               (SELECT COUNT(*) FROM dbo.Program_Courses pc WHERE pc.program_id = p.program_id) AS curriculum_courses,
               (SELECT ISNULL(SUM(c.credits), 0) FROM dbo.Program_Courses pc JOIN dbo.Courses c ON c.course_id = pc.course_id WHERE pc.program_id = p.program_id) AS curriculum_credits,
               (SELECT COUNT(*) FROM dbo.Students s WHERE s.program_id = p.program_id) AS students
        FROM dbo.Programs p JOIN dbo.Departments d ON d.department_id = p.department_id
        """;

    private async Task<IActionResult> Exec(string proc, object args, string ok, string back, object? route = null, string? output = null)
    {
        var p = new DynamicParameters(args);
        if (output is not null) p.Add(output, dbType: DbType.Int32, direction: ParameterDirection.Output);
        await RunAsync(() => Db.ExecAsync(proc, p), ok);
        return RedirectToAction(back, route);
    }

    [HttpPost] public Task<IActionResult> CreateFaculty(string? code, string? name) =>
        Exec("dbo.usp_CreateFaculty", new { actor_user_id = Actor, faculty_code = code, faculty_name = name }, "Saved", nameof(Structure), null, "faculty_id");
    [HttpPost] public Task<IActionResult> CreateDepartment(string? code, string? name, int? facultyId) =>
        CreateDepartmentCore(code, name, facultyId);
    private async Task<IActionResult> CreateDepartmentCore(string? code, string? name, int? facultyId)
    {
        if (facultyId is not > 0 || string.IsNullOrWhiteSpace(code) || code.Trim().Length > 10 ||
            string.IsNullOrWhiteSpace(name) || name.Trim().Length > 150)
        {
            Fail(L["Err51010"]);
            return RedirectToAction(nameof(Structure));
        }
        if (await HasCatalogAsync())
            return await Exec("dbo.usp_CreateDepartment", new { actor_user_id = Actor, department_code = code.Trim().ToUpperInvariant(),
                department_name = name.Trim(), faculty_id = facultyId }, "Saved", nameof(Structure), null, "department_id");
        await RunAsync(() => Db.InTransactionAsync(async (conn, tx) =>
        {
            var p = new DynamicParameters(new { actor_user_id = Actor, department_code = code?.Trim().ToUpperInvariant(), department_name = name?.Trim() });
            p.Add("department_id", dbType: DbType.Int32, direction: ParameterDirection.Output);
            await Db.ExecAsync(conn, tx, "dbo.usp_CreateDepartment", p);
            if (facultyId is not null) await Db.ExecAsync(conn, tx, "dbo.usp_SetDepartmentFaculty", new { actor_user_id = Actor, department_id = p.Get<int>("department_id"), faculty_id = facultyId });
        }), "Saved");
        return RedirectToAction(nameof(Structure));
    }
    [HttpPost] public Task<IActionResult> SetDepartmentFaculty(int departmentId, int facultyId) =>
        Exec("dbo.usp_SetDepartmentFaculty", new { actor_user_id = Actor, department_id = departmentId, faculty_id = facultyId }, "Saved", nameof(Structure));
    [HttpPost] public async Task<IActionResult> CreateProgram(int departmentId, string? code, string? name, string? level, string? credits)
    {
        if (!TryDecimal(credits, out var c) || c is null) { Fail(L["InvalidNumber"]); return RedirectToAction(nameof(Structure)); }
        return await Exec("dbo.usp_CreateProgram", new { actor_user_id = Actor, department_id = departmentId, program_code = code?.Trim().ToUpperInvariant(), program_name = name?.Trim(), degree_level = level, required_credits = c }, "Saved", nameof(Structure), null, "program_id");
    }
    [HttpPost]
    public async Task<IActionResult> CreateCourse(int departmentId, string? code, string? name, string? credits, string? localCredits)
    {
        if (string.IsNullOrWhiteSpace(code) || code.Trim().Length > 12 || departmentId <= 0)
            return InvalidCourse();
        return await SaveCourse(null, departmentId, code.Trim().ToUpperInvariant(), name, credits, localCredits);
    }

    [HttpPost]
    public Task<IActionResult> EditCourse(int id, string? name, string? credits, string? localCredits) =>
        SaveCourse(id, null, null, name, credits, localCredits);

    private IActionResult InvalidCourse()
    {
        Fail(L["Err51011"]);
        return RedirectToAction(nameof(Structure), new { tab = "courses" });
    }

    private static bool Credit(string? raw, out decimal? value) =>
        TryDecimal(raw, out value) && value is > 0 and <= 99.9m && value == decimal.Round(value.Value, 1);

    private async Task<IActionResult> SaveCourse(int? id, int? departmentId, string? code, string? name, string? credits, string? localCredits)
    {
        if (!ModelState.IsValid || string.IsNullOrWhiteSpace(name) || name.Trim().Length > 150 ||
            !Credit(credits, out var ects)) return InvalidCourse();
        var back = new { tab = "courses" };
        if (!await HasCatalogAsync())
        {
            if (id.HasValue) return BadRequest();
            return await Exec("dbo.usp_CreateCourse", new { actor_user_id = Actor, department_id = departmentId,
                course_code = code, course_name = name.Trim(), credits = ects }, "Saved", nameof(Structure), back, "course_id");
        }
        if (!Credit(localCredits, out var local)) return InvalidCourse();
        return await Exec("dbo.usp_SaveCatalogCourse", new { actor_user_id = Actor, department_id = departmentId, course_id = id,
            course_code = code, course_name = name.Trim(), local_credits = local, ects }, "Saved", nameof(Structure), back);
    }
    [HttpPost] public Task<IActionResult> CourseActive(int id, bool active) =>
        Exec("dbo.usp_SetCourseActive", new { actor_user_id = Actor, course_id = id, is_active = active }, "Saved", nameof(Structure));
    [HttpPost] public Task<IActionResult> Prerequisite(int courseId, int prerequisiteId, bool add) =>
        Exec(add ? "dbo.usp_AddPrerequisite" : "dbo.usp_RemovePrerequisite", new { actor_user_id = Actor, course_id = courseId, prerequisite_course_id = prerequisiteId }, "Saved", nameof(Structure));

    public async Task<IActionResult> Program(int id)
    {
        var prog = await Db.QuerySingleAsync<ProgramRow>(ProgramSql + " WHERE p.program_id = @id", new { id });
        if (prog is null) return NotFound();
        ViewBag.Intakes = await Db.QuerySingleAsync<int>("SELECT CASE WHEN OBJECT_ID('dbo.usp_ReadIntake','P') IS NULL THEN 0 ELSE 1 END") == 1;
        return View(new ProgramVm
        {
            Program = prog,
            Curriculum = await Db.QueryAsync<CurriculumRow>("""
                SELECT pc.plan_semester, pc.course_category, c.course_id, c.course_code, c.course_name, c.credits, '' AS progress
                FROM dbo.Program_Courses pc JOIN dbo.Courses c ON c.course_id = pc.course_id WHERE pc.program_id = @id ORDER BY pc.plan_semester, c.course_code
                """, new { id }),
            Courses = await Db.QueryAsync<Option>("SELECT course_id AS id, CONCAT(course_code, ' · ', course_name) AS text FROM dbo.Courses WHERE is_active = 1 ORDER BY course_code"),
        });
    }
    [HttpPost] public Task<IActionResult> SetProgramCourse(int id, int courseId, byte semester, string? category) =>
        Exec("dbo.usp_SetProgramCourse", new { actor_user_id = Actor, program_id = id, course_id = courseId, plan_semester = semester, course_category = category == "Elective" ? "Elective" : "Required" }, "Saved", nameof(Program), new { id });
    [HttpPost] public Task<IActionResult> RemoveProgramCourse(int id, int courseId) =>
        Exec("dbo.usp_RemoveProgramCourse", new { actor_user_id = Actor, program_id = id, course_id = courseId }, "Saved", nameof(Program), new { id });

    // ---------------------------------------------------------------- academic terms
    public async Task<IActionResult> Terms() => View(new TermsVm
    {
        Semesters = await Db.QueryAsync<SemesterRow>("""
            SELECT s.semester_id, y.year_label, s.term_name, s.start_date, s.end_date, s.is_active,
                   (SELECT COUNT(*) FROM dbo.Course_Offerings o WHERE o.semester_id = s.semester_id) AS offerings,
                   (SELECT COUNT(*) FROM dbo.Enrollments e JOIN dbo.Course_Offerings o ON o.offering_id = e.offering_id WHERE o.semester_id = s.semester_id AND e.enrollment_status <> 'Dropped') AS enrollments
            FROM dbo.Semesters s JOIN dbo.Academic_Years y ON y.academic_year_id = s.academic_year_id ORDER BY s.start_date DESC
            """),
        Years = await Db.QueryAsync<Option>("SELECT academic_year_id AS id, year_label AS text FROM dbo.Academic_Years ORDER BY start_date DESC"),
        CurrentSetting = int.TryParse(await Academic.SettingAsync(Db, "current_semester_id"), out var c) ? c : 0,
        RegistrationSetting = int.TryParse(await Academic.SettingAsync(Db, "registration_semester_id"), out var r) ? r : 0,
        EffectiveCurrent = await Academic.CurrentSemesterAsync(Db),
    });
    [HttpPost] public Task<IActionResult> CreateYear(string? label, DateTime start, DateTime end) =>
        Exec("dbo.usp_CreateAcademicYear", new { actor_user_id = Actor, year_label = label?.Trim(), start_date = start, end_date = end }, "Saved", nameof(Terms), null, "academic_year_id");
    [HttpPost] public Task<IActionResult> CreateSemester(int yearId, string? term, DateTime start, DateTime end) =>
        Exec("dbo.usp_CreateSemester", new { actor_user_id = Actor, academic_year_id = yearId, term_name = term, start_date = start, end_date = end }, "Saved", nameof(Terms), null, "semester_id");
    [HttpPost] public Task<IActionResult> SemesterActive(int id, bool active) =>
        Exec("dbo.usp_SetSemesterActive", new { actor_user_id = Actor, semester_id = id, is_active = active }, "Saved", nameof(Terms));
    [HttpPost] public Task<IActionResult> TermSetting(string key, int value) =>
        key is "current_semester_id" or "registration_semester_id"
            ? Exec("dbo.usp_SetSystemSetting", new { actor_user_id = Actor, setting_key = key, setting_value = value.ToString() }, "Saved", nameof(Terms))
            : Task.FromResult<IActionResult>(BadRequest());

    // ---------------------------------------------------------------- offerings and timetable
    public async Task<IActionResult> Offerings(int? semesterId)
    {
        var sid = semesterId ?? int.Parse(await Academic.SettingAsync(Db, "registration_semester_id") ?? "0");
        if (sid == 0) sid = await Academic.CurrentSemesterAsync(Db);
        var verified = await HasCatalogAsync();
        var managed = await Db.QuerySingleAsync<int>("SELECT CASE WHEN OBJECT_ID('obs.Route','P') IS NULL THEN 0 ELSE 1 END") == 1;
        ViewBag.CreditPairs = verified;
        return View(new OfferingsVm
        {
            SemesterId = sid,
            Semesters = await Db.QueryAsync<Option>("SELECT s.semester_id AS id, CONCAT(y.year_label, ' ', s.term_name) AS text FROM dbo.Semesters s JOIN dbo.Academic_Years y ON y.academic_year_id = s.academic_year_id ORDER BY s.start_date DESC"),
            Offerings = await Db.QueryAsync<AdminOfferingRow>($"""
                SELECT o.offering_id, c.course_code, c.course_name, o.section_code, o.offering_status, o.capacity,
                       {(verified ? "p.local_credits, p.ects," : "")}
                       {(managed ? "CASE WHEN EXISTS(SELECT 1 FROM dbo.Grading_Schemes g WHERE o.grading_scheme_id=g.grading_scheme_id AND g.scheme_name=N'OBS absolute') THEN 1 ELSE 0 END managed," : "")} o.registration_opens_at, o.registration_closes_at,
                       (SELECT COUNT(*) FROM dbo.Enrollments e WHERE e.offering_id = o.offering_id AND e.enrollment_status <> 'Dropped') AS students,
                       (SELECT STRING_AGG(CONCAT(i.academic_title, ' ', i.first_name, ' ', i.last_name), ', ') FROM dbo.Offering_Instructors oi JOIN dbo.Instructors i ON i.instructor_id = oi.instructor_id WHERE oi.offering_id = o.offering_id) AS instructors
                FROM dbo.Course_Offerings o JOIN dbo.Courses c ON c.course_id = o.course_id {(verified ? "LEFT JOIN dbo.Offering_Credits p ON p.offering_id=o.offering_id" : "")}
                WHERE o.semester_id = @sid ORDER BY c.course_code, o.section_code
                """, new { sid }),
            Slots = await Db.QueryAsync<SlotAdminRow>("SELECT s.slot_id, s.offering_id, s.day_of_week, CONVERT(CHAR(5), s.start_time, 108) AS start_time, CONVERT(CHAR(5), s.end_time, 108) AS end_time, s.room FROM dbo.Offering_Schedule s JOIN dbo.Course_Offerings o ON o.offering_id = s.offering_id WHERE o.semester_id = @sid", new { sid }),
            Courses = await Db.QueryAsync<Option>(verified
                ? "SELECT c.course_id AS id, CONCAT(c.course_code, ' · ', c.course_name) AS text FROM dbo.Courses c JOIN dbo.Catalog_Credits p ON p.course_id=c.course_id WHERE c.is_active=1 ORDER BY c.course_code"
                : "SELECT course_id AS id, CONCAT(course_code, ' · ', course_name) AS text FROM dbo.Courses WHERE is_active = 1 ORDER BY course_code"),
            Instructors = await Db.QueryAsync<Option>("SELECT instructor_id AS id, CONCAT(academic_title, ' ', first_name, ' ', last_name) AS text FROM dbo.Instructors ORDER BY last_name"),
            Schemes = await Db.QueryAsync<Option>("SELECT grading_scheme_id AS id, CONCAT(scheme_name, ' v', version_number) AS text FROM dbo.Grading_Schemes WHERE scheme_status = 'Published' AND (scheme_name=N'OBS absolute' OR NOT EXISTS(SELECT 1 FROM dbo.Grading_Schemes WHERE scheme_name=N'OBS absolute'))"),
        });
    }

    [HttpPost]
    public async Task<IActionResult> CreateOffering(int semesterId, int courseId, string? section, int schemeId, int? capacity, DateTime opens, DateTime closes, int maxAbsences)
    {
        var p = new DynamicParameters(new
        {
            actor_user_id = Actor, course_id = courseId, semester_id = semesterId, section_code = string.IsNullOrWhiteSpace(section) ? "A" : section.Trim().ToUpperInvariant(),
            grading_scheme_id = schemeId, capacity, registration_opens_at = opens.ToUniversalTime(), registration_closes_at = closes.ToUniversalTime(),
            max_allowed_absences = maxAbsences, excused_counts_as_absence = false
        });
        p.Add("offering_id", dbType: DbType.Int32, direction: ParameterDirection.Output);
        await RunAsync(() => Db.ExecAsync("dbo.usp_CreateOffering", p), "Saved");
        return RedirectToAction(nameof(Offerings), new { semesterId });
    }

    [HttpPost] public Task<IActionResult> AssignInstructor(int semesterId, int offeringId, int instructorId, string? role) =>
        Exec("dbo.usp_AssignInstructor", new { actor_user_id = Actor, offering_id = offeringId, instructor_id = instructorId, teaching_role = role ?? "Lecturer" }, "Saved", nameof(Offerings), new { semesterId });

    [HttpPost]
    public async Task<IActionResult> OfferingStatus(int semesterId, int offeringId, string? status, bool confirmed)
    {
        var cur = await Db.QuerySingleAsync<(string Status, int Students)>("SELECT o.offering_status, (SELECT COUNT(*) FROM dbo.Enrollments e WHERE e.offering_id = o.offering_id AND e.enrollment_status = 'Registered') FROM dbo.Course_Offerings o WHERE o.offering_id = @offeringId", new { offeringId });
        var outcome = OfferingStatusRules.Check(cur.Status, status, cur.Students, confirmed);
        if (outcome != OfferingStatusRules.Outcome.Allowed) Fail(L["Offering_" + outcome].Value);
        else await RunAsync(() => Db.ExecAsync("dbo.usp_SetOfferingStatus", new { actor_user_id = Actor, offering_id = offeringId, new_status = status }), "Saved");
        return RedirectToAction(nameof(Offerings), new { semesterId });
    }

    [HttpPost] public Task<IActionResult> AddSlot(int semesterId, int offeringId, byte day, TimeSpan start, TimeSpan end, string? room) =>
        Exec("dbo.usp_AddScheduleSlot", new { actor_user_id = Actor, offering_id = offeringId, day_of_week = day, start_time = start, end_time = end, room }, "Saved", nameof(Offerings), new { semesterId });
    [HttpPost] public Task<IActionResult> RemoveSlot(int semesterId, int slotId) =>
        Exec("dbo.usp_RemoveScheduleSlot", new { actor_user_id = Actor, slot_id = slotId }, "Saved", nameof(Offerings), new { semesterId });

    // ---------------------------------------------------------------- settings, audit, security
    public async Task<IActionResult> Settings() =>
        View(await Db.QueryAsync<SettingRow>("SELECT setting_key, setting_value, value_type, description, updated_at FROM dbo.System_Settings ORDER BY setting_key"));

    /// <summary>A repeat-policy change is first previewed (number of affected students) and saved only after the
    /// Administrator confirms that number; usp_SetSystemSetting enforces the confirmation as well.</summary>
    [HttpPost] public async Task<IActionResult> Setting(string key, string? value, int? confirm)
    {
        if (key == "repeat_policy" && confirm is null && value != await Academic.SettingAsync(Db, "repeat_policy"))
        {
            try
            {
                var pv = await Db.QuerySingleAsync<PolicyPreviewRow>("dbo.usp_PreviewRepeatPolicyChange", new { actor_user_id = Actor, new_policy = value }, CommandType.StoredProcedure);
                if (pv is not null) { TempData["PolicyValue"] = value; TempData["PolicyAffected"] = pv.AffectedStudents; TempData["PolicyGraduates"] = pv.AffectedGraduates; }
            }
            catch (DbRuleException ex) { Fail(Describe(ex)); }
            return RedirectToAction(nameof(Settings));
        }
        return await Exec("dbo.usp_SetSystemSetting", new { actor_user_id = Actor, setting_key = key, setting_value = value ?? "", confirm_affected = confirm }, "Saved", nameof(Settings));
    }

    public async Task<IActionResult> Security(string? table, bool failedOnly = false) => View(new SecurityVm
    {
        Table = table, FailedOnly = failedOnly,
        Audit = await Db.ProcAsync<AuditRow>("dbo.usp_GetAuditLog", new { actor_user_id = Actor, table_name = string.IsNullOrWhiteSpace(table) ? null : table, top = 300 }),
        Logins = await Db.ProcAsync<LoginEventRow>("dbo.usp_GetLoginEvents", new { actor_user_id = Actor, top = 200, failed_only = failedOnly }),
    });
}
