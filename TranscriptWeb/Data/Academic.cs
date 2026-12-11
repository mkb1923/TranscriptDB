using Dapper;
using TranscriptWeb.Models;

namespace TranscriptWeb.Data;

/// <summary>Read helpers shared by the Student and Registrar areas. Authorization is enforced by the procedures
/// (fn_CanViewStudent); plain SELECTs here only touch tables granted to app_service and are always filtered by an id
/// the caller has already been authorized for.</summary>
public static class Academic
{
    private const string HeaderSql = """
        SELECT s.student_id, s.user_id, s.student_number, s.first_name, s.last_name, s.academic_status, s.date_of_birth,
               p.program_code, p.program_name, p.required_credits, d.department_name, f.faculty_name,
               CONCAT(y.year_label, ' ', sm.term_name) AS admission_term
        FROM dbo.Students s JOIN dbo.Programs p ON p.program_id = s.program_id JOIN dbo.Departments d ON d.department_id = p.department_id
        LEFT JOIN dbo.Faculties f ON f.faculty_id = d.faculty_id
        JOIN dbo.Semesters sm ON sm.semester_id = s.admission_semester_id JOIN dbo.Academic_Years y ON y.academic_year_id = sm.academic_year_id
        WHERE s.student_id = @id
        """;

    public static Task<StudentHeader?> HeaderAsync(Db db, int studentId) => db.QuerySingleAsync<StudentHeader>(HeaderSql, new { id = studentId });

    public static Task<GraduationAudit?> AuditAsync(Db db, int studentId) =>
        db.QuerySingleAsync<GraduationAudit>("SELECT * FROM dbo.vw_GraduationAudit WHERE student_id = @id", new { id = studentId });

    public static async Task<TranscriptVm> TranscriptAsync(Db db, int actor, int studentId)
    {
        var vm = new TranscriptVm { Student = await HeaderAsync(db, studentId) ?? new() };
        await db.MultiAsync("dbo.usp_GetTranscript", new { actor_user_id = actor, student_id = studentId }, async g =>
        {
            vm.Courses = (await g.ReadAsync<TranscriptRow>()).AsList();
            vm.Semesters = (await g.ReadAsync<SemesterStatRow>()).AsList();
            vm.Cumulative = await g.ReadFirstOrDefaultAsync<CumulativeRow>();
            return 0;
        });
        vm.Graduation = await AuditAsync(db, studentId);
        return vm;
    }

    private static readonly System.Text.Json.JsonSerializerOptions SnapshotJson = new() { PropertyNamingPolicy = System.Text.Json.JsonNamingPolicy.SnakeCaseLower };
    private sealed class OfficialRow { public int RequestId { get; set; } public string VerificationCode { get; set; } = ""; public DateTime DecidedAt { get; set; } public string SnapshotJson { get; set; } = ""; }

    /// <summary>Official transcript of an issued request, rendered ONLY from the content frozen at issuance
    /// (dbo.usp_GetOfficialTranscript authorizes: Registrar or the owning student). Returns null when not found.</summary>
    public static async Task<TranscriptVm?> OfficialTranscriptAsync(Db db, int actor, int requestId)
    {
        var row = await db.QuerySingleAsync<OfficialRow>("dbo.usp_GetOfficialTranscript", new { actor_user_id = actor, request_id = requestId }, System.Data.CommandType.StoredProcedure);
        if (row is null) return null;
        var vm = System.Text.Json.JsonSerializer.Deserialize<TranscriptVm>(row.SnapshotJson, SnapshotJson) ?? throw new InvalidOperationException("Empty transcript snapshot.");
        vm.Official = true; vm.VerificationCode = row.VerificationCode; vm.IssuedAt = row.DecidedAt;
        return vm;
    }

    public static Task<string?> SemesterLabelAsync(Db db, int? semesterId) => db.QuerySingleAsync<string>("""
        SELECT CONCAT(y.year_label, ' ', s.term_name) FROM dbo.Semesters s JOIN dbo.Academic_Years y ON y.academic_year_id = s.academic_year_id
        WHERE s.semester_id = ISNULL(@id, dbo.fn_CurrentSemesterId())
        """, new { id = semesterId });

    public static Task<int> CurrentSemesterAsync(Db db) => db.QuerySingleAsync<int>("SELECT ISNULL(dbo.fn_CurrentSemesterId(), 0)")!;

    public static Task<string?> SettingAsync(Db db, string key) =>
        db.QuerySingleAsync<string>("SELECT setting_value FROM dbo.System_Settings WHERE setting_key = @key", new { key });

    public static Task<List<GradeBand>> BandsForStudentAsync(Db db, int studentId) => db.QueryAsync<GradeBand>("""
        SELECT g.letter_grade, g.min_score, g.max_score, g.grade_point, g.is_passing FROM dbo.Grade_Scales g
        WHERE g.grading_scheme_id = COALESCE(
            (SELECT TOP 1 o.grading_scheme_id FROM dbo.Enrollments e JOIN dbo.Course_Offerings o ON o.offering_id = e.offering_id
             WHERE e.student_id = @id AND e.enrollment_status = 'Registered'),
            (SELECT TOP 1 grading_scheme_id FROM dbo.Grading_Schemes WHERE scheme_status = 'Published' ORDER BY grading_scheme_id))
        ORDER BY g.grade_point DESC
        """, new { id = studentId });
}
