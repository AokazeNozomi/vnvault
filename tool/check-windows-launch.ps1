# Run from PowerShell 7 on Windows with Flutter, MinGW-w64 and local Docker
# images (VNVault, postgres:17.6-bookworm and caddy:2.10.2-alpine). Reuse
# the workspace's resolved packages and verified SQLite asset.
# Example invocation from the repository root
# ./tool/check-windows-launch.ps1 -Image vnvault:local
# Runs both the service checks and the headless Flutter controls on fresh
# databases. No pub get, image pulls, credentials or real endpoint arguments.
param(
    [Parameter(Mandatory)]
    [ValidatePattern('^vnvault:[a-zA-Z0-9][a-zA-Z0-9_.-]*$')]
    [string] $Image
)

$ErrorActionPreference = 'Stop'
if (-not $IsWindows) { throw 'This check needs Windows.' }
$repo = Split-Path -Parent $PSScriptRoot
$flutter = (Get-Command flutter.bat).Source
$gcc = (Get-Command gcc.exe).Source
$tool = Join-Path $repo '.dart_tool'
$config = Join-Path $tool 'package_config.json'
$cache = Join-Path $tool 'hooks_runner/shared/sqlite3/build'
$sqlite = @(Get-ChildItem -LiteralPath $cache -Filter sqlite3.dll -Recurse -File)
if (!$sqlite.Count) { throw 'A cached Windows Flutter test build of SQLite is required.' }

# Isolate native assets, compiler temp files, databases and the synthetic game.
# Running in the checkout could replace sqlite3.dll while another test uses it.
$root = [IO.Directory]::CreateTempSubdirectory('vnv-launch-').FullName
$original = Get-Location
$profileRoot = Join-Path $root 'profile'
$settings = @{
    TEMP = $root
    TMP = $root
    TMPDIR = $root
    PUB_CACHE = $env:PUB_CACHE ?? (Join-Path $env:LOCALAPPDATA 'Pub/Cache')
    USERPROFILE = $profileRoot
    USERNAME = 'Synthetic'
    HOME = $profileRoot
    HOMEDRIVE = [IO.Path]::GetPathRoot($profileRoot).TrimEnd('\')
    HOMEPATH = $profileRoot.Substring(2)
    LOCALAPPDATA = Join-Path $profileRoot 'Local'
    APPDATA = Join-Path $profileRoot 'Roaming'
    DOCKER_CONFIG = Join-Path $profileRoot 'docker'
    CI = 'true'
    FLUTTER_SUPPRESS_ANALYTICS = 'true'
    DART_SUPPRESS_ANALYTICS = 'true'
    HTTP_PROXY = 'http://127.0.0.1:1'
    HTTPS_PROXY = 'http://127.0.0.1:1'
    NO_PROXY = '127.0.0.1,localhost'
    VNV_TEST_IMAGE = $Image
    VNV_TEST_GCC = $gcc
}
$previous = @{}
try {
    [void](New-Item -ItemType Directory -Path $settings.LOCALAPPDATA, $settings.APPDATA, $settings.DOCKER_CONFIG)
    foreach ($key in $settings.Keys) {
        $previous[$key] = [Environment]::GetEnvironmentVariable($key)
        [Environment]::SetEnvironmentVariable($key, $settings[$key])
    }
    $app = Join-Path $repo 'apps/vnvault'
    Copy-Item -LiteralPath "$app/lib" -Destination "$root/lib" -Recurse
    Copy-Item -LiteralPath "$app/tool/check_windows_launcher_test.dart" -Destination $root
    Get-Content -LiteralPath "$app/pubspec.yaml" -Encoding utf8 |
        Where-Object { $_ -ne 'resolution: workspace' } |
        Set-Content -LiteralPath "$root/pubspec.yaml" -Encoding utf8

    $scratch = New-Item -ItemType Directory -Path "$root/.dart_tool"
    Copy-Item -LiteralPath "$tool/package_graph.json" -Destination $scratch.FullName
    $packages = Get-Content -LiteralPath $config -Raw -Encoding utf8 | ConvertFrom-Json
    foreach ($pkg in $packages.packages) {
        if ($pkg.name -eq 'vnvault') {
            $pkg.rootUri = '../'
        } else {
            $pkg.rootUri = [Uri]::new([Uri]$config, $pkg.rootUri).AbsoluteUri
        }
    }
    $packages | ConvertTo-Json -Depth 8 | Set-Content "$scratch/package_config.json" -Encoding utf8
    foreach ($dll in $sqlite) {
        $target = Join-Path $scratch ([IO.Path]::GetRelativePath($tool, $dll.DirectoryName))
        [void](New-Item -ItemType Directory -Path $target -Force)
        Copy-Item -LiteralPath $dll.FullName -Destination $target
    }
    Set-Location -LiteralPath $root
    & $flutter --no-version-check test --no-pub --reporter expanded check_windows_launcher_test.dart
    if ($LASTEXITCODE) { throw 'Windows fixture failed.' }
} finally {
    Set-Location -LiteralPath $original.Path
    foreach ($key in $previous.Keys) {
        [Environment]::SetEnvironmentVariable($key, $previous[$key])
    }
    $actual = (Resolve-Path -LiteralPath $root).Path
    if ($actual -ne $root -or (Split-Path $actual -Parent) -ne [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetTempPath()) -or
        (Split-Path $actual -Leaf) -notlike 'vnv-launch-*' -or (Get-Item -LiteralPath $actual).LinkType) {
        throw 'Unexpected scratch path'
    }
    Remove-Item -LiteralPath $actual -Recurse -Force
}
