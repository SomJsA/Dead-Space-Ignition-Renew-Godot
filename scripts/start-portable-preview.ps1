param([switch]$PrepareOnly)

$ErrorActionPreference = 'Stop'
$base = $PSScriptRoot
$data = Join-Path $base 'xbox360-preview-data-zh-cn-v3'
$zip = Join-Path $base 'hleig-data.zip'
$game = Join-Path $data 'x360rs_verified\58410A7B'
$exe = Join-Path $base 'runtime\ds_ignition.exe'
$user = Join-Path $base 'userdata'
$marker = 'x360rs_verified\58410A7B\hleig-zh-cn-v3'

if (-not (Test-Path -LiteralPath (Join-Path $data $marker) -PathType Leaf) -or
    -not (Test-Path -LiteralPath (Join-Path $game 'default.xex') -PathType Leaf)) {
    if (-not (Test-Path -LiteralPath $zip -PathType Leaf)) {
        throw 'Place hleig-data.zip next to this launcher.'
    }
    $stage = "$data.$([guid]::NewGuid()).tmp"
    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [IO.Compression.ZipFile]::ExtractToDirectory($zip, $stage)
        if (-not (Test-Path -LiteralPath (Join-Path $stage 'x360rs_verified\58410A7B\default.xex') -PathType Leaf)) {
            throw 'The data package is missing the Xbox 360 executable.'
        }
        if (-not (Test-Path -LiteralPath (Join-Path $stage $marker) -PathType Leaf)) {
            throw 'Use the hleig-data.zip supplied with this Simplified Chinese release.'
        }
        [IO.Directory]::Move($stage, $data)
    } finally {
        if (Test-Path -LiteralPath $stage) {
            [IO.Directory]::Delete($stage, $true)
        }
    }
}

if (-not (Test-Path -LiteralPath $user)) {
    $seed = Join-Path $data 'checkpoint'
    if (Test-Path -LiteralPath $seed -PathType Container) {
        $stage = "$user.$([guid]::NewGuid()).tmp"
        try {
            Copy-Item -LiteralPath $seed -Destination $stage -Recurse
            [IO.Directory]::Move($stage, $user)
        } finally {
            if (Test-Path -LiteralPath $stage) {
                [IO.Directory]::Delete($stage, $true)
            }
        }
    } else {
        New-Item -ItemType Directory -Path $user | Out-Null
    }
}

if ($PrepareOnly) { return }
if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) {
    throw 'The launcher archive is missing runtime\ds_ignition.exe.'
}

$font = Join-Path $data 'fonts\SweiShearSansCJKsc-Regular-story.ttf'
& $exe "--title.game_root=$game" "--app.user_root=$user" "--lan.chinese_font=$font" '--kernel.license_mask=1' `
    '--hid.mnk_mode=true' '--ui.fullscreen=false' '--ui.window_width=1280' `
    '--ui.window_height=720' '--ui.aspect_ratio=16:9' '--gpu.frame_limit=60' `
    '--gpu.resolution_scale_x=1' '--gpu.resolution_scale_y=1' `
    '--gpu.xenos.swap_post_effect=none'
exit $LASTEXITCODE
