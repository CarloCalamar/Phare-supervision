# Sondes.ps1 — identification des machines par leurs protocoles.
#
# POURQUOI. Depuis le serveur de Phare, le pare-feu des sites distants
# (FortiGate, inspection par mandataire) accepte la connexion TCP sur 21, 25,
# 80, 110, 143, 443, 445 et 5060 pour N'IMPORTE QUELLE adresse, même vide :
# il complète la poignée de main avant de chercher le vrai serveur. Un simple
# « le port s'ouvre » ne prouve donc rien, et 1 100 machines étaient classées
# « Hôte » ou « Machine Windows » d'après des ports fantômes (mesuré le
# 2026-10-30 sur la production : 352 « PO… » et 173 « PC… » parmi les « Hôte »).
#
# Ici, on CONFIRME un port en parlant son protocole : un serveur réel répond
# (bannière FTP/SMTP/POP/IMAP/SSH, en-tête HTTP, poignée TLS, négociation SMB,
# accusé RDP, liaison RPC, session NetBIOS, réponse SIP) ; l'adresse fantôme,
# elle, se tait puis coupe. Et on profite de la réponse :
#   - SMB : la négociation NTLM livre, sans aucun identifiant, le nom de la
#     machine, son domaine et la version de Windows (10.0.19045 = Windows 10
#     22H2…) — de quoi distinguer un poste d'un serveur sans annuaire ;
#   - HTTP/TLS : le titre de la page et le certificat (une imprimante, un
#     switch, une caméra s'y nomment) ;
#   - UDP 10001 : le protocole de découverte Ubiquiti, auquel chaque switch et
#     chaque borne UniFi répond par son modèle, son nom et son micrologiciel —
#     même en DHCP, hors de la convention .231-.237.
#
# Tout est en lecture : aucune authentification n'est tentée (la session SMB
# s'arrête au défi NTLM), aucune donnée n'est envoyée aux ports d'impression
# (9100, 515 : une imprimante imprimerait ce qu'on lui écrit).
#
# Le travail est fait en C# (Add-Type) : il faut des centaines d'échanges
# concurrents à plusieurs étapes, ce que les tâches .NET font proprement et
# qu'un fil PowerShell ne sait pas enchaîner. Compilé une fois par processus.
#Requires -Version 7.2

if (-not ('PhareSondes' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Net.Security;
using System.Net.Sockets;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;

public static class PhareSondes
{
    // Ports dont on sait confirmer le protocole sans risque. Les autres ne
    // reçoivent jamais d'octet de notre part.
    public static readonly int[] Confirmables = { 21, 22, 23, 25, 80, 110, 135, 139, 143, 443, 445, 631, 3389, 5060, 5985, 5986, 8000, 8080, 8443 };

    static readonly Regex ReTitre = new Regex(@"<title[^>]*>\s*([^<]{1,160})", RegexOptions.IgnoreCase | RegexOptions.Compiled);
    static readonly Regex ReServeur = new Regex(@"^Server:\s*(.{1,120})$", RegexOptions.IgnoreCase | RegexOptions.Multiline | RegexOptions.Compiled);
    static readonly Regex ReAgentSip = new Regex(@"^(?:Server|User-Agent):\s*(.{1,120})$", RegexOptions.IgnoreCase | RegexOptions.Multiline | RegexOptions.Compiled);

    // ------------------------------------------------------------ entrée
    // paires : « ip:port » à confirmer ; ubnt : adresses à interroger sur UDP 10001.
    // Rend une ligne par sonde : ip, port, ok (« 1 »/« 0 ») et ce qu'on a appris.
    public static List<Dictionary<string, string>> Identifier(string[] paires, string[] ubnt, int delaiMs, int concurrence)
    {
        var sortie = new List<Dictionary<string, string>>();
        var taches = new List<Task<Dictionary<string, string>>>();
        var verrou = new SemaphoreSlim(Math.Max(1, concurrence));
        foreach (var p in paires ?? new string[0])
        {
            int i = p.LastIndexOf(':');
            if (i <= 0) continue;
            string ip = p.Substring(0, i);
            int port;
            if (!int.TryParse(p.Substring(i + 1), out port)) continue;
            taches.Add(Borne(verrou, () => Sonder(ip, port, delaiMs)));
        }
        Task<List<Dictionary<string, string>>> tu = null;
        if (ubnt != null && ubnt.Length > 0) tu = Ubiquiti(ubnt, Math.Min(delaiMs, 1500));
        // chaque vague de « concurrence » sondes dure au plus un délai
        int vagues = (taches.Count + Math.Max(1, concurrence) - 1) / Math.Max(1, concurrence);
        try { Task.WaitAll(taches.ToArray(), delaiMs * (vagues + 1) + 2000); } catch { }
        foreach (var t in taches) if (t.Status == TaskStatus.RanToCompletion && t.Result != null) sortie.Add(t.Result);
        if (tu != null) { try { if (tu.Wait(4000)) sortie.AddRange(tu.Result); } catch { } }
        return sortie;
    }

    static async Task<Dictionary<string, string>> Borne(SemaphoreSlim s, Func<Task<Dictionary<string, string>>> f)
    {
        await s.WaitAsync().ConfigureAwait(false);
        try { return await f().ConfigureAwait(false); }
        catch { return null; }
        finally { s.Release(); }
    }

    static Dictionary<string, string> Res(string ip, int port, bool ok)
    {
        var d = new Dictionary<string, string>();
        d["ip"] = ip; d["port"] = port.ToString(); d["ok"] = ok ? "1" : "0";
        return d;
    }

    static async Task<Dictionary<string, string>> Sonder(string ip, int port, int delaiMs)
    {
        var r = Res(ip, port, false);
        using (var cts = new CancellationTokenSource(delaiMs))
        using (var c = new TcpClient())
        {
            try
            {
                c.NoDelay = true;
                await c.ConnectAsync(ip, port, cts.Token).ConfigureAwait(false);
                var flux = c.GetStream();
                switch (port)
                {
                    case 445: await Smb(flux, r, cts.Token).ConfigureAwait(false); break;
                    case 443: case 5986: case 8443: await Tls(flux, ip, r, cts.Token).ConfigureAwait(false); break;
                    case 80: case 631: case 5985: case 8000: case 8080: await Http(flux, ip, r, cts.Token).ConfigureAwait(false); break;
                    case 3389: await Echange(flux, Rdp, b => b.Length >= 4 && b[0] == 3 && b[1] == 0, r, cts.Token).ConfigureAwait(false); break;
                    case 135: await Echange(flux, RpcBind, b => b.Length >= 3 && b[0] == 5 && (b[2] == 0x0C || b[2] == 0x0D), r, cts.Token).ConfigureAwait(false); break;
                    case 139: await Echange(flux, NbSession(), b => b.Length >= 1 && (b[0] == 0x82 || b[0] == 0x83), r, cts.Token).ConfigureAwait(false); break;
                    case 5060: await Sip(flux, ip, r, cts.Token).ConfigureAwait(false); break;
                    default: await Banniere(flux, r, cts.Token).ConfigureAwait(false); break;   // 21, 22, 23, 25, 110, 143
                }
                // (lot 99) une page qui n'est qu'une redirection ne dit rien de l'appareil
                if (port == 80 || port == 8000 || port == 8080) await SuivreRedirection(ip, port, false, r, cts.Token).ConfigureAwait(false);
                else if (port == 443 || port == 8443) await SuivreRedirection(ip, port, true, r, cts.Token).ConfigureAwait(false);
            }
            catch { }
        }
        return r;
    }

    // ------------------------------------------------------ outils d'E/S
    static async Task<byte[]> Lire(NetworkStream f, int max, CancellationToken jt, int attendreFin = 0)
    {
        var tampon = new byte[max]; int n = 0;
        while (n < max)
        {
            int k;
            try { k = await f.ReadAsync(tampon, n, max - n, jt).ConfigureAwait(false); }
            catch { break; }
            if (k <= 0) break;
            n += k;
            if (attendreFin == 0) break;          // un premier paquet suffit
            if (n >= attendreFin) break;
        }
        var b = new byte[n]; Array.Copy(tampon, b, n); return b;
    }
    // ------------------------------------------------------------ SMBv1 (03/11)
    // SMBv1 encore accepté ? Une NÉGOCIATION seule, au dialecte « NT LM 0.12 »,
    // sans session ni authentification (la porte de WannaCry). Un serveur qui l'a
    // désactivé ferme la connexion ou ne choisit aucun dialecte. Rend « oui »,
    // « non » ou « ? » (port fermé, aucune réponse) pour chaque adresse.
    public static Dictionary<string, string> TesterSmb1Lot(string[] ips, int delaiMs, int concurrence)
    {
        var res = new Dictionary<string, string>();
        var verrou = new SemaphoreSlim(Math.Max(1, concurrence));
        var taches = new List<Task<KeyValuePair<string, string>>>();
        foreach (var ip in ips ?? new string[0])
        {
            if (string.IsNullOrWhiteSpace(ip)) continue;
            var a = ip;
            taches.Add(Task.Run(async () =>
            {
                await verrou.WaitAsync().ConfigureAwait(false);
                try { return new KeyValuePair<string, string>(a, await TesterSmb1(a, delaiMs).ConfigureAwait(false)); }
                finally { verrou.Release(); }
            }));
        }
        try { Task.WaitAll(taches.ToArray()); } catch { }
        foreach (var t in taches)
            if (t.Status == TaskStatus.RanToCompletion && !res.ContainsKey(t.Result.Key)) res[t.Result.Key] = t.Result.Value;
        return res;
    }
    static async Task<string> TesterSmb1(string ip, int delaiMs)
    {
        using (var jt = new CancellationTokenSource(delaiMs))
        using (var c = new TcpClient())
        {
            try { await c.ConnectAsync(ip, 445, jt.Token).ConfigureAwait(false); }
            catch { return "?"; }
            try
            {
                var f = c.GetStream();
                var d = new List<byte> { 0x02 }; d.AddRange(Encoding.ASCII.GetBytes("NT LM 0.12")); d.Add(0);
                var m = new List<byte> {
                    0xFF, 0x53, 0x4D, 0x42, 0x72,            // « \xFFSMB », NEGOTIATE
                    0, 0, 0, 0,                              // statut
                    0x18, 0x01, 0xC8,                        // drapeaux ; drapeaux 2 : Unicode, statuts NT, noms longs
                    0, 0, 0, 0, 0, 0, 0, 0, 0, 0,            // PID haut, signature
                    0, 0, 0, 0,                              // réservé, TID
                    0xFF, 0xFE, 0, 0, 0, 0,                  // PID, UID, MID
                    0 };                                     // aucun mot de paramètre
                m.Add((byte)(d.Count & 0xFF)); m.Add((byte)(d.Count >> 8));
                m.AddRange(d);
                var q = Nbss(m.ToArray());
                await f.WriteAsync(q, 0, q.Length, jt.Token).ConfigureAwait(false);
                var rep = await LireNbss(f, jt.Token).ConfigureAwait(false);
                // une réponse SMB1 sans erreur, au dialecte 0 (le seul proposé) : SMBv1 accepté
                if (rep.Length >= 35 && rep[0] == 0xFF && rep[1] == 0x53 && rep[2] == 0x4D && rep[3] == 0x42 && rep[4] == 0x72
                    && BitConverter.ToUInt32(rep, 5) == 0 && rep[32] >= 1 && BitConverter.ToUInt16(rep, 33) == 0) return "oui";
                return "non";
            }
            catch { return "non"; }   // connexion coupée en pleine négociation : refusé
        }
    }
    static async Task<byte[]> LireExact(NetworkStream f, int n, CancellationToken jt)
    {
        var b = new byte[n]; int lu = 0;
        while (lu < n)
        {
            int k = await f.ReadAsync(b, lu, n - lu, jt).ConfigureAwait(false);
            if (k <= 0) throw new Exception("fin");
            lu += k;
        }
        return b;
    }
    static string Imprimable(byte[] b, int max)
    {
        var sb = new StringBuilder();
        foreach (var x in b)
        {
            if (x == 13 || x == 10) { if (sb.Length > 0) break; else continue; }
            if (x >= 32 && x < 127) sb.Append((char)x);
            if (sb.Length >= max) break;
        }
        return sb.ToString().Trim();
    }
    static async Task Echange(NetworkStream f, byte[] envoi, Func<byte[], bool> valide, Dictionary<string, string> r, CancellationToken jt)
    {
        await f.WriteAsync(envoi, 0, envoi.Length, jt).ConfigureAwait(false);
        var b = await Lire(f, 512, jt).ConfigureAwait(false);
        if (b.Length > 0 && valide(b)) r["ok"] = "1";
    }
    static async Task Banniere(NetworkStream f, Dictionary<string, string> r, CancellationToken jt)
    {
        var b = await Lire(f, 512, jt).ConfigureAwait(false);
        if (b.Length > 0) { r["ok"] = "1"; r["banniere"] = Imprimable(b, 100); }
    }

    // ------------------------------------------------------------- HTTP
    static void LireHttp(string texte, Dictionary<string, string> r)
    {
        if (!texte.StartsWith("HTTP/", StringComparison.Ordinal)) return;
        r["ok"] = "1";
        int sp = texte.IndexOf(' ');
        if (sp > 0 && texte.Length >= sp + 4) r["statut"] = texte.Substring(sp + 1, 3);
        var m = ReServeur.Match(texte); if (m.Success) r["serveur"] = m.Groups[1].Value.Trim();
        var t = ReTitre.Match(texte); if (t.Success) r["titre"] = WebUtility.HtmlDecode(t.Groups[1].Value).Trim();
        int loc = texte.IndexOf("\nLocation:", StringComparison.OrdinalIgnoreCase);
        if (loc >= 0) { int fin = texte.IndexOf('\n', loc + 1); if (fin > loc) r["redirige"] = texte.Substring(loc + 10, fin - loc - 10).Trim(); }
        // (lot 104) une page qui renvoie ailleurs SANS en-tête Location : balise meta « refresh » ou script
        // (10.10.35.230 : « secure/ltx_conf.htm », la page d'un serveur série Lantronix)
        else
        {
            var mm = ReMetaRefresh.Match(texte);
            if (!mm.Success) mm = ReScriptCible.Match(texte);
            if (mm.Success) { r["redirige"] = mm.Groups[1].Value.Trim(); r["redirigeMeta"] = "1"; }
        }
    }
    static readonly Regex ReMetaRefresh = new Regex(@"http-equiv\s*=\s*[""']?refresh[""']?[^>]*?url\s*=\s*['""]?([^""'>\s;]{1,200})", RegexOptions.IgnoreCase | RegexOptions.Compiled);
    static readonly Regex ReScriptCible = new Regex(@"(?:location\.(?:href|replace)\s*(?:=|\()\s*|sTargetURL\s*=\s*)[""']([^""'\s]{1,200})[""']", RegexOptions.IgnoreCase | RegexOptions.Compiled);
    static byte[] RequeteHttp(string ip) { return RequeteHttp(ip, "/"); }
    static byte[] RequeteHttp(string ip, string chemin)
    {
        return Encoding.ASCII.GetBytes("GET " + chemin + " HTTP/1.0\r\nHost: " + ip + "\r\nUser-Agent: Phare-supervision\r\nAccept: text/html,*/*\r\nConnection: close\r\n\r\n");
    }

    // ------------------------------------------------- redirection suivie (lot 99)
    // 10.10.22.246 répondait « 302 Found » vers /annuaire/ : le titre « e-diatonis ASx
    // P12 - Service Annuaire », qui dit tout de l'appareil, était derrière. On lit la
    // page vers laquelle l'appareil renvoie, à condition qu'elle reste sur la MÊME
    // machine, le même port et le même protocole (jamais un autre hôte), deux sauts au
    // plus, sous le délai de la sonde ; un simple GET, rien n'est envoyé d'autre.
    static string CheminLocal(string ip, int port, string location, bool tls)
    {
        if (string.IsNullOrWhiteSpace(location)) return null;
        location = location.Trim();
        string chemin;
        if (location.StartsWith("/", StringComparison.Ordinal) && !location.StartsWith("//", StringComparison.Ordinal)) chemin = location;
        // (lot 104) un chemin relatif sans « / » ni protocole (« secure/ltx_conf.htm ») : relatif à la racine, d'où vient la page
        else if (location.IndexOf("://", StringComparison.Ordinal) < 0 && !location.StartsWith("//", StringComparison.Ordinal) && Regex.IsMatch(location, @"^[A-Za-z0-9_.\-]")) chemin = "/" + location;
        else
        {
            Uri u;
            if (!Uri.TryCreate(location, UriKind.Absolute, out u)) return null;
            if (!string.Equals(u.Scheme, tls ? "https" : "http", StringComparison.OrdinalIgnoreCase)) return null;
            if (!string.Equals(u.Host, ip, StringComparison.OrdinalIgnoreCase) || u.Port != port) return null;
            chemin = u.PathAndQuery;
        }
        if (chemin.Length == 0 || chemin.Length > 300) return null;
        foreach (var ch in chemin) if (ch <= 32 || ch >= 127) return null;
        return chemin;
    }
    static async Task<byte[]> LireTout(Stream f, int max, CancellationToken jt)
    {
        var tampon = new byte[max]; int n = 0;
        while (n < max)
        {
            int k;
            try { k = await f.ReadAsync(tampon, n, max - n, jt).ConfigureAwait(false); }
            catch { break; }
            if (k <= 0) break;
            n += k;
        }
        var b = new byte[n]; Array.Copy(tampon, b, n); return b;
    }
    static readonly Regex ReTitreRedirection = new Regex(@"^(30\d|moved|found|redirect)", RegexOptions.IgnoreCase | RegexOptions.Compiled);
    static async Task SuivreRedirection(string ip, int port, bool tls, Dictionary<string, string> r, CancellationToken jt)
    {
        string statut;
        bool parMeta = r.ContainsKey("redirigeMeta");   // (lot 104) renvoi par balise meta ou script, statut 200
        if (!parMeta && (!r.TryGetValue("statut", out statut) || statut == null || !statut.StartsWith("30", StringComparison.Ordinal))) return;
        // une page qui a déjà un vrai titre se nomme elle-même : un script qui « renvoie » ailleurs n'est pas suivi
        if (parMeta) { string t0; if (r.TryGetValue("titre", out t0) && !string.IsNullOrEmpty(t0) && !ReTitreRedirection.IsMatch(t0)) return; }
        string loc; r.TryGetValue("redirige", out loc);
        string chemin = CheminLocal(ip, port, loc, tls);
        for (int saut = 0; saut < 2 && chemin != null; saut++)
        {
            var tmp = new Dictionary<string, string>();
            try
            {
                using (var c = new TcpClient())
                {
                    c.NoDelay = true;
                    await c.ConnectAsync(ip, port, jt).ConfigureAwait(false);
                    Stream f = c.GetStream();
                    SslStream ssl = null;
                    try
                    {
                        if (tls)
                        {
                            ssl = new SslStream(f, true, (o, ce, ch, e) => true);
                            var opt = new SslClientAuthenticationOptions { TargetHost = ip, CertificateRevocationCheckMode = X509RevocationMode.NoCheck };
                            await ssl.AuthenticateAsClientAsync(opt, jt).ConfigureAwait(false);
                            f = ssl;
                        }
                        var q = RequeteHttp(ip, chemin);
                        await f.WriteAsync(q, 0, q.Length, jt).ConfigureAwait(false);
                        var b = await LireTout(f, 16384, jt).ConfigureAwait(false);
                        LireHttp(Encoding.UTF8.GetString(b), tmp);
                    }
                    finally { if (ssl != null) ssl.Dispose(); }
                }
            }
            catch { return; }
            string t;
            if (tmp.TryGetValue("titre", out t) && !string.IsNullOrEmpty(t) && !ReTitreRedirection.IsMatch(t))
            {
                r["titre"] = t; r["page"] = chemin;
                string sv; if (tmp.TryGetValue("serveur", out sv) && !string.IsNullOrEmpty(sv) && !r.ContainsKey("serveur")) r["serveur"] = sv;
                return;
            }
            string st2, loc2;
            if (((tmp.TryGetValue("statut", out st2) && st2 != null && st2.StartsWith("30", StringComparison.Ordinal)) || tmp.ContainsKey("redirigeMeta")) && tmp.TryGetValue("redirige", out loc2)) chemin = CheminLocal(ip, port, loc2, tls);
            else break;
        }
    }
    static async Task Http(NetworkStream f, string ip, Dictionary<string, string> r, CancellationToken jt)
    {
        var q = RequeteHttp(ip);
        await f.WriteAsync(q, 0, q.Length, jt).ConfigureAwait(false);
        var b = await Lire(f, 16384, jt, 16384).ConfigureAwait(false);
        LireHttp(Encoding.UTF8.GetString(b), r);
    }

    // -------------------------------------------------------------- TLS
    static async Task Tls(NetworkStream f, string ip, Dictionary<string, string> r, CancellationToken jt)
    {
        X509Certificate2 cert = null;
        using (var ssl = new SslStream(f, true, (o, c, ch, e) => { if (c != null) cert = new X509Certificate2(c); return true; }))
        {
            var opt = new SslClientAuthenticationOptions { TargetHost = ip, CertificateRevocationCheckMode = X509RevocationMode.NoCheck };
            await ssl.AuthenticateAsClientAsync(opt, jt).ConfigureAwait(false);
            r["ok"] = "1";
            if (cert != null)
            {
                r["certSujet"] = cert.Subject;
                r["certEmetteur"] = cert.Issuer;
                r["certFin"] = cert.NotAfter.ToUniversalTime().ToString("yyyy-MM-dd");
            }
            // la page d'accueil, pour son titre : bornée par le même délai
            try
            {
                var q = RequeteHttp(ip);
                await ssl.WriteAsync(q, 0, q.Length, jt).ConfigureAwait(false);
                var tampon = new byte[16384]; int n = 0;
                while (n < tampon.Length)
                {
                    int k = await ssl.ReadAsync(tampon, n, tampon.Length - n, jt).ConfigureAwait(false);
                    if (k <= 0) break; n += k;
                }
                var t = Encoding.UTF8.GetString(tampon, 0, n);
                var tmp = new Dictionary<string, string>();
                LireHttp(t, tmp);
                foreach (var k in new[] { "statut", "serveur", "titre", "redirige" }) if (tmp.ContainsKey(k)) r[k] = tmp[k];
            }
            catch { }
        }
    }

    // ------------------------------------------------------------- RDP
    // Demande de connexion X.224 avec négociation (TLS | CredSSP) : un vrai
    // serveur répond par un TPKT (03 00 …).
    static readonly byte[] Rdp = { 0x03, 0x00, 0x00, 0x13, 0x0E, 0xE0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01, 0x00, 0x08, 0x00, 0x03, 0x00, 0x00, 0x00 };

    // ------------------------------------------------------- RPC (135)
    // Liaison DCE/RPC au mappeur de points de terminaison : réponse bind_ack.
    static readonly byte[] RpcBind = {
        0x05, 0x00, 0x0B, 0x03, 0x10, 0x00, 0x00, 0x00, 0x48, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00,
        0xB8, 0x10, 0xB8, 0x10, 0x00, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01, 0x00,
        0x08, 0x83, 0xAF, 0xE1, 0x1F, 0x5D, 0xC9, 0x11, 0x91, 0xA4, 0x08, 0x00, 0x2B, 0x14, 0xA0, 0xFA,
        0x03, 0x00, 0x00, 0x00,
        0x04, 0x5D, 0x88, 0x8A, 0xEB, 0x1C, 0xC9, 0x11, 0x9F, 0xE8, 0x08, 0x00, 0x2B, 0x10, 0x48, 0x60,
        0x02, 0x00, 0x00, 0x00 };

    // ------------------------------------------------ session NetBIOS (139)
    static byte[] NomNetBios(string nom)
    {
        var b = new List<byte>(); b.Add(0x20);
        var brut = Encoding.ASCII.GetBytes(nom.PadRight(16).Substring(0, 16));
        foreach (var x in brut) { b.Add((byte)((x >> 4) + 0x41)); b.Add((byte)((x & 0x0F) + 0x41)); }
        b.Add(0x00);
        return b.ToArray();
    }
    static byte[] NbSession()
    {
        var appele = NomNetBios("*SMBSERVER      ");
        var appelant = NomNetBios("PHARE           ");
        var b = new List<byte> { 0x81, 0x00, 0x00, (byte)(appele.Length + appelant.Length) };
        b.AddRange(appele); b.AddRange(appelant);
        return b.ToArray();
    }

    // ------------------------------------------------------------- SIP
    static async Task Sip(NetworkStream f, string ip, Dictionary<string, string> r, CancellationToken jt)
    {
        string id = Guid.NewGuid().ToString("N").Substring(0, 12);
        var q = Encoding.ASCII.GetBytes(
            "OPTIONS sip:" + ip + " SIP/2.0\r\nVia: SIP/2.0/TCP 0.0.0.0:5060;branch=z9hG4bK" + id + "\r\nMax-Forwards: 70\r\n" +
            "From: <sip:phare@0.0.0.0>;tag=" + id + "\r\nTo: <sip:" + ip + ">\r\nCall-ID: " + id + "@phare\r\nCSeq: 1 OPTIONS\r\nContent-Length: 0\r\n\r\n");
        await f.WriteAsync(q, 0, q.Length, jt).ConfigureAwait(false);
        var b = await Lire(f, 4096, jt).ConfigureAwait(false);
        var t = Encoding.UTF8.GetString(b);
        if (t.StartsWith("SIP/2.0", StringComparison.Ordinal))
        {
            r["ok"] = "1";
            var m = ReAgentSip.Match(t); if (m.Success) r["serveur"] = m.Groups[1].Value.Trim();
        }
    }

    // ------------------------------------------------------- SMB + NTLM
    static byte[] EnteteSmb2(ushort commande, ulong idMessage)
    {
        var h = new byte[64];
        h[0] = 0xFE; h[1] = 0x53; h[2] = 0x4D; h[3] = 0x42;
        h[4] = 64;                                         // taille de l'en-tête
        h[12] = (byte)commande;
        h[14] = 1;                                         // crédits demandés
        BitConverter.GetBytes(idMessage).CopyTo(h, 24);
        return h;
    }
    static byte[] Nbss(byte[] corps)
    {
        var b = new byte[corps.Length + 4];
        b[1] = (byte)((corps.Length >> 16) & 0xFF); b[2] = (byte)((corps.Length >> 8) & 0xFF); b[3] = (byte)(corps.Length & 0xFF);
        corps.CopyTo(b, 4);
        return b;
    }
    static async Task<byte[]> LireNbss(NetworkStream f, CancellationToken jt)
    {
        var t = await LireExact(f, 4, jt).ConfigureAwait(false);
        int n = (t[1] << 16) | (t[2] << 8) | t[3];
        if (n <= 0 || n > 1 << 20) throw new Exception("taille");
        return await LireExact(f, n, jt).ConfigureAwait(false);
    }
    static async Task Smb(NetworkStream f, Dictionary<string, string> r, CancellationToken jt)
    {
        // 1. NÉGOCIATION : dialectes 2.0.2 et 2.1, que tout Windows depuis Vista
        //    et tout Samba acceptent
        var neg = new List<byte>(EnteteSmb2(0, 0));
        neg.AddRange(new byte[] { 36, 0, 2, 0, 1, 0, 0, 0, 0, 0, 0, 0 });
        neg.AddRange(Guid.NewGuid().ToByteArray());
        neg.AddRange(new byte[8]);
        neg.AddRange(new byte[] { 0x02, 0x02, 0x10, 0x02 });
        var q = Nbss(neg.ToArray());
        await f.WriteAsync(q, 0, q.Length, jt).ConfigureAwait(false);
        var rep = await LireNbss(f, jt).ConfigureAwait(false);
        if (rep.Length < 68 || rep[0] != 0xFE || rep[1] != 0x53 || rep[2] != 0x4D || rep[3] != 0x42)
        {
            // SMB1 seulement (vieux NAS, vieux Windows) : le port est réel tout de même
            if (rep.Length >= 4 && rep[0] == 0xFF && rep[1] == 0x53) { r["ok"] = "1"; r["smbDialecte"] = "1"; }
            return;
        }
        r["ok"] = "1";
        int dialecte = BitConverter.ToUInt16(rep, 64 + 4);
        r["smbDialecte"] = dialecte.ToString("X");

        // 2. MISE EN PLACE DE SESSION, premier tour seulement : on présente un
        //    NTLMSSP_NEGOTIATE (dans SPNEGO) et le serveur répond par son défi,
        //    qui porte son nom, son domaine et sa version. On s'arrête là.
        byte[] ntlm = {
            0x4E, 0x54, 0x4C, 0x4D, 0x53, 0x53, 0x50, 0x00, 0x01, 0x00, 0x00, 0x00,
            0x07, 0x82, 0x08, 0xA2,                         // UNICODE|OEM|REQUEST_TARGET|NTLM|ALWAYS_SIGN|ESS|VERSION|128|56
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
            0x06, 0x01, 0xB1, 0x1D, 0x00, 0x00, 0x00, 0x0F };
        var mech = new List<byte> { 0xA0, 0x0E, 0x30, 0x0C, 0x06, 0x0A, 0x2B, 0x06, 0x01, 0x04, 0x01, 0x82, 0x37, 0x02, 0x02, 0x0A };
        var jeton = new List<byte> { 0xA2, (byte)(ntlm.Length + 2), 0x04, (byte)ntlm.Length }; jeton.AddRange(ntlm);
        var seq = new List<byte> { 0x30, (byte)(mech.Count + jeton.Count) }; seq.AddRange(mech); seq.AddRange(jeton);
        var init = new List<byte> { 0xA0, (byte)seq.Count }; init.AddRange(seq);
        var gss = new List<byte> { 0x60, (byte)(init.Count + 8), 0x06, 0x06, 0x2B, 0x06, 0x01, 0x05, 0x05, 0x02 }; gss.AddRange(init);

        var ss = new List<byte>(EnteteSmb2(1, 1));
        ss.AddRange(new byte[] { 25, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 88, 0, (byte)(gss.Count & 0xFF), (byte)(gss.Count >> 8), 0, 0, 0, 0, 0, 0, 0, 0 });
        ss.AddRange(gss);
        q = Nbss(ss.ToArray());
        await f.WriteAsync(q, 0, q.Length, jt).ConfigureAwait(false);
        rep = await LireNbss(f, jt).ConfigureAwait(false);
        LireDefiNtlm(rep, r);
    }
    static void LireDefiNtlm(byte[] b, Dictionary<string, string> r)
    {
        int o = -1;
        for (int i = 0; i + 12 <= b.Length; i++)
            if (b[i] == 0x4E && b[i + 1] == 0x54 && b[i + 2] == 0x4C && b[i + 3] == 0x4D && b[i + 4] == 0x53 && b[i + 5] == 0x53 && b[i + 6] == 0x50 && b[i + 7] == 0 && b[i + 8] == 2) { o = i; break; }
        if (o < 0 || o + 56 > b.Length) return;
        uint drapeaux = BitConverter.ToUInt32(b, o + 20);
        if ((drapeaux & 0x02000000) != 0)
        {
            int maj = b[o + 48], min = b[o + 49], build = BitConverter.ToUInt16(b, o + 50);
            r["smbVersion"] = maj + "." + min + "." + build;
        }
        int lg = BitConverter.ToUInt16(b, o + 40), off = (int)BitConverter.ToUInt32(b, o + 44);
        int p = o + off, fin = Math.Min(b.Length, p + lg);
        while (p + 4 <= fin)
        {
            int id = BitConverter.ToUInt16(b, p), n = BitConverter.ToUInt16(b, p + 2);
            p += 4;
            if (id == 0 || p + n > fin) break;
            string v = (id >= 1 && id <= 5) ? Encoding.Unicode.GetString(b, p, n) : null;
            if (id == 1) r["smbNom"] = v;
            else if (id == 2) r["smbDomaine"] = v;
            else if (id == 3) r["smbDnsNom"] = v;
            else if (id == 4) r["smbDnsDomaine"] = v;
            p += n;
        }
    }

    // ------------------------------------------- découverte Ubiquiti (UDP)
    // Une requête de quatre octets sur le port 10001 ; chaque équipement
    // UniFi / EdgeMAX répond par une liste TLV : adresse MAC, adresses IP,
    // micrologiciel, nom, plateforme et modèle.
    static async Task<List<Dictionary<string, string>> > Ubiquiti(string[] ips, int delaiMs)
    {
        var sortie = new List<Dictionary<string, string>>();
        using (var u = new UdpClient(0))
        {
            var req = new byte[] { 1, 0, 0, 0 };
            foreach (var ip in ips)
            {
                IPAddress a;
                if (!IPAddress.TryParse(ip, out a)) continue;
                try { await u.SendAsync(req, req.Length, new IPEndPoint(a, 10001)).ConfigureAwait(false); } catch { }
            }
            var vus = new HashSet<string>();
            var limite = DateTime.UtcNow.AddMilliseconds(delaiMs);
            while (DateTime.UtcNow < limite && vus.Count < ips.Length)
            {
                var reste = (int)(limite - DateTime.UtcNow).TotalMilliseconds;
                if (reste <= 0) break;
                using (var cts = new CancellationTokenSource(reste))
                {
                    UdpReceiveResult res;
                    try { res = await u.ReceiveAsync(cts.Token).ConfigureAwait(false); }
                    catch { break; }
                    string ip = res.RemoteEndPoint.Address.ToString();
                    if (vus.Contains(ip)) continue;
                    var d = LireUbnt(res.Buffer);
                    if (d == null) continue;
                    vus.Add(ip);
                    d["ip"] = ip; d["port"] = "10001"; d["ok"] = "1";
                    sortie.Add(d);
                }
            }
        }
        return sortie;
    }
    static Dictionary<string, string> LireUbnt(byte[] b)
    {
        if (b == null || b.Length < 8 || b[0] != 1) return null;
        int n = (b[2] << 8) | b[3];
        int fin = Math.Min(b.Length, 4 + n), p = 4;
        var d = new Dictionary<string, string>();
        while (p + 3 <= fin)
        {
            int t = b[p], lg = (b[p + 1] << 8) | b[p + 2];
            p += 3;
            if (p + lg > fin) break;
            switch (t)
            {
                case 0x01: if (lg == 6) d["mac"] = BitConverter.ToString(b, p, 6).Replace("-", ":").ToLowerInvariant(); break;
                case 0x02: if (lg == 10 && !d.ContainsKey("mac")) d["mac"] = BitConverter.ToString(b, p, 6).Replace("-", ":").ToLowerInvariant(); break;
                case 0x03: d["firmware"] = Encoding.UTF8.GetString(b, p, lg); break;
                case 0x0A: if (lg == 4) d["uptimeSec"] = ((uint)((b[p] << 24) | (b[p + 1] << 16) | (b[p + 2] << 8) | b[p + 3])).ToString(); break;
                case 0x0B: d["nom"] = Encoding.UTF8.GetString(b, p, lg); break;
                case 0x0C: d["plateforme"] = Encoding.UTF8.GetString(b, p, lg); break;
                case 0x14: d["modele"] = Encoding.UTF8.GetString(b, p, lg); break;
                case 0x15: d["modeleCourt"] = Encoding.UTF8.GetString(b, p, lg); break;
                case 0x16: d["version"] = Encoding.UTF8.GetString(b, p, lg); break;
            }
            p += lg;
        }
        return d.Count > 0 ? d : null;
    }
}
'@ -ErrorAction Stop
}

# Ports qu'un mandataire de pare-feu fait paraître ouverts sur une adresse vide
# (FortiGate du parc, mesuré le 2026-10-30). Sert quand un sous-réseau n'a pas
# encore été étalonné : la signature COMPLÈTE suffit à la reconnaître, aucune
# machine réelle n'offrant à la fois FTP, SMTP, POP3, IMAP, HTTP, HTTPS, SMB et SIP.
$script:PORTS_MANDATAIRE = @(21, 25, 80, 110, 143, 443, 445, 5060)

# Les ports réellement ouverts d'une machine : ce que le relevé a vu, moins les
# fantômes du sous-réseau (sauf ceux qu'un dialogue a confirmés).
function Get-PortsReels {
    param([int[]]$Ports, [int[]]$Fantomes, [int[]]$Confirmes)
    $p = @($Ports | Where-Object { $null -ne $_ })
    $c = @($Confirmes | Where-Object { $null -ne $_ })
    $f = @($Fantomes | Where-Object { $null -ne $_ })
    if (-not $f.Count) {
        $tous = @($script:PORTS_MANDATAIRE | Where-Object { $_ -in $p }).Count -eq $script:PORTS_MANDATAIRE.Count
        if ($tous) { $f = $script:PORTS_MANDATAIRE }
    }
    # rendu énuméré : l'appelant l'enveloppe dans @(…)
    if (-not $f.Count) { return $p }
    return @($p | Where-Object { $_ -notin $f -or $_ -in $c })
}

# Version de Windows lue dans le défi NTLM -> libellé et nature (poste/serveur).
# Certaines versions sont partagées par un poste et un serveur (17763 : Windows
# 10 LTSC 2019 et Server 2019) : la nature reste alors indéterminée et c'est le
# nom de la machine qui tranche.
$script:BUILDS_WINDOWS = @{
    7601  = @('Windows 7 ou Server 2008 R2', '');       9200  = @('Windows 8 ou Server 2012', '')
    9600  = @('Windows 8.1 ou Server 2012 R2', '');     10240 = @('Windows 10 1507', 'poste')
    10586 = @('Windows 10 1511', 'poste');              14393 = @('Windows 10 1607 ou Server 2016', '')
    15063 = @('Windows 10 1703', 'poste');              16299 = @('Windows 10 1709', 'poste')
    17134 = @('Windows 10 1803', 'poste');              17763 = @('Windows 10 1809 ou Server 2019', '')
    18362 = @('Windows 10 1903', 'poste');              18363 = @('Windows 10 1909', 'poste')
    19041 = @('Windows 10 2004', 'poste');              19042 = @('Windows 10 20H2', 'poste')
    19043 = @('Windows 10 21H1', 'poste');              19044 = @('Windows 10 21H2', 'poste')
    19045 = @('Windows 10 22H2', 'poste');              20348 = @('Windows Server 2022', 'serveur')
    22000 = @('Windows 11 21H2', 'poste');              22621 = @('Windows 11 22H2', 'poste')
    22631 = @('Windows 11 23H2', 'poste');              25398 = @('Windows Server 23H2', 'serveur')
    26100 = @('Windows 11 24H2 ou Server 2025', '');    26200 = @('Windows 11 25H2', 'poste')
}
function Get-WindowsParSmb {
    param($Smb)
    if ($null -eq $Smb) { return $null }
    $v = ''
    try { $v = [string]$Smb.version } catch {}
    if (-not $v -or $v -notmatch '^(\d+)\.(\d+)\.(\d+)$') { return $null }
    $maj = [int]$Matches[1]; $build = [int]$Matches[3]
    # Samba annonce une version de Windows sans numéro de construction : ce
    # n'est pas un Windows, on ne conclut rien
    if ($build -eq 0 -or $maj -lt 5) { return $null }
    $e = $script:BUILDS_WINDOWS[$build]
    if ($e) { return @{ libelle = "$($e[0]) (build $build)"; nature = $e[1]; build = $build } }
    return @{ libelle = "Windows $maj.$($Matches[2]) (build $build)"; nature = ''; build = $build }
}
