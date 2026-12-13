namespace TranscriptWeb.Models;

// The academic center returns full totals for candidates only. For other
// memberships link to their record instead of displaying unrelated v2 totals.
public sealed record AcademicReview(int MemberId, decimal? Ects, decimal? Cgpa)
{
    public bool Eligible => Ects.HasValue && Cgpa.HasValue;
}

public sealed class RegistrarGraduation
{
    private readonly Dictionary<int,AcademicReview> reviews = new();
    public AcademicReview? For(int studentId) => reviews.GetValueOrDefault(studentId);
    public bool HasMemberships => reviews.Count != 0;

    public RegistrarGraduation(PortalVm portal)
    {
        var candidates = portal["candidates"].ToDictionary(r => r.Int("member_id"));
        foreach (var group in portal["members"].GroupBy(r => r.Int("student")))
        {
            // Same ordering as obs.Route, including a transfer on the same day.
            var member = group.OrderByDescending(r => r["started"], StringComparer.Ordinal)
                              .ThenByDescending(r => r.Id).First();
            var c = candidates.GetValueOrDefault(member.Id);
            reviews.Add(group.Key, new AcademicReview(member.Id, c?.Num("ects"), c?.Num("cgpa")));
        }
    }

    public int CountEligible(IEnumerable<int> legacyCandidates) =>
        legacyCandidates.Count(id => !reviews.ContainsKey(id)) + reviews.Values.Count(r => r.Eligible);
}
