using System.Data;
using System.Security.Claims;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Authentication.Cookies;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Localization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Localization;
using TranscriptWeb.Data;
using TranscriptWeb.Helpers;
using TranscriptWeb.Localization;
using TranscriptWeb.Models;
using TranscriptWeb.Security;

namespace TranscriptWeb.Controllers;

public class AccountController(Db db, IStringLocalizer<SharedResource> l, ServerSessionStore sessions) : AppController(db, l)
{
    [AllowAnonymous]
    public IActionResult Login(string? returnUrl) => View(new LoginViewModel { ReturnUrl = returnUrl });

    [AllowAnonymous, HttpPost]
    public async Task<IActionResult> Login(LoginViewModel model)
    {
        var username = (model.Username ?? "").Trim();
        var info = username.Length == 0 ? null
            : await Db.QuerySingleAsync<LoginInfo>("dbo.usp_GetLoginInfo", new { username }, CommandType.StoredProcedure);
        var ip = HttpContext.Connection.RemoteIpAddress?.ToString();

        // Same PBKDF2 cost for unknown users (no username enumeration by timing).
        var passwordOk = PasswordHasher.Verify(model.Password ?? "", info?.PasswordHash ?? PasswordHasher.Dummy) && info is not null;
        // Atomically reserves this attempt (counted before the result is known), so parallel requests cannot exceed the limit.
        var lockedUntil = info is null ? null
            : await Db.QuerySingleAsync<DateTime?>("dbo.usp_BeginLoginAttempt", new { user_id = info.UserId }, CommandType.StoredProcedure);

        string outcome = info is null ? "UnknownUser" : lockedUntil is not null ? "LockedOut" : !passwordOk ? "BadPassword"
                       : info.AccountStatus != "Active" ? "NotActive" : "Success";
        if (username.Length > 0)
            await Db.ExecAsync("dbo.usp_RecordLoginAttempt", new { username, user_id = info?.UserId, succeeded = outcome == "Success", client_ip = ip, outcome, reserved = info is not null });

        if (outcome != "Success")
        {
            ModelState.AddModelError("", outcome switch
            {
                "LockedOut" => L["AccountLockedTemp", Fmt.Dt(lockedUntil)].Value,
                "NotActive" => L["AccountNotActive"].Value,
                _ => L["LoginFailed"].Value
            });
            return View(model);
        }

        await HttpContext.SignInAsync(CookieAuthenticationDefaults.AuthenticationScheme,
            UserClaims.Create(info!), CookieRevalidation.FreshProperties());

        return Url.IsLocalUrl(model.ReturnUrl) ? LocalRedirect(model.ReturnUrl!) : RedirectToAction("Index", "Home");
    }

    [HttpPost]
    public async Task<IActionResult> Logout()
    {
        await HttpContext.SignOutAsync(CookieAuthenticationDefaults.AuthenticationScheme);
        return RedirectToAction(nameof(Login));
    }

    [AllowAnonymous]
    public IActionResult Denied() => View();

    [Authorize]
    public IActionResult Password() => View(new ChangePasswordViewModel());

    [Authorize, HttpPost]
    public async Task<IActionResult> Password(ChangePasswordViewModel model)
    {
        var info = await Db.QuerySingleAsync<LoginInfo>("dbo.usp_GetLoginInfo", new { username = User.Identity!.Name }, CommandType.StoredProcedure);
        if (info is null || !PasswordHasher.Verify(model.Current ?? "", info.PasswordHash))
            ModelState.AddModelError("", L["CurrentPasswordWrong"]);
        else if ((model.New ?? "").Length < 8 || model.New != model.Confirm)
            ModelState.AddModelError("", L["NewPasswordRules"]);
        if (!ModelState.IsValid) return View(model);

        if (await RunAsync(() => Db.ExecAsync("dbo.usp_SetPasswordHash",
                new { actor_user_id = Actor, user_id = Actor, password_hash = PasswordHasher.Hash(model.New!) }), "PasswordChanged"))
        {
            // End every session of this user (other browsers/devices, copied cookies), then give this browser a new one.
            sessions.RevokeUser(Actor);
            var fresh = await Db.QuerySingleAsync<LoginInfo>("dbo.usp_GetLoginInfo", new { username = User.Identity!.Name }, CommandType.StoredProcedure);
            if (fresh is not null)
                await HttpContext.SignInAsync(CookieAuthenticationDefaults.AuthenticationScheme,
                    UserClaims.Create(fresh), CookieRevalidation.FreshProperties());
            return RedirectToAction("Index", "Home");
        }
        return View(model);
    }

    /// <summary>Language switch (tr / en), stored in the standard culture cookie.</summary>
    [AllowAnonymous, HttpPost]
    public IActionResult Language(string culture, string? returnUrl)
    {
        culture = culture == "en-US" ? "en-US" : "tr-TR";
        Response.Cookies.Append(CookieRequestCultureProvider.DefaultCookieName,
            CookieRequestCultureProvider.MakeCookieValue(new RequestCulture(culture)),
            new CookieOptions { Expires = DateTimeOffset.UtcNow.AddYears(1), IsEssential = true, HttpOnly = true, SameSite = SameSiteMode.Lax });
        return Url.IsLocalUrl(returnUrl) ? LocalRedirect(returnUrl!) : RedirectToAction("Index", "Home");
    }
}
