using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Threading;
using Microsoft.Win32.SafeHandles;

public static class HidBattery
{
    // ---------- Win32 ----------
    [StructLayout(LayoutKind.Sequential)]
    struct SP_DEVICE_INTERFACE_DATA { public int cbSize; public Guid g; public int Flags; public IntPtr Reserved; }
    [StructLayout(LayoutKind.Sequential)]
    struct HIDP_CAPS
    {
        public ushort Usage, UsagePage, InputReportByteLength, OutputReportByteLength, FeatureReportByteLength;
        [MarshalAs(UnmanagedType.ByValArray, SizeConst = 17)] public ushort[] Reserved;
        public ushort a, b, c, d, e, f, g, h, i, j;
    }
    [DllImport("hid.dll")] static extern void HidD_GetHidGuid(out Guid g);
    [DllImport("hid.dll")] static extern bool HidD_GetPreparsedData(SafeFileHandle h, out IntPtr p);
    [DllImport("hid.dll")] static extern bool HidD_FreePreparsedData(IntPtr p);
    [DllImport("hid.dll")] static extern int HidP_GetCaps(IntPtr p, ref HIDP_CAPS c);
    [DllImport("setupapi.dll", CharSet = CharSet.Auto)] static extern IntPtr SetupDiGetClassDevs(ref Guid g, IntPtr e, IntPtr w, int f);
    [DllImport("setupapi.dll")] static extern bool SetupDiEnumDeviceInterfaces(IntPtr s, IntPtr d, ref Guid g, int i, ref SP_DEVICE_INTERFACE_DATA data);
    [DllImport("setupapi.dll", CharSet = CharSet.Auto)] static extern bool SetupDiGetDeviceInterfaceDetail(IntPtr s, ref SP_DEVICE_INTERFACE_DATA d, IntPtr buf, int size, out int req, IntPtr di);
    [DllImport("setupapi.dll")] static extern bool SetupDiDestroyDeviceInfoList(IntPtr s);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Auto)]
    static extern SafeFileHandle CreateFile(string n, uint a, uint s, IntPtr sa, uint c, uint f, IntPtr t);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool WriteFile(SafeFileHandle h, byte[] b, int n, out int w, ref NativeOverlapped o);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool ReadFile(SafeFileHandle h, byte[] b, int n, out int r, ref NativeOverlapped o);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetOverlappedResult(SafeFileHandle h, ref NativeOverlapped o, out int n, bool wait);
    [DllImport("kernel32.dll")] static extern bool CancelIo(SafeFileHandle h);

    public static List<string> FindPaths(string vidPid, ushort usagePage, ushort usage)
    {
        var res = new List<string>();
        Guid g; HidD_GetHidGuid(out g);
        IntPtr set = SetupDiGetClassDevs(ref g, IntPtr.Zero, IntPtr.Zero, 0x12);
        try
        {
            for (int i = 0; ; i++)
            {
                var d = new SP_DEVICE_INTERFACE_DATA(); d.cbSize = Marshal.SizeOf(d);
                if (!SetupDiEnumDeviceInterfaces(set, IntPtr.Zero, ref g, i, ref d)) break;
                int req; SetupDiGetDeviceInterfaceDetail(set, ref d, IntPtr.Zero, 0, out req, IntPtr.Zero);
                IntPtr buf = Marshal.AllocHGlobal(req);
                Marshal.WriteInt32(buf, IntPtr.Size == 8 ? 8 : 6);
                string path = null;
                if (SetupDiGetDeviceInterfaceDetail(set, ref d, buf, req, out req, IntPtr.Zero))
                    path = Marshal.PtrToStringAuto(new IntPtr(buf.ToInt64() + 4));
                Marshal.FreeHGlobal(buf);
                if (path == null || path.IndexOf(vidPid, StringComparison.OrdinalIgnoreCase) < 0) continue;
                using (var h = CreateFile(path, 0, 3, IntPtr.Zero, 3, 0, IntPtr.Zero))
                {
                    if (h.IsInvalid) continue;
                    IntPtr p; if (!HidD_GetPreparsedData(h, out p)) continue;
                    var caps = new HIDP_CAPS(); HidP_GetCaps(p, ref caps); HidD_FreePreparsedData(p);
                    if (caps.UsagePage == usagePage && caps.Usage == usage) res.Add(path);
                }
            }
        }
        finally { SetupDiDestroyDeviceInfoList(set); }
        return res;
    }

    public static List<string> ListAll(string vidPid)
    {
        var res = new List<string>();
        Guid g; HidD_GetHidGuid(out g);
        IntPtr set = SetupDiGetClassDevs(ref g, IntPtr.Zero, IntPtr.Zero, 0x12);
        for (int i = 0; ; i++)
        {
            var d = new SP_DEVICE_INTERFACE_DATA(); d.cbSize = Marshal.SizeOf(d);
            if (!SetupDiEnumDeviceInterfaces(set, IntPtr.Zero, ref g, i, ref d)) break;
            int req; SetupDiGetDeviceInterfaceDetail(set, ref d, IntPtr.Zero, 0, out req, IntPtr.Zero);
            IntPtr buf = Marshal.AllocHGlobal(req); Marshal.WriteInt32(buf, IntPtr.Size == 8 ? 8 : 6);
            string path = null;
            if (SetupDiGetDeviceInterfaceDetail(set, ref d, buf, req, out req, IntPtr.Zero)) path = Marshal.PtrToStringAuto(new IntPtr(buf.ToInt64() + 4));
            Marshal.FreeHGlobal(buf);
            if (path == null || path.IndexOf(vidPid, StringComparison.OrdinalIgnoreCase) < 0) continue;
            string caps = "cannot open";
            using (var h = CreateFile(path, 0, 3, IntPtr.Zero, 3, 0, IntPtr.Zero))
            {
                IntPtr p;
                if (!h.IsInvalid && HidD_GetPreparsedData(h, out p))
                {
                    var c = new HIDP_CAPS(); HidP_GetCaps(p, ref c); HidD_FreePreparsedData(p);
                    caps = string.Format("page=0x{0:X4} usage=0x{1:X2} in={2} out={3} feat={4}", c.UsagePage, c.Usage, c.InputReportByteLength, c.OutputReportByteLength, c.FeatureReportByteLength);
                }
            }
            res.Add(caps + " | " + path);
        }
        SetupDiDestroyDeviceInfoList(set);
        return res;
    }

    /// Passive read-only listen on a HID path; returns hex lines of input reports.
    public static List<string> Listen(string path, int len, int ms)
    {
        var res = new List<string>();
        using (var h = CreateFile(path, 0x80000000, 3, IntPtr.Zero, 3, 0x40000000, IntPtr.Zero))
        {
            if (h.IsInvalid) { res.Add("cannot open, err " + Marshal.GetLastWin32Error()); return res; }
            var end = DateTime.Now.AddMilliseconds(ms);
            while (DateTime.Now < end)
            {
                var r = Read(h, len, 200);
                if (r != null) res.Add(BitConverter.ToString(r));
            }
        }
        return res;
    }

    static SafeFileHandle Open(string path)
    {
        return CreateFile(path, 0xC0000000, 3, IntPtr.Zero, 3, 0x40000000, IntPtr.Zero);
    }

    static bool Write(SafeFileHandle h, byte[] data)
    {
        var o = new NativeOverlapped(); var ev = new ManualResetEvent(false);
        o.EventHandle = ev.SafeWaitHandle.DangerousGetHandle();
        int n; WriteFile(h, data, data.Length, out n, ref o);
        bool ok = ev.WaitOne(1000) && GetOverlappedResult(h, ref o, out n, false);
        if (!ok) CancelIo(h);
        ev.Close(); return ok;
    }

    static byte[] Read(SafeFileHandle h, int len, int timeoutMs)
    {
        var buf = new byte[len];
        var o = new NativeOverlapped(); var ev = new ManualResetEvent(false);
        o.EventHandle = ev.SafeWaitHandle.DangerousGetHandle();
        int n; ReadFile(h, buf, len, out n, ref o);
        byte[] r = null;
        if (ev.WaitOne(timeoutMs) && GetOverlappedResult(h, ref o, out n, false)) r = buf;
        else { CancelIo(h); GetOverlappedResult(h, ref o, out n, true); }
        ev.Close(); return r;
    }

    // ---------- Logitech HID++ 2.0 ----------
    const byte SWID = 0x0B;

    static byte[] Hidpp(SafeFileHandle h, byte dev, byte feat, byte func, params byte[] args)
    {
        return HidppT(h, 1500, dev, feat, func, args);
    }

    static byte[] HidppT(SafeFileHandle h, int timeoutMs, byte dev, byte feat, byte func, params byte[] args)
    {
        var req = new byte[20];
        req[0] = 0x11; req[1] = dev; req[2] = feat; req[3] = (byte)((func << 4) | SWID);
        for (int i = 0; i < args.Length && i < 16; i++) req[4 + i] = args[i];
        if (!Write(h, req)) return null;
        var deadline = DateTime.Now.AddMilliseconds(timeoutMs);
        while (DateTime.Now < deadline)
        {
            var r = Read(h, 20, Math.Min(300, timeoutMs));
            if (r == null) continue;
            if (r[0] != 0x11 || r[1] != dev) continue;
            if (r[2] == 0xFF && r[3] == feat) return null; // error
            if (r[2] == feat && r[3] == req[3]) return r;
        }
        return null;
    }

    public class LogiDevice { public string Path; public byte Slot; public string Kind; public string Name; }

    /// Finds awake Logitech mice and keyboards on every receiver or cable. Read-only queries.
    public static List<LogiDevice> ScanLogitech()
    {
        var found = new List<LogiDevice>();
        var paths = FindPaths("vid_046d", 0xFF00, 0x0002);
        paths.AddRange(FindPaths("vid_046d", 0xFF43, 0x0202)); // newer wired devices
        foreach (var path in paths)
        {
            using (var h = Open(path))
            {
                if (h.IsInvalid) continue;
                foreach (byte slot in new byte[] { 0xFF, 1, 2, 3, 4, 5, 6 }) // 0xFF = connected by cable
                {
                    var r = HidppT(h, 300, slot, 0x00, 0, 0x00, 0x05); // feature 0x0005: device name and type
                    if (r == null || r[4] == 0) continue;
                    byte feat = r[4];
                    var t = Hidpp(h, slot, feat, 2);
                    if (t == null) continue;
                    string kind = t[4] == 0 ? "keyboard" : (t[4] == 3 || t[4] == 4 || t[4] == 5) ? "mouse" : null;
                    if (kind == null) continue;
                    found.Add(new LogiDevice { Path = path, Slot = slot, Kind = kind, Name = ReadName(h, slot, feat) });
                    if (slot == 0xFF) break;
                }
            }
        }
        return found;
    }

    static string ReadName(SafeFileHandle h, byte slot, byte feat)
    {
        var c = Hidpp(h, slot, feat, 0);
        if (c == null) return "Logitech";
        int len = c[4]; var sb = new System.Text.StringBuilder();
        while (sb.Length < len)
        {
            var p = Hidpp(h, slot, feat, 1, (byte)sb.Length);
            if (p == null || p[4] == 0) break;
            for (int i = 4; i < 20 && sb.Length < len && p[i] != 0; i++) sb.Append((char)p[i]);
        }
        return sb.Length == 0 ? "Logitech" : sb.ToString();
    }

    /// Returns percent 0-100, or -1 if unknown. charging set when charging.
    public static int LogitechBattery(string path, byte dev, out bool charging, out string info)
    {
        charging = false; info = "";
        {
            using (var h = Open(path))
            {
                if (h.IsInvalid) { info = "receiver not found"; return -1; }
                // feature 0x1004 Unified Battery
                var r = Hidpp(h, dev, 0x00, 0, 0x10, 0x04);
                if (r != null && r[4] != 0)
                {
                    var s = Hidpp(h, dev, r[4], 1);
                    if (s != null)
                    {
                        charging = s[6] == 1 || s[6] == 2;
                        info = "0x1004";
                        return s[4];
                    }
                }
                // feature 0x1000 Battery status
                r = Hidpp(h, dev, 0x00, 0, 0x10, 0x00);
                if (r != null && r[4] != 0)
                {
                    var s = Hidpp(h, dev, r[4], 0);
                    if (s != null) { charging = s[6] >= 1 && s[6] <= 3; info = "0x1000"; return s[4]; }
                }
                // feature 0x1001 Battery voltage
                r = Hidpp(h, dev, 0x00, 0, 0x10, 0x01);
                if (r != null && r[4] != 0)
                {
                    var s = Hidpp(h, dev, r[4], 0);
                    if (s != null)
                    {
                        int mv = (s[4] << 8) | s[5];
                        charging = (s[6] & 0x80) != 0;
                        info = "0x1001 " + mv + "mV";
                        return VoltageToPercent(mv);
                    }
                }
                info = "no battery feature (device asleep?)";
            }
        }
        return -1;
    }

    // Li-ion discharge curve approximation used by Logitech G mice
    static int VoltageToPercent(int mv)
    {
        int[,] t = { {4186,100},{4067,90},{3989,80},{3922,70},{3859,60},{3811,50},{3778,40},{3751,30},{3717,20},{3671,10},{3646,5},{3579,2},{3500,0} };
        if (mv >= t[0, 0]) return 100;
        for (int i = 1; i < t.GetLength(0); i++)
            if (mv >= t[i, 0])
                return t[i, 1] + (mv - t[i, 0]) * (t[i - 1, 1] - t[i, 1]) / (t[i - 1, 0] - t[i, 0]);
        return 0;
    }
}
