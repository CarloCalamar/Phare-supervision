# Phare : dit à Phare si ce PC est actif ou en veille, et si ses écrans sont allumés (ADRIA, 23/12/2026)
#
# Posé par Installer-Phare-Etat-PC.ps1 : la tâche planifiée « Phare - état du PC » le lance au démarrage (compte SYSTEM) et
# il reste en attente. Windows le PRÉVIENT quand les écrans s'éteignent ou se rallument, et juste avant la veille : il ne
# surveille rien en boucle. Il envoie l'état à Phare en HTTPS à chaque changement, et toutes les 5 minutes sinon.
#
# Ce qui part : le nom du PC, « actif » ou « veille », les écrans allumés ou non, le nombre d'écrans branchés, depuis quand.
# Rien sur la personne, ni sur ce qu'elle fait. Rien n'est modifié sur le PC, et Phare n'a aucun droit dessus.
#
# Le dernier envoi se lit dans phare-etat-pc-dernier.txt, à côté de ce script.
# Pour voir l'état sans rien envoyer :  powershell -ExecutionPolicy Bypass -File Phare-Etat-PC.ps1 -Essai -DureeSec 60
# Windows 8 et suivants, Windows PowerShell 4.0 et suivants.
[CmdletBinding()]
param(
    [string]$Phare = 'https://phare.exemple.local',
    [string]$Dossier = $PSScriptRoot,
    [switch]$Essai,          # montre l'état, n'envoie rien
    [int]$DureeSec = 0       # s'arrête au bout de ce temps (0 : jamais)
)
$ErrorActionPreference = 'Stop'
if (-not $Dossier) { $Dossier = Split-Path -Parent $MyInvocation.MyCommand.Path }   # vide dans les valeurs par défaut sous PowerShell 5
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
[Net.ServicePointManager]::Expect100Continue = $false
$BATTEMENT = 300             # un envoi au moins toutes les 5 minutes (Phare oublie un état actif au bout de 12)

# Les deux abonnements de Windows. Le rappel arrive sur un fil de Windows : il note, réveille la boucle et, avant une veille,
# attend que l'envoi soit parti — 1,5 seconde au plus, Windows en laisse deux.
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using System.Threading;
public static class PhareAlimentation {
    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    public delegate uint Rappel(IntPtr contexte, uint type, IntPtr reglage);
    [StructLayout(LayoutKind.Sequential)]
    struct Abonnement { public Rappel Fonction; public IntPtr Contexte; }
    [DllImport("powrprof.dll")] static extern uint PowerSettingRegisterNotification(ref Guid reglage, uint drapeaux, ref Abonnement a, out IntPtr h);
    [DllImport("powrprof.dll")] static extern uint PowerSettingUnregisterNotification(IntPtr h);
    [DllImport("powrprof.dll")] static extern uint PowerRegisterSuspendResumeNotification(uint drapeaux, ref Abonnement a, out IntPtr h);
    [DllImport("powrprof.dll")] static extern uint PowerUnregisterSuspendResumeNotification(IntPtr h);
    [DllImport("powrprof.dll")] static extern uint CallNtPowerInformation(int niveau, IntPtr entree, uint tailleEntree, byte[] sortie, uint tailleSortie);

    static readonly Guid ETAT_ECRANS = new Guid("6FE69556-704A-47A0-8F24-C28D936FDA47");   // GUID_CONSOLE_DISPLAY_STATE
    public static volatile int Ecrans = -1;           // 0 éteints, 1 allumés, 2 atténués, -1 pas encore dit
    public static long EcransDepuis = 0;              // ticks UTC du dernier changement VU (0 : inconnu)
    public static volatile bool Suspendu = false;
    public static long SuspenduDepuis = 0;
    public static int AttenteVeilleMs = 1500;
    public static readonly AutoResetEvent Reveil = new AutoResetEvent(false);
    public static readonly ManualResetEvent VeilleEnvoyee = new ManualResetEvent(false);
    static readonly Rappel garde = new Rappel(Recevoir);   // gardé ici : le ramasse-miettes ne doit pas l'emporter
    static IntPtr h1 = IntPtr.Zero, h2 = IntPtr.Zero;

    public static uint Recevoir(IntPtr contexte, uint type, IntPtr reglage) {
        try {
            if (type == 0x8013 && reglage != IntPtr.Zero) {            // un réglage a changé : GUID, longueur, valeur
                Guid g = (Guid)Marshal.PtrToStructure(reglage, typeof(Guid));
                if (g == ETAT_ECRANS && Marshal.ReadInt32(reglage, 16) >= 4) {
                    int v = Marshal.ReadInt32(reglage, 20);
                    if (Ecrans != -1 && (v == 0) != (Ecrans == 0)) Interlocked.Exchange(ref EcransDepuis, DateTime.UtcNow.Ticks);
                    Ecrans = v; Reveil.Set();
                }
            } else if (type == 4) {                                     // la veille arrive
                VeilleEnvoyee.Reset(); Interlocked.Exchange(ref SuspenduDepuis, DateTime.UtcNow.Ticks);
                Suspendu = true; Reveil.Set(); VeilleEnvoyee.WaitOne(AttenteVeilleMs);
            } else if (type == 7 || type == 0x12) {                     // réveil
                Suspendu = false; Reveil.Set();
            }
        } catch { }
        return 0;
    }
    public static string Abonner() {
        Abonnement a = new Abonnement(); a.Fonction = garde; Guid g = ETAT_ECRANS;
        uint r1 = PowerSettingRegisterNotification(ref g, 2, ref a, out h1);
        uint r2 = PowerRegisterSuspendResumeNotification(2, ref a, out h2);
        return (r1 == 0 && r2 == 0) ? "" : "abonnement refusé par Windows (écrans " + r1 + ", veille " + r2 + ")";
    }
    public static void Desabonner() {
        if (h1 != IntPtr.Zero) { PowerSettingUnregisterNotification(h1); h1 = IntPtr.Zero; }
        if (h2 != IntPtr.Zero) { PowerUnregisterSuspendResumeNotification(h2); h2 = IntPtr.Zero; }
    }
    // la veille « connectée » (Modern Standby) des portables récents : SYSTEM_POWER_CAPABILITIES.AoAc
    public static bool VeilleConnectee() {
        byte[] b = new byte[76];
        return CallNtPowerInformation(4, IntPtr.Zero, 0, b, 76) == 0 && b[20] != 0;
    }
}
"@

$DALLES = @(2147483648, 6, 11, 13)   # la dalle d'un portable ou d'un tout-en-un : interne, LVDS, DisplayPort interne, UDI interne
$script:nbEcrans = $null; $script:nbDalles = $null
# Combien d'écrans sont branchés et utilisés ; éteints, certains disparaissent : on garde alors le dernier compte
function Update-Ecrans {
    try {
        $l = @(Get-CimInstance -Namespace 'root\wmi' -ClassName WmiMonitorConnectionParams -ErrorAction Stop | Where-Object { $_.Active })
        $script:nbDalles = @($l | Where-Object { $DALLES -contains [int64]$_.VideoOutputTechnology }).Count
        $script:nbEcrans = $l.Count - $script:nbDalles
    } catch {}
}
# Sur un PC à veille connectée, la veille commence quand les écrans s'éteignent ; Windows note l'entrée (506) et la sortie (507)
# dans son journal. Une entrée d'avant l'extinction des écrans, ou d'avant le démarrage, ne compte pas.
function Get-VeilleConnectee {
    try {
        $e = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 506, 507 } -MaxEvents 1 -ErrorAction Stop)[0]
        $le = $e.TimeCreated.ToUniversalTime()
        $limite = if ([PhareAlimentation]::EcransDepuis) { (New-Object DateTime ([PhareAlimentation]::EcransDepuis), 'Utc').AddMinutes(-2) } else { (Get-CimInstance Win32_OperatingSystem).LastBootUpTime.ToUniversalTime() }
        if ($e.Id -eq 506 -and $le -ge $limite) { return $le }
    } catch {}
    return $null
}
function Get-Etat {
    $maintenant = [DateTime]::UtcNow; $ecrans = [PhareAlimentation]::Ecrans; $depuis = $null; $veille = $false
    if ([PhareAlimentation]::Suspendu) { $veille = $true; $depuis = New-Object DateTime ([PhareAlimentation]::SuspenduDepuis), 'Utc' }
    elseif ($connectee -and $ecrans -eq 0) { $v = Get-VeilleConnectee; if ($v) { $veille = $true; $depuis = $v } }
    if (-not $veille) {
        if ([PhareAlimentation]::EcransDepuis) { $depuis = New-Object DateTime ([PhareAlimentation]::EcransDepuis), 'Utc' }
        if ($ecrans -ne 0 -or $null -eq $script:nbEcrans) { Update-Ecrans }
    }
    $sec = $null; if ($depuis) { $sec = [int][math]::Max(0, ($maintenant - $depuis).TotalSeconds) }
    return [ordered]@{ pc = $env:COMPUTERNAME; etat = $(if ($veille) { 'veille' } else { 'actif' }); allumes = $(if ($veille) { $false } elseif ($ecrans -lt 0) { $null } else { $ecrans -ne 0 })
        ecrans = $script:nbEcrans; dalles = $script:nbDalles; depuisSec = $sec; connectee = $connectee; version = 1 }
}
function Get-TexteEtat($e) {
    $n = if ($null -eq $e.ecrans) { 'nombre d''écrans inconnu' } else { "$($e.ecrans) écran(s) branché(s)" + $(if ($e.dalles) { ' et la dalle du PC' } else { '' }) }
    $q = if ($e.etat -eq 'veille') { 'en veille' } elseif ($null -eq $e.allumes) { 'actif, état des écrans pas encore dit par Windows' } elseif ($e.allumes) { 'actif, écrans allumés' } else { 'actif, écrans éteints' }
    return "$q, $n" + $(if ($null -ne $e.depuisSec) { ", depuis $([int]($e.depuisSec / 60)) min" } else { '' })
}
function Write-Resultat([string]$Texte, [switch]$Echec) {
    $ligne = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '  ' + $(if ($Echec) { 'ÉCHEC' } else { 'OK' }) + '  ' + $Texte
    if ($Essai) { Write-Host $ligne } else { try { [IO.File]::WriteAllText((Join-Path $Dossier 'phare-etat-pc-dernier.txt'), $ligne + "`r`n", (New-Object System.Text.UTF8Encoding $true)) } catch {} }
}
# L'envoi : court, sans mandataire. Rend '' ou la raison de l'échec.
function Send-Etat($Etat, [int]$DelaiMs) {
    $rep = $null
    try {
        $octets = [Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -Compress -InputObject $Etat))
        $r = [Net.HttpWebRequest][Net.WebRequest]::Create($Phare.TrimEnd('/') + '/api/etat-poste')
        $r.Method = 'POST'; $r.ContentType = 'application/json'; $r.Proxy = $null; $r.Timeout = $DelaiMs; $r.ReadWriteTimeout = $DelaiMs; $r.ContentLength = $octets.Length
        $f = $r.GetRequestStream(); $f.Write($octets, 0, $octets.Length); $f.Close()
        $rep = $r.GetResponse(); return ''
    }
    catch {
        $x = $_.Exception; while ($x.InnerException -and -not ($x -is [Net.WebException])) { $x = $x.InnerException }
        if ($x -is [Net.WebException] -and $x.Response) {
            $code = [int]$x.Response.StatusCode; $x.Response.Close()
            if ($code -eq 404) { return "Phare a répondu 404 : la réception n'est pas activée (section « etatPostes » de config.json)" }
            if ($code -eq 403) { return "Phare a répondu 403 : l'adresse de ce PC n'est pas dans etatPostes.sources" }
            return "Phare a répondu $code"
        }
        return [string]$x.Message
    }
    finally { if ($rep) { $rep.Close() } }
}

$connectee = [PhareAlimentation]::VeilleConnectee()
$fin = if ($DureeSec -gt 0) { (Get-Date).AddSeconds($DureeSec) } else { [datetime]::MaxValue }
$souci = [PhareAlimentation]::Abonner()
if ($souci) { Write-Resultat -Echec $souci; exit 1 }
try {
    $avant = ''; $dernierEnvoi = [datetime]::MinValue; $echecs = 0; $revoir = @(); $null = [PhareAlimentation]::Reveil.WaitOne(2000)
    while ((Get-Date) -lt $fin) {
        $etat = Get-Etat; $cle = "$($etat.etat)|$($etat.allumes)|$($etat.ecrans)|$($etat.dalles)"
        if ($cle -ne $avant -or $echecs -or ((Get-Date) - $dernierEnvoi).TotalSeconds -ge ($BATTEMENT - 5)) {
            # les écrans viennent de s'éteindre sur un PC à veille connectée : le journal dira dans un instant si c'est la veille
            if ($cle -ne $avant -and $connectee -and [PhareAlimentation]::Ecrans -eq 0) { $revoir = @(3, 12, 45) }
            $raison = if ($Essai) { '' } else { Send-Etat $etat $(if ([PhareAlimentation]::Suspendu) { 1300 } else { 15000 }) }
            if ($etat.etat -eq 'veille') { $null = [PhareAlimentation]::VeilleEnvoyee.Set() }
            $dernierEnvoi = Get-Date; $avant = $cle
            if ($raison) { $echecs++; Write-Resultat -Echec "$(Get-TexteEtat $etat), mais $raison" } else { $echecs = 0; Write-Resultat ((Get-TexteEtat $etat) + $(if ($Essai) { ' (essai, rien n''est envoyé)' } else { ', envoyé à Phare' })) }
        }
        elseif ($etat.etat -eq 'veille') { $null = [PhareAlimentation]::VeilleEnvoyee.Set() }
        $attente = $BATTEMENT
        if ($revoir.Count) { $attente = $revoir[0]; $revoir = @($revoir | Select-Object -Skip 1) }
        elseif ($echecs) { $attente = [math]::Min($BATTEMENT, 5 * [math]::Pow(2, [math]::Min($echecs, 6))) }   # 10 s, 20 s, 40 s… après un échec
        $attente = [math]::Min($attente, [math]::Max(1, ($fin - (Get-Date)).TotalSeconds)); if ($Essai) { $attente = [math]::Min($attente, 2) }
        $null = [PhareAlimentation]::Reveil.WaitOne([int]($attente * 1000))
    }
}
finally { [PhareAlimentation]::Desabonner() }
