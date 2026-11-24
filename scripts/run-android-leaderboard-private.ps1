[CmdletBinding()]
param(
    [string]$DeviceSerial = 'dc6ffe9',
    [string]$AdbPath = '',
    [string]$EvidenceDir = '',
    [string]$TestApkPath = '',
    [string]$BaselineApkPath = '',
    [string]$TitleReferencePath = '',
    [string]$NavigationReferenceDir = '',
    [string]$TestApkSha256 = 'CDA60FCED97DD8A6DCFACFED925887B78FB0614833B13DC8BAE33F0D7977AC47',
    [string]$BaselineApkSha256 = '2879A9AD7FFA97072BCB3BCED5E7B0AC3EAA62A6D7CDA5F3F6704587FAA26587',
    [string]$ExpectedDisplaySize = '1920x1200',
    [int]$BatteryFloorPercent = 5,
    [double]$TemperatureLimitC = 45,
    [int]$StartupWaitSeconds = 200,
    [int]$TitleWaitSeconds = 180,
    [double]$TitleMatchCorrelation = 0.90,
    [int]$PostActionSettleSeconds = 15,
    [int]$AutosaveWaitSeconds = 18,
    [int]$LeaderboardTransitionSeconds = 18,
    [int]$TraceRouteTransitionSeconds = 25,
    [int]$LogWaitSeconds = 180,
    [int]$PostLogSettleSeconds = 10,
    [int]$FrameStabilityDelaySeconds = 1,
    [int]$InputHoldMs = 1200,
    [double]$MaxFrameChangeFraction = 0.20,
    [ValidateSet('', 'Ignition', 'TraceRoute', 'SystemOverride', 'HardwareCrack')]
    [string]$CaptureCategory = '',
    [switch]$EnableHostMovieForRun,
    [switch]$LeaderboardLab,
    [switch]$ConfirmDeviceExclusive
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$script:RepoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$script:PrimaryPackageName = 'com.hleig.xbox360'
$script:PackageName = $script:PrimaryPackageName
$script:LauncherActivity = "$script:PackageName/.LauncherActivity"
if ($LeaderboardLab) {
    $script:PackageName = 'com.hleig.xbox360.leaderboardlab'
    $script:LauncherActivity = "$script:PackageName/com.hleig.xbox360.LauncherActivity"
    $CaptureCategory = 'TraceRoute'
}
$script:DebugInputAction = 'com.hleig.xbox360.DEBUG_INPUT'
$script:SaveRelativePath = 'files/user/B13EBABEBABEBABE/58410A7B/00000001/SaveGame/vt3_save.bin'
$script:HeaderRelativePath = 'files/user/B13EBABEBABEBABE/58410A7B/Headers/00000001/SaveGame.header'
$script:SeedDirectoryRelativePath = 'files/user/58410A7B/profile/User/leaderboard/58410A7B/B13EBABEBABEBABE'
$script:SeedRelativePath = "$script:SeedDirectoryRelativePath/stats.bin"
$script:RemoteCaptureRelativePath = 'cache/xam-observe.jsonl'
$script:RemoteCaptureAbsolutePath = "/data/user/0/$script:PackageName/$script:RemoteCaptureRelativePath"
$script:HostMovieProperty = 'debug.hleig.host_movie'
$script:HostMovieExternalPath = "/sdcard/Android/data/$script:PackageName/files/host_movies/EaHd.mp4"
$script:HostMovieSha256 = '4E0ECDC6EF6B1955C978DA2CEADB031EB34B992AC9110ADAF9172323DCC00EAF'
$script:ExpectedTestProperties = [ordered]@{
    'debug.hleig.leaderboard_trace' = '1'
    'debug.hleig.leaderboard_candidate_response' = '2'
    'debug.hleig.leaderboard_time_override' = '1'
    'debug.hleig.save_trace' = '1'
    'debug.hleig.xam_observe' = '1'
    'debug.hleig.xam_observe_output' = $script:RemoteCaptureAbsolutePath
    'debug.hleig.xam_profile_online' = '1'
}
$script:ClearedTestProperties = [ordered]@{
    'debug.hleig.leaderboard_trace' = '0'
    'debug.hleig.leaderboard_candidate_response' = '0'
    'debug.hleig.leaderboard_time_override' = '0'
    'debug.hleig.save_trace' = '0'
    'debug.hleig.xam_observe' = '0'
    'debug.hleig.xam_observe_output' = '0'
    'debug.hleig.xam_profile_online' = '0'
}
$script:LogcatTags = @(
    'HLEIG-LB-REQ:I',
    'HLEIG-SAVE-TRACE:I',
    'HLEIG-LB-PROVIDER:I'
)
if ($EnableHostMovieForRun -or $LeaderboardLab) {
    $script:LogcatTags += 'HLEIG-HOSTMOVIE:I'
}
$script:NavigationReferences = [ordered]@{
    'autosave' = '02-autosave-prompt-small.jpg'
    'main-menu' = '03-main-menu-small.jpg'
    'categories' = '04-trace-route-category-small.jpg'
    'trace-route-table' = 'trace-route-table-2-small.jpg'
}
if ($EnableHostMovieForRun -or $LeaderboardLab) {
    $script:NavigationReferences['signin-status-warning'] = Join-Path $script:RepoRoot (
        'artifacts/leaderboard-category-capture-20261121/system-override-152320/02-autosave-prompt-small.jpg'
    )
}
$script:MenuTransitions = @{
    'autosave' = @{ from = 'title'; key = 'START' }
    'main-menu' = @{ from = 'autosave'; key = 'A' }
    'categories' = @{ from = 'main-menu'; key = 'A'; index = 1 }
    'trace-route-table' = @{ from = 'categories'; key = 'A'; index = 1 }
}
$script:CategoryRows = @{ Ignition = 0; TraceRoute = 1; SystemOverride = 2; HardwareCrack = 3 }
if ($CaptureCategory) {
    $CaptureCategory = @($script:CategoryRows.Keys | Where-Object { $_ -eq $CaptureCategory })[0]
    $script:ExpectedTestProperties['debug.hleig.leaderboard_candidate_response'] = '0'
    $script:ExpectedTestProperties['debug.hleig.leaderboard_time_override'] = '0'
    $script:LogcatTags += 'HLEIG-LB-CAPTURE:I'
    if ($CaptureCategory -eq 'Ignition') {
        $script:CategoryTableScreen = 'ignition-ranking-table'
        $script:NavigationReferences[$script:CategoryTableScreen] = Join-Path $script:RepoRoot (
            'artifacts/leaderboard-category-capture-20261121/ignition-150248/05-category-by-rank-small.jpg'
        )
    } else {
        $script:CategoryTableScreen = 'ranking-table'
        $script:NavigationReferences[$script:CategoryTableScreen] = $script:NavigationReferences['trace-route-table']
    }
    $script:NavigationReferences['leaderboard-notice'] = Join-Path $script:RepoRoot (
        'artifacts/leaderboard-request-trace-20261121/lb-trace-filter.png'
    )
    $script:MenuTransitions[$script:CategoryTableScreen] = @{
        from = 'categories'; key = 'A'; index = $script:CategoryRows[$CaptureCategory]
    }
}
if ($LeaderboardLab) {
    $script:LogcatTags += 'HLEIG-LB-LAB:I'
    $script:NavigationReferences['trace-route-first-board'] = Join-Path $script:RepoRoot (
        'artifacts/leaderboard-category-capture-20261121/trace-route-153915/06-category-notice-dismissed-small.jpg'
    )
    $script:NavigationReferences['trace-route-unranked-notice'] = Join-Path $script:RepoRoot (
        'artifacts/leaderboard-category-capture-20261121/trace-route-153915/06-category-before-filter-small.jpg'
    )
    $script:NavigationReferences['trace-route-playfield'] = Join-Path $script:RepoRoot (
        'analysis/android_packet_clean_board_ready4_20261118_small.jpg'
    )
    $script:MenuTransitions['trace-route-unranked-notice'] = $script:MenuTransitions['trace-route-table']
}
$script:AdbExecutable = $null
$script:ResolvedEvidenceDir = $null

if ($PSScriptRoot) {
    if ([string]::IsNullOrWhiteSpace($TestApkPath)) {
        $TestApkPath = Join-Path $script:RepoRoot 'artifacts/leaderboard-provider-formatter-20261121/hleig-leaderboard-formatter-registry-v21-debug.apk'
    }
    if ([string]::IsNullOrWhiteSpace($BaselineApkPath)) {
        $BaselineApkPath = Join-Path $script:RepoRoot 'artifacts/leaderboard-request-trace-expanded-20261121/restored-baseline.apk'
    }
    if ([string]::IsNullOrWhiteSpace($TitleReferencePath)) {
        $TitleReferencePath = Join-Path $script:RepoRoot 'scripts/fixtures/leaderboard-title-reference-960x600.jpg'
    }
    if ([string]::IsNullOrWhiteSpace($NavigationReferenceDir)) {
        $NavigationReferenceDir = Join-Path $script:RepoRoot 'artifacts/leaderboard-provider-formatter-20261121/device-run-v21i'
    }
    if ([string]::IsNullOrWhiteSpace($EvidenceDir)) {
        $EvidenceDir = Join-Path $script:RepoRoot (
            'artifacts/leaderboard-private-acceptance-{0}' -f (Get-Date).ToString('yyyyMMdd-HHmmss')
        )
    }
}

function Assert-Sha256Equal {
    param(
        [Parameter(Mandatory)] [string]$Expected,
        [Parameter(Mandatory)] [string]$Actual,
        [Parameter(Mandatory)] [string]$Label
    )
    $expectedNormalized = $Expected.Trim().ToUpperInvariant()
    $actualNormalized = $Actual.Trim().ToUpperInvariant()
    if ($expectedNormalized -notmatch '^[0-9A-F]{64}$' -or
        $actualNormalized -notmatch '^[0-9A-F]{64}$') {
        throw "${Label}: invalid SHA-256; expected=$Expected actual=$Actual"
    }
    if ($expectedNormalized -ne $actualNormalized) {
        throw "${Label}: SHA-256 mismatch; expected=$expectedNormalized actual=$actualNormalized"
    }
}

function Invoke-Adb {
    param([Parameter(Mandatory)] [string[]]$Arguments)
    if (-not $script:AdbExecutable) {
        throw 'adb has not been resolved'
    }
    $previousErrorActionPreference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $output = & $script:AdbExecutable -s $DeviceSerial @Arguments 2>&1
        $exitCode = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $previousErrorActionPreference
    }
    if ($exitCode -ne 0) {
        throw "adb failed ($exitCode): $($Arguments -join ' ')`n$($output -join "`n")"
    }
    return @($output)
}

function Invoke-AdbShell {
    param([Parameter(Mandatory)] [string]$Command)
    return Invoke-Adb -Arguments @('shell', $Command)
}

function Get-HostMoviePropertyValue {
    $lines = @(Invoke-Adb -Arguments @('shell', 'getprop', $script:HostMovieProperty))
    if ($lines.Count -gt 1) {
        throw "Unexpected getprop output for $script:HostMovieProperty"
    }
    return [string]($lines -join '')
}

function Set-HostMoviePropertyValue {
    param([Parameter(Mandatory)] [AllowEmptyString()] [string]$Value)

    $quotedValue = "'" + $Value.Replace("'", "'\''") + "'"
    Invoke-AdbShell -Command "setprop $script:HostMovieProperty $quotedValue" | Out-Null
}

function Get-HostMovieRunState {
    $output = (Invoke-Adb -Arguments @('shell', 'sha256sum', $script:HostMovieExternalPath)) -join "`n"
    $digest = Get-Sha256FromOutput -Output $output
    Assert-Sha256Equal -Expected $script:HostMovieSha256 -Actual $digest -Label 'External EaHd.mp4'
    return [ordered]@{
        property = $script:HostMovieProperty
        verified_external_path = $script:HostMovieExternalPath
        external_sha256 = $digest
        prior_value = Get-HostMoviePropertyValue
        set_attempted = $false
        enabled_value = $null
        restored_value = $null
        restore_verified = $false
    }
}

function Get-PidOutput {
    $output = & $script:AdbExecutable -s $DeviceSerial shell pidof $script:PackageName 2>&1
    if ($LASTEXITCODE -gt 1) {
        throw "adb pidof failed ($LASTEXITCODE): $($output -join "`n")"
    }
    return (($output -join ' ').Trim())
}

function Get-InstalledBaseApkPath {
    Import-Module (Join-Path $PSScriptRoot 'android-xam-observe-helpers.psm1') -Force
    $pmOutput = (Invoke-Adb -Arguments @('shell', 'pm', 'path', $script:PackageName)) -join "`n"
    return Get-BaseApkPathFromPmOutput $pmOutput
}

function Get-RemoteSha256 {
    param([Parameter(Mandatory)] [string]$RelativePath)
    $output = (Invoke-Adb -Arguments @('exec-out', 'run-as', $script:PackageName, 'sha256sum', $RelativePath)) -join "`n"
    if ($output -notmatch '(?im)^\s*([0-9a-fA-F]{64})\s+') {
        throw "sha256sum did not return a digest for $RelativePath`: $output"
    }
    return $Matches[1].ToUpperInvariant()
}

function Get-InstalledApkSha256 {
    $baseApkPath = Get-InstalledBaseApkPath
    $output = (Invoke-Adb -Arguments @('shell', 'sha256sum', $baseApkPath)) -join "`n"
    if ($output -notmatch '(?im)^\s*([0-9a-fA-F]{64})\s+') {
        throw "Unable to hash installed base.apk at $baseApkPath"
    }
    return $Matches[1].ToUpperInvariant()
}

function Get-RemoteSaveHashes {
    return [ordered]@{
        $script:SaveRelativePath = Get-RemoteSha256 $script:SaveRelativePath
        $script:HeaderRelativePath = Get-RemoteSha256 $script:HeaderRelativePath
    }
}

function Write-SaveHashFile {
    param(
        [Parameter(Mandatory)] [string]$Path,
        [Parameter(Mandatory)] [System.Collections.IDictionary]$Hashes
    )
    $lines = foreach ($relativePath in $Hashes.Keys) {
        '{0}  {1}' -f ([string]$Hashes[$relativePath]).ToLowerInvariant(),
            $relativePath
    }
    Set-Content -LiteralPath $Path -Value $lines -Encoding utf8
}

function Compare-SaveHashes {
    param(
        [Parameter(Mandatory)] [System.Collections.IDictionary]$Before,
        [Parameter(Mandatory)] [System.Collections.IDictionary]$After
    )
    $failures = [System.Collections.Generic.List[string]]::new()
    foreach ($path in @($script:SaveRelativePath, $script:HeaderRelativePath)) {
        if (-not $Before.Contains($path) -or -not $After.Contains($path)) {
            $failures.Add("save_hash_missing:$path")
        } elseif (([string]$Before[$path]).ToUpperInvariant() -ne ([string]$After[$path]).ToUpperInvariant()) {
            $failures.Add("save_hash_changed:$path")
        }
    }
    return @($failures)
}

function Read-DevicePower {
    $text = (Invoke-Adb -Arguments @('shell', 'dumpsys', 'battery')) -join "`n"
    $levelMatch = [regex]::Match($text, '(?m)^\s*level:\s*(\d+)\s*$')
    $temperatureMatch = [regex]::Match($text, '(?m)^\s*temperature:\s*(\d+)\s*$')
    if (-not $levelMatch.Success -or -not $temperatureMatch.Success) {
        throw "Unable to parse battery telemetry: $text"
    }
    return [pscustomobject]@{
        Level = [int]$levelMatch.Groups[1].Value
        TemperatureC = [double]$temperatureMatch.Groups[1].Value / 10.0
    }
}

function Assert-PowerSafe {
    $power = Read-DevicePower
    if ($power.Level -le $BatteryFloorPercent) {
        throw "Power gate: battery $($power.Level)% is at or below $BatteryFloorPercent%"
    }
    if ($power.TemperatureC -ge $TemperatureLimitC) {
        throw "Power gate: temperature $($power.TemperatureC)C is at or above $TemperatureLimitC C"
    }
    return $power
}

function Wait-WithPowerGate {
    param(
        [Parameter(Mandatory)] [double]$Seconds,
        [string]$Stage = 'wait',
        [switch]$RequireProcess,
        [switch]$ObserveFrames
    )
    if ($Seconds -lt 0) {
        throw 'Wait duration cannot be negative'
    }
    $deadline = (Get-Date).AddSeconds($Seconds)
    $nextPowerCheck = Get-Date
    $nextFrameCheck = Get-Date
    if ($ObserveFrames) {
        $monitorFrame = Join-Path $script:ResolvedEvidenceDir 'stage-monitor.png'
    }
    while ((Get-Date) -lt $deadline) {
        if ((Get-Date) -ge $nextPowerCheck) {
            Assert-PowerSafe | Out-Null
            $nextPowerCheck = (Get-Date).AddSeconds(15)
        }
        if ($RequireProcess -and -not (Get-PidOutput)) {
            throw "Game process exited during $Stage"
        }
        if ($ObserveFrames -and (Get-Date) -ge $nextFrameCheck) {
            Capture-DeviceScreenshot -Destination $monitorFrame
            $nextFrameCheck = (Get-Date).AddSeconds(3)
        }
        $remaining = ($deadline - (Get-Date)).TotalMilliseconds
        $sleepMs = [int][Math]::Max(1, [Math]::Min(2000, $remaining))
        Start-Sleep -Milliseconds $sleepMs
    }
}

function Get-LeaderboardInputSequence {
    return @('START', 'A', 'DPAD_DOWN', 'A', 'DPAD_DOWN', 'A')
}

function Send-DebugInput {
    param(
        [Parameter(Mandatory)] [ValidateSet('A', 'B', 'X', 'Y', 'START', 'BACK', 'DPAD_UP', 'DPAD_DOWN', 'DPAD_LEFT', 'DPAD_RIGHT')]
        [string]$Key,
        [int]$HoldMs = $InputHoldMs
    )
    $receipt = Invoke-Adb -Arguments @(
        'shell', 'am', 'broadcast', '--receiver-foreground',
        '-a', $script:DebugInputAction,
        '-p', $script:PackageName,
        '--es', 'key', $Key,
        '--el', 'hold_ms', [string]$HoldMs
    )
    "{0} {1} hold_ms={2} {3}" -f (Get-Date).ToString('O'), $Key, $HoldMs, ($receipt -join ' | ') |
        Add-Content -LiteralPath (Join-Path $script:ResolvedEvidenceDir 'debug-input.log') -Encoding utf8
}

function Get-LeaderboardLogLines {
    $arguments = @('logcat', '-d', '-v', 'threadtime', '-s') + $script:LogcatTags
    return @(Invoke-Adb -Arguments $arguments)
}

function Get-KeyValue {
    param([string]$Line, [string]$Name)
    $match = [regex]::Match(
        $Line,
        '(?<![A-Za-z0-9_])' + [regex]::Escape($Name) + '=([^\s]+)'
    )
    if ($match.Success) {
        return $match.Groups[1].Value
    }
    return $null
}

function Get-ExpectedLeaderboardTicks {
    param([double]$SourceMilliseconds, [int]$Clock = 60)
    return [long][Math]::Round($SourceMilliseconds * $Clock * 128.0 / 1000.0)
}

function Format-LeaderboardMilliseconds {
    param([double]$Milliseconds)
    $total = [long][Math]::Round($Milliseconds)
    $hours = [int][Math]::Floor($total / 3600000)
    if ($hours -gt 99) {
        return '99:59:59.999'
    }
    $minutes = [int][Math]::Floor(($total % 3600000) / 60000)
    $seconds = [int][Math]::Floor(($total % 60000) / 1000)
    $millis = [int]($total % 1000)
    return ('{0:D2}:{1:D2}:{2:D2}.{3:D3}' -f $hours, $minutes, $seconds, $millis)
}

function Test-LeaderboardAcceptanceLog {
    param([string[]]$Lines = @())

    $failures = [System.Collections.Generic.List[string]]::new()
    $requestLines = @($Lines | Where-Object { $_ -match 'HLEIG-LB-REQ' })
    $saveLines = @($Lines | Where-Object { $_ -match 'HLEIG-SAVE-TRACE' })
    $providerLines = @($Lines | Where-Object { $_ -match 'HLEIG-LB-PROVIDER' })

    if ($requestLines.Count -eq 0) {
        $failures.Add('missing_tag:HLEIG-LB-REQ')
    }
    if ($saveLines.Count -eq 0) {
        $failures.Add('missing_tag:HLEIG-SAVE-TRACE')
    }
    if ($providerLines.Count -eq 0) {
        $failures.Add('missing_tag:HLEIG-LB-PROVIDER')
    }

    $candidateLines = @(
        $requestLines | Where-Object {
            $_ -match 'event=candidate_response\b' -and
            $_ -match '(?<![A-Za-z0-9_])mode=2(?:\s|$)' -and
            $_ -match '(?<![A-Za-z0-9_])rows=2(?:\s|$)' -and
            $_ -match '(?<![A-Za-z0-9_])view=13(?:\s|$)'
        }
    )
    if ($candidateLines.Count -eq 0) {
        $failures.Add('missing_candidate_response:view=13,mode=2,rows=2')
    }

    $enumerateLines = @(
        $saveLines | Where-Object {
            $_ -match 'event=leaderboard_enumerate\b' -and
            $_ -match '(?<![A-Za-z0-9_])view_id=13(?:\s|$)' -and
            $_ -match '(?<![A-Za-z0-9_])total_rows=2(?:\s|$)' -and
            $_ -match '(?<![A-Za-z0-9_])returned_rows=2(?:\s|$)' -and
            $_ -match '(?<![A-Za-z0-9_])column_count=2(?:\s|$)'
        }
    )
    if ($enumerateLines.Count -eq 0) {
        $failures.Add('missing_two_row_enumerate:view_id=13,total_rows=2,returned_rows=2,column_count=2')
    }

    $formatterLines = @(
        $requestLines | Where-Object { $_ -match 'event=sub_8243DC10-entry\b' }
    )
    $expectedTimes = @(
        [pscustomobject]@{
            SourceMilliseconds = 1000.0
            Ticks = 7680
            Label = '00:00:01.000'
        },
        [pscustomobject]@{
            SourceMilliseconds = 60000.0
            Ticks = 460800
            Label = '00:01:00.000'
        }
    )
    $timeRows = [System.Collections.Generic.List[object]]::new()
    foreach ($expected in $expectedTimes) {
        $matched = $false
        foreach ($line in $formatterLines) {
            $ticksText = Get-KeyValue -Line $line -Name 'effective_ticks'
            $sourceMsText = Get-KeyValue -Line $line -Name 'source_ms'
            $clockText = Get-KeyValue -Line $line -Name 'clock'
            $tickOverrideText = Get-KeyValue -Line $line -Name 'tick_override'
            $clockReadText = Get-KeyValue -Line $line -Name 'clock_read'
            if ($clockText -ne '60' -or $tickOverrideText -ne '1' -or $clockReadText -ne '1') {
                continue
            }
            $sourceMs = 0.0
            $ticks = 0L
            if (-not [double]::TryParse(
                    $sourceMsText,
                    [Globalization.NumberStyles]::Float,
                    [Globalization.CultureInfo]::InvariantCulture,
                    [ref]$sourceMs) -or
                -not [long]::TryParse($ticksText, [ref]$ticks)) {
                continue
            }
            $expectedTicks = Get-ExpectedLeaderboardTicks -SourceMilliseconds $sourceMs -Clock 60
            $label = Format-LeaderboardMilliseconds $sourceMs
            if ([Math]::Abs($sourceMs - $expected.SourceMilliseconds) -lt 0.0005 -and
                $ticks -eq $expected.Ticks -and
                $expectedTicks -eq $expected.Ticks -and
                $label -eq $expected.Label) {
                $matched = $true
                $timeRows.Add([pscustomobject]@{
                    source_ms = $sourceMs
                    effective_ticks = $ticks
                    label = $label
                })
                break
            }
        }
        if (-not $matched) {
            $failures.Add("missing_time_mapping:$($expected.Label):$($expected.Ticks)")
        }
    }

    return [pscustomobject]@{
        ok = $failures.Count -eq 0
        failures = @($failures)
        tags = [pscustomobject]@{
            request_lines = $requestLines.Count
            save_trace_lines = $saveLines.Count
            provider_lines = $providerLines.Count
        }
        candidate_response_lines = $candidateLines.Count
        enumerate_lines = $enumerateLines.Count
        time_rows = @($timeRows)
    }
}

function Test-XamObserveCapture {
    param([string[]]$Lines = @())

    $failures = [System.Collections.Generic.List[string]]::new()
    if ($Lines.Count -eq 0) {
        $failures.Add('missing_xam_observe_capture')
    }

    $events = [System.Collections.Generic.List[object]]::new()
    $parseFailures = 0
    foreach ($line in $Lines) {
        if ([string]::IsNullOrWhiteSpace($line)) {
            continue
        }
        try {
            $events.Add(($line | ConvertFrom-Json))
        } catch {
            ++$parseFailures
        }
    }
    if ($parseFailures -ne 0) {
        $failures.Add("xam_observe_json_parse_failures:$parseFailures")
    }

    $profileEvents = @(
        $events | Where-Object {
            $_.event -eq 'profile_gate' -and
            $_.gate -eq 'profile_online_signin' -and
            [string]$_.subject_xuid -eq 'B13EBABEBABEBABE' -and
            [int]$_.native_value -eq 1 -and
            [int]$_.effective_value -eq 2
        }
    )
    if ($profileEvents.Count -eq 0) {
        $failures.Add('missing_profile_online_gate:native=1,effective=2')
    }
    $xamRequestEvents = @($events | Where-Object { $_.event -eq 'xam_request' })
    $xamResultEvents = @($events | Where-Object { $_.event -eq 'xam_result' })

    return [pscustomobject]@{
        ok = $failures.Count -eq 0
        failures = @($failures)
        scope = 'profile_gate_only'
        event_count = $events.Count
        profile_online_signin_events = $profileEvents.Count
        xam_request_events = $xamRequestEvents.Count
        xam_result_events = $xamResultEvents.Count
    }
}

function Set-LeaderboardTestProperties {
    foreach ($entry in $script:ExpectedTestProperties.GetEnumerator()) {
        Invoke-Adb -Arguments @('shell', 'setprop', $entry.Key, [string]$entry.Value) | Out-Null
    }
    $state = Get-LeaderboardTestPropertyState
    $failures = [System.Collections.Generic.List[string]]::new()
    foreach ($entry in $script:ExpectedTestProperties.GetEnumerator()) {
        $actual = [string]$state[$entry.Key]
        if ($actual -ne [string]$entry.Value) {
            $failures.Add("$($entry.Key):expected=$($entry.Value),actual=$actual")
        }
    }
    if ($failures.Count -ne 0) {
        throw "Test property verification failed: $($failures -join ', ')"
    }
}

function Get-LeaderboardTestPropertyState {
    $state = @{}
    foreach ($key in $script:ClearedTestProperties.Keys) {
        $state[$key] = (Invoke-Adb -Arguments @('shell', 'getprop', $key) | Out-String).Trim()
    }
    return $state
}

function Clear-LeaderboardTestProperties {
    foreach ($entry in $script:ClearedTestProperties.GetEnumerator()) {
        Invoke-Adb -Arguments @('shell', 'setprop', $entry.Key, [string]$entry.Value) | Out-Null
    }
}

function Get-CleanupPropertyFailures {
    param([Parameter(Mandatory)] [hashtable]$Properties)
    $failures = [System.Collections.Generic.List[string]]::new()
    foreach ($key in @(
            'debug.hleig.leaderboard_trace',
            'debug.hleig.leaderboard_candidate_response',
            'debug.hleig.leaderboard_time_override',
            'debug.hleig.save_trace',
            'debug.hleig.xam_observe',
            'debug.hleig.xam_profile_online')) {
        if ([string]$Properties[$key] -ne '0') {
            $failures.Add("property_not_zero:$key")
        }
    }
    $output = [string]$Properties['debug.hleig.xam_observe_output']
    if (-not [string]::IsNullOrWhiteSpace($output) -and
        $output -ne '""' -and $output -ne '0') {
        $failures.Add('property_not_cleared:debug.hleig.xam_observe_output')
    }
    return @($failures)
}

function Get-LeaderboardCleanupFailures {
    param(
        [Parameter(Mandatory)] [hashtable]$Properties,
        [string]$PidOutput = '',
        [string]$PowerOutput = '',
        [bool]$SeedExists = $false,
        [string[]]$XamCaptureFiles = @(),
        [bool]$BaselineVerified = $false,
        [bool]$SaveVerified = $false,
        [string[]]$AdditionalFailures = @()
    )
    $failures = [System.Collections.Generic.List[string]]::new()
    foreach ($failure in $AdditionalFailures) {
        if (-not [string]::IsNullOrWhiteSpace($failure)) {
            $failures.Add($failure)
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($PidOutput)) {
        $failures.Add('process_running')
    }
    if ($PowerOutput -notmatch 'mWakefulness=Asleep') {
        $failures.Add('screen_not_asleep')
    }
    if ($SeedExists) {
        $failures.Add('test_leaderboard_seed_present')
    }
    if ($XamCaptureFiles.Count -ne 0) {
        $failures.Add('xam_observe_capture_present')
    }
    if (-not $BaselineVerified) {
        $failures.Add('baseline_sha_not_verified')
    }
    if (-not $SaveVerified) {
        $failures.Add('save_hash_not_verified')
    }
    foreach ($failure in @(Get-CleanupPropertyFailures -Properties $Properties)) {
        $failures.Add($failure)
    }
    return @($failures)
}

function Get-RemoteXamCaptureFiles {
    $output = Invoke-AdbShell "run-as $script:PackageName sh -c 'ls cache/xam-observe*.jsonl 2>/dev/null || true'"
    return @(
        $output |
            ForEach-Object { ([string]$_).Trim() } |
            Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
    )
}

function Remove-RemoteXamCaptureFiles {
    Invoke-AdbShell "run-as $script:PackageName sh -c 'rm -f cache/xam-observe*.jsonl'" | Out-Null
}

function Test-RemoteTestSeedPresent {
    $output = (
        Invoke-AdbShell "run-as $script:PackageName sh -c '[ -e $script:SeedRelativePath ] && echo PRESENT || echo ABSENT'"
    ) -join "`n"
    if ($output -match '(?m)^\s*PRESENT\s*$') {
        return $true
    }
    if ($output -match '(?m)^\s*ABSENT\s*$') {
        return $false
    }
    throw "Unable to determine test leaderboard seed state: $output"
}

function Remove-RemoteTestSeed {
    Invoke-AdbShell (
        "run-as $script:PackageName sh -c 'rm -f $script:SeedRelativePath; " +
        "rmdir $script:SeedDirectoryRelativePath 2>/dev/null || true'"
    ) | Out-Null
}

function Stop-AppAndTurnScreenOff {
    Invoke-Adb -Arguments @('shell', 'am', 'force-stop', $script:PackageName) | Out-Null
    Invoke-Adb -Arguments @('shell', 'input', 'keyevent', '223') | Out-Null
    Start-Sleep -Milliseconds 500
}

function Get-WakefulnessOutput {
    return (Invoke-Adb -Arguments @('shell', 'dumpsys', 'power')) -join "`n"
}

function Write-Utf8NoBomLines {
    param(
        [Parameter(Mandatory)] [string]$Path,
        [AllowEmptyCollection()] [string[]]$Lines = @()
    )
    $utf8NoBom = [Text.UTF8Encoding]::new($false)
    [IO.File]::WriteAllLines($Path, [string[]]$Lines, $utf8NoBom)
}

function Copy-XamObserveCaptureToEvidence {
    $remoteFiles = @(Get-RemoteXamCaptureFiles)
    $localFiles = [System.Collections.Generic.List[string]]::new()
    foreach ($remoteFile in $remoteFiles) {
        $leaf = [IO.Path]::GetFileName($remoteFile)
        if ([string]::IsNullOrWhiteSpace($leaf)) {
            $leaf = 'xam-observe.jsonl'
        }
        $localPath = Join-Path $script:ResolvedEvidenceDir $leaf
        $lines = Invoke-Adb -Arguments @('exec-out', 'run-as', $script:PackageName, 'cat', $remoteFile)
        Write-Utf8NoBomLines -Path $localPath -Lines $lines
        $localFiles.Add($localPath)
    }
    return @($localFiles)
}

function Get-DisplaySize {
    $output = (Invoke-Adb -Arguments @('shell', 'wm', 'size')) -join "`n"
    $match = [regex]::Match($output, '(?m)^\s*Override size:\s*(\d+)x(\d+)\s*$')
    if (-not $match.Success) {
        $match = [regex]::Match($output, '(?m)^\s*Physical size:\s*(\d+)x(\d+)\s*$')
    }
    if (-not $match.Success) {
        throw "Unable to parse display size: $output"
    }
    return "$($match.Groups[1].Value)x$($match.Groups[2].Value)"
}

function Test-DisplaySizeAccepted {
    param(
        [Parameter(Mandatory)] [string]$Expected,
        [Parameter(Mandatory)] [string]$Actual
    )
    if ($Expected -eq $Actual) {
        return $true
    }
    $expectedMatch = [regex]::Match($Expected, '^(\d+)x(\d+)$')
    $actualMatch = [regex]::Match($Actual, '^(\d+)x(\d+)$')
    if (-not $expectedMatch.Success -or -not $actualMatch.Success) {
        return $false
    }
    return $expectedMatch.Groups[1].Value -eq $actualMatch.Groups[2].Value -and
        $expectedMatch.Groups[2].Value -eq $actualMatch.Groups[1].Value
}

function Get-LauncherStartTapPoint {
    param([Parameter(Mandatory)] [string]$UiXml, [string]$PackageName = '')
    $packageCheck = if ($PackageName) { '(?=[^>]*\bpackage="' + [regex]::Escape($PackageName) + '")' } else { '' }
    $matches = [regex]::Matches(
        $UiXml,
        '<node(?=[^>]*\btext="(?:启动游戏|开始游戏|Start(?: [Gg]ame)?)")' + $packageCheck +
        '(?=[^>]*class="android\.widget\.Button")' +
        '(?=[^>]*clickable="true")(?=[^>]*enabled="true")' +
        '(?=[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]")[^>]*>'
    )
    if ($matches.Count -eq 0) {
        throw 'Launcher UI dump has no enabled clickable Start Game button'
    }
    $buttons = foreach ($match in $matches) {
        $left = [int]$match.Groups[1].Value
        $top = [int]$match.Groups[2].Value
        $right = [int]$match.Groups[3].Value
        $bottom = [int]$match.Groups[4].Value
        if ($right -le $left -or $bottom -le $top) {
            throw 'Launcher UI dump contains an invalid Button rectangle'
        }
        [pscustomobject]@{
            X = [int](($left + $right) / 2)
            Y = [int](($top + $bottom) / 2)
            Top = $top
            Left = $left
        }
    }
    return $buttons | Select-Object -First 1
}

function Test-LauncherForegroundOutput {
    param([string]$Output)
    $component = [regex]::Escape($script:LauncherActivity)
    return $Output -match (
        '(?m)^\s*(?:mResumedActivity|topResumedActivity)[:=]' +
        ".*$component\b"
    )
}

function Wait-ForLauncherForeground {
    param([int]$TimeoutSeconds = 15)
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        $activities = (Invoke-Adb -Arguments @('shell', 'dumpsys', 'activity', 'activities')) -join "`n"
        if (Test-LauncherForegroundOutput $activities) {
            return
        }
        Start-Sleep -Milliseconds 500
    }
    throw 'LauncherActivity did not become the resumed activity'
}

function Get-LauncherUiXml {
    $remoteLauncherUi = "/sdcard/hleig-launcher-$([guid]::NewGuid().ToString('N')).xml"
    try {
        Invoke-Adb -Arguments @('shell', 'uiautomator', 'dump', $remoteLauncherUi) | Out-Null
        return (Invoke-Adb -Arguments @('exec-out', 'cat', $remoteLauncherUi)) -join "`n"
    } finally {
        Invoke-Adb -Arguments @('shell', 'rm', '-f', $remoteLauncherUi) | Out-Null
    }
}

function Get-LabLauncherReadyTapPoint {
    param([Parameter(Mandatory)] [string]$UiXml)

    [xml]$parsed = $UiXml
    $ready = @($parsed.SelectNodes('//node') | Where-Object {
        $_.GetAttribute('package') -ceq $script:PackageName -and
        $_.GetAttribute('class') -ceq 'android.widget.TextView' -and
        $_.GetAttribute('text') -cin @('Ready', '已就绪')
    })
    if ($ready.Count -ne 1) {
        throw 'Leaderboard lab launcher does not show Ready. Complete its bundled data import before handoff.'
    }
    return Get-LauncherStartTapPoint -UiXml $UiXml -PackageName $script:PackageName
}

function Capture-DeviceScreenshot {
    param(
        [Parameter(Mandatory)] [string]$Destination,
        [string]$RemotePath = "/sdcard/hleig-leaderboard-$([guid]::NewGuid().ToString('N')).png"
    )
    try {
        Invoke-Adb -Arguments @('shell', 'screencap', '-p', $RemotePath) | Out-Null
        Invoke-Adb -Arguments @('pull', $RemotePath, $Destination) | Out-Null
        if (-not (Test-Path -LiteralPath $Destination -PathType Leaf) -or
            (Get-Item -LiteralPath $Destination).Length -eq 0) {
            throw "Screenshot was not captured: $Destination"
        }
    } finally {
        try {
            Invoke-Adb -Arguments @('shell', 'rm', '-f', $RemotePath) | Out-Null
        } catch {
            Write-Warning "Unable to remove remote screenshot $RemotePath`: $($_.Exception.Message)"
        }
    }
}

function Compress-EvidenceScreenshot {
    param(
        [Parameter(Mandatory)] [string]$Source,
        [Parameter(Mandatory)] [string]$Destination,
        [int]$Width = 960
    )
    & (Join-Path $PSScriptRoot 'compress-image.ps1') `
        -Source $Source -Destination $Destination -Width $Width -Quality 82 | Out-Null
    if (-not (Test-Path -LiteralPath $Destination -PathType Leaf)) {
        throw "Compressed screenshot is missing: $Destination"
    }
    $size = (Get-Item -LiteralPath $Destination).Length
    if ($size -gt 400KB) {
        throw "Compressed screenshot exceeds 400 KB: $Destination ($size bytes)"
    }
}

function Invoke-FrameGate {
    param(
        [Parameter(Mandatory)] [string]$Image,
        [Parameter(Mandatory)] [string]$Mode,
        [string]$Previous = '',
        [Parameter(Mandatory)] [string]$EvidenceLog,
        [switch]$ReturnResult
    )
    $arguments = @{
        Image = $Image
        Mode = $Mode
        ExpectedSize = '960x600'
        MaxFrameChangeFraction = $MaxFrameChangeFraction
        EvidenceLog = $EvidenceLog
    }
    if ($Previous) {
        $arguments.Previous = $Previous
    }
    $result = & (Join-Path $PSScriptRoot 'assert-game-frame.ps1') @arguments -ReturnResult:$ReturnResult
    if ($ReturnResult) {
        return $result
    }
}

function Get-LeaderboardScreenReference {
    param([Parameter(Mandatory)] [string]$Screen)

    $reference = $script:NavigationReferences[$Screen]
    if ([IO.Path]::IsPathRooted($reference)) {
        return $reference
    }
    return Join-Path $NavigationReferenceDir $reference
}

function Test-LeaderboardScreen {
    param(
        [Parameter(Mandatory)] [string]$Screen,
        [Parameter(Mandatory)] [string]$Image
    )

    $checker = Join-Path $script:RepoRoot 'tools/check_leaderboard_screen.py'
    $reference = Get-LeaderboardScreenReference -Screen $Screen
    $output = & python $checker $Screen $Image $reference
    $exitCode = $LASTEXITCODE
    if ($exitCode -gt 1 -or -not $output) {
        throw "Screen check failed for $Screen ${Image}: $output"
    }
    $match = ($output -join "`n") | ConvertFrom-Json
    $match | Add-Member -NotePropertyName timestamp -NotePropertyValue (Get-Date).ToString('O')
    $match | Add-Member -NotePropertyName image -NotePropertyValue $Image
    $match | ConvertTo-Json -Depth 6 -Compress |
        Add-Content -LiteralPath (Join-Path $script:ResolvedEvidenceDir 'screen-matches.jsonl') -Encoding utf8
    return $match
}

function Test-InputRetryScreen {
    param(
        [Parameter(Mandatory)] [System.Collections.IDictionary]$Transition,
        [Parameter(Mandatory)] [string]$Image
    )

    if ($Transition.from -eq 'title') {
        $matcher = Join-Path $script:RepoRoot 'tools/match_game_frame.py'
        $threshold = $TitleMatchCorrelation.ToString([Globalization.CultureInfo]::InvariantCulture)
        & python $matcher $Image $TitleReferencePath --min-correlation $threshold | Out-Null
        return ($LASTEXITCODE -eq 0)
    }
    $previous = Test-LeaderboardScreen -Screen $Transition.from -Image $Image
    return ($previous.ok -and (-not $Transition.Contains('index') -or
        $previous.selected_index -eq $Transition.index))
}

function Wait-ForLeaderboardScreen {
    param(
        [Parameter(Mandatory)] [string]$Screen,
        [Parameter(Mandatory)] [string]$Name,
        [Parameter(Mandatory)] [int]$TimeoutSeconds,
        [switch]$RequireSelection,
        [switch]$RetryPreviousInput,
        [ValidateSet('', 'ByRank', 'ByXuid')] [string]$RequireQuery = '',
        [ValidateSet('', 'Ignition', 'TraceRoute', 'SystemOverride', 'HardwareCrack')]
        [string]$QueryCategory = $CaptureCategory,
        [switch]$RejectNotice,
        [switch]$DetectSigninStatusWarning
    )

    $png = Join-Path $script:ResolvedEvidenceDir "$Name.png"
    $small = Join-Path $script:ResolvedEvidenceDir "$Name-small.jpg"
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    $nextRetry = (Get-Date).AddSeconds(12)
    $retries = 0
    while ((Get-Date) -lt $deadline) {
        Assert-PowerSafe | Out-Null
        if (-not (Get-PidOutput)) {
            throw "Game process exited while waiting for $Screen"
        }
        Capture-DeviceScreenshot -Destination $png
        Compress-EvidenceScreenshot -Source $png -Destination $small
        $match = Test-LeaderboardScreen -Screen $Screen -Image $small
        if (-not $match.ok -and $DetectSigninStatusWarning -and ($EnableHostMovieForRun -or $LeaderboardLab)) {
            $warning = Test-LeaderboardScreen -Screen 'signin-status-warning' -Image $small
            if ($warning.ok) {
                $match = $warning
            }
        }
        if ($match.ok -and (-not $RequireSelection -or $null -ne $match.selected_index) -and
            (-not $RejectNotice -or -not (Test-LeaderboardScreen -Screen 'leaderboard-notice' -Image $small).ok) -and
            (-not $RequireQuery -or (Test-CategoryQueryObserved -Query $RequireQuery -Category $QueryCategory -Lines @(Get-LeaderboardLogLines)))) {
            Invoke-FrameGate -Image $small -Mode 'generic' `
                -EvidenceLog (Join-Path $script:ResolvedEvidenceDir 'frame-gates.jsonl')
            return $match
        }
        if ($RetryPreviousInput -and $retries -lt 2 -and (Get-Date) -ge $nextRetry) {
            $transition = $script:MenuTransitions[$Screen]
            if (Test-InputRetryScreen -Transition $transition -Image $small) {
                Write-RunStage "retry_$($transition.key)_from_$($transition.from)"
                Send-DebugInput -Key $transition.key -HoldMs $InputHoldMs
                $retries++
            }
            $nextRetry = (Get-Date).AddSeconds(12)
        }
        Wait-WithPowerGate -Seconds 2 -Stage $Screen -RequireProcess
    }
    throw "Expected $Screen screen was not detected within $TimeoutSeconds seconds"
}

function Get-CategoryCaptureMarker {
    param(
        [Parameter(Mandatory)] [ValidateSet('ByRank', 'ByXuid')] [string]$Query,
        [Parameter(Mandatory)] [ValidateSet('begin', 'end')] [string]$Phase,
        [ValidateSet('', 'Ignition', 'TraceRoute', 'SystemOverride', 'HardwareCrack')]
        [string]$Category = $CaptureCategory
    )

    return "category=$Category query=$Query phase=$Phase"
}

function Write-CategoryCaptureMarker {
    param(
        [Parameter(Mandatory)] [ValidateSet('ByRank', 'ByXuid')] [string]$Query,
        [Parameter(Mandatory)] [ValidateSet('begin', 'end')] [string]$Phase,
        [ValidateSet('', 'Ignition', 'TraceRoute', 'SystemOverride', 'HardwareCrack')]
        [string]$Category = $CaptureCategory
    )

    $marker = Get-CategoryCaptureMarker -Query $Query -Phase $Phase -Category $Category
    Invoke-Adb -Arguments (@('shell', 'log', '-t', 'HLEIG-LB-CAPTURE') + ($marker -split ' ')) | Out-Null
}

function Test-CategoryQueryObserved {
    param(
        [Parameter(Mandatory)] [ValidateSet('ByRank', 'ByXuid')] [string]$Query,
        [ValidateSet('', 'Ignition', 'TraceRoute', 'SystemOverride', 'HardwareCrack')]
        [string]$Category = $CaptureCategory,
        [AllowEmptyCollection()] [string[]]$Lines
    )

    $begin = 'HLEIG-LB-CAPTURE: ' + (Get-CategoryCaptureMarker -Query $Query -Phase 'begin' -Category $Category)
    $end = 'HLEIG-LB-CAPTURE: ' + (Get-CategoryCaptureMarker -Query $Query -Phase 'end' -Category $Category)
    $wrapper = if ($Query -eq 'ByRank') { 'sub_8214CBE8' } else { 'sub_8214CC48' }
    $inWindow = $false
    $returnedThread = ''
    foreach ($line in $Lines) {
        if ($line.EndsWith($begin, [StringComparison]::Ordinal)) {
            $inWindow = $true
            $returnedThread = ''
        }
        if ($line.EndsWith($end, [StringComparison]::Ordinal)) {
            return $false
        }
        if ($inWindow -and $line -match "\b(?<pid>\d+)\s+(?<tid>\d+)\s+I HLEIG-LB-REQ:\s+event=$wrapper-return\b") {
            $returnedThread = "$($Matches.pid) $($Matches.tid)"
        }
        if ($returnedThread -and $line -match '\b(?<pid>\d+)\s+(?<tid>\d+)\s+I HLEIG-SAVE-TRACE:\s+event=leaderboard_enumerate\b' -and
            $returnedThread -eq "$($Matches.pid) $($Matches.tid)") {
            return $true
        }
    }
    return $false
}

function Invoke-LeaderboardCategoryCapture {
    $tableTimeout = [Math]::Max(60, $TraceRouteTransitionSeconds)
    Write-RunStage 'category_capture_by_rank'
    Write-CategoryCaptureMarker -Query 'ByRank' -Phase 'begin'
    Send-DebugInput -Key 'A' -HoldMs $InputHoldMs
    Wait-ForLeaderboardScreen -Screen $script:CategoryTableScreen -Name '05-category-by-rank' `
        -TimeoutSeconds $tableTimeout -RetryPreviousInput -RequireQuery 'ByRank' | Out-Null
    Write-CategoryCaptureMarker -Query 'ByRank' -Phase 'end'

    Wait-ForLeaderboardScreen -Screen $script:CategoryTableScreen -Name '06-category-before-filter' `
        -TimeoutSeconds $tableTimeout | Out-Null
    $beforeFilter = Join-Path $script:ResolvedEvidenceDir '06-category-before-filter-small.jpg'
    if ((Test-LeaderboardScreen -Screen 'leaderboard-notice' -Image $beforeFilter).ok) {
        Send-DebugInput -Key 'A' -HoldMs $InputHoldMs
        Wait-ForLeaderboardScreen -Screen $script:CategoryTableScreen -Name '06-category-notice-dismissed' `
            -TimeoutSeconds $tableTimeout -RejectNotice | Out-Null
    }

    Write-RunStage 'category_capture_by_xuid'
    Write-CategoryCaptureMarker -Query 'ByXuid' -Phase 'begin'
    Send-DebugInput -Key 'X' -HoldMs $InputHoldMs
    Wait-ForLeaderboardScreen -Screen $script:CategoryTableScreen -Name '07-category-by-xuid' `
        -TimeoutSeconds $tableTimeout -RequireQuery 'ByXuid' | Out-Null
    Write-CategoryCaptureMarker -Query 'ByXuid' -Phase 'end'
}

function Select-LeaderboardItem {
    param(
        [Parameter(Mandatory)] [string]$Screen,
        [Parameter(Mandatory)] [string]$Name,
        [Parameter(Mandatory)] [int]$Index,
        [Parameter(Mandatory)] [int]$TimeoutSeconds
    )

    $state = Wait-ForLeaderboardScreen -Screen $Screen -Name $Name `
        -TimeoutSeconds $TimeoutSeconds -RequireSelection -RetryPreviousInput
    $holdMs = [Math]::Min($InputHoldMs, 550)
    for ($attempt = 0; $attempt -lt 4 -and $state.selected_index -ne $Index; $attempt++) {
        $direction = if ($state.selected_index -lt $Index) { 'DPAD_DOWN' } else { 'DPAD_UP' }
        Send-DebugInput -Key $direction -HoldMs $holdMs
        Wait-WithPowerGate -Seconds 2 -Stage "$Screen selection" -RequireProcess -ObserveFrames
        $state = Wait-ForLeaderboardScreen -Screen $Screen -Name $Name `
            -TimeoutSeconds $TimeoutSeconds -RequireSelection
    }
    if ($state.selected_index -ne $Index) {
        throw "Unable to select row $Index on $Screen. Last selected row was $($state.selected_index)."
    }
}

function Wait-ForLeaderboardTitle {
    param(
        [int]$TimeoutSeconds = ($StartupWaitSeconds + $TitleWaitSeconds),
        [switch]$AfterSigninStatusWarning
    )

    $matcher = Join-Path $script:RepoRoot 'tools/match_game_frame.py'
    $pollName = '00-title-poll'
    $readyName = '01-title-ready'
    $matchName = 'title-match'
    if ($AfterSigninStatusWarning) {
        $pollName = '02-signin-recovery-title-poll'
        $readyName = '02-signin-recovery-title-ready'
        $matchName = 'signin-recovery-title-match'
    }
    $pollPng = Join-Path $script:ResolvedEvidenceDir "$pollName.png"
    $pollSmall = Join-Path $script:ResolvedEvidenceDir "$pollName-small.jpg"
    $matchLog = Join-Path $script:ResolvedEvidenceDir "$matchName.jsonl"
    $matchJson = Join-Path $script:ResolvedEvidenceDir "$matchName.json"
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    $consecutiveReadyFrames = 0
    while ((Get-Date) -lt $deadline) {
        Assert-PowerSafe | Out-Null
        if (-not (Get-PidOutput)) {
            throw 'Game process exited while waiting for the title screen'
        }
        Capture-DeviceScreenshot -Destination $pollPng
        Compress-EvidenceScreenshot -Source $pollPng -Destination $pollSmall
        $arguments = @(
            $matcher,
            $pollSmall,
            (Resolve-Path -LiteralPath $TitleReferencePath).Path,
            '--roi',
            '240,120,480,220',
            '--min-correlation',
            $TitleMatchCorrelation.ToString(
                [Globalization.CultureInfo]::InvariantCulture
            ),
            '--json-out',
            $matchJson
        )
        & python @arguments | Out-Null
        $matchExitCode = $LASTEXITCODE
        $match = Get-Content -LiteralPath $matchJson -Raw | ConvertFrom-Json
        $match | Add-Member -NotePropertyName timestamp -NotePropertyValue (
            Get-Date
        ).ToString('O')
        $match | ConvertTo-Json -Depth 6 -Compress |
            Add-Content -LiteralPath $matchLog -Encoding utf8
        if ($matchExitCode -eq 0 -and $match.ok) {
            $consecutiveReadyFrames++
        } else {
            $consecutiveReadyFrames = 0
        }
        if ($consecutiveReadyFrames -ge 2) {
            $titlePng = Join-Path $script:ResolvedEvidenceDir "$readyName.png"
            $titleSmall = Join-Path $script:ResolvedEvidenceDir "$readyName-small.jpg"
            Copy-Item -LiteralPath $pollPng -Destination $titlePng -Force
            Copy-Item -LiteralPath $pollSmall -Destination $titleSmall -Force
            Invoke-FrameGate -Image $titleSmall -Mode 'generic' `
                -EvidenceLog (Join-Path $script:ResolvedEvidenceDir 'frame-gates.jsonl')
            return $titleSmall
        }
        Wait-WithPowerGate -Seconds 2 -Stage 'title polling' -RequireProcess
    }
    throw "Leaderboard title was not detected within $TimeoutSeconds seconds of the launcher tap"
}

function Invoke-LeaderboardAutosavePrompt {
    $timeout = [Math]::Max(60, $PostActionSettleSeconds)
    $allowWarningRecovery = $EnableHostMovieForRun -or $LeaderboardLab
    Send-DebugInput -Key 'START' -HoldMs $InputHoldMs
    $match = Wait-ForLeaderboardScreen -Screen 'autosave' -Name '02-autosave-prompt' `
        -TimeoutSeconds $timeout -RetryPreviousInput -DetectSigninStatusWarning:$allowWarningRecovery
    if (-not $allowWarningRecovery -or $match.screen -ne 'signin-status-warning') {
        return
    }

    foreach ($suffix in @('.png', '-small.jpg')) {
        $source = Join-Path $script:ResolvedEvidenceDir "02-autosave-prompt$suffix"
        $destination = Join-Path $script:ResolvedEvidenceDir "02-signin-status-warning$suffix"
        Copy-Item -LiteralPath $source -Destination $destination
    }
    Write-RunStage 'acknowledge_verified_signin_status_warning'
    Send-DebugInput -Key 'A' -HoldMs $InputHoldMs
    Write-RunStage 'wait_for_title_after_signin_warning'
    Wait-ForLeaderboardTitle -TimeoutSeconds ([Math]::Max(60, $TitleWaitSeconds)) `
        -AfterSigninStatusWarning | Out-Null

    Write-RunStage 'retry_autosave_after_signin_warning'
    Send-DebugInput -Key 'START' -HoldMs $InputHoldMs
    $match = Wait-ForLeaderboardScreen -Screen 'autosave' -Name '02-autosave-prompt' `
        -TimeoutSeconds $timeout -RetryPreviousInput -DetectSigninStatusWarning
    if ($match.screen -eq 'signin-status-warning') {
        throw 'Sign-in status warning repeated after the single HostMovie recovery attempt'
    }
}

function Capture-VerifiedLeaderboardFrames {
    $frameLog = Join-Path $script:ResolvedEvidenceDir 'frame-gates.jsonl'
    $firstPng = Join-Path $script:ResolvedEvidenceDir 'trace-route-table-1.png'
    $firstSmall = Join-Path $script:ResolvedEvidenceDir 'trace-route-table-1-small.jpg'
    $secondPng = Join-Path $script:ResolvedEvidenceDir 'trace-route-table-2.png'
    $secondSmall = Join-Path $script:ResolvedEvidenceDir 'trace-route-table-2-small.jpg'

    for ($attempt = 1; $attempt -le 3; $attempt++) {
        Assert-PowerSafe | Out-Null
        Capture-DeviceScreenshot -Destination $firstPng
        Wait-WithPowerGate -Seconds $FrameStabilityDelaySeconds `
            -Stage 'frame stability interval' -RequireProcess
        Capture-DeviceScreenshot -Destination $secondPng
        Compress-EvidenceScreenshot -Source $firstPng -Destination $firstSmall
        Compress-EvidenceScreenshot -Source $secondPng -Destination $secondSmall
        foreach ($image in @($firstSmall, $secondSmall)) {
            Invoke-FrameGate -Image $image -Mode 'generic' -EvidenceLog $frameLog
            $match = Test-LeaderboardScreen -Screen 'trace-route-table' -Image $image
            if (-not $match.ok) {
                throw "Trace Route frame did not match the expected headers and score cells: $image"
            }
        }

        try {
            Invoke-FrameGate -Image $secondSmall -Mode 'generic' -Previous $firstSmall -EvidenceLog $frameLog
            return $match
        } catch {
            if ($attempt -eq 3 -or $_.Exception.Message -notmatch 'temporal_stability=') {
                throw
            }
            Write-RunStage "retry_table_frame_pair_after_attempt_$attempt"
        }
    }
}

function Invoke-AcceptanceCleanup {
    param(
        [Parameter(Mandatory)] [System.Collections.IDictionary]$SaveBefore,
        [Parameter(Mandatory)] [string]$BaselineApk,
        [System.Collections.IDictionary]$HostMovieState
    )

    $cleanupFailures = [System.Collections.Generic.List[string]]::new()
    $xamFilesBeforeCleanup = @()
    $xamFilesAfterCleanup = @()
    $seedExistedBeforeCleanup = $false
    $seedPresentAfterCleanup = $false
    $propertyState = @{}
    $pidOutput = ''
    $powerOutput = ''
    $installedHash = ''
    $baselineVerified = $false
    $saveVerified = $false

    try {
        Stop-AppAndTurnScreenOff
    } catch {
        $cleanupFailures.Add("force_stop_or_screen_off_failed:$($_.Exception.Message)")
    }

    if ($HostMovieState -and $HostMovieState.set_attempted) {
        try {
            Set-HostMoviePropertyValue -Value $HostMovieState.prior_value
        } catch {
            $cleanupFailures.Add("host_movie_restore_failed:$($_.Exception.Message)")
        }
    }

    try {
        $xamFilesBeforeCleanup = @(Get-RemoteXamCaptureFiles)
        Remove-RemoteXamCaptureFiles
    } catch {
        $cleanupFailures.Add("xam_capture_cleanup_failed:$($_.Exception.Message)")
    }

    try {
        $seedExistedBeforeCleanup = Test-RemoteTestSeedPresent
        Remove-RemoteTestSeed
    } catch {
        $cleanupFailures.Add("leaderboard_seed_cleanup_failed:$($_.Exception.Message)")
    }

    try {
        Clear-LeaderboardTestProperties
        $propertyState = Get-LeaderboardTestPropertyState
    } catch {
        $cleanupFailures.Add("property_cleanup_failed:$($_.Exception.Message)")
    }

    try {
        Invoke-Adb -Arguments @('install', '-r', '--no-incremental', $BaselineApk) |
            Tee-Object -FilePath (Join-Path $script:ResolvedEvidenceDir 'restore-baseline.log') | Out-Null
        $installedHash = Get-InstalledApkSha256
        Assert-Sha256Equal -Expected $BaselineApkSha256 -Actual $installedHash -Label 'Restored baseline APK'
        $baselineVerified = $true
    } catch {
        $cleanupFailures.Add("baseline_restore_failed:$($_.Exception.Message)")
    }

    try {
        Stop-AppAndTurnScreenOff
    } catch {
        $cleanupFailures.Add("post_restore_stop_failed:$($_.Exception.Message)")
    }

    if ($HostMovieState) {
        try {
            $HostMovieState.restored_value = Get-HostMoviePropertyValue
            $HostMovieState.restore_verified = [string]::Equals(
                $HostMovieState.restored_value, $HostMovieState.prior_value, [StringComparison]::Ordinal
            )
            if (-not $HostMovieState.restore_verified) {
                $cleanupFailures.Add('host_movie_prior_value_not_restored')
            }
        } catch {
            $cleanupFailures.Add("host_movie_restore_verification_failed:$($_.Exception.Message)")
        }
    }

    $saveAfter = [ordered]@{}
    try {
        $saveAfter = Get-RemoteSaveHashes
        Write-SaveHashFile -Path (Join-Path $script:ResolvedEvidenceDir 'save-after.txt') -Hashes $saveAfter
        $saveFailures = @(Compare-SaveHashes -Before $SaveBefore -After $saveAfter)
        foreach ($failure in $saveFailures) {
            $cleanupFailures.Add($failure)
        }
        $saveVerified = $saveFailures.Count -eq 0
    } catch {
        $cleanupFailures.Add("save_after_hash_failed:$($_.Exception.Message)")
    }

    try {
        $pidOutput = Get-PidOutput
    } catch {
        $cleanupFailures.Add("pidof_failed:$($_.Exception.Message)")
    }
    try {
        $powerOutput = Get-WakefulnessOutput
    } catch {
        $cleanupFailures.Add("power_state_failed:$($_.Exception.Message)")
    }
    try {
        $seedPresentAfterCleanup = Test-RemoteTestSeedPresent
    } catch {
        $cleanupFailures.Add("seed_verification_failed:$($_.Exception.Message)")
    }
    try {
        $xamFilesAfterCleanup = @(Get-RemoteXamCaptureFiles)
    } catch {
        $cleanupFailures.Add("xam_verification_failed:$($_.Exception.Message)")
    }

    $verificationFailures = @(
        Get-LeaderboardCleanupFailures `
            -Properties $propertyState `
            -PidOutput $pidOutput `
            -PowerOutput $powerOutput `
            -SeedExists $seedPresentAfterCleanup `
            -XamCaptureFiles $xamFilesAfterCleanup `
            -BaselineVerified $baselineVerified `
            -SaveVerified $saveVerified `
            -AdditionalFailures @($cleanupFailures)
    )

    $result = [ordered]@{
        baseline_apk = $BaselineApk
        baseline_sha256 = $BaselineApkSha256
        restored_installed_sha256 = $installedHash
        baseline_verified = $baselineVerified
        save_before = $SaveBefore
        save_after = $saveAfter
        save_verified = $saveVerified
        test_leaderboard_seed_existed = $seedExistedBeforeCleanup
        test_leaderboard_seed_present_after_cleanup = $seedPresentAfterCleanup
        xam_capture_files_removed = @($xamFilesBeforeCleanup)
        xam_capture_files_present_after_cleanup = @($xamFilesAfterCleanup)
        properties = $propertyState
        pid_output = $pidOutput
        process_stopped = [string]::IsNullOrWhiteSpace($pidOutput)
        wakefulness = if ($powerOutput -match '(mWakefulness=\w+)') { $Matches[1] } else { '' }
        screen_asleep = $powerOutput -match 'mWakefulness=Asleep'
        failures = @($verificationFailures)
    }
    if ($HostMovieState) {
        $result['host_movie'] = $HostMovieState
    }
    $result | ConvertTo-Json -Depth 8 |
        Set-Content -LiteralPath (Join-Path $script:ResolvedEvidenceDir 'cleanup.json') -Encoding utf8
    return [pscustomobject]$result
}

function Write-RunStage {
    param([Parameter(Mandatory)] [string]$Stage)

    [ordered]@{
        timestamp = (Get-Date).ToString('O')
        stage = $Stage
    } | ConvertTo-Json -Compress |
        Add-Content -LiteralPath (Join-Path $script:ResolvedEvidenceDir 'run-stages.jsonl') -Encoding utf8
}

function Write-RunManifest {
    param(
        [Parameter(Mandatory)] [string]$TestApk,
        [Parameter(Mandatory)] [string]$BaselineApk,
        [System.Collections.IDictionary]$HostMovieState
    )
    $runManifest = [ordered]@{
        generated_at = (Get-Date).ToString('O')
        device = $DeviceSerial
        package = $script:PackageName
        launcher_activity = $script:LauncherActivity
        expected_display_size = $ExpectedDisplaySize
        test_apk = $TestApk
        test_apk_sha256 = $TestApkSha256
        baseline_apk = $BaselineApk
        baseline_apk_sha256 = $BaselineApkSha256
        runner_sha256 = (Get-FileHash -Algorithm SHA256 -LiteralPath (
            Join-Path $PSScriptRoot 'run-android-leaderboard-private.ps1'
        )).Hash
        test_properties = $script:ExpectedTestProperties
        capture_category = $CaptureCategory
        verified_input_sequence = if (-not $CaptureCategory) { @('START', 'A', 'DPAD_DOWN+A', 'DPAD_DOWN+A') }
        input_keys = if (-not $CaptureCategory) { @(Get-LeaderboardInputSequence) }
        startup_wait_seconds = $StartupWaitSeconds
        title_wait_seconds = $TitleWaitSeconds
        title_detection_timeout_seconds = $StartupWaitSeconds + $TitleWaitSeconds
        title_match_correlation = $TitleMatchCorrelation
        title_reference = $TitleReferencePath
        navigation_reference_dir = $NavigationReferenceDir
        post_action_settle_seconds = $PostActionSettleSeconds
        autosave_wait_seconds = $AutosaveWaitSeconds
        leaderboard_transition_seconds = $LeaderboardTransitionSeconds
        trace_route_transition_seconds = $TraceRouteTransitionSeconds
        log_wait_seconds = $LogWaitSeconds
        post_log_settle_seconds = $PostLogSettleSeconds
        frame_stability_delay_seconds = $FrameStabilityDelaySeconds
        max_frame_change_fraction = $MaxFrameChangeFraction
        logcat_tags = $script:LogcatTags
        expected_time_rows = if (-not $CaptureCategory) {
            @(
                [ordered]@{ source_ms = 1000; effective_ticks = 7680; label = '00:00:01.000' },
                [ordered]@{ source_ms = 60000; effective_ticks = 460800; label = '00:01:00.000' }
            )
        }
        manual_visual_review_required = $true
    }
    if ($HostMovieState) {
        $runManifest['host_movie'] = $HostMovieState
    }
    $runManifest | ConvertTo-Json -Depth 8 |
        Set-Content -LiteralPath (Join-Path $script:ResolvedEvidenceDir 'run-manifest.json') -Encoding utf8
}

function Test-LabEmptyLeaderboardObservation {
    param(
        [Parameter(Mandatory)] [ValidatePattern('^\d+$')] [string]$GamePid,
        [AllowEmptyCollection()] [string[]]$Lines,
        [ValidateSet('TraceRoute', 'HardwareCrack')] [string]$Category = 'TraceRoute',
        [ValidatePattern('^[0-9a-fA-F]{8}$')] [string]$SpecAddress = '820DACE8',
        [int]$ViewId = 13
    )

    $begin = ' HLEIG-LB-CAPTURE: ' + (Get-CategoryCaptureMarker -Query 'ByRank' -Phase 'begin' -Category $Category)
    $end = ' HLEIG-LB-CAPTURE: ' + (Get-CategoryCaptureMarker -Query 'ByRank' -Phase 'end' -Category $Category)
    $byRankEntry = "\brank=1\b.*\bspec=$SpecAddress\b"
    $providerSize = "^HLEIG-LB-PROVIDER: event=size by_rank=1 view=$ViewId requested_columns=0 required=8$"
    $inWindow = $false
    $empty = $false
    $verified = $false
    $threadStages = @{}
    foreach ($line in $Lines) {
        if ($line.EndsWith($begin, [StringComparison]::Ordinal)) {
            $inWindow = $true
            $empty = $false
            $verified = $false
            $threadStages.Clear()
        }
        if ($line.EndsWith($end, [StringComparison]::Ordinal)) {
            $verified = $inWindow -and $empty
            $inWindow = $false
        }
        if (-not $inWindow -or $line -notmatch "\s$GamePid\s+(?<tid>\d+)\s+I (?<event>HLEIG-.*)$") {
            continue
        }
        $thread = $Matches.tid
        $event = $Matches.event
        switch -Regex ($event) {
            '^HLEIG-LB-REQ: event=sub_8214CBE8-entry\b' {
                $threadStages[$thread] = if ($event -match $byRankEntry) { 1 } else { 0 }
            }
            $providerSize {
                if ($threadStages[$thread] -eq 1) { $threadStages[$thread] = 2 }
            }
            '^HLEIG-LB-REQ: event=sub_8214CBE8-return r3=00000000$' {
                if ($threadStages[$thread] -eq 2) { $threadStages[$thread] = 3 }
            }
            '^HLEIG-SAVE-TRACE: event=leaderboard_enumerate\b' {
                if ($threadStages[$thread] -eq 3) {
                    $empty = $event -match '\bstatus=000003E5\b.*\bview_count=0\b.*\btotal_rows=0\b.*\breturned_rows=0\b'
                    $threadStages[$thread] = 0
                }
            }
        }
    }
    return $verified
}

function Wait-ForLabGameplayViewport {
    param(
        [Parameter(Mandatory)] [ValidatePattern('^\d+$')] [string]$GamePid,
        [ValidateRange(1, 600)] [int]$TimeoutSeconds = 75,
        [ValidateSet('TraceRoute', 'HardwareCrack')] [string]$Challenge = 'TraceRoute'
    )

    $pollPng = Join-Path $script:ResolvedEvidenceDir '07-lab-transition-latest.png'
    $pollSmall = Join-Path $script:ResolvedEvidenceDir '07-lab-transition-latest-small.jpg'
    $frameLog = Join-Path $script:ResolvedEvidenceDir 'frame-gates.jsonl'
    $transitionLog = Join-Path $script:ResolvedEvidenceDir 'lab-gameplay-transition.jsonl'
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $sample = 0
    $firstRejectionSaved = $false
    $boardScreen = if ($Challenge -eq 'HardwareCrack') { 'hardware-crack-first-board' } else { 'trace-route-first-board' }

    while ($clock.Elapsed.TotalSeconds -lt $TimeoutSeconds) {
        Assert-PowerSafe | Out-Null
        if ((Get-PidOutput) -cne $GamePid) {
            throw 'The lab game process exited or changed during the gameplay transition'
        }
        $sample++
        Capture-DeviceScreenshot -Destination $pollPng
        Compress-EvidenceScreenshot -Source $pollPng -Destination $pollSmall
        $frameMode = if ($Challenge -eq 'HardwareCrack') { 'hardware-crack-board' } else { 'generic' }
        $frame = Invoke-FrameGate -Image $pollSmall -Mode $frameMode -EvidenceLog $frameLog -ReturnResult
        $board = Test-LeaderboardScreen -Screen $boardScreen -Image $pollSmall
        $boardAnchors = $board.anchor_correlations
        if ($Challenge -eq 'HardwareCrack') {
            $playfield = Test-LeaderboardScreen -Screen 'hardware-crack-playfield' -Image $pollSmall
            $titleCorrelation = $boardAnchors.hardware_crack_title
        } else {
            $playfield = Test-LeaderboardScreen -Screen 'trace-route-playfield' -Image $pollSmall
            $titleCorrelation = $boardAnchors.trace_route_title
        }
        $departed = $titleCorrelation -lt 0.75 -and
            $boardAnchors.route_name -lt 0.75 -and $boardAnchors.start_game -lt 0.75
        $ready = $frame.ok -and $departed -and $playfield.ok
        $entry = [ordered]@{
            timestamp = (Get-Date).ToString('O')
            game_pid = $GamePid
            sample = $sample
            elapsed_seconds = [Math]::Round($clock.Elapsed.TotalSeconds, 2)
            frame_quality_passed = $frame.ok
            failed_quality_checks = @($frame.checks | Where-Object { -not $_.passed } | ForEach-Object { $_.name })
            departed_leaderboard = $departed
            leaderboard_anchor_correlations = $boardAnchors
            playfield_verified = $playfield.ok
            playfield_anchor_correlations = $playfield.anchor_correlations
            ready = $ready
        }
        if ($ready -or -not $firstRejectionSaved) {
            $name = if ($ready) { '07-lab-gameplay-viewport' } else { '07-lab-first-transition' }
            Copy-Item -LiteralPath $pollPng -Destination (Join-Path $script:ResolvedEvidenceDir "$name.png")
            $entry.image = "$name-small.jpg"
            $image = Join-Path $script:ResolvedEvidenceDir $entry.image
            Copy-Item -LiteralPath $pollSmall -Destination $image
            $entry.image_sha256 = (Get-FileHash -LiteralPath $image -Algorithm SHA256).Hash
            $firstRejectionSaved = $true
        }
        $entry | ConvertTo-Json -Depth 5 -Compress | Add-Content -LiteralPath $transitionLog -Encoding utf8
        if ($ready) {
            if ((Get-PidOutput) -cne $GamePid) {
                throw 'The lab game process exited or changed after the verified gameplay frame'
            }
            Write-RunStage 'lab_gameplay_viewport_verified'
            return [pscustomobject]$entry
        }
        Start-Sleep -Milliseconds 750
    }
    throw "$Challenge playfield was not verified within $TimeoutSeconds seconds after Start Game. See $transitionLog"
}

function Invoke-LeaderboardLabGameplayHandoff {
    param(
        [switch]$ConfirmActiveMonitor,
        [string]$ExpectedInstalledApkSha256 = '',
        [ValidateRange(1, 600)] [int]$GameplayTransitionSeconds = 75,
        [ValidateSet('TraceRoute', 'HardwareCrack')] [string]$Challenge = 'TraceRoute'
    )

    if (-not $LeaderboardLab -or -not $ConfirmDeviceExclusive -or -not $ConfirmActiveMonitor) {
        throw 'Dot-source with -LeaderboardLab and -ConfirmDeviceExclusive and provide -ConfirmActiveMonitor under caller-owned cleanup'
    }
    if ([string]::IsNullOrWhiteSpace($DeviceSerial)) {
        throw 'DeviceSerial is required'
    }

    if ($Challenge -eq 'HardwareCrack') {
        $Challenge = 'HardwareCrack'
        $boardName = 'Hardware Crack 1 (Act 1, Hack 3)'
        $boardMarker = 'HardwareCrack1'
        $boardStage = 'hardware_crack'
        $boardScreen = 'hardware-crack-first-board'
        $noticeScreen = 'hardware-crack-unranked-notice'
        $specAddress = '820DADF8'
        $viewId = 15
        $references = Join-Path $script:RepoRoot 'artifacts/leaderboard-category-capture-20261121/hardware-crack-153418'
        $script:NavigationReferences[$boardScreen] = Join-Path $references '06-category-notice-dismissed-small.jpg'
        $script:NavigationReferences[$noticeScreen] = Join-Path $references '06-category-before-filter-small.jpg'
        $script:NavigationReferences['hardware-crack-playfield'] = Join-Path $script:RepoRoot (
            'artifacts/hardware-crack-three-mirror-20261121/cursor-initial.jpg'
        )
        $script:MenuTransitions[$noticeScreen] = @{ from = 'categories'; key = 'A'; index = $script:CategoryRows[$Challenge] }
    } else {
        $Challenge = 'TraceRoute'
        $boardName = 'Trace Route 1 (Act 1, Hack 1)'
        $boardMarker = 'TraceRoute1'
        $boardStage = 'trace_route'
        $boardScreen = 'trace-route-first-board'
        $noticeScreen = 'trace-route-unranked-notice'
        $specAddress = '820DACE8'
        $viewId = 13
    }

    Import-Module (Join-Path $PSScriptRoot 'android-xam-observe-helpers.psm1') -Force
    $script:AdbExecutable = Resolve-AdbExecutable -AdbPath $AdbPath
    & python -c 'import PIL, numpy'
    if ($LASTEXITCODE -ne 0) {
        throw 'Frame-gate Python dependencies are unavailable'
    }
    $script:ResolvedEvidenceDir = [IO.Path]::GetFullPath($EvidenceDir)
    foreach ($screen in $script:NavigationReferences.Keys) {
        $reference = Get-LeaderboardScreenReference -Screen $screen
        if (-not (Test-Path -LiteralPath $reference -PathType Leaf)) {
            throw "Missing reference $reference for $screen"
        }
    }
    $null = Resolve-Path -LiteralPath $TitleReferencePath
    if (Test-Path -LiteralPath $script:ResolvedEvidenceDir) {
        if (@(Get-ChildItem -LiteralPath $script:ResolvedEvidenceDir -Force).Count -ne 0) {
            throw "Evidence directory is not empty: $script:ResolvedEvidenceDir"
        }
    } else {
        New-Item -ItemType Directory -Path $script:ResolvedEvidenceDir | Out-Null
    }

    Write-RunStage 'lab_preflight'
    if ((Invoke-Adb -Arguments @('get-state') | Out-String).Trim() -cne 'device') {
        throw 'The lab device is not available'
    }
    Assert-PowerSafe | Out-Null
    if (Get-PidOutput) {
        throw 'Force-stop the lab before handoff so property values are loaded on launch'
    }
    $properties = Get-LeaderboardTestPropertyState
    foreach ($name in 'debug.hleig.leaderboard_candidate_response', 'debug.hleig.leaderboard_time_override') {
        if ($properties[$name] -cne '0') {
            throw "Lab requires $name=0"
        }
    }
    foreach ($name in 'debug.hleig.leaderboard_trace', 'debug.hleig.save_trace', 'debug.hleig.xam_profile_online') {
        if ($properties[$name] -cne '1') {
            throw "Lab requires $name=1"
        }
    }
    if (Test-RemoteTestSeedPresent) {
        throw 'Existing lab leaderboard store found. Handoff requires a clean store for the initial write proof.'
    }
    $apkHash = Get-InstalledApkSha256
    if ($ExpectedInstalledApkSha256) {
        Assert-Sha256Equal -Expected $ExpectedInstalledApkSha256 -Actual $apkHash -Label 'Installed lab APK'
    }
    $reportPath = Join-Path $script:ResolvedEvidenceDir 'lab-handoff.json'
    $report = [ordered]@{
        package = $script:PackageName
        launcher = $script:LauncherActivity
        debug_input_action = $script:DebugInputAction
        installed_apk_sha256 = $apkHash
        properties = $properties
        board = $boardName
        expected_byrank_view = $viewId
        expected_byrank_spec = $specAddress
        start_input_sent = $false
    }
    $report | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $reportPath -Encoding utf8

    Write-RunStage 'lab_launcher'
    Invoke-Adb -Arguments @('shell', 'input', 'keyevent', '224') | Out-Null
    Invoke-Adb -Arguments @('shell', 'wm', 'dismiss-keyguard') | Out-Null
    Invoke-Adb -Arguments @('shell', 'am', 'start', '-W', '-n', $script:LauncherActivity) | Out-Null
    Wait-ForLauncherForeground
    $displaySize = Get-DisplaySize
    if (-not (Test-DisplaySizeAccepted $ExpectedDisplaySize $displaySize)) {
        throw "Display size changed: expected=$ExpectedDisplaySize actual=$displaySize"
    }
    $launcherPng = Join-Path $script:ResolvedEvidenceDir '00-lab-launcher.png'
    $launcherSmall = Join-Path $script:ResolvedEvidenceDir '00-lab-launcher-small.jpg'
    $frameLog = Join-Path $script:ResolvedEvidenceDir 'frame-gates.jsonl'
    Capture-DeviceScreenshot -Destination $launcherPng
    Compress-EvidenceScreenshot -Source $launcherPng -Destination $launcherSmall
    Invoke-FrameGate -Image $launcherSmall -Mode 'launcher' -EvidenceLog $frameLog
    $uiXml = Get-LauncherUiXml
    Set-Content -LiteralPath (Join-Path $script:ResolvedEvidenceDir 'launcher-ui.xml') -Value $uiXml -Encoding utf8
    $tap = Get-LabLauncherReadyTapPoint -UiXml $uiXml
    Assert-PowerSafe | Out-Null
    Write-RunStage 'lab_tap_ready_launcher'
    Invoke-Adb -Arguments @('shell', 'input', 'tap', [string]$tap.X, [string]$tap.Y) | Out-Null

    Write-RunStage 'lab_wait_for_title'
    Wait-ForLeaderboardTitle | Out-Null
    Write-RunStage 'lab_autosave_prompt'
    Invoke-LeaderboardAutosavePrompt
    Send-DebugInput -Key 'A' -HoldMs $InputHoldMs
    Select-LeaderboardItem -Screen 'main-menu' -Name '03-lab-leaderboards-selected' `
        -Index 1 -TimeoutSeconds ([Math]::Max(60, $AutosaveWaitSeconds))
    Send-DebugInput -Key 'A' -HoldMs $InputHoldMs
    $categoryCaptureName = '04-lab-' + $boardStage.Replace('_', '-') + '-selected'
    Select-LeaderboardItem -Screen 'categories' -Name $categoryCaptureName `
        -Index $script:CategoryRows[$Challenge] -TimeoutSeconds ([Math]::Max(60, $LeaderboardTransitionSeconds))

    $tableTimeout = [Math]::Max(60, $TraceRouteTransitionSeconds)
    Write-RunStage "lab_open_${boardStage}_first_board"
    Write-CategoryCaptureMarker -Category $Challenge -Query 'ByRank' -Phase 'begin'
    Send-DebugInput -Key 'A' -HoldMs $InputHoldMs
    Wait-ForLeaderboardScreen -Screen $noticeScreen -Name '05-lab-unranked-notice' `
        -TimeoutSeconds $tableTimeout -RetryPreviousInput -RequireQuery 'ByRank' -QueryCategory $Challenge | Out-Null
    Write-CategoryCaptureMarker -Category $Challenge -Query 'ByRank' -Phase 'end'
    $gamePid = Get-PidOutput
    $logLines = @(Get-LeaderboardLogLines)
    $logPath = Join-Path $script:ResolvedEvidenceDir 'lab-before-gameplay.logcat.txt'
    Write-Utf8NoBomLines -Path $logPath -Lines $logLines
    if (-not (Test-LabEmptyLeaderboardObservation -GamePid $gamePid -Lines $logLines `
        -Category $Challenge -SpecAddress $specAddress -ViewId $viewId)) {
        throw "The lab process did not report the expected empty ByRank request for $boardName"
    }

    Write-RunStage 'lab_acknowledge_verified_unranked_notice'
    Send-DebugInput -Key 'A' -HoldMs ([Math]::Min($InputHoldMs, 550))
    Wait-ForLeaderboardScreen -Screen $boardScreen -Name '06-lab-verified-start-game' `
        -TimeoutSeconds $tableTimeout -RejectNotice | Out-Null
    if ($gamePid -cne (Get-PidOutput)) {
        throw 'The lab process changed before Start Game'
    }
    Assert-PowerSafe | Out-Null
    $report.game_pid = $gamePid
    $report.empty_byrank_verified = $true
    $report.notice_viewport = '05-lab-unranked-notice-small.jpg'
    $report.start_game_viewport = '06-lab-verified-start-game-small.jpg'
    Write-RunStage "lab_verified_${boardStage}_start_game"
    Invoke-Adb -Arguments @(
        'shell', 'log', '-t', 'HLEIG-LB-LAB', "board=$boardMarker", 'phase=verified', "pid=$gamePid"
    ) | Out-Null
    Send-DebugInput -Key 'A' -HoldMs ([Math]::Min($InputHoldMs, 550))
    $report.start_input_sent = $true
    $report | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $reportPath -Encoding utf8
    Write-RunStage 'lab_start_game_input_sent'
    Invoke-Adb -Arguments @(
        'shell', 'log', '-t', 'HLEIG-LB-LAB', "board=$boardMarker", 'phase=start_game_sent', "pid=$gamePid"
    ) | Out-Null
    $viewport = Wait-ForLabGameplayViewport -GamePid $gamePid -TimeoutSeconds $GameplayTransitionSeconds -Challenge $Challenge
    Invoke-Adb -Arguments @(
        'shell', 'log', '-t', 'HLEIG-LB-LAB', "board=$boardMarker", 'phase=playfield_verified',
        "pid=$gamePid", "sha256=$($viewport.image_sha256)"
    ) | Out-Null
    Write-Utf8NoBomLines -Path $logPath -Lines @(Get-LeaderboardLogLines)
    $report.handoff_viewport = $viewport.image
    $report.handoff_viewport_sha256 = $viewport.image_sha256
    $report.gameplay_transition = 'lab-gameplay-transition.jsonl'
    $report | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $reportPath -Encoding utf8
    return [pscustomobject]$report
}

function Invoke-LeaderboardPrivateAcceptance {
    if ($LeaderboardLab) {
        throw 'LeaderboardLab mode requires dot-sourcing and Invoke-LeaderboardLabGameplayHandoff with an active monitor'
    }
    if (-not $ConfirmDeviceExclusive) {
        throw 'Refusing to touch the device without -ConfirmDeviceExclusive'
    }
    if ([string]::IsNullOrWhiteSpace($DeviceSerial)) {
        throw 'DeviceSerial is required'
    }

    Import-Module (Join-Path $PSScriptRoot 'android-xam-observe-helpers.psm1') -Force
    $script:AdbExecutable = Resolve-AdbExecutable -AdbPath $AdbPath
    if (-not (Get-Command python -ErrorAction SilentlyContinue)) {
        throw 'python is required by assert-game-frame.ps1'
    }
    $pythonProbe = & python -c 'import PIL, numpy' 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "Frame-gate Python dependencies are unavailable: $($pythonProbe -join ' ')"
    }
    $resolvedTestApk = (Resolve-Path -LiteralPath $TestApkPath).Path
    $resolvedBaselineApk = (Resolve-Path -LiteralPath $BaselineApkPath).Path
    $script:ResolvedEvidenceDir = [IO.Path]::GetFullPath($EvidenceDir)
    foreach ($screen in $script:NavigationReferences.Keys) {
        $reference = Get-LeaderboardScreenReference -Screen $screen
        if (-not (Test-Path -LiteralPath $reference -PathType Leaf)) {
            throw "Missing reference $reference for $screen"
        }
    }

    Assert-Sha256Equal -Expected $TestApkSha256 `
        -Actual (Get-FileHash -Algorithm SHA256 -LiteralPath $resolvedTestApk).Hash `
        -Label 'Test APK'
    Assert-Sha256Equal -Expected $BaselineApkSha256 `
        -Actual (Get-FileHash -Algorithm SHA256 -LiteralPath $resolvedBaselineApk).Hash `
        -Label 'Baseline APK'

    if (Test-Path -LiteralPath $script:ResolvedEvidenceDir) {
        $existing = @(Get-ChildItem -LiteralPath $script:ResolvedEvidenceDir -Force)
        if ($existing.Count -ne 0) {
            throw "Evidence directory is not empty: $script:ResolvedEvidenceDir"
        }
    } else {
        New-Item -ItemType Directory -Path $script:ResolvedEvidenceDir -Force | Out-Null
    }

    $state = (Invoke-Adb -Arguments @('get-state') | Out-String).Trim()
    if ($state -ne 'device') {
        throw "Expected adb state 'device', got '$state'"
    }
    $initialPower = Assert-PowerSafe
    $currentInstalledHash = Get-InstalledApkSha256
    Assert-Sha256Equal -Expected $BaselineApkSha256 -Actual $currentInstalledHash `
        -Label 'Preflight installed APK'
    $initialSaveHashes = Get-RemoteSaveHashes
    Write-SaveHashFile -Path (Join-Path $script:ResolvedEvidenceDir 'save-before.txt') -Hashes $initialSaveHashes
    $hostMovieState = if ($EnableHostMovieForRun) { Get-HostMovieRunState }
    Write-RunManifest -TestApk $resolvedTestApk -BaselineApk $resolvedBaselineApk -HostMovieState $hostMovieState
    if (Test-RemoteTestSeedPresent) {
        throw "Refusing to replace an existing leaderboard seed at $script:SeedRelativePath"
    }

    $runFailure = $null
    $logValidation = $null
    $xamValidation = $null
    $visualValidation = $null
    $localXamFiles = @()
    $cleanup = $null
    $runStage = 'install_test_apk'

    try {
        Write-RunStage $runStage
        Invoke-Adb -Arguments @('shell', 'am', 'force-stop', $script:PackageName) | Out-Null
        Invoke-Adb -Arguments @('logcat', '-c') | Out-Null
        Remove-RemoteXamCaptureFiles
        Remove-RemoteTestSeed

        Invoke-Adb -Arguments @('install', '-r', '--no-incremental', $resolvedTestApk) |
            Tee-Object -FilePath (Join-Path $script:ResolvedEvidenceDir 'install-test-apk.log') | Out-Null
        $installedTestHash = Get-InstalledApkSha256
        Assert-Sha256Equal -Expected $TestApkSha256 -Actual $installedTestHash -Label 'Installed test APK'
        Set-LeaderboardTestProperties
        Invoke-Adb -Arguments @('shell', 'am', 'force-stop', $script:PackageName) | Out-Null

        if ($hostMovieState) {
            Write-RunStage 'enable_host_movie'
            $hostMovieState.set_attempted = $true
            Set-HostMoviePropertyValue -Value '1'
            $hostMovieState.enabled_value = Get-HostMoviePropertyValue
            if ($hostMovieState.enabled_value -cne '1') {
                throw "Failed to enable $script:HostMovieProperty"
            }
        }

        $runStage = 'launcher'
        Write-RunStage $runStage
        Invoke-Adb -Arguments @('shell', 'input', 'keyevent', '224') | Out-Null
        Invoke-Adb -Arguments @('shell', 'wm', 'dismiss-keyguard') | Out-Null
        Invoke-Adb -Arguments @('shell', 'am', 'start', '-W', '-n', $script:LauncherActivity) | Out-Null
        Wait-ForLauncherForeground
        $actualDisplaySize = Get-DisplaySize
        if (-not (Test-DisplaySizeAccepted $ExpectedDisplaySize $actualDisplaySize)) {
            throw "Display size changed: expected=$ExpectedDisplaySize actual=$actualDisplaySize"
        }
        Wait-WithPowerGate -Seconds 3 -Stage 'launcher ready' -RequireProcess

        $launcherPng = Join-Path $script:ResolvedEvidenceDir '00-launcher.png'
        $launcherSmall = Join-Path $script:ResolvedEvidenceDir '00-launcher-small.jpg'
        Capture-DeviceScreenshot -Destination $launcherPng
        Compress-EvidenceScreenshot -Source $launcherPng -Destination $launcherSmall
        Invoke-FrameGate -Image $launcherSmall -Mode 'launcher' `
            -EvidenceLog (Join-Path $script:ResolvedEvidenceDir 'frame-gates.jsonl')

        $runStage = 'launcher_start_button'
        Write-RunStage $runStage
        $remoteLauncherUi = "/sdcard/hleig-launcher-$([guid]::NewGuid().ToString('N')).xml"
        try {
            Invoke-Adb -Arguments @('shell', 'uiautomator', 'dump', $remoteLauncherUi) |
                Out-Null
            $launcherUiXml = (
                Invoke-Adb -Arguments @('exec-out', 'cat', $remoteLauncherUi)
            ) -join "`n"
            Set-Content -LiteralPath (Join-Path $script:ResolvedEvidenceDir 'launcher-ui.xml') `
                -Value $launcherUiXml -Encoding utf8
            $launcherTap = Get-LauncherStartTapPoint $launcherUiXml
        } finally {
            Invoke-Adb -Arguments @('shell', 'rm', '-f', $remoteLauncherUi) |
                Out-Null
        }
        $runStage = 'tap_launcher_start'
        Write-RunStage $runStage
        Invoke-Adb -Arguments @(
            'shell', 'input', 'tap',
            [string]$launcherTap.X,
            [string]$launcherTap.Y
        ) | Out-Null

        $runStage = 'wait_for_title'
        Write-RunStage $runStage
        Wait-ForLeaderboardTitle | Out-Null

        $runStage = 'autosave_prompt'
        Write-RunStage $runStage
        Invoke-LeaderboardAutosavePrompt

        $runStage = 'main_menu'
        Write-RunStage $runStage
        Send-DebugInput -Key 'A' -HoldMs $InputHoldMs
        Select-LeaderboardItem -Screen 'main-menu' -Name '03-leaderboards-selected' `
            -Index 1 -TimeoutSeconds ([Math]::Max(60, $AutosaveWaitSeconds))

        $runStage = 'leaderboard_categories'
        Write-RunStage $runStage
        Send-DebugInput -Key 'A' -HoldMs $InputHoldMs
        if ($CaptureCategory) {
            Select-LeaderboardItem -Screen 'categories' -Name '04-category-selected' `
                -Index $script:CategoryRows[$CaptureCategory] -TimeoutSeconds ([Math]::Max(60, $LeaderboardTransitionSeconds))
            $runStage = 'category_capture'
            Invoke-LeaderboardCategoryCapture
        } else {
            Select-LeaderboardItem -Screen 'categories' -Name '04-trace-route-selected' `
                -Index 1 -TimeoutSeconds ([Math]::Max(60, $LeaderboardTransitionSeconds))

            $runStage = 'trace_route_table'
            Write-RunStage $runStage
            Send-DebugInput -Key 'A' -HoldMs $InputHoldMs
            Wait-ForLeaderboardScreen -Screen 'trace-route-table' -Name '05-trace-route-table' `
                -TimeoutSeconds ([Math]::Max(60, $TraceRouteTransitionSeconds)) -RetryPreviousInput | Out-Null

            $runStage = 'leaderboard_log_evidence'
            Write-RunStage $runStage
            $logDeadline = (Get-Date).AddSeconds($LogWaitSeconds)
            do {
                $logLines = @(Get-LeaderboardLogLines)
                $logValidation = Test-LeaderboardAcceptanceLog -Lines $logLines
                if ($logValidation.ok) {
                    break
                }
                Wait-WithPowerGate -Seconds 2 -Stage 'leaderboard log evidence' -RequireProcess -ObserveFrames
            } while ((Get-Date) -lt $logDeadline)

            $logLines = @(Get-LeaderboardLogLines)
            $logPath = Join-Path $script:ResolvedEvidenceDir 'leaderboard-private.logcat.txt'
            Set-Content -LiteralPath $logPath -Value $logLines -Encoding utf8
            $logValidation = Test-LeaderboardAcceptanceLog -Lines $logLines
            if (-not $logValidation.ok) {
                throw "Automated acceptance failed: $($logValidation.failures -join ', ')"
            }
            $runStage = 'table_frame_evidence'
            Write-RunStage $runStage
            Wait-WithPowerGate -Seconds $PostLogSettleSeconds -Stage 'table settle' -RequireProcess -ObserveFrames
            $visualValidation = Capture-VerifiedLeaderboardFrames
        }

        Stop-AppAndTurnScreenOff
        $runStage = 'xam_profile_evidence'
        Write-RunStage $runStage
        $localXamFiles = @(Copy-XamObserveCaptureToEvidence)
        $xamLines = @(
            foreach ($localXamFile in $localXamFiles) {
                Get-Content -LiteralPath $localXamFile
            }
        )
        if ($localXamFiles.Count -eq 0) {
            $xamLines = @()
        }
        $xamValidation = Test-XamObserveCapture -Lines $xamLines

        $validationFailures = [System.Collections.Generic.List[string]]::new()
        if ($logValidation) {
            foreach ($failure in @($logValidation.failures)) {
                $validationFailures.Add($failure)
            }
        }
        foreach ($failure in @($xamValidation.failures)) {
            $validationFailures.Add($failure)
        }
        if ($validationFailures.Count -ne 0) {
            throw "Automated acceptance failed: $($validationFailures -join ', ')"
        }
    } catch {
        $runFailure = $_
    } finally {
        try {
            $cleanup = Invoke-AcceptanceCleanup `
                -SaveBefore $initialSaveHashes `
                -BaselineApk $resolvedBaselineApk `
                -HostMovieState $hostMovieState
            Write-RunStage 'cleanup_finished'
        } finally {
            if ($CaptureCategory -or $EnableHostMovieForRun) {
                try {
                    $logFile = if ($CaptureCategory) { 'leaderboard-category.logcat.txt' } else { 'leaderboard-private.logcat.txt' }
                    $categoryLogPath = Join-Path $script:ResolvedEvidenceDir $logFile
                    $allLogs = @(Get-LeaderboardLogLines)
                    Set-Content -LiteralPath $categoryLogPath -Value $allLogs -Encoding utf8
                    if ($EnableHostMovieForRun) {
                        $movieLogs = @($allLogs | Where-Object { $_ -match '\sHLEIG-HOSTMOVIE:\s' })
                        Set-Content -LiteralPath (Join-Path $script:ResolvedEvidenceDir 'host-movie.logcat.txt') `
                            -Value $movieLogs -Encoding utf8
                    }
                } catch {
                    if ($runFailure) {
                        Write-Warning "Run log collection failed: $($_.Exception.Message)"
                    } else {
                        $runFailure = $_
                    }
                }
            }
        }
    }

    $cleanupFailures = @($cleanup.failures)
    if ($cleanupFailures.Count -ne 0) {
        $failureRecord = [ordered]@{
            success = $false
            stage = $runStage
            primary_error = if ($runFailure) { $runFailure.Exception.Message } else { $null }
            cleanup_failures = $cleanupFailures
            log_validation = $logValidation
            profile_validation = $xamValidation
        }
        $failureRecord | ConvertTo-Json -Depth 10 |
            Set-Content -LiteralPath (Join-Path $script:ResolvedEvidenceDir 'failure.json') -Encoding utf8
        throw "Cleanup failed: $($cleanupFailures -join ', ')"
    }
    if ($runFailure) {
        $failureRecord = [ordered]@{
            success = $false
            stage = $runStage
            primary_error = $runFailure.Exception.Message
            log_validation = $logValidation
            profile_validation = $xamValidation
            cleanup = $cleanup
        }
        $failureRecord | ConvertTo-Json -Depth 10 |
            Set-Content -LiteralPath (Join-Path $script:ResolvedEvidenceDir 'failure.json') -Encoding utf8
        throw $runFailure
    }

    if ($CaptureCategory) {
        $capture = [ordered]@{
            status = 'captured_pending_verification'
            category = $CaptureCategory
            selected_index = $script:CategoryRows[$CaptureCategory]
            device = $DeviceSerial
            test_apk_sha256 = $TestApkSha256
            candidate_response = 0
            time_override = 0
            log = $categoryLogPath
            screenshots = @(
                (Join-Path $script:ResolvedEvidenceDir '04-category-selected-small.jpg'),
                (Join-Path $script:ResolvedEvidenceDir '05-category-by-rank-small.jpg'),
                (Join-Path $script:ResolvedEvidenceDir '07-category-by-xuid-small.jpg')
            )
            xam_capture_files = $localXamFiles
            profile_validation = $xamValidation
            manual_visual_review_required = $true
            cleanup = $cleanup
        }
        $capture | ConvertTo-Json -Depth 10 |
            Set-Content -LiteralPath (Join-Path $script:ResolvedEvidenceDir 'category-capture.json') -Encoding utf8
        return [pscustomobject]$capture
    }

    $acceptance = [ordered]@{
        success = $true
        automated_checks_passed = $true
        manual_visual_review_required = $true
        status = 'automated_pass_manual_visual_review_required'
        device = $DeviceSerial
        initial_power = $initialPower
        test_apk = $resolvedTestApk
        test_apk_sha256 = $TestApkSha256
        baseline_apk = $resolvedBaselineApk
        baseline_apk_sha256 = $BaselineApkSha256
        log_validation = $logValidation
        profile_validation = $xamValidation
        visual_validation = $visualValidation
        xam_capture_files = $localXamFiles
        screenshots = @(
            (Join-Path $script:ResolvedEvidenceDir 'trace-route-table-1.png'),
            (Join-Path $script:ResolvedEvidenceDir 'trace-route-table-1-small.jpg'),
            (Join-Path $script:ResolvedEvidenceDir 'trace-route-table-2.png'),
            (Join-Path $script:ResolvedEvidenceDir 'trace-route-table-2-small.jpg')
        )
        expected_visible_times = @('00:00:01.000', '00:01:00.000')
        cleanup = $cleanup
    }
    $acceptance | ConvertTo-Json -Depth 10 |
        Set-Content -LiteralPath (Join-Path $script:ResolvedEvidenceDir 'acceptance.json') -Encoding utf8

    Write-Host 'AUTOMATED PASS: logs, frame gates, XAM profile gate, APK restore, and cleanup passed.'
    Write-Host 'MANUAL REVIEW REQUIRED: inspect trace-route-table-2-small.jpg for 00:00:01.000 and 00:01:00.000.'
    Write-Host "Evidence: $script:ResolvedEvidenceDir"
    return [pscustomobject]@{
        success = $true
        automated_checks_passed = $true
        manual_visual_review_required = $true
        status = 'automated_pass_manual_visual_review_required'
        evidence_dir = $script:ResolvedEvidenceDir
        acceptance_manifest = Join-Path $script:ResolvedEvidenceDir 'acceptance.json'
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    Invoke-LeaderboardPrivateAcceptance
}
