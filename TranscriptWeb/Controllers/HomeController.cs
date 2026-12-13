using System.Data;
using System.Diagnostics;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Localization;
using TranscriptWeb.Data;
using TranscriptWeb.Localization;
using TranscriptWeb.Models;
using TranscriptWeb.Security;

namespace TranscriptWeb.Controllers;

public class HomeController(Db db, IStringLocalizer<SharedResource> l) : AppController(db, l)
{
    /// <summary>Sends every signed-in user to the home of their role; anonymous users to the sign-in page.</summary>
    [AllowAnonymous]
    public IActionResult Index() =>
        User.Identity?.IsAuthenticated == true ? RedirectToAction("Index", User.HomeController()) : RedirectToAction("Login", "Account");

    /// <summary>Public verification of an official transcript by its code (printed on the PDF).</summary>
    [AllowAnonymous]
    public async Task<IActionResult> Verify(string? code)
    {
        VerifyRow? row = null;
        code = (code ?? "").Trim().ToUpperInvariant();
        if (code.Length == 16 && code.All(Uri.IsHexDigit))
            row = await Db.QuerySingleAsync<VerifyRow>("dbo.usp_VerifyTranscript", new { code }, CommandType.StoredProcedure);
        if (code.Length == 32 && code.All(Uri.IsHexDigit) && await Db.QuerySingleAsync<int>("SELECT CASE WHEN OBJECT_ID('obs.Verify','P') IS NULL THEN 0 ELSE 1 END")==1)
            ViewBag.VerifiedDate = await Db.QuerySingleAsync<DateTime?>("obs.Verify", new { code }, CommandType.StoredProcedure);
        ViewBag.Code = code;
        return View(row);
    }

    [AllowAnonymous]
    public IActionResult Error() => View("Status", Activity.Current?.Id ?? HttpContext.TraceIdentifier);

    [AllowAnonymous]
    public IActionResult Status(int id) { Response.StatusCode = id; return View("Status", id.ToString()); }
}
