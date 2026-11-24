[CmdletBinding()]
param(
  [Parameter(Mandatory)]
  [string]$DeviceSerial,
  [string]$ApkPath = "$PSScriptRoot\..\artifacts\xam-observe-20261121\hleig-xam-observe-test-debug.apk",
  [string]$PackageName = 'com.hleig.xbox360',
  [string]$EvidenceDir = "$PSScriptRoot\..\artifacts\xam-observe-20261121",
  [string]$ManifestPath = "$PSScriptRoot\..\artifacts\xam-observe-20261121\build-manifest.json",
  [string]$RemoteCapturePath = 'cache/xam-observe.jsonl',
  [string]$AdbPath = '',
  [int]$BatteryFloorPercent = 5,
  [double]$TemperatureLimitC = 45,
  [switch]$ConfirmDeviceExclusive
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'android-xam-observe-helpers.psm1') -Force
$script:ResolvedAdbExecutable = Resolve-AdbExecutable -AdbPath $AdbPath

function Invoke-Adb {
  param([Parameter(ValueFromRemainingArguments)] [string[]]$Arguments)
  $output = & $script:ResolvedAdbExecutable -s $DeviceSerial @Arguments 2>&1
  if ($LASTEXITCODE -ne 0) {
    throw "adb failed ($LASTEXITCODE): $script:ResolvedAdbExecutable -s $DeviceSerial $($Arguments -join ' ')`n$output"
  }
  return $output
}

function Get-RemoteSha256 {
  param([string]$RelativePath)
  $line = Invoke-Adb exec-out run-as $PackageName sha256sum $RelativePath
  if (-not $line -or $line -notmatch '^([0-9a-fA-F]{64})\s') {
    throw "cannot hash $RelativePath through run-as"
  }
  return $Matches[1].ToUpperInvariant()
}

function Get-PackageBaseApkPath {
  $pmOutput = (Invoke-Adb shell pm path $PackageName) -join "`n"
  return Get-BaseApkPathFromPmOutput $pmOutput
}

function Get-RemoteFileSha256 {
  param([string]$RemotePath)
  $output = (Invoke-Adb shell sha256sum $RemotePath) -join "`n"
  return Get-Sha256FromOutput $output
}

function Set-ScreenOff {
  $power = Invoke-Adb shell dumpsys power
  if (($power -join "`n") -match 'mWakefulness=Awake') {
    [void](Invoke-Adb shell input keyevent 223)
    Start-Sleep -Milliseconds 500
    $power = Invoke-Adb shell dumpsys power
  }
  if (($power -join "`n") -notmatch 'mWakefulness=Asleep') {
    throw 'screen did not enter the expected off state'
  }
}

function Get-PidOfOutput {
  $output = & $script:ResolvedAdbExecutable -s $DeviceSerial shell pidof $PackageName 2>&1
  if ($LASTEXITCODE -gt 1) {
    throw "adb pidof failed ($LASTEXITCODE): $output"
  }
  return (($output -join ' ').Trim())
}

function Clear-TestProperties {
  [void](Invoke-Adb shell setprop debug.hleig.xam_observe 0)
  [void](Invoke-Adb shell setprop debug.hleig.xam_observe_output '""')
  [void](Invoke-Adb shell setprop debug.hleig.xam_profile_online 0)
}

function Get-TestPropertyState {
  return @{
    'debug.hleig.xam_observe' = (Invoke-Adb shell getprop debug.hleig.xam_observe | Out-String).Trim()
    'debug.hleig.xam_observe_output' = (Invoke-Adb shell getprop debug.hleig.xam_observe_output | Out-String).Trim()
    'debug.hleig.xam_profile_online' = (Invoke-Adb shell getprop debug.hleig.xam_profile_online | Out-String).Trim()
  }
}

if (-not $ConfirmDeviceExclusive) {
  throw 'Refusing to touch a shared device. Pass -ConfirmDeviceExclusive after the primary agent releases it.'
}
if (-not (Test-Path -LiteralPath $ApkPath)) {
  throw "Missing test APK: $ApkPath"
}
$ResolvedApkPath = (Resolve-Path -LiteralPath $ApkPath).Path
$ApkIdentity = Assert-ApkMatchesManifest -ManifestPath $ManifestPath -ApkPath $ResolvedApkPath
$TestApkHash = $ApkIdentity.Sha256

New-Item -ItemType Directory -Force -Path $EvidenceDir | Out-Null

$state = (Invoke-Adb get-state | Out-String).Trim()
if ($state -ne 'device') {
  throw "Expected adb state 'device', got '$state'"
}

$batteryText = (Invoke-Adb shell dumpsys battery) -join "`n"
if ($batteryText -notmatch 'level:\s+(\d+)') {
  throw 'Could not read battery level'
}
$batteryLevel = [int]$Matches[1]
if ($batteryText -notmatch 'temperature:\s+(\d+)') {
  throw 'Could not read battery temperature'
}
$batteryTemperature = [double]$Matches[1] / 10.0
if ($batteryLevel -le $BatteryFloorPercent) {
  throw "Battery level $batteryLevel% is at or below the $BatteryFloorPercent% start floor"
}
if ($batteryTemperature -ge $TemperatureLimitC) {
  throw "Battery temperature $batteryTemperature C is at or above $TemperatureLimitC C"
}

$backupApk = Join-Path $EvidenceDir 'installed-before.apk'
$saveBefore = Join-Path $EvidenceDir 'save-before.txt'
$remoteBaseApk = Get-PackageBaseApkPath
$currentInstalledHash = Get-RemoteFileSha256 $remoteBaseApk
if (Test-Path -LiteralPath $backupApk) {
  $backupHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $backupApk).Hash
  Assert-Sha256Equal -Expected $currentInstalledHash -Actual $backupHash `
    -Label 'installed-before.apk does not match the current device base.apk'
} else {
  Invoke-Adb pull $remoteBaseApk $backupApk | Out-Null
  $backupHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $backupApk).Hash
  Assert-Sha256Equal -Expected $currentInstalledHash -Actual $backupHash `
    -Label 'pulled installed-before.apk'
}

$savePaths = @(
  'files/user/B13EBABEBABEBABE/58410A7B/00000001/SaveGame/vt3_save.bin',
  'files/user/B13EBABEBABEBABE/58410A7B/Headers/00000001/SaveGame.header'
)
if (-not (Test-Path -LiteralPath $saveBefore)) {
  $saveLines = foreach ($path in $savePaths) {
    $hash = Get-RemoteSha256 $path
    "$($hash.ToLowerInvariant())  $path"
  }
  Set-Content -LiteralPath $saveBefore -Value $saveLines -Encoding utf8
}
$expectedSaves = Read-SaveHashFile -Path $saveBefore -ExpectedPaths $savePaths
foreach ($path in $savePaths) {
  $actualSaveHash = Get-RemoteSha256 $path
  Assert-Sha256Equal -Expected $expectedSaves[$path] -Actual $actualSaveHash `
    -Label "save-before hash for $path"
}

$primaryError = $null
$status = $null
$testInstallStarted = $false
try {
  $testInstallStarted = $true
  [void](Invoke-Adb install -r $ResolvedApkPath)
  Start-Sleep -Milliseconds 500
  $installedBaseApk = Get-PackageBaseApkPath
  $installedTestHash = Get-RemoteFileSha256 $installedBaseApk
  Assert-Sha256Equal -Expected $TestApkHash -Actual $installedTestHash `
    -Label 'installed test APK base.apk'
  [void](Invoke-Adb shell am force-stop $PackageName)
  [void](Invoke-Adb shell run-as $PackageName rm -f $RemoteCapturePath)

  [void](Invoke-Adb shell setprop debug.hleig.xam_observe 1)
  [void](Invoke-Adb shell setprop debug.hleig.xam_observe_output "/data/user/0/$PackageName/$RemoteCapturePath")
  [void](Invoke-Adb shell setprop debug.hleig.xam_profile_online 1)

  $propertyChecks = @{
    'debug.hleig.xam_observe' = '1'
    'debug.hleig.xam_observe_output' = "/data/user/0/$PackageName/$RemoteCapturePath"
    'debug.hleig.xam_profile_online' = '1'
  }
  foreach ($entry in $propertyChecks.GetEnumerator()) {
    $actual = (Invoke-Adb shell getprop $entry.Key | Out-String).Trim()
    if ($actual -ne $entry.Value) {
      throw "Property $($entry.Key) expected '$($entry.Value)', got '$actual'"
    }
  }

  [void](Invoke-Adb shell am force-stop $PackageName)
  Set-ScreenOff
  $pidOutput = Get-PidOfOutput
  $powerOutput = (Invoke-Adb shell dumpsys power) -join "`n"
  $stateFailures = @(Get-ProcessScreenFailures -PidOutput $pidOutput -PowerOutput $powerOutput)
  if ($stateFailures.Count -ne 0) {
    throw "prepare final state check failed: $($stateFailures -join ', ')"
  }

  $status = [ordered]@{
    success = $true
    device = $DeviceSerial
    battery_percent = $batteryLevel
    battery_temperature_c = $batteryTemperature
    adb = $script:ResolvedAdbExecutable
    apk = $ResolvedApkPath
    apk_sha256 = $TestApkHash
    manifest = $ApkIdentity.ManifestPath
    manifest_apk_sha256 = $ApkIdentity.ManifestSha256
    installed_base_apk = $installedBaseApk
    installed_base_apk_sha256 = $installedTestHash
    installed_before_apk = (Resolve-Path -LiteralPath $backupApk).Path
    installed_before_apk_sha256 = $backupHash
    save_before = (Resolve-Path -LiteralPath $saveBefore).Path
    save_before_hashes = $expectedSaves
    remote_capture = "/data/user/0/$PackageName/$RemoteCapturePath"
    properties = $propertyChecks
    pid_output = $pidOutput
    process = 'stopped'
    screen = 'off'
  }
} catch {
  $primaryError = $_
}

if ($null -ne $primaryError) {
  $cleanupFailures = [System.Collections.Generic.List[string]]::new()
  $restoreVerified = $false
  $restoreError = $null
  try { [void](Invoke-Adb shell am force-stop $PackageName) } catch {
    $cleanupFailures.Add("force_stop_failed: $($_.Exception.Message)")
  }
  try { Clear-TestProperties } catch {
    $cleanupFailures.Add("clear_properties_failed: $($_.Exception.Message)")
  }
  if ($testInstallStarted) {
    try {
      [void](Invoke-Adb install -r $backupApk)
      Start-Sleep -Milliseconds 500
      $restoredBaseApk = Get-PackageBaseApkPath
      $restoredHash = Get-RemoteFileSha256 $restoredBaseApk
      Assert-Sha256Equal -Expected $backupHash -Actual $restoredHash `
        -Label 'prepare rollback installed-before.apk'
      $restoreVerified = $true
    } catch {
      $restoreError = $_.Exception.Message
      $cleanupFailures.Add("restore_failed: $restoreError")
    }
    try { [void](Invoke-Adb shell am force-stop $PackageName) } catch {
      $cleanupFailures.Add("post_restore_force_stop_failed: $($_.Exception.Message)")
    }
  }
  try { Set-ScreenOff } catch {
    $cleanupFailures.Add("screen_off_failed: $($_.Exception.Message)")
  }
  $pidOutput = ''
  $powerOutput = ''
  $propertyState = @{}
  try { $pidOutput = Get-PidOfOutput } catch {
    $cleanupFailures.Add("pidof_failed: $($_.Exception.Message)")
  }
  try { $powerOutput = (Invoke-Adb shell dumpsys power) -join "`n" } catch {
    $cleanupFailures.Add("power_state_failed: $($_.Exception.Message)")
  }
  try { $propertyState = Get-TestPropertyState } catch {
    $cleanupFailures.Add("property_verification_failed: $($_.Exception.Message)")
  }
  foreach ($failure in @(Get-ProcessScreenFailures -PidOutput $pidOutput -PowerOutput $powerOutput)) {
    $cleanupFailures.Add($failure)
  }
  foreach ($failure in @(Get-TestPropertyFailures -Properties $propertyState)) {
    $cleanupFailures.Add($failure)
  }

  $failureStatus = [ordered]@{
    success = $false
    device = $DeviceSerial
    primary_error = $primaryError.Exception.Message
    restored_original_apk = $restoreVerified
    restore_error = $restoreError
    cleanup_failures = @($cleanupFailures)
    pid_output = $pidOutput
    screen_off = $powerOutput -match 'mWakefulness=Asleep'
    properties = $propertyState
  }
  $failureStatus | ConvertTo-Json -Depth 6 |
    Set-Content -LiteralPath (Join-Path $EvidenceDir 'prepare-failure.json') -Encoding utf8
  if ($cleanupFailures.Count -ne 0 -or -not $restoreVerified) {
    throw "Prepare failed and rollback was not fully verified; " +
          "restored_original_apk=$restoreVerified; failures=$($cleanupFailures -join ', ')"
  }
  throw $primaryError
}

$statusPath = Join-Path $EvidenceDir 'prepare-status.json'
$status | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $statusPath -Encoding utf8
$status | ConvertTo-Json -Depth 6
