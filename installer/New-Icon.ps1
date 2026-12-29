# Draws lib\app.ico, the icon of the shortcuts and the installer: white arrows going round on blue.
# Only needed to change it; the icon itself is in the repository.
Add-Type -AssemblyName System.Drawing
$images = foreach ($size in 16, 20, 24, 32, 48, 64, 256) {
    $bmp = New-Object Drawing.Bitmap $size, $size
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $s = $size / 32.0
    $shape = New-Object Drawing.Drawing2D.GraphicsPath
    $r = 14 * $s; $e = $size - $r - 0.5
    $shape.AddArc(0, 0, $r, $r, 180, 90); $shape.AddArc($e, 0, $r, $r, 270, 90); $shape.AddArc($e, $e, $r, $r, 0, 90); $shape.AddArc(0, $e, $r, $r, 90, 90)
    $shape.CloseFigure()
    $blue = New-Object Drawing.Drawing2D.LinearGradientBrush (New-Object Drawing.PointF 0, 0), (New-Object Drawing.PointF 0, $size), ([Drawing.Color]::FromArgb(47, 143, 224)), ([Drawing.Color]::FromArgb(0, 90, 180))
    $g.FillPath($blue, $shape)
    $pen = New-Object Drawing.Pen ([Drawing.Color]::White), (3.2 * $s)
    $box = New-Object Drawing.RectangleF (8 * $s), (8 * $s), (16 * $s), (16 * $s)
    foreach ($turn in 0, 180) {
        $g.DrawArc($pen, $box, 200 + $turn, 115)
        # The arrow's head, at the arc's end.
        $a = (315 + $turn) * [math]::PI / 180
        $x = (16 + 8 * [math]::Cos($a)) * $s; $y = (16 + 8 * [math]::Sin($a)) * $s
        $dx = -[math]::Sin($a) * $s; $dy = [math]::Cos($a) * $s
        $g.FillPolygon([Drawing.Brushes]::White, [Drawing.PointF[]]@(
            (New-Object Drawing.PointF ($x + 5.5 * $dx), ($y + 5.5 * $dy)),
            (New-Object Drawing.PointF ($x + 4.6 * $dy), ($y - 4.6 * $dx)),
            (New-Object Drawing.PointF ($x - 4.6 * $dy), ($y + 4.6 * $dx))))
    }
    $g.Dispose()
    $m = New-Object IO.MemoryStream
    $bmp.Save($m, [Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
    @{ Size = $size; Bytes = $m.ToArray() }
}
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
