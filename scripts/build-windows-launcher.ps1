param(
    [Parameter(Mandatory = $true)] [string] $Output,
    [switch] $Online
)

$ErrorActionPreference = 'Stop'
$compiler = Join-Path $env:WINDIR 'Microsoft.NET/Framework64/v4.0.30319/csc.exe'
$target = [IO.Path]::GetFullPath($Output)
[IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target)) | Out-Null
$options = @('/nologo', '/target:winexe', '/optimize+', '/codepage:65001',
    '/reference:System.Windows.Forms.dll', '/reference:System.Drawing.dll',
    '/reference:System.Web.Extensions.dll', "/out:$target")
if ($Online) { $options += '/define:HLEIG_REMOTE_LEADERBOARD' }
$sources = @('PreviewLauncher.cs', 'LeaderboardLauncher.cs', 'RoomLobbyClient.cs', 'RoomLobby.cs') |
    ForEach-Object { Join-Path $PSScriptRoot $_ }
& $compiler @options @sources
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
$target
