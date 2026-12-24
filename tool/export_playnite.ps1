# Run from Playnite's PowerShell console or pass a read-only list of Game objects.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$LibraryRoot,
    [Parameter(Mandatory)][string]$OutputFile,
    [object[]]$Games
)
$ErrorActionPreference = 'Stop'
if (!$PSBoundParameters.ContainsKey('Games')) {
    if ($null -eq $PlayniteApi) { throw 'Run in the Playnite console or provide Games.' }
    $Games = $PlayniteApi.Database.Games
}
if (![IO.Path]::IsPathRooted($LibraryRoot)) { throw 'Use an absolute library folder.' }
$prefix = [IO.Path]::GetFullPath($LibraryRoot).TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
$matchesByFolder = @{}
$ambiguous = @{}
foreach ($game in $Games) {
    $directory = [string]$game.InstallDirectory
    if (!$directory -or ![IO.Path]::IsPathRooted($directory)) { continue }
    $absolute = [IO.Path]::GetFullPath($directory).TrimEnd('\', '/')
    if (!$absolute.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { continue }
    $folder = $absolute.Substring($prefix.Length).Replace('\','/')
    if (!$folder) { continue }
    foreach ($link in $game.Links) {
        if ([string]$link.Url -notmatch '^https?://(?:www\.)?vndb\.org/(v[1-9][0-9]{0,9})/?(?:[?#].*)?$') { continue }
        $vndb = $Matches[1].ToLowerInvariant()
        if ($matchesByFolder.ContainsKey($folder) -and $matchesByFolder[$folder] -ne $vndb) {
            $ambiguous[$folder] = $true
        }
        $matchesByFolder[$folder] = $vndb
    }
}
$rows = @(
    foreach ($key in ($matchesByFolder.Keys | Sort-Object)) {
        if (!$ambiguous.ContainsKey($key)) {
            [ordered]@{folder=$key; vndbId=$matchesByFolder[$key]}
        }
    }
)
$json = ConvertTo-Json -InputObject $rows -Compress
$bytes = [Text.UTF8Encoding]::new($false).GetBytes($json)
if ($rows.Count -gt 2000 -or $bytes.Length -gt 450000) { throw 'Export a smaller selection with -Games.' }
$file = [IO.File]::Open([IO.Path]::GetFullPath($OutputFile), [IO.FileMode]::CreateNew, [IO.FileAccess]::Write)
try { $file.Write($bytes, 0, $bytes.Length) } finally { $file.Dispose() }
Write-Output "Exported $($rows.Count) matches. Skipped $($ambiguous.Count) ambiguous folders."
