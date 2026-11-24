param(
    [string]$Serial = "dc6ffe9",
    [int]$StartupDelaySeconds = 90,
    [int]$SampleSeconds = 10,
    [string]$OutputRoot = "analysis"
)

$ErrorActionPreference = "Stop"
$samplePath = "/data/local/tmp/hleig_movie.perf.data"
$reportPath = Join-Path $OutputRoot "android_movie_simpleperf_20261117.txt"
$dataPath = Join-Path $OutputRoot "android_movie_simpleperf_20261117.perf.data"
$started = $false

function Invoke-Adb([string[]]$Arguments) {
    & adb -s $Serial @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "adb failed: $($Arguments -join ' ')"
    }
}

New-Item -ItemType Directory -Force $OutputRoot | Out-Null
try {
    Invoke-Adb @("shell", "input", "keyevent", "224")
    Invoke-Adb @("shell", "wm", "dismiss-keyguard")
    Invoke-Adb @("shell", "am", "start", "-n", "com.hleig.xbox360/.DeadSpaceIgnitionActivity")
    $started = $true

    $elapsed = 0
    while ($elapsed -lt $StartupDelaySeconds) {
        Start-Sleep -Seconds 30
        $elapsed += 30
        $batteryLine = (& adb -s $Serial shell dumpsys battery | Select-String "level:").Line
        $level = [int](($batteryLine -replace "\D", ""))
        Write-Output "startup_elapsed=$elapsed battery=$level"
        if ($level -le 7) {
            throw "battery safety abort at $level%"
        }
    }

    $pidText = (& adb -s $Serial shell pidof com.hleig.xbox360).Trim()
    if (-not $pidText) {
        throw "com.hleig.xbox360 is not running"
    }
    $record = "simpleperf record -p $pidText -f 100 --call-graph dwarf --duration $SampleSeconds -o $samplePath"
    & adb -s $Serial shell su -c $record
    if ($LASTEXITCODE -ne 0) {
        throw "simpleperf record failed"
    }
    Invoke-Adb @("pull", $samplePath, $dataPath)
    $report = & adb -s $Serial shell su -c "simpleperf report -i $samplePath --sort symbol"
    $report | Set-Content -Encoding utf8 $reportPath
    Write-Output "pid=$pidText"
    Write-Output "report=$reportPath"
    Write-Output "data=$dataPath"
} finally {
    if ($started) {
        & adb -s $Serial shell am force-stop com.hleig.xbox360 | Out-Null
    }
    & adb -s $Serial shell input keyevent 223 | Out-Null
    & adb -s $Serial shell su -c "rm -f $samplePath" 2>$null | Out-Null
}
