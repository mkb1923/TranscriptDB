namespace TranscriptWeb.Models;

public sealed class IntakeVm
{
    public int ProgramId { get; set; }
    public string ProgramCode { get; set; } = "";
    public string ProgramName { get; set; } = "";
    public int? IntakeYear { get; set; }
    public int? PlanId { get; set; }
    public DateTime? PublishedAt { get; set; }
    public bool Admin { get; set; }
    public List<int> Years { get; set; } = [];
    public List<PoolRow> Pools { get; set; } = [];
    public List<IntakeItem> Items { get; set; } = [];
    public List<Option> Courses { get; set; } = [];
    public HashSet<int> Selected { get; } = [];
    public bool Preview(IEnumerable<int> picks)
    {
        var ids = picks.ToHashSet();
        var chosen = Items.Where(i => i.PoolId != null && ids.Contains(i.ItemId)).ToList();
        Selected.Clear();
        if (chosen.Count != ids.Count || chosen.Select(i => i.CourseId).Distinct().Count() != chosen.Count)
            return false;
        Selected.UnionWith(ids);
        return true;
    }

    public decimal Total(int pool) => Items.Where(i => i.PoolId == pool && Selected.Contains(i.ItemId)).Sum(i => i.Ects);
}

public sealed class PoolRow
{
    public int PoolId { get; set; }
    public string PoolName { get; set; } = "";
    public decimal MinimumEcts { get; set; }
}

public sealed class IntakeItem
{
    public int ItemId { get; set; }
    public int CourseId { get; set; }
    public int? PoolId { get; set; }
    public string CourseCode { get; set; } = "";
    public string CourseName { get; set; } = "";
    public int RecommendedTerm { get; set; }
    public decimal LocalCredits { get; set; }
    public decimal Ects { get; set; }
}
