# Repackage an existing Flutter x64 release. The output layout follows
# GStreamer's relocatable Windows prefix (bin, lib, libexec).
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Release,
    [Parameter(Mandatory)][string]$RuntimeRoot,
    [Parameter(Mandatory)][string]$WebRtcRoot,
    [Parameter(Mandatory)][string]$Output,
    [string]$Version = ''
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ver = if ([string]::IsNullOrWhiteSpace($Version)) {
    & (Join-Path $PSScriptRoot 'release-version.ps1')
} else {
    $Version.Trim()
}
$semverPattern = '^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*)?$'
if ($ver -cnotmatch $semverPattern) {
    throw "Invalid release version: $ver"
}
$manifest = Join-Path $PSScriptRoot 'package-runtime.json'
$spec = Get-Content -LiteralPath $manifest -Raw -Encoding utf8 | ConvertFrom-Json
$bundle = (Resolve-Path -LiteralPath $Release).Path
$runtime = (Resolve-Path -LiteralPath $RuntimeRoot).Path
$rtc = (Resolve-Path -LiteralPath $WebRtcRoot).Path
$outPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Output)
$target = [System.IO.Directory]::CreateDirectory($outPath).FullName
$archiveName = "vnvault-$ver-windows-x64.zip"
$archive = Join-Path $target $archiveName
$work = Join-Path ([System.IO.Path]::GetTempPath()) ('vnvault-package-' + [Guid]::NewGuid())
New-Item -ItemType Directory -Path $work | Out-Null

try {
    $stage = Join-Path $work 'bundle'
    $bin = Join-Path $stage 'bin'
    $plugins = Join-Path $stage 'lib/gstreamer-1.0'
    $scanner = Join-Path $stage 'libexec/gstreamer-1.0'
    $notices = Join-Path $stage 'licenses'
    foreach ($path in $bin,$plugins,$scanner,$notices) {
        New-Item -ItemType Directory -Path $path | Out-Null
    }
    # Only include launcher output. Leftover DLLs from unrelated local
    # experiments must not hide a dependency missing in CI.
    foreach ($file in 'vnvault.exe','flutter_windows.dll','gstreamer_flutter_plugin.dll','flutter_webrtc_plugin.dll',
            'libwebrtc.dll','gamepads_windows_plugin.dll','dartjni.dll','sqlite3.dll') {
        Copy-Item -LiteralPath (Join-Path $bundle $file) -Destination $bin
    }
    Copy-Item -LiteralPath (Join-Path $bundle 'data') -Destination $bin -Recurse
    foreach ($file in 'data/app.so','data/icudtl.dat','data/flutter_assets/AssetManifest.bin') {
        if (!(Test-Path -LiteralPath (Join-Path $bin $file) -PathType Leaf)) {
            throw "Incomplete Flutter output. Missing $file"
        }
    }
    if ((Get-FileHash -LiteralPath (Join-Path $rtc 'lib/libwebrtc.dll')).Hash -ne
            (Get-FileHash -LiteralPath (Join-Path $bin 'libwebrtc.dll')).Hash) {
        throw 'The prebuilt WebRTC SDK does not match this release.'
    }
    Copy-Item -LiteralPath (Join-Path $rtc 'LICENSE') -Destination (Join-Path $notices 'libwebrtc.txt')
    foreach ($dll in $spec.dlls) {
        Copy-Item -LiteralPath (Join-Path $runtime "bin/$dll.dll") -Destination $bin
    }
    foreach ($plugin in $spec.plugins) {
        Copy-Item -LiteralPath (Join-Path $runtime "lib/gstreamer-1.0/gst$plugin.dll") -Destination $plugins
    }
    Copy-Item -LiteralPath (Join-Path $runtime 'libexec/gstreamer-1.0/gst-plugin-scanner.exe') -Destination $scanner

    # The runtime MSI omits most notices. Ship independently verified copies
    # so assembling a release does not depend on third-party site uptime.
    Copy-Item -LiteralPath $manifest -Destination $notices
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'package-notices.md') -Destination (Join-Path $stage 'README.md')
    foreach ($license in $spec.licenses) {
        $file = Join-Path $PSScriptRoot ("licenses/" + $license.name + '.txt')
        if ((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $license.sha256) {
            throw "License digest mismatch for $($license.name)"
        }
        Copy-Item -LiteralPath $file -Destination $notices
    }

    $candidate = Join-Path $work 'candidate.zip'
    [System.IO.Compression.ZipFile]::CreateFromDirectory($stage, $candidate)
    $check = Join-Path $work 'Extracted release'
    [System.IO.Compression.ZipFile]::ExtractToDirectory($candidate, $check)
    # Test only the extracted files. The diagnostic tools are absent from
    # the delivered archive and use the same prefix as the app.
    foreach ($tool in 'gst-inspect-1.0.exe','gst-launch-1.0.exe') {
        Copy-Item -LiteralPath (Join-Path $runtime "bin/$tool") -Destination (Join-Path $check 'bin')
    }
    & pwsh.exe -NoProfile -File (Join-Path $PSScriptRoot 'package-verify.ps1') -Bundle $check
    if ($LASTEXITCODE -ne 0) { throw 'Isolated Windows runtime check failed.' }

    Copy-Item -LiteralPath $candidate -Destination $archive -Force
    $digest = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant()
    "$digest  $archiveName" | Set-Content -LiteralPath "$archive.sha256" -Encoding ascii
    Write-Output "$archive  $digest"
} finally {
    $resolved = (Resolve-Path -LiteralPath $work).Path
    $temp = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath()).TrimEnd('\')
    if ((Split-Path $resolved -Parent) -eq $temp -and $resolved -eq $work -and
            (Split-Path $resolved -Leaf) -match '^vnvault-package-[0-9a-f-]{36}$') {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
