[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'run-android-leaderboard-private.ps1') -LeaderboardLab
. (Join-Path $PSScriptRoot 'run-android-leaderboard-cold-read.ps1')

$checks = 0
function Assert-ColdReadCheck {
    param([bool]$Condition, [string]$Label)
    if (-not $Condition) { throw $Label }
    $script:checks++
}

# This fixture is for offline parser tests only. The device entry takes a verified file and digest.
function New-ColdReadFixture {
    param([uint32]$View)
    $file = New-TemporaryFile
    $name = [Text.Encoding]::Unicode.GetBytes('Offline fixture')
    $writer = [IO.BinaryWriter]::new([IO.File]::OpenWrite($file.FullName))
    try {
        $writer.Write([Text.Encoding]::ASCII.GetBytes('HLBM0002'))
        foreach ($word in ([uint32[]]@(2, 32, 0x58410A7B, 1, 0, 0, (64 + $name.Length), $View, 0, 2))) {
            $writer.Write($word)
        }
        $writer.Write([Convert]::ToUInt64('B13EBABEBABEBABE', 16))
        $writer.Write([int64]-7688)
        $writer.Write([uint64]133000000000000000)
        $writer.Write([uint32]0)
        $writer.Write([uint32]($name.Length / 2))
        $writer.Write([byte[]]::new(16))
        $writer.Write($name)
    } finally { $writer.Dispose() }
    return $file
}

$fixture = New-ColdReadFixture 13
$hardwareFixture = New-ColdReadFixture 15
$hardware = Get-ColdReadChallenge HardwareCrack
try {
    $digest = (Get-FileHash -LiteralPath $fixture.FullName -Algorithm SHA256).Hash
    $score = Get-ColdReadScoreFromFile -Path $fixture.FullName -Sha256 $digest
    Assert-ColdReadCheck ($score.challenge -ceq 'TraceRoute' -and $score.view -eq 13) 'Trace Route is the default challenge'
    Assert-ColdReadCheck ($score.rating_bits -ceq 'FFFFFFFFFFFFE1F8') 'rating must come from exact file bytes'
    Assert-ColdReadCheck ($score.ticks -eq 7687) 'time ticks must be the complement of the low rating word'
    try {
        Invoke-LeaderboardLabColdRead -ConfirmDeviceExclusive -ConfirmActiveMonitor -DeviceSerial 'offline-fixture' `
            -ExpectedInstalledApkSha256 ('B' * 64) -ExpectedStatsSha256 ('C' * 64) `
            -VerifiedStatsPath $fixture.FullName -EvidenceDir (Split-Path $fixture.FullName -Parent)
        throw 'A mismatched file hash must fail before device lookup'
    } catch {
        Assert-ColdReadCheck ($_.Exception.Message -match 'Verified post-write file.*SHA-256') 'verified fixture digest preflight'
    }
    $hardwareHash = (Get-FileHash -LiteralPath $hardwareFixture.FullName -Algorithm SHA256).Hash
    $hardwareScore = Get-ColdReadScoreFromFile -Path $hardwareFixture.FullName -Sha256 $hardwareHash -Board $hardware
    Assert-ColdReadCheck ($hardwareScore.view -eq 15 -and $hardwareScore.spec_address -ceq '820DADF8') 'Hardware Crack view and spec'
    try {
        Invoke-LeaderboardLabColdRead -ConfirmDeviceExclusive -ConfirmActiveMonitor -DeviceSerial 'offline-fixture' `
            -ExpectedInstalledApkSha256 ('B' * 64) -ExpectedStatsSha256 $digest -VerifiedStatsPath $fixture.FullName `
            -EvidenceDir (Split-Path $fixture.FullName -Parent) -Challenge HardwareCrack
        throw 'Wrong-view fixture must fail before device lookup'
    } catch {
        Assert-ColdReadCheck ($_.Exception.Message -match 'exactly one Hardware Crack 1') 'reject Trace Route file for Hardware Crack'
    }
} finally { Remove-Item -LiteralPath $fixture.FullName, $hardwareFixture.FullName }

$remote = "/data/user/0/$script:PackageName/$script:SeedRelativePath"
$gamePid = '1775'
$runId = 'offline-fixture-only'
$prefix = '11-21 17:00:00.100 1775 917 I '
$marker = '11-21 17:00:00.000 50 50 I HLEIG-LB-CAPTURE: '

function New-FixtureQuery {
    param([string]$Query, [object]$FixtureScore = $score)
    $byRank = $Query -eq 'ByRank'
    $wrapper = if ($byRank) { 'sub_8214CBE8' } else { 'sub_8214CC48' }
    $mode = [int]$byRank
    $pivot = if ($byRank) { '0000000000000001' } else { $FixtureScore.xuid }
    $parameter = if ($byRank) { 'rank=1' } else { "pivot=$pivot" }
    @(
        "${marker}category=$($FixtureScore.challenge) query=$Query phase=begin"
        "${prefix}HLEIG-LB-REQ: event=$wrapper-entry $parameter spec=$($FixtureScore.spec_address)"
        "${prefix}HLEIG-LB-PROVIDER: event=create by_rank=$mode pivot=$pivot rows=10 store=1"
        "${prefix}HLEIG-LB-PROVIDER: event=size by_rank=$mode view=$($FixtureScore.view) requested_columns=0 required=72"
        "${prefix}HLEIG-LB-REQ: event=$wrapper-return r3=00000000"
        "${prefix}HLEIG-SAVE-TRACE: event=leaderboard_enumerate status=000003E5 view_count=1 view_id=$($FixtureScore.view) total_rows=1 returned_rows=1 first_xuid=$($FixtureScore.xuid) rank=1 column_count=0"
        "${prefix}HLEIG-LB-REQ: event=sub_824B77D0-return xuid=$($FixtureScore.xuid) rank=1 rating_bits=$($FixtureScore.rating_bits)"
        "${prefix}HLEIG-LB-REQ: event=sub_8248E740-return rank=1 time_ticks=$($FixtureScore.ticks)"
        "${prefix}HLEIG-LB-REQ: event=sub_8243DC10-entry input=12340000 ticks=$($FixtureScore.ticks) effective_ticks=$($FixtureScore.ticks) clock=60 clock_read=1 tick_override=0 tick_override_result=not_requested"
        "${prefix}HLEIG-LB-REQ: event=sub_8243DC10-return input=12340000 ticks=$($FixtureScore.ticks) effective_ticks=$($FixtureScore.ticks)"
        "${marker}category=$($FixtureScore.challenge) query=$Query phase=end"
    )
}

$allLines = @(New-FixtureQuery ByRank) + @(
    "${marker}event=cold_read_run run_id=$runId phase=begin"
    "${prefix}HLEIG-LB-PROVIDER: event=store_read xuid=$($score.xuid) bytes=$($score.bytes) path=$remote"
) + @(New-FixtureQuery ByRank) + @(New-FixtureQuery ByXuid)
$lines = @(Select-ColdReadRunLog -Lines $allLines -RunId $runId)
$proofArgs = @{ GamePid = $gamePid; Score = $score; RemoteStatsPath = $remote }
$rank = Get-ColdReadQueryProof -Lines $lines -Query ByRank @proofArgs
$xuid = Get-ColdReadQueryProof -Lines $lines -Query ByXuid @proofArgs
Assert-ColdReadCheck ($rank -and $xuid -and $rank.rating_bits -ceq $xuid.rating_bits) 'both scoped raw rating chains required'
Assert-ColdReadCheck ($rank.expected_time_label -ceq '00:00:01.000' -and $rank.expected_time_label -ceq $xuid.expected_time_label) 'normal formatter truncates fractional milliseconds'
Assert-ColdReadCheck ($rank.trace.Count -eq 9 -and $rank.tid -eq '917') 'retain same-thread projection and formatter chain'
Assert-ColdReadCheck (@(Select-ColdReadRunLog -Lines $allLines -RunId 'unseen').Count -eq 0) 'ignore all log lines when outer run marker absent'
Assert-ColdReadCheck (-not (Get-ColdReadQueryProof -Lines $allLines -Query ByRank @proofArgs)) 'reject stale duplicate stage markers'
foreach ($replacement in @(
    @(' 1775 917 ', ' 2775 917 '),
    @('by_rank=1 view=13', 'by_rank=1 view=14'),
    @('tick_override=0', 'tick_override=1'),
    @('rating_bits=FFFFFFFFFFFFE1F8', 'rating_bits=FFFFFFFFFFFFE1F7'),
    @('effective_ticks=7687', 'effective_ticks=7688'),
    @(' 1775 917 I HLEIG-SAVE-TRACE:', ' 1775 999 I HLEIG-SAVE-TRACE:'),
    @("path=$remote", 'path=/wrong-package/files/stats.bin'),
    @('event=store_read', 'event=store_missing')
)) {
    $changed = @($lines | ForEach-Object { $_.Replace($replacement[0], $replacement[1]) })
    Assert-ColdReadCheck (-not (Get-ColdReadQueryProof -Lines $changed -Query ByRank @proofArgs)) "reject $($replacement[1])"
}
$withCandidate = @($lines) + "${prefix}HLEIG-LB-REQ: event=candidate_response view=13 mode=2"
Assert-ColdReadCheck (-not (Get-ColdReadQueryProof -Lines $withCandidate -Query ByRank @proofArgs)) 'reject candidate substitution even outside query window'
$withWrite = @($lines) + "${prefix}HLEIG-LB-PROVIDER: event=native_stats_write status=committed"
Assert-ColdReadCheck (-not (Get-ColdReadQueryProof -Lines $withWrite -Query ByRank @proofArgs)) 'reject title writes in a cold-read run'
$notClosed = @($lines | Where-Object { $_ -notmatch 'query=ByRank phase=end' })
Assert-ColdReadCheck (-not (Get-ColdReadQueryProof -Lines $notClosed -Query ByRank @proofArgs)) 'reject proof window still open'
Assert-ColdReadCheck ([bool](Get-ColdReadQueryProof -Lines $notClosed -Query ByRank @proofArgs -AllowOpenWindow)) 'poll can inspect open window'

$hardwareLines = @(
    "${prefix}HLEIG-LB-PROVIDER: event=store_read xuid=$($hardwareScore.xuid) bytes=$($hardwareScore.bytes) path=$remote"
) + @(New-FixtureQuery ByRank $hardwareScore) + @(New-FixtureQuery ByXuid $hardwareScore)
$hardwareArgs = @{ GamePid = $gamePid; Score = $hardwareScore; RemoteStatsPath = $remote }
$hardwareRank = Get-ColdReadQueryProof -Lines $hardwareLines -Query ByRank @hardwareArgs
$hardwareXuid = Get-ColdReadQueryProof -Lines $hardwareLines -Query ByXuid @hardwareArgs
Assert-ColdReadCheck ($hardwareRank.view -eq 15 -and $hardwareXuid.view -eq 15 -and
    $hardwareRank.expected_time_label -ceq $hardwareXuid.expected_time_label) 'Hardware Crack exact-view cold pair'
$wrongSpec = @($hardwareLines | ForEach-Object { $_.Replace('spec=820DADF8', 'spec=820DACE8') })
Assert-ColdReadCheck (-not (Get-ColdReadQueryProof -Lines $wrongSpec -Query ByRank @hardwareArgs)) 'reject wrong template'
$wrongView = @($hardwareLines | ForEach-Object { $_.Replace('view_id=15', 'view_id=13') })
Assert-ColdReadCheck (-not (Get-ColdReadQueryProof -Lines $wrongView -Query ByXuid @hardwareArgs)) 'reject wrong result view'
Assert-ColdReadCheck (-not (Get-ColdReadQueryProof -Lines $hardwareLines -Query ByRank @proofArgs)) 'reject other challenge markers'

$hardwareReference = Join-Path $script:RepoRoot $hardware.reference
$hardwareImage = Join-Path (Split-Path $hardwareReference -Parent) '07-category-by-xuid-small.jpg'
$checker = Join-Path $script:RepoRoot 'tools/check_leaderboard_screen.py'
$result = & python $checker $hardware.screen $hardwareImage $hardwareReference | ConvertFrom-Json
Assert-ColdReadCheck ($LASTEXITCODE -eq 0 -and $result.ok) 'retained Hardware Crack ByXuid passes exact board anchors'
Write-Output "$checks offline cold-read checks passed"
