using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text.Json;

namespace RabbitRunCompanion.Core;

/// <summary>
/// The app's on-screen language. Text is written in English in the code and looked up here:
/// <c>Loc.T("English text")</c>, or <c>Loc.F("Saved {0} files", count)</c> for text with values.
/// Each language is a Languages/&lt;code&gt;.json file mapping the English text to its translation;
/// anything missing falls back to English. The default follows the PC's Windows display language.
/// </summary>
public static class Loc
{
    public sealed record Language(string Code, string NativeName);

    /// <summary>The languages Guild Wars 2 itself is offered in.</summary>
    public static readonly IReadOnlyList<Language> Languages = new[]
    {
        new Language("en", "English"),
        new Language("de", "Deutsch"),
        new Language("fr", "Français"),
        new Language("es", "Español"),
        new Language("zh", "中文（简体）"),
    };

    private static IReadOnlyDictionary<string, string> _current = new Dictionary<string, string>();

    /// <summary>The language in use. English until <see cref="Use"/> is called (so tests always see English).</summary>
    public static string Current { get; private set; } = "en";

    /// <summary>Picks the language: a code from <see cref="Languages"/>, or empty for the PC's language.</summary>
    public static string Use(string? choice) => Use(choice, CultureInfo.CurrentUICulture);

    public static string Use(string? choice, CultureInfo pcCulture)
    {
        string code = Resolve(choice, pcCulture);
        _current = code == "en" ? new Dictionary<string, string>() : Load(code);
        Current = code;
        return code;
    }

    public static string Resolve(string? choice, CultureInfo pcCulture)
    {
        string wanted = string.IsNullOrWhiteSpace(choice) ? pcCulture.TwoLetterISOLanguageName : choice.Trim();
        return Languages.Any(l => string.Equals(l.Code, wanted, StringComparison.OrdinalIgnoreCase))
            ? wanted.ToLowerInvariant()
            : "en";
    }

    /// <summary>Translates a fixed piece of English text.</summary>
    public static string T(string english) =>
        english.Length > 0 && _current.TryGetValue(english, out string? text) && text.Length > 0 ? text : english;

    /// <summary>Translates English text with {0}, {1}... placeholders, then fills them in.</summary>
    public static string F(string englishFormat, params object?[] values)
    {
        string format = T(englishFormat);
        try { return string.Format(CultureInfo.InvariantCulture, format, values); }
        catch (FormatException) { return string.Format(CultureInfo.InvariantCulture, englishFormat, values); }
    }

    public static IReadOnlyDictionary<string, string> Load(string code)
    {
        using Stream? stream = typeof(Loc).Assembly.GetManifestResourceStream($"RabbitRunCompanion.Languages.{code}.json");
        if (stream is null) return new Dictionary<string, string>();
        return JsonSerializer.Deserialize<Dictionary<string, string>>(stream) ?? new Dictionary<string, string>();
    }
}