Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# --- Serial / calibration (change PortName if needed: COM1 or COM4) ---
$script:PortName     = "COM1"
$script:BaudRate     = 57600
$script:VZero        = 0.3100    # zero offset voltage (no film)
$script:ScaleFactor  = 100.0     # microns per Volt
$script:ChannelIndex = 0         # 0=Ch0, 1=Ch1, 2=Ch2
$script:Port         = $null
$script:IsRunning    = $false
[byte[]]$script:ModbusCmd = 0x01, 0x03, 0x00, 0x00, 0x00, 0x08, 0x44, 0x0C

# --- Display values ---
$script:Bolts        = 24
$script:Target       = 15.0
$script:HighAlarm    = 18.0
$script:LowAlarm     = 12.0
$script:Product      = ""
$script:Rolls        = 0
$script:Position     = 0
$script:Thickness    = 0.0
$script:LatestVolts  = 0.3100
$script:MaxUm        = 0.0
$script:AvgUm        = 0.0
$script:MinUm        = 0.0
$script:Sigma2       = 0.0
$script:TempC        = 0.0
$script:SumUm        = 0.0
$script:SampleCount  = 0
$script:SumSqUm      = 0.0
$script:StatusText   = "$($script:PortName): Ready - click Process"

$script:Profile = New-Object double[] 24
for ($i = 0; $i -lt 24; $i++) { $script:Profile[$i] = $script:Target }

$form = New-Object System.Windows.Forms.Form
$form.Text = "Film Thickness - Display Dialer ($($script:PortName) @ $($script:BaudRate))"
$form.Size = New-Object System.Drawing.Size(980, 720)
$form.StartPosition = "CenterScreen"
$form.BackColor = [System.Drawing.Color]::FromArgb(28, 48, 72)
$form.FormBorderStyle = "FixedSingle"
$form.MaximizeBox = $false
$form.GetType().GetProperty("DoubleBuffered",
    [System.Reflection.BindingFlags]"NonPublic,Instance").SetValue($form, $true, $null)

function Get-BoltAngle([int]$bolt1Based, [int]$bolts) {
    return (2.0 * [Math]::PI * ($bolt1Based - 1) / $bolts) - ([Math]::PI / 2.0)
}

$form.Add_Paint({
    param($sender, $e)
    $g = $e.Graphics
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::ClearTypeGridFit

    $bolts  = $script:Bolts
    $target = [math]::Max(0.1, $script:Target)

    $panelBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(160, 200, 230))
    $g.FillRectangle($panelBrush, 20, 20, 250, 210)
    $g.FillRectangle($panelBrush, 20, 420, 250, 160)

    $fontLbl = New-Object System.Drawing.Font("Segoe UI", 12, [System.Drawing.FontStyle]::Bold)
    $fontVal = New-Object System.Drawing.Font("Consolas", 13, [System.Drawing.FontStyle]::Bold)
    $fontBig = New-Object System.Drawing.Font("Consolas", 42, [System.Drawing.FontStyle]::Bold)
    $fontNum = New-Object System.Drawing.Font("Consolas", 11, [System.Drawing.FontStyle]::Bold)
    $fontStat = New-Object System.Drawing.Font("Segoe UI", 10)
    $black = [System.Drawing.Brushes]::Black
    $white = [System.Drawing.Brushes]::White

    $g.DrawString("High alarm:  $($script:HighAlarm.ToString('0.0'))", $fontLbl, $black, 30, 30)
    $g.DrawString("Target:      $($script:Target.ToString('0.0'))",    $fontLbl, $black, 30, 55)
    $g.DrawString("Low alarm:   $($script:LowAlarm.ToString('0.0'))",  $fontLbl, $black, 30, 80)
    $g.DrawString("Product:     $($script:Product)",                  $fontLbl, $black, 30, 105)
    $g.DrawString("Data",                                             $fontLbl, $black, 30, 140)
    $g.DrawString("Rolls:       $($script:Rolls)",                    $fontLbl, $black, 30, 165)
    $g.DrawString("Position:    $($script:Position)",                 $fontLbl, $black, 30, 190)

    $g.FillRectangle([System.Drawing.Brushes]::White, 20, 250, 250, 140)
    $g.DrawRectangle([System.Drawing.Pens]::Black, 20, 250, 250, 140)

    $thickColor = $black
    if ($script:HighAlarm -gt 0 -and $script:Thickness -gt $script:HighAlarm) {
        $thickColor = [System.Drawing.Brushes]::Red
    } elseif ($script:LowAlarm -gt 0 -and $script:Thickness -lt $script:LowAlarm -and $script:SampleCount -gt 0) {
        $thickColor = [System.Drawing.Brushes]::DarkOrange
    }
    $g.DrawString($script:Thickness.ToString("0.0"), $fontBig, $thickColor, 55, 280)

    $g.DrawString("MAX:  $($script:MaxUm.ToString('0.0'))",  $fontVal, $black, 30, 435)
    $g.DrawString("AVG:  $($script:AvgUm.ToString('0.0'))",  $fontVal, $black, 30, 460)
    $g.DrawString("MIN:  $($script:MinUm.ToString('0.0'))",  $fontVal, $black, 30, 485)
    $g.DrawString("2s:   $($script:Sigma2.ToString('0.0'))", $fontVal, $black, 30, 510)
    $g.DrawString("Temp: $($script:TempC.ToString('0.0'))",  $fontVal, $black, 30, 535)

    $statusBrush = if ($script:IsRunning) { [System.Drawing.Brushes]::Lime } else { [System.Drawing.Brushes]::Yellow }
    $g.DrawString($script:StatusText, $fontStat, $statusBrush, 290, 20)
    $g.DrawString("Volts: $($script:LatestVolts.ToString('0.0000')) V", $fontStat, $white, 290, 42)

    $cx = 620; $cy = 340
    $outerR = 250.0; $labelR = 275.0; $baseR = 180.0

    $penRim = New-Object System.Drawing.Pen([System.Drawing.Color]::White, 2)
    $g.DrawEllipse($penRim, $cx - $outerR, $cy - $outerR, $outerR * 2, $outerR * 2)

    $penRing = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(180, 220, 240), 1)
    foreach ($frac in @(0.25, 0.5, 0.75, 1.0)) {
        $r = $baseR * $frac
        $g.DrawEllipse($penRing, $cx - $r, $cy - $r, $r * 2, $r * 2)
    }

    # Rim color by each bolt vs alarms
    for ($b = 1; $b -le $bolts; $b++) {
        $um = $script:Profile[$b - 1]
        $arcColor = [System.Drawing.Color]::Lime
        if ($script:HighAlarm -gt 0 -and $um -gt $script:HighAlarm) {
            $arcColor = [System.Drawing.Color]::Red
        } elseif ($script:LowAlarm -gt 0 -and $um -lt $script:LowAlarm) {
            $arcColor = [System.Drawing.Color]::Gold
        }
        $startDeg = -90 + (($b - 1) * 360.0 / $bolts)
        $sweep = 360.0 / $bolts
        $penArc = New-Object System.Drawing.Pen($arcColor, 8)
        $g.DrawArc($penArc, $cx - $outerR, $cy - $outerR, $outerR * 2, $outerR * 2, [float]$startDeg, [float]$sweep)
        $penArc.Dispose()
    }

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

    $penTarget = New-Object System.Drawing.Pen([System.Drawing.Color]::Lime, 2)
    $g.DrawEllipse($penTarget, $cx - $baseR, $cy - $baseR, $baseR * 2, $baseR * 2)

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

    if ($script:Position -ge 1) {
        $pos = [math]::Max(1, [math]::Min($bolts, $script:Position))
        $nAng = Get-BoltAngle $pos $bolts
        $penNeedle = New-Object System.Drawing.Pen([System.Drawing.Color]::Lime, 3)
        $nx = [float]($cx + ($outerR - 8) * [Math]::Cos($nAng))
        $ny = [float]($cy + ($outerR - 8) * [Math]::Sin($nAng))
        $g.DrawLine($penNeedle, $cx, $cy, $nx, $ny)
        $g.FillEllipse([System.Drawing.Brushes]::Yellow, $nx - 6, $ny - 6, 12, 12)
    }
    $g.FillEllipse([System.Drawing.Brushes]::Lime, $cx - 5, $cy - 5, 10, 10)
})

$btnDisplay = New-Object System.Windows.Forms.Button
$btnDisplay.Text = "Display"
$btnDisplay.Location = New-Object System.Drawing.Point(20, 620)
$btnDisplay.Size = New-Object System.Drawing.Size(160, 40)
$btnDisplay.BackColor = [System.Drawing.Color]::FromArgb(120, 170, 210)
$btnDisplay.FlatStyle = "Flat"
$btnDisplay.Add_Click({ $form.Invalidate() })
$form.Controls.Add($btnDisplay)

$btnProcess = New-Object System.Windows.Forms.Button
$btnProcess.Text = "Process"
$btnProcess.Location = New-Object System.Drawing.Point(200, 620)
$btnProcess.Size = New-Object System.Drawing.Size(160, 40)
$btnProcess.BackColor = [System.Drawing.Color]::FromArgb(229, 229, 0)
$btnProcess.FlatStyle = "Flat"
$btnProcess.Font = New-Object System.Drawing.Font("Segoe UI", 12, [System.Drawing.FontStyle]::Bold)
$form.Controls.Add($btnProcess)

$btnNextRoll = New-Object System.Windows.Forms.Button
$btnNextRoll.Text = "Next Roll (+1)"
$btnNextRoll.Location = New-Object System.Drawing.Point(380, 620)
$btnNextRoll.Size = New-Object System.Drawing.Size(140, 40)
$btnNextRoll.BackColor = [System.Drawing.Color]::FromArgb(120, 170, 210)
$btnNextRoll.FlatStyle = "Flat"
$btnNextRoll.Add_Click({
    $script:Rolls++
    $form.Invalidate()
})
$form.Controls.Add($btnNextRoll)

$timer = New-Object System.Windows.Forms.Timer
# 24 bolts in 8 minutes = 1 bolt every 20 seconds (demo pace)
$timer.Interval = 20000

$btnProcess.Add_Click({
    if (-not $script:IsRunning) {
        try {
            if ($null -eq $script:Port -or -not $script:Port.IsOpen) {
                $script:Port = New-Object System.IO.Ports.SerialPort $script:PortName, $script:BaudRate, None, 8, 1
                $script:Port.DtrEnable = $true
                $script:Port.RtsEnable = $true
                $script:Port.ReadTimeout = 200
                $script:Port.WriteTimeout = 200
                $script:Port.Open()
            }
            $script:IsRunning = $true
            $btnProcess.BackColor = [System.Drawing.Color]::LimeGreen
            $btnProcess.Text = "Running..."
            $script:StatusText = "$($script:PortName): Connected - scanning film"
            $timer.Start()
            $form.Invalidate()
        } catch {
            [System.Windows.Forms.MessageBox]::Show(
                "Could not open $($script:PortName):`r`n$($_.Exception.Message)`r`n`r`nChange `$script:PortName at top of dialer.ps1 (COM1 / COM4).",
                "COM Port Error"
            )
        }
    } else {
        $script:IsRunning = $false
        $timer.Stop()
        $btnProcess.BackColor = [System.Drawing.Color]::FromArgb(229, 229, 0)
        $btnProcess.Text = "Process"
        $script:StatusText = "$($script:PortName): Paused"
        $form.Invalidate()
    }
})

$timer.Add_Tick({
    if (-not $script:IsRunning) { return }
    if ($null -eq $script:Port -or -not $script:Port.IsOpen) { return }

    try {
        while ($script:Port.BytesToRead -gt 0) { [void]$script:Port.ReadByte() }
        $script:Port.Write($script:ModbusCmd, 0, $script:ModbusCmd.Length)
        Start-Sleep -Milliseconds 50

        if ($script:Port.BytesToRead -ge 21) {
            $buf = New-Object byte[] 21
            [void]$script:Port.Read($buf, 0, 21)

            $off = 3 + ($script:ChannelIndex * 2)
            $raw = ([int]$buf[$off] * 256) + [int]$buf[$off + 1]
            $volts = [math]::Round((($raw - 32768) / 32768.0) * 10.0, 4)
            $microns = [math]::Max(0.0, ($volts - $script:VZero) * $script:ScaleFactor)

            $script:LatestVolts = $volts
            $script:Thickness = [math]::Round($microns, 1)

            # Advance needle around 24 bolts as film / scanner moves
            $script:Position = ($script:Position % $script:Bolts) + 1
            $script:Profile[$script:Position - 1] = $microns

            if ($script:SampleCount -eq 0) {
                $script:MinUm = $microns
                $script:MaxUm = $microns
            } else {
                if ($microns -lt $script:MinUm) { $script:MinUm = $microns }
                if ($microns -gt $script:MaxUm) { $script:MaxUm = $microns }
            }
            $script:SumUm += $microns
            $script:SumSqUm += ($microns * $microns)
            $script:SampleCount++
            $script:AvgUm = [math]::Round($script:SumUm / $script:SampleCount, 1)

            if ($script:SampleCount -gt 1) {
                $mean = $script:SumUm / $script:SampleCount
                $var = ($script:SumSqUm / $script:SampleCount) - ($mean * $mean)
                if ($var -lt 0) { $var = 0 }
                $script:Sigma2 = [math]::Round(2.0 * [math]::Sqrt($var), 1)
            }

            $script:StatusText = "$($script:PortName): Live  bolt $($script:Position)/$($script:Bolts)  $($script:Thickness) um"
            $form.Invalidate()
        }
    } catch {
        $script:StatusText = "$($script:PortName): read error - $($_.Exception.Message)"
        $form.Invalidate()
    }
})

$form.Add_FormClosing({
    $timer.Stop()
    if ($null -ne $script:Port -and $script:Port.IsOpen) { $script:Port.Close() }
})

[void]$form.ShowDialog()
