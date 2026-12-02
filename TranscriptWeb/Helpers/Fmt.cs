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
        "active" or "approved" or "open" or "completed" or "present" => "bg-success-subtle text-success-emphasis",
        "pending" or "planned" or "suspended" or "registered" => "bg-warning-subtle text-warning-emphasis",
        "rejected" or "withdrawn" or "cancelled" or "locked" or "closed" or "dropped" => "bg-danger-subtle text-danger-emphasis",
        "graduated" or "finished" => "bg-primary-subtle text-primary-emphasis",
        _ => "bg-secondary-subtle text-secondary-emphasis",
    };
}
