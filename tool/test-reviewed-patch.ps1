#Requires -Version 7.4
# Native byte pipelines require PowerShell 7.4. Both images must already exist.
param(
    [Parameter(Mandatory)][ValidatePattern('^[a-zA-Z0-9]')][string]$WineImage,
    [ValidatePattern('^[a-zA-Z0-9]')][string]$DartImage = 'dart:3.14.0-sdk'
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$repo = Split-Path -Parent $PSScriptRoot
$compiler = (Get-Command x86_64-w64-mingw32-gcc -CommandType Application).Source
$config = Get-Content -LiteralPath "$repo/.dart_tool/package_config.json" -Raw -Encoding utf8 | ConvertFrom-Json
$run = @(
    'run', '--rm', '--pull=never', '--network=none', '--read-only', '--init',
    '--user=1000:10000', '--cap-drop=ALL', '--security-opt=no-new-privileges',
    '--tmpfs=/tmp:rw,exec,nosuid,nodev,mode=1777,size=2g', '--workdir=/tmp',
    '--entrypoint=/bin/bash', '-i'
)
$stage = [IO.Directory]::CreateTempSubdirectory('vnvault-patch-')
try {
    # Send only the CLI and its resolved Dart dependencies to the compiler.
    $build = Join-Path $stage.FullName build
    $packages = foreach ($name in 'vnvault_server', 'crypto', 'typed_data', 'collection', 'path') {
        $package = $config.packages | Where-Object name -EQ $name
        if (!$package) { throw "Missing resolved package $name" }
        $dir = Join-Path $build $name
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        if ($name -eq 'vnvault_server') {
            foreach ($file in 'bin/prepare_patch.dart', 'lib/src/builds/reviewed_patch.dart', 'lib/src/builds/paths.dart') {
                $destination = Join-Path $dir $file
                New-Item -ItemType Directory -Path (Split-Path -Parent $destination) -Force | Out-Null
                Copy-Item -LiteralPath "$repo/apps/vnvault_server/$file" -Destination $destination
            }
        } else {
            $root = ([uri]$package.rootUri).LocalPath
            Copy-Item -LiteralPath "$root/lib" -Destination $dir -Recurse
        }
        $package.rootUri = "$name/"
        $package
    }
    @{configVersion = 2; packages = $packages} | ConvertTo-Json -Depth 4 |
        Set-Content -LiteralPath "$build/packages.json" -Encoding utf8
    $compile = @'
umask 077
mkdir source && cd source
tar xf -
HOME=/tmp dart compile exe --packages=packages.json vnvault_server/bin/prepare_patch.dart -o /tmp/prepare_patch >&2
cat /tmp/prepare_patch
'@
    tar -cf - -C $build . | docker @run $DartImage -ceu ($compile.Replace("`r", '')) > "$stage/prepare_patch"
    & $compiler -Wall -Wextra -Werror -mwindows -O2 -static -s '-Wl,--no-insert-timestamp' -o "$stage/fixture.exe" "$PSScriptRoot/fixtures/reviewed_patch.c"
    Copy-Item -LiteralPath "$PSScriptRoot/fixtures/reviewed_patch.sh" -Destination $stage.FullName

    # No bind mounts, caller environment, shared display or real installer.
    $check = @'
umask 077
mkdir check && cd check
tar xf -
chmod u+x prepare_patch
mkdir home runtime
exec env -i PATH=/usr/bin:/bin HOME="$PWD/home" XDG_RUNTIME_DIR="$PWD/runtime" LANG=C.UTF-8 \
  timeout 180 xvfb-run -a -s '-screen 0 1024x768x24 -nolisten tcp' bash reviewed_patch.sh
'@
    tar -cf - -C $stage.FullName prepare_patch fixture.exe reviewed_patch.sh | docker @run $WineImage -ceu ($check.Replace("`r", ''))
} finally {
    if ($stage.Parent.FullName -eq [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetTempPath()) -and
        $stage.Name.StartsWith('vnvault-patch-')) {
        Remove-Item -LiteralPath $stage.FullName -Recurse -Force
    } else {
        throw 'Cannot verify the temporary workspace for cleanup.'
    }
}
