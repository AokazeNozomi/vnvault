$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$providers = @(
    @('metadata-vndb', 'VNDB', 'api.vndb.org', $false),
    @('metadata-bangumi', 'Bangumi', 'api.bgm.tv', $false),
    @('metadata-dlsite', 'DLsite', 'www.dlsite.com', $true),
    @('metadata-erogamescape', 'ErogameScape', '', $true),
    @('metadata-steamgriddb', 'SteamGridDB', 'www.steamgriddb.com', $false),
    @('store-itch', 'itch.io', 'api.itch.io', $false),
    @('store-steam', 'Steam', 'api.steampowered.com', $false),
    @('store-gog', 'GOG', 'www.gog.com', $false),
    @('store-dlsite', 'DLsite', '', $false),
    @('store-denpasoft', 'Denpasoft / Sekai Project', '', $true),
    @('store-jast', 'JAST USA', '', $false),
    @('store-mangagamer', 'MangaGamer', '', $false)
)
$rows = foreach ($provider in $providers) {
    $id, $name, $origin, $adult = $provider
    $source = Join-Path $root "sources/$id.js"
    if ([IO.File]::ReadAllText($source).Contains("`r")) {
        throw "Expected LF endings in $source"
    }
    $row = [ordered]@{
        id = $id
        kind = $id.Split('-')[0]
        name = $name
        version = if ($id -in 'metadata-dlsite','metadata-vndb','store-itch','store-gog','store-steam') { '1.1.0' } else { '1.0.0' }
        hosts = @()
        authHost = $null
        isAdult = $adult
        sha256 = (Get-FileHash -Algorithm SHA256 -LiteralPath $source).Hash.ToLowerInvariant()
    }
    if ($origin) {
        $row.hosts = @($origin)
        if ($id -eq 'metadata-vndb') { $row.hosts += 'dl.vndb.org' }
        if ($id -notin 'metadata-bangumi','metadata-dlsite') { $row.authHost = $origin }
    }
    $row
}
$index = [ordered]@{ schema = 1; extensions = $rows } | ConvertTo-Json -Depth 4
[IO.File]::WriteAllText((Join-Path $root 'index.json'), $index.Replace("`r", '') + "`n", [Text.UTF8Encoding]::new($false))
