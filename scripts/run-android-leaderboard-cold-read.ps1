[CmdletBinding()]
param(
    [string]$DeviceSerial = 'dc6ffe9',
    [string]$AdbPath = '',
    [string]$EvidenceDir = '',
    [string]$ExpectedInstalledApkSha256 = '',
    [string]$ExpectedStatsSha256 = '',
    [string]$VerifiedStatsPath = '',
    [ValidateSet('TraceRoute', 'HardwareCrack')] [string]$Challenge = 'TraceRoute',
    [int]$StartupWaitSeconds = 200,
    [int]$TitleWaitSeconds = 180,
    [switch]$ConfirmDeviceExclusive,
    [switch]$ConfirmActiveMonitor
)

function Get-ColdReadChallenge {
    param([ValidateSet('TraceRoute', 'HardwareCrack')] [string]$Name = 'TraceRoute')

    if ($Name -eq 'HardwareCrack') {
        return [pscustomobject]@{
            category = 'HardwareCrack'
            board = 'Hardware Crack 1 (Act 1, Hack 3)'
            screen = 'hardware-crack-first-board'
            spec_address = '820DADF8'
            view = 15
            reference = 'artifacts/leaderboard-category-capture-20261121/hardware-crack-153418/06-category-notice-dismissed-small.jpg'
        }
    }
    return [pscustomobject]@{
        category = 'TraceRoute'
        board = 'Trace Route 1 (Act 1, Hack 1)'
        screen = 'trace-route-first-board'
        spec_address = '820DACE8'
        view = 13
        reference = $null
    }
}

function Get-ColdReadScoreFromFile {
    param([string]$Path, [string]$Sha256, [object]$Board = (Get-ColdReadChallenge))

    $resolved = (Resolve-Path -LiteralPath $Path).Path
    $validator = Join-Path $PSScriptRoot '../private-server/tools/validate_provider_store.py'
    $content = & python $validator --input $resolved --view-id ((13..64) -join ',') --allow-v2 --json
    if ($LASTEXITCODE -ne 0 -or -not $content) {
        throw 'The expected score file failed local provider validation'
    }
    $records = ($content -join "`n") | ConvertFrom-Json
    Assert-Sha256Equal -Expected $Sha256 -Actual $records.sha256 -Label 'Verified post-write file'
    if (-not $records.ok -or -not $records.PSObject.Properties['store_version'] -or
        $records.store_version -ne 2 -or $records.xuid -cne 'B13EBABEBABEBABE') {
        throw 'The expected score file is not a rated local HLBM0002 store'
    }
    $rows = @($records.rated_rows | Where-Object { $_.view_id -eq $Board.view })
    if ($rows.Count -ne 1 -or $rows[0].rating_bits -cnotmatch '^0x[0-9A-F]{16}$') {
        throw "The verified store must contain exactly one $($Board.board) rating"
    }
    $rating = $rows[0].rating_bits.Substring(2)
    $lowWord = [Convert]::ToUInt64($rating, 16) -band [uint64]4294967295
    $ticks = [uint32]([uint64]4294967295 - $lowWord)
    if ($ticks -eq [uint32]::MaxValue) {
        throw 'The verified rating projects to the title time sentinel'
    }
    return [pscustomobject]@{
        path = $resolved
        sha256 = $records.sha256
        bytes = $records.size
        xuid = $records.xuid
        challenge = $Board.category
        view = $Board.view
        spec_address = $Board.spec_address
        rating_bits = $rating
        ticks = $ticks
    }
}

function Select-ColdReadRunLog {
    param([AllowEmptyCollection()] [string[]]$Lines, [string]$RunId)
    $marker = " HLEIG-LB-CAPTURE: event=cold_read_run run_id=$RunId phase=begin"
    $started = $false
    foreach ($line in $Lines) {
        if ($line.EndsWith($marker, [StringComparison]::Ordinal)) { $started = $true }
        if ($started) { $line }
    }
}

function Get-ColdReadQueryProof {
    param(
        [AllowEmptyCollection()] [string[]]$Lines,
        [ValidateSet('ByRank', 'ByXuid')] [string]$Query,
        [ValidatePattern('^\d+$')] [string]$GamePid,
        [object]$Score,
        [string]$RemoteStatsPath,
        [switch]$AllowOpenWindow
    )

    $wrapper = if ($Query -eq 'ByRank') { 'sub_8214CBE8' } else { 'sub_8214CC48' }
    $mode = if ($Query -eq 'ByRank') { '1' } else { '0' }
    $pivot = if ($Query -eq 'ByRank') { '0000000000000001' } else { $Score.xuid }
    $marker = " HLEIG-LB-CAPTURE: category=$($Score.challenge) query=$Query phase="
    $eventPattern = "\s$GamePid\s+(?<thread>\d+)\s+I (?<tag>HLEIG-LB-REQ|HLEIG-LB-PROVIDER|HLEIG-SAVE-TRACE):\s+event=(?<event>[\w-]+)\b"
    $inWindow = $false
    $closed = $false
    $threadStates = @{}
    $storeReadLine = $null
    $proof = $null
    foreach ($line in $Lines) {
        if ($line.EndsWith("${marker}begin", [StringComparison]::Ordinal)) {
            if ($inWindow -or $closed) { return $null }
            $inWindow = $true
            continue
        }
        if ($line.EndsWith("${marker}end", [StringComparison]::Ordinal)) {
            if (-not $inWindow) { return $null }
            $inWindow = $false
            $closed = $true
            continue
        }
        if ($line -notmatch $eventPattern) { continue }
        $thread = $Matches.thread
        $event = "$($Matches.tag)/$($Matches.event)"
        if ($event -in 'HLEIG-LB-REQ/candidate_response', 'HLEIG-LB-PROVIDER/native_stats_write') {
            return $null
        }
        if ($event -eq 'HLEIG-LB-REQ/sub_8243DC10-entry' -and
            (Get-KeyValue $line 'tick_override') -eq '1') { return $null }

        if (-not $closed -and $event -eq 'HLEIG-LB-PROVIDER/store_read' -and
            (Get-KeyValue $line 'xuid') -ceq $Score.xuid -and
            (Get-KeyValue $line 'path') -ceq $RemoteStatsPath -and
            (Get-KeyValue $line 'bytes') -ceq [string]$Score.bytes) {
            $storeReadLine = $line
        }
        if (-not $inWindow -or $proof) { continue }
        if ($event -match '^HLEIG-LB-REQ/sub_8214(CBE8|CC48)-entry$') {
            $threadStates.Remove($thread)
            if ($event -eq "HLEIG-LB-REQ/$wrapper-entry" -and
                (Get-KeyValue $line 'spec') -ceq $Score.spec_address -and
                (($mode -eq '1' -and (Get-KeyValue $line 'rank') -eq '1') -or
                 ($mode -eq '0' -and (Get-KeyValue $line 'pivot') -ceq $pivot))) {
                $threadStates[$thread] = @{
                    stage = 'create'
                    lines = [Collections.Generic.List[string]]::new()
                }
                $threadStates[$thread].lines.Add($line)
            }
            continue
        }
        if (-not $threadStates.ContainsKey($thread)) { continue }
        $state = $threadStates[$thread]
        switch ("$($state.stage):$event") {
            'create:HLEIG-LB-PROVIDER/create' {
                if ((Get-KeyValue $line 'by_rank') -eq $mode -and
                    (Get-KeyValue $line 'pivot') -ceq $pivot -and (Get-KeyValue $line 'store') -eq '1') {
                    $state.stage = 'size'
                    $state.lines.Add($line)
                }
            }
            'size:HLEIG-LB-PROVIDER/size' {
                if ((Get-KeyValue $line 'by_rank') -eq $mode -and
                    (Get-KeyValue $line 'view') -eq [string]$Score.view -and
                    (Get-KeyValue $line 'requested_columns') -eq '0' -and
                    (Get-KeyValue $line 'required') -match '^\d+$' -and
                    [int](Get-KeyValue $line 'required') -ge 72) {
                    $state.stage = 'return'
                    $state.lines.Add($line)
                }
            }
            "return:HLEIG-LB-REQ/$wrapper-return" {
                if ((Get-KeyValue $line 'r3') -ceq '00000000') {
                    $state.stage = 'enumerate'
                    $state.lines.Add($line)
                }
            }
            'enumerate:HLEIG-SAVE-TRACE/leaderboard_enumerate' {
                $total = Get-KeyValue $line 'total_rows'
                $count = Get-KeyValue $line 'returned_rows'
                if ((Get-KeyValue $line 'status') -ceq '000003E5' -and
                    (Get-KeyValue $line 'view_count') -eq '1' -and
                    (Get-KeyValue $line 'view_id') -eq [string]$Score.view -and
                    (Get-KeyValue $line 'first_xuid') -ceq $Score.xuid -and
                    (Get-KeyValue $line 'rank') -eq '1' -and
                    (Get-KeyValue $line 'column_count') -eq '0' -and
                    $total -match '^[1-9]\d*$' -and $count -match '^[1-9]\d*$' -and
                    [uint32]$count -le [uint32]$total -and ($mode -eq '1' -or $count -eq '1')) {
                    $state.stage = 'row'
                    $state.rank = 1
                    $state.total_rows = [uint32]$total
                    $state.lines.Add($line)
                }
            }
            'row:HLEIG-LB-REQ/sub_824B77D0-return' {
                if ((Get-KeyValue $line 'xuid') -ceq $Score.xuid -and
                    (Get-KeyValue $line 'rank') -eq [string]$state.rank -and
                    (Get-KeyValue $line 'rating_bits') -ceq $Score.rating_bits) {
                    $state.stage = 'format'
                    $state.lines.Add($line)
                }
            }
            'format:HLEIG-LB-REQ/sub_8248E740-return' {
                if ((Get-KeyValue $line 'rank') -eq [string]$state.rank -and
                    (Get-KeyValue $line 'time_ticks') -eq [string]$Score.ticks) {
                    $state.lines.Add($line)
                }
            }
            'format:HLEIG-LB-REQ/sub_8243DC10-entry' {
                $clock = Get-KeyValue $line 'clock'
                if ((Get-KeyValue $line 'ticks') -eq [string]$Score.ticks -and
                    (Get-KeyValue $line 'effective_ticks') -eq [string]$Score.ticks -and
                    (Get-KeyValue $line 'clock_read') -eq '1' -and $clock -match '^[1-9]\d*$' -and
                    (Get-KeyValue $line 'tick_override') -eq '0' -and
                    (Get-KeyValue $line 'tick_override_result') -ceq 'not_requested') {
                    $state.stage = 'format-return'
                    $state.input = Get-KeyValue $line 'input'
                    $state.clock = [uint32]$clock
                    $state.lines.Add($line)
                }
            }
            'format-return:HLEIG-LB-REQ/sub_8243DC10-return' {
                if ($state.input -and (Get-KeyValue $line 'input') -ceq $state.input -and
                    (Get-KeyValue $line 'ticks') -eq [string]$Score.ticks -and
                    (Get-KeyValue $line 'effective_ticks') -eq [string]$Score.ticks) {
                    $state.lines.Add($line)
                    $ms = [Math]::Floor([double]$Score.ticks * 1000.0 / (128.0 * $state.clock))
                    $proof = [pscustomobject]@{
                        query = $Query
                        pid = $GamePid
                        tid = $thread
                        view = $Score.view
                        xuid = $Score.xuid
                        rank = $state.rank
                        total_rows = $state.total_rows
                        rating_bits = $Score.rating_bits
                        ticks = $Score.ticks
                        clock = $state.clock
                        expected_time_label = Format-LeaderboardMilliseconds $ms
                        store_read = $storeReadLine
                        trace = $state.lines.ToArray()
                    }
                }
            }
        }
    }
    if (($closed -or ($AllowOpenWindow -and $inWindow)) -and $proof -and $proof.store_read) {
        return $proof
    }
}

function Wait-ForColdReadQuery {
    param([string]$RunId, [string]$Query, [string]$GamePid, [object]$Score, [string]$Screen, [string]$FrameName)

    $deadline = (Get-Date).AddSeconds($LogWaitSeconds)
    $remote = "/data/user/0/$script:PackageName/$script:SeedRelativePath"
    do {
        if ((Get-PidOutput) -cne $GamePid) { throw 'The cold lab process changed during the query' }
        $remaining = [int][Math]::Max(1, [Math]::Ceiling(($deadline - (Get-Date)).TotalSeconds))
        Wait-ForLeaderboardScreen -Screen $Screen -Name $FrameName `
            -TimeoutSeconds $remaining -RejectNotice | Out-Null
        $lines = @(Select-ColdReadRunLog -Lines @(Get-LeaderboardLogLines) -RunId $RunId)
        $proof = Get-ColdReadQueryProof -Lines $lines -Query $Query -GamePid $GamePid `
            -Score $Score -RemoteStatsPath $remote -AllowOpenWindow
        if ($proof) {
            Wait-ForLeaderboardScreen -Screen $Screen -Name $FrameName `
                -TimeoutSeconds 15 -RejectNotice | Out-Null
            if ((Get-PidOutput) -cne $GamePid) { throw 'The cold lab process changed before the evidence frame' }
            Write-CategoryCaptureMarker -Category $Score.challenge -Query $Query -Phase end
            return
        }
        Wait-WithPowerGate -Seconds 2 -Stage "cold $Query trace" -RequireProcess -ObserveFrames
    } while ((Get-Date) -lt $deadline)
    throw "No complete normal $($Score.challenge) view $($Score.view) $Query chain was observed in the cold lab process"
}

function Invoke-LeaderboardLabColdRead {
    [CmdletBinding()]
    param(
        [string]$DeviceSerial = 'dc6ffe9',
        [string]$AdbPath = '',
        [ValidateNotNullOrEmpty()] [string]$EvidenceDir,
        [ValidatePattern('^[0-9a-fA-F]{64}$')] [string]$ExpectedInstalledApkSha256,
        [ValidatePattern('^[0-9a-fA-F]{64}$')] [string]$ExpectedStatsSha256,
        [ValidateNotNullOrEmpty()] [string]$VerifiedStatsPath,
        [ValidateSet('TraceRoute', 'HardwareCrack')] [string]$Challenge = 'TraceRoute',
        [int]$StartupWaitSeconds = 200,
        [int]$TitleWaitSeconds = 180,
        [switch]$ConfirmDeviceExclusive,
        [switch]$ConfirmActiveMonitor
    )

    if (-not $ConfirmDeviceExclusive -or -not $ConfirmActiveMonitor) {
        throw 'Cold reading requires an active monitor and exclusive device access'
    }
    if (-not $ExpectedInstalledApkSha256 -or -not $ExpectedStatsSha256 -or
        -not $VerifiedStatsPath -or -not $EvidenceDir -or -not $DeviceSerial) {
        throw 'Provide the exact APK hash, post-write stats hash, verified stats file, evidence directory and device serial'
    }
    . (Join-Path $PSScriptRoot 'run-android-leaderboard-private.ps1') -LeaderboardLab `
        -DeviceSerial $DeviceSerial -AdbPath $AdbPath -EvidenceDir $EvidenceDir -ConfirmDeviceExclusive `
        -StartupWaitSeconds $StartupWaitSeconds -TitleWaitSeconds $TitleWaitSeconds
    $board = Get-ColdReadChallenge $Challenge
    $score = Get-ColdReadScoreFromFile -Path $VerifiedStatsPath -Sha256 $ExpectedStatsSha256 -Board $board
    $categoryIndex = $script:CategoryRows[$board.category]
    if ($board.reference) {
        $script:NavigationReferences[$board.screen] = Join-Path $script:RepoRoot $board.reference
    }
    $null = Resolve-Path -LiteralPath (Get-LeaderboardScreenReference -Screen $board.screen)
    $script:MenuTransitions[$board.screen] = @{ from = 'categories'; key = 'A'; index = $categoryIndex }
    & python -c 'import PIL, numpy'
    if ($LASTEXITCODE -ne 0) { throw 'Frame-gate Python dependencies are unavailable' }
    Import-Module (Join-Path $PSScriptRoot 'android-xam-observe-helpers.psm1') -Force
    $script:AdbExecutable = Resolve-AdbExecutable -AdbPath $AdbPath
    $script:ResolvedEvidenceDir = [IO.Path]::GetFullPath($EvidenceDir)
    if (Test-Path -LiteralPath $script:ResolvedEvidenceDir) {
        if (@(Get-ChildItem -LiteralPath $script:ResolvedEvidenceDir -Force).Count -ne 0) {
            throw 'Cold-read evidence directory must be empty'
        }
    } else {
        New-Item -ItemType Directory -Path $script:ResolvedEvidenceDir | Out-Null
    }
    Assert-PowerSafe | Out-Null
    $initialPid = Get-PidOutput
    if ($initialPid) { throw 'Cold reading requires a stopped lab package' }
    $properties = Get-LeaderboardTestPropertyState
    foreach ($name in 'debug.hleig.leaderboard_candidate_response', 'debug.hleig.leaderboard_time_override') {
        if ($properties[$name] -cne '0') { throw "$name must be zero" }
    }
    foreach ($name in 'debug.hleig.leaderboard_trace', 'debug.hleig.save_trace', 'debug.hleig.xam_observe',
        'debug.hleig.xam_profile_online') {
        if ($properties[$name] -cne '1') { throw "$name must be enabled by the caller" }
    }
    $apkHash = Get-InstalledApkSha256
    Assert-Sha256Equal -Expected $ExpectedInstalledApkSha256 -Actual $apkHash -Label 'Installed lab APK'
    $before = Get-RemoteSha256 $script:SeedRelativePath
    Assert-Sha256Equal -Expected $ExpectedStatsSha256 -Actual $before -Label 'Cold pre-launch stats.bin'
    if (Get-PidOutput) { throw 'The lab started during preflight' }

    $runId = [Guid]::NewGuid().ToString('N')
    $gamePid = $null
    $report = [ordered]@{
        ok = $false
        package = $script:PackageName
        challenge = $board.category
        board = $board.board
        installed_apk_sha256 = $apkHash
        run_id = $runId
        pid_before_launch = $initialPid
        score_artifact = $score
        stats_sha256_before = $before
        properties = $properties
    }
    $errors = [Collections.Generic.List[string]]::new()
    try {
        Invoke-Adb -Arguments @('shell', 'log', '-t', 'HLEIG-LB-CAPTURE',
            'event=cold_read_run', "run_id=$runId", 'phase=begin') | Out-Null
        Write-RunStage 'cold_read_launcher'
        Invoke-Adb -Arguments @('shell', 'input', 'keyevent', '224') | Out-Null
        Invoke-Adb -Arguments @('shell', 'wm', 'dismiss-keyguard') | Out-Null
        Invoke-Adb -Arguments @('shell', 'am', 'start', '-W', '-n', $script:LauncherActivity) | Out-Null
        Wait-ForLauncherForeground
        $display = Get-DisplaySize
        if (-not (Test-DisplaySizeAccepted $ExpectedDisplaySize $display)) { throw "Unexpected display size $display" }
        $launcher = Join-Path $script:ResolvedEvidenceDir '00-cold-launcher.png'
        $launcherSmall = Join-Path $script:ResolvedEvidenceDir '00-cold-launcher-small.jpg'
        Capture-DeviceScreenshot -Destination $launcher
        Compress-EvidenceScreenshot -Source $launcher -Destination $launcherSmall
        Invoke-FrameGate -Image $launcherSmall -Mode launcher `
            -EvidenceLog (Join-Path $script:ResolvedEvidenceDir 'frame-gates.jsonl')
        $uiXml = Get-LauncherUiXml
        Set-Content -LiteralPath (Join-Path $script:ResolvedEvidenceDir 'launcher-ui.xml') -Value $uiXml -Encoding utf8
        $tap = Get-LabLauncherReadyTapPoint -UiXml $uiXml
        Assert-PowerSafe | Out-Null
        Invoke-Adb -Arguments @('shell', 'input', 'tap', [string]$tap.X, [string]$tap.Y) | Out-Null
        Wait-ForLeaderboardTitle | Out-Null
        $gamePid = Get-PidOutput
        if ($gamePid -notmatch '^\d+$') { throw 'Expected one newly started lab PID' }
        $report.game_pid = $gamePid
        Invoke-LeaderboardAutosavePrompt
        Send-DebugInput -Key A
        Select-LeaderboardItem -Screen 'main-menu' -Name '03-cold-leaderboards-selected' -Index 1 -TimeoutSeconds 60
        Send-DebugInput -Key A
        Select-LeaderboardItem -Screen 'categories' -Name '04-cold-category-selected' `
            -Index $categoryIndex -TimeoutSeconds 60

        Write-RunStage 'cold_board_by_rank'
        Write-CategoryCaptureMarker -Category $board.category -Query ByRank -Phase begin
        Send-DebugInput -Key A
        Wait-ForLeaderboardScreen -Screen $board.screen -Name '05-cold-table-entry' `
            -TimeoutSeconds ([Math]::Max(60, $TraceRouteTransitionSeconds)) -RetryPreviousInput -RejectNotice | Out-Null
        Wait-ForColdReadQuery -RunId $runId -Query ByRank -GamePid $gamePid -Score $score `
            -Screen $board.screen -FrameName '05-cold-by-rank'
        if ((Get-PidOutput) -cne $gamePid) { throw 'Lab PID changed before the scoped X input' }
        Assert-PowerSafe | Out-Null
        Write-RunStage 'cold_board_by_xuid'
        Write-CategoryCaptureMarker -Category $board.category -Query ByXuid -Phase begin
        Send-DebugInput -Key X
        Wait-ForColdReadQuery -RunId $runId -Query ByXuid -GamePid $gamePid -Score $score `
            -Screen $board.screen -FrameName '06-cold-by-xuid'
        if ((Get-PidOutput) -cne $gamePid) { throw 'Lab PID changed before the final cold screenshot' }
    } catch {
        $errors.Add($_.Exception.Message)
    } finally {
        try {
            Stop-AppAndTurnScreenOff
            $report.pid_after_stop = Get-PidOutput
            $deadline = (Get-Date).AddSeconds(10)
            do {
                $report.screen_asleep = (Get-WakefulnessOutput) -match 'mWakefulness=Asleep'
                if (-not $report.screen_asleep) { Start-Sleep -Milliseconds 300 }
            } until ($report.screen_asleep -or (Get-Date) -ge $deadline)
            if ($report.pid_after_stop -or -not $report.screen_asleep) { throw 'Lab stop or screen-off was not verified' }
        } catch { $errors.Add($_.Exception.Message) }
        try {
            $report.stats_sha256_after = Get-RemoteSha256 $script:SeedRelativePath
            Assert-Sha256Equal -Expected $before -Actual $report.stats_sha256_after -Label 'Cold post-stop stats.bin'
            $report.properties_after = Get-LeaderboardTestPropertyState
            foreach ($name in 'debug.hleig.leaderboard_candidate_response', 'debug.hleig.leaderboard_time_override') {
                if ($report.properties_after[$name] -cne '0') { throw "$name changed during cold reading" }
            }
        } catch { $errors.Add($_.Exception.Message) }
        try {
            $lines = @(Select-ColdReadRunLog -Lines @(Get-LeaderboardLogLines) -RunId $runId)
            Write-Utf8NoBomLines -Path (Join-Path $script:ResolvedEvidenceDir 'cold-read.logcat.txt') -Lines $lines
            if ($gamePid) {
                $remote = "/data/user/0/$script:PackageName/$script:SeedRelativePath"
                $rank = Get-ColdReadQueryProof -Lines $lines -Query ByRank -GamePid $gamePid -Score $score -RemoteStatsPath $remote
                $byXuid = Get-ColdReadQueryProof -Lines $lines -Query ByXuid -GamePid $gamePid -Score $score -RemoteStatsPath $remote
                if (-not $rank -or -not $byXuid -or $rank.rank -ne $byXuid.rank -or
                    $rank.total_rows -ne $byXuid.total_rows -or $rank.clock -ne $byXuid.clock -or
                    $rank.expected_time_label -cne $byXuid.expected_time_label) {
                    throw 'The complete ByRank and ByXuid records did not agree'
                }
                $report.by_rank = $rank
                $report.by_xuid = $byXuid
                foreach ($frame in '05-cold-by-rank', '06-cold-by-xuid') {
                    $path = Join-Path $script:ResolvedEvidenceDir "$frame.png"
                    $report["${frame}_sha256"] = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
                }
            }
        } catch { $errors.Add($_.Exception.Message) }
        $report.failures = $errors.ToArray()
        $report.ok = $errors.Count -eq 0
        $report | ConvertTo-Json -Depth 7 |
            Set-Content -LiteralPath (Join-Path $script:ResolvedEvidenceDir 'cold-read.json') -Encoding utf8
    }
    if (-not $report.ok) { throw ($errors.ToArray() -join ' | ') }
    return [pscustomobject]$report
}

if ($MyInvocation.InvocationName -ne '.') {
    Invoke-LeaderboardLabColdRead @PSBoundParameters
}
