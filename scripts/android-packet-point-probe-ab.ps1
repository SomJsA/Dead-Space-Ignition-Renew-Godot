param(
    [ValidateSet("baseline", "probe", "lease")]
    [string]$Mode = "baseline",
    [string]$Serial = "dc6ffe9",
    [int]$SampleSeconds = 90,
    [string]$EvidencePrefix = "",
    [switch]$DrawIdentity,
    [switch]$AllowUnknownPath
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot
$AnalysisDir = Join-Path $RepoRoot "analysis"
$Adb = "adb"
$Package = "com.hleig.xbox360"
$Property = "debug.hleig.packet_no_output_points"
$PropertyValue = if ($Mode -eq "probe") { "1" } else { "0" }
$ShadowValue = "1"
$DrawLeaseValue = if ($Mode -eq "lease") { "1" } else { "0" }
$UnknownPathValue = if ($AllowUnknownPath) { "1" } else { "0" }
$DrawIdentityValue = if ($DrawIdentity) { "1" } else { "0" }
$Stamp = "20261119"
$Prefix = if ($EvidencePrefix) {
    $EvidencePrefix
} else {
    "android_packet_point_probe_${Mode}_$Stamp"
}
$Screenshot = Join-Path $AnalysisDir "$Prefix.png"
$RemoteScreenshot = "/sdcard/$Prefix.png"
$Logcat = Join-Path $AnalysisDir "$Prefix.logcat.txt"
$PreSampleLog = Join-Path $AnalysisDir "$Prefix.presample.logcat.txt"
$FailureLog = Join-Path $AnalysisDir "$Prefix.scene-failure.logcat.txt"
$Telemetry = Join-Path $AnalysisDir "$Prefix.telemetry.txt"

function Invoke-Adb {
    & $Adb -s $Serial @args
    if ($LASTEXITCODE -ne 0) {
        throw "adb failed: $($args -join ' ')"
    }
}

function Send-Button {
    param([string]$Key, [long]$HoldMs = 2500)
    Invoke-Adb shell am broadcast -a "$Package.DEBUG_INPUT" --es key $Key --el hold_ms $HoldMs | Out-Null
}

function Read-Power {
    $battery = & $Adb -s $Serial shell dumpsys battery
    $levelMatch = [regex]::Match(($battery -join "`n"), "level:\s*(\d+)")
    $temperatureMatch = [regex]::Match(($battery -join "`n"), "temperature:\s*(\d+)")
    if (!$levelMatch.Success -or !$temperatureMatch.Success) {
        throw "Unable to read battery telemetry"
    }
    [pscustomobject]@{
        Level = [int]$levelMatch.Groups[1].Value
        TemperatureDeciC = [int]$temperatureMatch.Groups[1].Value
    }
}

function Assert-PowerSafe {
    param([string]$Stage)
    $power = Read-Power
    if ($power.Level -lt 10 -or $power.TemperatureDeciC -gt 420) {
        Invoke-Adb shell am force-stop $Package
        Invoke-Adb shell input keyevent 223
        throw "Power gate stopped $Mode during $Stage at $($power.Level)%, $($power.TemperatureDeciC / 10.0)C"
    }
    return $power
}

function Wait-ForPublishedPacketShadow {
    param([string]$GamePid, [int]$Attempts = 90)
    for ($attempt = 1; $attempt -le $Attempts; ++$attempt) {
        $log = if ($Mode -eq "lease") {
            & $Adb -s $Serial logcat -d --pid=$GamePid `
                -s HLEIG-DRAWLEASE:I HLEIG-HOSTSCENE:I -v brief
        } else {
            & $Adb -s $Serial logcat -d --pid=$GamePid `
                -s HLEIG-HOSTSCENE:I -v brief
        }
        $readyPattern = if ($Mode -eq "lease") {
            if ($AllowUnknownPath) {
                "Packet shadow published"
            } else {
                "identity=1.*path=.*PacketAttack"
            }
        } else {
            "Packet shadow published"
        }
        if (($log -join "`n") -match $readyPattern) {
            return $true
        }
        if (($attempt % 8) -eq 0) {
            Send-Button A
        }
        if (($attempt % 6) -eq 0) {
            Invoke-Adb shell input swipe 260 1000 650 850 1800 | Out-Null
        }
        Assert-PowerSafe "scene wait" | Out-Null
        Start-Sleep -Seconds 2
    }
    return $false
}

New-Item -ItemType Directory -Path $AnalysisDir -Force | Out-Null
if ($SampleSeconds -lt 5) {
    throw "SampleSeconds must be at least 5"
}

$started = $false
$gamePidBefore = ((& $Adb -s $Serial shell pidof $Package) -join "").Trim()
if ($gamePidBefore) {
    Invoke-Adb shell am force-stop $Package
}

$initialPower = Assert-PowerSafe "preflight"
try {
    Invoke-Adb shell setprop $Property $PropertyValue
    Invoke-Adb shell setprop debug.hleig.packet_shadow $ShadowValue
    Invoke-Adb shell setprop debug.hleig.packet_draw_lease $DrawLeaseValue
    Invoke-Adb shell setprop debug.hleig.packet_draw_lease_unknown_path $UnknownPathValue
    Invoke-Adb shell setprop debug.hleig.draw_identity $DrawIdentityValue
    Invoke-Adb logcat -c
    Invoke-Adb shell input keyevent 224
    Invoke-Adb shell wm dismiss-keyguard
    $gamePid = ""
    Invoke-Adb shell am start -n "$Package/.LauncherActivity" | Out-Null
    Start-Sleep -Seconds 3

    # The launcher's start button is fixed by its two-column 1920x1200 layout.
    Invoke-Adb shell input tap 1400 1070
    $started = $true
    Start-Sleep -Seconds 105

    Send-Button A
    Start-Sleep -Seconds 2
    Send-Button START
    Start-Sleep -Seconds 2
    Send-Button A
    Start-Sleep -Seconds 20
    Send-Button A
    Start-Sleep -Seconds 3
    Send-Button A
    Start-Sleep -Seconds 15
    Send-Button B
    Start-Sleep -Seconds 2
    Send-Button A
    Start-Sleep -Seconds 3
    Send-Button A
    Start-Sleep -Seconds 12
    Send-Button A
    Start-Sleep -Seconds 15

    $gamePid = ((& $Adb -s $Serial shell pidof $Package) -join "").Trim()
    if (!$gamePid) {
        throw "Game process exited before sampling"
    }
    if (!(Wait-ForPublishedPacketShadow $gamePid)) {
        & $Adb -s $Serial logcat -d --pid=$gamePid -v threadtime |
            Select-String -Pattern "HLEIG-HOSTSCENE|HLEIG-SCRIPT|HLEIG-VK|HLEIG-POWER" |
            Set-Content -Encoding utf8 $FailureLog
        throw "A valid Packet Attack host snapshot was not observed"
    }
    & $Adb -s $Serial logcat -d --pid=$gamePid -v threadtime |
        Select-String -Pattern "HLEIG-DRAWLEASE|HLEIG-HOSTSCENE" |
        Set-Content -Encoding utf8 $PreSampleLog
    Invoke-Adb logcat -c

    $sampleStart = Get-Date
    $nextGate = $sampleStart.AddSeconds(15)
    while (((Get-Date) - $sampleStart).TotalSeconds -lt $SampleSeconds) {
        Start-Sleep -Seconds 1
        if ((Get-Date) -ge $nextGate) {
            Assert-PowerSafe "sample" | Out-Null
            $nextGate = (Get-Date).AddSeconds(15)
        }
    }

    Invoke-Adb shell screencap -p $RemoteScreenshot
    Invoke-Adb pull $RemoteScreenshot $Screenshot | Out-Null
    & $Adb -s $Serial logcat -d --pid=$gamePid -v threadtime |
        Select-String -Pattern "HLEIG-SCRIPT|HLEIG-VK|HLEIG-HOSTSCENE|HLEIG-DRAWLEASE|HLEIG-POWER|HLEIG-DRAWID|Packet no-output point probe" |
        Set-Content -Encoding utf8 $Logcat

    $finalPower = Read-Power
    $apk = Join-Path $RepoRoot "android-app\app\build\outputs\apk\debug\app-debug.apk"
    $runtime = Join-Path $RepoRoot "android-app\app\src\main\jniLibs\arm64-v8a\librexgpu-xenos-vulkan.so"
    @(
        "mode=$Mode"
        "property=$Property"
        "property_value=$PropertyValue"
        "packet_shadow=$ShadowValue"
        "packet_draw_lease=$DrawLeaseValue"
        "packet_draw_lease_unknown_path=$UnknownPathValue"
        "draw_identity=$DrawIdentityValue"
        "sample_seconds=$SampleSeconds"
        "initial_level=$($initialPower.Level)"
        "initial_temperature_deci_c=$($initialPower.TemperatureDeciC)"
        "final_level=$($finalPower.Level)"
        "final_temperature_deci_c=$($finalPower.TemperatureDeciC)"
        "pid=$gamePid"
        "apk_sha256=$((Get-FileHash $apk -Algorithm SHA256).Hash)"
        "runtime_sha256=$((Get-FileHash $runtime -Algorithm SHA256).Hash)"
        "screenshot=$Screenshot"
        "logcat=$Logcat"
        "presample_logcat=$PreSampleLog"
    ) | Set-Content -Encoding utf8 $Telemetry
}
finally {
    & $Adb -s $Serial shell setprop $Property 0 2>$null | Out-Null
    & $Adb -s $Serial shell setprop debug.hleig.packet_shadow 0 2>$null | Out-Null
    & $Adb -s $Serial shell setprop debug.hleig.packet_draw_lease 0 2>$null | Out-Null
    & $Adb -s $Serial shell setprop debug.hleig.packet_draw_lease_unknown_path 0 2>$null | Out-Null
    & $Adb -s $Serial shell setprop debug.hleig.draw_identity 0 2>$null | Out-Null
    if ($started) {
        & $Adb -s $Serial shell am force-stop $Package 2>$null | Out-Null
    }
    & $Adb -s $Serial shell input keyevent 223 2>$null | Out-Null
}

Get-Content $Telemetry
