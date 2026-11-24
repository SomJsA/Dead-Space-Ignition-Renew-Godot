param(
  [string]$Clang = 'C:\Program Files\Microsoft Visual Studio\2022\Community\VC\Tools\Llvm\bin\clang++.exe'
)
$ErrorActionPreference = 'Stop'
if (-not $env:REXGLUE_SDK_PREFIX) {
  throw 'Set REXGLUE_SDK_PREFIX to an unpacked ReXGlue win-amd64 SDK directory.'
}
if (-not (Test-Path -LiteralPath $Clang)) {
  throw "clang++ not found: $Clang"
}

$repo = Split-Path -Parent $PSScriptRoot
$project = Join-Path $repo 'projects\ds_ignition'
$output = Join-Path $repo 'build\pc-diagnostic-tests'
$sdkInclude = Join-Path $env:REXGLUE_SDK_PREFIX 'include'
New-Item -ItemType Directory -Force $output | Out-Null

$testExe = Join-Path $output 'pc_frame_timeline_tests.exe'
& $Clang -std=c++23 -I (Join-Path $project 'src') `
  (Join-Path $project 'tests\test_pc_frame_timeline.cpp') `
  (Join-Path $project 'src\pc_frame_timeline.cpp') `
  -o $testExe
if ($LASTEXITCODE -ne 0) {
  throw 'pc_frame_timeline test compilation failed.'
}
& $testExe
if ($LASTEXITCODE -ne 0) {
  throw 'pc_frame_timeline test failed.'
}

$common = @(
  '-std=c++23',
  '-target', 'x86_64-pc-windows-msvc',
  '-fsyntax-only',
  '-DREX_PHYSICAL_OFFSET_IN_CODE=0',
  '-DNOMINMAX',
  '-DWIN32_LEAN_AND_MEAN',
  '-DIMGUI_USER_CONFIG="rex/ui/imgui_config.h"',
  '-I', (Join-Path $project 'src'),
  '-I', $sdkInclude
)
& $Clang @common (Join-Path $project 'src\pc_diagnostic_overlay.cpp')
if ($LASTEXITCODE -ne 0) {
  throw 'PC diagnostic overlay syntax check failed.'
}

$generatedHeader = Join-Path $project 'generated\default\ds_ignition_init.h'
if (Test-Path -LiteralPath $generatedHeader) {
  & $Clang @common -I $project (Join-Path $project 'src\main.cpp')
  if ($LASTEXITCODE -ne 0) {
    throw 'Title entry-point syntax check failed.'
  }
}

'PC diagnostic overlay verification passed.'
