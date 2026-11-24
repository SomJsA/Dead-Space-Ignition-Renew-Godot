[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$script:checks = 0
function Assert-Equal {
    param($Expected, $Actual, [string]$Label)
    $script:checks++
    if ($Expected -ne $Actual) {
        throw "${Label}: expected '$Expected', got '$Actual'"
    }
}

function Assert-SequenceEqual {
    param([string[]]$Expected, [string[]]$Actual, [string]$Label)
    $script:checks++
    if (($Expected -join '|') -ne ($Actual -join '|')) {
        throw "${Label}: expected '$($Expected -join '|')', got '$($Actual -join '|')'"
    }
}

function Assert-True {
    param([bool]$Condition, [string]$Label)
    $script:checks++
    if (-not $Condition) {
        throw "${Label}: condition was false"
    }
}

function Assert-Throws {
    param([scriptblock]$Action, [string]$Pattern, [string]$Label)
    $script:checks++
    try {
        & $Action
    } catch {
        if ($_.Exception.Message -notmatch $Pattern) {
            throw "${Label}: exception did not match '$Pattern': $($_.Exception.Message)"
        }
        return
    }
    throw "${Label}: expected an exception"
}

$scriptPath = Join-Path $PSScriptRoot 'run-android-leaderboard-private.ps1'
$tokens = $null
$parseErrors = $null
[void][System.Management.Automation.Language.Parser]::ParseFile(
    $scriptPath,
    [ref]$tokens,
    [ref]$parseErrors
)
Assert-Equal 0 @($parseErrors).Count 'script parses'

. $scriptPath

Assert-Throws { Invoke-LeaderboardPrivateAcceptance } 'Refusing to touch the device' `
    'device access requires explicit confirmation'

Assert-Equal 64 $TestApkSha256.Length 'test APK hash length'
Assert-Equal 'CDA60FCED97DD8A6DCFACFED925887B78FB0614833B13DC8BAE33F0D7977AC47' `
    $TestApkSha256.ToUpperInvariant() 'test APK hash'
Assert-Equal '2879A9AD7FFA97072BCB3BCED5E7B0AC3EAA62A6D7CDA5F3F6704587FAA26587' `
    $BaselineApkSha256.ToUpperInvariant() 'baseline APK hash'
Assert-Equal 'CDA60FCED97DD8A6DCFACFED925887B78FB0614833B13DC8BAE33F0D7977AC47' `
    (Get-FileHash -Algorithm SHA256 -LiteralPath $TestApkPath).Hash `
    'test APK artifact hash'
Assert-Equal '2879A9AD7FFA97072BCB3BCED5E7B0AC3EAA62A6D7CDA5F3F6704587FAA26587' `
    (Get-FileHash -Algorithm SHA256 -LiteralPath $BaselineApkPath).Hash `
    'baseline APK artifact hash'

Assert-SequenceEqual `
    @('START', 'A', 'DPAD_DOWN', 'A', 'DPAD_DOWN', 'A') `
    @(Get-LeaderboardInputSequence) `
    'verified input sequence'

Assert-Equal '00:00:01.000' (Format-LeaderboardMilliseconds 1000) '1000 ms label'
Assert-Equal '00:01:00.000' (Format-LeaderboardMilliseconds 60000) '60000 ms label'
Assert-Equal 7680 (Get-ExpectedLeaderboardTicks -SourceMilliseconds 1000 -Clock 60) '1000 ms ticks'
Assert-Equal 460800 (Get-ExpectedLeaderboardTicks -SourceMilliseconds 60000 -Clock 60) '60000 ms ticks'
Assert-True (Test-LauncherForegroundOutput @'
  mResumedActivity: ActivityRecord{abc u0 com.hleig.xbox360/.LauncherActivity t1}
'@) 'legacy resumed activity accepted'
Assert-True (Test-LauncherForegroundOutput @'
  topResumedActivity=ActivityRecord{abc u0 com.hleig.xbox360/.LauncherActivity t1}
'@) 'top resumed activity accepted'
Assert-True (-not (Test-LauncherForegroundOutput @'
  topResumedActivity=ActivityRecord{abc u0 com.android.launcher/.Launcher t1}
'@)) 'other launcher rejected'
Assert-True (Test-DisplaySizeAccepted '1920x1200' '1920x1200') `
    'landscape display size accepted'
Assert-True (Test-DisplaySizeAccepted '1920x1200' '1200x1920') `
    'rotated display size accepted'
Assert-True (-not (Test-DisplaySizeAccepted '1920x1200' '1280x720')) `
    'unrelated display size rejected'
$launcherUiXml = @'
<hierarchy>
  <node class="android.widget.Button" text="Repair" clickable="true" enabled="true" bounds="[20,400][300,470]" />
  <node class="android.widget.Button" text="Start Game" clickable="true" enabled="true" bounds="[936,307][1839,398]" />
</hierarchy>
'@
$launcherTap = Get-LauncherStartTapPoint $launcherUiXml
Assert-Equal 1388 $launcherTap.X 'launcher start tap x'
Assert-Equal 352 $launcherTap.Y 'launcher start tap y'
Assert-Throws {
    Get-LauncherStartTapPoint '<hierarchy />'
} 'Start Game button' 'missing launcher button rejected'
Assert-Throws {
    Get-LauncherStartTapPoint @'
<hierarchy>
  <node class="android.widget.Button" text="Start Game" clickable="false" enabled="true" bounds="[936,307][1839,398]" />
</hierarchy>
'@
} 'Start Game button' 'disabled launcher button rejected'

$goodLog = @(
    '11-21 11:51:42.869 I/HLEIG-LB-PROVIDER(23554): event=create by_rank=1 pivot=0000000000000001 rows=10 store=1'
    '11-21 11:51:42.869 I/HLEIG-LB-PROVIDER(23554): event=size by_rank=1 view=13 requested_columns=0 required=8'
    '11-21 11:51:42.869 I/HLEIG-LB-REQ(23554): event=candidate_response buffer=BBA46F48 view=13 mode=2 rows=2 bytes=216'
    '11-21 11:51:42.885 I/HLEIG-SAVE-TRACE(23554): event=leaderboard_enumerate status=000003E5 buffer=BBA46F48 length=2664 view_count=1 views_ptr=BBA46F50 view_id=13 total_rows=2 returned_rows=2 rows_ptr=BBA46F60 first_xuid=B13EBABEBABEBABE rank=1 gamertag=Local User column_count=2'
    '11-21 11:51:43.636 I/HLEIG-LB-REQ(23554): event=sub_8243DC10-entry ticks=4294967295 effective_ticks=7680 clock=60 clock_read=1 tick_override=1 source_ms=1000.000000'
    '11-21 11:51:43.636 I/HLEIG-LB-REQ(23554): event=sub_8243DC10-entry ticks=4294967295 effective_ticks=460800 clock=60 clock_read=1 tick_override=1 source_ms=60000.000000'
)
$validation = Test-LeaderboardAcceptanceLog -Lines $goodLog
Assert-Equal $true $validation.ok 'complete log accepted'
Assert-Equal 1 $validation.candidate_response_lines 'candidate response count'
Assert-Equal 1 $validation.enumerate_lines 'two-row enumerate count'
Assert-Equal 2 @($validation.time_rows).Count 'time row count'
Assert-Equal 7680 @($validation.time_rows)[0].effective_ticks 'first tick row'
Assert-Equal 460800 @($validation.time_rows)[1].effective_ticks 'second tick row'

$evidenceLog = Join-Path $script:RepoRoot `
    'artifacts/leaderboard-provider-formatter-20261121/device-run-v20/two-row-ticks.logcat.txt'
$validation = Test-LeaderboardAcceptanceLog -Lines @(Get-Content -LiteralPath $evidenceLog)
Assert-Equal $true $validation.ok 'recorded two-row evidence accepted'
Assert-Equal 2 @($validation.time_rows).Count 'recorded evidence time rows'

$missingCandidate = @($goodLog | Where-Object { $_ -notmatch 'candidate_response' })
$validation = Test-LeaderboardAcceptanceLog -Lines $missingCandidate
Assert-Equal $false $validation.ok 'missing candidate rejected'
Assert-True (@($validation.failures) -contains 'missing_candidate_response:view=13,mode=2,rows=2') `
    'missing candidate failure reported'

$missingTicks = @($goodLog | Where-Object { $_ -notmatch 'effective_ticks=460800' })
$validation = Test-LeaderboardAcceptanceLog -Lines $missingTicks
Assert-Equal $false $validation.ok 'missing second tick row rejected'
Assert-True (@($validation.failures) -contains 'missing_time_mapping:00:01:00.000:460800') `
    'missing second tick row failure reported'

$wrongMode = @($goodLog | ForEach-Object {
    $_ -replace 'mode=2', 'mode=1'
})
$validation = Test-LeaderboardAcceptanceLog -Lines $wrongMode
Assert-Equal $false $validation.ok 'candidate mode 1 rejected'

$badMapping = @($goodLog | ForEach-Object {
    $_ -replace 'effective_ticks=7680', 'effective_ticks=7679'
})
$validation = Test-LeaderboardAcceptanceLog -Lines $badMapping
Assert-Equal $false $validation.ok 'incorrect tick mapping rejected'

$goodXam = @(
    '{"schema_version":1,"event":"profile_gate","gate":"profile_online_signin","source":"XamUserGetSigninState","user_index":0,"argument":0,"native_value":1,"effective_value":2,"subject_xuid":"B13EBABEBABEBABE"}'
)
$validation = Test-XamObserveCapture -Lines $goodXam
Assert-Equal $true $validation.ok 'complete XAM capture accepted'
Assert-Equal 1 $validation.profile_online_signin_events 'XAM profile event count'
Assert-Equal 'profile_gate_only' $validation.scope 'XAM profile-only scope'
Assert-Equal 0 $validation.xam_request_events 'XAM request count stays explicit'
$capturePath = Join-Path ([IO.Path]::GetTempPath()) (
    'hleig-capture-{0}.jsonl' -f [guid]::NewGuid().ToString('N')
)
try {
    Write-Utf8NoBomLines -Path $capturePath -Lines @('{"event":"xam_request"}')
    $captureBytes = [IO.File]::ReadAllBytes($capturePath)
    Assert-True (
        $captureBytes.Length -lt 3 -or
        $captureBytes[0] -ne 0xEF -or
        $captureBytes[1] -ne 0xBB -or
        $captureBytes[2] -ne 0xBF
    ) 'XAM capture has no UTF-8 BOM'
} finally {
    Remove-Item -LiteralPath $capturePath -Force -ErrorAction SilentlyContinue
}

$badXam = @(
    '{"schema_version":1,"event":"profile_gate","gate":"profile_online_signin","native_value":1,"effective_value":1,"subject_xuid":"B13EBABEBABEBABE"}'
)
$validation = Test-XamObserveCapture -Lines $badXam
Assert-Equal $false $validation.ok 'ineffective profile gate rejected'

$goodProperties = @{
    'debug.hleig.leaderboard_trace' = '0'
    'debug.hleig.leaderboard_candidate_response' = '0'
    'debug.hleig.leaderboard_time_override' = '0'
    'debug.hleig.save_trace' = '0'
    'debug.hleig.xam_observe' = '0'
    'debug.hleig.xam_observe_output' = ''
    'debug.hleig.xam_profile_online' = '0'
}
$cleanupFailures = @(
    Get-LeaderboardCleanupFailures `
        -Properties $goodProperties `
        -PidOutput '' `
        -PowerOutput 'mWakefulness=Asleep' `
        -SeedExists $false `
        -XamCaptureFiles @() `
        -BaselineVerified $true `
        -SaveVerified $true
)
Assert-Equal 0 $cleanupFailures.Count 'complete cleanup accepted'

$zeroSentinelProperties = $goodProperties.Clone()
$zeroSentinelProperties['debug.hleig.xam_observe_output'] = '0'
$cleanupFailures = @(
    Get-LeaderboardCleanupFailures `
        -Properties $zeroSentinelProperties `
        -PidOutput '' `
        -PowerOutput 'mWakefulness=Asleep' `
        -SeedExists $false `
        -XamCaptureFiles @() `
        -BaselineVerified $true `
        -SaveVerified $true
)
Assert-Equal 0 $cleanupFailures.Count 'zero output sentinel accepted'

$badProperties = $goodProperties.Clone()
$badProperties['debug.hleig.leaderboard_candidate_response'] = '2'
$badProperties['debug.hleig.xam_observe_output'] = '/tmp/capture.jsonl'
$cleanupFailures = @(
    Get-LeaderboardCleanupFailures `
        -Properties $badProperties `
        -PidOutput '123' `
        -PowerOutput 'mWakefulness=Awake' `
        -SeedExists $true `
        -XamCaptureFiles @('cache/xam-observe.jsonl') `
        -BaselineVerified $false `
        -SaveVerified $false
)
foreach ($expected in @(
        'process_running',
        'screen_not_asleep',
        'test_leaderboard_seed_present',
        'xam_observe_capture_present',
        'baseline_sha_not_verified',
        'save_hash_not_verified',
        'property_not_zero:debug.hleig.leaderboard_candidate_response',
        'property_not_cleared:debug.hleig.xam_observe_output')) {
    Assert-True ($cleanupFailures -contains $expected) "cleanup reports $expected"
}

Assert-Equal 'files/user/58410A7B/profile/User/leaderboard/58410A7B/B13EBABEBABEBABE/stats.bin' `
    $SeedRelativePath `
    'test seed path'
Assert-Equal '2' $ExpectedTestProperties['debug.hleig.leaderboard_candidate_response'] `
    'candidate mode property'
Assert-Equal '1' $ExpectedTestProperties['debug.hleig.leaderboard_time_override'] `
    'time override property'
Assert-Equal '1' $ExpectedTestProperties['debug.hleig.xam_observe'] `
    'XAM observe property'
Assert-Equal '1' $ExpectedTestProperties['debug.hleig.xam_profile_online'] `
    'profile online property'
Assert-Equal '1' $ExpectedTestProperties['debug.hleig.save_trace'] `
    'save trace property'

& {
    $script:ResolvedEvidenceDir = $PSScriptRoot
    $retries = [System.Collections.Generic.List[string]]::new()
    $pairFailures = [System.Collections.Generic.Queue[string]]::new()

    function Assert-PowerSafe {}
    function Capture-DeviceScreenshot {}
    function Wait-WithPowerGate {}
    function Compress-EvidenceScreenshot {}
    function Write-RunStage { param($Stage) $retries.Add($Stage) }
    function Test-LeaderboardScreen { [pscustomobject]@{ ok = $true } }
    function Invoke-FrameGate {
        param($Image, $Mode, $EvidenceLog, $Previous)
        if ($Previous -and $pairFailures.Count) {
            throw ($pairFailures.Dequeue())
        }
    }

    $pairFailures.Enqueue('Frame gate failed: temporal_stability=0.25')
    $visual = Capture-VerifiedLeaderboardFrames
    Assert-True $visual.ok 'temporal-only failure can capture a new verified pair'
    Assert-SequenceEqual @('retry_table_frame_pair_after_attempt_1') @($retries.ToArray()) `
        'one retry recorded'
    $retries.Clear()
    $pairFailures.Enqueue('Frame gate failed: content_contrast=0')
    Assert-Throws { Capture-VerifiedLeaderboardFrames } 'content_contrast=0' `
        'structural gate failure stops immediately'
    Assert-Equal 0 $retries.Count 'structural failure never triggers a retry'
}

& {
    . $scriptPath -CaptureCategory hardwarecrack
    $script:ResolvedEvidenceDir = $PSScriptRoot
    Assert-Equal 'HardwareCrack' $CaptureCategory 'category is canonicalized in capture markers'
    Assert-Equal 3 $script:MenuTransitions['ranking-table'].index 'category retry requires the selected row'
    Assert-Equal '0' $ExpectedTestProperties['debug.hleig.leaderboard_candidate_response'] 'capture disables candidate data'
    Assert-Equal '0' $ExpectedTestProperties['debug.hleig.leaderboard_time_override'] 'capture disables tick replacement'
    Assert-Equal '1' $ExpectedTestProperties['debug.hleig.xam_profile_online'] 'capture retains the synthetic profile gate'
    Assert-True ($script:LogcatTags -contains 'HLEIG-LB-CAPTURE:I') 'capture includes input-boundary markers'

    $begin = '11-21 14:50:04.000 101 101 I HLEIG-LB-CAPTURE: category=HardwareCrack query=ByRank phase=begin'
    $end = '11-21 14:50:04.500 101 101 I HLEIG-LB-CAPTURE: category=HardwareCrack query=ByRank phase=end'
    $rank = '11-21 14:50:04.200 11149 18112 I HLEIG-LB-REQ: event=sub_8214CBE8-return r3=00000000'
    $enumerate = '11-21 14:50:04.300 11149 18112 I HLEIG-SAVE-TRACE: event=leaderboard_enumerate status=000003E5'
    $unrelatedThread = $enumerate.Replace('18112', '18113')
    Assert-True (Test-CategoryQueryObserved -Query ByRank -Lines @($begin, $rank, $enumerate)) `
        'native rank result required within the marked window'
    Assert-True (-not (Test-CategoryQueryObserved -Query ByRank -Lines @($rank, $begin, $enumerate))) `
        'wrapper outside the window does not qualify'
    Assert-True (-not (Test-CategoryQueryObserved -Query ByRank -Lines @($begin, $rank, $end, $enumerate))) `
        'enumerate after the window does not qualify'
    Assert-True (-not (Test-CategoryQueryObserved -Query ByRank -Lines @($begin, $rank, $unrelatedThread))) `
        'unrelated enumerate thread does not qualify'
    Assert-True (-not (Test-CategoryQueryObserved -Query ByXuid -Lines @($begin, $rank, $enumerate))) `
        'rank cannot stand in for the XUID query'

    $events = [System.Collections.Generic.List[string]]::new()
    $noticed = [System.Collections.Generic.Queue[bool]]::new()
    function Write-RunStage {}
    function Write-CategoryCaptureMarker {
        param($Query, $Phase)
        $events.Add("$Query/$Phase")
    }
    function Send-DebugInput {
        param($Key, $HoldMs)
        $events.Add($Key)
    }
    function Wait-ForLeaderboardScreen {
        param($Screen, $Name, $TimeoutSeconds, [switch]$RetryPreviousInput, $RequireQuery, [switch]$RejectNotice)
        $events.Add("frame/$Name/$RequireQuery/$($RejectNotice.IsPresent)")
    }
    function Test-LeaderboardScreen {
        [pscustomobject]@{ ok = $noticed.Dequeue() }
    }

    $noticed.Enqueue($true)
    Invoke-LeaderboardCategoryCapture
    Assert-SequenceEqual @(
        'ByRank/begin', 'A', 'frame/05-category-by-rank/ByRank/False', 'ByRank/end',
        'frame/06-category-before-filter//False', 'A', 'frame/06-category-notice-dismissed//True',
        'ByXuid/begin', 'X', 'frame/07-category-by-xuid/ByXuid/False', 'ByXuid/end'
    ) @($events.ToArray()) 'verified notice acknowledged after capturing the default rank frame'

    $events.Clear()
    $noticed.Enqueue($false)
    Invoke-LeaderboardCategoryCapture
    Assert-SequenceEqual @(
        'ByRank/begin', 'A', 'frame/05-category-by-rank/ByRank/False', 'ByRank/end',
        'frame/06-category-before-filter//False', 'ByXuid/begin', 'X',
        'frame/07-category-by-xuid/ByXuid/False', 'ByXuid/end'
    ) @($events.ToArray()) 'open leaderboard never gets an extra confirm input'
}

& {
    . $scriptPath -CaptureCategory Ignition
    Assert-Equal 'ignition-ranking-table' $script:CategoryTableScreen 'Ignition uses the observed four-column layout'
    Assert-Equal 0 $script:MenuTransitions[$script:CategoryTableScreen].index 'Ignition retry requires the first category row'

    $checker = Join-Path $script:RepoRoot 'tools/check_leaderboard_screen.py'
    $ignition = Get-LeaderboardScreenReference -Screen $script:CategoryTableScreen
    $traceRoute = Get-LeaderboardScreenReference -Screen 'trace-route-table'

    $report = python -B $checker $script:CategoryTableScreen $ignition $ignition | ConvertFrom-Json
    Assert-Equal 0 $LASTEXITCODE 'retained Ignition frame passes four-column gate'
    Assert-True $report.ok 'Ignition four-column report'
    $report = python -B $checker $script:CategoryTableScreen $traceRoute $ignition | ConvertFrom-Json
    Assert-Equal 1 $LASTEXITCODE 'Trace Route cannot satisfy the Ignition gate'
    Assert-True (-not $report.ok) 'three-column frame rejected by four-column gate'
}

& {
    . $scriptPath
    Assert-True (-not ($script:LogcatTags -contains 'HLEIG-HOSTMOVIE:I')) 'default log scope unchanged'
    Assert-True (-not $script:ClearedTestProperties.Contains($script:HostMovieProperty)) 'default cleanup leaves host movie untouched'
}

& {
    . $scriptPath -EnableHostMovieForRun
    Import-Module (Join-Path $PSScriptRoot 'android-xam-observe-helpers.psm1') -Force
    $script:ResolvedEvidenceDir = $PSScriptRoot
    $mock = @{
        digest = $script:HostMovieSha256
        property = ''
        ignore_set = $false
        operations = [System.Collections.Generic.List[string]]::new()
    }
    function Invoke-Adb {
        param($Arguments)
        $mock.operations.Add($Arguments -join ' ')
        if ($Arguments[1] -eq 'sha256sum') {
            return "$($mock.digest)  $($Arguments[2])"
        }
        if ($Arguments[1] -eq 'getprop') {
            return $mock.property
        }
        return 'Success'
    }
    function Invoke-AdbShell {
        param($Command)
        $mock.operations.Add($Command)
        if (-not $mock.ignore_set -and $Command -match "setprop debug\.hleig\.host_movie '([01]?)'$") {
            $mock.property = $Matches[1]
        }
    }
    function Stop-AppAndTurnScreenOff {}
    function Get-RemoteXamCaptureFiles {}
    function Remove-RemoteXamCaptureFiles {}
    function Test-RemoteTestSeedPresent { $false }
    function Remove-RemoteTestSeed {}
    function Clear-LeaderboardTestProperties {}
    function Get-LeaderboardTestPropertyState {
        $state = @{}
        foreach ($entry in $script:ClearedTestProperties.GetEnumerator()) {
            $state[$entry.Key] = $entry.Value
        }
        return $state
    }
    function Tee-Object {
        param([Parameter(ValueFromPipeline)]$InputObject, $FilePath)
        process { $InputObject }
    }
    function Get-InstalledApkSha256 { $BaselineApkSha256 }
    function Get-RemoteSaveHashes {
        [ordered]@{ $script:SaveRelativePath = 'save-hash'; $script:HeaderRelativePath = 'header-hash' }
    }
    function Write-SaveHashFile {}
    function Get-PidOutput { '' }
    function Get-WakefulnessOutput { 'mWakefulness=Asleep' }
    function Set-Content {
        param([Parameter(ValueFromPipeline)]$Value, $LiteralPath, $Encoding)
        process {}
    }

    Assert-True ($script:LogcatTags -contains 'HLEIG-HOSTMOVIE:I') 'opt-in includes host movie audit tag'
    $mock.digest = '0' * 64
    Assert-Throws { Get-HostMovieRunState } 'External EaHd.mp4: SHA-256 mismatch' 'mismatched external movie fails closed'
    Assert-SequenceEqual @("shell sha256sum $script:HostMovieExternalPath") @($mock.operations.ToArray()) `
        'hash mismatch does not set or query the property'
    $mock.digest = $script:HostMovieSha256

    foreach ($prior in @('', '0', '1')) {
        $mock.property = $prior
        $state = Get-HostMovieRunState
        Assert-Equal $prior $state.prior_value 'snapshot preserves original property string'
        $mock.property = '1'
        $state.set_attempted = $true
        $cleanup = Invoke-AcceptanceCleanup -SaveBefore (Get-RemoteSaveHashes) `
            -BaselineApk 'mock-baseline.apk' -HostMovieState $state
        Assert-Equal $prior $mock.property 'cleanup restores exact property string'
        Assert-True $cleanup.host_movie.restore_verified 'restoration recorded in cleanup'
        Assert-Equal 0 @($cleanup.failures).Count 'cleanup accepts restored value'
        Assert-True ($mock.operations.Contains("setprop debug.hleig.host_movie '$prior'")) `
            'Android shell receives an explicitly quoted original value'
    }

    $mock.property = '0'
    $state = Get-HostMovieRunState
    $mock.property = '1'
    $mock.ignore_set = $true
    $state.set_attempted = $true
    $cleanup = Invoke-AcceptanceCleanup -SaveBefore (Get-RemoteSaveHashes) `
        -BaselineApk 'mock-baseline.apk' -HostMovieState $state
    Assert-True ($cleanup.failures -contains 'host_movie_prior_value_not_restored') `
        'wrong property readback is a cleanup failure'
}

& {
    . $scriptPath -EnableHostMovieForRun
    $script:ResolvedEvidenceDir = $PSScriptRoot
    $fixture = @{
        observed_screens = [System.Collections.Generic.Queue[string]]::new()
        events = [System.Collections.Generic.List[string]]::new()
        title_timeout = $false
    }
    function Send-DebugInput {
        param($Key, $HoldMs)
        $fixture.events.Add($Key)
    }
    function Wait-ForLeaderboardScreen {
        param($Screen, $Name, $TimeoutSeconds, [switch]$RetryPreviousInput, [switch]$DetectSigninStatusWarning)
        $fixture.events.Add("wait/$Screen/$($DetectSigninStatusWarning.IsPresent)")
        return [pscustomobject]@{ screen = $fixture.observed_screens.Dequeue() }
    }
    function Wait-ForLeaderboardTitle {
        param($TimeoutSeconds, [switch]$AfterSigninStatusWarning)
        $fixture.events.Add("title/$($AfterSigninStatusWarning.IsPresent)")
        if ($fixture.title_timeout) { throw 'recovery title unavailable' }
    }
    function Copy-Item {
        param($LiteralPath, $Destination)
        $fixture.events.Add("retain/$([IO.Path]::GetFileName($Destination))")
    }
    function Write-RunStage {}

    $fixture.observed_screens.Enqueue('autosave')
    Invoke-LeaderboardAutosavePrompt
    Assert-SequenceEqual @('START', 'wait/autosave/True') @($fixture.events.ToArray()) `
        'ordinary HostMovie autosave uses the original input sequence'

    $fixture.events.Clear()
    $fixture.observed_screens.Enqueue('signin-status-warning')
    $fixture.observed_screens.Enqueue('autosave')
    Invoke-LeaderboardAutosavePrompt
    Assert-SequenceEqual @(
        'START', 'wait/autosave/True', 'retain/02-signin-status-warning.png',
        'retain/02-signin-status-warning-small.jpg', 'A', 'title/True',
        'START', 'wait/autosave/True'
    ) @($fixture.events.ToArray()) 'verified warning uses one A then title verification before START'

    $fixture.events.Clear()
    $fixture.observed_screens.Enqueue('signin-status-warning')
    $fixture.observed_screens.Enqueue('signin-status-warning')
    Assert-Throws { Invoke-LeaderboardAutosavePrompt } 'warning repeated' 'second sign-in warning stops the run'
    Assert-Equal 1 @($fixture.events | Where-Object { $_ -eq 'A' }).Count 'second warning receives no A'

    $fixture.events.Clear()
    $fixture.title_timeout = $true
    $fixture.observed_screens.Enqueue('signin-status-warning')
    Assert-Throws { Invoke-LeaderboardAutosavePrompt } 'recovery title unavailable' 'title must be reverified'
    Assert-Equal 1 @($fixture.events | Where-Object { $_ -eq 'START' }).Count 'no retry START before title verification'

    $fixture.events.Clear()
    $EnableHostMovieForRun = $false
    $fixture.observed_screens.Enqueue('signin-status-warning')
    Invoke-LeaderboardAutosavePrompt
    Assert-SequenceEqual @('START', 'wait/autosave/False') @($fixture.events.ToArray()) `
        'default path does not detect or acknowledge sign-in warning'

    $checker = Join-Path $script:RepoRoot 'tools/check_leaderboard_screen.py'
    $warning = Get-LeaderboardScreenReference -Screen 'signin-status-warning'
    $autosave = Get-LeaderboardScreenReference -Screen 'autosave'
    $report = python -B $checker 'signin-status-warning' $warning $warning | ConvertFrom-Json
    Assert-Equal 0 $LASTEXITCODE 'retained sign-in status warning passes the dedicated gate'
    Assert-True $report.ok 'sign-in warning is positively identified'
    $report = python -B $checker 'signin-status-warning' $autosave $warning | ConvertFrom-Json
    Assert-Equal 1 $LASTEXITCODE 'ordinary autosave cannot satisfy the warning gate'
    Assert-True (-not $report.ok) 'ordinary autosave rejected by warning gate'
}

& {
    . $scriptPath -LeaderboardLab -ConfirmDeviceExclusive
    $labPackage = 'com.hleig.xbox360.leaderboardlab'
    $labComponent = "$labPackage/com.hleig.xbox360.LauncherActivity"
    Assert-Equal $labPackage $script:PackageName 'lab targets its separate package'
    Assert-Equal $labComponent $script:LauncherActivity 'lab uses the full launcher class name'
    Assert-Equal 'com.hleig.xbox360.DEBUG_INPUT' $script:DebugInputAction 'lab uses the fixed broadcast action'
    Assert-True (Test-LauncherForegroundOutput "topResumedActivity=ActivityRecord{9c89 u0 $labComponent t5}") `
        'lab resumed launcher is recognized'
    Assert-True (-not (Test-LauncherForegroundOutput 'mResumedActivity: ActivityRecord{9c89 u0 com.hleig.xbox360/.LauncherActivity t5}')) `
        'primary launcher cannot satisfy lab foreground gate'
    Assert-Throws { & $scriptPath -LeaderboardLab } 'requires dot-sourcing' 'lab mode cannot enter primary APK acceptance'
    Assert-Throws { Invoke-LeaderboardLabGameplayHandoff } 'ConfirmActiveMonitor' 'lab handoff requires an explicit active monitor'

    $readyUi = @"
<hierarchy>
<node package="$labPackage" class="android.widget.TextView" text="已就绪"/>
<node package="com.hleig.xbox360" class="android.widget.Button" text="启动游戏" clickable="true" enabled="true" bounds="[0,0][10,10]"/>
<node package="$labPackage" class="android.widget.Button" text="启动游戏" clickable="true" enabled="true" bounds="[80,120][200,160]"/>
</hierarchy>
"@
    $tap = Get-LabLauncherReadyTapPoint -UiXml $readyUi
    Assert-Equal 140 $tap.X 'Chinese Ready launcher selects only the separate app button'
    Assert-Equal 140 $tap.Y 'lab selects the center of that button'
    $englishUi = $readyUi.Replace('已就绪', 'Ready').Replace('启动游戏', 'Start')
    Assert-Equal 140 (Get-LabLauncherReadyTapPoint -UiXml $englishUi).X 'English Ready launcher accepts Start'
    $unreadyUi = $readyUi.Replace('已就绪', '正在安装游戏数据…')
    Assert-Throws { Get-LabLauncherReadyTapPoint -UiXml $unreadyUi } 'does not show Ready' `
        'lab refuses to tap while bundled-data import is in progress'
    $primaryReadyUi = $readyUi.Replace("package=`"$labPackage`" class=`"android.widget.TextView`"", 'package="com.hleig.xbox360" class="android.widget.TextView"')
    Assert-Throws { Get-LabLauncherReadyTapPoint -UiXml $primaryReadyUi } 'does not show Ready' `
        'Ready status from the primary app does not satisfy the lab gate'

    $capture = Join-Path $script:RepoRoot 'artifacts/leaderboard-category-capture-20261121/trace-route-153915'
    $lines = @(Get-Content -LiteralPath (Join-Path $capture 'leaderboard-category.logcat.txt'))
    Assert-True (Test-LabEmptyLeaderboardObservation -GamePid 26017 -Lines $lines) 'retained empty Trace Route ByRank verifies'
    Assert-True (-not (Test-LabEmptyLeaderboardObservation -GamePid 26018 -Lines $lines)) 'different app PID cannot satisfy lab trace gate'
    $openWindow = @($lines | Where-Object { $_ -notmatch 'category=TraceRoute query=ByRank phase=end' })
    Assert-True (-not (Test-LabEmptyLeaderboardObservation -GamePid 26017 -Lines $openWindow)) 'unclosed query window cannot satisfy the lab gate'
    $otherBoard = @($lines -replace 'by_rank=1 view=13 ', 'by_rank=1 view=14 ')
    Assert-True (-not (Test-LabEmptyLeaderboardObservation -GamePid 26017 -Lines $otherBoard)) 'different provider view cannot satisfy the lab gate'
    $nonempty = @($lines -replace 'view_count=0(.*)total_rows=0 returned_rows=0', 'view_count=1$1total_rows=1 returned_rows=1')
    Assert-True (-not (Test-LabEmptyLeaderboardObservation -GamePid 26017 -Lines $nonempty)) 'nonempty enumeration cannot satisfy the lab gate'
    $differentThread = @($lines -replace '26017 30885 I HLEIG-SAVE-TRACE: event=leaderboard_enumerate', '26017 30886 I HLEIG-SAVE-TRACE: event=leaderboard_enumerate')
    Assert-True (-not (Test-LabEmptyLeaderboardObservation -GamePid 26017 -Lines $differentThread)) 'different title thread cannot complete the lab request'

    $checker = Join-Path $script:RepoRoot 'tools/check_leaderboard_screen.py'
    $notice = Get-LeaderboardScreenReference 'trace-route-unranked-notice'
    $board = Get-LeaderboardScreenReference 'trace-route-first-board'
    $report = python -B $checker 'trace-route-unranked-notice' $notice $notice | ConvertFrom-Json
    Assert-Equal 0 $LASTEXITCODE 'retained unranked-friends notice passes the exact board gate'
    Assert-True $report.ok 'retained notice is positively identified'
    $report = python -B $checker 'trace-route-unranked-notice' $board $notice | ConvertFrom-Json
    Assert-Equal 1 $LASTEXITCODE 'dismissed notice cannot be mistaken for an unranked modal'
    $ignition = Join-Path $script:RepoRoot 'artifacts/leaderboard-category-capture-20261121/ignition-150248/05-category-by-rank-small.jpg'
    $report = python -B $checker 'trace-route-first-board' $ignition $board | ConvertFrom-Json
    Assert-Equal 1 $LASTEXITCODE 'Ignition cannot satisfy the exact Trace Route board gate'
    $report = python -B $checker 'trace-route-first-board' $board $board | ConvertFrom-Json
    Assert-Equal 0 $LASTEXITCODE 'Trace Route 1 heading and Start Game cue satisfy the board gate'
    Assert-True $report.ok 'Trace Route 1 board is positively identified'

    $hardwareCapture = Join-Path $script:RepoRoot 'artifacts/leaderboard-category-capture-20261121/hardware-crack-153418'
    $hardwareBoard = Join-Path $hardwareCapture '06-category-notice-dismissed-small.jpg'
    $hardwareNotice = Join-Path $hardwareCapture '06-category-before-filter-small.jpg'
    $hardwarePlayfield = Join-Path $script:RepoRoot 'artifacts/hardware-crack-three-mirror-20261121/cursor-initial.jpg'
    $hardwareLines = @(Get-Content -LiteralPath (Join-Path $hardwareCapture 'leaderboard-category.logcat.txt'))
    $hardwareQuery = @{ Category = 'HardwareCrack'; GamePid = '24091'; SpecAddress = '820DADF8'; ViewId = 15 }
    Assert-True (Test-LabEmptyLeaderboardObservation @hardwareQuery -Lines $hardwareLines) 'retained Hardware Crack ByRank view 15 verifies'
    Assert-True (-not (Test-LabEmptyLeaderboardObservation @hardwareQuery -Lines @($hardwareLines -replace 'spec=820DADF8', 'spec=820DACE8'))) `
        'different board request spec cannot open Hardware Crack'
    Assert-Equal 'category=HardwareCrack query=ByRank phase=begin' `
        (Get-CategoryCaptureMarker -Category HardwareCrack -Query ByRank -Phase begin) 'Hardware Crack marker keeps category identity'
    $report = python -B $checker 'hardware-crack-first-board' $hardwareBoard $hardwareBoard | ConvertFrom-Json
    Assert-True $report.ok 'Hardware Crack 1 exact label and Start Game cue satisfy the page gate'
    $report = python -B $checker 'hardware-crack-first-board' $board $hardwareBoard | ConvertFrom-Json
    Assert-True (-not $report.ok) 'Trace Route cannot satisfy Hardware Crack page gate'
    $report = python -B $checker 'hardware-crack-unranked-notice' $hardwareNotice $hardwareNotice | ConvertFrom-Json
    Assert-True $report.ok 'Hardware Crack unranked-friends notice is recognized'
    $report = python -B $checker 'hardware-crack-unranked-notice' $hardwareBoard $hardwareNotice | ConvertFrom-Json
    Assert-True (-not $report.ok) 'dismissed Hardware Crack notice cannot be mistaken for a modal'

    $firstTransition = Join-Path $script:RepoRoot 'artifacts/leaderboard-genuine-write-20261121/device-trace-route-start/handoff/07-lab-gameplay-viewport-small.jpg'
    $actualPlayfield = Join-Path $script:RepoRoot 'analysis/android_packet_stage_a_presenter_v4_20261119_small.jpg'
    $fixture = [pscustomobject]@{
        Frames = [System.Collections.Generic.Queue[string]]::new()
        Captures = 0
        PowerChecks = 0
        Process = '26017'
    }
    foreach ($frame in @($firstTransition, $board, $actualPlayfield)) {
        $fixture.Frames.Enqueue($frame)
    }
    function Assert-PowerSafe { $fixture.PowerChecks++ }
    function Get-PidOutput { return $fixture.Process }
    function Capture-DeviceScreenshot {
        param($Destination)
        $fixture.Captures++
        Copy-Item -LiteralPath ($fixture.Frames.Dequeue()) -Destination $Destination
    }
    function Compress-EvidenceScreenshot {
        param($Source, $Destination)
        Copy-Item -LiteralPath $Source -Destination $Destination
    }
    function Start-Sleep {}

    $evidence = Join-Path ([IO.Path]::GetTempPath()) ('hleig-lab-test-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $evidence | Out-Null
    try {
        $script:ResolvedEvidenceDir = $evidence
        $viewport = Wait-ForLabGameplayViewport -GamePid '26017' -TimeoutSeconds 10
        $entries = @(Get-Content -LiteralPath (Join-Path $evidence 'lab-gameplay-transition.jsonl') | ConvertFrom-Json)
        Assert-Equal 3 $fixture.Captures 'lab waits through a loading frame and an unchanged leaderboard'
        Assert-Equal 3 $fixture.PowerChecks 'power checked for every monitored screenshot'
        Assert-Equal 3 $entries.Count 'all inspected states reported'
        Assert-SequenceEqual @('content_contrast') @($entries[0].failed_quality_checks) 'first loading sample preserves the measured quality check'
        Assert-True $entries[0].departed_leaderboard 'historical loading frame has left the exact board'
        Assert-True (-not $entries[0].ready) 'natural early transition does not complete handoff'
        Assert-True $entries[1].frame_quality_passed 'unchanged leaderboard satisfies the generic frame gate'
        Assert-True (-not $entries[1].departed_leaderboard) 'unchanged leaderboard is recognized and blocked'
        Assert-True $viewport.playfield_verified 'real playfield satisfies positive scene gate'
        Assert-Equal '07-lab-first-transition-small.jpg' $entries[0].image 'first rejected frame is retained separately'
        Assert-Equal (Get-FileHash -LiteralPath $firstTransition).Hash $entries[0].image_sha256 'first rejected frame has a matching digest'
        Assert-Equal '07-lab-gameplay-viewport-small.jpg' $viewport.image 'canonical handoff viewport has stable name'
        Assert-Equal (Get-FileHash -LiteralPath $actualPlayfield).Hash $viewport.image_sha256 'successful viewport has a matching digest'
        $fixture.Process = '26018'
        Assert-Throws { Wait-ForLabGameplayViewport -GamePid '26017' -TimeoutSeconds 10 } 'process exited or changed' `
            'handoff stops immediately when its lab process changes'
        Assert-Equal 3 $fixture.Captures 'changed PID prevents further frame capture'
        $fixture.Process = '24091'
        $fixture.Frames.Enqueue($hardwareBoard)
        $fixture.Frames.Enqueue($hardwarePlayfield)
        $script:NavigationReferences['hardware-crack-first-board'] = $hardwareBoard
        $script:NavigationReferences['hardware-crack-playfield'] = $hardwarePlayfield
        $viewport = Wait-ForLabGameplayViewport -GamePid '24091' -Challenge HardwareCrack -TimeoutSeconds 10
        Assert-Equal 5 $fixture.Captures 'Hardware Crack handoff waits past its leaderboard'
        Assert-True $viewport.playfield_verified 'retained Hardware Crack playfield has positive frame evidence'
        Assert-Equal (Get-FileHash -LiteralPath $hardwarePlayfield).Hash $viewport.image_sha256 'Hardware Crack handoff publishes the verified puzzle viewport'
    } finally {
        Get-ChildItem -LiteralPath $evidence -File | ForEach-Object { Remove-Item -LiteralPath $_.FullName }
        Remove-Item -LiteralPath $evidence
    }
}

Write-Host "android leaderboard private acceptance checks passed: $script:checks"
