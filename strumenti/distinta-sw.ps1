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
    Set-Clipboard -Value $distinta
    Write-Host ""
    Write-Host "Assieme: $assieme"
    Write-Host ("-" * 60)
    Write-Host $distinta
    Write-Host ("-" * 60)
    $n = ($distinta -split "`r`n").Count
    Write-Host "$n voci COPIATE NEGLI APPUNTI."
    Write-Host "Ora in Botti Manager: Prodotti -> Inserimento rapido -> Importa da SolidWorks."
} else {
    Write-Host $esito
}
Write-Host ""
try { Read-Host "Premere INVIO per chiudere" } catch {}
