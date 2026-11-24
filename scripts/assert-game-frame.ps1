param(
    [Parameter(Mandatory)]
    [string]$Image,
    [ValidateSet('generic', 'launcher', 'hardware-crack-board')]
    [string]$Mode = 'generic',
    [string]$ExpectedSize = '960x600',
    [string]$Previous,
    [double]$MaxFrameChangeFraction = 0.20,
    [string]$EvidenceLog,
    [switch]$ReturnResult
)

$ErrorActionPreference = 'Stop'
$resolvedImage = (Resolve-Path -LiteralPath $Image).Path
$checker = Join-Path $PSScriptRoot '..\tools\check_game_frame.py'
$checker = (Resolve-Path -LiteralPath $checker).Path
$python = (Get-Command python -ErrorAction Stop).Source
$jsonPath = [IO.Path]::GetTempFileName()
$arguments = @(
    $checker,
    $resolvedImage,
    '--mode',
    $Mode,
    '--expected-size',
    $ExpectedSize,
    '--max-frame-change-fraction',
    $MaxFrameChangeFraction.ToString([Globalization.CultureInfo]::InvariantCulture),
    '--json-out',
    $jsonPath
)
if ($Previous) {
    $arguments += @('--previous', (Resolve-Path -LiteralPath $Previous).Path)
}

try {
    $checkerOutput = & $python @arguments 2>&1
    $exitCode = $LASTEXITCODE
    if (-not (Test-Path -LiteralPath $jsonPath -PathType Leaf)) {
        throw (
            "Frame checker did not write JSON; exit=$exitCode output=" +
            ($checkerOutput -join "`n")
        )
    }
    $entry = Get-Content -LiteralPath $jsonPath -Raw | ConvertFrom-Json
    $entry | Add-Member -NotePropertyName timestamp -NotePropertyValue (Get-Date).ToString('O')
    $entry | Add-Member -NotePropertyName evidenceLog -NotePropertyValue $EvidenceLog

    if ($EvidenceLog) {
        New-Item -ItemType Directory -Path (Split-Path -Parent $EvidenceLog) -Force | Out-Null
        $entry | ConvertTo-Json -Depth 8 -Compress | Add-Content -LiteralPath $EvidenceLog -Encoding utf8
    }

    $errorProperty = $entry.PSObject.Properties['error']
    if ($ReturnResult -and $exitCode -in @(0, 1) -and -not $errorProperty -and $entry.checks.Count -gt 0) {
        return $entry
    }
    if ($exitCode -ne 0 -or !$entry.ok) {
        $anomaly = Join-Path (Split-Path -Parent $resolvedImage) (
            'frame-anomaly-{0}-{1}.jpg' -f $Mode, (Get-Date).ToString('yyyyMMdd-HHmmss-fff')
        )
        Copy-Item -LiteralPath $resolvedImage -Destination $anomaly
        $failed = @($entry.checks | Where-Object { !$_.passed } |
            ForEach-Object { '{0}={1} ({2})' -f $_.name, $_.actual, $_.expected })
        $detail = if ($errorProperty -and $errorProperty.Value) {
            $errorProperty.Value
        } else {
            $failed -join ', '
        }
        throw "Frame gate failed for $resolvedImage mode=${Mode}: $detail. Saved $anomaly"
    }

    Write-Output ("frame_gate=ok mode={0} image={1}" -f $Mode, $resolvedImage)
} finally {
    if (Test-Path -LiteralPath $jsonPath) {
        Remove-Item -LiteralPath $jsonPath -Force
    }
}
