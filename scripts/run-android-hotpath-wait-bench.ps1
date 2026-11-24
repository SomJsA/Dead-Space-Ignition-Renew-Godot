param(
  [string]$JdkRoot = $env:JAVA_HOME,
  [int]$Rounds = 3,
  [int]$Signals = 1000,
  [int]$IntervalUs = 1000,
  [int]$Waiters = 4
)

$ErrorActionPreference = 'Stop'
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$source = Join-Path $repoRoot 'tools/android_hotpath_wait_bench/WaitStrategyBench.java'
$buildRoot = Join-Path $repoRoot 'build/android-hotpath-wait-bench'
$classes = Join-Path $buildRoot 'classes'
$jar = Join-Path $buildRoot 'wait-strategy-bench.jar'
$result = Join-Path $repoRoot 'analysis/android_30fps_wait_bench_20261118.json'

if ([string]::IsNullOrWhiteSpace($JdkRoot)) {
  $JdkRoot = 'C:\Program Files\Microsoft\jdk-21.0.12.101-hotspot'
}
$javac = Join-Path $JdkRoot 'bin/javac.exe'
$java = Join-Path $JdkRoot 'bin/java.exe'
$jarTool = Join-Path $JdkRoot 'bin/jar.exe'
foreach ($tool in @($javac, $java, $jarTool)) {
  if (-not (Test-Path -LiteralPath $tool)) {
    throw "JDK tool not found: $tool"
  }
}

New-Item -ItemType Directory -Force -Path $classes | Out-Null
& $javac --add-modules jdk.management -encoding UTF-8 -d $classes $source
if ($LASTEXITCODE -ne 0) {
  throw "javac failed with exit code $LASTEXITCODE"
}

& $java --add-modules jdk.management -cp $classes WaitStrategyBench --self-test
if ($LASTEXITCODE -ne 0) {
  throw "self-test failed with exit code $LASTEXITCODE"
}

& $java --add-modules jdk.management -cp $classes WaitStrategyBench `
  --rounds $Rounds `
  --signals $Signals `
  --interval-us $IntervalUs `
  --waiters $Waiters `
  --output $result
if ($LASTEXITCODE -ne 0) {
  throw "benchmark failed with exit code $LASTEXITCODE"
}

& $jarTool --create --file $jar -C $classes .
if ($LASTEXITCODE -ne 0) {
  throw "jar failed with exit code $LASTEXITCODE"
}

$jarItem = Get-Item -LiteralPath $jar
$jarHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $jar).Hash
$document = Get-Content -Raw -LiteralPath $result | ConvertFrom-Json
$document | Add-Member -Force -NotePropertyName artifact -NotePropertyValue ([ordered]@{
  path = 'build/android-hotpath-wait-bench/wait-strategy-bench.jar'
  bytes = $jarItem.Length
  sha256 = $jarHash
})
$document | Add-Member -Force -NotePropertyName jdk_version -NotePropertyValue (
  (& $java -version 2>&1 | Select-Object -First 1).ToString())
$document | ConvertTo-Json -Depth 16 |
  Set-Content -LiteralPath $result -Encoding utf8NoBOM

Write-Output "result=$result"
Write-Output "jar=$jar"
Write-Output "bytes=$($jarItem.Length)"
Write-Output "sha256=$jarHash"
