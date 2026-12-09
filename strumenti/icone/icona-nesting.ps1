# Icona «Nesting»: lastra bianca su fondo arancio con pezzi incastrati (rettangolo + arco + tondo)
Add-Type -AssemblyName System.Drawing
$dirIcone = "C:\Users\andre\Downloads\GESTIONALE - LA BOTTERIA DELLA SCALA\strumenti\icone"

function New-RoundRect([single]$x, [single]$y, [single]$w, [single]$h, [single]$r) {
    $p = New-Object System.Drawing.Drawing2D.GraphicsPath
    $p.AddArc($x, $y, 2*$r, 2*$r, 180, 90); $p.AddArc($x+$w-2*$r, $y, 2*$r, 2*$r, 270, 90)
    $p.AddArc($x+$w-2*$r, $y+$h-2*$r, 2*$r, 2*$r, 0, 90); $p.AddArc($x, $y+$h-2*$r, 2*$r, 2*$r, 90, 90)
    $p.CloseFigure(); return $p
}

function Draw-Icona([int]$s) {
    $bmp = New-Object System.Drawing.Bitmap($s, $s)
    $g = [System.Drawing.Graphics]::FromImage($bmp); $g.SmoothingMode = 'AntiAlias'
    $arancio = [System.Drawing.Color]::FromArgb(255, 239, 108, 0)
    $br = New-Object System.Drawing.SolidBrush($arancio)
    $pb = New-RoundRect 0 0 $s $s ($s*0.20); $g.FillPath($br, $pb); $pb.Dispose()
    # lastra
    $wb = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::White)
    $pf = New-RoundRect ($s*0.12) ($s*0.18) ($s*0.76) ($s*0.64) ($s*0.05); $g.FillPath($wb, $pf); $pf.Dispose(); $wb.Dispose()
    # pezzi pieni arancio dentro la lastra
    $g.FillRectangle($br, [single]($s*0.18), [single]($s*0.24), [single]($s*0.26), [single]($s*0.52))       # pannello alto
    $pen = New-Object System.Drawing.Pen($arancio, [single][Math]::Max(1.5, $s*0.075)); $pen.StartCap='Flat'; $pen.EndCap='Flat'
    $g.DrawArc($pen, [single]($s*0.52), [single]($s*0.08), [single]($s*0.80), [single]($s*0.84), 152, 56)    # costola curva
    $g.DrawArc($pen, [single]($s*0.63), [single]($s*0.08), [single]($s*0.80), [single]($s*0.84), 152, 56)    # seconda costola annidata
    if ($s -ge 32) { $g.FillRectangle($br, [single]($s*0.74), [single]($s*0.25), [single]($s*0.09), [single]($s*0.50)) }  # listello
    $pen.Dispose(); $br.Dispose(); $g.Dispose()
    $ms = New-Object System.IO.MemoryStream; $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
    return ,$ms.ToArray()
}

$file = Join-Path $dirIcone "nesting.ico"
$sizes = @(16, 32, 48, 256)
$imgs = @(); foreach ($sz in $sizes) { $imgs += ,(Draw-Icona $sz) }
$fs = [System.IO.File]::Create($file); $bw = New-Object System.IO.BinaryWriter($fs)
$bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$sizes.Count)
$offset = 6 + 16*$sizes.Count
for ($i=0; $i -lt $sizes.Count; $i++) {
    $sz = $sizes[$i]; $len = $imgs[$i].Length
    $bw.Write([byte]($(if ($sz -ge 256) {0} else {$sz}))); $bw.Write([byte]($(if ($sz -ge 256) {0} else {$sz})))
    $bw.Write([byte]0); $bw.Write([byte]0); $bw.Write([uint16]1); $bw.Write([uint16]32)
    $bw.Write([uint32]$len); $bw.Write([uint32]$offset); $offset += $len
}
foreach ($img in $imgs) { $bw.Write($img) }
$bw.Close(); $fs.Close()
"Creata: $file"
# anteprima grande per controllo
$png = Draw-Icona 256; [System.IO.File]::WriteAllBytes("C:\Users\andre\AppData\Local\Temp\claude\s\666162103349\scratchpad\nesting-icona.png", $png)

# collegamento sul Desktop: Chrome in modalità finestra-app sulla pagina
$desk = [Environment]::GetFolderPath('Desktop')
$chrome = "C:\Program Files (x86)\Google\Chrome\Application\chrome.exe"
$pagina = "C:\Users\andre\Downloads\GESTIONALE - LA BOTTERIA DELLA SCALA\strumenti\nesting.html"
$url = "file:///" + ($pagina -replace '\\','/' -replace ' ','%20')
$ws = New-Object -ComObject WScript.Shell
$l = $ws.CreateShortcut((Join-Path $desk "Nesting.lnk"))
$l.TargetPath = $chrome
$l.Arguments = "--app=`"$url`""
$l.WorkingDirectory = Split-Path $pagina
$l.IconLocation = "$file,0"
$l.Description = "Nesting lastre - La Botteria della Scala"
$l.Save()
"Collegamento: " + (Join-Path $desk "Nesting.lnk") + " -> " + $l.Arguments
Start-Process -FilePath "ie4uinit.exe" -ArgumentList "-show" -NoNewWindow -Wait -ErrorAction SilentlyContinue
