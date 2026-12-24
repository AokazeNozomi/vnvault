$ErrorActionPreference = 'Stop'
$workspace = [IO.Path]::Combine([IO.Path]::GetTempPath(), [guid]::NewGuid().ToString('N'))
$destination = "$workspace.json"
$games = @(
    @{ InstallDirectory = "$workspace/JP/Episode"; Links = @(@{Url='https://vndb.org/v15'}) }
    @{ InstallDirectory = "$workspace/Bad"; Links = @(@{Url='https://vndb.org/v12'},@{Url='https://vndb.org/v13'}) }
    @{ InstallDirectory = "$workspace/Spoof"; Links = @(@{Url='https://vndb.org.example.org/v12'}) }
    @{ InstallDirectory = "$workspace-other/JP/Episode"; Links = @(@{Url='https://vndb.org/v22'}) }
)
try {
    & "$PSScriptRoot/export_playnite.ps1" -LibraryRoot $workspace -OutputFile $destination -Games $games
    $actual = Get-Content -LiteralPath $destination -Encoding utf8 -Raw
    if ($actual -ne '[{"folder":"JP/Episode","vndbId":"v15"}]') { throw 'Exported unexpected rows' }
} finally {
    if ([IO.File]::Exists($destination)) { Remove-Item -LiteralPath $destination }
}
