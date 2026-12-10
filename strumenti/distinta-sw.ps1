# ============================================================================
# Distinta SW -> appunti
# Legge l'assieme APERTO in SolidWorks, estrae la distinta (solo parti, con
# quantita' totali) e la copia negli appunti nel formato "nome;quantita'",
# una riga per componente — pronta per il pulsante "Importa da SolidWorks"
# dell'Inserimento rapido di Botti Manager (Prodotti).
#
# Uso: doppio clic su "Distinta-SW-appunti.bat" (stessa cartella) con
#      SolidWorks aperto sull'assieme del progetto.
# Note: - i sottoassiemi NON compaiono come riga: compaiono le loro parti,
#         con le quantita' gia' moltiplicate per le ripetizioni;
#       - componenti soppressi o "escludi da distinta" sono ignorati;
#       - solo lettura: non modifica nulla in SolidWorks.
#       - esporta anche i DXF dei pezzi piatti (dxf-sw.ps1 -PerDistinta, cartella
#         DXF\ accanto all'assieme) e li aggiunge agli appunti in UNA riga finale
#         "#DXF-GZ:<base64 di JSON {nome: testo DXF} compresso gzip>": il gestionale
#         li associa da solo ai semilavorati durante l'import.
# ============================================================================

$ErrorActionPreference = 'Stop'

# DLL interop dell'API SolidWorks (installazione 2022)
$dll = "C:\Program Files\SOLIDWORKS Corp\SOLIDWORKS (2)\api\redist\SolidWorks.Interop.sldworks.dll"
if (-not (Test-Path $dll)) {
    # fallback: cerca in tutte le installazioni presenti
    $dll = Get-ChildItem "C:\Program Files\SOLIDWORKS Corp" -Recurse -Filter "SolidWorks.Interop.sldworks.dll" -ErrorAction SilentlyContinue |
           Select-Object -First 1 -ExpandProperty FullName
}
if (-not $dll) { Write-Host "ERRORE: DLL API SolidWorks non trovata."; Read-Host "Premere INVIO per chiudere"; exit 1 }

$src = @'
using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using SolidWorks.Interop.sldworks;

public static class BomClip {
    class Row { public string Nome; public int Qta; }

    public static string Run() {
        SldWorks sw;
        try { sw = (SldWorks)System.Runtime.InteropServices.Marshal.GetActiveObject("SldWorks.Application"); }
        catch { return "ERRORE: SolidWorks non risulta aperto."; }

        ModelDoc2 doc = sw.ActiveDoc as ModelDoc2;
        if (doc == null || doc.GetPathName() == null || !doc.GetPathName().ToLower().EndsWith(".sldasm")) {
            // Nessun assieme attivo rilevabile: tra gli assiemi aperti prendo
            // quello col maggior numero di componenti (il principale).
            ModelDoc2 d = sw.GetFirstDocument() as ModelDoc2;
            ModelDoc2 found = null; int maxComp = -1;
            while (d != null) {
                string p = d.GetPathName();
                if (p != null && p.ToLower().EndsWith(".sldasm")) {
                    int nc = 0;
                    try {
                        AssemblyDoc a = d as AssemblyDoc;
                        object[] cc = (object[])a.GetComponents(false);
                        if (cc != null) nc = cc.Length;
                    } catch {}
                    if (nc > maxComp) { maxComp = nc; found = d; }
                }
                d = d.GetNext() as ModelDoc2;
            }
            doc = found;
        }
        if (doc == null) return "ERRORE: nessun assieme aperto in SolidWorks.";
        AssemblyDoc asm = doc as AssemblyDoc;
        if (asm == null) return "ERRORE: il documento non e' un assieme: " + doc.GetPathName();

        try { asm.ResolveAllLightWeightComponents(false); } catch {}

        object[] comps = (object[])asm.GetComponents(false);
        if (comps == null) return "ERRORE: nessun componente restituito.";

        Dictionary<string, Row> bom = new Dictionary<string, Row>();
        List<string> ordine = new List<string>();

        foreach (object o in comps) {
            Component2 c = o as Component2;
            if (c == null) continue;
            bool sup = false;
            try { sup = c.IsSuppressed(); } catch {}
            if (sup) continue;
            try { if (c.ExcludeFromBOM) continue; } catch {}
            string path = c.GetPathName(); if (path == null) continue;
            if (!path.ToLower().EndsWith(".sldprt")) continue;  // solo parti
            string key = path.ToLower();
            Row r;
            if (bom.TryGetValue(key, out r)) { r.Qta++; continue; }
            r = new Row();
            r.Nome = Path.GetFileNameWithoutExtension(path);
            r.Qta = 1;
            bom[key] = r; ordine.Add(key);
        }

        ordine.Sort(delegate(string a, string b) { return string.Compare(bom[a].Nome, bom[b].Nome, StringComparison.OrdinalIgnoreCase); });
        StringBuilder sb = new StringBuilder();
        foreach (string k in ordine) sb.AppendLine(bom[k].Nome + ";" + bom[k].Qta);

        return "OK\n" + doc.GetPathName() + "\n" + sb.ToString();
    }
}
'@

$null = [System.Reflection.Assembly]::LoadFrom($dll)
$resolver = [System.ResolveEventHandler]{
    param($sender, $e)
    if ($e.Name -like "SolidWorks.Interop.sldworks*") { return [System.Reflection.Assembly]::LoadFrom($dll) }
    return $null
}
[System.AppDomain]::CurrentDomain.add_AssemblyResolve($resolver)

Add-Type -TypeDefinition $src -ReferencedAssemblies @($dll) -Language CSharp

$esito = [BomClip]::Run()

if ($esito.StartsWith("OK")) {
    $righe = $esito -split "`n"
    $assieme = $righe[1]
    $distinta = ($righe | Select-Object -Skip 2 | Where-Object { $_.Trim() -ne "" }) -join "`r`n"

    # ── DXF dei pezzi: esportazione fresca + pacchetto per il gestionale ──
    $rigaDxf = ''; $nDxf = 0; $senzaDxf = @()
    try {
        Write-Host "Esporto i DXF dei pezzi piatti (puo' richiedere qualche secondo)..."
        $inizio = (Get-Date).AddSeconds(-2)
        $outDxf = & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot "dxf-sw.ps1") -PerDistinta 2>&1
        $dirDxf = Join-Path ([System.IO.Path]::GetDirectoryName($assieme)) "DXF"
        $pacco = @{}
        foreach ($riga in ($distinta -split "`r`n")) {
            $nome = $riga.Substring(0, $riga.LastIndexOf(';'))
            $f = Join-Path $dirDxf ($nome + ".dxf")
            if ((Test-Path -LiteralPath $f) -and ((Get-Item -LiteralPath $f).LastWriteTime -ge $inizio)) {
                $pacco[$nome] = [System.IO.File]::ReadAllText($f); $nDxf++
            } else { $senzaDxf += $nome }
        }
        if ($nDxf -gt 0) {
            $byte = [System.Text.Encoding]::UTF8.GetBytes(($pacco | ConvertTo-Json -Compress))
            $ms = New-Object System.IO.MemoryStream
            $gz = New-Object System.IO.Compression.GZipStream($ms, [System.IO.Compression.CompressionMode]::Compress)
            $gz.Write($byte, 0, $byte.Length); $gz.Close()
            $rigaDxf = "#DXF-GZ:" + [Convert]::ToBase64String($ms.ToArray())
        } else {
            Write-Host "Nessun DXF esportato. Dettaglio:"; $outDxf | ForEach-Object { Write-Host ("   " + $_) }
        }
    } catch { Write-Host ("DXF non aggiunti: " + $_.Exception.Message) }

    if ($rigaDxf) { Set-Clipboard -Value ($distinta + "`r`n" + $rigaDxf) } else { Set-Clipboard -Value $distinta }
    Write-Host ""
    Write-Host "Assieme: $assieme"
    Write-Host ("-" * 60)
    Write-Host $distinta
    Write-Host ("-" * 60)
    $n = ($distinta -split "`r`n").Count
    Write-Host "$n voci COPIATE NEGLI APPUNTI."
    if ($nDxf -gt 0) { Write-Host "$nDxf DXF aggiunti agli appunti (si associano da soli all'import)." }
    if ($senzaDxf.Count -gt 0) { Write-Host ("Senza DXF (pezzi non piatti o non esportati): " + ($senzaDxf -join ', ')) }
    Write-Host "Ora in Botti Manager: Prodotti -> Inserimento rapido -> Importa da SolidWorks."
} else {
    Write-Host $esito
}
Write-Host ""
try { Read-Host "Premere INVIO per chiudere" } catch {}
