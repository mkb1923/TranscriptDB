using System.Globalization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Localization;
using TranscriptWeb.Data;
using TranscriptWeb.Localization;
using TranscriptWeb.Security;

namespace TranscriptWeb.Controllers;

/// <summary>Shared helpers: run a write procedure and report its THROW message, parse decimals in tr/en.</summary>
public abstract class AppController(Db db, IStringLocalizer<SharedResource> l) : Controller
{
    protected Db Db { get; } = db;
    protected IStringLocalizer<SharedResource> L { get; } = l;
    protected int Actor => User.UserId();

    protected void Success(string key, params object[] args) => TempData["Ok"] = L[key, args].Value;
    protected void Fail(string message) => TempData["Error"] = message;

    /// <summary>Text for a database error: the procedure's THROW text, or the localized constraint message.</summary>
    protected string Describe(DbRuleException ex) => ex.MessageKey is { } key ? L[key].Value : ex.Message;

    /// <summary>
    /// Runs a usp_* call; a THROW 50xxx or a constraint violation (duplicate, CHECK ...) becomes a flash message.
    /// Anything else is a program/infrastructure error and goes to the generic error page (and the log).
    /// </summary>
    protected async Task<bool> RunAsync(Func<Task> action, string? successKey = null)
    {
        try
        {
            await action();
            if (successKey is not null) Success(successKey);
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
}
