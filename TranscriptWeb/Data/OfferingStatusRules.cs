namespace TranscriptWeb.Data;

/// <summary>
/// Allowed course-offering status transitions (agreed with the project owner, 2026-12-02). Enforced in the app only:
/// dbo.usp_SetOfferingStatus itself accepts any of the five statuses and still runs its own checks
/// (Administrator role, instructor required before Open).
///
///   Planned   → Open, Cancelled
///   Open      → Closed, Finished*, Cancelled*, Planned (only with no students)
///   Closed    → Open, Finished*, Cancelled*
///   Finished  → (final)
///   Cancelled → (final)
///   * explicit confirmation required when the offering has students.
///
/// "Students" = enrollments that are not Dropped (Registered, Completed, Withdrawn).
/// </summary>
public static class OfferingStatusRules
{
    public static readonly string[] All = ["Planned", "Open", "Closed", "Finished", "Cancelled"];

    public enum Outcome { Allowed, NoChange, UnknownStatus, Final, NotAllowed, HasStudents, NeedsConfirmation }

    private static readonly Dictionary<string, string[]> Next = new()
    {
        ["Planned"] = ["Open", "Cancelled"],
        ["Open"] = ["Closed", "Finished", "Cancelled", "Planned"],
        ["Closed"] = ["Open", "Finished", "Cancelled"],
        ["Finished"] = [],
        ["Cancelled"] = [],
    };

    public static bool IsFinal(string status) => status is "Finished" or "Cancelled";

    /// <summary>Targets that can be offered for this offering right now (Open → Planned only without students).</summary>
    public static IReadOnlyList<string> Targets(string from, int students) =>
        Next.TryGetValue(from, out var t) ? t.Where(to => !(from == "Open" && to == "Planned" && students > 0)).ToList() : [];

    /// <summary>Finishing or cancelling an offering that has students needs an explicit confirmation.</summary>
    public static bool NeedsConfirmation(string to, int students) => students > 0 && (to is "Finished" or "Cancelled");

    public static Outcome Check(string from, string? to, int students, bool confirmed)
    {
        if (to is null || !All.Contains(to) || !Next.ContainsKey(from)) return Outcome.UnknownStatus;
        if (to == from) return Outcome.NoChange;
        if (IsFinal(from)) return Outcome.Final;
        if (!Next[from].Contains(to)) return Outcome.NotAllowed;
        if (from == "Open" && to == "Planned" && students > 0) return Outcome.HasStudents;
        if (NeedsConfirmation(to, students) && !confirmed) return Outcome.NeedsConfirmation;
        return Outcome.Allowed;
    }
}
