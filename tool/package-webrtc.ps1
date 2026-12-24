# Resolve the exact prebuilt SDK declared by flutter_webrtc. Each build
# uses its own directory so concurrent consumers cannot read a partial ZIP.
[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$version = 'm150.7871.10'
if ($IsWindows) {
    $asset = 'libwebrtc-win-x64-release.zip'
    $hash = '07bbc368878aa79b4e1dc30f94f6184f34ce6d9b7bec48452b0850221be98120'
} elseif ($IsLinux) {
    $asset = 'libwebrtc-linux-x64-release.zip'
    $hash = '74472289b318d4302ac70ab6d1a55ae051b6914dac13935fd7a63954c3f407ab'
} else {
    throw 'Use a Windows or Linux x64 runner with PowerShell 7.'
}
$config = Join-Path $PSScriptRoot '../.dart_tool/package_config.json'
$packages = (Get-Content -LiteralPath $config -Raw -Encoding utf8 | ConvertFrom-Json).packages
$plugin = ($packages | Where-Object name -eq 'flutter_webrtc').rootUri
$manifest = Join-Path ([uri]$plugin).LocalPath 'third_party/libwebrtc_version.ini'
$declared = Select-String -LiteralPath $manifest -Pattern '^\s*binary_version\s*=\s*(\S+)'
if ($declared.Matches.Groups[1].Value -ne $version) {
    throw 'Update the libwebrtc version and release asset digests together.'
}

$target = Join-Path ([System.IO.Path]::GetTempPath()) ('vnvault-webrtc-' + [Guid]::NewGuid())
New-Item -ItemType Directory -Path $target | Out-Null
$zip = Join-Path $target $asset
$curl = if ($IsWindows) { 'curl.exe' } else { 'curl' }
& $curl --fail --silent --show-error --location --retry 3 --max-time 180 --output $zip "https://github.com/webrtc-sdk/webrtc-build/releases/download/$version/$asset"
if ($LASTEXITCODE -ne 0) { throw "Download failed for $asset" }
if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ne $hash) {
    throw "SDK digest mismatch for $asset"
}
Expand-Archive -LiteralPath $zip -DestinationPath $target
$sdk = @(Get-ChildItem -LiteralPath $target -Directory | Where-Object {
    (Test-Path -LiteralPath (Join-Path $_.FullName 'include')) -and
    (Test-Path -LiteralPath (Join-Path $_.FullName 'lib'))
})
if ($sdk.Count -ne 1) { throw 'Invalid libwebrtc SDK archive layout.' }
$env:FLUTTER_WEBRTC_LIBWEBRTC_DIR = $sdk[0].FullName.Replace('\','/')
if ($env:GITHUB_ACTIONS -eq 'true') {
    "FLUTTER_WEBRTC_LIBWEBRTC_DIR=$env:FLUTTER_WEBRTC_LIBWEBRTC_DIR" | Add-Content -LiteralPath $env:GITHUB_ENV -Encoding utf8
}
Write-Output "Using $env:FLUTTER_WEBRTC_LIBWEBRTC_DIR"
