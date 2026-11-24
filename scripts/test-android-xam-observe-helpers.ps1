[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'android-xam-observe-helpers.psm1') -Force

$checks = 0
function Assert-Equal {
  param($Expected, $Actual, [string]$Label)
  $script:checks++
  if ($Expected -ne $Actual) {
    throw "${Label}: expected '$Expected', got '$Actual'"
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

$hash = 'A' * 64
Assert-Sha256Equal -Expected $hash -Actual $hash.ToLowerInvariant() -Label 'equal hash'
Assert-Throws {
  Assert-Sha256Equal -Expected ('A' * 64) -Actual ('B' * 64) -Label 'simulated installed APK'
} 'SHA-256 mismatch' 'hash failure is rejected'

Assert-Equal $hash (Get-Sha256FromOutput "$($hash.ToLowerInvariant())  /data/app/base.apk") 'hash parser'
Assert-Throws { Get-Sha256FromOutput 'not-a-hash  /data/app/base.apk' } 'does not contain' 'malformed hash rejected'

$pmOutput = @'
package:/data/app/~~one==/com.hleig.xbox360-abc==/base.apk
package:/data/app/~~one==/com.hleig.xbox360-abc==/split_config.arm64_v8a.apk
'@
Assert-Equal '/data/app/~~one==/com.hleig.xbox360-abc==/base.apk' (Get-BaseApkPathFromPmOutput $pmOutput) 'base apk parser'
Assert-Throws { Get-BaseApkPathFromPmOutput 'package:/data/app/split.apk' } 'exactly one installed base.apk' 'missing base apk rejected'

$goodState = @(Get-ProcessScreenFailures -PidOutput '' -PowerOutput 'mWakefulness=Asleep')
Assert-Equal 0 $goodState.Count 'stopped/off state'
$badState = @(Get-ProcessScreenFailures -PidOutput '123 456' -PowerOutput 'mWakefulness=Awake')
Assert-Equal 2 $badState.Count 'running/awake state rejected'
Assert-Equal $true ($badState -contains 'process_running') 'running process identified'
Assert-Equal $true ($badState -contains 'screen_not_off') 'awake screen identified'

$goodProperties = @{
  'debug.hleig.xam_observe' = '0'
  'debug.hleig.xam_observe_output' = ''
  'debug.hleig.xam_profile_online' = '0'
}
Assert-Equal 0 @(Get-TestPropertyFailures -Properties $goodProperties).Count 'cleared properties'
$badProperties = @{
  'debug.hleig.xam_observe' = '1'
  'debug.hleig.xam_observe_output' = '/tmp/capture.jsonl'
  'debug.hleig.xam_profile_online' = '1'
}
Assert-Equal 3 @(Get-TestPropertyFailures -Properties $badProperties).Count 'enabled properties rejected'

Assert-Throws { Resolve-AdbExecutable -AdbPath 'Z:\missing\adb.exe' } 'adb executable was not found' 'missing adb rejected'
$resolvedAdb = Resolve-AdbExecutable
Assert-Equal $true ([System.IO.Path]::IsPathRooted($resolvedAdb)) 'adb resolves to absolute path'
Assert-Equal $true (Test-Path -LiteralPath $resolvedAdb -PathType Leaf) 'adb path exists'

$prepareStatus = [pscustomobject]@{
  device = 'dc6ffe9'
  remote_capture = '/data/user/0/com.hleig.xbox360/cache/xam-observe.jsonl'
}
Assert-PrepareStatusBinding -PrepareStatus $prepareStatus -DeviceSerial 'dc6ffe9' `
  -ExpectedRemoteCapture '/data/user/0/com.hleig.xbox360/cache/xam-observe.jsonl'
Assert-Throws {
  Assert-PrepareStatusBinding -PrepareStatus $prepareStatus -DeviceSerial 'other-device' `
    -ExpectedRemoteCapture '/data/user/0/com.hleig.xbox360/cache/xam-observe.jsonl'
} 'device does not match' 'prepare status device mismatch rejected'
Assert-Throws {
  Assert-PrepareStatusBinding -PrepareStatus $prepareStatus -DeviceSerial 'dc6ffe9' `
    -ExpectedRemoteCapture '/data/user/0/com.hleig.xbox360/cache/other.jsonl'
} 'remote_capture does not match' 'prepare status capture mismatch rejected'

$temp = Join-Path ([System.IO.Path]::GetTempPath()) ('hleig-helper-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $temp | Out-Null
try {
  $savePath = Join-Path $temp 'save-before.txt'
  $expectedSavePaths = @('files/a.bin', 'files/b.header')
  @(
    "$($hash.ToLowerInvariant())  files/a.bin"
    "$($hash.ToLowerInvariant())  files/b.header"
  ) | Set-Content -LiteralPath $savePath -Encoding utf8
  Assert-Equal 2 (Read-SaveHashFile -Path $savePath -ExpectedPaths $expectedSavePaths).Count 'two save hashes'

  Set-Content -LiteralPath $savePath -Value "$($hash.ToLowerInvariant())  files/a.bin" -Encoding utf8
  Assert-Throws {
    Read-SaveHashFile -Path $savePath -ExpectedPaths $expectedSavePaths
  } 'exactly two' 'one save hash rejected'

  $apkPath = Join-Path $temp 'test.apk'
  $manifestPath = Join-Path $temp 'build-manifest.json'
  Set-Content -LiteralPath $apkPath -Value 'apk-fixture' -Encoding ascii
  $apkHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $apkPath).Hash
  [ordered]@{
    apk = $apkPath
    apk_sha256 = $apkHash
  } | ConvertTo-Json | Set-Content -LiteralPath $manifestPath -Encoding utf8
  Assert-Equal $apkHash (Assert-ApkMatchesManifest -ManifestPath $manifestPath -ApkPath $apkPath).Sha256 'manifest apk hash'

  Set-Content -LiteralPath $apkPath -Value 'changed-apk-fixture' -Encoding ascii
  Assert-Throws {
    Assert-ApkMatchesManifest -ManifestPath $manifestPath -ApkPath $apkPath
  } 'SHA-256 mismatch' 'manifest hash mismatch rejected'
} finally {
  if (Test-Path -LiteralPath $temp) {
    $tempRoot = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath())
    $resolvedTemp = [System.IO.Path]::GetFullPath($temp)
    if (-not $resolvedTemp.StartsWith($tempRoot, [System.StringComparison]::OrdinalIgnoreCase) -or
        [System.IO.Path]::GetFileName($resolvedTemp) -notmatch '^hleig-helper-') {
      throw "Refusing to delete unexpected temp path: $resolvedTemp"
    }
    [System.IO.Directory]::Delete($resolvedTemp, $true)
  }
}

Write-Host "android-xam-observe helper checks passed: $checks"
