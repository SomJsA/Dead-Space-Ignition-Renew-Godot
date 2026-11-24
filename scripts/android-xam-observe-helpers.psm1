Set-StrictMode -Version Latest

function Resolve-AdbExecutable {
  param([string]$AdbPath = '')

  $candidates = [System.Collections.Generic.List[string]]::new()
  if (-not [string]::IsNullOrWhiteSpace($AdbPath)) {
    if (Test-Path -LiteralPath $AdbPath -PathType Leaf) {
      return (Resolve-Path -LiteralPath $AdbPath).Path
    }
    $command = Get-Command $AdbPath -ErrorAction SilentlyContinue
    if ($command -and $command.Path -and (Test-Path -LiteralPath $command.Path -PathType Leaf)) {
      return (Resolve-Path -LiteralPath $command.Path).Path
    }
    throw "adb executable was not found: $AdbPath"
  }

  foreach ($root in @($env:ANDROID_HOME, $env:ANDROID_SDK_ROOT)) {
    if (-not [string]::IsNullOrWhiteSpace($root)) {
      $candidates.Add((Join-Path $root 'platform-tools\adb.exe'))
    }
  }
  $wingetPackages = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'
  if (Test-Path -LiteralPath $wingetPackages -PathType Container) {
    Get-ChildItem -LiteralPath $wingetPackages -Directory -Filter 'Google.PlatformTools_*' -ErrorAction SilentlyContinue |
      ForEach-Object {
        $candidates.Add((Join-Path $_.FullName 'platform-tools\adb.exe'))
      }
  }
  $pathCommand = Get-Command adb.exe -ErrorAction SilentlyContinue
  if ($pathCommand -and $pathCommand.Path) {
    $candidates.Add($pathCommand.Path)
  }

  foreach ($candidate in $candidates) {
    if (Test-Path -LiteralPath $candidate -PathType Leaf) {
      return (Resolve-Path -LiteralPath $candidate).Path
    }
  }
  throw 'No adb executable was found. Pass -AdbPath with an absolute path.'
}

function Get-Sha256FromOutput {
  param([Parameter(Mandatory)] [string]$Output)
  if ($Output -match '(?im)^\s*([0-9a-fA-F]{64})\s+') {
    return $Matches[1].ToUpperInvariant()
  }
  throw "sha256 output does not contain a 64-hex digest: $Output"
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
    throw "${Label}: invalid SHA-256 value; expected=$Expected actual=$Actual"
  }
  if ($expectedNormalized -ne $actualNormalized) {
    throw "${Label}: SHA-256 mismatch; expected=$expectedNormalized actual=$actualNormalized"
  }
}

function Get-BaseApkPathFromPmOutput {
  param([Parameter(Mandatory)] [string]$Output)
  $basePaths = @(
    $Output -split "`r?`n" |
      ForEach-Object { $_.Trim() } |
      Where-Object { $_ -match '^package:(.+[\\/]base\.apk)$' } |
      ForEach-Object { $Matches[1] }
  )
  if ($basePaths.Count -ne 1) {
    throw "Expected exactly one installed base.apk, found $($basePaths.Count): $Output"
  }
  return $basePaths[0]
}

function Get-ProcessScreenFailures {
  param(
    [string]$PidOutput = '',
    [string]$PowerOutput = ''
  )
  $failures = [System.Collections.Generic.List[string]]::new()
  if (-not [string]::IsNullOrWhiteSpace($PidOutput)) {
    $failures.Add('process_running')
  }
  if ($PowerOutput -notmatch 'mWakefulness=Asleep') {
    $failures.Add('screen_not_off')
  }
  return @($failures)
}

function Get-TestPropertyFailures {
  param([Parameter(Mandatory)] [hashtable]$Properties)
  $failures = [System.Collections.Generic.List[string]]::new()
  if ([string]$Properties['debug.hleig.xam_observe'] -ne '0') {
    $failures.Add('debug.hleig.xam_observe_not_zero')
  }
  $output = [string]$Properties['debug.hleig.xam_observe_output']
  if (-not [string]::IsNullOrWhiteSpace($output) -and
      $output -ne '""' -and $output -ne '0') {
    $failures.Add('debug.hleig.xam_observe_output_not_cleared')
  }
  if ([string]$Properties['debug.hleig.xam_profile_online'] -ne '0') {
    $failures.Add('debug.hleig.xam_profile_online_not_zero')
  }
  return @($failures)
}

function Read-SaveHashFile {
  param(
    [Parameter(Mandatory)] [string]$Path,
    [Parameter(Mandatory)] [string[]]$ExpectedPaths
  )
  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
    throw "save hash file is missing: $Path"
  }
  $lines = @(Get-Content -LiteralPath $Path | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
  if ($lines.Count -ne 2) {
    throw "save hash file must contain exactly two non-empty lines: $Path"
  }
  $hashes = @{}
  foreach ($line in $lines) {
    if ($line -notmatch '^([0-9a-fA-F]{64})\s{2}(.+)$') {
      throw "invalid save hash line: $line"
    }
    $hash = $Matches[1].ToUpperInvariant()
    $relativePath = $Matches[2].Trim()
    if ($hashes.ContainsKey($relativePath)) {
      throw "duplicate save hash path: $relativePath"
    }
    $hashes[$relativePath] = $hash
  }
  foreach ($expected in $ExpectedPaths) {
    if (-not $hashes.ContainsKey($expected)) {
      throw "save hash file is missing expected path: $expected"
    }
  }
  if ($hashes.Count -ne $ExpectedPaths.Count) {
    throw 'save hash file contains unexpected paths'
  }
  return $hashes
}

function Assert-ApkMatchesManifest {
  param(
    [Parameter(Mandatory)] [string]$ManifestPath,
    [Parameter(Mandatory)] [string]$ApkPath
  )
  if (-not (Test-Path -LiteralPath $ManifestPath -PathType Leaf)) {
    throw "build manifest is missing: $ManifestPath"
  }
  if (-not (Test-Path -LiteralPath $ApkPath -PathType Leaf)) {
    throw "APK is missing: $ApkPath"
  }
  $manifest = Get-Content -LiteralPath $ManifestPath -Raw | ConvertFrom-Json
  if (-not $manifest.apk_sha256) {
    throw "build manifest has no apk_sha256: $ManifestPath"
  }
  if ($manifest.apk -and [System.IO.Path]::GetFullPath($manifest.apk) -ne
      [System.IO.Path]::GetFullPath($ApkPath)) {
    throw "APK path does not match build manifest: $ApkPath vs $($manifest.apk)"
  }
  $actualHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $ApkPath).Hash
  Assert-Sha256Equal -Expected $manifest.apk_sha256 -Actual $actualHash `
    -Label 'APK does not match build manifest'
  return [pscustomobject]@{
    Path = (Resolve-Path -LiteralPath $ApkPath).Path
    Sha256 = $actualHash.ToUpperInvariant()
    ManifestPath = (Resolve-Path -LiteralPath $ManifestPath).Path
    ManifestSha256 = [string]$manifest.apk_sha256
  }
}

function Assert-PrepareStatusBinding {
  param(
    [Parameter(Mandatory)] [object]$PrepareStatus,
    [Parameter(Mandatory)] [string]$DeviceSerial,
    [Parameter(Mandatory)] [string]$ExpectedRemoteCapture
  )

  $preparedDevice = ([string]$PrepareStatus.device).Trim()
  if ($preparedDevice -ne $DeviceSerial) {
    throw "prepare-status device does not match requested device: '$preparedDevice' vs '$DeviceSerial'"
  }

  $preparedCapture = ([string]$PrepareStatus.remote_capture).Replace('\', '/')
  $expectedCapture = $ExpectedRemoteCapture.Replace('\', '/')
  if ($preparedCapture -ne $expectedCapture) {
    throw "prepare-status remote_capture does not match this run: '$preparedCapture' vs '$expectedCapture'"
  }
}

Export-ModuleMember -Function @(
  'Resolve-AdbExecutable',
  'Get-Sha256FromOutput',
  'Assert-Sha256Equal',
  'Get-BaseApkPathFromPmOutput',
  'Get-ProcessScreenFailures',
  'Get-TestPropertyFailures',
  'Read-SaveHashFile',
  'Assert-ApkMatchesManifest',
  'Assert-PrepareStatusBinding'
)
