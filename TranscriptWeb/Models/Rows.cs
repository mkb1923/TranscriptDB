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


// ---------------- shared academic rows ----------------
public class StudentHeader
{
    public int StudentId { get; set; } public int UserId { get; set; } public string StudentNumber { get; set; } = "";
    public string FirstName { get; set; } = ""; public string LastName { get; set; } = ""; public string AcademicStatus { get; set; } = "";
    public string ProgramCode { get; set; } = ""; public string ProgramName { get; set; } = ""; public decimal RequiredCredits { get; set; }
    public string? DepartmentName { get; set; } public string? FacultyName { get; set; } public string? AdmissionTerm { get; set; }
    public DateTime? DateOfBirth { get; set; } public string? Email { get; set; } public string? Username { get; set; }
    public string FullName => $"{FirstName} {LastName}";
}
public class TranscriptRow
{
    public string YearLabel { get; set; } = ""; public string TermName { get; set; } = ""; public string CourseCode { get; set; } = "";
    public string CourseName { get; set; } = ""; public decimal CreditsAtOffering { get; set; } public string EnrollmentStatus { get; set; } = "";
    public long AttemptNumber { get; set; } public decimal? FinalScore { get; set; } public string? LetterGrade { get; set; }
    public decimal? GradePoint { get; set; } public DateTime SemesterStart { get; set; }
}
public class SemesterStatRow
{
    public string YearLabel { get; set; } = ""; public string TermName { get; set; } = ""; public decimal Credits { get; set; }
    public decimal? SemesterAverage { get; set; } public decimal? SemesterGpa { get; set; }
}
public class CumulativeRow { public string RepeatPolicy { get; set; } = ""; public decimal CountedCredits { get; set; } public decimal QualityPoints { get; set; } public decimal? CumulativeGpa { get; set; } }
public class CgpaPoint { public string YearLabel { get; set; } = ""; public string TermName { get; set; } = ""; public decimal CountedCredits { get; set; } public decimal? CumulativeGpa { get; set; } }
public class DifficultyRow { public string Difficulty { get; set; } = ""; public int OfferingsTaken { get; set; } }
public class VsClassRow { public string CourseCode { get; set; } = ""; public string YearLabel { get; set; } = ""; public string TermName { get; set; } = ""; public decimal MyScore { get; set; } public decimal ClassAverage { get; set; } public int GradedStudents { get; set; } }
public class LetterCount { public string LetterGrade { get; set; } = ""; public int Attempts { get; set; } public decimal GradePoint { get; set; } }
public class PolicyPreviewRow { public string CurrentPolicy { get; set; } = ""; public string NewPolicy { get; set; } = ""; public int AffectedStudents { get; set; } public int AffectedGraduates { get; set; } }
public class GradeBand { public string LetterGrade { get; set; } = ""; public decimal MinScore { get; set; } public decimal MaxScore { get; set; } public decimal GradePoint { get; set; } public bool IsPassing { get; set; } }

public class CurrentCourseRow
{
    public int EnrollmentId { get; set; } public int OfferingId { get; set; } public string CourseCode { get; set; } = ""; public string CourseName { get; set; } = "";
    public string SectionCode { get; set; } = ""; public decimal CreditsAtOffering { get; set; } public string EnrollmentStatus { get; set; } = "";
    public DateTime RegistrationClosesAt { get; set; } public string? Instructors { get; set; }
}
public class CourseScoreRow
{
    public int EnrollmentId { get; set; } public string CourseCode { get; set; } = ""; public int AssessmentId { get; set; } public string AssessmentName { get; set; } = "";
    public string AssessmentType { get; set; } = ""; public decimal WeightPercent { get; set; } public decimal MaxScore { get; set; } public decimal? Score { get; set; }
    public DateTime? ExamDate { get; set; } public string? StartTime { get; set; } public string? EndTime { get; set; } public string? Room { get; set; }
}
public class SlotRow { public string CourseCode { get; set; } = ""; public string CourseName { get; set; } = ""; public string SectionCode { get; set; } = ""; public int DayOfWeek { get; set; } public string StartTime { get; set; } = ""; public string EndTime { get; set; } = ""; public string Room { get; set; } = ""; }
public class AttendanceSummaryRow
{
    public string CourseCode { get; set; } = ""; public string CourseName { get; set; } = ""; public int MaxAllowedAbsences { get; set; } public int UsedAbsences { get; set; }
    public int RemainingAbsences { get; set; } public int RecordedSessions { get; set; } public int ExpectedSessions { get; set; } public bool LimitExceeded { get; set; } public int EnrollmentId { get; set; }
}
public class AttendanceSessionRow { public int EnrollmentId { get; set; } public DateTime SessionDate { get; set; } public string StartTime { get; set; } = ""; public string? SessionTopic { get; set; } public string? AttendanceStatus { get; set; } }
public class GraduationAudit
{
    public int StudentId { get; set; } public string StudentNumber { get; set; } = ""; public string FirstName { get; set; } = ""; public string LastName { get; set; } = "";
    public string AcademicStatus { get; set; } = ""; public string ProgramCode { get; set; } = ""; public string ProgramName { get; set; } = "";
    public decimal RequiredCredits { get; set; } public decimal CompletedCredits { get; set; } public decimal? CumulativeGpa { get; set; }
    public int InProgressEnrollments { get; set; } public decimal MinGpa { get; set; } public int MissingRequired { get; set; } public bool MeetsRequirements { get; set; }
}
public class CurriculumRow
{
    public int PlanSemester { get; set; } public string CourseCategory { get; set; } = ""; public int CourseId { get; set; } public string CourseCode { get; set; } = "";
    public string CourseName { get; set; } = ""; public decimal Credits { get; set; } public string Progress { get; set; } = ""; public string? LastLetter { get; set; }
}
public class NotificationRow { public long NotificationId { get; set; } public string Category { get; set; } = ""; public string MessageKey { get; set; } = ""; public string? Arg1 { get; set; } public string? Arg2 { get; set; } public DateTime CreatedAt { get; set; } public DateTime? ReadAt { get; set; } }
public class CatalogRow
{ public decimal? LocalCredits { get; set; } public decimal? Ects { get; set; }
    public int OfferingId { get; set; } public int SemesterId { get; set; } public string YearLabel { get; set; } = ""; public string TermName { get; set; } = ""; public int CourseId { get; set; }
    public string CourseCode { get; set; } = ""; public string CourseName { get; set; } = ""; public string SectionCode { get; set; } = ""; public decimal CreditsAtOffering { get; set; }
    public int? Capacity { get; set; } public DateTime RegistrationOpensAt { get; set; } public DateTime RegistrationClosesAt { get; set; } public int SeatsTaken { get; set; }
    public int? PlanSemester { get; set; } public string? CourseCategory { get; set; } public string? Instructors { get; set; } public string? Slots { get; set; }
    public string? MissingPrereqs { get; set; } public bool AlreadyPassed { get; set; } public string? MyEnrollment { get; set; } public int? MyEnrollmentId { get; set; } public int? PendingRequestId { get; set; }
}
public class RegRequestRow
{
    public int RequestId { get; set; } public string RequestStatus { get; set; } = ""; public DateTime RequestedAt { get; set; } public DateTime? DecidedAt { get; set; } public string? DecisionNote { get; set; }
    public int OfferingId { get; set; } public string CourseCode { get; set; } = ""; public string CourseName { get; set; } = ""; public string SectionCode { get; set; } = "";
    public decimal CreditsAtOffering { get; set; } public string YearLabel { get; set; } = ""; public string TermName { get; set; } = "";
}
public class RegQueueRow
{
    public int RequestId { get; set; } public DateTime RequestedAt { get; set; } public int StudentId { get; set; } public string StudentNumber { get; set; } = ""; public string FirstName { get; set; } = "";
    public string LastName { get; set; } = ""; public string ProgramCode { get; set; } = ""; public string CourseCode { get; set; } = ""; public string CourseName { get; set; } = "";
    public string SectionCode { get; set; } = ""; public decimal CreditsAtOffering { get; set; } public int? Capacity { get; set; } public string YearLabel { get; set; } = "";
    public string TermName { get; set; } = ""; public int SeatsTaken { get; set; } public string? Conflicts { get; set; }
}
public class TranscriptRequestRow
{
    public int RequestId { get; set; } public int StudentId { get; set; } public string StudentNumber { get; set; } = ""; public string FirstName { get; set; } = ""; public string LastName { get; set; } = "";
    public string ProgramCode { get; set; } = ""; public string Purpose { get; set; } = ""; public string RequestStatus { get; set; } = ""; public DateTime RequestedAt { get; set; }
    public DateTime? DecidedAt { get; set; } public string? DecisionNote { get; set; } public string? VerificationCode { get; set; } public decimal? CgpaSnapshot { get; set; } public decimal? CreditsSnapshot { get; set; }
}
public class VerifyRow { public int RequestId { get; set; } public string StudentNumber { get; set; } = ""; public string FirstName { get; set; } = ""; public string LastName { get; set; } = ""; public string ProgramName { get; set; } = ""; public DateTime IssuedAt { get; set; } public decimal? CgpaSnapshot { get; set; } public decimal? CreditsSnapshot { get; set; } public string AcademicStatus { get; set; } = ""; }
public class TargetGpaRow { public string RepeatPolicy { get; set; } = ""; public decimal CountedCredits { get; set; } public decimal QualityPoints { get; set; } public string Scenario { get; set; } = ""; public decimal IncomingCredits { get; set; } public decimal? RequiredIncomingGpa { get; set; } public string Feasibility { get; set; } = ""; }

// ---------------- instructor ----------------
public class InstructorOfferingRow
{
    public int OfferingId { get; set; } public int SemesterId { get; set; } public string YearLabel { get; set; } = ""; public string TermName { get; set; } = ""; public DateTime SemesterStart { get; set; }
    public string CourseCode { get; set; } = ""; public string CourseName { get; set; } = ""; public string SectionCode { get; set; } = ""; public decimal CreditsAtOffering { get; set; }
    public int? Capacity { get; set; } public string OfferingStatus { get; set; } = ""; public string TeachingRole { get; set; } = ""; public int Students { get; set; } public int Registered { get; set; }
    public decimal WeightDefined { get; set; } public decimal? ClassAverage { get; set; } public int PendingCorrections { get; set; } public string? Slots { get; set; }
}
public class OfferingHead
{
    public int OfferingId { get; set; } public int SemesterId { get; set; } public string CourseCode { get; set; } = ""; public string CourseName { get; set; } = ""; public string SectionCode { get; set; } = "";
    public decimal CreditsAtOffering { get; set; } public int? Capacity { get; set; } public string OfferingStatus { get; set; } = ""; public string YearLabel { get; set; } = ""; public string TermName { get; set; } = "";
    public DateTime StartDate { get; set; } public DateTime EndDate { get; set; } public int? MaxAllowedAbsences { get; set; } public bool? ExcusedCountsAsAbsence { get; set; } public string SchemeName { get; set; } = "";
}
public class AssessmentRow
{
    public int AssessmentId { get; set; } public string AssessmentName { get; set; } = ""; public string AssessmentType { get; set; } = ""; public decimal WeightPercent { get; set; } public decimal MaxScore { get; set; }
    public DateTime? AssessmentDate { get; set; } public DateTime? ExamDate { get; set; } public string? StartTime { get; set; } public string? EndTime { get; set; } public string? Room { get; set; } public int Graded { get; set; }
}
public class RosterRow
{
    public int EnrollmentId { get; set; } public int StudentId { get; set; } public string StudentNumber { get; set; } = ""; public string FirstName { get; set; } = ""; public string LastName { get; set; } = "";
    public string EnrollmentStatus { get; set; } = ""; public decimal? FinalScore { get; set; } public string? LetterGrade { get; set; } public int? UsedAbsences { get; set; }
    public int? RemainingAbsences { get; set; } public bool? LimitExceeded { get; set; } public int PendingCorrections { get; set; }
}
public class ScoreCell { public int EnrollmentId { get; set; } public int AssessmentId { get; set; } public decimal Score { get; set; } }
public class SessionRow { public int SessionId { get; set; } public DateTime SessionDate { get; set; } public string StartTime { get; set; } = ""; public string EndTime { get; set; } = ""; public string? SessionTopic { get; set; } public int Present { get; set; } public int Late { get; set; } public int Absent { get; set; } public int Excused { get; set; } public int Recorded { get; set; } }
public class SessionMark { public int SessionId { get; set; } public int EnrollmentId { get; set; } public string AttendanceStatus { get; set; } = ""; }
public class CorrectionRow
{
    public int RequestId { get; set; } public string RequestType { get; set; } = ""; public string RequestStatus { get; set; } = ""; public string RequestReason { get; set; } = ""; public DateTime RequestedAt { get; set; }
    public DateTime? DecidedAt { get; set; } public string? DecisionNote { get; set; } public decimal? ProposedScore { get; set; } public decimal? ProposedFinalScore { get; set; } public decimal? CurrentScore { get; set; }
    public string? AssessmentName { get; set; } public decimal? MaxScore { get; set; } public decimal? CurrentFinalScore { get; set; } public string CourseCode { get; set; } = ""; public string SectionCode { get; set; } = "";
    public string YearLabel { get; set; } = ""; public string TermName { get; set; } = ""; public string StudentNumber { get; set; } = ""; public string FirstName { get; set; } = ""; public string LastName { get; set; } = "";
    public string? RequestedBy { get; set; } public string? DecidedBy { get; set; } public bool IsMine { get; set; }
}
public class FinalizeFailure { public int EnrollmentId { get; set; } public string ErrorMessage { get; set; } = ""; }

// ---------------- registrar / admin ----------------
public class RegistrarOverview { public int PendingRegistrations { get; set; } public int PendingCorrections { get; set; } public int PendingTranscripts { get; set; } public int GraduationCandidates { get; set; } public int ActiveStudents { get; set; } public int AttendanceViolations { get; set; } }
public class LabelCount { public string Label { get; set; } = ""; public int Value { get; set; } }
public class DayCount { public DateTime Day { get; set; } public int Requests { get; set; } }
public class StudentListRow { public int StudentId { get; set; } public string StudentNumber { get; set; } = ""; public string FirstName { get; set; } = ""; public string LastName { get; set; } = ""; public string AcademicStatus { get; set; } = ""; public string ProgramCode { get; set; } = ""; public decimal? CumulativeGpa { get; set; } public decimal CompletedCredits { get; set; } public string? AdmissionTerm { get; set; } }
public class EnrollmentRow { public int EnrollmentId { get; set; } public int OfferingId { get; set; } public string CourseCode { get; set; } = ""; public string CourseName { get; set; } = ""; public string SectionCode { get; set; } = ""; public string YearLabel { get; set; } = ""; public string TermName { get; set; } = ""; public decimal CreditsAtOffering { get; set; } public string EnrollmentStatus { get; set; } = ""; public string OfferingStatus { get; set; } = ""; }
public class UniversityKpi
{
    public int ActiveStudents { get; set; } public int Graduates { get; set; } public int Instructors { get; set; } public int ActiveCourses { get; set; } public int CurrentOfferings { get; set; }
    public int CurrentEnrollments { get; set; } public int ActiveUsers { get; set; } public int Faculties { get; set; } public int Programs { get; set; } public decimal? AvgCgpa { get; set; } public string? CurrentSemester { get; set; }
}
public class ProgramStatRow { public string FacultyName { get; set; } = ""; public string DepartmentName { get; set; } = ""; public string ProgramCode { get; set; } = ""; public string ProgramName { get; set; } = ""; public int Active { get; set; } public int Graduated { get; set; } public int Other { get; set; } }
public class SemesterTrendRow { public int SemesterId { get; set; } public string YearLabel { get; set; } = ""; public string TermName { get; set; } = ""; public DateTime StartDate { get; set; } public int Enrollments { get; set; } public decimal? AvgGpa { get; set; } }
public class DeptPassRow { public string DepartmentCode { get; set; } = ""; public string DepartmentName { get; set; } = ""; public int Attempts { get; set; } public int Passed { get; set; } public decimal? PassRate { get; set; } public decimal? AvgScore { get; set; } }
public class RoleCount { public string RoleName { get; set; } = ""; public int Users { get; set; } }
public class LoginDay { public DateTime Day { get; set; } public int Ok { get; set; } public int Failed { get; set; } }
public class UserRow
{
    public int UserId { get; set; } public string Username { get; set; } = ""; public string Email { get; set; } = ""; public string AccountStatus { get; set; } = ""; public DateTime CreatedAt { get; set; }
    public DateTime? LastLoginAt { get; set; } public int FailedLoginCount { get; set; } public DateTime? LockedUntil { get; set; } public string? Roles { get; set; } public string? DisplayName { get; set; } public bool NeedsPassword { get; set; }
}
public class LoginEventRow { public long EventId { get; set; } public DateTime EventTime { get; set; } public string Username { get; set; } = ""; public int? UserId { get; set; } public bool Succeeded { get; set; } public string? ClientIp { get; set; } public string Outcome { get; set; } = ""; }
public class AuditRow { public long AuditId { get; set; } public DateTime EventTime { get; set; } public string TableName { get; set; } = ""; public string Operation { get; set; } = ""; public string RowKey { get; set; } = ""; public int? ActorUserId { get; set; } public string? ActorUsername { get; set; } public string DbLogin { get; set; } = ""; public string DbUser { get; set; } = ""; public string? OldValues { get; set; } public string? NewValues { get; set; } }
public class SettingRow { public string SettingKey { get; set; } = ""; public string SettingValue { get; set; } = ""; public string ValueType { get; set; } = ""; public string? Description { get; set; } public DateTime UpdatedAt { get; set; } }
public class Option { public int Id { get; set; } public string Text { get; set; } = ""; }
public class FacultyRow { public int FacultyId { get; set; } public string FacultyCode { get; set; } = ""; public string FacultyName { get; set; } = ""; public int Departments { get; set; } }
public class DepartmentRow { public int DepartmentId { get; set; } public string DepartmentCode { get; set; } = ""; public string DepartmentName { get; set; } = ""; public int? FacultyId { get; set; } public string? FacultyName { get; set; } public int Programs { get; set; } public int Courses { get; set; } public int Instructors { get; set; } }
public class ProgramRow { public int ProgramId { get; set; } public string ProgramCode { get; set; } = ""; public string ProgramName { get; set; } = ""; public string DegreeLevel { get; set; } = ""; public decimal RequiredCredits { get; set; } public string DepartmentCode { get; set; } = ""; public int CurriculumCourses { get; set; } public decimal CurriculumCredits { get; set; } public int Students { get; set; } }
public class CourseRow { public decimal? LocalCredits { get; set; } public decimal? Ects { get; set; } public int CourseId { get; set; } public string CourseCode { get; set; } = ""; public string CourseName { get; set; } = ""; public decimal Credits { get; set; } public bool IsActive { get; set; } public string DepartmentCode { get; set; } = ""; public string? Prerequisites { get; set; } }
public class SemesterRow { public int SemesterId { get; set; } public string YearLabel { get; set; } = ""; public string TermName { get; set; } = ""; public DateTime StartDate { get; set; } public DateTime EndDate { get; set; } public bool IsActive { get; set; } public int Offerings { get; set; } public int Enrollments { get; set; } }
public class AdminOfferingRow { public bool Managed { get; set; } public decimal? LocalCredits { get; set; } public decimal? Ects { get; set; } public int OfferingId { get; set; } public string CourseCode { get; set; } = ""; public string CourseName { get; set; } = ""; public string SectionCode { get; set; } = ""; public string OfferingStatus { get; set; } = ""; public int? Capacity { get; set; } public int Students { get; set; } public string? Instructors { get; set; } public string? Slots { get; set; } public DateTime RegistrationOpensAt { get; set; } public DateTime RegistrationClosesAt { get; set; } }
public class SlotAdminRow { public int SlotId { get; set; } public int OfferingId { get; set; } public int DayOfWeek { get; set; } public string StartTime { get; set; } = ""; public string EndTime { get; set; } = ""; public string Room { get; set; } = ""; }
