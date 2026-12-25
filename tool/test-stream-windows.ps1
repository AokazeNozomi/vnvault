#Requires -Version 7.0
[CmdletBinding()]
param(
    [ValidateSet('Playback', 'WebSocket', 'WebRTC')]
    [string[]]$Test = @('Playback'),
    [switch]$NoPub
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if (!$IsWindows) { throw 'Run this probe on Windows x64.' }

[string[]]$targets = foreach ($case in $Test) {
    switch ($case) {
        'Playback' { 'integration_test/playback_test.dart' }
        'WebSocket' {
            if (!$env:VNVAULT_TEST_HOST -or !$env:SELKIES_USER -or !$env:SELKIES_PASSWORD) {
                throw 'Set VNVAULT_TEST_HOST, SELKIES_USER and SELKIES_PASSWORD for a disposable session.'
            }
            'integration_test/host_test.dart'
        }
        'WebRTC' {
            if (!$env:VNVAULT_TEST_RTC -or (!$env:SELKIES_TOKEN -and (!$env:SELKIES_USER -or !$env:SELKIES_PASSWORD))) {
                throw 'Set VNVAULT_TEST_RTC and either SELKIES_TOKEN or the Basic credentials.'
            }
            'integration_test/webrtc_test.dart'
        }
    }
}
if (!$targets) { throw 'Select at least one test.' }
$sdk = $env:GSTREAMER_1_0_ROOT_MSVC_X86_64
if (!$sdk -or !(Test-Path -LiteralPath (Join-Path $sdk 'include/gstreamer-1.0/gst/gst.h'))) {
    throw 'Set GSTREAMER_1_0_ROOT_MSVC_X86_64 to the MSVC x64 development SDK.'
}
$inspect = Join-Path $sdk 'bin/gst-inspect-1.0.exe'
if (!(Test-Path -LiteralPath $inspect)) {
    $inspect = (Get-Command gst-inspect-1.0.exe -CommandType Application | Select-Object -First 1).Source
}
$bin = Split-Path $inspect -Parent
$runtime = Split-Path $bin -Parent
$spec = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'package-runtime.json') -Raw -Encoding utf8 | ConvertFrom-Json
$temp = (Get-Item -LiteralPath ([IO.Path]::GetTempPath())).FullName
$name = 'vnvault-stream-' + [guid]::NewGuid()
$work = Join-Path $temp $name
$plugins = Join-Path $work 'plugins'
$saved = @{}
$passed = $false
Push-Location -LiteralPath (Join-Path $PSScriptRoot '../apps/stream_probe')
try {
    New-Item -ItemType Directory -Path $plugins | Out-Null
    foreach ($plugin in $spec.plugins) {
        Copy-Item -LiteralPath (Join-Path $runtime "lib/gstreamer-1.0/gst$plugin.dll") -Destination $plugins
    }

    # Limit discovery before starting even gst-inspect. A shared registry can
    # otherwise bring unrelated SDK plugins back into the integration runner.
    $settings = @{
        PATH = "$bin;$env:PATH"
        GST_PLUGIN_PATH = $null
        GST_PLUGIN_PATH_1_0 = $null
        GST_PLUGIN_SYSTEM_PATH = $plugins
        GST_PLUGIN_SYSTEM_PATH_1_0 = $plugins
        GST_REGISTRY = (Join-Path $work 'registry.bin')
        GST_REGISTRY_1_0 = (Join-Path $work 'registry.bin')
        GST_PLUGIN_SCANNER = (Join-Path $runtime 'libexec/gstreamer-1.0/gst-plugin-scanner.exe')
        GST_PLUGIN_SCANNER_1_0 = (Join-Path $runtime 'libexec/gstreamer-1.0/gst-plugin-scanner.exe')
        FLUTTER_WEBRTC_LIBWEBRTC_DIR = $env:FLUTTER_WEBRTC_LIBWEBRTC_DIR
    }
    foreach ($key in $settings.Keys) {
        $saved[$key] = [Environment]::GetEnvironmentVariable($key, 'Process')
        [Environment]::SetEnvironmentVariable($key, $settings[$key], 'Process')
    }
    $version = & $inspect --version
    if ($LASTEXITCODE -ne 0 -or ($version -join ' ') -notmatch [regex]::Escape($spec.gstreamer)) {
        throw "Expected GStreamer $($spec.gstreamer) from the runtime manifest."
    }
    if (!$NoPub) {
        & flutter pub get --enforce-lockfile
        if ($LASTEXITCODE -ne 0) { throw 'Dependency resolution failed.' }
    }
    if (!$env:FLUTTER_WEBRTC_LIBWEBRTC_DIR) { & (Join-Path $PSScriptRoot 'package-webrtc.ps1') }
    Write-Output "Testing with GStreamer $($spec.gstreamer) and $($spec.plugins.Count) release plugins."
    & flutter test --no-pub @targets -d windows --reporter expanded
    if ($LASTEXITCODE -ne 0) { throw 'Streaming integration test failed.' }
    if ($Test -contains 'Playback') {
        # Use the CMake binary selected by Flutter, even if another toolchain
        # appears first on PATH. Keep the release plugin allowlist active.
        $build = 'build/windows/x64'
        $cache = Get-Content -LiteralPath "$build/CMakeCache.txt" -Encoding utf8
        $cmake = ($cache | Where-Object { $_ -like 'CMAKE_COMMAND:INTERNAL=*' }) -replace '^CMAKE_COMMAND:INTERNAL=', ''
        if (!$cmake -or !(Test-Path -LiteralPath $cmake -PathType Leaf)) {
            throw 'Could not find the CMake executable selected by Flutter.'
        }
        & $cmake --build $build --config Debug --target gstreamer_color_test
        if ($LASTEXITCODE -ne 0) { throw 'Color test build failed.' }
        & "$build/native-tests/Debug/gstreamer_color_test.exe" 'assets/bars.h264'
        if ($LASTEXITCODE -ne 0) { throw 'Decoded color range check failed.' }
    }
    $passed = $true
} finally {
    Pop-Location
    foreach ($key in $saved.Keys) {
        [Environment]::SetEnvironmentVariable($key, $saved[$key], 'Process')
    }
    if (Test-Path -LiteralPath $work) {
        $resolved = (Resolve-Path -LiteralPath $work).Path
        if ($resolved -eq (Join-Path $temp $name)) {
            # Flutter can return just before Windows releases the plugin DLLs.
            $cleanup = [Diagnostics.Stopwatch]::StartNew()
            while ($true) {
                try {
                    Remove-Item -LiteralPath $resolved -Recurse -Force
                    break
                } catch {
                    if (!(Test-Path -LiteralPath $resolved)) { break }
                    if ($cleanup.Elapsed.TotalSeconds -ge 30) {
                        if ($passed) { throw }
                        # Preserve the original test failure if the runner
                        # still holds its DLLs after an unsuccessful run.
                        Write-Warning "Windows still holds files in $resolved"
                        break
                    }
                    Start-Sleep -Milliseconds 250
                }
            }
        }
    }
}
