using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Localization;
using TranscriptWeb.Data;
using TranscriptWeb.Localization;
using TranscriptWeb.Security;

namespace TranscriptWeb.Controllers;

[Authorize]
public class HomeController(Db db, IStringLocalizer<SharedResource> l) : AppController(db, l)
{
    /// <summary>Students land on their dashboard; staff see a role overview.</summary>
    public IActionResult Index()
    {
        if (User.IsInRole(Roles.Student) && User.StudentId() is int sid
            && !User.IsInRole(Roles.Registrar) && !User.IsInRole(Roles.Administrator) && !User.IsInRole(Roles.Instructor))
            return RedirectToAction("Dashboard", "Student", new { id = sid });
        return View();
    }

    // Re-executed by the error / status-code middleware with the original method (also POST), so no antiforgery check.
    [AllowAnonymous, IgnoreAntiforgeryToken]
    public IActionResult Error() => View("Message", (L["ErrorTitle"].Value, L["ErrorText"].Value));

    [AllowAnonymous, IgnoreAntiforgeryToken]
    public IActionResult Status(int id) => id switch
    {
        404 => View("Message", (L["NotFoundTitle"].Value, L["NotFoundText"].Value)),
        403 => View("Message", (L["DeniedTitle"].Value, L["DeniedText"].Value)),
        _ => View("Message", (L["ErrorTitle"].Value, L["ErrorText"].Value)),
    };
}
