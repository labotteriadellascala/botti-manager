# ============================================================================
# Costole affiancate con taglio in comune (usato da dxf-sw.ps1)
# Dal DXF di UNA costola scrive il DXF di N costole accostate, dove il bordo
# esterno di una e' anche il bordo interno della successiva: una sola linea.
# Funziona solo se i due bordi lunghi sono lo stesso arco spostato (stesso
# raggio): altrimenti non scrive nulla e dice perche'.
# Passo = distanza fra i centri dei due archi = larghezza della costola.
# ============================================================================
$srcAffianca = @'
using System;
using System.Collections.Generic;
using System.IO;
using System.Text;

public static class AffiancaCostole {
    static readonly System.Globalization.CultureInfo Inv = System.Globalization.CultureInfo.InvariantCulture;

    // T = 'L' linea (X,Y,X2,Y2) | 'A' arco antiorario (X,Y centro, R, A0, A1 in gradi) | 'C' cerchio
    class Ent { public char T; public double X, Y, X2, Y2, R, A0, A1; }
    // insieme di archi sulla stessa circonferenza
    class Gruppo { public double X, Y, R, Lung; }

    static string N(double v) { return v.ToString("0.####", Inv); }

    static List<Ent> Leggi(string file) {
        string[] l = File.ReadAllLines(file);
        List<Ent> ris = new List<Ent>(); Ent e = null; bool dentro = false;
        for (int i = 0; i + 1 < l.Length; i += 2) {
            string c = l[i].Trim(), v = l[i+1].Trim();
            if (c == "0") {
                e = null;
                if (v == "ENDSEC") dentro = false;
                else if (dentro) {
                    char t = v == "LINE" ? 'L' : v == "ARC" ? 'A' : v == "CIRCLE" ? 'C' : '?';
                    if (t == '?') return null;
                    e = new Ent(); e.T = t; ris.Add(e);
                }
                continue;
            }
            if (c == "2" && v == "ENTITIES") { dentro = true; continue; }
            if (e == null) continue;
            double d; if (!double.TryParse(v, System.Globalization.NumberStyles.Float, Inv, out d)) continue;
            switch (c) {
                case "10": e.X = d; break; case "20": e.Y = d; break;
                case "11": e.X2 = d; break; case "21": e.Y2 = d; break;
                case "40": e.R = d; break; case "50": e.A0 = d; break; case "51": e.A1 = d; break;
            }
        }
        foreach (Ent a in ris) if (a.T == 'A') while (a.A1 <= a.A0) a.A1 += 360;
        return ris;
    }

    static double Dist(double x0, double y0, double x1, double y1) { return Math.Sqrt((x1-x0)*(x1-x0)+(y1-y0)*(y1-y0)); }

    static List<double[]> Punti(Ent e) {
        List<double[]> p = new List<double[]>();
        if (e.T == 'L') { for (int k = 0; k <= 4; k++) p.Add(new double[]{ e.X+(e.X2-e.X)*k/4, e.Y+(e.Y2-e.Y)*k/4 }); return p; }
        double a0 = e.T == 'C' ? 0 : e.A0, a1 = e.T == 'C' ? 360 : e.A1;
        for (int k = 0; k <= 24; k++) { double t = (a0+(a1-a0)*k/24)*Math.PI/180; p.Add(new double[]{ e.X+e.R*Math.Cos(t), e.Y+e.R*Math.Sin(t) }); }
        return p;
    }

    // unisce gli archi sulla stessa circonferenza che si toccano o si sovrappongono
    static List<Ent> UnisciArchi(List<Ent> archi) {
        List<Ent> fuori = new List<Ent>(); bool[] preso = new bool[archi.Count];
        for (int i = 0; i < archi.Count; i++) {
            if (preso[i]) continue;
            Ent g = archi[i]; List<double[]> iv = new List<double[]>();
            for (int j = i; j < archi.Count; j++) {
                Ent b = archi[j];
                if (preso[j] || Math.Abs(b.R-g.R) > 0.02 || Dist(b.X,b.Y,g.X,g.Y) > 0.02) continue;
                preso[j] = true;
                double s = b.A0 - Math.Floor(b.A0/360)*360; iv.Add(new double[]{ s, s+(b.A1-b.A0) });
            }
            // taglio il giro nel punto piu' vuoto, cosi' nessun arco sta a cavallo dello zero
            iv.Sort(delegate(double[] p, double[] q) { return p[0].CompareTo(q[0]); });
            double tol = 0.02/g.R*180/Math.PI; List<double[]> un = new List<double[]>();
            foreach (double[] v in iv) {
                if (un.Count > 0 && v[0] <= un[un.Count-1][1]+tol) { if (v[1] > un[un.Count-1][1]) un[un.Count-1][1] = v[1]; }
                else un.Add(v);
            }
            if (un.Count > 1 && un[un.Count-1][1]-360 >= un[0][0]-tol) {
                double[] u = un[un.Count-1]; u[1] = Math.Max(u[1], un[0][1]+360); un.RemoveAt(0);
            }
            foreach (double[] v in un) { Ent a = new Ent(); a.T='A'; a.X=g.X; a.Y=g.Y; a.R=g.R; a.A0=v[0]; a.A1=v[1]; fuori.Add(a); }
        }
        return fuori;
    }

    // unisce le linee sulla stessa retta che si sovrappongono (i trattini delle curve restano come sono)
    static void UnisciLinee(List<Ent> l) {
        bool ancora = true;
        while (ancora) {
            ancora = false;
            for (int i = 0; i < l.Count && !ancora; i++) {
                Ent a = l[i]; double la = Dist(a.X,a.Y,a.X2,a.Y2); if (la < 2) continue;
                double ux = (a.X2-a.X)/la, uy = (a.Y2-a.Y)/la;
                for (int j = i+1; j < l.Count; j++) {
                    Ent b = l[j]; if (Dist(b.X,b.Y,b.X2,b.Y2) < 2) continue;
                    if (Math.Abs((b.X-a.X)*uy-(b.Y-a.Y)*ux) > 0.02 || Math.Abs((b.X2-a.X)*uy-(b.Y2-a.Y)*ux) > 0.02) continue;
                    double t0 = (b.X-a.X)*ux+(b.Y-a.Y)*uy, t1 = (b.X2-a.X)*ux+(b.Y2-a.Y)*uy;
                    double lo = Math.Min(t0,t1), hi = Math.Max(t0,t1);
                    if (lo > la-0.02 || hi < 0.02) continue;      // solo accostate o distanti: due tagli diversi
                    double m0 = Math.Min(0,lo), m1 = Math.Max(la,hi), x = a.X, y = a.Y;
                    a.X = x+ux*m0; a.Y = y+uy*m0; a.X2 = x+ux*m1; a.Y2 = y+uy*m1;
                    l.RemoveAt(j); ancora = true; break;
                }
            }
        }
    }

    static double Lunghezza(List<Ent> l) {
        double s = 0;
        foreach (Ent e in l) s += e.T == 'L' ? Dist(e.X,e.Y,e.X2,e.Y2) : e.T == 'C' ? 2*Math.PI*e.R : (e.A1-e.A0)*Math.PI/180*e.R;
        return s;
    }

    // "OK|passo mm|metri di taglio|metri risparmiati"  oppure  "NO|motivo"
    public static string Scrivi(string dxfUna, int n, string dxfOut) {
        if (n < 2) return "NO|ce n'e' una sola";
        List<Ent> una = Leggi(dxfUna);
        if (una == null || una.Count == 0) return "NO|profilo con curve non gestite";

        double minX = 1e9, minY = 1e9, maxX = -1e9, maxY = -1e9;
        foreach (Ent e in una) foreach (double[] p in Punti(e)) {
            minX = Math.Min(minX,p[0]); maxX = Math.Max(maxX,p[0]); minY = Math.Min(minY,p[1]); maxY = Math.Max(maxY,p[1]);
        }
        double lungo = Math.Max(maxX-minX, maxY-minY);

        List<Gruppo> gr = new List<Gruppo>();
        foreach (Ent e in una) {
            if (e.T != 'A' || e.R < 200) continue;
            Gruppo g = null;
            foreach (Gruppo k in gr) if (Math.Abs(k.R-e.R) < 0.02 && Dist(k.X,k.Y,e.X,e.Y) < 0.02) { g = k; break; }
            if (g == null) { g = new Gruppo(); g.X = e.X; g.Y = e.Y; g.R = e.R; gr.Add(g); }
            g.Lung += (e.A1-e.A0)*Math.PI/180*e.R;
        }
        gr.RemoveAll(delegate(Gruppo g) { return g.Lung < lungo*0.4; });
        if (gr.Count < 2) return "NO|non ha due bordi lunghi ad arco";

        Gruppo est = null, inn = null; bool stessoR = false;
        foreach (Gruppo a in gr) foreach (Gruppo b in gr) {
            if (a == b || Math.Abs(a.R-b.R) > 0.02) continue;
            stessoR = true;
            if (Dist(a.X,a.Y,b.X,b.Y) < 5) continue;
            // tutto il profilo deve stare DENTRO il cerchio esterno e FUORI da quello interno:
            // e' la garanzia che le copie si toccano senza entrare una nell'altra
            bool ok = true;
            foreach (Ent e in una) { foreach (double[] p in Punti(e))
                if (Dist(p[0],p[1],a.X,a.Y) > a.R+0.05 || Dist(p[0],p[1],b.X,b.Y) < b.R-0.05) { ok = false; break; }
                if (!ok) break; }
            if (ok) { est = a; inn = b; }
        }
        if (est == null) return stessoR ? "NO|il profilo sporge dai due bordi ad arco: le copie si sovrapporrebbero"
                                        : "NO|i due bordi lunghi hanno raggi diversi: non combaciano";

        double dx = est.X-inn.X, dy = est.Y-inn.Y;
        List<Ent> linee = new List<Ent>(), archi = new List<Ent>(), cerchi = new List<Ent>();
        for (int i = 0; i < n; i++) foreach (Ent e in una) {
            Ent c = new Ent(); c.T=e.T; c.X=e.X+i*dx; c.Y=e.Y+i*dy; c.X2=e.X2+i*dx; c.Y2=e.Y2+i*dy; c.R=e.R; c.A0=e.A0; c.A1=e.A1;
            (e.T == 'L' ? linee : e.T == 'A' ? archi : cerchi).Add(c);
        }
        archi = UnisciArchi(archi); UnisciLinee(linee);
        List<Ent> tutte = new List<Ent>(linee); tutte.AddRange(archi); tutte.AddRange(cerchi);

        // costole in verticale, come nei "nesting costole" fatti a mano
        bool gira = (maxX-minX) > (maxY-minY);
        StringBuilder sb = new StringBuilder("0\nSECTION\n2\nHEADER\n9\n$INSUNITS\n70\n4\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n");
        foreach (Ent e in tutte) {
            double x=e.X, y=e.Y, x2=e.X2, y2=e.Y2, a0=e.A0, a1=e.A1;
            if (gira) { x=-e.Y; y=e.X; x2=-e.Y2; y2=e.X2; a0+=90; a1+=90; }
            sb.Append("0\n").Append(e.T=='L'?"LINE":e.T=='A'?"ARC":"CIRCLE").Append("\n8\n0\n10\n").Append(N(x)).Append("\n20\n").Append(N(y));
            if (e.T == 'L') sb.Append("\n11\n").Append(N(x2)).Append("\n21\n").Append(N(y2));
            else sb.Append("\n40\n").Append(N(e.R));
            if (e.T == 'A') { while (a0 >= 360) { a0-=360; a1-=360; } if (a1 > 360) a1-=360; sb.Append("\n50\n").Append(N(a0)).Append("\n51\n").Append(N(a1)); }
            sb.Append("\n");
        }
        sb.Append("0\nENDSEC\n0\nEOF\n");
        File.WriteAllText(dxfOut, sb.ToString());
        double tot = Lunghezza(tutte)/1000;
        return "OK|" + Math.Sqrt(dx*dx+dy*dy).ToString("0.##", Inv) + "|" + tot.ToString("0.0", Inv) + "|" + (Lunghezza(una)*n/1000-tot).ToString("0.0", Inv);
    }
}
'@
Add-Type -TypeDefinition $srcAffianca -Language CSharp
