param(
    [Parameter(Mandatory)]
    [string]$Evidence,
    [Parameter(Mandatory)]
    [string]$TestApk,
    [string]$BaselineApk = 'C:\Users\somjs\Documents\ChatGPT\HLEIG\artifacts\hleig-xbox360-save-trace-20261119\device-cold-run-74-cropped-board-layer\HLEIG-Xbox360-cropped-board-layer.apk',
    [string]$ObserverScript = 'C:\Users\somjs\Documents\ChatGPT\HLEIG\artifacts\hleig-xbox360-save-trace-20261119\device-cold-run-88-rectangle-coverage\observe-resolve-lifetime.ps1',
    [string]$RouteReferences = 'C:\Users\somjs\Documents\ChatGPT\HLEIG\artifacts\hleig-xbox360-save-trace-20261119\device-cold-run-40-board-scissor-cull',
    [string]$TitlePromptReference = 'C:\Users\somjs\Documents\ChatGPT\HLEIG\artifacts\hleig-xbox360-save-trace-20261119\device-cold-run-3\title-state.jpg',
    [string[]]$SkipConfirmationReferences = @(
        'C:\Users\somjs\Documents\ChatGPT\HLEIG\artifacts\hleig-xbox360-save-trace-20261119\device-cold-run-40-board-scissor-cull\Comic1_3-skip-confirmation.jpg',
        'C:\Users\somjs\Documents\ChatGPT\HLEIG\artifacts\hleig-xbox360-save-trace-20261119\device-cold-run-40-board-scissor-cull\HCManual1-skip-confirmation.jpg'
    ),
    [int]$MaxSeconds = 440,
    [switch]$CaptureDrawFrames,
    [switch]$ExerciseHardwareCrackCursor,
    [switch]$ShowHardwareCrackOverlay,
    [switch]$CollectRenderTiming,
    [switch]$CaptureGpuTimestamps,
    [switch]$CaptureResolveCoverage,
    [string]$CompareRenderSetting,
    [switch]$RequireBoardResolveParity,
    [switch]$CompareTransferSpirv,
    [string[]]$HardwareCrackActionSequence,
    [int]$HardwareCrackActionSettleSeconds = 3,
    [int]$PostActionSettleSeconds = 0,
    [int]$CompareWindowSeconds = 15
)

$ErrorActionPreference = 'Stop'
$adb = 'D:/AndroidSdkHLEIG/platform-tools/adb.exe'
$serial = 'dc6ffe9'
$package = 'com.hleig.xbox360'
$save = 'files/user/B13EBABEBABEBABE/58410A7B/00000001/SaveGame/vt3_save.bin'
$header = 'files/user/B13EBABEBABEBABE/58410A7B/Headers/00000001/SaveGame.header'

$evidenceDir = [IO.Path]::GetFullPath($Evidence)
$testPath = (Resolve-Path -LiteralPath $TestApk).Path
$baselinePath = (Resolve-Path -LiteralPath $BaselineApk).Path
$observerPath = (Resolve-Path -LiteralPath $ObserverScript).Path
$routePath = (Resolve-Path -LiteralPath $RouteReferences).Path
$titlePath = (Resolve-Path -LiteralPath $TitlePromptReference).Path
$skipPaths = @($SkipConfirmationReferences | ForEach-Object { (Resolve-Path -LiteralPath $_).Path })
New-Item -ItemType Directory -Path $evidenceDir -Force | Out-Null

function Read-Saves {
    $hashes = & $adb -s $serial shell run-as $package sha256sum $save $header
    if ($LASTEXITCODE -or @($hashes).Count -ne 2) {
        throw 'Unable to verify the existing save'
    }
    return $hashes
}

function Installed-Hash {
    $pathLine = (& $adb -s $serial shell pm path $package) | Select-Object -First 1
    if (!$pathLine) {
        throw "Package $package is not installed"
    }
    $path = $pathLine.Substring(8).Trim()
    return ((& $adb -s $serial shell sha256sum $path) -split '\s+')[0]
}

$baselineHash = (Get-FileHash -LiteralPath $baselinePath -Algorithm SHA256).Hash
$testHash = (Get-FileHash -LiteralPath $testPath -Algorithm SHA256).Hash
if ((Installed-Hash) -ne $baselineHash) {
    throw 'Installed APK does not match the declared baseline'
}
$before = Read-Saves
$before | Set-Content "$evidenceDir/save-before.txt"

[ordered]@{
    test_apk = $testPath
    test_sha256 = $testHash
    baseline_apk = $baselinePath
    baseline_sha256 = $baselineHash
    observer = $observerPath
    route_references = $routePath
    max_seconds = $MaxSeconds
    compare_render_setting = $CompareRenderSetting
    compare_window_seconds = $CompareWindowSeconds
} | ConvertTo-Json -Depth 4 | Set-Content "$evidenceDir/run-manifest.json" -Encoding utf8

$observerParams = @{
    Evidence = $evidenceDir
    MaxSeconds = $MaxSeconds
    StartFromVerifiedLauncher = $true
    ObserveHardwareCrack = $true
    HideHardwareCrackOverlay = !$ShowHardwareCrackOverlay
    RouteReferences = $routePath
    TitlePromptReference = $titlePath
    SkipConfirmationReferences = $skipPaths
    CompareWindowSeconds = $CompareWindowSeconds
}
if ($CaptureDrawFrames) { $observerParams.CaptureDrawFrames = $true }
if ($ExerciseHardwareCrackCursor) { $observerParams.ExerciseHardwareCrackCursor = $true }
if ($CollectRenderTiming) { $observerParams.CollectRenderTiming = $true }
if ($CaptureGpuTimestamps) { $observerParams.CaptureGpuTimestamps = $true }
if ($CaptureResolveCoverage) { $observerParams.CaptureResolveCoverage = $true }
if ($CompareRenderSetting) { $observerParams.CompareRenderSetting = $CompareRenderSetting }
if ($RequireBoardResolveParity) { $observerParams.RequireBoardResolveParity = $true }
if ($CompareTransferSpirv) { $observerParams.CompareTransferSpirv = $true }
if ($HardwareCrackActionSequence) {
    $observerParams.HardwareCrackActionSequence = $HardwareCrackActionSequence
    $observerParams.HardwareCrackActionSettleSeconds = $HardwareCrackActionSettleSeconds
    $observerParams.PostActionSettleSeconds = $PostActionSettleSeconds
}

$logger = $null
try {
    & $adb -s $serial install -r --no-incremental $testPath |
        Tee-Object "$evidenceDir/install.log"
    if ($LASTEXITCODE -or (Installed-Hash) -ne $testHash) {
        throw 'Test APK install unverified'
    }
    $logger = Start-Process $adb -WindowStyle Hidden -PassThru `
        -RedirectStandardOutput "$evidenceDir/monotonic-timing.logcat.txt" `
        -RedirectStandardError "$evidenceDir/timing-stderr.txt" `
        -ArgumentList @(
            '-s', $serial, 'logcat', '-T', '1', '-v', 'monotonic', '-v', 'usec', '-s',
            'HLEIG-GUEST:I', 'HLEIG-HOSTSCENE:I', 'HLEIG-PHASE:I',
            'HLEIG-GPU-TIME:I', 'HLEIG-XAM-INPUT:I'
        )
    & $observerPath @observerParams
} finally {
    & $adb -s $serial shell am force-stop $package | Out-Null
    & $adb -s $serial shell input keyevent 223 | Out-Null
    if ($logger -and !$logger.HasExited) {
        $logger.Kill()
        $logger.WaitForExit()
    }
    & $adb -s $serial install -r --no-incremental $baselinePath |
        Tee-Object "$evidenceDir/restore-apk.log"
    if ($LASTEXITCODE -or (Installed-Hash) -ne $baselineHash) {
        throw 'Baseline restore unverified'
    }
    $after = Read-Saves
    $after | Set-Content "$evidenceDir/save-after.txt"
    if (Compare-Object $before $after) {
        throw 'Save modified'
    }
    $display = (& $adb -s $serial shell dumpsys display) -join [Environment]::NewLine
    $gamePid = (& $adb -s $serial shell pidof $package) -join ''
    if ($gamePid -or $display -notmatch '(?m)^\s*mScreenState=OFF\s*$') {
        throw 'Power state unverified'
    }
    'Baseline APK and save hashes match; app stopped; mScreenState=OFF.' |
        Tee-Object "$evidenceDir/cleanup.txt"
}
