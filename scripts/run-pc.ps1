param(
  [string]$GameRoot = '',
  [string]$UserRoot = '',
  [ValidateSet('Debug', 'Release', 'RelWithDebInfo')]
  [string]$Configuration = 'Release',
  [ValidateSet('original', 'hybrid_ps3', 'all_texture_candidates',
    'all_texture_candidates_full', 'texture_candidates_hc_sh',
    'hardwarecrack_ps3', 'softwarehack_ps3', 'systemoverride_ps3')]
  [string]$AssetProfile = 'original',
  [switch]$UnlockXbla,
  [ValidateSet('4k60', 'balanced', 'native')]
  [string]$Profile = '4k60',
  [ValidateRange(0, 8)]
  [int]$QualityScale = 0,
  [ValidateRange(0, 7680)]
  [int]$WindowWidth = 0,
  [ValidateRange(0, 4320)]
  [int]$WindowHeight = 0,
  [switch]$Fullscreen,
  [ValidateRange(-1, 5)]
  [int]$AnisotropicOverride = 5,
  [ValidateRange(-1, 1)]
  [int]$SingleMipFilterOverride = 0,
  [ValidateSet('none', 'fxaa', 'fxaa_extreme')]
  [string]$SwapPostEffect = 'fxaa_extreme',
  [ValidateRange(0, 1000)]
  [double]$FrameLimit = 0,
  [switch]$Diagnostics
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$project = Join-Path $repo 'projects\ds_ignition'
$exe = Join-Path $project "out\build\win-amd64-x64\$Configuration\ds_ignition.exe"
if (-not $GameRoot) {
  $profileRoots = @{
    original = 'game\x360rs_verified\58410A7B'
    hybrid_ps3 = 'game\ab_tests\hybrid_ps3_payload_20261115'
    all_texture_candidates = 'game\ab_tests\texture_candidates_hc_sh_20261115'
    all_texture_candidates_full = 'game\ab_tests\texture_candidates_all_20261115'
    texture_candidates_hc_sh = 'game\ab_tests\texture_candidates_hc_sh_20261115'
    hardwarecrack_ps3 = 'game\ab_tests\hardwarecrack_two_texture_candidate_20261115'
    softwarehack_ps3 = 'game\ab_tests\softwarehack_texture_candidate_20261115'
    systemoverride_ps3 = 'game\ab_tests\systemoverride_texture_candidate_20261115'
  }
  $GameRoot = Join-Path $repo $profileRoots[$AssetProfile]
}
if (-not $UserRoot) { $UserRoot = Join-Path $repo 'userdata\pc' }
if (-not (Test-Path -LiteralPath $exe)) { throw "Build not found: $exe" }
if (-not (Test-Path -LiteralPath (Join-Path $GameRoot 'default.xex'))) {
  throw "Game root missing default.xex: $GameRoot"
}
$renderDefaults = @{
  '4k60' = @{ Scale = 3; Width = 3840; Height = 2160; Anisotropy = 5; SingleMipFilter = 0; PostEffect = 'fxaa_extreme'; FrameLimit = 0 }
  balanced = @{ Scale = 2; Width = 1920; Height = 1080; Anisotropy = 5; SingleMipFilter = 0; PostEffect = 'fxaa_extreme'; FrameLimit = 0 }
  native = @{ Scale = 1; Width = 1280; Height = 720; Anisotropy = -1; SingleMipFilter = -1; PostEffect = 'none'; FrameLimit = 60 }
}[$Profile]
if ($QualityScale -eq 0) { $QualityScale = $renderDefaults.Scale }
if ($WindowWidth -eq 0) { $WindowWidth = $renderDefaults.Width }
if ($WindowHeight -eq 0) { $WindowHeight = $renderDefaults.Height }
if (-not $PSBoundParameters.ContainsKey('AnisotropicOverride')) { $AnisotropicOverride = $renderDefaults.Anisotropy }
if (-not $PSBoundParameters.ContainsKey('SingleMipFilterOverride')) { $SingleMipFilterOverride = $renderDefaults.SingleMipFilter }
if (-not $PSBoundParameters.ContainsKey('SwapPostEffect')) { $SwapPostEffect = $renderDefaults.PostEffect }
if (-not $PSBoundParameters.ContainsKey('FrameLimit')) { $FrameLimit = $renderDefaults.FrameLimit }
$fullscreenValue = if ($Fullscreen) { 'true' } else { 'false' }
$arguments = @(
  "--title.game_root=$GameRoot",
  "--hid.mnk_mode=true",
  "--app.user_root=$UserRoot",
  "--ui.fullscreen=$fullscreenValue",
  "--ui.window_width=$WindowWidth",
  "--ui.window_height=$WindowHeight",
  '--ui.aspect_ratio=16:9',
  "--gpu.resolution_scale_x=$QualityScale",
  "--gpu.resolution_scale_y=$QualityScale",
  "--gpu.anisotropic_override=$AnisotropicOverride",
  "--gpu.single_mip_filter_override=$SingleMipFilterOverride",
  "--gpu.xenos.swap_post_effect=$SwapPostEffect"
)
if ($FrameLimit -gt 0) { $arguments += "--gpu.frame_limit=$FrameLimit" }
if ($Diagnostics) { $arguments += '--pc.diagnostics.enabled=true' }
$unlockMarker = Join-Path $UserRoot 'marketplace\58410A7B.license'
if ($UnlockXbla -or (Test-Path -LiteralPath $unlockMarker)) {
  $arguments += '--kernel.license_mask=1'
}
& $exe @arguments
exit $LASTEXITCODE


