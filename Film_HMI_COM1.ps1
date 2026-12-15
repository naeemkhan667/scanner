Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName Microsoft.VisualBasic

# --- DEFAULT MACHINE & CALIBRATION VALUES ---
$script:PortName      = "COM1"
$script:BaudRate      = 57600
$script:VZero         = 0.3100   # Zero offset voltage (no film)
$script:ScaleFactor   = 100.0    # Microns per Volt
$script:ChannelIndex  = 0        # 0 = Ch0 (Vin0), 1 = Ch1, 2 = Ch2

$script:TargetVal     = 15.0     # Target value (um)
$script:Rolls         = 0
$script:Position      = 0
$script:IsRunning     = $false
$script:LatestVolts   = 0.3100
$script:LatestMicrons = 0.0
$script:MinMicrons    = 0.0
$script:MaxMicrons    = 0.0
$script:SumMicrons    = 0.0
$script:SampleCount   = 0

$script:ProfileData   = New-Object double[] 36
for ($i = 0; $i -lt 36; $i++) { $script:ProfileData[$i] = $script:TargetVal }

$script:CsvFile = "$env:USERPROFILE\Desktop\blown_film_hmi_log.csv"
if (-not (Test-Path $script:CsvFile)) {
    "Timestamp,Position,Bolt,Channel,Raw,Volts,Thickness_um" | Out-File $script:CsvFile -Encoding UTF8
}

[byte[]]$script:ModbusCmd = 0x01,0x03,0x00,0x00,0x00,0x08,0x44,0x0C
$script:Port = $null

# --- MAIN HMI FORM ---
$form = New-Object System.Windows.Forms.Form
$form.Text = "Blown Film Thickness HMI - RS-232 ($($script:PortName) @ $($script:BaudRate) bps)"
$form.Size = New-Object System.Drawing.Size(960, 680)
$form.StartPosition = "CenterScreen"
$form.BackColor = [System.Drawing.Color]::Black
$form.ForeColor = [System.Drawing.Color]::White
$form.FormBorderStyle = "FixedSingle"
$form.MaximizeBox = $false

function New-Tile([int]$x, [int]$y, [int]$w, [int]$h, [string]$title) {
    $p = New-Object System.Windows.Forms.Panel
    $p.Location = New-Object System.Drawing.Point($x, $y)
    $p.Size = New-Object System.Drawing.Size($w, $h)
    $p.BackColor = [System.Drawing.Color]::FromArgb(43, 120, 197)
    $p.BorderStyle = "FixedSingle"

    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Text = $title
    $lbl.Font = New-Object System.Drawing.Font("Georgia", 13)
    $lbl.ForeColor = [System.Drawing.Color]::White
    $lbl.TextAlign = "MiddleCenter"
    $lbl.Location = New-Object System.Drawing.Point(4, 4)
    $lbl.Size = New-Object System.Drawing.Size(($w - 10), 28)
    $p.Controls.Add($lbl)
    $form.Controls.Add($p)
    return $p
}

function New-YellowInput([System.Windows.Forms.Panel]$parent, [int]$x, [int]$y, [int]$w, [string]$val, [bool]$readOnly=$false) {
    $tb = New-Object System.Windows.Forms.TextBox
    $tb.Location = New-Object System.Drawing.Point($x, $y)
    $tb.Size = New-Object System.Drawing.Size($w, 32)
    $tb.BackColor = [System.Drawing.Color]::FromArgb(229, 229, 0)
    $tb.ForeColor = [System.Drawing.Color]::Black
    $tb.Font = New-Object System.Drawing.Font("Consolas", 15, [System.Drawing.FontStyle]::Bold)
    $tb.TextAlign = "Center"
    $tb.BorderStyle = "FixedSingle"
    $tb.Text = $val
    $tb.ReadOnly = $readOnly
    $parent.Controls.Add($tb)
    return $tb
}

# --- TOP LEFT STATS ---
$pnlRolls = New-Object System.Windows.Forms.Panel
$pnlRolls.Location = New-Object System.Drawing.Point(15, 12)
$pnlRolls.Size = New-Object System.Drawing.Size(250, 120)
$pnlRolls.BorderStyle = "FixedSingle"
$form.Controls.Add($pnlRolls)

$lblRolls = New-Object System.Windows.Forms.Label
$lblRolls.Text = "Rolls:   0"
$lblRolls.Font = New-Object System.Drawing.Font("Consolas", 16, [System.Drawing.FontStyle]::Bold)
$lblRolls.Location = New-Object System.Drawing.Point(12, 18)
$lblRolls.Size = New-Object System.Drawing.Size(220, 35)
$pnlRolls.Controls.Add($lblRolls)

$lblPortStatus = New-Object System.Windows.Forms.Label
$lblPortStatus.Text = "COM1: Ready (Click Process)"
$lblPortStatus.Font = New-Object System.Drawing.Font("Segoe UI", 9.5)
$lblPortStatus.ForeColor = [System.Drawing.Color]::LightGray
$lblPortStatus.Location = New-Object System.Drawing.Point(12, 65)
$lblPortStatus.Size = New-Object System.Drawing.Size(225, 40)
$pnlRolls.Controls.Add($lblPortStatus)

$pnlData = New-Object System.Windows.Forms.Panel
$pnlData.Location = New-Object System.Drawing.Point(15, 132)
$pnlData.Size = New-Object System.Drawing.Size(250, 140)
$pnlData.BorderStyle = "FixedSingle"
$form.Controls.Add($pnlData)

$lblDataTitle = New-Object System.Windows.Forms.Label
$lblDataTitle.Text = "Data"
$lblDataTitle.Font = New-Object System.Drawing.Font("Georgia", 15)
$lblDataTitle.Location = New-Object System.Drawing.Point(12, 10)
$lblDataTitle.Size = New-Object System.Drawing.Size(220, 28)
$pnlData.Controls.Add($lblDataTitle)

$lblStats = New-Object System.Windows.Forms.Label
$lblStats.Text = "Min: 0.0  |  Max: 0.0`r`nAvg: 0.0 um`r`nCh0: 0.3100 V"
$lblStats.Font = New-Object System.Drawing.Font("Consolas", 11)
$lblStats.ForeColor = [System.Drawing.Color]::DeepSkyBlue
$lblStats.Location = New-Object System.Drawing.Point(12, 46)
$lblStats.Size = New-Object System.Drawing.Size(225, 80)
$pnlData.Controls.Add($lblStats)

# --- TOP RIGHT BIG THICKNESS READOUT ---
$pnlBig = New-Object System.Windows.Forms.Panel
$pnlBig.Location = New-Object System.Drawing.Point(265, 12)
$pnlBig.Size = New-Object System.Drawing.Size(665, 185)
$pnlBig.BorderStyle = "FixedSingle"
$form.Controls.Add($pnlBig)

$lblBigNum = New-Object System.Windows.Forms.Label
$lblBigNum.Text = "0.0"
$lblBigNum.Font = New-Object System.Drawing.Font("Consolas", 82, [System.Drawing.FontStyle]::Bold)
$lblBigNum.ForeColor = [System.Drawing.Color]::White
$lblBigNum.Location = New-Object System.Drawing.Point(20, 15)
$lblBigNum.Size = New-Object System.Drawing.Size(470, 150)
$pnlBig.Controls.Add($lblBigNum)

$lblUnit = New-Object System.Windows.Forms.Label
$lblUnit.Text = "um"
$lblUnit.Font = New-Object System.Drawing.Font("Georgia", 36)
$lblUnit.ForeColor = [System.Drawing.Color]::LightGray
$lblUnit.Location = New-Object System.Drawing.Point(510, 65)
$lblUnit.Size = New-Object System.Drawing.Size(130, 70)
$pnlBig.Controls.Add($lblUnit)

$pnlPos = New-Object System.Windows.Forms.Panel
$pnlPos.Location = New-Object System.Drawing.Point(265, 197)
$pnlPos.Size = New-Object System.Drawing.Size(665, 75)
$pnlPos.BorderStyle = "FixedSingle"
$form.Controls.Add($pnlPos)

$lblPos = New-Object System.Windows.Forms.Label
$lblPos.Text = "Position:   36"
$lblPos.Font = New-Object System.Drawing.Font("Consolas", 20, [System.Drawing.FontStyle]::Bold)
$lblPos.Location = New-Object System.Drawing.Point(25, 20)
$lblPos.Size = New-Object System.Drawing.Size(350, 38)
$pnlPos.Controls.Add($lblPos)

$lblAlarmState = New-Object System.Windows.Forms.Label
$lblAlarmState.Text = "NORMAL"
$lblAlarmState.Font = New-Object System.Drawing.Font("Segoe UI", 12, [System.Drawing.FontStyle]::Bold)
$lblAlarmState.BackColor = [System.Drawing.Color]::ForestGreen
$lblAlarmState.ForeColor = [System.Drawing.Color]::White
$lblAlarmState.TextAlign = "MiddleCenter"
$lblAlarmState.Location = New-Object System.Drawing.Point(470, 20)
$lblAlarmState.Size = New-Object System.Drawing.Size(170, 34)
$pnlPos.Controls.Add($lblAlarmState)

# --- MIDDLE BUTTONS ---
$btnZero = New-Object System.Windows.Forms.Button
$btnZero.Text = "Set Zero (0 um)"
$btnZero.Location = New-Object System.Drawing.Point(15, 284)
$btnZero.Size = New-Object System.Drawing.Size(160, 42)
$btnZero.BackColor = [System.Drawing.Color]::DarkOrange
$btnZero.ForeColor = [System.Drawing.Color]::Black
$btnZero.Font = New-Object System.Drawing.Font("Segoe UI", 11, [System.Drawing.FontStyle]::Bold)
$btnZero.FlatStyle = "Flat"
$btnZero.Add_Click({
    $script:VZero = $script:LatestVolts
    [System.Windows.Forms.MessageBox]::Show("Zero offset calibrated to $($script:VZero) V", "Zero Calibrated")
})
$form.Controls.Add($btnZero)

$btnProcess = New-Object System.Windows.Forms.Button
$btnProcess.Text = "Process"
$btnProcess.Location = New-Object System.Drawing.Point(340, 282)
$btnProcess.Size = New-Object System.Drawing.Size(280, 46)
$btnProcess.BackColor = [System.Drawing.Color]::FromArgb(229, 229, 0)
$btnProcess.ForeColor = [System.Drawing.Color]::Black
$btnProcess.Font = New-Object System.Drawing.Font("Georgia", 18, [System.Drawing.FontStyle]::Bold)
$btnProcess.FlatStyle = "Flat"
$form.Controls.Add($btnProcess)

$btnNextRoll = New-Object System.Windows.Forms.Button
$btnNextRoll.Text = "Next Roll (+1)"
$btnNextRoll.Location = New-Object System.Drawing.Point(770, 284)
$btnNextRoll.Size = New-Object System.Drawing.Size(160, 42)
$btnNextRoll.BackColor = [System.Drawing.Color]::FromArgb(43, 120, 197)
$btnNextRoll.ForeColor = [System.Drawing.Color]::White
$btnNextRoll.Font = New-Object System.Drawing.Font("Segoe UI", 11, [System.Drawing.FontStyle]::Bold)
$btnNextRoll.FlatStyle = "Flat"
$btnNextRoll.Add_Click({
    $script:Rolls++
    $lblRolls.Text = "Rolls:   $($script:Rolls)"
})
$form.Controls.Add($btnNextRoll)

# --- 3x4 BLUE PARAMETER GRID ---
$tCycle   = New-Tile 15  340 215 78 "Cycle / min"
$inCycle  = New-YellowInput $tCycle 52 36 110 "8"

$tMeas    = New-Tile 245 340 215 78 "Measure"
$inMeas   = New-YellowInput $tMeas 30 36 105 "0.1"
$chkMeas  = New-Object System.Windows.Forms.CheckBox
$chkMeas.Location = New-Object System.Drawing.Point(152, 40)
$chkMeas.Size = New-Object System.Drawing.Size(24, 24)
$chkMeas.Checked = $true
$tMeas.Controls.Add($chkMeas)

$tBolts   = New-Tile 475 340 215 78 "Number of Bolts"
$inBolts  = New-YellowInput $tBolts 52 36 110 "24"

$tTemp    = New-Tile 705 340 225 78 "Base temp/C"
$lblTemp  = New-Object System.Windows.Forms.Label
$lblTemp.Text = "25"
$lblTemp.Font = New-Object System.Drawing.Font("Consolas", 18, [System.Drawing.FontStyle]::Bold)
$lblTemp.TextAlign = "MiddleCenter"
$lblTemp.Location = New-Object System.Drawing.Point(55, 36)
$lblTemp.Size = New-Object System.Drawing.Size(110, 32)
$tTemp.Controls.Add($lblTemp)

$tTarget  = New-Tile 15  428 215 78 "Target value"
$inTarget = New-YellowInput $tTarget 52 36 110 "15"

$tHigh    = New-Tile 245 428 215 78 "High alarm"
$inHigh   = New-YellowInput $tHigh 52 36 110 "0"

$tLow     = New-Tile 475 428 215 78 "Low alarm"
$inLow    = New-YellowInput $tLow 52 36 110 "0"

$tLang    = New-Tile 705 428 225 78 "Language"
$inLang   = New-YellowInput $tLang 45 36 135 "English" $true

$tThick   = New-Tile 15  516 215 78 "Thickness"
$inThick  = New-YellowInput $tThick 52 36 110 "0.0" $true

$tRes     = New-Tile 245 516 445 78 "Resolution"
$lblL = New-Object System.Windows.Forms.Label; $lblL.Text="L"; $lblL.Font=New-Object System.Drawing.Font("Consolas",14,[System.Drawing.FontStyle]::Bold); $lblL.Location=New-Object System.Drawing.Point(25,40); $lblL.Size=New-Object System.Drawing.Size(22,28); $tRes.Controls.Add($lblL)
$inResL = New-YellowInput $tRes 50 36 75 "20"
$lblM = New-Object System.Windows.Forms.Label; $lblM.Text="M"; $lblM.Font=New-Object System.Drawing.Font("Consolas",14,[System.Drawing.FontStyle]::Bold); $lblM.Location=New-Object System.Drawing.Point(165,40); $lblM.Size=New-Object System.Drawing.Size(22,28); $tRes.Controls.Add($lblM)
$inResM = New-YellowInput $tRes 190 36 75 "10"
$lblH = New-Object System.Windows.Forms.Label; $lblH.Text="H"; $lblH.Font=New-Object System.Drawing.Font("Consolas",14,[System.Drawing.FontStyle]::Bold); $lblH.Location=New-Object System.Drawing.Point(305,40); $lblH.Size=New-Object System.Drawing.Size(22,28); $tRes.Controls.Add($lblH)
$inResH = New-YellowInput $tRes 330 36 75 "5"

$tMore    = New-Tile 705 516 225 78 ""
$btnMore  = New-Object System.Windows.Forms.Button
$btnMore.Text = "More / Scale"
$btnMore.Location = New-Object System.Drawing.Point(45, 20)
$btnMore.Size = New-Object System.Drawing.Size(135, 38)
$btnMore.BackColor = [System.Drawing.Color]::FromArgb(229, 229, 0)
$btnMore.ForeColor = [System.Drawing.Color]::Black
$btnMore.Font = New-Object System.Drawing.Font("Georgia", 13, [System.Drawing.FontStyle]::Bold)
$btnMore.FlatStyle = "Flat"
$btnMore.Add_Click({
    $val = [Microsoft.VisualBasic.Interaction]::InputBox("Enter Scale Factor (microns per Volt):", "Sensor Calibration", "$($script:ScaleFactor)")
    if ($val -and [double]::TryParse($val, [ref]$null)) { $script:ScaleFactor = [double]$val }
})
$tMore.Controls.Add($btnMore)

# --- BOTTOM ROW ---
$btnDisplay = New-Object System.Windows.Forms.Button
$btnDisplay.Text = "Display (360 Circle)"
$btnDisplay.Location = New-Object System.Drawing.Point(15, 602)
$btnDisplay.Size = New-Object System.Drawing.Size(215, 40)
$btnDisplay.BackColor = [System.Drawing.Color]::FromArgb(43, 120, 197)
$btnDisplay.ForeColor = [System.Drawing.Color]::White
$btnDisplay.Font = New-Object System.Drawing.Font("Georgia", 14)
$btnDisplay.FlatStyle = "Flat"
$form.Controls.Add($btnDisplay)

$btnMinimize = New-Object System.Windows.Forms.Button
$btnMinimize.Text = "Minimize"
$btnMinimize.Location = New-Object System.Drawing.Point(530, 602)
$btnMinimize.Size = New-Object System.Drawing.Size(185, 40)
$btnMinimize.BackColor = [System.Drawing.Color]::FromArgb(43, 120, 197)
$btnMinimize.ForeColor = [System.Drawing.Color]::White
$btnMinimize.Font = New-Object System.Drawing.Font("Georgia", 15)
$btnMinimize.FlatStyle = "Flat"
$btnMinimize.Add_Click({ $form.WindowState = "Minimized" })
$form.Controls.Add($btnMinimize)

$btnExit = New-Object System.Windows.Forms.Button
$btnExit.Text = "EXIT"
$btnExit.Location = New-Object System.Drawing.Point(730, 602)
$btnExit.Size = New-Object System.Drawing.Size(200, 40)
$btnExit.BackColor = [System.Drawing.Color]::Red
$btnExit.ForeColor = [System.Drawing.Color]::White
$btnExit.Font = New-Object System.Drawing.Font("Georgia", 16, [System.Drawing.FontStyle]::Bold)
$btnExit.FlatStyle = "Flat"
$btnExit.Add_Click({ $form.Close() })
$form.Controls.Add($btnExit)

# --- POPUP CIRCULAR GRAPH WINDOW ("Display") ---
$circleForm = New-Object System.Windows.Forms.Form
$circleForm.Text = "360 Die-Bolt Circular Bubble Profile"
$circleForm.Size = New-Object System.Drawing.Size(560, 580)
$circleForm.StartPosition = "CenterScreen"
$circleForm.BackColor = [System.Drawing.Color]::Black
$circleForm.GetType().GetProperty("DoubleBuffered", [System.Reflection.BindingFlags]"NonPublic,Instance").SetValue($circleForm, $true, $null)
$circleForm.Add_FormClosing({ param($s,$e); $e.Cancel = $true; $circleForm.Hide() })

$circleForm.Add_Paint({
    param($sender, $e)
    $g = $e.Graphics
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $cx = 270; $cy = 285; $baseR = 165.0

    $target = 15.0
    [void][double]::TryParse($inTarget.Text, [ref]$target)
    if ($target -le 0) { $target = 15.0 }

    $bolts = 24
    [void][int]::TryParse($inBolts.Text, [ref]$bolts)
    if ($bolts -lt 4) { $bolts = 24 }

    $penBolt = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(50, 70, 95), 1)
    for ($b = 0; $b -lt $bolts; $b++) {
        $ang = (2.0 * [Math]::PI * $b) / $bolts - ([Math]::PI / 2.0)
        $g.DrawLine($penBolt, $cx, $cy, [float]($cx + $baseR * 1.3 * [Math]::Cos($ang)), [float]($cy + $baseR * 1.3 * [Math]::Sin($ang)))
    }

    $penTarget = New-Object System.Drawing.Pen([System.Drawing.Color]::LimeGreen, 2)
    $g.DrawEllipse($penTarget, $cx - $baseR, $cy - $baseR, $baseR * 2, $baseR * 2)

    $pts = New-Object System.Drawing.PointF[] 36
    for ($i = 0; $i -lt 36; $i++) {
        $ang = (2.0 * [Math]::PI * $i) / 36.0 - ([Math]::PI / 2.0)
        $ratio = $script:ProfileData[$i] / $target
        if ($ratio -lt 0.2) { $ratio = 0.2 }
        if ($ratio -gt 1.55) { $ratio = 1.55 }
        $r = $baseR * $ratio
        $pts[$i] = New-Object System.Drawing.PointF([float]($cx + $r * [Math]::Cos($ang)), [float]($cy + $r * [Math]::Sin($ang)))
    }
    $brushFill = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(75, 43, 120, 197))
    $penWave   = New-Object System.Drawing.Pen([System.Drawing.Color]::DeepSkyBlue, 3)
    $g.FillPolygon($brushFill, $pts)
    $g.DrawPolygon($penWave, $pts)

    $idx = ($script:Position - 1 + 36) % 36
    $brushDot = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::Yellow)
    $g.FillEllipse($brushDot, $pts[$idx].X - 6, $pts[$idx].Y - 6, 12, 12)

    $fontH = New-Object System.Drawing.Font("Consolas", 14, [System.Drawing.FontStyle]::Bold)
    $g.DrawString("Thickness: $([math]::Round($script:LatestMicrons,1)) um | Target: $target um | Pos: $($script:Position)/36", $fontH, [System.Drawing.Brushes]::Yellow, 15, 15)
})

$btnDisplay.Add_Click({ $circleForm.Show(); $circleForm.BringToFront() })

# --- POLLING TIMER ---
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 200

$btnProcess.Add_Click({
    if (-not $script:IsRunning) {
        try {
            if ($null -eq $script:Port -or -not $script:Port.IsOpen) {
                $script:Port = New-Object System.IO.Ports.SerialPort $script:PortName,$script:BaudRate,None,8,1
                $script:Port.DtrEnable = $true; $script:Port.RtsEnable = $true
                $script:Port.Open()
            }
            $script:IsRunning = $true
            $btnProcess.BackColor = [System.Drawing.Color]::LimeGreen
            $btnProcess.Text = "Running..."
            $lblPortStatus.Text = "COM1: Connected (57600 bps)"
            $lblPortStatus.ForeColor = [System.Drawing.Color]::LimeGreen
            $timer.Start()
        } catch {
            [System.Windows.Forms.MessageBox]::Show("Could not open $($script:PortName): $($_.Exception.Message)", "COM Port Error")
        }
    } else {
        $script:IsRunning = $false
        $timer.Stop()
        $btnProcess.BackColor = [System.Drawing.Color]::FromArgb(229, 229, 0)
        $btnProcess.Text = "Process"
        $lblPortStatus.Text = "COM1: Paused"
        $lblPortStatus.ForeColor = [System.Drawing.Color]::Yellow
    }
})

$timer.Add_Tick({
    if (-not $script:IsRunning -or -not $chkMeas.Checked) { return }

    $mSec = 0.2
    if ([double]::TryParse($inMeas.Text, [ref]$mSec) -and $mSec -ge 0.1) {
        $timer.Interval = [int]($mSec * 1000)
    }

    try {
        $script:Port.Write($script:ModbusCmd, 0, $script:ModbusCmd.Length)
        Start-Sleep -Milliseconds 50
        if ($script:Port.BytesToRead -ge 21) {
            $buf = New-Object byte[] 21
            [void]$script:Port.Read($buf, 0, 21)
            $off = 3 + ($script:ChannelIndex * 2)
            $raw = ([uint16]$buf[$off] -shl 8) -bor $buf[$off + 1]
            $volts = [math]::Round((($raw - 32768) / 32768.0) * 10.0, 4)
            $microns = [math]::Max(0.0, ($volts - $script:VZero) * $script:ScaleFactor)

            $script:LatestVolts = $volts
            $script:LatestMicrons = $microns
            $script:Position = ($script:Position % 36) + 1
            $script:ProfileData[$script:Position - 1] = $microns

            if ($script:SampleCount -eq 0) {
                $script:MinMicrons = $microns; $script:MaxMicrons = $microns
            } else {
                if ($microns -lt $script:MinMicrons) { $script:MinMicrons = $microns }
                if ($microns -gt $script:MaxMicrons) { $script:MaxMicrons = $microns }
            }
            $script:SumMicrons += $microns
            $script:SampleCount++
            $avg = [math]::Round($script:SumMicrons / $script:SampleCount, 1)

            $valStr = $microns.ToString("0.0")
            $lblBigNum.Text = $valStr
            $inThick.Text = $valStr
            $lblPos.Text = "Position:   $($script:Position)"
            $lblStats.Text = "Min: $($script:MinMicrons.ToString('0.0')) | Max: $($script:MaxMicrons.ToString('0.0'))`r`nAvg: $avg um`r`nCh$($script:ChannelIndex): $volts V"

            $hi = 0.0; $lo = 0.0
            [void][double]::TryParse($inHigh.Text, [ref]$hi)
            [void][double]::TryParse($inLow.Text, [ref]$lo)

            if ($hi -gt 0 -and $microns -gt $hi) {
                $lblBigNum.ForeColor = [System.Drawing.Color]::Red
                $lblAlarmState.BackColor = [System.Drawing.Color]::Red
                $lblAlarmState.Text = "HIGH ALARM"
            } elseif ($lo -gt 0 -and $microns -lt $lo) {
                $lblBigNum.ForeColor = [System.Drawing.Color]::Orange
                $lblAlarmState.BackColor = [System.Drawing.Color]::DarkOrange
                $lblAlarmState.Text = "LOW ALARM"
            } else {
                $lblBigNum.ForeColor = [System.Drawing.Color]::White
                $lblAlarmState.BackColor = [System.Drawing.Color]::ForestGreen
                $lblAlarmState.Text = "NORMAL"
            }

            $bolts = 24; [void][int]::TryParse($inBolts.Text, [ref]$bolts)
            $boltNum = [math]::Ceiling(($script:Position / 36.0) * $bolts)
            $ts = Get-Date -Format "yyyy-MM-dd HH:mm:ss.fff"
            "$ts,$($script:Position),$boltNum,Ch$($script:ChannelIndex),$raw,$volts,$($microns.ToString('0.00'))" | Add-Content $script:CsvFile

            if ($circleForm.Visible) { $circleForm.Invalidate() }
        }
    } catch {}
})

$form.Add_FormClosing({
    $timer.Stop()
    if ($null -ne $script:Port -and $script:Port.IsOpen) { $script:Port.Close() }
})

[void]$form.ShowDialog()
