# Test the extracted ZIP even when CI has no interactive user. Hidden windows
# have no Process.MainWindowHandle, so identify the Flutter window by PID.
[CmdletBinding()]
param([string]$Archive = '')
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($Archive)) {
    $ver = & (Join-Path $PSScriptRoot 'release-version.ps1')
    $Archive = Join-Path $PSScriptRoot "../apps/vnvault/build/packages/vnvault-$ver-windows-x64.zip"
}
$zip = (Resolve-Path -LiteralPath $Archive).Path
$actualHash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
$leaf = Split-Path $zip -Leaf
$shaLine = (Get-Content -LiteralPath "$zip.sha256" -Raw -Encoding ascii).TrimEnd("`r", "`n")
if ($shaLine -cne "$actualHash  $leaf") {
    throw 'Package checksum mismatch'
}
Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public static class LauncherWindow {
    delegate bool Callback(IntPtr handle, IntPtr data);
    [DllImport("user32.dll")] static extern bool EnumWindows(Callback callback, IntPtr data);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr handle, out uint pid);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr handle, StringBuilder name, int count);
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr handle, uint message, IntPtr w, IntPtr l);
    public static bool RequestClose(int id) {
        bool sent = false;
        EnumWindows((h, _) => {
            uint pid;
            GetWindowThreadProcessId(h, out pid);
            if (pid != id) return true;
            var name = new StringBuilder(80);
            GetClassName(h, name, name.Capacity);
            if (name.ToString() != "FLUTTER_RUNNER_WIN32_WINDOW") return true;
            sent = PostMessage(h, 0x10, IntPtr.Zero, IntPtr.Zero);
            return false;
        }, IntPtr.Zero);
        return sent;
    }
}
'@
$temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$work = Join-Path $temp "vnvault-close-$([guid]::NewGuid())"
$process = $null
try {
    [IO.Compression.ZipFile]::ExtractToDirectory($zip, $work)
    $bin = Join-Path $work 'bin'
    $info = [Diagnostics.ProcessStartInfo]::new((Join-Path $bin 'vnvault.exe'))
    $info.UseShellExecute = $false
    $info.WindowStyle = 'Hidden'
    $info.WorkingDirectory = $bin
    $info.RedirectStandardError = $true
    $info.RedirectStandardOutput = $true
    foreach ($key in @($info.Environment.Keys)) {
        if ($key -match '^(GST|GSTREAMER|FLUTTER_|VNV_)') { [void]$info.Environment.Remove($key) }
    }
    $info.Environment['PATH'] = "$env:SystemRoot\System32;$env:SystemRoot"
    $profileRoot = Join-Path $work 'profile'
    $info.Environment['USERPROFILE'] = $profileRoot
    $info.Environment['APPDATA'] = Join-Path $profileRoot 'AppData\Roaming'
    $info.Environment['LOCALAPPDATA'] = Join-Path $profileRoot 'AppData\Local'
    foreach ($key in 'APPDATA', 'LOCALAPPDATA') {
        [void][IO.Directory]::CreateDirectory($info.Environment[$key])
    }
    $info.Environment['GST_REGISTRY'] = Join-Path $work 'registry.bin'
    $process = [Diagnostics.Process]::Start($info)
    $stderr = $process.StandardError.ReadToEndAsync()
    $stdout = $process.StandardOutput.ReadToEndAsync()
    if (!$process.WaitForInputIdle(45000) -or $process.WaitForExit(4000)) {
        throw 'Launcher did not reach a stable message loop'
    }
    if (![LauncherWindow]::RequestClose($process.Id)) { throw 'Launcher window not found' }
    if (!$process.WaitForExit(30000)) { throw 'Launcher hung after WM_CLOSE' }
    $output = $stderr.Result + $stdout.Result
    if ($process.ExitCode -ne 0 -or $output -match 'Failed to initialize ShaderLibrary|Unhandled Exception|FATAL:') {
        throw "Launcher startup or shutdown failed ($($process.ExitCode)) $output"
    }
    Write-Output 'Verified ZIP checksum, hidden launcher startup and clean exit on WM_CLOSE.'
} finally {
    if ($process) {
        if (!$process.HasExited) { $process.Kill(); $process.WaitForExit() }
        $process.Dispose()
    }
    if (Test-Path -LiteralPath $work) {
        $resolved = (Resolve-Path -LiteralPath $work).Path
        if ($resolved -eq $work -and (Split-Path $resolved -Parent) -eq $temp -and
            (Split-Path $resolved -Leaf) -match '^vnvault-close-[0-9a-f-]{36}$') {
            Remove-Item -LiteralPath $resolved -Recurse -Force
        }
    }
}
