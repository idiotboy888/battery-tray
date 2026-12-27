# One battery tray icon: mouse on top, keyboard below
# Devices are found automatically:
# - Logitech (HID++): asked directly through the USB receiver or cable
# - Bluetooth, any brand: battery level as reported to Windows
$ErrorActionPreference = 'Stop'

$mutex = New-Object System.Threading.Mutex($false, 'Local\BatteryTrayMouseKeyboard')
if (-not $mutex.WaitOne(0)) { exit }   # already running

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -Path (Join-Path $PSScriptRoot 'HidBattery.cs')

$RefreshSeconds = 60

# Only needed if the wrong device is picked: part of the name of the one to show, e.g. 'MX Master'
$Prefer = @{ mouse = ''; keyboard = '' }

$Labels = @{ mouse = 'เมาส์'; keyboard = 'คีย์บอร์ด' }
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

# One icon, one row per device (top = mouse, bottom = keyboard); a single row is centred
function New-BatteryIcon($rows) {
    $bmp = New-Object System.Drawing.Bitmap 16, 16
    $y0 = if (@($rows).Count -eq 1) { 4 } else { 0 }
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
function Get-Prop([string]$id, [string]$key) {
    (Get-PnpDeviceProperty -InstanceId $id -KeyName $key -ErrorAction SilentlyContinue).Data
}

# Many keyboards also expose a mouse channel (and the reverse), so use the clearest hint first.
# $hidClasses = the device's HID channels in order, e.g. 'Keyboard','Mouse'
function Get-InputKind([string]$name, [string]$category, [int]$cod, [string[]]$hidClasses) {
    if ($category -match 'Input\.Keyboard') { return 'keyboard' }
    if ($category -match 'Input\.(Mouse|Trackball|Touchpad)') { return 'mouse' }
    if ((($cod -shr 8) -band 0x1F) -eq 5) {          # Bluetooth class: peripheral
        if ($cod -band 0x40) { return 'keyboard' }
        if ($cod -band 0x80) { return 'mouse' }
    }
    if ($name -match 'keyboard|keys\b|\bkbd\b') { return 'keyboard' }
    if ($name -match 'mouse|trackball|trackpad|touchpad|mx (master|anywhere|vertical|ergo)') { return 'mouse' }
    foreach ($c in $hidClasses) {
        if ($c -eq 'Keyboard') { return 'keyboard' }
        if ($c -eq 'Mouse') { return 'mouse' }
    }
    return $null
}

function Find-BluetoothDevices {
    $inputs = @(Get-PnpDevice -PresentOnly -Class Keyboard, Mouse -ErrorAction SilentlyContinue | Sort-Object InstanceId)
    foreach ($d in Get-PnpDevice -PresentOnly -Class Bluetooth -ErrorAction SilentlyContinue) {
        if ($d.InstanceId -notmatch '^BTH(LE|ENUM)\\DEV_([0-9A-F]{12})') { continue }
        $address = $Matches[2]
        if ((Read-Bluetooth $d.InstanceId) -lt 0) { continue }
        $classes = @($inputs | Where-Object { $_.InstanceId -match $address } | ForEach-Object { $_.Class })
        $cod = Get-Prop $d.InstanceId 'DEVPKEY_Bluetooth_ClassOfDevice'
        if ($null -eq $cod) { $cod = 0 }
        $kind = Get-InputKind $d.FriendlyName (Get-Prop $d.InstanceId 'DEVPKEY_DeviceContainer_Category') $cod $classes
        if ($kind) { @{ Kind = $kind; Name = $d.FriendlyName; Source = 'bluetooth'; Path = $d.InstanceId; Slot = 0 } }
    }
}

# Returns -1 when disconnected: Windows keeps showing the old value
function Read-Bluetooth([string]$id) {
    if ((Get-Prop $id '{83DA6326-97A6-4088-9453-A1923F573B29} 15') -ne $true) { return -1 }
    $b = Get-Prop $id '{104EA319-6EE2-4701-BD47-8DDBF425BBE5} 2'
    if ($null -eq $b) { return -1 }
    return [int]$b
}

function Find-Devices {
    foreach ($l in [HidBattery]::ScanLogitech()) {
        @{ Kind = $l.Kind; Name = $l.Name; Source = 'logitech'; Path = $l.Path; Slot = $l.Slot }
    }
    Find-BluetoothDevices
}

# Keep the current device if it is still there, otherwise take the first match
function Select-Device($found, [string]$kind, $current) {
    $c = @($found | Where-Object { $_.Kind -eq $kind -and (-not $Prefer[$kind] -or $_.Name -match [regex]::Escape($Prefer[$kind])) })
    if ($current) {
        $same = @($c | Where-Object { $_.Path -eq $current.Path -and $_.Slot -eq $current.Slot })
        if ($same.Count) { return $same[0] }
    }
    if ($c.Count) { return $c[0] }
    return $current
}

function Read-Device([string]$kind) {
    $s = $state[$kind]
    $r = @{ Name = $Labels[$kind]; Symbol = $kind; Pct = -1; Charging = $false; Stale = $false; Time = $null }
    if (-not $s.Device) { return $r }
    try {
        if ($s.Device.Source -eq 'logitech') {
            $c = $false; $info = ''
            $r.Pct = [HidBattery]::LogitechBattery($s.Device.Path, [byte]$s.Device.Slot, [ref]$c, [ref]$info)
            $r.Charging = $c
        } else { $r.Pct = Read-Bluetooth $s.Device.Path }
    } catch { $r.Pct = -1 }

    if ($r.Pct -ge 0) { $s.Last = $r.Pct; $s.LastTime = Get-Date; $s.Charging = $r.Charging }
    elseif ($s.Last -ge 0) { $r.Pct = $s.Last; $r.Charging = $s.Charging; $r.Stale = $true; $r.Time = $s.LastTime }
    return $r
}

function Update-Devices {
    $found = @(try { Find-Devices } catch { })
    foreach ($kind in 'mouse', 'keyboard') {
        $s = $state[$kind]
        $new = Select-Device $found $kind $s.Device
        if ($new -and $s.Device -and ($new.Path -ne $s.Device.Path -or $new.Slot -ne $s.Device.Slot)) { $s.Last = -1 }
        $s.Device = $new
    }
}

# Searching takes a few seconds, so only do it while something is missing or silent:
# on the first five refreshes, then on every fifth
function Get-Rows([bool]$forceScan) {
    $rows = @(foreach ($k in 'mouse', 'keyboard') { Read-Device $k })
    $missing = @($rows | Where-Object { $_.Pct -lt 0 -or $_.Stale }).Count -gt 0
    if (-not $missing) { $script:misses = 0 }
    if ($forceScan -or ($missing -and ($script:misses -lt 5 -or $script:misses % 5 -eq 0))) {
        Update-Devices
        $rows = @(foreach ($k in 'mouse', 'keyboard') { Read-Device $k })
    }
    if ($missing) { $script:misses++ }
    $known = @($rows | Where-Object { $state[$_.Symbol].Device })
    if ($known.Count) { return $known }
    return $rows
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

$misses = 0
$state = @{}
foreach ($k in 'mouse', 'keyboard') { $state[$k] = @{ Device = $null; Last = -1; LastTime = $null; Charging = $false } }
$menu = New-Object System.Windows.Forms.ContextMenuStrip
$tray = New-Object System.Windows.Forms.NotifyIcon
$tray.ContextMenuStrip = $menu

function Update-All([bool]$forceScan) {
    $rows = @(Get-Rows $forceScan)
    $old = $tray.Icon
    $tray.Icon = New-BatteryIcon $rows
    if ($old) { $old.Dispose() }
    $tray.Text = Get-TipText $rows
    $tray.Visible = $true
}

[void]$menu.Items.Add('Refresh now', $null, { Update-All $true })
[void]$menu.Items.Add('Exit', $null, {
    $tray.Visible = $false; $tray.Dispose()
    [System.Windows.Forms.Application]::Exit()
})
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = $RefreshSeconds * 1000
$timer.Add_Tick({ Update-All $false })
$timer.Start()

Update-All $false
[System.Windows.Forms.Application]::Run()
$mutex.ReleaseMutex()
