# Lists every piece of English text the app translates: Loc.T("...") / Loc.F("...") in the code
# and fixed Text/Content/Title/ToolTip/Header text in XAML. Used to keep Languages\*.json complete.
#   pwsh scripts\Get-LanguageKeys.ps1            -> prints the keys
#   pwsh scripts\Get-LanguageKeys.ps1 -Missing de -> prints keys Languages\de.json has no translation for
param([string]$Missing)
$ErrorActionPreference = 'Stop'
$src = Join-Path $PSScriptRoot '..\src\RabbitRunCompanion'
$keys = [Collections.Generic.SortedSet[string]]::new([StringComparer]::Ordinal)
foreach ($file in Get-ChildItem $src -Recurse -Filter *.cs | Where-Object { $_.FullName -notmatch '\\(bin|obj)\\' }) {
    foreach ($m in [regex]::Matches((Get-Content $file.FullName -Raw), 'Loc\.[TF]\("((?:[^"\\]|\\.)*)"')) {
        [void]$keys.Add([regex]::Unescape($m.Groups[1].Value))
    }
}
foreach ($file in Get-ChildItem $src -Recurse -Filter *.xaml | Where-Object { $_.FullName -notmatch '\\(bin|obj)\\' }) {
    foreach ($m in [regex]::Matches((Get-Content $file.FullName -Raw), '\s(?:Text|Content|Title|ToolTip|Header)="([^"{][^"]*)"')) {
        if ($m.Groups[1].Value -match '[A-Za-z]{2}') { [void]$keys.Add([Net.WebUtility]::HtmlDecode($m.Groups[1].Value)) }
    }
}
if ($Missing) {
    $have = Get-Content (Join-Path $src "Languages\$Missing.json") -Raw | ConvertFrom-Json -AsHashtable
    $keys | Where-Object { -not $have.ContainsKey($_) -or -not $have[$_] }
} else { $keys }