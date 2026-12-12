[CmdletBinding()]
param(
    [string]$GamePath,
    [switch]$CheckOnly,
    [switch]$Restore,
    [switch]$LibraryMode,
    [switch]$RunUpdateScheduler,
    [switch]$RunProductionUpdateCheck,
    [switch]$InstallPendingUpdate,
    [switch]$RecoverIncompleteUpdate,
    [switch]$ApplyCompatibilityGate,
    [switch]$SimplifyInstallation,
    [int]$MaximumUpdateChecks = 0,
    [string]$ManifestPath,
    [string]$SignaturePath,
    [string]$Patcher2ManifestPath,
    [string]$Patcher2SignaturePath,
    [string]$PublicKeyPath,
    [string]$CurrentVersion = '',
    [string]$InstallRoot,
    [string]$UpdaterRoot,
    [string]$CompatibilityStatePath,
    [string]$PendingPlanPath,
    [string]$MigrationConsentPath,
    [string]$MigrationConsentSha256,
    [string]$ArcDpsConsentPipeName,
    [int]$WaitForProcessId = 0,
    [string]$RelaunchPath
)

$ErrorActionPreference = 'Stop'
$script:RabbitRunCompanionScriptRoot = [IO.Path]::GetDirectoryName($MyInvocation.MyCommand.Path)
if (-not [string]::IsNullOrWhiteSpace($ManifestPath) -and [string]::IsNullOrWhiteSpace($SignaturePath)) { $SignaturePath = "$ManifestPath.sig" }
if ([string]::IsNullOrWhiteSpace($PublicKeyPath)) {
    $patcher2PublicKey = Join-Path $script:RabbitRunCompanionScriptRoot 'trust\patcher2-signing-public.cer'
    $legacyPreviewPublicKey = Join-Path $script:RabbitRunCompanionScriptRoot 'trust\visible-marker-preview-signing-public.cer'
    $PublicKeyPath = if (Test-Path -LiteralPath $patcher2PublicKey -PathType Leaf) { $patcher2PublicKey } else { $legacyPreviewPublicKey }
}
if ([string]::IsNullOrWhiteSpace($InstallRoot)) { $InstallRoot = $script:RabbitRunCompanionScriptRoot }
$script:RabbitRunCompanionRepositoryOrigin = 'https://github.com/Silly-Rabbit-Games-Studio/RabbitRunCompanion'
$script:RabbitRunCompanionPreviewPublicKeySha256 = '54A83EC0A3614FCCE02029AFE0CC58ECA85BD85392E70B92D31DA35143462638'
$script:RabbitRunCompanionKnownBridgeHash = 'FEEF82565BCA5F0ED72B3CB7C997C9D3BF70F8522E1BA4A6450A9E3B55BC2BA4'
$script:RabbitRunCompanionUpdateInterval = [timespan]::FromMinutes(20)
$script:ArcDpsVersionUrl = 'https://www.deltaconnected.com/arcdps/x64/d3d11.dll.version'
$script:ArcDpsMd5Url = 'https://www.deltaconnected.com/arcdps/x64/d3d11.dll.md5sum'
$script:ArcDpsDownloadUrl = 'https://www.deltaconnected.com/arcdps/x64/d3d11.dll'
$script:GW2BuildUrl = 'https://api.guildwars2.com/v2/build'
$script:Patcher2ManifestFeedUrl = "$script:RabbitRunCompanionRepositoryOrigin/releases/latest/download/RabbitRunCompanion-patcher2-preview.json"
$script:RabbitRunCompanionSupersededProviders = @(
    'arcdps_bridge.dll',
    'd3d9_arcdps_table.dll',
    'arcdps_unofficial_extras.dll'
)
$script:RabbitRunCompanionSupersededProviderConfigurations = @(
    'arcdps_bridge.ini',
    'arcdps_table.ini',
    'arcdps_unofficial_extras.ini'
)
$script:RequiredCompatibilityComponents = @(
    'arcDPS', 'bridge', 'healing', 'boon', 'extras',
    'companionClient', 'recognitionData', 'cacheSchema'
)
$script:CompatibilityComponentScopes = @{
    arcDPS = 'game'; bridge = 'game'; healing = 'game'; boon = 'game'; extras = 'game'
    companionClient = 'install'; recognitionData = 'data'; cacheSchema = 'data'
}
$script:CompatibilityComponentPaths = @{
    arcDPS = 'd3d11.dll'; bridge = 'arcdps_bridge.dll'
    healing = 'bin64\healing.dll'; boon = 'bin64\boon.dll'; extras = 'bin64\extras.dll'
    companionClient = 'RabbitRunCompanion.dll'
    recognitionData = 'marker-cache\recognition\approved.bin'
    cacheSchema = 'marker-cache\cache-schema.json'
}
$script:ProviderBinaryPolicies = @{
    arcDPS = @{ MaximumBytes = 67108864; RequiredExports = @('D3D11CreateDevice') }
    bridge = @{ MaximumBytes = 16777216; RequiredExports = @('get_init_addr', 'get_release_addr') }
    healing = @{ MaximumBytes = 33554432; RequiredExports = @('get_init_addr') }
    boon = @{ MaximumBytes = 33554432; RequiredExports = @('get_init_addr') }
    extras = @{ MaximumBytes = 33554432; RequiredExports = @('get_init_addr') }
}

function Get-RabbitRunCompanionBundledPublicKeyPath {
    $patcher2 = Join-Path $script:RabbitRunCompanionScriptRoot 'trust\patcher2-signing-public.cer'
    if (Test-Path -LiteralPath $patcher2 -PathType Leaf) { return $patcher2 }
    Join-Path $script:RabbitRunCompanionScriptRoot 'trust\visible-marker-preview-signing-public.cer'
}

function Get-RabbitRunCompanionUpdaterRoot {
    $localData = [Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)
    if ([string]::IsNullOrWhiteSpace($localData)) {
        throw 'A private local application-data directory is required for update staging.'
    }
    Join-Path $localData 'RabbitRunCompanion\Updater'
}

function Test-RabbitRunCompanionRepositoryUrl {
    param([Parameter(Mandatory = $true)][string]$Url)

    try { $uri = [uri]$Url } catch { return $false }
    if (-not $uri.IsAbsoluteUri -or $uri.Scheme -cne 'https' -or $uri.Host -cne 'github.com' -or $uri.Port -ne 443 -or
        $uri.UserInfo -or $uri.Fragment -or $uri.Query) { return $false }
    $path = $uri.AbsolutePath.TrimEnd('/')
    $expected = ([uri]$script:RabbitRunCompanionRepositoryOrigin).AbsolutePath
    return $path -ceq $expected -or $path.StartsWith("$expected/", [StringComparison]::Ordinal)
}

function Test-RabbitRunCompanionSha256 {
    param([AllowNull()][string]$Value)
    return -not [string]::IsNullOrWhiteSpace($Value) -and $Value -cmatch '^[A-Fa-f0-9]{64}$'
}

function Test-RabbitRunCompanionOwnedReleaseAssetUrl {
    param(
        [Parameter(Mandatory = $true)][string]$Url,
        [Parameter(Mandatory = $true)][string]$AssetName
    )

    try { $uri = [uri]$Url } catch { return $false }
    if (-not $uri.IsAbsoluteUri -or $uri.Scheme -cne 'https' -or
        $uri.Host -cne 'github.com' -or $uri.Port -ne 443 -or
        -not [string]::IsNullOrEmpty($uri.Query) -or
        -not [string]::IsNullOrEmpty($uri.Fragment) -or
        -not [string]::IsNullOrEmpty($uri.UserInfo)) { return $false }

    $segments = @($uri.AbsolutePath.Split('/', [StringSplitOptions]::RemoveEmptyEntries))
    $repositoryPath = ([uri]$script:RabbitRunCompanionRepositoryOrigin).AbsolutePath
    if ($segments.Count -ne 6 -or
        $uri.AbsolutePath -cne "$repositoryPath/releases/download/$($segments[4])/$($segments[5])") { return $false }
    $tag = [uri]::UnescapeDataString($segments[4])
    $fileName = [uri]::UnescapeDataString($segments[5])
    return $tag -cmatch '^[A-Za-z0-9][A-Za-z0-9._-]*$' -and
        $tag -cne '.' -and $tag -cne '..' -and
        [uri]::EscapeDataString($tag) -ceq $segments[4] -and
        $fileName -ceq $AssetName -and
        [uri]::EscapeDataString($fileName) -ceq $segments[5]
}

function Test-RabbitRunCompanionPatcher2Manifest {
    param([Parameter(Mandatory = $true)]$Manifest)

    try {
        $detachedSignature = [string]$Manifest.signature.detachedSignature
        if ($Manifest.manifestVersion -ne 2 -or
            $Manifest.repositoryOrigin -cne $script:RabbitRunCompanionRepositoryOrigin -or
            $Manifest.signature.algorithm -cne 'ECDSA_P256_SHA256' -or
            $Manifest.signature.publicKeySha256 -cne $script:RabbitRunCompanionPreviewPublicKeySha256 -or
            [string]::IsNullOrWhiteSpace($detachedSignature) -or
            [IO.Path]::GetFileName($detachedSignature) -cne $detachedSignature -or
            -not $detachedSignature.EndsWith('.json.sig', [StringComparison]::Ordinal)) { return $false }
        if ($Manifest.published -isnot [bool]) { return $false }
        if ($Manifest.published -eq $false -and
            -not ([string]$Manifest.dataClassification).StartsWith('non-production', [StringComparison]::OrdinalIgnoreCase)) { return $false }

        $assets = @($Manifest.ownedAssets)
        $names = @($assets | ForEach-Object { [string]$_.name })
        if ($assets.Count -ne 2 -or @($names | Select-Object -Unique).Count -ne 2 -or
            $names -ccontains 'd3d11.dll' -or
            $names -cnotcontains 'RabbitRunCompanion.exe' -or
            $names -cnotcontains 'arcdps_rabbitrun.dll') { return $false }

        $targets = @{
            'RabbitRunCompanion.exe' = 'install\RabbitRunCompanion.exe'
            'arcdps_rabbitrun.dll' = 'game\arcdps_rabbitrun.dll'
        }
        foreach ($asset in $assets) {
            if (-not (Test-RabbitRunCompanionOwnedReleaseAssetUrl -Url ([string]$asset.downloadUrl) -AssetName ([string]$asset.name)) -or
                -not (Test-RabbitRunCompanionSha256 -Value ([string]$asset.sha256)) -or
                $asset.size -is [bool] -or [long]$asset.size -le 0 -or
                [string]$asset.target -cne $targets[[string]$asset.name] -or
                $asset.compatibleGw2Build.minimum -is [bool] -or
                $asset.compatibleGw2Build.maximum -is [bool] -or
                [long]$asset.compatibleGw2Build.minimum -le 0 -or
                [long]$asset.compatibleGw2Build.maximum -lt [long]$asset.compatibleGw2Build.minimum) { return $false }
        }

        $evidenceSets = @($Manifest.compatibilityEvidence | Where-Object { $null -ne $_ })
        if ($Manifest.published -eq $true -and $evidenceSets.Count -eq 0) { return $false }
        $evidenceBuilds = @($evidenceSets | ForEach-Object { [string]$_.gameBuild })
        if (@($evidenceBuilds | Select-Object -Unique).Count -ne $evidenceBuilds.Count) { return $false }
        $extensionAsset = @($assets | Where-Object { $_.name -ceq 'arcdps_rabbitrun.dll' }) | Select-Object -First 1
        foreach ($evidence in $evidenceSets) {
            $fields = @($evidence.PSObject.Properties.Name)
            if ($fields.Count -ne 4 -or
                $fields -cnotcontains 'gameBuild' -or
                $fields -cnotcontains 'officialArcDpsSha256' -or
                $fields -cnotcontains 'ownedExtensionSha256' -or
                $fields -cnotcontains 'companionProtocol' -or
                -not (Test-RabbitRunCompanionSha256 -Value ([string]$evidence.officialArcDpsSha256)) -or
                -not (Test-RabbitRunCompanionSha256 -Value ([string]$evidence.ownedExtensionSha256)) -or
                [string]$evidence.ownedExtensionSha256 -cne [string]$extensionAsset.sha256 -or
                $evidence.companionProtocol -is [bool] -or
                $evidence.companionProtocol -isnot [ValueType] -or
                [long]$evidence.companionProtocol -ne 2) { return $false }
            $numericBuild = [long]0
            if (-not [long]::TryParse(
                [string]$evidence.gameBuild,
                [Globalization.NumberStyles]::None,
                [Globalization.CultureInfo]::InvariantCulture,
                [ref]$numericBuild) -or $numericBuild -le 0) { return $false }
            foreach ($asset in $assets) {
                if ($numericBuild -lt [long]$asset.compatibleGw2Build.minimum -or
                    $numericBuild -gt [long]$asset.compatibleGw2Build.maximum) { return $false }
            }
        }

        $optionalLegacyProviders = @($Manifest.optionalLegacyProviders)
        if ($optionalLegacyProviders.Count -ne 1) { return $false }
        $optionalHealing = $optionalLegacyProviders[0]

        return $Manifest.officialProvider.name -ceq 'd3d11.dll' -and
            $Manifest.officialProvider.ownedByRabbitRunCompanion -eq $false -and
            [string]$Manifest.officialProvider.downloadUrl -ceq $script:ArcDpsDownloadUrl -and
            $Manifest.officialProvider.requiresUserConfirmation -eq $true -and
            $Manifest.officialProvider.requiresUserConfirmation -is [bool] -and
            $optionalHealing.name -ceq 'arcdps_healing_stats.dll' -and
            $optionalHealing.required -eq $false -and
            $optionalHealing.required -is [bool] -and
            $optionalHealing.ownedByRabbitRunCompanion -eq $false -and
            $optionalHealing.ownedByRabbitRunCompanion -is [bool] -and
            $optionalHealing.migrationAction -ceq 'preserve' -and
            $optionalHealing.liveReception -ceq 'not provided by owned extension'
    }
    catch { return $false }
}

function Assert-RabbitRunCompanionPatcher2Manifest {
    param([Parameter(Mandatory = $true)]$Manifest)

    if (-not (Test-RabbitRunCompanionPatcher2Manifest -Manifest $Manifest)) {
        throw 'The Patcher 2 manifest failed its fixed-origin, ownership, size, SHA-256, or GW2-build validation.'
    }
}

function Read-RabbitRunCompanionPatcher2Manifest {
    param([Parameter(Mandatory = $true)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Patcher 2 manifest not found: $Path" }
    $manifest = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json
    Assert-RabbitRunCompanionPatcher2Manifest -Manifest $manifest
    return $manifest
}

function Get-RabbitRunCompanionVerifiedPatcher2Manifest {
    param(
        [Parameter(Mandatory = $true)][string]$ManifestPath,
        [Parameter(Mandatory = $true)][string]$SignaturePath,
        [Parameter(Mandatory = $true)][string]$PublicKeyPath,
        [scriptblock]$AfterSnapshotAction
    )

    $manifestBytes = [IO.File]::ReadAllBytes($ManifestPath)
    $signatureBytes = [IO.File]::ReadAllBytes($SignaturePath)
    $publicKeyBytes = [IO.File]::ReadAllBytes($PublicKeyPath)
    if ($AfterSnapshotAction) { & $AfterSnapshotAction }
    Assert-RabbitRunCompanionManifestBytesSignature -ManifestBytes $manifestBytes -SignatureBytes $signatureBytes -PublicKeyBytes $publicKeyBytes
    $manifestJson = [Text.UTF8Encoding]::new($false, $true).GetString($manifestBytes)
    if ($manifestJson.Length -gt 0 -and $manifestJson[0] -eq [char]0xFEFF) { $manifestJson = $manifestJson.Substring(1) }
    $manifest = $manifestJson | ConvertFrom-Json
    Assert-RabbitRunCompanionPatcher2Manifest -Manifest $manifest
    $manifest | Add-Member -NotePropertyName '_verifiedManifestBytes' -NotePropertyValue $manifestBytes -Force
    $manifest | Add-Member -NotePropertyName '_verifiedSignatureBytes' -NotePropertyValue $signatureBytes -Force
    return $manifest
}

function Get-RabbitRunCompanionVerifiedRemotePatcher2Manifest {
    param(
        [Parameter(Mandatory = $true)][string]$PublicKeyPath,
        [Parameter(Mandatory = $true)][string]$WorkRoot,
        [scriptblock]$DownloadAction
    )

    if (-not $DownloadAction) {
        $DownloadAction = { param($uri, $destination) Invoke-WebRequest -UseBasicParsing -Uri $uri -OutFile $destination }
    }
    New-Item -ItemType Directory -Path $WorkRoot -Force | Out-Null
    $manifestTemp = Join-Path $WorkRoot ('patcher2-' + [guid]::NewGuid().ToString('N') + '.json')
    $signatureTemp = "$manifestTemp.sig"
    try {
        & $DownloadAction $script:Patcher2ManifestFeedUrl $manifestTemp
        & $DownloadAction "$script:Patcher2ManifestFeedUrl.sig" $signatureTemp
        return Get-RabbitRunCompanionVerifiedPatcher2Manifest -ManifestPath $manifestTemp -SignaturePath $signatureTemp -PublicKeyPath $PublicKeyPath
    }
    finally {
        if (Test-Path -LiteralPath $manifestTemp) { Remove-Item -LiteralPath $manifestTemp -Force }
        if (Test-Path -LiteralPath $signatureTemp) { Remove-Item -LiteralPath $signatureTemp -Force }
    }
}

function Save-RabbitRunCompanionVerifiedPatcher2ManifestSnapshot {
    param(
        [Parameter(Mandatory = $true)]$Manifest,
        [Parameter(Mandatory = $true)][string]$UpdaterRoot,
        [Parameter(Mandatory = $true)][string]$PublicKeyPath
    )

    if (-not $Manifest._verifiedManifestBytes -or -not $Manifest._verifiedSignatureBytes) {
        throw 'Only an already verified signed owned manifest can be snapshotted.'
    }
    $root = Join-Path ([IO.Path]::GetFullPath($UpdaterRoot)) 'verified-owned-manifest'
    New-Item -ItemType Directory -Path $root -Force | Out-Null
    $manifestPath = Join-Path $root 'manifest.json'
    $signaturePath = Join-Path $root 'manifest.json.sig'
    $manifestIncoming = "$manifestPath.$([guid]::NewGuid().ToString('N')).tmp"
    $signatureIncoming = "$signaturePath.$([guid]::NewGuid().ToString('N')).tmp"
    try {
        [IO.File]::WriteAllBytes($manifestIncoming, [byte[]]$Manifest._verifiedManifestBytes)
        [IO.File]::WriteAllBytes($signatureIncoming, [byte[]]$Manifest._verifiedSignatureBytes)
        Move-Item -LiteralPath $signatureIncoming -Destination $signaturePath -Force
        Move-Item -LiteralPath $manifestIncoming -Destination $manifestPath -Force
        Get-RabbitRunCompanionVerifiedPatcher2Manifest -ManifestPath $manifestPath -SignaturePath $signaturePath -PublicKeyPath $PublicKeyPath | Out-Null
        return [pscustomobject]@{ ManifestPath = $manifestPath; SignaturePath = $signaturePath }
    }
    finally {
        foreach ($path in @($manifestIncoming, $signatureIncoming)) {
            if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force }
        }
    }
}

function New-RabbitRunCompanionUnknownBuildDecisions {
    param([AllowEmptyString()][string]$GameBuild = '')

    $observed = if ([string]::IsNullOrWhiteSpace($GameBuild)) { 'unknown' } else { $GameBuild }
    $checkedAt = [datetimeoffset]::UtcNow.ToString('O')
    $pending = {
        param([string]$reason, [string]$requiredVersion)
        [ordered]@{ state = 'Pending'; reason = $reason; observedVersion = $observed; requiredVersion = $requiredVersion; checkedAt = $checkedAt; canRun = $false }
    }
    $safe = {
        param([string]$reason, [string]$requiredVersion)
        [ordered]@{ state = 'Compatible'; reason = $reason; observedVersion = $observed; requiredVersion = $requiredVersion; checkedAt = $checkedAt; canRun = $true }
    }

    [ordered]@{
        gw2Build = & $pending 'GW2 build is not present in a signed compatibility decision.' 'signed compatible GW2 build'
        officialArcDps = & $pending 'Official arcDPS compatibility has not been confirmed for this GW2 build.' 'signed compatible GW2 build'
        extension = & $pending 'Owned combat extension is paused until a signed compatible build is available.' 'signed compatible GW2 build'
        companionProtocol = & $pending 'Combat protocol is paused with the owned extension.' 'protocol 2 on a compatible extension'
        mumbleLink = & $safe 'MumbleLink is read-only and remains available while combat compatibility is pending.' 'supported MumbleLink parser'
        apiCache = & $safe 'ArenaNet API and local cache features remain available while combat is paused.' 'current installed schema'
        recognitionData = & $safe 'Signed recognition data remains usable independently of live combat.' 'current signed recognition data'
        reportSchema = & $safe 'Previously saved reports remain readable while live combat is paused.' 'current report schema'
    }
}

function New-RabbitRunCompanionVerifiedBuildDecisions {
    param(
        [Parameter(Mandatory = $true)][string]$GameBuild,
        [Parameter(Mandatory = $true)]$Evidence
    )

    $decisions = New-RabbitRunCompanionUnknownBuildDecisions -GameBuild $GameBuild
    $reasons = @{
        gw2Build = 'The observed GW2 build exactly matches signed compatibility evidence.'
        officialArcDps = 'The installed official arcDPS bytes match the signed SHA-256 evidence.'
        extension = 'The installed owned combat extension and client match the signed owned assets.'
        companionProtocol = 'The signed compatible extension declares companion protocol 2.'
    }
    foreach ($name in @('gw2Build', 'officialArcDps', 'extension', 'companionProtocol')) {
        $decisions[$name].state = 'Compatible'
        $decisions[$name].reason = $reasons[$name]
        $decisions[$name].canRun = $true
    }
    $decisions.gw2Build.requiredVersion = $GameBuild
    $decisions.officialArcDps.observedVersion = [string]$Evidence.officialArcDpsSha256
    $decisions.officialArcDps.requiredVersion = [string]$Evidence.officialArcDpsSha256
    $decisions.extension.observedVersion = [string]$Evidence.ownedExtensionSha256
    $decisions.extension.requiredVersion = [string]$Evidence.ownedExtensionSha256
    $decisions.companionProtocol.observedVersion = '2'
    $decisions.companionProtocol.requiredVersion = '2'
    return $decisions
}

function Test-RabbitRunCompanionPatcher2StateAuthorizesBuild {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$GameBuild
    )

    try {
        $state = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json
        if ([string]$state.gw2Build.observedVersion -cne $GameBuild) { return $false }
        foreach ($name in @('gw2Build', 'officialArcDps', 'extension', 'companionProtocol')) {
            if ([string]$state.$name.state -cne 'Compatible' -or $state.$name.canRun -ne $true -or $state.$name.canRun -isnot [bool]) {
                return $false
            }
        }
        return $true
    }
    catch { return $false }
}

function Invoke-RabbitRunCompanionPatcher2CompatibilityPromotion {
    param(
        [Parameter(Mandatory = $true)]$Manifest,
        [Parameter(Mandatory = $true)][string]$GameBuild,
        [Parameter(Mandatory = $true)][string]$GamePath,
        [Parameter(Mandatory = $true)][string]$InstallRoot,
        [Parameter(Mandatory = $true)][string]$CompatibilityStatePath,
        [IO.FileStream]$ClientReadStream
    )

    if ($Manifest.published -ne $true -or
        -not $Manifest._verifiedManifestBytes -or
        -not $Manifest._verifiedSignatureBytes) { return $false }
    $evidenceSets = @($Manifest.compatibilityEvidence | Where-Object { [string]$_.gameBuild -ceq $GameBuild })
    if ($evidenceSets.Count -ne 1) { return $false }
    $evidence = $evidenceSets[0]
    $officialPath = Join-Path $GamePath 'd3d11.dll'
    $extensionPath = Join-Path $GamePath 'arcdps_rabbitrun.dll'
    $clientPath = Join-Path $InstallRoot 'RabbitRunCompanion.exe'
    foreach ($path in @($officialPath, $extensionPath, $clientPath)) {
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $false }
    }
    if (-not (Test-RabbitRunCompanionProviderBinary -Name 'arcDPS' -Path $officialPath) -or
        -not (Test-RabbitRunCompanionProviderBinary -Name 'bridge' -Path $extensionPath)) { return $false }

    $ownedPaths = @{
        'RabbitRunCompanion.exe' = $clientPath
        'arcdps_rabbitrun.dll' = $extensionPath
    }
    foreach ($asset in @($Manifest.ownedAssets)) {
        $path = $ownedPaths[[string]$asset.name]
        $observedSize = if ([string]$asset.name -ceq 'RabbitRunCompanion.exe' -and $ClientReadStream) {
            $ClientReadStream.Length
        }
        else { (Get-Item -LiteralPath $path).Length }
        $observedSha256 = if ([string]$asset.name -ceq 'RabbitRunCompanion.exe' -and $ClientReadStream) {
            $position = $ClientReadStream.Position
            try {
                $ClientReadStream.Position = 0
                $hashAlgorithm = [Security.Cryptography.SHA256]::Create()
                try { [BitConverter]::ToString($hashAlgorithm.ComputeHash($ClientReadStream)).Replace('-', '') }
                finally { $hashAlgorithm.Dispose() }
            }
            finally { $ClientReadStream.Position = $position }
        }
        else { (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash }
        if (-not $path -or
            $observedSize -ne [long]$asset.size -or
            $observedSha256 -cne [string]$asset.sha256) { return $false }
    }
    if ((Get-FileHash -LiteralPath $officialPath -Algorithm SHA256).Hash -cne [string]$evidence.officialArcDpsSha256 -or
        (Get-FileHash -LiteralPath $extensionPath -Algorithm SHA256).Hash -cne [string]$evidence.ownedExtensionSha256 -or
        [long]$evidence.companionProtocol -ne 2) { return $false }

    Write-RabbitRunCompanionPatcher2State -Path $CompatibilityStatePath -Decisions (New-RabbitRunCompanionVerifiedBuildDecisions -GameBuild $GameBuild -Evidence $evidence) | Out-Null
    return $true
}

function Write-RabbitRunCompanionPatcher2State {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)]$Decisions,
        [object[]]$PendingProviders = @()
    )

    $requiredDecisions = @('gw2Build', 'officialArcDps', 'extension', 'companionProtocol', 'mumbleLink', 'apiCache', 'recognitionData', 'reportSchema')
    $decisionNames = if ($Decisions -is [Collections.IDictionary]) {
        @($Decisions.Keys | ForEach-Object { [string]$_ })
    }
    else {
        @($Decisions.PSObject.Properties.Name)
    }
    if ($decisionNames.Count -ne $requiredDecisions.Count -or
        @($decisionNames | Select-Object -Unique).Count -ne $requiredDecisions.Count) {
        throw 'Patcher 2 state requires exactly eight unique component decisions.'
    }
    foreach ($required in $requiredDecisions) {
        if ($decisionNames -cnotcontains $required) { throw "Patcher 2 state is missing the $required decision." }
        $decision = if ($Decisions -is [Collections.IDictionary]) { $Decisions[$required] } else { $Decisions.$required }
        if ($null -eq $decision -or
            @('Compatible', 'Pending', 'Blocked') -cnotcontains [string]$decision.state -or
            [string]::IsNullOrWhiteSpace([string]$decision.reason) -or
            [string]::IsNullOrWhiteSpace([string]$decision.observedVersion) -or
            [string]::IsNullOrWhiteSpace([string]$decision.requiredVersion) -or
            $decision.canRun -isnot [bool] -or
            [bool]$decision.canRun -ne ([string]$decision.state -ceq 'Compatible')) {
            throw "The $required compatibility decision is invalid."
        }
        $parsedCheckedAt = [datetimeoffset]::MinValue
        if (-not [datetimeoffset]::TryParse(
            [string]$decision.checkedAt,
            [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::RoundtripKind,
            [ref]$parsedCheckedAt) -or $parsedCheckedAt -eq [datetimeoffset]::MinValue) {
            throw "The $required compatibility decision has an invalid checkedAt value."
        }
    }

    $existing = $null
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        try { $existing = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json } catch { $existing = $null }
    }

    $providers = @($PendingProviders | Where-Object { $null -ne $_ })
    $providersWerePreserved = $false
    if ($providers.Count -eq 0 -and $existing -and $existing.pending) {
        $providers = @($existing.pending.providers | Where-Object { $null -ne $_ })
        $providersWerePreserved = $providers.Count -gt 0
    }
    if ($providers.Count -gt 0) {
        $providerNames = @($providers | ForEach-Object { [string]$_.name })
        $invalidProviderPlan = $providers.Count -ne 2 -or
            @($providerNames | Select-Object -Unique).Count -ne 2 -or
            $providerNames -cnotcontains 'official arcDPS' -or
            $providerNames -cnotcontains 'owned extension'
        foreach ($provider in $providers) {
            if ([string]::IsNullOrWhiteSpace([string]$provider.stagedPath) -or
                -not (Test-RabbitRunCompanionSha256 -Value ([string]$provider.sha256))) {
                $invalidProviderPlan = $true
            }
        }
        if ($invalidProviderPlan -and $providersWerePreserved) {
            $providers = @()
        }
        elseif ($invalidProviderPlan) {
            throw 'A Patcher 2 provider plan must contain exactly official arcDPS and the owned extension with complete staging evidence.'
        }
    }

    $state = [ordered]@{ schemaVersion = 1 }
    foreach ($name in $requiredDecisions) {
        $state[$name] = if ($Decisions -is [Collections.IDictionary]) { $Decisions[$name] } else { $Decisions.$name }
    }
    $state.pending = [ordered]@{ providers = $providers }
    Write-RabbitRunCompanionDurableJson -Path $Path -Value $state
    return [pscustomobject]$state
}

function Initialize-RabbitRunCompanionPatcher2CheckState {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [AllowEmptyString()][string]$GameBuild = ''
    )

    $observed = if ([string]::IsNullOrWhiteSpace($GameBuild)) { 'unknown' } else { $GameBuild }
    $existing = $null
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        try { $existing = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json } catch { $existing = $null }
    }
    if ($existing -and [string]$existing.gw2Build.observedVersion -ceq $observed) {
        $existingDecisions = [ordered]@{}
        foreach ($name in @('gw2Build', 'officialArcDps', 'extension', 'companionProtocol', 'mumbleLink', 'apiCache', 'recognitionData', 'reportSchema')) {
            if ($existing.PSObject.Properties[$name]) { $existingDecisions[$name] = $existing.$name }
        }
        try {
            # Validation occurs before deciding an existing same-build gate is reusable.
            Write-RabbitRunCompanionPatcher2State -Path $Path -Decisions $existingDecisions | Out-Null
            return
        }
        catch { }
    }
    Write-RabbitRunCompanionPatcher2State -Path $Path -Decisions (New-RabbitRunCompanionUnknownBuildDecisions -GameBuild $GameBuild) | Out-Null
}

function Read-RabbitRunCompanionManifest {
    param([Parameter(Mandatory = $true)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Compatibility manifest not found: $Path" }
    $manifest = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json
    Assert-RabbitRunCompanionManifest -Manifest $manifest
    return $manifest
}

function Test-RabbitRunCompanionManifestSignature {
    param(
        [Parameter(Mandatory = $true)][string]$ManifestPath,
        [Parameter(Mandatory = $true)][string]$SignaturePath,
        [Parameter(Mandatory = $true)][string]$PublicKeyPath
    )

    try {
        if (-not (Test-Path -LiteralPath $ManifestPath -PathType Leaf) -or
            -not (Test-Path -LiteralPath $SignaturePath -PathType Leaf) -or
            -not (Test-Path -LiteralPath $PublicKeyPath -PathType Leaf)) { return $false }
        return Test-RabbitRunCompanionManifestBytesSignature `
            -ManifestBytes ([IO.File]::ReadAllBytes($ManifestPath)) `
            -SignatureBytes ([IO.File]::ReadAllBytes($SignaturePath)) `
            -PublicKeyBytes ([IO.File]::ReadAllBytes($PublicKeyPath))
    }
    catch { return $false }
}

function Test-RabbitRunCompanionManifestBytesSignature {
    param(
        [Parameter(Mandatory = $true)][byte[]]$ManifestBytes,
        [Parameter(Mandatory = $true)][byte[]]$SignatureBytes,
        [Parameter(Mandatory = $true)][byte[]]$PublicKeyBytes
    )

    try {
        $hasher = [Security.Cryptography.SHA256]::Create()
        try {
            $publicKeyHash = [BitConverter]::ToString($hasher.ComputeHash($PublicKeyBytes)).Replace('-', '')
        }
        finally { $hasher.Dispose() }
        if ($publicKeyHash -cne $script:RabbitRunCompanionPreviewPublicKeySha256) { return $false }
        $certificate = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($PublicKeyBytes)
        try {
            $ecdsa = [System.Security.Cryptography.X509Certificates.ECDsaCertificateExtensions]::GetECDsaPublicKey($certificate)
            if (-not $ecdsa) { return $false }
            try {
                return $ecdsa.VerifyData(
                    $ManifestBytes,
                    $SignatureBytes,
                    [System.Security.Cryptography.HashAlgorithmName]::SHA256)
            }
            finally { $ecdsa.Dispose() }
        }
        finally { $certificate.Dispose() }
    }
    catch { return $false }
}

function Assert-RabbitRunCompanionManifestBytesSignature {
    param(
        [Parameter(Mandatory = $true)][byte[]]$ManifestBytes,
        [Parameter(Mandatory = $true)][byte[]]$SignatureBytes,
        [Parameter(Mandatory = $true)][byte[]]$PublicKeyBytes
    )

    if (-not (Test-RabbitRunCompanionManifestBytesSignature -ManifestBytes $ManifestBytes -SignatureBytes $SignatureBytes -PublicKeyBytes $PublicKeyBytes)) {
        throw 'The compatibility manifest is unsigned, tampered, or not signed by the pinned preview release key.'
    }
}

function Assert-RabbitRunCompanionManifestSignature {
    param(
        [Parameter(Mandatory = $true)][string]$ManifestPath,
        [Parameter(Mandatory = $true)][string]$SignaturePath,
        [Parameter(Mandatory = $true)][string]$PublicKeyPath
    )
    if (-not (Test-RabbitRunCompanionManifestSignature -ManifestPath $ManifestPath -SignaturePath $SignaturePath -PublicKeyPath $PublicKeyPath)) {
        throw 'The compatibility manifest is unsigned, tampered, or not signed by the pinned preview release key.'
    }
}

function Get-RabbitRunCompanionVerifiedManifest {
    param(
        [Parameter(Mandatory = $true)][string]$ManifestPath,
        [Parameter(Mandatory = $true)][string]$SignaturePath,
        [Parameter(Mandatory = $true)][string]$PublicKeyPath
    )
    $manifestBytes = [IO.File]::ReadAllBytes($ManifestPath)
    $signatureBytes = [IO.File]::ReadAllBytes($SignaturePath)
    $publicKeyBytes = [IO.File]::ReadAllBytes($PublicKeyPath)
    Assert-RabbitRunCompanionManifestBytesSignature -ManifestBytes $manifestBytes -SignatureBytes $signatureBytes -PublicKeyBytes $publicKeyBytes
    $manifestJson = [Text.UTF8Encoding]::new($false, $true).GetString($manifestBytes)
    if ($manifestJson.Length -gt 0 -and $manifestJson[0] -eq [char]0xFEFF) { $manifestJson = $manifestJson.Substring(1) }
    $manifest = $manifestJson | ConvertFrom-Json
    Assert-RabbitRunCompanionManifest -Manifest $manifest
    $manifest | Add-Member -NotePropertyName '_verifiedManifestBytes' -NotePropertyValue $manifestBytes -Force
    $manifest | Add-Member -NotePropertyName '_verifiedSignatureBytes' -NotePropertyValue $signatureBytes -Force
    return $manifest
}

function Save-RabbitRunCompanionVerifiedManifestSnapshot {
    param(
        [Parameter(Mandatory = $true)]$Manifest,
        [Parameter(Mandatory = $true)][string]$UpdaterRoot,
        [Parameter(Mandatory = $true)][string]$PublicKeyPath
    )

    if (-not $Manifest._verifiedManifestBytes -or -not $Manifest._verifiedSignatureBytes) {
        throw 'Verified manifest evidence is unavailable for the pending update.'
    }
    $snapshotRoot = Join-Path $UpdaterRoot ('verified-manifests\' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $snapshotRoot -Force | Out-Null
    $manifestPath = Join-Path $snapshotRoot 'manifest.json'
    $signaturePath = "$manifestPath.sig"
    [IO.File]::WriteAllBytes($manifestPath, [byte[]]$Manifest._verifiedManifestBytes)
    [IO.File]::WriteAllBytes($signaturePath, [byte[]]$Manifest._verifiedSignatureBytes)
    Assert-RabbitRunCompanionManifestSignature -ManifestPath $manifestPath -SignaturePath $signaturePath -PublicKeyPath $PublicKeyPath
    return [pscustomobject]@{ ManifestPath = $manifestPath; SignaturePath = $signaturePath }
}

function Test-RabbitRunCompanionManifest {
    param([Parameter(Mandatory = $true)]$Manifest)

    try {
        if ($Manifest.repositoryOrigin -cne $script:RabbitRunCompanionRepositoryOrigin) { return $false }
        if ($Manifest.manifestVersion -ne 1) { return $false }
        if ($Manifest.signature.algorithm -cne 'ECDSA_P256_SHA256') { return $false }
        if ($Manifest.signature.publicKeySha256 -cne $script:RabbitRunCompanionPreviewPublicKeySha256) { return $false }
        if (-not $Manifest.schedule.startupCheck -or $Manifest.schedule.intervalMinutes -ne 20) { return $false }
        if (-not (Test-RabbitRunCompanionRepositoryUrl -Url $Manifest.updateFeedUrl)) { return $false }
        if (-not (Test-RabbitRunCompanionRepositoryUrl -Url $Manifest.release.downloadUrl)) { return $false }
        ConvertTo-RabbitRunCompanionVersionParts -Version $Manifest.release.version | Out-Null

        $artifacts = @($Manifest.release.artifacts)
        if ($artifacts.Count -eq 0) { return $false }
        foreach ($artifact in $artifacts) {
            if ([string]::IsNullOrWhiteSpace($artifact.name) -or [IO.Path]::GetFileName($artifact.name) -cne $artifact.name) { return $false }
            if (-not (Test-RabbitRunCompanionSha256 -Value $artifact.sha256)) { return $false }
        }

        if ($Manifest.providers.arcDps.versionUrl -cne $script:ArcDpsVersionUrl) { return $false }
        if ($Manifest.providers.arcDps.md5Url -cne $script:ArcDpsMd5Url) { return $false }
        if ($Manifest.providers.arcDps.downloadUrl -cne $script:ArcDpsDownloadUrl) { return $false }
        if ($Manifest.providers.bridge.sha256 -cne $script:RabbitRunCompanionKnownBridgeHash) { return $false }

        foreach ($set in @($Manifest.compatibilitySets)) {
            $names = @($set.components | ForEach-Object { $_.name })
            if ($names.Count -ne $script:RequiredCompatibilityComponents.Count -or
                @($names | Select-Object -Unique).Count -ne $script:RequiredCompatibilityComponents.Count) { return $false }
            foreach ($required in $script:RequiredCompatibilityComponents) {
                if ($names -cnotcontains $required) { return $false }
            }
            $targets = @()
            foreach ($component in @($set.components)) {
                if (-not (Test-RabbitRunCompanionSha256 -Value $component.sha256)) { return $false }
                if (-not (Test-RabbitRunCompanionCompatibilityComponentTarget -Name ([string]$component.name) -Scope ([string]$component.scope) -RelativePath ([string]$component.relativePath))) { return $false }
                if (-not (Test-RabbitRunCompanionManagedPath -RelativePath ([string]$component.relativePath))) { return $false }
                $targetKey = ([string]$component.scope + ':' + ([string]$component.relativePath).Replace('/', '\')).ToLowerInvariant()
                if ($targets -contains $targetKey) { return $false }
                $targets += $targetKey
            }
            $setId = Get-RabbitRunCompanionCompatibilitySetId -Set $set
            if ($set.setId -and [string]$set.setId -cne $setId) { return $false }
        }

        foreach ($path in @($Manifest.protectedGamePaths)) {
            if (Test-RabbitRunCompanionManagedPath -RelativePath $path) { return $false }
        }
        return $true
    }
    catch { return $false }
}

function Assert-RabbitRunCompanionManifest {
    param([Parameter(Mandatory = $true)]$Manifest)
    if (-not (Test-RabbitRunCompanionManifest -Manifest $Manifest)) {
        throw 'The update manifest failed its fixed-origin, SHA-256, or compatibility validation.'
    }
}

function New-RabbitRunCompanionUpdateSchedule {
    param([datetimeoffset]$Now = [datetimeoffset]::Now)
    [pscustomobject]@{
        StartupCheckDue = $true
        Interval = $script:RabbitRunCompanionUpdateInterval
        NextCheck = $Now.Add($script:RabbitRunCompanionUpdateInterval)
    }
}

function Enter-RabbitRunCompanionUpdateLock {
    param([Parameter(Mandatory = $true)][string]$LockPath)

    $directory = Split-Path -Parent $LockPath
    if ($directory -and -not (Test-Path -LiteralPath $directory)) {
        New-Item -ItemType Directory -Path $directory -Force | Out-Null
    }
    try {
        return [IO.File]::Open($LockPath, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    }
    catch [IO.IOException] { return $null }
}

function Enter-RabbitRunCompanionAppInstallMutex {
    param([Parameter(Mandatory = $true)][string]$LockPath)
    return Enter-RabbitRunCompanionUpdateLock -LockPath $LockPath
}

function Write-RabbitRunCompanionDurableJson {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)]$Value,
        [int]$Depth = 12
    )

    $fullPath = [IO.Path]::GetFullPath($Path)
    $directory = Split-Path -Parent $fullPath
    New-Item -ItemType Directory -Path $directory -Force | Out-Null
    $incoming = Join-Path $directory ('.durable-' + [guid]::NewGuid().ToString('N') + '.tmp')
    $bytes = [Text.UTF8Encoding]::new($false).GetBytes(($Value | ConvertTo-Json -Depth $Depth))
    try {
        $stream = New-Object IO.FileStream(
            $incoming,
            [IO.FileMode]::CreateNew,
            [IO.FileAccess]::Write,
            [IO.FileShare]::None,
            4096,
            [IO.FileOptions]::WriteThrough)
        try {
            $stream.Write($bytes, 0, $bytes.Length)
            $stream.Flush($true)
        }
        finally { $stream.Dispose() }

        if (Test-Path -LiteralPath $fullPath -PathType Leaf) {
            $replaceBackup = Join-Path $directory ('.replaced-' + [guid]::NewGuid().ToString('N') + '.bak')
            [IO.File]::Replace($incoming, $fullPath, $replaceBackup, $true)
            Remove-Item -LiteralPath $replaceBackup -Force -ErrorAction SilentlyContinue
        }
        else {
            [IO.File]::Move($incoming, $fullPath)
        }
    }
    finally {
        if (Test-Path -LiteralPath $incoming) { Remove-Item -LiteralPath $incoming -Force }
    }
}

function Copy-RabbitRunCompanionFileDurably {
    param(
        [Parameter(Mandatory = $true)][string]$Source,
        [Parameter(Mandatory = $true)][string]$Destination
    )

    $sourceStream = [IO.File]::Open($Source, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    try {
        $destinationStream = New-Object IO.FileStream(
            $Destination,
            [IO.FileMode]::Create,
            [IO.FileAccess]::Write,
            [IO.FileShare]::None,
            81920,
            [IO.FileOptions]::WriteThrough)
        try {
            $sourceStream.CopyTo($destinationStream)
            $destinationStream.Flush($true)
        }
        finally { $destinationStream.Dispose() }
    }
    finally { $sourceStream.Dispose() }
}

function Copy-RabbitRunCompanionTreeDurably {
    param(
        [Parameter(Mandatory = $true)][string]$Source,
        [Parameter(Mandatory = $true)][string]$Destination
    )

    $sourceRoot = [IO.Path]::GetFullPath($Source).TrimEnd('\')
    New-Item -ItemType Directory -Path $Destination -Force | Out-Null
    foreach ($item in Get-ChildItem -LiteralPath $sourceRoot -Recurse -Force) {
        if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw 'A transaction backup tree contained an unsupported reparse point.'
        }
        $relative = $item.FullName.Substring($sourceRoot.Length).TrimStart('\')
        $target = Join-Path $Destination $relative
        if ($item.PSIsContainer) {
            New-Item -ItemType Directory -Path $target -Force | Out-Null
        }
        else {
            New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force | Out-Null
            Copy-RabbitRunCompanionFileDurably -Source $item.FullName -Destination $target
        }
    }
}

function Get-RabbitRunCompanionTreeSha256 {
    param([Parameter(Mandatory = $true)][string]$Root)

    $fullRoot = [IO.Path]::GetFullPath($Root).TrimEnd('\')
    if (-not (Test-Path -LiteralPath $fullRoot -PathType Container)) {
        throw 'A transaction backup tree is missing.'
    }
    $records = @()
    foreach ($item in @(Get-ChildItem -LiteralPath $fullRoot -Recurse -Force | Sort-Object FullName)) {
        if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw 'A transaction backup tree contained an unsupported reparse point.'
        }
        $relative = $item.FullName.Substring($fullRoot.Length).TrimStart('\').Replace('\', '/')
        if ($item.PSIsContainer) {
            $records += [ordered]@{ type = 'directory'; path = $relative }
        }
        else {
            $records += [ordered]@{
                type = 'file'
                path = $relative
                length = [long]$item.Length
                sha256 = (Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash
            }
        }
    }
    $canonical = ConvertTo-Json -InputObject @($records) -Depth 5 -Compress
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        return ([BitConverter]::ToString($sha.ComputeHash([Text.UTF8Encoding]::new($false).GetBytes($canonical)))).Replace('-', '')
    }
    finally { $sha.Dispose() }
}

function Get-RabbitRunCompanionBackupSha256 {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][bool]$IsDirectory
    )

    if ($IsDirectory) { return Get-RabbitRunCompanionTreeSha256 -Root $Path }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw 'A transaction backup file is missing.' }
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
}

function Restore-RabbitRunCompanionTreeAtomically {
    param(
        [Parameter(Mandatory = $true)][string]$Source,
        [Parameter(Mandatory = $true)][string]$Destination,
        [Parameter(Mandatory = $true)][string]$ExpectedSha256
    )

    $fullDestination = [IO.Path]::GetFullPath($Destination)
    $parent = Split-Path -Parent $fullDestination
    New-Item -ItemType Directory -Path $parent -Force | Out-Null
    $incoming = Join-Path $parent ('.restore-' + [guid]::NewGuid().ToString('N'))
    $displaced = Join-Path $parent ('.displaced-' + [guid]::NewGuid().ToString('N'))
    $movedOriginal = $false
    try {
        Copy-RabbitRunCompanionTreeDurably -Source $Source -Destination $incoming
        if ((Get-RabbitRunCompanionTreeSha256 -Root $incoming) -cne $ExpectedSha256) {
            throw 'A transaction backup tree failed integrity verification.'
        }
        if (Test-Path -LiteralPath $fullDestination) {
            Move-Item -LiteralPath $fullDestination -Destination $displaced
            $movedOriginal = $true
        }
        try {
            Move-Item -LiteralPath $incoming -Destination $fullDestination
        }
        catch {
            if ($movedOriginal -and -not (Test-Path -LiteralPath $fullDestination) -and (Test-Path -LiteralPath $displaced)) {
                Move-Item -LiteralPath $displaced -Destination $fullDestination
                $movedOriginal = $false
            }
            throw
        }
        if ($movedOriginal -and (Test-Path -LiteralPath $displaced)) {
            Remove-Item -LiteralPath $displaced -Recurse -Force
            $movedOriginal = $false
        }
    }
    finally {
        if (Test-Path -LiteralPath $incoming) { Remove-Item -LiteralPath $incoming -Recurse -Force }
        if (-not $movedOriginal -and (Test-Path -LiteralPath $displaced)) { Remove-Item -LiteralPath $displaced -Recurse -Force }
    }
}

function Install-RabbitRunCompanionFileAtomically {
    param(
        [Parameter(Mandatory = $true)][string]$Source,
        [Parameter(Mandatory = $true)][string]$Destination,
        [Parameter(Mandatory = $true)][string]$ExpectedSha256
    )

    $fullDestination = [IO.Path]::GetFullPath($Destination)
    $directory = Split-Path -Parent $fullDestination
    New-Item -ItemType Directory -Path $directory -Force | Out-Null
    $incoming = Join-Path $directory ('.install-' + [guid]::NewGuid().ToString('N') + '.tmp')
    try {
        Copy-RabbitRunCompanionFileDurably -Source $Source -Destination $incoming
        if ((Get-FileHash -LiteralPath $incoming -Algorithm SHA256).Hash -cne $ExpectedSha256) {
            throw 'An atomically staged install file failed SHA-256 verification.'
        }
        if (Test-Path -LiteralPath $fullDestination -PathType Leaf) {
            $replaceBackup = Join-Path $directory ('.replaced-' + [guid]::NewGuid().ToString('N') + '.bak')
            [IO.File]::Replace($incoming, $fullDestination, $replaceBackup, $true)
            Remove-Item -LiteralPath $replaceBackup -Force -ErrorAction SilentlyContinue
        }
        else {
            [IO.File]::Move($incoming, $fullDestination)
        }
    }
    finally {
        if (Test-Path -LiteralPath $incoming) { Remove-Item -LiteralPath $incoming -Force }
    }
}

function ConvertTo-RabbitRunCompanionVersionParts {
    param([Parameter(Mandatory = $true)][string]$Version)

    if ($Version -notmatch '\Av?(?<core>[0-9]+\.[0-9]+\.[0-9]+(?:\.[0-9]+)?)(?:-preview\.(?<preview>[0-9]+))?\z') {
        throw "Unsupported RabbitRunCompanion version: $Version"
    }
    $core = [version]$Matches.core
    if ($core.Revision -lt 0) {
        # A legacy three-part release and its explicit zero revision are the same release.
        $core = [version]::new($core.Major, $core.Minor, $core.Build, 0)
    }
    [pscustomobject]@{
        Core = $core
        IsPreview = $Matches.preview -ne $null -and $Matches.preview -ne ''
        Preview = if ($Matches.preview) { [int]$Matches.preview } else { 0 }
    }
}

function Test-RabbitRunCompanionVersionNewer {
    param(
        [Parameter(Mandatory = $true)][string]$Candidate,
        [Parameter(Mandatory = $true)][string]$Current
    )

    $candidateParts = ConvertTo-RabbitRunCompanionVersionParts -Version $Candidate
    $currentParts = ConvertTo-RabbitRunCompanionVersionParts -Version $Current
    if ($candidateParts.Core -gt $currentParts.Core) { return $true }
    if ($candidateParts.Core -lt $currentParts.Core) { return $false }
    if (-not $candidateParts.IsPreview -and $currentParts.IsPreview) { return $true }
    if ($candidateParts.IsPreview -and -not $currentParts.IsPreview) { return $false }
    return $candidateParts.Preview -gt $currentParts.Preview
}

function Assert-RabbitRunCompanionBinaryInformationalVersion {
    param(
        [Parameter(Mandatory = $true)][string]$AssemblyPath,
        [Parameter(Mandatory = $true)][string]$ExpectedVersion
    )

    if (-not (Test-Path -LiteralPath $AssemblyPath -PathType Leaf)) {
        throw "The versioned RabbitRunCompanion assembly is missing: $AssemblyPath"
    }
    $observed = [Diagnostics.FileVersionInfo]::GetVersionInfo([IO.Path]::GetFullPath($AssemblyPath)).ProductVersion
    if ([string]$observed -cne $ExpectedVersion) {
        throw "RabbitRunCompanion binary informational version '$observed' does not match package version '$ExpectedVersion'."
    }
    return $observed
}

function Stage-RabbitRunCompanionPackage {
    param(
        [Parameter(Mandatory = $true)][string]$CurrentVersion,
        [Parameter(Mandatory = $true)]$Release,
        [string]$StagingRoot = (Join-Path (Get-RabbitRunCompanionUpdaterRoot) 'staging'),
        [scriptblock]$DownloadAction
    )

    if (-not (Test-RabbitRunCompanionVersionNewer -Candidate $Release.version -Current $CurrentVersion)) {
        return [pscustomobject]@{ Status = 'Current'; PackagePath = $null; Version = $CurrentVersion }
    }
    if (-not (Test-RabbitRunCompanionRepositoryUrl -Url $Release.downloadUrl)) {
        throw 'The package URL is outside the RabbitRunCompanion publisher repository.'
    }
    $artifact = @($Release.artifacts | Where-Object { $_.name -like '*.zip' }) | Select-Object -First 1
    if (-not $artifact -or -not (Test-RabbitRunCompanionSha256 -Value $artifact.sha256)) {
        throw 'The newer package has no valid SHA-256 entry.'
    }
    if ([IO.Path]::GetFileName($artifact.name) -cne $artifact.name) { throw 'Unsafe artifact name.' }

    if (-not $DownloadAction) {
        $DownloadAction = { param($uri, $destination) Invoke-WebRequest -UseBasicParsing -Uri $uri -OutFile $destination }
    }
    New-Item -ItemType Directory -Path $StagingRoot -Force | Out-Null
    $incoming = Join-Path $StagingRoot ('.incoming-' + [guid]::NewGuid().ToString('N') + '.tmp')
    try {
        & $DownloadAction $Release.downloadUrl $incoming
        if (-not (Test-Path -LiteralPath $incoming -PathType Leaf)) { throw 'The package download produced no file.' }
        $observed = (Get-FileHash -LiteralPath $incoming -Algorithm SHA256).Hash
        if ($observed -cne $artifact.sha256) { throw 'The downloaded package SHA-256 did not match the manifest.' }

        $versionDirectory = Join-Path $StagingRoot $Release.version
        New-Item -ItemType Directory -Path $versionDirectory -Force | Out-Null
        $destination = Join-Path $versionDirectory $artifact.name
        Move-Item -LiteralPath $incoming -Destination $destination -Force
        return [pscustomobject]@{ Status = 'Staged'; PackagePath = $destination; Version = $Release.version; Sha256 = $observed }
    }
    finally {
        if (Test-Path -LiteralPath $incoming) { Remove-Item -LiteralPath $incoming -Force }
    }
}

function Get-RabbitRunCompanionRunningProcessNames {
    @(
        Get-Process -Name 'Gw2-64', 'Gw2', 'ArenaNet', 'RabbitRunCompanion' -ErrorAction SilentlyContinue |
            ForEach-Object { $_.ProcessName }
    )
}

function Test-RabbitRunCompanionProcessActive {
    param(
        [string[]]$RunningProcessNames,
        [string[]]$BlockedNames
    )
    foreach ($name in @($RunningProcessNames)) {
        foreach ($blocked in @($BlockedNames)) {
            if ($name -ieq $blocked) { return $true }
        }
    }
    return $false
}

function Assert-RabbitRunCompanionInstallAllowed {
    param([string[]]$RunningProcessNames = (Get-RabbitRunCompanionRunningProcessNames))
    if (Test-RabbitRunCompanionProcessActive -RunningProcessNames $RunningProcessNames -BlockedNames @('Gw2-64', 'Gw2', 'ArenaNet', 'RabbitRunCompanion')) {
        throw 'Close the Guild Wars 2 launcher, Guild Wars 2, and RabbitRunCompanion before installing a staged update.'
    }
}

function Assert-RabbitRunCompanionRepairAllowed {
    param([string[]]$RunningProcessNames = (Get-RabbitRunCompanionRunningProcessNames))
    if (Test-RabbitRunCompanionProcessActive -RunningProcessNames $RunningProcessNames -BlockedNames @('Gw2-64', 'Gw2', 'ArenaNet', 'RabbitRunCompanion')) {
        throw 'Close the Guild Wars 2 launcher, Guild Wars 2, and RabbitRunCompanion before repairing add-on files.'
    }
}

function Test-RabbitRunCompanionCompatibilitySet {
    param(
        [Parameter(Mandatory = $true)]$Set,
        [Parameter(Mandatory = $true)][hashtable]$ObservedHashes
    )

    $components = @($Set.components)
    $names = @($components | ForEach-Object { $_.name })
    if ($components.Count -ne $script:RequiredCompatibilityComponents.Count -or
        @($names | Select-Object -Unique).Count -ne $script:RequiredCompatibilityComponents.Count) { return $false }
    foreach ($name in $names) {
        if ($script:RequiredCompatibilityComponents -cnotcontains $name) { return $false }
    }
    foreach ($required in $script:RequiredCompatibilityComponents) {
        $entry = @($components | Where-Object { $_.name -ceq $required }) | Select-Object -First 1
        if (-not $entry -or -not (Test-RabbitRunCompanionSha256 -Value $entry.sha256)) { return $false }
        if (-not $ObservedHashes.ContainsKey($required)) { return $false }
        if ([string]$ObservedHashes[$required] -cne [string]$entry.sha256) { return $false }
    }
    return $true
}

function Get-RabbitRunCompanionCompatibilitySetId {
    param([Parameter(Mandatory = $true)]$Set)

    if ([string]::IsNullOrWhiteSpace([string]$Set.gameBuild)) {
        throw 'A compatibility set needs a game build before it can be identified.'
    }
    $canonical = @("gameBuild=$([string]$Set.gameBuild)")
    foreach ($required in $script:RequiredCompatibilityComponents) {
        $matches = @($Set.components | Where-Object { $_.name -ceq $required })
        if ($matches.Count -ne 1 -or -not (Test-RabbitRunCompanionSha256 -Value ([string]$matches[0].sha256))) {
            throw 'A compatibility set ID requires exactly eight valid component hashes.'
        }
        $component = $matches[0]
        $canonical += ('{0}|{1}|{2}|{3}' -f
            $required,
            ([string]$component.scope).ToLowerInvariant(),
            ([string]$component.relativePath).Replace('/', '\').ToLowerInvariant(),
            ([string]$component.sha256).ToUpperInvariant())
    }
    $bytes = [Text.Encoding]::UTF8.GetBytes(($canonical -join "`n"))
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($bytes))).Replace('-', '') }
    finally { $sha.Dispose() }
}

function Test-RabbitRunCompanionCompatibilityComponentTarget {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$Scope,
        [Parameter(Mandatory = $true)][string]$RelativePath
    )

    if (-not $script:CompatibilityComponentScopes.ContainsKey($Name) -or
        -not $script:CompatibilityComponentPaths.ContainsKey($Name)) { return $false }
    $normalized = $RelativePath.Replace('/', '\')
    return $Scope -ceq [string]$script:CompatibilityComponentScopes[$Name] -and
        $normalized -ceq [string]$script:CompatibilityComponentPaths[$Name]
}

function Test-RabbitRunCompanionPeX64 {
    param([Parameter(Mandatory = $true)][string]$Path)

    $info = Get-RabbitRunCompanionPeInfo -Path $Path
    return $null -ne $info -and $info.Machine -eq 0x8664
}

function Get-RabbitRunCompanionPeInfo {
    param([Parameter(Mandatory = $true)][string]$Path)

    try {
        $bytes = [IO.File]::ReadAllBytes($Path)
        if ($bytes.Length -lt 0x100 -or [BitConverter]::ToUInt16($bytes, 0) -ne 0x5A4D) { return $null }
        $pe = [BitConverter]::ToInt32($bytes, 0x3c)
        if ($pe -lt 0 -or $pe -gt ($bytes.Length - 24) -or [BitConverter]::ToUInt32($bytes, $pe) -ne 0x00004550) { return $null }
        $machine = [BitConverter]::ToUInt16($bytes, $pe + 4)
        $sectionCount = [BitConverter]::ToUInt16($bytes, $pe + 6)
        $characteristics = [BitConverter]::ToUInt16($bytes, $pe + 22)
        $optionalSize = [BitConverter]::ToUInt16($bytes, $pe + 20)
        $optional = $pe + 24
        if ($sectionCount -eq 0 -or $optionalSize -lt 0x70 -or $optional -gt ($bytes.Length - $optionalSize)) { return $null }
        $magic = [BitConverter]::ToUInt16($bytes, $optional)
        if ($magic -ne 0x20B -or $optionalSize -lt 0x78) { return $null }
        $sectionTable = $optional + $optionalSize
        if ($sectionTable -gt ($bytes.Length - (40 * $sectionCount))) { return $null }
        $exportRva = [BitConverter]::ToUInt32($bytes, $optional + 112)
        $rvaToOffset = {
            param([uint32]$Rva)
            if ($Rva -lt [BitConverter]::ToUInt32($bytes, $optional + 60)) { return [int]$Rva }
            for ($index = 0; $index -lt $sectionCount; $index++) {
                $section = $sectionTable + (40 * $index)
                $virtualSize = [BitConverter]::ToUInt32($bytes, $section + 8)
                $virtualAddress = [BitConverter]::ToUInt32($bytes, $section + 12)
                $rawSize = [BitConverter]::ToUInt32($bytes, $section + 16)
                $rawOffset = [BitConverter]::ToUInt32($bytes, $section + 20)
                $length = [Math]::Max([uint64]$virtualSize, [uint64]$rawSize)
                if ($Rva -ge $virtualAddress -and ([uint64]$Rva - [uint64]$virtualAddress) -lt $length) {
                    $offset = [uint64]$rawOffset + ([uint64]$Rva - [uint64]$virtualAddress)
                    if ($offset -lt [uint64]$bytes.Length) { return [int]$offset }
                }
            }
            return $null
        }
        $exports = @()
        if ($exportRva -ne 0) {
            $exportOffset = & $rvaToOffset $exportRva
            if ($null -eq $exportOffset -or $exportOffset -gt ($bytes.Length - 40)) { return $null }
            $nameCount = [BitConverter]::ToUInt32($bytes, $exportOffset + 24)
            $namesRva = [BitConverter]::ToUInt32($bytes, $exportOffset + 32)
            if ($nameCount -gt 65535) { return $null }
            $namesOffset = & $rvaToOffset $namesRva
            if ($null -eq $namesOffset -or $namesOffset -gt ($bytes.Length - (4 * $nameCount))) { return $null }
            for ($index = 0; $index -lt $nameCount; $index++) {
                $nameRva = [BitConverter]::ToUInt32($bytes, $namesOffset + (4 * $index))
                $nameOffset = & $rvaToOffset $nameRva
                if ($null -eq $nameOffset) { return $null }
                $end = $nameOffset
                while ($end -lt $bytes.Length -and $bytes[$end] -ne 0) { $end++ }
                if ($end -ge $bytes.Length) { return $null }
                $exports += [Text.Encoding]::ASCII.GetString($bytes, $nameOffset, $end - $nameOffset)
            }
        }
        return [pscustomobject]@{ Machine = $machine; IsDll = (($characteristics -band 0x2000) -ne 0); Length = $bytes.Length; Exports = $exports }
    }
    catch { return $null }
}

function Test-RabbitRunCompanionProviderBinary {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$Path
    )

    if (-not $script:ProviderBinaryPolicies.ContainsKey($Name)) { return $false }
    $info = Get-RabbitRunCompanionPeInfo -Path $Path
    if ($null -eq $info -or $info.Machine -ne 0x8664 -or -not $info.IsDll -or $info.Length -le 0 -or $info.Length -gt [int64]$script:ProviderBinaryPolicies[$Name].MaximumBytes) { return $false }
    foreach ($requiredExport in @($script:ProviderBinaryPolicies[$Name].RequiredExports)) {
        if ($info.Exports -cnotcontains $requiredExport) { return $false }
    }
    return $true
}

function Get-ArcDpsCompatibilityStatus {
    param(
        [string]$InstalledVersion,
        [string]$ObservedVersion,
        [string]$InstalledMd5,
        [string]$ObservedMd5,
        [Parameter(Mandatory = $true)][string]$ObservedSha256,
        [object[]]$CompatibilitySets = @(),
        [hashtable]$ObservedComponentHashes
    )

    $updateFound = $InstalledVersion -cne $ObservedVersion -or $InstalledMd5 -cne $ObservedMd5
    if (-not $updateFound) {
        return [pscustomobject]@{ UpdateFound = $false; CanStage = $false; Status = 'Current' }
    }

    $matches = @()
    foreach ($set in @($CompatibilitySets)) {
        $arcEntry = @($set.components | Where-Object { $_.name -ceq 'arcDPS' }) | Select-Object -First 1
        if ($arcEntry -and $arcEntry.sha256 -ceq $ObservedSha256 -and $ObservedComponentHashes) {
            if (Test-RabbitRunCompanionCompatibilitySet -Set $set -ObservedHashes $ObservedComponentHashes) {
                $matches += $set
            }
        }
    }
    if ($matches.Count -eq 1) {
        return [pscustomobject]@{ UpdateFound = $true; CanStage = $true; Status = 'Verified for staging'; CompatibilitySet = $matches[0]; SetId = (Get-RabbitRunCompanionCompatibilitySetId -Set $matches[0]) }
    }
    return [pscustomobject]@{ UpdateFound = $true; CanStage = $false; Status = 'arcDPS update found - compatibility pending' }
}

function Get-DeltaConnectedArcDpsMetadata {
    param([scriptblock]$ReadTextAction)

    if (-not $ReadTextAction) {
        $ReadTextAction = {
            param($uri)
            (Invoke-WebRequest -UseBasicParsing -Uri $uri).Content.Trim()
        }
    }
    [pscustomobject]@{
        Version = (& $ReadTextAction $script:ArcDpsVersionUrl).Trim()
        Md5 = (& $ReadTextAction $script:ArcDpsMd5Url).Trim()
        VersionUrl = $script:ArcDpsVersionUrl
        Md5Url = $script:ArcDpsMd5Url
        DownloadUrl = $script:ArcDpsDownloadUrl
    }
}

function Read-RabbitRunCompanionArcObservationState {
    param([Parameter(Mandatory = $true)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    try {
        $state = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json
        if ($state.schemaVersion -ne 1 -or
            [string]::IsNullOrWhiteSpace([string]$state.version) -or
            [string]::IsNullOrWhiteSpace([string]$state.md5) -or
            -not (Test-RabbitRunCompanionSha256 -Value ([string]$state.sha256)) -or
            @('Compatibility Pending', 'Staged', 'Installed') -cnotcontains [string]$state.status) { return $null }
        return $state
    }
    catch { return $null }
}

function Write-RabbitRunCompanionArcObservationState {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Version,
        [Parameter(Mandatory = $true)][string]$Md5,
        [Parameter(Mandatory = $true)][string]$Sha256,
        [Parameter(Mandatory = $true)][ValidateSet('Compatibility Pending', 'Staged', 'Installed')][string]$Status
    )

    if ([string]::IsNullOrWhiteSpace($Version) -or [string]::IsNullOrWhiteSpace($Md5) -or -not (Test-RabbitRunCompanionSha256 -Value $Sha256)) {
        throw 'ArcDPS observation state is incomplete or unverified.'
    }
    Write-RabbitRunCompanionDurableJson -Path $Path -Value ([ordered]@{
        schemaVersion = 1
        version = $Version
        md5 = $Md5
        sha256 = $Sha256
        status = $Status
        updatedUtc = [datetime]::UtcNow.ToString('o')
    })
    return Read-RabbitRunCompanionArcObservationState -Path $Path
}

function Stage-RabbitRunCompanionCompatibilitySet {
    param(
        [Parameter(Mandatory = $true)]$Set,
        [Parameter(Mandatory = $true)][hashtable]$SourcePaths,
        [string]$StagingRoot = (Join-Path (Get-RabbitRunCompanionUpdaterRoot) 'provider-staging'),
        [string[]]$RunningProcessNames = (Get-RabbitRunCompanionRunningProcessNames)
    )

    $hashes = @{}
    foreach ($required in $script:RequiredCompatibilityComponents) {
        if (-not $SourcePaths.ContainsKey($required) -or -not (Test-Path -LiteralPath $SourcePaths[$required] -PathType Leaf)) {
            throw "Compatibility source is missing: $required"
        }
        if ($script:ProviderBinaryPolicies.ContainsKey($required) -and -not (Test-RabbitRunCompanionProviderBinary -Name $required -Path $SourcePaths[$required])) {
            throw "Compatibility Pending: $required failed its x64 DLL, export, or size policy."
        }
        $hashes[$required] = (Get-FileHash -LiteralPath $SourcePaths[$required] -Algorithm SHA256).Hash
    }
    if (-not (Test-RabbitRunCompanionCompatibilitySet -Set $Set -ObservedHashes $hashes)) {
        throw 'Compatibility Pending: one or more provider SHA-256 values are not an exact manifest match.'
    }

    $stagedEntries = @()
    foreach ($required in $script:RequiredCompatibilityComponents) {
        $extension = [IO.Path]::GetExtension([string]$SourcePaths[$required])
        $stagedEntries += [pscustomobject]@{ name = $required; stagedName = "$required$extension"; sha256 = $hashes[$required] }
    }
    $setId = Get-RabbitRunCompanionCompatibilitySetId -Set $Set
    if ($Set.setId -and [string]$Set.setId -cne $setId) {
        throw 'Compatibility Pending: the signed set ID does not match all component hashes.'
    }
    $final = Join-Path $StagingRoot $setId
    if (Test-Path -LiteralPath $final -PathType Container) {
        $existingChildren = @(Get-ChildItem -LiteralPath $final -Force)
        if ($existingChildren.Count -ne $script:RequiredCompatibilityComponents.Count -or
            @($existingChildren | Where-Object { $_.PSIsContainer -or ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) }).Count -gt 0) {
            throw 'The existing staged provider set is incomplete or unexpected.'
        }
        foreach ($entry in $stagedEntries) {
            $existing = Join-Path $final $entry.stagedName
            if (-not (Test-Path -LiteralPath $existing -PathType Leaf) -or
                (Get-FileHash -LiteralPath $existing -Algorithm SHA256).Hash -cne $entry.sha256) {
                throw 'The existing staged provider set failed SHA-256 validation.'
            }
        }
        return [pscustomobject]@{ Status = 'Staged'; Path = $final; GameBuild = $Set.gameBuild; SetId = $setId; Entries = $stagedEntries }
    }
    elseif (Test-Path -LiteralPath $final) {
        throw 'The provider staging destination exists but is not a directory.'
    }

    $incoming = Join-Path $StagingRoot ('.incoming-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $incoming -Force | Out-Null
    try {
        foreach ($entry in $stagedEntries) {
            $stagedPath = Join-Path $incoming $entry.stagedName
            $sourcePath = $SourcePaths[$entry.name]
            Copy-RabbitRunCompanionFileDurably -Source $sourcePath -Destination $stagedPath
            if ((Get-FileHash -LiteralPath $stagedPath -Algorithm SHA256).Hash -cne $entry.sha256) {
                throw 'Compatibility Pending: a provider changed while it was being staged.'
            }
        }
        Move-Item -LiteralPath $incoming -Destination $final
        return [pscustomobject]@{ Status = 'Staged'; Path = $final; GameBuild = $Set.gameBuild; SetId = $setId; Entries = $stagedEntries }
    }
    finally {
        if (Test-Path -LiteralPath $incoming) { Remove-Item -LiteralPath $incoming -Recurse -Force }
    }
}

function Invoke-RabbitRunCompanionCompatibilityOrchestration {
    param(
        [object[]]$CompatibilitySets = @(),
        [Parameter(Mandatory = $true)][string]$GameBuild,
        [Parameter(Mandatory = $true)][hashtable]$ComponentSourcePaths,
        [string]$StagingRoot = (Join-Path (Get-RabbitRunCompanionUpdaterRoot) 'provider-staging'),
        [string[]]$RunningProcessNames = (Get-RabbitRunCompanionRunningProcessNames)
    )

    foreach ($required in $script:RequiredCompatibilityComponents) {
        if (-not $ComponentSourcePaths.ContainsKey($required) -or -not (Test-Path -LiteralPath $ComponentSourcePaths[$required] -PathType Leaf)) {
            return [pscustomobject]@{ Status = 'Compatibility Pending'; Path = $null }
        }
    }
    $observedHashes = @{}
    foreach ($required in $script:RequiredCompatibilityComponents) {
        $observedHashes[$required] = (Get-FileHash -LiteralPath $ComponentSourcePaths[$required] -Algorithm SHA256).Hash
    }
    $sets = @($CompatibilitySets | Where-Object {
        $_.gameBuild -ceq $GameBuild -and (Test-RabbitRunCompanionCompatibilitySet -Set $_ -ObservedHashes $observedHashes)
    })
    if ($sets.Count -ne 1) {
        return [pscustomobject]@{ Status = 'Compatibility Pending'; Path = $null }
    }
    $set = $sets[0]
    try {
        return Stage-RabbitRunCompanionCompatibilitySet -Set $set -SourcePaths $ComponentSourcePaths -StagingRoot $StagingRoot -RunningProcessNames $RunningProcessNames
    }
    catch {
        if ($_.Exception.Message -match 'Compatibility Pending') {
            return [pscustomobject]@{ Status = 'Compatibility Pending'; Path = $null }
        }
        throw
    }
}

function Test-RabbitRunCompanionManagedPath {
    param([Parameter(Mandatory = $true)][string]$RelativePath)

    if ([string]::IsNullOrWhiteSpace($RelativePath) -or [IO.Path]::IsPathRooted($RelativePath)) { return $false }
    $normalized = $RelativePath.Replace('/', '\').TrimStart('\')
    if ($normalized -match '(^|\\)\.\.(\\|$)') { return $false }
    foreach ($segment in $normalized.Split('\')) {
        if ([string]::IsNullOrWhiteSpace($segment) -or $segment.EndsWith('.') -or $segment.EndsWith(' ') -or $segment.IndexOfAny([char[]]':<>"|?*') -ge 0) { return $false }
        $stem = $segment.Split('.')[0]
        if ($stem -imatch '^(CON|PRN|AUX|NUL|COM[1-9\u00B9\u00B2\u00B3]|LPT[1-9\u00B9\u00B2\u00B3])$') { return $false }
    }
    $name = [IO.Path]::GetFileName($normalized)
    $extension = [IO.Path]::GetExtension($name)
    if ($name -imatch '^Gw2(?:-64)?\.exe$') { return $false }
    if ($extension -ieq '.dat' -or $extension -ieq '.pkg') { return $false }
    if ($extension -ieq '.patch' -and -not $normalized.StartsWith('patches\arcdps-bridge-v1.0.4-shutdown-fix\', [StringComparison]::OrdinalIgnoreCase)) { return $false }
    if ($name -imatch '^ArenaNet(?:Launcher)?\.') { return $false }
    return $true
}

function Get-RabbitRunCompanionGameBuild {
    param([Parameter(Mandatory = $true)][string]$GamePath)

    $gameExecutable = Join-Path $GamePath 'Gw2-64.exe'
    if (-not (Test-Path -LiteralPath $gameExecutable -PathType Leaf)) { return $null }
    return (Get-Item -LiteralPath $gameExecutable).VersionInfo.FileVersion
}

function Get-RabbitRunCompanionFileSha256Strict {
    param([Parameter(Mandatory = $true)][string]$Path)

    $stream = [IO.File]::Open(
        [IO.Path]::GetFullPath($Path),
        [IO.FileMode]::Open,
        [IO.FileAccess]::Read,
        [IO.FileShare]::Read)
    try {
        $sha = [Security.Cryptography.SHA256]::Create()
        try { return ([BitConverter]::ToString($sha.ComputeHash($stream))).Replace('-', '') }
        finally { $sha.Dispose() }
    }
    finally { $stream.Dispose() }
}

function Wait-RabbitRunCompanionMigrationProcessGate {
    param(
        [scriptblock]$ProcessIdentityAction,
        [scriptblock]$WaitAction,
        [timespan]$Timeout = ([timespan]::FromHours(6))
    )

    if (-not $ProcessIdentityAction) { $ProcessIdentityAction = { Get-RabbitRunCompanionRunningProcessNames } }
    if (-not $WaitAction) { $WaitAction = { param($duration) Start-Sleep -Milliseconds ([int]$duration.TotalMilliseconds) } }
    $deadline = [datetime]::UtcNow.Add($Timeout)
    while (Test-RabbitRunCompanionProcessActive -RunningProcessNames @(& $ProcessIdentityAction) -BlockedNames @('Gw2-64', 'Gw2', 'ArenaNet', 'RabbitRunCompanion')) {
        if ([datetime]::UtcNow -ge $deadline) {
            throw 'Timed out waiting for every relevant Guild Wars 2 and RabbitRunCompanion process to close.'
        }
        & $WaitAction ([timespan]::FromSeconds(2))
    }
}

function Assert-RabbitRunCompanionMigrationProcessesClosed {
    param([Parameter(Mandatory = $true)][scriptblock]$ProcessIdentityAction)

    if (Test-RabbitRunCompanionProcessActive -RunningProcessNames @(& $ProcessIdentityAction) -BlockedNames @('Gw2-64', 'Gw2', 'ArenaNet', 'RabbitRunCompanion')) {
        throw 'A relevant Guild Wars 2 or RabbitRunCompanion process started during migration.'
    }
}

function Enter-RabbitRunCompanionMigrationLaunchExclusion {
    param(
        [Parameter(Mandatory = $true)][string]$GamePath,
        [Parameter(Mandatory = $true)][string]$InstallRoot
    )

    $handles = @()
    try {
        foreach ($name in @('Gw2-64.exe', 'Gw2.exe', 'ArenaNet.exe')) {
            $path = Join-Path $GamePath $name
            if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
            $handles += [IO.File]::Open($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
        }
        $companionPath = Join-Path $InstallRoot 'RabbitRunCompanion.exe'
        if (Test-Path -LiteralPath $companionPath -PathType Leaf) {
            $handles += [IO.File]::Open($companionPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
        }
        if ($handles.Count -eq 0) { throw 'No Guild Wars 2 executable was available for migration launch exclusion.' }
        return $handles
    }
    catch {
        foreach ($handle in $handles) { $handle.Dispose() }
        throw
    }
}

function Get-RabbitRunCompanionMigrationConsent {
    param(
        [Parameter(Mandatory = $true)][string]$ConsentPath,
        [Parameter(Mandatory = $true)][string]$GamePath,
        [Parameter(Mandatory = $true)][string]$UpdaterRoot,
        [Parameter(Mandatory = $true)][string]$ExpectedSha256
    )

    $fullPath = [IO.Path]::GetFullPath($ConsentPath)
    $consentRoot = Join-Path $UpdaterRoot 'migration-consents'
    if (-not (Test-RabbitRunCompanionPathWithinRoot -Root $consentRoot -Path $fullPath) -or
        -not (Test-Path -LiteralPath $fullPath -PathType Leaf)) {
        throw 'The simplify-installation preview consent is missing or outside its private updater root.'
    }
    if (-not (Test-RabbitRunCompanionSha256 -Value $ExpectedSha256) -or
        (Get-RabbitRunCompanionFileSha256Strict -Path $fullPath) -cne $ExpectedSha256) {
        throw 'The simplify-installation preview consent changed after approval.'
    }
    $consent = Get-Content -LiteralPath $fullPath -Raw | ConvertFrom-Json
    if ([long]$consent.schemaVersion -ne 1 -or
        [IO.Path]::GetFullPath([string]$consent.addonDirectory).TrimEnd('\') -ine [IO.Path]::GetFullPath($GamePath).TrimEnd('\')) {
        throw 'The simplify-installation preview consent does not match this Guild Wars 2 directory.'
    }
    $entries = @($consent.providers)
    $names = @($entries | ForEach-Object { [string]$_.name })
    if (@($names | Select-Object -Unique).Count -ne $names.Count) {
        throw 'The simplify-installation preview consent contains duplicate providers.'
    }
    foreach ($entry in $entries) {
        $name = [string]$entry.name
        if ($script:RabbitRunCompanionSupersededProviders -cnotcontains $name -or -not (Test-RabbitRunCompanionSha256 -Value ([string]$entry.sha256))) {
            throw 'The simplify-installation preview consent contains a provider outside the exact allowlist.'
        }
    }
    return $consent
}

function Assert-RabbitRunCompanionMigrationConsentUnchanged {
    param(
        [Parameter(Mandatory = $true)]$Consent,
        [Parameter(Mandatory = $true)][string]$GamePath
    )

    $approved = @{}
    foreach ($entry in @($Consent.providers)) { $approved[[string]$entry.name] = [string]$entry.sha256 }
    foreach ($name in $script:RabbitRunCompanionSupersededProviders) {
        $path = Join-Path $GamePath $name
        $exists = Test-Path -LiteralPath $path -PathType Leaf
        if ($approved.ContainsKey($name)) {
            if (-not $exists -or (Get-RabbitRunCompanionFileSha256Strict -Path $path) -cne [string]$approved[$name]) {
                throw "A legacy provider changed after the approved preview: $name"
            }
        }
        elseif ($exists) {
            throw "A legacy provider appeared after the approved preview: $name"
        }
    }
}

if (-not ('RabbitRunCompanionMigrationNative' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

public static class RabbitRunCompanionMigrationNative
{
    private const uint GenericRead = 0x80000000;
    private const uint Delete = 0x00010000;
    private const uint ShareRead = 0x00000001;
    private const uint CreateNew = 1;
    private const uint OpenExisting = 3;
    private const int FileRenameInfo = 3;

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern SafeFileHandle CreateFile(
        string name, uint access, uint share, IntPtr security, uint creation, uint flags, IntPtr template);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool SetFileInformationByHandle(
        SafeFileHandle handle, int informationClass, IntPtr information, uint size);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern uint GetFinalPathNameByHandle(
        SafeFileHandle handle, System.Text.StringBuilder path, uint length, uint flags);

    public static FileStream OpenProvider(string path)
    {
        SafeFileHandle handle = CreateFile(
            path, GenericRead | Delete, ShareRead, IntPtr.Zero, OpenExisting, 0, IntPtr.Zero);
        if (handle.IsInvalid)
        {
            int error = Marshal.GetLastWin32Error();
            handle.Dispose();
            throw new Win32Exception(error, "Could not lock an approved legacy provider.");
        }
        return new FileStream(handle, FileAccess.Read);
    }

    public static FileStream CreateReservation(string path)
    {
        SafeFileHandle handle = CreateFile(
            path, GenericRead | Delete, ShareRead, IntPtr.Zero, CreateNew, 0, IntPtr.Zero);
        if (handle.IsInvalid)
        {
            int error = Marshal.GetLastWin32Error();
            handle.Dispose();
            throw new Win32Exception(error, "Could not reserve an exact legacy-provider path through migration commit.");
        }
        return new FileStream(handle, FileAccess.Read);
    }

    public static void RenameProvider(FileStream stream, string destination)
    {
        byte[] name = System.Text.Encoding.Unicode.GetBytes(destination);
        int rootOffset = IntPtr.Size == 8 ? 8 : 4;
        int lengthOffset = IntPtr.Size == 8 ? 16 : 8;
        int nameOffset = IntPtr.Size == 8 ? 20 : 12;
        int size = checked(nameOffset + name.Length + sizeof(char));
        IntPtr buffer = Marshal.AllocHGlobal(size);
        try
        {
            for (int i = 0; i < size; i++) Marshal.WriteByte(buffer, i, 0);
            Marshal.WriteByte(buffer, 0, 0);
            Marshal.WriteIntPtr(buffer, rootOffset, IntPtr.Zero);
            Marshal.WriteInt32(buffer, lengthOffset, name.Length);
            Marshal.Copy(name, 0, IntPtr.Add(buffer, nameOffset), name.Length);
            if (!SetFileInformationByHandle(stream.SafeFileHandle, FileRenameInfo, buffer, (uint)size))
                throw new Win32Exception(Marshal.GetLastWin32Error(), "The approved provider could not be atomically renamed by its locked handle.");
        }
        finally { Marshal.FreeHGlobal(buffer); }
    }

    public static string GetFinalPath(FileStream stream)
    {
        var path = new System.Text.StringBuilder(32768);
        uint length = GetFinalPathNameByHandle(stream.SafeFileHandle, path, (uint)path.Capacity, 0);
        if (length == 0 || length >= path.Capacity)
            throw new Win32Exception(Marshal.GetLastWin32Error(), "The locked migration file identity could not be resolved.");
        string value = path.ToString();
        return value.StartsWith(@"\\?\", StringComparison.Ordinal) ? value.Substring(4) : value;
    }
}
'@
}

function Get-RabbitRunCompanionOpenStreamSha256 {
    param([Parameter(Mandatory = $true)][IO.FileStream]$Stream)

    $position = $Stream.Position
    try {
        $Stream.Position = 0
        $hashAlgorithm = [Security.Cryptography.SHA256]::Create()
        try { return [BitConverter]::ToString($hashAlgorithm.ComputeHash($Stream)).Replace('-', '') }
        finally { $hashAlgorithm.Dispose() }
    }
    finally { $Stream.Position = $position }
}

function Assert-RabbitRunCompanionLockedMigrationFile {
    param(
        [Parameter(Mandatory = $true)][IO.FileStream]$Stream,
        [Parameter(Mandatory = $true)][string]$ExpectedPath,
        [Parameter(Mandatory = $true)][string]$ExpectedSha256
    )

    if ([IO.Path]::GetFullPath([RabbitRunCompanionMigrationNative]::GetFinalPath($Stream)) -ine [IO.Path]::GetFullPath($ExpectedPath) -or
        (Get-RabbitRunCompanionOpenStreamSha256 -Stream $Stream) -cne $ExpectedSha256) {
        throw 'A locked migration file changed identity or SHA-256.'
    }
}

function Get-RabbitRunCompanionOwnedExtensionGateJournalPath {
    param([Parameter(Mandatory = $true)][string]$UpdaterRoot)

    Join-Path ([IO.Path]::GetFullPath($UpdaterRoot).TrimEnd('\')) 'extension-gate\extension-gate.json'
}

function Assert-RabbitRunCompanionOwnedExtensionGateJournal {
    param(
        [Parameter(Mandatory = $true)]$Journal,
        [Parameter(Mandatory = $true)][string]$JournalPath,
        [Parameter(Mandatory = $true)][string]$GamePath,
        [Parameter(Mandatory = $true)][string]$InstallRoot,
        [Parameter(Mandatory = $true)][string]$UpdaterRoot
    )

    $game = [IO.Path]::GetFullPath($GamePath).TrimEnd('\')
    $install = [IO.Path]::GetFullPath($InstallRoot).TrimEnd('\')
    $updater = [IO.Path]::GetFullPath($UpdaterRoot).TrimEnd('\')
    $expectedJournal = Get-RabbitRunCompanionOwnedExtensionGateJournalPath -UpdaterRoot $updater
    $expectedActive = Join-Path $game 'arcdps_rabbitrun.dll'
    $expectedDisabled = Join-Path $game '.rabbitrun-disabled\compatibility-gate\arcdps_rabbitrun.dll'
    if ([long]$Journal.schemaVersion -ne 1 -or
        @('Prepared', 'Committed', 'RecoveryFailed') -cnotcontains [string]$Journal.status -or
        @('Enabled', 'Disabled') -cnotcontains [string]$Journal.desiredState -or
        [IO.Path]::GetFullPath([string]$Journal.gameRoot).TrimEnd('\') -ine $game -or
        [IO.Path]::GetFullPath([string]$Journal.installRoot).TrimEnd('\') -ine $install -or
        [IO.Path]::GetFullPath([string]$Journal.updaterRoot).TrimEnd('\') -ine $updater -or
        [IO.Path]::GetFullPath([string]$Journal.journalPath) -ine $expectedJournal -or
        [IO.Path]::GetFullPath($JournalPath) -ine $expectedJournal -or
        [IO.Path]::GetFullPath([string]$Journal.activePath) -ine $expectedActive -or
        [IO.Path]::GetFullPath([string]$Journal.disabledPath) -ine $expectedDisabled -or
        -not (Test-RabbitRunCompanionPathWithinRoot -Root $game -Path ([string]$Journal.activePath)) -or
        -not (Test-RabbitRunCompanionPathWithinRoot -Root $game -Path ([string]$Journal.disabledPath)) -or
        -not (Test-RabbitRunCompanionPathWithinRoot -Root $updater -Path $expectedJournal) -or
        -not (Test-RabbitRunCompanionSha256 -Value ([string]$Journal.expectedSha256))) {
        throw 'The owned-extension compatibility gate journal escaped its exact trusted roots or schema.'
    }
    return $Journal
}

function Set-RabbitRunCompanionOwnedExtensionGateIntent {
    param(
        [Parameter(Mandatory = $true)][string]$GamePath,
        [Parameter(Mandatory = $true)][string]$InstallRoot,
        [Parameter(Mandatory = $true)][string]$UpdaterRoot,
        [Parameter(Mandatory = $true)][ValidateSet('Enabled', 'Disabled')][string]$DesiredState,
        [Parameter(Mandatory = $true)][string]$ExpectedSha256
    )

    if (-not (Test-RabbitRunCompanionSha256 -Value $ExpectedSha256)) {
        throw 'The owned-extension compatibility gate requires an exact SHA-256.'
    }
    $game = [IO.Path]::GetFullPath($GamePath).TrimEnd('\')
    $install = [IO.Path]::GetFullPath($InstallRoot).TrimEnd('\')
    $updater = [IO.Path]::GetFullPath($UpdaterRoot).TrimEnd('\')
    $journalPath = Get-RabbitRunCompanionOwnedExtensionGateJournalPath -UpdaterRoot $updater
    $activePath = Join-Path $game 'arcdps_rabbitrun.dll'
    $disabledPath = Join-Path $game '.rabbitrun-disabled\compatibility-gate\arcdps_rabbitrun.dll'
    if (-not (Test-RabbitRunCompanionPathWithinRoot -Root $game -Path $activePath) -or
        -not (Test-RabbitRunCompanionPathWithinRoot -Root $game -Path $disabledPath) -or
        -not (Test-RabbitRunCompanionPathWithinRoot -Root $updater -Path $journalPath)) {
        throw 'The owned-extension compatibility gate requires trusted non-reparse game and updater roots.'
    }

    if (Test-Path -LiteralPath $journalPath -PathType Leaf) {
        $existing = Get-Content -LiteralPath $journalPath -Raw | ConvertFrom-Json
        Assert-RabbitRunCompanionOwnedExtensionGateJournal -Journal $existing -JournalPath $journalPath -GamePath $game -InstallRoot $install -UpdaterRoot $updater | Out-Null
        if ([string]$existing.status -ne 'Committed') {
            if ([string]$existing.desiredState -cne $DesiredState -or
                [string]$existing.expectedSha256 -cne $ExpectedSha256) {
                throw 'An incomplete owned-extension compatibility gate must recover before its intent can change.'
            }
            return $journalPath
        }
    }

    $source = if (Test-Path -LiteralPath $activePath -PathType Leaf) { $activePath }
        elseif (Test-Path -LiteralPath $disabledPath -PathType Leaf) { $disabledPath }
        else { throw 'No installed owned extension is available to gate.' }
    if ((Get-RabbitRunCompanionFileSha256Strict -Path $source) -cne $ExpectedSha256) {
        throw 'The installed owned extension changed before its compatibility gate was journaled.'
    }
    $journal = [ordered]@{
        schemaVersion = 1
        status = 'Prepared'
        desiredState = $DesiredState
        gameRoot = $game
        installRoot = $install
        updaterRoot = $updater
        journalPath = $journalPath
        activePath = $activePath
        disabledPath = $disabledPath
        expectedSha256 = $ExpectedSha256
        pendingOperation = $null
        operations = @()
        createdUtc = [datetime]::UtcNow.ToString('o')
        committedUtc = $null
        error = $null
    }
    Write-RabbitRunCompanionDurableJson -Path $journalPath -Value $journal
    return $journalPath
}

function Invoke-RabbitRunCompanionOwnedExtensionGate {
    param(
        [Parameter(Mandatory = $true)][string]$JournalPath,
        [string]$GamePath,
        [string]$InstallRoot,
        [string]$UpdaterRoot,
        [string[]]$RunningProcessNames,
        [scriptblock]$ProcessIdentityAction,
        [scriptblock]$BeforeAtomicMoveAction,
        [scriptblock]$AfterAtomicMoveAction
    )

    $journal = Get-Content -LiteralPath $JournalPath -Raw | ConvertFrom-Json
    if ([string]::IsNullOrWhiteSpace($GamePath)) { $GamePath = [string]$journal.gameRoot }
    if ([string]::IsNullOrWhiteSpace($InstallRoot)) { $InstallRoot = [string]$journal.installRoot }
    if ([string]::IsNullOrWhiteSpace($UpdaterRoot)) { $UpdaterRoot = [string]$journal.updaterRoot }
    Assert-RabbitRunCompanionOwnedExtensionGateJournal -Journal $journal -JournalPath $JournalPath -GamePath $GamePath -InstallRoot $InstallRoot -UpdaterRoot $UpdaterRoot | Out-Null
    if ([string]$journal.status -ceq 'Committed') {
        return [pscustomobject]@{ Status = 'Committed'; JournalPath = $JournalPath; ActivePath = [string]$journal.activePath; DisabledPath = [string]$journal.disabledPath }
    }

    if ($PSBoundParameters.ContainsKey('RunningProcessNames')) {
        $ProcessIdentityAction = { $RunningProcessNames }.GetNewClosure()
    }
    elseif (-not $ProcessIdentityAction) {
        $ProcessIdentityAction = { Get-RabbitRunCompanionRunningProcessNames }
    }
    Assert-RabbitRunCompanionMigrationProcessesClosed -ProcessIdentityAction $ProcessIdentityAction
    $mutex = Enter-RabbitRunCompanionAppInstallMutex -LockPath (Join-Path $UpdaterRoot 'app-install.lock')
    if (-not $mutex) { throw 'Another RabbitRunCompanion application or installer owns the compatibility-gate window.' }
    $launchHandles = @()
    $sourceLock = $null
    try {
        Assert-RabbitRunCompanionMigrationProcessesClosed -ProcessIdentityAction $ProcessIdentityAction
        $launchHandles = @(Enter-RabbitRunCompanionMigrationLaunchExclusion -GamePath $GamePath -InstallRoot $InstallRoot)
        Assert-RabbitRunCompanionMigrationProcessesClosed -ProcessIdentityAction $ProcessIdentityAction
        $source = if ([string]$journal.desiredState -ceq 'Disabled') { [string]$journal.activePath } else { [string]$journal.disabledPath }
        $destination = if ([string]$journal.desiredState -ceq 'Disabled') { [string]$journal.disabledPath } else { [string]$journal.activePath }
        if ((Test-Path -LiteralPath $destination -PathType Leaf) -and -not (Test-Path -LiteralPath $source)) {
            if ((Get-RabbitRunCompanionFileSha256Strict -Path $destination) -cne [string]$journal.expectedSha256) {
                throw 'The recovered owned-extension compatibility destination has an unexpected SHA-256.'
            }
        }
        else {
            if (-not (Test-Path -LiteralPath $source -PathType Leaf) -or (Test-Path -LiteralPath $destination)) {
                throw 'The owned-extension compatibility gate found an ambiguous active/disabled layout.'
            }
            $sourceLock = [RabbitRunCompanionMigrationNative]::OpenProvider($source)
            Assert-RabbitRunCompanionLockedMigrationFile -Stream $sourceLock -ExpectedPath $source -ExpectedSha256 ([string]$journal.expectedSha256)
            New-Item -ItemType Directory -Path (Split-Path -Parent $destination) -Force | Out-Null
            $operation = [pscustomobject]@{ Kind = [string]$journal.desiredState; Source = $source; Destination = $destination; Sha256 = [string]$journal.expectedSha256 }
            $journal.pendingOperation = $operation
            Write-RabbitRunCompanionDurableJson -Path $JournalPath -Value $journal
            if ($BeforeAtomicMoveAction) { & $BeforeAtomicMoveAction $JournalPath $operation }
            Assert-RabbitRunCompanionMigrationProcessesClosed -ProcessIdentityAction $ProcessIdentityAction
            [RabbitRunCompanionMigrationNative]::RenameProvider($sourceLock, $destination)
            if ($AfterAtomicMoveAction) { & $AfterAtomicMoveAction $JournalPath $operation }
            Assert-RabbitRunCompanionLockedMigrationFile -Stream $sourceLock -ExpectedPath $destination -ExpectedSha256 ([string]$journal.expectedSha256)
            $operations = @($journal.operations)
            $operations += [pscustomobject]@{ kind = [string]$journal.desiredState; source = $source; destination = $destination; sha256 = [string]$journal.expectedSha256; completedUtc = [datetime]::UtcNow.ToString('o') }
            $journal.operations = $operations
        }
        $journal.status = 'Committed'
        $journal.pendingOperation = $null
        $journal.committedUtc = [datetime]::UtcNow.ToString('o')
        $journal.error = $null
        Write-RabbitRunCompanionDurableJson -Path $JournalPath -Value $journal
        return [pscustomobject]@{ Status = 'Committed'; JournalPath = $JournalPath; ActivePath = [string]$journal.activePath; DisabledPath = [string]$journal.disabledPath }
    }
    catch {
        $journal.status = 'RecoveryFailed'
        $journal.error = $_.Exception.Message
        Write-RabbitRunCompanionDurableJson -Path $JournalPath -Value $journal
        throw
    }
    finally {
        if ($sourceLock) { $sourceLock.Dispose() }
        foreach ($handle in $launchHandles) { $handle.Dispose() }
        $mutex.Dispose()
    }
}

function Enter-RabbitRunCompanionMigrationProviderLocks {
    param(
        [Parameter(Mandatory = $true)]$Consent,
        [Parameter(Mandatory = $true)][string]$GamePath
    )

    $locks = @()
    try {
        foreach ($entry in @($Consent.providers)) {
            $name = [string]$entry.name
            $path = Join-Path $GamePath $name
            $stream = [RabbitRunCompanionMigrationNative]::OpenProvider($path)
            $locks += [pscustomobject]@{
                name = $name
                path = $path
                sha256 = [string]$entry.sha256
                stream = $stream
            }
            if ((Get-RabbitRunCompanionOpenStreamSha256 -Stream $stream) -cne [string]$entry.sha256) {
                throw "A legacy provider changed while acquiring its approved-preview lock: $name"
            }
        }
        $approved = @($Consent.providers | ForEach-Object { [string]$_.name })
        foreach ($name in $script:RabbitRunCompanionSupersededProviders) {
            if ($approved -cnotcontains $name -and (Test-Path -LiteralPath (Join-Path $GamePath $name) -PathType Leaf)) {
                throw "An unapproved legacy provider appeared while acquiring provider locks: $name"
            }
        }
        return $locks
    }
    catch {
        foreach ($lock in $locks) { if ($lock.stream) { $lock.stream.Dispose() } }
        throw
    }
}

function Assert-RabbitRunCompanionMigrationProviderBoundary {
    param(
        [Parameter(Mandatory = $true)]$Consent,
        [Parameter(Mandatory = $true)][string]$GamePath,
        [Parameter(Mandatory = $true)][object[]]$LegacyEntries,
        [Parameter(Mandatory = $true)][object[]]$ProviderLocks
    )

    $approved = @{}
    foreach ($entry in @($Consent.providers)) { $approved[[string]$entry.name] = [string]$entry.sha256 }
    foreach ($name in $script:RabbitRunCompanionSupersededProviders) {
        $source = Join-Path $GamePath $name
        $legacyEntry = @($LegacyEntries | Where-Object { $_.name -ceq $name }) | Select-Object -First 1
        $disabled = $legacyEntry -and (Test-Path -LiteralPath $legacyEntry.disabled -PathType Leaf)
        if (-not $approved.ContainsKey($name)) {
            if (Test-Path -LiteralPath $source -PathType Leaf) {
                throw "An unapproved legacy provider appeared during migration: $name"
            }
        }
        elseif ($disabled) {
            if ((Test-Path -LiteralPath $source -PathType Leaf) -or
                (Get-RabbitRunCompanionFileSha256Strict -Path $legacyEntry.disabled) -cne [string]$approved[$name]) {
                throw "The approved provider boundary changed after disable: $name"
            }
        }
        else {
            $providerLock = @($ProviderLocks | Where-Object { $_.name -ceq $name }) | Select-Object -First 1
            if (-not $providerLock -or -not $providerLock.stream -or
                -not (Test-Path -LiteralPath $source -PathType Leaf) -or
                (Get-RabbitRunCompanionOpenStreamSha256 -Stream $providerLock.stream) -cne [string]$approved[$name]) {
                throw "The approved provider boundary changed before disable: $name"
            }
        }
    }
}

function Copy-RabbitRunCompanionOpenStreamDurably {
    param(
        [Parameter(Mandatory = $true)][IO.FileStream]$SourceStream,
        [Parameter(Mandatory = $true)][string]$Destination
    )

    $position = $SourceStream.Position
    try {
        $SourceStream.Position = 0
        $destinationStream = New-Object IO.FileStream(
            $Destination,
            [IO.FileMode]::Create,
            [IO.FileAccess]::Write,
            [IO.FileShare]::None,
            81920,
            [IO.FileOptions]::WriteThrough)
        try {
            $SourceStream.CopyTo($destinationStream)
            $destinationStream.Flush($true)
        }
        finally { $destinationStream.Dispose() }
    }
    finally { $SourceStream.Position = $position }
}

function Add-RabbitRunCompanionMigrationOperation {
    param(
        [Parameter(Mandatory = $true)]$Journal,
        [Parameter(Mandatory = $true)][string]$Kind,
        [Parameter(Mandatory = $true)][string]$Source,
        [Parameter(Mandatory = $true)][string]$Destination,
        [string]$Sha256
    )

    $operations = @($Journal.operations)
    $operations += [pscustomobject]@{
        kind = $Kind
        source = [IO.Path]::GetFullPath($Source)
        destination = $Destination
        sha256 = $Sha256
        completedUtc = [datetime]::UtcNow.ToString('o')
    }
    $Journal.operations = $operations
}

function Move-RabbitRunCompanionMigrationAtomically {
    param(
        [Parameter(Mandatory = $true)]$Journal,
        [Parameter(Mandatory = $true)][string]$Kind,
        [Parameter(Mandatory = $true)][string]$Source,
        [Parameter(Mandatory = $true)][string]$Destination,
        [scriptblock]$ProcessIdentityAction,
        [scriptblock]$BeforeAtomicMoveAction,
        [scriptblock]$AfterAtomicMoveAction,
        [IO.FileStream]$LockedSourceStream,
        [string]$ExpectedSha256
    )

    $fullSource = [IO.Path]::GetFullPath($Source)
    $fullDestination = [IO.Path]::GetFullPath($Destination)
    if ([IO.Path]::GetPathRoot($fullSource) -ine [IO.Path]::GetPathRoot($fullDestination)) {
        throw 'A migration atomic move crossed filesystem volumes.'
    }
    if (-not (Test-Path -LiteralPath $fullSource -PathType Leaf)) {
        throw "A migration move source is missing: $fullSource"
    }
    if (Test-Path -LiteralPath $fullDestination) {
        throw "A migration move destination already exists: $fullDestination"
    }
    New-Item -ItemType Directory -Path (Split-Path -Parent $fullDestination) -Force | Out-Null
    $operation = [pscustomobject]@{
        Kind = $Kind
        Source = $fullSource
        Destination = $fullDestination
        Sha256 = $ExpectedSha256
    }
    $Journal.pendingOperation = $operation
    Write-RabbitRunCompanionDurableJson -Path $Journal.journalPath -Value $Journal
    if ($BeforeAtomicMoveAction) { & $BeforeAtomicMoveAction $Journal.journalPath $operation }
    if ($ProcessIdentityAction) { Assert-RabbitRunCompanionMigrationProcessesClosed -ProcessIdentityAction $ProcessIdentityAction }
    if ($LockedSourceStream) {
        [RabbitRunCompanionMigrationNative]::RenameProvider($LockedSourceStream, $fullDestination)
        if (-not [string]::IsNullOrWhiteSpace($ExpectedSha256)) {
            Assert-RabbitRunCompanionLockedMigrationFile -Stream $LockedSourceStream -ExpectedPath $fullDestination -ExpectedSha256 $ExpectedSha256
        }
    }
    else {
        [IO.File]::Move($fullSource, $fullDestination)
        if (-not [string]::IsNullOrWhiteSpace($ExpectedSha256) -and
            (Get-RabbitRunCompanionFileSha256Strict -Path $fullDestination) -cne $ExpectedSha256) {
            throw 'An atomic migration destination failed its expected SHA-256 verification.'
        }
    }
    Add-RabbitRunCompanionMigrationOperation -Journal $Journal -Kind $Kind -Source $fullSource -Destination $fullDestination -Sha256 $ExpectedSha256
    $Journal.pendingOperation = $null
    Write-RabbitRunCompanionDurableJson -Path $Journal.journalPath -Value $Journal
    if ($AfterAtomicMoveAction) { & $AfterAtomicMoveAction $Journal.journalPath $operation }
}

function Assert-RabbitRunCompanionMigrationJournal {
    param(
        [Parameter(Mandatory = $true)]$Journal,
        [Parameter(Mandatory = $true)][string]$JournalPath,
        [Parameter(Mandatory = $true)][string]$GamePath,
        [Parameter(Mandatory = $true)][string]$UpdaterRoot
    )

    $gameRoot = [IO.Path]::GetFullPath($GamePath).TrimEnd('\')
    $updater = [IO.Path]::GetFullPath($UpdaterRoot).TrimEnd('\')
    $migrationRoot = [IO.Path]::GetFullPath([string]$Journal.migrationRoot).TrimEnd('\')
    $expectedMigrations = Join-Path $updater 'migrations'
    $expectedHoldingRoot = Join-Path $gameRoot ".rabbitrun-disabled\$([IO.Path]::GetFileName($migrationRoot))"
    if ($Journal.schemaVersion -ne 1 -or
        @('Prepared', 'Committed', 'Recovered', 'RecoveryFailed') -cnotcontains [string]$Journal.status -or
        [IO.Path]::GetFullPath([string]$Journal.gameRoot).TrimEnd('\') -ine $gameRoot -or
        [IO.Path]::GetFullPath([string]$Journal.updaterRoot).TrimEnd('\') -ine $updater -or
        [IO.Path]::GetFullPath([string]$Journal.holdingRoot).TrimEnd('\') -ine $expectedHoldingRoot.TrimEnd('\') -or
        -not (Test-RabbitRunCompanionPathWithinRoot -Root $expectedMigrations -Path $migrationRoot) -or
        [IO.Path]::GetFullPath($JournalPath) -ine (Join-Path $migrationRoot 'migration.json')) {
        throw 'The simplify-installation journal escaped its exact migration, updater, or game root.'
    }

    $entries = @($Journal.legacyProviders)
    $names = @($entries | ForEach-Object { [string]$_.name })
    if ($entries.Count -gt $script:RabbitRunCompanionSupersededProviders.Count -or
        @($names | Select-Object -Unique).Count -ne $names.Count) {
        throw 'The simplify-installation journal contains duplicate or excessive legacy providers.'
    }
    foreach ($entry in $entries) {
        if ($script:RabbitRunCompanionSupersededProviders -cnotcontains [string]$entry.name -or
            [IO.Path]::GetFullPath([string]$entry.source) -ine (Join-Path $gameRoot ([string]$entry.name)) -or
            -not (Test-RabbitRunCompanionPathWithinRoot -Root (Join-Path $migrationRoot 'backup') -Path ([string]$entry.backup)) -or
            -not (Test-RabbitRunCompanionPathWithinRoot -Root ([string]$Journal.holdingRoot) -Path ([string]$entry.disabled)) -or
            -not (Test-RabbitRunCompanionSha256 -Value ([string]$entry.sha256))) {
            throw 'The simplify-installation journal contains a non-exact or untrusted provider entry.'
        }
    }

    $extensionTarget = Join-Path $gameRoot 'arcdps_rabbitrun.dll'
    if ([IO.Path]::GetFullPath([string]$Journal.extension.target) -ine $extensionTarget -or
        -not (Test-RabbitRunCompanionPathWithinRoot -Root (Join-Path $migrationRoot 'backup') -Path ([string]$Journal.extension.backup)) -or
        -not (Test-RabbitRunCompanionPathWithinRoot -Root ([string]$Journal.holdingRoot) -Path ([string]$Journal.extension.priorHolding)) -or
        -not (Test-RabbitRunCompanionPathWithinRoot -Root ([string]$Journal.holdingRoot) -Path ([string]$Journal.extension.failedHolding)) -or
        -not (Test-RabbitRunCompanionSha256 -Value ([string]$Journal.extension.installedSha256)) -or
        ($Journal.extension.existed -and -not (Test-RabbitRunCompanionSha256 -Value ([string]$Journal.extension.priorSha256)))) {
        throw 'The simplify-installation journal contains an untrusted owned-extension entry.'
    }
    $compatibilityTarget = Join-Path $updater 'compatibility.json'
    $compatibilityHoldingRoot = Join-Path $migrationRoot 'holding'
    if ([IO.Path]::GetFullPath([string]$Journal.compatibility.target) -ine $compatibilityTarget -or
        -not (Test-RabbitRunCompanionPathWithinRoot -Root (Join-Path $migrationRoot 'backup') -Path ([string]$Journal.compatibility.backup)) -or
        -not (Test-RabbitRunCompanionPathWithinRoot -Root $compatibilityHoldingRoot -Path ([string]$Journal.compatibility.priorHolding)) -or
        -not (Test-RabbitRunCompanionPathWithinRoot -Root $compatibilityHoldingRoot -Path ([string]$Journal.compatibility.failedHolding)) -or
        -not (Test-RabbitRunCompanionPathWithinRoot -Root $migrationRoot -Path ([string]$Journal.compatibility.validated)) -or
        ($Journal.compatibility.existed -and -not (Test-RabbitRunCompanionSha256 -Value ([string]$Journal.compatibility.priorSha256))) -or
        (-not ([string]::IsNullOrWhiteSpace([string]$Journal.compatibility.publishedSha256)) -and
        -not (Test-RabbitRunCompanionSha256 -Value ([string]$Journal.compatibility.publishedSha256)))) {
        throw 'The simplify-installation journal contains an untrusted compatibility-state entry.'
    }
    $reservations = @($Journal.reservations | Where-Object { $null -ne $_ })
    if ($reservations.Count -gt 0) {
        $reservationNames = @($reservations | ForEach-Object { [string]$_.name })
        if ($reservations.Count -ne $script:RabbitRunCompanionSupersededProviders.Count -or
            @($reservationNames | Select-Object -Unique).Count -ne $reservations.Count) {
            throw 'The simplify-installation journal contains an incomplete provider-path reservation set.'
        }
        foreach ($reservation in $reservations) {
            if ($script:RabbitRunCompanionSupersededProviders -cnotcontains [string]$reservation.name -or
                [IO.Path]::GetFullPath([string]$reservation.source) -ine (Join-Path $gameRoot ([string]$reservation.name)) -or
                -not (Test-RabbitRunCompanionPathWithinRoot -Root ([string]$Journal.holdingRoot) -Path ([string]$reservation.holding)) -or
                [string]$reservation.sha256 -cne 'E3B0C44298FC1C149AFBF4C8996FB92427AE41E4649B934CA495991B7852B855') {
                throw 'The simplify-installation journal contains an untrusted provider-path reservation.'
            }
        }
    }
    return $Journal
}

function Get-RabbitRunCompanionVerifiedRestoreSource {
    param(
        [Parameter(Mandatory = $true)][string]$PreferredPath,
        [Parameter(Mandatory = $true)][string]$BackupPath,
        [Parameter(Mandatory = $true)][string]$ExpectedSha256,
        [Parameter(Mandatory = $true)][string]$ReconstructionRoot,
        [Parameter(Mandatory = $true)][string]$Name
    )

    if (Test-Path -LiteralPath $PreferredPath -PathType Leaf) {
        $preferredStream = [RabbitRunCompanionMigrationNative]::OpenProvider($PreferredPath)
        try {
            Assert-RabbitRunCompanionLockedMigrationFile -Stream $preferredStream -ExpectedPath $PreferredPath -ExpectedSha256 $ExpectedSha256
            return [pscustomobject]@{ Path = $PreferredPath; Stream = $preferredStream }
        }
        catch { $preferredStream.Dispose() }
    }
    if (-not (Test-Path -LiteralPath $BackupPath -PathType Leaf)) {
        throw "No verified dated backup is available to restore $Name."
    }
    $backupStream = [RabbitRunCompanionMigrationNative]::OpenProvider($BackupPath)
    try {
        Assert-RabbitRunCompanionLockedMigrationFile -Stream $backupStream -ExpectedPath $BackupPath -ExpectedSha256 $ExpectedSha256
        New-Item -ItemType Directory -Path $ReconstructionRoot -Force | Out-Null
        $reconstructed = Join-Path $ReconstructionRoot ("verified-restore-$([guid]::NewGuid().ToString('N'))-$Name")
        Copy-RabbitRunCompanionOpenStreamDurably -SourceStream $backupStream -Destination $reconstructed
    }
    finally { $backupStream.Dispose() }
    $reconstructedStream = [RabbitRunCompanionMigrationNative]::OpenProvider($reconstructed)
    try {
        Assert-RabbitRunCompanionLockedMigrationFile -Stream $reconstructedStream -ExpectedPath $reconstructed -ExpectedSha256 $ExpectedSha256
        return [pscustomobject]@{ Path = $reconstructed; Stream = $reconstructedStream }
    }
    catch {
        $reconstructedStream.Dispose()
        throw
    }
}

function Move-RabbitRunCompanionMigrationFileAside {
    param(
        [Parameter(Mandatory = $true)]$Journal,
        [Parameter(Mandatory = $true)][string]$Source,
        [Parameter(Mandatory = $true)][string]$DestinationRoot,
        [Parameter(Mandatory = $true)][scriptblock]$ProcessIdentityAction,
        [scriptblock]$BeforeAtomicMoveAction,
        [scriptblock]$AfterAtomicMoveAction
    )

    if (-not (Test-Path -LiteralPath $Source -PathType Leaf)) { return }
    New-Item -ItemType Directory -Path $DestinationRoot -Force | Out-Null
    $destination = Join-Path $DestinationRoot ("rollback-displaced-$([guid]::NewGuid().ToString('N'))-$([IO.Path]::GetFileName($Source))")
    $stream = [RabbitRunCompanionMigrationNative]::OpenProvider($Source)
    try {
        Move-RabbitRunCompanionMigrationAtomically -Journal $Journal -Kind 'Rollback' -Source $Source -Destination $destination -ProcessIdentityAction $ProcessIdentityAction -BeforeAtomicMoveAction $BeforeAtomicMoveAction -AfterAtomicMoveAction $AfterAtomicMoveAction -LockedSourceStream $stream
    }
    finally { $stream.Dispose() }
}

function Restore-RabbitRunCompanionVerifiedMigrationFile {
    param(
        [Parameter(Mandatory = $true)]$Journal,
        [Parameter(Mandatory = $true)][string]$PreferredPath,
        [Parameter(Mandatory = $true)][string]$BackupPath,
        [Parameter(Mandatory = $true)][string]$TargetPath,
        [Parameter(Mandatory = $true)][string]$ExpectedSha256,
        [Parameter(Mandatory = $true)][string]$ReconstructionRoot,
        [Parameter(Mandatory = $true)][string]$DisplacedRoot,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][scriptblock]$ProcessIdentityAction,
        [scriptblock]$BeforeAtomicMoveAction,
        [scriptblock]$AfterAtomicMoveAction
    )

    if (Test-Path -LiteralPath $TargetPath -PathType Leaf) {
        if ((Get-RabbitRunCompanionFileSha256Strict -Path $TargetPath) -ceq $ExpectedSha256) { return }
        Move-RabbitRunCompanionMigrationFileAside -Journal $Journal -Source $TargetPath -DestinationRoot $DisplacedRoot -ProcessIdentityAction $ProcessIdentityAction -BeforeAtomicMoveAction $BeforeAtomicMoveAction -AfterAtomicMoveAction $AfterAtomicMoveAction
    }
    $restoreSource = Get-RabbitRunCompanionVerifiedRestoreSource -PreferredPath $PreferredPath -BackupPath $BackupPath -ExpectedSha256 $ExpectedSha256 -ReconstructionRoot $ReconstructionRoot -Name $Name
    try {
        Move-RabbitRunCompanionMigrationAtomically -Journal $Journal -Kind 'Rollback' -Source $restoreSource.Path -Destination $TargetPath -ProcessIdentityAction $ProcessIdentityAction -BeforeAtomicMoveAction $BeforeAtomicMoveAction -AfterAtomicMoveAction $AfterAtomicMoveAction -LockedSourceStream $restoreSource.Stream -ExpectedSha256 $ExpectedSha256
    }
    finally { $restoreSource.Stream.Dispose() }
    if ((Get-RabbitRunCompanionFileSha256Strict -Path $TargetPath) -cne $ExpectedSha256) {
        throw "The verified restore destination failed SHA-256 verification: $Name"
    }
}

function Move-RabbitRunCompanionMigrationReservationsOut {
    param(
        [Parameter(Mandatory = $true)]$Journal,
        [Parameter(Mandatory = $true)][scriptblock]$ProcessIdentityAction,
        [scriptblock]$BeforeAtomicMoveAction,
        [scriptblock]$AfterAtomicMoveAction
    )

    foreach ($reservation in @($Journal.reservations | Where-Object { $null -ne $_ })) {
        $source = [string]$reservation.source
        $holding = [string]$reservation.holding
        $sha256 = [string]$reservation.sha256
        if (Test-Path -LiteralPath $source -PathType Leaf) {
            if (Test-Path -LiteralPath $holding) {
                throw "A provider-path reservation has both active and holding entries: $($reservation.name)"
            }
            $stream = [RabbitRunCompanionMigrationNative]::OpenProvider($source)
            try {
                $actualSha256 = Get-RabbitRunCompanionOpenStreamSha256 -Stream $stream
                if ($actualSha256 -cne $sha256) {
                    if ([string]$Journal.status -ceq 'Committed') {
                        throw "A committed provider-path reservation was replaced: $($reservation.name)"
                    }
                    continue
                }
                Assert-RabbitRunCompanionLockedMigrationFile -Stream $stream -ExpectedPath $source -ExpectedSha256 $sha256
                Move-RabbitRunCompanionMigrationAtomically -Journal $Journal -Kind 'Cleanup' -Source $source -Destination $holding -ProcessIdentityAction $ProcessIdentityAction -BeforeAtomicMoveAction $BeforeAtomicMoveAction -AfterAtomicMoveAction $AfterAtomicMoveAction -LockedSourceStream $stream -ExpectedSha256 $sha256
            }
            finally { $stream.Dispose() }
        }
        elseif (Test-Path -LiteralPath $holding -PathType Leaf) {
            if ((Get-RabbitRunCompanionFileSha256Strict -Path $holding) -cne $sha256) {
                throw "A provider-path reservation holding file failed SHA-256 verification: $($reservation.name)"
            }
        }
    }
}

function Complete-Patcher2MigrationCleanup {
    param(
        [Parameter(Mandatory = $true)]$Journal,
        [Parameter(Mandatory = $true)][string]$JournalPath,
        [Parameter(Mandatory = $true)][scriptblock]$ProcessIdentityAction,
        [scriptblock]$BeforeAtomicMoveAction,
        [scriptblock]$AfterAtomicMoveAction
    )

    Move-RabbitRunCompanionMigrationReservationsOut -Journal $Journal -ProcessIdentityAction $ProcessIdentityAction -BeforeAtomicMoveAction $BeforeAtomicMoveAction -AfterAtomicMoveAction $AfterAtomicMoveAction
    $Journal.cleanupCompletedUtc = [datetime]::UtcNow.ToString('o')
    $Journal.pendingOperation = $null
    Write-RabbitRunCompanionDurableJson -Path $JournalPath -Value $Journal
}

function Restore-Patcher2MigrationCore {
    param(
        [Parameter(Mandatory = $true)][string]$JournalPath,
        [Parameter(Mandatory = $true)][string]$GamePath,
        [Parameter(Mandatory = $true)][string]$UpdaterRoot,
        [scriptblock]$ProcessIdentityAction,
        [scriptblock]$BeforeAtomicMoveAction,
        [scriptblock]$AfterAtomicMoveAction
    )

    $journal = Get-Content -LiteralPath $JournalPath -Raw | ConvertFrom-Json
    Assert-RabbitRunCompanionMigrationJournal -Journal $journal -JournalPath $JournalPath -GamePath $GamePath -UpdaterRoot $UpdaterRoot | Out-Null
    if (-not $ProcessIdentityAction) { $ProcessIdentityAction = { Get-RabbitRunCompanionRunningProcessNames } }
    Assert-RabbitRunCompanionMigrationProcessesClosed -ProcessIdentityAction $ProcessIdentityAction
    if ([string]$journal.status -ceq 'Committed' -or [string]$journal.status -ceq 'Recovered') {
        return [pscustomobject]@{ Status = [string]$journal.status; JournalPath = $JournalPath }
    }

    $errors = @()
    try {
        Move-RabbitRunCompanionMigrationReservationsOut -Journal $journal -ProcessIdentityAction $ProcessIdentityAction -BeforeAtomicMoveAction $BeforeAtomicMoveAction -AfterAtomicMoveAction $AfterAtomicMoveAction
    }
    catch { $errors += $_.Exception.Message }
    try {
        $state = $journal.compatibility
        if ($state.existed) {
            Restore-RabbitRunCompanionVerifiedMigrationFile -Journal $journal -PreferredPath ([string]$state.priorHolding) -BackupPath ([string]$state.backup) -TargetPath ([string]$state.target) -ExpectedSha256 ([string]$state.priorSha256) -ReconstructionRoot (Join-Path ([string]$journal.migrationRoot) 'holding') -DisplacedRoot (Join-Path ([string]$journal.migrationRoot) 'holding') -Name 'prior compatibility state' -ProcessIdentityAction $ProcessIdentityAction -BeforeAtomicMoveAction $BeforeAtomicMoveAction -AfterAtomicMoveAction $AfterAtomicMoveAction
        }
        elseif (Test-Path -LiteralPath $state.target -PathType Leaf) {
            Move-RabbitRunCompanionMigrationFileAside -Journal $journal -Source ([string]$state.target) -DestinationRoot (Join-Path ([string]$journal.migrationRoot) 'holding') -ProcessIdentityAction $ProcessIdentityAction -BeforeAtomicMoveAction $BeforeAtomicMoveAction -AfterAtomicMoveAction $AfterAtomicMoveAction
        }
    }
    catch { $errors += $_.Exception.Message }
    $providers = @($journal.legacyProviders)
    for ($index = $providers.Count - 1; $index -ge 0; $index--) {
        $entry = $providers[$index]
        try {
            Restore-RabbitRunCompanionVerifiedMigrationFile -Journal $journal -PreferredPath ([string]$entry.disabled) -BackupPath ([string]$entry.backup) -TargetPath ([string]$entry.source) -ExpectedSha256 ([string]$entry.sha256) -ReconstructionRoot ([string]$journal.holdingRoot) -DisplacedRoot ([string]$journal.holdingRoot) -Name ([string]$entry.name) -ProcessIdentityAction $ProcessIdentityAction -BeforeAtomicMoveAction $BeforeAtomicMoveAction -AfterAtomicMoveAction $AfterAtomicMoveAction
        }
        catch { $errors += $_.Exception.Message }
    }

    try {
        $target = [string]$journal.extension.target
        if ($journal.extension.existed) {
            Restore-RabbitRunCompanionVerifiedMigrationFile -Journal $journal -PreferredPath ([string]$journal.extension.priorHolding) -BackupPath ([string]$journal.extension.backup) -TargetPath $target -ExpectedSha256 ([string]$journal.extension.priorSha256) -ReconstructionRoot ([string]$journal.holdingRoot) -DisplacedRoot ([string]$journal.holdingRoot) -Name 'prior owned extension' -ProcessIdentityAction $ProcessIdentityAction -BeforeAtomicMoveAction $BeforeAtomicMoveAction -AfterAtomicMoveAction $AfterAtomicMoveAction
        }
        elseif (Test-Path -LiteralPath $target -PathType Leaf) {
            Move-RabbitRunCompanionMigrationFileAside -Journal $journal -Source $target -DestinationRoot ([string]$journal.holdingRoot) -ProcessIdentityAction $ProcessIdentityAction -BeforeAtomicMoveAction $BeforeAtomicMoveAction -AfterAtomicMoveAction $AfterAtomicMoveAction
        }
    }
    catch { $errors += $_.Exception.Message }

    if ($errors.Count -gt 0) {
        $journal.status = 'RecoveryFailed'
        $journal.error = $errors -join '; '
        Write-RabbitRunCompanionDurableJson -Path $JournalPath -Value $journal
        throw "Simplify-installation rollback was incomplete: $($journal.error)"
    }
    $journal.status = 'Recovered'
    $journal.pendingOperation = $null
    $journal.recoveredUtc = [datetime]::UtcNow.ToString('o')
    Write-RabbitRunCompanionDurableJson -Path $JournalPath -Value $journal
    return [pscustomobject]@{ Status = 'Recovered'; JournalPath = $JournalPath }
}

function Restore-Patcher2Migration {
    param(
        [Parameter(Mandatory = $true)][string]$JournalPath,
        [Parameter(Mandatory = $true)][string]$GamePath,
        [Parameter(Mandatory = $true)][string]$UpdaterRoot,
        [string]$InstallRoot,
        [object[]]$LaunchExclusionHandles,
        [scriptblock]$ProcessIdentityAction,
        [scriptblock]$BeforeAtomicMoveAction,
        [scriptblock]$AfterAtomicMoveAction
    )

    if (-not $ProcessIdentityAction) { $ProcessIdentityAction = { Get-RabbitRunCompanionRunningProcessNames } }
    $ownedLaunchHandles = @()
    if (-not $LaunchExclusionHandles -or $LaunchExclusionHandles.Count -eq 0) {
        $journal = Get-Content -LiteralPath $JournalPath -Raw | ConvertFrom-Json
        if ([string]::IsNullOrWhiteSpace($InstallRoot)) { $InstallRoot = [string]$journal.installRoot }
        if ([string]::IsNullOrWhiteSpace($InstallRoot)) {
            throw 'Incomplete migration recovery requires the original RabbitRunCompanion install root.'
        }
        Assert-RabbitRunCompanionMigrationProcessesClosed -ProcessIdentityAction $ProcessIdentityAction
        $ownedLaunchHandles = @(Enter-RabbitRunCompanionMigrationLaunchExclusion -GamePath $GamePath -InstallRoot $InstallRoot)
        $LaunchExclusionHandles = $ownedLaunchHandles
        Assert-RabbitRunCompanionMigrationProcessesClosed -ProcessIdentityAction $ProcessIdentityAction
    }
    try {
        $launchExcludedProcessAction = { @() }
        $currentJournal = Get-Content -LiteralPath $JournalPath -Raw | ConvertFrom-Json
        Assert-RabbitRunCompanionMigrationJournal -Journal $currentJournal -JournalPath $JournalPath -GamePath $GamePath -UpdaterRoot $UpdaterRoot | Out-Null
        if ([string]::IsNullOrWhiteSpace([string]$currentJournal.installRoot) -or
            [IO.Path]::GetFullPath([string]$currentJournal.installRoot).TrimEnd('\') -ine [IO.Path]::GetFullPath($InstallRoot).TrimEnd('\')) {
            throw 'The simplify-installation journal does not match the executable launch-exclusion root.'
        }
        if ([string]$currentJournal.status -ceq 'Committed' -and
            @($currentJournal.reservations | Where-Object { $null -ne $_ }).Count -gt 0 -and
            [string]::IsNullOrWhiteSpace([string]$currentJournal.cleanupCompletedUtc)) {
            Complete-Patcher2MigrationCleanup -Journal $currentJournal -JournalPath $JournalPath -ProcessIdentityAction $launchExcludedProcessAction -BeforeAtomicMoveAction $BeforeAtomicMoveAction -AfterAtomicMoveAction $AfterAtomicMoveAction
            return [pscustomobject]@{ Status = 'Committed'; JournalPath = $JournalPath }
        }
        Restore-Patcher2MigrationCore -JournalPath $JournalPath -GamePath $GamePath -UpdaterRoot $UpdaterRoot -ProcessIdentityAction $launchExcludedProcessAction -BeforeAtomicMoveAction $BeforeAtomicMoveAction -AfterAtomicMoveAction $AfterAtomicMoveAction
    }
    finally {
        foreach ($handle in $ownedLaunchHandles) { $handle.Dispose() }
    }
}

function Recover-Patcher2Migrations {
    param(
        [string]$GamePath,
        [string]$InstallRoot,
        [Parameter(Mandatory = $true)][string]$UpdaterRoot,
        [object[]]$LaunchExclusionHandles,
        [scriptblock]$ProcessIdentityAction,
        [scriptblock]$BeforeAtomicMoveAction,
        [scriptblock]$AfterAtomicMoveAction
    )

    $migrationsRoot = Join-Path $UpdaterRoot 'migrations'
    if (-not (Test-Path -LiteralPath $migrationsRoot -PathType Container)) { return }
    foreach ($directory in @(Get-ChildItem -LiteralPath $migrationsRoot -Directory -Force | Sort-Object Name)) {
        $journalPath = Join-Path $directory.FullName 'migration.json'
        if (-not (Test-Path -LiteralPath $journalPath -PathType Leaf)) { continue }
        $journal = Get-Content -LiteralPath $journalPath -Raw | ConvertFrom-Json
        $needsCommittedCleanup = [string]$journal.status -ceq 'Committed' -and
            @($journal.reservations | Where-Object { $null -ne $_ }).Count -gt 0 -and
            [string]::IsNullOrWhiteSpace([string]$journal.cleanupCompletedUtc)
        if (@('Prepared', 'RecoveryFailed') -ccontains [string]$journal.status -or $needsCommittedCleanup) {
            $recoveryGamePath = if ([string]::IsNullOrWhiteSpace($GamePath)) { [string]$journal.gameRoot } else { $GamePath }
            if ([string]::IsNullOrWhiteSpace($recoveryGamePath) -or
                -not (Test-Path -LiteralPath (Join-Path $recoveryGamePath 'Gw2-64.exe') -PathType Leaf) -or
                -not (Test-RabbitRunCompanionPeX64 -Path (Join-Path $recoveryGamePath 'Gw2-64.exe'))) {
                throw 'An incomplete migration does not identify a validated Guild Wars 2 root.'
            }
            $recoveryInstallRoot = if ([string]::IsNullOrWhiteSpace($InstallRoot)) { [string]$journal.installRoot } else { $InstallRoot }
            Restore-Patcher2Migration -JournalPath $journalPath -GamePath $recoveryGamePath -InstallRoot $recoveryInstallRoot -UpdaterRoot $UpdaterRoot -LaunchExclusionHandles $LaunchExclusionHandles -ProcessIdentityAction $ProcessIdentityAction -BeforeAtomicMoveAction $BeforeAtomicMoveAction -AfterAtomicMoveAction $AfterAtomicMoveAction | Out-Null
        }
    }
}

function Invoke-Patcher2Migration {
    param(
        [Parameter(Mandatory = $true)][string]$GamePath,
        [Parameter(Mandatory = $true)][string]$InstallRoot,
        [string]$UpdaterRoot = (Get-RabbitRunCompanionUpdaterRoot),
        [string]$ManifestPath,
        [string]$SignaturePath,
        [string]$PublicKeyPath = (Get-RabbitRunCompanionBundledPublicKeyPath),
        [string]$GameBuild,
        [string]$StagedExtensionPath,
        [string]$CompatibilityStatePath,
        [Parameter(Mandatory = $true)][string]$MigrationConsentPath,
        [Parameter(Mandatory = $true)][string]$MigrationConsentSha256,
        [scriptblock]$ManifestDownloadAction,
        [scriptblock]$ExtensionDownloadAction,
        [scriptblock]$ProcessIdentityAction,
        [scriptblock]$WaitAction,
        [scriptblock]$ValidationAction,
        [scriptblock]$BeforeAtomicMoveAction,
        [scriptblock]$AfterAtomicMoveAction,
        [scriptblock]$BeforeCommitAction,
        [switch]$SimulateValidationFailure
    )

    $gameRoot = [IO.Path]::GetFullPath($GamePath).TrimEnd('\')
    $install = [IO.Path]::GetFullPath($InstallRoot).TrimEnd('\')
    $updater = [IO.Path]::GetFullPath($UpdaterRoot).TrimEnd('\')
    $expectedCompatibilityStatePath = Join-Path $updater 'compatibility.json'
    if (-not [string]::IsNullOrWhiteSpace($CompatibilityStatePath) -and
        [IO.Path]::GetFullPath($CompatibilityStatePath) -ine $expectedCompatibilityStatePath) {
        throw 'Simplify installation requires the canonical Patcher 2 compatibility-state path.'
    }
    $CompatibilityStatePath = $expectedCompatibilityStatePath
    if (-not (Test-Path -LiteralPath $gameRoot -PathType Container)) { throw 'The Guild Wars 2 migration directory does not exist.' }
    if (-not (Test-Path -LiteralPath $install -PathType Container)) { throw 'The RabbitRunCompanion install directory does not exist.' }
    if (-not (Test-RabbitRunCompanionPathWithinRoot -Root $gameRoot -Path (Join-Path $gameRoot '.rabbitrun-migration-probe')) -or
        -not (Test-RabbitRunCompanionPathWithinRoot -Root $updater -Path (Join-Path $updater 'migrations\root-probe'))) {
        throw 'Simplify installation requires trusted non-reparse game and updater roots.'
    }
    if (-not $ProcessIdentityAction) { $ProcessIdentityAction = { Get-RabbitRunCompanionRunningProcessNames } }
    $consent = Get-RabbitRunCompanionMigrationConsent -ConsentPath $MigrationConsentPath -GamePath $gameRoot -UpdaterRoot $updater -ExpectedSha256 $MigrationConsentSha256

    # Trust is established before the migrations directory or any game file is touched.
    $manifest = if ($ManifestPath) {
        if (-not $SignaturePath) { $SignaturePath = "$ManifestPath.sig" }
        Get-RabbitRunCompanionVerifiedPatcher2Manifest -ManifestPath $ManifestPath -SignaturePath $SignaturePath -PublicKeyPath $PublicKeyPath
    }
    else {
        Get-RabbitRunCompanionVerifiedRemotePatcher2Manifest -PublicKeyPath $PublicKeyPath -WorkRoot $updater -DownloadAction $ManifestDownloadAction
    }
    if ($manifest.published -ne $true) { throw 'Simplify installation requires published signed owned-extension evidence.' }
    if ([string]::IsNullOrWhiteSpace($GameBuild)) { $GameBuild = Get-RabbitRunCompanionOfficialGameBuild }
    if ([string]::IsNullOrWhiteSpace($GameBuild)) { throw 'Simplify installation requires the authoritative numeric GW2 build.' }
    $evidence = @($manifest.compatibilityEvidence | Where-Object { [string]$_.gameBuild -ceq $GameBuild })
    if ($evidence.Count -ne 1 -or [long]$evidence[0].companionProtocol -ne 2) {
        throw 'The signed owned-extension evidence does not authorize this exact GW2 build and protocol 2.'
    }
    $evidence = $evidence[0]
    $extensionAsset = @($manifest.ownedAssets | Where-Object { $_.name -ceq 'arcdps_rabbitrun.dll' }) | Select-Object -First 1
    $clientAsset = @($manifest.ownedAssets | Where-Object { $_.name -ceq 'RabbitRunCompanion.exe' }) | Select-Object -First 1
    $clientPath = Join-Path $install 'RabbitRunCompanion.exe'
    $officialPath = Join-Path $gameRoot 'd3d11.dll'
    if (-not (Test-RabbitRunCompanionProviderBinary -Name 'arcDPS' -Path $officialPath) -or
        (Get-FileHash -LiteralPath $officialPath -Algorithm SHA256).Hash -cne [string]$evidence.officialArcDpsSha256) {
        throw 'The installed official arcDPS file does not match the signed compatibility evidence.'
    }
    if (-not (Test-Path -LiteralPath $clientPath -PathType Leaf) -or
        (Get-Item -LiteralPath $clientPath).Length -ne [long]$clientAsset.size -or
        (Get-FileHash -LiteralPath $clientPath -Algorithm SHA256).Hash -cne [string]$clientAsset.sha256) {
        throw 'The installed companion does not match the signed owned package.'
    }

    $verifiedSource = $null
    $downloadTemp = $null
    $migrationMutex = $null
    $launchExclusionHandles = @()
    $providerLocks = @()
    $priorExtensionLock = $null
    $priorCompatibilityLock = $null
    $installedExtensionLock = $null
    $validatedCompatibilityLock = $null
    $reservationLocks = @()
    if ($StagedExtensionPath) {
        $verifiedSource = [IO.Path]::GetFullPath($StagedExtensionPath)
    }
    else {
        if (-not $ExtensionDownloadAction) {
            $ExtensionDownloadAction = { param($uri, $destination) Invoke-WebRequest -UseBasicParsing -Uri $uri -OutFile $destination }
        }
        New-Item -ItemType Directory -Path $updater -Force | Out-Null
        $downloadTemp = Join-Path $updater ('verified-extension-' + [guid]::NewGuid().ToString('N') + '.dll')
        & $ExtensionDownloadAction ([string]$extensionAsset.downloadUrl) $downloadTemp
        $verifiedSource = $downloadTemp
    }
    try {
        if (-not (Test-Path -LiteralPath $verifiedSource -PathType Leaf) -or
            (Get-Item -LiteralPath $verifiedSource).Length -ne [long]$extensionAsset.size -or
            (Get-FileHash -LiteralPath $verifiedSource -Algorithm SHA256).Hash -cne [string]$extensionAsset.sha256 -or
            [string]$extensionAsset.sha256 -cne [string]$evidence.ownedExtensionSha256 -or
            -not (Test-RabbitRunCompanionProviderBinary -Name 'bridge' -Path $verifiedSource)) {
            throw 'The owned extension package failed its signed SHA-256, size, x64, or startup-export validation.'
        }

        Wait-RabbitRunCompanionMigrationProcessGate -ProcessIdentityAction $ProcessIdentityAction -WaitAction $WaitAction
        New-Item -ItemType Directory -Path $updater -Force | Out-Null
        $migrationMutex = Enter-RabbitRunCompanionAppInstallMutex -LockPath (Join-Path $updater 'app-install.lock')
        if (-not $migrationMutex) { throw 'Another RabbitRunCompanion application or installer owns the migration window.' }
        Assert-RabbitRunCompanionMigrationProcessesClosed -ProcessIdentityAction $ProcessIdentityAction
        Assert-RabbitRunCompanionMigrationConsentUnchanged -Consent $consent -GamePath $gameRoot
        if ((Get-RabbitRunCompanionFileSha256Strict -Path $officialPath) -cne [string]$evidence.officialArcDpsSha256 -or
            (Get-RabbitRunCompanionFileSha256Strict -Path $clientPath) -cne [string]$clientAsset.sha256 -or
            (Get-RabbitRunCompanionFileSha256Strict -Path $verifiedSource) -cne [string]$extensionAsset.sha256) {
            throw 'A signed migration input changed while waiting for the closed-process install window.'
        }
        $launchExclusionHandles = @(Enter-RabbitRunCompanionMigrationLaunchExclusion -GamePath $gameRoot -InstallRoot $install)
        Assert-RabbitRunCompanionMigrationProcessesClosed -ProcessIdentityAction $ProcessIdentityAction
        Assert-RabbitRunCompanionMigrationConsentUnchanged -Consent $consent -GamePath $gameRoot
        Recover-Patcher2Migrations -GamePath $gameRoot -InstallRoot $install -UpdaterRoot $updater -LaunchExclusionHandles $launchExclusionHandles -ProcessIdentityAction $ProcessIdentityAction
        Assert-RabbitRunCompanionMigrationConsentUnchanged -Consent $consent -GamePath $gameRoot
        $providerLocks = @(Enter-RabbitRunCompanionMigrationProviderLocks -Consent $consent -GamePath $gameRoot)

        $stamp = [datetime]::UtcNow.ToString("yyyyMMdd'T'HHmmss.fffffff'Z'", [Globalization.CultureInfo]::InvariantCulture)
        $migrationRoot = Join-Path $updater "migrations\$stamp"
        if (Test-Path -LiteralPath $migrationRoot) {
            $migrationRoot = "$migrationRoot-$([guid]::NewGuid().ToString('N'))"
        }
        $backupRoot = Join-Path $migrationRoot 'backup'
        $stagingRoot = Join-Path $migrationRoot 'staging'
        $migrationHoldingRoot = Join-Path $migrationRoot 'holding'
        $holdingRoot = Join-Path $gameRoot ".rabbitrun-disabled\$([IO.Path]::GetFileName($migrationRoot))"
        New-Item -ItemType Directory -Path $backupRoot, $stagingRoot, $migrationHoldingRoot, $holdingRoot -Force | Out-Null
        $stagedVerified = Join-Path $stagingRoot 'arcdps_rabbitrun.dll'
        Copy-RabbitRunCompanionFileDurably -Source $verifiedSource -Destination $stagedVerified
        if ((Get-FileHash -LiteralPath $stagedVerified -Algorithm SHA256).Hash -cne [string]$extensionAsset.sha256) {
            throw 'The owned extension changed while entering migration staging.'
        }

        $legacyEntries = @()
        foreach ($approvedProvider in @($consent.providers)) {
            $providerName = [string]$approvedProvider.name
            $source = Join-Path $gameRoot $providerName
            $sha256 = [string]$approvedProvider.sha256
            $backup = Join-Path $backupRoot $providerName
            $providerLock = @($providerLocks | Where-Object { $_.name -ceq $providerName }) | Select-Object -First 1
            Copy-RabbitRunCompanionOpenStreamDurably -SourceStream $providerLock.stream -Destination $backup
            if ((Get-FileHash -LiteralPath $backup -Algorithm SHA256).Hash -cne $sha256) {
                throw "The dated backup failed integrity verification: $providerName"
            }
            $legacyEntries += [pscustomobject]@{
                name = $providerName
                source = $source
                backup = $backup
                disabled = Join-Path $holdingRoot $providerName
                sha256 = $sha256
            }
        }

        $configurationEntries = @()
        $configurationBackupRoot = Join-Path $backupRoot 'configuration'
        foreach ($configName in $script:RabbitRunCompanionSupersededProviderConfigurations) {
            $source = Join-Path $gameRoot $configName
            if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { continue }
            $sha256 = Get-RabbitRunCompanionFileSha256Strict -Path $source
            $backup = Join-Path $configurationBackupRoot $configName
            New-Item -ItemType Directory -Path $configurationBackupRoot -Force | Out-Null
            Copy-RabbitRunCompanionFileDurably -Source $source -Destination $backup
            if ((Get-RabbitRunCompanionFileSha256Strict -Path $backup) -cne $sha256) {
                throw "The dated configuration backup failed integrity verification: $configName"
            }
            $configurationEntries += [pscustomobject]@{
                name = $configName
                source = $source
                backup = $backup
                sha256 = $sha256
            }
        }

        $extensionTarget = Join-Path $gameRoot 'arcdps_rabbitrun.dll'
        $extensionExisted = Test-Path -LiteralPath $extensionTarget -PathType Leaf
        $priorExtensionHash = $null
        $priorBackup = Join-Path $backupRoot 'arcdps_rabbitrun.dll.prior'
        if ($extensionExisted) {
            $priorExtensionLock = [RabbitRunCompanionMigrationNative]::OpenProvider($extensionTarget)
            $priorExtensionHash = Get-RabbitRunCompanionOpenStreamSha256 -Stream $priorExtensionLock
            Assert-RabbitRunCompanionLockedMigrationFile -Stream $priorExtensionLock -ExpectedPath $extensionTarget -ExpectedSha256 $priorExtensionHash
            Copy-RabbitRunCompanionOpenStreamDurably -SourceStream $priorExtensionLock -Destination $priorBackup
            if ((Get-RabbitRunCompanionFileSha256Strict -Path $priorBackup) -cne $priorExtensionHash) {
                throw 'The prior owned-extension backup failed integrity verification.'
            }
        }
        $compatibilityExisted = Test-Path -LiteralPath $CompatibilityStatePath -PathType Leaf
        $priorCompatibilityHash = $null
        $priorCompatibilityBackup = Join-Path $backupRoot 'compatibility.json.prior'
        if ($compatibilityExisted) {
            $priorCompatibilityLock = [RabbitRunCompanionMigrationNative]::OpenProvider($CompatibilityStatePath)
            $priorCompatibilityHash = Get-RabbitRunCompanionOpenStreamSha256 -Stream $priorCompatibilityLock
            Assert-RabbitRunCompanionLockedMigrationFile -Stream $priorCompatibilityLock -ExpectedPath $CompatibilityStatePath -ExpectedSha256 $priorCompatibilityHash
            Copy-RabbitRunCompanionOpenStreamDurably -SourceStream $priorCompatibilityLock -Destination $priorCompatibilityBackup
            if ((Get-RabbitRunCompanionFileSha256Strict -Path $priorCompatibilityBackup) -cne $priorCompatibilityHash) {
                throw 'The prior compatibility-state backup failed integrity verification.'
            }
        }
        $validatedCompatibilityPath = Join-Path $migrationRoot 'validated-compatibility.json'
        $journalPath = Join-Path $migrationRoot 'migration.json'
        $journal = [pscustomobject]@{
            schemaVersion = 1
            status = 'Prepared'
            gameRoot = $gameRoot
            updaterRoot = $updater
            installRoot = $install
            migrationRoot = $migrationRoot
            journalPath = $journalPath
            holdingRoot = $holdingRoot
            gameBuild = $GameBuild
            signedManifestSha256 = if ($ManifestPath) { (Get-FileHash -LiteralPath $ManifestPath -Algorithm SHA256).Hash } else { $null }
            legacyProviders = $legacyEntries
            configurationBackups = $configurationEntries
            extension = [pscustomobject]@{
                target = $extensionTarget
                backup = $priorBackup
                existed = [bool]$extensionExisted
                priorSha256 = $priorExtensionHash
                installedSha256 = [string]$extensionAsset.sha256
                priorHolding = Join-Path $holdingRoot 'arcdps_rabbitrun.dll.prior'
                failedHolding = Join-Path $holdingRoot 'arcdps_rabbitrun.dll.failed'
            }
            compatibility = [pscustomobject]@{
                target = $CompatibilityStatePath
                backup = $priorCompatibilityBackup
                existed = [bool]$compatibilityExisted
                priorSha256 = $priorCompatibilityHash
                publishedSha256 = $null
                validated = $validatedCompatibilityPath
                priorHolding = Join-Path $migrationHoldingRoot 'compatibility.json.prior'
                failedHolding = Join-Path $migrationHoldingRoot 'compatibility.json.failed'
            }
            reservations = @($script:RabbitRunCompanionSupersededProviders | ForEach-Object {
                [pscustomobject]@{
                    name = $_
                    source = Join-Path $gameRoot $_
                    holding = Join-Path $holdingRoot ("$_.commit-reservation")
                    sha256 = 'E3B0C44298FC1C149AFBF4C8996FB92427AE41E4649B934CA495991B7852B855'
                }
            })
            operations = @($legacyEntries | ForEach-Object {
                [pscustomobject]@{ kind = 'Backup'; source = $_.source; destination = $_.backup; sha256 = $_.sha256; completedUtc = [datetime]::UtcNow.ToString('o') }
            })
            pendingOperation = $null
            createdUtc = [datetime]::UtcNow.ToString('o')
            committedUtc = $null
            cleanupCompletedUtc = $null
            recoveredUtc = $null
            error = $null
        }
        Write-RabbitRunCompanionDurableJson -Path $journalPath -Value $journal

        try {
            $incoming = Join-Path $holdingRoot 'arcdps_rabbitrun.dll.incoming'
            Copy-RabbitRunCompanionFileDurably -Source $stagedVerified -Destination $incoming
            if ((Get-FileHash -LiteralPath $incoming -Algorithm SHA256).Hash -cne [string]$extensionAsset.sha256) {
                throw 'The same-volume owned extension staging file failed verification.'
            }
            Assert-RabbitRunCompanionMigrationProcessesClosed -ProcessIdentityAction $ProcessIdentityAction
            if ($extensionExisted) {
                Move-RabbitRunCompanionMigrationAtomically -Journal $journal -Kind 'Install' -Source $extensionTarget -Destination $journal.extension.priorHolding -ProcessIdentityAction $ProcessIdentityAction -BeforeAtomicMoveAction $BeforeAtomicMoveAction -AfterAtomicMoveAction $AfterAtomicMoveAction -LockedSourceStream $priorExtensionLock -ExpectedSha256 $priorExtensionHash
                $priorExtensionLock.Dispose()
                $priorExtensionLock = $null
            }
            Assert-RabbitRunCompanionMigrationProcessesClosed -ProcessIdentityAction $ProcessIdentityAction
            Move-RabbitRunCompanionMigrationAtomically -Journal $journal -Kind 'Install' -Source $incoming -Destination $extensionTarget -ProcessIdentityAction $ProcessIdentityAction -BeforeAtomicMoveAction $BeforeAtomicMoveAction -AfterAtomicMoveAction $AfterAtomicMoveAction -ExpectedSha256 ([string]$extensionAsset.sha256)

            $valid = (Get-FileHash -LiteralPath $extensionTarget -Algorithm SHA256).Hash -ceq [string]$extensionAsset.sha256 -and
                (Test-RabbitRunCompanionProviderBinary -Name 'bridge' -Path $extensionTarget) -and
                [long]$evidence.companionProtocol -eq 2
            if ($ValidationAction) { $valid = $valid -and [bool](& $ValidationAction $extensionTarget $evidence) }
            if ($SimulateValidationFailure) { $valid = $false }
            if (-not $valid) { throw 'The owned extension startup or protocol validation failed.' }
            $clientReadStream = @($launchExclusionHandles | Where-Object { [IO.Path]::GetFullPath($_.Name) -ieq $clientPath }) | Select-Object -First 1
            if (-not (Invoke-RabbitRunCompanionPatcher2CompatibilityPromotion -Manifest $manifest -GameBuild $GameBuild -GamePath $gameRoot -InstallRoot $install -CompatibilityStatePath $validatedCompatibilityPath -ClientReadStream $clientReadStream)) {
                throw 'The installed owned extension did not pass the Patcher 2 compatibility validation gate.'
            }
            $installedExtensionLock = [RabbitRunCompanionMigrationNative]::OpenProvider($extensionTarget)
            Assert-RabbitRunCompanionLockedMigrationFile -Stream $installedExtensionLock -ExpectedPath $extensionTarget -ExpectedSha256 ([string]$extensionAsset.sha256)
            $journal.compatibility.publishedSha256 = Get-RabbitRunCompanionFileSha256Strict -Path $validatedCompatibilityPath
            $validatedCompatibilityLock = [RabbitRunCompanionMigrationNative]::OpenProvider($validatedCompatibilityPath)
            Assert-RabbitRunCompanionLockedMigrationFile -Stream $validatedCompatibilityLock -ExpectedPath $validatedCompatibilityPath -ExpectedSha256 ([string]$journal.compatibility.publishedSha256)
            Add-RabbitRunCompanionMigrationOperation -Journal $journal -Kind 'Validate' -Source $extensionTarget -Destination 'x64 startup exports and companion protocol 2' -Sha256 ([string]$extensionAsset.sha256)
            Write-RabbitRunCompanionDurableJson -Path $journalPath -Value $journal

            Assert-RabbitRunCompanionMigrationProcessesClosed -ProcessIdentityAction $ProcessIdentityAction
            foreach ($entry in $legacyEntries) {
                Assert-RabbitRunCompanionMigrationProcessesClosed -ProcessIdentityAction $ProcessIdentityAction
                Assert-RabbitRunCompanionMigrationProviderBoundary -Consent $consent -GamePath $gameRoot -LegacyEntries $legacyEntries -ProviderLocks $providerLocks
                $providerLock = @($providerLocks | Where-Object { $_.name -ceq $entry.name }) | Select-Object -First 1
                if (-not $providerLock -or
                    (Get-RabbitRunCompanionOpenStreamSha256 -Stream $providerLock.stream) -cne [string]$entry.sha256) {
                    throw "A legacy provider changed after its backup: $($entry.name)"
                }
                Move-RabbitRunCompanionMigrationAtomically -Journal $journal -Kind 'Disable' -Source $entry.source -Destination $entry.disabled -ProcessIdentityAction $ProcessIdentityAction -BeforeAtomicMoveAction $BeforeAtomicMoveAction -AfterAtomicMoveAction $AfterAtomicMoveAction -LockedSourceStream $providerLock.stream -ExpectedSha256 ([string]$entry.sha256)
                if ((Get-RabbitRunCompanionOpenStreamSha256 -Stream $providerLock.stream) -cne [string]$entry.sha256) {
                    throw "A disabled provider no longer matches its approved preview: $($entry.name)"
                }
                $providerLock.stream.Dispose()
                $providerLock.stream = $null
                if ((Get-RabbitRunCompanionFileSha256Strict -Path $entry.disabled) -cne [string]$entry.sha256) {
                    throw "A disabled provider destination no longer matches its approved preview: $($entry.name)"
                }
                Assert-RabbitRunCompanionMigrationProviderBoundary -Consent $consent -GamePath $gameRoot -LegacyEntries $legacyEntries -ProviderLocks $providerLocks
            }

            Assert-RabbitRunCompanionMigrationProviderBoundary -Consent $consent -GamePath $gameRoot -LegacyEntries $legacyEntries -ProviderLocks $providerLocks

            Assert-RabbitRunCompanionMigrationProcessesClosed -ProcessIdentityAction $ProcessIdentityAction
            if ($compatibilityExisted) {
                Move-RabbitRunCompanionMigrationAtomically -Journal $journal -Kind 'Install' -Source $CompatibilityStatePath -Destination $journal.compatibility.priorHolding -ProcessIdentityAction $ProcessIdentityAction -BeforeAtomicMoveAction $BeforeAtomicMoveAction -AfterAtomicMoveAction $AfterAtomicMoveAction -LockedSourceStream $priorCompatibilityLock -ExpectedSha256 $priorCompatibilityHash
                $priorCompatibilityLock.Dispose()
                $priorCompatibilityLock = $null
            }
            Move-RabbitRunCompanionMigrationAtomically -Journal $journal -Kind 'Install' -Source $validatedCompatibilityPath -Destination $CompatibilityStatePath -ProcessIdentityAction $ProcessIdentityAction -BeforeAtomicMoveAction $BeforeAtomicMoveAction -AfterAtomicMoveAction $AfterAtomicMoveAction -LockedSourceStream $validatedCompatibilityLock -ExpectedSha256 ([string]$journal.compatibility.publishedSha256)

            foreach ($reservation in @($journal.reservations)) {
                if (Test-Path -LiteralPath $reservation.source) {
                    throw "A legacy provider was reintroduced before its commit reservation: $($reservation.name)"
                }
                $stream = [RabbitRunCompanionMigrationNative]::CreateReservation([string]$reservation.source)
                $reservationLocks += [pscustomobject]@{ entry = $reservation; stream = $stream }
                Assert-RabbitRunCompanionLockedMigrationFile -Stream $stream -ExpectedPath ([string]$reservation.source) -ExpectedSha256 ([string]$reservation.sha256)
            }
            Assert-RabbitRunCompanionLockedMigrationFile -Stream $installedExtensionLock -ExpectedPath $extensionTarget -ExpectedSha256 ([string]$journal.extension.installedSha256)
            Assert-RabbitRunCompanionLockedMigrationFile -Stream $validatedCompatibilityLock -ExpectedPath $CompatibilityStatePath -ExpectedSha256 ([string]$journal.compatibility.publishedSha256)
            foreach ($reservationLock in $reservationLocks) {
                Assert-RabbitRunCompanionLockedMigrationFile -Stream $reservationLock.stream -ExpectedPath ([string]$reservationLock.entry.source) -ExpectedSha256 ([string]$reservationLock.entry.sha256)
            }
            Assert-RabbitRunCompanionMigrationProcessesClosed -ProcessIdentityAction $ProcessIdentityAction
            if ($BeforeCommitAction) { & $BeforeCommitAction $journalPath }
            Assert-RabbitRunCompanionLockedMigrationFile -Stream $installedExtensionLock -ExpectedPath $extensionTarget -ExpectedSha256 ([string]$journal.extension.installedSha256)
            Assert-RabbitRunCompanionLockedMigrationFile -Stream $validatedCompatibilityLock -ExpectedPath $CompatibilityStatePath -ExpectedSha256 ([string]$journal.compatibility.publishedSha256)
            foreach ($reservationLock in $reservationLocks) {
                Assert-RabbitRunCompanionLockedMigrationFile -Stream $reservationLock.stream -ExpectedPath ([string]$reservationLock.entry.source) -ExpectedSha256 ([string]$reservationLock.entry.sha256)
            }
            $journal.status = 'Committed'
            $journal.pendingOperation = $null
            $journal.committedUtc = [datetime]::UtcNow.ToString('o')
            Write-RabbitRunCompanionDurableJson -Path $journalPath -Value $journal

            foreach ($reservationLock in $reservationLocks) {
                Move-RabbitRunCompanionMigrationAtomically -Journal $journal -Kind 'Cleanup' -Source ([string]$reservationLock.entry.source) -Destination ([string]$reservationLock.entry.holding) -ProcessIdentityAction $ProcessIdentityAction -BeforeAtomicMoveAction $BeforeAtomicMoveAction -AfterAtomicMoveAction $AfterAtomicMoveAction -LockedSourceStream $reservationLock.stream -ExpectedSha256 ([string]$reservationLock.entry.sha256)
                $reservationLock.stream.Dispose()
                $reservationLock.stream = $null
            }
            $journal.cleanupCompletedUtc = [datetime]::UtcNow.ToString('o')
            Write-RabbitRunCompanionDurableJson -Path $journalPath -Value $journal
            return [pscustomobject]@{ Status = 'Committed'; MigrationRoot = $migrationRoot; JournalPath = $journalPath }
        }
        catch {
            $migrationFailure = $_
            foreach ($reservationLock in $reservationLocks) {
                if ($reservationLock.stream) {
                    try {
                        if ((Test-Path -LiteralPath $reservationLock.entry.source -PathType Leaf) -and
                            -not (Test-Path -LiteralPath $reservationLock.entry.holding)) {
                            Move-RabbitRunCompanionMigrationAtomically -Journal $journal -Kind 'Cleanup' -Source ([string]$reservationLock.entry.source) -Destination ([string]$reservationLock.entry.holding) -ProcessIdentityAction $ProcessIdentityAction -LockedSourceStream $reservationLock.stream -ExpectedSha256 ([string]$reservationLock.entry.sha256)
                        }
                    }
                    finally {
                        $reservationLock.stream.Dispose()
                        $reservationLock.stream = $null
                    }
                }
            }
            if ($installedExtensionLock) { $installedExtensionLock.Dispose(); $installedExtensionLock = $null }
            if ($validatedCompatibilityLock) { $validatedCompatibilityLock.Dispose(); $validatedCompatibilityLock = $null }
            if ($priorExtensionLock) { $priorExtensionLock.Dispose(); $priorExtensionLock = $null }
            if ($priorCompatibilityLock) { $priorCompatibilityLock.Dispose(); $priorCompatibilityLock = $null }
            foreach ($providerLock in $providerLocks) {
                if ($providerLock.stream) {
                    $providerLock.stream.Dispose()
                    $providerLock.stream = $null
                }
            }
            try {
                Restore-Patcher2Migration -JournalPath $journalPath -GamePath $gameRoot -InstallRoot $install -UpdaterRoot $updater -LaunchExclusionHandles $launchExclusionHandles -ProcessIdentityAction $ProcessIdentityAction | Out-Null
            }
            catch {
                throw "Simplify installation failed and rollback was incomplete: $($_.Exception.Message). Original error: $($migrationFailure.Exception.Message) $($migrationFailure.InvocationInfo.PositionMessage)"
            }
            throw $migrationFailure
        }
    }
    finally {
        # A downloaded source is outside the active add-on directory. Preserve it
        # as recovery evidence rather than deleting migration-related bytes.
        if ($installedExtensionLock) { $installedExtensionLock.Dispose() }
        if ($validatedCompatibilityLock) { $validatedCompatibilityLock.Dispose() }
        if ($priorExtensionLock) { $priorExtensionLock.Dispose() }
        if ($priorCompatibilityLock) { $priorCompatibilityLock.Dispose() }
        foreach ($reservationLock in $reservationLocks) { if ($reservationLock.stream) { $reservationLock.stream.Dispose() } }
        foreach ($handle in $launchExclusionHandles) { $handle.Dispose() }
        foreach ($providerLock in $providerLocks) { if ($providerLock.stream) { $providerLock.stream.Dispose() } }
        if ($migrationMutex) { $migrationMutex.Dispose() }
    }
}

function Get-RabbitRunCompanionOfficialGameBuild {
    param([scriptblock]$RequestAction)

    if (-not $RequestAction) {
        $RequestAction = {
            param($uri)
            Invoke-RestMethod -UseBasicParsing -Method Get -Uri $uri -TimeoutSec 15
        }
    }
    try {
        $response = & $RequestAction $script:GW2BuildUrl
        if ($null -eq $response -or @($response.PSObject.Properties.Name) -cnotcontains 'id') { return $null }
        $value = $response.id
        if ($value -is [bool] -or $value -isnot [ValueType]) { return $null }
        $numericBuild = [long]0
        if (-not [long]::TryParse(
            [string]$value,
            [Globalization.NumberStyles]::None,
            [Globalization.CultureInfo]::InvariantCulture,
            [ref]$numericBuild) -or $numericBuild -le 0) { return $null }
        return $numericBuild.ToString([Globalization.CultureInfo]::InvariantCulture)
    }
    catch { return $null }
}

function Get-RabbitRunCompanionGameBuildStatus {
    param(
        [AllowNull()][string]$PreviousBuild,
        [AllowNull()][string]$CurrentBuild,
        [string[]]$RunningProcessNames = (Get-RabbitRunCompanionRunningProcessNames)
    )

    $changed = -not [string]::IsNullOrWhiteSpace($PreviousBuild) -and $PreviousBuild -cne $CurrentBuild
    $launcherOrGameActive = Test-RabbitRunCompanionProcessActive -RunningProcessNames $RunningProcessNames -BlockedNames @('ArenaNet', 'Gw2-64', 'Gw2')
    [pscustomobject]@{
        BuildChanged = $changed
        CanInstallAddons = -not ($changed -and $launcherOrGameActive)
        Status = if ($changed -and $launcherOrGameActive) { 'Official launcher update pending' } elseif ($changed) { 'Ready for compatibility validation' } else { 'Unchanged' }
    }
}

function Test-RabbitRunCompanionPathWithinRoot {
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [Parameter(Mandatory = $true)][string]$Path
    )
    $rootWithoutSeparator = [IO.Path]::GetFullPath($Root).TrimEnd('\')
    $fullRoot = $rootWithoutSeparator + '\'
    $fullPath = [IO.Path]::GetFullPath($Path)
    if (-not $fullPath.StartsWith($fullRoot, [StringComparison]::OrdinalIgnoreCase)) { return $false }

    foreach ($candidate in @($rootWithoutSeparator, $fullPath)) {
        $cursor = $candidate
        while (-not [string]::IsNullOrWhiteSpace($cursor)) {
            if (Test-Path -LiteralPath $cursor) {
                try {
                    $item = Get-Item -LiteralPath $cursor -Force
                    if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { return $false }
                }
                catch { return $false }
            }
            $parent = Split-Path -Parent $cursor
            if ([string]::IsNullOrWhiteSpace($parent) -or $parent -eq $cursor) { break }
            $cursor = $parent
        }
    }
    return $true
}

function Install-RabbitRunCompanionBridgeRepair {
    param(
        [Parameter(Mandatory = $true)][string]$GamePath,
        [Parameter(Mandatory = $true)][string]$PayloadPath,
        [Parameter(Mandatory = $true)][string]$ExpectedSha256,
        [string[]]$RunningProcessNames = (Get-RabbitRunCompanionRunningProcessNames)
    )

    Assert-RabbitRunCompanionRepairAllowed -RunningProcessNames $RunningProcessNames
    if ($ExpectedSha256 -cne $script:RabbitRunCompanionKnownBridgeHash) { throw 'The bridge hash is not the retained v1.0.4 shutdown-fix hash.' }
    if (-not (Test-Path -LiteralPath $PayloadPath -PathType Leaf)) { throw 'The verified bridge repair payload is missing.' }
    if ((Get-FileHash -LiteralPath $PayloadPath -Algorithm SHA256).Hash -cne $ExpectedSha256) {
        throw 'The bridge repair payload failed SHA-256 verification.'
    }

    $bridge = Join-Path $GamePath 'arcdps_bridge.dll'
    $backup = $null
    if (Test-Path -LiteralPath $bridge -PathType Leaf) {
        $stamp = Get-Date -Format 'yyyyMMdd-HHmmss-fffffff'
        $backup = "$bridge.rabbitrun-backup-$stamp"
        Copy-Item -LiteralPath $bridge -Destination $backup
    }
    $incoming = "$bridge.rabbitrun-new-$([guid]::NewGuid().ToString('N'))"
    try {
        Copy-Item -LiteralPath $PayloadPath -Destination $incoming
        if ((Get-FileHash -LiteralPath $incoming -Algorithm SHA256).Hash -cne $ExpectedSha256) { throw 'The prepared bridge repair failed verification.' }
        Copy-Item -LiteralPath $incoming -Destination $bridge -Force
        if ((Get-FileHash -LiteralPath $bridge -Algorithm SHA256).Hash -cne $ExpectedSha256) { throw 'The installed bridge failed verification.' }
        return [pscustomobject]@{ BridgePath = $bridge; BackupPath = $backup; Sha256 = $ExpectedSha256 }
    }
    catch {
        if ($backup -and (Test-Path -LiteralPath $backup)) { Copy-Item -LiteralPath $backup -Destination $bridge -Force }
        throw
    }
    finally {
        if (Test-Path -LiteralPath $incoming) { Remove-Item -LiteralPath $incoming -Force }
    }
}

function Restore-RabbitRunCompanionBridgeBackup {
    param(
        [Parameter(Mandatory = $true)][string]$GamePath,
        [Parameter(Mandatory = $true)][string]$BackupPath,
        [string[]]$RunningProcessNames = (Get-RabbitRunCompanionRunningProcessNames)
    )

    Assert-RabbitRunCompanionRepairAllowed -RunningProcessNames $RunningProcessNames
    if (-not (Test-Path -LiteralPath $BackupPath -PathType Leaf)) { throw 'No bridge backup was found.' }
    $bridge = Join-Path $GamePath 'arcdps_bridge.dll'
    $expected = (Get-FileHash -LiteralPath $BackupPath -Algorithm SHA256).Hash
    Copy-Item -LiteralPath $BackupPath -Destination $bridge -Force
    if ((Get-FileHash -LiteralPath $bridge -Algorithm SHA256).Hash -cne $expected) { throw 'Bridge restore verification failed.' }
    [pscustomobject]@{ BridgePath = $bridge; BackupPath = $BackupPath; Sha256 = $expected }
}

function Get-RabbitRunCompanionCanonicalCacheSchemaJson {
    param([Parameter(Mandatory = $true)][int]$ExpectedVersion)

    return ([ordered]@{ schemaVersion = $ExpectedVersion } | ConvertTo-Json -Depth 12)
}

function Get-RabbitRunCompanionCanonicalCacheSchemaSha256 {
    param([Parameter(Mandatory = $true)][int]$ExpectedVersion)

    $bytes = [Text.UTF8Encoding]::new($false).GetBytes((Get-RabbitRunCompanionCanonicalCacheSchemaJson -ExpectedVersion $ExpectedVersion))
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($bytes))).Replace('-', '') }
    finally { $sha.Dispose() }
}

function Repair-RabbitRunCompanionCacheSchema {
    param(
        [string]$DataRoot = (Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)) 'RabbitRunCompanion'),
        [Parameter(Mandatory = $true)][int]$ExpectedVersion,
        [string[]]$DisposableRelativePaths = @('marker-cache\recognition', 'marker-cache\frames')
    )

    $cacheRoot = Join-Path $DataRoot 'marker-cache'
    $schemaPath = Join-Path $cacheRoot 'cache-schema.json'
    $expectedHash = Get-RabbitRunCompanionCanonicalCacheSchemaSha256 -ExpectedVersion $ExpectedVersion
    $currentVersion = $null
    if (Test-Path -LiteralPath $schemaPath -PathType Leaf) {
        try {
            $observedVersion = (Get-Content -LiteralPath $schemaPath -Raw | ConvertFrom-Json).schemaVersion
            $isNumericScalar =
                $observedVersion -is [sbyte] -or $observedVersion -is [byte] -or
                $observedVersion -is [int16] -or $observedVersion -is [uint16] -or
                $observedVersion -is [int32] -or $observedVersion -is [uint32] -or
                $observedVersion -is [int64] -or $observedVersion -is [uint64] -or
                $observedVersion -is [single] -or $observedVersion -is [double] -or
                $observedVersion -is [decimal]
            if ($isNumericScalar) {
                $numericVersion = [decimal]$observedVersion
                if ($numericVersion -eq [decimal]::Truncate($numericVersion) -and
                    $numericVersion -ge [int]::MinValue -and
                    $numericVersion -le [int]::MaxValue) {
                    $currentVersion = [int]$numericVersion
                }
            }
        }
        catch { $currentVersion = $null }
        if ((Get-FileHash -LiteralPath $schemaPath -Algorithm SHA256).Hash -ceq $expectedHash) {
            return [pscustomobject]@{ Rebuilt = $false; SchemaPath = $schemaPath }
        }
    }

    New-Item -ItemType Directory -Path $cacheRoot -Force | Out-Null
    if ($currentVersion -ne $ExpectedVersion) {
        foreach ($relative in @($DisposableRelativePaths)) {
            if ([IO.Path]::IsPathRooted($relative) -or $relative -match '(^|\\)\.\.(\\|$)') { throw 'Unsafe disposable-cache path.' }
            $target = Join-Path $DataRoot $relative
            if (-not (Test-RabbitRunCompanionPathWithinRoot -Root $DataRoot -Path $target)) { throw 'Disposable-cache path escaped the data root.' }
            if (Test-Path -LiteralPath $target) { Remove-Item -LiteralPath $target -Recurse -Force }
            New-Item -ItemType Directory -Path $target -Force | Out-Null
        }
    }
    Write-RabbitRunCompanionDurableJson -Path $schemaPath -Value ([ordered]@{ schemaVersion = $ExpectedVersion })
    if ((Get-FileHash -LiteralPath $schemaPath -Algorithm SHA256).Hash -cne $expectedHash) {
        throw 'The canonical cache schema failed deterministic SHA-256 verification.'
    }
    return [pscustomobject]@{ Rebuilt = $true; SchemaPath = $schemaPath }
}

function Test-RabbitRunCompanionPackageFiles {
    param(
        [Parameter(Mandatory = $true)][string]$ExtractedRoot,
        [Parameter(Mandatory = $true)]$FileManifest
    )

    foreach ($file in @($FileManifest.files)) {
        if (-not (Test-RabbitRunCompanionManagedPath -RelativePath $file.path)) { return $false }
        if (-not (Test-RabbitRunCompanionSha256 -Value $file.sha256)) { return $false }
        $candidate = Join-Path $ExtractedRoot $file.path
        if (-not (Test-RabbitRunCompanionPathWithinRoot -Root $ExtractedRoot -Path $candidate)) { return $false }
        if (-not (Test-Path -LiteralPath $candidate -PathType Leaf)) { return $false }
        if ((Get-FileHash -LiteralPath $candidate -Algorithm SHA256).Hash -cne $file.sha256) { return $false }
    }
    return $true
}

function New-RabbitRunCompanionPrivateStagingDirectory {
    param([Parameter(Mandatory = $true)][string]$Root)

    New-Item -ItemType Directory -Path $Root -Force | Out-Null
    $path = Join-Path $Root ('private-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $path | Out-Null
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent().User
        $acl = New-Object Security.AccessControl.DirectorySecurity
        $acl.SetOwner($identity)
        $acl.SetAccessRuleProtection($true, $false)
        $rule = New-Object Security.AccessControl.FileSystemAccessRule(
            $identity,
            [Security.AccessControl.FileSystemRights]::FullControl,
            ([Security.AccessControl.InheritanceFlags]::ContainerInherit -bor [Security.AccessControl.InheritanceFlags]::ObjectInherit),
            [Security.AccessControl.PropagationFlags]::None,
            [Security.AccessControl.AccessControlType]::Allow)
        $acl.AddAccessRule($rule)
        Set-Acl -LiteralPath $path -AclObject $acl
        return $path
    }
    catch {
        Remove-Item -LiteralPath $path -Recurse -Force -ErrorAction SilentlyContinue
        throw 'Unable to create an ACL-restricted private update staging directory.'
    }
}

function Get-RabbitRunCompanionStreamSha256 {
    param([Parameter(Mandatory = $true)][IO.Stream]$Stream)

    $Stream.Position = 0
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($Stream))).Replace('-', '') }
    finally {
        $sha.Dispose()
        $Stream.Position = 0
    }
}

function Invoke-RabbitRunCompanionVerifiedArchiveExpansion {
    param(
        [Parameter(Mandatory = $true)][string]$PackagePath,
        [Parameter(Mandatory = $true)][string]$ExpectedPackageSha256,
        [Parameter(Mandatory = $true)][string]$DestinationPath,
        [Parameter(Mandatory = $true)][string]$PrivateRoot,
        [scriptblock]$BeforeExpansionAction
    )

    if (-not (Test-RabbitRunCompanionSha256 -Value $ExpectedPackageSha256)) {
        throw 'The staged package has no valid expected SHA-256.'
    }
    $privateDirectory = New-RabbitRunCompanionPrivateStagingDirectory -Root $PrivateRoot
    $snapshot = Join-Path $privateDirectory 'verified-package.zip'
    $guard = $null
    try {
        Copy-RabbitRunCompanionFileDurably -Source $PackagePath -Destination $snapshot
        $guard = [IO.File]::Open($snapshot, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
        if ((Get-RabbitRunCompanionStreamSha256 -Stream $guard) -cne $ExpectedPackageSha256) {
            throw 'The private staged package failed SHA-256 verification.'
        }
        if ($BeforeExpansionAction) { & $BeforeExpansionAction $snapshot | Out-Null }
        Expand-Archive -LiteralPath $snapshot -DestinationPath $DestinationPath
        if ((Get-RabbitRunCompanionStreamSha256 -Stream $guard) -cne $ExpectedPackageSha256) {
            throw 'The private staged package changed during expansion.'
        }
    }
    finally {
        if ($guard) { $guard.Dispose() }
        if (Test-Path -LiteralPath $privateDirectory) { Remove-Item -LiteralPath $privateDirectory -Recurse -Force }
    }
}

function Install-RabbitRunCompanionStagedPackage {
    param(
        [Parameter(Mandatory = $true)][string]$PackagePath,
        [Parameter(Mandatory = $true)][string]$ExpectedPackageSha256,
        [Parameter(Mandatory = $true)][string]$InstallRoot,
        [string]$BackupRoot = (Join-Path (Get-RabbitRunCompanionUpdaterRoot) 'backups'),
        [string]$DataRoot,
        [string[]]$RunningProcessNames = (Get-RabbitRunCompanionRunningProcessNames),
        [scriptblock]$ProcessIdentityAction,
        [scriptblock]$BeforeExpansionAction
    )

    Assert-RabbitRunCompanionInstallAllowed -RunningProcessNames $RunningProcessNames
    if (-not $ProcessIdentityAction) { $ProcessIdentityAction = { Get-RabbitRunCompanionRunningProcessNames } }

    $workRoot = Join-Path (Get-RabbitRunCompanionUpdaterRoot) ('install-' + [guid]::NewGuid().ToString('N'))
    $extractRoot = Join-Path $workRoot 'payload'
    New-Item -ItemType Directory -Path $extractRoot -Force | Out-Null
    try {
        Invoke-RabbitRunCompanionVerifiedArchiveExpansion -PackagePath $PackagePath -ExpectedPackageSha256 $ExpectedPackageSha256 -DestinationPath $extractRoot -PrivateRoot $workRoot -BeforeExpansionAction $BeforeExpansionAction
        $fileManifestPath = Join-Path $extractRoot 'preview-files.sha256.json'
        if (-not (Test-Path -LiteralPath $fileManifestPath -PathType Leaf)) { throw 'The package file manifest is missing.' }
        $fileManifest = Get-Content -LiteralPath $fileManifestPath -Raw | ConvertFrom-Json
        if (-not (Test-RabbitRunCompanionPackageFiles -ExtractedRoot $extractRoot -FileManifest $fileManifest)) {
            throw 'The extracted package failed file-hash or game-file-boundary validation.'
        }

        $backup = Join-Path $BackupRoot ((Get-Date -Format 'yyyyMMdd-HHmmss-fffffff') + '-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $backup -Force | Out-Null
        New-Item -ItemType Directory -Path $InstallRoot -Force | Out-Null
        $journal = @()
        try {
            Assert-RabbitRunCompanionInstallAllowed -RunningProcessNames @(& $ProcessIdentityAction)
            foreach ($file in @($fileManifest.files)) {
                $destination = Join-Path $InstallRoot $file.path
                if (-not (Test-RabbitRunCompanionPathWithinRoot -Root $InstallRoot -Path $destination)) { throw 'Install path escaped the application root.' }
                $destinationDirectory = Split-Path -Parent $destination
                New-Item -ItemType Directory -Path $destinationDirectory -Force | Out-Null
                $existed = Test-Path -LiteralPath $destination -PathType Leaf
                $backupFile = Join-Path $backup $file.path
                if ($existed) {
                    New-Item -ItemType Directory -Path (Split-Path -Parent $backupFile) -Force | Out-Null
                    Copy-Item -LiteralPath $destination -Destination $backupFile
                }
                $journal += [pscustomobject]@{ Destination = $destination; Existed = $existed; Backup = $backupFile }
                Assert-RabbitRunCompanionInstallAllowed -RunningProcessNames @(& $ProcessIdentityAction)
                Install-RabbitRunCompanionFileAtomically -Source (Join-Path $extractRoot $file.path) -Destination $destination -ExpectedSha256 $file.sha256
            }

            foreach ($file in @($fileManifest.files)) {
                $installed = Join-Path $InstallRoot $file.path
                if ((Get-FileHash -LiteralPath $installed -Algorithm SHA256).Hash -cne $file.sha256) { throw "Post-install verification failed for $($file.path)." }
            }
            if ($DataRoot -and $fileManifest.cacheSchema) {
                Repair-RabbitRunCompanionCacheSchema -DataRoot $DataRoot -ExpectedVersion $fileManifest.cacheSchema.version -DisposableRelativePaths @($fileManifest.cacheSchema.disposablePaths) | Out-Null
            }
            return [pscustomobject]@{ Status = 'Installed'; BackupPath = $backup; PackageSha256 = $ExpectedPackageSha256 }
        }
        catch {
            for ($index = $journal.Count - 1; $index -ge 0; $index--) {
                $item = $journal[$index]
                if ($item.Existed -and (Test-Path -LiteralPath $item.Backup)) {
                    Copy-Item -LiteralPath $item.Backup -Destination $item.Destination -Force
                }
                elseif (-not $item.Existed -and (Test-Path -LiteralPath $item.Destination)) {
                    Remove-Item -LiteralPath $item.Destination -Force
                }
            }
            throw
        }
    }
    finally {
        if (Test-Path -LiteralPath $workRoot) { Remove-Item -LiteralPath $workRoot -Recurse -Force }
    }
}

function Install-RabbitRunCompanionProviderSet {
    param(
        [Parameter(Mandatory = $true)][object[]]$Entries,
        [string]$BackupRoot = (Join-Path (Get-RabbitRunCompanionUpdaterRoot) 'provider-backups'),
        [string[]]$RunningProcessNames = (Get-RabbitRunCompanionRunningProcessNames),
        [scriptblock]$ProcessIdentityAction
    )

    Assert-RabbitRunCompanionInstallAllowed -RunningProcessNames $RunningProcessNames
    if (-not $ProcessIdentityAction) { $ProcessIdentityAction = { Get-RabbitRunCompanionRunningProcessNames } }
    if (@($Entries).Count -eq 0) { throw 'The provider install set is empty.' }
    foreach ($entry in @($Entries)) {
        if (-not (Test-Path -LiteralPath $entry.stagedPath -PathType Leaf) -or -not (Test-RabbitRunCompanionSha256 -Value $entry.sha256)) {
            throw 'A staged provider entry is missing or has no valid SHA-256.'
        }
        if ((Get-FileHash -LiteralPath $entry.stagedPath -Algorithm SHA256).Hash -cne $entry.sha256) {
            throw 'A staged provider entry failed SHA-256 verification.'
        }
        if (-not (Test-RabbitRunCompanionManagedPath -RelativePath ([IO.Path]::GetFileName([string]$entry.targetPath)))) {
            throw 'A provider target is an ArenaNet-owned or protected game file.'
        }
    }

    $backup = Join-Path $BackupRoot ((Get-Date -Format 'yyyyMMdd-HHmmss-fffffff') + '-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $backup -Force | Out-Null
    $journal = @()
    try {
        Assert-RabbitRunCompanionInstallAllowed -RunningProcessNames @(& $ProcessIdentityAction)
        foreach ($entry in @($Entries)) {
            $target = [IO.Path]::GetFullPath([string]$entry.targetPath)
            $targetDirectory = Split-Path -Parent $target
            New-Item -ItemType Directory -Path $targetDirectory -Force | Out-Null
            $existed = Test-Path -LiteralPath $target -PathType Leaf
            $backupPath = Join-Path $backup (([guid]::NewGuid().ToString('N')) + '-' + [IO.Path]::GetFileName($target))
            if ($existed) { Copy-Item -LiteralPath $target -Destination $backupPath }
            $journal += [pscustomobject]@{ Target = $target; Existed = $existed; Backup = $backupPath }
            Assert-RabbitRunCompanionInstallAllowed -RunningProcessNames @(& $ProcessIdentityAction)
            Install-RabbitRunCompanionFileAtomically -Source $entry.stagedPath -Destination $target -ExpectedSha256 $entry.sha256
            if ((Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -cne $entry.sha256) {
                throw "Provider post-install verification failed: $target"
            }
        }
        return [pscustomobject]@{ Status = 'Installed'; BackupPath = $backup; Count = @($Entries).Count }
    }
    catch {
        for ($index = $journal.Count - 1; $index -ge 0; $index--) {
            $item = $journal[$index]
            if ($item.Existed -and (Test-Path -LiteralPath $item.Backup)) {
                Copy-Item -LiteralPath $item.Backup -Destination $item.Target -Force
            }
            elseif (-not $item.Existed -and (Test-Path -LiteralPath $item.Target)) {
                Remove-Item -LiteralPath $item.Target -Force
            }
        }
        throw
    }
}

function Assert-RabbitRunCompanionPendingAuthorization {
    param(
        [Parameter(Mandatory = $true)]$Plan,
        [Parameter(Mandatory = $true)][string]$CurrentVersion,
        [Parameter(Mandatory = $true)][string]$InstallRoot,
        [Parameter(Mandatory = $true)][string]$DataRoot,
        [Parameter(Mandatory = $true)][string]$PublicKeyPath,
        [switch]$RecoveryAuthorizationOnly
    )

    if ([string]::IsNullOrWhiteSpace([string]$Plan.manifestPath) -or [string]::IsNullOrWhiteSpace([string]$Plan.signaturePath)) {
        throw 'The pending update has no signed-manifest authorization.'
    }
    $manifest = Get-RabbitRunCompanionVerifiedManifest -ManifestPath $Plan.manifestPath -SignaturePath $Plan.signaturePath -PublicKeyPath $PublicKeyPath
    $manifestDirectory = Split-Path -Parent ([IO.Path]::GetFullPath([string]$Plan.manifestPath))
    $authorizationRoot = Split-Path -Parent $manifestDirectory
    if ([IO.Path]::GetFileName($authorizationRoot) -ieq 'verified-manifests') {
        $authorizationRoot = Split-Path -Parent $authorizationRoot
    }

    if ($Plan.packagePath) {
        if (-not $RecoveryAuthorizationOnly -and -not (Test-RabbitRunCompanionVersionNewer -Candidate ([string]$Plan.version) -Current $CurrentVersion)) {
            throw 'The pending package is not newer than the running Rabbit Run Companion version.'
        }
        if (-not (Test-RabbitRunCompanionPathWithinRoot -Root $authorizationRoot -Path ([string]$Plan.packagePath))) {
            throw 'The pending package is outside its verified staging root.'
        }
        $artifact = @($manifest.release.artifacts | Where-Object {
            $_.name -ceq [IO.Path]::GetFileName([string]$Plan.packagePath) -and $_.sha256 -ceq [string]$Plan.packageSha256
        }) | Select-Object -First 1
        if (-not $artifact -or [string]$Plan.version -cne [string]$manifest.release.version) {
            throw 'The pending package is not authorized by the signed manifest.'
        }
    }

    $entries = @($Plan.providerEntries | Where-Object { $null -ne $_ })
    if ($entries.Count -gt 0) {
        if ($entries.Count -ne $script:RequiredCompatibilityComponents.Count -or
            @($entries.name | Select-Object -Unique).Count -ne $script:RequiredCompatibilityComponents.Count) {
            throw 'The pending provider plan is not an exact eight-component set.'
        }
        if ([string]::IsNullOrWhiteSpace([string]$Plan.compatibilitySetId)) {
            throw 'The pending provider plan has no signed full-set identity.'
        }
        $sets = @($manifest.compatibilitySets | Where-Object {
            $_.gameBuild -ceq [string]$Plan.gameBuild -and
            (Get-RabbitRunCompanionCompatibilitySetId -Set $_) -ceq [string]$Plan.compatibilitySetId
        })
        if ($sets.Count -ne 1) { throw 'The pending provider plan has no unique signed compatibility authorization.' }
        $set = $sets[0]
        if (-not $Plan.arcObservation -or
            [string]$Plan.arcObservation.sha256 -cne [string](@($set.components | Where-Object { $_.name -ceq 'arcDPS' }) | Select-Object -First 1).sha256) {
            throw 'The pending provider plan has no verified arcDPS observation.'
        }

        foreach ($required in $script:RequiredCompatibilityComponents) {
            $component = @($set.components | Where-Object { $_.name -ceq $required }) | Select-Object -First 1
            $entry = @($entries | Where-Object { $_.name -ceq $required }) | Select-Object -First 1
            if (-not $component -or -not $entry -or [string]$entry.sha256 -cne [string]$component.sha256) {
                throw 'A pending provider entry is not authorized by the signed compatibility set.'
            }
            $targetRoot = switch ([string]$component.scope) {
                'game' { [string]$Plan.gamePath }
                'install' { $InstallRoot }
                'data' { $DataRoot }
                default { $null }
            }
            if ([string]::IsNullOrWhiteSpace($targetRoot)) { throw 'A pending provider target root is unavailable.' }
            if ([string]$component.scope -ceq 'game') {
                $gameExecutable = Join-Path $targetRoot 'Gw2-64.exe'
                if (-not (Test-Path -LiteralPath $gameExecutable -PathType Leaf) -or (Get-RabbitRunCompanionGameBuild -GamePath $targetRoot) -cne [string]$set.gameBuild) {
                    throw 'The pending provider game root/build no longer matches the signed compatibility set.'
                }
            }
            $expectedTarget = Join-Path $targetRoot ([string]$component.relativePath)
            if (-not (Test-RabbitRunCompanionPathWithinRoot -Root $targetRoot -Path $expectedTarget) -or
                [IO.Path]::GetFullPath([string]$entry.targetPath) -ine [IO.Path]::GetFullPath($expectedTarget)) {
                throw 'A pending provider target escaped or differed from its signed scope.'
            }
            if (-not (Test-RabbitRunCompanionPathWithinRoot -Root $authorizationRoot -Path ([string]$entry.stagedPath))) {
                throw 'A pending provider source is outside its verified staging root.'
            }
        }
    }
    elseif (-not $Plan.packagePath) {
        throw 'The signed pending plan contains no installable entries.'
    }
    return $manifest
}

function Get-RabbitRunCompanionStagedPackageTargets {
    param(
        [Parameter(Mandatory = $true)][string]$PackagePath,
        [Parameter(Mandatory = $true)][string]$ExpectedPackageSha256,
        [Parameter(Mandatory = $true)][string]$InstallRoot,
        [string]$DataRoot,
        [switch]$IncludeHashes
    )

    $inspectionRoot = Join-Path ([IO.Path]::GetTempPath()) ('rabbitrun-package-inspection-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $inspectionRoot | Out-Null
    try {
        Invoke-RabbitRunCompanionVerifiedArchiveExpansion -PackagePath $PackagePath -ExpectedPackageSha256 $ExpectedPackageSha256 -DestinationPath $inspectionRoot -PrivateRoot (Join-Path $inspectionRoot '.private')
        $manifestPath = Join-Path $inspectionRoot 'preview-files.sha256.json'
        if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) { throw 'The coordinated package file manifest is missing.' }
        $fileManifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
        if (-not (Test-RabbitRunCompanionPackageFiles -ExtractedRoot $inspectionRoot -FileManifest $fileManifest)) {
            throw 'The coordinated package failed extracted file verification.'
        }
        $targets = @()
        foreach ($file in @($fileManifest.files)) {
            $target = Join-Path $InstallRoot $file.path
            if (-not (Test-RabbitRunCompanionPathWithinRoot -Root $InstallRoot -Path $target)) { throw 'A coordinated package target escaped the install root.' }
            $targets += [pscustomobject]@{ TargetPath = [IO.Path]::GetFullPath($target); Sha256 = [string]$file.sha256; Ownership = 'PackageFile' }
        }
        if ($DataRoot -and $fileManifest.cacheSchema) {
            $cacheSchemaTarget = Join-Path $DataRoot 'marker-cache\cache-schema.json'
            if (-not (Test-RabbitRunCompanionPathWithinRoot -Root $DataRoot -Path $cacheSchemaTarget)) { throw 'The coordinated cache schema target escaped the data root.' }
            $targets += [pscustomobject]@{
                TargetPath = [IO.Path]::GetFullPath($cacheSchemaTarget)
                Sha256 = (Get-RabbitRunCompanionCanonicalCacheSchemaSha256 -ExpectedVersion ([int]$fileManifest.cacheSchema.version))
                Ownership = 'CacheSchema'
            }
            foreach ($relative in @($fileManifest.cacheSchema.disposablePaths)) {
                $cacheTarget = Join-Path $DataRoot ([string]$relative)
                if (-not (Test-RabbitRunCompanionPathWithinRoot -Root $DataRoot -Path $cacheTarget)) { throw 'A coordinated disposable cache target escaped the data root.' }
                $targets += [pscustomobject]@{ TargetPath = [IO.Path]::GetFullPath($cacheTarget); Sha256 = $null; Ownership = 'DisposableCache' }
            }
        }
        if ($IncludeHashes) { return $targets }
        return @($targets | ForEach-Object { $_.TargetPath })
    }
    finally {
        if (Test-Path -LiteralPath $inspectionRoot) { Remove-Item -LiteralPath $inspectionRoot -Recurse -Force }
    }
}

function Get-RabbitRunCompanionAuthorizedRecoveryTargets {
    param(
        [Parameter(Mandatory = $true)]$Journal,
        [Parameter(Mandatory = $true)][string]$InstallRoot,
        [Parameter(Mandatory = $true)][string]$DataRoot,
        [Parameter(Mandatory = $true)][string]$UpdaterRoot,
        [Parameter(Mandatory = $true)][string]$PublicKeyPath
    )

    $planPath = [IO.Path]::GetFullPath([string]$Journal.PendingPlanPath)
    if (-not (Test-Path -LiteralPath $planPath -PathType Leaf) -or
        -not (Test-RabbitRunCompanionSha256 -Value ([string]$Journal.PendingPlanSha256)) -or
        (Get-FileHash -LiteralPath $planPath -Algorithm SHA256).Hash -cne [string]$Journal.PendingPlanSha256) {
        throw 'The incomplete transaction no longer has its exact durable pending-plan authorization.'
    }
    if (-not (Test-RabbitRunCompanionPathWithinRoot -Root $UpdaterRoot -Path $planPath)) {
        throw 'The incomplete transaction pending plan escaped the updater root.'
    }
    $plan = Get-Content -LiteralPath $planPath -Raw | ConvertFrom-Json
    if ([string]$Journal.GameBuild -cne [string]$plan.gameBuild -or
        [string]$Journal.CompatibilitySetId -cne [string]$plan.compatibilitySetId) {
        throw 'The incomplete transaction game-build or compatibility-set identity changed.'
    }
    if (-not [string]::IsNullOrWhiteSpace([string]$Journal.GameRoot)) {
        if ([IO.Path]::GetFullPath([string]$Journal.GameRoot) -ine [IO.Path]::GetFullPath([string]$plan.gamePath) -or
            (Get-RabbitRunCompanionGameBuild -GamePath ([string]$Journal.GameRoot)) -cne [string]$Journal.GameBuild) {
            throw 'The incomplete transaction no longer matches its verified Guild Wars 2 build.'
        }
    }
    Assert-RabbitRunCompanionPendingAuthorization -Plan $plan -CurrentVersion ([string]$plan.version) -InstallRoot $InstallRoot -DataRoot $DataRoot -PublicKeyPath $PublicKeyPath -RecoveryAuthorizationOnly | Out-Null

    $targets = @($plan.providerEntries | Where-Object { $null -ne $_ } | ForEach-Object { [IO.Path]::GetFullPath([string]$_.targetPath) })
    if ($plan.packagePath) {
        $targets += @(Get-RabbitRunCompanionStagedPackageTargets -PackagePath $plan.packagePath -ExpectedPackageSha256 $plan.packageSha256 -InstallRoot $InstallRoot -DataRoot $DataRoot)
    }
    if ($plan.arcObservation) {
        $targets += [IO.Path]::GetFullPath((Join-Path $UpdaterRoot 'arc-observation-state.json'))
    }
    $targets = @($targets | Select-Object -Unique)
    if ($targets.Count -eq 0) { throw 'The signed pending plan authorizes no recovery targets.' }
    return $targets
}

function Assert-RabbitRunCompanionCoordinatedInstallJournal {
    param(
        [Parameter(Mandatory = $true)]$Journal,
        [Parameter(Mandatory = $true)][string]$JournalPath,
        [string]$InstallRoot,
        [string]$DataRoot,
        [string]$UpdaterRoot,
        [string[]]$AuthorizedTargets
    )

    if ($Journal.SchemaVersion -ne 2 -or [string]$Journal.TransactionId -notmatch '^[a-fA-F0-9]{32}$' -or
        @('Prepared', 'Committed', 'Recovered') -cnotcontains [string]$Journal.Status) {
        throw 'The coordinated update journal has an unsupported schema or state.'
    }
    $fullJournalPath = [IO.Path]::GetFullPath($JournalPath)
    $backupRoot = [IO.Path]::GetFullPath([string]$Journal.BackupRoot)
    $backupPath = [IO.Path]::GetFullPath([string]$Journal.BackupPath)
    $journalUpdaterRoot = [IO.Path]::GetFullPath([string]$Journal.UpdaterRoot)
    $journalInstallRoot = [IO.Path]::GetFullPath([string]$Journal.InstallRoot)
    $journalDataRoot = [IO.Path]::GetFullPath([string]$Journal.DataRoot)
    $pendingPlanPath = [IO.Path]::GetFullPath([string]$Journal.PendingPlanPath)
    $expectedBackupRoot = [IO.Path]::GetFullPath((Split-Path -Parent $fullJournalPath)).TrimEnd('\')
    $normalizedBackupRoot = $backupRoot.TrimEnd('\')
    $normalizedUpdaterRoot = $journalUpdaterRoot.TrimEnd('\')
    $backupRootIsTrusted = $normalizedBackupRoot -ieq $normalizedUpdaterRoot -or
        (Test-RabbitRunCompanionPathWithinRoot -Root $journalUpdaterRoot -Path $backupRoot)
    if ([string]$Journal.JournalPath -ine $fullJournalPath -or
        $normalizedBackupRoot -ine $expectedBackupRoot -or
        -not $backupRootIsTrusted -or
        -not (Test-RabbitRunCompanionPathWithinRoot -Root $backupRoot -Path $fullJournalPath) -or
        -not (Test-RabbitRunCompanionPathWithinRoot -Root $backupRoot -Path $backupPath) -or
        -not (Test-RabbitRunCompanionPathWithinRoot -Root $journalUpdaterRoot -Path $pendingPlanPath)) {
        throw 'The coordinated update journal escaped its backup, updater, or pending-plan root.'
    }
    foreach ($expected in @(
        [pscustomobject]@{ Actual = $journalInstallRoot; Expected = $InstallRoot },
        [pscustomobject]@{ Actual = $journalDataRoot; Expected = $DataRoot },
        [pscustomobject]@{ Actual = $journalUpdaterRoot; Expected = $UpdaterRoot })) {
        if (-not [string]::IsNullOrWhiteSpace([string]$expected.Expected) -and
            $expected.Actual -ine [IO.Path]::GetFullPath([string]$expected.Expected)) {
            throw 'The coordinated update journal does not match the live trusted roots.'
        }
    }
    $trustedRoots = @($Journal.TrustedRoots | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } | ForEach-Object { [IO.Path]::GetFullPath([string]$_) })
    if ($trustedRoots.Count -eq 0 -or @($trustedRoots | Select-Object -Unique).Count -ne $trustedRoots.Count -or
        $trustedRoots -cnotcontains $journalInstallRoot -or $trustedRoots -cnotcontains $journalDataRoot -or $trustedRoots -cnotcontains $journalUpdaterRoot) {
        throw 'The coordinated update journal has incomplete or duplicate trusted roots.'
    }
    $additionalRoots = @($trustedRoots | Where-Object { $_ -ine $journalInstallRoot -and $_ -ine $journalDataRoot -and $_ -ine $journalUpdaterRoot })
    if ($additionalRoots.Count -gt 1 -or ($additionalRoots.Count -eq 1 -and
        ([string]$Journal.GameRoot -ine $additionalRoots[0] -or
         -not (Test-Path -LiteralPath (Join-Path $additionalRoots[0] 'Gw2-64.exe') -PathType Leaf) -or
         -not (Test-RabbitRunCompanionPeX64 -Path (Join-Path $additionalRoots[0] 'Gw2-64.exe'))))) {
        throw 'The coordinated update journal contains an untrusted game root.'
    }
    foreach ($root in $trustedRoots) {
        $filesystemRoot = [IO.Path]::GetPathRoot($root).TrimEnd('\')
        if ([string]::IsNullOrWhiteSpace($filesystemRoot) -or $root.TrimEnd('\') -ieq $filesystemRoot -or
            -not (Test-RabbitRunCompanionPathWithinRoot -Root $root -Path (Join-Path $root '.rabbitrun-root-probe'))) {
            throw 'The coordinated update journal contains an unsafe trusted root.'
        }
    }
    $authorizedKeys = $null
    if ($PSBoundParameters.ContainsKey('AuthorizedTargets')) {
        $authorizedKeys = @($AuthorizedTargets | ForEach-Object { [IO.Path]::GetFullPath([string]$_).ToUpperInvariant() } | Select-Object -Unique)
        if ($authorizedKeys.Count -ne @($AuthorizedTargets).Count) {
            throw 'The coordinated recovery allowlist contains duplicate targets.'
        }
    }
    $seen = @{}
    $entries = @($Journal.Entries | Where-Object { $null -ne $_ })
    if ($entries.Count -eq 0) { throw 'The coordinated update journal has no entries.' }
    foreach ($entry in $entries) {
        if ($null -eq $entry.Target -or $null -eq $entry.Backup -or $entry.Existed -isnot [bool] -or $entry.IsDirectory -isnot [bool]) {
            throw 'The coordinated update journal contains a malformed entry.'
        }
        $target = [IO.Path]::GetFullPath([string]$entry.Target)
        $backup = [IO.Path]::GetFullPath([string]$entry.Backup)
        $key = $target.ToUpperInvariant()
        if ($seen.ContainsKey($key) -or -not (@($trustedRoots | Where-Object { Test-RabbitRunCompanionPathWithinRoot -Root $_ -Path $target }).Count -gt 0) -or
            -not (Test-RabbitRunCompanionPathWithinRoot -Root $backupPath -Path $backup)) {
            throw 'The coordinated update journal contains a duplicate or untrusted entry.'
        }
        $owningRoot = @($trustedRoots | Where-Object { Test-RabbitRunCompanionPathWithinRoot -Root $_ -Path $target } | Sort-Object Length -Descending) | Select-Object -First 1
        $relativeTarget = $target.Substring(([IO.Path]::GetFullPath([string]$owningRoot).TrimEnd('\')).Length).TrimStart('\')
        if (-not (Test-RabbitRunCompanionManagedPath -RelativePath $relativeTarget)) {
            throw 'The coordinated update journal contains a protected recovery target.'
        }
        if ($null -ne $authorizedKeys -and $authorizedKeys -cnotcontains $key) {
            throw 'The coordinated update journal target is not exactly authorized by the signed pending plan.'
        }
        $seen[$key] = $true
        if ($entry.Existed) {
            $expectedType = if ($entry.IsDirectory) { 'Container' } else { 'Leaf' }
            if (-not (Test-Path -LiteralPath $backup -PathType $expectedType)) {
                throw 'The coordinated update journal is missing a required backup.'
            }
            if (-not (Test-RabbitRunCompanionSha256 -Value ([string]$entry.BackupSha256)) -or
                (Get-RabbitRunCompanionBackupSha256 -Path $backup -IsDirectory ([bool]$entry.IsDirectory)) -cne [string]$entry.BackupSha256) {
                throw 'The coordinated update journal backup failed integrity verification.'
            }
        }
    }
    if ($null -ne $authorizedKeys -and ($seen.Count -ne $authorizedKeys.Count -or @($authorizedKeys | Where-Object { -not $seen.ContainsKey($_) }).Count -gt 0)) {
        throw 'The coordinated update journal does not contain the exact signed-plan target set.'
    }
    return $Journal
}

function New-RabbitRunCompanionCoordinatedInstallJournal {
    param(
        [Parameter(Mandatory = $true)][object[]]$Targets,
        [Parameter(Mandatory = $true)][string]$BackupRoot,
        [string]$JournalPath = (Join-Path $BackupRoot 'active-transaction.json'),
        [Parameter(Mandatory = $true)][string]$InstallRoot,
        [Parameter(Mandatory = $true)][string]$DataRoot,
        [Parameter(Mandatory = $true)][string]$UpdaterRoot,
        [string]$PendingPlanPath = (Join-Path $UpdaterRoot 'pending-update.json'),
        [string[]]$AdditionalTrustedRoots = @(),
        [string]$GameBuild,
        [string]$CompatibilitySetId,
        [string]$PendingPlanSha256
    )

    if (Test-Path -LiteralPath $JournalPath -PathType Leaf) {
        throw 'An incomplete coordinated update journal must be recovered before a new mutation.'
    }
    $backupRoot = [IO.Path]::GetFullPath($BackupRoot)
    $backup = Join-Path $backupRoot ('coordinated-' + (Get-Date -Format 'yyyyMMdd-HHmmss-fffffff') + '-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $backup -Force | Out-Null
    $trustedRoots = @($InstallRoot, $DataRoot, $UpdaterRoot) + @($AdditionalTrustedRoots)
    $trustedRoots = @($trustedRoots | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } | ForEach-Object { [IO.Path]::GetFullPath([string]$_) } | Select-Object -Unique)
    $additionalRoots = @($trustedRoots | Where-Object { $_ -ine [IO.Path]::GetFullPath($InstallRoot) -and $_ -ine [IO.Path]::GetFullPath($DataRoot) -and $_ -ine [IO.Path]::GetFullPath($UpdaterRoot) })
    if ($additionalRoots.Count -gt 1 -or ($additionalRoots.Count -eq 1 -and
        (-not (Test-Path -LiteralPath (Join-Path $additionalRoots[0] 'Gw2-64.exe') -PathType Leaf) -or
         -not (Test-RabbitRunCompanionPeX64 -Path (Join-Path $additionalRoots[0] 'Gw2-64.exe'))))) {
        throw 'A coordinated update journal needs a validated Guild Wars 2 game root.'
    }
    $seen = @{}
    $journal = @()
    foreach ($candidate in @($Targets)) {
        $target = [IO.Path]::GetFullPath([string]$candidate)
        $key = $target.ToLowerInvariant()
        if ($seen.ContainsKey($key)) { continue }
        $seen[$key] = $true
        $existed = Test-Path -LiteralPath $target
        $isDirectory = $existed -and (Test-Path -LiteralPath $target -PathType Container)
        $backupPath = Join-Path $backup ([guid]::NewGuid().ToString('N'))
        if ($existed) {
            if ($isDirectory) { Copy-RabbitRunCompanionTreeDurably -Source $target -Destination $backupPath }
            else { Copy-RabbitRunCompanionFileDurably -Source $target -Destination $backupPath }
        }
        $backupSha256 = if ($existed) { Get-RabbitRunCompanionBackupSha256 -Path $backupPath -IsDirectory $isDirectory } else { $null }
        $journal += [pscustomobject]@{ Target = $target; Existed = $existed; IsDirectory = $isDirectory; Backup = $backupPath; BackupSha256 = $backupSha256 }
    }
    if ([string]::IsNullOrWhiteSpace($PendingPlanSha256) -and (Test-Path -LiteralPath $PendingPlanPath -PathType Leaf)) {
        $PendingPlanSha256 = (Get-FileHash -LiteralPath $PendingPlanPath -Algorithm SHA256).Hash
    }
    $result = [pscustomobject]@{
        SchemaVersion = 2
        TransactionId = [guid]::NewGuid().ToString('N')
        Status = 'Prepared'
        TrustedRoots = $trustedRoots
        BackupRoot = $backupRoot
        BackupPath = $backup
        JournalPath = [IO.Path]::GetFullPath($JournalPath)
        UpdaterRoot = [IO.Path]::GetFullPath($UpdaterRoot)
        InstallRoot = [IO.Path]::GetFullPath($InstallRoot)
        DataRoot = [IO.Path]::GetFullPath($DataRoot)
        GameRoot = if ($additionalRoots.Count -eq 1) { $additionalRoots[0] } else { $null }
        GameBuild = $GameBuild
        CompatibilitySetId = $CompatibilitySetId
        PendingPlanPath = [IO.Path]::GetFullPath($PendingPlanPath)
        PendingPlanSha256 = $PendingPlanSha256
        Entries = $journal
    }
    Write-RabbitRunCompanionDurableJson -Path $JournalPath -Value $result
    return $result
}

function Restore-RabbitRunCompanionCoordinatedInstallJournal {
    param(
        [Parameter(Mandatory = $true)]$Journal,
        [scriptblock]$ProcessIdentityAction
    )

    $errors = @()
    if (-not $ProcessIdentityAction) { $ProcessIdentityAction = { Get-RabbitRunCompanionRunningProcessNames } }
    $entries = @($Journal.Entries)
    for ($index = $entries.Count - 1; $index -ge 0; $index--) {
        $item = $entries[$index]
        try {
            Assert-RabbitRunCompanionInstallAllowed -RunningProcessNames @(& $ProcessIdentityAction)
            if ($item.Existed) {
                $observedBackup = Get-RabbitRunCompanionBackupSha256 -Path $item.Backup -IsDirectory ([bool]$item.IsDirectory)
                if ($observedBackup -cne [string]$item.BackupSha256) {
                    throw 'A transaction backup failed integrity verification immediately before restore.'
                }
                if ($item.IsDirectory) {
                    Restore-RabbitRunCompanionTreeAtomically -Source $item.Backup -Destination $item.Target -ExpectedSha256 $item.BackupSha256
                }
                else {
                    Install-RabbitRunCompanionFileAtomically -Source $item.Backup -Destination $item.Target -ExpectedSha256 $item.BackupSha256
                }
            }
            elseif (Test-Path -LiteralPath $item.Target) {
                Remove-Item -LiteralPath $item.Target -Recurse -Force
            }
        }
        catch { $errors += $_.Exception.Message }
    }
    return $errors
}

function Set-RabbitRunCompanionCoordinatedJournalStatus {
    param(
        [Parameter(Mandatory = $true)]$Journal,
        [Parameter(Mandatory = $true)][ValidateSet('Committed', 'Recovered')][string]$Status
    )

    $Journal.Status = $Status
    Write-RabbitRunCompanionDurableJson -Path $Journal.JournalPath -Value $Journal
}

function Remove-RabbitRunCompanionTransactionJournal {
    param([Parameter(Mandatory = $true)][string]$Path)
    try { Remove-Item -LiteralPath $Path -Force -ErrorAction Stop }
    catch { }
}

function Recover-RabbitRunCompanionIncompleteTransaction {
    param(
        [Parameter(Mandatory = $true)][string]$JournalPath,
        [string]$InstallRoot,
        [string]$DataRoot,
        [string]$UpdaterRoot,
        [string]$PublicKeyPath = (Get-RabbitRunCompanionBundledPublicKeyPath),
        [string[]]$AuthorizedTargets,
        [string[]]$RunningProcessNames = (Get-RabbitRunCompanionRunningProcessNames),
        [scriptblock]$ProcessIdentityAction
    )

    if (-not (Test-Path -LiteralPath $JournalPath -PathType Leaf)) {
        return [pscustomobject]@{ Status = 'No journal' }
    }
    $journal = Get-Content -LiteralPath $JournalPath -Raw | ConvertFrom-Json
    Assert-RabbitRunCompanionCoordinatedInstallJournal -Journal $journal -JournalPath $JournalPath -InstallRoot $InstallRoot -DataRoot $DataRoot -UpdaterRoot $UpdaterRoot | Out-Null
    if ($journal.Status -ceq 'Prepared') {
        Assert-RabbitRunCompanionInstallAllowed -RunningProcessNames $RunningProcessNames
        if (-not $ProcessIdentityAction) { $ProcessIdentityAction = { Get-RabbitRunCompanionRunningProcessNames } }
        Assert-RabbitRunCompanionInstallAllowed -RunningProcessNames @(& $ProcessIdentityAction)
        if (-not $PSBoundParameters.ContainsKey('AuthorizedTargets')) {
            $AuthorizedTargets = @(Get-RabbitRunCompanionAuthorizedRecoveryTargets -Journal $journal -InstallRoot $InstallRoot -DataRoot $DataRoot -UpdaterRoot $UpdaterRoot -PublicKeyPath $PublicKeyPath)
        }
        Assert-RabbitRunCompanionCoordinatedInstallJournal -Journal $journal -JournalPath $JournalPath -InstallRoot $InstallRoot -DataRoot $DataRoot -UpdaterRoot $UpdaterRoot -AuthorizedTargets $AuthorizedTargets | Out-Null
        $errors = @(Restore-RabbitRunCompanionCoordinatedInstallJournal -Journal $journal -ProcessIdentityAction $ProcessIdentityAction)
        if ($errors.Count -gt 0) { throw "Incomplete update recovery failed: $($errors -join '; ')" }
        Set-RabbitRunCompanionCoordinatedJournalStatus -Journal $journal -Status 'Recovered'
        if (-not [string]::IsNullOrWhiteSpace($UpdaterRoot)) {
            Write-RabbitRunCompanionLastUpdateResult -UpdaterRoot $UpdaterRoot -Kind 'RolledBack' -Title 'Update rolled back' -Message 'The previous verified installation was restored during startup recovery.'
        }
        Remove-RabbitRunCompanionTransactionJournal -Path $JournalPath
        return [pscustomobject]@{ Status = 'Recovered' }
    }
    if ($journal.Status -ceq 'Committed' -and $journal.PendingPlanPath) {
        Complete-RabbitRunCompanionPendingPlan -Path ([string]$journal.PendingPlanPath)
    }
    Remove-RabbitRunCompanionTransactionJournal -Path $JournalPath
    return [pscustomobject]@{ Status = [string]$journal.Status }
}

function Write-RabbitRunCompanionPendingPlanOnce {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)]$Plan
    )

    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        return [pscustomobject]@{ Status = 'Existing'; Path = [IO.Path]::GetFullPath($Path) }
    }
    $entries = @($Plan.providerEntries | Where-Object { $null -ne $_ })
    if ($entries.Count -gt 0 -and
        ($entries.Count -ne $script:RequiredCompatibilityComponents.Count -or
         @($entries.name | Select-Object -Unique).Count -ne $script:RequiredCompatibilityComponents.Count -or
         @($script:RequiredCompatibilityComponents | ForEach-Object {
             $requiredName = $_
             if (@($entries | Where-Object { $_.name -ceq $requiredName }).Count -ne 1) { $requiredName }
         }).Count -gt 0)) {
        throw 'A coordinated provider plan must contain the exact eight verified entries.'
    }
    if (-not $Plan.transactionId) {
        $Plan | Add-Member -NotePropertyName transactionId -NotePropertyValue ([guid]::NewGuid().ToString('N')) -Force
    }
    $Plan | Add-Member -NotePropertyName immutable -NotePropertyValue $true -Force
    Write-RabbitRunCompanionDurableJson -Path $Path -Value $Plan
    return [pscustomobject]@{ Status = 'Written'; Path = [IO.Path]::GetFullPath($Path) }
}

function Get-RabbitRunCompanionPendingConsumptionPath {
    param([Parameter(Mandatory = $true)][string]$Path)
    return ([IO.Path]::GetFullPath($Path) + '.consumed.json')
}

function Test-RabbitRunCompanionPendingPlanConsumed {
    param([Parameter(Mandatory = $true)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
    $markerPath = Get-RabbitRunCompanionPendingConsumptionPath -Path $Path
    if (-not (Test-Path -LiteralPath $markerPath -PathType Leaf)) { return $false }
    try {
        $marker = Get-Content -LiteralPath $markerPath -Raw | ConvertFrom-Json
        return [string]$marker.sha256 -ceq (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
    }
    catch { return $false }
}

function Complete-RabbitRunCompanionPendingPlan {
    param([Parameter(Mandatory = $true)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return }
    $markerPath = Get-RabbitRunCompanionPendingConsumptionPath -Path $Path
    $marker = [ordered]@{
        schemaVersion = 1
        sha256 = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
        consumedUtc = [datetime]::UtcNow.ToString('o')
    }
    Write-RabbitRunCompanionDurableJson -Path $markerPath -Value $marker
    try { Remove-Item -LiteralPath $Path -Force -ErrorAction Stop }
    catch { }
}

function Write-RabbitRunCompanionLastUpdateResult {
    param(
        [Parameter(Mandatory = $true)][string]$UpdaterRoot,
        [Parameter(Mandatory = $true)][ValidateSet('Installed', 'RolledBack', 'ActionRequired')][string]$Kind,
        [Parameter(Mandatory = $true)][string]$Title,
        [Parameter(Mandatory = $true)][string]$Message
    )

    if ([string]::IsNullOrWhiteSpace($Title) -or [string]::IsNullOrWhiteSpace($Message)) {
        throw 'A durable update result requires a title and message.'
    }
    $root = [IO.Path]::GetFullPath($UpdaterRoot)
    New-Item -ItemType Directory -Path $root -Force | Out-Null
    $lock = Enter-RabbitRunCompanionUpdateLock -LockPath (Join-Path $root 'last-update-result.lock')
    if (-not $lock) { throw 'The durable update result is busy.' }
    try {
        $path = Join-Path $root 'last-update-result.json'
        Write-RabbitRunCompanionDurableJson -Path $path -Value ([ordered]@{
            schemaVersion = 1
            id = [guid]::NewGuid().ToString('N')
            kind = $Kind
            title = $Title
            message = $Message
            occurredUtc = [datetimeoffset]::UtcNow.ToString('o')
            acknowledged = $false
        })
    }
    finally { $lock.Dispose() }
}

function Add-RabbitRunCompanionSpentArcDpsAuthorization {
    param(
        [Parameter(Mandatory = $true)][string]$UpdaterRoot,
        [Parameter(Mandatory = $true)][string]$PlanSha256,
        [Parameter(Mandatory = $true)][string]$Nonce
    )

    if (-not (Test-RabbitRunCompanionSha256 -Value $PlanSha256) -or $Nonce -notmatch '^[A-Fa-f0-9]{64}$') {
        throw 'The live arcDPS authorization response is malformed.'
    }
    $path = Join-Path ([IO.Path]::GetFullPath($UpdaterRoot)) 'official-arcdps-spent.json'
    $entries = @()
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        $ledger = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
        if ($ledger.schemaVersion -ne 1) { throw 'The spent arcDPS authorization ledger is invalid.' }
        $entries = @($ledger.entries | Where-Object { $null -ne $_ })
    }
    if (@($entries | Where-Object { [string]$_.nonce -ceq $Nonce }).Count -gt 0) {
        throw 'The live arcDPS authorization was already spent.'
    }
    $entries += [pscustomobject]@{
        nonce = $Nonce
        pendingPlanSha256 = $PlanSha256
        spentAt = [datetimeoffset]::UtcNow.ToString('o')
    }
    Write-RabbitRunCompanionDurableJson -Path $path -Value ([ordered]@{ schemaVersion = 1; entries = $entries })
}

function Assert-RabbitRunCompanionVerifiedInstallerParent {
    param(
        [Parameter(Mandatory = $true)][string]$InstallRoot,
        [Parameter(Mandatory = $true)][string]$UpdaterRoot,
        [Parameter(Mandatory = $true)][int]$ExpectedParentProcessId,
        [Parameter(Mandatory = $true)][string]$PublicKeyPath
    )

    if ($ExpectedParentProcessId -le 0) { throw 'A live RabbitRunCompanion parent process is required.' }
    $current = Get-CimInstance Win32_Process -Filter "ProcessId=$PID"
    $actualParentProcessId = [int]$current.ParentProcessId
    if ($actualParentProcessId -ne $ExpectedParentProcessId) {
        throw 'The update helper was not launched by the expected RabbitRunCompanion process.'
    }
    $parent = Get-Process -Id $actualParentProcessId -ErrorAction Stop
    $expectedPath = [IO.Path]::GetFullPath((Join-Path $InstallRoot 'RabbitRunCompanion.exe'))
    $parentPath = [IO.Path]::GetFullPath([string]$parent.Path)
    if ($parentPath -ine $expectedPath -or [IO.Path]::GetFileName($parentPath) -ine 'RabbitRunCompanion.exe') {
        throw 'The update helper parent is not the installed RabbitRunCompanion executable.'
    }
    $ownedRoot = Join-Path ([IO.Path]::GetFullPath($UpdaterRoot)) 'verified-owned-manifest'
    $manifest = Get-RabbitRunCompanionVerifiedPatcher2Manifest -ManifestPath (Join-Path $ownedRoot 'manifest.json') -SignaturePath (Join-Path $ownedRoot 'manifest.json.sig') -PublicKeyPath $PublicKeyPath
    $asset = @($manifest.ownedAssets | Where-Object { [string]$_.name -ceq 'RabbitRunCompanion.exe' }) | Select-Object -First 1
    if ($manifest.published -ne $true -or -not $asset -or
        [long](Get-Item -LiteralPath $parentPath).Length -ne [long]$asset.size -or
        (Get-FileHash -LiteralPath $parentPath -Algorithm SHA256).Hash -cne [string]$asset.sha256) {
        throw 'The running RabbitRunCompanion parent is not authorized by the signed owned manifest.'
    }
}

if (-not ('RabbitRunCompanionPipeNative' -as [type])) {
    Add-Type -TypeDefinition @'
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

public static class RabbitRunCompanionPipeNative
{
    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool GetNamedPipeServerProcessId(
        SafePipeHandle pipe,
        out uint serverProcessId);
}
'@
}

function Assert-RabbitRunCompanionNamedPipeServerProcessId {
    param(
        [Parameter(Mandatory = $true)][IO.Pipes.NamedPipeClientStream]$Pipe,
        [Parameter(Mandatory = $true)][int]$ExpectedServerProcessId
    )

    [uint32]$actualServerProcessId = 0
    if (-not $Pipe.IsConnected -or $ExpectedServerProcessId -le 0 -or
        -not [RabbitRunCompanionPipeNative]::GetNamedPipeServerProcessId($Pipe.SafePipeHandle, [ref]$actualServerProcessId) -or
        $actualServerProcessId -ne [uint32]$ExpectedServerProcessId) {
        throw 'The connected authorization pipe is not owned by the attested RabbitRunCompanion parent.'
    }
}

function Request-RabbitRunCompanionLiveArcDpsAuthorization {
    param(
        [Parameter(Mandatory = $true)][string]$PipeName,
        [Parameter(Mandatory = $true)][string]$PlanSha256,
        [Parameter(Mandatory = $true)][int]$ExpectedServerProcessId,
        [Parameter(Mandatory = $true)][scriptblock]$SpendAction
    )

    if ($PipeName -notmatch '^RabbitRunCompanion\.UpdateConsent\.[0-9]+\.[A-Fa-f0-9]{48}$') {
        throw 'The live arcDPS authorization channel name is invalid.'
    }
    $pipe = [IO.Pipes.NamedPipeClientStream]::new('.', $PipeName, [IO.Pipes.PipeDirection]::InOut, [IO.Pipes.PipeOptions]::Asynchronous)
    try {
        $pipe.Connect(15000)
        Assert-RabbitRunCompanionNamedPipeServerProcessId -Pipe $pipe -ExpectedServerProcessId $ExpectedServerProcessId
        $reader = [IO.StreamReader]::new($pipe, [Text.UTF8Encoding]::new($false), $false, 1024, $true)
        $writer = [IO.StreamWriter]::new($pipe, [Text.UTF8Encoding]::new($false), 1024, $true)
        $writer.AutoFlush = $true
        try {
            $challengeBytes = [byte[]]::new(32)
            $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
            try { $rng.GetBytes($challengeBytes) } finally { $rng.Dispose() }
            $challenge = ([BitConverter]::ToString($challengeBytes)).Replace('-', '')
            $writer.WriteLine(([ordered]@{ PlanSha256 = $PlanSha256; Challenge = $challenge } | ConvertTo-Json -Compress))
            $line = $reader.ReadLine()
            if ([string]::IsNullOrWhiteSpace($line)) { throw 'The live RabbitRunCompanion parent sent no authorization.' }
            $response = $line | ConvertFrom-Json
            if ([string]$response.PlanSha256 -cne $PlanSha256 -or
                [string]$response.Challenge -cne $challenge -or
                [string]$response.Nonce -notmatch '^[A-Fa-f0-9]{64}$') {
                throw 'The live RabbitRunCompanion authorization response did not match the challenge.'
            }
            & $SpendAction $response
            $writer.WriteLine(([ordered]@{ Consumed = $true; Nonce = [string]$response.Nonce } | ConvertTo-Json -Compress))
            return $response
        }
        finally { $reader.Dispose(); $writer.Dispose() }
    }
    finally { $pipe.Dispose() }
}

function Save-RabbitRunCompanionPackagePendingPlan {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)]$Package,
        [Parameter(Mandatory = $true)]$Manifest,
        [Parameter(Mandatory = $true)][string]$UpdaterRoot,
        [Parameter(Mandatory = $true)][string]$PublicKeyPath,
        [string]$GameBuild,
        [string]$GamePath
    )

    if ($Package.Status -cne 'Staged' -or (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return [pscustomobject]@{ Status = 'Existing or not staged'; Path = $Path }
    }
    $snapshot = Save-RabbitRunCompanionVerifiedManifestSnapshot -Manifest $Manifest -UpdaterRoot $UpdaterRoot -PublicKeyPath $PublicKeyPath
    return Write-RabbitRunCompanionPendingPlanOnce -Path $Path -Plan ([ordered]@{
        version = $Package.Version
        packagePath = $Package.PackagePath
        packageSha256 = $Package.Sha256
        manifestPath = $snapshot.ManifestPath
        signaturePath = $snapshot.SignaturePath
        gameBuild = $GameBuild
        gamePath = $GamePath
        providerEntries = @()
    })
}

function Install-RabbitRunCompanionPendingUpdate {
    param(
        [Parameter(Mandatory = $true)][string]$PendingPlanPath,
        [Parameter(Mandatory = $true)][string]$CurrentVersion,
        [Parameter(Mandatory = $true)][string]$InstallRoot,
        [string]$BackupRoot,
        [string]$DataRoot = (Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)) 'RabbitRunCompanion'),
        [string]$PublicKeyPath = (Get-RabbitRunCompanionBundledPublicKeyPath),
        [string]$ArcDpsConsentPipeName,
        [int]$WaitForProcessId = 0,
        [string[]]$RunningProcessNames,
        [scriptblock]$ProcessIdentityAction
    )

    $planDirectory = Split-Path -Parent ([IO.Path]::GetFullPath($PendingPlanPath))
    $canonicalBackupRoot = [IO.Path]::GetFullPath((Join-Path $planDirectory 'backups'))
    if (-not [string]::IsNullOrWhiteSpace($BackupRoot) -and [IO.Path]::GetFullPath($BackupRoot) -ine $canonicalBackupRoot) {
        throw 'The pending update backup root must be the canonical discoverable updater backup directory.'
    }
    $BackupRoot = $canonicalBackupRoot
    if (-not (Test-RabbitRunCompanionPathWithinRoot -Root $planDirectory -Path $BackupRoot)) {
        throw 'The canonical updater backup directory has unsafe or reparse-point filesystem ancestry.'
    }
    $authorizedArcDpsPlanSha256 = $null
    $outcomeWritten = $false
    $mutex = Enter-RabbitRunCompanionAppInstallMutex -LockPath (Join-Path $planDirectory 'app-install.lock')
    if (-not $mutex) { throw 'Another RabbitRunCompanion application or installer owns the install window.' }
    try {
        $journalPath = Join-Path $BackupRoot 'active-transaction.json'
        if (-not (Test-Path -LiteralPath $PendingPlanPath -PathType Leaf)) {
            if ($WaitForProcessId -gt 0) { Wait-RabbitRunCompanionClosedInstallWindow -ProcessId $WaitForProcessId }
            if (-not $PSBoundParameters.ContainsKey('RunningProcessNames')) { $RunningProcessNames = Get-RabbitRunCompanionRunningProcessNames }
            if (-not $ProcessIdentityAction) { $ProcessIdentityAction = { Get-RabbitRunCompanionRunningProcessNames } }
            Recover-RabbitRunCompanionIncompleteTransaction -JournalPath $journalPath -InstallRoot $InstallRoot -DataRoot $DataRoot -UpdaterRoot $planDirectory -PublicKeyPath $PublicKeyPath -RunningProcessNames $RunningProcessNames -ProcessIdentityAction $ProcessIdentityAction | Out-Null
            return [pscustomobject]@{ Status = 'No pending update' }
        }
        if (Test-RabbitRunCompanionPendingPlanConsumed -Path $PendingPlanPath) {
            try { Remove-Item -LiteralPath $PendingPlanPath -Force -ErrorAction Stop } catch { }
            return [pscustomobject]@{ Status = 'Already installed' }
        }
        $plan = Get-Content -LiteralPath $PendingPlanPath -Raw | ConvertFrom-Json
        $packageResult = $null
        $providerResult = $null
        $providerEntries = @($plan.providerEntries | Where-Object { $null -ne $_ })
        $containsOfficialArcDps = @($providerEntries | Where-Object { [string]$_.name -ceq 'arcDPS' }).Count -gt 0
        if ($containsOfficialArcDps) {
            $requestedPlanSha256 = (Get-FileHash -LiteralPath $PendingPlanPath -Algorithm SHA256).Hash
            $spendAuthorization = {
                param($authorization)
                Add-RabbitRunCompanionSpentArcDpsAuthorization -UpdaterRoot $planDirectory -PlanSha256 ([string]$authorization.PlanSha256) -Nonce ([string]$authorization.Nonce)
            }
            if ([string]::IsNullOrWhiteSpace($ArcDpsConsentPipeName)) {
                throw 'Official arcDPS installation requires a live explicit confirmation from RabbitRunCompanion.'
            }
            Assert-RabbitRunCompanionVerifiedInstallerParent -InstallRoot $InstallRoot -UpdaterRoot $planDirectory -ExpectedParentProcessId $WaitForProcessId -PublicKeyPath $PublicKeyPath
            $authorization = Request-RabbitRunCompanionLiveArcDpsAuthorization -PipeName $ArcDpsConsentPipeName -PlanSha256 $requestedPlanSha256 -ExpectedServerProcessId $WaitForProcessId -SpendAction $spendAuthorization
            if ([string]$authorization.PlanSha256 -cne $requestedPlanSha256 -or
                [string]$authorization.Nonce -notmatch '^[A-Fa-f0-9]{64}$') {
                throw 'Official arcDPS live authorization does not match the pending plan.'
            }
            $authorizedArcDpsPlanSha256 = $requestedPlanSha256
        }
        if ($WaitForProcessId -gt 0) { Wait-RabbitRunCompanionClosedInstallWindow -ProcessId $WaitForProcessId }
        if ($containsOfficialArcDps) {
            if (-not (Test-Path -LiteralPath $PendingPlanPath -PathType Leaf) -or
                (Get-FileHash -LiteralPath $PendingPlanPath -Algorithm SHA256).Hash -cne $authorizedArcDpsPlanSha256) {
                throw 'The pending update changed after live authorization and before recovery.'
            }
        }
        if (-not $PSBoundParameters.ContainsKey('RunningProcessNames')) { $RunningProcessNames = Get-RabbitRunCompanionRunningProcessNames }
        Assert-RabbitRunCompanionInstallAllowed -RunningProcessNames $RunningProcessNames
        if (-not $ProcessIdentityAction) { $ProcessIdentityAction = { Get-RabbitRunCompanionRunningProcessNames } }
        Assert-RabbitRunCompanionInstallAllowed -RunningProcessNames @(& $ProcessIdentityAction)
        Recover-RabbitRunCompanionIncompleteTransaction -JournalPath $journalPath -InstallRoot $InstallRoot -DataRoot $DataRoot -UpdaterRoot $planDirectory -PublicKeyPath $PublicKeyPath -RunningProcessNames $RunningProcessNames -ProcessIdentityAction $ProcessIdentityAction | Out-Null
        if (-not (Test-Path -LiteralPath $PendingPlanPath -PathType Leaf)) { throw 'The pending update changed before installation.' }
        Assert-RabbitRunCompanionPendingAuthorization -Plan $plan -CurrentVersion $CurrentVersion -InstallRoot $InstallRoot -DataRoot $DataRoot -PublicKeyPath $PublicKeyPath | Out-Null
        $targets = @($providerEntries | ForEach-Object { $_.targetPath })
        $providerEntriesToInstall = @()
        $packageInventory = @()
        if ($plan.packagePath) {
            $packageInventory = @(Get-RabbitRunCompanionStagedPackageTargets -PackagePath $plan.packagePath -ExpectedPackageSha256 $plan.packageSha256 -InstallRoot $InstallRoot -DataRoot $DataRoot -IncludeHashes)
            $targets += @($packageInventory | ForEach-Object { $_.TargetPath })
        }
        foreach ($entry in $providerEntries) {
            $entryTarget = [IO.Path]::GetFullPath([string]$entry.targetPath)
            $skipProviderCopy = $false
            foreach ($packageEntry in $packageInventory) {
                $packageTarget = [IO.Path]::GetFullPath([string]$packageEntry.TargetPath)
                $packagePrefix = $packageTarget.TrimEnd('\') + '\'
                $entryPrefix = $entryTarget.TrimEnd('\') + '\'
                $sameTarget = $entryTarget -ieq $packageTarget
                $packageOwnsAncestor = $entryTarget.StartsWith($packagePrefix, [StringComparison]::OrdinalIgnoreCase)
                $providerOwnsAncestor = $packageTarget.StartsWith($entryPrefix, [StringComparison]::OrdinalIgnoreCase)
                if (-not ($sameTarget -or $packageOwnsAncestor -or $providerOwnsAncestor)) { continue }

                if ($sameTarget) {
                    if (-not (Test-RabbitRunCompanionSha256 -Value ([string]$packageEntry.Sha256))) {
                        throw 'A package/provider target overlap cannot be proven byte-identical.'
                    }
                    if ([string]$entry.sha256 -cne [string]$packageEntry.Sha256) {
                        throw 'A package/provider target overlap has conflicting signed SHA-256 values.'
                    }
                    $skipProviderCopy = $true
                    continue
                }

                # Package cache repair deliberately clears the disposable recognition
                # directory first. Its signed recognitionData child is then the sole
                # allowed provider-owned descendant installed after that cleanup.
                if ($packageOwnsAncestor -and [string]$packageEntry.Ownership -ceq 'DisposableCache' -and
                    [string]$entry.name -ceq 'recognitionData') {
                    continue
                }
                throw 'A package/provider ancestor overlap has no defined safe owner.'
            }
            if (-not $skipProviderCopy) { $providerEntriesToInstall += $entry }
        }
        $statePath = $null
        if ($plan.arcObservation) {
            $statePath = Join-Path $planDirectory 'arc-observation-state.json'
            $targets += $statePath
        }
        Assert-RabbitRunCompanionInstallAllowed -RunningProcessNames @(& $ProcessIdentityAction)
        $pendingPlanSha256 = (Get-FileHash -LiteralPath $PendingPlanPath -Algorithm SHA256).Hash
        if ($containsOfficialArcDps) {
            if ($pendingPlanSha256 -cne $authorizedArcDpsPlanSha256) {
                throw 'Official arcDPS live authorization does not match the final pending plan.'
            }
        }
        $additionalTrustedRoots = @()
        if (-not [string]::IsNullOrWhiteSpace([string]$plan.gamePath)) { $additionalTrustedRoots += [string]$plan.gamePath }
        $journal = New-RabbitRunCompanionCoordinatedInstallJournal -Targets $targets -BackupRoot $BackupRoot -JournalPath $journalPath -InstallRoot $InstallRoot -DataRoot $DataRoot -UpdaterRoot $planDirectory -PendingPlanPath $PendingPlanPath -AdditionalTrustedRoots $additionalTrustedRoots -GameBuild ([string]$plan.gameBuild) -CompatibilitySetId ([string]$plan.compatibilitySetId) -PendingPlanSha256 $pendingPlanSha256
        try {
            if ($plan.packagePath) {
                $packageResult = Install-RabbitRunCompanionStagedPackage -PackagePath $plan.packagePath -ExpectedPackageSha256 $plan.packageSha256 -InstallRoot $InstallRoot -BackupRoot (Join-Path $BackupRoot 'package-transactions') -DataRoot $DataRoot -RunningProcessNames @() -ProcessIdentityAction $ProcessIdentityAction
            }
            if ($providerEntriesToInstall.Count -gt 0) {
                $providerResult = Install-RabbitRunCompanionProviderSet -Entries $providerEntriesToInstall -BackupRoot (Join-Path $BackupRoot 'provider-transactions') -RunningProcessNames @() -ProcessIdentityAction $ProcessIdentityAction
            }
            if ($statePath) {
                Write-RabbitRunCompanionArcObservationState -Path $statePath -Version $plan.arcObservation.version -Md5 $plan.arcObservation.md5 -Sha256 $plan.arcObservation.sha256 -Status 'Installed' | Out-Null
            }
            Set-RabbitRunCompanionCoordinatedJournalStatus -Journal $journal -Status 'Committed'
        }
        catch {
            $installError = $_.Exception
            $rollbackErrors = @(Restore-RabbitRunCompanionCoordinatedInstallJournal -Journal $journal -ProcessIdentityAction $ProcessIdentityAction)
            if ($rollbackErrors.Count -gt 0) {
                Write-RabbitRunCompanionLastUpdateResult -UpdaterRoot $planDirectory -Kind 'ActionRequired' -Title 'Action required' -Message "Update rollback was incomplete: $($rollbackErrors -join '; ')"
                $outcomeWritten = $true
                throw "Coordinated update failed and rollback was incomplete: $($rollbackErrors -join '; '). Original error: $($installError.Message)"
            }
            Set-RabbitRunCompanionCoordinatedJournalStatus -Journal $journal -Status 'Recovered'
            Write-RabbitRunCompanionLastUpdateResult -UpdaterRoot $planDirectory -Kind 'RolledBack' -Title 'Update rolled back' -Message 'The previous verified installation was restored after an update could not complete.'
            $outcomeWritten = $true
            Remove-RabbitRunCompanionTransactionJournal -Path $journalPath
            throw $installError
        }
        Complete-RabbitRunCompanionPendingPlan -Path $PendingPlanPath
        Remove-RabbitRunCompanionTransactionJournal -Path $journalPath
        Write-RabbitRunCompanionLastUpdateResult -UpdaterRoot $planDirectory -Kind 'Installed' -Title 'Update installed' -Message 'The verified update was installed successfully.'
        $outcomeWritten = $true
        return [pscustomobject]@{
            Status = 'Installed'
            Package = $packageResult
            Providers = $providerResult
        }
    }
    catch {
        if (-not $outcomeWritten) {
            Write-RabbitRunCompanionLastUpdateResult -UpdaterRoot $planDirectory -Kind 'ActionRequired' -Title 'Action required' -Message ("The pending update could not complete: " + $_.Exception.Message)
        }
        throw
    }
    finally { $mutex.Dispose() }
}

function Get-RabbitRunCompanionVerifiedRemoteManifest {
    param(
        [Parameter(Mandatory = $true)][string]$FeedUrl,
        [Parameter(Mandatory = $true)][string]$PublicKeyPath,
        [Parameter(Mandatory = $true)][string]$WorkRoot,
        [scriptblock]$DownloadAction
    )

    if (-not (Test-RabbitRunCompanionRepositoryUrl -Url $FeedUrl)) { throw 'The signed update feed is outside the fixed repository.' }
    if (-not $DownloadAction) {
        $DownloadAction = { param($uri, $destination) Invoke-WebRequest -UseBasicParsing -Uri $uri -OutFile $destination }
    }
    New-Item -ItemType Directory -Path $WorkRoot -Force | Out-Null
    $manifestTemp = Join-Path $WorkRoot ('.manifest-' + [guid]::NewGuid().ToString('N') + '.json')
    $signatureTemp = "$manifestTemp.sig"
    try {
        & $DownloadAction $FeedUrl $manifestTemp
        & $DownloadAction "$FeedUrl.sig" $signatureTemp
        return Get-RabbitRunCompanionVerifiedManifest -ManifestPath $manifestTemp -SignaturePath $signatureTemp -PublicKeyPath $PublicKeyPath
    }
    finally {
        if (Test-Path -LiteralPath $manifestTemp) { Remove-Item -LiteralPath $manifestTemp -Force }
        if (Test-Path -LiteralPath $signatureTemp) { Remove-Item -LiteralPath $signatureTemp -Force }
    }
}

function Invoke-RabbitRunCompanionProductionUpdateCheck {
    param(
        [Parameter(Mandatory = $true)][string]$CurrentVersion,
        [string]$ManifestPath,
        [string]$SignaturePath,
        [string]$Patcher2ManifestPath,
        [string]$Patcher2SignaturePath,
        [Parameter(Mandatory = $true)][string]$PublicKeyPath,
        [string]$UpdaterRoot = (Get-RabbitRunCompanionUpdaterRoot),
        [string]$GameBuild = '',
        [string]$OfficialGameBuild = '',
        [string]$GamePath,
        [string]$InstallRoot = $script:RabbitRunCompanionScriptRoot,
        [string]$DataRoot = (Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)) 'RabbitRunCompanion'),
        [string]$CompatibilityStatePath,
        [AllowNull()][string]$InstalledArcVersion = $null,
        [AllowNull()][string]$InstalledArcMd5 = $null,
        [hashtable]$ComponentSourcePaths = @{},
        [scriptblock]$ManifestDownloadAction,
        [scriptblock]$Patcher2ManifestDownloadAction,
        [scriptblock]$PackageDownloadAction,
        [scriptblock]$MetadataAction,
        [scriptblock]$ArcDownloadAction
    )

    $lock = Enter-RabbitRunCompanionUpdateLock -LockPath (Join-Path $UpdaterRoot 'production-check.lock')
    if (-not $lock) { return [pscustomobject]@{ PackageStatus = 'Already checking'; ProviderStatus = 'Already checking' } }
    try {
        $compatibilityNeedsEvidence = $false
        if (-not [string]::IsNullOrWhiteSpace($CompatibilityStatePath)) {
            Initialize-RabbitRunCompanionPatcher2CheckState -Path $CompatibilityStatePath -GameBuild $OfficialGameBuild
            $compatibilityNeedsEvidence = [string]::IsNullOrWhiteSpace($OfficialGameBuild) -or
                -not (Test-RabbitRunCompanionPatcher2StateAuthorizesBuild -Path $CompatibilityStatePath -GameBuild $OfficialGameBuild)
        }
        if ($ManifestPath -and $SignaturePath) {
            $manifest = Get-RabbitRunCompanionVerifiedManifest -ManifestPath $ManifestPath -SignaturePath $SignaturePath -PublicKeyPath $PublicKeyPath
        }
        else {
            $feed = "$script:RabbitRunCompanionRepositoryOrigin/releases/latest/download/RabbitRunCompanion-visible-marker-preview.json"
            $manifest = Get-RabbitRunCompanionVerifiedRemoteManifest -FeedUrl $feed -PublicKeyPath $PublicKeyPath -WorkRoot $UpdaterRoot -DownloadAction $ManifestDownloadAction
        }
        if ($compatibilityNeedsEvidence) {
            try {
                if ($Patcher2ManifestPath) {
                    $resolvedPatcher2Signature = if ($Patcher2SignaturePath) { $Patcher2SignaturePath } else { "$Patcher2ManifestPath.sig" }
                    $patcher2Manifest = Get-RabbitRunCompanionVerifiedPatcher2Manifest -ManifestPath $Patcher2ManifestPath -SignaturePath $resolvedPatcher2Signature -PublicKeyPath $PublicKeyPath
                }
                else {
                    $patcher2Manifest = Get-RabbitRunCompanionVerifiedRemotePatcher2Manifest -PublicKeyPath $PublicKeyPath -WorkRoot $UpdaterRoot -DownloadAction $Patcher2ManifestDownloadAction
                }
                Save-RabbitRunCompanionVerifiedPatcher2ManifestSnapshot -Manifest $patcher2Manifest -UpdaterRoot $UpdaterRoot -PublicKeyPath $PublicKeyPath | Out-Null
                if (-not [string]::IsNullOrWhiteSpace($OfficialGameBuild) -and
                    -not [string]::IsNullOrWhiteSpace($GamePath) -and
                    -not [string]::IsNullOrWhiteSpace($InstallRoot)) {
                    Invoke-RabbitRunCompanionPatcher2CompatibilityPromotion -Manifest $patcher2Manifest -GameBuild $OfficialGameBuild -GamePath $GamePath -InstallRoot $InstallRoot -CompatibilityStatePath $CompatibilityStatePath | Out-Null
                }
            }
            catch {
                # The exact-eight Pending state was durably written before any
                # network or manifest work. Missing, invalid, or unavailable
                # evidence must not stop safe API, MumbleLink, map, or cache use.
            }
        }

        if (-not [string]::IsNullOrWhiteSpace($CompatibilityStatePath) -and
            -not [string]::IsNullOrWhiteSpace($GamePath) -and
            -not [string]::IsNullOrWhiteSpace($InstallRoot)) {
            $activeExtension = Join-Path $GamePath 'arcdps_rabbitrun.dll'
            $disabledExtension = Join-Path $GamePath '.rabbitrun-disabled\compatibility-gate\arcdps_rabbitrun.dll'
            $presentExtensionPaths = @(@($activeExtension, $disabledExtension) |
                Where-Object { Test-Path -LiteralPath $_ -PathType Leaf })
            if ($presentExtensionPaths.Count -gt 1) {
                throw 'The owned-extension compatibility gate found both active and disabled copies.'
            }
            if ($presentExtensionPaths.Count -eq 1) {
                $authorized = -not [string]::IsNullOrWhiteSpace($OfficialGameBuild) -and
                    (Test-RabbitRunCompanionPatcher2StateAuthorizesBuild -Path $CompatibilityStatePath -GameBuild $OfficialGameBuild)
                Set-RabbitRunCompanionOwnedExtensionGateIntent `
                    -GamePath $GamePath `
                    -InstallRoot $InstallRoot `
                    -UpdaterRoot $UpdaterRoot `
                    -DesiredState $(if ($authorized) { 'Enabled' } else { 'Disabled' }) `
                    -ExpectedSha256 (Get-RabbitRunCompanionFileSha256Strict -Path $presentExtensionPaths[0]) | Out-Null
            }
        }

        $arcStatePath = Join-Path $UpdaterRoot 'arc-observation-state.json'
        $arcState = Read-RabbitRunCompanionArcObservationState -Path $arcStatePath
        $lastArcVersion = if ($PSBoundParameters.ContainsKey('InstalledArcVersion')) { [string]$InstalledArcVersion } elseif ($arcState) { [string]$arcState.version } else { '' }
        $lastArcMd5 = if ($PSBoundParameters.ContainsKey('InstalledArcMd5')) { [string]$InstalledArcMd5 } elseif ($arcState) { [string]$arcState.md5 } else { '' }

        $package = Stage-RabbitRunCompanionPackage -CurrentVersion $CurrentVersion -Release $manifest.release -StagingRoot (Join-Path $UpdaterRoot 'staging') -DownloadAction $PackageDownloadAction
        $pendingPlan = Join-Path $UpdaterRoot 'pending-update.json'
        $savePackagePlan = {
            Save-RabbitRunCompanionPackagePendingPlan -Path $pendingPlan -Package $package -Manifest $manifest -UpdaterRoot $UpdaterRoot -PublicKeyPath $PublicKeyPath -GameBuild $GameBuild -GamePath $GamePath | Out-Null
        }

        if (-not $MetadataAction) { $MetadataAction = { Get-DeltaConnectedArcDpsMetadata } }
        $metadata = & $MetadataAction
        $updateFound = $lastArcVersion -cne $metadata.Version -or $lastArcMd5 -cne $metadata.Md5
        if (-not $updateFound) {
            if ($arcState -and $arcState.status -ceq 'Compatibility Pending') {
                $approvedNow = @($manifest.compatibilitySets | Where-Object {
                    $_.gameBuild -ceq $GameBuild -and
                    @($_.components | Where-Object { $_.name -ceq 'arcDPS' -and $_.sha256 -ceq $arcState.sha256 }).Count -eq 1
                }).Count -gt 0
                if (-not $approvedNow) {
                    & $savePackagePlan
                    return [pscustomobject]@{ PackageStatus = $package.Status; ProviderStatus = 'arcDPS update found - compatibility pending'; PendingPlanPath = $pendingPlan }
                }
                $updateFound = $true
            }
            elseif ($arcState -and $arcState.status -ceq 'Staged') {
                if (Test-Path -LiteralPath $pendingPlan -PathType Leaf) {
                    return [pscustomobject]@{ PackageStatus = $package.Status; ProviderStatus = 'Verified for staging'; PendingPlanPath = $pendingPlan }
                }
                $updateFound = $true
            }
            else {
                & $savePackagePlan
                return [pscustomobject]@{ PackageStatus = $package.Status; ProviderStatus = 'Current'; PendingPlanPath = $pendingPlan }
            }
        }

        if (-not $ArcDownloadAction) {
            $ArcDownloadAction = { param($uri, $destination) Invoke-WebRequest -UseBasicParsing -Uri $uri -OutFile $destination }
        }
        $observedDirectory = Join-Path $UpdaterRoot 'observed'
        New-Item -ItemType Directory -Path $observedDirectory -Force | Out-Null
        $arcPath = Join-Path $observedDirectory ('arcdps-' + [guid]::NewGuid().ToString('N') + '.dll')
        try {
            & $ArcDownloadAction $script:ArcDpsDownloadUrl $arcPath
            if (-not (Test-Path -LiteralPath $arcPath -PathType Leaf)) { throw 'The official arcDPS verification download produced no file.' }
            $arcHash = (Get-FileHash -LiteralPath $arcPath -Algorithm SHA256).Hash
            $sets = @($manifest.compatibilitySets | Where-Object {
                $_.gameBuild -ceq $GameBuild -and
                @($_.components | Where-Object { $_.name -ceq 'arcDPS' -and $_.sha256 -ceq $arcHash }).Count -eq 1
            })
            if ($sets.Count -eq 0) {
                Write-RabbitRunCompanionArcObservationState -Path $arcStatePath -Version $metadata.Version -Md5 $metadata.Md5 -Sha256 $arcHash -Status 'Compatibility Pending' | Out-Null
                & $savePackagePlan
                return [pscustomobject]@{ PackageStatus = $package.Status; ProviderStatus = 'arcDPS update found - compatibility pending'; PendingPlanPath = $pendingPlan }
            }

            $sources = @{}
            foreach ($key in $ComponentSourcePaths.Keys) { $sources[$key] = $ComponentSourcePaths[$key] }
            $sources.arcDPS = $arcPath
            foreach ($required in $script:RequiredCompatibilityComponents) {
                if ($sources.ContainsKey($required)) { continue }
                $definitions = @($sets | ForEach-Object { $_.components } | Where-Object { $_.name -ceq $required })
                $targetKeys = @($definitions | ForEach-Object { ([string]$_.scope + '|' + [string]$_.relativePath).ToLowerInvariant() } | Select-Object -Unique)
                if ($targetKeys.Count -ne 1) { continue }
                $component = $definitions[0]
                $base = switch ([string]$component.scope) {
                    'game' { $GamePath }
                    'install' { $InstallRoot }
                    'data' { $DataRoot }
                    default { $null }
                }
                if (-not $base) { continue }
                $liveSource = Join-Path $base $component.relativePath
                if (Test-Path -LiteralPath $liveSource -PathType Leaf) {
                    $sources[$component.name] = $liveSource
                    continue
                }

                if ($required -ceq 'recognitionData') {
                    $stagedCandidates = @()
                    foreach ($candidateSet in $sets) {
                        $candidateComponent = @($candidateSet.components | Where-Object { $_.name -ceq $required }) | Select-Object -First 1
                        if (-not $candidateComponent) { continue }
                        $candidateSetId = Get-RabbitRunCompanionCompatibilitySetId -Set $candidateSet
                        $providerStagingRoot = Join-Path $UpdaterRoot 'provider-staging'
                        $candidateRoot = Join-Path $providerStagingRoot $candidateSetId
                        $candidateName = $required + [IO.Path]::GetExtension([string]$candidateComponent.relativePath)
                        $candidatePath = Join-Path $candidateRoot $candidateName
                        if ((Test-RabbitRunCompanionPathWithinRoot -Root $providerStagingRoot -Path $candidatePath) -and
                            (Test-Path -LiteralPath $candidatePath -PathType Leaf) -and
                            (Get-FileHash -LiteralPath $candidatePath -Algorithm SHA256).Hash -ceq [string]$candidateComponent.sha256) {
                            $stagedCandidates += [pscustomobject]@{ Path = $candidatePath; Sha256 = [string]$candidateComponent.sha256 }
                        }
                    }
                    $candidateHashes = @($stagedCandidates.Sha256 | Select-Object -Unique)
                    if ($candidateHashes.Count -eq 1) {
                        $sources[$component.name] = [string]$stagedCandidates[0].Path
                    }
                }
            }
            $provider = Invoke-RabbitRunCompanionCompatibilityOrchestration -CompatibilitySets $sets -GameBuild $GameBuild -ComponentSourcePaths $sources -StagingRoot (Join-Path $UpdaterRoot 'provider-staging')
            if ($provider.Status -cne 'Staged') {
                Write-RabbitRunCompanionArcObservationState -Path $arcStatePath -Version $metadata.Version -Md5 $metadata.Md5 -Sha256 $arcHash -Status 'Compatibility Pending' | Out-Null
                & $savePackagePlan
                return [pscustomobject]@{ PackageStatus = $package.Status; ProviderStatus = 'arcDPS update found - compatibility pending'; PendingPlanPath = $pendingPlan }
            }
            $matchedSets = @($sets | Where-Object { (Get-RabbitRunCompanionCompatibilitySetId -Set $_) -ceq $provider.SetId })
            if ($matchedSets.Count -ne 1) {
                Write-RabbitRunCompanionArcObservationState -Path $arcStatePath -Version $metadata.Version -Md5 $metadata.Md5 -Sha256 $arcHash -Status 'Compatibility Pending' | Out-Null
                & $savePackagePlan
                return [pscustomobject]@{ PackageStatus = $package.Status; ProviderStatus = 'arcDPS update found - compatibility pending'; PendingPlanPath = $pendingPlan }
            }
            $set = $matchedSets[0]
            if ($package.Status -ceq 'Staged' -and -not (Test-Path -LiteralPath $pendingPlan -PathType Leaf)) {
                # A package owns cache-schema repair while every exact provider
                # set also contains cacheSchema. Persist the immutable package
                # transaction first, then re-observe the full provider set from
                # the updated installation on the next production check.
                & $savePackagePlan
                Write-RabbitRunCompanionArcObservationState -Path $arcStatePath -Version $metadata.Version -Md5 $metadata.Md5 -Sha256 $arcHash -Status 'Compatibility Pending' | Out-Null
                return [pscustomobject]@{
                    PackageStatus = $package.Status
                    ProviderStatus = 'Verified set deferred until package transaction completes'
                    ProviderStage = $provider.Path
                    PendingPlanPath = $pendingPlan
                }
            }
            $providerEntries = @()
            foreach ($stagedEntry in @($provider.Entries)) {
                $component = @($set.components | Where-Object { $_.name -ceq $stagedEntry.name }) | Select-Object -First 1
                if (-not $component -or -not $component.relativePath) { continue }
                $targetBase = switch ([string]$component.scope) {
                    'game' { $GamePath }
                    'install' { $InstallRoot }
                    'data' { $DataRoot }
                    default { $null }
                }
                if (-not $targetBase) { continue }
                $providerEntries += [ordered]@{
                    name = $stagedEntry.name
                    stagedPath = (Join-Path $provider.Path $stagedEntry.stagedName)
                    targetPath = (Join-Path $targetBase $component.relativePath)
                    sha256 = $stagedEntry.sha256
                }
            }
            if ($providerEntries.Count -ne $script:RequiredCompatibilityComponents.Count) {
                & $savePackagePlan
                return [pscustomobject]@{ PackageStatus = $package.Status; ProviderStatus = 'arcDPS update found - compatibility pending'; PendingPlanPath = $pendingPlan }
            }
            if (Test-Path -LiteralPath $pendingPlan -PathType Leaf) {
                $existing = Get-Content -LiteralPath $pendingPlan -Raw | ConvertFrom-Json
                $existingEntries = @($existing.providerEntries | Where-Object { $null -ne $_ })
                if ($existingEntries.Count -eq $script:RequiredCompatibilityComponents.Count -and
                    [string]$existing.compatibilitySetId -ceq [string]$provider.SetId) {
                    return [pscustomobject]@{ PackageStatus = $package.Status; ProviderStatus = 'Verified for staging'; ProviderStage = $provider.Path; PendingPlanPath = $pendingPlan }
                }
                Write-RabbitRunCompanionArcObservationState -Path $arcStatePath -Version $metadata.Version -Md5 $metadata.Md5 -Sha256 $arcHash -Status 'Compatibility Pending' | Out-Null
                return [pscustomobject]@{ PackageStatus = $package.Status; ProviderStatus = 'Verified set waiting for existing immutable transaction'; ProviderStage = $provider.Path; PendingPlanPath = $pendingPlan }
            }
            $manifestSnapshot = Save-RabbitRunCompanionVerifiedManifestSnapshot -Manifest $manifest -UpdaterRoot $UpdaterRoot -PublicKeyPath $PublicKeyPath
            $pending = [pscustomobject]@{
                version = if ($package.Status -ceq 'Staged') { $package.Version } else { $manifest.release.version }
                packagePath = if ($package.Status -ceq 'Staged') { $package.PackagePath } else { $null }
                packageSha256 = if ($package.Status -ceq 'Staged') { $package.Sha256 } else { $null }
                manifestPath = $manifestSnapshot.ManifestPath
                signaturePath = $manifestSnapshot.SignaturePath
                gameBuild = $GameBuild
                gamePath = $GamePath
                compatibilitySetId = $provider.SetId
                providerEntries = $providerEntries
                arcObservation = [pscustomobject]@{
                version = [string]$metadata.Version
                md5 = [string]$metadata.Md5
                sha256 = $arcHash
                status = 'Staged'
                }
            }
            Write-RabbitRunCompanionPendingPlanOnce -Path $pendingPlan -Plan $pending | Out-Null
            Write-RabbitRunCompanionArcObservationState -Path $arcStatePath -Version $metadata.Version -Md5 $metadata.Md5 -Sha256 $arcHash -Status 'Staged' | Out-Null
            return [pscustomobject]@{ PackageStatus = $package.Status; ProviderStatus = 'Verified for staging'; ProviderStage = $provider.Path; PendingPlanPath = $pendingPlan }
        }
        finally {
            if (Test-Path -LiteralPath $arcPath) { Remove-Item -LiteralPath $arcPath -Force }
        }
    }
    finally { $lock.Dispose() }
}

function Invoke-RabbitRunCompanionUpdateCheck {
    param(
        [Parameter(Mandatory = $true)][string]$CurrentVersion,
        [Parameter(Mandatory = $true)][string]$FeedUrl,
        [string]$UpdaterRoot = (Get-RabbitRunCompanionUpdaterRoot),
        [Parameter(Mandatory = $true)][string]$PublicKeyPath,
        [scriptblock]$DownloadAction
    )

    if (-not (Test-RabbitRunCompanionRepositoryUrl -Url $FeedUrl)) { throw 'The update feed is outside the fixed repository.' }
    $lock = Enter-RabbitRunCompanionUpdateLock -LockPath (Join-Path $UpdaterRoot 'update-check.lock')
    if (-not $lock) { return [pscustomobject]@{ Status = 'Already checking' } }
    try {
        New-Item -ItemType Directory -Path $UpdaterRoot -Force | Out-Null
        $remoteManifest = Get-RabbitRunCompanionVerifiedRemoteManifest -FeedUrl $FeedUrl -PublicKeyPath $PublicKeyPath -WorkRoot $UpdaterRoot -DownloadAction $DownloadAction
        return Stage-RabbitRunCompanionPackage -CurrentVersion $CurrentVersion -Release $remoteManifest.release -StagingRoot (Join-Path $UpdaterRoot 'staging')
    }
    finally { $lock.Dispose() }
}

function Start-RabbitRunCompanionUpdateScheduler {
    param(
        [Parameter(Mandatory = $true)][scriptblock]$CheckAction,
        [int]$MaximumChecks = 0,
        [scriptblock]$WaitAction,
        [scriptblock]$ClockAction
    )

    if (-not $WaitAction) { $WaitAction = { param($duration) Start-Sleep -Seconds ([int]$duration.TotalSeconds) } }
    if (-not $ClockAction) { $ClockAction = { [datetimeoffset]::UtcNow } }
    $started = & $ClockAction
    $count = 0
    $nextTick = 1
    while ($MaximumChecks -eq 0 -or $count -lt $MaximumChecks) {
        & $CheckAction
        $count++
        if ($MaximumChecks -ne 0 -and $count -ge $MaximumChecks) { break }

        $now = & $ClockAction
        $due = $started.AddTicks($script:RabbitRunCompanionUpdateInterval.Ticks * $nextTick)
        while ($due -le $now) {
            $nextTick++
            $due = $started.AddTicks($script:RabbitRunCompanionUpdateInterval.Ticks * $nextTick)
        }
        & $WaitAction ($due - $now)
        $nextTick++
    }
}

function Wait-RabbitRunCompanionClosedInstallWindow {
    param(
        [int]$ProcessId = 0,
        [timespan]$Timeout = ([timespan]::FromHours(6))
    )

    $deadline = [datetime]::UtcNow.Add($Timeout)
    if ($ProcessId -gt 0) {
        $application = Get-Process -Id $ProcessId -ErrorAction SilentlyContinue
        if ($application) {
            $remaining = [int][Math]::Max(0, ($deadline - [datetime]::UtcNow).TotalMilliseconds)
            if (-not $application.WaitForExit($remaining)) { throw 'Timed out waiting for RabbitRunCompanion to close.' }
        }
    }
    while (Get-RabbitRunCompanionRunningProcessNames) {
        if ([datetime]::UtcNow -ge $deadline) { throw 'Timed out waiting for the Guild Wars 2 launcher, game, and RabbitRunCompanion to close.' }
        Start-Sleep -Seconds 2
    }
}

function Find-Gw2Path {
    param([string]$RequestedPath)

    if ($RequestedPath) { return $RequestedPath }
    $running = Get-Process -Name 'Gw2-64', 'Gw2' -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($running -and $running.Path) { return Split-Path -Parent $running.Path }
    $candidates = @('G:\Guild wars 2', 'C:\Guild Wars 2', 'C:\Program Files\Guild Wars 2', 'C:\Program Files (x86)\Guild Wars 2')
    return $candidates | Where-Object { Test-Path -LiteralPath (Join-Path $_ 'Gw2-64.exe') } | Select-Object -First 1
}

function Invoke-RabbitRunCompanionBridgeSelfRepair {
    param(
        [string]$RequestedGamePath,
        [switch]$OnlyCheck,
        [switch]$RestoreBackup
    )

    $resolvedGamePath = Find-Gw2Path $RequestedGamePath
    if (-not $resolvedGamePath -or -not (Test-Path -LiteralPath (Join-Path $resolvedGamePath 'Gw2-64.exe'))) {
        throw 'Guild Wars 2 was not found. Run with -GamePath followed by the Guild Wars 2 folder.'
    }
    $bridge = Join-Path $resolvedGamePath 'arcdps_bridge.dll'
    $config = Join-Path $resolvedGamePath 'arcdps_bridge.ini'
    $payload = Join-Path $script:RabbitRunCompanionScriptRoot 'patches\arcdps-bridge-v1.0.4-shutdown-fix\arcdps_bridge.dll'
    $bridgeHealthy = (Test-Path -LiteralPath $bridge) -and ((Get-FileHash -LiteralPath $bridge -Algorithm SHA256).Hash -ceq $script:RabbitRunCompanionKnownBridgeHash)
    $requiredConfig = @('enabled = true', 'arcDPS = true', 'extras = true')
    $configText = if (Test-Path -LiteralPath $config) { Get-Content -LiteralPath $config -Raw } else { '' }
    $configHealthy = -not ($requiredConfig | Where-Object { $configText -notmatch [regex]::Escape($_) })

    Write-Host "Guild Wars 2: $resolvedGamePath"
    Write-Host "Bridge: $(if ($bridgeHealthy) { 'healthy' } else { 'repair needed' })"
    Write-Host "Configuration: $(if ($configHealthy) { 'healthy' } else { 'repair needed' })"
    if ($OnlyCheck) { return }
    if ($RestoreBackup) {
        Assert-RabbitRunCompanionRepairAllowed
        $backup = Get-ChildItem -LiteralPath $resolvedGamePath -Filter 'arcdps_bridge.dll.rabbitrun-backup-*' |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if (-not $backup) { throw 'No bridge backup was found.' }
        Restore-RabbitRunCompanionBridgeBackup -GamePath $resolvedGamePath -BackupPath $backup.FullName | Out-Null
        $configBackup = Get-ChildItem -LiteralPath $resolvedGamePath -Filter 'arcdps_bridge.ini.rabbitrun-backup-*' |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($configBackup) { Copy-Item -LiteralPath $configBackup.FullName -Destination $config -Force }
        Write-Host "Restored $($backup.Name)" -ForegroundColor Green
        return
    }

    if ($bridgeHealthy -and $configHealthy) { return }
    Assert-RabbitRunCompanionRepairAllowed

    $answer = Read-Host 'Repair the bridge and configuration now? Type YES to continue'
    if ($answer -cne 'YES') { Write-Host 'No files were changed.'; return }
    $repair = Install-RabbitRunCompanionBridgeRepair -GamePath $resolvedGamePath -PayloadPath $payload -ExpectedSha256 $script:RabbitRunCompanionKnownBridgeHash
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss-fffffff'
    if (Test-Path -LiteralPath $config) { Copy-Item -LiteralPath $config -Destination "$config.rabbitrun-backup-$stamp" }
    @'
[general]
enabled = true
arcDPS = true
extras = true

[server]
maxClients = 32
clientTimeoutTimer = 120000
msgQueueSize = 64
'@ | Set-Content -LiteralPath $config -Encoding ASCII
    Write-Host "RabbitRunCompanion bridge self-repair completed and verified. Backup: $($repair.BackupPath)" -ForegroundColor Green
}

if (-not $LibraryMode) {
    if (($RunProductionUpdateCheck -or $InstallPendingUpdate -or $RunUpdateScheduler) -and [string]::IsNullOrWhiteSpace($CurrentVersion)) {
        $installedAssembly = Join-Path $InstallRoot 'RabbitRunCompanion.dll'
        if (-not (Test-Path -LiteralPath $installedAssembly -PathType Leaf)) {
            throw 'The running RabbitRunCompanion binary version is required for update coordination.'
        }
        $CurrentVersion = [Diagnostics.FileVersionInfo]::GetVersionInfo($installedAssembly).ProductVersion
    }
    if ($RecoverIncompleteUpdate) {
        $updaterRoot = if ([string]::IsNullOrWhiteSpace($PendingPlanPath)) {
            Get-RabbitRunCompanionUpdaterRoot
        }
        else {
            Split-Path -Parent ([IO.Path]::GetFullPath($PendingPlanPath))
        }
        if ($WaitForProcessId -gt 0) {
            Wait-RabbitRunCompanionClosedInstallWindow -ProcessId $WaitForProcessId
        }
        $extensionGateJournal = Get-RabbitRunCompanionOwnedExtensionGateJournalPath -UpdaterRoot $updaterRoot
        if (Test-Path -LiteralPath $extensionGateJournal -PathType Leaf) {
            Invoke-RabbitRunCompanionOwnedExtensionGate -JournalPath $extensionGateJournal -InstallRoot $InstallRoot -UpdaterRoot $updaterRoot | Out-Null
        }
        $mutex = Enter-RabbitRunCompanionAppInstallMutex -LockPath (Join-Path $updaterRoot 'app-install.lock')
        if (-not $mutex) { throw 'Another RabbitRunCompanion application or installer owns the recovery window.' }
        try {
            $recoveryDataRoot = Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)) 'RabbitRunCompanion'
            Recover-RabbitRunCompanionIncompleteTransaction -JournalPath (Join-Path $updaterRoot 'backups\active-transaction.json') -InstallRoot $InstallRoot -DataRoot $recoveryDataRoot -UpdaterRoot $updaterRoot -PublicKeyPath $PublicKeyPath | Format-List | Out-Host
            Recover-Patcher2Migrations -GamePath $GamePath -InstallRoot $InstallRoot -UpdaterRoot $updaterRoot
        }
        finally { $mutex.Dispose() }
        if (-not [string]::IsNullOrWhiteSpace($RelaunchPath)) {
            $expectedRelaunch = [IO.Path]::GetFullPath((Join-Path $InstallRoot 'RabbitRunCompanion.exe'))
            if ([IO.Path]::GetFullPath($RelaunchPath) -ine $expectedRelaunch -or -not (Test-Path -LiteralPath $expectedRelaunch -PathType Leaf)) {
                throw 'The recovery relaunch target is not the installed RabbitRunCompanion executable.'
            }
            Start-Process -FilePath $expectedRelaunch -WorkingDirectory $InstallRoot | Out-Null
        }
    }
    elseif ($ApplyCompatibilityGate) {
        $updaterRoot = if ([string]::IsNullOrWhiteSpace($UpdaterRoot)) { Get-RabbitRunCompanionUpdaterRoot } else { [IO.Path]::GetFullPath($UpdaterRoot) }
        if ($WaitForProcessId -gt 0) {
            Wait-RabbitRunCompanionClosedInstallWindow -ProcessId $WaitForProcessId
        }
        $extensionGateJournal = Get-RabbitRunCompanionOwnedExtensionGateJournalPath -UpdaterRoot $updaterRoot
        if (Test-Path -LiteralPath $extensionGateJournal -PathType Leaf) {
            Invoke-RabbitRunCompanionOwnedExtensionGate -JournalPath $extensionGateJournal -GamePath $GamePath -InstallRoot $InstallRoot -UpdaterRoot $updaterRoot | Format-List | Out-Host
        }
    }
    elseif ($SimplifyInstallation) {
        $resolvedGamePath = Find-Gw2Path $GamePath
        if (-not $resolvedGamePath -or -not (Test-Path -LiteralPath (Join-Path $resolvedGamePath 'Gw2-64.exe') -PathType Leaf)) {
            throw 'Guild Wars 2 was not found for simplify-installation migration.'
        }
        if ($WaitForProcessId -gt 0) {
            Wait-RabbitRunCompanionClosedInstallWindow -ProcessId $WaitForProcessId
        }
        $migrationArguments = @{
            GamePath = $resolvedGamePath
            InstallRoot = $InstallRoot
            UpdaterRoot = if ([string]::IsNullOrWhiteSpace($UpdaterRoot)) { Get-RabbitRunCompanionUpdaterRoot } else { [IO.Path]::GetFullPath($UpdaterRoot) }
            PublicKeyPath = $PublicKeyPath
            GameBuild = [string](Get-RabbitRunCompanionOfficialGameBuild)
            CompatibilityStatePath = $CompatibilityStatePath
            MigrationConsentPath = $MigrationConsentPath
            MigrationConsentSha256 = $MigrationConsentSha256
        }
        if ($Patcher2ManifestPath) {
            $migrationArguments.ManifestPath = $Patcher2ManifestPath
            $migrationArguments.SignaturePath = if ($Patcher2SignaturePath) { $Patcher2SignaturePath } else { "$Patcher2ManifestPath.sig" }
        }
        Invoke-Patcher2Migration @migrationArguments | Format-List | Out-Host
    }
    elseif ($RunProductionUpdateCheck) {
        $resolvedGamePath = Find-Gw2Path $GamePath
        $hasLocalGame = $resolvedGamePath -and (Test-Path -LiteralPath (Join-Path $resolvedGamePath 'Gw2-64.exe') -PathType Leaf)
        $gameBuild = if ($hasLocalGame) { Get-RabbitRunCompanionGameBuild -GamePath $resolvedGamePath } else { '' }
        $officialGameBuild = if ($hasLocalGame) { Get-RabbitRunCompanionOfficialGameBuild } else { '' }
        $arguments = @{
            CurrentVersion = $CurrentVersion
            PublicKeyPath = $PublicKeyPath
            UpdaterRoot = if ([string]::IsNullOrWhiteSpace($UpdaterRoot)) { Get-RabbitRunCompanionUpdaterRoot } else { [IO.Path]::GetFullPath($UpdaterRoot) }
            GameBuild = [string]$gameBuild
            OfficialGameBuild = [string]$officialGameBuild
            GamePath = $resolvedGamePath
            InstallRoot = $InstallRoot
            CompatibilityStatePath = $CompatibilityStatePath
        }
        if ($ManifestPath -and $SignaturePath -and (Test-Path -LiteralPath $ManifestPath -PathType Leaf) -and (Test-Path -LiteralPath $SignaturePath -PathType Leaf)) {
            $arguments.ManifestPath = $ManifestPath
            $arguments.SignaturePath = $SignaturePath
        }
        if ($Patcher2ManifestPath -and (Test-Path -LiteralPath $Patcher2ManifestPath -PathType Leaf)) {
            $arguments.Patcher2ManifestPath = $Patcher2ManifestPath
            if ($Patcher2SignaturePath) { $arguments.Patcher2SignaturePath = $Patcher2SignaturePath }
        }
        Invoke-RabbitRunCompanionProductionUpdateCheck @arguments | Format-List | Out-Host
    }
    elseif ($InstallPendingUpdate) {
        if ([string]::IsNullOrWhiteSpace($PendingPlanPath)) { $PendingPlanPath = Join-Path (Get-RabbitRunCompanionUpdaterRoot) 'pending-update.json' }
        $pendingUpdaterRoot = Split-Path -Parent ([IO.Path]::GetFullPath($PendingPlanPath))
        if (Test-Path -LiteralPath $PendingPlanPath -PathType Leaf) {
            Install-RabbitRunCompanionPendingUpdate -PendingPlanPath $PendingPlanPath -CurrentVersion $CurrentVersion -InstallRoot $InstallRoot -ArcDpsConsentPipeName $ArcDpsConsentPipeName -WaitForProcessId $WaitForProcessId | Format-List | Out-Host
        }
        $extensionGateJournal = Get-RabbitRunCompanionOwnedExtensionGateJournalPath -UpdaterRoot $pendingUpdaterRoot
        if (Test-Path -LiteralPath $extensionGateJournal -PathType Leaf) {
            Invoke-RabbitRunCompanionOwnedExtensionGate -JournalPath $extensionGateJournal -GamePath $GamePath -InstallRoot $InstallRoot -UpdaterRoot $pendingUpdaterRoot | Out-Null
        }
    }
    elseif ($RunUpdateScheduler) {
        Start-RabbitRunCompanionUpdateScheduler -MaximumChecks $MaximumUpdateChecks -CheckAction {
            try {
                $resolvedGamePath = Find-Gw2Path $GamePath
                $hasLocalGame = $resolvedGamePath -and (Test-Path -LiteralPath (Join-Path $resolvedGamePath 'Gw2-64.exe') -PathType Leaf)
                $gameBuild = if ($hasLocalGame) { Get-RabbitRunCompanionGameBuild -GamePath $resolvedGamePath } else { '' }
                $officialGameBuild = if ($hasLocalGame) { Get-RabbitRunCompanionOfficialGameBuild } else { '' }
                $arguments = @{
                    CurrentVersion = $CurrentVersion
                    PublicKeyPath = $PublicKeyPath
                    UpdaterRoot = if ([string]::IsNullOrWhiteSpace($UpdaterRoot)) { Get-RabbitRunCompanionUpdaterRoot } else { [IO.Path]::GetFullPath($UpdaterRoot) }
                    GameBuild = [string]$gameBuild
                    OfficialGameBuild = [string]$officialGameBuild
                    GamePath = $resolvedGamePath
                    InstallRoot = $InstallRoot
                    CompatibilityStatePath = $CompatibilityStatePath
                }
                if ($ManifestPath -and $SignaturePath -and (Test-Path -LiteralPath $ManifestPath -PathType Leaf) -and (Test-Path -LiteralPath $SignaturePath -PathType Leaf)) {
                    $arguments.ManifestPath = $ManifestPath
                    $arguments.SignaturePath = $SignaturePath
                }
                if ($Patcher2ManifestPath -and (Test-Path -LiteralPath $Patcher2ManifestPath -PathType Leaf)) {
                    $arguments.Patcher2ManifestPath = $Patcher2ManifestPath
                    if ($Patcher2SignaturePath) { $arguments.Patcher2SignaturePath = $Patcher2SignaturePath }
                }
                Invoke-RabbitRunCompanionProductionUpdateCheck @arguments | Format-List | Out-Host
            }
            catch { Write-Warning $_.Exception.Message }
        }
    }
    else {
        Invoke-RabbitRunCompanionBridgeSelfRepair -RequestedGamePath $GamePath -OnlyCheck:$CheckOnly -RestoreBackup:$Restore
    }
}
