Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$pubspec = Join-Path $PSScriptRoot '../apps/vnvault/pubspec.yaml'
if (!(Test-Path -LiteralPath $pubspec -PathType Leaf)) {
    throw "Missing pubspec: $pubspec"
}

$raw = $null
foreach ($line in Get-Content -LiteralPath $pubspec -Encoding utf8) {
    $clean = $line.TrimEnd("`r")
    if ($clean -match '^\s*version\s*:\s*([^\s#]+)') {
        $raw = $Matches[1]
        break
    }
}

if ([string]::IsNullOrWhiteSpace($raw)) {
    throw "Missing version in $pubspec"
}

$ver = $raw.Split('+')[0]
$semverPattern = '^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*)?$'
if ($ver -cnotmatch $semverPattern) {
    throw "Invalid version in ${pubspec}: $raw"
}

Write-Output $ver
