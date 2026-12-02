namespace TranscriptWeb.Models;

public class LoginViewModel
{
    public string? Username { get; set; }
    public string? Password { get; set; }
    public string? ReturnUrl { get; set; }
}

public class ChangePasswordViewModel
{
    public string? Current { get; set; }
    public string? New { get; set; }
    public string? Confirm { get; set; }
}

public class StudentDashboardViewModel
{
    public StudentInfo Student { get; set; } = new();
    public CumulativeRow? Cumulative { get; set; }
    public List<SemesterStatRow> Semesters { get; set; } = [];
    public List<EnrollmentRow> Current { get; set; } = [];
    public List<AttendanceRow> Attendance { get; set; } = [];
    public decimal CompletedCredits { get; set; }
}

public class TranscriptViewModel
{
    public StudentInfo Student { get; set; } = new();
    public List<TranscriptRow> Courses { get; set; } = [];
    public List<SemesterStatRow> Semesters { get; set; } = [];
    public CumulativeRow? Cumulative { get; set; }
}

public class StatisticsViewModel
{
    public StudentInfo Student { get; set; } = new();
    public string Policy { get; set; } = "";
    public List<SemesterStatRow> GpaTrend { get; set; } = [];
    public List<SemesterStatRow> AverageTrend { get; set; } = [];
    public List<SemesterStatRow> Cumulative { get; set; } = [];
    public List<DifficultyRow> Difficulty { get; set; } = [];
    public List<VsClassRow> VsClass { get; set; } = [];
    public List<LetterRow> Letters { get; set; } = [];
}

public class AttendanceViewModel
{
    public StudentInfo Student { get; set; } = new();
    public List<AttendanceRow> Rows { get; set; } = [];
}

public class RegistrationViewModel
{
    public StudentInfo Student { get; set; } = new();
    public List<EnrollmentRow> Current { get; set; } = [];
    public List<OfferingRow> Offerings { get; set; } = [];
    public bool IsRegistrar { get; set; }
    /// <summary>The student themselves or a Registrar: the only actors the register/drop procedures accept.</summary>
    public bool CanRegister { get; set; }
}

public class TargetGpaViewModel
{
    public StudentInfo Student { get; set; } = new();
    public List<CourseRow> Completed { get; set; } = [];
    public string? Target { get; set; }
    public string? NewCredits { get; set; }
    public List<int> Repeat { get; set; } = [];
    public List<TargetGpaRow>? Result { get; set; }
    public string? Error { get; set; }
}

public class CourseCatalogViewModel
{
    public List<CourseRow> Courses { get; set; } = [];
    public int? StudentId { get; set; }
}

public class CourseDetailViewModel
{
    public CourseRow Course { get; set; } = new();
    public List<PrerequisiteRow> Chain { get; set; } = [];
    public List<OfferingRow> Offerings { get; set; } = [];
    public bool ShowPassed { get; set; }
}

public class OfferingDetailViewModel
{
    public OfferingRow Offering { get; set; } = new();
    public bool Assigned { get; set; }
    public List<AssessmentRow> Assessments { get; set; } = [];
    public List<RosterRow> Roster { get; set; } = [];
    public Dictionary<(int, int), decimal> Scores { get; set; } = [];
    public Dictionary<int, FinalGradeRow> Finals { get; set; } = [];
    public Dictionary<int, AttendanceRow> Attendance { get; set; } = [];
    public List<SessionRow> Sessions { get; set; } = [];
    public List<CorrectionRow> Requests { get; set; } = [];
    public decimal TotalWeight => Assessments.Sum(a => a.WeightPercent);
}

public class CorrectionsViewModel
{
    public List<CorrectionRow> Pending { get; set; } = [];
    public List<CorrectionRow> Decided { get; set; } = [];
    public int Me { get; set; }
}

public class GraduationViewModel
{
    public List<GraduationRow> Rows { get; set; } = [];
    public List<SemesterRef> Semesters { get; set; } = [];
}

public class AdminCoursesViewModel
{
    public List<CourseRow> Courses { get; set; } = [];
    public List<Ref> Departments { get; set; } = [];
}

public class AdminStudentsViewModel
{
    public List<StudentListRow> Students { get; set; } = [];
    public List<Ref> Programs { get; set; } = [];
    public List<SemesterRef> Semesters { get; set; } = [];
}

public class AdminOfferingsViewModel
{
    public List<OfferingRow> Offerings { get; set; } = [];
    public List<CourseRow> Courses { get; set; } = [];
    public List<SemesterRef> Semesters { get; set; } = [];
    public List<Ref> Schemes { get; set; } = [];
    public List<Ref> Instructors { get; set; } = [];
}
