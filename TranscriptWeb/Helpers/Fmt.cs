using System.Globalization;

namespace TranscriptWeb.Helpers;

/// <summary>Display formatting in the current UI culture (tr: 3,17 · en: 3.17).</summary>
public static class Fmt
{
    public static string N(decimal? value, int places = 2) =>
        value is null ? "–" : value.Value.ToString("N" + places, CultureInfo.CurrentCulture);

    public static string N(long? value) => value is null ? "–" : value.Value.ToString(CultureInfo.CurrentCulture);

    /// <summary>Database timestamps are UTC (SYSUTCDATETIME); shown in the server's local time.</summary>
    public static string Dt(DateTime? utc) =>
        utc is null ? "–" : DateTime.SpecifyKind(utc.Value, DateTimeKind.Utc).ToLocalTime().ToString("g", CultureInfo.CurrentCulture);

    public static string D(DateTime? date) => date is null ? "–" : date.Value.ToString("d", CultureInfo.CurrentCulture);

    /// <summary>Percentage width for CSS bars, invariant culture ("42.5").</summary>
    public static string Pct(decimal? value, decimal max) =>
        max <= 0 || value is null ? "0" : Math.Clamp(value.Value / max * 100m, 0m, 100m).ToString("0.#", CultureInfo.InvariantCulture);

    public static string Badge(string? status) => (status ?? "").ToLowerInvariant() switch
    {
        "active" or "approved" or "issued" or "open" or "completed" or "present" or "passed" or "success" => "b-ok",
        "pending" or "planned" or "registered" or "inprogress" or "late" or "excused" => "b-warn",
        "rejected" or "withdrawn" or "cancelled" or "locked" or "closed" or "dropped" or "suspended" or "failed" or "absent" => "b-err",
        "graduated" or "finished" => "b-info",
        _ => "",
    };

    /// <summary>Colour class of a letter grade (AA/BA → a, BB/CB → b, CC → c, DC/DD → d, FF/FD → f).</summary>
    public static string Grade(string? letter) => letter switch
    {
        "AA" or "BA" => "g-a", "BB" or "CB" => "g-b", "CC" => "g-c", "DC" or "DD" => "g-d", "FF" or "FD" or "F" => "g-f", _ => ""
    };

    /// <summary>JSON for a chart data block (&lt;script type="application/json"&gt;). The default encoder escapes &lt; &gt; &amp; and quotes.</summary>
    public static Microsoft.AspNetCore.Html.IHtmlContent Json(object value) =>
        new Microsoft.AspNetCore.Html.HtmlString(System.Text.Json.JsonSerializer.Serialize(value, JsonOpts));

    private static readonly System.Text.Json.JsonSerializerOptions JsonOpts = new() { PropertyNamingPolicy = System.Text.Json.JsonNamingPolicy.CamelCase };

    /// <summary>Short term label, e.g. "25-26 G" / "25-26 F".</summary>
    public static string Term(string yearLabel, string term, Microsoft.Extensions.Localization.IStringLocalizer l) =>
        $"{(yearLabel.Length >= 9 ? yearLabel[2..4] + "-" + yearLabel[7..9] : yearLabel)} {l["TermShort_" + term].Value}";

    public static string Initials(string? name) =>
        string.Concat((name ?? "?").Split(new[] { ' ', '.', '_' }, StringSplitOptions.RemoveEmptyEntries).Take(2).Select(p => char.ToUpperInvariant(p[0])));

    /// <summary>Parses the "day|start|end|room;..." slot string of the catalog procedures into readable text.</summary>
    public static IEnumerable<string> Slots(string? slots, Microsoft.Extensions.Localization.IStringLocalizer l) =>
        string.IsNullOrEmpty(slots) ? [] : slots.Split(';', StringSplitOptions.RemoveEmptyEntries).Select(x => x.Split('|')).Where(p => p.Length == 4)
            .OrderBy(p => p[0]).ThenBy(p => p[1]).Select(p => $"{l["DowShort_" + p[0]]} {p[1]}–{p[2]} · {p[3]}");

    /// <summary>Localizes the English term names inside a label ("2026-2027 Fall" → "2026-2027 Güz").</summary>
    public static string? SemLabel(string? label, Microsoft.Extensions.Localization.IStringLocalizer l) =>
        string.IsNullOrEmpty(label) ? label : System.Text.RegularExpressions.Regex.Replace(label, @"\b(Fall|Spring|Summer)\b", m => l["Term_" + m.Value].Value);
}
