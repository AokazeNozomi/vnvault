$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$providers = @(
    @('metadata-vndb', 'VNDB', @('api.vndb.org', 'dl.vndb.org'), 'api.vndb.org', $false, '1.1.0'),
    @('metadata-bangumi', 'Bangumi', @('api.bgm.tv'), $null, $false, '1.0.0'),
    @('metadata-dlsite', 'DLsite', @('www.dlsite.com'), $null, $true, '1.1.0'),
    @('metadata-erogamescape', 'ErogameScape', @(), $null, $true, '1.0.0'),
    @('metadata-steamgriddb', 'SteamGridDB', @('www.steamgriddb.com'), 'www.steamgriddb.com', $false, '1.0.0'),
    @('store-itch', 'itch.io', @('api.itch.io'), 'api.itch.io', $false, '1.2.0'),
    @('store-steam', 'Steam', @('api.steampowered.com', 'store.steampowered.com'), 'api.steampowered.com', $false, '1.3.0'),
    @('store-gog', 'GOG', @('www.gog.com', 'embed.gog.com'), 'www.gog.com', $false, '1.2.0'),
    @('store-dlsite', 'DLsite', @('www.dlsite.com', 'play.dlsite.com'), 'www.dlsite.com', $false, '1.1.0'),
    @('store-denpasoft', 'Denpasoft / Sekai Project', @('denpasoft.com'), 'denpasoft.com', $true, '1.1.0'),
    @('store-jast', 'JAST USA', @('app.jastusa.com'), 'app.jastusa.com', $false, '1.1.0'),
    @('store-mangagamer', 'MangaGamer', @('www.mangagamer.com'), 'www.mangagamer.com', $true, '1.1.0')
)
$rows = foreach ($provider in $providers) {
    $id, $name, $hosts, $authHost, $adult, $version = $provider
    $source = Join-Path $root "sources/$id.js"
    if ([IO.File]::ReadAllText($source).Contains("`r")) {
        throw "Expected LF endings in $source"
    }
    [ordered]@{
        id = $id
        kind = $id.Split('-')[0]
        name = $name
        version = $version
        hosts = @($hosts)
        authHost = $authHost
        isAdult = $adult
        sha256 = (Get-FileHash -Algorithm SHA256 -LiteralPath $source).Hash.ToLowerInvariant()
    }
}
$index = [ordered]@{ schema = 1; extensions = $rows } | ConvertTo-Json -Depth 4
[IO.File]::WriteAllText((Join-Path $root 'index.json'), $index.Replace("`r", '') + "`n", [Text.UTF8Encoding]::new($false))
