param(
    [Parameter(Mandatory = $true)]
    [string]$LogPath,
    [string]$OutputPath
)

$ErrorActionPreference = "Stop"
$resolvedLog = (Resolve-Path $LogPath).Path
if (!$OutputPath) {
    $OutputPath = [System.IO.Path]::ChangeExtension($resolvedLog, ".summary.json")
}

function Get-Percentile {
    param(
        [double[]]$Values,
        [double]$Percentile
    )
    if (!$Values -or $Values.Count -eq 0) {
        return $null
    }
    $sorted = [double[]]$Values.Clone()
    [Array]::Sort($sorted)
    $rank = [Math]::Ceiling(($sorted.Count - 1) * $Percentile)
    return [Math]::Round($sorted[[int]$rank], 3)
}

$presentTimes = [System.Collections.Generic.List[datetime]]::new()
$presentUs = [System.Collections.Generic.List[double]]::new()
$scriptRates = [System.Collections.Generic.List[double]]::new()
$presentResults = @{}
$presentImages = @{}
$skippedPointLogs = 0
$presentStart = $null
$presentEnd = $null

$reader = [System.IO.StreamReader]::new($resolvedLog)
try {
    while (($line = $reader.ReadLine()) -ne $null) {
        if ($line -match "HLEIG-VK: present #(\d+) result=(\d+) image=(\d+) us=(\d+)") {
            $presentCount = [int64]$matches[1]
            $result = $matches[2]
            $image = $matches[3]
            $presentUs.Add([double]$matches[4])
            $presentResults[$result] = 1 + [int]($presentResults[$result] | ForEach-Object { $_ } | Select-Object -First 1)
            $presentImages[$image] = 1 + [int]($presentImages[$image] | ForEach-Object { $_ } | Select-Object -First 1)
            if ($line.Length -ge 18) {
                $stamp = [datetime]::ParseExact(
                    "2026-$($line.Substring(0, 18))",
                    "yyyy-MM-dd HH:mm:ss.fff",
                    [System.Globalization.CultureInfo]::InvariantCulture)
                $presentTimes.Add($stamp)
                if (!$presentStart) {
                    $presentStart = $stamp
                }
                $presentEnd = $stamp
            }
        }
        if ($line -match "HLEIG-SCRIPT: .*rate_hz=([0-9.]+)") {
            $scriptRates.Add([double]$matches[1])
        }
        if ($line -match "Packet no-output point probe skipped") {
            ++$skippedPointLogs
        }
    }
}
finally {
    $reader.Dispose()
}

$intervalsMs = [System.Collections.Generic.List[double]]::new()
for ($index = 1; $index -lt $presentTimes.Count; ++$index) {
    $intervalsMs.Add(
        ($presentTimes[$index] - $presentTimes[$index - 1]).TotalMilliseconds)
}

$summary = [ordered]@{
    log = $resolvedLog
    log_sha256 = (Get-FileHash $resolvedLog -Algorithm SHA256).Hash
    present_count = $presentUs.Count
    present_span_seconds = if ($presentStart -and $presentEnd) {
        [Math]::Round(($presentEnd - $presentStart).TotalSeconds, 3)
    } else {
        0
    }
    effective_present_hz = if ($presentStart -and $presentEnd -and
        ($presentEnd - $presentStart).TotalSeconds -gt 0) {
        [Math]::Round(
            ($presentUs.Count - 1) /
                ($presentEnd - $presentStart).TotalSeconds,
            3)
    } else {
        0
    }
    present_us_p50 = Get-Percentile $presentUs.ToArray() 0.50
    present_us_p95 = Get-Percentile $presentUs.ToArray() 0.95
    present_us_max = if ($presentUs.Count) {
        ($presentUs | Measure-Object -Maximum).Maximum
    } else {
        $null
    }
    present_interval_ms_p50 = Get-Percentile $intervalsMs.ToArray() 0.50
    present_interval_ms_p95 = Get-Percentile $intervalsMs.ToArray() 0.95
    present_interval_ms_max = if ($intervalsMs.Count) {
        ($intervalsMs | Measure-Object -Maximum).Maximum
    } else {
        $null
    }
    script_sample_count = $scriptRates.Count
    script_rate_hz_p50 = Get-Percentile $scriptRates.ToArray() 0.50
    script_rate_hz_p95 = Get-Percentile $scriptRates.ToArray() 0.95
    script_rate_hz_min = if ($scriptRates.Count) {
        ($scriptRates | Measure-Object -Minimum).Minimum
    } else {
        $null
    }
    script_rate_hz_max = if ($scriptRates.Count) {
        ($scriptRates | Measure-Object -Maximum).Maximum
    } else {
        $null
    }
    present_results = $presentResults
    present_images = $presentImages
    skipped_point_progress_logs = $skippedPointLogs
}

$summary | ConvertTo-Json -Depth 4 |
    Set-Content -Encoding utf8 $OutputPath
Get-Content $OutputPath
