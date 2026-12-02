using System.Globalization;
using System.Text.Json;
using Microsoft.Extensions.Localization;

namespace TranscriptWeb.Localization;

/// <summary>Marker type for IStringLocalizer&lt;SharedResource&gt;.</summary>
public sealed class SharedResource;

/// <summary>
/// Turkish / English texts from Resources/i18n.json: { "Key": { "tr": "...", "en": "..." } }.
/// One file keeps both languages side by side, so a missing translation is easy to spot.
/// Unknown keys fall back to the key itself (ResourceNotFound = true).
/// </summary>
public sealed class JsonStringLocalizerFactory : IStringLocalizerFactory
{
    private readonly JsonStringLocalizer _localizer;

    public JsonStringLocalizerFactory(IWebHostEnvironment env)
    {
        var path = Path.Combine(env.ContentRootPath, "Resources", "i18n.json");
        var json = File.ReadAllText(path);
        var data = JsonSerializer.Deserialize<Dictionary<string, Dictionary<string, string>>>(json)
                   ?? throw new InvalidOperationException("Resources/i18n.json is empty.");
        _localizer = new JsonStringLocalizer(data);
    }

    public IStringLocalizer Create(Type resourceSource) => _localizer;
    public IStringLocalizer Create(string baseName, string location) => _localizer;
}

public sealed class JsonStringLocalizer(Dictionary<string, Dictionary<string, string>> data) : IStringLocalizer
{
    private static string Lang => CultureInfo.CurrentUICulture.TwoLetterISOLanguageName == "en" ? "en" : "tr";

    public LocalizedString this[string name]
    {
        get
        {
            if (data.TryGetValue(name, out var texts) && texts.TryGetValue(Lang, out var value))
                return new LocalizedString(name, value, false);
            return new LocalizedString(name, name, true);
        }
    }

    public LocalizedString this[string name, params object[] arguments]
    {
        get
        {
            var s = this[name];
            return new LocalizedString(name, string.Format(CultureInfo.CurrentCulture, s.Value, arguments), s.ResourceNotFound);
        }
    }

    public IEnumerable<LocalizedString> GetAllStrings(bool includeParentCultures) =>
        data.Select(kv => this[kv.Key]);
}
