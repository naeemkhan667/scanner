Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# --- Demo / live values (replace with sensor later) ---
$script:Bolts        = 24
$script:Target       = 15.0
$script:HighAlarm    = 15.0
$script:LowAlarm     = 15.0
$script:Product      = ""
$script:Rolls        = 0
$script:Position     = 15          # needle bolt (1..24)
$script:Thickness    = 18.7
$script:MaxUm        = 0.0
$script:AvgUm        = 0.0
$script:MinUm        = 0.0
$script:Sigma2       = 0.0
$script:TempC        = 47.2

# 24 thickness samples around the die (demo wave like the photo)
$script:Profile = New-Object double[] 24
for ($i = 0; $i -lt 24; $i++) {
    $script:Profile[$i] = 15.0
}
# bump around bolts 12-16 like the screenshot
$script:Profile[11] = 16.5
$script:Profile[12] = 17.8
$script:Profile[13] = 18.7
$script:Profile[14] = 18.2
$script:Profile[15] = 16.9

$form = New-Object System.Windows.Forms.Form
$form.Text = "Film Thickness - Display Dialer"
$form.Size = New-Object System.Drawing.Size(980, 720)
$form.StartPosition = "CenterScreen"
$form.BackColor = [System.Drawing.Color]::FromArgb(28, 48, 72)
$form.FormBorderStyle = "FixedSingle"
$form.MaximizeBox = $false
$form.GetType().GetProperty("DoubleBuffered",
    [System.Reflection.BindingFlags]"NonPublic,Instance").SetValue($form, $true, $null)

function Get-BoltAngle([int]$bolt1Based, [int]$bolts) {
    # Bolt 1 at top, clockwise
    return (2.0 * [Math]::PI * ($bolt1Based - 1) / $bolts) - ([Math]::PI / 2.0)
}

$form.Add_Paint({
    param($sender, $e)
    $g = $e.Graphics
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::ClearTypeGridFit

    $bolts  = $script:Bolts
    $target = [math]::Max(0.1, $script:Target)

    # --- Left info panels ---
    $panelBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(160, 200, 230))
    $g.FillRectangle($panelBrush, 20, 20, 250, 210)
    $g.FillRectangle($panelBrush, 20, 420, 250, 160)

    $fontLbl = New-Object System.Drawing.Font("Segoe UI", 12, [System.Drawing.FontStyle]::Bold)
    $fontVal = New-Object System.Drawing.Font("Consolas", 13, [System.Drawing.FontStyle]::Bold)
    $fontBig = New-Object System.Drawing.Font("Consolas", 42, [System.Drawing.FontStyle]::Bold)
    $fontNum = New-Object System.Drawing.Font("Consolas", 11, [System.Drawing.FontStyle]::Bold)
    $black   = [System.Drawing.Brushes]::Black
    $white   = [System.Drawing.Brushes]::White

    $g.DrawString("High alarm:  $($script:HighAlarm.ToString('0.0'))", $fontLbl, $black, 30, 30)
    $g.DrawString("Target:      $($script:Target.ToString('0.0'))",    $fontLbl, $black, 30, 55)
    $g.DrawString("Low alarm:   $($script:LowAlarm.ToString('0.0'))",  $fontLbl, $black, 30, 80)
    $g.DrawString("Product:     $($script:Product)",                  $fontLbl, $black, 30, 105)
    $g.DrawString("Data",                                             $fontLbl, $black, 30, 140)
    $g.DrawString("Rolls:       $($script:Rolls)",                    $fontLbl, $black, 30, 165)
    $g.DrawString("Position:    $($script:Position)",                 $fontLbl, $black, 30, 190)

    # Big thickness box
    $g.FillRectangle([System.Drawing.Brushes]::White, 20, 250, 250, 140)
    $g.DrawRectangle([System.Drawing.Pens]::Black, 20, 250, 250, 140)
    $g.DrawString($script:Thickness.ToString("0.0"), $fontBig, $black, 55, 280)

    $g.DrawString("MAX:  $($script:MaxUm.ToString('0.0'))",  $fontVal, $black, 30, 435)
    $g.DrawString("AVG:  $($script:AvgUm.ToString('0.0'))",  $fontVal, $black, 30, 460)
    $g.DrawString("MIN:  $($script:MinUm.ToString('0.0'))",  $fontVal, $black, 30, 485)
    $g.DrawString("2s:   $($script:Sigma2.ToString('0.0'))", $fontVal, $black, 30, 510)
    $g.DrawString("Temp: $($script:TempC.ToString('0.0'))",  $fontVal, $black, 30, 535)

    # --- Dialer geometry (right side) ---
    $cx = 620
    $cy = 340
    $outerR = 250.0
    $labelR = 275.0
    $baseR  = 180.0   # target circle radius

    # Outer rim
    $penRim = New-Object System.Drawing.Pen([System.Drawing.Color]::White, 2)
    $g.DrawEllipse($penRim, $cx - $outerR, $cy - $outerR, $outerR * 2, $outerR * 2)

    # Concentric rings
    $penRing = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(180, 220, 240), 1)
    foreach ($frac in @(0.25, 0.5, 0.75, 1.0)) {
        $r = $baseR * $frac
        $g.DrawEllipse($penRing, $cx - $r, $cy - $r, $r * 2, $r * 2)
    }

    # Alarm color arcs on outer rim (demo: red/yellow zones like photo)
    $penRed = New-Object System.Drawing.Pen([System.Drawing.Color]::Red, 8)
    $penYel = New-Object System.Drawing.Pen([System.Drawing.Color]::Gold, 8)
    $g.DrawArc($penRed, $cx - $outerR, $cy - $outerR, $outerR * 2, $outerR * 2, 45, 45)
    $g.DrawArc($penYel, $cx - $outerR, $cy - $outerR, $outerR * 2, $outerR * 2, 195, 35)
    $g.DrawArc($penRed, $cx - $outerR, $cy - $outerR, $outerR * 2, $outerR * 2, 230, 30)

    # Radial spokes + bolt numbers 1..24
    $penSpoke = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(200, 230, 255), 1)
    for ($b = 1; $b -le $bolts; $b++) {
        $ang = Get-BoltAngle $b $bolts
        $x2 = [float]($cx + $outerR * [Math]::Cos($ang))
        $y2 = [float]($cy + $outerR * [Math]::Sin($ang))
        $g.DrawLine($penSpoke, $cx, $cy, $x2, $y2)

        $lx = [float]($cx + $labelR * [Math]::Cos($ang) - 10)
        $ly = [float]($cy + $labelR * [Math]::Sin($ang) - 8)
        $g.DrawString("$b", $fontNum, $white, $lx, $ly)
    }

    # Target reference circle (green)
    $penTarget = New-Object System.Drawing.Pen([System.Drawing.Color]::Lime, 2)
    $g.DrawEllipse($penTarget, $cx - $baseR, $cy - $baseR, $baseR * 2, $baseR * 2)

    # Thickness profile polygon (green wave)
    $pts = New-Object System.Drawing.PointF[] $bolts
    for ($i = 0; $i -lt $bolts; $i++) {
        $ang = Get-BoltAngle ($i + 1) $bolts
        $ratio = $script:Profile[$i] / $target
        if ($ratio -lt 0.35) { $ratio = 0.35 }
        if ($ratio -gt 1.6)  { $ratio = 1.6 }
        $r = $baseR * $ratio
        $pts[$i] = New-Object System.Drawing.PointF(
            [float]($cx + $r * [Math]::Cos($ang)),
            [float]($cy + $r * [Math]::Sin($ang))
        )
    }
    $fill = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(60, 0, 200, 80))
    $penWave = New-Object System.Drawing.Pen([System.Drawing.Color]::Lime, 3)
    $g.FillPolygon($fill, $pts)
    $g.DrawPolygon($penWave, $pts)

    # Needle to current position (bolt)
    $pos = [math]::Max(1, [math]::Min($bolts, $script:Position))
    $nAng = Get-BoltAngle $pos $bolts
    $penNeedle = New-Object System.Drawing.Pen([System.Drawing.Color]::Lime, 3)
    $nx = [float]($cx + ($outerR - 8) * [Math]::Cos($nAng))
    $ny = [float]($cy + ($outerR - 8) * [Math]::Sin($nAng))
    $g.DrawLine($penNeedle, $cx, $cy, $nx, $ny)
    $g.FillEllipse([System.Drawing.Brushes]::Yellow, $nx - 6, $ny - 6, 12, 12)
    $g.FillEllipse([System.Drawing.Brushes]::Lime, $cx - 5, $cy - 5, 10, 10)
})

# Bottom buttons (Display / Process)
$btnDisplay = New-Object System.Windows.Forms.Button
$btnDisplay.Text = "Display"
$btnDisplay.Location = New-Object System.Drawing.Point(20, 620)
$btnDisplay.Size = New-Object System.Drawing.Size(160, 40)
$btnDisplay.BackColor = [System.Drawing.Color]::FromArgb(120, 170, 210)
$btnDisplay.FlatStyle = "Flat"
$form.Controls.Add($btnDisplay)

$btnProcess = New-Object System.Windows.Forms.Button
$btnProcess.Text = "Process"
$btnProcess.Location = New-Object System.Drawing.Point(200, 620)
$btnProcess.Size = New-Object System.Drawing.Size(160, 40)
$btnProcess.BackColor = [System.Drawing.Color]::FromArgb(120, 170, 210)
$btnProcess.FlatStyle = "Flat"
$form.Controls.Add($btnProcess)

# Optional: animate needle slowly for demo
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 400
$timer.Add_Tick({
    $script:Position = ($script:Position % $script:Bolts) + 1
    $idx = $script:Position - 1
    $script:Thickness = [math]::Round($script:Profile[$idx], 1)
    $form.Invalidate()
})
# Uncomment next line to animate:
# $timer.Start()

$form.Add_FormClosing({ $timer.Stop() })
[void]$form.ShowDialog()
