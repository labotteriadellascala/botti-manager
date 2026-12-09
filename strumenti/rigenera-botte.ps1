# ============================================================
#  RIGENERA BOTTE - La Botteria della Scala
#  Copia il progetto botte aperto in SolidWorks con un nuovo
#  numero cliente e lo riproporziona (altezza / diametro),
#  oppure lo dimensiona attorno a una cantina vino da inglobare.
#  Gli originali non vengono MAI toccati.
# ============================================================
param([switch]$CollaudoInterno)

$ErrorActionPreference = 'Stop'

# --- interop SolidWorks ---
$dirSW = "C:\Program Files\SOLIDWORKS Corp"
$dll = Join-Path $dirSW "SOLIDWORKS (2)\api\redist\SolidWorks.Interop.sldworks.dll"
if (-not (Test-Path $dll)) {
    $trovata = Get-ChildItem $dirSW -Recurse -Filter "SolidWorks.Interop.sldworks.dll" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($trovata) { $dll = $trovata.FullName } else { Write-Host "ERRORE: interop SolidWorks non trovata."; try { Read-Host } catch {}; exit 1 }
}
$null = [System.Reflection.Assembly]::LoadFrom($dll)
$handler = [ResolveEventHandler]{ param($s, $e) if ($e.Name -like "SolidWorks.Interop.sldworks*") { return [System.Reflection.Assembly]::LoadFrom($dll) }; return $null }
[AppDomain]::CurrentDomain.add_AssemblyResolve($handler)

$src = @'
using System; using System.Text; using System.Collections.Generic; using System.Text.RegularExpressions;
using SolidWorks.Interop.sldworks;
public static class BotteCore {

  static SldWorks Sw() {
    return (SldWorks)System.Runtime.InteropServices.Marshal.GetActiveObject("SldWorks.Application");
  }

  static ModelDoc2 AssiemePrincipale(SldWorks sw) {
    // prima scelta: il documento ATTIVO, se e' un assieme
    try { ModelDoc2 att = sw.ActiveDoc as ModelDoc2; if (att != null && att.GetType() == 2) return att; } catch {}
    // altrimenti: l assieme aperto con piu componenti
    ModelDoc2 best = null; int maxComp = -1;
    ModelDoc2 d = sw.GetFirstDocument() as ModelDoc2;
    while (d != null) {
      if (d.GetType() == 2) {
        AssemblyDoc ad = d as AssemblyDoc;
        try { object[] cc = (object[])ad.GetComponents(false); if (cc != null && cc.Length > maxComp) { maxComp = cc.Length; best = d; } } catch {}
      }
      d = d.GetNext() as ModelDoc2;
    }
    return best;
  }

  static double[] BoxAsm(AssemblyDoc asm) {
    double[] u = null;
    foreach (object oc in (object[])asm.GetComponents(true)) {
      Component2 c = oc as Component2; if (c == null || c.IsSuppressed()) continue;
      object bo = null; try { bo = c.GetBox(false, false); } catch {}
      double[] b = bo as double[]; if (b == null || b.Length < 6) continue;
      if (u == null) u = (double[])b.Clone();
      else { for (int i=0;i<3;i++) if (b[i]<u[i]) u[i]=b[i]; for (int i=3;i<6;i++) if (b[i]>u[i]) u[i]=b[i]; }
    }
    return u;
  }

  // "path|nComponenti|H_mm|D_mm" dell assieme aperto piu grande
  public static string Trova() {
    SldWorks sw = Sw();
    ModelDoc2 m = AssiemePrincipale(sw);
    if (m == null) return "ERR|Nessun assieme aperto in SolidWorks.";
    AssemblyDoc asm = (AssemblyDoc)m;
    double[] b = BoxAsm(asm);
    double ex = (b[3]-b[0])*1000, ey = (b[4]-b[1])*1000, ez = (b[5]-b[2])*1000;
    double[] lati = new double[]{ex, ey, ez}; Array.Sort(lati);
    object[] comp = (object[])asm.GetComponents(false);
    return "OK|" + m.GetPathName() + "|" + comp.Length + "|" + lati[2].ToString("0.#") + "|" + lati[1].ToString("0.#");
  }

  // nome file sicuro anche per componenti virtuali/scaricati con caratteri strani
  static string NomeFileSicuro(string p) {
    int i = p.LastIndexOfAny(new char[]{'\\','/'});
    string fn = (i >= 0) ? p.Substring(i + 1) : p;
    foreach (char c in System.IO.Path.GetInvalidFileNameChars()) fn = fn.Replace(c, '_');
    return fn;
  }

  // copia il progetto: PackAndGo + riscrittura riferimenti + verifica
  public static string Copia(string pathAsmSorgente, string dirOut, string vecchioPrefisso, string nuovoPrefisso) {
    SldWorks sw = Sw();
    StringBuilder o = new StringBuilder();
    ModelDoc2 srcAsm = null;
    ModelDoc2 d = sw.GetFirstDocument() as ModelDoc2;
    while (d != null) { if (string.Equals(d.GetPathName(), pathAsmSorgente, StringComparison.OrdinalIgnoreCase)) { srcAsm = d; break; } d = d.GetNext() as ModelDoc2; }
    if (srcAsm == null) return "ERR|assieme sorgente non piu aperto";
    PackAndGo pg = srcAsm.Extension.GetPackAndGo();
    pg.IncludeDrawings = false; pg.IncludeSimulationResults = false; pg.FlattenToSingleFolder = true;
    pg.IncludeSuppressed = true;   // i sospesi vengono copiati (ma non riscalati)
    // NB: SetDocumentSaveToNames e' INAFFIDABILE (coi componenti scaricati viene ignorato in blocco):
    // copiamo coi nomi originali, poi rinominiamo noi i file e riscriviamo i riferimenti.
    object nomiObj; pg.GetDocumentNames(out nomiObj);   // obbligatorio prima del salvataggio
    pg.SetSaveToName(true, dirOut);
    int[] stati = srcAsm.Extension.SavePackAndGo(pg) as int[];
    int statiKo = 0; if (stati != null) foreach (int s in stati) if (s != 0) statiKo++;
    o.AppendLine("COPIA|stati KO: " + statiKo);
    if (System.IO.Directory.GetFiles(dirOut, "*.SLDASM").Length == 0) return "ERR|il PackAndGo non ha scritto nulla in " + dirOut;
    // 1) rinomina i file su disco e costruisci la mappa nomevecchio -> nomenuovo
    Dictionary<string, string> mappa = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
    foreach (string f in System.IO.Directory.GetFiles(dirOut)) {
      string fn = System.IO.Path.GetFileName(f);
      string ext = System.IO.Path.GetExtension(fn).ToLower();
      if (ext != ".sldprt" && ext != ".sldasm") continue;
      string nuovoFn;
      if (fn.StartsWith(vecchioPrefisso, StringComparison.OrdinalIgnoreCase)) nuovoFn = nuovoPrefisso + fn.Substring(vecchioPrefisso.Length);
      else nuovoFn = nuovoPrefisso + fn;   // il prefisso nuovo contiene gia il trattino
      mappa[fn] = nuovoFn;
      System.IO.File.Move(f, System.IO.Path.Combine(dirOut, nuovoFn));
    }
    o.AppendLine("RINOMINA|" + mappa.Count + " file");
    // 2) riscrivi i riferimenti di ogni assieme copiato
    foreach (string asmF in System.IO.Directory.GetFiles(dirOut, "*.SLDASM")) {
      object depsObj = sw.GetDocumentDependencies2(asmF, false, true, false);
      if (depsObj == null) continue;
      string[] deps = (string[])depsObj;
      for (int i = 0; i + 1 < deps.Length; i += 2) {
        string vecchio = deps[i+1];
        if (vecchio.StartsWith(dirOut, StringComparison.OrdinalIgnoreCase)) continue;
        string fn = NomeFileSicuro(vecchio);
        if (!mappa.ContainsKey(fn)) { o.AppendLine("AVVISO|riferimento esterno lasciato: " + fn); continue; }   // es. viteria Toolbox
        string nuovo = System.IO.Path.Combine(dirOut, mappa[fn]);
        bool ok = sw.ReplaceReferencedDocument(asmF, vecchio, nuovo);
        if (!ok) o.AppendLine("RIF-KO|" + NomeFileSicuro(asmF) + "|" + mappa[fn]);
      }
    }
    // verifica finale ricorsiva
    string nomeAsmV = NomeFileSicuro(pathAsmSorgente);
    string nomeAsm = mappa.ContainsKey(nomeAsmV) ? mappa[nomeAsmV] : (nuovoPrefisso + nomeAsmV);
    string mainNuovo = System.IO.Path.Combine(dirOut, nomeAsm);
    int okRef = 0, koRef = 0;
    object vObj = sw.GetDocumentDependencies2(mainNuovo, true, true, false);
    if (vObj != null) { string[] v = (string[])vObj;
      for (int i = 0; i + 1 < v.Length; i += 2) {
        if (v[i+1].StartsWith(dirOut, StringComparison.OrdinalIgnoreCase)) okRef++;
        else if (!mappa.ContainsKey(NomeFileSicuro(v[i+1]))) okRef++;   // esterno legittimo (Toolbox)
        else koRef++;
      } }
    o.AppendLine("VERIFICA|" + okRef + "|" + koRef + "|" + mainNuovo);
    return o.ToString();
  }

  // applica i fattori di scala secondo le regole "parteRegex|quotaRegex|azione"
  static int ConteggiaErrori(ModelDoc2 asmDoc, StringBuilder dett, string etichetta) {
    int nErr = 0;
    Feature ft = asmDoc.FirstFeature() as Feature;
    while (ft != null) {
      bool st; int ec = ft.GetErrorCode2(out st);
      if (ec != 0) { nErr++; if (dett != null && nErr <= 10) dett.AppendLine("KO|" + etichetta + ft.Name + "|" + ec); }
      if (ft.GetTypeName2() == "MateGroup") {
        Feature sub = ft.GetFirstSubFeature() as Feature;
        while (sub != null) { bool st2; int ec2 = sub.GetErrorCode2(out st2);
          if (ec2 != 0) { nErr++; if (dett != null && nErr <= 10) dett.AppendLine("KO|" + etichetta + "vincolo " + sub.Name + "|" + ec2); }
          sub = sub.GetNextSubFeature() as Feature; }
      }
      ft = ft.GetNextFeature() as Feature;
    }
    return nErr;
  }

  public static string Applica(string dirOut, string dirSorgente, string pathAsmNuovo, string[] regole, double sH, double sD) {
    SldWorks sw = Sw();
    StringBuilder o = new StringBuilder();
    double[] spessori = new double[]{ 0.019, 0.015, 0.014, 0.012, 0.010 };
    int errs = 0, warns = 0;
    try {
      sw.DocumentVisible(false, 1); sw.DocumentVisible(false, 2);
      ModelDoc2 asmDoc = sw.OpenDoc6(pathAsmNuovo, 2, 1, "", ref errs, ref warns);
      if (asmDoc == null) return "ERR|apertura assieme nuovo fallita (" + errs + ")";
      AssemblyDoc asm = (AssemblyDoc)asmDoc;
      try {
      // SENTINELLA: ogni componente deve stare nella cartella nuova, altrimenti STOP
      Dictionary<string, ModelDoc2> parti = new Dictionary<string, ModelDoc2>();
      Dictionary<string, bool> sospesi = new Dictionary<string, bool>();
      foreach (object oc in (object[])asm.GetComponents(false)) {
        Component2 c = oc as Component2; if (c == null) continue;
        if (c.IsSuppressed()) { string ns = c.Name2; if (ns != null && !sospesi.ContainsKey(ns)) { sospesi[ns] = true; o.AppendLine("SOSPESO|" + ns); } continue; }
        ModelDoc2 md = c.GetModelDoc2() as ModelDoc2; if (md == null) continue;
        string p = md.GetPathName(); if (p == null) continue;
        // SENTINELLA: se un componente punta ancora al progetto ORIGINALE, stop assoluto
        if (dirSorgente.Length > 0 && p.StartsWith(dirSorgente, StringComparison.OrdinalIgnoreCase)) {
          sw.CloseDoc(pathAsmNuovo);
          return "ABORT|il componente " + NomeFileSicuro(p) + " punta ancora al progetto ORIGINALE: nessuna quota toccata.";
        }
        // componenti esterni legittimi (es. viteria Toolbox): mai toccati
        if (!p.StartsWith(dirOut, StringComparison.OrdinalIgnoreCase)) { o.AppendLine("FUORI|" + NomeFileSicuro(p)); continue; }
        if (p.ToLower().EndsWith(".sldprt") && !parti.ContainsKey(p.ToLower())) parti[p.ToLower()] = md;
      }
      // errori gia presenti PRIMA di toccare qualsiasi quota (ereditati dal progetto sorgente)
      asmDoc.ForceRebuild3(false);
      int errPrima = ConteggiaErrori(asmDoc, null, "");
      int nMod = 0, nFisse = 0, nNonMappate = 0;
      foreach (KeyValuePair<string, ModelDoc2> kv in parti) {
        ModelDoc2 md = kv.Value;
        string nomeParte = System.IO.Path.GetFileNameWithoutExtension(md.GetPathName());
        string famiglia = nomeParte.ToLower();   // le regole combaciano per contenuto, cosi funzionano sia "156-piano 1" sia "MEDIA - MEZZA - PIANO 1"
        Dictionary<string, Dimension> quote = new Dictionary<string, Dimension>();
        Feature f = md.FirstFeature() as Feature;
        while (f != null) {
          DisplayDimension dd = f.GetFirstDisplayDimension() as DisplayDimension;
          while (dd != null) {
            Dimension dim = dd.GetDimension2(0) as Dimension;
            if (dim != null && !quote.ContainsKey(dim.FullName)) quote[dim.FullName] = dim;
            dd = f.GetNextDisplayDimension(dd) as DisplayDimension;
          }
          f = f.GetNextFeature() as Feature;
        }
        bool modificata = false;
        StringBuilder nm = new StringBuilder(); int nMatch = 0, localNon = 0;
        foreach (KeyValuePair<string, Dimension> kq in quote) {
          Dimension dim = kq.Value;
          double[] vv = (double[])dim.GetSystemValue3(2, null); double v0 = vv[0];
          string nomeQ = kq.Key; int at2 = nomeQ.IndexOf('@'); at2 = nomeQ.IndexOf('@', at2 + 1);
          if (at2 > 0) nomeQ = nomeQ.Substring(0, at2);   // "D1@Schizzo1"
          // spessori e quote piccole: mai toccate
          bool fissa = false;
          foreach (double s in spessori) if (Math.Abs(v0 - s) < 0.0008) { fissa = true; break; }
          if (!fissa && v0 < 0.0026) fissa = true;
          if (fissa) { nFisse++; continue; }
          // cerca la prima regola che combacia (mai su quote sotto i 20 mm: troppo rischio di dettagli locali)
          string azione = null;
          if (v0 >= 0.020) {
            foreach (string r in regole) {
              string[] p3 = r.Split(';');
              if (Regex.IsMatch(famiglia, p3[0]) && Regex.IsMatch(nomeQ, "^" + p3[1] + "$", RegexOptions.IgnoreCase)) { azione = p3[2]; break; }
            }
          }
          if (azione == null) { localNon++; nm.AppendLine("NONMAP|" + famiglia + "|" + nomeQ + "|" + (v0*1000).ToString("0.##")); continue; }
          nMatch++;
          double scala = (azione == "sH") ? sH : (azione == "sD") ? sD : 1.0;
          if (Math.Abs(scala - 1.0) < 1e-9) { nFisse++; continue; }
          double v1 = v0 * scala;
          dim.SetSystemValue3(v1, 2, null);
          o.AppendLine("MOD|" + famiglia + "|" + nomeQ + "|" + (v0*1000).ToString("0.##") + "|" + (v1*1000).ToString("0.##") + "|" + azione);
          nMod++; modificata = true;
        }
        // parte estranea alla botte (bottiglie, bicchieri, decorazioni...): intatta, una riga sola
        if (nMatch == 0 && localNon > 0) { o.AppendLine("ESTRANEA|" + famiglia + "|" + localNon); }
        else { o.Append(nm.ToString()); nNonMappate += localNon; }
        if (modificata) md.EditRebuild3();
      }
      // ricostruzione completa e conteggio errori DOPO le modifiche
      asmDoc.ForceRebuild3(false);
      StringBuilder dett = new StringBuilder();
      int nErr = ConteggiaErrori(asmDoc, dett, "");
      // misure finali
      double[] b = BoxAsm(asm);
      double ex = (b[3]-b[0])*1000, ey = (b[4]-b[1])*1000, ez = (b[5]-b[2])*1000;
      double[] lati = new double[]{ex, ey, ez}; Array.Sort(lati);
      // salva tutto
      foreach (KeyValuePair<string, ModelDoc2> kv in parti) kv.Value.Save3(1, ref errs, ref warns);
      asmDoc.Save3(1, ref errs, ref warns);
      sw.CloseDoc(pathAsmNuovo);
      o.AppendLine("ESITO|" + nMod + "|" + nFisse + "|" + nNonMappate + "|" + errPrima + "~" + nErr + "|" + lati[2].ToString("0.#") + "|" + lati[1].ToString("0.#"));
      o.Append(dett.ToString());
      } catch (Exception ex) { try { sw.CloseDoc(pathAsmNuovo); } catch {} return "ERR|" + ex.Message; }
    } finally { sw.DocumentVisible(true, 1); sw.DocumentVisible(true, 2); }
    return o.ToString();
  }

  public static string ApriVisibile(string path) {
    SldWorks sw = Sw();
    int errs = 0, warns = 0;
    ModelDoc2 m = sw.OpenDoc6(path, 2, 1, "", ref errs, ref warns);
    return (m != null) ? "OK" : ("ERR|" + errs);
  }
}
'@
Add-Type -TypeDefinition $src -ReferencedAssemblies @($dll) -Language CSharp

# ------------------------------------------------------------
#  MAPPA DELLE QUOTE (ricavata con la sonda automatica sul 156)
#  formato: regexParte|regexQuota|azione   (sH = scala con altezza, sD = scala con diametro)
#  Tutto cio che non combacia resta INVARIATO e viene segnalato.
# ------------------------------------------------------------
$Regole = @(
    # costola e chiusura lato costola (stessi nomi di quota)
    "costola;D1@Schizzo1;sD",
    "costola;D2@Schizzo1;sH",
    "costola;D3@Schizzo1;sD",
    "costola;D4@Schizzo1;sD",
    "costola;D5@Schizzo2;sH",
    "costola;D1@Schizzo2;sH",
    "costola;D4@Schizzo4;sD",
    "costola;D5@Schizzo4;sD",
    "costola;D6@Schizzo4;sD",
    "costola;D7@Schizzo4;sD",
    # piani (ripiani tondi)
    "piano;D1@Sketch1;sD",
    "piano;D2@Sketch4;sD",
    "piano;D2@CirPattern3;sD",
    "piano;D2@CirPattern4;sD",
    "piano;D1@Schizzo2;sD",
    "piano;D1@Schizzo3;sD",
    "piano;D2@Schizzo3;sD",
    # doghe / chiusure
    "chiusura anta;D1@Schizzo1;sD",
    "chiusura anta;D2@Schizzo1;sH",
    "chiusura (posteriore|intra);D1@Schizzo1;sD",
    "chiusura (posteriore|intra);D2@Schizzo1;sD",
    "chiusura (posteriore|intra);D3@Schizzo1;sH",
    # cassetto
    "cassetto frontalino;D1@Schizzo1;sD",
    "cassetto frontalino;D2@Schizzo1;sD",
    "cassetto frontalino;D3@Schizzo2;sD",
    "cassetto base;D1@Schizzo1;sD",
    "cassetto base;D2@Schizzo1;sD",
    "cassetto base;D3@Schizzo2;sD",
    "cassetto base;D1@Schizzo4;sD",
    "cassetto lato;D1@Schizzo1;sD",
    "cassetto posteriore;D1@Schizzo1;sD",
    # --- lignaggio modelli libreria MEZZA (tarato con la sonda su MEDIA - MEZZA, 09/12/2026) ---
    "media - costola;D2@Sketch1;sH",
    "media - costola;D1@Sketch1;sD",
    "media - costola;D3@Sketch1;sD",
    "media - costola;D4@Sketch1;sD",
    "media - costola;D[345]@Sketch3;sD",
    "media - costola;D[678]@Sketch3;sD",
    "media - costola;D9@Sketch3;sH",
    "media - costola;D11@Sketch3;sH",
    "piano;D1@Schizzo1;sD",
    "piano;D2@Schizzo1;sD",
    "frontalino;D1@Schizzo1;sD",
    "frontalino;D2@Schizzo1;sD",
    "frontalino;D2@Schizzo3;sD",
    "lato posteriore;D1@Schizzo1;sD",
    "lato;D1@Schizzo1;sD",
    "base sagomata;D1@Schizzo1;sD",
    "base sagomata;D2@Schizzo1;sD",
    "base sagomata;D1@Schizzo3;sD",
    "base sagomata;D2@Schizzo3;sD",
    "guida;D2@Schizzo1;sD",
    "rastrello;D2@Sketch1;sD",
    "lato 2 piani;D1@Sketch1;sD"
)

function Leggi([string]$domanda, [string]$default) {
    $r = Read-Host ($domanda + $(if ($default) { " [$default]" } else { "" }))
    if ([string]::IsNullOrWhiteSpace($r)) { return $default }
    return $r.Trim()
}
function LeggiNumero([string]$domanda, [double]$default) {
    while ($true) {
        $r = Leggi $domanda ($default.ToString("0.#"))
        $n = 0.0
        if ([double]::TryParse($r.Replace(',','.'), [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$n)) { return $n }
        Write-Host "  Numero non valido, riprova." -ForegroundColor Yellow
    }
}

function Avvia-Rigenerazione {
    param([string]$NumeroNuovo, [string]$NomeCliente, [double]$NuovaH, [double]$NuovoD, [string]$DirDestinazione)

    $info = [BotteCore]::Trova()
    $p = $info.Split('|')
    if ($p[0] -ne 'OK') { Write-Host $p[1] -ForegroundColor Red; return $null }
    $pathSorgente = $p[1]; $nComp = $p[2]; $H0 = [double]::Parse($p[3].Replace(',','.'), [System.Globalization.CultureInfo]::InvariantCulture); $D0 = [double]::Parse($p[4].Replace(',','.'), [System.Globalization.CultureInfo]::InvariantCulture)

    $nomeFileSorg = [System.IO.Path]::GetFileName($pathSorgente)
    $prefisso = $nomeFileSorg.Split('-')[0].Trim()

    $sH = if ($NuovaH -gt 0) { $NuovaH / $H0 } else { 1.0 }
    $sD = if ($NuovoD -gt 0) { $NuovoD / $D0 } else { 1.0 }

    if (-not (Test-Path $DirDestinazione)) { New-Item -ItemType Directory -Force $DirDestinazione | Out-Null }
    elseif ((Get-ChildItem $DirDestinazione -Force | Measure-Object).Count -gt 0) {
        Write-Host "ERRORE: la cartella di destinazione esiste e NON e' vuota. Mi fermo per non sovrascrivere nulla." -ForegroundColor Red; return $null
    }

    Write-Host ""
    Write-Host ("Copio il progetto ({0} componenti)..." -f $nComp)
    $esitoCopia = [BotteCore]::Copia($pathSorgente, $DirDestinazione, ($prefisso + "-"), ($NumeroNuovo + "-"))
    $rigaVer = ($esitoCopia -split "`n") | Where-Object { $_ -like "VERIFICA|*" } | Select-Object -First 1
    if (-not $rigaVer) { Write-Host "Copia fallita:`n$esitoCopia" -ForegroundColor Red; return $null }
    $v = $rigaVer.Trim().Split('|')
    if ([int]$v[2] -gt 0) { Write-Host ("STOP: {0} riferimenti puntano ancora fuori dalla cartella nuova. Nessuna quota toccata." -f $v[2]) -ForegroundColor Red; return $null }
    $pathAsmNuovo = $v[3]
    if (-not (Test-Path $pathAsmNuovo)) { Write-Host "STOP: l'assieme copiato non risulta su disco ($pathAsmNuovo)." -ForegroundColor Red; return $null }
    Write-Host ("  copia ok, {0} riferimenti verificati" -f $v[1]) -ForegroundColor Green

    Write-Host ("Applico le misure (altezza x{0:0.###}, diametro x{1:0.###})..." -f $sH, $sD)
    $dirSorgente = [System.IO.Path]::GetDirectoryName($pathSorgente)
    $esitoApplica = [BotteCore]::Applica($DirDestinazione, $dirSorgente, $pathAsmNuovo, [string[]]$Regole, $sH, $sD)
    if ($esitoApplica.StartsWith("ERR|") -or $esitoApplica.StartsWith("ABORT|")) { Write-Host $esitoApplica -ForegroundColor Red; return $null }

    $righe = $esitoApplica -split "`n"
    $esito = ($righe | Where-Object { $_ -like "ESITO|*" } | Select-Object -First 1).Trim().Split('|')
    $nonMappate = $righe | Where-Object { $_ -like "NONMAP|*" }
    $errori = $righe | Where-Object { $_ -like "KO|*" }
    $modifiche = $righe | Where-Object { $_ -like "MOD|*" }
    $sospesi = $righe | Where-Object { $_ -like "SOSPESO|*" }
    $estranee = $righe | Where-Object { $_ -like "ESTRANEA|*" }

    # report su file
    $report = @()
    $report += "RIGENERA BOTTE - report " + (Get-Date -Format "dd/MM/yyyy HH:mm")
    $report += "Sorgente: $pathSorgente"
    $report += "Nuovo:    $pathAsmNuovo"
    $report += ("Fattori:  altezza x{0:0.####}  diametro x{1:0.####}" -f $sH, $sD)
    $err2 = $esito[4].Split('~')   # errori prima~dopo le modifiche
    $report += ("Quote modificate: {0}   lasciate fisse: {1}   non mappate: {2}   errori ricostruzione: {3} gia' presenti nell'originale, {4} dopo le modifiche" -f $esito[1], $esito[2], $esito[3], $err2[0], $err2[1])
    $report += ("Ingombro finale: {0} x {1} mm (prima: {2} x {3})" -f $esito[5], $esito[6], $H0, $D0)
    $report += ""
    $report += "--- MODIFICHE ---"
    $report += $modifiche | ForEach-Object { $q = $_.Trim().Split('|'); "  {0} / {1}: {2} -> {3} mm ({4})" -f $q[1], $q[2], $q[3], $q[4], $q[5] }
    if ($nonMappate) { $report += ""; $report += "--- QUOTE NON MAPPATE (lasciate come nell'originale: controllale) ---"
        $report += $nonMappate | ForEach-Object { $q = $_.Trim().Split('|'); "  {0} / {1} = {2} mm" -f $q[1], $q[2], $q[3] } }
    if ($estranee) { $report += ""; $report += "--- PARTI ESTRANEE ALLA BOTTE (lasciate intatte: bottiglie, decorazioni, ecc.) ---"
        $report += $estranee | ForEach-Object { $q = $_.Trim().Split('|'); "  {0} ({1} quote, nessuna toccata)" -f $q[1], $q[2] } }
    if ($sospesi) { $report += ""; $report += "--- COMPONENTI SOSPESI (copiati ma NON riscalati: se li riattivi, controllane le misure) ---"
        $report += $sospesi | ForEach-Object { "  " + $_.Trim().Split('|')[1] } }
    if ($errori) { $report += ""; $report += "--- ERRORI DI RICOSTRUZIONE ---"; $report += $errori | ForEach-Object { "  " + $_.Trim() } }
    $fileReport = Join-Path $DirDestinazione ($NumeroNuovo + "-rigenerazione-report.txt")
    [System.IO.File]::WriteAllLines($fileReport, $report, (New-Object System.Text.UTF8Encoding $true))

    Write-Host ""
    Write-Host ("Quote modificate: {0} | fisse: {1} | non mappate: {2} | errori: {3} prima -> {4} dopo" -f $esito[1], $esito[2], $esito[3], $err2[0], $err2[1]) -ForegroundColor $(if ([int]$err2[1] -le [int]$err2[0]) { 'Green' } else { 'Yellow' })
    Write-Host ("Ingombro nuovo: {0} x {1} mm" -f $esito[5], $esito[6])
    Write-Host ("Report: {0}" -f $fileReport)
    return $pathAsmNuovo
}

if ($CollaudoInterno) { return }   # in collaudo le funzioni vengono chiamate dall'esterno

# ================= PROCEDURA GUIDATA =================
Write-Host "=============================================="
Write-Host "   RIGENERA BOTTE - La Botteria della Scala"
Write-Host "=============================================="
Write-Host ""

$info = [BotteCore]::Trova()
$p = $info.Split('|')
if ($p[0] -ne 'OK') { Write-Host $p[1] -ForegroundColor Red; try { Read-Host "Apri in SolidWorks l'assieme del progetto piu' simile e rilancia. Invio per chiudere" } catch {}; exit 1 }
$pathSorgente = $p[1]
$H0 = [double]::Parse($p[3].Replace(',','.'), [System.Globalization.CultureInfo]::InvariantCulture)
$D0 = [double]::Parse($p[4].Replace(',','.'), [System.Globalization.CultureInfo]::InvariantCulture)

Write-Host ("Progetto di partenza: " + [System.IO.Path]::GetFileName($pathSorgente))
Write-Host ("  ({0} componenti, ingombro attuale {1} x {2} mm: altezza x diametro)" -f $p[2], $p[3], $p[4])
Write-Host ""

$numero = Leggi "Numero del nuovo progetto (es. 201)" ""
if (-not $numero) { Write-Host "Serve un numero progetto."; try { Read-Host } catch {}; exit 1 }
$cliente = Leggi "Nome cliente (per la cartella)" ""
$dirClienti = "C:\Users\andre\OneDrive - Steel Head di Andrea Canovi\Produzione NEW\Desktop\FILE CONDIVISI\Disegni SW\clienti"
$nomeCartella = if ($cliente) { "$numero - $cliente" } else { "$numero" }
$dirDest = Join-Path $dirClienti $nomeCartella
Write-Host ("La nuova cartella sara': " + $dirDest)
Write-Host ""
Write-Host "Come vuoi dimensionare la botte nuova?"
Write-Host "  1) Misure dirette (nuova altezza e/o nuovo diametro)"
Write-Host "  2) Inglobare una cantina vino / elettrodomestico (gli costruisco il guscio attorno)"
Write-Host "  3) Solo copia col nuovo numero (misure invariate)"
$modo = ""
while ($modo -notin @("1","2","3")) {
    $modo = Leggi "Scelta (1, 2 o 3)" "1"
    if ($modo -notin @("1","2","3")) { Write-Host "  Scrivi solo 1, 2 o 3 e premi Invio (le misure te le chiedo dopo)." -ForegroundColor Yellow }
}

$nuovaH = 0.0; $nuovoD = 0.0
switch ($modo) {
    "1" {
        $nuovaH = LeggiNumero "Nuova altezza esterna in mm (Invio = invariata)" $H0
        if ($nuovaH -gt 0 -and $nuovaH -lt $H0 * 0.3 -and $nuovaH -lt 400) {
            Write-Host ("  {0} mm e' pochissimo: forse intendevi {1} mm? (le misure sono in millimetri)" -f $nuovaH, ($nuovaH*10)) -ForegroundColor Yellow
            $nuovaH = LeggiNumero "Nuova altezza esterna in mm" ($nuovaH*10)
        }
        $nuovoD = LeggiNumero "Nuovo diametro esterno in mm (Invio = invariato)" $D0
        if ($nuovoD -gt 0 -and $nuovoD -lt $D0 * 0.3 -and $nuovoD -lt 300) {
            Write-Host ("  {0} mm e' pochissimo: forse intendevi {1} mm? (le misure sono in millimetri)" -f $nuovoD, ($nuovoD*10)) -ForegroundColor Yellow
            $nuovoD = LeggiNumero "Nuovo diametro esterno in mm" ($nuovoD*10)
        }
    }
    "2" {
        Write-Host ""
        Write-Host "Misure dell'elettrodomestico da inglobare:"
        $vL = LeggiNumero "  larghezza (mm)" 0
        $vP = LeggiNumero "  profondita' (mm)" 0
        $vH = LeggiNumero "  altezza (mm)" 0
        $margD = LeggiNumero "Margine attorno (aria + struttura, mm)" 40
        $margH = LeggiNumero "Margine sopra+sotto totale (mm)" 150
        $diagonale = [Math]::Sqrt($vL*$vL + $vP*$vP)
        $nuovoD = [Math]::Ceiling($diagonale + 2*$margD)
        $nuovaH = [Math]::Ceiling($vH + $margH)
        if ($nuovaH -lt $H0 * 0.5) { $nuovaH = $H0 }   # sentinella: mai una botte nana per sbaglio
        Write-Host ""
        Write-Host ("Per far entrare {0} x {1} x {2} mm servono circa: diametro {3} mm, altezza {4} mm" -f $vL, $vP, $vH, $nuovoD, $nuovaH) -ForegroundColor Cyan
        $nuovaH = LeggiNumero "Confermi l'altezza? (puoi correggerla)" $nuovaH
        $nuovoD = LeggiNumero "Confermi il diametro? (puoi correggerlo)" $nuovoD
    }
    "3" { $nuovaH = $H0; $nuovoD = $D0 }
}

Write-Host ""
Write-Host ("RIEPILOGO: progetto {0} -> {1} | altezza {2} -> {3} mm | diametro {4} -> {5} mm" -f [System.IO.Path]::GetFileName($pathSorgente), $nomeCartella, $H0, $nuovaH, $D0, $nuovoD) -ForegroundColor Cyan
$conferma = Leggi "Procedo? (s/n)" "s"
if ($conferma -ne 's' -and $conferma -ne 'S' -and $conferma -ne 'si') { Write-Host "Annullato, nessun file creato."; try { Read-Host } catch {}; exit 0 }

$pathNuovo = Avvia-Rigenerazione -NumeroNuovo $numero -NomeCliente $cliente -NuovaH $nuovaH -NuovoD $nuovoD -DirDestinazione $dirDest
if ($pathNuovo) {
    Write-Host ""
    Write-Host "Apro il nuovo assieme in SolidWorks per il tuo controllo..."
    $null = [BotteCore]::ApriVisibile($pathNuovo)
    Write-Host "FATTO. Controlla il modello e il report nella cartella nuova." -ForegroundColor Green
}
try { Read-Host "`nInvio per chiudere" } catch {}
