namespace TranscriptWeb.Models;

public class LoginViewModel { public string? Username { get; set; } public string? Password { get; set; } public string? ReturnUrl { get; set; } }
public class ChangePasswordViewModel { public string? Current { get; set; } public string? New { get; set; } public string? Confirm { get; set; } }

public class StudentDashboardVm
{
    public StudentHeader Student { get; set; } = new();
    public List<SemesterStatRow> Semesters { get; set; } = [];
    public CumulativeRow? Cumulative { get; set; }
    public List<CgpaPoint> CgpaTrend { get; set; } = [];
    public List<LetterCount> Letters { get; set; } = [];
    public List<CurrentCourseRow> Courses { get; set; } = [];
    public List<CourseScoreRow> Scores { get; set; } = [];
    public List<SlotRow> Slots { get; set; } = [];
    public List<AttendanceSummaryRow> Attendance { get; set; } = [];
    public GraduationAudit? Graduation { get; set; }
    public List<NotificationRow> Notifications { get; set; } = [];
    public string? SemesterLabel { get; set; }
}
public class TranscriptVm
{
    public StudentHeader Student { get; set; } = new();
    public List<TranscriptRow> Courses { get; set; } = [];
    public List<SemesterStatRow> Semesters { get; set; } = [];
    public CumulativeRow? Cumulative { get; set; }
    public GraduationAudit? Graduation { get; set; }
    public bool Official { get; set; }
    public string? VerificationCode { get; set; }
    public DateTime? IssuedAt { get; set; }
}
public class PerformanceVm
{
    public StudentHeader Student { get; set; } = new();
    public List<SemesterStatRow> Semesters { get; set; } = [];
    public List<CgpaPoint> Cgpa { get; set; } = [];
    public List<DifficultyRow> Difficulty { get; set; } = [];
    public List<VsClassRow> VsClass { get; set; } = [];
    public List<LetterCount> Letters { get; set; } = [];
}
public class SimulatorVm
{
    public CumulativeRow? Cumulative { get; set; }
    public List<CurrentCourseRow> Courses { get; set; } = [];
    public List<GradeBand> Bands { get; set; } = [];
    public List<RepeatCandidate> Repeatable { get; set; } = [];
}
public class RepeatCandidate { public int CourseId { get; set; } public string CourseCode { get; set; } = ""; public decimal CreditsAtOffering { get; set; } public decimal GradePoint { get; set; } public string LetterGrade { get; set; } = ""; }
public class RegistrationVm
{
    public List<CatalogRow> Catalog { get; set; } = [];
    public List<RegRequestRow> Requests { get; set; } = [];
    public decimal MaxCredits { get; set; }
    public bool RequiresApproval { get; set; }
}
public class GraduationVm { public GraduationAudit? Audit { get; set; } public List<CurriculumRow> Curriculum { get; set; } = []; }
public class AttendanceVm { public List<AttendanceSummaryRow> Summary { get; set; } = []; public List<AttendanceSessionRow> Sessions { get; set; } = []; }
public class ExamsVm { public List<CourseScoreRow> Items { get; set; } = []; public List<CurrentCourseRow> Courses { get; set; } = []; }

public class InstructorHomeVm { public List<InstructorOfferingRow> Offerings { get; set; } = []; public List<CorrectionRow> Corrections { get; set; } = []; public int CurrentSemesterId { get; set; } }
public class CourseVm
{
    public OfferingHead Head { get; set; } = new();
    public List<AssessmentRow> Assessments { get; set; } = [];
    public List<RosterRow> Roster { get; set; } = [];
    public List<ScoreCell> Scores { get; set; } = [];
    public List<SessionRow> Sessions { get; set; } = [];
    public List<SessionMark> Marks { get; set; } = [];
    public List<CorrectionRow> Corrections { get; set; } = [];
    public string Tab { get; set; } = "gradebook";
    public int? SessionId { get; set; }
    public decimal? Score(int enrollmentId, int assessmentId) => Scores.FirstOrDefault(s => s.EnrollmentId == enrollmentId && s.AssessmentId == assessmentId)?.Score;
    /// <summary>Weighted percentage over the assessments graded so far (null if none).</summary>
    public decimal? Standing(int enrollmentId)
    {
        decimal w = 0, sum = 0;
        foreach (var a in Assessments)
            if (Score(enrollmentId, a.AssessmentId) is decimal s) { w += a.WeightPercent; sum += s / a.MaxScore * a.WeightPercent; }
        return w == 0 ? null : Math.Round(sum / w * 100, 1);
    }
}

public class RegistrarHomeVm { public RegistrarOverview Overview { get; set; } = new(); public List<LabelCount> Statuses { get; set; } = []; public List<DayCount> Requests { get; set; } = []; public List<RegQueueRow> Queue { get; set; } = []; public List<CorrectionRow> Corrections { get; set; } = []; }
public class StudentRecordVm
{
    public StudentHeader Student { get; set; } = new();
    public TranscriptVm Transcript { get; set; } = new();
    public List<EnrollmentRow> Enrollments { get; set; } = [];
    public GraduationAudit? Audit { get; set; }
    public List<Option> OpenOfferings { get; set; } = [];
    public List<TranscriptRequestRow> TranscriptRequests { get; set; } = [];
}
public class StudentCreateVm { public List<Option> Programs { get; set; } = []; public List<Option> Semesters { get; set; } = []; }

public class AdminHomeVm
{
    public UniversityKpi Kpi { get; set; } = new();
    public List<ProgramStatRow> Programs { get; set; } = [];
    public List<SemesterTrendRow> Trend { get; set; } = [];
    public List<DeptPassRow> Departments { get; set; } = [];
    public List<LetterCount> Letters { get; set; } = [];
    public List<RoleCount> Roles { get; set; } = [];
    public List<LoginDay> Logins { get; set; } = [];
}
public class StructureVm { public List<FacultyRow> Faculties { get; set; } = []; public List<DepartmentRow> Departments { get; set; } = []; public List<ProgramRow> Programs { get; set; } = []; public List<CourseRow> Courses { get; set; } = []; }
public class ProgramVm { public ProgramRow Program { get; set; } = new(); public List<CurriculumRow> Curriculum { get; set; } = []; public List<Option> Courses { get; set; } = []; }
public class TermsVm { public List<SemesterRow> Semesters { get; set; } = []; public List<Option> Years { get; set; } = []; public int CurrentSetting { get; set; } public int RegistrationSetting { get; set; } public int EffectiveCurrent { get; set; } }
public class OfferingsVm
{
    public int SemesterId { get; set; } public List<Option> Semesters { get; set; } = []; public List<AdminOfferingRow> Offerings { get; set; } = [];
    public List<SlotAdminRow> Slots { get; set; } = []; public List<Option> Courses { get; set; } = []; public List<Option> Instructors { get; set; } = []; public List<Option> Schemes { get; set; } = [];
}
public class SecurityVm { public List<AuditRow> Audit { get; set; } = []; public List<LoginEventRow> Logins { get; set; } = []; public string? Table { get; set; } public bool FailedOnly { get; set; } }
