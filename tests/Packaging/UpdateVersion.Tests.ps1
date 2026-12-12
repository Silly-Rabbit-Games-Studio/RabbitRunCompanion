$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\..\RabbitRunCompanion-Self-Repair.ps1') -LibraryMode

Describe 'Rabbit Run Companion update version ordering' {
    It 'can upgrade a legacy, three-part installation to a four-part release' {
        $testPackage = Join-Path $TestDrive 'source.zip'
        [IO.File]::WriteAllBytes($testPackage, [byte[]](1, 2, 3))
        $release = [pscustomobject]@{
            version = '0.2.9.5'
            downloadUrl = 'https://github.com/Silly-Rabbit-Games-Studio/RabbitRunCompanion/releases/download/v0.2.9.5/RabbitRunCompanion.zip'
            artifacts = @([pscustomobject]@{name = 'RabbitRunCompanion.zip'; sha256 = (Get-FileHash $testPackage).Hash})
        }
        $download = { param($url, $destination) Copy-Item -LiteralPath $testPackage -Destination $destination }
        $result = Stage-RabbitRunCompanionPackage -Release $release -CurrentVersion 'v0.2.6' -StagingRoot $TestDrive -DownloadAction $download
        $result.Status | Should Be 'Staged'
        (Get-FileHash $result.PackagePath).Hash | Should Be $release.artifacts[0].sha256
    }

    It 'orders fourth-part and earlier components numerically' {
        (Test-RabbitRunCompanionVersionNewer -Candidate '0.2.9.10' -Current '0.2.9.9') | Should Be $true
        (Test-RabbitRunCompanionVersionNewer -Candidate '0.2.10' -Current '0.2.9.99') | Should Be $true
        (Test-RabbitRunCompanionVersionNewer -Candidate '0.2.9.5' -Current '0.2.9.6') | Should Be $false
    }

    It 'does not stage an equivalent release or a downgrade, even when the feed changes format' {
        foreach ($pair in @(
            @('0.2.9.5', '0.2.9.5'),
            @('v0.2.9', '0.2.9.0'),
            @('0.2.9.0', '0.2.9'),
            @('0.2.9', '0.2.9.5'),
            @('0.2.9.5-preview.99', '0.2.9.5')
        )) {
            $result = Stage-RabbitRunCompanionPackage -Release ([pscustomobject]@{version = $pair[0]}) `
                -CurrentVersion $pair[1] -StagingRoot $TestDrive -DownloadAction { throw 'Unexpected download' }
            $result.Status | Should Be 'Current'
        }
    }

    It 'orders preview counters numerically, followed by the stable release of the same version' {
        (Test-RabbitRunCompanionVersionNewer -Candidate '0.2.9.5-preview.10' -Current '0.2.9.5-preview.9') | Should Be $true
        (Test-RabbitRunCompanionVersionNewer -Candidate '0.2.9.5' -Current '0.2.9.5-preview.99') | Should Be $true
        (Test-RabbitRunCompanionVersionNewer -Candidate '0.2.9.6-preview.1' -Current '0.2.9.5') | Should Be $true
        (Test-RabbitRunCompanionVersionNewer -Candidate '0.2.9-preview.1' -Current '0.2.9.0-preview.1') | Should Be $false
    }

    It 'rejects malformed version tokens before staging' {
        foreach ($invalid in @('0.2', '0.2.9.5.1', '0.2.9.a', '0.2.9.5-beta.1', '0.2.9.5-preview.', '../0.2.9.5', "0.2.9.5`n")) {
            { Test-RabbitRunCompanionVersionNewer -Candidate $invalid -Current '0.2.9.5' } | Should Throw 'Unsupported RabbitRunCompanion version'
        }
    }
}

Describe 'Rabbit Run Companion update publisher' {
    It 'pins package URLs and owned release assets to the studio repository' {
        $assetPath = 'releases/download/v0.2.9.5/RabbitRunCompanion.exe'
        $repo = 'https://github.com/Silly-Rabbit-Games-Studio/RabbitRunCompanion'
        (Test-RabbitRunCompanionRepositoryUrl -Url "$repo/$assetPath") | Should Be $true
        (Test-RabbitRunCompanionOwnedReleaseAssetUrl -Url "$repo/$assetPath" -AssetName 'RabbitRunCompanion.exe') | Should Be $true
        foreach ($other in @(
            'https://github.com/gameforgecollective/GW2Citadel',
            'https://github.com/Silly-Rabbit-Games-Studio/RabbitRunCompanion-copy',
            'http://github.com/Silly-Rabbit-Games-Studio/RabbitRunCompanion',
            'https://example.org/Silly-Rabbit-Games-Studio/RabbitRunCompanion',
            'https://github.com:444/Silly-Rabbit-Games-Studio/RabbitRunCompanion'
        )) {
            (Test-RabbitRunCompanionRepositoryUrl -Url "$other/$assetPath") | Should Be $false
            (Test-RabbitRunCompanionOwnedReleaseAssetUrl -Url "$other/$assetPath" -AssetName 'RabbitRunCompanion.exe') | Should Be $false
        }
        (Test-RabbitRunCompanionOwnedReleaseAssetUrl -Url "$repo/$assetPath" -AssetName 'different.dll') | Should Be $false
    }

    It 'validates offer versions and rejects the former publisher in both manifest formats' {
        $repo = 'https://github.com/Silly-Rabbit-Games-Studio/RabbitRunCompanion'
        $manifestDirectory = Join-Path $PSScriptRoot '..\..\artifacts\manifests'
        $release = Get-Content (Join-Path $manifestDirectory 'RabbitRunCompanion-visible-marker-preview.json') -Raw | ConvertFrom-Json
        $components = Get-Content (Join-Path $manifestDirectory 'RabbitRunCompanion-patcher2-preview.json') -Raw | ConvertFrom-Json
        $release.repositoryOrigin = 'https://github.com/gameforgecollective/GW2Citadel'
        $components.repositoryOrigin = $release.repositoryOrigin
        (Test-RabbitRunCompanionManifest $release) | Should Be $false
        (Test-RabbitRunCompanionPatcher2Manifest $components) | Should Be $false

        $release.repositoryOrigin = $repo
        $release.updateFeedUrl = "$repo/releases/latest/download/RabbitRunCompanion-visible-marker-preview.json"
        $release.release.downloadUrl = "$repo/releases/download/v0.2.9.5/RabbitRunCompanion.zip"
        $release.release.version = '0.2.9.5'
        (Test-RabbitRunCompanionManifest $release) | Should Be $true
        $release.release.version = '0.2.9.5-extra'
        (Test-RabbitRunCompanionManifest $release) | Should Be $false
    }
}
