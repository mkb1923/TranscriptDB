using System.Data;
using System.Globalization;
using System.Security.Claims;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Authentication.Cookies;
using TranscriptWeb.Data;
using TranscriptWeb.Models;

namespace TranscriptWeb.Security;

/// <summary>
/// CookieAuthenticationEvents.OnValidatePrincipal: roles live in the cookie, so without this a locked user, a user whose
/// password was reset, or a user who lost a role would keep their old rights until the cookie expires. Every
/// Auth:RevalidateSeconds (default 60) the account is read again through dbo.usp_GetLoginInfo:
///   * missing, not Active, or password changed  → signed out (next request goes to the login page);
///   * roles / student / instructor link changed → the cookie is reissued with the current values.
/// A database error is not swallowed (fail closed): the request fails instead of trusting stale claims.
/// </summary>
public static class CookieRevalidation
{
    private const string CheckedAt = "validated_at";

    /// <summary>Sign-in properties: the claims were just read from the database, so the next check is one interval away.</summary>
    public static AuthenticationProperties FreshProperties() => new(new Dictionary<string, string?>
    {
        [CheckedAt] = DateTimeOffset.UtcNow.ToString("O", CultureInfo.InvariantCulture)
    });

    public static async Task ValidateAsync(CookieValidatePrincipalContext context)
    {
        var user = context.Principal;
        if (user?.Identity?.IsAuthenticated != true) return;

        var services = context.HttpContext.RequestServices;
        var interval = TimeSpan.FromSeconds(services.GetRequiredService<IConfiguration>().GetValue("Auth:RevalidateSeconds", 60));
        var now = DateTimeOffset.UtcNow;
        if (context.Properties.Items.TryGetValue(CheckedAt, out var text)
            && DateTimeOffset.TryParse(text, CultureInfo.InvariantCulture, DateTimeStyles.RoundtripKind, out var last)
            && now - last < interval)
            return;

        var info = await services.GetRequiredService<Db>().QuerySingleAsync<LoginInfo>(
            "dbo.usp_GetLoginInfo", new { username = user.Identity.Name }, CommandType.StoredProcedure);

        if (info is null
            || info.UserId.ToString() != user.FindFirstValue(ClaimTypes.NameIdentifier)
            || info.AccountStatus != "Active"
            || UserClaims.Stamp(info.PasswordHash) != user.FindFirstValue(UserClaims.PasswordStamp))
        {
            // End all of this user's server-side sessions (other browsers too), then this request's cookie.
            if (int.TryParse(user.FindFirstValue(ClaimTypes.NameIdentifier), out var uid))
                services.GetRequiredService<ServerSessionStore>().RevokeUser(uid);
            context.RejectPrincipal();
            await context.HttpContext.SignOutAsync(CookieAuthenticationDefaults.AuthenticationScheme);
            return;
        }

        if (UserClaims.Differs(user, info))
            context.ReplacePrincipal(UserClaims.Create(info));
        context.Properties.Items[CheckedAt] = now.ToString("O", CultureInfo.InvariantCulture);
        context.ShouldRenew = true;
    }
}
