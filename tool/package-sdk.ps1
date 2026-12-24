# Extract the MSVC x64 SDK into a fresh job-local directory. This does not
# register installers, alter PATH outside this job, or redistribute GStreamer.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
if ($env:GITHUB_ACTIONS -ne 'true') { throw 'SDK extraction is a CI-only step.' }
$base = Join-Path $env:RUNNER_TEMP ("gst-" + [Guid]::NewGuid())
$target = Join-Path $base 'sdk'
New-Item -ItemType Directory -Path $target | Out-Null
$checksums = @{
    'gstreamer-1.0-msvc-x86_64-1.26.11.msi' = '31cbc21fa0950b5c1e79c80959b2799805cb05a7a35953a13a9f790776137605'
    'gstreamer-1.0-devel-msvc-x86_64-1.26.11.msi' = 'af0a0720692052aaf5fb0cf2847ef34a87016ef0f914328d516f049e6c86f587'
}
foreach ($name in $checksums.Keys) {
    $msi = Join-Path $base $name
    & curl.exe --fail --silent --show-error --location --retry 3 --max-time 600 --output $msi "https://gstreamer.freedesktop.org/data/pkg/windows/1.26.11/msvc/$name"
    if ($LASTEXITCODE -ne 0) { throw "Download failed for $name" }
    if ((Get-FileHash -LiteralPath $msi -Algorithm SHA256).Hash -ne $checksums[$name]) {
        throw "SDK digest mismatch for $name"
    }
    $job = Start-Process -FilePath 'msiexec.exe' -WindowStyle Hidden -Wait -PassThru -ArgumentList @(
        '/a', ('"{0}"' -f $msi), '/qn', ('TARGETDIR="{0}"' -f $target)
    )
    if ($job.ExitCode -ne 0) { throw "Extraction failed for $name, code $($job.ExitCode)" }
}
$root = Join-Path $target 'PFiles64/gstreamer/1.0/msvc_x86_64'
if (!(Test-Path -LiteralPath (Join-Path $root 'bin/gst-inspect-1.0.exe'))) {
    throw 'GStreamer x64 runtime missing'
}
"GSTREAMER_1_0_ROOT_MSVC_X86_64=$root" | Add-Content -LiteralPath $env:GITHUB_ENV -Encoding utf8
(Join-Path $root 'bin') | Add-Content -LiteralPath $env:GITHUB_PATH -Encoding utf8
