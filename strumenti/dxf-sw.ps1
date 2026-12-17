# ============================================================================
# DXF SolidWorks
# Dall'assieme (o dalla parte) APERTO in SolidWorks esporta il DXF 1:1 del
# profilo di ogni parte "da taglio": per ciascuna parte prende la faccia piana
# piu' grande (il profilo) e salva <cartella assieme>\DXF\<nome parte>.dxf.
# Ogni parte UNA volta sola, con quantita' conteggiata; i pezzi 3D non piatti
# vengono saltati e segnalati. Alla fine apre un'anteprima HTML con le
# miniature di tutti i profili, quantita' e ingombri in mm.
#
# Costole: se in un progetto ce ne sono 2 o piu' uguali, scrive anche
# "nesting costole - <nome parte>.dxf" accanto all'assieme: tutte affiancate con
# il taglio in comune (vedi affianca-costole.ps1). Lo stesso per i frontalini del
# cassetto con il loro incastro in fondo: "nesting frontalino - <nome parte>.dxf".
# Stanno FUORI dalla cartella DXF, altrimenti il Nesting li conterebbe due volte.
#
# Uso: doppio clic su "DXF-SW.bat" con SolidWorks aperto.
# Note: - solo lettura sui file CAD; scrive SOLO dentro la cartella DXF\
#       - criterio "pezzo piatto": esistono due facce piane parallele simili
#         a distanza (spessore) <= 80 mm
# -PerDistinta: chiamato da distinta-sw.ps1 -> sempre l'assieme (mai la sola parte
#   attiva), niente anteprima nel browser e niente attesa di INVIO.
# ============================================================================
param([switch]$PerDistinta)

$ErrorActionPreference = 'Stop'

$dll = "C:\Program Files\SOLIDWORKS Corp\SOLIDWORKS (2)\api\redist\SolidWorks.Interop.sldworks.dll"
if (-not (Test-Path $dll)) {
    $dll = Get-ChildItem "C:\Program Files\SOLIDWORKS Corp" -Recurse -Filter "SolidWorks.Interop.sldworks.dll" -ErrorAction SilentlyContinue |
           Select-Object -First 1 -ExpandProperty FullName
}
if (-not $dll) { Write-Host "ERRORE: DLL API SolidWorks non trovata."; try { Read-Host "INVIO per chiudere" } catch {}; exit 1 }

$src = @'
using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using SolidWorks.Interop.sldworks;

public static class DxfDump {

    class Voce { public string Nome; public string Path; public int Qta; public ModelDoc2 Doc; }

    static Face2 FacciaProfilo(PartDoc pd, out string motivo, out double spessoreMm) {
        motivo = ""; spessoreMm = 0;
        object[] bodies = null;
        try { bodies = (object[])pd.GetBodies2(0 /*solidi*/, true); } catch {}
        if (bodies == null || bodies.Length == 0) { motivo = "nessun corpo solido"; return null; }

        // raccolgo tutte le facce piane: area, normale, punto
        List<Face2> facce = new List<Face2>();
        List<double> aree = new List<double>();
        List<double[]> normali = new List<double[]>();
        List<double[]> punti = new List<double[]>();
        foreach (object ob in bodies) {
            Body2 b = ob as Body2; if (b == null) continue;
            object[] fs = (object[])b.GetFaces(); if (fs == null) continue;
            foreach (object of in fs) {
                Face2 f = of as Face2; if (f == null) continue;
                Surface s = f.GetSurface() as Surface; if (s == null || !s.IsPlane()) continue;
                double[] pp = (double[])s.PlaneParams;      // [nx ny nz px py pz]
                double ln = Math.Sqrt(pp[0]*pp[0]+pp[1]*pp[1]+pp[2]*pp[2]);
                if (ln < 1e-12) continue;
                facce.Add(f); aree.Add(f.GetArea());
                normali.Add(new double[]{pp[0]/ln, pp[1]/ln, pp[2]/ln});
                punti.Add(new double[]{pp[3], pp[4], pp[5]});
            }
        }
        if (facce.Count == 0) { motivo = "nessuna faccia piana"; return null; }

        // faccia piana piu' grande
        int imax = 0;
        for (int i = 1; i < facce.Count; i++) if (aree[i] > aree[imax]) imax = i;

        // pezzo "piatto": esiste una faccia parallela opposta, area simile, entro 80 mm
        bool piatto = false; double distMin = double.MaxValue;
        for (int i = 0; i < facce.Count; i++) {
            if (i == imax) continue;
            double dot = normali[i][0]*normali[imax][0] + normali[i][1]*normali[imax][1] + normali[i][2]*normali[imax][2];
            if (Math.Abs(dot) < 0.999) continue;
            if (aree[i] < 0.5 * aree[imax]) continue;
            double[] d = new double[]{ punti[i][0]-punti[imax][0], punti[i][1]-punti[imax][1], punti[i][2]-punti[imax][2] };
            double dist = Math.Abs(d[0]*normali[imax][0] + d[1]*normali[imax][1] + d[2]*normali[imax][2]);
            if (dist > 1e-6 && dist <= 0.080) { piatto = true; if (dist < distMin) distMin = dist; }   // 80 mm
        }
        if (!piatto) { motivo = "pezzo 3D (nessuno spessore costante <= 80 mm)"; return null; }
        spessoreMm = Math.Round(distMin * 1000.0, 1);
        return facce[imax];
    }

    // ── Scrittura diretta del DXF (R12: LINE/ARC/CIRCLE) dalla geometria ────
    // Niente ExportToDWG2: su questa installazione rifiuta l'export da API.
    // Leggiamo i bordi della faccia e scriviamo noi il file, 1:1 in mm.

    static readonly System.Globalization.CultureInfo Inv = System.Globalization.CultureInfo.InvariantCulture;

    static double[] Proietta(double[] p, double[] o, double[] ax, double[] ay) {
        double dx = p[0]-o[0], dy = p[1]-o[1], dz = p[2]-o[2];
        return new double[] { (dx*ax[0]+dy*ax[1]+dz*ax[2])*1000.0, (dx*ay[0]+dy*ay[1]+dz*ay[2])*1000.0 }; // m -> mm
    }
    static string N(double v) { return v.ToString("0.####", Inv); }
    static void Linea(StringBuilder sb, double[] a, double[] b) {
        sb.Append("0\nLINE\n8\n0\n10\n").Append(N(a[0])).Append("\n20\n").Append(N(a[1]))
          .Append("\n11\n").Append(N(b[0])).Append("\n21\n").Append(N(b[1])).Append("\n");
    }

    static bool ScriviDxf(Face2 faccia, string dxf, out string motivo) {
        motivo = "";
        Surface sup = faccia.GetSurface() as Surface;
        double[] pp = (double[])sup.PlaneParams;                       // [nx ny nz px py pz]
        double ln = Math.Sqrt(pp[0]*pp[0]+pp[1]*pp[1]+pp[2]*pp[2]);
        double[] n = new double[]{ pp[0]/ln, pp[1]/ln, pp[2]/ln };
        double[] o = new double[]{ pp[3], pp[4], pp[5] };
        // assi nel piano: ax = n x k (o n x i se n quasi verticale), ay = n x ax
        double[] k = (Math.Abs(n[2]) < 0.9) ? new double[]{0,0,1} : new double[]{1,0,0};
        double[] ax = new double[]{ n[1]*k[2]-n[2]*k[1], n[2]*k[0]-n[0]*k[2], n[0]*k[1]-n[1]*k[0] };
        double la = Math.Sqrt(ax[0]*ax[0]+ax[1]*ax[1]+ax[2]*ax[2]);
        ax[0]/=la; ax[1]/=la; ax[2]/=la;
        double[] ay = new double[]{ n[1]*ax[2]-n[2]*ax[1], n[2]*ax[0]-n[0]*ax[2], n[0]*ax[1]-n[1]*ax[0] };

        object[] edges = (object[])faccia.GetEdges();
        if (edges == null || edges.Length == 0) { motivo = "faccia senza bordi"; return false; }

        StringBuilder sb = new StringBuilder();
        sb.Append("0\nSECTION\n2\nHEADER\n9\n$INSUNITS\n70\n4\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n");

        foreach (object oe in edges) {
            Edge e = oe as Edge; if (e == null) continue;
            Curve c = e.GetCurve() as Curve; if (c == null) continue;
            Vertex v0 = e.GetStartVertex() as Vertex;
            Vertex v1 = e.GetEndVertex() as Vertex;

            if (c.IsLine() && v0 != null && v1 != null) {
                double[] a = Proietta((double[])v0.GetPoint(), o, ax, ay);
                double[] b = Proietta((double[])v1.GetPoint(), o, ax, ay);
                Linea(sb, a, b);
                continue;
            }
            if (c.IsCircle()) {
                double[] cp = (double[])c.CircleParams;                // cx cy cz  axx axy axz  r
                double[] cc = Proietta(new double[]{cp[0],cp[1],cp[2]}, o, ax, ay);
                double r = cp[6]*1000.0;
                if (v0 == null || v1 == null) {                        // cerchio completo (foro)
                    sb.Append("0\nCIRCLE\n8\n0\n10\n").Append(N(cc[0])).Append("\n20\n").Append(N(cc[1]))
                      .Append("\n40\n").Append(N(r)).Append("\n");
                    continue;
                }
                // arco: angoli di inizio/fine + verso dal punto medio REALE del bordo.
                // NB: Evaluate2 sui parametri della curva usa un riferimento diverso dal
                // modello (verificato: punti fuori scala) — il punto medio affidabile
                // viene da GetTessPts ancorato ai vertici.
                double[] p0g = (double[])v0.GetPoint();
                double[] p1g = (double[])v1.GetPoint();
                double[] a = Proietta(p0g, o, ax, ay);
                double[] b = Proietta(p1g, o, ax, ay);
                double[] m;
                try {
                    double[] tess = (double[])c.GetTessPts(0.00001, 0.000001, p0g, p1g);
                    int nt = tess.Length / 3; int im = nt / 2;
                    m = Proietta(new double[]{ tess[im*3], tess[im*3+1], tess[im*3+2] }, o, ax, ay);
                } catch { Linea(sb, a, b); continue; }   // estremo fallback: corda
                double a0 = Math.Atan2(a[1]-cc[1], a[0]-cc[0]);
                double a1 = Math.Atan2(b[1]-cc[1], b[0]-cc[0]);
                double am = Math.Atan2(m[1]-cc[1], m[0]-cc[0]);
                double d1 = am - a0; while (d1 < 0) d1 += 2*Math.PI; while (d1 >= 2*Math.PI) d1 -= 2*Math.PI;
                double d2 = a1 - a0; while (d2 <= 0) d2 += 2*Math.PI; while (d2 > 2*Math.PI) d2 -= 2*Math.PI;
                double g0, g1;
                if (d1 <= d2) { g0 = a0; g1 = a1; } else { g0 = a1; g1 = a0; }   // DXF: sempre antiorario
                sb.Append("0\nARC\n8\n0\n10\n").Append(N(cc[0])).Append("\n20\n").Append(N(cc[1]))
                  .Append("\n40\n").Append(N(r))
                  .Append("\n50\n").Append(N(g0*180.0/Math.PI))
                  .Append("\n51\n").Append(N(g1*180.0/Math.PI)).Append("\n");
                continue;
            }
            // curva generica (spline, ellisse...): spezzata fitta via GetTessPts
            // ancorato ai vertici (corda max 0,01 mm) — stessi motivi di cui sopra.
            {
                if (v0 == null || v1 == null) continue;   // curva chiusa non circolare: caso non gestito
                double[] p0g = (double[])v0.GetPoint();
                double[] p1g = (double[])v1.GetPoint();
                double[] tess = null;
                try { tess = (double[])c.GetTessPts(0.00001, 0.000001, p0g, p1g); } catch {}
                if (tess == null || tess.Length < 6) { Linea(sb, Proietta(p0g,o,ax,ay), Proietta(p1g,o,ax,ay)); continue; }
                double[] prec = null;
                for (int i = 0; i < tess.Length/3; i++) {
                    double[] q = Proietta(new double[]{ tess[i*3], tess[i*3+1], tess[i*3+2] }, o, ax, ay);
                    if (prec != null) Linea(sb, prec, q);
                    prec = q;
                }
            }
        }

        sb.Append("0\nENDSEC\n0\nEOF\n");
        File.WriteAllText(dxf, sb.ToString());
        return true;
    }

    public static string Run(bool soloAssieme) {
        SldWorks sw;
        try { sw = (SldWorks)System.Runtime.InteropServices.Marshal.GetActiveObject("SldWorks.Application"); }
        catch { return "FATALE|SolidWorks non risulta aperto."; }

        ModelDoc2 attivo = sw.ActiveDoc as ModelDoc2;
        string pAttivo = (attivo != null) ? attivo.GetPathName() : null;

        List<Voce> voci = new List<Voce>();
        ModelDoc2 principale = null;

        if (!soloAssieme && pAttivo != null && pAttivo.ToLower().EndsWith(".sldprt")) {
            // modalita' parte singola
            principale = attivo;
            Voce v = new Voce(); v.Path = pAttivo; v.Nome = Path.GetFileNameWithoutExtension(pAttivo);
            v.Qta = 1; v.Doc = attivo; voci.Add(v);
        } else {
            ModelDoc2 doc = (pAttivo != null && pAttivo.ToLower().EndsWith(".sldasm")) ? attivo : null;
            if (doc == null) {
                ModelDoc2 d = sw.GetFirstDocument() as ModelDoc2;
                int maxComp = -1;
                while (d != null) {
                    string p = d.GetPathName();
                    if (p != null && p.ToLower().EndsWith(".sldasm")) {
                        int nc = 0;
                        try { object[] cc = (object[])((AssemblyDoc)d).GetComponents(false); if (cc != null) nc = cc.Length; } catch {}
                        if (nc > maxComp) { maxComp = nc; doc = d; }
                    }
                    d = d.GetNext() as ModelDoc2;
                }
            }
            if (doc == null) return "FATALE|Nessun assieme o parte aperti in SolidWorks.";
            principale = doc;
            AssemblyDoc asm = doc as AssemblyDoc;
            try { asm.ResolveAllLightWeightComponents(false); } catch {}
            object[] comps = (object[])asm.GetComponents(false);
            if (comps == null) return "FATALE|Nessun componente nell'assieme.";
            Dictionary<string, Voce> mappa = new Dictionary<string, Voce>();
            foreach (object o in comps) {
                Component2 c = o as Component2; if (c == null) continue;
                bool sup = false; try { sup = c.IsSuppressed(); } catch {}
                if (sup) continue;
                try { if (c.ExcludeFromBOM) continue; } catch {}
                string path = c.GetPathName(); if (path == null) continue;
                if (!path.ToLower().EndsWith(".sldprt")) continue;
                string key = path.ToLower();
                if (mappa.ContainsKey(key)) { mappa[key].Qta++; continue; }
                Voce v = new Voce(); v.Path = path; v.Nome = Path.GetFileNameWithoutExtension(path);
                v.Qta = 1; v.Doc = c.GetModelDoc2() as ModelDoc2;
                mappa[key] = v; voci.Add(v);
            }
        }

        string dirOut = Path.Combine(Path.GetDirectoryName(principale.GetPathName()), "DXF");
        Directory.CreateDirectory(dirOut);

        StringBuilder sb = new StringBuilder();
        sb.AppendLine("ASM|" + principale.GetPathName() + "|" + dirOut);

        foreach (Voce v in voci) {
            if (v.Doc == null) { sb.AppendLine("SKIP|" + v.Nome + "|" + v.Qta + "|componente non caricato in memoria"); continue; }
            PartDoc pd = v.Doc as PartDoc;
            if (pd == null) { sb.AppendLine("SKIP|" + v.Nome + "|" + v.Qta + "|non e' una parte"); continue; }
            string motivo; double spessore;
            Face2 faccia = FacciaProfilo(pd, out motivo, out spessore);
            if (faccia == null) { sb.AppendLine("SKIP|" + v.Nome + "|" + v.Qta + "|" + motivo); continue; }
            string dxf = Path.Combine(dirOut, v.Nome + ".dxf");
            bool ok = false; string mErr = "";
            try { ok = ScriviDxf(faccia, dxf, out mErr); } catch (Exception ex) { mErr = ex.Message; }
            if (ok) sb.AppendLine("OK|" + v.Nome + "|" + v.Qta + "|" + dxf + "|" + spessore.ToString("0.#", Inv));
            else    sb.AppendLine("ERR|" + v.Nome + "|" + v.Qta + "|" + (mErr == "" ? "scrittura DXF fallita" : mErr));
        }
        return sb.ToString();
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
if (-not $PerDistinta) { . (Join-Path $PSScriptRoot "affianca-costole.ps1") }

$esito = [DxfDump]::Run([bool]$PerDistinta)
$righe = $esito -split "`r?`n" | Where-Object { $_.Trim() -ne '' }

if ($righe[0].StartsWith('FATALE|')) {
    Write-Host ($righe[0] -replace '^FATALE\|','ERRORE: ')
    if (-not $PerDistinta) { try { Read-Host "INVIO per chiudere" } catch {} }
    exit 1
}

$testa  = $righe[0] -split '\|'
$dirOut = $testa[2]
Write-Host ""
Write-Host ("Documento: " + $testa[1])
Write-Host ("Cartella DXF: " + $dirOut)
Write-Host ("-" * 60)

# ── Parser DXF -> polilinee per l'anteprima SVG ─────────────────────────────
function Convert-DxfPoly([string]$file) {
    $l = [System.IO.File]::ReadAllLines($file)
    $ents = New-Object System.Collections.ArrayList
    $sezione = ''; $cur = $null
    for ($i = 0; $i + 1 -lt $l.Count; $i += 2) {
        $code = 0; [void][int]::TryParse($l[$i].Trim(), [ref]$code)
        $val = $l[$i+1].Trim()
        if ($code -eq 0) {
            if ($val -eq 'SECTION') { $sezione = '?'; $cur = $null; continue }
            if ($val -eq 'ENDSEC')  { $sezione = '';  $cur = $null; continue }
            if ($sezione -eq 'ENTITIES') {
                $cur = @{ tipo = $val; cod = New-Object System.Collections.ArrayList }
                [void]$ents.Add($cur)
            } else { $cur = $null }
            continue
        }
        if ($code -eq 2 -and $sezione -eq '?') { $sezione = $val; continue }
        if ($null -ne $cur) { [void]$cur.cod.Add(@($code, $val)) }
    }

    $polys = New-Object System.Collections.ArrayList   # ogni voce: lista di coppie (x,y) con y gia' invertita per SVG
    $num = { param($s) [double]::Parse($s, [System.Globalization.CultureInfo]::InvariantCulture) }

    foreach ($e in $ents) {
        $pts = New-Object System.Collections.ArrayList
        switch ($e.tipo) {
            'LINE' {
                $x1=$y1=$x2=$y2=$null
                foreach ($c in $e.cod) {
                    if ($c[0] -eq 10) { $x1 = & $num $c[1] }; if ($c[0] -eq 20) { $y1 = & $num $c[1] }
                    if ($c[0] -eq 11) { $x2 = & $num $c[1] }; if ($c[0] -eq 21) { $y2 = & $num $c[1] }
                }
                if ($null -ne $x1 -and $null -ne $x2) { [void]$pts.Add(@($x1,-$y1)); [void]$pts.Add(@($x2,-$y2)) }
            }
            'CIRCLE' {
                $cx=$cy=$r=$null
                foreach ($c in $e.cod) {
                    if ($c[0] -eq 10) { $cx = & $num $c[1] }; if ($c[0] -eq 20) { $cy = & $num $c[1] }
                    if ($c[0] -eq 40) { $r  = & $num $c[1] }
                }
                if ($null -ne $r) { for ($a=0; $a -le 360; $a+=6) { $t=$a*[Math]::PI/180; [void]$pts.Add(@(($cx+$r*[Math]::Cos($t)), (-($cy+$r*[Math]::Sin($t))))) } }
            }
            'ARC' {
                $cx=$cy=$r=$a0=$a1=$null
                foreach ($c in $e.cod) {
                    if ($c[0] -eq 10) { $cx = & $num $c[1] }; if ($c[0] -eq 20) { $cy = & $num $c[1] }
                    if ($c[0] -eq 40) { $r  = & $num $c[1] }
                    if ($c[0] -eq 50) { $a0 = & $num $c[1] }; if ($c[0] -eq 51) { $a1 = & $num $c[1] }
                }
                if ($null -ne $r -and $null -ne $a0) {
                    if ($a1 -lt $a0) { $a1 += 360 }
                    $passi = [Math]::Max(2, [int](($a1-$a0)/5))
                    for ($k=0; $k -le $passi; $k++) { $t=($a0+($a1-$a0)*$k/$passi)*[Math]::PI/180; [void]$pts.Add(@(($cx+$r*[Math]::Cos($t)), (-($cy+$r*[Math]::Sin($t))))) }
                }
            }
            'LWPOLYLINE' {
                $vx = New-Object System.Collections.ArrayList; $chiusa = $false; $ux = $null
                foreach ($c in $e.cod) {
                    if ($c[0] -eq 70) { if (([int]$c[1]) -band 1) { $chiusa = $true } }
                    if ($c[0] -eq 10) { $ux = & $num $c[1] }
                    if ($c[0] -eq 20) { [void]$vx.Add(@{x=$ux; y=(& $num $c[1]); b=0.0}) }
                    if ($c[0] -eq 42 -and $vx.Count -gt 0) { $vx[$vx.Count-1].b = & $num $c[1] }
                }
                $nseg = if ($chiusa) { $vx.Count } else { $vx.Count - 1 }
                for ($s=0; $s -lt $nseg; $s++) {
                    $p1 = $vx[$s]; $p2 = $vx[(($s+1) % $vx.Count)]
                    if ($s -eq 0) { [void]$pts.Add(@($p1.x, -$p1.y)) }
                    $b = $p1.b
                    if ([Math]::Abs($b) -lt 1e-9) { [void]$pts.Add(@($p2.x, -$p2.y)) }
                    else {
                        $theta = 4.0*[Math]::Atan($b)
                        $dx=$p2.x-$p1.x; $dy=$p2.y-$p1.y; $chord=[Math]::Sqrt($dx*$dx+$dy*$dy)
                        if ($chord -lt 1e-12) { continue }
                        $r = $chord / (2.0*[Math]::Sin([Math]::Abs($theta)/2.0))
                        $mx=($p1.x+$p2.x)/2; $my=($p1.y+$p2.y)/2
                        $h = [Math]::Sqrt([Math]::Max(0.0, $r*$r - $chord*$chord/4.0))
                        $sgn = if ($theta -gt 0) { 1.0 } else { -1.0 }
                        $ccx = $mx - $sgn*$h*($dy/$chord); $ccy = $my + $sgn*$h*($dx/$chord)
                        $f0 = [Math]::Atan2($p1.y-$ccy, $p1.x-$ccx)
                        $passi = [Math]::Max(2, [int]([Math]::Abs($theta)/(5*[Math]::PI/180)))
                        for ($k=1; $k -le $passi; $k++) { $t=$f0+$theta*$k/$passi; [void]$pts.Add(@(($ccx+$r*[Math]::Cos($t)), (-($ccy+$r*[Math]::Sin($t))))) }
                    }
                }
            }
            'SPLINE' {
                $fit = New-Object System.Collections.ArrayList; $ctl = New-Object System.Collections.ArrayList; $ux=$null; $vxx=$null
                foreach ($c in $e.cod) {
                    if ($c[0] -eq 11) { $ux = & $num $c[1] }
                    if ($c[0] -eq 21) { [void]$fit.Add(@($ux, -(& $num $c[1]))) }
                    if ($c[0] -eq 10) { $vxx = & $num $c[1] }
                    if ($c[0] -eq 20) { [void]$ctl.Add(@($vxx, -(& $num $c[1]))) }
                }
                $usa = if ($fit.Count -ge 2) { $fit } else { $ctl }
                foreach ($p in $usa) { [void]$pts.Add($p) }
            }
            'ELLIPSE' {
                $cx=$cy=$mx=$my=$ratio=$t0=$t1=$null
                foreach ($c in $e.cod) {
                    if ($c[0] -eq 10) { $cx = & $num $c[1] }; if ($c[0] -eq 20) { $cy = & $num $c[1] }
                    if ($c[0] -eq 11) { $mx = & $num $c[1] }; if ($c[0] -eq 21) { $my = & $num $c[1] }
                    if ($c[0] -eq 40) { $ratio = & $num $c[1] }
                    if ($c[0] -eq 41) { $t0 = & $num $c[1] }; if ($c[0] -eq 42) { $t1 = & $num $c[1] }
                }
                if ($null -ne $ratio) {
                    if ($null -eq $t0) { $t0 = 0.0 }; if ($null -eq $t1) { $t1 = 2*[Math]::PI }
                    if ($t1 -lt $t0) { $t1 += 2*[Math]::PI }
                    $passi = [Math]::Max(8, [int](($t1-$t0)/0.08))
                    for ($k=0; $k -le $passi; $k++) {
                        $t = $t0 + ($t1-$t0)*$k/$passi
                        $px = $cx + [Math]::Cos($t)*$mx - [Math]::Sin($t)*$ratio*$my
                        $py = $cy + [Math]::Cos($t)*$my + [Math]::Sin($t)*$ratio*$mx
                        [void]$pts.Add(@($px, -$py))
                    }
                }
            }
        }
        if ($pts.Count -ge 2) { [void]$polys.Add($pts) }
    }
    return $polys
}

# ── Costruzione anteprima HTML ──────────────────────────────────────────────
$inv = [System.Globalization.CultureInfo]::InvariantCulture
$card = New-Object System.Collections.ArrayList
$salti = New-Object System.Collections.ArrayList
$affiancate = New-Object System.Collections.ArrayList
$scritti = New-Object System.Collections.ArrayList
$csvNesting = New-Object System.Collections.ArrayList
[void]$csvNesting.Add("nome;quantita;spessore_mm")
$nOk = 0

# Miniatura di un DXF per l'anteprima: @{ svg; dim }
function Get-Miniatura([string]$file) {
    $polys = Convert-DxfPoly $file
    $minX=[double]::MaxValue; $minY=[double]::MaxValue; $maxX=[double]::MinValue; $maxY=[double]::MinValue
    foreach ($pl in $polys) { foreach ($pt in $pl) {
        if ($pt[0] -lt $minX) {$minX=$pt[0]}; if ($pt[0] -gt $maxX) {$maxX=$pt[0]}
        if ($pt[1] -lt $minY) {$minY=$pt[1]}; if ($pt[1] -gt $maxY) {$maxY=$pt[1]}
    } }
    if ($polys.Count -eq 0) { $minX=0;$minY=0;$maxX=1;$maxY=1 }
    $w = $maxX-$minX; $h = $maxY-$minY
    $mrg = [Math]::Max($w,$h)*0.04 + 0.5
    $vb = [string]::Format($inv, "{0:0.###} {1:0.###} {2:0.###} {3:0.###}", ($minX-$mrg), ($minY-$mrg), ($w+2*$mrg), ($h+2*$mrg))
    $paths = ''
    foreach ($pl in $polys) {
        $d = 'M ' + ([string]::Format($inv, "{0:0.###},{1:0.###}", $pl[0][0], $pl[0][1]))
        for ($k=1; $k -lt $pl.Count; $k++) { $d += ' L ' + [string]::Format($inv, "{0:0.###},{1:0.###}", $pl[$k][0], $pl[$k][1]) }
        $paths += "<path d=""$d""/>"
    }
    return @{ svg = "<svg viewBox='$vb' preserveAspectRatio='xMidYMid meet'>$paths</svg>"; dim = [string]::Format($inv, "{0:0.#} x {1:0.#} mm", $w, $h) }
}

foreach ($r in ($righe | Select-Object -Skip 1)) {
    $p = $r -split '\|'
    if ($p[0] -eq 'OK') {
        $nOk++
        $sp = if ($p.Count -gt 4) { $p[4] } else { '' }
        [void]$csvNesting.Add($p[1] + ";" + $p[2] + ";" + $sp)
        Write-Host ("  OK    " + $p[1] + "  (x" + $p[2] + $(if ($sp) { ", sp. $sp mm" } else { '' }) + ")")
        $mini = Get-Miniatura $p[3]
        $svg = $mini.svg; $dim = $mini.dim
        $spTxt = if ($sp) { " &middot; sp. $sp mm" } else { '' }
        [void]$card.Add("<div class='c'>$svg<div class='n'>" + $p[1] + "</div><div class='i'><b>x " + $p[2] + "</b> &middot; $dim$spTxt</div></div>")
        if (-not $PerDistinta) { [void]$scritti.Add(@{ nome = $p[1]; qta = [int]$p[2]; dxf = $p[3]; sp = $sp }) }
    }
    elseif ($p[0] -eq 'SKIP') { Write-Host ("  SALTO " + $p[1] + "  (" + $p[3] + ")"); [void]$salti.Add("<li><b>" + $p[1] + "</b> (x" + $p[2] + ") &mdash; " + $p[3] + "</li>") }
    else                      { Write-Host ("  ERRORE " + $p[1] + "  (" + $p[3] + ")"); [void]$salti.Add("<li style='color:#a00'><b>" + $p[1] + "</b> (x" + $p[2] + ") &mdash; " + $p[3] + "</li>") }
}

# ── Pezzi affiancati con taglio in comune ───────────────────────────────────
# $finale = pezzo diverso in fondo alla pila (incastro) o $null; $volte = quante pile servono
function Add-Affiancata([string]$tipo, $pezzo, [int]$n, $finale, [bool]$verticale, [int]$volte) {
    $file = Join-Path (Split-Path $dirOut -Parent) ("nesting $tipo - " + $pezzo.nome.Trim() + ".dxf")
    $dxfFin = if ($finale) { $finale.dxf } else { '' }
    try {
        if ($finale -and $finale.sp -ne $pezzo.sp) { $a = @('NO', "incastro e frontalino hanno spessori diversi") }
        else { $a = [AffiancaCostole]::Scrivi($pezzo.dxf, $n, $dxfFin, $verticale, $file) -split '\|' }
    } catch { $a = @('NO', $_.Exception.Message) }
    $nomeFile = [System.IO.Path]::GetFileName($file)
    if ($a[0] -eq 'OK') {
        $cosa = "$n x " + $pezzo.nome.Trim() + $(if ($finale) { " + 1 incastro" } else { '' })
        $ripeti = if ($volte -gt 1) { "DA TAGLIARE $volte VOLTE" } else { '' }
        Write-Host ("  AFFIANCATI  $cosa, passo " + $a[1] + " mm: $nomeFile  $ripeti") -ForegroundColor Green
        $mini = Get-Miniatura $file
        [void]$affiancate.Add("<div class='c aff'>" + $mini.svg + "<div class='n'>$nomeFile</div><div class='i'><b>$cosa</b> &middot; " + $mini.dim + " &middot; sp. " + $pezzo.sp + " mm &middot; passo " + $a[1] + " mm<br>taglio " + $a[2] + " m, " + $a[3] + " m in meno che separati" + $(if ($ripeti) { "<br><b style='color:#a00'>$ripeti</b>" } else { '' }) + "</div></div>")
    } else {
        $vecchio = if (Test-Path -LiteralPath $file) { " Il file affiancato gia' presente NON e' stato aggiornato." } else { "" }
        Write-Host ("  NON AFFIANCATO  " + $pezzo.nome + ": " + $a[1] + "." + $vecchio) -ForegroundColor Yellow
        [void]$salti.Add("<li><b>" + $pezzo.nome + "</b>: non affiancato &mdash; " + $a[1] + "." + $vecchio + "</li>")
    }
}
if ($scritti.Count) {
    foreach ($c in @($scritti | Where-Object { $_.nome -match 'costola' -and $_.nome -notmatch 'chiusura' -and $_.qta -ge 2 })) {
        Add-Affiancata 'costole' $c $c.qta $null $true 1
    }
    # "X - Frontalino" va con "X - Frontalino incastro"; se ce n'e' uno solo per tipo vanno insieme comunque
    $chiave = { param($t) (($t -replace '(?i)incastro','') -replace '[\s_-]+',' ').Trim().ToLower() }
    $incastri = @($scritti | Where-Object { $_.nome -match 'frontalino' -and $_.nome -match 'incastro' })
    $frontalini = @($scritti | Where-Object { $_.nome -match 'frontalino' -and $_.nome -notmatch 'incastro' })
    foreach ($f in $frontalini) {
        $inc = @($incastri | Where-Object { (& $chiave $_.nome) -eq (& $chiave $f.nome) })
        if ($inc.Count -eq 0 -and $incastri.Count -eq 1 -and $frontalini.Count -eq 1) { $inc = $incastri }
        if ($inc.Count -eq 0) { if ($f.qta -ge 2) { Add-Affiancata 'frontalino' $f $f.qta $null $false 1 }; continue }
        $k = $inc[0].qta
        if ($f.qta % $k -ne 0) {   # piu' cassetti: una pila per cassetto, ma i conti devono tornare
            $m = "$($f.qta) frontalini non si dividono in $k cassetti"
            Write-Host ("  NON AFFIANCATO  " + $f.nome + ": $m.") -ForegroundColor Yellow
            [void]$salti.Add("<li><b>" + $f.nome + "</b>: non affiancato &mdash; $m.</li>"); continue
        }
        Add-Affiancata 'frontalino' $f ([int]($f.qta / $k)) $inc[0] $false $k
    }
}

$titolo = [System.IO.Path]::GetFileName($testa[1])
$html = @"
<!DOCTYPE html>
<html lang="it"><head><meta charset="utf-8">
<title>Anteprima DXF - $titolo</title>
<style>
 body{font-family:Segoe UI,Arial,sans-serif;background:#f5f2ec;margin:20px;color:#222}
 h1{font-size:20px} .sub{color:#666;font-size:13px;margin-bottom:18px}
 .g{display:grid;grid-template-columns:repeat(auto-fill,minmax(300px,1fr));gap:14px}
 .c{background:#fff;border:1px solid #ddd;border-radius:8px;padding:10px}
 svg{width:100%;height:190px;display:block}
 path{fill:none;stroke:#111;stroke-width:1;vector-effect:non-scaling-stroke}
 .n{font-weight:600;font-size:13.5px;margin-top:6px;word-break:break-all}
 .i{font-size:12.5px;color:#555}
 h2{font-size:16px;margin:24px 0 10px} .aff svg{height:340px}
 .salti{margin-top:22px;background:#fff7e0;border:1px solid #e5c767;border-radius:8px;padding:10px 16px;font-size:13px}
</style></head><body>
<h1>Anteprima DXF &mdash; $titolo</h1>
<div class="sub">$nOk profili esportati in <b>$dirOut</b> &middot; scala 1:1, quote in mm &middot; generata il $(Get-Date -Format "dd/MM/yyyy HH:mm")</div>
<div class="g">$($card -join "`n")</div>
$(if ($affiancate.Count) { "<h2>Pezzi affiancati, taglio in comune</h2><div class='sub'>Salvati accanto all'assieme, non nella cartella DXF: tagliali al posto dei pezzi singoli, non in aggiunta.</div><div class='g'>" + ($affiancate -join '') + "</div>" })
$(if ($salti.Count) { "<div class='salti'><b>Da controllare (" + $salti.Count + "):</b><ul>" + ($salti -join '') + "</ul></div>" })
</body></html>
"@

$fileHtml = Join-Path $dirOut "anteprima.html"
[System.IO.File]::WriteAllText($fileHtml, $html, (New-Object System.Text.UTF8Encoding($true)))
# distinta per il Nesting (quantita' e spessori: i pezzi di spessore diverso non vanno sulla stessa lastra)
[System.IO.File]::WriteAllLines((Join-Path $dirOut "distinta-nesting.csv"), [string[]]$csvNesting, (New-Object System.Text.UTF8Encoding($false)))

Write-Host ("-" * 60)
Write-Host ("$nOk DXF esportati in " + $dirOut)
if ($salti.Count) { Write-Host ($salti.Count.ToString() + " pezzi saltati (dettaglio nell'anteprima)") }
if ($PerDistinta) { exit 0 }
Write-Host "Apro l'anteprima nel browser..."
Start-Process $fileHtml
Write-Host ""
try { Read-Host "INVIO per chiudere" } catch {}
