using System.Security.Claims;
using System.Security.Cryptography;
using Microsoft.AspNetCore.Authentication.Cookies;
using TranscriptWeb.Models;

namespace TranscriptWeb.Security;

/// <summary>Builds the sign-in principal from dbo.usp_GetLoginInfo (used at login and when the cookie is re-validated).</summary>
public static class UserClaims
{
    /// <summary>Claim holding a short fingerprint of the stored password verifier: a password change or reset changes it.</summary>
    public const string PasswordStamp = "pwd_stamp";

    public static ClaimsPrincipal Create(LoginInfo info)
    {
        var claims = new List<Claim>
        {
            new(ClaimTypes.NameIdentifier, info.UserId.ToString()),
            new(ClaimTypes.Name, info.Username),
            new(PasswordStamp, Stamp(info.PasswordHash)),
        };
        claims.AddRange(RoleList(info).Select(r => new Claim(ClaimTypes.Role, r)));
        if (info.StudentId is int sid) claims.Add(new Claim(ClaimTypesEx.StudentId, sid.ToString()));
        if (info.InstructorId is int iid) claims.Add(new Claim(ClaimTypesEx.InstructorId, iid.ToString()));
        return new ClaimsPrincipal(new ClaimsIdentity(claims, CookieAuthenticationDefaults.AuthenticationScheme));
    }

    /// <summary>8 bytes of SHA-256 over the verifier (which is itself a salted PBKDF2 hash); the cookie is encrypted too.</summary>
    public static string Stamp(byte[]? passwordHash) =>
        passwordHash is null ? "" : Convert.ToHexString(SHA256.HashData(passwordHash), 0, 8);

    public static IReadOnlyList<string> RoleList(LoginInfo info) =>
        (info.Roles ?? "").Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
            .OrderBy(r => r, StringComparer.Ordinal).ToList();

    /// <summary>True when roles, student id or instructor id in the cookie differ from the database.</summary>
    public static bool Differs(ClaimsPrincipal user, LoginInfo info)
    {
        var cookieRoles = user.FindAll(ClaimTypes.Role).Select(c => c.Value).OrderBy(r => r, StringComparer.Ordinal);
        return !cookieRoles.SequenceEqual(RoleList(info))
            || user.FindFirstValue(ClaimTypesEx.StudentId) != info.StudentId?.ToString()
            || user.FindFirstValue(ClaimTypesEx.InstructorId) != info.InstructorId?.ToString();
    }
}
