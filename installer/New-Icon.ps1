# Draws lib\app.ico, the icon of the shortcuts and the installer: white arrows going round on blue. And the
# installer's pictures: wizard.png (its first and last page) and wizard-small.png (the corner of the others).
# Only needed to change them; the pictures themselves are in the repository.
Add-Type -AssemblyName System.Drawing

$from = [Drawing.Color]::FromArgb(47, 143, 224); $to = [Drawing.Color]::FromArgb(0, 90, 180)

# The two arrows, in a square of $Size at $X, $Y.
function Add-Arrows($G, [double]$Size, [double]$X = 0, [double]$Y = 0, [double]$Arc = 115) {
    $s = $Size / 32.0
    $pen = New-Object Drawing.Pen ([Drawing.Color]::White), (3.2 * $s)
    $box = New-Object Drawing.RectangleF ($X + 8 * $s), ($Y + 8 * $s), (16 * $s), (16 * $s)
    foreach ($turn in 0, 180) {
        $G.DrawArc($pen, $box, 200 + $turn, $Arc)
        # The arrow's head, at the arc's end.
        $a = (315 + $turn) * [math]::PI / 180
        $hx = $X + (16 + 8 * [math]::Cos($a)) * $s; $hy = $Y + (16 + 8 * [math]::Sin($a)) * $s
        $dx = -[math]::Sin($a) * $s; $dy = [math]::Cos($a) * $s
        $G.FillPolygon([Drawing.Brushes]::White, [Drawing.PointF[]]@(
            (New-Object Drawing.PointF ($hx + 5.5 * $dx), ($hy + 5.5 * $dy)),
            (New-Object Drawing.PointF ($hx + 4.6 * $dy), ($hy - 4.6 * $dx)),
            (New-Object Drawing.PointF ($hx - 4.6 * $dy), ($hy + 4.6 * $dx))))
    }
}

# The icon, as the bytes of a PNG.
function New-IconPng([int]$Size) {
    $bmp = New-Object Drawing.Bitmap $Size, $Size
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $shape = New-Object Drawing.Drawing2D.GraphicsPath
    $r = 14 * $Size / 32.0; $e = $Size - $r - 0.5
    $shape.AddArc(0, 0, $r, $r, 180, 90); $shape.AddArc($e, 0, $r, $r, 270, 90); $shape.AddArc($e, $e, $r, $r, 0, 90); $shape.AddArc(0, $e, $r, $r, 90, 90)
    $shape.CloseFigure()
    $g.FillPath((New-Object Drawing.Drawing2D.LinearGradientBrush (New-Object Drawing.PointF 0, 0), (New-Object Drawing.PointF 0, $Size), $from, $to), $shape)
    Add-Arrows $g $Size
    $g.Dispose()
    $m = New-Object IO.MemoryStream
    $bmp.Save($m, [Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
    , $m.ToArray()
}

[IO.File]::WriteAllBytes((Join-Path $PSScriptRoot 'wizard-small.png'), (New-IconPng 159))
$bmp = New-Object Drawing.Bitmap 534, 1022
$g = [Drawing.Graphics]::FromImage($bmp)
$g.SmoothingMode = 'AntiAlias'
$g.FillRectangle((New-Object Drawing.Drawing2D.LinearGradientBrush (New-Object Drawing.PointF 0, 0), (New-Object Drawing.PointF 0, 1022), $from, $to), -2, -2, 538, 1026)
Add-Arrows $g 460 37 281 117
$g.Dispose()
$bmp.Save((Join-Path $PSScriptRoot 'wizard.png'), [Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()

$images = foreach ($size in 16, 20, 24, 32, 48, 64, 256) { @{ Size = $size; Bytes = New-IconPng $size } }
$out = New-Object IO.MemoryStream
$w = New-Object IO.BinaryWriter $out
$w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$images.Count)
$at = 6 + 16 * $images.Count
foreach ($i in $images) {
    $w.Write([byte]($i.Size % 256)); $w.Write([byte]($i.Size % 256)); $w.Write([byte]0); $w.Write([byte]0)
    $w.Write([uint16]1); $w.Write([uint16]32); $w.Write([uint32]$i.Bytes.Length); $w.Write([uint32]$at)
    $at += $i.Bytes.Length
}
foreach ($i in $images) { $w.Write([byte[]]$i.Bytes) }
[IO.File]::WriteAllBytes((Join-Path (Split-Path $PSScriptRoot) 'lib\app.ico'), $out.ToArray())
