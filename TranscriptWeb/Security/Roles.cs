using System.Security.Claims;

namespace TranscriptWeb.Security;

/// <summary>Role names exactly as in dbo.Roles.</summary>
public static class Roles
{
    public const string Student = "Student";
    public const string Instructor = "Instructor";
    public const string Registrar = "Registrar";
    public const string Administrator = "Administrator";

    public static readonly string[] All = [Student, Instructor, Registrar, Administrator];
}

public static class ClaimTypesEx
{
    public const string StudentId = "student_id";
    public const string InstructorId = "instructor_id";
}

public static class UserExtensions
{
    public static int UserId(this ClaimsPrincipal user) =>
        int.Parse(user.FindFirstValue(ClaimTypes.NameIdentifier) ?? throw new InvalidOperationException("Not signed in."));

    public static int? StudentId(this ClaimsPrincipal user) =>
        int.TryParse(user.FindFirstValue(ClaimTypesEx.StudentId), out var id) ? id : null;

    /// <summary>UI-side mirror of dbo.fn_CanViewStudent (v2: the student themself or a Registrar; the procedures check again).</summary>
    public static bool CanViewStudent(this ClaimsPrincipal user, int studentId) =>
        user.IsInRole(Roles.Registrar) || user.StudentId() == studentId;

    /// <summary>Landing area of a user: the first role in this order (a person can hold several roles).</summary>
    public static string HomeController(this ClaimsPrincipal user) =>
        user.IsInRole(Roles.Student) ? "Student" : user.IsInRole(Roles.Instructor) ? "Instructor"
        : user.IsInRole(Roles.Registrar) ? "Registrar" : user.IsInRole(Roles.Administrator) ? "Admin" : "Account";
}
