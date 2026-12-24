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
foreach ($element in 'appsrc','appsink','h264parse','avdec_h264','opusdec','videoconvert','audioconvert','audioresample') {
    & gst-inspect-1.0.exe $element | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Missing GStreamer runtime element $element" }
}

Push-Location -LiteralPath $app
try {
    if (!$NoPub) {
        & $Flutter pub get --enforce-lockfile
        if ($LASTEXITCODE -ne 0) { throw 'Dependency resolution failed.' }
    }
    & $Flutter build windows --release --no-pub
    if ($LASTEXITCODE -ne 0) { throw 'Windows release build failed.' }

    $bundle = (Resolve-Path -LiteralPath 'build/windows/x64/runner/Release').Path
    foreach ($file in 'vnvault.exe','flutter_windows.dll','gstreamer_flutter_plugin.dll','flutter_webrtc_plugin.dll','libwebrtc.dll','gamepads_windows_plugin.dll','data/app.so','data/icudtl.dat','data/flutter_assets/AssetManifest.bin') {
        if (!(Test-Path -LiteralPath (Join-Path $bundle $file) -PathType Leaf)) {
            throw "Incomplete Windows release. Missing $file"
        }
    }

    $output = [System.IO.Directory]::CreateDirectory((Join-Path $app 'build/packages')).FullName
    $archive = Join-Path $output 'vnvault-windows-x64.zip'
    $files = @(Get-ChildItem -LiteralPath $bundle | Where-Object { $_.PSIsContainer -or $_.Extension -in '.dll','.exe' })
    Compress-Archive -LiteralPath $files.FullName -DestinationPath $archive -Force
    $digest = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant()
    "$digest  vnvault-windows-x64.zip" | Set-Content -LiteralPath "$archive.sha256" -Encoding ascii
    Write-Output "$archive  $digest"
} finally {
    Pop-Location
}
