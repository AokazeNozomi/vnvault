# Invoked in a disposable PowerShell process so that ambient DLLs, registry
# entries and SDK search paths cannot mask an incomplete Windows package.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Bundle)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath $Bundle).Path
$spec = Get-Content -LiteralPath (Join-Path $root 'licenses/package-runtime.json') -Raw -Encoding utf8 | ConvertFrom-Json
$env:PATH = "$env:SystemRoot\System32;$env:SystemRoot"
foreach ($variable in Get-ChildItem Env:) {
    if ($variable.Name -match '^(GST|GSTREAMER|FLUTTER_WEBRTC|GI_TYPELIB)') {
        [Environment]::SetEnvironmentVariable($variable.Name, $null, 'Process')
    }
}
$env:GST_REGISTRY = Join-Path $root 'test-registry.bin'
$env:LC_ALL = 'C'
Set-Location -LiteralPath $root
$inspect = Join-Path $root 'bin/gst-inspect-1.0.exe'
$version = & $inspect --version
if ($LASTEXITCODE -ne 0 -or ($version -join ' ') -notmatch [regex]::Escape($spec.gstreamer)) {
    throw 'Unexpected or unavailable bundled GStreamer version.'
}

# Limit DLL resolution to each plugin's application directory and System32.
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class PackageLoader {
  [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
  public static extern IntPtr LoadLibraryEx(string filename, IntPtr file, uint flags);
}
'@
foreach ($name in 'gstreamer_flutter_plugin.dll','flutter_webrtc_plugin.dll','gamepads_windows_plugin.dll','sqlite3.dll') {
    $module = [PackageLoader]::LoadLibraryEx((Join-Path $root "bin/$name"), [IntPtr]::Zero, 0x900)
    if ($module -eq [IntPtr]::Zero) {
        throw "Cannot load packaged $name. Win32 error $([Runtime.InteropServices.Marshal]::GetLastWin32Error())"
    }
}

$prefix = (Resolve-Path -LiteralPath 'lib/gstreamer-1.0').Path + '\'
foreach ($name in 'appsrc','appsink','capsfilter','h264parse','avdec_h264','opusdec','videoconvert',
        'audioconvert','audioresample','autoaudiosink','wasapi2sink','wasapisink','directsoundsink','d3d11') {
    $details = (& $inspect $name) -join [Environment]::NewLine
    if ($LASTEXITCODE -ne 0 -or !$details.Replace('/','\').Contains($prefix, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Unable to resolve $name from packaged plugins"
    }
}
Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../apps/stream_probe/assets/bars.h264') -Destination $root
& (Join-Path $root 'bin/gst-launch-1.0.exe') -q filesrc location=bars.h264 '!' h264parse '!' avdec_h264 '!' videoconvert '!' 'video/x-raw,format=RGBA' '!' filesink location=decoded.rgba
if ($LASTEXITCODE -ne 0 -or (Get-Item -LiteralPath 'decoded.rgba').Length -ne (1280 * 800 * 4)) {
    throw 'The extracted package did not decode the expected 1280x800 RGBA test frame.'
}
Write-Output "Verified isolated GStreamer $($spec.gstreamer), including software H.264 playback, D3D11 plugin, Opus and Windows sinks."
