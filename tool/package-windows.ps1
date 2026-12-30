# Build a portable x64 release. See package-desktop.md for prerequisites.
[CmdletBinding()]
param(
    [string]$Flutter = 'flutter',
    [switch]$NoPub
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$app = Join-Path $PSScriptRoot '../apps/vnvault'
if ($env:FLUTTER_WEBRTC_LIBWEBRTC_DIR) {
    # flutter_webrtc interpolates this value into generated CMake source.
    $env:FLUTTER_WEBRTC_LIBWEBRTC_DIR = $env:FLUTTER_WEBRTC_LIBWEBRTC_DIR.Replace('\','/')
}
$headers = $env:GSTREAMER_1_0_ROOT_MSVC_X86_64
if (!$headers -or !(Test-Path -LiteralPath (Join-Path $headers 'include/gstreamer-1.0/gst/gst.h'))) {
    throw 'Set GSTREAMER_1_0_ROOT_MSVC_X86_64 to the GStreamer MSVC x64 development SDK.'
}
if (Test-Path -LiteralPath (Join-Path $headers 'bin/gst-inspect-1.0.exe')) {
    $env:PATH = (Join-Path $headers 'bin') + ';' + $env:PATH
}
$inspect = (Get-Command gst-inspect-1.0.exe -CommandType Application | Select-Object -First 1).Source
$runtime = Split-Path (Split-Path $inspect -Parent) -Parent

Push-Location -LiteralPath $app
try {
    if (!$NoPub) {
        & $Flutter pub get --enforce-lockfile
        if ($LASTEXITCODE -ne 0) { throw 'Dependency resolution failed.' }
    }
    if (!$env:FLUTTER_WEBRTC_LIBWEBRTC_DIR) {
        & (Join-Path $PSScriptRoot 'package-webrtc.ps1')
    }
    $buildFlags = @()
    if ($env:GITHUB_SHA -cmatch '^[0-9a-f]{40}$') {
        $buildFlags += "--dart-define=VNV_REVISION=$env:GITHUB_SHA"
    }
    & $Flutter build windows --release --no-pub @buildFlags
    if ($LASTEXITCODE -ne 0) { throw 'Windows release build failed.' }

    $ver = & (Join-Path $PSScriptRoot 'release-version.ps1')
    & (Join-Path $PSScriptRoot 'package-runtime.ps1') -Release 'build/windows/x64/runner/Release' `
        -RuntimeRoot $runtime -WebRtcRoot $env:FLUTTER_WEBRTC_LIBWEBRTC_DIR -Output 'build/packages' -Version $ver
} finally {
    Pop-Location
}
