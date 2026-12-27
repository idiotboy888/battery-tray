# One battery tray icon: mouse on top, keyboard below
# - Logitech LIGHTSPEED (HID++) devices: read directly from the receiver
# - Bluetooth devices whose name matches mouse/keyboard: read from Windows
$ErrorActionPreference = 'Stop'

$mutex = New-Object System.Threading.Mutex($false, 'Local\BatteryTrayMouseKeyboard')
if (-not $mutex.WaitOne(0)) { exit }   # already running

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -Path (Join-Path $PSScriptRoot 'HidBattery.cs')

$RefreshSeconds = 60

# Devices to show. Kind = 'logitech' (VidPid + receiver slot) or 'bluetooth' (name regex).
$Devices = @(
    @{ Name = 'เมาส์'; Symbol = 'mouse'; Kind = 'logitech'; VidPid = 'vid_046d&pid_c539'; Slot = 1 }
    @{ Name = 'คีย์บอร์ด'; Symbol = 'keyboard'; Kind = 'bluetooth'; Match = 'kick75|keyboard' }
)

Add-Type -Namespace Native -Name User32 -MemberDefinition '[DllImport("user32.dll")] public static extern bool DestroyIcon(IntPtr h);'

# Pixel art drawn at the tray's native 16x16: symbol (6 wide) + gap + number (max 9 wide, "100")
$Glyphs = @{
    '0' = '###','#.#','#.#','#.#','#.#','#.#','###'
    '1' = '#','#','#','#','#','#','#'
    '2' = '###','..#','..#','###','#..','#..','###'
    '3' = '###','..#','..#','###','..#','..#','###'
    '4' = '#.#','#.#','#.#','###','..#','..#','..#'
    '5' = '###','#..','#..','###','..#','..#','###'
    '6' = '###','#..','#..','###','#.#','#.#','###'
    '7' = '###','..#','..#','..#','..#','..#','..#'
    '8' = '###','#.#','#.#','###','#.#','#.#','###'
    '9' = '###','#.#','#.#','###','..#','..#','###'
    '-' = '...','...','...','###','...','...','...'
}
$Symbols = @{
    mouse    = '.###..','#.#.#.','#.#.#.','#...#.','#...#.','#...#.','.###..'   # outline + wheel
    keyboard = '......','#.#.#.','......','.#.#.#','......','.####.','......'   # two key rows + space bar
}

function Add-Pixels($bmp, $art, [int]$x0, [int]$y0, $color) {
    for ($y = 0; $y -lt $art.Count; $y++) {
        for ($x = 0; $x -lt $art[$y].Length; $x++) {
            if ($art[$y][$x] -eq '#') { $bmp.SetPixel($x0 + $x, $y0 + $y, $color) }
        }
    }
}
function Get-LevelColor($r) {
    if ($r.Pct -lt 0)      { $c = [System.Drawing.Color]::Gray }
    elseif ($r.Charging)   { $c = [System.Drawing.Color]::FromArgb(255, 80, 170, 255) }
    elseif ($r.Pct -le 15) { $c = [System.Drawing.Color]::FromArgb(255, 255, 85, 75) }
    elseif ($r.Pct -le 35) { $c = [System.Drawing.Color]::FromArgb(255, 255, 170, 40) }
    else                   { $c = [System.Drawing.Color]::FromArgb(255, 70, 220, 105) }
    if ($r.Stale) { $c = [System.Drawing.Color]::FromArgb(140, $c) }
    return $c
}

# One icon, one row per device in $Devices order (top = mouse, bottom = keyboard)
function New-BatteryIcon($rows) {
    $bmp = New-Object System.Drawing.Bitmap 16, 16
    $y0 = 0
    foreach ($r in $rows) {
        $color = Get-LevelColor $r
        $text = if ($r.Pct -lt 0) { '--' } else { "$($r.Pct)" }
        $chars = @($text.ToCharArray() | ForEach-Object { "$_" })
        $w = $chars.Count - 1
        foreach ($ch in $chars) { $w += $Glyphs[$ch][0].Length }
        Add-Pixels $bmp $Symbols[$r.Symbol] 0 $y0 ([System.Drawing.Color]::White)
        $x0 = 16 - $w   # numbers are right-aligned
        foreach ($ch in $chars) {
            Add-Pixels $bmp $Glyphs[$ch] $x0 $y0 $color
            $x0 += $Glyphs[$ch][0].Length + 1
        }
        $y0 += 9
    }
    $h = $bmp.GetHicon()
    $icon = [System.Drawing.Icon]([System.Drawing.Icon]::FromHandle($h).Clone())   # own copy, so Dispose frees it
    [void][Native.User32]::DestroyIcon($h)
    $bmp.Dispose()
    return $icon
}
function Get-BluetoothBattery([string]$match) {
    $key = '{104EA319-6EE2-4701-BD47-8DDBF425BBE5} 2'
    foreach ($d in Get-PnpDevice -PresentOnly -Class Bluetooth -ErrorAction SilentlyContinue) {
        if ($d.FriendlyName -notmatch $match) { continue }
        # skip paired-but-disconnected devices: Windows keeps their old value
        $on = (Get-PnpDeviceProperty -InstanceId $d.InstanceId -KeyName '{83DA6326-97A6-4088-9453-A1923F573B29} 15' -ErrorAction SilentlyContinue).Data
        if ($on -ne $true) { continue }
        $b = (Get-PnpDeviceProperty -InstanceId $d.InstanceId -KeyName $key -ErrorAction SilentlyContinue).Data
        if ($null -ne $b) { return @{ Pct = [int]$b; Name = $d.FriendlyName } }
    }
    return $null
}

function Read-Device($d) {
    $s = $state[$d.Name]
    $r = @{ Name = $d.Name; Symbol = $d.Symbol; Pct = -1; Charging = $false; Stale = $false; Time = $null }
    try {
        if ($d.Kind -eq 'logitech') {
            $c = $false; $info = ''
            $r.Pct = [HidBattery]::LogitechBattery($d.VidPid, [byte]$d.Slot, [ref]$c, [ref]$info)
            $r.Charging = $c
        } else {
            $b = Get-BluetoothBattery $d.Match
            if ($b) { $r.Pct = $b.Pct }
        }
    } catch { $r.Pct = -1 }

    if ($r.Pct -ge 0) { $s.Last = $r.Pct; $s.LastTime = Get-Date; $s.Charging = $r.Charging }
    elseif ($s.Last -ge 0) { $r.Pct = $s.Last; $r.Charging = $s.Charging; $r.Stale = $true; $r.Time = $s.LastTime }
    return $r
}

function Get-TipText($rows) {
    $lines = foreach ($r in $rows) {
        if ($r.Pct -lt 0)    { "$($r.Name): --" }
        elseif ($r.Stale)    { "$($r.Name): $($r.Pct)% (ล่าสุด $($r.Time.ToString('HH:mm')))" }
        elseif ($r.Charging) { "$($r.Name): $($r.Pct)% (ชาร์จ)" }
        else                 { "$($r.Name): $($r.Pct)%" }
    }
    $tip = $lines -join "`n"
    if ($tip.Length -gt 63) { $tip = $tip.Substring(0, 63) }
    return $tip
}

$state = @{}
foreach ($d in $Devices) { $state[$d.Name] = @{ Last = -1; LastTime = $null; Charging = $false } }

$menu = New-Object System.Windows.Forms.ContextMenuStrip
$tray = New-Object System.Windows.Forms.NotifyIcon
$tray.ContextMenuStrip = $menu

function Update-All {
    $rows = @(foreach ($d in $Devices) { Read-Device $d })
    $old = $tray.Icon
    $tray.Icon = New-BatteryIcon $rows
    if ($old) { $old.Dispose() }
    $tray.Text = Get-TipText $rows
    $tray.Visible = $true
}

[void]$menu.Items.Add('Refresh now', $null, { Update-All })
[void]$menu.Items.Add('Exit', $null, {
    $tray.Visible = $false; $tray.Dispose()
    [System.Windows.Forms.Application]::Exit()
})
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = $RefreshSeconds * 1000
$timer.Add_Tick({ Update-All })
$timer.Start()

Update-All
[System.Windows.Forms.Application]::Run()
$mutex.ReleaseMutex()
