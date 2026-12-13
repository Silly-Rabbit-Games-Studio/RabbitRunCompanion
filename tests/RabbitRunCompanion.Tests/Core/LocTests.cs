using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net;
using System.Text.RegularExpressions;
using RabbitRunCompanion.Core;
using Xunit;

namespace RabbitRunCompanion.Tests.Core;

public sealed class LocTests
{
    [Theory]
    [InlineData("", "de-DE", "de")]
    [InlineData("", "fr-CA", "fr")]
    [InlineData("", "zh-CN", "zh")]
    [InlineData("", "ja-JP", "en")]   // a language the app doesn't have yet falls back to English
    [InlineData("es", "de-DE", "es")] // a choice in the app wins over the PC's language
    [InlineData("xx", "de-DE", "en")]
    public void PicksTheChosenLanguageOrThePcsLanguage(string choice, string pc, string expected) =>
        Assert.Equal(expected, Loc.Resolve(choice, new CultureInfo(pc)));

    [Fact]
    public void LanguagesShipInsideTheAppAndEnglishIsTheDefault()
    {
        // Tests never switch the shared language, so the rest of the suite always sees English.
        Assert.Equal("en", Loc.Current);
        Assert.Equal("SPRACHE", Loc.Load("de")["LANGUAGE"]);
        Assert.Equal("Not a real sentence in the app", Loc.T("Not a real sentence in the app"));
        Assert.Equal("Same as Windows (Deutsch)", Loc.F("Same as Windows ({0})", "Deutsch"));
    }
    public static IEnumerable<object[]> TranslatedLanguages() =>
        Loc.Languages.Where(l => l.Code != "en").Select(l => new object[] { l.Code });

    [Theory]
    [MemberData(nameof(TranslatedLanguages))]
    public void EveryLanguageTranslatesAllTheAppsText(string code)
    {
        IReadOnlyDictionary<string, string> language = Loc.Load(code);
        string[] missing = AppText().Where(key => !language.TryGetValue(key, out string? text) || string.IsNullOrWhiteSpace(text)).ToArray();
        Assert.True(missing.Length == 0, $"{code}.json is missing {missing.Length} translations, e.g.:\n" + string.Join("\n", missing.Take(15)));
    }

    [Theory]
    [MemberData(nameof(TranslatedLanguages))]
    public void TranslationsKeepEveryPlaceholder(string code)
    {
        var broken = Loc.Load(code)
            .Where(pair => !Placeholders(pair.Key).SequenceEqual(Placeholders(pair.Value)) || !Formats(pair.Value))
            .Select(pair => pair.Key + " => " + pair.Value).ToArray();
        Assert.True(broken.Length == 0, string.Join("\n", broken));
    }

    private static IEnumerable<string> Placeholders(string text) =>
        Regex.Matches(text.Replace("{{", "").Replace("}}", ""), @"\{\d+(?:[,:][^}]*)?\}").Select(m => m.Value).Distinct().Order(StringComparer.Ordinal);

    private static bool Formats(string text)
    {
        try { _ = string.Format(CultureInfo.InvariantCulture, text, Enumerable.Repeat((object)1, 10).ToArray()); return true; }
        catch (FormatException) { return false; }
    }

    /// <summary>The same text scripts\Get-LanguageKeys.ps1 lists.</summary>
    private static SortedSet<string> AppText()
    {
        string dir = AppContext.BaseDirectory;
        while (!File.Exists(Path.Combine(dir, "RabbitRunCompanion.sln"))) dir = Path.GetDirectoryName(dir)!;
        string src = Path.Combine(dir, "src", "RabbitRunCompanion");
        var keys = new SortedSet<string>(StringComparer.Ordinal);
        foreach (string file in Directory.EnumerateFiles(src, "*.cs", SearchOption.AllDirectories).Where(NotBuildOutput))
            foreach (Match m in Regex.Matches(File.ReadAllText(file), @"Loc\.[TF]\(""((?:[^""\\]|\\.)*)"""))
                keys.Add(Regex.Unescape(m.Groups[1].Value));
        foreach (string file in Directory.EnumerateFiles(src, "*.xaml", SearchOption.AllDirectories).Where(NotBuildOutput))
            foreach (Match m in Regex.Matches(File.ReadAllText(file), @"\s(?:Text|Content|Title|ToolTip|Header)=""([^""{][^""]*)"""))
                if (Regex.IsMatch(m.Groups[1].Value, "[A-Za-z]{2}")) keys.Add(WebUtility.HtmlDecode(m.Groups[1].Value));
        Assert.NotEmpty(keys);
        return keys;
    }

    private static bool NotBuildOutput(string path) =>
        !path.Contains($"{Path.DirectorySeparatorChar}bin{Path.DirectorySeparatorChar}") &&
        !path.Contains($"{Path.DirectorySeparatorChar}obj{Path.DirectorySeparatorChar}");
}