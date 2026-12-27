# Battery Tray

A single Windows tray icon that shows the battery level of your wireless mouse (top row) and keyboard (bottom row).

## Usage

1. Download all the files into the same folder.
2. Double-click `BatteryTray.vbs`.
3. If you don't see the icon, click the **^** arrow in the bottom-right corner of the taskbar and drag the icon out.

Right-click the icon for **Refresh now** or **Exit**. Battery levels update every 60 seconds. Hover over the icon to see the device names and percentages (the tooltip is in Thai).

## Colors

| Color | Meaning |
|---|---|
| Green | Above 35% |
| Orange | 16–35% |
| Red | 15% or less |
| Blue | Charging (Logitech mouse only) |
| Faded | Last known value (device is asleep or disconnected) |
| `--` | No reading yet |

## Tested devices

| Device | Connection | Result |
|---|---|---|
| Logitech PRO WIRELESS | LIGHTSPEED receiver (`046D:C539`) | Works; percentage is estimated from battery voltage |
| NuPhy Kick75 (NuPhyIO version) | Bluetooth | Works |
| NuPhy Kick75 (NuPhyIO version) | 2.4G dongle | Not supported; no known way to read the battery |

Tested on Windows 11 with Windows PowerShell 5.1.

## Which devices work

Your mouse and keyboard are found automatically.

| Connection | Support |
|---|---|
| Bluetooth, any brand | Works if the device reports its battery level to Windows |
| Logitech USB receiver or cable | Should work with devices that use HID++ 2.0 |
| 2.4G dongles from other brands | Not supported; each brand uses its own protocol |

Only the devices listed under "Tested devices" have been tested. The icon shows one mouse and one keyboard.

If you have several and the wrong one is shown, put part of the right device's name in `$Prefer` at the top of `BatteryTray.ps1`:

```powershell
$Prefer = @{ mouse = 'MX Master'; keyboard = '' }
```

Then choose **Exit** from the icon's menu and start `BatteryTray.vbs` again. If a device was asleep and is missing, wake it and choose **Refresh now**.

## Files

- `BatteryTray.vbs`: starts the app without a console window
- `BatteryTray.ps1`: finds the devices, draws the icon and refreshes the readings
- `HidBattery.cs`: reads Logitech battery levels over the HID++ protocol

## License

[MIT](LICENSE)

This project is not affiliated with Logitech or NuPhy.
