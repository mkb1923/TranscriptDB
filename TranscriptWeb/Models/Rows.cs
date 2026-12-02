namespace TranscriptWeb.Models;

// Row types for Dapper. Column names in SQL are snake_case; Program.cs enables MatchNamesWithUnderscores.

public class LoginInfo
{
    public int UserId { get; set; }
    public string Username { get; set; } = "";
    public byte[]? PasswordHash { get; set; }
    public string AccountStatus { get; set; } = "";
    public string? Roles { get; set; }
    public int? StudentId { get; set; }
    public int? InstructorId { get; set; }
}

public class StudentInfo
{
    public int StudentId { get; set; }
    public int UserId { get; set; }
    public string StudentNumber { get; set; } = "";
    public string FirstName { get; set; } = "";
    public string LastName { get; set; } = "";
    public string AcademicStatus { get; set; } = "";
    public string ProgramCode { get; set; } = "";
    public string? ProgramName { get; set; }
    public decimal RequiredCredits { get; set; }
    public string FullName => $"{FirstName} {LastName}";
}

public class TranscriptRow
{
    public string YearLabel { get; set; } = "";
    public string TermName { get; set; } = "";
    public string CourseCode { get; set; } = "";
    public string CourseName { get; set; } = "";
    public decimal CreditsAtOffering { get; set; }
    public string EnrollmentStatus { get; set; } = "";
    public long AttemptNumber { get; set; }
    public decimal? FinalScore { get; set; }
    public string? LetterGrade { get; set; }
    public decimal? GradePoint { get; set; }
}

/// <summary>Used for vw_SemesterStats-based result sets of usp_GetTranscript / usp_GetStudentStatistics.</summary>
public class SemesterStatRow
{
    public string YearLabel { get; set; } = "";
    public string TermName { get; set; } = "";
    public decimal? Credits { get; set; }
    public decimal? SemesterAverage { get; set; }
    public decimal? SemesterGpa { get; set; }
    public decimal? CountedCredits { get; set; }
    public decimal? CumulativeGpa { get; set; }
    public string? Policy { get; set; }
}

public class CumulativeRow
{
    public string RepeatPolicy { get; set; } = "";
    public decimal CountedCredits { get; set; }
    public decimal QualityPoints { get; set; }
    public decimal? CumulativeGpa { get; set; }
}

public class DifficultyRow { public string Difficulty { get; set; } = ""; public int OfferingsTaken { get; set; } }
public class LetterRow { public string LetterGrade { get; set; } = ""; public int Attempts { get; set; } }

public class VsClassRow
{
    public string CourseCode { get; set; } = "";
    public string YearLabel { get; set; } = "";
    public string TermName { get; set; } = "";
    public decimal MyScore { get; set; }
    public decimal? ClassAverage { get; set; }
    public int GradedStudents { get; set; }
}

public class AttendanceRow
{
    public int EnrollmentId { get; set; }
    public string CourseCode { get; set; } = "";
    public string SectionCode { get; set; } = "";
    public int MaxAllowedAbsences { get; set; }
    public int UsedAbsences { get; set; }
    public int RemainingAbsences { get; set; }
    public int RecordedSessions { get; set; }
    public int ExpectedSessions { get; set; }
    public int IsIncomplete { get; set; }
    public int LimitExceeded { get; set; }
}

public class TargetGpaRow
{
    public string RepeatPolicy { get; set; } = "";
    public decimal? CountedCredits { get; set; }
    public decimal? QualityPoints { get; set; }
    public string Scenario { get; set; } = "";
    public decimal? IncomingCredits { get; set; }
    public decimal? RequiredIncomingGpa { get; set; }
    public string Feasibility { get; set; } = "";
}

public class EnrollmentRow
{
    public int EnrollmentId { get; set; }
    public int OfferingId { get; set; }
    public string CourseCode { get; set; } = "";
    public string CourseName { get; set; } = "";
    public string SectionCode { get; set; } = "";
    public string YearLabel { get; set; } = "";
    public string TermName { get; set; } = "";
    public decimal CreditsAtOffering { get; set; }
    public string EnrollmentStatus { get; set; } = "";
    public DateTime EnrolledAt { get; set; }
    public DateTime RegistrationClosesAt { get; set; }
}

public class OfferingRow
{
    public int OfferingId { get; set; }
    public int CourseId { get; set; }
    public string CourseCode { get; set; } = "";
    public string CourseName { get; set; } = "";
    public string SectionCode { get; set; } = "";
    public string YearLabel { get; set; } = "";
    public string TermName { get; set; } = "";
    public DateTime StartDate { get; set; }
    public DateTime EndDate { get; set; }
    public string OfferingStatus { get; set; } = "";
    public decimal CreditsAtOffering { get; set; }
    public int? Capacity { get; set; }
    public DateTime RegistrationOpensAt { get; set; }
    public DateTime RegistrationClosesAt { get; set; }
    public int Enrolled { get; set; }
    public int Registered { get; set; }
    public int WindowOpen { get; set; }
    public int Eligible { get; set; }
    public int Passed { get; set; }
    public string? Prerequisites { get; set; }
    public string? Instructors { get; set; }
    public int? GradedStudents { get; set; }
    public decimal? ClassAverage { get; set; }
    public string? Difficulty { get; set; }
    public bool Assigned { get; set; }
    public string? SchemeName { get; set; }
    public int? VersionNumber { get; set; }
}

public class CourseRow
{
    public int CourseId { get; set; }
    public int DepartmentId { get; set; }
    public string DepartmentCode { get; set; } = "";
    public string CourseCode { get; set; } = "";
    public string CourseName { get; set; } = "";
    public decimal Credits { get; set; }
    public bool IsActive { get; set; }
    public string? Prerequisites { get; set; }
    public int Passed { get; set; }
}

public class PrerequisiteRow
{
    public int CourseId { get; set; }
    public string CourseCode { get; set; } = "";
    public string CourseName { get; set; } = "";
    public int Depth { get; set; }
    public int Passed { get; set; }
}

public class AssessmentRow
{
    public int AssessmentId { get; set; }
    public string AssessmentName { get; set; } = "";
    public string AssessmentType { get; set; } = "";
    public decimal WeightPercent { get; set; }
    public decimal MaxScore { get; set; }
    public DateTime? AssessmentDate { get; set; }
}

public class RosterRow
{
    public int EnrollmentId { get; set; }
    public int StudentId { get; set; }
    public string StudentNumber { get; set; } = "";
    public string FirstName { get; set; } = "";
    public string LastName { get; set; } = "";
    public string EnrollmentStatus { get; set; } = "";
}

public class ScoreRow { public int EnrollmentId { get; set; } public int AssessmentId { get; set; } public decimal Score { get; set; } }

public class FinalGradeRow
{
    public int EnrollmentId { get; set; }
    public decimal FinalScore { get; set; }
    public string LetterGrade { get; set; } = "";
    public decimal GradePoint { get; set; }
}

public class SessionRow
{
    public int SessionId { get; set; }
    public DateTime SessionDate { get; set; }
    public TimeSpan StartTime { get; set; }
    public TimeSpan EndTime { get; set; }
    public string? SessionTopic { get; set; }
}

public class CorrectionRow
{
    public int RequestId { get; set; }
    public string RequestType { get; set; } = "";
    public string RequestStatus { get; set; } = "";
    public string RequestReason { get; set; } = "";
    public DateTime RequestedAt { get; set; }
    public DateTime? DecidedAt { get; set; }
    public string? DecisionNote { get; set; }
    public decimal? ProposedScore { get; set; }
    public decimal? ProposedFinalScore { get; set; }
    public int RequestedByUserId { get; set; }
    public int EnrollmentId { get; set; }
    public int OfferingId { get; set; }
    public string? AssessmentName { get; set; }
    public decimal? MaxScore { get; set; }
    public decimal? CurrentScore { get; set; }
    public decimal? CurrentFinalScore { get; set; }
    public string? CurrentLetter { get; set; }
    public string StudentNumber { get; set; } = "";
    public string FirstName { get; set; } = "";
    public string LastName { get; set; } = "";
    public string CourseCode { get; set; } = "";
    public string SectionCode { get; set; } = "";
    public string YearLabel { get; set; } = "";
    public string TermName { get; set; } = "";
    public string? RequestedByName { get; set; }
    public decimal? Proposed => RequestType == "Score" ? ProposedScore : ProposedFinalScore;
}

public class GraduationRow
{
    public int StudentId { get; set; }
    public string StudentNumber { get; set; } = "";
    public string FirstName { get; set; } = "";
    public string LastName { get; set; } = "";
    public string AcademicStatus { get; set; } = "";
    public string ProgramCode { get; set; } = "";
    public decimal RequiredCredits { get; set; }
    public decimal CompletedCredits { get; set; }
    public decimal? CumulativeGpa { get; set; }
    public int InProgressEnrollments { get; set; }
}

public class SemesterRef
{
    public int SemesterId { get; set; }
    public string YearLabel { get; set; } = "";
    public string TermName { get; set; } = "";
    public bool IsActive { get; set; }
    public string Label => $"{YearLabel} {TermName}";
}

public class SettingRow
{
    public string SettingKey { get; set; } = "";
    public string SettingValue { get; set; } = "";
    public string ValueType { get; set; } = "";
    public string? Description { get; set; }
    public DateTime UpdatedAt { get; set; }
}

public class Ref { public int Id { get; set; } public string Code { get; set; } = ""; public string Name { get; set; } = ""; }

public class StudentListRow
{
    public int StudentId { get; set; }
    public string StudentNumber { get; set; } = "";
    public string FirstName { get; set; } = "";
    public string LastName { get; set; } = "";
    public string AcademicStatus { get; set; } = "";
    public string ProgramCode { get; set; } = "";
}
