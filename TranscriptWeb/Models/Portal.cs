using System.Globalization;
using System.Text.Json;

namespace TranscriptWeb.Models;

public sealed class Feed
{
    public string Kind { get; set; } = "";
    public string Data { get; set; } = "[]";
}

public sealed class Entry(JsonElement data)
{
    public static Entry Empty { get; } = new(default);
    public string this[string key] => data.ValueKind == JsonValueKind.Object && data.TryGetProperty(key, out var v) ? v.ToString() : "";
    public int Id => Int("id");
    public int Int(string key) => int.TryParse(this[key], out var n) ? n : 0;
    public decimal Num(string key) => decimal.TryParse(this[key], NumberStyles.Number, CultureInfo.InvariantCulture, out var n) ? n : 0;
    public bool Flag(string key) => this[key] is "True" or "1";
    public Entry[] Rows(string key) => data.ValueKind == JsonValueKind.Object && data.TryGetProperty(key,out var v)
        && v.ValueKind == JsonValueKind.Array ? v.EnumerateArray().Select(r => new Entry(r)).ToArray() : [];
    public string Display(string key)
    {
        string value = this[key];
        if (value.Length == 0) return "–";
        if (value.Length >= 16 && value[10]=='T' && DateTime.TryParse(value,CultureInfo.InvariantCulture,DateTimeStyles.None,out var dt))
            return dt.AddHours(3).ToString("dd.MM.yyyy HH:mm");
        if (value.Contains('.') && decimal.TryParse(value,NumberStyles.AllowDecimalPoint,CultureInfo.InvariantCulture,out var n)) return n.ToString("0.##");
        return value;
    }
}

public sealed class PortalVm
{
    private readonly Dictionary<string,Entry[]> rows = [];
    public PortalVm(IEnumerable<Feed> feed)
    {
        foreach (var part in feed)
            rows[part.Kind] = JsonSerializer.Deserialize<JsonElement[]>(part.Data)!.Select(x => new Entry(x)).ToArray();
        foreach (var key in new[] { "courses","requirements","trend","pools" })
            rows[key] = First("record").Rows(key);
    }
    public Entry[] this[string key] => rows.GetValueOrDefault(key) ?? [];
    public Entry First(string key) => this[key].FirstOrDefault() ?? Entry.Empty;
    public int Member => First("scope").Id;
    public int Section => First("config").Id;
    public bool Mine => First("scope").Flag("mine");
    public string Tab { get; set; } = "overview";
    public int Session { get; set; }
    public int Component { get; set; }
    public bool Makeup { get; set; }
    public Forecast? Projection { get; set; }
}

public sealed record Forecast(decimal Required, string Band, bool Possible, decimal Credits)
{
    // For BEST a repeat replaces the previous points only above its own break point.
    public static Forecast? Calculate(Entry[] history,decimal target, decimal incoming, int[] repeats)
    {
        if (target is < 0 or > 4 || incoming < 0 || incoming > 240) return null;
        var used = history.Where(x=>x.Flag("included")).ToArray();
        var courses = repeats.Distinct().Select(id=>used.FirstOrDefault(x=>x.Int("enrollment")==id)).ToArray();
        if (courses.Any(x=>x is null) || courses.Select(x=>x!.Int("course")).Distinct().Count()!=courses.Length) return null;
        var taken = courses.OfType<Entry>().ToArray();
        var load = incoming + taken.Sum(x=>x.Num("credits"));
        if (load==0) return null;
        decimal Balance(decimal grade)
        {
            var diff = used.Sum(x=>x.Num("credits")*(x.Num("points")-target)) + incoming*(grade-target);
            foreach (var x in taken)
                diff += x.Num("credits")*(x["policy"] switch {
                    "ALL"=>grade-target,"BEST"=>Math.Max(0,grade-x.Num("points")),_=>grade-x.Num("points")});
            return diff;
        }
        if (Balance(4)<0) return new(4,"–",false,load);
        decimal left=0,right=4;
        for(int i=0;i<56;i++)
        {
            var mid=(left+right)/2;
            if (Balance(mid)>=0) right=mid; else left=mid;
        }
        string[] bands=["FF","FD","DD","DC","CC","CB","BB","BA","AA"];
        var boundary=Enumerable.Range(0,bands.Length).First(i=>Balance(i/2m)>=0);
        return new(decimal.Round(right,4),bands[boundary],true,load);
    }
}
