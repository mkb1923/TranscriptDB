using System.Globalization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Localization;
using TranscriptWeb.Data;
using TranscriptWeb.Localization;
using TranscriptWeb.Models;
using TranscriptWeb.Security;

namespace TranscriptWeb.Controllers;

/// <summary>Shared helpers: run a write procedure and report its THROW message, parse numbers in tr/en.</summary>
public abstract class AppController(Db db, IStringLocalizer<SharedResource> l) : Controller
{
    protected Db Db { get; } = db;
    protected IStringLocalizer<SharedResource> L { get; } = l;
    protected int Actor => User.UserId();

    protected async Task<PortalVm> LoadPortal(int? mid=null, int? section=null, int? doc=null)
    {
        if (await Db.QuerySingleAsync<int>("SELECT CASE WHEN OBJECT_ID('obs.Portal','P') IS NULL THEN 0 ELSE 1 END")==0)
            return new PortalVm([]);
        return new PortalVm(await Db.ProcAsync<Feed>("obs.Portal",new {actor=Actor,mid,section,doc}));
    }

    protected async Task<int?> AcademicRoute(int? student=null,int? section=null)
    {
        if(await Db.QuerySingleAsync<int>("SELECT CASE WHEN OBJECT_ID('obs.Route','P') IS NULL THEN 0 ELSE 1 END")==0) return null;
        return await Db.QuerySingleAsync<int?>("obs.Route",new {actor=Actor,student,section},System.Data.CommandType.StoredProcedure);
    }

    protected void Success(string key, params object[] args) => TempData["Ok"] = L[key, args].Value;
    protected void Fail(string message) => TempData["Error"] = message;

    /// <summary>Text for a database error: a localized text for known rule numbers, else the procedure's own THROW text.</summary>
    protected string Describe(DbRuleException ex)
    {
        if (ex.MessageKey is { } key) return L[key].Value;
        // course codes named in a dynamic THROW text (timetable / room clashes) are passed on as {0}
        var detail = string.Join(", ", System.Text.RegularExpressions.Regex.Matches(ex.Message, @"\b[A-Z]{2,6}\s?\d{3}[A-Z]?\b").Select(m => m.Value).Distinct());
        var local = L[$"Err{ex.Number}", detail];
        return local.ResourceNotFound ? ex.Message : local.Value;
    }

    /// <summary>
    /// Runs a usp_* call; a THROW 50xxx or a constraint violation becomes a flash message. Anything else is a
    /// program/infrastructure error and goes to the generic error page (and the log).
    /// </summary>
    protected async Task<bool> RunAsync(Func<Task> action, string? successKey = null, params object[] args)
    {
        try
        {
            await action();
            if (successKey is not null) Success(successKey, args);
            return true;
        }
        catch (DbRuleException ex)
        {
            Fail(Describe(ex));
            return false;
        }
    }

    /// <summary>Accepts "85,5" and "85.5" whatever the UI language is. Blank → null.</summary>
    protected static bool TryDecimal(string? text, out decimal? value)
    {
        value = null;
        if (string.IsNullOrWhiteSpace(text)) return true;
        if (decimal.TryParse(text.Trim().Replace(',', '.'), NumberStyles.Number, CultureInfo.InvariantCulture, out var d))
        {
            value = d;
            return true;
        }
        return false;
    }

    protected IActionResult Back(string action, object? route = null) => RedirectToAction(action, route);
}
