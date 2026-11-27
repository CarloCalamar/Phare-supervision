# Tuiles.ps1 — fond de carte zoomable (Plan IGN), relayé et gardé par Phare.
#
# La carte du réseau montre les sites sur le Plan IGN v2 (Géoplateforme,
# Licence Ouverte) jusqu'à l'échelle de la rue. La page ne va jamais sur
# internet : elle demande /api/tuile/z/x/y à Phare, qui va chercher la tuile
# une fois, la garde dans donnees/tuiles et la resert ensuite du disque.
#
# Le serveur web de Phare traite les requêtes une par une : une tuile cherchée
# sur internet (0,2 s) bloquerait l'état du parc pendant qu'on fait défiler la
# carte. Le travail est donc confié à une tâche .NET qui répond elle-même, et
# la boucle principale passe aussitôt à la requête suivante.
#
# Seule la Bretagne est servie (et ses abords), du niveau 5 au niveau 18 :
# Phare n'est pas un relais de cartes pour le monde entier.
#Requires -Version 7.2

if (-not ('PhareTuiles' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

public static class PhareTuiles
{
    static readonly HttpClient Client = Creer();
    static readonly SemaphoreSlim Limite = new SemaphoreSlim(6);
    static HttpClient Creer()
    {
        var c = new HttpClient(new SocketsHttpHandler { PooledConnectionLifetime = TimeSpan.FromMinutes(5), MaxConnectionsPerServer = 6 });
        c.Timeout = TimeSpan.FromSeconds(10);
        c.DefaultRequestHeaders.UserAgent.ParseAdd("Phare-supervision/1.0");
        return c;
    }

    // Répond à la requête en tâche de fond ; rend la main tout de suite.
    public static void Servir(HttpListenerContext ctx, string url, string chemin)
    {
        Task.Run(() => ServirAsync(ctx, url, chemin, "image/png"));
    }
    // (les photos aériennes sont en JPEG)
    public static void Servir(HttpListenerContext ctx, string url, string chemin, string type)
    {
        Task.Run(() => ServirAsync(ctx, url, chemin, string.IsNullOrEmpty(type) ? "image/png" : type));
    }

    static async Task ServirAsync(HttpListenerContext ctx, string url, string chemin, string type)
    {
        byte[] corps = null; int code = 502;
        try
        {
            if (File.Exists(chemin)) corps = await File.ReadAllBytesAsync(chemin).ConfigureAwait(false);
            else
            {
                await Limite.WaitAsync().ConfigureAwait(false);
                try
                {
                    if (File.Exists(chemin)) corps = await File.ReadAllBytesAsync(chemin).ConfigureAwait(false);
                    else
                    {
                        using (var rep = await Client.GetAsync(url).ConfigureAwait(false))
                        {
                            var ct = rep.Content.Headers.ContentType != null ? rep.Content.Headers.ContentType.MediaType : "";
                            if (rep.IsSuccessStatusCode && ct != null && ct.StartsWith("image/"))
                            {
                                corps = await rep.Content.ReadAsByteArrayAsync().ConfigureAwait(false);
                                Directory.CreateDirectory(Path.GetDirectoryName(chemin));
                                var tmp = chemin + "." + Guid.NewGuid().ToString("N") + ".tmp";
                                await File.WriteAllBytesAsync(tmp, corps).ConfigureAwait(false);
                                File.Move(tmp, chemin, true);
                            }
                            else code = (rep.StatusCode == HttpStatusCode.NotFound) ? 404 : 502;
                        }
                    }
                }
                finally { Limite.Release(); }
            }
        }
        catch { corps = null; }
        try
        {
            var r = ctx.Response;
            var b = corps ?? Encoding.UTF8.GetBytes("tuile indisponible");
            r.StatusCode = corps != null ? 200 : code;
            r.ContentType = corps != null ? type : "text/plain; charset=utf-8";
            r.Headers["Cache-Control"] = corps != null ? "public, max-age=2592000" : "no-store";
            r.ContentLength64 = b.Length;
            await r.OutputStream.WriteAsync(b, 0, b.Length).ConfigureAwait(false);
            r.OutputStream.Close();
        }
        catch { try { ctx.Response.Abort(); } catch { } }
    }
}
'@ -ErrorAction Stop
}

# Bretagne et ses abords (longitudes, latitudes) : la seule zone servie.
$script:CADRE_TUILES = @{ lonMin = -5.6; lonMax = -0.9; latMin = 46.9; latMax = 49.2 }

# /api/tuile/z/x/y (Plan IGN) ou /api/tuile/ortho/z/x/y (photos aériennes de
# l'IGN, la « vue satellite » — 03/11) -> adresse de la tuile chez l'IGN, chemin
# dans le cache et type, ou $null si la demande sort des clous (niveau,
# coordonnées, zone).
function Get-TuileDemandee {
    param([string]$Chemin, [string]$DossierCache)
    $m = [regex]::Match($Chemin, '^/api/tuile/(?:(ortho)/)?(\d{1,2})/(\d{1,7})/(\d{1,7})$')
    if (-not $m.Success) { return $null }
    $ortho = $m.Groups[1].Success
    $z = [int]$m.Groups[2].Value; $x = [int]$m.Groups[3].Value; $y = [int]$m.Groups[4].Value
    if ($z -lt 5 -or $z -gt 18) { return $null }
    $n = [math]::Pow(2, $z)
    $c = $script:CADRE_TUILES
    $xMin = [math]::Floor(($c.lonMin + 180) / 360 * $n); $xMax = [math]::Floor(($c.lonMax + 180) / 360 * $n)
    $ty = { param($lat) $r = $lat * [math]::PI / 180; [math]::Floor((1 - [math]::Log([math]::Tan($r) + 1 / [math]::Cos($r)) / [math]::PI) / 2 * $n) }
    $yMin = & $ty $c.latMax; $yMax = & $ty $c.latMin
    if ($x -lt $xMin -or $x -gt $xMax -or $y -lt $yMin -or $y -gt $yMax) { return $null }
    if ($ortho) {
        return @{
            url    = "https://data.geopf.fr/wmts?SERVICE=WMTS&REQUEST=GetTile&VERSION=1.0.0&LAYER=ORTHOIMAGERY.ORTHOPHOTOS&STYLE=normal&TILEMATRIXSET=PM&TILEMATRIX=$z&TILEROW=$y&TILECOL=$x&FORMAT=image/jpeg"
            chemin = [IO.Path]::Combine($DossierCache, 'ortho', "$z", "$x", "$y.jpg")
            type   = 'image/jpeg'
        }
    }
    return @{
        url    = "https://data.geopf.fr/wmts?SERVICE=WMTS&REQUEST=GetTile&VERSION=1.0.0&LAYER=GEOGRAPHICALGRIDSYSTEMS.PLANIGNV2&STYLE=normal&TILEMATRIXSET=PM&TILEMATRIX=$z&TILEROW=$y&TILECOL=$x&FORMAT=image/png"
        chemin = [IO.Path]::Combine($DossierCache, "$z", "$x", "$y.png")
        type   = 'image/png'
    }
}
