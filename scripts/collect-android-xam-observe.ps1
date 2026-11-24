[CmdletBinding()]
param(
  [Parameter(Mandatory)]
  [string]$DeviceSerial,
  [string]$PackageName = 'com.hleig.xbox360',
  [string]$EvidenceDir = "$PSScriptRoot\..\artifacts\xam-observe-20261121",
  [string]$PrepareStatusPath = "$PSScriptRoot\..\artifacts\xam-observe-20261121\prepare-status.json",
  [string]$CapturePath = "$PSScriptRoot\..\artifacts\xam-observe-20261121\xam-observe.jsonl",
  [string]$RemoteCapturePath = 'cache/xam-observe.jsonl',
  [string]$AdbPath = '',
  [bool]$RestoreOriginal = $true,
  [switch]$ConfirmDeviceAvailable
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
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

function Get-PidOfOutput {
  $output = & $script:ResolvedAdbExecutable -s $DeviceSerial shell pidof $PackageName 2>&1
  if ($LASTEXITCODE -gt 1) {
    throw "adb pidof failed ($LASTEXITCODE): $output"
  }
  return (($output -join ' ').Trim())
}

function Set-ScreenOff {
  $power = (Invoke-Adb shell dumpsys power) -join "`n"
  if ($power -match 'mWakefulness=Awake') {
    [void](Invoke-Adb shell input keyevent 223)
    Start-Sleep -Milliseconds 500
    $power = (Invoke-Adb shell dumpsys power) -join "`n"
  }
  if ($power -notmatch 'mWakefulness=Asleep') {
    throw 'screen did not enter the expected off state'
  }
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

if (-not $ConfirmDeviceAvailable) {
  throw 'Pass -ConfirmDeviceAvailable only while this subagent has exclusive access.'
}

New-Item -ItemType Directory -Force -Path $EvidenceDir | Out-Null
$captureFile = [System.IO.Path]::GetFullPath($CapturePath)
$validationPath = Join-Path $EvidenceDir 'xam-observe-validation.json'
$primaryError = $null
$captureStatus = $null
$preparedApk = ''
$preparedApkHash = ''
$preparedBackupApk = ''
$preparedBackupHash = ''
$preparedSaveBefore = ''
$expectedSaves = @{}
try {
if (-not (Test-Path -LiteralPath $PrepareStatusPath -PathType Leaf)) {
  throw "Missing prepare status: $PrepareStatusPath"
}
$prepareStatus = Get-Content -LiteralPath $PrepareStatusPath -Raw | ConvertFrom-Json
if ($prepareStatus.success -ne $true) {
  throw 'prepare-status.json does not describe a successful preparation'
}
$expectedRemoteCapture = "/data/user/0/$PackageName/$RemoteCapturePath"
Assert-PrepareStatusBinding -PrepareStatus $prepareStatus -DeviceSerial $DeviceSerial `
  -ExpectedRemoteCapture $expectedRemoteCapture
$preparedApk = [string]$prepareStatus.apk
$preparedApkHash = [string]$prepareStatus.apk_sha256
$preparedBackupApk = [string]$prepareStatus.installed_before_apk
$preparedBackupHash = [string]$prepareStatus.installed_before_apk_sha256
$preparedSaveBefore = [string]$prepareStatus.save_before
Assert-Sha256Equal -Expected $preparedApkHash `
  -Actual (Get-FileHash -Algorithm SHA256 -LiteralPath $preparedApk).Hash `
  -Label 'prepared APK no longer matches prepare-status.json'
Assert-Sha256Equal -Expected $preparedBackupHash `
  -Actual (Get-FileHash -Algorithm SHA256 -LiteralPath $preparedBackupApk).Hash `
  -Label 'installed-before.apk no longer matches prepare-status.json'
if ([System.IO.Path]::GetFullPath($preparedSaveBefore) -ne
    [System.IO.Path]::GetFullPath((Join-Path $EvidenceDir 'save-before.txt'))) {
  throw 'prepare-status save_before path does not belong to this evidence directory'
}
$expectedSavePaths = @(
  'files/user/B13EBABEBABEBABE/58410A7B/00000001/SaveGame/vt3_save.bin',
  'files/user/B13EBABEBABEBABE/58410A7B/Headers/00000001/SaveGame.header'
)
$expectedSaves = Read-SaveHashFile -Path $preparedSaveBefore -ExpectedPaths $expectedSavePaths
  $activeBaseApk = Get-PackageBaseApkPath
  $activeApkHash = Get-RemoteFileSha256 $activeBaseApk
  Assert-Sha256Equal -Expected $preparedApkHash -Actual $activeApkHash `
    -Label 'installed test APK is not the prepared test APK'
  & $script:ResolvedAdbExecutable -s $DeviceSerial exec-out run-as $PackageName cat $RemoteCapturePath > $captureFile
  if ($LASTEXITCODE -ne 0) {
    throw 'Failed to pull the observer capture'
  }
  if (-not (Test-Path -LiteralPath $captureFile) -or (Get-Item -LiteralPath $captureFile).Length -eq 0) {
    throw 'Observer capture is empty'
  }

  & python (Join-Path $repoRoot 'private-server\tools\validate_observe_capture.py') $captureFile --require-result --require-profile-gate --json |
    Tee-Object -FilePath $validationPath
  if ($LASTEXITCODE -ne 0) {
    throw 'Observer capture validation failed'
  }

  $saveAfterPath = Join-Path $EvidenceDir 'save-after.txt'
  $saveChecks = foreach ($entry in $expectedSaves.GetEnumerator()) {
    $actual = Get-RemoteSha256 $entry.Key
    [pscustomobject]@{
      path = $entry.Key
      before = $entry.Value
      after = $actual
      match = $entry.Value -eq $actual
    }
  }
  $saveChecks | ForEach-Object {
    '{0}  {1}' -f $_.after.ToLowerInvariant(), $_.path
  } | Set-Content -LiteralPath $saveAfterPath -Encoding utf8
  if ($saveChecks.Where({ -not $_.match }).Count -ne 0) {
    throw 'Save hashes changed during the observer run'
  }

  $captureStatus = [ordered]@{
    device = $DeviceSerial
    adb = $script:ResolvedAdbExecutable
    capture = $captureFile
    capture_bytes = (Get-Item -LiteralPath $captureFile).Length
    validation = $validationPath
    prepare_status = $PrepareStatusPath
    prepared_apk_sha256 = $preparedApkHash
    installed_before_apk_sha256 = $preparedBackupHash
    save_hashes_unchanged = $true
  }
} catch {
  $primaryError = $_
}

$cleanupFailures = [System.Collections.Generic.List[string]]::new()
$restoreVerified = $false
$restoreError = $null
$pidOutput = ''
$powerOutput = ''
$propertyState = @{}

try { [void](Invoke-Adb shell am force-stop $PackageName) } catch {
  $cleanupFailures.Add("force_stop_failed: $($_.Exception.Message)")
}
try { Clear-TestProperties } catch {
  $cleanupFailures.Add("clear_properties_failed: $($_.Exception.Message)")
}

if ($RestoreOriginal) {
  try {
    if (-not (Test-Path -LiteralPath $preparedBackupApk -PathType Leaf)) {
      throw 'installed-before.apk is missing'
    }
    [void](Invoke-Adb install -r $preparedBackupApk)
    Start-Sleep -Milliseconds 500
    $restoredBaseApk = Get-PackageBaseApkPath
    $restoredHash = Get-RemoteFileSha256 $restoredBaseApk
    Assert-Sha256Equal -Expected $preparedBackupHash -Actual $restoredHash `
      -Label 'restored original APK base.apk'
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
try { $pidOutput = Get-PidOfOutput } catch {
  $cleanupFailures.Add("pidof_failed: $($_.Exception.Message)")
}
try { $powerOutput = (Invoke-Adb shell dumpsys power) -join "`n" } catch {
  $cleanupFailures.Add("power_state_failed: $($_.Exception.Message)")
}
try { $propertyState = Get-TestPropertyState } catch {
  $cleanupFailures.Add("property_verification_failed: $($_.Exception.Message)")
}

$processScreenFailures = @(Get-ProcessScreenFailures -PidOutput $pidOutput -PowerOutput $powerOutput)
foreach ($failure in $processScreenFailures) {
  $cleanupFailures.Add($failure)
}
$propertyFailures = @(Get-TestPropertyFailures -Properties $propertyState)
foreach ($failure in $propertyFailures) {
  $cleanupFailures.Add($failure)
}

$processStopped = $processScreenFailures -notcontains 'process_running'
$screenOff = $processScreenFailures -notcontains 'screen_not_off'
$propertiesCleared = $propertyFailures.Count -eq 0

if ($cleanupFailures.Count -ne 0 -or $null -ne $primaryError -or
    ($RestoreOriginal -and -not $restoreVerified)) {
  $failureStatus = [ordered]@{
    success = $false
    device = $DeviceSerial
    restore_requested = $RestoreOriginal
    restored_original_apk = $restoreVerified
    restore_error = $restoreError
    primary_error = if ($null -eq $primaryError) { $null } else { $primaryError.Exception.Message }
    cleanup_failures = @($cleanupFailures)
    pid_output = $pidOutput
    process_stopped = $processStopped
    screen_off = $screenOff
    properties_cleared = $propertiesCleared
    properties = $propertyState
  }
  $failureStatus | ConvertTo-Json -Depth 6 |
    Set-Content -LiteralPath (Join-Path $EvidenceDir 'collect-failure.json') -Encoding utf8
  if ($cleanupFailures.Count -ne 0 -or ($RestoreOriginal -and -not $restoreVerified)) {
    throw "Device cleanup/restore failed; restored_original_apk=$restoreVerified; " +
          "restore_error=$restoreError; failures=$($cleanupFailures -join ', ')"
  }
  throw $primaryError
}

$captureStatus['restore_requested'] = $RestoreOriginal
$captureStatus['restored_original_apk'] = $restoreVerified
$captureStatus['process'] = 'stopped'
$captureStatus['pid_output'] = $pidOutput
$captureStatus['screen'] = 'off'
$captureStatus['properties_cleared'] = $propertiesCleared
$captureStatus['properties'] = $propertyState
$captureStatus | ConvertTo-Json -Depth 6 |
  Set-Content -LiteralPath (Join-Path $EvidenceDir 'collect-status.json') -Encoding utf8
$captureStatus | ConvertTo-Json -Depth 6
