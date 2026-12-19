@echo off
chcp 65001 >nul
set "BAT_SELF=%~f0"
net session >nul 2>&1
if %errorlevel% neq 0 (
    powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath $env:BAT_SELF -Verb RunAs"
    exit /b
)
powershell -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -Command "$f=$env:BAT_SELF; $m='#==='+'PS_START==='; $s=[IO.File]::ReadAllText($f,[Text.Encoding]::UTF8); $i=$s.LastIndexOf($m); if($i -lt 0){ throw 'Marker PS_START not found in batch file.' }; $p=Join-Path $env:TEMP ('pc_hm_run_'+[guid]::NewGuid().ToString('N')+'.ps1'); [IO.File]::WriteAllText($p,$s.Substring($i+$m.Length),(New-Object System.Text.UTF8Encoding($true))); try { & $p } catch { Add-Type -AssemblyName PresentationFramework; [System.Windows.MessageBox]::Show($_.Exception.Message, 'PC Health Monitor v5.7.2 GLOBAL Error') } finally { if(Test-Path $p){ Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue }; foreach($o in (Get-ChildItem $env:TEMP -Filter 'PC_Health_Monitor*.ps1' -ErrorAction SilentlyContinue)){ Remove-Item -LiteralPath $o.FullName -Force -ErrorAction SilentlyContinue }; foreach($o in (Get-ChildItem $env:TEMP -Filter 'pc_hm_ssd_bench_*' -ErrorAction SilentlyContinue)){ Remove-Item -LiteralPath $o.FullName -Force -ErrorAction SilentlyContinue }; foreach($d in @($env:TEMP,(Join-Path $env:windir 'Temp'))){ foreach($o in (Get-ChildItem $d -Filter 'pc_hm_bat_*' -ErrorAction SilentlyContinue)){ Remove-Item -LiteralPath $o.FullName -Force -ErrorAction SilentlyContinue } } }"
exit /b

#===PS_START===
Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase

# Native helpers: Direct I/O SSD Bench + WinAPI Display Refresh Rates + Handle/GDI + Raw NVMe SMART + Minidump + Bilingual AI Engine
$nativeHelpersCs = @"
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;

public class SsdBenchResult {
    public bool Success;
    public bool Unbuffered;
    public double SeqWriteMBs;
    public double SeqReadMBs;
    public double Rand4KReadIops;
    public double Rand4KLatencyMs;
    public bool VerifyOk;
    public string Error;
}

public static class SsdBenchHelper {
    const uint GENERIC_READ = 0x80000000;
    const uint GENERIC_WRITE = 0x40000000;
    const uint CREATE_ALWAYS = 2;
    const uint OPEN_EXISTING = 3;
    const uint FILE_FLAG_NO_BUFFERING = 0x20000000;
    const uint FILE_FLAG_WRITE_THROUGH = 0x80000000;
    const uint MEM_COMMIT = 0x1000;
    const uint MEM_RESERVE = 0x2000;
    const uint MEM_RELEASE = 0x8000;
    const uint PAGE_READWRITE = 0x04;

    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern IntPtr CreateFileW(string lpFileName, uint dwDesiredAccess, uint dwShareMode,
        IntPtr lpSecurityAttributes, uint dwCreationDisposition, uint dwFlagsAndAttributes, IntPtr hTemplateFile);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool WriteFile(IntPtr hFile, IntPtr lpBuffer, uint nNumberOfBytesToWrite,
        out uint lpNumberOfBytesWritten, IntPtr lpOverlapped);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool ReadFile(IntPtr hFile, IntPtr lpBuffer, uint nNumberOfBytesToRead,
        out uint lpNumberOfBytesRead, IntPtr lpOverlapped);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool SetFilePointerEx(IntPtr hFile, long liDistanceToMove, out long lpNewFilePointer, uint dwMoveMethod);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool CloseHandle(IntPtr hObject);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern IntPtr VirtualAlloc(IntPtr lpAddress, UIntPtr dwSize, uint flAllocationType, uint flProtect);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool VirtualFree(IntPtr lpAddress, UIntPtr dwSize, uint dwFreeType);

    public static SsdBenchResult Run(string filePath, int totalMB) {
        var res = new SsdBenchResult();
        int blockSize = 1024 * 1024;
        byte[] pattern = new byte[blockSize];
        byte[] zeroBuf = new byte[blockSize];
        var rng = new Random(1337);
        rng.NextBytes(pattern);
        byte expectedFirst = pattern[0];
        byte expectedMid   = pattern[blockSize / 2];
        byte expectedLast  = pattern[blockSize - 1];

        IntPtr buf = IntPtr.Zero;
        IntPtr hFile = IntPtr.Zero;

        try {
            buf = VirtualAlloc(IntPtr.Zero, (UIntPtr)blockSize, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
            if (buf == IntPtr.Zero) throw new Exception("VirtualAlloc failed");
            Marshal.Copy(pattern, 0, buf, blockSize);

            hFile = CreateFileW(filePath, GENERIC_WRITE, 0, IntPtr.Zero, CREATE_ALWAYS,
                FILE_FLAG_NO_BUFFERING | FILE_FLAG_WRITE_THROUGH, IntPtr.Zero);

            if (hFile != new IntPtr(-1)) {
                res.Unbuffered = true;
                var sw = Stopwatch.StartNew();
                for (int i = 0; i < totalMB; i++) {
                    uint written;
                    if (!WriteFile(hFile, buf, (uint)blockSize, out written, IntPtr.Zero) || written != (uint)blockSize)
                        throw new Exception("WriteFile failed: " + Marshal.GetLastWin32Error());
                }
                sw.Stop();
                CloseHandle(hFile);
                hFile = IntPtr.Zero;
                res.SeqWriteMBs = Math.Round(totalMB / Math.Max(sw.Elapsed.TotalSeconds, 0.001), 1);

                // Zero native buffer before ReadFile so verification genuinely tests disk read-back
                Marshal.Copy(zeroBuf, 0, buf, blockSize);

                hFile = CreateFileW(filePath, GENERIC_READ, 0, IntPtr.Zero, OPEN_EXISTING,
                    FILE_FLAG_NO_BUFFERING, IntPtr.Zero);
                if (hFile == new IntPtr(-1))
                    throw new Exception("CreateFile Read failed: " + Marshal.GetLastWin32Error());

                bool ok = true;
                var swR = Stopwatch.StartNew();
                for (int i = 0; i < totalMB; i++) {
                    uint readBytes;
                    if (!ReadFile(hFile, buf, (uint)blockSize, out readBytes, IntPtr.Zero) || readBytes != (uint)blockSize)
                        throw new Exception("ReadFile failed: " + Marshal.GetLastWin32Error());
                    if (i == 0 || i == totalMB - 1) {
                        if (Marshal.ReadByte(buf, 0) != expectedFirst ||
                            Marshal.ReadByte(buf, blockSize / 2) != expectedMid ||
                            Marshal.ReadByte(buf, blockSize - 1) != expectedLast) {
                            ok = false;
                        }
                    }
                }
                swR.Stop();
                res.SeqReadMBs = Math.Round(totalMB / Math.Max(swR.Elapsed.TotalSeconds, 0.001), 1);
                res.VerifyOk = ok;

                int ops = 256;
                int completedOps = 0;
                long maxBlock4K = ((long)totalMB * 1024 * 1024) / 4096;
                var sw4k = Stopwatch.StartNew();
                for (int i = 0; i < ops; i++) {
                    long offset = (long)rng.Next(0, (int)maxBlock4K) * 4096L;
                    long newPos;
                    uint read4k;
                    if (SetFilePointerEx(hFile, offset, out newPos, 0) && ReadFile(hFile, buf, 4096, out read4k, IntPtr.Zero) && read4k == 4096) {
                        completedOps++;
                    }
                }
                sw4k.Stop();
                CloseHandle(hFile);
                hFile = IntPtr.Zero;

                double sec4k = Math.Max(sw4k.Elapsed.TotalSeconds, 0.0005);
                int denomOps = Math.Max(completedOps, 1);
                res.Rand4KReadIops = Math.Round(completedOps / sec4k, 0);
                res.Rand4KLatencyMs = Math.Round((sec4k * 1000.0) / denomOps, 3);
                res.Success = true;
            } else {
                res.Unbuffered = false;
                var sw = Stopwatch.StartNew();
                using (var fs = new FileStream(filePath, FileMode.Create, FileAccess.Write, FileShare.None, blockSize, FileOptions.WriteThrough)) {
                    for (int i = 0; i < totalMB; i++) fs.Write(pattern, 0, blockSize);
                    fs.Flush(true);
                }
                sw.Stop();
                res.SeqWriteMBs = Math.Round(totalMB / Math.Max(sw.Elapsed.TotalSeconds, 0.001), 1);

                byte[] readBuf = new byte[blockSize];
                bool ok = true;
                var swR = Stopwatch.StartNew();
                using (var fs = new FileStream(filePath, FileMode.Open, FileAccess.Read, FileShare.None, blockSize)) {
                    for (int i = 0; i < totalMB; i++) {
                        int offset = 0;
                        while (offset < blockSize) {
                            int got = fs.Read(readBuf, offset, blockSize - offset);
                            if (got <= 0) throw new Exception("Unexpected EOF during read");
                            offset += got;
                        }
                        if (i == 0 || i == totalMB - 1) {
                            if (readBuf[0] != expectedFirst || readBuf[blockSize / 2] != expectedMid || readBuf[blockSize - 1] != expectedLast) {
                                ok = false;
                            }
                        }
                    }
                }
                swR.Stop();
                res.SeqReadMBs = Math.Round(totalMB / Math.Max(swR.Elapsed.TotalSeconds, 0.001), 1);
                res.VerifyOk = ok;
                res.Success = true;
            }
        } catch (Exception ex) {
            res.Success = false;
            res.Error = ex.Message;
        } finally {
            if (hFile != IntPtr.Zero && hFile != new IntPtr(-1)) CloseHandle(hFile);
            if (buf != IntPtr.Zero) VirtualFree(buf, UIntPtr.Zero, MEM_RELEASE);
            try { if (File.Exists(filePath)) File.Delete(filePath); } catch {}
        }
        return res;
    }
}

public class MonitorInfoItem {
    public string DeviceName;
    public string MonitorName;
    public bool IsPrimary;
    public int Width;
    public int Height;
    public int CurrentHz;
    public int MaxHz;
}

public static class DisplayHelper {
    const int ENUM_CURRENT_SETTINGS = -1;
    const uint DISPLAY_DEVICE_ACTIVE = 0x00000001;
    const uint DISPLAY_DEVICE_PRIMARY_DEVICE = 0x00000004;
    const uint DISPLAY_DEVICE_MIRRORING_DRIVER = 0x00000008;

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct DISPLAY_DEVICE {
        public int cb;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
        public string DeviceName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)]
        public string DeviceString;
        public uint StateFlags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)]
        public string DeviceID;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)]
        public string DeviceKey;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct DEVMODE {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
        public string dmDeviceName;
        public short dmSpecVersion;
        public short dmDriverVersion;
        public short dmSize;
        public short dmDriverExtra;
        public int dmFields;
        public int dmPositionX;
        public int dmPositionY;
        public int dmDisplayOrientation;
        public int dmDisplayFixedOutput;
        public short dmColor;
        public short dmDuplex;
        public short dmYResolution;
        public short dmTTOption;
        public short dmCollate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
        public string dmFormName;
        public short dmLogPixels;
        public int dmBitsPerPel;
        public int dmPelsWidth;
        public int dmPelsHeight;
        public int dmDisplayFlags;
        public int dmDisplayFrequency;
        public int dmICMMethod;
        public int dmICMIntent;
        public int dmMediaType;
        public int dmDitherType;
        public int dmReserved1;
        public int dmReserved2;
        public int dmPanningWidth;
        public int dmPanningHeight;
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern bool EnumDisplayDevices(string lpDevice, uint iDevNum, ref DISPLAY_DEVICE lpDisplayDevice, uint dwFlags);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern bool EnumDisplaySettings(string lpszDeviceName, int iModeNum, ref DEVMODE lpDevMode);

    public static MonitorInfoItem[] GetActiveMonitors() {
        var list = new List<MonitorInfoItem>();
        uint idx = 0;
        while (idx < 64) {
            var dd = new DISPLAY_DEVICE();
            dd.cb = Marshal.SizeOf(typeof(DISPLAY_DEVICE));
            if (!EnumDisplayDevices(null, idx, ref dd, 0)) break;
            idx++;

            bool isActive = (dd.StateFlags & DISPLAY_DEVICE_ACTIVE) != 0;
            bool isMirror = (dd.StateFlags & DISPLAY_DEVICE_MIRRORING_DRIVER) != 0;
            if (!isActive || isMirror) continue;

            var cur = new DEVMODE();
            cur.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE));
            if (!EnumDisplaySettings(dd.DeviceName, ENUM_CURRENT_SETTINGS, ref cur)) continue;

            int maxHz = cur.dmDisplayFrequency;
            int mNum = 0;
            while (mNum < 2000) {
                var dm = new DEVMODE();
                dm.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE));
                if (!EnumDisplaySettings(dd.DeviceName, mNum, ref dm)) break;
                mNum++;
                if (dm.dmPelsWidth == cur.dmPelsWidth && dm.dmPelsHeight == cur.dmPelsHeight && dm.dmBitsPerPel == cur.dmBitsPerPel) {
                    if (dm.dmDisplayFrequency > 1 && dm.dmDisplayFrequency > maxHz) maxHz = dm.dmDisplayFrequency;
                }
            }

            string monName = dd.DeviceString;
            var mDev = new DISPLAY_DEVICE();
            mDev.cb = Marshal.SizeOf(typeof(DISPLAY_DEVICE));
            if (EnumDisplayDevices(dd.DeviceName, 0, ref mDev, 0) && !string.IsNullOrEmpty(mDev.DeviceString)) {
                monName = mDev.DeviceString;
            }

            list.Add(new MonitorInfoItem {
                DeviceName  = dd.DeviceName,
                MonitorName = monName,
                IsPrimary   = (dd.StateFlags & DISPLAY_DEVICE_PRIMARY_DEVICE) != 0,
                Width       = cur.dmPelsWidth,
                Height      = cur.dmPelsHeight,
                CurrentHz   = cur.dmDisplayFrequency,
                MaxHz       = maxHz
            });
        }
        return list.ToArray();
    }
}

public class ProcResourceItem {
    public string Name;
    public int Pid;
    public int Handles;
    public int Gdi;
    public int UserObj;
}

public class SystemLeakReport {
    public long TotalHandles;
    public long TotalGdi;
    public long TotalUser;
    public int ProcessCount;
    public ProcResourceItem[] TopHandles;
    public ProcResourceItem[] TopGdi;
}

public static class GuiLeakHelper {
    [DllImport("user32.dll")]
    static extern uint GetGuiResources(IntPtr hProcess, uint uiFlags);

    public static SystemLeakReport Scan() {
        var rep = new SystemLeakReport();
        var items = new List<ProcResourceItem>();
        var procs = Process.GetProcesses();
        rep.ProcessCount = procs.Length;

        foreach (var p in procs) {
            try {
                int h = p.HandleCount;
                int gdi = 0;
                int usr = 0;
                try {
                    IntPtr hp = p.Handle;
                    gdi = (int)GetGuiResources(hp, 0);
                    usr = (int)GetGuiResources(hp, 1);
                } catch {}
                if (h > 0) rep.TotalHandles += h;
                if (gdi > 0) rep.TotalGdi += gdi;
                if (usr > 0) rep.TotalUser += usr;
                items.Add(new ProcResourceItem {
                    Name = p.ProcessName,
                    Pid = p.Id,
                    Handles = h,
                    Gdi = gdi,
                    UserObj = usr
                });
            } catch {} finally {
                try { p.Dispose(); } catch {}
            }
        }

        items.Sort((a, b) => b.Handles.CompareTo(a.Handles));
        rep.TopHandles = items.GetRange(0, Math.Min(3, items.Count)).ToArray();

        items.Sort((a, b) => b.Gdi.CompareTo(a.Gdi));
        rep.TopGdi = items.GetRange(0, Math.Min(3, items.Count)).ToArray();

        return rep;
    }
}


public class NvmeSmartInfo {
    public bool Supported;
    public byte CriticalWarning;
    public int TempC;
    public byte AvailableSpare;
    public byte AvailableSpareThreshold;
    public byte PercentageUsed;
    public double TbwWritten;
    public ulong MediaErrors;
    public ulong ErrorLogEntries;
}

public static class NvmeSmartHelper {
    const uint GENERIC_READ = 0x80000000;
    const uint GENERIC_WRITE = 0x40000000;
    const uint FILE_SHARE_READ = 0x00000001;
    const uint FILE_SHARE_WRITE = 0x00000002;
    const uint OPEN_EXISTING = 3;
    const uint IOCTL_STORAGE_QUERY_PROPERTY = 0x002D1400;

    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern IntPtr CreateFileW(string lpFileName, uint dwDesiredAccess, uint dwShareMode,
        IntPtr lpSecurityAttributes, uint dwCreationDisposition, uint dwFlagsAndAttributes, IntPtr hTemplateFile);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool DeviceIoControl(IntPtr hDevice, uint dwIoControlCode,
        byte[] lpInBuffer, uint nInBufferSize, byte[] lpOutBuffer, uint nOutBufferSize,
        out uint lpBytesReturned, IntPtr lpOverlapped);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool CloseHandle(IntPtr hObject);

    static bool TryQueryProp(IntPtr hDev, uint propertyId, NvmeSmartInfo info) {
        byte[] buf = new byte[8 + 40 + 512];
        BitConverter.GetBytes(propertyId).CopyTo(buf, 0); // 50=DeviceProtocolSpecific, 49=AdapterProtocolSpecific
        BitConverter.GetBytes((uint)0).CopyTo(buf, 4);    // PropertyStandardQuery
        BitConverter.GetBytes((uint)3).CopyTo(buf, 8);    // ProtocolTypeNvme
        BitConverter.GetBytes((uint)2).CopyTo(buf, 12);   // NVMeDataTypeLogPage
        BitConverter.GetBytes((uint)2).CopyTo(buf, 16);   // Log Page 0x02 (SMART / Health)
        BitConverter.GetBytes((uint)0).CopyTo(buf, 20);   // SubValue
        BitConverter.GetBytes((uint)40).CopyTo(buf, 24);  // ProtocolDataOffset
        BitConverter.GetBytes((uint)512).CopyTo(buf, 28); // ProtocolDataLength

        uint returned = 0;
        bool ok = DeviceIoControl(hDev, IOCTL_STORAGE_QUERY_PROPERTY, buf, (uint)buf.Length, buf, (uint)buf.Length, out returned, IntPtr.Zero);
        if (!ok || returned < 48 + 192) return false;

        int dataLen = BitConverter.ToInt32(buf, 28);
        int dataOff = 8 + BitConverter.ToInt32(buf, 24);
        if (dataLen < 192 || dataOff < 48 || dataOff + 192 > buf.Length) return false;

        info.CriticalWarning         = buf[dataOff + 0];
        int tempK                    = BitConverter.ToUInt16(buf, dataOff + 1);
        info.TempC                   = (tempK > 200 && tempK < 450) ? (tempK - 273) : 0;
        info.AvailableSpare          = buf[dataOff + 3];
        info.AvailableSpareThreshold = buf[dataOff + 4];
        info.PercentageUsed          = buf[dataOff + 5];
        ulong dataUnitsWritten       = BitConverter.ToUInt64(buf, dataOff + 48);
        info.TbwWritten              = Math.Round((dataUnitsWritten * 512000.0) / 1000000000000.0, 2);
        info.MediaErrors             = BitConverter.ToUInt64(buf, dataOff + 160);
        info.ErrorLogEntries         = BitConverter.ToUInt64(buf, dataOff + 176);
        info.Supported               = true;
        return true;
    }

    public static NvmeSmartInfo Query(int physicalDriveIndex) {
        var info = new NvmeSmartInfo();
        IntPtr hDev = IntPtr.Zero;
        try {
            string path = @"\\.\PhysicalDrive" + physicalDriveIndex;
            hDev = CreateFileW(path, GENERIC_READ | GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE, IntPtr.Zero, OPEN_EXISTING, 0, IntPtr.Zero);
            if (hDev == new IntPtr(-1) || hDev == IntPtr.Zero) {
                hDev = CreateFileW(path, 0, FILE_SHARE_READ | FILE_SHARE_WRITE, IntPtr.Zero, OPEN_EXISTING, 0, IntPtr.Zero);
            }
            if (hDev == new IntPtr(-1) || hDev == IntPtr.Zero) return info;
            if (!TryQueryProp(hDev, 50, info)) {
                TryQueryProp(hDev, 49, info);
            }
        } catch {} finally {
            if (hDev != IntPtr.Zero && hDev != new IntPtr(-1)) CloseHandle(hDev);
        }
        return info;
    }
}

public class NetPingResult {
    public bool Reachable;
    public string Target;
    public int Sent;
    public int Received;
    public int LossPct;
    public double MinMs;
    public double AvgMs;
    public double MaxMs;
    public double JitterMs;
}

public static class NetPingHelper {
    public static NetPingResult Measure(string host, int count, int timeoutMs) {
        var res = new NetPingResult { Target = host ?? "", Sent = count, LossPct = 100 };
        if (string.IsNullOrEmpty(host) || count <= 0) return res;
        var rtts = new List<double>();
        byte[] payload = new byte[32];
        for (int i = 0; i < payload.Length; i++) payload[i] = (byte)('a' + (i % 23));
        try {
            using (var pinger = new System.Net.NetworkInformation.Ping()) {
                var opts = new System.Net.NetworkInformation.PingOptions(64, false);
                for (int i = 0; i < count; i++) {
                    try {
                        var reply = pinger.Send(host, timeoutMs, payload, opts);
                        if (reply != null && reply.Status == System.Net.NetworkInformation.IPStatus.Success) {
                            rtts.Add((double)reply.RoundtripTime);
                        }
                    } catch {}
                    if (i + 1 < count) System.Threading.Thread.Sleep(25);
                }
            }
        } catch {}

        res.Received = rtts.Count;
        res.LossPct = (int)Math.Round(((count - rtts.Count) * 100.0) / count);
        if (rtts.Count > 0) {
            res.Reachable = true;
            double mn = rtts[0], mx = rtts[0], sum = 0.0;
            for (int i = 0; i < rtts.Count; i++) {
                if (rtts[i] < mn) mn = rtts[i];
                if (rtts[i] > mx) mx = rtts[i];
                sum += rtts[i];
            }
            res.MinMs = Math.Round(mn, 1);
            res.MaxMs = Math.Round(mx, 1);
            res.AvgMs = Math.Round(sum / rtts.Count, 1);
            if (rtts.Count >= 2) {
                double jSum = 0.0;
                for (int i = 1; i < rtts.Count; i++) jSum += Math.Abs(rtts[i] - rtts[i - 1]);
                res.JitterMs = Math.Round(jSum / (rtts.Count - 1), 1);
            }
        }
        return res;
    }
}

public class MinidumpSummary {
    public bool Parsed;
    public bool IsHeuristic;
    public string BugCheckHex;
    public string BugCheckParams;
    public string SuspectDrivers;
}

public static class MinidumpHelper {
    static readonly HashSet<string> CoreIgnore = new HashSet<string>(StringComparer.OrdinalIgnoreCase) {
        "ntoskrnl.exe", "ntkrnlmp.exe", "ntkrnlpa.exe", "ntoskrnl.sys", "hal.dll", "hal.sys",
        "kdcom.dll", "kdcom.sys", "bootvid.dll", "bootvid.sys", "pshed.dll", "pshed.sys",
        "tm.sys", "clfs.sys", "cng.sys", "ksecdd.sys", "ksecpkg.sys", "msrpc.sys",
        "werkernel.sys", "acpi.sys", "pci.sys", "wdf01000.sys", "wdfldr.sys",
        "mountmgr.sys", "partmgr.sys", "volmgr.sys", "volmgrx.sys", "volsnap.sys",
        "fvevol.sys", "iorate.sys", "rdyboost.sys", "mup.sys", "fwpkclnt.sys",
        "wfplwfs.sys", "netio.sys", "ndis.sys", "pdc.sys", "acpiex.sys", "mssecflt.sys",
        "fileinfo.sys", "wof.sys", "wcifs.sys", "cldflt.sys", "bindflt.sys", "storqosflt.sys",
        "clipsp.sys", "cmimcext.sys", "intelpep.sys", "amdppm.sys", "intelppm.sys",
        "wpprecorder.sys", "sleepstudyhelper.sys", "wdboot.sys", "hwpolicy.sys",
        "spaceport.sys", "ehstorclass.sys", "classpnp.sys", "cdrom.sys", "filecrypt.sys",
        "tbs.sys", "null.sys", "beep.sys"
    };

    static readonly string[] KnownDriverHints = new string[] {
        "nvlddmkm.sys", "amdkmdag.sys", "amduw23g.sys", "amdkmdap.sys", "amdfendr.sys",
        "igdkmd64.sys", "igdkmdn64.sys", "igdkmdnd64.sys", "igfxnd.sys",
        "dxgkrnl.sys", "dxgmms2.sys", "stornvme.sys", "storahci.sys", "iastorac.sys",
        "iastorvd.sys", "ntfs.sys", "fltmgr.sys", "usbxhci.sys", "tcpip.sys",
        "netwtw", "rt640x64.sys", "e2fn.sys", "e1d68x64.sys",
        "win32kfull.sys", "win32kbase.sys", "rtkv", "nahimic", "killer"
    };

    struct MdmpModuleRange {
        public ulong BaseAddr;
        public ulong EndAddr;
        public uint NameRva;
    }

    static bool IsValidSysChar(char c) {
        return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c == '-';
    }

    static byte[] ReadExactAt(FileStream fs, long offset, int count) {
        if (offset < 0 || count <= 0 || offset + count > fs.Length) return null;
        fs.Seek(offset, SeekOrigin.Begin);
        byte[] buf = new byte[count];
        int total = 0;
        while (total < count) {
            int got = fs.Read(buf, total, count - total);
            if (got <= 0) return null;
            total += got;
        }
        return buf;
    }

    static string ReadMdmpString(FileStream fs, uint rva) {
        if (rva == 0) return "";
        byte[] lenBuf = ReadExactAt(fs, (long)rva, 4);
        if (lenBuf == null) return "";
        uint byteLen = BitConverter.ToUInt32(lenBuf, 0);
        if (byteLen < 2 || byteLen > 2048 || (byteLen % 2) != 0) return "";
        byte[] strBuf = ReadExactAt(fs, (long)rva + 4L, (int)byteLen);
        if (strBuf == null) return "";
        string full = System.Text.Encoding.Unicode.GetString(strBuf).TrimEnd('\0').Trim();
        if (string.IsNullOrEmpty(full)) return "";
        int slash = full.LastIndexOf('\\');
        return (slash >= 0 && slash + 1 < full.Length) ? full.Substring(slash + 1) : full;
    }

    static string FindModuleForAddress(FileStream fs, List<MdmpModuleRange> mods, ulong addr) {
        if (addr == 0 || mods == null) return "";
        for (int i = 0; i < mods.Count; i++) {
            if (addr >= mods[i].BaseAddr && addr < mods[i].EndAddr) {
                return ReadMdmpString(fs, mods[i].NameRva);
            }
        }
        return "";
    }

    static void ParseMdmp(FileStream fs, MinidumpSummary res) {
        byte[] hdr = ReadExactAt(fs, 0, 32);
        if (hdr == null) return;
        uint streamCount = BitConverter.ToUInt32(hdr, 8);
        uint dirRva = BitConverter.ToUInt32(hdr, 12);
        if (streamCount == 0 || streamCount > 128) return;

        byte[] dirBuf = ReadExactAt(fs, (long)dirRva, (int)(streamCount * 12));
        if (dirBuf == null) return;

        res.Parsed = true;
        uint exRva = 0, exSize = 0;
        uint modRva = 0, modSize = 0;

        for (uint i = 0; i < streamCount; i++) {
            int off = (int)(i * 12);
            uint sType = BitConverter.ToUInt32(dirBuf, off);
            uint sSize = BitConverter.ToUInt32(dirBuf, off + 4);
            uint sRva  = BitConverter.ToUInt32(dirBuf, off + 8);
            if (sType == 6) { exRva = sRva; exSize = sSize; }
            else if (sType == 4) { modRva = sRva; modSize = sSize; }
        }

        ulong exAddr = 0;
        var exParams = new List<ulong>();
        if (exRva > 0 && exSize >= 40) {
            int toRead = (int)Math.Min(exSize, 168u);
            byte[] exBuf = ReadExactAt(fs, (long)exRva, toRead);
            if (exBuf != null && exBuf.Length >= 40) {
                uint exCode = BitConverter.ToUInt32(exBuf, 8);
                if (exCode != 0) res.BugCheckHex = "0x" + exCode.ToString("x8");
                exAddr = BitConverter.ToUInt64(exBuf, 24);
                uint numParams = BitConverter.ToUInt32(exBuf, 32);
                if (numParams > 15) numParams = 15;
                for (uint p = 0; p < numParams; p++) {
                    int pOff = 40 + (int)(p * 8);
                    if (pOff + 8 <= exBuf.Length) {
                        ulong pv = BitConverter.ToUInt64(exBuf, pOff);
                        if (pv > 0xFFFF000000000000UL || pv > 0x10000000UL) exParams.Add(pv);
                    }
                }
            }
        }

        var mods = new List<MdmpModuleRange>();
        if (modRva > 0 && modSize >= 4) {
            byte[] cntBuf = ReadExactAt(fs, (long)modRva, 4);
            if (cntBuf != null) {
                uint modCount = BitConverter.ToUInt32(cntBuf, 0);
                if (modCount > 2048) modCount = 2048;
                int bytesNeeded = (int)(modCount * 108);
                byte[] modBuf = ReadExactAt(fs, (long)modRva + 4L, bytesNeeded);
                if (modBuf != null) {
                    for (uint m = 0; m < modCount; m++) {
                        int mOff = (int)(m * 108);
                        ulong baseImg = BitConverter.ToUInt64(modBuf, mOff);
                        uint sizeImg  = BitConverter.ToUInt32(modBuf, mOff + 8);
                        uint nameRva  = BitConverter.ToUInt32(modBuf, mOff + 20);
                        if (baseImg != 0 && sizeImg != 0) {
                            mods.Add(new MdmpModuleRange { BaseAddr = baseImg, EndAddr = baseImg + sizeImg, NameRva = nameRva });
                        }
                    }
                }
            }
        }

        if (mods.Count > 0) {
            string exactMod = FindModuleForAddress(fs, mods, exAddr);
            if (!string.IsNullOrEmpty(exactMod) && !CoreIgnore.Contains(exactMod)) {
                res.SuspectDrivers = exactMod;
                return;
            }
            for (int p = 0; p < exParams.Count; p++) {
                string paramMod = FindModuleForAddress(fs, mods, exParams[p]);
                if (!string.IsNullOrEmpty(paramMod) && !CoreIgnore.Contains(paramMod)) {
                    res.SuspectDrivers = paramMod;
                    return;
                }
            }
            if (!string.IsNullOrEmpty(exactMod)) {
                res.SuspectDrivers = exactMod;
            }
        }
    }

    public static MinidumpSummary Inspect(string filePath) {
        var res = new MinidumpSummary { BugCheckHex = "", BugCheckParams = "", SuspectDrivers = "", IsHeuristic = false };
        try {
            using (var fs = new FileStream(filePath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite)) {
                if (fs.Length < 64) return res;
                byte[] sigBuf = ReadExactAt(fs, 0, 8);
                if (sigBuf == null) return res;
                string sig8 = System.Text.Encoding.ASCII.GetString(sigBuf, 0, 8);

                if (sig8.StartsWith("MDMP")) {
                    ParseMdmp(fs, res);
                    return res;
                }

                // Fallback for PAGEDU64 / PAGEDUMP headers
                int len = (int)Math.Min(fs.Length, 196608);
                byte[] data = ReadExactAt(fs, 0, len);
                if (data == null) return res;

                if (sig8 == "PAGEDU64" && data.Length >= 0x40) {
                    uint bc = BitConverter.ToUInt32(data, 0x38);
                    if (bc != 0) res.BugCheckHex = "0x" + bc.ToString("x8");
                    if (data.Length >= 0x60) {
                        ulong p1 = BitConverter.ToUInt64(data, 0x40);
                        ulong p2 = BitConverter.ToUInt64(data, 0x48);
                        ulong p3 = BitConverter.ToUInt64(data, 0x50);
                        ulong p4 = BitConverter.ToUInt64(data, 0x58);
                        if (p1 != 0 || p2 != 0 || p3 != 0 || p4 != 0) {
                            res.BugCheckParams = string.Format("0x{0:x}, 0x{1:x}, 0x{2:x}, 0x{3:x}", p1, p2, p3, p4);
                        }
                    }
                    res.Parsed = true;
                } else if (sig8 == "PAGEDUMP" && data.Length >= 0x28) {
                    uint bc = BitConverter.ToUInt32(data, 0x20);
                    if (bc != 0) res.BugCheckHex = "0x" + bc.ToString("x8");
                    res.Parsed = true;
                } else {
                    return res;
                }

                var hits = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
                for (int i = 4; i < data.Length - 4; i++) {
                    if (data[i] == '.' &&
                        (data[i + 1] == 's' || data[i + 1] == 'S') &&
                        (data[i + 2] == 'y' || data[i + 2] == 'Y') &&
                        (data[i + 3] == 's' || data[i + 3] == 'S')) {
                        int s = i - 1;
                        while (s >= 0 && (i - s) <= 36 && IsValidSysChar((char)data[s])) s--;
                        s++;
                        int nameLen = i - s;
                        if (nameLen >= 2 && nameLen <= 32) {
                            string drv = System.Text.Encoding.ASCII.GetString(data, s, nameLen + 4).ToLowerInvariant();
                            if (!CoreIgnore.Contains(drv)) {
                                int w = 1;
                                foreach (string hp in KnownDriverHints) { if (drv.Contains(hp)) { w = 2; break; } }
                                if (hits.ContainsKey(drv)) hits[drv] += w; else hits[drv] = w;
                            }
                        }
                    }
                }
                for (int i = 8; i < data.Length - 8; i += 2) {
                    if (data[i] == '.' && data[i + 1] == 0 &&
                        (data[i + 2] == 's' || data[i + 2] == 'S') && data[i + 3] == 0 &&
                        (data[i + 4] == 'y' || data[i + 4] == 'Y') && data[i + 5] == 0 &&
                        (data[i + 6] == 's' || data[i + 6] == 'S') && data[i + 7] == 0) {
                        int s = i - 2;
                        while (s >= 0 && ((i - s) / 2) <= 36 && data[s + 1] == 0 && IsValidSysChar((char)data[s])) s -= 2;
                        s += 2;
                        int charLen = (i - s) / 2;
                        if (charLen >= 2 && charLen <= 32) {
                            string drv = System.Text.Encoding.Unicode.GetString(data, s, (charLen + 4) * 2).ToLowerInvariant();
                            if (!CoreIgnore.Contains(drv)) {
                                int w = 1;
                                foreach (string hp in KnownDriverHints) { if (drv.Contains(hp)) { w = 2; break; } }
                                if (hits.ContainsKey(drv)) hits[drv] += w; else hits[drv] = w;
                            }
                        }
                    }
                }
                if (hits.Count > 0) {
                    var sorted = new List<KeyValuePair<string, int>>(hits);
                    sorted.Sort((a, b) => b.Value.CompareTo(a.Value));
                    var topNames = new List<string>();
                    for (int k = 0; k < Math.Min(2, sorted.Count); k++) topNames.Add(sorted[k].Key);
                    res.SuspectDrivers = string.Join(", ", topNames.ToArray());
                    res.IsHeuristic = true;
                }
            }
        } catch {}
        return res;
    }
}

public class AiTelemetryInput {
    public bool IsTweaked;
    public int TweakCount;
    public bool HibernationOff;
    public bool TelemetryOff;
    public bool TestSigningOn;
    public bool IsLaptop;
    public int SsdWearPct;
    public bool SsdRawSmartAvailable;
    public bool SsdBenchRan;
    public int SsdTempC;
    public bool SsdSmartFail;
    public int SsdUncorrectedErrs;
    public int SsdReadErrorsTotal;
    public int SsdWriteErrorsTotal;
    public int SsdPowerOnHoursMax;
    public double SsdFreeC_GB;
    public double SsdTotalC_GB;
    public int SsdFreeC_Pct;
    public double SsdSeqReadMBs;
    public double SsdSeqWriteMBs;
    public double Ssd4kIops;
    public string SsdSummaryList;
    public bool SsdDirtyBit;
    public int SsdIoFresh48;
    public int SsdIoTotal14;
    public bool SsdSpeedDegraded;
    public bool SsdVerifyFail;
    public bool SsdTrimOff;
    public bool Ssd4kMisaligned;
    public bool SsdLowSpace;
    public uint SataReallocated;
    public uint SataPending;
    public uint SataUncorrectable;
    public uint SataUdmaCrc;
    public string CpuName;
    public int CpuCores;
    public int CpuThreads;
    public int CpuTempC;
    public int CpuThrottle14;
    public int Kp86Count14;
    public int Kp86Fresh48;
    public int WheaUncorrectable;
    public int WheaCorr14;
    public int WheaCorrFresh48;
    public int WheaId17Count;
    public string GpuName;
    public bool HasDiscreteGpu;
    public int GpuErrCode;
    public int GpuTempC;
    public int GpuTdr14;
    public int GpuErrFresh48;
    public bool GpuTdrDisabled;
    public bool GpuPciBottleneck;
    public int GpuPciCurWidth;
    public int GpuPciMaxWidth;
    public int GpuPciCurGen;
    public int GpuPciMaxGen;
    public bool MonitorReset60;
    public bool MonitorMixedHz;
    public int MonitorCount;
    public int PrimaryMonitorHz;
    public int PrimaryMonitorMaxHz;
    public int MaxMonitorHz;
    public int RamUsedPct;
    public double RamTotalGB;
    public double RamPhysicalGB;
    public double RamReservedGB;
    public bool RamReservedWarn;
    public int RamSticksCount;
    public int RamSlotsTotal;
    public string RamDdrType;
    public int RamSpeedMHz;
    public int PageFileAllocMB;
    public int PageFilePeakMB;
    public int RamDiagErrs;
    public int NonPagedPoolMB;
    public long TotalHandles;
    public int MaxProcHandles;
    public int MaxProcGdi;
    public string TopHandleProc;
    public string TopGdiProc;
    public int OomCount14;
    public int OomFresh48;
    public bool PageFileAutoManaged;
    public bool XmpWarn;
    public int AppCrashTotal14;
    public int AppCrashFresh48;
    public int AppCrashUniqueApps;
    public bool SysCrashFresh;
    public string TopCrashApp;
    public int TopCrashCount;
    public string TopCrashList;
    public string TopFaultDll;
    public string FaultGpuDlls;
    public string FaultOverlayDlls;
    public string FaultAudioDlls;
    public double BatteryHealthPct;
    public int BatteryCycles;
    public string ActivePlanName;
    public bool FastStartupOn;
    public int UptimeDays;
    public bool PowerSaverOn;
    public bool TpmOn;
    public bool SecureBootOn;
    public bool RebarOn;
    public int TimeSvcErrs;
    public int BsodCount14;
    public int BsodFresh48;
    public string LastBsodHex;
    public int Kp41Count14;
    public int Kp41Fresh48;
    public int Kp41PowerLoss14;
    public int Kp41PowerLoss48;
    public int Kp41ButtonReset14;
    public int Kp41ButtonResetS0;
    public int LiveKernelTotal14;
    public int LiveKernelWatchdog14;
    public string LiveKernelSummary;
    public bool CmosDead;
    public bool CmosWarn;
    public int PnpBadCount;
    public bool NetLinkCapped100;
    public bool NetIsWifi;
    public string NetLinkSpeedStr;
    public int NetPingMs;
    public int NetLossPct;
    public double NetJitterMs;
    public int NetGwPingMs;
    public int NetGwLossPct;
    public double NetGwJitterMs;
    public bool NetTcpAutoTuneDisabled;
    public bool NetWifiPowerThrottled;
    public double NetWifiSpeedMbps;
    public int DnsMs;
    public bool HvciOn;
    public bool DefenderOn;
    public bool OtherAvPresent;
    public bool WuDisabled;
    public bool WmiBroken;
    public bool PerfBroken;
    public int VssErr14;
    public int VssFresh48;
    public int RestorePointsCount;
    public bool PendingReboot;
    public int PendingFileRenameCount;
    public bool WinSxSNeedsClean;
    public bool WinSxSAnalyzed;
    public double WinSxSTempMB;
    public string WinSxSActualStr;
    public bool DismCorrupt;
    public bool SfcModified;
    public bool DeepRan;
    public int StandardCritCount;
    public int StandardWarnCount;
    public bool CpuHasMbec;
    public bool CmosTzConflict;
    public int OverlayCount;
    public string OverlayList;
    public double DpcPct;
    public double InterruptPct;
    public bool BitLockerSoftOn;
    public bool BootPartLowSpace;
    public bool NetDiscardHigh;
    public bool NvmeCritWarn;
    public ulong NvmeMediaErrors;
    public bool GpuBasicDisplay;
    public bool WuGpuDriverReplaced;
    public string WuGpuDriverDate;
    public bool IgpuManuallyDisabled;
    public bool MpoDisabled;

    public AiTelemetryInput() {
        SsdWearPct = -1;
        BatteryHealthPct = -1;
        BatteryCycles = -1;
        RestorePointsCount = -1;
        NetPingMs = -1;
        NetGwPingMs = -1;
        SsdSummaryList = "";
        CpuName = "";
        GpuName = "";
        RamDdrType = "";
        TopHandleProc = "";
        TopGdiProc = "";
        TopCrashApp = "";
        TopCrashList = "";
        TopFaultDll = "";
        FaultGpuDlls = "";
        FaultOverlayDlls = "";
        FaultAudioDlls = "";
        ActivePlanName = "";
        LastBsodHex = "";
        LiveKernelSummary = "";
        NetLinkSpeedStr = "";
        WinSxSActualStr = "";
        OverlayList = "";
        WuGpuDriverDate = "";
    }
}

public class AiVerdictResult {
    public int HealthScore;
    public int SeverityLevel;
    public string Tag;
    public string PersonaName;
    public string PersonaDetail;
    public int GamingScore;
    public string GamingTag;
    public string GamingSummary;
    public int AuditCoveragePct;
    public string AuditCoverageLine;
    public string Essence;
    public string NeedActionTitle;
    public string ActionPlan;
    public int RiskHardware;
    public int RiskData;
    public int RiskStability;
    public int RiskPerformance;
    public int RiskOs;
    public string[] RootCauses;
    public string[] Phase1Fixes;
    public string[] Phase2Fixes;
    public string[] Phase3Fixes;
    public string[] Phase4Fixes;
    public string[] CriticalFixes;
    public string[] OptimizationFixes;
    public string[] NoiseFilter;
    public string[] ForecastLines;
    public string UiFullReport;
    public string[] LogLines;
}

public static class LocFormatter {
    public static string Format(string template, object[] args) {
        if (string.IsNullOrEmpty(template)) return "";
        if (args == null || args.Length == 0) return template;
        object[] clean = new object[args.Length];
        for (int i = 0; i < args.Length; i++) {
            clean[i] = (args[i] == null) ? "" : args[i].ToString();
        }
        return string.Format(System.Globalization.CultureInfo.CurrentCulture, template, clean);
    }
}

public static class HealthAiEngine {
    static double Clamp01(double v) {
        if (v < 0.0) return 0.0;
        if (v > 1.0) return 1.0;
        return v;
    }

    static double Sigmoid(double x) {
        if (x > 12.0) return 0.99999;
        if (x < -12.0) return 0.00001;
        return 1.0 / (1.0 + Math.Exp(-x));
    }

    static double TanhAct(double x) {
        return Math.Tanh(x);
    }

    static string L(bool en, string ru, string enText) {
        return en ? enText : ru;
    }

    static bool ContainsAnyCI(string text, string[] tokens) {
        if (string.IsNullOrEmpty(text)) return false;
        string lo = text.ToLowerInvariant();
        foreach (string t in tokens) {
            if (lo.Contains(t.ToLowerInvariant())) return true;
        }
        return false;
    }

    static void AddUnique(List<string> list, string item) {
        if (!string.IsNullOrEmpty(item) && !list.Contains(item)) list.Add(item);
    }

    static string MatchVendorBloat(string procName, bool en, out string svcPattern, out bool isGpuUtil) {
        svcPattern = "";
        isGpuUtil = false;
        if (string.IsNullOrEmpty(procName)) return "";
        string lo = procName.ToLowerInvariant();
        if (lo.Contains("amdrsserv") || lo.Contains("radeonsoftware") || lo.Contains("amdow")) { isGpuUtil = true; svcPattern = ""; return "AMD Software: Adrenalin Edition"; }
        if (lo.Contains("arccontrol") || lo.Contains("igcc") || lo.Contains("intelgraphicssoftware")) { isGpuUtil = true; svcPattern = ""; return "Intel Graphics / Arc Control"; }
        if (lo.Contains("dsaservice")) { isGpuUtil = true; svcPattern = "*DSAService*"; return "Intel Driver & Support Assistant"; }
        if (lo.Contains("killer")) { svcPattern = "'Killer Network Service','Killer Analytics Service','KillerProviderDataHelperService','KNDBWM'"; return "Intel/Rivet Killer Network Suite"; }
        if (lo.Contains("nahimic") || lo.Contains("a-volute")) { svcPattern = "*Nahimic*"; return "Nahimic Audio APO"; }
        if (lo.Contains("armoury") || lo.Contains("asus") || lo.Contains("lightingservice")) { svcPattern = "*Armoury*,*Asus*"; return "ASUS Armoury Crate / Aura"; }
        if (lo.Contains("razer") || lo.Contains("synapse")) { svcPattern = "*Razer*"; return "Razer Synapse"; }
        if (lo.Contains("msi") || lo.Contains("dragoncenter") || lo.Contains("mysticlight")) { svcPattern = "*MSI*"; return "MSI Center / Dragon Center"; }
        if (lo.Contains("lghub") || lo.Contains("logi_")) { svcPattern = "*LGHUB*"; return "Logitech G HUB"; }
        if (lo.Contains("icue") || lo.Contains("corsair")) { svcPattern = "*Corsair*"; return "Corsair iCUE"; }
        if (lo.Contains("aorus") || lo.Contains("gigabyte") || lo.Contains("gcc")) { svcPattern = "*GIGABYTE*,*AORUS*"; return "Gigabyte Control Center"; }
        if (lo.Contains("omen") || lo.Contains("hpaudio") || lo.Contains("hpapp")) { svcPattern = "*Omen*,*HP*"; return "HP Omen Gaming Hub"; }
        if (lo.Contains("vantage") || lo.Contains("imcontroller")) { svcPattern = "*Lenovo*"; return "Lenovo Vantage"; }
        if (lo.Contains("alienware") || lo.Contains("awcc") || lo.Contains("supportassist")) { svcPattern = "*AWCC*,*SupportAssist*"; return "Dell/Alienware Bloatware"; }
        if (lo.Contains("waves") || lo.Contains("rtkaud")) { svcPattern = "*Waves*"; return L(en, "Вендорская аудио-утилита", "OEM Audio Utility"); }
        return "";
    }

    public static AiVerdictResult Analyze(AiTelemetryInput d) {
        return Analyze(d, "RU");
    }

    public static AiVerdictResult Analyze(AiTelemetryInput d, string lang) {
        bool en = (lang != null && lang.Equals("EN", StringComparison.OrdinalIgnoreCase));
        var r = new AiVerdictResult();
        if (d == null) d = new AiTelemetryInput();

        // =====================================================================
        // 0. AUDIT COVERAGE / CONFIDENCE INDEX
        // =====================================================================
        int covPct = 60;
        var skippedList = new List<string>();
        bool hasBench = (d.SsdBenchRan || d.SsdSeqReadMBs > 0.0);
        bool hasSmart = (d.SsdWearPct >= 0 || d.SsdRawSmartAvailable);
        if (d.DeepRan) covPct += 22;
        else skippedList.Add(L(en, "DISM/SFC/WinSxS", "DISM/SFC/WinSxS"));
        if (hasBench) covPct += 10;
        else skippedList.Add(L(en, "тест SSD", "SSD benchmark"));
        if (hasSmart) covPct += 8;
        else skippedList.Add(L(en, "SMART/износ диска", "disk SMART/wear"));
        r.AuditCoveragePct = covPct;
        if (skippedList.Count == 0) {
            r.AuditCoverageLine = L(en, "Полнота аудита: 100% — выполнены все 12 модулей, тест SSD и чтение SMART.", "Audit Coverage: 100% — all 12 modules, SSD bench & SMART completed.");
        } else {
            r.AuditCoverageLine = L(en,
                "Полнота аудита: " + covPct + "% — пропущены/недоступны: " + string.Join(", ", skippedList.ToArray()),
                "Audit Coverage: " + covPct + "% — skipped/unavailable: " + string.Join(", ", skippedList.ToArray()));
        }

        // =====================================================================
        // 1. HARDWARE PERSONA AUTO-PROFILER & SIGNAL CLASSIFICATION
        // =====================================================================
        string cpuLo = (d.CpuName != null) ? d.CpuName.ToLowerInvariant() : "";
        string gpuLo = (d.GpuName != null) ? d.GpuName.ToLowerInvariant() : "";
        bool cpuIsLaptopGaming = (cpuLo.Contains("hx") || cpuLo.Contains("hk") || cpuLo.Contains("hs") ||
                                  (cpuLo.Contains("-1") && cpuLo.Contains("h")) ||
                                  (cpuLo.Contains("ryzen") && cpuLo.Contains("h")));
        bool cpuIsDesktopGaming = (cpuLo.Contains("x3d") || cpuLo.Contains("kf") || cpuLo.Contains("ks") ||
                                   cpuLo.Contains("00k") || cpuLo.Contains("50x") || cpuLo.Contains("00x"));
        bool cpuIsWorkstation   = (d.CpuCores >= 14 || d.RamTotalGB >= 64.0 ||
                                   cpuLo.Contains("xeon") || cpuLo.Contains("threadripper") ||
                                   gpuLo.Contains("quadro") || gpuLo.Contains("rtx a") || gpuLo.Contains("radeon pro"));

        int cpuHotWarn = 88, cpuHotCrit = 95, gpuHotWarn = 84, gpuHotCrit = 91;

        if (d.IsLaptop) {
            if (d.HasDiscreteGpu || d.MaxMonitorHz >= 120 || cpuIsLaptopGaming) {
                r.PersonaName = L(en, "Игровой ноутбук", "Gaming Laptop");
                r.PersonaDetail = L(en, "Повышенный теплопакет CPU/GPU, мобильная шина PCIe, контроль АКБ и RTC.", "Elevated CPU/GPU thermal envelope, mobile PCIe routing, battery & RTC monitoring.");
                cpuHotWarn = 94; cpuHotCrit = 100; gpuHotWarn = 87; gpuHotCrit = 93;
            } else {
                r.PersonaName = L(en, "Офисный ноутбук", "Office Laptop");
                r.PersonaDetail = L(en, "Приоритет автономности, тихой работы, здоровья АКБ и стабильности ОС.", "Prioritizes battery longevity, quiet thermals, and OS reliability.");
                cpuHotWarn = 90; cpuHotCrit = 97; gpuHotWarn = 84; gpuHotCrit = 90;
            }
        } else {
            if (cpuIsWorkstation) {
                r.PersonaName = L(en, "Рабочая станция", "Workstation");
                r.PersonaDetail = L(en, "Высокая нагрузка на ОЗУ/SSD, строгий контроль ECC, WMI и стабильности ядра.", "Heavy RAM/SSD workload profile; strict ECC, WMI, and kernel stability checks.");
                cpuHotWarn = 88; cpuHotCrit = 95; gpuHotWarn = 84; gpuHotCrit = 90;
            } else if (d.HasDiscreteGpu || d.MaxMonitorHz >= 120 || cpuIsDesktopGaming) {
                r.PersonaName = L(en, "Игровой ПК", "Gaming Desktop");
                r.PersonaDetail = L(en, "Строгий контроль XMP, PCIe x16, герцовки экрана, ReBAR и задержек DPC/сети.", "Strict audit of XMP/EXPO, PCIe x16 lanes, display Hz, ReBAR, DPC & network latency.");
                cpuHotWarn = 86; cpuHotCrit = 94; gpuHotWarn = 83; gpuHotCrit = 90;
            } else {
                r.PersonaName = L(en, "Домашний / Офисный ПК", "Home / Office Desktop");
                r.PersonaDetail = L(en, "Баланс надежности накопителя, тихой работы и целостности Windows.", "Balanced focus on storage health, quiet operation, and Windows integrity.");
                cpuHotWarn = 85; cpuHotCrit = 93; gpuHotWarn = 82; gpuHotCrit = 89;
            }
        }

        bool laptopRtcBenign = (d.IsLaptop && !d.CmosDead && d.CmosWarn && d.BatteryHealthPct >= 0 && d.TimeSvcErrs == 0);
        bool effCmosWarn = (!laptopRtcBenign && d.CmosWarn);

        string bsodNorm = (d.LastBsodHex != null) ? d.LastBsodHex.ToLowerInvariant() : "";
        bool bsodIsMem  = ContainsAnyCI(bsodNorm, new string[] { "001a", "0050", "004e", "0139", "000a", "00c2", "00c5" });
        bool bsodIsDisk = ContainsAnyCI(bsodNorm, new string[] { "007a", "0077", "00ed", "0154", "00f4" });
        bool bsodIsCpu  = ContainsAnyCI(bsodNorm, new string[] { "0124", "0101" });
        bool bsodIsGpu  = ContainsAnyCI(bsodNorm, new string[] { "0116", "0119" });

        bool vssIsBenign = (d.RestorePointsCount == 0 && !d.WmiBroken && d.SsdIoTotal14 == 0 && !d.SsdDirtyBit && !d.SsdSmartFail);
        int effVss14 = vssIsBenign ? 0 : d.VssErr14;
        int effVss48 = vssIsBenign ? 0 : d.VssFresh48;

        string vendorSvcPattern = "";
        bool isGpuShellUtil = false;
        string vendorSuiteName = MatchVendorBloat(d.TopCrashApp, en, out vendorSvcPattern, out isGpuShellUtil);
        bool isGpuShellCrash = (isGpuShellUtil && d.AppCrashTotal14 > 0);
        bool isGpuUtilBenignCrash = (isGpuShellCrash && d.GpuTdr14 == 0 && d.GpuErrFresh48 == 0 && d.BsodCount14 == 0 && !d.WuGpuDriverReplaced);
        bool isVendorBloatCrash = (!string.IsNullOrEmpty(vendorSuiteName) && !isGpuShellUtil && !d.SysCrashFresh && d.PnpBadCount == 0 && d.NetGwLossPct == 0 && d.BsodCount14 == 0);
        bool isIntelArcNoRebar = (d.HasDiscreteGpu && gpuLo.Contains("arc") && !d.RebarOn);
        bool wuGpuCausedTrouble = (d.WuGpuDriverReplaced && (d.GpuTdr14 > 0 || d.GpuErrFresh48 > 0 || d.LiveKernelWatchdog14 > 0 || isGpuShellCrash || !string.IsNullOrEmpty(d.FaultGpuDlls)));

        // Per-disk SMART/SATA/NVMe isolation
        bool anyDiskMediaCrit = false;
        bool anyDiskReallocWarn = false;
        bool anyDiskCableWarn = false;
        bool anyDiskCableMinor = false;
        var diskReallocWarnNames = new List<string>();
        var diskCableWarnNames = new List<string>();
        var diskCableMinorNames = new List<string>();
        var diskMediaCritNames = new List<string>();

        if (!string.IsNullOrEmpty(d.SsdSummaryList)) {
            string[] diskRows = d.SsdSummaryList.Split(new char[] { ';' }, StringSplitOptions.RemoveEmptyEntries);
            foreach (string dr in diskRows) {
                string[] f = dr.Split('|');
                if (f.Length < 12) continue;
                string dName = f[0];
                int dUnc = 0; int.TryParse(f[5], out dUnc);
                bool dHealthBad = (f[6] == "1");
                bool dNvmeFail  = (f[7] == "1");
                uint dRealloc = 0; uint.TryParse(f[8], out dRealloc);
                uint dPending = 0; uint.TryParse(f[9], out dPending);
                uint dSataUnc = 0; uint.TryParse(f[10], out dSataUnc);
                uint dCrc     = 0; uint.TryParse(f[11], out dCrc);

                bool thisMediaCrit = (dUnc > 0 || dHealthBad || dNvmeFail || dPending > 0 || dSataUnc > 0 ||
                                      dRealloc >= 10 || (dRealloc > 0 && (d.SsdIoTotal14 > 0 || d.SsdDirtyBit)));
                bool thisReallocWarn = (!thisMediaCrit && dRealloc >= 1 && dRealloc <= 9);
                bool thisCableWarn   = (!thisMediaCrit && (dCrc >= 3 || (dCrc > 0 && d.SsdIoTotal14 > 0)));
                bool thisCableMinor  = (!thisMediaCrit && dCrc >= 1 && dCrc <= 2 && d.SsdIoTotal14 == 0);

                if (thisMediaCrit) { anyDiskMediaCrit = true; diskMediaCritNames.Add(dName); }
                if (thisReallocWarn) { anyDiskReallocWarn = true; diskReallocWarnNames.Add(dName + " (05=" + dRealloc + ")"); }
                if (thisCableWarn) { anyDiskCableWarn = true; diskCableWarnNames.Add(dName + " (C7=" + dCrc + ")"); }
                if (thisCableMinor) { anyDiskCableMinor = true; diskCableMinorNames.Add(dName + " (C7=" + dCrc + ")"); }
            }
        } else {
            bool fbSataCrit = (d.SataPending > 0 || d.SataUncorrectable > 0 || d.SataReallocated >= 10 || (d.SataReallocated > 0 && (d.SsdIoTotal14 > 0 || d.SsdDirtyBit)));
            anyDiskMediaCrit   = (d.SsdUncorrectedErrs > 0 || fbSataCrit);
            anyDiskReallocWarn = (!fbSataCrit && d.SataReallocated >= 1 && d.SataReallocated <= 9);
            anyDiskCableWarn   = (!fbSataCrit && (d.SataUdmaCrc >= 3 || (d.SataUdmaCrc > 0 && d.SsdIoTotal14 > 0)));
            anyDiskCableMinor  = (!fbSataCrit && d.SataUdmaCrc >= 1 && d.SataUdmaCrc <= 2 && d.SsdIoTotal14 == 0);
        }

        bool ssdMediaFail = (d.SsdSmartFail || d.NvmeCritWarn || d.NvmeMediaErrors > 0 || d.SsdVerifyFail || anyDiskMediaCrit);
        bool sataCableCascade = anyDiskCableWarn;

        bool eccOnlyReads = (d.SsdReadErrorsTotal > 0 && !ssdMediaFail && !d.SsdDirtyBit && d.SsdIoTotal14 == 0);
        bool hasRealThermal = (d.Kp86Count14 > 0 || d.CpuThrottle14 >= 10 || d.CpuTempC >= cpuHotWarn || d.GpuTempC >= gpuHotWarn || d.SsdTempC >= 68);
        bool hasCritThermal = (d.Kp86Count14 > 0 || d.CpuTempC >= cpuHotCrit || d.GpuTempC >= gpuHotCrit || d.SsdTempC >= 72);

        // Cascading forensic flags (Part 3.2)
        bool ramInstabilityCore = (d.RamDiagErrs > 0 || (bsodIsMem && d.BsodCount14 > 0));
        bool ramCorruptionCascade = (ramInstabilityCore && (d.AppCrashUniqueApps >= 2 || d.AppCrashTotal14 >= 3) && (d.SsdDirtyBit || d.DismCorrupt || (d.SfcModified && !d.IsTweaked)));
        bool dirtyUptimeCascade = (d.FastStartupOn && d.UptimeDays >= 7 && (d.PendingReboot || d.NonPagedPoolMB >= 1200 || d.AppCrashFresh48 > 0));
        bool hasGpuDllCrashes = !string.IsNullOrEmpty(d.FaultGpuDlls);
        bool gpuTdrLockupCascade = (d.GpuTdrDisabled && (hasGpuDllCrashes || d.LiveKernelWatchdog14 > 0 || d.Kp41ButtonReset14 > 0));
        bool thermalTripCascade = (d.Kp41PowerLoss14 > 0 && d.Kp86Count14 > 0);
        bool bitlocker4kCascade = (d.BitLockerSoftOn && hasBench && d.Ssd4kIops > 0 && d.Ssd4kIops < 4500.0);
        int gwGoodMs = d.NetIsWifi ? 15 : 5;
        bool ispOrVpnNetCascade = (d.NetGwPingMs >= 0 && d.NetGwPingMs <= gwGoodMs && d.NetGwLossPct == 0 && (d.NetLossPct >= 5 || d.NetPingMs >= 75));
        bool localLanLoss = (d.NetGwPingMs >= 0 && d.NetGwLossPct > 0);
        bool effPcNetLoss = localLanLoss || (d.NetLossPct >= 5 && d.NetGwPingMs < 0);
        bool pfIsHealthyNowGlobal = (d.PageFileAutoManaged || d.PageFileAllocMB >= 8192 || (d.PageFileAllocMB > 0 && d.RamTotalGB > 24.0));
        bool oldOomHealthyPfGlobal = (d.OomCount14 > 0 && d.OomFresh48 == 0 && pfIsHealthyNowGlobal);
        bool winSxSActionable = (d.WinSxSNeedsClean || (!d.WinSxSAnalyzed && d.WinSxSTempMB >= 2048.0));

        bool hasKernelLeak = (d.NonPagedPoolMB >= 1536 || d.TotalHandles >= 180000 || d.MaxProcHandles >= 15000 || d.MaxProcGdi >= 4000);
        bool purePowerLossActive = (d.Kp41PowerLoss14 > 0 && !thermalTripCascade);

        bool hasRealHwSignal = (
            ssdMediaFail || anyDiskReallocWarn || d.SsdWearPct >= 80 || d.SsdTempC >= 68 ||
            d.WheaUncorrectable > 0 || d.WheaCorr14 > 0 || hasRealThermal ||
            d.GpuErrCode != 0 || d.GpuTdr14 > 0 || d.GpuErrFresh48 > 0 || d.LiveKernelWatchdog14 > 0 ||
            d.RamDiagErrs > 0 || d.RamReservedWarn || d.BsodCount14 > 0 || d.Kp41PowerLoss14 > 0 || d.CmosDead ||
            (d.BatteryHealthPct >= 0 && d.BatteryHealthPct < 60)
        );
        bool hasRealDataSignal = (
            ssdMediaFail || anyDiskReallocWarn || d.SsdDirtyBit || (d.SsdIoTotal14 > 0 && !sataCableCascade) ||
            d.SsdWearPct >= 85 || d.RamDiagErrs > 0 || ramCorruptionCascade || (bsodIsDisk && d.BsodCount14 > 0)
        );

        // =====================================================================
        // 2. SYNCHRONIZED MLP NEURAL NETWORK (24 inputs -> 12 hidden -> 5 risks)
        // =====================================================================
        double[] x = new double[24];
        x[0]  = ssdMediaFail ? 1.0 : Clamp01((d.SsdWearPct >= 70 ? (d.SsdWearPct - 55.0) / 45.0 : 0.0) * 0.85 + (anyDiskReallocWarn ? 0.30 : 0.0));
        x[1]  = Clamp01((d.SsdDirtyBit ? 0.82 : 0.0) + Clamp01(d.SsdIoFresh48 / 3.0) * (sataCableCascade ? 0.35 : 0.55) + Clamp01(d.SsdIoTotal14 / 8.0) * 0.25);
        x[2]  = Clamp01((d.SsdSpeedDegraded ? 0.55 : 0.0) + (d.SsdTrimOff ? 0.35 : 0.0) + (d.Ssd4kMisaligned ? 0.25 : 0.0) + (d.SsdLowSpace ? 0.25 : 0.0) + (d.BootPartLowSpace ? 0.30 : 0.0) + (bitlocker4kCascade ? 0.18 : 0.0));
        x[3]  = Clamp01((d.WheaUncorrectable > 0 ? 1.0 : 0.0) + Clamp01(d.WheaCorrFresh48 / 6.0) * 0.65 + Clamp01(d.WheaId17Count / 40.0) * 0.55);
        // Thermal input x[4] prioritizes real throttling events (CpuThrottle14) and emergency thermal trips (Kp86Count14)
        x[4]  = Clamp01((d.Kp86Count14 > 0 ? 0.95 : 0.0) + Clamp01(d.CpuThrottle14 / 10.0) * 0.65 + (d.CpuTempC >= cpuHotWarn ? (d.CpuTempC - (cpuHotWarn - 6.0)) / 24.0 * 0.55 : 0.0) + (d.GpuTempC >= gpuHotWarn ? (d.GpuTempC - (gpuHotWarn - 5.0)) / 20.0 * 0.55 : 0.0) + (d.SsdTempC >= 64 ? (d.SsdTempC - 58.0) / 18.0 * 0.50 : 0.0));
        x[5]  = Clamp01((d.GpuErrCode != 0 ? 1.0 : 0.0) + (d.GpuBasicDisplay ? 0.85 : 0.0) + (d.GpuTdrDisabled ? 0.45 : 0.0) + (gpuTdrLockupCascade ? 0.50 : 0.0) + (wuGpuCausedTrouble ? 0.40 : 0.0) + Clamp01(d.GpuErrFresh48 / 3.0) * 0.70 + Clamp01(d.GpuTdr14 / 6.0) * 0.45 + Clamp01(d.LiveKernelWatchdog14 / 3.0) * 0.45);
        x[6]  = Clamp01((d.GpuPciBottleneck ? 0.65 : 0.0) + (isIntelArcNoRebar ? 0.75 : 0.0) + (d.MonitorReset60 ? 0.55 : 0.0) + (d.MonitorMixedHz ? 0.15 : 0.0) + (d.XmpWarn ? 0.35 : 0.0) + ((d.RamSticksCount == 1 && d.RamSlotsTotal >= 2) ? 0.45 : 0.0));
        x[7]  = Clamp01((d.RamDiagErrs > 0 ? 1.0 : 0.0) + ((bsodIsMem && d.BsodCount14 > 0) ? 0.75 : 0.0) + (d.RamReservedWarn ? 0.55 : 0.0) + (ramCorruptionCascade ? 0.40 : 0.0));
        x[8]  = Clamp01((d.NonPagedPoolMB >= 1200 ? (d.NonPagedPoolMB - 1000.0) / 1500.0 : 0.0) + (d.TotalHandles >= 160000 ? (d.TotalHandles - 140000.0) / 160000.0 : 0.0) + (d.MaxProcHandles >= 15000 ? Clamp01((d.MaxProcHandles - 12000.0) / 18000.0) * 0.60 : 0.0) + (d.MaxProcGdi >= 3500 ? (d.MaxProcGdi - 3000.0) / 5000.0 : 0.0) + (oldOomHealthyPfGlobal ? 0.0 : Clamp01(d.OomCount14 / 6.0) * 0.42));
        x[9]  = Clamp01((d.SysCrashFresh ? 0.75 : 0.0) + Clamp01(d.AppCrashFresh48 / (isVendorBloatCrash ? 14.0 : 9.0)) * 0.42 + Clamp01(d.AppCrashTotal14 / 28.0) * 0.22 + (d.OverlayCount >= 2 ? 0.20 : 0.0) + (hasGpuDllCrashes ? 0.28 : 0.0));
        x[10] = Clamp01((d.BsodFresh48 > 0 ? 0.85 : 0.0) + Clamp01(d.BsodCount14 / 3.0) * 0.55);
        x[11] = purePowerLossActive ? Clamp01(Clamp01(d.Kp41PowerLoss48 / 2.0) * 0.80 + Clamp01(d.Kp41PowerLoss14 / 3.0) * 0.55) : 0.0;
        x[12] = (d.CmosDead ? 0.85 : (effCmosWarn ? 0.30 : 0.0));
        x[13] = (d.BatteryHealthPct >= 0 && d.BatteryHealthPct < 65) ? Clamp01((68.0 - d.BatteryHealthPct) / 38.0) : 0.0;
        x[14] = Clamp01((d.UptimeDays >= 7 ? (d.UptimeDays - 5.0) / 20.0 : 0.0) + (d.PendingReboot ? 0.30 : 0.0) + (dirtyUptimeCascade ? 0.25 : 0.0));
        x[15] = Clamp01((d.PnpBadCount > 0 ? 0.45 : 0.0) + (d.NetLinkCapped100 ? 0.45 : 0.0) + (d.NetWifiPowerThrottled ? 0.32 : 0.0) + (d.DnsMs >= 150 ? 0.25 : 0.0) + (effPcNetLoss ? 0.50 : 0.0) + (d.NetDiscardHigh ? 0.35 : 0.0) + (d.NetTcpAutoTuneDisabled ? 0.35 : 0.0) + (d.PowerSaverOn ? 0.45 : 0.0));
        x[16] = Clamp01((d.WmiBroken ? 0.90 : 0.0) + (d.PerfBroken ? 0.35 : 0.0) + Clamp01(effVss48 / 4.0) * 0.45 + Clamp01(effVss14 / 8.0) * 0.25);
        x[17] = Clamp01((d.DismCorrupt ? 0.92 : 0.0) + ((d.SfcModified && !d.IsTweaked) ? 0.45 : 0.0) + (d.WinSxSNeedsClean ? 0.20 : 0.0) + (winSxSActionable && !d.WinSxSNeedsClean ? 0.14 : 0.0) + ((d.TestSigningOn && !d.IsTweaked) ? 0.25 : 0.0));
        x[18] = Clamp01((d.DpcPct >= 8.0 ? (d.DpcPct - 5.0) / 15.0 : 0.0) + (d.InterruptPct >= 8.0 ? (d.InterruptPct - 5.0) / 15.0 : 0.0));
        x[19] = Clamp01(d.LiveKernelTotal14 / 5.0);
        x[20] = (d.IsTweaked ? 1.0 : 0.0);
        x[21] = Clamp01((d.SsdIoFresh48 + d.WheaCorrFresh48 + d.GpuErrFresh48 + d.BsodFresh48 + d.Kp41PowerLoss48 + d.Kp86Fresh48) / 5.0);
        x[22] = Clamp01((sataCableCascade ? 0.55 : 0.0) + (d.RamReservedWarn ? 0.50 : 0.0));
        x[23] = (d.Kp41ButtonReset14 >= 3) ? Clamp01(d.Kp41ButtonReset14 / 5.0) : ((d.Kp41ButtonReset14 == 2) ? 0.30 : 0.0);

        double[] h = new double[12];
        h[0]  = TanhAct(1.8 * x[0] + 1.5 * x[1] + 0.40 * x[21] + 0.45 * x[22]);
        h[1]  = TanhAct(1.7 * x[3] + 1.3 * x[10] + 1.3 * x[11] + 0.8 * x[7] + 0.9 * x[4]);
        h[2]  = TanhAct(1.6 * x[5] + 0.7 * x[3] + 0.65 * x[4] + 0.50 * x[10] + 0.55 * x[19]);
        h[3]  = TanhAct(1.7 * x[7] + 1.1 * x[10] + 0.55 * x[22]);
        h[4]  = TanhAct(1.5 * x[8] + 0.85 * x[14] + 0.90 * x[9] + 0.85 * x[23]);
        h[5]  = TanhAct(1.35 * x[2] + 1.35 * x[6] + 0.90 * x[4] + 0.85 * x[15] + 0.45 * x[8] + 0.90 * x[18]);
        h[6]  = TanhAct(1.6 * x[16] + 1.5 * x[17] + 0.50 * x[9] + 0.35 * x[14] - 0.20 * x[20]);
        h[7]  = TanhAct(1.3 * x[12] + 1.1 * x[13] + 0.85 * x[0]);
        h[8]  = TanhAct(1.7 * x[21] + 0.9 * x[10] + 0.85 * x[11] + 0.7 * x[1]);
        h[9]  = TanhAct(0.95 * x[20] + 0.75 * (1.0 - x[21]) - 0.9 * x[0] - 0.9 * x[3] - 0.9 * x[10] - 0.8 * x[4]);
        h[10] = TanhAct(1.3 * x[18] + 1.0 * x[19] + 0.85 * x[23]);
        h[11] = TanhAct(1.1 * x[22] + 0.8 * x[2] + 0.6 * x[15]);

        r.RiskHardware    = (int)Math.Round(Sigmoid(2.7 * h[0] + 2.8 * h[1] + 2.2 * h[2] + 2.2 * h[3] + 1.2 * h[7] + 0.7 * h[8] + 0.5 * h[11] - 0.65 * h[9] - 2.50) * 100.0);
        r.RiskData        = (int)Math.Round(Sigmoid(3.6 * h[0] + 1.6 * h[3] + 0.75 * h[8] - 0.65 * h[9] - 2.55) * 100.0);
        r.RiskStability   = (int)Math.Round(Sigmoid(2.3 * h[1] + 2.0 * h[2] + 1.9 * h[3] + 1.45 * h[4] + 1.1 * h[8] + 0.95 * h[10] - 0.65 * h[9] - 2.35) * 100.0);
        r.RiskPerformance = (int)Math.Round(Sigmoid(2.7 * h[5] + 1.1 * h[4] + 0.9 * h[2] + 0.55 * h[0] + 0.70 * h[10] + 0.55 * h[11] - 0.55 * h[9] - 2.35) * 100.0);
        r.RiskOs          = (int)Math.Round(Sigmoid(2.8 * h[6] + 1.1 * h[4] + 0.7 * h[3] + 0.5 * h[10] - 0.55 * h[9] - 2.35) * 100.0);

        if (ssdMediaFail) {
            if (r.RiskHardware < 90) r.RiskHardware = 90;
            if (r.RiskData < 92) r.RiskData = 92;
        } else if (anyDiskReallocWarn) {
            if (r.RiskHardware < 24) r.RiskHardware = 24;
            if (r.RiskData < 28) r.RiskData = 28;
        }
        if (d.SsdDirtyBit && r.RiskData < 78) r.RiskData = 78;
        if (d.WheaUncorrectable > 0 || d.RamDiagErrs > 0 || d.GpuErrCode != 0 || d.Kp86Count14 > 0) {
            if (r.RiskHardware < 84) r.RiskHardware = 84;
            if (r.RiskStability < 82) r.RiskStability = 82;
        }
        if ((d.DismCorrupt || d.WmiBroken) && r.RiskOs < 76) r.RiskOs = 76;
        if (!hasRealHwSignal) r.RiskHardware = Math.Min(r.RiskHardware, 9);
        if (!hasRealDataSignal) r.RiskData = Math.Min(r.RiskData, 9);
        if (d.StandardCritCount == 0 && d.StandardWarnCount == 0) {
            r.RiskHardware = Math.Min(r.RiskHardware, 6);
            r.RiskData = Math.Min(r.RiskData, 5);
            r.RiskStability = Math.Min(r.RiskStability, 7);
            r.RiskPerformance = Math.Min(r.RiskPerformance, 8);
            r.RiskOs = Math.Min(r.RiskOs, 7);
        }

        // =====================================================================
        // 3. CASCADING DEDUCTION & 4-PHASE TRIAGE PLAYBOOK
        // =====================================================================
        var causes = new List<string>();
        var p1Fix  = new List<string>(); // Phase 1: Data Rescue & Hardware Stabilization
        var p2Fix  = new List<string>(); // Phase 2: Clean Start & Base Layer
        var p3Fix  = new List<string>(); // Phase 3: OS Repair
        var p4Fix  = new List<string>(); // Phase 4: Optimization & FPS
        var noise  = new List<string>();

        bool urgentFault = false;
        bool mediumIssue = false;
        bool softOnly    = false;
        bool hasPhase1DataOrRamRisk = (ssdMediaFail || ramInstabilityCore || ramCorruptionCascade);

        // --- CASCADE 1: Unstable RAM corrupting apps & filesystem ---
        if (ramCorruptionCascade) {
            urgentFault = true;
            causes.Add(L(en,
                "КАСКАД НЕСТАБИЛЬНОЙ ОЗУ: сбой памяти (" + (string.IsNullOrEmpty(d.LastBsodHex) ? "MemoryDiag" : d.LastBsodHex) + ") + краши разных программ + повреждение NTFS/DISM/SFC (битые данные пишутся на диск)",
                "UNSTABLE RAM CASCADE: memory fault (" + (string.IsNullOrEmpty(d.LastBsodHex) ? "MemoryDiag" : d.LastBsodHex) + ") + multi-app crashes + NTFS/DISM/SFC corruption (corrupt data flushed to disk)"));
            AddUnique(p1Fix, L(en,
                "СТОП: НЕ запускай chkdsk /f и DISM /RestoreHealth до стабилизации ОЗУ! Сначала отключи XMP/EXPO (или снизь частоту) и прогони TestMem5 (anta777) / MemTest86.",
                "STOP: Do NOT run chkdsk /f or DISM /RestoreHealth before stabilizing RAM! First disable XMP/EXPO (or lower clock) and pass TestMem5 (anta777) / MemTest86."));
        } else if (ramInstabilityCore && (d.RamDiagErrs > 0 || d.BsodFresh48 > 0 || d.BsodCount14 >= 2)) {
            urgentFault = true;
            causes.Add(L(en,
                "Аппаратный сбой ОЗУ (ошибки диагностики памяти / память-связанный BSOD " + d.LastBsodHex + ")",
                "Hardware RAM fault (Memory Diagnostics errors / memory-related BSOD " + d.LastBsodHex + ")"));
            AddUnique(p1Fix, L(en,
                "Прогони тест памяти TestMem5 (конфиг anta777) или MemTest86; при XMP/EXPO временно снизь частоту на 1 шаг.",
                "Run TestMem5 (anta777 profile) or MemTest86; if XMP/EXPO is enabled, step DRAM frequency down by one bin."));
        }

        if (d.RamReservedWarn) {
            mediumIssue = true;
            causes.Add(L(en,
                "Зарезервировано аппаратно " + d.RamReservedGB + " ГБ ОЗУ (установлено " + d.RamPhysicalGB + " ГБ, доступно ОС " + d.RamTotalGB + " ГБ) — вероятен неконтакт планки/сокета или лимит bcdedit truncatememory",
                "Hardware Reserved RAM is " + d.RamReservedGB + " GB (" + d.RamPhysicalGB + " GB installed, " + d.RamTotalGB + " GB usable) — likely unseated DIMM/socket pin or bcdedit/msconfig memory cap"));
            AddUnique(p1Fix, L(en,
                "Проверь посадку планок ОЗУ (протри контакты ластиком, переставь в слоты A2/B2) и убедись в msconfig -> Загрузка -> Доп. параметры, что галочка «Максимум памяти» СНЯТА.",
                "Reseat RAM DIMMs (clean gold contacts, use slots A2/B2) and verify in msconfig -> Boot -> Advanced options that «Maximum memory» is UNCHECKED."));
        }

        // --- CASCADE 5 & STORAGE: Per-Disk SATA Cable, Reallocated (1-9) & Real NAND Failure ---
        if (anyDiskCableWarn) {
            mediumIssue = true;
            string cNames = diskCableWarnNames.Count > 0 ? string.Join(", ", diskCableWarnNames.ToArray()) : ("C7=" + d.SataUdmaCrc);
            causes.Add(L(en,
                "КРИМИНАЛИСТИКА SATA-КАБЕЛЯ (" + cNames + "): ошибки UDMA CRC (0xC7) при живых ячейках — проблема в SATA-кабеле или порте",
                "SATA CABLE FORENSICS (" + cNames + "): UDMA CRC (0xC7) errors with healthy media — replace SATA cable or port"));
            AddUnique(p1Fix, L(en,
                "Замени SATA-кабель данных на новый с защелкой и переподключи диск (" + cNames + ") в другой SATA-порт материнской платы.",
                "Replace the SATA data cable with a fresh locking cable and move (" + cNames + ") to another motherboard SATA port."));
        } else if (anyDiskCableMinor) {
            string cmNames = diskCableMinorNames.Count > 0 ? string.Join(", ", diskCableMinorNames.ToArray()) : ("C7=" + d.SataUdmaCrc);
            noise.Add(L(en,
                "SATA UDMA CRC (0xC7) = 1–2 на " + cmNames + " при 0 ошибок I/O за 14 дн — старая разовая ошибка интерфейса, кабель сейчас стабилен.",
                "SATA UDMA CRC (0xC7) = 1–2 on " + cmNames + " with 0 I/O errors in 14d — isolated legacy interface blip, link is currently stable."));
        }

        if (anyDiskReallocWarn) {
            softOnly = true;
            string rNames = diskReallocWarnNames.Count > 0 ? string.Join(", ", diskReallocWarnNames.ToArray()) : ("05=" + d.SataReallocated);
            causes.Add(L(en,
                "Накопитель " + rNames + " имеет единичные переназначенные сектора (1–9) при Pending=0, Uncorrectable=0 и чистых логах I/O — срочной аварии нет, нужен контроль роста",
                "Drive " + rNames + " has minor reallocated sectors (1–9) with Pending=0, Uncorrectable=0 & clean I/O logs — not urgent, monitor for growth"));
            AddUnique(p4Fix, L(en,
                "Зафиксируй текущее значение Reallocated(05) на " + rNames + " и проверь через месяц: если число не растёт — диск стабилен; при росте делай бэкап и планируй замену.",
                "Note current Reallocated(05) count on " + rNames + " and re-check in a month: stable if unchanged; back up and replace if it climbs."));
        }

        bool ioErrorsNotPureCable = ((d.SsdIoFresh48 > 0 || d.SsdIoTotal14 >= 3) && !anyDiskCableWarn);
        if (ssdMediaFail || d.SsdDirtyBit || ioErrorsNotPureCable || (bsodIsDisk && d.BsodCount14 > 0)) {
            urgentFault = true;
            if (ssdMediaFail) {
                string critDList = diskMediaCritNames.Count > 0 ? (" [" + string.Join(", ", diskMediaCritNames.ToArray()) + "]") : "";
                causes.Add(L(en,
                    "Физическая деградация накопителя" + critDList + " (SMART Fail / неисправимые ошибки NAND / Reallocated=" + d.SataReallocated + ", Pending=" + d.SataPending + ")",
                    "Physical storage degradation" + critDList + " (SMART Fail / uncorrectable NAND errors / Reallocated=" + d.SataReallocated + ", Pending=" + d.SataPending + ")"));
                AddUnique(p1Fix, L(en,
                    "СРОЧНО скопируй важные данные на другой носитель и планируй замену накопителя (неисправимые ошибки флеш-памяти/секторов).",
                    "URGENT: Back up critical data to another drive immediately and replace the drive (uncorrectable media/sector errors detected)."));
            } else if (d.SsdDirtyBit && !ramCorruptionCascade) {
                causes.Add(L(en,
                    "Нарушена целостность файловой системы NTFS (активен флаг Dirty Bit)",
                    "NTFS filesystem integrity flag raised (Dirty Bit active)"));
                AddUnique(p3Fix, L(en,
                    "Запусти от админа: chkdsk C: /f /r (согласись на проверку при перезагрузке) и предварительно сделай бэкап.",
                    "Run in Admin CMD: chkdsk C: /f /r (schedule on reboot) after backing up important files."));
            } else if (d.WheaId17Count > 0 && !ssdMediaFail) {
                causes.Add(L(en,
                    "Сбои шины контроллера SSD (ошибки stornvme/disk + WHEA ID 17 при целых ячейках памяти)",
                    "SSD controller bus instability (stornvme/disk errors + WHEA ID 17 while NAND cells remain intact)"));
                AddUnique(p1Fix, L(en,
                    "Переподключи M.2/SATA накопитель, проверь радиатор и отключи PCIe ASPM в BIOS/питании.",
                    "Reseat the M.2/SATA drive, inspect its heatsink/thermals, and disable PCIe Link State Power Management (ASPM)."));
            } else if (!ramCorruptionCascade) {
                causes.Add(L(en,
                    "Активные таймауты/сбои ввода-вывода диска (stornvme/disk/NTFS за 14 дн)",
                    "Active storage I/O timeouts/errors (stornvme/disk/NTFS within 14 days)"));
                AddUnique(p1Fix, L(en,
                    "Сделай бэкап и проверь контакт разъема M.2 / кабеля SATA.",
                    "Back up data and reseat the M.2 slot / SATA cable."));
                AddUnique(p3Fix, L(en,
                    "Прогони проверку тома: chkdsk C: /scan.",
                    "Run non-destructive volume scan: chkdsk C: /scan."));
            }
        } else if (eccOnlyReads) {
            if (d.SsdReadErrorsTotal >= 15) {
                softOnly = true;
                causes.Add(L(en,
                    "Повышенный счетчик ECC-исправленных чтений SSD (" + d.SsdReadErrorsTotal + "), но Uncorrected=0 и NTFS чист",
                    "Elevated ECC-corrected SSD read counter (" + d.SsdReadErrorsTotal + "), while Uncorrected=0 and NTFS is clean"));
                AddUnique(p4Fix, L(en,
                    "Накопитель исправляет чтения через ECC (данные не теряются) — обнови прошивку SSD и следи, чтобы Uncorrected оставался 0.",
                    "Drive ECC transparently corrects reads (zero data loss) — update SSD firmware and monitor that Uncorrected stays 0."));
            } else {
                noise.Add(L(en,
                    "SSD ReadErrorsTotal=" + d.SsdReadErrorsTotal + " при Uncorrected=0 и чистом NTFS — контроллер штатно исправил чтения по ECC, чип памяти не сыпется.",
                    "SSD ReadErrorsTotal=" + d.SsdReadErrorsTotal + " with Uncorrected=0 & clean NTFS — normal controller ECC recovery, NAND is healthy."));
            }
        }
        if (d.SsdDirtyBit && ramCorruptionCascade) {
            AddUnique(p3Fix, L(en,
                "Проверить целостность файловой системы: chkdsk C: /f /r.",
                "Repair filesystem integrity: chkdsk C: /f /r."));
        }

        // --- CASCADE 4: Power vs Thermal Trip Forensics (KP41 pure + KP86) ---
        if (thermalTripCascade) {
            urgentFault = true;
            causes.Add(L(en,
                "АВАРИЙНЫЙ ТЕРМООТРУБ: чистый обрыв питания KP41 (" + d.Kp41PowerLoss14 + "x) + события перегрева Kernel-Power 86/87/88 (" + d.Kp86Count14 + "x) — причина в перегреве, а НЕ в БП",
                "EMERGENCY THERMAL SHUTDOWN: sudden KP41 power cut (" + d.Kp41PowerLoss14 + "x) + Kernel-Power 86/87/88 thermal trip (" + d.Kp86Count14 + "x) — overheating protection triggered, NOT a bad PSU"));
            AddUnique(p1Fix, d.IsLaptop
                ? L(en, "СРОЧНО обслужи систему охлаждения ноутбука: продуй радиаторы, проверь работу кулеров и замени термопасту/PTM7950 (срабатывает аппаратная термозащита).", "URGENT: Service laptop cooling immediately — clean fans/heatsinks and repaste with PTM7950/paste (hardware thermal cutoff is tripping).")
                : L(en, "СРОЧНО проверь охлаждение CPU/VRM: крепление кулера/помпы СЖО, обороты вентиляторов и термопасту (срабатывает аппаратный термоотруб).", "URGENT: Inspect CPU/VRM cooling immediately — cooler mount/AIO pump, fan RPM, and thermal paste (hardware thermal cutoff is tripping)."));
        } else if (d.Kp86Count14 > 0) {
            urgentFault = true;
            causes.Add(L(en,
                "Зафиксированы аварийные термоотрубы ядра Kernel-Power ID 86/87/88 (" + d.Kp86Count14 + "x за 14 дн)",
                "Emergency hardware thermal shutdowns detected: Kernel-Power ID 86/87/88 (" + d.Kp86Count14 + "x in 14d)"));
            AddUnique(p1Fix, L(en,
                "СРОЧНО проверь охлаждение (вентиляторы, помпа СЖО, радиаторы, термопаста) — ПК аварийно отключается от перегрева.",
                "URGENT: Inspect cooling system (fans, AIO pump, heatsinks, thermal paste) — system is shutting down due to critical overheating."));
        }

        // Pure KP41 power loss (without KP86) / CPU WHEA
        if (d.WheaUncorrectable > 0 || (bsodIsCpu && d.BsodCount14 > 0) || (purePowerLossActive && (d.Kp41PowerLoss48 >= 1 || d.Kp41PowerLoss14 >= 2))) {
            urgentFault = true;
            causes.Add(L(en,
                "Аппаратная нестабильность CPU или питания (WHEA 18/46:" + d.WheaUncorrectable + " / чистый обрыв KP41:" + d.Kp41PowerLoss14 + ")",
                "CPU or power delivery instability (WHEA 18/46:" + d.WheaUncorrectable + " / pure KP41 power loss:" + d.Kp41PowerLoss14 + ")"));
            AddUnique(p1Fix, L(en,
                "Сбрось андервольт/разгон CPU (Curve Optimizer, PBO, ThrottleStop, XMP) в сток и проверь БП, кабели 24-pin/8-pin EPS и розетку/ИБП.",
                "Revert CPU undervolt/OC (Curve Optimizer, PBO, ThrottleStop, XMP) to stock and inspect PSU, 24-pin/8-pin EPS cables, and power outlet."));
        } else if (purePowerLossActive) {
            softOnly = true;
            causes.Add(L(en,
                "Зафиксирован 1 чистый внезапный обрыв питания KP41 (Bugcheck=0, PowerButton=0) — возможен скачок света или просадка БП",
                "1 sudden pure power-loss event KP41 (Bugcheck=0, PowerButton=0) — possible mains outage or PSU transient"));
            AddUnique(p1Fix, L(en,
                "Если электричество дома не моргало — проверь кабель питания, разъем БП и стабильность линии 12V под нагрузкой.",
                "If mains power did not drop, inspect PSU cables and 12V rail stability under load."));
        }

        // Forced power-button resets (KP41 Bugcheck=0, PowerButton>0)
        if (d.Kp41ButtonReset14 >= 3) {
            mediumIssue = true;
            string s0Part = (d.Kp41ButtonResetS0 > 0)
                ? L(en, " (из них " + d.Kp41ButtonResetS0 + " при выходе из сна Modern Standby S0)", " (" + d.Kp41ButtonResetS0 + " during Modern Standby S0 wake)")
                : "";
            causes.Add(L(en,
                "Регулярные глухие зависания ОС/драйверов: " + d.Kp41ButtonReset14 + " принудительных ресетов кнопкой питания за 14 дн" + s0Part + " (БП при этом не виноват)",
                "Recurring hard OS/driver freezes: " + d.Kp41ButtonReset14 + " forced power-button resets in 14d" + s0Part + " (NOT a PSU failure)"));
            if (d.Kp41ButtonResetS0 > 0) {
                AddUnique(p2Fix, L(en,
                    "Обнови драйверы чипсета/Wi-Fi/GPU и BIOS для устранения зависаний при выходе из Modern Standby (S0).",
                    "Update chipset/Wi-Fi/GPU drivers and BIOS to fix Modern Standby (S0) sleep/wake freezes."));
            }
        } else if (d.Kp41ButtonReset14 == 1) {
            noise.Add(L(en,
                "1 принудительный ресет кнопкой питания за 14 дн (KP41 PowerButton>0) — разовое зависание/ручное выключение, не сбой БП.",
                "1 forced power-button reset in 14d (KP41 PowerButton>0) — isolated manual power-off/freeze, not a PSU fault."));
        } else if (d.Kp41ButtonReset14 == 2) {
            softOnly = true;
            causes.Add(L(en,
                "2 принудительных ресета кнопкой питания за 14 дн" + (d.Kp41ButtonResetS0 > 0 ? " (включая зависание Modern Standby S0)" : ""),
                "2 forced power-button resets in 14d" + (d.Kp41ButtonResetS0 > 0 ? " (including Modern Standby S0 wake hang)" : "")));
            if (d.Kp41ButtonResetS0 > 0) {
                AddUnique(p2Fix, L(en,
                    "Обнови драйверы чипсета/Wi-Fi/GPU и BIOS — зафиксированы зависания при выходе из Modern Standby (S0).",
                    "Update chipset/Wi-Fi/GPU drivers and BIOS — sleep/wake freezes detected under Modern Standby (S0)."));
            } else {
                AddUnique(p4Fix, L(en,
                    "Проверь актуальность драйверов GPU и чипсета; при повторении глухих зависаний проверь события в Журнале Windows непосредственно перед ресетом.",
                    "Ensure GPU and chipset drivers are up to date; if hard freezes recur, inspect Windows Event Viewer entries right before the reset."));
            }
        }

        // --- CASCADE 2: "Dirty Uptime" (Fast Startup) ---
        if (dirtyUptimeCascade) {
            softOnly = true;
            causes.Add(L(en,
                "КАСКАД «ГРЯЗНОГО АПТАЙМА» (Fast Startup ВКЛ): ядро работает " + d.UptimeDays + " дн без чистой перезагрузки при наличии PendingReboot/пула (" + d.NonPagedPoolMB + " МБ)/свежих крашей",
                "DIRTY UPTIME CASCADE (Fast Startup ON): kernel uptime is " + d.UptimeDays + "d without a clean reboot alongside PendingReboot / Pool (" + d.NonPagedPoolMB + " MB) / fresh crashes"));
            AddUnique(p2Fix, L(en,
                "Сделай одну чистую перезагрузку: shutdown /r /t 0 и перепрогони скан — это сбросит хвосты Fast Startup, пул ядра и очередь Pending Reboot.",
                "Run a single clean reboot (shutdown /r /t 0) and re-scan — this flushes Fast Startup kernel state, pool growth, and Pending Reboot queues."));
        }

        // --- CASCADE 3: GPU/TDR Forensics ---
        if (gpuTdrLockupCascade) {
            urgentFault = true;
            string dllNote = hasGpuDllCrashes ? (" (" + d.FaultGpuDlls + ")") : "";
            causes.Add(L(en,
                "КРИМИНАЛИСТИКА GPU/TDR: отключено восстановление драйвера (TdrLevel=0) при крашах GPU DLL" + dllNote + " / LiveKernel WATCHDOG (" + d.LiveKernelWatchdog14 + ") / ресетах кнопкой (" + d.Kp41ButtonReset14 + ") — причина глухих зависаний ПК",
                "GPU/TDR FORENSICS: driver timeout recovery disabled (TdrLevel=0) alongside GPU DLL crashes" + dllNote + " / LiveKernel WATCHDOG (" + d.LiveKernelWatchdog14 + ") / button resets (" + d.Kp41ButtonReset14 + ") — causing hard system freezes"));
            AddUnique(p2Fix, L(en,
                "Верни штатный TDR (удали параметр TdrLevel=0 в HKLM\\SYSTEM\\CurrentControlSet\\Control\\GraphicsDrivers или поставь 3), переустанови видеодрайвер через DDU и перезагрузи ПК.",
                "Restore default TDR (delete TdrLevel=0 in HKLM\\SYSTEM\\CurrentControlSet\\Control\\GraphicsDrivers or set 3), clean-reinstall GPU driver with DDU, and reboot."));
        } else if (d.GpuTdrDisabled) {
            mediumIssue = true;
            causes.Add(L(en,
                "В реестре отключено восстановление видеодрайвера (TdrLevel=0) — Windows не сможет перезапустить зависший GPU и не запишет ID 4101",
                "GPU driver recovery is disabled in registry (TdrLevel=0) — Windows cannot recover from a hung GPU and will not log Event ID 4101"));
            AddUnique(p2Fix, L(en,
                "Удали TdrLevel=0 в HKLM\\SYSTEM\\CurrentControlSet\\Control\\GraphicsDrivers (или верни значение 3) и перезагрузи ПК.",
                "Remove TdrLevel=0 from HKLM\\SYSTEM\\CurrentControlSet\\Control\\GraphicsDrivers (or set to 3) and reboot."));
        }

        if (d.GpuBasicDisplay) {
            urgentFault = true;
            causes.Add(L(en,
                "На основной видеокарте активен базовый заглушечный драйвер Microsoft Basic Display Adapter (basicdisplay.sys) — аппаратное ускорение не работает",
                "Primary display is running on Microsoft Basic Display Adapter (basicdisplay.sys) — GPU driver is missing and hardware acceleration is disabled"));
            AddUnique(p2Fix, L(en,
                "Скачай и установи официальный видеодрайвер с сайта NVIDIA / AMD / Intel (при необходимости предварительно очисти остатки через DDU).",
                "Download and install the official display driver from NVIDIA / AMD / Intel (clean remnants with DDU first if needed)."));
        }

        if (wuGpuCausedTrouble) {
            mediumIssue = true;
            string wuDtPart = !string.IsNullOrEmpty(d.WuGpuDriverDate) ? (" (" + d.WuGpuDriverDate + ")") : "";
            causes.Add(L(en,
                "Вероятная первопричина сбоев GPU: тихая подмена видеодрайвера через Windows Update" + wuDtPart + " (TDR:" + d.GpuTdr14 + ", сбои оболочки/драйвера)",
                "Probable root cause of GPU faults: silent display driver overwrite by Windows Update" + wuDtPart + " (TDR:" + d.GpuTdr14 + ", shell/driver conflict)"));
            AddUnique(p2Fix, L(en,
                "Переустанови официальный драйвер через DDU в безопасном режиме и заблокируй автообновление драйверов в WU (ExcludeWUDriversInQualityUpdate = 1).",
                "Clean-reinstall the official driver via DDU in Safe Mode and block Windows Update driver overwrites (ExcludeWUDriversInQualityUpdate = 1)."));
        }

        if (d.GpuErrCode != 0 || d.GpuErrFresh48 >= 3 || d.GpuTdr14 >= 5 || (bsodIsGpu && d.BsodCount14 > 0) || d.WheaId17Count >= 20 || (d.LiveKernelWatchdog14 >= 2 && !gpuTdrLockupCascade)) {
            if (d.GpuErrCode != 0 || d.GpuErrFresh48 >= 3 || d.WheaId17Count >= 50) urgentFault = true;
            else mediumIssue = true;
            causes.Add(L(en,
                "Конфликт GPU или шины PCIe (TDR:" + d.GpuTdr14 + ", код GPU:" + d.GpuErrCode + ", WATCHDOG:" + d.LiveKernelWatchdog14 + ", WHEA17:" + d.WheaId17Count + ")",
                "GPU driver or PCIe bus conflict (TDR:" + d.GpuTdr14 + ", GPU code:" + d.GpuErrCode + ", WATCHDOG:" + d.LiveKernelWatchdog14 + ", WHEA17:" + d.WheaId17Count + ")"));
            AddUnique(p2Fix, L(en,
                "Удали видеодрайвер через DDU в безопасном режиме и поставь свежий WHQL; при WHEA ID 17 переподключи GPU в слот и отключи PCIe Link State Power Management.",
                "Clean-reinstall GPU drivers with DDU in Safe Mode; if WHEA ID 17 occurs, reseat the GPU and disable PCIe Link State Power Management."));
        } else if (d.GpuPciBottleneck) {
            mediumIssue = true;
            causes.Add(L(en,
                "Видеокарта работает на урезанной ширине PCIe (x" + d.GpuPciCurWidth + " вместо x" + d.GpuPciMaxWidth + ") — возможна потеря 5–15% FPS",
                "GPU running at reduced PCIe lane width (x" + d.GpuPciCurWidth + " instead of x" + d.GpuPciMaxWidth + ") — potential 5–15% FPS loss"));
            AddUnique(p1Fix, L(en,
                "Проверь посадку видеокарты в верхний слот x16 (продуй слот) и убедись, что второй M.2 SSD не делит линии с GPU.",
                "Verify GPU seating in the primary x16 slot (clean contacts) and check if a secondary M.2 SSD shares CPU PCIe lanes."));
        }

        bool gpuErrBranchHit = (d.GpuErrCode != 0 || d.GpuErrFresh48 >= 3 || d.GpuTdr14 >= 5 || (bsodIsGpu && d.BsodCount14 > 0) || d.WheaId17Count >= 20 || (d.LiveKernelWatchdog14 >= 2 && !gpuTdrLockupCascade));
        if (d.LiveKernelWatchdog14 == 1 && !gpuTdrLockupCascade && !gpuErrBranchHit) {
            softOnly = true;
            causes.Add(L(en,
                "Зафиксирован одиночный дамп GPU LiveKernelReports\\WATCHDOG за 14 дн (тихий сброс графической подсистемы без BSOD)",
                "Single GPU LiveKernelReports\\WATCHDOG dump in 14d (silent graphics subsystem recovery without BSOD)"));
            AddUnique(p2Fix, L(en,
                "Обнови видеодрайвер (при повторе WATCHDOG переустанови через DDU) и проверь температуры GPU под нагрузкой.",
                "Update the GPU driver (use DDU if WATCHDOG dumps recur) and monitor GPU load thermals."));
        }
        int lkrOther14 = Math.Max(0, d.LiveKernelTotal14 - d.LiveKernelWatchdog14);
        if (lkrOther14 > 0) {
            softOnly = true;
            causes.Add(L(en,
                "Обнаружены скрытые LiveKernelReports дампы прочих подсистем за 14 дн: " + lkrOther14 + " шт. (" + d.LiveKernelSummary + ") — тихие сбои драйверов ядра без BSOD",
                "Silent LiveKernelReports dumps in non-GPU subsystems over 14d: " + lkrOther14 + " (" + d.LiveKernelSummary + ") — recovered kernel driver faults without BSOD"));
            AddUnique(p2Fix, L(en,
                "Обнови драйверы подсистем из C:\\Windows\\LiveKernelReports (" + d.LiveKernelSummary + ").",
                "Update drivers for the subsystems listed in C:\\Windows\\LiveKernelReports (" + d.LiveKernelSummary + ")."));
        }

        if (isIntelArcNoRebar) {
            mediumIssue = true;
            causes.Add(L(en,
                "На дискретной Intel Arc отключён Resizable BAR — это вызывает существенную потерю FPS и сильные статтеры",
                "Resizable BAR is disabled on a discrete Intel Arc GPU — causes major FPS loss and severe frame-time stutters"));
            AddUnique(p4Fix, L(en,
                "Обязательно включи в BIOS опции «Above 4G Decoding» и «Re-Size BAR Support» (и отключи CSM) — для Intel Arc это критично.",
                "Enable «Above 4G Decoding» and «Re-Size BAR Support» in BIOS (with CSM disabled) — mandatory for proper Intel Arc performance."));
        }

        if (d.MonitorReset60) {
            mediumIssue = true;
            causes.Add(L(en,
                "Монитор залочен на " + d.PrimaryMonitorHz + " Гц при аппаратной поддержке " + d.PrimaryMonitorMaxHz + " Гц",
                "Display capped at " + d.PrimaryMonitorHz + " Hz despite supporting " + d.PrimaryMonitorMaxHz + " Hz"));
            AddUnique(p4Fix, L(en,
                "Верни полную герцовку экрана (" + d.PrimaryMonitorMaxHz + " Гц): Параметры -> Система -> Дисплей -> Расширенные параметры дисплея (проверь кабель DP/HDMI).",
                "Restore full refresh rate (" + d.PrimaryMonitorMaxHz + " Hz): Settings -> System -> Display -> Advanced display (verify DP/HDMI cable spec)."));
        } else if (d.MonitorMixedHz) {
            noise.Add(L(en,
                "Подключены мониторы с разной герцовкой — для Windows 11 это штатно, но при микрофризах с видео на втором экране отключи аппаратное ускорение в браузере.",
                "Mixed refresh-rate displays detected — normal in Windows 11; if video playback on the secondary screen causes DWM stutter, toggle browser hardware acceleration."));
        }

        // --- KERNEL LEAK vs OOM ---
        if (hasKernelLeak) {
            if (d.NonPagedPoolMB >= 2048 || d.TotalHandles >= 280000 || d.MaxProcGdi >= 7500) urgentFault = true;
            else mediumIssue = true;
            string leakProc = !string.IsNullOrEmpty(d.TopHandleProc) ? d.TopHandleProc : (!string.IsNullOrEmpty(d.TopGdiProc) ? d.TopGdiProc : L(en, "драйвер/служба", "driver/service"));
            if (dirtyUptimeCascade) {
                // Already collapsed into Cascade 2; add follow-up monitoring note
                AddUnique(p2Fix, L(en,
                    "После чистой перезагрузки проверь пул ядра (" + d.NonPagedPoolMB + " МБ) и процесс «" + leakProc + "» через сутки.",
                    "After clean reboot, re-check Non-Paged Pool (" + d.NonPagedPoolMB + " MB) and \"" + leakProc + "\" after 24h."));
            } else if (d.UptimeDays >= 7 || d.PendingReboot) {
                causes.Add(L(en,
                    "Накопленная утечка ресурсов ядра (Pool " + d.NonPagedPoolMB + " МБ / Handles " + (d.TotalHandles / 1000) + "K) за " + d.UptimeDays + " дн аптайма",
                    "Accumulated kernel resource leak (Pool " + d.NonPagedPoolMB + " MB / Handles " + (d.TotalHandles / 1000) + "K) over " + d.UptimeDays + "d uptime"));
                string fsHint = d.FastStartupOn
                    ? L(en, " (вероятно, накопилась из-за Fast Startup)", " (likely accumulated under Fast Startup)")
                    : "";
                AddUnique(p2Fix, L(en,
                    "Сделай чистую перезагрузку: shutdown /r /t 0 и проверь пул ядра через сутки" + fsHint + ".",
                    "Perform a clean reboot (shutdown /r /t 0) and re-check Non-Paged Pool after 24h" + fsHint + "."));
            } else {
                causes.Add(L(en,
                    "Активная утечка пула ядра или дескрипторов GDI/Handles (лидер: " + leakProc + ")",
                    "Active Non-Paged Pool or Handle/GDI object leak (top offender: " + leakProc + ")"));
                AddUnique(p2Fix, L(en,
                    "Обнови или отключи драйвер/процесс «" + leakProc + "» (Non-Paged Pool " + d.NonPagedPoolMB + " МБ).",
                    "Update or disable the leaking driver/process \"" + leakProc + "\" (Non-Paged Pool " + d.NonPagedPoolMB + " MB)."));
            }
        } else if (d.OomCount14 > 0) {
            if (oldOomHealthyPfGlobal) {
                string curPfStr = d.PageFileAutoManaged
                    ? (L(en, "Авто, ", "Auto, ") + d.PageFileAllocMB + L(en, " МБ", " MB"))
                    : (d.PageFileAllocMB + L(en, " МБ", " MB"));
                noise.Add(L(en,
                    "Исторический OOM ID 2004 (" + d.OomCount14 + "x, старше 48 ч; текущий выделенный Pagefile: " + curPfStr + ", без повторов за 48 ч) — сейчас неактуально.",
                    "Historical OOM ID 2004 (" + d.OomCount14 + "x, >48h old; current allocated Pagefile: " + curPfStr + ", 0 repeats in 48h) — currently not an active issue."));
            } else {
                softOnly = true;
                bool tightManualPf = (!d.PageFileAutoManaged && d.PageFileAllocMB > 0 && d.PageFileAllocMB < 8192 && d.RamTotalGB <= 24.0);
                int recMinMB = (d.RamTotalGB <= 16.5) ? 12288 : 8192;
                int recMaxMB = 16384;
                if (tightManualPf) {
                    causes.Add(L(en,
                        "Нехватка виртуальной памяти (OOM ID 2004: " + d.OomCount14 + "x) — НЕ утечка ядра (Pool " + d.NonPagedPoolMB + " МБ в норме), а зажатый файл подкачки (" + d.PageFileAllocMB + " МБ при " + Math.Round(d.RamTotalGB, 0) + " ГБ ОЗУ)",
                        "Virtual commit exhaustion (OOM ID 2004: " + d.OomCount14 + "x) — NOT a kernel leak (Pool " + d.NonPagedPoolMB + " MB normal), caused by a tight Pagefile (" + d.PageFileAllocMB + " MB on " + Math.Round(d.RamTotalGB, 0) + " GB RAM)"));
                    AddUnique(p4Fix, L(en,
                        "Увеличь файл подкачки до " + recMinMB + "–" + recMaxMB + " МБ (или «По выбору системы»): Win+R -> SystemPropertiesPerformance -> Дополнительно -> Виртуальная память.",
                        "Expand Pagefile to " + recMinMB + "–" + recMaxMB + " MB (or System Managed): Win+R -> SystemPropertiesPerformance -> Advanced -> Virtual Memory."));
                } else if (d.PageFileAllocMB == 0) {
                    causes.Add(L(en,
                        "Срабатывания OOM ID 2004 (" + d.OomCount14 + "x) из-за полностью отключенного файла подкачки",
                        "OOM ID 2004 triggers (" + d.OomCount14 + "x) caused by a completely disabled Pagefile"));
                    AddUnique(p4Fix, L(en,
                        "Включи файл подкачки минимум " + recMinMB + " МБ (или «По выбору системы») — современные игры и браузеры падают без коммит-памяти.",
                        "Enable a Pagefile of at least " + recMinMB + " MB (or System Managed) — modern games & browsers crash without virtual commit space."));
                } else {
                    causes.Add(d.OomFresh48 > 0
                        ? L(en,
                            "Свежая пиковая нехватка виртуальной памяти (OOM ID 2004: " + d.OomCount14 + "x, за 48 ч: " + d.OomFresh48 + ")",
                            "Recent peak virtual memory exhaustion (OOM ID 2004: " + d.OomCount14 + "x, 48h: " + d.OomFresh48 + ")")
                        : L(en,
                            "Пиковая нехватка виртуальной памяти (OOM ID 2004: " + d.OomCount14 + "x за 14 дн)",
                            "Peak virtual memory exhaustion (OOM ID 2004: " + d.OomCount14 + "x in 14d)"));
                    AddUnique(p4Fix, L(en,
                        "Поставь «Размер по выбору системы» для файла подкачки или закрывай тяжелые вкладки браузера перед запуском игр.",
                        "Switch Pagefile to System Managed or close heavy browser tabs before launching demanding games."));
                }
            }
        }

        // --- APP CRASHES & FAULTING DLL FORENSICS ---
        if (!string.IsNullOrEmpty(d.FaultOverlayDlls)) {
            softOnly = true;
            causes.Add(L(en,
                "Вылеты приложений внутри хуков оверлея (" + d.FaultOverlayDlls + ")",
                "Application crashes traced directly to overlay hook DLLs (" + d.FaultOverlayDlls + ")"));
            AddUnique(p4Fix, L(en,
                "Отключи инъекцию оверлея, вызывающего сбой (" + d.FaultOverlayDlls + "), или обнови RTSS / Discord / Overwolf.",
                "Disable the faulting overlay hook (" + d.FaultOverlayDlls + ") or update RTSS / Discord / Overwolf."));
        }
        if (!string.IsNullOrEmpty(d.FaultAudioDlls)) {
            softOnly = true;
            causes.Add(L(en,
                "Падения приложений в OEM аудио-модуле (" + d.FaultAudioDlls + ")",
                "Application crashes inside OEM audio APO module (" + d.FaultAudioDlls + ")"));
            AddUnique(p4Fix, L(en,
                "Отключи службу Nahimic/Waves или переустанови чистый аудиодрайвер Realtek без APO-надстроек.",
                "Disable Nahimic/Waves APO service or install a clean Realtek audio driver without OEM APO bloat."));
        }
        if (hasGpuDllCrashes && !gpuTdrLockupCascade && !wuGpuCausedTrouble) {
            mediumIssue = true;
            causes.Add(L(en,
                "Краши игр/приложений в графическом модуле GPU (" + d.FaultGpuDlls + ")",
                "Game/app crashes inside graphics driver DLLs (" + d.FaultGpuDlls + ")"));
            AddUnique(p2Fix, L(en,
                "Переустанови видеодрайвер начисто через DDU (сбой в " + d.FaultGpuDlls + ") и проверь стабильность разгона GPU.",
                "Clean-reinstall GPU drivers via DDU (faulting module: " + d.FaultGpuDlls + ") and check GPU OC stability."));
        }

        if (d.SysCrashFresh) {
            urgentFault = true;
            causes.Add(L(en,
                "Свежие падения системного процесса Windows (" + d.TopCrashApp + (string.IsNullOrEmpty(d.TopFaultDll) ? "" : " -> " + d.TopFaultDll) + ")",
                "Recent crashes of a core Windows shell/system process (" + d.TopCrashApp + (string.IsNullOrEmpty(d.TopFaultDll) ? "" : " -> " + d.TopFaultDll) + ")"));
            AddUnique(p2Fix, L(en,
                "Устрани падения «" + d.TopCrashApp + "»: временно отключи оверлеи и сторонние шелл-моды.",
                "Resolve \"" + d.TopCrashApp + "\" crashes: temporarily disable overlays and third-party shell extensions."));
            AddUnique(p3Fix, L(en,
                "Проверь и восстанови системные файлы: sfc /scannow.",
                "Verify and repair system files: sfc /scannow."));
        } else if (d.AppCrashTotal14 > 0 && !ramCorruptionCascade) {
            if (isGpuUtilBenignCrash) {
                softOnly = true;
                causes.Add(L(en,
                    "Сбой фоновой оболочки/апдейтера GPU " + vendorSuiteName + " (" + d.TopCrashApp + ", " + d.TopCrashCount + "x) при 0 TDR и 0 BSOD — сам видеодрайвер и GPU исправны",
                    "GPU companion utility/updater crash in " + vendorSuiteName + " (" + d.TopCrashApp + ", " + d.TopCrashCount + "x) with 0 TDR & 0 BSOD — core display driver and GPU are healthy"));
                AddUnique(p4Fix, L(en,
                    "Переустанови оболочку " + vendorSuiteName + " (или установи драйвер в режиме Driver Only / Minimal Install, а Intel DSA можно отключить в службах).",
                    "Reinstall " + vendorSuiteName + " (or use Driver Only / Minimal Install; Intel DSA can be safely disabled in Services)."));
            } else if (isGpuShellCrash && wuGpuCausedTrouble) {
                // Handled by WU silent swap block
            } else if (isVendorBloatCrash) {
                softOnly = true;
                causes.Add(L(en,
                    "Нестабильная фоновая служба вендора " + vendorSuiteName + " (" + d.TopCrashApp + ", " + d.TopCrashCount + "x) при полностью исправном железе (PnP OK, 0 BSOD)",
                    "Unstable OEM helper service from " + vendorSuiteName + " (" + d.TopCrashApp + ", " + d.TopCrashCount + "x) while hardware is healthy (PnP OK, 0 BSOD)"));
                if (!string.IsNullOrEmpty(vendorSvcPattern)) {
                    AddUnique(p4Fix, L(en,
                        "Отключи падающую службу «" + d.TopCrashApp + "» (драйвер продолжит работать штатно): PowerShell (Адм): Get-Service -Name " + vendorSvcPattern + " -ErrorAction SilentlyContinue | Stop-Service -Force -PassThru -ErrorAction SilentlyContinue | Set-Service -StartupType Disabled -ErrorAction SilentlyContinue",
                        "Disable the crashing helper service \"" + d.TopCrashApp + "\" (core driver remains intact): Admin PowerShell: Get-Service -Name " + vendorSvcPattern + " -ErrorAction SilentlyContinue | Stop-Service -Force -PassThru -ErrorAction SilentlyContinue | Set-Service -StartupType Disabled -ErrorAction SilentlyContinue"));
                } else {
                    AddUnique(p4Fix, L(en,
                        "Отключи автозапуск или удали утилиту " + vendorSuiteName + " (" + d.TopCrashApp + ") — железо полностью исправно.",
                        "Disable autostart or uninstall " + vendorSuiteName + " (" + d.TopCrashApp + ") — the underlying hardware is healthy."));
                }
            } else if (d.AppCrashFresh48 == 0 && d.AppCrashTotal14 <= 2) {
                noise.Add(L(en,
                    "Единичные старые вылеты «" + d.TopCrashApp + "» (" + d.AppCrashTotal14 + "x за 14 дн, за 48 ч — 0) — типичный баг самой программы/игры, не признак неисправности ПК.",
                    "Isolated older crashes of \"" + d.TopCrashApp + "\" (" + d.AppCrashTotal14 + "x in 14d, 0 in 48h) — normal app/game bug, not a hardware issue."));
            } else if (!dirtyUptimeCascade && !hasGpuDllCrashes && string.IsNullOrEmpty(d.FaultOverlayDlls) && string.IsNullOrEmpty(d.FaultAudioDlls)) {
                softOnly = true;
                string offender = !string.IsNullOrEmpty(d.TopCrashApp) ? d.TopCrashApp : L(en, "стороннее приложение", "third-party app");
                string dllTail = !string.IsNullOrEmpty(d.TopFaultDll) ? (" [" + d.TopFaultDll + "]") : "";
                causes.Add(L(en,
                    "Повторяющиеся софтовые краши «" + offender + "»" + dllTail + " (" + d.AppCrashTotal14 + "x за 14 дн, железо при этом чистое)",
                    "Recurring software crashes in \"" + offender + "\"" + dllTail + " (" + d.AppCrashTotal14 + "x in 14d; hardware sensors clean)"));
                AddUnique(p4Fix, L(en,
                    "Обнови или переустанови «" + offender + "» (либо отключи его из автозагрузки, если это фоновая утилита).",
                    "Update or reinstall \"" + offender + "\" (or remove it from Startup if it is a background utility)."));
            }
        }

        // --- THERMALS & POWER/ACPI LIMITS (ID 37 / sensors) ---
        if (hasRealThermal && d.Kp86Count14 == 0) {
            if (hasCritThermal) urgentFault = true;
            else mediumIssue = true;
            causes.Add(L(en,
                "Повышенная термонагрузка или лимиты мощности/ACPI для класса «" + r.PersonaName + "» (ID37:" + d.CpuThrottle14 + ", CPU:" + d.CpuTempC + "°C, GPU:" + d.GpuTempC + "°C, SSD:" + d.SsdTempC + "°C)",
                "Elevated thermal load or Power/ACPI CPU limits for \"" + r.PersonaName + "\" (ID37:" + d.CpuThrottle14 + ", CPU:" + d.CpuTempC + "°C, GPU:" + d.GpuTempC + "°C, SSD:" + d.SsdTempC + "°C)"));
            string coolTip = d.IsLaptop
                ? L(en, "Продуй радиаторы ноутбука, проверь термопасту/PTM7950 и приподними заднюю часть корпуса (или используй охлаждающую подставку).", "Clean laptop fans/heatsinks, inspect thermal paste/PTM7950, and elevate the rear chassis or use a cooling pad.")
                : L(en, "Очисти пылевые фильтры, проверь кривую вентиляторов корпуса/кулера и состояние термопасты.", "Clean dust filters, check case/cooler fan curves, and inspect thermal paste.");
            AddUnique(p1Fix, coolTip);
        }

        // --- CASCADE 6: BitLocker 4K Forensics ---
        if (bitlocker4kCascade) {
            softOnly = true;
            causes.Add(L(en,
                "КРИМИНАЛИСТИКА BITLOCKER: программное шифрование BitLocker подтверждённо просаживает случайную 4K-скорость SSD (" + Math.Round(d.Ssd4kIops, 0) + " IOPS)",
                "BITLOCKER FORENSICS: software BitLocker encryption is measurably reducing random 4K SSD throughput (" + Math.Round(d.Ssd4kIops, 0) + " IOPS)"));
            AddUnique(p4Fix, L(en,
                "Сохрани ключ восстановления BitLocker; для максимальной 4K-скорости SSD на домашнем игровом ПК можно отключить программный BitLocker в Параметрах Windows.",
                "Back up your BitLocker recovery key; on a home gaming PC, disabling software BitLocker can restore full random 4K SSD performance."));
        } else if (d.BitLockerSoftOn) {
            noise.Add(L(en,
                "Включено программное шифрование BitLocker — снижает случайную 4K-скорость SSD и требует наличия резервной копии ключа восстановления.",
                "Software BitLocker encryption is active — reduces random 4K SSD throughput; make sure your recovery key is backed up."));
        }

        // --- OS INTEGRITY / WMI / VSS ---
        bool realVssProblem = (!vssIsBenign && (effVss48 >= 3 || effVss14 >= 5));
        if (d.DismCorrupt || d.WmiBroken || realVssProblem) {
            if (d.DismCorrupt || d.WmiBroken) urgentFault = true;
            else mediumIssue = true;
            if (d.DismCorrupt) {
                if (!ramCorruptionCascade) causes.Add(L(en, "Повреждено хранилище компонентов Windows (DISM /ScanHealth)", "Windows Component Store corruption detected (DISM /ScanHealth)"));
                AddUnique(p3Fix, L(en, "Восстанови образ системы в cmd (Адм): DISM /Online /Cleanup-Image /RestoreHealth && sfc /scannow", "Repair OS image in Admin CMD: DISM /Online /Cleanup-Image /RestoreHealth && sfc /scannow"));
            }
            if (d.WmiBroken) {
                causes.Add(L(en, "Поврежден репозиторий WMI", "WMI Repository corruption detected"));
                AddUnique(p3Fix, L(en, "Восстанови базу WMI в cmd (Адм): winmgmt /salvagerepository", "Salvage WMI database in Admin CMD: winmgmt /salvagerepository"));
            }
            if (realVssProblem) {
                causes.Add(L(en,
                    "Массовые сбои службы теневого копирования VSS (" + d.VssErr14 + "x при активных точках отката)",
                    "Repeated Volume Shadow Copy (VSS) failures (" + d.VssErr14 + "x with System Restore enabled)"));
                AddUnique(p3Fix, L(en,
                    "Проверь квоту теневых копий: vssadmin list shadowstorage и перезапусти службу VSS (net stop vss && net start vss).",
                    "Check shadow storage quota (vssadmin list shadowstorage) and restart VSS (net stop vss && net start vss)."));
            }
        }
        if (d.TestSigningOn) {
            if (d.IsTweaked) {
                noise.Add(L(en,
                    "Активен тестовый режим ядра (testsigning / nointegritychecks) — учтён в Tweak-Aware, но часть защищённых приложений и модулей безопасности ядра может блокировать запуск.",
                    "Kernel Test Signing / nointegritychecks is active — recognized in Tweak-Aware, though some protected apps and kernel security modules may refuse to launch."));
            } else {
                softOnly = true;
                causes.Add(L(en,
                    "Включён тестовый режим подписи драйверов (testsigning / nointegritychecks в bcdedit)",
                    "Kernel Test Signing / disabled driver signature enforcement is active (bcdedit)"));
                AddUnique(p2Fix, L(en,
                    "Если не тестируешь неподписанные драйверы, выключи тестовый режим: bcdedit /set testsigning off && bcdedit /set nointegritychecks off",
                    "Unless testing unsigned drivers, disable test mode: bcdedit /set testsigning off && bcdedit /set nointegritychecks off"));
            }
        }

        // --- CASCADE 7: Network Forensics (Gateway vs 1.1.1.1 + Wi-Fi aware + TCP Auto-Tuning) ---
        if (ispOrVpnNetCascade) {
            noise.Add(L(en,
                "КРИМИНАЛИСТИКА СЕТИ: локальный шлюз отвечает идеально (" + d.NetGwPingMs + " мс, 0% потерь), а задержки/потери идут до 1.1.1.1 (" + d.NetPingMs + " мс, потери " + d.NetLossPct + "%) — сетевая карта ПК и роутер здоровы, проблема на стороне провайдера или VPN.",
                "NETWORK FORENSICS: local gateway is healthy (" + d.NetGwPingMs + " ms, 0% loss) while 1.1.1.1 shows latency/loss (" + d.NetPingMs + " ms, " + d.NetLossPct + "% loss) — PC NIC & local LAN are healthy; issue is on ISP or VPN side."));
        } else if (localLanLoss) {
            mediumIssue = true;
            causes.Add(L(en,
                "Потери пакетов уже до локального шлюза (" + d.NetGwLossPct + "%, пинг " + d.NetGwPingMs + " мс) — проблема внутри локальной сети/адаптера",
                "Packet loss already occurring to local gateway (" + d.NetGwLossPct + "%, avg " + d.NetGwPingMs + " ms) — local adapter or router link issue"));
            AddUnique(p4Fix, d.NetIsWifi
                ? L(en, "Для Wi-Fi: переключись на диапазон 5/6 ГГц, обнови драйвер Wi-Fi модуля, проверь уровень сигнала и отключи энергосбережение адаптера в Диспетчере устройств.", "For Wi-Fi: switch to 5/6 GHz band, update Wi-Fi drivers, verify signal strength, and disable adapter power saving in Device Manager.")
                : L(en, "Для Ethernet: проверь/замени патч-корд Cat5e/Cat6, переткни порт роутера и обнови драйвер сетевой карты.", "For Ethernet: inspect/replace the Cat5e/Cat6 cable, try another router port, and update NIC drivers."));
        }
        if (d.NetTcpAutoTuneDisabled) {
            softOnly = true;
            causes.Add(L(en,
                "Отключён TCP Window Auto-Tuning (Disabled) — сломанный сетевой твик, режущий скорость загрузок",
                "TCP Window Auto-Tuning is set to Disabled — broken network tweak that caps download throughput"));
            AddUnique(p4Fix, L(en,
                "Верни штатный TCP Auto-Tuning в cmd (Адм): netsh int tcp set global autotuninglevel=normal",
                "Restore standard TCP Auto-Tuning in Admin CMD: netsh int tcp set global autotuninglevel=normal"));
        }
        if (d.NetDiscardHigh) {
            softOnly = true;
            causes.Add(L(en,
                "Повышены счетчики сброшенных/ошибочных сетевых пакетов адаптера",
                "Elevated discarded/error packet counters on active network adapter"));
            AddUnique(p4Fix, d.NetIsWifi
                ? L(en, "Для Wi-Fi: обнови драйвер беспроводного адаптера, смени канал/диапазон роутера на 5/6 ГГц и отключи U-APSD/энергосбережение Wi-Fi.", "For Wi-Fi: update wireless drivers, move to a cleaner 5/6 GHz channel, and disable wireless power saving / MIMO power save.")
                : L(en, "Обнови драйвер Ethernet-карты, проверь патч-корд и отключи Energy-Efficient Ethernet (EEE) в свойствах адаптера.", "Update Ethernet NIC drivers, inspect patch cable, and disable Energy-Efficient Ethernet (EEE) in adapter properties."));
        }
        if (d.NetLinkCapped100 && !d.NetIsWifi) {
            mediumIssue = true;
            causes.Add(L(en,
                "Проводной Ethernet зажат на 100 Мбит/с (битая жила патч-корда или старый порт роутера)",
                "Wired Ethernet link capped at 100 Mbps (damaged cable pair or 100M router port)"));
            AddUnique(p4Fix, L(en,
                "Замени патч-корд на Cat5e/Cat6 (8 жил) или переткни кабель в гигабитный порт роутера.",
                "Swap to an 8-wire Cat5e/Cat6 cable or move to a Gigabit router port."));
        }
        if (d.NetWifiPowerThrottled) {
            softOnly = true;
            causes.Add(L(en,
                "Wi-Fi адаптер работает на заниженной скорости (" + d.NetWifiSpeedMbps + " Мбит/с) при активном энергосбережении (MIMO SMPS / отключение питания)",
                "Wi-Fi adapter is running at a reduced link speed (" + d.NetWifiSpeedMbps + " Mbps) with power-saving enabled (MIMO SMPS / Allow Power-Off)"));
            AddUnique(p4Fix, L(en,
                "Для разгона Wi-Fi: в свойствах адаптера (devmgmt.msc) поставь «Режим энергосбережения MIMO» = «Без SMPS» (No SMPS), сними галочку «Разрешить отключение этого устройства для экономии энергии» и проверь ширину канала 80/160 МГц на роутере.",
                "To unlock full Wi-Fi speed: in Device Manager (devmgmt.msc) set «MIMO Power Save Mode» to «No SMPS», uncheck «Allow the computer to turn off this device to save power», and verify 80/160 MHz channel width on your router."));
        }
        if (d.DnsMs >= 150) {
            softOnly = true;
            causes.Add(L(en,
                "Медленный отклик DNS (" + d.DnsMs + " мс — задержки открытия сайтов и лаунчеров)",
                "High DNS resolver latency (" + d.DnsMs + " ms — slows web & launcher lookups)"));
            AddUnique(p4Fix, L(en,
                "Пропиши быстрый DNS в настройках адаптера: 1.1.1.1 (Cloudflare) и 8.8.8.8 (Google).",
                "Switch adapter DNS to a faster resolver such as 1.1.1.1 (Cloudflare) or 8.8.8.8 (Google)."));
        }

        // --- CMOS / RTC / BATTERY / OVERLAYS / DPC / BOOTPART / WINSXS / XMP / TRIM / SPACE / POWER / PnP ---
        if (d.CmosDead) {
            urgentFault = true;
            if (d.IsLaptop) {
                causes.Add(L(en,
                    "Сброс часов RTC на дату BIOS/прошлую эпоху (на ноутбуке RTC часто питается от основной АКБ)",
                    "RTC clock reset to BIOS date/epoch (on laptops, RTC is often backed by the main battery)"));
                AddUnique(p1Fix, L(en,
                    "Проверь состояние основной батареи ноутбука и настройки BIOS/RTC (замена CR2032 нужна только при наличии отдельной батарейки на плате).",
                    "Check main laptop battery health and BIOS/RTC state (replace coin cell only if the board has a dedicated CR2032)."));
            } else {
                causes.Add(L(en,
                    "Сброс системных часов на дату BIOS/эпоху — разряжена батарейка CMOS (CR2032)",
                    "System clock reset to BIOS date/epoch — depleted motherboard CMOS battery (CR2032)"));
                AddUnique(p1Fix, L(en,
                    "Замени батарейку CR2032 на материнской плате (иначе будут сбрасываться XMP и настройки BIOS).",
                    "Replace the motherboard CR2032 CMOS coin cell to prevent BIOS & XMP profile resets."));
            }
        } else if (effCmosWarn) {
            softOnly = true;
            causes.Add(L(en,
                "Зафиксировано некратное отставание/сбой часов RTC после выключения",
                "Non-timezone-aligned RTC clock drift/jump detected after power-off"));
            AddUnique(p4Fix, d.IsLaptop
                ? L(en, "Проверь синхронизацию времени (w32tm /resync /force) и заряд основной батареи ноутбука.", "Resync time (w32tm /resync /force) and verify main laptop battery charge.")
                : L(en, "Проверь синхронизацию времени: w32tm /resync /force (на настольном ПК при повторе замени CR2032).", "Resync time (w32tm /resync /force); if drift recurs on a desktop, replace the CR2032 battery."));
        } else if (d.CmosTzConflict) {
            noise.Add(L(en,
                "Скачок системного времени кратен 30/60 минутам — это конфликт часовых поясов (Dual-boot UTC vs LocalTime / VPN / Time-Service), а не разряд батарейки CMOS.",
                "Clock jump is a multiple of 30/60 min — timezone conflict (Dual-boot UTC vs LocalTime / VPN / Time-Service), NOT a failing CMOS battery."));
        } else if (laptopRtcBenign) {
            noise.Add(L(en,
                "Разовый скачок часов RTC на ноутбуке при живой АКБ и чистом Time-Service — штатная корректировка после сна/разряда, не признак мертвой CR2032.",
                "Isolated RTC sync adjustment on a laptop with healthy battery & clean Time-Service — normal post-sleep resync, not a dead CMOS cell."));
        }

        if (d.OverlayCount >= 2 && string.IsNullOrEmpty(d.FaultOverlayDlls)) {
            softOnly = true;
            causes.Add(L(en,
                "Активно " + d.OverlayCount + " графических оверлея/хука одновременно (" + d.OverlayList + ") — риск микрофризов и вылетов без лога",
                d.OverlayCount + " concurrent graphics API overlays/hooks running (" + d.OverlayList + ") — risk of frame pacing stutter & silent crashes"));
            AddUnique(p4Fix, L(en,
                "Оставь 1 основной оверлей и отключи лишние хуки API (Discord/NVIDIA/Steam/RTSS/Overwolf), если замечаешь статтеры в играх.",
                "Keep a single primary overlay and disable overlapping API hooks (Discord/NVIDIA/Steam/RTSS/Overwolf) if games stutter."));
        }
        if (d.DpcPct >= 10.0 || d.InterruptPct >= 10.0) {
            mediumIssue = true;
            causes.Add(L(en,
                "Повышенные задержки ядра (% DPC: " + d.DpcPct + "%, % Interrupt: " + d.InterruptPct + "%) — возможны статтеры и треск звука",
                "Elevated kernel latency (% DPC: " + d.DpcPct + "%, % Interrupt: " + d.InterruptPct + "%) — risk of audio crackle & micro-stutter"));
            AddUnique(p2Fix, L(en,
                "Проведи замер в LatencyMon для поиска проблемного драйвера (часто " + (d.NetIsWifi ? "Wi-Fi" : "сеть") + ", аудио или энергосбережение PCIe).",
                "Run LatencyMon to pinpoint the offending driver (commonly " + (d.NetIsWifi ? "Wi-Fi" : "NIC") + ", audio APO, or PCIe power management)."));
        }
        if (d.BootPartLowSpace) {
            softOnly = true;
            causes.Add(L(en,
                "Мало свободного места (<50 МБ) на служебном разделе EFI или WinRE — риск сбоя обновлений Windows",
                "Low free space (<50 MB) on EFI System or WinRE partition — Windows cumulative updates may fail"));
            AddUnique(p3Fix, L(en,
                "Очисти неиспользуемые файлы шрифтов/прошивок на EFI или расширь раздел WinRE перед крупным обновлением ОС.",
                "Clean unused firmware/font files on EFI or expand the WinRE partition before major Windows updates."));
        }
        if (d.BatteryHealthPct >= 0 && d.BatteryHealthPct < 55.0) {
            mediumIssue = true;
            causes.Add(L(en,
                "Сильный износ батареи ноутбука (остаток емкости " + d.BatteryHealthPct + "%)",
                "Heavy laptop battery wear (remaining design capacity " + d.BatteryHealthPct + "%)"));
            AddUnique(p1Fix, L(en,
                "Запланируй замену АКБ ноутбука; если корпус вздувается — замени немедленно.",
                "Plan a laptop battery replacement; replace immediately if any chassis swelling is present."));
        } else if (d.BatteryHealthPct >= 55.0 && d.BatteryHealthPct < 88.0) {
            double wearB = Math.Round(100.0 - d.BatteryHealthPct, 1);
            noise.Add(L(en,
                "Износ АКБ ноутбука " + wearB + "% (остаток " + d.BatteryHealthPct + "%) — естественное старение литиевой батареи, на стабильность и FPS от сети никак не влияет.",
                "Laptop battery wear " + wearB + "% (" + d.BatteryHealthPct + "% health) — normal Li-ion aging; zero impact on AC stability or FPS."));
        }

        bool isGamerTweakBuild = (d.IsTweaked && (d.WuDisabled || !d.HvciOn) && (d.TelemetryOff || d.HibernationOff));
        if (winSxSActionable) {
            softOnly = true;
            if (isGamerTweakBuild && d.WinSxSTempMB >= 500.0 && !d.WinSxSAnalyzed) {
                causes.Add(L(en,
                    "Осознанный игровой твик-билд, но остался незачищенный хвост в WinSxS\\Temp (~" + Math.Round(d.WinSxSTempMB, 0) + " МБ, PFR:" + d.PendingFileRenameCount + ")",
                    "Intentional performance-tweaked build with residual servicing cache in WinSxS\\Temp (~" + Math.Round(d.WinSxSTempMB, 0) + " MB, PFR:" + d.PendingFileRenameCount + ")"));
                AddUnique(p4Fix, L(en,
                    "Для безопасной очистки WinSxS\\Temp (~" + Math.Round(d.WinSxSTempMB, 0) + " МБ): сделай shutdown /r /t 0, затем при необходимости dism /Online /Cleanup-Image /StartComponentCleanup",
                    "To safely reclaim WinSxS\\Temp (~" + Math.Round(d.WinSxSTempMB, 0) + " MB): run shutdown /r /t 0, then optionally dism /Online /Cleanup-Image /StartComponentCleanup"));
            } else {
                if (d.WinSxSTempMB >= 500.0) causes.Add(L(en, "Раздутая временная папка WinSxS\\Temp (~" + Math.Round(d.WinSxSTempMB, 0) + " МБ)", "Elevated servicing cache in WinSxS\\Temp (~" + Math.Round(d.WinSxSTempMB, 0) + " MB)"));
                else if (d.WinSxSNeedsClean) causes.Add(L(en, "DISM рекомендует очистку устаревших бэкапов в хранилище WinSxS", "DISM recommends cleaning superseded update backups in the WinSxS Component Store"));
                AddUnique(p4Fix, L(en,
                    "Выполни в cmd (Адм): dism /Online /Cleanup-Image /StartComponentCleanup для очистки устаревших бэкапов WinSxS.",
                    "Run in Admin CMD: dism /Online /Cleanup-Image /StartComponentCleanup to clear superseded WinSxS backups."));
            }
        }
        if (d.XmpWarn && !ramInstabilityCore) {
            mediumIssue = true;
            causes.Add(L(en,
                "ОЗУ " + d.RamDdrType + " работает на базовой частоте " + d.RamSpeedMHz + " МГц без профиля XMP/EXPO",
                d.RamDdrType + " RAM running at base JEDEC " + d.RamSpeedMHz + " MHz without XMP/EXPO profile"));
            AddUnique(p4Fix, L(en,
                "Включи профиль XMP / DOCP / EXPO в BIOS — это бесплатно добавит +8..15% к 1% Low FPS.",
                "Enable XMP / DOCP / EXPO in BIOS for a free +8–15% boost to 1% Low FPS."));
        }
        if (d.RamSticksCount == 1 && d.RamSlotsTotal >= 2) {
            mediumIssue = true;
            causes.Add(L(en,
                "Память работает в одноканальном режиме (1 планка из " + d.RamSlotsTotal + " слотов)",
                "Memory running in Single Channel mode (1 DIMM out of " + d.RamSlotsTotal + " slots)"));
            AddUnique(p4Fix, L(en,
                "Добавь вторую планку ОЗУ того же объема/частоты для двухканала — уберет микрофризы в играх.",
                "Install a matching second DIMM for Dual Channel bandwidth to eliminate CPU-bound micro-stutters."));
        }
        if (d.SsdTrimOff) {
            mediumIssue = true;
            causes.Add(L(en, "Отключен TRIM для SSD (ускоренный износ и просадка записи)", "SSD TRIM is disabled (accelerates NAND wear and write speed degradation)"));
            AddUnique(p4Fix, L(en, "Включи TRIM в cmd (Адм): fsutil behavior set DisableDeleteNotify 0", "Enable TRIM in Admin CMD: fsutil behavior set DisableDeleteNotify 0"));
        }
        if (d.SsdLowSpace) {
            softOnly = true;
            causes.Add(L(en,
                "Мало свободного места на системном разделе (" + d.SsdFreeC_GB + " ГБ / " + d.SsdFreeC_Pct + "%)",
                "Low free space on system volume C: (" + d.SsdFreeC_GB + " GB / " + d.SsdFreeC_Pct + "%)"));
            AddUnique(p4Fix, L(en,
                "Освободи на C: минимум 15–20% объема, чтобы не падал SLC-кэш SSD.",
                "Keep at least 15–20% free on C: to preserve SSD SLC write cache and reduce write amplification."));
        }
        if (d.PowerSaverOn) {
            mediumIssue = true;
            causes.Add(L(en,
                "Активна схема «Экономия энергии» — процессор искусственно режет частоты",
                "Power Saver plan is active — CPU boost clocks are throttled"));
            AddUnique(p4Fix, L(en,
                "Переключи питание на «Сбалансированная» или «Высокая производительность»: powercfg /setactive 381b4222-f694-41f0-9685-ff5bb260df2e",
                "Switch to Balanced or High Performance: powercfg /setactive 381b4222-f694-41f0-9685-ff5bb260df2e"));
        }
        if ((d.PendingReboot || d.UptimeDays >= 14) && !dirtyUptimeCascade) {
            softOnly = true;
            causes.Add(d.PendingReboot
                ? L(en, "В реестре висит незавершенная очередь перезагрузки (Pending Reboot)", "Pending Reboot flag active in registry (unfinished update/driver install)")
                : L(en, "Долгий аптайм ядра без чистой перезагрузки (" + d.UptimeDays + " дн)", "Extended kernel uptime without clean reboot (" + d.UptimeDays + " days)"));
            AddUnique(p2Fix, L(en, "Сделай чистую перезагрузку: shutdown /r /t 0", "Perform a clean reboot: shutdown /r /t 0"));
        }
        if (d.PnpBadCount > 0) {
            softOnly = true;
            causes.Add(L(en,
                "В Диспетчере устройств есть проблемные драйверы (" + d.PnpBadCount + " шт.)",
                "Device Manager reports " + d.PnpBadCount + " errored/degraded PnP device(s)"));
            AddUnique(p2Fix, L(en,
                "Открой devmgmt.msc и обнови/удали устройства с желтым треугольником из блока [8/12].",
                "Open devmgmt.msc and update/reinstall the flagged devices listed in [8/12]."));
        }

        // Phase 3 dependency guard: if Phase 1 has dying SSD or unstable RAM, explicitly warn before OS repair!
        if (hasPhase1DataOrRamRisk && p3Fix.Count > 0) {
            string pfx3 = L(en, "[ТОЛЬКО ПОСЛЕ ФАЗЫ 1 — сначала стабилизируй ОЗУ/SSD!] ", "[ONLY AFTER PHASE 1 — stabilize RAM/SSD first!] ");
            for (int i = 0; i < p3Fix.Count; i++) p3Fix[i] = pfx3 + p3Fix[i];
        }

        // Additional Noise Filter items
        if (vssIsBenign && d.VssErr14 > 0) {
            noise.Add(L(en,
                "Ошибки VSS (" + d.VssErr14 + "x) при 0 точек отката и здоровом WMI/SSD — штатная реакция фоновых задач на отключенную «Защиту системы», на работу ПК не влияет.",
                "VSS events (" + d.VssErr14 + "x) with 0 restore points & healthy WMI/SSD — benign background noise while System Restore is disabled."));
        }
        if (d.IsTweaked && d.SfcModified && !d.DismCorrupt) {
            noise.Add(L(en,
                "Измененные файлы SFC на твикнутой сборке при целом образе DISM — следствие ручных твиков/кастомных драйверов, не поломка Windows.",
                "Modified SFC hashes on a tweaked OS with clean DISM — expected result of manual tweaks/custom drivers, not OS corruption."));
        }
        if (d.IsTweaked && (d.WuDisabled || (!d.DefenderOn && !d.OtherAvPresent))) {
            noise.Add(L(en,
                "Отключенные Defender/Windows Update распознаны как осознанная настройка профиля TWEAK-AWARE (маркеров: " + d.TweakCount + ").",
                "Disabled Defender/Windows Update recognized as intentional TWEAK-AWARE configuration (" + d.TweakCount + " tweak markers)."));
        }
        if (d.BsodCount14 == 1 && d.BsodFresh48 == 0 && !urgentFault) {
            noise.Add(L(en,
                "Единичный старый BSOD (" + d.LastBsodHex + ", старше 48 ч) без повторов и при чистых датчиках — разовый сбой драйвера, можно просто наблюдать.",
                "Single older BSOD (" + d.LastBsodHex + ", >48h ago) with clean sensors and no recurrence — likely isolated driver fault; monitor only."));
        }
        if (d.WheaCorr14 > 0 && d.WheaCorrFresh48 == 0 && d.WheaUncorrectable == 0 && d.WheaId17Count < 10) {
            noise.Add(L(en,
                "Редкие старые исправленные события WHEA (" + d.WheaCorr14 + "x, за 48 ч — 0) — ошибок прямо сейчас нет, критичности не несут.",
                "Rare older corrected WHEA events (" + d.WheaCorr14 + "x, 0 in last 48h) — no active errors right now; non-critical."));
        }
        if (d.IgpuManuallyDisabled) {
            noise.Add(L(en,
                "Встроенное видеоядро отключено пользователем вручную в Диспетчере устройств (Код 22) — ошибки нет.",
                "Integrated GPU is manually disabled by the user in Device Manager (Code 22) — not a hardware fault."));
        }
        if (d.MpoDisabled) {
            noise.Add(L(en,
                "MPO отключён вручную (OverlayTestMode=5) — осознанный твик против мерцаний/TDR, вмешательство не требуется.",
                "MPO is disabled manually (OverlayTestMode=5) — intentional tweak against flicker/TDR; no action required."));
        }
        if (d.WuGpuDriverReplaced && !wuGpuCausedTrouble) {
            noise.Add(L(en,
                "Windows Update обновил видеодрайвер за последние 14 дн, но TDR и сбоев нет (0) — система работает стабильно, вмешательство не требуется.",
                "Windows Update updated the display driver within the last 14d with 0 TDRs/crashes — system is stable, no action needed."));
        }
        if (noise.Count == 0) {
            noise.Add(L(en,
                "Шумовых и ложноположительных срабатываний в журналах за 14 дней не обнаружено.",
                "No noisy or false-positive log entries detected in the 14-day window."));
        }

        // =====================================================================
        // 4. GAMING & LATENCY SCORE (0..100) — Jitter strictly informational (NO penalty!)
        // =====================================================================
        int gScore = 100;
        var gPros = new List<string>();
        var gCons = new List<string>();

        if (d.RamSticksCount >= 2) gPros.Add(L(en, "двухканал ОЗУ", "Dual-Channel RAM"));
        else if (d.RamSticksCount == 1 && d.RamSlotsTotal >= 2) { gScore -= 14; gCons.Add(L(en, "одноканал (-14)", "Single-Channel (-14)")); }

        if (d.XmpWarn) { gScore -= 10; gCons.Add(L(en, "нет XMP (-10)", "no XMP (-10)")); }
        else if (d.RamSpeedMHz > 0) gPros.Add(d.RamDdrType + " " + d.RamSpeedMHz + L(en, "МГц", "MHz"));

        if (d.RamReservedWarn) { gScore -= 8; gCons.Add(L(en, "резерв ОЗУ " + d.RamReservedGB + "ГБ (-8)", "reserved RAM " + d.RamReservedGB + "GB (-8)")); }

        if (d.OomCount14 > 0 && !oldOomHealthyPfGlobal) {
            gScore -= 12; gCons.Add(L(en, "OOM/мала подкачка (-12)", "OOM/low Pagefile (-12)"));
        } else if (!d.PageFileAutoManaged && d.PageFileAllocMB > 0 && d.PageFileAllocMB <= 4096 && d.RamTotalGB <= 16.5) {
            gScore -= 5; gCons.Add(L(en, "тесная подкачка 4ГБ (-5)", "tight 4GB Pagefile (-5)"));
        } else gPros.Add(L(en, "запас памяти OK", "commit headroom OK"));

        if (!d.HvciOn) gPros.Add(L(en, "HVCI выкл (макс FPS)", "HVCI off (max FPS)"));
        else if (d.CpuHasMbec) { gScore -= 1; gPros.Add("HVCI+MBEC (~1-2%)"); }
        else { gScore -= 6; gCons.Add(L(en, "HVCI без MBEC (-6)", "HVCI no-MBEC (-6)")); }

        if (d.PowerSaverOn) { gScore -= 16; gCons.Add(L(en, "Экономия энергии (-16)", "Power Saver (-16)")); }

        if (d.MonitorReset60) { gScore -= 16; gCons.Add(L(en, "экран на 60Гц (-16)", "display at 60Hz (-16)")); }
        else if (d.PrimaryMonitorHz >= 120) gPros.Add(d.PrimaryMonitorHz + L(en, "Гц экран", "Hz display"));
        if (d.MonitorMixedHz) { gScore -= 3; gCons.Add(L(en, "разные Гц (-3)", "mixed Hz (-3)")); }

        if (d.GpuPciBottleneck) { gScore -= 14; gCons.Add("PCIe x" + d.GpuPciCurWidth + " (-14)"); }
        else if (d.GpuPciCurWidth > 0) gPros.Add("PCIe x" + d.GpuPciCurWidth);

        if (d.WheaId17Count >= 20) { gScore -= 14; gCons.Add(L(en, "шторм WHEA17 (-14)", "WHEA17 storm (-14)")); }
        if (d.GpuTdr14 > 0 || d.GpuErrCode != 0 || d.LiveKernelWatchdog14 > 0) { gScore -= 12; gCons.Add(L(en, "TDR/GPU сбой (-12)", "TDR/GPU fault (-12)")); }
        if (hasRealThermal) { gScore -= 12; gCons.Add(L(en, "лимиты ID37/нагрев (-12)", "ID37 limits/heat (-12)")); }
        if (hasKernelLeak) { gScore -= 9; gCons.Add(L(en, "утечка пула (-9)", "pool leak (-9)")); }
        if (d.DpcPct >= 10.0 || d.InterruptPct >= 10.0) { gScore -= 8; gCons.Add(L(en, "высокий DPC (-8)", "high DPC (-8)")); }

        // Network in OS Gaming Readiness: zero penalty for ISP/VPN latency when local gateway is clean (<5ms, 0% loss)
        if (localLanLoss) { gScore -= 15; gCons.Add(L(en, "потери LAN " + d.NetGwLossPct + "% (-15)", "LAN loss " + d.NetGwLossPct + "% (-15)")); }
        else if (d.NetLossPct >= 5 && d.NetGwPingMs < 0) { gScore -= 15; gCons.Add(L(en, "потери пинга " + d.NetLossPct + "% (-15)", "packet loss " + d.NetLossPct + "% (-15)")); }
        else if (ispOrVpnNetCascade) { gPros.Add(L(en, "локалка/шлюз чисты (задержки у провайдера/VPN)", "local LAN/gateway clean (ISP/VPN latency)")); }
        else if (d.NetLinkCapped100 && !d.NetIsWifi) { gScore -= 7; gCons.Add(L(en, "линк 100Мбит (-7)", "100Mbps link (-7)")); }
        else if (d.NetPingMs >= 75 && d.NetGwPingMs < 0) { gScore -= 6; gCons.Add(L(en, "пинг " + d.NetPingMs + "мс (-6)", "ping " + d.NetPingMs + "ms (-6)")); }
        else if (d.NetPingMs >= 0 && d.NetLossPct == 0) gPros.Add(L(en, "пинг " + d.NetPingMs + "мс/0% потерь", "ping " + d.NetPingMs + "ms / 0% loss"));
        if (d.NetWifiPowerThrottled) { gScore -= 5; gCons.Add(L(en, "Wi-Fi энергосбережение (-5)", "Wi-Fi power saving (-5)")); }

        if (d.NetTcpAutoTuneDisabled) { gScore -= 4; gCons.Add(L(en, "TCP Auto-Tuning выкл (-4)", "TCP Auto-Tuning off (-4)")); }
        if (d.SysCrashFresh) { gScore -= 12; gCons.Add(L(en, "краши ОС (-12)", "OS crashes (-12)")); }
        else if (d.AppCrashFresh48 >= 3) { gScore -= 5; gCons.Add(L(en, "фоновые краши (-5)", "bg crashes (-5)")); }

        if (d.RebarOn) gPros.Add(L(en, "ReBAR вкл", "ReBAR on"));
        else if (isIntelArcNoRebar) { gScore -= 20; gCons.Add(L(en, "Intel Arc без ReBAR (-20)", "Intel Arc no ReBAR (-20)")); }
        if (d.GpuBasicDisplay) { gScore -= 40; gCons.Add(L(en, "нет видеодрайвера (-40)", "no GPU driver (-40)")); }
        if (gScore < 10) gScore = 10;
        if (gScore > 100) gScore = 100;
        r.GamingScore = gScore;

        if (gScore >= 90) r.GamingTag = L(en, "ОПТИМАЛЬНО (НЕТ УЗКИХ МЕСТ)", "OPTIMAL (NO BOTTLENECKS)");
        else if (gScore >= 78) r.GamingTag = L(en, "ОТЛИЧНО (МАЛЫЙ РЕЗЕРВ)", "EXCELLENT (MINOR ROOM)");
        else if (gScore >= 64) r.GamingTag = L(en, "ХОРОШО (ЕСТЬ ПОТЕРИ ОС)", "GOOD (SOME OS OVERHEAD)");
        else if (gScore >= 45) r.GamingTag = L(en, "РИСК МИКРОФРИЗОВ", "STUTTER RISK");
        else r.GamingTag = L(en, "СИЛЬНЫЕ УЗКИЕ МЕСТА", "SEVERE BOTTLENECKS");

        string prosTxt = gPros.Count > 0 ? (L(en, "Плюсы: ", "Pros: ") + string.Join(", ", gPros.GetRange(0, Math.Min(4, gPros.Count)).ToArray())) : "";
        string consTxt = gCons.Count > 0 ? (L(en, "Минусы: ", "Penalties: ") + string.Join(", ", gCons.ToArray())) : L(en, "Тормозящих факторов не найдено!", "No gaming bottlenecks detected!");
        r.GamingSummary = string.IsNullOrEmpty(prosTxt) ? consTxt : (prosTxt + " | " + consTxt);

        // =====================================================================
        // 5. 6-12 MONTH RESOURCE FORECAST
        // =====================================================================
        var forecast = new List<string>();
        if (!string.IsNullOrEmpty(d.SsdSummaryList)) {
            string[] diskEntries = d.SsdSummaryList.Split(new char[] { ';' }, StringSplitOptions.RemoveEmptyEntries);
            foreach (string de in diskEntries) {
                string[] f = de.Split('|');
                if (f.Length >= 6) {
                    string dName = f[0], dBus = f[1];
                    int dWear = -1; int.TryParse(f[2], out dWear);
                    int dPoh  = 0;  int.TryParse(f[3], out dPoh);
                    int dRErr = 0;  int.TryParse(f[4], out dRErr);
                    int dUnc  = 0;  int.TryParse(f[5], out dUnc);
                    bool dHealthBad = (f.Length >= 7 && f[6] == "1");
                    bool dNvmeFail  = (f.Length >= 8 && f[7] == "1");
                    uint dRealloc = 0, dPending = 0, dSataUnc = 0;
                    if (f.Length >= 12) {
                        uint.TryParse(f[8], out dRealloc);
                        uint.TryParse(f[9], out dPending);
                        uint.TryParse(f[10], out dSataUnc);
                    }
                    bool thisCrit = (dUnc > 0 || dHealthBad || dNvmeFail || dPending > 0 || dSataUnc > 0 ||
                                     dRealloc >= 10 || (dRealloc > 0 && (d.SsdIoTotal14 > 0 || d.SsdDirtyBit)));
                    bool thisReallocWarn = (!thisCrit && dRealloc >= 1 && dRealloc <= 9);
                    string outlook;
                    if (thisCrit)
                        outlook = L(en, "ВЫСОКИЙ РИСК ОТКАЗА (0–3 мес.) — срочный бэкап и замена.", "HIGH FAILURE RISK (0–3 mo) — urgent backup and replacement.");
                    else if (thisReallocWarn)
                        outlook = L(en, "Ранний износ NAND (Reallocated=" + dRealloc + ", Pending=0) — сохраняй бэкап и следи, чтобы счётчик 0x05 не рос.", "Early NAND wear (Reallocated=" + dRealloc + ", Pending=0) — keep backups current and monitor that 0x05 does not climb.");
                    else if (dWear >= 85)
                        outlook = L(en, "Ресурс TBW близок к исчерпанию (остаток " + (100 - dWear) + "%) — замена в горизонте 6–12 мес.", "TBW endurance nearly exhausted (" + (100 - dWear) + "% left) — plan replacement within 6–12 mo.");
                    else if (dWear >= 55)
                        outlook = L(en, "Запас ресурса умеренный (износ " + dWear + "%, " + dPoh + " ч) — спокойно прослужит еще 2–3+ года.", "Moderate endurance left (wear " + dWear + "%, " + dPoh + " h) — comfortably 2–3+ years remaining.");
                    else if (dWear >= 0)
                        outlook = L(en, "Отличный запас прочности (износ " + dWear + "%, " + dPoh + " ч, Uncorrected=0) — уверенно 3–5+ лет.", "Excellent endurance margin (wear " + dWear + "%, " + dPoh + " h, Uncorrected=0) — easily 3–5+ years.");
                    else
                        outlook = L(en, "SMART здоров (" + dPoh + " ч, Uncorrected=0) — рисков на 12 мес. не просматривается.", "SMART healthy (" + dPoh + " h, Uncorrected=0) — no risks projected for next 12 mo.");
                    forecast.Add("SSD \"" + dName + "\" (" + dBus + "): " + outlook);
                }
            }
        }
        if (forecast.Count == 0) {
            forecast.Add(L(en, "Накопитель: ", "Storage: ") + (hasRealDataSignal
                ? L(en, "требуется бэкап и контроль состояния в ближайшие недели.", "backup recommended; monitor health closely over the next weeks.")
                : L(en, "критических рисков по ресурсу на ближайшие 6–12 мес. нет.", "no critical endurance risks projected for the next 6–12 mo.")));
        }
        if (d.IsLaptop && d.BatteryHealthPct >= 0) {
            double proj12 = Math.Max(0.0, Math.Round(d.BatteryHealthPct - 6.5, 0));
            string cycPart = (d.BatteryCycles > 0) ? (", " + d.BatteryCycles + L(en, " циклов", " cycles")) : "";
            string batState = (d.BatteryHealthPct < 55.0)
                ? L(en, "рекомендуется замена в ближайшие 3–6 мес.", "replacement recommended within 3–6 mo.")
                : L(en, "прогноз через 12 мес. ~" + proj12 + "% емкости — для работы от сети и умеренной автономности хватит.", "projected ~" + proj12 + "% capacity in 12 mo — sufficient for AC use & moderate mobility.");
            forecast.Add(L(en, "АКБ ноутбука (", "Laptop Battery (") + d.BatteryHealthPct + "%" + cycPart + "): " + batState);
        }
        string osOutlook;
        if (d.DismCorrupt || d.WmiBroken || d.BsodCount14 >= 2)
            osOutlook = L(en, "Сборка Windows требует точечного ремонта (DISM/WMI/анализ BSOD), иначе стабильность продолжит падать.", "Windows installation requires targeted repair (DISM/WMI/BSOD analysis) to prevent further instability.");
        else if (!d.DeepRan)
            osOutlook = L(en, "Быстрый режим (DISM/SFC пропущены): явных сбоев ядра нет, для полной гарантии на 12 мес. прогони скан с галочкой DISM + SFC.", "Fast mode (DISM/SFC skipped): no active kernel faults seen; run with DISM + SFC enabled for full 12-month OS verification.");
        else if (isGamerTweakBuild)
            osOutlook = L(en, "Игровой твик-билд (DISM OK, WMI OK, 0 BSOD) стабилен на 12+ мес.; достаточно периодически чистить WinSxS\\Temp и следить за драйверами GPU.", "Tweaked gaming build (DISM OK, WMI OK, 0 BSOD) looks solid for 12+ mo; maintain GPU drivers and occasional WinSxS cleanup.");
        else
            osOutlook = L(en, "Текущая установка Windows 11 стабильна (база DISM/WMI здорова) — переустановка ОС в ближайшие 12 мес. не требуется.", "Current Windows 11 install is healthy (DISM/WMI intact) — no OS reinstall needed in the next 12 mo.");
        forecast.Add(L(en, "Стабильность ОС: ", "OS Stability: ") + osOutlook);

        // =====================================================================
        // 6. FINAL HEALTH INDEX (0..100), ACTION PLAN & TRIAGE PLAYBOOK OUTPUT
        // =====================================================================
        double weightedRisk = 0.32 * r.RiskHardware + 0.25 * r.RiskData + 0.20 * r.RiskStability + 0.13 * r.RiskOs + 0.10 * r.RiskPerformance;
        int maxRisk = Math.Max(r.RiskHardware, Math.Max(r.RiskData, Math.Max(r.RiskStability, Math.Max(r.RiskOs, r.RiskPerformance))));
        int score = (int)Math.Round(100.0 - (0.65 * weightedRisk + 0.35 * maxRisk));

        if (!hasRealHwSignal && !hasRealDataSignal && !urgentFault && !d.DismCorrupt && !d.WmiBroken) {
            if (score < 82 && !mediumIssue) score = 84;
            else if (score < 74) score = 76;
        }
        int cleanTarget = (d.DeepRan && covPct == 100) ? 96 : 92;
        if (d.StandardCritCount == 0 && d.StandardWarnCount == 0 && score < cleanTarget) score = cleanTarget;
        if ((!d.DeepRan || covPct < 100) && score > 92) score = 92;
        if (anyDiskReallocWarn && !ssdMediaFail && score > 83) score = 83;
        if (urgentFault && score > 52) score = 52;
        if (score < 5) score = 5;
        if (score > 100) score = 100;
        r.HealthScore = score;

        int totalFixes = p1Fix.Count + p2Fix.Count + p3Fix.Count + p4Fix.Count;
        if (urgentFault || maxRisk >= 80 || score <= 48) {
            r.SeverityLevel = 4;
            r.Tag = L(en, "КРИТИЧНО — ДЕЙСТВУЙ", "CRITICAL — ACT NOW");
            r.NeedActionTitle = L(en, "НУЖНО ВМЕШАТЕЛЬСТВО: ДА (высокий реальный риск)", "ACTION REQUIRED: YES (high real risk)");
        } else if (maxRisk >= 62 || score <= 66) {
            r.SeverityLevel = 3;
            r.Tag = L(en, "ВЫСОКИЙ РИСК", "HIGH RISK");
            r.NeedActionTitle = L(en, "НУЖНО ВМЕШАТЕЛЬСТВО: ДА (реальная проблема, не откладывай)", "ACTION REQUIRED: YES (real issue — address promptly)");
        } else if (mediumIssue || maxRisk >= 42 || score <= 79) {
            r.SeverityLevel = 2;
            r.Tag = L(en, "УМЕРЕННЫЙ РИСК", "MODERATE RISK");
            r.NeedActionTitle = L(en, "НУЖНО ВМЕШАТЕЛЬСТВО: РЕКОМЕНДУЕТСЯ (есть узкие места/риски)", "ACTION: RECOMMENDED (bottlenecks or stability nuances found)");
        } else if (softOnly || totalFixes > 0 || d.StandardWarnCount > 0 || score < 93) {
            r.SeverityLevel = 1;
            bool hasHwMarker = (hasRealHwSignal || hasRealDataSignal);
            if (hasHwMarker) {
                r.Tag = L(en, "НИЗКИЙ РИСК (НАБЛЮДАТЬ)", "LOW RISK (MONITOR)");
                r.NeedActionTitle = L(en, "НУЖНО ВМЕШАТЕЛЬСТВО: НАБЛЮДАТЬ (есть ранние маркеры железа/диска)", "ACTION: MONITOR (early hardware/storage wear markers detected)");
            } else {
                r.Tag = L(en, "НИЗКИЙ РИСК (СОФТ)", "LOW RISK (SOFTWARE)");
                r.NeedActionTitle = L(en, "НУЖНО ВМЕШАТЕЛЬСТВО: ПО ЖЕЛАНИЮ (железо здорово, мелкий тюнинг ОС)", "ACTION: OPTIONAL (hardware healthy, minor OS tuning)");
            }
        } else {
            r.SeverityLevel = 0;
            r.Tag = d.DeepRan ? L(en, "РЕАЛЬНО ЗДОРОВ", "TRULY HEALTHY") : L(en, "ЗДОРОВ (БЫСТРЫЙ СКАН)", "HEALTHY (FAST SCAN)");
            r.NeedActionTitle = d.DeepRan
                ? L(en, "НУЖНО ВМЕШАТЕЛЬСТВО: НЕТ — ПК в отличном состоянии", "ACTION REQUIRED: NONE — PC is in excellent shape")
                : L(en, "НУЖНО ВМЕШАТЕЛЬСТВО: НЕТ (проверенные модули чисты, часть проверок пропущена)", "ACTION REQUIRED: NONE (checked modules clean; some checks skipped)");
        }

        if (causes.Count == 0) {
            if (covPct < 100) {
                r.Essence = L(en,
                    "Проверенные подсистемы чисты, скрытых каскадов не найдено (полнота аудита " + covPct + "%: пропущены " + string.Join(", ", skippedList.ToArray()) + ").",
                    "All executed diagnostic checks passed with no cascading issues (audit coverage " + covPct + "%: skipped " + string.Join(", ", skippedList.ToArray()) + ").");
            } else if (isGamerTweakBuild) {
                r.Essence = L(en,
                    "Осознанный игровой твик-билд на полностью здоровом железе; критичных сбоев, утечек и аппаратных рисков нет.",
                    "Intentional performance-tweaked build on fully healthy hardware; zero critical faults, leaks, or hardware risks.");
            } else {
                r.Essence = L(en,
                    "Все 12 подсистем (SSD, CPU/WHEA, GPU, ОЗУ, питание, сеть, WMI и Windows) пройдены полностью и здоровы — скрытых каскадных проблем не найдено.",
                    "All 12 subsystems (SSD, CPU/WHEA, GPU, RAM, power, network, WMI & Windows) completed cleanly — no cascading issues detected.");
            }
        } else {
            string pfx = (!hasRealHwSignal && !hasRealDataSignal)
                ? L(en, "Железо полностью здорово; выявлены только софтовые/настроечные факторы: ", "Hardware is completely healthy; only software/config factors found: ")
                : "";
            r.Essence = pfx + string.Join(" • ", causes.GetRange(0, Math.Min(3, causes.Count)).ToArray());
        }

        // ActionPlan strictly takes highest priority step from top active phase
        if (p1Fix.Count > 0) r.ActionPlan = p1Fix[0];
        else if (p2Fix.Count > 0) r.ActionPlan = p2Fix[0];
        else if (p3Fix.Count > 0) r.ActionPlan = p3Fix[0];
        else if (p4Fix.Count > 0) r.ActionPlan = p4Fix[0];
        else r.ActionPlan = L(en, "Вмешательство не требуется — система стабильна.", "No action required — system is healthy.");

        var critAll = new List<string>();
        critAll.AddRange(p1Fix); critAll.AddRange(p2Fix); critAll.AddRange(p3Fix);
        if (critAll.Count == 0) critAll.Add(L(en, "Критических угроз нет — срочный ремонт или замена комплектующих не требуются.", "No critical threats — no urgent hardware repair or replacement needed."));
        var optAll = new List<string>(p4Fix);
        if (optAll.Count == 0) optAll.Add(L(en, "Обязательной оптимизации не требуется — система настроена сбалансированно.", "No mandatory optimization required — the system is well-balanced."));

        r.RootCauses        = causes.ToArray();
        r.Phase1Fixes       = p1Fix.ToArray();
        r.Phase2Fixes       = p2Fix.ToArray();
        r.Phase3Fixes       = p3Fix.ToArray();
        r.Phase4Fixes       = p4Fix.ToArray();
        r.CriticalFixes     = critAll.ToArray();
        r.OptimizationFixes = optAll.ToArray();
        r.NoiseFilter       = noise.ToArray();
        r.ForecastLines     = forecast.ToArray();

        var ui = new List<string>();
        ui.Add(r.AuditCoverageLine);
        ui.Add(L(en, "СУТЬ: ", "CORE SUMMARY: ") + r.Essence);
        ui.Add(L(en, "ОПТИМИЗАЦИЯ ОС ПОД ИГРЫ (", "OS GAMING READINESS (") + r.GamingScore + "/100 — " + r.GamingTag + "): " + r.GamingSummary);
        ui.Add("");
        if (p1Fix.Count + p2Fix.Count + p3Fix.Count + p4Fix.Count == 0) {
            ui.Add(L(en, "[ПЛАН ДЕЙСТВИЙ — TRIAGE PLAYBOOK]", "[ACTION PLAYBOOK — TRIAGE]"));
            ui.Add("  • " + L(en, "Критических угроз и обязательных исправлений не найдено.", "No critical threats or mandatory fixes needed."));
        } else {
            if (p1Fix.Count > 0) {
                ui.Add(L(en, "[ФАЗА 1: СПАСЕНИЕ ДАННЫХ И СТАБИЛИЗАЦИЯ ЖЕЛЕЗА]", "[PHASE 1: DATA RESCUE & HARDWARE STABILIZATION]"));
                foreach (string s in p1Fix) ui.Add("  • " + s);
            }
            if (p2Fix.Count > 0) {
                ui.Add(L(en, "[ФАЗА 2: ЧИСТЫЙ СТАРТ И БАЗОВЫЙ СЛОЙ ДРАЙВЕРОВ]", "[PHASE 2: CLEAN REBOOT & DRIVER BASELINE]"));
                foreach (string s in p2Fix) ui.Add("  • " + s);
            }
            if (p3Fix.Count > 0) {
                ui.Add(L(en, "[ФАЗА 3: РЕМОНТ ОС И ФАЙЛОВОЙ СИСТЕМЫ]", "[PHASE 3: OS & FILESYSTEM REPAIR]"));
                foreach (string s in p3Fix) ui.Add("  • " + s);
            }
            if (p4Fix.Count > 0) {
                ui.Add(L(en, "[ФАЗА 4: ОПТИМИЗАЦИЯ, СЕТЬ И FPS]", "[PHASE 4: OPTIMIZATION, NETWORK & FPS]"));
                foreach (string s in p4Fix) ui.Add("  • " + s);
            }
        }
        ui.Add(L(en, "[ФИЛЬТР ШУМА — НА ЧТО МОЖНО СМЕЛО ЗАБИТЬ]", "[NOISE FILTER: SAFE TO IGNORE]"));
        foreach (string s in noise) ui.Add("  • " + s);
        ui.Add(L(en, "[ПРОГНОЗ РЕСУРСА НА 6–12 МЕС.]", "[6–12 MONTH RESOURCE FORECAST]"));
        foreach (string s in forecast) ui.Add("  • " + s);
        r.UiFullReport = string.Join("\r\n", ui.ToArray());

        var log = new List<string>();
        log.Add("=====================================================================================");
        log.Add(L(en, "  [ИИ-АНАЛИТИК v5.7.2 GLOBAL] ЭКСПЕРТНЫЙ РАЗБОР (ОЗУ-ДВИЖОК, 0 БАЙТ НА ДИСКЕ)", "  [AI ANALYST v5.7.2 GLOBAL] EXPERT CORRELATION REPORT (IN-MEMORY ENGINE, 0 BYTES ON DISK)"));
        log.Add("=====================================================================================");
        log.Add("  " + r.AuditCoverageLine);
        log.Add(string.Format(L(en, "  Профиль (Persona):   {0} — {1}", "  Hardware Persona:    {0} — {1}"), r.PersonaName, r.PersonaDetail));
        log.Add(string.Format(L(en, "  ИИ-Индекс здоровья:  {0}/100  [{1}]", "  AI Health Index:     {0}/100  [{1}]"), r.HealthScore, r.Tag));
        log.Add(string.Format(L(en, "  Оптимизация ОС под игры: {0}/100  [{1}]", "  OS Gaming Readiness:     {0}/100  [{1}]"), r.GamingScore, r.GamingTag));
        log.Add("    -> " + r.GamingSummary);
        log.Add(string.Format(L(en, "  Вектор рисков (MLP): Железо {0}% | Данные {1}% | Стабильность {2}% | Скорость {3}% | ОС {4}%", "  MLP Risk Vector:     Hardware {0}% | Data {1}% | Stability {2}% | Perf {3}% | OS {4}%"),
            r.RiskHardware, r.RiskData, r.RiskStability, r.RiskPerformance, r.RiskOs));
        log.Add(L(en, "  Вердикт: ", "  Verdict: ") + r.NeedActionTitle);
        log.Add(L(en, "  Суть:    ", "  Summary: ") + r.Essence);
        log.Add(L(en, "  Шаг #1:  ", "  Top Step:") + " " + r.ActionPlan);
        log.Add("-------------------------------------------------------------------------------------");
        if (p1Fix.Count + p2Fix.Count + p3Fix.Count + p4Fix.Count == 0) {
            log.Add(L(en, "  [ПЛАН ДЕЙСТВИЙ — TRIAGE PLAYBOOK]", "  [ACTION PLAYBOOK — TRIAGE]"));
            log.Add("    • " + L(en, "Критических угроз и обязательных исправлений не найдено.", "No critical threats or mandatory fixes needed."));
        } else {
            if (p1Fix.Count > 0) {
                log.Add(L(en, "  [ФАЗА 1: СПАСЕНИЕ ДАННЫХ И СТАБИЛИЗАЦИЯ ЖЕЛЕЗА]", "  [PHASE 1: DATA RESCUE & HARDWARE STABILIZATION]"));
                foreach (string s in p1Fix) log.Add("    • " + s);
            }
            if (p2Fix.Count > 0) {
                log.Add(L(en, "  [ФАЗА 2: ЧИСТЫЙ СТАРТ И БАЗОВЫЙ СЛОЙ ДРАЙВЕРОВ]", "  [PHASE 2: CLEAN REBOOT & DRIVER BASELINE]"));
                foreach (string s in p2Fix) log.Add("    • " + s);
            }
            if (p3Fix.Count > 0) {
                log.Add(L(en, "  [ФАЗА 3: РЕМОНТ ОС И ФАЙЛОВОЙ СИСТЕМЫ]", "  [PHASE 3: OS & FILESYSTEM REPAIR]"));
                foreach (string s in p3Fix) log.Add("    • " + s);
            }
            if (p4Fix.Count > 0) {
                log.Add(L(en, "  [ФАЗА 4: ОПТИМИЗАЦИЯ, СЕТЬ И FPS]", "  [PHASE 4: OPTIMIZATION, NETWORK & FPS]"));
                foreach (string s in p4Fix) log.Add("    • " + s);
            }
        }
        log.Add(L(en, "  [ФИЛЬТР ШУМА — НА ЧТО МОЖНО СМЕЛО ЗАБИТЬ]", "  [NOISE FILTER: SAFE TO IGNORE]"));
        foreach (string s in noise) log.Add("    • " + s);
        log.Add(L(en, "  [ПРОГНОЗ РЕСУРСА НА 6–12 МЕС.]", "  [6–12 MONTH RESOURCE FORECAST]"));
        foreach (string s in forecast) log.Add("    • " + s);
        log.Add("=====================================================================================");
        r.LogLines = log.ToArray();

        return r;
    }
}
"@

$LangDict = @{
    RU = @{
        'WinTitle' = "PC Health Monitor v5.7.2 GLOBAL — Полный аудит железа, ядра, Windows 11 и ИИ-вердикт"
        'SubHeader_Default' = "Комплексная диагностика железа, шин PCIe, экранов, ядра, WMI/NTFS/VSS + авто-уборка логов и ИИ-оценка"
        'SubHeader_Sys' = "{0} {1} ({2}) | {3} (Build {4})"
        'Form_Laptop' = "Ноутбук"
        'Form_PC' = "ПК"
        'Profile_Waiting' = "ПРОФИЛЬ: ОЖИДАНИЕ"
        'Profile_Analyzing' = "АНАЛИЗ ПРОФИЛЯ..."
        'Profile_Tweaked' = "TWEAK-AWARE ({0})"
        'Profile_Stock' = "STOCK WINDOWS"
        'ZeroBloatBadge' = "ZERO-BLOAT MODE"
        'LangTip' = "Мгновенное переключение языка интерфейса и отчёта (RU / EN) без повторного сканирования"
        'CardTip' = "Кликни, чтобы отфильтровать лог по этому модулю (повторный клик вернёт весь отчёт)"
        'C1_Title' = "SSD, TRIM, 4K И NTFS"
        'C2_Title' = "CPU, МИКРОКОД И WHEA"
        'C3_Title' = "GPU, PCIe И ЭКРАНЫ (ГЦ)"
        'C4_Title' = "ОЗУ, XMP И УТЕЧКИ (GDI)"
        'C5_Title' = "ТИХИЕ КРАШИ (ID 1000/1002)"
        'C6_Title' = "БАТАРЕЯ, ПИТАНИЕ, АПТАЙМ"
        'C7_Title' = "BIOS, CMOS И BSOD (14 ДН)"
        'C8_Title' = "СЕТЬ (LINK/DNS) И PnP"
        'C9_Title' = "ЗАЩИТА, HVCI И ОБНОВЛ."
        'C10_Title' = "WMI, СЧЕТЧИКИ И VSS"
        'C11_Title' = "WINSXS И ОЧЕРЕДЬ РЕБУТА"
        'C12_Title' = "WINDOWS (DISM / SFC)"
        'C1_Ph' = "Циклы P/E, скорость, PCIe, Dirty Bit"
        'C2_Ph' = "Микрокод, DPC/ISR, WHEA (14 дн)"
        'C3_Ph' = "HAGS/MPO/VRR, PCIe, TDR, Гц"
        'C4_Ph' = "XMP, подкачка, Pool, Handles/GDI"
        'C5_Ph' = "Топ-3 крашей (14д) + оверлеи API"
        'C6_Ph' = "Износ АКБ, схема, Fast Startup"
        'C7_Ph' = "TPM, ReBAR, RTC/время, BugCheck"
        'C8_Ph' = "Скорость линка, DNS, MTU, PnP"
        'C9_Ph' = "AV, HVCI(MBEC), BitLocker, WU"
        'C10_Ph' = "База WMI, точки отката, VSS (14 дн)"
        'C11_Ph' = "Pending Reboot, объём WinSxS"
        'C12_Ph' = "Хранилище DISM и файлы SFC"
        'F1_Name' = "[1/12] SSD, TRIM, 4K, EFI/WinRE и NTFS"
        'F2_Name' = "[2/12] CPU, микрокод, DPC/ISR и WHEA"
        'F3_Name' = "[3/12] GPU, игровой стек Win11, PCIe и экраны"
        'F4_Name' = "[4/12] ОЗУ, каналы, XMP, подкачка и утечки"
        'F5_Name' = "[5/12] Тихие краши (1000/1002) и оверлеи API"
        'F6_Name' = "[6/12] Батарея, питание, S0/S3 и блокировки сна"
        'F7_Name' = "[7/12] BIOS, RTC/CMOS, BSOD и Minidump"
        'F8_Name' = "[8/12] Сеть (Link, DNS, MTU, пакеты, прокси) и PnP"
        'F9_Name' = "[9/12] Защита, HVCI (MBEC), BitLocker и обновления"
        'F10_Name' = "[10/12] WMI, счётчики PerfOS и VSS"
        'F11_Name' = "[11/12] WinSxS и очередь перезагрузки"
        'F12_Name' = "[12/12] Целостность Windows (DISM / SFC)"
        'Filter_Info' = "Фильтр: {0}  (повторный клик по карточке или «Показать всё» вернёт полный отчёт)"
        'Filter_Pending' = "Данные модуля {0} ещё собираются или проверка ещё не запускалась..."
        'Filter_NeedScan' = "Сначала запусти проверку, чтобы фильтровать лог по карточкам."
        'Btn_ShowAll' = "Показать всё"
        'Btn_Start' = "Запустить проверку"
        'Btn_AiShow' = "ИИ-Анализ"
        'Btn_AiHide' = "Скрыть ИИ"
        'Btn_AiTip' = "Включить нейро-оценку реальной критичности по собранным данным (0 байт на диске)"
        'Btn_AiCloseTip' = "Скрыть плашку ИИ-анализа"
        'Btn_Clean' = "Очистить Temp и CBS"
        'Btn_Save' = "Сохранить"
        'Btn_Copy' = "Копировать"
        'Chk_SsdBench' = "Тест SSD (64 МБ)"
        'Chk_Deep' = "DISM + SFC + WinSxS"
        'Chk_AiAuto' = "Авто ИИ-вердикт"
        'Footer_Text' = "Авто-уборка (Zero-Bloat): временные файлы SSD/АКБ и свежие логи DISM/SFC/CBS удаляются автоматически. ИИ работает в ОЗУ (0 байт на диске)."
        'Banner_WaitTag' = "ВЕРДИКТ"
        'Banner_WaitTitle' = "Запусти полную проверку v5.7.2 GLOBAL — 12 модулей, авто-уборка логов и опциональный ИИ-вердикт"
        'Banner_WaitSub' = "По умолчанию выводятся системные ошибки и статусы. Расширенный нейро-анализ включается кнопкой «ИИ-Анализ», язык — кнопкой 🌐 RU | EN."
        'Banner_ScanTag' = "СКАНИРОВАНИЕ"
        'Banner_ScanTitle' = "Идёт комплексный аудит по 12 модулям (окно логов 14 дней)..."
        'Banner_ScanSub' = "После DISM/SFC свежие временные файлы и логи будут удалены автоматически."
        'Banner_CritTag' = "ТРЕБУЕТСЯ ВМЕШАТЕЛЬСТВО"
        'Banner_CritTitle' = "Обнаружены критические или свежие проблемы!"
        'Banner_WarnTag' = "ЕСТЬ ЗАМЕЧАНИЯ"
        'Banner_WarnTitle' = "Срочная замена железа не требуется, но есть пункты для внимания"
        'Banner_OkTag' = "ВСЁ В НОРМЕ"
        'Banner_OkTitle' = "Все 12 модулей диагностики пройдены идеально — замена комплектующих не требуется"
        'Banner_OkSubStock' = "Железо, шины PCIe, экраны, NTFS, WMI, VSS, пулы ядра и Windows 11 чисты за последние 14 дней."
        'Banner_OkSubTweak' = "Железо, шины PCIe, экраны, NTFS, WMI, VSS, пулы ядра и Windows 11 чисты за 14 дней (профиль Tweak-Aware: ручные твики учтены)."
        'Banner_OkTitleFast' = "Проверенные модули в норме — критичных проблем не найдено (быстрый режим)"
        'Banner_OkSubFast' = "Выполненные проверки чисты за 14 дн; пропущено: {0}."
        'Ai_ScoreFmt' = "ИИ-ИНДЕКС: {0}/100"
        'Ai_GamingFmt' = "ОС / ИГРЫ: {0}/100"
        'Ai_RisksFmt' = "Риски (MLP): Железо {0}% | Данные {1}% | Стабильность {2}% | Скорость {3}% | ОС {4}%"
        'Ai_CovFmt' = "АУДИТ: {0}%"
        'Ai_DoneStatus' = "ИИ-анализ завершён (работает в ОЗУ, 0 байт на диске)."
        'Progress_Ready' = "Готов к работе. Нажми «Запустить проверку»."
        'Progress_Done' = "Готово! Логи DISM/SFC убраны автоматически. Для нейро-разбора нажми «ИИ-Анализ»."
        'Progress_Copied' = "Полный отчёт скопирован в буфер обмена."
        'Progress_CopyBusy' = "Буфер обмена временно занят другим приложением — попробуй ещё раз."
        'Clean_Title' = "Очистить Temp и логи CBS/DISM"
        'Clean_Prompt' = "Безопасно очистить временные файлы и архивы логов на диске C:?`r`n`r`nБудет выполнено:`r`n• Очистка %TEMP% (кроме текущего процесса утилиты)`r`n• Очистка C:\Windows\Temp`r`n• Удаление архивов CbsPersist_*.cab/.log и dism.log`r`n`r`nСлужбы обслуживания, WinSxS, личные файлы, программы, реестр и твики НЕ затрагиваются."
        'Clean_Running' = "Очистка %TEMP%, C:\Windows\Temp и логов CBS/DISM..."
        'Clean_LogLine' = "[ОЧИСТКА] Удалено объектов: {0} | Освобождено: ~{1} МБ | Свободно на C: {2} ГБ"
        'Clean_DoneBar' = "Очистка завершена: освобождено ~{0} МБ. Свободно на C: {1} ГБ."
        'Clean_DoneMsg' = "Очистка завершена!`r`nУдалено объектов: {0}`r`nОсвобождено: ~{1} МБ`r`nСвободно на C: {2} ГБ"
        'Clean_DoneTitle' = "Готово"
        'Clean_ErrMsg' = "Ошибка очистки: {0}"
        'Save_Title' = "Отчёт сохранён"
        'Save_Msg' = "Подробный отчёт сохранён на Рабочий стол:`r`n{0}"
        'Save_ErrTitle' = "Ошибка сохранения"
        'Save_ErrMsg' = "Не удалось сохранить отчёт: {0}"
        'Err_Title' = "Ошибка"
        'Err_UiInit' = "Ошибка запуска интерфейса:`r`n{0}"
        'Err_CsCompile' = "Ошибка компиляции нативных модулей C#:`r`n{0}"
        'St_Wait' = "Ожидание"
        'St_Queue' = "В очереди"
        'St_Analyzing' = "Анализ..."
        'St_Checking' = "Проверка..."
        'St_Ok' = "В норме"
        'St_Perfect' = "Идеально"
        'St_Clean' = "Чисто"
        'St_Stable' = "Стабильно"
        'St_Warn' = "Внимание"
        'St_Crit' = "Критично"
        'St_Err' = "Ошибка"
        'St_TweakOk' = "Норма (Твик)"
        'St_Skipped' = "Пропущено"
        'St_CheckLog' = "Проверь лог"
        'St_NoReplace' = "Замена не требуется"
        'St_Default' = "По умолч."
        'St_On' = "Вкл"
        'St_Off' = "Выкл"
        'St_Yes' = "ДА"
        'St_No' = "Нет"
        'St_None' = "нет"
        'St_NA' = "н/д"
        'St_OnVal' = "Вкл ({0})"
        'St_OffVal' = "ВЫКЛ ({0})"
        'St_FastMode' = "Быстрый режим"
        'St_Active' = "Активна"
        'St_Disabled' = "Отключена"
        'St_Manual' = "Вручную"
        'St_Auto' = "Авто"
        'St_Running' = "Работает"
        'St_Stopped' = "Остановлена"
        'St_Fail' = "СБОЙ"
        'St_Present' = "есть"
        'Plan_Balanced' = "Сбалансированная"
        'Plan_HighPerf' = "Высокая производительность"
        'Plan_PowerSaver' = "Экономия энергии"
        'Plan_Ultimate' = "Максимальная производительность"
        'Plan_Standard' = "Стандартная"
        'Step_0' = "[0/12] Определение профиля системы (Tweak-Aware)..."
        'Step_1' = "[1/12] Аудит SSD: циклы, SMART, TRIM, 4K, PCIe, EFI/WinRE, NTFS и логи (14 дн)..."
        'Step_1b' = "[1/12] Тест скорости и контроля перезаписи диска C: (64 МБ)..."
        'Step_2' = "[2/12] Проверка CPU, микрокода, DPC/ISR, троттлинга и шины WHEA (14 дн)..."
        'Step_3' = "[3/12] Проверка GPU, игрового стека Win11, PCIe, TDR (14 дн) и экранов..."
        'Step_4' = "[4/12] Проверка ОЗУ, каналов, XMP/EXPO, подкачки, пула ядра и Handles/GDI..."
        'Step_5' = "[5/12] Поиск тихих крашей (1000/1002 за 14 дн) и конфликтов оверлеев..."
        'Step_6' = "[6/12] Проверка батареи, схемы питания, режима сна S0/S3 и блокировок..."
        'Step_7' = "[7/12] Проверка BIOS, RTC/CMOS, сбоев времени, BSOD и Minidump (14 дн)..."
        'Step_8' = "[8/12] Расширенный аудит сети (Link, MTU, пакеты, EEE, DNS, прокси) и PnP..."
        'Step_9' = "[9/12] Аудит защиты (AV), изоляции ядра HVCI (MBEC), BitLocker и обновлений..."
        'Step_10' = "[10/12] Проверка базы WMI, счётчиков PerfOS и точек восстановления / VSS (14 дн)..."
        'Step_11' = "[11/12] Проверка очередей перезагрузки (Pending Reboot) и объёма WinSxS..."
        'Step_11b' = "[11/12] Анализ хранилища WinSxS (DISM /AnalyzeComponentStore)... ~15 сек"
        'Step_12a' = "[12/12] Шаг 1/2: Проверка хранилища Windows (DISM /ScanHealth)... 2-3 мин"
        'Step_12b' = "[12/12] Шаг 2/2: Проверка системных файлов (SFC /verifyonly)... 2-3 мин"
        'Step_12c' = "[12/12] Авто-уборка временных файлов и раздутых логов DISM/SFC/CBS..."
        'Log_Banner1' = "  PC HEALTH MONITOR v5.7.2 GLOBAL — ПОЛНЫЙ АУДИТ: {0}"
        'Log_Banner2' = "  Режим: Zero-Bloat | Окно журналов: 14 дн (свежие <=48 ч) | Авто-уборка DISM/SFC: ВКЛ"
        'L0_Hdr' = "[0/12] ПРОФИЛЬ СИСТЕМЫ (TWEAK-AWARE ДЕТЕКТОР)"
        'L0_Tweaked' = "  Режим: TWEAK-AWARE (маркеров оптимизации: {0})"
        'L0_Markers' = "  Маркеры: {0}"
        'L0_Policy' = "  Ручные твики ОС отмечаются как «Норма (Твик)», аппаратные сбои оцениваются строго."
        'L0_Stock' = "  Режим: STOCK WINDOWS (маркеров оптимизации: {0})"
        'TM_Tel' = "Телеметрия отключена"
        'TM_Def' = "Defender отключен вручную"
        'TM_Wu' = "Центр обновлений (wuauserv) отключен"
        'TM_Vbs' = "VBS/HVCI отключены в реестре"
        'TM_Plan' = "Кастомная схема питания ({0})"
        'TM_Hib' = "Гибернация отключена"
        'TM_Mitig' = "Митигации Spectre/Meltdown отключены"
        'TM_Prio' = "Кастомный Win32PrioritySeparation={0}"
        'TM_Bcd' = "Настроены таймеры ядра (bcdedit)"
        'TM_SysMain' = "Служба SysMain отключена"
        'TM_Tweaker' = "Следы твикера/кастомной сборки"
        'TM_Mpo' = "MPO отключён вручную (OverlayTestMode=5)"
        'TM_TestSign' = "Тестовый режим ядра ({0})"
        'L1_Hdr' = "[1/12] НАКОПИТЕЛИ, SSD И ФАЙЛОВАЯ СИСТЕМА NTFS (ОКНО ЛОГОВ: 14 ДНЕЙ)"
        'L1_Trim' = "  [TRIM] NTFS = {0} | ReFS = {1}"
        'L1_TrimWarn' = "    [ВНИМАНИЕ] TRIM отключен! SSD будет терять скорость и быстрее изнашиваться."
        'L1_4kBad' = "  [4K Alignment] [ВНИМАНИЕ] Смещённые разделы с ФС: {0}"
        'L1_4kOk' = "  [4K Alignment] OK — все разделы с ФС ({0} шт.) ровно выровнены по 4K (служебные MSR/EFI/Recovery пропущены: {1})."
        'L1_BootParts' = "  [Загрузчик EFI / WinRE] {0}"
        'L1_BootLowFlag' = " [<50 МБ — риск сбоя обновлений!]"
        'L1_BootItem' = "{0} (Disk{1}): {2}/{3} МБ{4}"
        'L1_DirtyBad' = "  [NTFS Dirty Bit] [КРИТИЧНО] Активен флаг «Грязный том» на: {0} — требуется chkdsk!"
        'L1_DirtyOk' = "  [NTFS Dirty Bit] OK — прямо сейчас все NTFS-тома чистые."
        'L1_IoSum' = "  [Логи I/O и NTFS (14 дн)] Всего: {0} (за 48 ч: {1}) | Последнее: {2}"
        'L1_IoDet' = "    Детали: {0}"
        'L1_IoCrit' = "    [КРИТИЧНО] Свежие (<=48 ч) или повторяющиеся (>=3) ошибки диска/NTFS!"
        'L1_IoWarn' = "    [ВНИМАНИЕ] Единичное старое событие (2-14 дн назад, посл.: {0}). Текущее состояние томов чистое."
        'L1_IoOk' = "  [Логи I/O и NTFS (14 дн)] OK — 0 ошибок disk / stornvme / storahci / Ntfs за последние 14 дней."
        'L1_NvmePci' = "  [NVMe PCIe] {0} : Gen{1} x{2} (макс. Gen{3} x{4}){5}"
        'L1_NvmeCapW' = " [ЗАЖАТ ПО ЛИНИЯМ!]"
        'L1_NvmeCapG' = " [Ограничен слотом Gen{0}]"
        'L1_DiskLine' = "  Диск #{0}: {1} ({2} ГБ | {3}/{4}) — {5}"
        'L1_DiskWear' = "    Износ циклов (P/E / TBW): {0}% (остаток {1}%)"
        'L1_DiskWearNA' = "    Износ циклов (P/E / TBW): н/д (контроллер SATA не отдаёт ресурс в OS API)"
        'L1_DiskPoh' = "Наработка: {0} ч (~{1} сут.)"
        'L1_DiskTmp' = "Темп.: {0}°C"
        'L1_DiskErrs' = "Ошибки R={0}(неиспр.{1})/W={2}(неиспр.{3})"
        'L1_DiskMeta' = "    {0}"
        'L1_NvmeRaw' = "    [NVMe Raw SMART] CriticalWarning={0} | MediaErrors={1} | Запас ячеек={2}% (порог {3}%) | Износ={4}% | Записано={5} ТБ"
        'L1_SataRaw' = "    [SATA Raw SMART] Reallocated(05)={0} | Pending(C5)={1} | Uncorrectable(C6)={2} | UDMA CRC(C7)={3}{4}"
        'L1_SataCrcNote' = " [ошибки кабеля/порта SATA!]"
        'R_SataMedia' = "битые сектора SATA (05/C5/C6)"
        'R_SataCable' = "ошибки SATA-кабеля UDMA CRC ({0})"
        'R_SataReallocWarn' = "SATA Reallocated(05)={0} (наблюдать)"
        'L1_SmartFail' = "  [КРИТИЧНО] SMART PredictFailure = TRUE!"
        'L1_VolLine' = "  Том {0}: — {1} | Свободно {2} из {3} ГБ ({4}%){5}"
        'L1_VolLow' = " [МАЛО МЕСТА!]"
        'L1_CacheLine' = "  Кэш и логи на C: Temp={0} МБ | WinTemp={1} МБ | Логи CBS={2} МБ (всего ~{3} МБ)"
        'L1_BenchLine' = "  Тест скорости C: (Direct I/O 64 МБ, удалён): R={0} МБ/с | W={1} МБ/с | 4K={2} IOPS ({3} мс) | Верификация: {4}"
        'L1_BenchSkip' = "  [ИНФО] Тест скорости C: пропущен ({0})"
        'L1_VerifyFail' = "ОШИБКА!"
        'C1_WearShort' = "Износ {0}%"
        'C1_DirtyOk' = "Dirty:OK"
        'C1_DirtyBad' = "Dirty:СБОЙ"
        'C1_OkVerdict' = "Сейчас чисто, ошибок за 14д нет"
        'C1_CritVerdict' = "Срочно: {0}"
        'C1_SumCrit' = "Срочно проверить/заменить ({0})"
        'C1_ErrDet' = "Сбой чтения дисков"
        'R_TrimOff' = "отключен TRIM"
        'R_BootLow' = "мало места на {0} ({1}МБ)"
        'R_4kBad' = "кривое 4K"
        'R_Dirty' = "Dirty Bit ({0})"
        'R_DiskFresh' = "свежий сбой диска {0}"
        'R_DiskRep' = "{0} сбоев I/O/NTFS за 14д"
        'R_DiskOld' = "Сейчас чисто, сбой в логе {0}"
        'R_Wear' = "износ {0}%"
        'R_SsdHot' = "перегрев SSD {0}°C"
        'R_SsdWarm' = "нагрев SSD {0}°C"
        'R_SmartErr' = "ошибки SMART"
        'R_RwErr' = "ошибки R/W"
        'R_NvmeSpare' = "NVMe запас ячеек {0}%"
        'R_LowSpace' = "мало места {0}:"
        'R_VerifyFail' = "ошибка верификации записи"
        'R_NvmeSlow' = "просадка NVMe"
        'R_SsdSlow' = "низкая скорость SSD"
        'L2_Hdr' = "[2/12] ПРОЦЕССОР (CPU), ОХЛАЖДЕНИЕ И ОШИБКИ ШИНЫ WHEA (ОКНО: 14 ДНЕЙ)"
        'L2_Model' = "  Модель: {0} ({1}C/{2}T) | Частота: {3}/{4} МГц | Загр.: {5}%"
        'L2_UcBios' = "  [Микрокод и BIOS] Ревизия микрокода: {0} | BIOS: {1} от {2} | {3}{4}"
        'L2_MbecYes' = "MBEC: Да"
        'L2_MbecNo' = "MBEC: Нет (старая архит.)"
        'L2_UcWarn' = " [ВНИМАНИЕ: устаревший микрокод Intel 13/14 Gen (<0x12B) — рекомендуется обновить BIOS до 0x12B / 0x12F для полного фикса Vmin Shift!]"
        'L2_Kp86' = "  [Термоотрубы Kernel-Power 86/87/88 (14 дн)] {0}{1}"
        'L2_Kp86Crit' = "    [КРИТИЧНО] Зафиксировано аварийное отключение питания от критического перегрева!"
        'C2_Kp86St' = "Термоотруб!"
        'C2_Kp86Act' = "Аварийный перегрев KP86 ({0}x, {1})"
        'L2_Dpc' = "  [Задержки ядра] % DPC Time: {0}% | % Interrupt Time: {1}%{2}"
        'L2_DpcWarn' = " [ПОВЫШЕНО — возможны статтеры ядра/треск звука!]"
        'L2_Acpi' = "  Датчик ACPI ThermalZone: {0}°C"
        'L2_Throt' = "  Ограничение мощности/ACPI CPU (14 дн, ID 37): {0}{1}"
        'L2_LatestTail' = " (посл.: {0})"
        'L2_WheaSum' = "  [WHEA (14 дн)] Неисправимых (ID 18/46/Крит): {0} | Исправленных (ID 17/19): {1} (за 48 ч: {2}) | PCIe ID 17: {3}"
        'L2_WheaStorm' = "{0}+ (ШТОРМ!)"
        'L2_WheaLast' = "    Последнее событие WHEA: {0}"
        'L2_WheaRow' = "    - {0} | ID {1} ({2}): {3}"
        'L2_Whea17Warn' = "    [ВАЖНО] Спам WHEA ID 17 вызывает плавающую мышь, треск звука и микрофризы! Проверь слот GPU/SSD, райзер, БП или PCIe ASPM."
        'C2_OkVerdict' = "Ошибок WHEA за 14д нет"
        'C2_CritSt' = "Крит. WHEA"
        'C2_CritAct' = "Неисправимая ошибка ({0}) — проверь CPU/андервольт!"
        'C2_FreshSt' = "Свежий WHEA"
        'C2_FreshAct' = "Массовые ошибки за 48ч ({0} шт., {1})"
        'C2_Corr48St' = "WHEA: {0} (48ч)"
        'C2_Corr48Act' = "Свежее испр. событие {0} (наблюдать)"
        'C2_Corr14St' = "WHEA: {0} (14д)"
        'C2_Corr14Act' = "Сейчас чисто, сбой в логе {0}"
        'C2_DpcSt' = "Высокий DPC"
        'C2_DpcAct' = "DPC {0}% / ISR {1}% — проверь драйверы"
        'C2_UcSt' = "Старый м/код"
        'C2_UcAct' = "Микрокод {0} — обнови BIOS (Intel 13/14G)"
        'C2_HotSt' = "Нагрев CPU"
        'C2_HotAct' = "Чистка СО и замена термопасты"
        'C2_PwrLimSt' = "Лимит CPU (ID 37)"
        'C2_PwrLimAct' = "Ограничение питания/ACPI ({0}x) — проверь БП/схему питания"
        'C2_LoadShort' = "Загр.{0}%"
        'C2_DetFmt' = "{0} | ID17:{1} | WHEA:{2} (48ч:{3}) | DPC:{4}%"
        'C2_ErrDet' = "Сбой чтения CPU"
        'L3_Hdr' = "[3/12] ВИДЕОКАРТА (GPU), ЛИНИИ PCIe И ГЕРЦОВКА МОНИТОРОВ (WinAPI)"
        'L3_Adapter' = "  Адаптер: {0} | Статус: {1} (Код {2}) | Драйвер: {3} ({4})"
        'L3_PciLine' = "    Шина PCIe: Gen{0} x{1} (макс. Gen{2} x{3}){4}"
        'L3_PciDrop' = " [ВНИМАНИЕ! Сброс линий x{0} вместо x{1}]"
        'L3_PciMob' = " [Мобильная шина x{0}]"
        'L3_NvLine' = "  NVIDIA ({0}): {1} | Загр. {2}% | VRAM {3}/{4} МБ | {5}/{6} МГц | Троттл: {7}"
        'L3_NvSleep' = "сон"
        'L3_NvPci' = "    PCIe (NVML): Gen{0} x{1} (макс. Gen{2} x{3})"
        'L3_Wddm' = "  WDDM (AMD/Intel/NVIDIA): 3D={0}% | VRAM={1} МБ"
        'L3_MonHdr' = "  [Экраны / Герцовка WinAPI] Подключено активных экранов: {0}"
        'L3_MonItem' = "    - {0} {1}: {2}x{3} @ {4} Гц (макс. режим: {5} Гц){6}"
        'L3_MonPrim' = "[Основной]"
        'L3_MonSec' = "[Доп.]"
        'L3_MonReset' = " [ВНИМАНИЕ! СБРОС ДО {0} Гц при поддержке {1} Гц!]"
        'L3_MonMixed' = "    [ИНФО] Разные герцовки мониторов ({0}) — при видео на 60 Гц экране возможны микрофризы DWM."
        'L3_Win11Stack' = "  [Игровой стек Win11] HAGS: {0} | MPO: {1} | Game Mode: {2} | VRR: {3} | Оконные игры: {4}"
        'L3_MpoOff' = "Откл. вручную"
        'L3_MpoOn' = "Вкл (по умолч.)"
        'L3_FlipOn' = "Вкл (Flip Model)"
        'L3_TdrSum' = "  [Сбои видеодрайвера (14 дн)] TDR (4101): {0} | Крит. ошибки (nvlddmkm 14/153, AMD, Intel): {1} (за 48 ч: {2}){3}"
        'L3_Code22Note' = "    [ИНФО] Встроенный видеоадаптер отключён вручную (Код 22) — ошибкой не считается."
        'L3_BasicDisp' = "  [Видеодрайвер] [КРИТИЧНО] Активен базовый драйвер Microsoft Basic Display Adapter (basicdisplay.sys) — установи официальный драйвер GPU!"
        'L3_WuSwapWarn' = "  [Windows Update GPU] [ВНИМАНИЕ] За последние 14 дн WU тихо обновил видеодрайвер ({0}) при наличии сбоев/TDR!"
        'L3_WuSwapOk' = "  [Windows Update GPU] За последние 14 дн WU обновил видеодрайвер ({0}), но сбоев/TDR нет (система стабильна)."
        'C3_BasicSt' = "Нет драйвера"
        'C3_BasicAct' = "Установи официальный драйвер GPU (Basic Display)"
        'L3_LastTail' = " | Посл.: {0}"
        'L3_MpoTip' = "    [Подсказка] Включён MPO — при мерцаниях в браузере/играх или частых TDR его иногда отключают (OverlayTestMode=5)."
        'L3_TdrOff' = "  [TdrLevel] [ВНИМАНИЕ] TdrLevel=0 — восстановление видеодрайвера отключено вручную (система не будет писать ID 4101 и зависнет наглухо при сбое GPU)!"
        'R_TdrOff' = "отключён TDR (TdrLevel=0)"
        'L3_LiveKrGpu' = "  [LiveKernelReports GPU/WATCHDOG (14 дн)] Найдено дампов: {0} ({1} | посл.: {2})"
        'R_LiveKrGpu' = "LiveKernel WATCHDOG ({0})"
        'C3_CodeSt' = "Код ошибки {0}"
        'C3_CodeAct' = "Сбой GPU/драйвера (DDU или сервис)"
        'C3_CritSt' = "Сбои GPU"
        'C3_ErrDet' = "Сбой чтения GPU"
        'R_GpuHot' = "перегрев GPU"
        'R_Mon60' = "экран сброшен на 60 Гц!"
        'R_MonMix' = "разные Гц ({0})"
        'R_TdrFresh' = "свежие/частые TDR ({0})"
        'R_DrvErr' = "сбой драйвера {0}"
        'L4_Hdr' = "[4/12] ОПЕРАТИВНАЯ ПАМЯТЬ (ОЗУ), XMP/EXPO, ПУЛ ЯДРА И УТЕЧКИ HANDLES / GDI"
        'L4_RamSum' = "  ОЗУ: {0} / {1} ГБ ({2}%) | Режим: {3} | Слоты: {4} из {5}"
        'L4_ChSingle' = "Single Channel (одноканал)"
        'L4_ChQuad' = "Quad Channel ({0} пл.)"
        'L4_ChDual4' = "Dual Channel (4 планки, 2DPC)"
        'L4_ChDual' = "Dual Channel (двухканал)"
        'L4_ChMulti' = "Многоканальный ({0} пл.)"
        'L4_Stick' = "    {0}: {1} ГБ {2} @ {3} МГц (SPD: {4}) | {5} {6}"
        'L4_XmpWarn' = "  [XMP/EXPO] {0} @ {1} МГц — проверь профиль XMP/EXPO в BIOS!"
        'L4_XmpJedec' = "  [XMP/EXPO] {0} @ {1} МГц — базовая JEDEC ноутбука (норма)"
        'L4_XmpOk' = "  [XMP/EXPO] OK — {0} @ {1} МГц."
        'L4_RamJedecOk' = "  [ОЗУ / JEDEC] OK — штатная частота {0} @ {1} МГц."
        'L4_CompSys' = "  [Сжатие и кэш] Memory Compression: {0} | SysMain (Superfetch): {1}"
        'L4_SvcFmt' = "{0} ({1})"
        'L4_NoSvc' = "Нет службы"
        'L4_PfOff' = "ОТКЛЮЧЕН"
        'L4_PfAuto' = "Авто (По выбору системы)"
        'L4_PfManRange' = "Ручной ({0}–{1} МБ)"
        'L4_PfSys' = "По выбору системы"
        'L4_PfMan' = "Ручной"
        'L4_OomPf' = "  [Виртуальная память / OOM] OOM ID 2004 (14 дн): {0}{1} | Pagefile: {2} | Режим: {3}"
        'L4_PfSize' = "{0} МБ (пик сессии {1} МБ)"
        'L4_PfZero' = "0 МБ"
        'L4_Pool' = "  [Пул ядра] Non-Paged Pool: {0} МБ | Paged Pool: {1} МБ (норма Non-Paged <1500 МБ)"
        'L4_MemDiag' = "  [Ошибки диагностики ОЗУ (14 дн)] {0} (посл.: {1})"
        'L4_Handles' = "  [Дескрипторы ядра] Всего Handles: {0} (~{1}K, норма <180K) | GDI: {2} | USER: {3}"
        'L4_TopH' = "    Топ-3 по Handles: {0}"
        'L4_TopG' = "    Топ-3 по GDI:     {0} (лимит процесса: 10000)"
        'C4_OkAct' = "Утечек и ошибок нет"
        'C4_RamErrSt' = "Ошибки ОЗУ"
        'C4_RamErrAct' = "Сбой ОЗУ ({0}) — MemTest86!"
        'C4_PoolSt' = "Утечка пула"
        'C4_PoolAct' = "Non-Paged Pool {0} МБ — утечка драйвера!"
        'C4_HdlSt' = "Утечка Handles"
        'C4_HdlAct' = "Перегруз дескрипторов ({0})"
        'C4_DetFmt' = "{0} ГБ ({1}%) | Pool:{2}МБ | {3}"
        'C4_ErrDet' = "Сбой чтения ОЗУ"
        'R_PoolHigh' = "пул ядра {0} МБ"
        'R_LeakProc' = "утечка: {0}"
        'R_OomShort' = "OOM ID 2004: {0} ({1})"
        'R_PfOff' = "выкл. подкачка"
        'R_XmpCheck' = "проверить XMP/EXPO"
        'R_SingleCh' = "одноканал/мало ОЗУ"
        'L4_HwResWarn' = "  [Hardware Reserved RAM] [ВНИМАНИЕ] Установлено: {0} ГБ | Доступно ОС: {1} ГБ | Зарезервировано аппаратно: {2} ГБ (порог >{3} ГБ) — проверь посадку планок/сокет или bcdedit truncatememory!"
        'L4_HwResOk' = "  [Hardware Reserved RAM] OK — установлено: {0} ГБ | доступно ОС: {1} ГБ | резерв: {2} ГБ."
        'R_HwRes' = "апп. резерв ОЗУ {0} ГБ"
        'L5_Hdr' = "[5/12] ТИХИЕ КРАШИ И ЗАВИСАНИЯ ПРОГРАММ/СЛУЖБ (14 ДНЕЙ: ID 1000 / 1002)"
        'L5_Sum' = "  Всего за 14 дн: крашей (ID 1000) = {0} | зависаний (ID 1002) = {1} | За 48 ч: {2}{3}"
        'L5_TopHdr' = "  Топ-3 самых нестабильных процессов (14 дн):"
        'L5_TopItem' = "    - {0,-26} всего: {1,3} (48ч: {2}, краши: {3}, завис.: {4}{6} | посл.: {5})"
        'L5_ModDll' = ", модуль: {0}"
        'L5_Clean' = "  [OK] Тихих падений и зависаний программ/служб за последние 14 дней не зафиксировано."
        'L5_OvNone' = "не обнаружены"
        'L5_OvWarn' = "  [Оверлеи и хуки API] [ВНИМАНИЕ] Одновременно активно {0}: {1}"
        'L5_OvNote' = "    Пояснение: наложение нескольких хуков (DirectX/Vulkan) часто вызывает статтеры и тихие вылеты игр без записи в журнал."
        'L5_OvOk' = "  [Оверлеи и хуки API] OK — активно {0} ({1})."
        'C5_OkAct' = "За 14 дн крашей не было"
        'C5_FreshSt' = "Свежие ({0}/48ч)"
        'C5_FreshAct' = "14д: {0} | Виновник: {1} ({2}x, {3})"
        'C5_WarnSt' = "Сбои: {0} (14д)"
        'C5_WarnAct' = "Главный: {0} ({1}x, посл. {2})"
        'C5_OldSt' = "Единичные ({0})"
        'C5_OldAct' = "Сейчас чисто, сбой в логе {0} ({1})"
        'C5_OvSt' = "Оверлеи ({0})"
        'C5_OvAct' = "Конфликт хуков: {0}"
        'C5_DetFmt' = "14д: {0} (48ч:{1}) | Оверлеи:{2}"
        'C5_ErrDet' = "Сбой чтения AppLog"
        'L6_Hdr' = "[6/12] БАТАРЕЯ, СХЕМА ПИТАНИЯ, FAST STARTUP И АПТАЙМ ЯДРА"
        'L6_PlanLine' = "  Схема питания: {0} | Fast Startup: {1} | Аптайм ядра: {2}"
        'L6_FsOn' = "Вкл (гибридный сон)"
        'L6_FsOff' = "Выкл (чистые старты)"
        'L6_UptimeFmt' = "{0}д {1}ч {2}м"
        'L6_Cycles' = "{0} циклов"
        'L6_NoCycles' = "циклы не отдаются EC"
        'L6_BatLine' = "  АКБ ({0}): Заряд {1}% | {2}/{3} mWh | Здоровье {4}% (износ {5}%) | {6}"
        'L6_BatNoCap' = "  АКБ: Заряд {0}% (ёмкость mWh не отдаётся)"
        'L6_SleepLine' = "  [Сон и блокировки] Режим сна: {0} | Блокировки (powercfg /requests): {1}"
        'L6_SleepS0' = "Modern Standby (S0 Low Power Idle)"
        'L6_SleepS3' = "Классический сон (S3)"
        'L6_BlkNone' = "Нет (сон не блокируется)"
        'L6_BlkSome' = "Активно {0} -> {1}"
        'C6_AcSt' = "От сети"
        'C6_BatSt' = "АКБ {0}%"
        'C6_ChgSt' = "Заряд {0}%"
        'C6_BatDet' = "Износ {0}% | Аптайм {1}"
        'C6_UpDet' = "Аптайм {0}"
        'C6_BatRep' = "Рекомендуется замена АКБ"
        'C6_ErrDet' = "Сбой аудита питания"
        'R_UptimeLong' = "аптайм {0} дн (нужен ребут)"
        'R_BatHeavy' = "сильный износ АКБ ({0}%)"
        'R_BatMod' = "умеренный износ АКБ ({0}%)"
        'L7_Hdr' = "[7/12] BIOS, БАТАРЕЙКА CMOS (CR2032) И РАСШИФРОВКА BSOD (ОКНО: 14 ДНЕЙ)"
        'L7_Board' = "  Плата: {0} {1} | BIOS: {2} ({3})"
        'L7_Tech' = "  [Технологии BIOS] {0}"
        'L7_TechFmt' = "TPM:{0} | SB:{1} | ReBAR:{2} | VT:{3}"
        'L7_RebarOn' = "Вкл ({0}ГБ)"
        'L7_RebarOnMb' = "Вкл ({0}МБ)"
        'L7_RtcOk' = "OK (сбросов питания RTC за 14 дн нет)"
        'L7_RtcReset' = "СБРОС ЧАСОВ В {0} ГОД ({1}) — {2}!"
        'L7_RtcHintLap' = "сбой питания RTC (на ноутбуке часто от основной АКБ)"
        'L7_RtcHintPc' = "вероятно села батарейка CR2032"
        'L7_RtcTz' = "Конфликт часовых поясов ({0}{1} ч, {2}) — Dual-boot UTC/LocalTime, VPN или Time-Service (НЕ сбой CR2032)"
        'L7_RtcDrift' = "Некратное смещение часов RTC на {0} ч ({1})"
        'L7_RtcLine' = "  [RTC / CMOS и Время (14 дн)] {0} | Сбоев Time-Service: {1}{2}"
        'L7_RtcCritLap' = "    [КРИТИЧНО] Признак сброса RTC — на ноутбуке часы часто питаются от основной АКБ (проверь батарею/BIOS)."
        'L7_RtcCritPc' = "    [КРИТИЧНО] Признак разряженной батарейки CMOS (CR2032) на материнской плате!"
        'L7_BsodSum' = "  [BSOD / Сбои 14 дн] Уникальных BugCheck: {0}{1} | Обрыв питания KP41: {2}{3} | Ресет кнопкой: {4} | Minidump: {5}"
        'L7_Kp41Split' = "  [Разбор Kernel-Power 41 (14 дн)] Всего записей: {0} -> BSOD-дубли/тихие: {1} | Ресет кнопкой: {2}{3} | Чистый обрыв питания: {4}"
        'L7_Kp41S0Tag' = " (в т.ч. выход из Modern Standby S0: {0})"
        'L7_LiveKr' = "  [LiveKernelReports (14 дн)] Найдено дампов: {0} | Подсистемы: {1} | Посл.: {2}"
        'L7_LiveKrOk' = "  [LiveKernelReports (14 дн)] OK — свежих kernel-дампов нет."
        'C7_KpBtnSt' = "Зависания ({0}x)"
        'C7_KpBtnAct' = "Ресеты кнопкой ({0}x{1}) — зависания ОС/драйверов"
        'C7_KpBtnS0Bit' = ", S0"
        'C7_LiveKrSt' = "LiveKernel ({0})"
        'C7_LiveKrAct' = "Скрытые дампы ядра ({0})"
        'L7_BsodRow' = "    - {0} | {1} -> {2}"
        'L7_MdLine' = "    [Minidump] {0} ({1}) | Код: {2}{4} | Вероятный драйвер: {3}"
        'L7_MdHeur' = "{0} (эвристика)"
        'L7_MdParams' = " | Параметры: {0}"
        'L7_MdUnknown' = "ядро/не определён"
        'C7_OkAct' = "BSOD: 0 | KP41: 0 | RTC OK (14д)"
        'C7_TzAct' = "BSOD: 0 | Конфликт часового пояса (RTC OK)"
        'C7_BsodCritAct' = "Сбой {0} ({1})"
        'C7_RtcLapSt' = "Сброс RTC!"
        'C7_RtcLapAct' = "Сброс RTC {0} (проверь АКБ/RTC)"
        'C7_RtcPcSt' = "Села CR2032!"
        'C7_RtcPcAct' = "Сброс часов {0} — заменить CR2032"
        'C7_KpCritAct' = "Частые отключения питания (посл. {0})"
        'C7_Bsod1St' = "Был BSOD (14д)"
        'C7_Bsod1Act' = "Сейчас чисто, BSOD {0} ({1})"
        'C7_Kp1St' = "KP41: {0} (14д)"
        'C7_Kp1Act' = "Сейчас чисто, ребут в логе {0}"
        'C7_DriftSt' = "Смещение RTC"
        'C7_DriftLapAct' = "Некратный сдвиг RTC {0} (АКБ/время)"
        'C7_DriftPcAct' = "Некратный сдвиг RTC {0} (проверь CR2032)"
        'C7_ErrDet' = "Сбой чтения BIOS"
        'L8_Hdr' = "[8/12] СЕТЬ (LINK SPEED, ОТКЛИК DNS) И ДИСПЕТЧЕР УСТРОЙСТВ (PnP)"
        'L8_PnpBad' = "  [PnP] [ВНИМАНИЕ] Проблемных устройств: {0}"
        'L8_PnpItem' = "    - {0} [{1}]"
        'L8_PnpOk' = "  [PnP] OK — ошибок устройств нет."
        'L8_NetLine' = "  [Сеть] {0} [{1}]: {2}{3} | {4}"
        'L8_Cap100' = "    [ВНИМАНИЕ] Проводной линк <=100 Мбит/с — проверь патч-корд/порт роутера!"
        'L8_PktWarnFlag' = " [ПОВЫШЕНЫ ПОТЕРИ/ОШИБКИ!]"
        'L8_PktLine' = "    MTU: {0} | Сбросы пакетов: RX={1} / TX={2} | Ошибки: RX={3} / TX={4}{5}"
        'L8_MtuOnly' = "    MTU: {0}"
        'L8_EeeLine' = "    Энергосбережение (EEE): {0}{1}"
        'L8_PmOff' = " | Откл. питания: {0}"
        'L8_ProxyVirt' = "  [Прокси и Вирт. адаптеры] Системный прокси: {0} | TUN/TAP/VPN: {1}"
        'L8_ProxyOn' = "АКТИВЕН ({0})"
        'L8_VirtCnt' = "{0} шт. ({1})"
        'L8_DnsOk' = "  [DNS] {0} : {1} мс"
        'L8_DnsSys' = "  [DNS] Системный резолвер (VPN/туннель): {0} мс"
        'L8_DnsFail' = "  [DNS] {0} не ответил (активен VPN/DoH)"
        'L8_Ping' = "  [Пинг 1.1.1.1] Min/Avg/Max: {0}/{1}/{2} мс | Jitter: {3} мс | Потери: {4}% ({5}/{6})"
        'L8_PingGw' = "  [Пинг шлюза {0}] Min/Avg/Max: {1}/{2}/{3} мс | Jitter: {4} мс | Потери: {5}% ({6}/{7})"
        'L8_PingFail' = "  [Пинг {0}] Не отвечает (потери 100%)"
        'L8_TcpAutoBad' = "  [TCP Auto-Tuning] [ВНИМАНИЕ] AutoTuningLevelLocal = Disabled (сломанный сетевой твик — режет скорость скачивания)!"
        'C8_TcpAutoBad' = "TCP Auto-Tuning отключён!"
        'C8_LanLoss' = "Потери до шлюза ({0}%)"
        'L8_WifiPwrWarn' = "    [ВНИМАНИЕ] Wi-Fi работает на заниженной скорости ({0} Мбит/с) при активном энергосбережении адаптера (MIMO SMPS / откл. питания)!"
        'C8_WifiPwr' = "Wi-Fi {0} (активно энергосбережение)"
        'C8_NoNet' = "Нет сети"
        'C8_OkAct' = "Сеть и драйверы в порядке"
        'C8_PnpAct' = "Переустановить драйверы"
        'C8_Cap100' = "Кабель зажат до {0}"
        'C8_PktErr' = "Ошибки/сбросы пакетов ({0}/{1})"
        'C8_SlowDns' = "Медленный DNS ({0} мс)"
        'C8_DetFmt' = "{0} | DNS:{1} | Пинг:{2}"
        'C8_Ms' = "{0}мс"
        'C8_ErrDet' = "Сбой сети/PnP"
        'L9_Hdr' = "[9/12] ЗАЩИТА, ИЗОЛЯЦИЯ ЯДРА (HVCI) И ОБНОВЛЕНИЯ ОС"
        'L9_AvBase' = "  [Антивирус] Windows Defender: {0}{1}"
        'L9_DefOn' = "Активен (базы от {0})"
        'L9_DefOff' = "Отключён"
        'L9_AvOther' = " | Сторонний: {0}"
        'L9_HvciLine' = "  [Изоляция ядра HVCI] {0}"
        'L9_HvciMbec' = "Включена (аппаратный MBEC поддерживается — влияние минимально, ~1-2%)"
        'L9_HvciOld' = "Включена (нет MBEC — на старых CPU может забирать 5-10% FPS)"
        'L9_HvciVbs' = "VBS Вкл, HVCI Выкл"
        'L9_HvciOff' = "Отключена (макс. производительность CPU)"
        'L9_BlOn' = "  [BitLocker (C:)] ВКЛЮЧЁН ({0}){1}"
        'L9_BlSoft' = " [Программное: снижает 4K-скорость SSD — обязательно сохрани ключ восстановления!]"
        'L9_BlHw' = " [Аппаратное — без потерь скорости]"
        'L9_BlOff' = "  [BitLocker (C:)] Отключён (диск не зашифрован)."
        'L9_BlUnk' = "  [BitLocker (C:)] Отключён / не поддерживается."
        'L9_BlErr' = "  [BitLocker (C:)] Статус недоступен."
        'L9_UpdLine' = "  [Обновления ОС] Последнее: {0} | WU: {1} | Автообн. драйверов: {2}"
        'L9_TestSignOn' = "  [Подпись драйверов] [ВНИМАНИЕ] Активен тестовый режим ядра / отключена проверка подписей ({0})!"
        'L9_TestSignOff' = "  [Подпись драйверов] OK — штатная проверка подписей драйверов активна."
        'C9_TestSign' = "тестовый режим ядра"
        'C9_OkAct' = "Защита и обновления OK"
        'C9_TweakAct' = "Ручная настройка ({0})"
        'C9_RiskSt' = "Риск / Сбой"
        'C9_RiskAct' = "На стоковой ОС: {0}"
        'C9_DefOff' = "Defender выкл."
        'C9_WuOff' = "WU выкл."
        'C9_AvOwn' = "AV:Свой"
        'C9_DefOnShort' = "Def:Вкл"
        'C9_DefOffShort' = "Def:Выкл"
        'C9_DetFmt' = "{0} | HVCI:{1} | BL:{2}"
        'C9_ErrDet' = "Сбой аудита защиты"
        'L10_Hdr' = "[10/12] РЕПОЗИТОРИЙ WMI, СЧЁТЧИКИ ПРОИЗВОДИТЕЛЬНОСТИ И VSS (ОКНО: 14 ДНЕЙ)"
        'L10_WmiOk' = "  [Репозиторий WMI] [OK] База данных WMI согласована."
        'L10_WmiBad' = "  [Репозиторий WMI] [ПОВРЕЖДЁН!] Требуется восстановление (winmgmt /salvagerepository)."
        'L10_PerfOk' = "  [Счётчики PerfOS] OK — счётчики производительности отвечают штатно."
        'L10_PerfBad' = "  [Счётчики PerfOS] [ВНИМАНИЕ] Счётчики повреждены или отключены (возможен lodctr /R)."
        'L10_VssHasRp' = "  [Точки отката / VSS (14 дн)] Точек: {0} (посл.: {1} — {2}) | Ошибок VSS: {3}{4}"
        'L10_VssNoRp' = "  [Точки отката / VSS (14 дн)] Точек: 0 (Защита системы выключена) | Ошибок VSS: {0}{1}{2}"
        'L10_VssNorm' = " [Норма при выключенной Защите системы — не поломка]"
        'L10_VssTail' = " (за 48 ч: {0}, посл.: {1})"
        'C10_OkAct' = "WMI, счётчики и VSS в порядке"
        'C10_WmiBadSt' = "WMI сломан!"
        'C10_WmiBadAct' = "Повреждён репозиторий WMI (нужен salvage)"
        'C10_PerfSt' = "Сбой PerfOS"
        'C10_PerfAct' = "Повреждены счётчики производительности (lodctr /R)"
        'C10_NoRpVss' = "WMI OK; защита выкл. (VSS {0} — норма)"
        'C10_NoRpTwk' = "WMI OK; защита системы выкл. (твик)"
        'C10_NoRpStk' = "WMI OK (Защита системы выключена)"
        'C10_VssCritSt' = "Сбои VSS"
        'C10_VssCritAct' = "Массовые ошибки VSS ({0}, посл. {1})"
        'C10_VssWarnAct' = "VSS в логе {0} ({1})"
        'C10_DetFmt' = "WMI:{0} | Точек:{1} ({2}) | VSS:{3}"
        'C10_ErrDet' = "Сбой проверки WMI/VSS"
        'L11_Hdr' = "[11/12] ПАПКА WINSXS И ОЧЕРЕДЬ ПЕРЕЗАГРУЗКИ (PENDING REBOOT)"
        'L11_Pend' = "  [Pending Reboot] CBS RebootPending: {0} | WU RebootRequired: {1} | PendingFileRenameOperations: {2} запис."
        'L11_PendWarn' = "    [ВНИМАНИЕ] Система ждёт чистой перезагрузки для завершения обновлений/драйверов."
        'L11_SxsDeep' = "  [WinSxS Анализ] Реальный объём: {0} | Бэкапы: {1} | Кэш: {2} | Очистка рек.: {3}"
        'L11_SxsTempDeep' = "  [WinSxS\Temp] Временный кэш: {0} МБ"
        'L11_SxsNoDeep' = "  [WinSxS] WinSxS\Temp: {0} МБ (для полного анализа объёма включи галочку DISM + SFC + WinSxS)"
        'L11_SxsErr' = "  [WinSxS] WinSxS\Temp: {0} МБ (полный анализ недоступен)"
        'C11_OkAct' = "Очередей ребута и раздутия нет"
        'C11_NeedReboot' = "требуется перезагрузка ПК"
        'C11_NeedClean' = "WinSxS требует StartComponentCleanup"
        'C11_TempMb' = "WinSxS\Temp {0} МБ"
        'C11_DetFmt' = "{0} | Ребут:{1} | PFR:{2}"
        'C11_ErrDet' = "Сбой проверки WinSxS"
        'L12_Hdr' = "[12/12] ЦЕЛОСТНОСТЬ WINDOWS 11 (DISM /ScanHealth + SFC /verifyonly + АВТО-УБОРКА)"
        'L12_DismOk' = "  [OK] DISM /ScanHealth: повреждений хранилища компонентов не обнаружено."
        'L12_DismWarn' = "  [ВНИМАНИЕ] DISM (код {0}): {1}"
        'L12_SfcOk' = "  [OK] SFC /verifyonly: нарушений целостности не обнаружено."
        'L12_SfcMod' = "  [ИНФО] SFC /verifyonly нашёл изменённые файлы (твики или сторонние драйверы):"
        'L12_CleanLine' = "  [АВТО-УБОРКА] После DISM/SFC удалено артефактов: {0} | Возвращено места: ~{1} МБ{2}"
        'L12_CbsReset' = " | CBS.log сброшен"
        'L12_CbsBusy' = " | CBS.log занят системой (удалится при ротации)"
        'L12_TiActive' = " | TrustedInstaller был активен до проверки — CBS.log не тронут"
        'L12_Skipped' = "[12/12] DISM и SFC пропущены (быстрый режим)."
        'C12_OkAct' = "Система цела, логи убраны"
        'C12_NoAction' = "Вмешательство не требуется"
        'C12_TweakAct' = "База цела (твики/драйверы)"
        'C12_TweakSum' = "База здорова (Tweak-Aware)"
        'C12_ModSt' = "Изменения"
        'C12_ModAct' = "Проверь файлы в логе"
        'C12_ModSum' = "Есть изменённые файлы на стоковой ОС"
        'C12_BadSt' = "Повреждения"
        'C12_BadDet' = "DISM обнаружил ошибки"
        'C12_BadAct' = "Нужен RestoreHealth"
        'C12_BadSum' = "Рекомендуется восстановление образа DISM"
        'C12_SkipAct' = "DISM/SFC отключены"
        'Sum_Hdr' = "  ИТОГОВАЯ СВОДКА (ОКНО ЛОГОВ 14 ДН) | ПРОФИЛЬ: {0}"
        'Sum_Row' = "  {0} {1,-21} | {2}"
        'Sum_TagCrit' = "[ КРИТИЧНО  ]"
        'Sum_TagWarn' = "[ ВНИМАНИЕ  ]"
        'Sum_TagTweak' = "[НОРМА/ТВИК ]"
        'Sum_TagOk' = "[    OK     ]"
        'Sum_DiskDelta' = "  Авто-уборка (Zero-Bloat): удалено временных артефактов DISM/SFC: ~{0} МБ | Текущий свободный объём C: {1} ГБ"
        'Sum_Finished' = "  ДИАГНОСТИКА ЗАВЕРШЕНА: {0}"
        'Sum_HintAi' = "  Подсказка: нажми «ИИ-Анализ» в панели кнопок, чтобы получить нейро-оценку реальной критичности."
        'Banner_ItemColon' = "{0}: {1}"
        'Banner_ItemParen' = "{0} ({1})"
        'Comp_1' = "SSD и NTFS"
        'Comp_2' = "CPU и шина WHEA"
        'Comp_3' = "Видеокарта и Экраны"
        'Comp_4' = "ОЗУ и Утечки ядра"
        'Comp_5' = "Краши и Оверлеи"
        'Comp_6' = "Батарея и Питание"
        'Comp_7' = "BIOS, RTC и BSOD"
        'Comp_8' = "Сеть и Драйверы"
        'Comp_9' = "Защита и Обновления"
        'Comp_10' = "WMI и Точки отката"
        'Comp_11' = "WinSxS и Ребут"
        'Comp_12' = "Windows 11 (ОС)"
        'Log_Err' = "  [ОШИБКА] {0}"
        'Log_AutoCleanWarn' = "  [АВТО-УБОРКА] Предупреждение: {0}"
        'BC_0x0000001a' = "MEMORY_MANAGEMENT — сбой памяти (ОЗУ, нестабильный XMP, подкачка или драйвер)"
        'BC_0x00000050' = "PAGE_FAULT_IN_NONPAGED_AREA — сбой обращения к памяти (ОЗУ, драйвер или NTFS)"
        'BC_0x0000000a' = "IRQL_NOT_LESS_OR_EQUAL — конфликт драйвера в ядре или нестабильная ОЗУ/разгон"
        'BC_0x000000d1' = "DRIVER_IRQL_NOT_LESS_OR_EQUAL — ошибка драйвера (сеть, звук, чипсет, античит)"
        'BC_0x0000003b' = "SYSTEM_SERVICE_EXCEPTION — сбой системной службы или видеодрайвера"
        'BC_0x0000007e' = "SYSTEM_THREAD_EXCEPTION_NOT_HANDLED — сбой системного/видеодрайвера"
        'BC_0x0000008e' = "KERNEL_MODE_EXCEPTION_NOT_HANDLED — ошибка драйвера ядра или битая ОЗУ"
        'BC_0x0000001e' = "KMODE_EXCEPTION_NOT_HANDLED — критическая ошибка драйвера ядра / античита"
        'BC_0x00000116' = "VIDEO_TDR_FAILURE — зависание GPU/видеодрайвера (перегрев, драйвер или чип)"
        'BC_0x00000119' = "VIDEO_SCHEDULER_INTERNAL_ERROR — сбой планировщика GPU (драйвер/DirectX)"
        'BC_0x00000124' = "WHEA_UNCORRECTABLE_ERROR — аппаратный сбой CPU/шины (андервольт, разгон, перегрев)"
        'BC_0x00000101' = "CLOCK_WATCHDOG_TIMEOUT — зависание ядра CPU (нехватка напряжения, разгон)"
        'BC_0x00000133' = "DPC_WATCHDOG_VIOLATION — зависание драйвера (контроллер SSD, Wi-Fi или GPU)"
        'BC_0x0000009f' = "DRIVER_POWER_STATE_FAILURE — сбой выхода драйвера из сна (GPU Optimus, Wi-Fi)"
        'BC_0x0000007a' = "KERNEL_DATA_INPAGE_ERROR — ошибка чтения данных с диска (SSD, кабель SATA, NTFS)"
        'BC_0x00000077' = "KERNEL_STACK_INPAGE_ERROR — ошибка чтения стека ядра с диска (SSD/кабель)"
        'BC_0x000000ed' = "UNMOUNTABLE_BOOT_VOLUME — повреждён загрузочный том или сбой диска"
        'BC_0x000000ef' = "CRITICAL_PROCESS_DIED — падение критического процесса Windows"
        'BC_0x00000139' = "KERNEL_SECURITY_CHECK_FAILURE — повреждение структур ядра (ОЗУ/драйвер)"
        'BC_0x0000004e' = "PFN_LIST_CORRUPT — повреждение таблицы страниц ОЗУ (проверить MemTest86)"
        'BC_0x000000f4' = "CRITICAL_OBJECT_TERMINATION — отвал системного диска или критической службы"
        'BC_0x00000109' = "CRITICAL_STRUCTURE_CORRUPTION — модификация памяти ядра (драйвер/античит/ОЗУ)"
        'BC_0x000000c2' = "BAD_POOL_CALLER — баг драйвера при работе с памятью пула"
        'BC_0x000000c5' = "DRIVER_CORRUPTED_EXPOOL — повреждение пула памяти драйвером"
        'BC_0x000000fc' = "ATTEMPTED_EXECUTE_OF_NOEXECUTE_MEMORY — ошибка драйвера или защита DEP"
        'BC_0x00000154' = "UNEXPECTED_STORE_EXCEPTION — сбой хранилища сжатой памяти или отвал SSD"
        'BC_Unknown' = "Код {0} (подробности в дампе C:\Windows\Minidump)"
    }
    EN = @{
        'WinTitle' = "PC Health Monitor v5.7.2 GLOBAL — Hardware, Kernel, Windows 11 & AI Diagnostics"
        'SubHeader_Default' = "Deep hardware, PCIe, display, kernel, WMI/NTFS/VSS diagnostics + Zero-Bloat cleanup & AI Verdict"
        'SubHeader_Sys' = "{0} {1} ({2}) | {3} (Build {4})"
        'Form_Laptop' = "Laptop"
        'Form_PC' = "Desktop"
        'Profile_Waiting' = "PROFILE: IDLE"
        'Profile_Analyzing' = "DETECTING PROFILE..."
        'Profile_Tweaked' = "TWEAK-AWARE ({0})"
        'Profile_Stock' = "STOCK WINDOWS"
        'ZeroBloatBadge' = "ZERO-BLOAT MODE"
        'LangTip' = "Instant UI & Report language switch (RU / EN) — zero rescan"
        'CardTip' = "Click to filter log by this module (click again to restore full report)"
        'C1_Title' = "SSD, TRIM, 4K & NTFS"
        'C2_Title' = "CPU, MICROCODE & WHEA"
        'C3_Title' = "GPU, PCIe & DISPLAYS (HZ)"
        'C4_Title' = "RAM, XMP & LEAKS (GDI)"
        'C5_Title' = "SILENT CRASHES (1000/1002)"
        'C6_Title' = "BATTERY, POWER & UPTIME"
        'C7_Title' = "BIOS, RTC & BSOD (14D)"
        'C8_Title' = "NETWORK (LINK/DNS) & PnP"
        'C9_Title' = "SECURITY, HVCI & UPDATES"
        'C10_Title' = "WMI, COUNTERS & VSS"
        'C11_Title' = "WINSXS & PENDING REBOOT"
        'C12_Title' = "WINDOWS (DISM / SFC)"
        'C1_Ph' = "P/E wear, speed, PCIe, Dirty Bit"
        'C2_Ph' = "Microcode, DPC/ISR, WHEA (14d)"
        'C3_Ph' = "HAGS/MPO/VRR, PCIe, TDR, Hz"
        'C4_Ph' = "XMP, Pagefile, Pool, Handles/GDI"
        'C5_Ph' = "Top-3 crashes (14d) + API overlays"
        'C6_Ph' = "Battery wear, power plan, S0/S3"
        'C7_Ph' = "TPM, ReBAR, RTC clock, BugCheck"
        'C8_Ph' = "Link speed, DNS, MTU, PnP"
        'C9_Ph' = "AV, HVCI(MBEC), BitLocker, WU"
        'C10_Ph' = "WMI repo, restore points, VSS (14d)"
        'C11_Ph' = "Pending Reboot, WinSxS footprint"
        'C12_Ph' = "DISM store & SFC integrity"
        'F1_Name' = "[1/12] SSD, TRIM, 4K, EFI/WinRE & NTFS"
        'F2_Name' = "[2/12] CPU, Microcode, DPC/ISR & WHEA"
        'F3_Name' = "[3/12] GPU, Win11 Gaming Stack, PCIe & Displays"
        'F4_Name' = "[4/12] RAM, Channels, XMP, Pagefile & Leaks"
        'F5_Name' = "[5/12] Silent Crashes (1000/1002) & API Overlays"
        'F6_Name' = "[6/12] Battery, Power, S0/S3 & Sleep Blockers"
        'F7_Name' = "[7/12] BIOS, RTC/CMOS, BSOD & Minidump"
        'F8_Name' = "[8/12] Network (Link, DNS, MTU, Packets, Proxy) & PnP"
        'F9_Name' = "[9/12] Security, HVCI (MBEC), BitLocker & Updates"
        'F10_Name' = "[10/12] WMI, PerfOS Counters & VSS"
        'F11_Name' = "[11/12] WinSxS & Pending Reboot"
        'F12_Name' = "[12/12] Windows Integrity (DISM / SFC)"
        'Filter_Info' = "Filter: {0}  (click card again or «Show All» to restore full report)"
        'Filter_Pending' = "Data for {0} is still being collected or scan has not been run yet..."
        'Filter_NeedScan' = "Run a scan first to filter the log by card."
        'Btn_ShowAll' = "Show All"
        'Btn_Start' = "Start Diagnostics"
        'Btn_AiShow' = "AI Analyst"
        'Btn_AiHide' = "Hide AI"
        'Btn_AiTip' = "Toggle in-memory neural severity & correlation verdict (0 bytes on disk)"
        'Btn_AiCloseTip' = "Hide AI Analyst panel"
        'Btn_Clean' = "Clean Temp & CBS"
        'Btn_Save' = "Save Report"
        'Btn_Copy' = "Copy Log"
        'Chk_SsdBench' = "SSD Bench (64 MB)"
        'Chk_Deep' = "DISM + SFC + WinSxS"
        'Chk_AiAuto' = "Auto AI Verdict"
        'Footer_Text' = "Zero-Bloat auto-cleanup: temporary SSD/battery buffers & fresh DISM/SFC/CBS logs are purged automatically. AI runs in RAM (0 bytes on disk)."
        'Banner_WaitTag' = "VERDICT"
        'Banner_WaitTitle' = "Run PC Health Monitor v5.7.2 GLOBAL — 12 diagnostic modules, Zero-Bloat cleanup & optional AI Analyst"
        'Banner_WaitSub' = "Standard system telemetry is shown by default. Click «AI Analyst» for neural root-cause verdict, or 🌐 RU | EN to switch language anytime."
        'Banner_ScanTag' = "SCANNING"
        'Banner_ScanTitle' = "Running 12-module hardware, kernel & Windows audit (14-day log window)..."
        'Banner_ScanSub' = "Fresh temporary files & DISM/SFC logs will be cleaned up automatically after scan."
        'Banner_CritTag' = "ACTION REQUIRED"
        'Banner_CritTitle' = "Critical or recent hardware/system issues detected!"
        'Banner_WarnTag' = "WARNINGS FOUND"
        'Banner_WarnTitle' = "No urgent hardware replacement needed, but some items warrant attention"
        'Banner_OkTag' = "ALL CLEAR"
        'Banner_OkTitle' = "All 12 diagnostic modules passed cleanly — no hardware replacement needed"
        'Banner_OkSubStock' = "Hardware, PCIe lanes, displays, NTFS, WMI, VSS, kernel pools & Windows 11 are clean over the last 14 days."
        'Banner_OkSubTweak' = "Hardware, PCIe, displays, NTFS, WMI, VSS, kernel pools & Windows 11 are clean over 14d (Tweak-Aware: manual tweaks accounted for)."
        'Banner_OkTitleFast' = "Checked modules passed cleanly — no critical issues found (fast mode)"
        'Banner_OkSubFast' = "Executed checks are clean over 14d; skipped: {0}."
        'Ai_ScoreFmt' = "AI SCORE: {0}/100"
        'Ai_GamingFmt' = "OS GAMING: {0}/100"
        'Ai_RisksFmt' = "MLP Risks: Hardware {0}% | Data {1}% | Stability {2}% | Perf {3}% | OS {4}%"
        'Ai_CovFmt' = "COVERAGE: {0}%"
        'Ai_DoneStatus' = "AI analysis complete (runs in-memory, 0 bytes on disk)."
        'Progress_Ready' = "Ready. Click «Start Diagnostics» to begin."
        'Progress_Done' = "Done! DISM/SFC artifacts auto-cleaned. Click «AI Analyst» for neural root-cause verdict."
        'Progress_Copied' = "Full report copied to clipboard."
        'Progress_CopyBusy' = "Clipboard is temporarily locked by another app — please try again."
        'Clean_Title' = "Clean Temp & CBS/DISM Logs"
        'Clean_Prompt' = "Safely clean temporary files and archived logs on drive C:?`r`n`r`nThis will perform:`r`n• Clean %TEMP% (excluding current tool process)`r`n• Clean C:\Windows\Temp`r`n• Delete archived CbsPersist_*.cab/.log & dism.log`r`n`r`nServicing services, WinSxS, personal files, apps, registry & tweaks are NOT touched."
        'Clean_Running' = "Cleaning %TEMP%, C:\Windows\Temp & CBS/DISM logs..."
        'Clean_LogLine' = "[CLEANUP] Removed items: {0} | Reclaimed: ~{1} MB | Free on C: {2} GB"
        'Clean_DoneBar' = "Cleanup complete: reclaimed ~{0} MB. Free on C: {1} GB."
        'Clean_DoneMsg' = "Cleanup complete!`r`nRemoved items: {0}`r`nReclaimed: ~{1} MB`r`nFree on C: {2} GB"
        'Clean_DoneTitle' = "Done"
        'Clean_ErrMsg' = "Cleanup error: {0}"
        'Save_Title' = "Report Saved"
        'Save_Msg' = "Full diagnostic report saved to Desktop:`r`n{0}"
        'Save_ErrTitle' = "Save Error"
        'Save_ErrMsg' = "Failed to save report: {0}"
        'Err_Title' = "Error"
        'Err_UiInit' = "UI initialization error:`r`n{0}"
        'Err_CsCompile' = "C# native module compile error:`r`n{0}"
        'St_Wait' = "Idle"
        'St_Queue' = "Queued"
        'St_Analyzing' = "Analyzing..."
        'St_Checking' = "Checking..."
        'St_Ok' = "OK"
        'St_Perfect' = "Healthy"
        'St_Clean' = "Clean"
        'St_Stable' = "Stable"
        'St_Warn' = "Warning"
        'St_Crit' = "Critical"
        'St_Err' = "Error"
        'St_TweakOk' = "OK (Tweaked)"
        'St_Skipped' = "Skipped"
        'St_CheckLog' = "See log"
        'St_NoReplace' = "No replacement needed"
        'St_Default' = "Default"
        'St_On' = "On"
        'St_Off' = "Off"
        'St_Yes' = "YES"
        'St_No' = "No"
        'St_None' = "none"
        'St_NA' = "N/A"
        'St_OnVal' = "Enabled ({0})"
        'St_OffVal' = "DISABLED ({0})"
        'St_FastMode' = "Fast mode"
        'St_Active' = "Active"
        'St_Disabled' = "Disabled"
        'St_Manual' = "Manual"
        'St_Auto' = "Auto"
        'St_Running' = "Running"
        'St_Stopped' = "Stopped"
        'St_Fail' = "FAIL"
        'St_Present' = "yes"
        'Plan_Balanced' = "Balanced"
        'Plan_HighPerf' = "High Performance"
        'Plan_PowerSaver' = "Power Saver"
        'Plan_Ultimate' = "Ultimate Performance"
        'Plan_Standard' = "Standard"
        'Step_0' = "[0/12] Detecting OS profile (Tweak-Aware)..."
        'Step_1' = "[1/12] Auditing SSD: wear, SMART, TRIM, 4K, PCIe, EFI/WinRE, NTFS & logs (14d)..."
        'Step_1b' = "[1/12] Running unbuffered C: speed & write-verify benchmark (64 MB)..."
        'Step_2' = "[2/12] Auditing CPU, microcode, DPC/ISR latency, throttling & WHEA (14d)..."
        'Step_3' = "[3/12] Auditing GPU, Win11 gaming stack, PCIe lanes, TDR (14d) & displays..."
        'Step_4' = "[4/12] Auditing RAM, channels, XMP/EXPO, Pagefile, kernel pool & Handles/GDI..."
        'Step_5' = "[5/12] Scanning silent app crashes (1000/1002, 14d) & graphics overlays..."
        'Step_6' = "[6/12] Auditing battery wear, power plan, S0/S3 sleep & wake blockers..."
        'Step_7' = "[7/12] Auditing BIOS, RTC/CMOS clock, BSOD BugCheck & Minidumps (14d)..."
        'Step_8' = "[8/12] Extended network audit (Link, MTU, discards, EEE, DNS, proxy) & PnP..."
        'Step_9' = "[9/12] Auditing Security (AV), HVCI (MBEC), BitLocker & OS updates..."
        'Step_10' = "[10/12] Auditing WMI repository, PerfOS counters & Restore Points / VSS (14d)..."
        'Step_11' = "[11/12] Checking Pending Reboot flags & WinSxS footprint..."
        'Step_11b' = "[11/12] Analyzing WinSxS store (DISM /AnalyzeComponentStore)... ~15s"
        'Step_12a' = "[12/12] Step 1/2: Scanning Windows Component Store (DISM /ScanHealth)... 2-3 min"
        'Step_12b' = "[12/12] Step 2/2: Verifying system files (SFC /verifyonly)... 2-3 min"
        'Step_12c' = "[12/12] Auto-cleaning fresh DISM/SFC/CBS temporary logs..."
        'Log_Banner1' = "  PC HEALTH MONITOR v5.7.2 GLOBAL — FULL DIAGNOSTIC AUDIT: {0}"
        'Log_Banner2' = "  Mode: Zero-Bloat | Event Log Window: 14d (fresh <=48h) | DISM/SFC Auto-Cleanup: ON"
        'L0_Hdr' = "[0/12] SYSTEM PROFILE (TWEAK-AWARE DETECTOR)"
        'L0_Tweaked' = "  Mode: TWEAK-AWARE (optimization markers detected: {0})"
        'L0_Markers' = "  Markers: {0}"
        'L0_Policy' = "  Manual OS tweaks are labeled «OK (Tweaked)»; hardware faults are always evaluated strictly."
        'L0_Stock' = "  Mode: STOCK WINDOWS (optimization markers detected: {0})"
        'TM_Tel' = "Telemetry disabled"
        'TM_Def' = "Defender disabled manually"
        'TM_Wu' = "Windows Update (wuauserv) disabled"
        'TM_Vbs' = "VBS/HVCI disabled in registry"
        'TM_Plan' = "Custom power plan ({0})"
        'TM_Hib' = "Hibernation disabled"
        'TM_Mitig' = "Spectre/Meltdown mitigations disabled"
        'TM_Prio' = "Custom Win32PrioritySeparation={0}"
        'TM_Bcd' = "Custom kernel timers (bcdedit)"
        'TM_SysMain' = "SysMain service disabled"
        'TM_Tweaker' = "Custom OS build / tweaker markers"
        'TM_Mpo' = "MPO disabled manually (OverlayTestMode=5)"
        'TM_TestSign' = "Kernel test signing ({0})"
        'L1_Hdr' = "[1/12] STORAGE, SSD & NTFS FILESYSTEM (14-DAY LOG WINDOW)"
        'L1_Trim' = "  [TRIM] NTFS = {0} | ReFS = {1}"
        'L1_TrimWarn' = "    [WARNING] TRIM is disabled! SSD write speed will degrade and NAND wear will accelerate."
        'L1_4kBad' = "  [4K Alignment] [WARNING] Misaligned filesystem partitions: {0}"
        'L1_4kOk' = "  [4K Alignment] OK — all {0} filesystem partition(s) are 4K-aligned (service MSR/EFI/Recovery skipped: {1})."
        'L1_BootParts' = "  [Bootloader EFI / WinRE] {0}"
        'L1_BootLowFlag' = " [<50 MB — Windows update failure risk!]"
        'L1_BootItem' = "{0} (Disk{1}): {2}/{3} MB{4}"
        'L1_DirtyBad' = "  [NTFS Dirty Bit] [CRITICAL] Dirty Bit active on volume(s): {0} — run chkdsk!"
        'L1_DirtyOk' = "  [NTFS Dirty Bit] OK — all NTFS volumes are currently clean."
        'L1_IoSum' = "  [Storage I/O & NTFS Logs (14d)] Total: {0} (last 48h: {1}) | Latest: {2}"
        'L1_IoDet' = "    Details: {0}"
        'L1_IoCrit' = "    [CRITICAL] Fresh (<=48h) or repeated (>=3) storage/NTFS errors!"
        'L1_IoWarn' = "    [WARNING] Isolated older event (2-14d ago, latest: {0}). Volumes are currently clean."
        'L1_IoOk' = "  [Storage I/O & NTFS Logs (14d)] OK — 0 disk / stornvme / storahci / Ntfs errors in the last 14 days."
        'L1_NvmePci' = "  [NVMe PCIe] {0} : Gen{1} x{2} (max Gen{3} x{4}){5}"
        'L1_NvmeCapW' = " [LANE-BOTTLENECKED!]"
        'L1_NvmeCapG' = " [Limited by M.2 slot Gen{0}]"
        'L1_DiskLine' = "  Disk #{0}: {1} ({2} GB | {3}/{4}) — {5}"
        'L1_DiskWear' = "    Endurance Wear (P/E / TBW): {0}% ({1}% remaining)"
        'L1_DiskWearNA' = "    Endurance Wear: N/A (SATA controller does not expose wear to OS API)"
        'L1_DiskPoh' = "Power-On: {0} h (~{1} d)"
        'L1_DiskTmp' = "Temp: {0}°C"
        'L1_DiskErrs' = "Errors R={0}(uncorr.{1})/W={2}(uncorr.{3})"
        'L1_DiskMeta' = "    {0}"
        'L1_NvmeRaw' = "    [NVMe Raw SMART] CriticalWarning={0} | MediaErrors={1} | AvailSpare={2}% (thresh {3}%) | Used={4}% | Written={5} TB"
        'L1_SataRaw' = "    [SATA Raw SMART] Reallocated(05)={0} | Pending(C5)={1} | Uncorrectable(C6)={2} | UDMA CRC(C7)={3}{4}"
        'L1_SataCrcNote' = " [SATA cable/port CRC errors!]"
        'R_SataMedia' = "SATA bad sectors (05/C5/C6)"
        'R_SataCable' = "SATA cable UDMA CRC errors ({0})"
        'R_SataReallocWarn' = "SATA Reallocated(05)={0} (monitor)"
        'L1_SmartFail' = "  [CRITICAL] SMART PredictFailure = TRUE!"
        'L1_VolLine' = "  Volume {0}: — {1} | Free {2} of {3} GB ({4}%){5}"
        'L1_VolLow' = " [LOW SPACE!]"
        'L1_CacheLine' = "  C: Cache & Logs: Temp={0} MB | WinTemp={1} MB | CBS Logs={2} MB (total ~{3} MB)"
        'L1_BenchLine' = "  C: Speed Bench (Direct I/O 64 MB, deleted): R={0} MB/s | W={1} MB/s | 4K={2} IOPS ({3} ms) | Verify: {4}"
        'L1_BenchSkip' = "  [INFO] C: speed benchmark skipped ({0})"
        'L1_VerifyFail' = "FAILED!"
        'C1_WearShort' = "Wear {0}%"
        'C1_DirtyOk' = "Dirty:OK"
        'C1_DirtyBad' = "Dirty:FAIL"
        'C1_OkVerdict' = "Clean now, 0 errors in 14d"
        'C1_CritVerdict' = "Urgent: {0}"
        'C1_SumCrit' = "Urgent inspect/replace ({0})"
        'C1_ErrDet' = "Storage query failed"
        'R_TrimOff' = "TRIM disabled"
        'R_BootLow' = "low space on {0} ({1}MB)"
        'R_4kBad' = "4K misaligned"
        'R_Dirty' = "Dirty Bit ({0})"
        'R_DiskFresh' = "fresh disk error {0}"
        'R_DiskRep' = "{0} I/O/NTFS errors in 14d"
        'R_DiskOld' = "Clean now, log event {0}"
        'R_Wear' = "wear {0}%"
        'R_SsdHot' = "SSD overheat {0}°C"
        'R_SsdWarm' = "SSD warm {0}°C"
        'R_SmartErr' = "SMART errors"
        'R_RwErr' = "R/W errors"
        'R_NvmeSpare' = "NVMe spare {0}%"
        'R_LowSpace' = "low space on {0}:"
        'R_VerifyFail' = "write verification failed"
        'R_NvmeSlow' = "NVMe speed drop"
        'R_SsdSlow' = "low SSD speed"
        'L2_Hdr' = "[2/12] PROCESSOR (CPU), MICROCODE, DPC/ISR & WHEA (14-DAY WINDOW)"
        'L2_Model' = "  Model: {0} ({1}C/{2}T) | Clock: {3}/{4} MHz | Load: {5}%"
        'L2_UcBios' = "  [Microcode & BIOS] Microcode rev: {0} | BIOS: {1} ({2}) | {3}{4}"
        'L2_MbecYes' = "MBEC: Yes"
        'L2_MbecNo' = "MBEC: No (legacy arch)"
        'L2_UcWarn' = " [WARNING: outdated Intel 13/14 Gen microcode (<0x12B) — update BIOS to 0x12B / 0x12F for full Vmin Shift fix!]"
        'L2_Kp86' = "  [Thermal Shutdowns Kernel-Power 86/87/88 (14d)] {0}{1}"
        'L2_Kp86Crit' = "    [CRITICAL] Hardware emergency thermal shutdown recorded!"
        'C2_Kp86St' = "Thermal Trip!"
        'C2_Kp86Act' = "Emergency overheat KP86 ({0}x, {1})"
        'L2_Dpc' = "  [Kernel Latency] % DPC Time: {0}% | % Interrupt Time: {1}%{2}"
        'L2_DpcWarn' = " [ELEVATED — potential kernel stutter / audio crackle!]"
        'L2_Acpi' = "  ACPI ThermalZone sensor: {0}°C"
        'L2_Throt' = "  CPU Power/ACPI Limit events (14d, ID 37): {0}{1}"
        'L2_LatestTail' = " (latest: {0})"
        'L2_WheaSum' = "  [WHEA (14d)] Uncorrectable (ID 18/46/Crit): {0} | Corrected (ID 17/19): {1} (48h: {2}) | PCIe ID 17: {3}"
        'L2_WheaStorm' = "{0}+ (STORM!)"
        'L2_WheaLast' = "    Latest WHEA event: {0}"
        'L2_WheaRow' = "    - {0} | ID {1} ({2}): {3}"
        'L2_Whea17Warn' = "    [IMPORTANT] WHEA ID 17 storm causes floaty mouse, audio crackle & micro-stutter! Check GPU/SSD slot, riser, PSU or disable PCIe ASPM."
        'C2_OkVerdict' = "0 WHEA errors in 14d"
        'C2_CritSt' = "Crit. WHEA"
        'C2_CritAct' = "Uncorrectable error ({0}) — check CPU/undervolt!"
        'C2_FreshSt' = "Fresh WHEA"
        'C2_FreshAct' = "Burst errors in 48h ({0}x, {1})"
        'C2_Corr48St' = "WHEA: {0} (48h)"
        'C2_Corr48Act' = "Recent corrected event {0} (monitor)"
        'C2_Corr14St' = "WHEA: {0} (14d)"
        'C2_Corr14Act' = "Clean now, log event {0}"
        'C2_DpcSt' = "High DPC"
        'C2_DpcAct' = "DPC {0}% / ISR {1}% — check drivers"
        'C2_UcSt' = "Old Microcode"
        'C2_UcAct' = "Microcode {0} — update BIOS (Intel 13/14G)"
        'C2_HotSt' = "CPU Heat"
        'C2_HotAct' = "Clean cooling & check thermal paste"
        'C2_PwrLimSt' = "CPU Limit (ID 37)"
        'C2_PwrLimAct' = "Power/ACPI cap ({0}x) — check PSU/power plan"
        'C2_LoadShort' = "Load {0}%"
        'C2_DetFmt' = "{0} | ID17:{1} | WHEA:{2} (48h:{3}) | DPC:{4}%"
        'C2_ErrDet' = "CPU query failed"
        'L3_Hdr' = "[3/12] GRAPHICS (GPU), WIN11 GAMING STACK, PCIe LANES & DISPLAYS"
        'L3_Adapter' = "  Adapter: {0} | Status: {1} (Code {2}) | Driver: {3} ({4})"
        'L3_PciLine' = "    PCIe Link: Gen{0} x{1} (max Gen{2} x{3}){4}"
        'L3_PciDrop' = " [WARNING! Lane drop to x{0} instead of x{1}]"
        'L3_PciMob' = " [Mobile x{0} routing]"
        'L3_NvLine' = "  NVIDIA ({0}): {1} | Load {2}% | VRAM {3}/{4} MB | {5}/{6} MHz | Throttle: {7}"
        'L3_NvSleep' = "sleep"
        'L3_NvPci' = "    PCIe (NVML): Gen{0} x{1} (max Gen{2} x{3})"
        'L3_Wddm' = "  WDDM (AMD/Intel/NVIDIA): 3D={0}% | VRAM={1} MB"
        'L3_MonHdr' = "  [Displays / Refresh Rate WinAPI] Active displays: {0}"
        'L3_MonItem' = "    - {0} {1}: {2}x{3} @ {4} Hz (max mode: {5} Hz){6}"
        'L3_MonPrim' = "[Primary]"
        'L3_MonSec' = "[Secondary]"
        'L3_MonReset' = " [WARNING! CAPPED AT {0} Hz while supporting {1} Hz!]"
        'L3_MonMixed' = "    [INFO] Mixed refresh rates ({0}) — video playback on a 60 Hz display may cause DWM stutter."
        'L3_Win11Stack' = "  [Win11 Gaming Stack] HAGS: {0} | MPO: {1} | Game Mode: {2} | VRR: {3} | Windowed Opt: {4}"
        'L3_MpoOff' = "Disabled manually"
        'L3_MpoOn' = "Enabled (default)"
        'L3_FlipOn' = "Enabled (Flip Model)"
        'L3_TdrSum' = "  [GPU Driver Faults (14d)] TDR (4101): {0} | Crit. Errors (nvlddmkm 14/153, AMD, Intel): {1} (48h: {2}){3}"
        'L3_Code22Note' = "    [INFO] Integrated GPU is manually disabled (Code 22) — not treated as a hardware fault."
        'L3_BasicDisp' = "  [Display Driver] [CRITICAL] Running on Microsoft Basic Display Adapter (basicdisplay.sys) — install official GPU driver!"
        'L3_WuSwapWarn' = "  [Windows Update GPU] [WARNING] Windows Update silently overwrote the display driver ({0}) alongside active GPU faults/TDRs!"
        'L3_WuSwapOk' = "  [Windows Update GPU] Windows Update updated the display driver ({0}) within 14d, 0 TDRs/faults (stable)."
        'C3_BasicSt' = "No GPU Driver"
        'C3_BasicAct' = "Install official GPU driver (Basic Display)"
        'L3_LastTail' = " | Latest: {0}"
        'L3_MpoTip' = "    [Tip] MPO is active — if you see browser/game flicker or frequent TDRs, try disabling MPO (OverlayTestMode=5)."
        'L3_TdrOff' = "  [TdrLevel] [WARNING] TdrLevel=0 — GPU driver timeout recovery is manually disabled (Windows will not log ID 4101 and will hard-freeze on GPU hang)!"
        'R_TdrOff' = "TDR disabled (TdrLevel=0)"
        'L3_LiveKrGpu' = "  [LiveKernelReports GPU/WATCHDOG (14d)] Dumps found: {0} ({1} | latest: {2})"
        'R_LiveKrGpu' = "LiveKernel WATCHDOG ({0})"
        'C3_CodeSt' = "Error Code {0}"
        'C3_CodeAct' = "GPU/driver fault (DDU or service)"
        'C3_CritSt' = "GPU Faults"
        'C3_ErrDet' = "GPU query failed"
        'R_GpuHot' = "GPU overheat"
        'R_Mon60' = "display capped at 60 Hz!"
        'R_MonMix' = "mixed Hz ({0})"
        'R_TdrFresh' = "fresh/frequent TDR ({0})"
        'R_DrvErr' = "driver fault {0}"
        'L4_Hdr' = "[4/12] MEMORY (RAM), CHANNELS, XMP/EXPO, PAGEFILE & KERNEL LEAKS"
        'L4_RamSum' = "  RAM: {0} / {1} GB ({2}%) | Mode: {3} | Slots: {4} of {5}"
        'L4_ChSingle' = "Single Channel"
        'L4_ChQuad' = "Quad Channel ({0} DIMMs)"
        'L4_ChDual4' = "Dual Channel (4 DIMMs, 2DPC)"
        'L4_ChDual' = "Dual Channel"
        'L4_ChMulti' = "Multi-Channel ({0} DIMMs)"
        'L4_Stick' = "    {0}: {1} GB {2} @ {3} MHz (SPD: {4}) | {5} {6}"
        'L4_XmpWarn' = "  [XMP/EXPO] {0} @ {1} MHz — check XMP/EXPO profile in BIOS!"
        'L4_XmpJedec' = "  [XMP/EXPO] {0} @ {1} MHz — standard laptop JEDEC (normal)"
        'L4_XmpOk' = "  [XMP/EXPO] OK — {0} @ {1} MHz."
        'L4_RamJedecOk' = "  [RAM / JEDEC] OK — standard JEDEC {0} @ {1} MHz."
        'L4_CompSys' = "  [Compression & Cache] Memory Compression: {0} | SysMain (Superfetch): {1}"
        'L4_SvcFmt' = "{0} ({1})"
        'L4_NoSvc' = "Not installed"
        'L4_PfOff' = "DISABLED"
        'L4_PfAuto' = "Auto (System Managed)"
        'L4_PfManRange' = "Manual ({0}–{1} MB)"
        'L4_PfSys' = "System Managed"
        'L4_PfMan' = "Manual"
        'L4_OomPf' = "  [Virtual Memory / OOM] OOM ID 2004 (14d): {0}{1} | Pagefile: {2} | Mode: {3}"
        'L4_PfSize' = "{0} MB (session peak {1} MB)"
        'L4_PfZero' = "0 MB"
        'L4_Pool' = "  [Kernel Pool] Non-Paged Pool: {0} MB | Paged Pool: {1} MB (normal Non-Paged <1500 MB)"
        'L4_MemDiag' = "  [Memory Diagnostics Errors (14d)] {0} (latest: {1})"
        'L4_Handles' = "  [Kernel Objects] Total Handles: {0} (~{1}K, normal <180K) | GDI: {2} | USER: {3}"
        'L4_TopH' = "    Top-3 Handles: {0}"
        'L4_TopG' = "    Top-3 GDI:     {0} (per-process limit: 10000)"
        'C4_OkAct' = "No leaks or memory errors"
        'C4_RamErrSt' = "RAM Errors"
        'C4_RamErrAct' = "RAM fault ({0}) — run MemTest86!"
        'C4_PoolSt' = "Pool Leak"
        'C4_PoolAct' = "Non-Paged Pool {0} MB — driver leak!"
        'C4_HdlSt' = "Handle Leak"
        'C4_HdlAct' = "Object handle overflow ({0})"
        'C4_DetFmt' = "{0} GB ({1}%) | Pool:{2}MB | {3}"
        'C4_ErrDet' = "RAM query failed"
        'R_PoolHigh' = "kernel pool {0} MB"
        'R_LeakProc' = "leak: {0}"
        'R_OomShort' = "OOM ID 2004: {0} ({1})"
        'R_PfOff' = "Pagefile disabled"
        'R_XmpCheck' = "check XMP/EXPO"
        'R_SingleCh' = "Single Channel / low RAM"
        'L4_HwResWarn' = "  [Hardware Reserved RAM] [WARNING] Installed: {0} GB | Usable by OS: {1} GB | Hardware Reserved: {2} GB (threshold >{3} GB) — check DIMM/socket seating or bcdedit truncatememory!"
        'L4_HwResOk' = "  [Hardware Reserved RAM] OK — installed: {0} GB | usable by OS: {1} GB | reserved: {2} GB."
        'R_HwRes' = "HW reserved RAM {0} GB"
        'L5_Hdr' = "[5/12] SILENT APP CRASHES, HANGS (14D: ID 1000/1002) & GRAPHICS OVERLAYS"
        'L5_Sum' = "  14-day total: Crashes (ID 1000) = {0} | Hangs (ID 1002) = {1} | Last 48h: {2}{3}"
        'L5_TopHdr' = "  Top-3 unstable processes (14d):"
        'L5_TopItem' = "    - {0,-26} total: {1,3} (48h: {2}, crash: {3}, hang: {4}{6} | latest: {5})"
        'L5_ModDll' = ", module: {0}"
        'L5_Clean' = "  [OK] Zero silent application crashes or hangs in the last 14 days."
        'L5_OvNone' = "none detected"
        'L5_OvWarn' = "  [Graphics Overlays / API Hooks] [WARNING] {0} active concurrently: {1}"
        'L5_OvNote' = "    Note: overlapping DirectX/Vulkan API hooks commonly cause frame stutter and silent CTDs without Event Log entries."
        'L5_OvOk' = "  [Graphics Overlays / API Hooks] OK — {0} active ({1})."
        'C5_OkAct' = "0 crashes in last 14d"
        'C5_FreshSt' = "Fresh ({0}/48h)"
        'C5_FreshAct' = "14d: {0} | Culprit: {1} ({2}x, {3})"
        'C5_WarnSt' = "Crashes: {0} (14d)"
        'C5_WarnAct' = "Top: {0} ({1}x, latest {2})"
        'C5_OldSt' = "Isolated ({0})"
        'C5_OldAct' = "Clean now, log event {0} ({1})"
        'C5_OvSt' = "Overlays ({0})"
        'C5_OvAct' = "Hook conflict: {0}"
        'C5_DetFmt' = "14d: {0} (48h:{1}) | Overlays:{2}"
        'C5_ErrDet' = "AppLog query failed"
        'L6_Hdr' = "[6/12] BATTERY, POWER PLAN, SLEEP (S0/S3) & KERNEL UPTIME"
        'L6_PlanLine' = "  Power Plan: {0} | Fast Startup: {1} | Kernel Uptime: {2}"
        'L6_FsOn' = "Enabled (hybrid boot)"
        'L6_FsOff' = "Disabled (clean boots)"
        'L6_UptimeFmt' = "{0}d {1}h {2}m"
        'L6_Cycles' = "{0} cycles"
        'L6_NoCycles' = "cycles not reported by EC"
        'L6_BatLine' = "  Battery ({0}): Charge {1}% | {2}/{3} mWh | Health {4}% (wear {5}%) | {6}"
        'L6_BatNoCap' = "  Battery: Charge {0}% (mWh capacity not reported)"
        'L6_SleepLine' = "  [Sleep & Blockers] Sleep Mode: {0} | Active Blockers (powercfg /requests): {1}"
        'L6_SleepS0' = "Modern Standby (S0 Low Power Idle)"
        'L6_SleepS3' = "Classic Sleep (S3)"
        'L6_BlkNone' = "None (sleep unobstructed)"
        'L6_BlkSome' = "{0} active -> {1}"
        'C6_AcSt' = "AC Power"
        'C6_BatSt' = "Battery {0}%"
        'C6_ChgSt' = "Charge {0}%"
        'C6_BatDet' = "Wear {0}% | Uptime {1}"
        'C6_UpDet' = "Uptime {0}"
        'C6_BatRep' = "Battery replacement recommended"
        'C6_ErrDet' = "Power audit failed"
        'R_UptimeLong' = "uptime {0}d (reboot recommended)"
        'R_BatHeavy' = "heavy battery wear ({0}%)"
        'R_BatMod' = "moderate battery wear ({0}%)"
        'L7_Hdr' = "[7/12] BIOS, RTC/CMOS CLOCK, BSOD BUGCHECK & MINIDUMP (14-DAY WINDOW)"
        'L7_Board' = "  Board: {0} {1} | BIOS: {2} ({3})"
        'L7_Tech' = "  [BIOS Features] {0}"
        'L7_TechFmt' = "TPM:{0} | SB:{1} | ReBAR:{2} | VT:{3}"
        'L7_RebarOn' = "On ({0}GB)"
        'L7_RebarOnMb' = "On ({0}MB)"
        'L7_RtcOk' = "OK (no RTC power resets in last 14d)"
        'L7_RtcReset' = "CLOCK RESET TO YEAR {0} ({1}) — {2}!"
        'L7_RtcHintLap' = "RTC power loss (on laptops often backed by main battery)"
        'L7_RtcHintPc' = "likely depleted CMOS CR2032 coin cell"
        'L7_RtcTz' = "Timezone conflict ({0}{1} h, {2}) — Dual-boot UTC/LocalTime, VPN or Time-Service (NOT a CMOS fault)"
        'L7_RtcDrift' = "Non-timezone RTC clock drift of {0} h ({1})"
        'L7_RtcLine' = "  [RTC / CMOS & Time (14d)] {0} | Time-Service warnings: {1}{2}"
        'L7_RtcCritLap' = "    [CRITICAL] RTC reset detected — on laptops RTC is often backed by the main battery (check battery/BIOS)."
        'L7_RtcCritPc' = "    [CRITICAL] Depleted motherboard CMOS battery (CR2032) suspected!"
        'L7_BsodSum' = "  [BSOD / Crashes (14d)] Unique BugChecks: {0}{1} | Power-Loss KP41: {2}{3} | Button Resets: {4} | Minidumps: {5}"
        'L7_Kp41Split' = "  [Kernel-Power 41 Breakdown (14d)] Total: {0} -> BSOD-linked/silent: {1} | Button resets: {2}{3} | Pure power loss: {4}"
        'L7_Kp41S0Tag' = " (incl. Modern Standby S0 wake: {0})"
        'L7_LiveKr' = "  [LiveKernelReports (14d)] Dumps found: {0} | Subsystems: {1} | Latest: {2}"
        'L7_LiveKrOk' = "  [LiveKernelReports (14d)] OK — no fresh live kernel dumps."
        'C7_KpBtnSt' = "Freezes ({0}x)"
        'C7_KpBtnAct' = "Button resets ({0}x{1}) — OS/driver hangs"
        'C7_KpBtnS0Bit' = ", S0"
        'C7_LiveKrSt' = "LiveKernel ({0})"
        'C7_LiveKrAct' = "Silent kernel dumps ({0})"
        'L7_BsodRow' = "    - {0} | {1} -> {2}"
        'L7_MdLine' = "    [Minidump] {0} ({1}) | Code: {2}{4} | Suspect driver: {3}"
        'L7_MdHeur' = "{0} (heuristic)"
        'L7_MdParams' = " | Params: {0}"
        'L7_MdUnknown' = "kernel/unknown"
        'C7_OkAct' = "BSOD: 0 | KP41: 0 | RTC OK (14d)"
        'C7_TzAct' = "BSOD: 0 | Timezone offset conflict (RTC OK)"
        'C7_BsodCritAct' = "Crash {0} ({1})"
        'C7_RtcLapSt' = "RTC Reset!"
        'C7_RtcLapAct' = "RTC reset {0} (check battery/RTC)"
        'C7_RtcPcSt' = "Dead CR2032!"
        'C7_RtcPcAct' = "Clock reset {0} — replace CR2032"
        'C7_KpCritAct' = "Frequent power-loss events (latest {0})"
        'C7_Bsod1St' = "1 BSOD (14d)"
        'C7_Bsod1Act' = "Clean now, BSOD {0} ({1})"
        'C7_Kp1St' = "KP41: {0} (14d)"
        'C7_Kp1Act' = "Clean now, reboot in log {0}"
        'C7_DriftSt' = "RTC Drift"
        'C7_DriftLapAct' = "Non-multiple RTC shift {0} (battery/time)"
        'C7_DriftPcAct' = "Non-multiple RTC shift {0} (check CR2032)"
        'C7_ErrDet' = "BIOS query failed"
        'L8_Hdr' = "[8/12] NETWORK AUDIT (LINK, MTU, PACKETS, DNS, PROXY) & PnP"
        'L8_PnpBad' = "  [PnP] [WARNING] Errored/degraded devices: {0}"
        'L8_PnpItem' = "    - {0} [{1}]"
        'L8_PnpOk' = "  [PnP] OK — no device driver errors."
        'L8_NetLine' = "  [Adapter] {0} [{1}]: {2}{3} | {4}"
        'L8_Cap100' = "    [WARNING] Wired link capped at <=100 Mbps — inspect Ethernet cable or router port!"
        'L8_PktWarnFlag' = " [ELEVATED DISCARDS/ERRORS!]"
        'L8_PktLine' = "    MTU: {0} | Discarded packets: RX={1} / TX={2} | Errors: RX={3} / TX={4}{5}"
        'L8_MtuOnly' = "    MTU: {0}"
        'L8_EeeLine' = "    Power Saving (EEE): {0}{1}"
        'L8_PmOff' = " | Allow Power-Off: {0}"
        'L8_ProxyVirt' = "  [Proxy & Virtual NICs] System Proxy: {0} | TUN/TAP/VPN: {1}"
        'L8_ProxyOn' = "ACTIVE ({0})"
        'L8_VirtCnt' = "{0} found ({1})"
        'L8_DnsOk' = "  [DNS] {0} : {1} ms"
        'L8_DnsSys' = "  [DNS] System resolver (VPN/tunnel): {0} ms"
        'L8_DnsFail' = "  [DNS] {0} did not reply directly (VPN/DoH active)"
        'L8_Ping' = "  [Ping 1.1.1.1] Min/Avg/Max: {0}/{1}/{2} ms | Jitter: {3} ms | Loss: {4}% ({5}/{6})"
        'L8_PingGw' = "  [Gateway Ping {0}] Min/Avg/Max: {1}/{2}/{3} ms | Jitter: {4} ms | Loss: {5}% ({6}/{7})"
        'L8_PingFail' = "  [Ping {0}] Unreachable (100% loss)"
        'L8_TcpAutoBad' = "  [TCP Auto-Tuning] [WARNING] AutoTuningLevelLocal = Disabled (broken network tweak — throttles download speed)!"
        'C8_TcpAutoBad' = "TCP Auto-Tuning disabled!"
        'C8_LanLoss' = "Gateway packet loss ({0}%)"
        'L8_WifiPwrWarn' = "    [WARNING] Wi-Fi link is throttled ({0} Mbps) while adapter power-saving (MIMO SMPS / Allow Power-Off) is enabled!"
        'C8_WifiPwr' = "Wi-Fi {0} (power saving active)"
        'C8_NoNet' = "Offline"
        'C8_OkAct' = "Network & PnP drivers healthy"
        'C8_PnpAct' = "Reinstall flagged drivers"
        'C8_Cap100' = "Cable capped at {0}"
        'C8_PktErr' = "Packet discards/errors ({0}/{1})"
        'C8_SlowDns' = "Slow DNS ({0} ms)"
        'C8_DetFmt' = "{0} | DNS:{1} | Ping:{2}"
        'C8_Ms' = "{0}ms"
        'C8_ErrDet' = "Network/PnP query failed"
        'L9_Hdr' = "[9/12] SECURITY, CORE ISOLATION (HVCI), BITLOCKER & UPDATES"
        'L9_AvBase' = "  [Antivirus] Windows Defender: {0}{1}"
        'L9_DefOn' = "Active (defs {0})"
        'L9_DefOff' = "Disabled"
        'L9_AvOther' = " | 3rd-party: {0}"
        'L9_HvciLine' = "  [Core Isolation HVCI] {0}"
        'L9_HvciMbec' = "Enabled (hardware MBEC supported — minimal overhead, ~1–2%)"
        'L9_HvciOld' = "Enabled (no MBEC — may reduce gaming FPS by 5–10% on legacy CPUs)"
        'L9_HvciVbs' = "VBS On, HVCI Off"
        'L9_HvciOff' = "Disabled (maximum CPU throughput)"
        'L9_BlOn' = "  [BitLocker (C:)] ENABLED ({0}){1}"
        'L9_BlSoft' = " [Software: reduces 4K SSD throughput — ensure your recovery key is backed up!]"
        'L9_BlHw' = " [Hardware eDrive — zero speed penalty]"
        'L9_BlOff' = "  [BitLocker (C:)] Disabled (volume not encrypted)."
        'L9_BlUnk' = "  [BitLocker (C:)] Disabled / unsupported."
        'L9_BlErr' = "  [BitLocker (C:)] Status unavailable."
        'L9_UpdLine' = "  [OS Updates] Latest: {0} | WU: {1} | Auto Driver Updates: {2}"
        'L9_TestSignOn' = "  [Driver Signing] [WARNING] Kernel Test Signing / disabled signature enforcement active ({0})!"
        'L9_TestSignOff' = "  [Driver Signing] OK — standard driver signature enforcement active."
        'C9_TestSign' = "kernel test signing"
        'C9_OkAct' = "Security & updates healthy"
        'C9_TweakAct' = "Manual config ({0})"
        'C9_RiskSt' = "Risk / Fault"
        'C9_RiskAct' = "On Stock OS: {0}"
        'C9_DefOff' = "Defender off"
        'C9_WuOff' = "WU off"
        'C9_AvOwn' = "AV:3rd-Party"
        'C9_DefOnShort' = "Def:On"
        'C9_DefOffShort' = "Def:Off"
        'C9_DetFmt' = "{0} | HVCI:{1} | BL:{2}"
        'C9_ErrDet' = "Security audit failed"
        'L10_Hdr' = "[10/12] WMI REPOSITORY, PERFOS COUNTERS & VSS RESTORE POINTS (14D)"
        'L10_WmiOk' = "  [WMI Repository] [OK] WMI repository is consistent."
        'L10_WmiBad' = "  [WMI Repository] [CORRUPT!] Repair required (winmgmt /salvagerepository)."
        'L10_PerfOk' = "  [PerfOS Counters] OK — performance counters respond normally."
        'L10_PerfBad' = "  [PerfOS Counters] [WARNING] Performance counters broken or disabled (try lodctr /R)."
        'L10_VssHasRp' = "  [Restore Points / VSS (14d)] Points: {0} (latest: {1} — {2}) | VSS Errors: {3}{4}"
        'L10_VssNoRp' = "  [Restore Points / VSS (14d)] Points: 0 (System Restore disabled) | VSS Errors: {0}{1}{2}"
        'L10_VssNorm' = " [Normal while System Restore is disabled — not a fault]"
        'L10_VssTail' = " (48h: {0}, latest: {1})"
        'C10_OkAct' = "WMI, counters & VSS healthy"
        'C10_WmiBadSt' = "WMI Corrupt!"
        'C10_WmiBadAct' = "WMI repository corrupt (run salvage)"
        'C10_PerfSt' = "PerfOS Fault"
        'C10_PerfAct' = "Performance counters broken (lodctr /R)"
        'C10_NoRpVss' = "WMI OK; restore off (VSS {0} — normal)"
        'C10_NoRpTwk' = "WMI OK; System Restore off (tweak)"
        'C10_NoRpStk' = "WMI OK (System Restore disabled)"
        'C10_VssCritSt' = "VSS Faults"
        'C10_VssCritAct' = "Repeated VSS errors ({0}, latest {1})"
        'C10_VssWarnAct' = "VSS event in log {0} ({1})"
        'C10_DetFmt' = "WMI:{0} | Points:{1} ({2}) | VSS:{3}"
        'C10_ErrDet' = "WMI/VSS query failed"
        'L11_Hdr' = "[11/12] WINSXS COMPONENT STORE & PENDING REBOOT QUEUE"
        'L11_Pend' = "  [Pending Reboot] CBS RebootPending: {0} | WU RebootRequired: {1} | PendingFileRenameOperations: {2} entries"
        'L11_PendWarn' = "    [WARNING] Windows is awaiting a clean reboot to finalize pending updates/drivers."
        'L11_SxsDeep' = "  [WinSxS Analysis] Actual Size: {0} | Backups: {1} | Cache: {2} | Cleanup Rec.: {3}"
        'L11_SxsTempDeep' = "  [WinSxS\Temp] Temporary cache: {0} MB"
        'L11_SxsNoDeep' = "  [WinSxS] WinSxS\Temp: {0} MB (enable DISM + SFC + WinSxS checkbox for full store analysis)"
        'L11_SxsErr' = "  [WinSxS] WinSxS\Temp: {0} MB (full store analysis unavailable)"
        'C11_OkAct' = "No pending reboot or WinSxS bloat"
        'C11_NeedReboot' = "reboot required"
        'C11_NeedClean' = "WinSxS cleanup recommended"
        'C11_TempMb' = "WinSxS\Temp {0} MB"
        'C11_DetFmt' = "{0} | Reboot:{1} | PFR:{2}"
        'C11_ErrDet' = "WinSxS check failed"
        'L12_Hdr' = "[12/12] WINDOWS 11 INTEGRITY (DISM /ScanHealth + SFC /verifyonly + AUTO-CLEANUP)"
        'L12_DismOk' = "  [OK] DISM /ScanHealth: No component store corruption detected."
        'L12_DismWarn' = "  [WARNING] DISM (exit {0}): {1}"
        'L12_SfcOk' = "  [OK] SFC /verifyonly: No integrity violations found."
        'L12_SfcMod' = "  [INFO] SFC /verifyonly found modified files (tweaks or custom drivers):"
        'L12_CleanLine' = "  [AUTO-CLEANUP] Removed {0} DISM/SFC artifacts | Reclaimed: ~{1} MB{2}"
        'L12_CbsReset' = " | CBS.log flushed"
        'L12_CbsBusy' = " | CBS.log locked by OS (auto-rotates)"
        'L12_TiActive' = " | TrustedInstaller was active before scan — CBS.log left intact"
        'L12_Skipped' = "[12/12] DISM and SFC skipped (fast mode)."
        'C12_OkAct' = "OS intact, logs cleaned"
        'C12_NoAction' = "No action required"
        'C12_TweakAct' = "Store healthy (tweaks/drivers)"
        'C12_TweakSum' = "Store healthy (Tweak-Aware)"
        'C12_ModSt' = "Modified"
        'C12_ModAct' = "Review modified files in log"
        'C12_ModSum' = "Modified system files on Stock OS"
        'C12_BadSt' = "Corrupted"
        'C12_BadDet' = "DISM detected corruption"
        'C12_BadAct' = "Run DISM /RestoreHealth"
        'C12_BadSum' = "Run DISM /RestoreHealth"
        'C12_SkipAct' = "DISM/SFC disabled"
        'Sum_Hdr' = "  DIAGNOSTIC SUMMARY (14-DAY WINDOW) | PROFILE: {0}"
        'Sum_Row' = "  {0} {1,-21} | {2}"
        'Sum_TagCrit' = "[  CRITICAL ]"
        'Sum_TagWarn' = "[  WARNING  ]"
        'Sum_TagTweak' = "[ OK/TWEAK  ]"
        'Sum_TagOk' = "[    OK     ]"
        'Sum_DiskDelta' = "  Auto-Cleanup (Zero-Bloat): removed DISM/SFC temp artifacts: ~{0} MB | Current free space on C: {1} GB"
        'Sum_Finished' = "  DIAGNOSTICS COMPLETED: {0}"
        'Sum_HintAi' = "  Tip: Click «AI Analyst» in the toolbar for an in-memory neural root-cause verdict."
        'Banner_ItemColon' = "{0}: {1}"
        'Banner_ItemParen' = "{0} ({1})"
        'Comp_1' = "SSD & NTFS"
        'Comp_2' = "CPU & WHEA Bus"
        'Comp_3' = "GPU & Displays"
        'Comp_4' = "RAM & Kernel Leaks"
        'Comp_5' = "Crashes & Overlays"
        'Comp_6' = "Battery & Power"
        'Comp_7' = "BIOS, RTC & BSOD"
        'Comp_8' = "Network & Drivers"
        'Comp_9' = "Security & Updates"
        'Comp_10' = "WMI & Restore/VSS"
        'Comp_11' = "WinSxS & Reboot"
        'Comp_12' = "Windows 11 (OS)"
        'Log_Err' = "  [ERROR] {0}"
        'Log_AutoCleanWarn' = "  [AUTO-CLEANUP] Warning: {0}"
        'BC_0x0000001a' = "MEMORY_MANAGEMENT — memory fault (RAM, unstable XMP, Pagefile, or driver)"
        'BC_0x00000050' = "PAGE_FAULT_IN_NONPAGED_AREA — invalid memory access (RAM, driver, or NTFS)"
        'BC_0x0000000a' = "IRQL_NOT_LESS_OR_EQUAL — kernel driver conflict or unstable RAM/OC"
        'BC_0x000000d1' = "DRIVER_IRQL_NOT_LESS_OR_EQUAL — faulty driver (NIC, audio, chipset, or anti-cheat)"
        'BC_0x0000003b' = "SYSTEM_SERVICE_EXCEPTION — system service or GPU driver exception"
        'BC_0x0000007e' = "SYSTEM_THREAD_EXCEPTION_NOT_HANDLED — system or GPU driver thread crash"
        'BC_0x0000008e' = "KERNEL_MODE_EXCEPTION_NOT_HANDLED — kernel driver fault or bad RAM"
        'BC_0x0000001e' = "KMODE_EXCEPTION_NOT_HANDLED — critical kernel driver / anti-cheat exception"
        'BC_0x00000116' = "VIDEO_TDR_FAILURE — GPU timeout / driver hang (thermals, driver, or GPU)"
        'BC_0x00000119' = "VIDEO_SCHEDULER_INTERNAL_ERROR — GPU scheduler failure (driver/DirectX)"
        'BC_0x00000124' = "WHEA_UNCORRECTABLE_ERROR — CPU/bus hardware fault (undervolt, OC, or thermals)"
        'BC_0x00000101' = "CLOCK_WATCHDOG_TIMEOUT — CPU core deadlock (insufficient Vcore or OC)"
        'BC_0x00000133' = "DPC_WATCHDOG_VIOLATION — driver hang (SSD controller, Wi-Fi, or GPU)"
        'BC_0x0000009f' = "DRIVER_POWER_STATE_FAILURE — driver sleep/wake power transition hang (Optimus/Wi-Fi)"
        'BC_0x0000007a' = "KERNEL_DATA_INPAGE_ERROR — disk read failure (SSD, SATA cable, or NTFS)"
        'BC_0x00000077' = "KERNEL_STACK_INPAGE_ERROR — kernel stack disk read fault (SSD/cable)"
        'BC_0x000000ed' = "UNMOUNTABLE_BOOT_VOLUME — corrupted boot volume or drive failure"
        'BC_0x000000ef' = "CRITICAL_PROCESS_DIED — critical Windows system process terminated"
        'BC_0x00000139' = "KERNEL_SECURITY_CHECK_FAILURE — kernel data corruption (RAM/driver)"
        'BC_0x0000004e' = "PFN_LIST_CORRUPT — RAM page frame table corruption (run MemTest86)"
        'BC_0x000000f4' = "CRITICAL_OBJECT_TERMINATION — system drive dropout or critical service crash"
        'BC_0x00000109' = "CRITICAL_STRUCTURE_CORRUPTION — kernel memory modified (driver/anti-cheat/RAM)"
        'BC_0x000000c2' = "BAD_POOL_CALLER — faulty kernel driver pool memory call"
        'BC_0x000000c5' = "DRIVER_CORRUPTED_EXPOOL — kernel memory pool corrupted by driver"
        'BC_0x000000fc' = "ATTEMPTED_EXECUTE_OF_NOEXECUTE_MEMORY — driver bug or DEP violation"
        'BC_0x00000154' = "UNEXPECTED_STORE_EXCEPTION — compressed memory store or SSD dropout"
        'BC_Unknown' = "Code {0} (inspect dump in C:\Windows\Minidump)"
    }
}

try {
    if (-not ([System.Management.Automation.PSTypeName]'HealthAiEngine').Type) {
        Add-Type -TypeDefinition $nativeHelpersCs -Language CSharp
    }
} catch {
    $uIso = try { (Get-UICulture).TwoLetterISOLanguageName.ToLowerInvariant() } catch { 'en' }
    $cLang = if ($uIso -in @('ru','be','uk','kk')) { 'RU' } else { 'EN' }
    $errMsg = [string]::Format([System.Globalization.CultureInfo]::CurrentCulture, [string]$LangDict[$cLang]['Err_CsCompile'], [object[]]@([string]$_.Exception.Message))
    [System.Windows.MessageBox]::Show($errMsg, 'PC Health Monitor v5.7.2 GLOBAL', 'OK', 'Warning') | Out-Null
}

try {
[xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="PC Health Monitor v5.7.2 GLOBAL"
        Height="850" Width="1180" MinHeight="700" MinWidth="980"
        WindowStartupLocation="CenterScreen"
        Background="#0A0D12" Foreground="#E6EDF3" FontFamily="Segoe UI">

    <Window.Resources>
        <Style x:Key="PrimaryBtn" TargetType="Button">
            <Setter Property="Background" Value="#2563EB"/>
            <Setter Property="Foreground" Value="#FFFFFF"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="Padding" Value="16,8"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bdr" Background="{TemplateBinding Background}" CornerRadius="7" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bdr" Property="Background" Value="#3B82F6"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="bdr" Property="Background" Value="#1D4ED8"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="bdr" Property="Background" Value="#1E293B"/>
                                <Setter Property="Foreground" Value="#64748B"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="AiBtn" TargetType="Button">
            <Setter Property="Background" Value="#3B1D74"/>
            <Setter Property="Foreground" Value="#E9D5FF"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="FontSize" Value="12.5"/>
            <Setter Property="Padding" Value="13,8"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bdr" Background="{TemplateBinding Background}" BorderBrush="#6D28D9" BorderThickness="1" CornerRadius="7" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bdr" Property="Background" Value="#4C1D95"/>
                                <Setter TargetName="bdr" Property="BorderBrush" Value="#8B5CF6"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="bdr" Property="Background" Value="#2E1065"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter Property="Opacity" Value="0.42"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="SecondaryBtn" TargetType="Button">
            <Setter Property="Background" Value="#161C27"/>
            <Setter Property="Foreground" Value="#D1D5DB"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="Padding" Value="11,8"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bdr" Background="{TemplateBinding Background}" BorderBrush="#293242" BorderThickness="1" CornerRadius="7" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bdr" Property="Background" Value="#202838"/>
                                <Setter TargetName="bdr" Property="BorderBrush" Value="#3D4B63"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter Property="Opacity" Value="0.45"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="CleanBtn" TargetType="Button">
            <Setter Property="Background" Value="#13241B"/>
            <Setter Property="Foreground" Value="#86EFAC"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="Padding" Value="11,8"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bdr" Background="{TemplateBinding Background}" BorderBrush="#244A35" BorderThickness="1" CornerRadius="7" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bdr" Property="Background" Value="#1B3427"/>
                                <Setter TargetName="bdr" Property="BorderBrush" Value="#366B4D"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter Property="Opacity" Value="0.45"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="LangBtn" TargetType="Button">
            <Setter Property="Background" Value="#141C2B"/>
            <Setter Property="BorderBrush" Value="#2A3B59"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="10,4"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bdr" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="14" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bdr" Property="Background" Value="#1C2940"/>
                                <Setter TargetName="bdr" Property="BorderBrush" Value="#3B82F6"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="bdr" Property="Background" Value="#0F172A"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="CardBorder" TargetType="Border">
            <Setter Property="Background" Value="#121721"/>
            <Setter Property="BorderBrush" Value="#222A39"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="CornerRadius" Value="9"/>
            <Setter Property="Margin" Value="3.5"/>
            <Setter Property="Padding" Value="11,8"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Style.Triggers>
                <Trigger Property="IsMouseOver" Value="True">
                    <Setter Property="Background" Value="#182030"/>
                </Trigger>
            </Style.Triggers>
        </Style>
    </Window.Resources>

    <Grid Margin="16">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <!-- Header -->
        <Grid Grid.Row="0" Margin="0,0,0,10">
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="Auto"/>
            </Grid.ColumnDefinitions>
            <StackPanel Grid.Column="0">
                <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                    <TextBlock Text="PC Health Monitor" FontSize="21" FontWeight="Bold" Foreground="#F9FAFB"/>
                    <Border Background="#17233B" BorderBrush="#2D4A7C" BorderThickness="1" CornerRadius="6" Padding="8,2" Margin="10,2,0,0" VerticalAlignment="Center">
                        <TextBlock Text="v5.7.2 GLOBAL" FontSize="10" FontWeight="Bold" Foreground="#60A5FA"/>
                    </Border>
                </StackPanel>
                <TextBlock x:Name="LblSubHeader" Text="PC Health Monitor v5.7.2 GLOBAL" FontSize="11.5" Foreground="#8B949E" Margin="0,2,0,0"/>
            </StackPanel>
            <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center">
                <Button x:Name="BtnLang" Style="{StaticResource LangBtn}" Margin="0,0,7,0">
                    <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                        <TextBlock Text="🌐 " FontSize="11" Foreground="#93C5FD" VerticalAlignment="Center"/>
                        <TextBlock x:Name="LblLangRu" Text="RU" FontSize="10.5" FontWeight="Bold" Foreground="#60A5FA" VerticalAlignment="Center"/>
                        <TextBlock Text=" | " FontSize="10.5" Foreground="#475569" VerticalAlignment="Center"/>
                        <TextBlock x:Name="LblLangEn" Text="EN" FontSize="10.5" FontWeight="SemiBold" Foreground="#64748B" VerticalAlignment="Center"/>
                    </StackPanel>
                </Button>
                <Border x:Name="ProfileBadge" Background="#171C27" BorderBrush="#2A3345" BorderThickness="1" CornerRadius="14" Padding="10,4" Margin="0,0,7,0">
                    <StackPanel Orientation="Horizontal">
                        <Ellipse x:Name="ProfileDot" Width="7" Height="7" Fill="#9CA3AF" Margin="0,0,6,0" VerticalAlignment="Center"/>
                        <TextBlock x:Name="LblProfileTag" Text="PROFILE: IDLE" FontSize="10.5" FontWeight="Bold" Foreground="#9CA3AF"/>
                    </StackPanel>
                </Border>
                <Border Background="#0E261C" BorderBrush="#1D6644" BorderThickness="1" CornerRadius="14" Padding="10,4">
                    <StackPanel Orientation="Horizontal">
                        <Ellipse Width="7" Height="7" Fill="#4ADE80" Margin="0,0,6,0" VerticalAlignment="Center"/>
                        <TextBlock x:Name="LblZeroBloat" Text="ZERO-BLOAT MODE" FontSize="10.5" FontWeight="Bold" Foreground="#4ADE80"/>
                    </StackPanel>
                </Border>
            </StackPanel>
        </Grid>

        <!-- 12 Diagnostic Cards (4 columns x 3 rows) -->
        <UniformGrid Grid.Row="1" Columns="4" Rows="3" Margin="-3.5,0,-3.5,8">
            <Border x:Name="Card1Border" Style="{StaticResource CardBorder}">
                <StackPanel>
                    <StackPanel Orientation="Horizontal">
                        <Ellipse x:Name="Card1Dot" Width="7" Height="7" Fill="#4B5563" Margin="0,0,6,0" VerticalAlignment="Center"/>
                        <TextBlock x:Name="Card1Title" Text="MODULE 1" FontSize="9.5" FontWeight="Bold" Foreground="#8B949E"/>
                    </StackPanel>
                    <TextBlock x:Name="Card1Status" Text="Idle" FontSize="14" FontWeight="Bold" Foreground="#9CA3AF" Margin="0,3,0,1"/>
                    <TextBlock x:Name="Card1Detail" Text="—" FontSize="10.5" Foreground="#9CA3AF" TextTrimming="CharacterEllipsis"/>
                    <TextBlock x:Name="Card1Verdict" Text="—" FontSize="10" FontWeight="SemiBold" Foreground="#6B7280" Margin="0,2,0,0" TextTrimming="CharacterEllipsis"/>
                </StackPanel>
            </Border>
            <Border x:Name="Card2Border" Style="{StaticResource CardBorder}">
                <StackPanel>
                    <StackPanel Orientation="Horizontal">
                        <Ellipse x:Name="Card2Dot" Width="7" Height="7" Fill="#4B5563" Margin="0,0,6,0" VerticalAlignment="Center"/>
                        <TextBlock x:Name="Card2Title" Text="MODULE 2" FontSize="9.5" FontWeight="Bold" Foreground="#8B949E"/>
                    </StackPanel>
                    <TextBlock x:Name="Card2Status" Text="Idle" FontSize="14" FontWeight="Bold" Foreground="#9CA3AF" Margin="0,3,0,1"/>
                    <TextBlock x:Name="Card2Detail" Text="—" FontSize="10.5" Foreground="#9CA3AF" TextTrimming="CharacterEllipsis"/>
                    <TextBlock x:Name="Card2Verdict" Text="—" FontSize="10" FontWeight="SemiBold" Foreground="#6B7280" Margin="0,2,0,0" TextTrimming="CharacterEllipsis"/>
                </StackPanel>
            </Border>
            <Border x:Name="Card3Border" Style="{StaticResource CardBorder}">
                <StackPanel>
                    <StackPanel Orientation="Horizontal">
                        <Ellipse x:Name="Card3Dot" Width="7" Height="7" Fill="#4B5563" Margin="0,0,6,0" VerticalAlignment="Center"/>
                        <TextBlock x:Name="Card3Title" Text="MODULE 3" FontSize="9.5" FontWeight="Bold" Foreground="#8B949E"/>
                    </StackPanel>
                    <TextBlock x:Name="Card3Status" Text="Idle" FontSize="14" FontWeight="Bold" Foreground="#9CA3AF" Margin="0,3,0,1"/>
                    <TextBlock x:Name="Card3Detail" Text="—" FontSize="10.5" Foreground="#9CA3AF" TextTrimming="CharacterEllipsis"/>
                    <TextBlock x:Name="Card3Verdict" Text="—" FontSize="10" FontWeight="SemiBold" Foreground="#6B7280" Margin="0,2,0,0" TextTrimming="CharacterEllipsis"/>
                </StackPanel>
            </Border>
            <Border x:Name="Card4Border" Style="{StaticResource CardBorder}">
                <StackPanel>
                    <StackPanel Orientation="Horizontal">
                        <Ellipse x:Name="Card4Dot" Width="7" Height="7" Fill="#4B5563" Margin="0,0,6,0" VerticalAlignment="Center"/>
                        <TextBlock x:Name="Card4Title" Text="MODULE 4" FontSize="9.5" FontWeight="Bold" Foreground="#8B949E"/>
                    </StackPanel>
                    <TextBlock x:Name="Card4Status" Text="Idle" FontSize="14" FontWeight="Bold" Foreground="#9CA3AF" Margin="0,3,0,1"/>
                    <TextBlock x:Name="Card4Detail" Text="—" FontSize="10.5" Foreground="#9CA3AF" TextTrimming="CharacterEllipsis"/>
                    <TextBlock x:Name="Card4Verdict" Text="—" FontSize="10" FontWeight="SemiBold" Foreground="#6B7280" Margin="0,2,0,0" TextTrimming="CharacterEllipsis"/>
                </StackPanel>
            </Border>
            <Border x:Name="Card5Border" Style="{StaticResource CardBorder}">
                <StackPanel>
                    <StackPanel Orientation="Horizontal">
                        <Ellipse x:Name="Card5Dot" Width="7" Height="7" Fill="#4B5563" Margin="0,0,6,0" VerticalAlignment="Center"/>
                        <TextBlock x:Name="Card5Title" Text="MODULE 5" FontSize="9.5" FontWeight="Bold" Foreground="#8B949E"/>
                    </StackPanel>
                    <TextBlock x:Name="Card5Status" Text="Idle" FontSize="14" FontWeight="Bold" Foreground="#9CA3AF" Margin="0,3,0,1"/>
                    <TextBlock x:Name="Card5Detail" Text="—" FontSize="10.5" Foreground="#9CA3AF" TextTrimming="CharacterEllipsis"/>
                    <TextBlock x:Name="Card5Verdict" Text="—" FontSize="10" FontWeight="SemiBold" Foreground="#6B7280" Margin="0,2,0,0" TextTrimming="CharacterEllipsis"/>
                </StackPanel>
            </Border>
            <Border x:Name="Card6Border" Style="{StaticResource CardBorder}">
                <StackPanel>
                    <StackPanel Orientation="Horizontal">
                        <Ellipse x:Name="Card6Dot" Width="7" Height="7" Fill="#4B5563" Margin="0,0,6,0" VerticalAlignment="Center"/>
                        <TextBlock x:Name="Card6Title" Text="MODULE 6" FontSize="9.5" FontWeight="Bold" Foreground="#8B949E"/>
                    </StackPanel>
                    <TextBlock x:Name="Card6Status" Text="Idle" FontSize="14" FontWeight="Bold" Foreground="#9CA3AF" Margin="0,3,0,1"/>
                    <TextBlock x:Name="Card6Detail" Text="—" FontSize="10.5" Foreground="#9CA3AF" TextTrimming="CharacterEllipsis"/>
                    <TextBlock x:Name="Card6Verdict" Text="—" FontSize="10" FontWeight="SemiBold" Foreground="#6B7280" Margin="0,2,0,0" TextTrimming="CharacterEllipsis"/>
                </StackPanel>
            </Border>
            <Border x:Name="Card7Border" Style="{StaticResource CardBorder}">
                <StackPanel>
                    <StackPanel Orientation="Horizontal">
                        <Ellipse x:Name="Card7Dot" Width="7" Height="7" Fill="#4B5563" Margin="0,0,6,0" VerticalAlignment="Center"/>
                        <TextBlock x:Name="Card7Title" Text="MODULE 7" FontSize="9.5" FontWeight="Bold" Foreground="#8B949E"/>
                    </StackPanel>
                    <TextBlock x:Name="Card7Status" Text="Idle" FontSize="14" FontWeight="Bold" Foreground="#9CA3AF" Margin="0,3,0,1"/>
                    <TextBlock x:Name="Card7Detail" Text="—" FontSize="10.5" Foreground="#9CA3AF" TextTrimming="CharacterEllipsis"/>
                    <TextBlock x:Name="Card7Verdict" Text="—" FontSize="10" FontWeight="SemiBold" Foreground="#6B7280" Margin="0,2,0,0" TextTrimming="CharacterEllipsis"/>
                </StackPanel>
            </Border>
            <Border x:Name="Card8Border" Style="{StaticResource CardBorder}">
                <StackPanel>
                    <StackPanel Orientation="Horizontal">
                        <Ellipse x:Name="Card8Dot" Width="7" Height="7" Fill="#4B5563" Margin="0,0,6,0" VerticalAlignment="Center"/>
                        <TextBlock x:Name="Card8Title" Text="MODULE 8" FontSize="9.5" FontWeight="Bold" Foreground="#8B949E"/>
                    </StackPanel>
                    <TextBlock x:Name="Card8Status" Text="Idle" FontSize="14" FontWeight="Bold" Foreground="#9CA3AF" Margin="0,3,0,1"/>
                    <TextBlock x:Name="Card8Detail" Text="—" FontSize="10.5" Foreground="#9CA3AF" TextTrimming="CharacterEllipsis"/>
                    <TextBlock x:Name="Card8Verdict" Text="—" FontSize="10" FontWeight="SemiBold" Foreground="#6B7280" Margin="0,2,0,0" TextTrimming="CharacterEllipsis"/>
                </StackPanel>
            </Border>
            <Border x:Name="Card9Border" Style="{StaticResource CardBorder}">
                <StackPanel>
                    <StackPanel Orientation="Horizontal">
                        <Ellipse x:Name="Card9Dot" Width="7" Height="7" Fill="#4B5563" Margin="0,0,6,0" VerticalAlignment="Center"/>
                        <TextBlock x:Name="Card9Title" Text="MODULE 9" FontSize="9.5" FontWeight="Bold" Foreground="#8B949E"/>
                    </StackPanel>
                    <TextBlock x:Name="Card9Status" Text="Idle" FontSize="14" FontWeight="Bold" Foreground="#9CA3AF" Margin="0,3,0,1"/>
                    <TextBlock x:Name="Card9Detail" Text="—" FontSize="10.5" Foreground="#9CA3AF" TextTrimming="CharacterEllipsis"/>
                    <TextBlock x:Name="Card9Verdict" Text="—" FontSize="10" FontWeight="SemiBold" Foreground="#6B7280" Margin="0,2,0,0" TextTrimming="CharacterEllipsis"/>
                </StackPanel>
            </Border>
            <Border x:Name="Card10Border" Style="{StaticResource CardBorder}">
                <StackPanel>
                    <StackPanel Orientation="Horizontal">
                        <Ellipse x:Name="Card10Dot" Width="7" Height="7" Fill="#4B5563" Margin="0,0,6,0" VerticalAlignment="Center"/>
                        <TextBlock x:Name="Card10Title" Text="MODULE 10" FontSize="9.5" FontWeight="Bold" Foreground="#8B949E"/>
                    </StackPanel>
                    <TextBlock x:Name="Card10Status" Text="Idle" FontSize="14" FontWeight="Bold" Foreground="#9CA3AF" Margin="0,3,0,1"/>
                    <TextBlock x:Name="Card10Detail" Text="—" FontSize="10.5" Foreground="#9CA3AF" TextTrimming="CharacterEllipsis"/>
                    <TextBlock x:Name="Card10Verdict" Text="—" FontSize="10" FontWeight="SemiBold" Foreground="#6B7280" Margin="0,2,0,0" TextTrimming="CharacterEllipsis"/>
                </StackPanel>
            </Border>
            <Border x:Name="Card11Border" Style="{StaticResource CardBorder}">
                <StackPanel>
                    <StackPanel Orientation="Horizontal">
                        <Ellipse x:Name="Card11Dot" Width="7" Height="7" Fill="#4B5563" Margin="0,0,6,0" VerticalAlignment="Center"/>
                        <TextBlock x:Name="Card11Title" Text="MODULE 11" FontSize="9.5" FontWeight="Bold" Foreground="#8B949E"/>
                    </StackPanel>
                    <TextBlock x:Name="Card11Status" Text="Idle" FontSize="14" FontWeight="Bold" Foreground="#9CA3AF" Margin="0,3,0,1"/>
                    <TextBlock x:Name="Card11Detail" Text="—" FontSize="10.5" Foreground="#9CA3AF" TextTrimming="CharacterEllipsis"/>
                    <TextBlock x:Name="Card11Verdict" Text="—" FontSize="10" FontWeight="SemiBold" Foreground="#6B7280" Margin="0,2,0,0" TextTrimming="CharacterEllipsis"/>
                </StackPanel>
            </Border>
            <Border x:Name="Card12Border" Style="{StaticResource CardBorder}">
                <StackPanel>
                    <StackPanel Orientation="Horizontal">
                        <Ellipse x:Name="Card12Dot" Width="7" Height="7" Fill="#4B5563" Margin="0,0,6,0" VerticalAlignment="Center"/>
                        <TextBlock x:Name="Card12Title" Text="MODULE 12" FontSize="9.5" FontWeight="Bold" Foreground="#8B949E"/>
                    </StackPanel>
                    <TextBlock x:Name="Card12Status" Text="Idle" FontSize="14" FontWeight="Bold" Foreground="#9CA3AF" Margin="0,3,0,1"/>
                    <TextBlock x:Name="Card12Detail" Text="—" FontSize="10.5" Foreground="#9CA3AF" TextTrimming="CharacterEllipsis"/>
                    <TextBlock x:Name="Card12Verdict" Text="—" FontSize="10" FontWeight="SemiBold" Foreground="#6B7280" Margin="0,2,0,0" TextTrimming="CharacterEllipsis"/>
                </StackPanel>
            </Border>
        </UniformGrid>

        <!-- Overall Standard Verdict Banner -->
        <Border x:Name="VerdictBanner" Grid.Row="2" Background="#121721" BorderBrush="#232D3F" BorderThickness="1" CornerRadius="8" Padding="13,9" Margin="0,0,0,7">
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="*"/>
                </Grid.ColumnDefinitions>
                <Border x:Name="VerdictBadge" Grid.Column="0" Background="#1F2937" CornerRadius="6" Padding="10,4" Margin="0,0,12,0" VerticalAlignment="Center">
                    <TextBlock x:Name="LblVerdictTag" Text="VERDICT" FontSize="11" FontWeight="Bold" Foreground="#9CA3AF"/>
                </Border>
                <StackPanel Grid.Column="1" VerticalAlignment="Center">
                    <TextBlock x:Name="LblVerdictTitle" Text="—" FontSize="12.5" FontWeight="SemiBold" Foreground="#E5E7EB"/>
                    <TextBlock x:Name="LblVerdictSub" Text="—" FontSize="11" Foreground="#8B949E" Margin="0,1,0,0" TextWrapping="Wrap"/>
                </StackPanel>
            </Grid>
        </Border>

        <!-- Optional AI Neural Verdict Panel -->
        <Border x:Name="AiVerdictPanel" Grid.Row="3" Visibility="Collapsed" MaxHeight="215" Background="#161029" BorderBrush="#5B21B6" BorderThickness="1" CornerRadius="8" Padding="11,8" Margin="0,0,0,8">
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="170"/>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                <StackPanel Grid.Column="0" Margin="0,0,11,0" VerticalAlignment="Top">
                    <Border x:Name="AiScoreBadge" Background="#2E1065" BorderBrush="#7C3AED" BorderThickness="1" CornerRadius="6" Padding="8,5">
                        <StackPanel>
                            <TextBlock x:Name="LblAiScore" Text="AI SCORE: --/100" FontSize="11.5" FontWeight="Bold" Foreground="#DDD6FE" HorizontalAlignment="Center"/>
                            <TextBlock x:Name="LblAiTag" Text="NEURAL VERDICT" FontSize="9.5" FontWeight="Bold" Foreground="#C4B5FD" HorizontalAlignment="Center" Margin="0,1,0,0" TextTrimming="CharacterEllipsis"/>
                        </StackPanel>
                    </Border>
                    <Border x:Name="AiGamingBadge" Background="#172554" BorderBrush="#3B82F6" BorderThickness="1" CornerRadius="6" Padding="8,4" Margin="0,5,0,0">
                        <StackPanel>
                            <TextBlock x:Name="LblAiGamingScore" Text="OS GAMING: --/100" FontSize="10.5" FontWeight="Bold" Foreground="#BFDBFE" HorizontalAlignment="Center"/>
                            <TextBlock x:Name="LblAiGamingTag" Text="—" FontSize="9" FontWeight="SemiBold" Foreground="#93C5FD" HorizontalAlignment="Center" Margin="0,1,0,0" TextTrimming="CharacterEllipsis"/>
                        </StackPanel>
                    </Border>
                    <Border Background="#1B1630" BorderBrush="#433878" BorderThickness="1" CornerRadius="5" Padding="6,3" Margin="0,5,0,0">
                        <TextBlock x:Name="LblAiPersona" Text="—" FontSize="9.5" FontWeight="SemiBold" Foreground="#C4B5FD" HorizontalAlignment="Center" TextTrimming="CharacterEllipsis"/>
                    </Border>
                    <Border Background="#121C2D" BorderBrush="#2A446E" BorderThickness="1" CornerRadius="5" Padding="6,3" Margin="0,4,0,0">
                        <TextBlock x:Name="LblAiCoverage" Text="COVERAGE: --%" FontSize="9.5" FontWeight="SemiBold" Foreground="#93C5FD" HorizontalAlignment="Center" TextTrimming="CharacterEllipsis"/>
                    </Border>
                </StackPanel>
                <Grid Grid.Column="1">
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                    </Grid.RowDefinitions>
                    <TextBlock x:Name="LblAiVerdictLine" Grid.Row="0" Text="—" FontSize="12" FontWeight="Bold" Foreground="#F3E8FF" TextTrimming="CharacterEllipsis"/>
                    <TextBlock x:Name="LblAiRisks" Grid.Row="1" Text="—" FontSize="10.5" FontFamily="Consolas" Foreground="#A78BFA" Margin="0,1,0,4" TextTrimming="CharacterEllipsis"/>
                    <Border Grid.Row="2" Background="#0E0A1B" BorderBrush="#312257" BorderThickness="1" CornerRadius="6" Padding="7,5">
                        <TextBox x:Name="TxtAiBody" Background="Transparent" Foreground="#E9D5FF" BorderThickness="0"
                                 FontFamily="Consolas" FontSize="10.8" IsReadOnly="True" TextWrapping="Wrap"
                                 VerticalScrollBarVisibility="Auto" AcceptsReturn="True"/>
                    </Border>
                </Grid>
                <Button x:Name="BtnAiClose" Grid.Column="2" Content="✕" Width="25" Height="25" VerticalAlignment="Top" Margin="8,0,0,0"
                        Background="#271748" Foreground="#C4B5FD" BorderBrush="#4C1D95" BorderThickness="1" Cursor="Hand"/>
            </Grid>
        </Border>

        <!-- Controls -->
        <Grid Grid.Row="4" Margin="0,0,0,8">
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="Auto"/>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="Auto"/>
            </Grid.ColumnDefinitions>
            <StackPanel Grid.Column="0" Orientation="Horizontal">
                <Button x:Name="BtnStart" Content="Start Diagnostics" Style="{StaticResource PrimaryBtn}" Margin="0,0,6,0"/>
                <Button x:Name="BtnAiAnalyze" Content="AI Analyst" Style="{StaticResource AiBtn}" IsEnabled="False" Margin="0,0,6,0"/>
                <Button x:Name="BtnClean" Content="Clean Temp &amp; CBS" Style="{StaticResource CleanBtn}" Margin="0,0,6,0"/>
                <Button x:Name="BtnSave" Content="Save Report" Style="{StaticResource SecondaryBtn}" IsEnabled="False" Margin="0,0,5,0"/>
                <Button x:Name="BtnCopy" Content="Copy Log" Style="{StaticResource SecondaryBtn}" IsEnabled="False"/>
            </StackPanel>
            <StackPanel Grid.Column="2" Orientation="Horizontal" VerticalAlignment="Center">
                <CheckBox x:Name="ChkSsdBench" Content="SSD Bench (64 MB)" IsChecked="True"
                          VerticalAlignment="Center" Foreground="#D1D5DB" FontSize="11.5" Margin="0,0,10,0"/>
                <CheckBox x:Name="ChkDeep" Content="DISM + SFC + WinSxS" IsChecked="True"
                          VerticalAlignment="Center" Foreground="#D1D5DB" FontSize="11.5" Margin="0,0,10,0"/>
                <CheckBox x:Name="ChkAiAuto" Content="Auto AI Verdict" IsChecked="False"
                          VerticalAlignment="Center" Foreground="#C4B5FD" FontSize="11.5"/>
            </StackPanel>
        </Grid>

        <!-- Progress -->
        <StackPanel Grid.Row="5" Margin="0,0,0,7">
            <Grid Margin="0,0,0,3">
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                <TextBlock x:Name="LblProgress" Grid.Column="0" Text="Ready." FontSize="11.5" Foreground="#8B949E"/>
                <TextBlock x:Name="LblPercent" Grid.Column="1" Text="0%" FontSize="11.5" FontWeight="SemiBold" Foreground="#60A5FA"/>
            </Grid>
            <ProgressBar x:Name="ProgBar" Height="5" Minimum="0" Maximum="100" Value="0" Background="#1A202C" Foreground="#3B82F6" BorderThickness="0"/>
        </StackPanel>

        <!-- Detailed Log with Interactive Card Filter Bar -->
        <Border Grid.Row="6" Background="#06080C" BorderBrush="#222A39" BorderThickness="1" CornerRadius="8" Padding="8">
            <Grid>
                <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="*"/>
                </Grid.RowDefinitions>
                <Border x:Name="LogFilterBar" Grid.Row="0" Visibility="Collapsed" Background="#121D33" BorderBrush="#2563EB" BorderThickness="1" CornerRadius="6" Padding="9,5" Margin="0,0,0,7">
                    <Grid>
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="Auto"/>
                        </Grid.ColumnDefinitions>
                        <TextBlock x:Name="LblFilterInfo" Grid.Column="0" Text="Filter" FontSize="11.5" FontWeight="SemiBold" Foreground="#93C5FD" VerticalAlignment="Center"/>
                        <Button x:Name="BtnShowAll" Grid.Column="1" Content="Show All" Padding="10,4" FontSize="11" FontWeight="SemiBold" Cursor="Hand"
                                Background="#1E3A8A" Foreground="#EFF6FF" BorderBrush="#3B82F6" BorderThickness="1"/>
                    </Grid>
                </Border>
                <TextBox x:Name="TxtLog" Grid.Row="1" Background="Transparent" Foreground="#D1D5DB" BorderThickness="0"
                         FontFamily="Consolas" FontSize="11.5" IsReadOnly="True" TextWrapping="Wrap"
                         VerticalScrollBarVisibility="Auto" AcceptsReturn="True"/>
            </Grid>
        </Border>

        <!-- Footer -->
        <TextBlock x:Name="LblFooter" Grid.Row="7" Text="Zero-Bloat" FontSize="10.5" Foreground="#6B7280" Margin="2,5,0,0"/>
    </Grid>
</Window>
"@

# Auto-detect OS UI language: ru / be / uk / kk -> RU, all others -> EN
$uiIsoLang = ""
try { $uiIsoLang = (Get-UICulture).TwoLetterISOLanguageName.ToLowerInvariant() } catch {}
$script:CurrentLang = if ($uiIsoLang -in @('ru', 'be', 'uk', 'kk')) { 'RU' } else { 'EN' }

function Render-Loc($node, [string]$lang) {
    if ($null -eq $node) { return "" }
    if ($node -is [System.Management.Automation.PSObject]) { $node = $node.psobject.BaseObject }
    if ($null -eq $node) { return "" }
    if ($node -is [string]) { return $node }
    if ($node -is [System.Collections.IDictionary]) {
        if ($node.Contains('K')) {
            $k = [string]$node['K']
            $dict = $LangDict[$lang]
            $tpl = if ($dict -and $dict.ContainsKey($k)) { [string]$dict[$k] } else { $k }
            $rawArgs = $node['A']
            if ($null -ne $rawArgs) {
                if ($rawArgs -is [System.Management.Automation.PSObject]) { $rawArgs = $rawArgs.psobject.BaseObject }
                $argList = New-Object 'System.Collections.Generic.List[object]'
                if ($rawArgs -is [System.Collections.IEnumerable] -and -not ($rawArgs -is [string]) -and -not ($rawArgs -is [System.Collections.IDictionary])) {
                    foreach ($el in $rawArgs) {
                        [void]$argList.Add((Render-Loc $el $lang))
                    }
                } else {
                    [void]$argList.Add((Render-Loc $rawArgs $lang))
                }
                if ($argList.Count -gt 0) {
                    [object[]]$plainArgs = $argList.ToArray()
                    try {
                        if (([System.Management.Automation.PSTypeName]'LocFormatter').Type) {
                            return [LocFormatter]::Format($tpl, $plainArgs)
                        }
                        return [string]::Format([System.Globalization.CultureInfo]::CurrentCulture, $tpl, $plainArgs)
                    } catch {
                        $fb = $tpl
                        for ($fi = 0; $fi -lt $plainArgs.Count; $fi++) {
                            $fb = [regex]::Replace($fb, "\{$fi(?:,-?\d+)?\}", [string]$plainArgs[$fi])
                        }
                        return $fb
                    }
                }
            }
            return $tpl
        }
        if ($node.Contains('J')) {
            $sep = [string]$node['J']
            $rawItems = $node['Items']
            if ($rawItems -is [System.Management.Automation.PSObject]) { $rawItems = $rawItems.psobject.BaseObject }
            $outList = New-Object 'System.Collections.Generic.List[string]'
            if ($null -ne $rawItems) {
                foreach ($it in @($rawItems)) {
                    $rs = Render-Loc $it $lang
                    if (-not [string]::IsNullOrEmpty($rs)) { [void]$outList.Add($rs) }
                }
            }
            return ([string]::Join($sep, $outList))
        }
        if ($node.Contains('RU') -and $node.Contains('EN')) {
            return [string]$node[$lang]
        }
    }
    return [string]$node
}

function T([string]$key, [object[]]$a = $null) {
    if ($null -ne $a) { return (Render-Loc @{ K = $key; A = [object[]]$a } $script:CurrentLang) }
    return (Render-Loc @{ K = $key } $script:CurrentLang)
}

$reader = New-Object System.Xml.XmlNodeReader $xaml
$window = [Windows.Markup.XamlReader]::Load($reader)

$BtnStart         = $window.FindName("BtnStart")
$BtnLang          = $window.FindName("BtnLang")
$LblLangRu        = $window.FindName("LblLangRu")
$LblLangEn        = $window.FindName("LblLangEn")
$BtnAiAnalyze     = $window.FindName("BtnAiAnalyze")
$BtnAiClose       = $window.FindName("BtnAiClose")
$BtnClean         = $window.FindName("BtnClean")
$BtnSave          = $window.FindName("BtnSave")
$BtnCopy          = $window.FindName("BtnCopy")
$ChkDeep          = $window.FindName("ChkDeep")
$ChkSsdBench      = $window.FindName("ChkSsdBench")
$ChkAiAuto        = $window.FindName("ChkAiAuto")
$LblProgress      = $window.FindName("LblProgress")
$LblPercent       = $window.FindName("LblPercent")
$LblSubHeader     = $window.FindName("LblSubHeader")
$LblZeroBloat     = $window.FindName("LblZeroBloat")
$LblFooter        = $window.FindName("LblFooter")
$ProgBar          = $window.FindName("ProgBar")
$TxtLog           = $window.FindName("TxtLog")
$VerdictBanner    = $window.FindName("VerdictBanner")
$VerdictBadge     = $window.FindName("VerdictBadge")
$LblVerdictTag    = $window.FindName("LblVerdictTag")
$LblVerdictTitle  = $window.FindName("LblVerdictTitle")
$LblVerdictSub    = $window.FindName("LblVerdictSub")
$AiVerdictPanel   = $window.FindName("AiVerdictPanel")
$AiScoreBadge     = $window.FindName("AiScoreBadge")
$LblAiScore       = $window.FindName("LblAiScore")
$LblAiTag         = $window.FindName("LblAiTag")
$AiGamingBadge    = $window.FindName("AiGamingBadge")
$LblAiGamingScore = $window.FindName("LblAiGamingScore")
$LblAiGamingTag   = $window.FindName("LblAiGamingTag")
$LblAiPersona     = $window.FindName("LblAiPersona")
$LblAiCoverage    = $window.FindName("LblAiCoverage")
$LblAiVerdictLine = $window.FindName("LblAiVerdictLine")
$LblAiRisks       = $window.FindName("LblAiRisks")
$TxtAiBody        = $window.FindName("TxtAiBody")
$ProfileBadge     = $window.FindName("ProfileBadge")
$ProfileDot       = $window.FindName("ProfileDot")
$LblProfileTag    = $window.FindName("LblProfileTag")
$LogFilterBar     = $window.FindName("LogFilterBar")
$LblFilterInfo    = $window.FindName("LblFilterInfo")
$BtnShowAll       = $window.FindName("BtnShowAll")

$cardsUI = @{}
1..12 | ForEach-Object {
    $cardsUI[$_] = @{
        Border  = $window.FindName("Card$($_)Border")
        Dot     = $window.FindName("Card$($_)Dot")
        Title   = $window.FindName("Card$($_)Title")
        Status  = $window.FindName("Card$($_)Status")
        Detail  = $window.FindName("Card$($_)Detail")
        Verdict = $window.FindName("Card$($_)Verdict")
    }
}

$brushConverter = New-Object System.Windows.Media.BrushConverter
function Get-SafeBrush([string]$hex) {
    try {
        if ($hex -match '^#[0-9A-Fa-f]{6,8}$') {
            return $brushConverter.ConvertFromString($hex)
        }
    } catch {}
    return $brushConverter.ConvertFromString("#9CA3AF")
}

$state = [hashtable]::Synchronized(@{
    LogQueue     = [System.Collections.Queue]::Synchronized((New-Object System.Collections.Queue))
    Cards        = [hashtable]::Synchronized(@{})
    Banner       = $null
    Profile      = $null
    Progress     = 0
    StepLoc      = $null
    SubHeaderLoc = $null
    Done         = $true
    Deep         = $true
    SsdBench     = $true
    AiAuto       = $false
    AiTelemetry  = $null
    AiResult     = $null
    AiResultLang = ""
    AiLogged     = $false
    ScriptPath   = $PSCommandPath
})

$script:psInstance          = $null
$script:runspace            = $null
$script:asyncResult         = $null
$script:SelectedCard        = 0
$script:RawLogRecords       = New-Object System.Collections.ArrayList
$script:FullLogBuilder      = New-Object System.Text.StringBuilder
$script:SectionBuffers      = @{}
$script:CurrentParseSection = 0

function Reset-LogBuffers {
    $script:SelectedCard = 0
    $script:RawLogRecords = New-Object System.Collections.ArrayList
    $script:FullLogBuilder = New-Object System.Text.StringBuilder
    $script:SectionBuffers = @{}
    0..12 | ForEach-Object { $script:SectionBuffers[$_] = New-Object System.Text.StringBuilder }
    $script:SectionBuffers["Summary"] = New-Object System.Text.StringBuilder
    $script:SectionBuffers["AI"]      = New-Object System.Text.StringBuilder
    $script:CurrentParseSection = 0
    $LogFilterBar.Visibility = "Collapsed"
}

function Update-CardSelectionVisuals {
    foreach ($idx in 1..12) {
        if ($script:SelectedCard -eq $idx) {
            $cardsUI[$idx].Border.BorderBrush     = Get-SafeBrush "#38BDF8"
            $cardsUI[$idx].Border.BorderThickness = New-Object System.Windows.Thickness(2)
            $cardsUI[$idx].Border.Background      = Get-SafeBrush "#162338"
        } else {
            $bdrCol = if ($state.Cards.ContainsKey($idx) -and $state.Cards[$idx].BorderColor) { [string]$state.Cards[$idx].BorderColor } else { "#222A39" }
            $cardsUI[$idx].Border.BorderBrush     = Get-SafeBrush $bdrCol
            $cardsUI[$idx].Border.BorderThickness = New-Object System.Windows.Thickness(1)
            $cardsUI[$idx].Border.Background      = Get-SafeBrush "#121721"
        }
    }
}

function Apply-LogView {
    if ($script:SelectedCard -eq 0) {
        $LogFilterBar.Visibility = "Collapsed"
        $TxtLog.Text = $script:FullLogBuilder.ToString()
        $TxtLog.ScrollToEnd()
    } else {
        $secText = ""
        if ($script:SectionBuffers.ContainsKey($script:SelectedCard)) {
            $secText = ($script:SectionBuffers[$script:SelectedCard].ToString() -replace '(\r?\n=+\s*)+$', '').Trim()
        }
        $title = T "F$($script:SelectedCard)_Name"
        $LblFilterInfo.Text = T "Filter_Info" @($title)
        $LogFilterBar.Visibility = "Visible"
        if ([string]::IsNullOrWhiteSpace($secText)) {
            $TxtLog.Text = T "Filter_Pending" @($title)
        } else {
            $TxtLog.Text = $secText
        }
        $TxtLog.ScrollToHome()
    }
    Update-CardSelectionVisuals
}

function Append-RenderedLineToBuffers([string]$line) {
    [void]$script:FullLogBuilder.AppendLine($line)
    if ($line -match '^\[(\d{1,2})/12\]') {
        $n = [int]$Matches[1]
        if ($n -ge 0 -and $n -le 12) { $script:CurrentParseSection = $n }
    } elseif ($line -match '^\s*(ИТОГОВАЯ СВОДКА|DIAGNOSTIC SUMMARY)') {
        $script:CurrentParseSection = "Summary"
    } elseif ($line -match '^\s*\[(ИИ-АНАЛИТИК|AI ANALYST)') {
        $script:CurrentParseSection = "AI"
    }
    if ($script:SectionBuffers.ContainsKey($script:CurrentParseSection)) {
        [void]$script:SectionBuffers[$script:CurrentParseSection].AppendLine($line)
    }
}

function Render-DynamicState {
    $lang = $script:CurrentLang
    if ($null -ne $state.SubHeaderLoc) { $LblSubHeader.Text = Render-Loc $state.SubHeaderLoc $lang }
    else { $LblSubHeader.Text = T "SubHeader_Default" }

    if ($null -ne $state.StepLoc) { $LblProgress.Text = Render-Loc $state.StepLoc $lang }
    else { $LblProgress.Text = T "Progress_Ready" }

    if ($null -ne $state.Profile) {
        $profData = $state.Profile
        $ProfileBadge.Background  = Get-SafeBrush ([string]$profData.Bg)
        $ProfileBadge.BorderBrush = Get-SafeBrush ([string]$profData.Border)
        $ProfileDot.Fill          = Get-SafeBrush ([string]$profData.Color)
        $LblProfileTag.Text       = Render-Loc $profData.Text $lang
        $LblProfileTag.Foreground = Get-SafeBrush ([string]$profData.Color)
    } else {
        $LblProfileTag.Text = T "Profile_Waiting"
    }

    foreach ($cardIdx in 1..12) {
        if ($state.Cards.ContainsKey($cardIdx)) {
            $cardData = $state.Cards[$cardIdx]
            $brush = Get-SafeBrush ([string]$cardData.Color)
            $cardsUI[$cardIdx].Dot.Fill = $brush
            $cardsUI[$cardIdx].Status.Text = Render-Loc $cardData.Status $lang
            $cardsUI[$cardIdx].Status.Foreground = $brush
            $cardsUI[$cardIdx].Detail.Text = Render-Loc $cardData.Detail $lang
            $cardsUI[$cardIdx].Verdict.Text = Render-Loc $cardData.Verdict $lang
            $cardsUI[$cardIdx].Verdict.Foreground = $brush
            if ($script:SelectedCard -ne $cardIdx -and $cardData.BorderColor) {
                $cardsUI[$cardIdx].Border.BorderBrush = Get-SafeBrush ([string]$cardData.BorderColor)
            }
        } else {
            $cardsUI[$cardIdx].Status.Text  = T "St_Wait"
            $cardsUI[$cardIdx].Detail.Text  = T "C$($cardIdx)_Ph"
            $cardsUI[$cardIdx].Verdict.Text = "—"
        }
    }

    if ($null -ne $state.Banner) {
        $bannerData = $state.Banner
        $VerdictBanner.Background  = Get-SafeBrush ([string]$bannerData.Bg)
        $VerdictBanner.BorderBrush = Get-SafeBrush ([string]$bannerData.Border)
        $VerdictBadge.Background   = Get-SafeBrush ([string]$bannerData.BadgeBg)
        $LblVerdictTag.Text        = Render-Loc $bannerData.Tag $lang
        $LblVerdictTag.Foreground  = Get-SafeBrush ([string]$bannerData.Color)
        $LblVerdictTitle.Text      = Render-Loc $bannerData.Title $lang
        $LblVerdictSub.Text        = Render-Loc $bannerData.Sub $lang
    } else {
        $LblVerdictTag.Text   = T "Banner_WaitTag"
        $LblVerdictTitle.Text = T "Banner_WaitTitle"
        $LblVerdictSub.Text   = T "Banner_WaitSub"
    }
}

function Render-AiPanel($ai) {
    $pal = switch ($ai.SeverityLevel) {
        4 { @{ Bg="#24101B"; Bdr="#9F1239"; BadgeBg="#4C0519"; BadgeBdr="#E11D48"; ScoreCol="#FDA4AF"; TagCol="#FB7185"; TextCol="#FFE4E6" } }
        3 { @{ Bg="#261512"; Bdr="#B45309"; BadgeBg="#451A03"; BadgeBdr="#F59E0B"; ScoreCol="#FDE68A"; TagCol="#FBBF24"; TextCol="#FEF3C7" } }
        2 { @{ Bg="#1F172B"; Bdr="#7C3AED"; BadgeBg="#2E1065"; BadgeBdr="#A78BFA"; ScoreCol="#DDD6FE"; TagCol="#C4B5FD"; TextCol="#F3E8FF" } }
        1 { @{ Bg="#121B2E"; Bdr="#2563EB"; BadgeBg="#172554"; BadgeBdr="#60A5FA"; ScoreCol="#BFDBFE"; TagCol="#93C5FD"; TextCol="#EFF6FF" } }
        default { @{ Bg="#0F2320"; Bdr="#059669"; BadgeBg="#064E3B"; BadgeBdr="#34D399"; ScoreCol="#A7F3D0"; TagCol="#6EE7B7"; TextCol="#ECFDF5" } }
    }
    $gPal = if ($ai.GamingScore -ge 85) { @{ Bg="#0B2A22"; Bdr="#10B981"; Col="#6EE7B7" } }
            elseif ($ai.GamingScore -ge 65) { @{ Bg="#172554"; Bdr="#3B82F6"; Col="#93C5FD" } }
            else { @{ Bg="#361E10"; Bdr="#D97706"; Col="#FCD34D" } }

    $AiVerdictPanel.Background   = Get-SafeBrush $pal.Bg
    $AiVerdictPanel.BorderBrush  = Get-SafeBrush $pal.Bdr
    $AiScoreBadge.Background     = Get-SafeBrush $pal.BadgeBg
    $AiScoreBadge.BorderBrush    = Get-SafeBrush $pal.BadgeBdr
    $LblAiScore.Text             = T "Ai_ScoreFmt" @($ai.HealthScore)
    $LblAiScore.Foreground       = Get-SafeBrush $pal.ScoreCol
    $LblAiTag.Text               = $ai.Tag
    $LblAiTag.Foreground         = Get-SafeBrush $pal.TagCol

    $AiGamingBadge.Background    = Get-SafeBrush $gPal.Bg
    $AiGamingBadge.BorderBrush   = Get-SafeBrush $gPal.Bdr
    $LblAiGamingScore.Text       = T "Ai_GamingFmt" @($ai.GamingScore)
    $LblAiGamingScore.Foreground = Get-SafeBrush $gPal.Col
    $LblAiGamingTag.Text         = $ai.GamingTag
    $LblAiGamingTag.Foreground   = Get-SafeBrush $gPal.Col
    $LblAiPersona.Text           = $ai.PersonaName
    $LblAiCoverage.Text          = T "Ai_CovFmt" @($ai.AuditCoveragePct)
    $LblAiCoverage.ToolTip       = $ai.AuditCoverageLine

    $LblAiVerdictLine.Text       = $ai.NeedActionTitle
    $LblAiVerdictLine.Foreground = Get-SafeBrush $pal.TextCol
    $LblAiRisks.Text             = T "Ai_RisksFmt" @($ai.RiskHardware, $ai.RiskData, $ai.RiskStability, $ai.RiskPerformance, $ai.RiskOs)
    $LblAiRisks.ToolTip          = $ai.AuditCoverageLine
    $TxtAiBody.Text              = $ai.UiFullReport
    $TxtAiBody.ScrollToHome()
}

function Show-AiVerdict([bool]$appendToLog) {
    if ($null -eq $state.AiTelemetry -or -not ([System.Management.Automation.PSTypeName]'HealthAiEngine').Type) {
        return
    }
    if ($null -eq $state.AiResult -or $state.AiResultLang -ne $script:CurrentLang) {
        $state.AiResult = [HealthAiEngine]::Analyze($state.AiTelemetry, $script:CurrentLang)
        $state.AiResultLang = $script:CurrentLang
    }
    $ai = $state.AiResult
    Render-AiPanel $ai
    $AiVerdictPanel.Visibility = "Visible"
    $BtnAiAnalyze.Content      = T "Btn_AiHide"

    if ($appendToLog -and -not $state.AiLogged -and $ai.LogLines) {
        $sbAi = New-Object System.Text.StringBuilder
        [void]$sbAi.Append("`r`n")
        Append-RenderedLineToBuffers ""
        foreach ($ln in $ai.LogLines) {
            [void]$sbAi.AppendLine($ln)
            Append-RenderedLineToBuffers $ln
        }
        if ($script:SelectedCard -eq 0) {
            $TxtLog.AppendText($sbAi.ToString())
            $TxtLog.ScrollToEnd()
        }
        $state.AiLogged = $true
    }
}

function Rebuild-LocalizedLogs {
    $lang = $script:CurrentLang
    $script:FullLogBuilder = New-Object System.Text.StringBuilder
    $script:SectionBuffers = @{}
    0..12 | ForEach-Object { $script:SectionBuffers[$_] = New-Object System.Text.StringBuilder }
    $script:SectionBuffers["Summary"] = New-Object System.Text.StringBuilder
    $script:SectionBuffers["AI"]      = New-Object System.Text.StringBuilder
    $script:CurrentParseSection = 0

    foreach ($rec in $script:RawLogRecords) {
        $rendered = Render-Loc $rec $lang
        Append-RenderedLineToBuffers $rendered
    }

    if ($null -ne $state.AiTelemetry -and ([System.Management.Automation.PSTypeName]'HealthAiEngine').Type) {
        if ($state.AiLogged -or $AiVerdictPanel.Visibility -eq "Visible") {
            $state.AiResult = [HealthAiEngine]::Analyze($state.AiTelemetry, $lang)
            $state.AiResultLang = $lang
            if ($AiVerdictPanel.Visibility -eq "Visible") {
                Render-AiPanel $state.AiResult
            }
            if ($state.AiLogged -and $state.AiResult.LogLines) {
                Append-RenderedLineToBuffers ""
                foreach ($ln in $state.AiResult.LogLines) {
                    Append-RenderedLineToBuffers $ln
                }
            }
        }
    }
}

function Apply-UiLanguage([bool]$rebuildLogs) {
    $isRu = ($script:CurrentLang -eq 'RU')
    $window.Title         = T "WinTitle"
    $LblZeroBloat.Text    = T "ZeroBloatBadge"
    $LblFooter.Text       = T "Footer_Text"
    $BtnLang.ToolTip      = T "LangTip"

    if ($isRu) {
        $LblLangRu.Foreground = Get-SafeBrush "#60A5FA"
        $LblLangRu.FontWeight = [System.Windows.FontWeights]::Bold
        $LblLangEn.Foreground = Get-SafeBrush "#64748B"
        $LblLangEn.FontWeight = [System.Windows.FontWeights]::SemiBold
    } else {
        $LblLangRu.Foreground = Get-SafeBrush "#64748B"
        $LblLangRu.FontWeight = [System.Windows.FontWeights]::SemiBold
        $LblLangEn.Foreground = Get-SafeBrush "#60A5FA"
        $LblLangEn.FontWeight = [System.Windows.FontWeights]::Bold
    }

    $cardTipTxt = T "CardTip"
    foreach ($idx in 1..12) {
        $cardsUI[$idx].Title.Text     = T "C$($idx)_Title"
        $cardsUI[$idx].Border.ToolTip = $cardTipTxt
    }

    $BtnStart.Content     = T "Btn_Start"
    $BtnAiAnalyze.Content = if ($AiVerdictPanel.Visibility -eq "Visible") { T "Btn_AiHide" } else { T "Btn_AiShow" }
    $BtnAiAnalyze.ToolTip = T "Btn_AiTip"
    $BtnAiClose.ToolTip   = T "Btn_AiCloseTip"
    $BtnClean.Content     = T "Btn_Clean"
    $BtnSave.Content      = T "Btn_Save"
    $BtnCopy.Content      = T "Btn_Copy"
    $BtnShowAll.Content   = T "Btn_ShowAll"
    $ChkSsdBench.Content  = T "Chk_SsdBench"
    $ChkDeep.Content      = T "Chk_Deep"
    $ChkAiAuto.Content    = T "Chk_AiAuto"

    Render-DynamicState

    if ($rebuildLogs -and $script:RawLogRecords.Count -gt 0) {
        Rebuild-LocalizedLogs
        Apply-LogView
    } elseif ($script:SelectedCard -gt 0) {
        Apply-LogView
    }
}

Reset-LogBuffers
Apply-UiLanguage $false

$BtnLang.Add_Click({
    $script:CurrentLang = if ($script:CurrentLang -eq 'RU') { 'EN' } else { 'RU' }
    Apply-UiLanguage $true
})

$timer = New-Object System.Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(140)

$timer.Add_Tick({
    try {
        if ($state.LogQueue.Count -gt 0) {
            $sb = New-Object System.Text.StringBuilder
            $selectedUpdated = $false
            while ($state.LogQueue.Count -gt 0) {
                $rawRec = $state.LogQueue.Dequeue()
                [void]$script:RawLogRecords.Add($rawRec)
                $lnItem = Render-Loc $rawRec $script:CurrentLang
                Append-RenderedLineToBuffers $lnItem
                if ($script:SelectedCard -eq 0) {
                    [void]$sb.AppendLine($lnItem)
                } elseif ($script:CurrentParseSection -eq $script:SelectedCard) {
                    $selectedUpdated = $true
                }
            }
            if ($script:SelectedCard -eq 0 -and $sb.Length -gt 0) {
                $TxtLog.AppendText($sb.ToString())
                $TxtLog.ScrollToEnd()
            } elseif ($selectedUpdated) {
                Apply-LogView
            }
        }
        $ProgBar.Value = $state.Progress
        $LblPercent.Text = "$($state.Progress)%"
        Render-DynamicState

        if ($state.Done) {
            $timer.Stop()
            $BtnStart.IsEnabled     = $true
            $BtnClean.IsEnabled     = $true
            $ChkDeep.IsEnabled      = $true
            $ChkSsdBench.IsEnabled  = $true
            $ChkAiAuto.IsEnabled    = $true
            $BtnSave.IsEnabled      = $true
            $BtnCopy.IsEnabled      = $true
            $BtnAiAnalyze.IsEnabled = ($null -ne $state.AiTelemetry)

            if ($script:psInstance) {
                try { $script:psInstance.EndInvoke($script:asyncResult) } catch {}
                try { $script:psInstance.Dispose() } catch {}
                $script:psInstance = $null
            }
            if ($script:runspace) {
                try { $script:runspace.Close() } catch {}
                try { $script:runspace.Dispose() } catch {}
                $script:runspace = $null
            }

            if ($state.AiAuto -and $null -ne $state.AiTelemetry) {
                Show-AiVerdict $true
            }
        }
    } catch {
        $TxtLog.AppendText("`r`n[UI WARNING] $($_.Exception.Message)`r`n")
    }
})

$workerScript = {
    param($state)

    $ColGreen  = "#4ADE80"
    $ColYellow = "#FBBF24"
    $ColRed    = "#F87171"
    $ColBlue   = "#60A5FA"
    $ColPurple = "#C084FC"
    $ColMuted  = "#9CA3AF"

    $oemEnc = [System.Text.Encoding]::GetEncoding([System.Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage)

    function K([string]$key, [object[]]$a = $null) {
        if ($null -ne $a) { return @{ K = $key; A = [object[]]$a } }
        return @{ K = $key }
    }
    function KJ([string]$sep, [object[]]$items) {
        return @{ J = $sep; Items = [object[]]$items }
    }
    function BI([string]$ru, [string]$en) {
        return @{ RU = $ru; EN = $en }
    }
    function Add-LogK([string]$key, [object[]]$a = $null) { $state.LogQueue.Enqueue((K $key $a)) }
    function Add-LogRaw([string]$txt) { $state.LogQueue.Enqueue($txt) }
    function Add-LogNode($node) { $state.LogQueue.Enqueue($node) }
    function Set-StepK([string]$key, [object[]]$a = $null) { $state.StepLoc = (K $key $a) }

    function Set-Card($id, $statusLoc, $color, $detailLoc, $verdictLoc) {
        $bdrHex = switch ($color) {
            "#F87171" { "#5C2229" }
            "#FBBF24" { "#59431A" }
            "#4ADE80" { "#1D4632" }
            "#C084FC" { "#472B66" }
            default   { "#222A39" }
        }
        $state.Cards[$id] = @{ Status = $statusLoc; Color = [string]$color; Detail = $detailLoc; Verdict = $verdictLoc; BorderColor = $bdrHex }
    }
    function Get-RegVal([string]$regPath, [string]$valName) {
        try {
            $item = Get-ItemProperty -LiteralPath $regPath -Name $valName -ErrorAction SilentlyContinue
            if ($null -ne $item) { return $item.$valName }
        } catch {}
        return $null
    }
    function Get-SvcStartType([string]$svcName) {
        $val = Get-RegVal "HKLM:\SYSTEM\CurrentControlSet\Services\$svcName" "Start"
        if ($null -ne $val) { return [int]$val }
        return -1
    }
    function Get-FolderSizeMB([string]$folderPath) {
        if (-not (Test-Path $folderPath)) { return 0 }
        try {
            $sum = (Get-ChildItem -LiteralPath $folderPath -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
            if ($null -eq $sum) { return 0 }
            return [math]::Round($sum / 1MB, 1)
        } catch { return 0 }
    }
    function Run-ExternalProcess([string]$exe, [string]$argLine, [System.Text.Encoding]$enc) {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $exe
        $psi.Arguments = $argLine
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        if ($null -ne $enc) {
            $psi.StandardOutputEncoding = $enc
            $psi.StandardErrorEncoding  = $enc
        }
        $proc = $null
        try {
            $proc = [System.Diagnostics.Process]::Start($psi)
            $errTask = $proc.StandardError.ReadToEndAsync()
            $stdOut  = $proc.StandardOutput.ReadToEnd()
            $proc.WaitForExit()
            $stdErr  = $errTask.GetAwaiter().GetResult()
            return [PSCustomObject]@{ ExitCode = $proc.ExitCode; StdOut = $stdOut; StdErr = $stdErr }
        } finally {
            if ($null -ne $proc) { try { $proc.Dispose() } catch {} }
        }
    }
    function Get-PciLinkInfo([string]$instanceId) {
        $result = [PSCustomObject]@{ CurSpeed = $null; CurWidth = $null; MaxSpeed = $null; MaxWidth = $null }
        if (-not $instanceId -or ($instanceId -notlike 'PCI\*')) { return $result }
        try {
            $props = Get-PnpDeviceProperty -InstanceId $instanceId -KeyName @(
                '{3AB22E31-8264-4B4E-9AF5-A8D2D8E33E62} 9',
                '{3AB22E31-8264-4B4E-9AF5-A8D2D8E33E62} 10',
                '{3AB22E31-8264-4B4E-9AF5-A8D2D8E33E62} 11',
                '{3AB22E31-8264-4B4E-9AF5-A8D2D8E33E62} 12'
            ) -ErrorAction SilentlyContinue
            foreach ($propItem in $props) {
                if ($null -eq $propItem.Data) { continue }
                switch ($propItem.KeyName) {
                    '{3AB22E31-8264-4B4E-9AF5-A8D2D8E33E62} 9'  { $result.CurSpeed = [int]$propItem.Data }
                    '{3AB22E31-8264-4B4E-9AF5-A8D2D8E33E62} 10' { $result.CurWidth = [int]$propItem.Data }
                    '{3AB22E31-8264-4B4E-9AF5-A8D2D8E33E62} 11' { $result.MaxSpeed = [int]$propItem.Data }
                    '{3AB22E31-8264-4B4E-9AF5-A8D2D8E33E62} 12' { $result.MaxWidth = [int]$propItem.Data }
                }
            }
        } catch {}
        return $result
    }
    function Translate-BugCheckLoc([string]$hexCode) {
        $norm = $hexCode.ToLower()
        if ($norm -match '^0x([0-9a-f]+)$') { $norm = "0x" + $Matches[1].PadLeft(8, '0') }
        $known = @(
            "0x0000001a","0x00000050","0x0000000a","0x000000d1","0x0000003b","0x0000007e",
            "0x0000008e","0x0000001e","0x00000116","0x00000119","0x00000124","0x00000101",
            "0x00000133","0x0000009f","0x0000007a","0x00000077","0x000000ed","0x000000ef",
            "0x00000139","0x0000004e","0x000000f4","0x00000109","0x000000c2","0x000000c5",
            "0x000000fc","0x00000154"
        )
        if ($known -contains $norm) { return (K "BC_$norm") }
        return (K "BC_Unknown" @($norm))
    }
    function Get-LatestEventTime($evCollection) {
        $arr = @($evCollection | Where-Object { $null -ne $_ -and $null -ne $_.TimeCreated })
        if ($arr.Count -eq 0) { return $null }
        return (($arr | Sort-Object TimeCreated -Descending | Select-Object -First 1).TimeCreated)
    }
    function Format-ShortDateLoc($dt) {
        if ($dt -is [DateTime]) { return $dt.ToString("dd.MM") }
        return (K "St_NA")
    }
    function Format-EvCount([int]$cnt, [int]$maxLim) {
        if ($cnt -ge $maxLim) { return "$maxLim+" }
        return "$cnt"
    }
    function Test-CpuMbecSupport([string]$cpuName) {
        if ([string]::IsNullOrWhiteSpace($cpuName)) { return $false }
        if ($cpuName -match 'Core.*Ultra') { return $true }
        if ($cpuName -match 'i[3579]-(\d{4,5})') {
            $numStr = $Matches[1]
            if ($numStr.Length -eq 5) { return $true }
            if ($numStr.Length -eq 4 -and [int]$numStr.Substring(0, 1) -ge 8) { return $true }
            return $false
        }
        if ($cpuName -match 'Core.*[357]\s+[12]\d{2}') { return $true }
        if ($cpuName -match 'Intel.*(N95|N97|N100|N150|N200|N300|N305|Xeon.*(Gold|Silver|Platinum|W-))') { return $true }
        if ($cpuName -match 'Ryzen\s+AI') { return $true }
        if ($cpuName -match '(Ryzen|Threadripper).*\b([3-9]\d{3})(?!\d)' -and $cpuName -notmatch '\b(3200G|3400G)') { return $true }
        if ($cpuName -match '\bEPYC\b') { return $true }
        return $false
    }
    function Get-DirNameSnapshot([string]$dirPath) {
        $set = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
        if (Test-Path $dirPath) {
            Get-ChildItem -LiteralPath $dirPath -Force -ErrorAction SilentlyContinue | ForEach-Object { [void]$set.Add($_.Name) }
        }
        return $set
    }
    function Get-PlanLoc([string]$guid, [string]$rawName) {
        switch ($guid) {
            "381b4222-f694-41f0-9685-ff5bb260df2e" { return (K "Plan_Balanced") }
            "8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c" { return (K "Plan_HighPerf") }
            "a1841308-3541-4fab-bc81-f71556f20b4a" { return (K "Plan_PowerSaver") }
            "e9a42b02-d5df-448d-aa00-03f14749eb61" { return (K "Plan_Ultimate") }
        }
        if ($rawName -match "Максимальная производительность|Ultimate Performance") { return (K "Plan_Ultimate") }
        if ($rawName -match "Высокая производительность|High Performance") { return (K "Plan_HighPerf") }
        if ($rawName -match "Сбалансированная|Balanced") { return (K "Plan_Balanced") }
        if ($rawName -match "Экономия энергии|Power Saver") { return (K "Plan_PowerSaver") }
        if (-not [string]::IsNullOrWhiteSpace($rawName)) { return $rawName }
        return (K "Plan_Standard")
    }

    $aiTel = $null
    if (([System.Management.Automation.PSTypeName]'AiTelemetryInput').Type) {
        $aiTel = New-Object AiTelemetryInput
    }

    $verdicts = New-Object System.Collections.ArrayList
    function Add-Verdict($compLoc, $level, $metricsLoc, $actionLoc) {
        [void]$verdicts.Add([PSCustomObject]@{ Component = $compLoc; Level = $level; Metrics = $metricsLoc; Action = $actionLoc })
    }

    $nowTime  = Get-Date
    $since14  = $nowTime.AddDays(-14)
    $since48h = $nowTime.AddHours(-48)

    Get-ChildItem $env:TEMP -Filter 'pc_hm_ssd_bench_*.tmp' -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
    Get-ChildItem $env:TEMP -Filter 'pc_hm_bat_*.xml' -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
    Get-ChildItem "$env:windir\Temp" -Filter 'pc_hm_bat_*.xml' -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
    Get-ChildItem $env:TEMP -Filter 'PC_Health_Monitor*.ps1' -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
    $curRunScript = [string]$state.ScriptPath
    $orphanCutoff = $nowTime.AddHours(-1)
    Get-ChildItem $env:TEMP -Filter 'pc_hm_run_*.ps1' -ErrorAction SilentlyContinue | Where-Object {
        ($_.LastWriteTime -lt $orphanCutoff) -and ([string]::IsNullOrEmpty($curRunScript) -or ($_.FullName -ne $curRunScript))
    } | Remove-Item -Force -ErrorAction SilentlyContinue

    $cFreeBeforeMB = 0
    try { $cFreeBeforeMB = [math]::Round((Get-Volume -DriveLetter C).SizeRemaining / 1MB, 1) } catch {}

    Add-LogRaw "====================================================================================="
    Add-LogK "Log_Banner1" @($nowTime.ToString("dd.MM.yyyy HH:mm:ss"))
    Add-LogK "Log_Banner2"
    Add-LogRaw "====================================================================================="
    Add-LogRaw ""

    $osInfo = $null; $csInfo = $null; $isLaptop = $false
    try {
        $osInfo = Get-CimInstance Win32_OperatingSystem
        $csInfo = Get-CimInstance Win32_ComputerSystem
        $enc = Get-CimInstance Win32_SystemEnclosure -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($enc -and $enc.ChassisTypes) {
            foreach ($ct in $enc.ChassisTypes) {
                if ($ct -in @(8,9,10,11,14,30,31,32)) { $isLaptop = $true }
            }
        }
        if (-not $isLaptop -and (Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue)) { $isLaptop = $true }
        if ($aiTel) { $aiTel.IsLaptop = $isLaptop }
        $formLoc = if ($isLaptop) { K "Form_Laptop" } else { K "Form_PC" }
        $state.SubHeaderLoc = K "SubHeader_Sys" @($csInfo.Manufacturer, $csInfo.Model, $formLoc, $osInfo.Caption, $osInfo.BuildNumber)
    } catch {}

    # =========================================================================
    # 0. TWEAK-AWARE PROFILE DETECTOR
    # =========================================================================
    Set-StepK "Step_0"
    $state.Progress = 4
    $tweakMarkers = New-Object System.Collections.ArrayList
    $isTweaked = $false
    $activePlanGuid = ""; $activePlanRaw = ""; $activePlanLoc = K "Plan_Standard"

    try {
        $diagTrackStart = Get-SvcStartType "DiagTrack"
        $allowTel = Get-RegVal "HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection" "AllowTelemetry"
        if ($diagTrackStart -eq 4 -or ($null -ne $allowTel -and [int]$allowTel -eq 0)) { [void]$tweakMarkers.Add((K "TM_Tel")) }

        $defPol1 = Get-RegVal "HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender" "DisableAntiSpyware"
        $defPol2 = Get-RegVal "HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Real-Time Protection" "DisableRealtimeMonitoring"
        if ($defPol1 -eq 1 -or $defPol2 -eq 1 -or (Get-SvcStartType "WinDefend") -eq 4) { [void]$tweakMarkers.Add((K "TM_Def")) }

        $wuStart = Get-SvcStartType "wuauserv"
        $wuPol   = Get-RegVal "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU" "NoAutoUpdate"
        if ($wuStart -eq 4 -or $wuPol -eq 1) { [void]$tweakMarkers.Add((K "TM_Wu")) }

        $vbsReg  = Get-RegVal "HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard" "EnableVirtualizationBasedSecurity"
        $hvciReg = Get-RegVal "HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity" "Enabled"
        if (($null -ne $vbsReg -and [int]$vbsReg -eq 0) -or ($null -ne $hvciReg -and [int]$hvciReg -eq 0)) { [void]$tweakMarkers.Add((K "TM_Vbs")) }

        $planRaw0 = Run-ExternalProcess "$env:windir\System32\powercfg.exe" "/getactivescheme" $oemEnc
        if ($planRaw0.StdOut -match '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})') { $activePlanGuid = $Matches[1].ToLower() }
        if ($planRaw0.StdOut -match '\(([^)]+)\)') { $activePlanRaw = $Matches[1].Trim() }
        $activePlanLoc = Get-PlanLoc $activePlanGuid $activePlanRaw
        if ($activePlanGuid -eq "e9a42b02-d5df-448d-aa00-03f14749eb61" -or $activePlanRaw -match "Максимальная производительность|Ultimate Performance|Bitsum|Custom") {
            [void]$tweakMarkers.Add((K "TM_Plan" @($activePlanLoc)))
        }

        $hibEnabled = Get-RegVal "HKLM:\SYSTEM\CurrentControlSet\Control\Power" "HibernateEnabled"
        if ($null -ne $hibEnabled -and [int]$hibEnabled -eq 0) { [void]$tweakMarkers.Add((K "TM_Hib")) }

        $mitig = Get-RegVal "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management" "FeatureSettingsOverride"
        if ($null -ne $mitig -and [int]$mitig -eq 3) { [void]$tweakMarkers.Add((K "TM_Mitig")) }

        $w32Prio = Get-RegVal "HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl" "Win32PrioritySeparation"
        if ($null -ne $w32Prio -and [int]$w32Prio -notin @(2, 38)) { [void]$tweakMarkers.Add((K "TM_Prio" @($w32Prio))) }

        $bcdTestSignFlags = New-Object System.Collections.ArrayList
        $bcdOut = (Run-ExternalProcess "$env:windir\System32\bcdedit.exe" "/enum {current}" $oemEnc).StdOut
        if ($bcdOut -match 'disabledynamictick\s+(Yes|Да)|useplatformtick\s+(Yes|Да)|tscsyncpolicy\s+(Enhanced|Улучшен)|useplatformclock\s+(No|Нет)') {
            [void]$tweakMarkers.Add((K "TM_Bcd"))
        }
        if ($bcdOut -match '(?i)testsigning\s+(Yes|Да)') { [void]$bcdTestSignFlags.Add("testsigning=Yes") }
        if ($bcdOut -match '(?i)nointegritychecks\s+(Yes|Да)') { [void]$bcdTestSignFlags.Add("nointegritychecks=Yes") }
        $isTestSigningOn = ($bcdTestSignFlags.Count -gt 0)
        $testSignStr = ($bcdTestSignFlags -join ", ")
        if ($isTestSigningOn) { [void]$tweakMarkers.Add((K "TM_TestSign" @($testSignStr))) }
        if ((Get-SvcStartType "SysMain") -eq 4) { [void]$tweakMarkers.Add((K "TM_SysMain")) }
        $mpoReg0 = Get-RegVal "HKLM:\SOFTWARE\Microsoft\Windows\Dwm" "OverlayTestMode"
        $mpoDisabledReg = ($null -ne $mpoReg0 -and [int]$mpoReg0 -eq 5)
        if ($mpoDisabledReg) { [void]$tweakMarkers.Add((K "TM_Mpo")) }
        if ((Test-Path "HKCU:\Software\Win 10 Tweaker") -or (Test-Path "HKLM:\SOFTWARE\Revision") -or (Test-Path "HKLM:\SOFTWARE\AtlasOS")) {
            [void]$tweakMarkers.Add((K "TM_Tweaker"))
        }

        if ($tweakMarkers.Count -ge 2) { $isTweaked = $true }
        if ($aiTel) {
            $aiTel.IsTweaked      = $isTweaked
            $aiTel.TweakCount     = $tweakMarkers.Count
            $aiTel.HibernationOff = ($null -ne $hibEnabled -and [int]$hibEnabled -eq 0)
            $aiTel.TelemetryOff   = ($diagTrackStart -eq 4 -or ($null -ne $allowTel -and [int]$allowTel -eq 0))
            $aiTel.MpoDisabled    = $mpoDisabledReg
            $aiTel.TestSigningOn  = $isTestSigningOn
        }

        Add-LogK "L0_Hdr"
        if ($isTweaked) {
            Add-LogK "L0_Tweaked" @($tweakMarkers.Count)
            Add-LogK "L0_Markers" @((KJ "; " $tweakMarkers.ToArray()))
            Add-LogK "L0_Policy"
            Add-LogRaw ""
            $state.Profile = @{ Bg = "#221733"; Border = "#6B3FA0"; Color = $ColPurple; Text = (K "Profile_Tweaked" @($tweakMarkers.Count)) }
        } else {
            Add-LogK "L0_Stock" @($tweakMarkers.Count)
            Add-LogRaw ""
            $state.Profile = @{ Bg = "#142238"; Border = "#2B528A"; Color = $ColBlue; Text = (K "Profile_Stock") }
        }
    } catch {}

    # =========================================================================
    # 1. SSD: WEAR, SMART, NVMe RAW, TRIM, 4K (FS-ONLY), EFI/WinRE, NTFS, SPEED
    # =========================================================================
    Set-StepK "Step_1"
    $state.Progress = 11
    Set-Card 1 (K "St_Analyzing") $ColBlue "SMART, TRIM, 4K, NTFS..." (K "St_Checking")
    try {
        Add-LogK "L1_Hdr"
        $disks = @(Get-PhysicalDisk)
        $hasAnySsd = (@($disks | Where-Object { $_.MediaType -eq "SSD" -or $_.BusType -eq "NVMe" }).Count -gt 0)
        $ssdWorstLevel = 0; $ssdWearLoc = $null
        $ssdCritReasons = New-Object System.Collections.ArrayList
        $ssdWarnReasons = New-Object System.Collections.ArrayList

        $trimNtfs = $null; $trimRefs = $null
        try {
            $fsOut = (Run-ExternalProcess "$env:windir\System32\fsutil.exe" "behavior query DisableDeleteNotify" $oemEnc).StdOut
            if ($fsOut -match 'NTFS\s+DisableDeleteNotify\s*=\s*(\d)') { $trimNtfs = [int]$Matches[1] }
            elseif ($fsOut -match 'DisableDeleteNotify\s*=\s*(\d)')   { $trimNtfs = [int]$Matches[1] }
            if ($fsOut -match 'ReFS\s+DisableDeleteNotify\s*=\s*(\d)') { $trimRefs = [int]$Matches[1] }
        } catch {}
        if ($null -eq $trimNtfs) { $trimNtfs = Get-RegVal "HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem" "DisableDeleteNotification" }
        if ($null -eq $trimRefs) { $trimRefs = Get-RegVal "HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem" "RefsDisableDeleteNotification" }
        $trimNtfsLoc = if ($null -eq $trimNtfs -or [int]$trimNtfs -eq 0) { K "St_OnVal" @(0) } else { K "St_OffVal" @($trimNtfs) }
        $trimRefsLoc = if ($null -eq $trimRefs -or [int]$trimRefs -eq 0) { K "St_OnVal" @(0) } else { K "St_OffVal" @($trimRefs) }
        Add-LogK "L1_Trim" @($trimNtfsLoc, $trimRefsLoc)
        if ($hasAnySsd -and $null -ne $trimNtfs -and [int]$trimNtfs -ne 0) {
            Add-LogK "L1_TrimWarn"
            if ($ssdWorstLevel -lt 1) { $ssdWorstLevel = 1 }; [void]$ssdWarnReasons.Add((K "R_TrimOff"))
            if ($aiTel) { $aiTel.SsdTrimOff = $true }
        }

        $misalignedParts = New-Object System.Collections.ArrayList
        $checkedParts = 0; $skippedServiceParts = 0
        $efiWinReNodes = New-Object System.Collections.ArrayList
        $bootLowSpace = $false
        $serviceGptGuids = @(
            '{e3c9e316-0b5c-4db8-817d-f92df00215ae}',
            '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}',
            '{de94bba4-06d1-4d40-a16a-bfd50179d6ac}'
        )
        try {
            $fixedDiskNums = @($disks | Where-Object { "$($_.DeviceId)" -match '^\d+$' } | ForEach-Object { [int]$_.DeviceId })
            $partsAll = @(Get-Partition -ErrorAction SilentlyContinue | Where-Object { $_.DiskNumber -in $fixedDiskNums -and $_.Offset -gt 0 })
            foreach ($pt in $partsAll) {
                $gptLower = ("$($pt.GptType)").ToLower()
                $isEfi = ($gptLower -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' -or $pt.Type -eq 'System')
                $isWinRe = ($gptLower -eq '{de94bba4-06d1-4d40-a16a-bfd50179d6ac}' -or $pt.Type -eq 'Recovery')
                $isMsrOrService = ($gptLower -in $serviceGptGuids) -or ($pt.Type -in @('Reserved', 'System', 'Recovery')) -or ($pt.Offset -eq 17408)

                $pVol = $null
                try { $pVol = Get-Volume -Partition $pt -ErrorAction SilentlyContinue | Select-Object -First 1 } catch {}

                if (($isEfi -or $isWinRe) -and $pVol -and $pVol.Size -gt 0) {
                    $srTag = if ($isEfi) { "EFI" } else { "WinRE" }
                    $srFreeMB = [math]::Round($pVol.SizeRemaining / 1MB, 1)
                    $srTotMB  = [math]::Round($pVol.Size / 1MB, 0)
                    $srFlagLoc = ""
                    if ($srFreeMB -lt 50.0) {
                        $srFlagLoc = K "L1_BootLowFlag"
                        $bootLowSpace = $true
                        if ($ssdWorstLevel -lt 1) { $ssdWorstLevel = 1 }
                        [void]$ssdWarnReasons.Add((K "R_BootLow" @($srTag, $srFreeMB)))
                    }
                    [void]$efiWinReNodes.Add((K "L1_BootItem" @($srTag, $pt.DiskNumber, $srFreeMB, $srTotMB, $srFlagLoc)))
                }

                if ($isMsrOrService -or -not $pVol -or ($pVol.FileSystem -notin @('NTFS', 'exFAT', 'FAT32', 'ReFS'))) {
                    $skippedServiceParts++
                    continue
                }
                $checkedParts++
                if (($pt.Offset % 4096) -ne 0) {
                    $lbl = if ($pt.DriveLetter) { "$($pt.DriveLetter):" } else { "Disk$($pt.DiskNumber)/Part$($pt.PartitionNumber) ($($pVol.FileSystem))" }
                    [void]$misalignedParts.Add("$lbl (offset $($pt.Offset))")
                }
            }
        } catch {}
        if ($aiTel) { $aiTel.BootPartLowSpace = $bootLowSpace }
        if ($misalignedParts.Count -gt 0) {
            Add-LogK "L1_4kBad" @(($misalignedParts -join ", "))
            if ($ssdWorstLevel -lt 1) { $ssdWorstLevel = 1 }; [void]$ssdWarnReasons.Add((K "R_4kBad"))
            if ($aiTel) { $aiTel.Ssd4kMisaligned = $true }
        } else {
            Add-LogK "L1_4kOk" @($checkedParts, $skippedServiceParts)
        }
        if ($efiWinReNodes.Count -gt 0) {
            Add-LogK "L1_BootParts" @((KJ " | " $efiWinReNodes.ToArray()))
        }

        $dirtyVols = New-Object System.Collections.ArrayList
        $fixedVols = @(Get-Volume | Where-Object { $_.DriveLetter -and $_.DriveType -eq "Fixed" } | Sort-Object DriveLetter)
        foreach ($fv in $fixedVols) {
            if ($fv.FileSystem -eq "NTFS") {
                try {
                    $dRes = Run-ExternalProcess "$env:windir\System32\fsutil.exe" "dirty query $($fv.DriveLetter):" $oemEnc
                    $dOut = $dRes.StdOut.Trim()
                    $isClean = ($dOut -match '(?i)\bNOT\s+Dirty\b|\bНЕ\s+помечен')
                    $isDirty = (-not $isClean) -and ($dOut -match '(?i)\bis\s+Dirty\b|помечен\s+как')
                    if ($isDirty) { [void]$dirtyVols.Add("$($fv.DriveLetter):") }
                } catch {}
            }
        }
        if ($dirtyVols.Count -gt 0) {
            Add-LogK "L1_DirtyBad" @(($dirtyVols -join ", "))
            $ssdWorstLevel = 2; [void]$ssdCritReasons.Add((K "R_Dirty" @(($dirtyVols -join ","))))
            if ($aiTel) { $aiTel.SsdDirtyBit = $true }
        } else {
            Add-LogK "L1_DirtyOk"
        }

        $diskNtfsEvents = New-Object System.Collections.ArrayList
        foreach ($nProv in @('Ntfs', 'Microsoft-Windows-Ntfs')) {
            try {
                $nEvs = @(Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName=$nProv; Id=@(55, 98, 130); Level=@(1, 2, 3); StartTime=$since14} -MaxEvents 200 -ErrorAction SilentlyContinue)
                foreach ($ne in $nEvs) { [void]$diskNtfsEvents.Add($ne) }
            } catch {}
        }
        foreach ($prov in @('stornvme', 'storahci', 'disk', 'iaStorAC', 'iaStorV')) {
            try {
                $evs = @(Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName=$prov; Id=@(7, 11, 51, 129, 153); Level=@(1, 2, 3); StartTime=$since14} -MaxEvents 200 -ErrorAction SilentlyContinue)
                foreach ($evItem in $evs) { [void]$diskNtfsEvents.Add($evItem) }
            } catch {}
        }

        $diskErrTotal14 = $diskNtfsEvents.Count
        $diskErrFresh48 = @($diskNtfsEvents | Where-Object { $_.TimeCreated -ge $since48h }).Count
        $diskLastDt     = Get-LatestEventTime $diskNtfsEvents
        if ($aiTel) { $aiTel.SsdIoTotal14 = $diskErrTotal14; $aiTel.SsdIoFresh48 = $diskErrFresh48 }

        if ($diskErrTotal14 -gt 0) {
            $idSummary = ($diskNtfsEvents | Group-Object ProviderName, Id | ForEach-Object { "$($_.Name) ($($_.Count)x)" }) -join ", "
            $lastFullLoc  = if ($diskLastDt) { $diskLastDt.ToString("dd.MM.yyyy HH:mm") } else { K "St_NA" }
            $lastShortLoc = Format-ShortDateLoc $diskLastDt
            $diskCntDisp  = Format-EvCount $diskErrTotal14 200
            Add-LogK "L1_IoSum" @($diskCntDisp, $diskErrFresh48, $lastFullLoc)
            Add-LogK "L1_IoDet" @($idSummary)
            if ($diskErrFresh48 -gt 0 -or $diskErrTotal14 -ge 3) {
                $ssdWorstLevel = 2
                $rLoc = if ($diskErrFresh48 -gt 0) { K "R_DiskFresh" @($lastShortLoc) } else { K "R_DiskRep" @($diskCntDisp) }
                [void]$ssdCritReasons.Add($rLoc)
                Add-LogK "L1_IoCrit"
            } else {
                if ($ssdWorstLevel -lt 1) { $ssdWorstLevel = 1 }
                [void]$ssdWarnReasons.Add((K "R_DiskOld" @($lastShortLoc)))
                Add-LogK "L1_IoWarn" @($lastFullLoc)
            }
        } else {
            Add-LogK "L1_IoOk"
        }

        try {
            $nvmeCtrlIds = New-Object System.Collections.ArrayList
            Get-PnpDevice -Class DiskDrive -Status OK -ErrorAction SilentlyContinue | ForEach-Object {
                $pProp = Get-PnpDeviceProperty -InstanceId $_.InstanceId -KeyName 'DEVPKEY_Device_Parent' -ErrorAction SilentlyContinue
                if ($pProp -and $pProp.Data -like 'PCI\*' -and ($nvmeCtrlIds -notcontains $pProp.Data)) { [void]$nvmeCtrlIds.Add($pProp.Data) }
            }
            Get-PnpDevice -Class SCSIAdapter -Status OK -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'PCI\*' } | ForEach-Object {
                $svcP = Get-PnpDeviceProperty -InstanceId $_.InstanceId -KeyName 'DEVPKEY_Device_Service' -ErrorAction SilentlyContinue
                if ((($svcP -and $svcP.Data -match 'nvme') -or ($_.FriendlyName -match 'NVM|NVMe')) -and ($nvmeCtrlIds -notcontains $_.InstanceId)) {
                    [void]$nvmeCtrlIds.Add($_.InstanceId)
                }
            }
            foreach ($ctrlId in $nvmeCtrlIds) {
                $devObj = Get-PnpDevice -InstanceId $ctrlId -ErrorAction SilentlyContinue
                $link = Get-PciLinkInfo $ctrlId
                if ($null -ne $link.CurSpeed -and $null -ne $link.CurWidth -and $link.CurWidth -gt 0) {
                    $cName = if ($devObj -and $devObj.FriendlyName) { $devObj.FriendlyName } else { $ctrlId }
                    $bnLoc = if ($null -ne $link.MaxWidth -and $link.CurWidth -lt $link.MaxWidth) {
                        if ($ssdWorstLevel -lt 1) { $ssdWorstLevel = 1 }; [void]$ssdWarnReasons.Add("NVMe x$($link.CurWidth)/x$($link.MaxWidth)")
                        K "L1_NvmeCapW"
                    } elseif ($null -ne $link.MaxSpeed -and $link.CurSpeed -lt $link.MaxSpeed) { K "L1_NvmeCapG" @($link.CurSpeed) } else { " [OK]" }
                    Add-LogK "L1_NvmePci" @($cName, $link.CurSpeed, $link.CurWidth, $link.MaxSpeed, $link.MaxWidth, $bnLoc)
                }
            }
        } catch {}

        $smartFailMap = @{}
        try {
            Get-CimInstance -Namespace root\wmi -ClassName MSStorageDriver_FailurePredictStatus -ErrorAction SilentlyContinue | ForEach-Object { $smartFailMap[$_.InstanceName] = $_.PredictFailure }
        } catch {}

        # SATA Raw SMART map (WMI MSStorageDriver_ATAPISmartData, 12-byte attribute records)
        $sataSmartByDevId = @{}
        $sataSmartBySn    = @{}
        $sataSmartList    = New-Object System.Collections.ArrayList
        try {
            $wmiDrives = @(Get-CimInstance Win32_DiskDrive -ErrorAction SilentlyContinue)
            $ataSmartAll = @(Get-CimInstance -Namespace root\wmi -ClassName MSStorageDriver_ATAPISmartData -ErrorAction SilentlyContinue)
            foreach ($asRow in $ataSmartAll) {
                $vs = $asRow.VendorSpecific
                if (-not ($vs -is [byte[]]) -or $vs.Length -lt 362) { continue }
                $a05 = [uint32]0; $aC5 = [uint32]0; $aC6 = [uint32]0; $aC7 = [uint32]0; $foundAny = $false
                for ($si = 0; $si -lt 30; $si++) {
                    $off = 2 + ($si * 12)
                    if (($off + 11) -ge $vs.Length) { break }
                    $attId = [byte]$vs[$off]
                    if ($attId -eq 0) { continue }
                    $raw32 = [BitConverter]::ToUInt32($vs, $off + 5)
                    switch ($attId) {
                        0x05 { $a05 = $raw32; $foundAny = $true }
                        0xC5 { $aC5 = $raw32; $foundAny = $true }
                        0xC6 { $aC6 = $raw32; $foundAny = $true }
                        0xC7 { $aC7 = $raw32; $foundAny = $true }
                    }
                }
                if ($foundAny) {
                    $instUp = ("$($asRow.InstanceName)").ToUpperInvariant()
                    $rec = [PSCustomObject]@{ Inst = $instUp; Realloc = $a05; Pending = $aC5; Uncorr = $aC6; UdmaCrc = $aC7 }
                    [void]$sataSmartList.Add($rec)
                    foreach ($wd in $wmiDrives) {
                        $pnpUp = ("$($wd.PNPDeviceID)").ToUpperInvariant()
                        if ($pnpUp -and $instUp.StartsWith($pnpUp)) {
                            if ("$($wd.DeviceID)" -match '(\d+)$') { $sataSmartByDevId[$Matches[1]] = $rec }
                            $snClean = (("$($wd.SerialNumber)") -replace '\s+', '').ToUpperInvariant()
                            if ($snClean.Length -ge 4) { $sataSmartBySn[$snClean] = $rec }
                            break
                        }
                    }
                }
            }
        } catch {}

        foreach ($diskItem in $disks) {
            $rel = Get-StorageReliabilityCounter -PhysicalDisk $diskItem -ErrorAction SilentlyContinue
            $sizeGB = [math]::Round($diskItem.Size / 1GB, 0)
            $dMediaStr  = [string]$diskItem.MediaType
            $dBusStr    = [string]$diskItem.BusType
            $dHealthStr = [string]$diskItem.HealthStatus
            Add-LogK "L1_DiskLine" @([string]$diskItem.DeviceId, [string]$diskItem.FriendlyName, $sizeGB, $dMediaStr, $dBusStr, $dHealthStr)
            $rErr = 0; $rUnc = 0; $wErr = 0; $wUnc = 0
            $pohVal = if ($rel -and $rel.PowerOnHours -gt 0) { [int]$rel.PowerOnHours } else { 0 }
            $wearPct = if ($rel -and $null -ne $rel.Wear) { [int]$rel.Wear } else { $null }
            $sataFakeZeroWear = ($dBusStr -in @("SATA", "ATA", "RAID") -and $dMediaStr -ne "NVMe" -and $pohVal -gt 1000 -and $null -ne $wearPct -and $wearPct -eq 0)
            if ($sataFakeZeroWear) {
                Add-LogK "L1_DiskWearNA"
                $wearPct = $null
            } elseif ($null -ne $wearPct) {
                Add-LogK "L1_DiskWear" @($wearPct, [math]::Max(0, 100 - $wearPct))
                if ($aiTel -and $wearPct -gt $aiTel.SsdWearPct) { $aiTel.SsdWearPct = $wearPct }
                if ($wearPct -ge 90) { $ssdWorstLevel = 2; [void]$ssdCritReasons.Add((K "R_Wear" @($wearPct))) }
                elseif ($wearPct -ge 75) { if ($ssdWorstLevel -lt 1) { $ssdWorstLevel = 1 }; [void]$ssdWarnReasons.Add((K "R_Wear" @($wearPct))) }
                if ($null -eq $ssdWearLoc) { $ssdWearLoc = K "C1_WearShort" @($wearPct) }
            }
            $dHealthBad = if ($dHealthStr -ne "Healthy") { 1 } else { 0 }
            $dNvmeFail = 0
            $dRealloc = [uint32]0; $dPending = [uint32]0; $dSataUnc = [uint32]0; $dCrc = [uint32]0
            if ($rel) {
                $metaNodes = New-Object System.Collections.ArrayList
                if ($rel.PowerOnHours -gt 0) {
                    $pohVal = [int]$rel.PowerOnHours
                    [void]$metaNodes.Add((K "L1_DiskPoh" @($rel.PowerOnHours, [math]::Round($rel.PowerOnHours / 24, 0))))
                }
                $tmpVal = if ($rel.Temperature -gt 0) { [int]$rel.Temperature } else { 0 }
                if ($tmpVal -gt 0) { [void]$metaNodes.Add((K "L1_DiskTmp" @($tmpVal))) }
                if ($aiTel -and $tmpVal -gt $aiTel.SsdTempC) { $aiTel.SsdTempC = $tmpVal }
                if ($tmpVal -ge 70) { $ssdWorstLevel = 2; [void]$ssdCritReasons.Add((K "R_SsdHot" @($tmpVal))) }
                elseif ($tmpVal -ge 60) { if ($ssdWorstLevel -lt 1) { $ssdWorstLevel = 1 }; [void]$ssdWarnReasons.Add((K "R_SsdWarm" @($tmpVal))) }
                $rErr = if ($null -ne $rel.ReadErrorsTotal) { [int]$rel.ReadErrorsTotal } else { 0 }
                $rUnc = if ($null -ne $rel.ReadErrorsUncorrected) { [int]$rel.ReadErrorsUncorrected } else { 0 }
                $wErr = if ($null -ne $rel.WriteErrorsTotal) { [int]$rel.WriteErrorsTotal } else { 0 }
                $wUnc = if ($null -ne $rel.WriteErrorsUncorrected) { [int]$rel.WriteErrorsUncorrected } else { 0 }
                [void]$metaNodes.Add((K "L1_DiskErrs" @($rErr, $rUnc, $wErr, $wUnc)))
                Add-LogK "L1_DiskMeta" @((KJ " | " $metaNodes.ToArray()))
                if ($aiTel) {
                    $aiTel.SsdUncorrectedErrs  += ($rUnc + $wUnc)
                    $aiTel.SsdReadErrorsTotal  += $rErr
                    $aiTel.SsdWriteErrorsTotal += $wErr
                    if ($pohVal -gt $aiTel.SsdPowerOnHoursMax) { $aiTel.SsdPowerOnHoursMax = $pohVal }
                }
                if ($rUnc -gt 0 -or $wUnc -gt 0 -or $dHealthBad -eq 1) {
                    $ssdWorstLevel = 2; [void]$ssdCritReasons.Add((K "R_SmartErr"))
                    if ($aiTel -and $dHealthBad -eq 1) { $aiTel.SsdSmartFail = $true }
                } elseif ($wErr -gt 0 -or $rErr -ge 5) {
                    if ($ssdWorstLevel -lt 1) { $ssdWorstLevel = 1 }; [void]$ssdWarnReasons.Add((K "R_RwErr"))
                }
            }
            if ($dBusStr -eq "NVMe" -and "$($diskItem.DeviceId)" -match '^\d+$' -and ([System.Management.Automation.PSTypeName]'NvmeSmartHelper').Type) {
                try {
                    $nvRaw = [NvmeSmartHelper]::Query([int]$diskItem.DeviceId)
                    if ($nvRaw -and $nvRaw.Supported) {
                        $cwHex = "0x{0:X2}" -f $nvRaw.CriticalWarning
                        Add-LogK "L1_NvmeRaw" @($cwHex, $nvRaw.MediaErrors, $nvRaw.AvailableSpare, $nvRaw.AvailableSpareThreshold, $nvRaw.PercentageUsed, $nvRaw.TbwWritten)
                        if ($aiTel) {
                            $aiTel.SsdRawSmartAvailable = $true
                            if ($nvRaw.CriticalWarning -ne 0) { $aiTel.NvmeCritWarn = $true }
                            $aiTel.NvmeMediaErrors += $nvRaw.MediaErrors
                            if ($nvRaw.PercentageUsed -gt $aiTel.SsdWearPct) { $aiTel.SsdWearPct = [int]$nvRaw.PercentageUsed }
                            if ($nvRaw.TempC -gt $aiTel.SsdTempC) { $aiTel.SsdTempC = [int]$nvRaw.TempC }
                        }
                        if ($nvRaw.CriticalWarning -ne 0 -or $nvRaw.MediaErrors -gt 0) {
                            $dNvmeFail = 1
                            $ssdWorstLevel = 2
                            [void]$ssdCritReasons.Add("NVMe SMART (CW=$cwHex, MediaErr=$($nvRaw.MediaErrors))")
                        } elseif ($nvRaw.AvailableSpare -gt 0 -and $nvRaw.AvailableSpare -le $nvRaw.AvailableSpareThreshold) {
                            $dNvmeFail = 1
                            $ssdWorstLevel = 2
                            [void]$ssdCritReasons.Add((K "R_NvmeSpare" @($nvRaw.AvailableSpare)))
                        }
                    }
                } catch {}
            } elseif ($dBusStr -in @("SATA", "ATA", "RAID")) {
                $sRaw = $null
                if ($sataSmartByDevId.ContainsKey("$($diskItem.DeviceId)")) {
                    $sRaw = $sataSmartByDevId["$($diskItem.DeviceId)"]
                } else {
                    $dSn = (("$($diskItem.SerialNumber)") -replace '\s+', '').ToUpperInvariant()
                    if ($dSn.Length -ge 4 -and $sataSmartBySn.ContainsKey($dSn)) { $sRaw = $sataSmartBySn[$dSn] }
                    elseif ($sataSmartList.Count -gt 0) {
                        $fnTok = (("$($diskItem.FriendlyName)") -replace '[^A-Za-z0-9]', '').ToUpperInvariant()
                        if ($fnTok.Length -ge 5) {
                            $tok = $fnTok.Substring(0, [math]::Min(10, $fnTok.Length))
                            $sRaw = $sataSmartList | Where-Object { ($_.Inst -replace '[^A-Za-z0-9]', '') -like "*$tok*" } | Select-Object -First 1
                        }
                    }
                }
                if ($sRaw) {
                    $dRealloc = $sRaw.Realloc; $dPending = $sRaw.Pending; $dSataUnc = $sRaw.Uncorr; $dCrc = $sRaw.UdmaCrc
                    if ($aiTel) {
                        $aiTel.SsdRawSmartAvailable = $true
                        $aiTel.SataReallocated   += $dRealloc
                        $aiTel.SataPending       += $dPending
                        $aiTel.SataUncorrectable += $dSataUnc
                        $aiTel.SataUdmaCrc       += $dCrc
                    }
                    $isSataCrit = ($dPending -gt 0 -or $dSataUnc -gt 0 -or $dRealloc -ge 10 -or ($dRealloc -gt 0 -and ($diskErrTotal14 -gt 0 -or $dirtyVols.Count -gt 0)))
                    $isSataCrcWarn = (-not $isSataCrit -and ($dCrc -ge 3 -or ($dCrc -gt 0 -and $diskErrTotal14 -gt 0)))
                    $crcNoteLoc = if ($isSataCrcWarn) { K "L1_SataCrcNote" } else { "" }
                    Add-LogK "L1_SataRaw" @($dRealloc, $dPending, $dSataUnc, $dCrc, $crcNoteLoc)
                    if ($isSataCrit) {
                        $ssdWorstLevel = 2; [void]$ssdCritReasons.Add((K "R_SataMedia"))
                    } else {
                        if ($dRealloc -ge 1 -and $dRealloc -le 9) {
                            if ($ssdWorstLevel -lt 1) { $ssdWorstLevel = 1 }
                            [void]$ssdWarnReasons.Add((K "R_SataReallocWarn" @($dRealloc)))
                        }
                        if ($isSataCrcWarn) {
                            if ($ssdWorstLevel -lt 1) { $ssdWorstLevel = 1 }
                            [void]$ssdWarnReasons.Add((K "R_SataCable" @($dCrc)))
                        }
                    }
                }
            }
            if ($aiTel) {
                $dWearSafe = if ($null -ne $wearPct) { $wearPct } else { -1 }
                $dCleanName = ("$($diskItem.FriendlyName)").Replace('|',' ').Replace(';',' ').Trim()
                $entry = "$dCleanName|$dBusStr|$dWearSafe|$pohVal|$rErr|$($rUnc + $wUnc)|$dHealthBad|$dNvmeFail|$dRealloc|$dPending|$dSataUnc|$dCrc"
                $aiTel.SsdSummaryList = if ([string]::IsNullOrEmpty($aiTel.SsdSummaryList)) { $entry } else { $aiTel.SsdSummaryList + ";" + $entry }
            }
        }
        if ($smartFailMap.Values -contains $true) {
            Add-LogK "L1_SmartFail"
            $ssdWorstLevel = 2; [void]$ssdCritReasons.Add("SMART PredictFailure")
            if ($aiTel) { $aiTel.SsdSmartFail = $true }
        }

        foreach ($fv in $fixedVols) {
            $free = [math]::Round($fv.SizeRemaining / 1GB, 1)
            $tot  = [math]::Round($fv.Size / 1GB, 1)
            $pctFree = if ($tot -gt 0) { [math]::Round(($free / $tot) * 100, 0) } else { 0 }
            $flagLoc = if ($pctFree -lt 12) {
                if ($ssdWorstLevel -lt 1) { $ssdWorstLevel = 1 }
                [void]$ssdWarnReasons.Add((K "R_LowSpace" @($fv.DriveLetter)))
                if ($aiTel) { $aiTel.SsdLowSpace = $true }
                K "L1_VolLow"
            } else { "" }
            if ($aiTel -and $fv.DriveLetter -eq 'C') { $aiTel.SsdFreeC_GB = $free; $aiTel.SsdTotalC_GB = $tot; $aiTel.SsdFreeC_Pct = [int]$pctFree }
            Add-LogK "L1_VolLine" @([string]$fv.DriveLetter, [string]$fv.HealthStatus, $free, $tot, $pctFree, $flagLoc)
        }
        $szUserTemp = Get-FolderSizeMB $env:TEMP
        $szWinTemp  = Get-FolderSizeMB "$env:windir\Temp"
        $szCbsLogs  = Get-FolderSizeMB "$env:windir\Logs\CBS"
        $szTotalTmp = [math]::Round($szUserTemp + $szWinTemp + $szCbsLogs, 1)
        Add-LogK "L1_CacheLine" @($szUserTemp, $szWinTemp, $szCbsLogs, $szTotalTmp)

        $sysDiskBus = ""; $sysDiskMedia = ""
        try {
            $cPart = Get-Partition -DriveLetter C -ErrorAction SilentlyContinue
            if ($cPart) {
                $cPhys = $disks | Where-Object { $_.DeviceId -eq "$($cPart.DiskNumber)" } | Select-Object -First 1
                if ($cPhys) { $sysDiskBus = $cPhys.BusType; $sysDiskMedia = $cPhys.MediaType }
            }
        } catch {}
        $speedNote = ""
        if ($state.SsdBench -and ([System.Management.Automation.PSTypeName]'SsdBenchHelper').Type) {
            Set-StepK "Step_1b"
            $benchFile = Join-Path $env:TEMP ("pc_hm_ssd_bench_" + [guid]::NewGuid().ToString("N") + ".tmp")
            $bRes = $null
            try { $bRes = [SsdBenchHelper]::Run($benchFile, 64) }
            finally { if (Test-Path $benchFile) { Remove-Item -LiteralPath $benchFile -Force -ErrorAction SilentlyContinue } }
            if ($bRes -and $bRes.Success) {
                $verLoc = if ($bRes.VerifyOk) { "OK" } else { K "L1_VerifyFail" }
                Add-LogK "L1_BenchLine" @($bRes.SeqReadMBs, $bRes.SeqWriteMBs, $bRes.Rand4KReadIops, $bRes.Rand4KLatencyMs, $verLoc)
                if (-not $bRes.VerifyOk) {
                    $ssdWorstLevel = 2; [void]$ssdCritReasons.Add((K "R_VerifyFail"))
                    if ($aiTel) { $aiTel.SsdVerifyFail = $true }
                }
                if ($sysDiskBus -eq "NVMe" -and ($bRes.SeqWriteMBs -lt 150 -or $bRes.SeqReadMBs -lt 350)) {
                    if ($ssdWorstLevel -lt 1) { $ssdWorstLevel = 1 }; [void]$ssdWarnReasons.Add((K "R_NvmeSlow"))
                    if ($aiTel) { $aiTel.SsdSpeedDegraded = $true }
                } elseif ($sysDiskMedia -eq "SSD" -and $sysDiskBus -ne "NVMe" -and ($bRes.SeqWriteMBs -lt 100 -or $bRes.SeqReadMBs -lt 180)) {
                    if ($ssdWorstLevel -lt 1) { $ssdWorstLevel = 1 }; [void]$ssdWarnReasons.Add((K "R_SsdSlow"))
                    if ($aiTel) { $aiTel.SsdSpeedDegraded = $true }
                }
                if ($aiTel) { $aiTel.SsdBenchRan = $true; $aiTel.SsdSeqReadMBs = $bRes.SeqReadMBs; $aiTel.SsdSeqWriteMBs = $bRes.SeqWriteMBs; $aiTel.Ssd4kIops = $bRes.Rand4KReadIops }
                $speedNote = "R:$($bRes.SeqReadMBs) W:$($bRes.SeqWriteMBs)"
            } elseif ($bRes -and $bRes.Error) {
                Add-LogK "L1_BenchSkip" @($bRes.Error)
            }
        }

        $ntfsShortLoc = if ($dirtyVols.Count -eq 0) { K "C1_DirtyOk" } else { K "C1_DirtyBad" }
        $detParts = New-Object System.Collections.ArrayList
        if ($null -ne $ssdWearLoc) { [void]$detParts.Add($ssdWearLoc) }
        if ($speedNote) { [void]$detParts.Add($speedNote) }
        [void]$detParts.Add($ntfsShortLoc)
        $ssdCardDetLoc = KJ " | " $detParts.ToArray()

        if ($ssdWorstLevel -eq 2) {
            $critJoin = KJ ", " $ssdCritReasons.ToArray()
            Set-Card 1 (K "St_Crit") $ColRed $ssdCardDetLoc (K "C1_CritVerdict" @($critJoin))
            Add-Verdict (K "Comp_1") 2 $ssdCardDetLoc (K "C1_SumCrit" @($critJoin))
        } elseif ($ssdWorstLevel -eq 1) {
            $warnJoin = KJ ", " $ssdWarnReasons.ToArray()
            Set-Card 1 (K "St_Warn") $ColYellow $ssdCardDetLoc $warnJoin
            Add-Verdict (K "Comp_1") 1 $ssdCardDetLoc $warnJoin
        } else {
            Set-Card 1 (K "St_Ok") $ColGreen $ssdCardDetLoc (K "C1_OkVerdict")
            Add-Verdict (K "Comp_1") 0 $ssdCardDetLoc (K "St_NoReplace")
        }
        Add-LogRaw ""
    } catch {
        Add-LogK "Log_Err" @($_.Exception.Message)
        Add-LogRaw ""
        Set-Card 1 (K "St_Err") $ColRed (K "C1_ErrDet") (K "St_CheckLog")
    }

    # =========================================================================
    # 2. CPU, MICROCODE, MBEC, DPC/ISR LATENCY & WHEA (48H / 14D)
    # =========================================================================
    Set-StepK "Step_2"
    $state.Progress = 20
    Set-Card 2 (K "St_Checking") $ColBlue "CPU, Microcode, DPC, WHEA..." (K "St_Analyzing")
    $cpuObjForBios = $null
    $cpuHasMbec = $false
    try {
        Add-LogK "L2_Hdr"
        $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
        $cpuObjForBios = $cpu
        $cpuName = ("$($cpu.Name)").Trim()
        $cpuHasMbec = Test-CpuMbecSupport $cpuName
        $loadPct = if ($null -ne $cpu.LoadPercentage) { $cpu.LoadPercentage } else { 0 }
        if ($aiTel) {
            $aiTel.CpuName    = $cpuName
            $aiTel.CpuCores   = [int]$cpu.NumberOfCores
            $aiTel.CpuThreads = [int]$cpu.NumberOfLogicalProcessors
            $aiTel.CpuHasMbec = $cpuHasMbec
        }
        Add-LogK "L2_Model" @($cpuName, $cpu.NumberOfCores, $cpu.NumberOfLogicalProcessors, $cpu.CurrentClockSpeed, $cpu.MaxClockSpeed, $loadPct)

        $biosDateLoc2 = K "St_NA"; $biosVerLoc2 = K "St_NA"
        try {
            $biosPre = Get-CimInstance Win32_BIOS -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($biosPre) {
                $biosVerLoc2  = "$($biosPre.SMBIOSBIOSVersion)"
                $biosDateLoc2 = if ($biosPre.ReleaseDate) { $biosPre.ReleaseDate.ToString("dd.MM.yyyy") } else { K "St_NA" }
            }
        } catch {}
        $ucHexLoc = K "St_NA"; $ucNum = [uint32]0
        try {
            foreach ($ucValName in @("Update Revision", "Previous Update Revision")) {
                $ucBytes = Get-RegVal "HKLM:\HARDWARE\DESCRIPTION\System\CentralProcessor\0" $ucValName
                if ($ucBytes -is [byte[]] -and $ucBytes.Length -ge 4) {
                    $loDw = [BitConverter]::ToUInt32($ucBytes, 0)
                    $hiDw = if ($ucBytes.Length -ge 8) { [BitConverter]::ToUInt32($ucBytes, 4) } else { [uint32]0 }
                    $candNum = if ($hiDw -ne 0) { $hiDw } else { $loDw }
                    if ($candNum -gt 0) {
                        $ucNum = $candNum
                        $ucHexLoc = ("0x{0:X}" -f $ucNum)
                        break
                    }
                }
            }
        } catch {}
        $mbecLoc = if ($cpuHasMbec) { K "L2_MbecYes" } else { K "L2_MbecNo" }
        $ucOldFlag = ($cpuName -match 'i[579]-1[34]\d{3}' -and $cpuName -notmatch '(H|HX|HK|U|P)\b' -and $ucNum -gt 0 -and $ucNum -lt 0x12B)
        $ucWarnLoc = if ($ucOldFlag) { K "L2_UcWarn" } else { "" }
        Add-LogK "L2_UcBios" @($ucHexLoc, $biosVerLoc2, $biosDateLoc2, $mbecLoc, $ucWarnLoc)

        $dpcAvg = 0.0; $isrAvg = 0.0
        try {
            $dpcSamples = @(); $isrSamples = @()
            for ($sIdx = 0; $sIdx -lt 3; $sIdx++) {
                $pPerf = Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor -Filter "Name='_Total'" -ErrorAction SilentlyContinue | Select-Object -First 1
                if ($pPerf) {
                    $dpcSamples += [double]$pPerf.PercentDPCTime
                    $isrSamples += [double]$pPerf.PercentInterruptTime
                }
                if ($sIdx -lt 2) { Start-Sleep -Milliseconds 220 }
            }
            if ($dpcSamples.Count -gt 0) {
                $dpcAvg = [math]::Round(($dpcSamples | Measure-Object -Average).Average, 1)
                $isrAvg = [math]::Round(($isrSamples | Measure-Object -Average).Average, 1)
                if ($aiTel) { $aiTel.DpcPct = $dpcAvg; $aiTel.InterruptPct = $isrAvg }
                $dpcNoteLoc = if ($dpcAvg -ge 10.0 -or $isrAvg -ge 10.0) { K "L2_DpcWarn" } else { " [OK]" }
                Add-LogK "L2_Dpc" @($dpcAvg, $isrAvg, $dpcNoteLoc)
            }
        } catch {}

        $acpiTempC = $null
        try {
            $tzList = @(Get-CimInstance -Namespace root\wmi -ClassName MSAcpi_ThermalZoneTemperature -ErrorAction SilentlyContinue |
                        Where-Object { $_.CurrentTemperature -gt 2800 -and $_.CurrentTemperature -lt 3950 -and $_.CurrentTemperature -ne 3010 })
            if ($tzList.Count -gt 0) {
                $acpiTempC = [math]::Round((($tzList | Sort-Object CurrentTemperature -Descending | Select-Object -First 1).CurrentTemperature / 10.0) - 273.15, 1)
                Add-LogK "L2_Acpi" @($acpiTempC)
                if ($aiTel) { $aiTel.CpuTempC = [int][math]::Round($acpiTempC, 0) }
            }
        } catch {}

        $throttleEv = @()
        try { $throttleEv = @(Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-Kernel-Processor-Power'; Id=37; StartTime=$since14} -MaxEvents 200 -ErrorAction SilentlyContinue) } catch {}
        $throttleLastDt = Get-LatestEventTime $throttleEv

        $kp86Ev = @()
        try { $kp86Ev = @(Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-Kernel-Power'; Id=@(86, 87, 88); StartTime=$since14} -MaxEvents 50 -ErrorAction SilentlyContinue) } catch {}
        $kp86Fresh48 = @($kp86Ev | Where-Object { $_.TimeCreated -ge $since48h }).Count
        $kp86LastDt  = Get-LatestEventTime $kp86Ev

        $wheaAll = @()
        try { $wheaAll = @(Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-WHEA-Logger'; StartTime=$since14} -MaxEvents 5000 -ErrorAction SilentlyContinue) } catch {}

        $wheaUncorr      = @($wheaAll | Where-Object { $_.Id -in @(18, 46) -or ($_.Level -in @(1, 2) -and $_.Id -ne 17) })
        $wheaCorr        = @($wheaAll | Where-Object { $_.Id -notin @(18, 46) -and ($_.Id -in @(17, 19) -or $_.Level -eq 3) })
        $wheaId17        = @($wheaAll | Where-Object { $_.Id -eq 17 })
        $wheaCorrFresh48 = @($wheaCorr | Where-Object { $_.TimeCreated -ge $since48h })
        $wheaId17Fresh48 = @($wheaId17 | Where-Object { $_.TimeCreated -ge $since48h })
        $wheaLastDt      = Get-LatestEventTime $wheaAll

        if ($aiTel) {
            $aiTel.CpuThrottle14     = $throttleEv.Count
            $aiTel.Kp86Count14       = $kp86Ev.Count
            $aiTel.Kp86Fresh48       = $kp86Fresh48
            $aiTel.WheaUncorrectable = $wheaUncorr.Count
            $aiTel.WheaCorr14        = $wheaCorr.Count
            $aiTel.WheaCorrFresh48   = $wheaCorrFresh48.Count
            $aiTel.WheaId17Count     = $wheaId17.Count
        }

        $id17DispLoc = if ($wheaAll.Count -ge 5000 -and $wheaId17.Count -gt 1000) { K "L2_WheaStorm" @($wheaId17.Count) } else { "$($wheaId17.Count)" }
        $thrTailLoc  = if ($throttleLastDt) { K "L2_LatestTail" @($throttleLastDt.ToString('dd.MM.yyyy HH:mm')) } else { "" }
        Add-LogK "L2_Throt" @($throttleEv.Count, $thrTailLoc)
        $kp86TailLoc = if ($kp86LastDt) { K "L2_LatestTail" @($kp86LastDt.ToString('dd.MM.yyyy HH:mm')) } else { "" }
        Add-LogK "L2_Kp86" @($kp86Ev.Count, $kp86TailLoc)
        if ($kp86Ev.Count -gt 0) { Add-LogK "L2_Kp86Crit" }
        Add-LogK "L2_WheaSum" @($wheaUncorr.Count, $wheaCorr.Count, $wheaCorrFresh48.Count, $id17DispLoc)

        if ($wheaLastDt) {
            Add-LogK "L2_WheaLast" @($wheaLastDt.ToString('dd.MM.yyyy HH:mm'))
            $wheaAll | Select-Object -First 4 | ForEach-Object {
                $mShort = ("$($_.Message)" -replace "\r?\n", " ")
                if ($mShort.Length -gt 145) { $mShort = $mShort.Substring(0, 145) + "..." }
                $lvlLoc = switch ($_.Level) { 1 { K "St_Crit" } 2 { K "St_Err" } 3 { K "St_Warn" } default { "Info" } }
                Add-LogK "L2_WheaRow" @($_.TimeCreated.ToString("dd.MM.yyyy HH:mm"), $_.Id, $lvlLoc, $mShort)
            }
            if ($wheaId17.Count -ge 20) { Add-LogK "L2_Whea17Warn" }
        }

        $cpuLevel = 0; $cpuStatusLoc = K "St_Ok"; $cpuActionLoc = K "C2_OkVerdict"
        $wDateLoc = Format-ShortDateLoc $wheaLastDt

        if ($kp86Ev.Count -gt 0) {
            $cpuLevel = 2; $cpuStatusLoc = K "C2_Kp86St"; $cpuActionLoc = K "C2_Kp86Act" @($kp86Ev.Count, (Format-ShortDateLoc $kp86LastDt))
        } elseif ($wheaUncorr.Count -gt 0) {
            $cpuLevel = 2; $cpuStatusLoc = K "C2_CritSt"; $cpuActionLoc = K "C2_CritAct" @($wDateLoc)
        } elseif ($wheaCorrFresh48.Count -ge 5 -or $wheaId17Fresh48.Count -ge 10 -or $wheaId17.Count -ge 50) {
            $cpuLevel = 2; $cpuStatusLoc = K "C2_FreshSt"; $cpuActionLoc = K "C2_FreshAct" @($wheaCorrFresh48.Count, $wDateLoc)
        } elseif ($wheaCorr.Count -gt 0) {
            $cpuLevel = 1
            if ($wheaCorrFresh48.Count -gt 0) {
                $cpuStatusLoc = K "C2_Corr48St" @($wheaCorr.Count)
                $cpuActionLoc = K "C2_Corr48Act" @($wDateLoc)
            } else {
                $cpuStatusLoc = K "C2_Corr14St" @($wheaCorr.Count)
                $cpuActionLoc = K "C2_Corr14Act" @($wDateLoc)
            }
        } elseif ($dpcAvg -ge 10.0 -or $isrAvg -ge 10.0) {
            $cpuLevel = 1; $cpuStatusLoc = K "C2_DpcSt"; $cpuActionLoc = K "C2_DpcAct" @($dpcAvg, $isrAvg)
        } elseif ($ucOldFlag) {
            $cpuLevel = 1; $cpuStatusLoc = K "C2_UcSt"; $cpuActionLoc = K "C2_UcAct" @($ucHexLoc)
        } elseif ($null -ne $acpiTempC -and $acpiTempC -ge 90) {
            $cpuLevel = 1; $cpuStatusLoc = K "C2_HotSt"; $cpuActionLoc = K "C2_HotAct"
        } elseif ($throttleEv.Count -ge 10) {
            $cpuLevel = 1; $cpuStatusLoc = K "C2_PwrLimSt"; $cpuActionLoc = K "C2_PwrLimAct" @($throttleEv.Count)
        }

        $tempBitLoc = if ($null -ne $acpiTempC) { "$acpiTempC°C" } else { K "C2_LoadShort" @($loadPct) }
        $cpuDetLoc = K "C2_DetFmt" @($tempBitLoc, $wheaId17.Count, $wheaAll.Count, $wheaCorrFresh48.Count, $dpcAvg)
        $cpuCol = if ($cpuLevel -eq 2) { $ColRed } elseif ($cpuLevel -eq 1) { $ColYellow } else { $ColGreen }
        Set-Card 2 $cpuStatusLoc $cpuCol $cpuDetLoc $cpuActionLoc
        Add-Verdict (K "Comp_2") $cpuLevel $cpuDetLoc $cpuActionLoc
        Add-LogRaw ""
    } catch {
        Add-LogK "Log_Err" @($_.Exception.Message)
        Add-LogRaw ""
        Set-Card 2 (K "St_Err") $ColRed (K "C2_ErrDet") (K "St_CheckLog")
    }

    # =========================================================================
    # 3. GPU, WIN11 GAMING STACK, PCIe LANES, MONITORS (Hz) & STRICT TDR (14D)
    # =========================================================================
    Set-StepK "Step_3"
    $state.Progress = 29
    Set-Card 3 (K "St_Checking") $ColBlue "GPU, HAGS/MPO, PCIe, Hz..." (K "St_Analyzing")
    $gpuPnpIds = New-Object System.Collections.ArrayList
    $nvSmiExePath = $null
    try {
        Add-LogK "L3_Hdr"
        $gpus = @(Get-CimInstance Win32_VideoController)
        $gpuLevel = 0; $gpuErrCode = 0; $gpuPciSummary = ""
        $gpuReasons = New-Object System.Collections.ArrayList
        $hasBasicDisplay = $false
        $hasWorkingNonBasicGpu = (@($gpus | Where-Object {
            $_.ConfigManagerErrorCode -eq 0 -and
            $_.Name -notmatch 'Microsoft Basic Display|Базовый видеоадаптер' -and
            "$($_.InstalledDisplayDrivers)" -notmatch 'basicdisplay\.sys'
        }).Count -gt 0)

        foreach ($gpuItem in $gpus) {
            if ($gpuItem.PNPDeviceID) { [void]$gpuPnpIds.Add($gpuItem.PNPDeviceID) }
            $isDisc = ($gpuItem.Name -match 'NVIDIA|GeForce|RTX|GTX|Radeon RX|Radeon Pro|Radeon VII|Radeon R[579]|Quadro|Intel\(R\) Arc|\bArc\s+[AB]\d{3}')
            if ($aiTel -and $gpuItem.Name) {
                if ($isDisc) { $aiTel.HasDiscreteGpu = $true; $aiTel.GpuName = [string]$gpuItem.Name }
                elseif ([string]::IsNullOrEmpty($aiTel.GpuName)) { $aiTel.GpuName = [string]$gpuItem.Name }
            }
            $drvDate = if ($gpuItem.DriverDate) { $gpuItem.DriverDate.ToString("dd.MM.yyyy") } else { "—" }
            Add-LogK "L3_Adapter" @($gpuItem.Name, $gpuItem.Status, $gpuItem.ConfigManagerErrorCode, $gpuItem.DriverVersion, $drvDate)

            # Проверка на Microsoft Basic Display Adapter / basicdisplay.sys (отсутствует видеодрайвер)
            $isBasicItem = ($gpuItem.Name -match 'Microsoft Basic Display|Базовый видеоадаптер') -or ("$($gpuItem.InstalledDisplayDrivers)" -match 'basicdisplay\.sys')
            if ($isBasicItem -and $gpuItem.ConfigManagerErrorCode -ne 22) {
                $hasBasicDisplay = $true
                if ($aiTel) { $aiTel.GpuBasicDisplay = $true }
                Add-LogK "L3_BasicDisp"
                if ($gpuLevel -lt 2) { $gpuLevel = 2 }
                [void]$gpuReasons.Add((K "C3_BasicAct"))
            }

            # Защита гибридной графики (iGPU + dGPU): Код 22 (отключено вручную) на одной из 2+ карт не является ошибкой!
            if ($gpuItem.ConfigManagerErrorCode -ne 0) {
                if ($gpus.Count -ge 2 -and $gpuItem.ConfigManagerErrorCode -eq 22 -and $hasWorkingNonBasicGpu) {
                    if ($aiTel) { $aiTel.IgpuManuallyDisabled = $true }
                    Add-LogK "L3_Code22Note"
                } else {
                    $gpuLevel = 2; $gpuErrCode = [int]$gpuItem.ConfigManagerErrorCode
                    if ($aiTel) { $aiTel.GpuErrCode = $gpuErrCode }
                }
            }

            if ($gpuItem.PNPDeviceID -like 'PCI\*' -and $gpuItem.ConfigManagerErrorCode -ne 22) {
                $gLink = Get-PciLinkInfo $gpuItem.PNPDeviceID
                if ($null -ne $gLink.CurWidth -and $gLink.CurWidth -gt 0 -and $null -ne $gLink.MaxWidth -and $gLink.MaxWidth -gt 0) {
                    $noteLoc = " [OK]"
                    # Проверку сброса линий PCIe применяем СТРОГО к дискретной видеокарте (игнорируя энергосбережение iGPU)
                    if ($isDisc -and $gLink.CurWidth -lt $gLink.MaxWidth) {
                        if ($gLink.CurWidth -le 4 -or -not $isLaptop) {
                            $noteLoc = K "L3_PciDrop" @($gLink.CurWidth, $gLink.MaxWidth)
                            if ($gpuLevel -lt 1) { $gpuLevel = 1 }; [void]$gpuReasons.Add("PCIe x$($gLink.CurWidth)")
                            if ($aiTel) { $aiTel.GpuPciBottleneck = $true }
                        } else { $noteLoc = K "L3_PciMob" @($gLink.CurWidth) }
                    }
                    Add-LogK "L3_PciLine" @($gLink.CurSpeed, $gLink.CurWidth, $gLink.MaxSpeed, $gLink.MaxWidth, $noteLoc)
                    if ($isDisc -or -not $gpuPciSummary) {
                        $gpuPciSummary = "x$($gLink.CurWidth)"
                        if ($aiTel -and ($isDisc -or $aiTel.GpuPciCurWidth -eq 0)) {
                            $aiTel.GpuPciCurWidth = [int]$gLink.CurWidth
                            $aiTel.GpuPciMaxWidth = [int]$gLink.MaxWidth
                            if ($null -ne $gLink.CurSpeed) { $aiTel.GpuPciCurGen = [int]$gLink.CurSpeed }
                            if ($null -ne $gLink.MaxSpeed) { $aiTel.GpuPciMaxGen = [int]$gLink.MaxSpeed }
                        }
                    }
                }
            }
        }

        foreach ($smiPath in @("nvidia-smi.exe", "$env:windir\System32\nvidia-smi.exe", "C:\Program Files\NVIDIA Corporation\NVSMI\nvidia-smi.exe")) {
            $cmdObj = Get-Command $smiPath -ErrorAction SilentlyContinue
            if ($cmdObj) { $nvSmiExePath = $cmdObj.Source; break }
            elseif (Test-Path $smiPath) { $nvSmiExePath = $smiPath; break }
        }
        $gpuTemp = $null; $gpuDetLoc = $null; $hasNvSmi = $false
        if ($nvSmiExePath) {
            try {
                $smiArgs = "--query-gpu=name,temperature.gpu,utilization.gpu,memory.used,memory.total,power.draw,power.limit,clocks.gr,clocks.max.gr,clocks_throttle_reasons.hw_thermal_slowdown,pcie.link.gen.current,pcie.link.gen.max,pcie.link.width.current,pcie.link.width.max --format=csv,noheader,nounits"
                $smiLine = ((Run-ExternalProcess $nvSmiExePath $smiArgs ([System.Text.Encoding]::UTF8)).StdOut -split "\r?\n" | Where-Object { $_.Trim() -ne "" } | Select-Object -First 1)
                if ($smiLine) {
                    $tp = $smiLine -split "," | ForEach-Object { $_.Trim() }
                    if ($tp.Count -ge 2 -and ($tp[1] -notmatch '^\d+')) {
                        Start-Sleep -Milliseconds 300
                        $smiLine2 = ((Run-ExternalProcess $nvSmiExePath $smiArgs ([System.Text.Encoding]::UTF8)).StdOut -split "\r?\n" | Where-Object { $_.Trim() -ne "" } | Select-Object -First 1)
                        if ($smiLine2) { $smiLine = $smiLine2 }
                    }
                }
                if ($smiLine) {
                    $parts = $smiLine -split "," | ForEach-Object { $_.Trim() }
                    if ($parts.Count -ge 14) {
                        $hasNvSmi = $true
                        if ($parts[1] -match '(\d+)') { $gpuTemp = [int]$Matches[1] }
                        if ($aiTel -and $null -ne $gpuTemp) { $aiTel.GpuTempC = $gpuTemp }
                        $tDispLoc = if ($null -ne $gpuTemp) { "$gpuTemp°C" } else { K "L3_NvSleep" }
                        Add-LogK "L3_NvLine" @($parts[0], $tDispLoc, $parts[2], $parts[3], $parts[4], $parts[7], $parts[8], $parts[9])
                        if ($parts[12] -match '^\d+$' -and $parts[13] -match '^\d+$') {
                            $nvCW = [int]$parts[12]; $nvMW = [int]$parts[13]
                            Add-LogK "L3_NvPci" @($parts[10], $nvCW, $parts[11], $nvMW)
                            if (-not $gpuPciSummary) { $gpuPciSummary = "x$nvCW" }
                            if ($nvCW -lt $nvMW -and ($nvCW -le 4 -or -not $isLaptop)) {
                                if ($gpuLevel -lt 1) { $gpuLevel = 1 }; [void]$gpuReasons.Add("PCIe x$nvCW")
                                if ($aiTel) { $aiTel.GpuPciBottleneck = $true }
                            }
                        }
                        $gpuDetLoc = $tDispLoc
                        if (($null -ne $gpuTemp -and $gpuTemp -ge 88) -or $parts[9] -eq "Active") { if ($gpuLevel -lt 1) { $gpuLevel = 1 }; [void]$gpuReasons.Add((K "R_GpuHot")) }
                    }
                }
            } catch {}
        }

        try {
            $gpuEng = @(Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine -ErrorAction SilentlyContinue)
            $gpuMem = @(Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUAdapterMemory -ErrorAction SilentlyContinue)
            if ($gpuEng.Count -gt 0 -or $gpuMem.Count -gt 0) {
                $util3D = ($gpuEng | Where-Object { $_.Name -like '*engtype_3D*' } | Measure-Object -Property UtilizationPercentage -Sum).Sum
                if ($null -eq $util3D) { $util3D = 0 }
                if ($util3D -gt 100) { $util3D = 100 }
                $dedMB = if ($gpuMem.Count -gt 0) { [math]::Round((($gpuMem | Measure-Object -Property DedicatedUsage -Maximum).Maximum) / 1MB, 0) } else { 0 }
                Add-LogK "L3_Wddm" @($util3D, $dedMB)
                if (-not $hasNvSmi) { $gpuDetLoc = "3D:$util3D%" }
            }
        } catch {}

        $monHzShortLoc = $null
        if (([System.Management.Automation.PSTypeName]'DisplayHelper').Type) {
            try {
                $mons = @([DisplayHelper]::GetActiveMonitors())
                if ($mons.Count -gt 0) {
                    $hzNodes = New-Object System.Collections.ArrayList
                    $hzNormSet = New-Object System.Collections.ArrayList
                    $reset60Warn = $false
                    Add-LogK "L3_MonHdr" @($mons.Count)
                    foreach ($mon in $mons) {
                        $pTagLoc = if ($mon.IsPrimary) { K "L3_MonPrim" } else { K "L3_MonSec" }
                        $normHz = if ($mon.CurrentHz -eq 59) { 60 } else { $mon.CurrentHz }
                        [void]$hzNodes.Add((BI "$($mon.CurrentHz)Гц" "$($mon.CurrentHz)Hz"))
                        if ($hzNormSet -notcontains $normHz) { [void]$hzNormSet.Add($normHz) }

                        $hzFlagLoc = ""
                        if ($mon.MaxHz -ge 100 -and $normHz -le 65) {
                            $hzFlagLoc = K "L3_MonReset" @($mon.CurrentHz, $mon.MaxHz)
                            $reset60Warn = $true
                        }
                        Add-LogK "L3_MonItem" @($pTagLoc, $mon.MonitorName, $mon.Width, $mon.Height, $mon.CurrentHz, $mon.MaxHz, $hzFlagLoc)
                    }
                    $monHzShortLoc = KJ "+" $hzNodes.ToArray()
                    if ($aiTel) {
                        $aiTel.MonitorCount = $mons.Count
                        foreach ($mIt in $mons) {
                            if ($mIt.MaxHz -gt $aiTel.MaxMonitorHz) { $aiTel.MaxMonitorHz = [int]$mIt.MaxHz }
                            if ($mIt.IsPrimary -or $aiTel.PrimaryMonitorHz -eq 0) {
                                $aiTel.PrimaryMonitorHz    = [int]$mIt.CurrentHz
                                $aiTel.PrimaryMonitorMaxHz = [int]$mIt.MaxHz
                            }
                        }
                    }
                    if ($reset60Warn) {
                        if ($gpuLevel -lt 1) { $gpuLevel = 1 }; [void]$gpuReasons.Add((K "R_Mon60"))
                        if ($aiTel) { $aiTel.MonitorReset60 = $true }
                    }
                    if ($mons.Count -ge 2 -and $hzNormSet.Count -ge 2) {
                        Add-LogK "L3_MonMixed" @($monHzShortLoc)
                        if ($gpuLevel -lt 1) { $gpuLevel = 1 }; [void]$gpuReasons.Add((K "R_MonMix" @($monHzShortLoc)))
                        if ($aiTel) { $aiTel.MonitorMixedHz = $true }
                    }
                }
            } catch {}
        }

        $mpoEnabled = $true
        try {
            $hagsVal = Get-RegVal "HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers" "HwSchMode"
            $hagsLoc = if ($null -eq $hagsVal) { K "St_Default" } elseif ([int]$hagsVal -eq 2) { K "St_On" } elseif ([int]$hagsVal -eq 1) { K "St_Off" } else { "$hagsVal" }

            $mpoVal = Get-RegVal "HKLM:\SOFTWARE\Microsoft\Windows\Dwm" "OverlayTestMode"
            $mpoEnabled = -not ($null -ne $mpoVal -and [int]$mpoVal -eq 5)
            $mpoLoc = if ($mpoEnabled) { K "L3_MpoOn" } else { K "L3_MpoOff" }

            $gmVal = Get-RegVal "HKCU:\Software\Microsoft\GameBar" "AutoGameModeEnabled"
            $gmLoc = if ($null -ne $gmVal -and [int]$gmVal -eq 0) { K "St_Off" } else { K "St_On" }

            $dxGlobal = [string](Get-RegVal "HKCU:\Software\Microsoft\DirectX\UserGpuPreferences" "DirectXUserGlobalSettings")
            $vrrLoc  = if ($dxGlobal -match 'VRROptimizeEnable=1') { K "St_On" } elseif ($dxGlobal -match 'VRROptimizeEnable=0') { K "St_Off" } else { K "St_Default" }
            $flipLoc = if ($dxGlobal -match 'SwapEffectUpgradeEnable=0') { K "St_Off" } else { K "L3_FlipOn" }

            Add-LogK "L3_Win11Stack" @($hagsLoc, $mpoLoc, $gmLoc, $vrrLoc, $flipLoc)

            $tdrLevelVal = Get-RegVal "HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers" "TdrLevel"
            if ($null -ne $tdrLevelVal -and [int]$tdrLevelVal -eq 0) {
                if ($aiTel) { $aiTel.GpuTdrDisabled = $true }
                Add-LogK "L3_TdrOff"
                if ($gpuLevel -lt 1) { $gpuLevel = 1 }
                [void]$gpuReasons.Add((K "R_TdrOff"))
            }
        } catch {}

        $tdrEv = @(); $nvErr = @(); $gpuDrvErr = @()
        try { $tdrEv  = @(Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Display'; Id=4101; StartTime=$since14} -MaxEvents 100 -ErrorAction SilentlyContinue) } catch {}
        try { $nvErr  = @(Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='nvlddmkm'; Id=@(14, 153); StartTime=$since14} -MaxEvents 100 -ErrorAction SilentlyContinue) } catch {}
        foreach ($gProv in @('amduw23g', 'amdkmdag', 'amdwddmg', 'igfxnd', 'igdkmdnd64', 'igdkmdn64', 'igdkmd64')) {
            try {
                $gEvs = @(Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName=$gProv; Level=@(1, 2); StartTime=$since14} -MaxEvents 100 -ErrorAction SilentlyContinue)
                if ($gEvs.Count -gt 0) { $gpuDrvErr += $gEvs }
            } catch {}
        }
        $allGpuErrs = @($tdrEv + $nvErr + $gpuDrvErr)
        $gpuErrFresh48 = @($allGpuErrs | Where-Object { $_.TimeCreated -ge $since48h }).Count
        $gpuErrLastDt  = Get-LatestEventTime $allGpuErrs
        $drvErrCnt = $nvErr.Count + $gpuDrvErr.Count
        if ($aiTel) { $aiTel.GpuTdr14 = $tdrEv.Count; $aiTel.GpuErrFresh48 = $gpuErrFresh48 }

        $tdrDisp = Format-EvCount $tdrEv.Count 100
        $drvDisp = Format-EvCount $drvErrCnt 100
        $gpuErrTailLoc = if ($gpuErrLastDt) { K "L3_LastTail" @($gpuErrLastDt.ToString('dd.MM.yyyy HH:mm')) } else { "" }
        Add-LogK "L3_TdrSum" @($tdrDisp, $drvDisp, $gpuErrFresh48, $gpuErrTailLoc)
        if ($allGpuErrs.Count -gt 0 -and $mpoEnabled) { Add-LogK "L3_MpoTip" }

        # LiveKernelReports GPU/WATCHDOG dump scan (14d)
        $lkrDir = "$env:windir\LiveKernelReports"
        $lkrGpuDumps = @()
        try {
            if (Test-Path $lkrDir) {
                $lkrGpuDumps = @(Get-ChildItem -LiteralPath $lkrDir -Filter '*.dmp' -Recurse -ErrorAction SilentlyContinue | Where-Object {
                    $_.LastWriteTime -ge $since14 -and ($_.Directory.Name -match 'WATCHDOG|DXG|GPU|VIDEO|DWM' -or $_.Name -match 'WATCHDOG')
                })
            }
        } catch {}
        if ($lkrGpuDumps.Count -gt 0) {
            $lkrGpuSubs = (($lkrGpuDumps | Group-Object { $_.Directory.Name } | ForEach-Object { "$($_.Name)($($_.Count))" }) -join ", ")
            $lkrGpuLast = ($lkrGpuDumps | Sort-Object LastWriteTime -Descending | Select-Object -First 1).LastWriteTime
            Add-LogK "L3_LiveKrGpu" @($lkrGpuDumps.Count, $lkrGpuSubs, $lkrGpuLast.ToString("dd.MM.yyyy HH:mm"))
            if ($aiTel) { $aiTel.LiveKernelWatchdog14 = $lkrGpuDumps.Count }
            if ($gpuLevel -lt 1) { $gpuLevel = 1 }
            [void]$gpuReasons.Add((K "R_LiveKrGpu" @($lkrGpuDumps.Count)))
        }

        # Детектор тихой подмены видеодрайвера через Windows Update за 14 дней (только если ExcludeWUDriversInQualityUpdate != 1)
        $wuGpuReplaced = $false; $wuGpuLastDt = $null
        try {
            $wuDrvExclCheck = Get-RegVal "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate" "ExcludeWUDriversInQualityUpdate"
            if ($null -eq $wuDrvExclCheck -or [int]$wuDrvExclCheck -ne 1) {
                $wuGpuHits = New-Object System.Collections.ArrayList
                try {
                    $wuEvs = @(Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-WindowsUpdateClient'; Id=19; StartTime=$since14} -MaxEvents 100 -ErrorAction SilentlyContinue)
                    foreach ($we in $wuEvs) {
                        if ("$($we.Message)" -match '(?i)\b(Display|WDDM|Radeon|GeForce|NVIDIA.*Display|AMD.*Display|Intel.*(Graphics|Arc|Iris|UHD))\b') {
                            [void]$wuGpuHits.Add($we)
                        }
                    }
                } catch {}
                if ($wuGpuHits.Count -eq 0) {
                    try {
                        $pnpEvs = @(Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-UserPnp/DeviceInstall'; Id=20001; StartTime=$since14} -MaxEvents 100 -ErrorAction SilentlyContinue)
                        foreach ($pe in $pnpEvs) {
                            $pm = "$($pe.Message)"
                            if ($pm -match '(?i)(display\.inf|nv_disp|u0\d+\.inf|iigd_dch|igdlh|nvlddmkm|amduw|amdkmd|igfx|igdkmd)' -and $pm -match '(?i)(Windows Update|wuau|WaaSMedic|svchost|DriverUpdate)') {
                                [void]$wuGpuHits.Add($pe)
                            }
                        }
                    } catch {}
                }
                if ($wuGpuHits.Count -gt 0) {
                    $wuGpuReplaced = $true
                    $wuGpuLastDt = Get-LatestEventTime $wuGpuHits
                    $wuDtStr = if ($wuGpuLastDt) { $wuGpuLastDt.ToString("dd.MM.yyyy") } else { "14d" }
                    if ($aiTel) { $aiTel.WuGpuDriverReplaced = $true; $aiTel.WuGpuDriverDate = $wuDtStr }
                    if ($allGpuErrs.Count -gt 0 -or $lkrGpuDumps.Count -gt 0) { Add-LogK "L3_WuSwapWarn" @($wuDtStr) }
                    else { Add-LogK "L3_WuSwapOk" @($wuDtStr) }
                }
            }
        } catch {}

        if ($gpuErrFresh48 -ge 3 -or $tdrEv.Count -ge 5) {
            if ($gpuLevel -lt 2) { $gpuLevel = 2 }
            [void]$gpuReasons.Add((K "R_TdrFresh" @((Format-ShortDateLoc $gpuErrLastDt))))
        } elseif ($allGpuErrs.Count -gt 0) {
            if ($gpuLevel -lt 1) { $gpuLevel = 1 }
            [void]$gpuReasons.Add((K "R_DrvErr" @((Format-ShortDateLoc $gpuErrLastDt))))
        }

        $gDetItems = New-Object System.Collections.ArrayList
        if ($null -ne $gpuDetLoc) { [void]$gDetItems.Add($gpuDetLoc) }
        if ($gpuPciSummary) { [void]$gDetItems.Add($gpuPciSummary) }
        if ($null -ne $monHzShortLoc) { [void]$gDetItems.Add($monHzShortLoc) }
        $gpuFinalDetLoc = KJ " | " $gDetItems.ToArray()

        $gpuStatusLoc = K "St_Ok"; $gpuActionLoc = K "St_NoReplace"
        if ($gpuLevel -eq 2) {
            $gpuStatusLoc = if ($hasBasicDisplay) { K "C3_BasicSt" } elseif ($gpuErrCode -ne 0) { K "C3_CodeSt" @($gpuErrCode) } else { K "C3_CritSt" }
            $gpuActionLoc = if ($hasBasicDisplay) { K "C3_BasicAct" } elseif ($gpuErrCode -ne 0) { K "C3_CodeAct" } else { KJ ", " $gpuReasons.ToArray() }
        } elseif ($gpuLevel -eq 1) {
            $gpuStatusLoc = K "St_Warn"; $gpuActionLoc = KJ ", " $gpuReasons.ToArray()
        }

        $gpuCol = if ($gpuLevel -eq 2) { $ColRed } elseif ($gpuLevel -eq 1) { $ColYellow } else { $ColGreen }
        Set-Card 3 $gpuStatusLoc $gpuCol $gpuFinalDetLoc $gpuActionLoc
        Add-Verdict (K "Comp_3") $gpuLevel $gpuFinalDetLoc $gpuActionLoc
        Add-LogRaw ""
    } catch {
        Add-LogK "Log_Err" @($_.Exception.Message)
        Add-LogRaw ""
        Set-Card 3 (K "St_Err") $ColRed (K "C3_ErrDet") (K "St_CheckLog")
    }

    # =========================================================================
    # 4. RAM, CHANNELS, XMP/EXPO, COMPRESSION, SYSMAIN, PAGEFILE/OOM & HANDLES/GDI
    # =========================================================================
    Set-StepK "Step_4"
    $state.Progress = 38
    Set-Card 4 (K "St_Checking") $ColBlue "XMP, Pagefile, Pool, Handles..." (K "St_Analyzing")
    try {
        Add-LogK "L4_Hdr"
        $os = Get-CimInstance Win32_OperatingSystem
        $ramTotal = [math]::Round($os.TotalVisibleMemorySize / 1MB, 1)
        $ramUsed  = [math]::Round(($os.TotalVisibleMemorySize - $os.FreePhysicalMemory) / 1MB, 1)
        $ramPct   = if ($ramTotal -gt 0) { [math]::Round(($ramUsed / $ramTotal) * 100, 0) } else { 0 }
        if ($aiTel) { $aiTel.RamTotalGB = $ramTotal; $aiTel.RamUsedPct = [int]$ramPct }

        $sticks = @(Get-CimInstance Win32_PhysicalMemory)
        $arr    = Get-CimInstance Win32_PhysicalMemoryArray | Select-Object -First 1
        $slotsTotal = if ($arr -and $arr.MemoryDevices -gt 0) { $arr.MemoryDevices } else { $sticks.Count }

        $chanLetters = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($stCh in $sticks) {
            $locTxt = "$($stCh.DeviceLocator) $($stCh.BankLabel)"
            if ($locTxt -match 'Channel\s*([A-H])|DIMM_?([A-H])\d|BANK\s*(\d+)') {
                $chTok = if ($Matches[1]) { $Matches[1] } elseif ($Matches[2]) { $Matches[2] } else { $Matches[3] }
                [void]$chanLetters.Add($chTok)
            }
        }
        $chanModeLoc = if ($sticks.Count -le 1) { K "L4_ChSingle" }
                       elseif ($chanLetters.Count -ge 4 -or ($sticks.Count -ge 4 -and $slotsTotal -ge 8)) { K "L4_ChQuad" @($sticks.Count) }
                       elseif ($chanLetters.Count -ge 2 -or $sticks.Count -ge 2) {
                           if ($sticks.Count -eq 4 -and $slotsTotal -eq 4) { K "L4_ChDual4" } else { K "L4_ChDual" }
                       } else { K "L4_ChMulti" @($sticks.Count) }
        Add-LogK "L4_RamSum" @($ramUsed, $ramTotal, $ramPct, $chanModeLoc, $sticks.Count, $slotsTotal)

        $curSpdMin = 99999; $ratedSpdMax = 0; $ddrType = "RAM"; $hasSoDimm = $false; $maxRamVoltMv = 0
        foreach ($st in $sticks) {
            $stGB = [math]::Round($st.Capacity / 1GB, 0)
            $cSpd = if ($st.ConfiguredClockSpeed -gt 0) { [int]$st.ConfiguredClockSpeed } else { [int]$st.Speed }
            $rSpd = [int]$st.Speed
            if ($cSpd -gt 0 -and $cSpd -lt $curSpdMin) { $curSpdMin = $cSpd }
            if ($rSpd -gt $ratedSpdMax) { $ratedSpdMax = $rSpd }
            if ($null -ne $st.FormFactor -and [int]$st.FormFactor -eq 12) { $hasSoDimm = $true }
            if ($null -ne $st.ConfiguredVoltage -and [int]$st.ConfiguredVoltage -gt $maxRamVoltMv) { $maxRamVoltMv = [int]$st.ConfiguredVoltage }
            $ddrType = switch ([int]$st.SMBIOSMemoryType) {
                24 { "DDR3" } 26 { "DDR4" } 29 { "LPDDR3" } 30 { "LPDDR4" } 34 { "DDR5" } 35 { "LPDDR5" } default { "RAM" }
            }
            Add-LogK "L4_Stick" @($st.DeviceLocator, $stGB, $ddrType, $cSpd, $rSpd, $st.Manufacturer, (("$($st.PartNumber)").Trim()))
        }

        # Hardware Reserved RAM check (installed Win32_PhysicalMemory.Capacity vs OS TotalVisibleMemorySize)
        $hwResWarn = $false; $hwResGB = 0.0; $physTotalGB = 0.0
        try {
            $physSumBytes = [uint64]0
            foreach ($stCap in $sticks) { if ($null -ne $stCap.Capacity) { $physSumBytes += [uint64]$stCap.Capacity } }
            if ($physSumBytes -gt 0) {
                $physTotalGB = [math]::Round($physSumBytes / 1GB, 1)
                $osVisGB = [math]::Round(($os.TotalVisibleMemorySize * 1024.0) / 1GB, 2)
                $hwResGB = [math]::Round([math]::Max(0.0, $physTotalGB - $osVisGB), 2)
                $hasActiveIgpu = $isLaptop -or (-not ($aiTel -and $aiTel.HasDiscreteGpu))
                if (-not $hasActiveIgpu -and $gpus) {
                    foreach ($gCheck in $gpus) {
                        if ($gCheck.ConfigManagerErrorCode -eq 0 -and $gCheck.Name -match 'Intel\(R\)\s*(UHD|HD|Iris|Graphics)|AMD Radeon\(TM\) Graphics|Vega') { $hasActiveIgpu = $true }
                    }
                }
                $hwResThresh = if ($hasActiveIgpu) { 4.5 } else { 2.5 }
                if ($hwResGB -gt $hwResThresh) {
                    $hwResWarn = $true
                    Add-LogK "L4_HwResWarn" @($physTotalGB, $ramTotal, $hwResGB, $hwResThresh)
                } else {
                    Add-LogK "L4_HwResOk" @($physTotalGB, $ramTotal, $hwResGB)
                }
                if ($aiTel) {
                    $aiTel.RamPhysicalGB   = $physTotalGB
                    $aiTel.RamReservedGB   = $hwResGB
                    $aiTel.RamReservedWarn = $hwResWarn
                }
            }
        } catch {}

        $xmpWarn = $false
        if ($curSpdMin -lt 99999) {
            $isMobileRam = ($isLaptop -or $hasSoDimm -or $ddrType -in @("LPDDR3", "LPDDR4", "LPDDR5"))
            $isRealXmpOc = (-not $isMobileRam) -and (
                ($ddrType -eq "DDR4" -and ($curSpdMin -gt 3200 -or $maxRamVoltMv -gt 1250)) -or
                ($ddrType -eq "DDR5" -and ($curSpdMin -gt 5600 -or $maxRamVoltMv -gt 1150))
            )
            if (($ddrType -eq "DDR4" -and $curSpdMin -le 2400) -or ($ddrType -eq "DDR5" -and $curSpdMin -le 4800)) {
                $xmpWarn = (-not $isMobileRam) -or ($ratedSpdMax -gt $curSpdMin)
                if ($xmpWarn) { Add-LogK "L4_XmpWarn" @($ddrType, $curSpdMin) }
                else { Add-LogK "L4_RamJedecOk" @($ddrType, $curSpdMin) }
            } elseif ($isRealXmpOc) {
                Add-LogK "L4_XmpOk" @($ddrType, $curSpdMin)
            } else {
                Add-LogK "L4_RamJedecOk" @($ddrType, $curSpdMin)
            }
        }
        if ($aiTel) {
            $aiTel.XmpWarn        = $xmpWarn
            $aiTel.RamSticksCount = $sticks.Count
            $aiTel.RamSlotsTotal  = [int]$slotsTotal
            $aiTel.RamDdrType     = $ddrType
            $aiTel.RamSpeedMHz    = if ($curSpdMin -lt 99999) { [int]$curSpdMin } else { 0 }
        }

        $mcLoc = K "St_NA"
        try {
            $mmAg = Get-MMAgent -ErrorAction SilentlyContinue
            if ($null -ne $mmAg) { $mcLoc = if ($mmAg.MemoryCompression) { K "St_On" } else { K "St_Off" } }
        } catch {}
        $sysMainSvc = Get-Service -Name "SysMain" -ErrorAction SilentlyContinue
        $sysMainStart = Get-SvcStartType "SysMain"
        $sysMainModeLoc = switch ($sysMainStart) { 2 { K "St_Auto" } 3 { K "St_Manual" } 4 { K "St_Disabled" } default { "—" } }
        $sysMainLoc = if ($sysMainSvc) {
            $stLoc = if ($sysMainSvc.Status -eq 'Running') { K "St_Running" } else { K "St_Stopped" }
            K "L4_SvcFmt" @($stLoc, $sysMainModeLoc)
        } else { K "L4_NoSvc" }
        Add-LogK "L4_CompSys" @($mcLoc, $sysMainLoc)

        $pfList = @(Get-CimInstance Win32_PageFileUsage -ErrorAction SilentlyContinue)
        $pfAllocMB = 0; $pfPeakMB = 0
        foreach ($pf in $pfList) { $pfAllocMB += [int]$pf.AllocatedBaseSize; $pfPeakMB += [int]$pf.PeakUsage }
        $pfAutoManaged = ($csInfo -and $csInfo.AutomaticManagedPagefile -eq $true)
        $pfModeLoc = if ($pfAllocMB -eq 0) {
            K "L4_PfOff"
        } elseif ($pfAutoManaged) {
            K "L4_PfAuto"
        } else {
            $pfSet = @(Get-CimInstance Win32_PageFileSetting -ErrorAction SilentlyContinue)
            if ($pfSet.Count -gt 0) {
                $minSum = ($pfSet | Measure-Object -Property InitialSize -Sum).Sum
                $maxSum = ($pfSet | Measure-Object -Property MaximumSize -Sum).Sum
                if ($minSum -gt 0 -or $maxSum -gt 0) { K "L4_PfManRange" @($minSum, $maxSum) } else { K "L4_PfSys" }
            } else { K "L4_PfMan" }
        }

        $oomEv = @(); $memDiagErr = @()
        try { $oomEv = @(Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-Resource-Exhaustion-Detector'; Id=2004; StartTime=$since14} -MaxEvents 100 -ErrorAction SilentlyContinue) } catch {}
        try { $memDiagErr = @(Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-MemoryDiagnostics-Results'; Level=2; StartTime=$since14} -MaxEvents 50 -ErrorAction SilentlyContinue) } catch {}
        $oomFresh48 = @($oomEv | Where-Object { $_.TimeCreated -ge $since48h }).Count
        $oomLastDt = Get-LatestEventTime $oomEv
        $memLastDt = Get-LatestEventTime $memDiagErr

        $npPoolMB = 0; $pPoolMB = 0
        try {
            $memPerf = Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($memPerf) { $npPoolMB = [math]::Round($memPerf.PoolNonpagedBytes / 1MB, 0); $pPoolMB = [math]::Round($memPerf.PoolPagedBytes / 1MB, 0) }
        } catch {}
        if ($aiTel) {
            $aiTel.RamDiagErrs         = $memDiagErr.Count
            $aiTel.OomCount14          = $oomEv.Count
            $aiTel.OomFresh48          = $oomFresh48
            $aiTel.NonPagedPoolMB      = [int]$npPoolMB
            $aiTel.PageFileAllocMB     = [int]$pfAllocMB
            $aiTel.PageFilePeakMB      = [int]$pfPeakMB
            $aiTel.PageFileAutoManaged = [bool]$pfAutoManaged
        }

        $oomDisp = Format-EvCount $oomEv.Count 100
        $oomTailLoc = if ($oomLastDt) { K "L2_LatestTail" @($oomLastDt.ToString('dd.MM.yyyy HH:mm')) } else { "" }
        $pfSizeLoc  = if ($pfAllocMB -gt 0) { K "L4_PfSize" @($pfAllocMB, $pfPeakMB) } else { K "L4_PfZero" }
        Add-LogK "L4_OomPf" @($oomDisp, $oomTailLoc, $pfSizeLoc, $pfModeLoc)
        Add-LogK "L4_Pool" @($npPoolMB, $pPoolMB)
        if ($memDiagErr.Count -gt 0) { Add-LogK "L4_MemDiag" @($memDiagErr.Count, (Format-ShortDateLoc $memLastDt)) }

        $totalHandles = 0; $totalGdi = 0; $maxProcHandles = 0; $maxProcGdi = 0; $leakCulprit = ""
        if (([System.Management.Automation.PSTypeName]'GuiLeakHelper').Type) {
            try {
                $lr = [GuiLeakHelper]::Scan()
                $totalHandles = $lr.TotalHandles
                $totalGdi     = $lr.TotalGdi
                $hK = [math]::Round($totalHandles / 1000.0, 1)
                Add-LogK "L4_Handles" @($totalHandles, $hK, $totalGdi, $lr.TotalUser)
                if ($lr.TopHandles.Count -gt 0) {
                    $maxProcHandles = $lr.TopHandles[0].Handles
                    $topHStr = ($lr.TopHandles | ForEach-Object { "$($_.Name) ($($_.Handles))" }) -join ", "
                    Add-LogK "L4_TopH" @($topHStr)
                    if ($maxProcHandles -ge 15000) { $leakCulprit = "$($lr.TopHandles[0].Name) ($maxProcHandles handles)" }
                }
                if ($lr.TopGdi.Count -gt 0 -and $lr.TopGdi[0].Gdi -gt 0) {
                    $maxProcGdi = $lr.TopGdi[0].Gdi
                    $topGStr = ($lr.TopGdi | ForEach-Object { "$($_.Name) ($($_.Gdi))" }) -join ", "
                    Add-LogK "L4_TopG" @($topGStr)
                    if ($maxProcGdi -ge 4000 -and -not $leakCulprit) { $leakCulprit = "$($lr.TopGdi[0].Name) ($maxProcGdi GDI)" }
                }
                if ($aiTel) {
                    $aiTel.TotalHandles   = $totalHandles
                    $aiTel.MaxProcHandles = $maxProcHandles
                    $aiTel.MaxProcGdi     = $maxProcGdi
                    $aiTel.TopHandleProc  = if ($lr.TopHandles.Count -gt 0) { [string]$lr.TopHandles[0].Name } else { "" }
                    $aiTel.TopGdiProc     = if ($lr.TopGdi.Count -gt 0)     { [string]$lr.TopGdi[0].Name }     else { "" }
                }
            } catch {}
        }

        $ramLevel = 0; $ramStatusLoc = K "St_Ok"; $ramActionLoc = K "C4_OkAct"
        $ramReasons = New-Object System.Collections.ArrayList
        if ($memDiagErr.Count -gt 0) { $ramLevel = 2; $ramStatusLoc = K "C4_RamErrSt"; $ramActionLoc = K "C4_RamErrAct" @((Format-ShortDateLoc $memLastDt)) }
        elseif ($npPoolMB -ge 2048) { $ramLevel = 2; $ramStatusLoc = K "C4_PoolSt"; $ramActionLoc = K "C4_PoolAct" @($npPoolMB) }
        elseif ($totalHandles -ge 280000 -or $maxProcGdi -ge 7500) { $ramLevel = 2; $ramStatusLoc = K "C4_HdlSt"; $ramActionLoc = K "C4_HdlAct" @($leakCulprit) }
        else {
            if ($npPoolMB -ge 1536) { $ramLevel = 1; [void]$ramReasons.Add((K "R_PoolHigh" @($npPoolMB))) }
            if ($totalHandles -ge 180000 -or $maxProcHandles -ge 15000 -or $maxProcGdi -ge 4000) {
                $ramLevel = 1
                [void]$ramReasons.Add($(if ($leakCulprit) { K "R_LeakProc" @($leakCulprit) } else { "Handles $([math]::Round($totalHandles/1000,0))K" }))
            }
            if ($oomEv.Count -gt 0 -and ($oomFresh48 -gt 0 -or $pfAllocMB -eq 0 -or (-not $pfAutoManaged -and $pfAllocMB -lt 8192 -and $ramTotal -le 24.0))) { $ramLevel = 1; [void]$ramReasons.Add((K "R_OomShort" @($oomDisp, (Format-ShortDateLoc $oomLastDt)))) }
            elseif ($pfAllocMB -eq 0 -and -not $isTweaked) { $ramLevel = 1; [void]$ramReasons.Add((K "R_PfOff")) }
            if ($hwResWarn) { $ramLevel = 1; [void]$ramReasons.Add((K "R_HwRes" @($hwResGB))) }
            if ($xmpWarn) { $ramLevel = 1; [void]$ramReasons.Add((K "R_XmpCheck")) }
            if ($ramTotal -le 8 -or ($sticks.Count -eq 1 -and $slotsTotal -ge 2)) { $ramLevel = 1; [void]$ramReasons.Add((K "R_SingleCh")) }
            if ($ramLevel -eq 1) { $ramStatusLoc = K "St_Warn"; $ramActionLoc = KJ ", " $ramReasons.ToArray() }
        }

        $hShort = if ($totalHandles -gt 0) { "H:$([math]::Round($totalHandles/1000,0))K" } else { "" }
        $ramDetLoc = K "C4_DetFmt" @($ramTotal, $ramPct, $npPoolMB, $hShort)
        $ramCol = if ($ramLevel -eq 2) { $ColRed } elseif ($ramLevel -eq 1) { $ColYellow } else { $ColGreen }
        Set-Card 4 $ramStatusLoc $ramCol $ramDetLoc $ramActionLoc
        Add-Verdict (K "Comp_4") $ramLevel $ramDetLoc $ramActionLoc
        Add-LogRaw ""
    } catch {
        Add-LogK "Log_Err" @($_.Exception.Message)
        Add-LogRaw ""
        Set-Card 4 (K "St_Err") $ColRed (K "C4_ErrDet") (K "St_CheckLog")
    }

    # =========================================================================
    # 5. SILENT CRASHES (ID 1000 / 1002, 14D) & GRAPHICS OVERLAYS
    # =========================================================================
    Set-StepK "Step_5"
    $state.Progress = 46
    Set-Card 5 (K "St_Checking") $ColBlue "AppLog 14d + Overlays..." (K "St_Analyzing")
    try {
        Add-LogK "L5_Hdr"
        $crashMap = @{}
        $gpuDllHits     = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
        $overlayDllHits = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
        $audioDllHits   = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
        $totalCrash = 0; $totalHang = 0; $freshCrash48 = 0; $lastCrashAll = $null

        try {
            $err1000 = @(Get-WinEvent -FilterHashtable @{LogName='Application'; ProviderName='Application Error'; Id=1000; StartTime=$since14} -MaxEvents 1000 -ErrorAction SilentlyContinue)
            $totalCrash = $err1000.Count
            foreach ($ev in $err1000) {
                if ($ev.TimeCreated -ge $since48h) { $freshCrash48++ }
                if ($null -eq $lastCrashAll -or $ev.TimeCreated -gt $lastCrashAll) { $lastCrashAll = $ev.TimeCreated }
                $appName = ""; $faultMod = ""
                try {
                    [xml]$eXml = $ev.ToXml()
                    foreach ($dn in $eXml.Event.EventData.Data) {
                        if ($dn.Name -eq 'AppName' -or $dn.Name -eq 'ApplicationName') { $appName = "$($dn.'#text')".Trim() }
                        elseif ($dn.Name -eq 'ModuleName' -or $dn.Name -eq 'FaultingModuleName') { $faultMod = "$($dn.'#text')".Trim() }
                    }
                } catch {}
                if (-not $appName -and $ev.Properties -and $ev.Properties.Count -gt 0) { $appName = "$($ev.Properties[0].Value)".Trim() }
                if (-not $faultMod -and $ev.Properties -and $ev.Properties.Count -gt 3) { $faultMod = "$($ev.Properties[3].Value)".Trim() }
                if (-not $appName -and $ev.Message -match '([A-Za-z0-9_\-\.]+\.exe)') { $appName = $Matches[1] }
                if (-not $appName) { $appName = "Unknown" }
                if ($faultMod -match '[\\/]([^\\/]+)$') { $faultMod = $Matches[1] }
                if (-not $crashMap.ContainsKey($appName)) { $crashMap[$appName] = @{ Crash = 0; Hang = 0; Fresh48 = 0; Last = $ev.TimeCreated; Mods = @{} } }
                $crashMap[$appName].Crash++
                if ($ev.TimeCreated -ge $since48h) { $crashMap[$appName].Fresh48++ }
                if ($ev.TimeCreated -gt $crashMap[$appName].Last) { $crashMap[$appName].Last = $ev.TimeCreated }
                if ($faultMod -and $faultMod -notmatch '^(unknown|ntdll\.dll|kernelbase\.dll)$') {
                    if (-not $crashMap[$appName].Mods.ContainsKey($faultMod)) { $crashMap[$appName].Mods[$faultMod] = 0 }
                    $crashMap[$appName].Mods[$faultMod]++
                    if ($faultMod -match '(?i)^(nvwgf2umx?|nvoglv64|nvd3dumx?|nvgpucomp64|atidxx64|aticfx64|amdxc64|amdxx64|amdocl64|igc64|igd10|igd12|igdgmm|d3d11|d3d12|dxgi|vulkan-1|nvapi64)\.dll$') { [void]$gpuDllHits.Add($faultMod) }
                    elseif ($faultMod -match '(?i)(rtsshook|discordhook|graphics-hook|overwolf|owclient|gameoverlayrenderer|nvspcap|medal|steelseries)') { [void]$overlayDllHits.Add($faultMod) }
                    elseif ($faultMod -match '(?i)(nahimic|a-volute|waves|sonicstudio|rtkapo)') { [void]$audioDllHits.Add($faultMod) }
                } elseif ($faultMod) {
                    if (-not $crashMap[$appName].Mods.ContainsKey($faultMod)) { $crashMap[$appName].Mods[$faultMod] = 0 }
                    $crashMap[$appName].Mods[$faultMod]++
                }
            }
        } catch {}

        try {
            $hang1002 = @(Get-WinEvent -FilterHashtable @{LogName='Application'; ProviderName='Application Hang'; Id=1002; StartTime=$since14} -MaxEvents 1000 -ErrorAction SilentlyContinue)
            $totalHang = $hang1002.Count
            foreach ($ev in $hang1002) {
                if ($ev.TimeCreated -ge $since48h) { $freshCrash48++ }
                if ($null -eq $lastCrashAll -or $ev.TimeCreated -gt $lastCrashAll) { $lastCrashAll = $ev.TimeCreated }
                $appName = ""
                if ($ev.Properties -and $ev.Properties.Count -gt 0) { $appName = "$($ev.Properties[0].Value)".Trim() }
                if (-not $appName -and $ev.Message -match '([A-Za-z0-9_\-\.]+\.exe)') { $appName = $Matches[1] }
                if (-not $appName) { $appName = "Unknown" }
                if (-not $crashMap.ContainsKey($appName)) { $crashMap[$appName] = @{ Crash = 0; Hang = 0; Fresh48 = 0; Last = $ev.TimeCreated; Mods = @{} } }
                $crashMap[$appName].Hang++
                if ($ev.TimeCreated -ge $since48h) { $crashMap[$appName].Fresh48++ }
                if ($ev.TimeCreated -gt $crashMap[$appName].Last) { $crashMap[$appName].Last = $ev.TimeCreated }
            }
        } catch {}

        $sumApp = $totalCrash + $totalHang
        $lastAppTailLoc = if ($lastCrashAll) { K "L3_LastTail" @($lastCrashAll.ToString('dd.MM.yyyy HH:mm')) } else { "" }
        Add-LogK "L5_Sum" @((Format-EvCount $totalCrash 1000), (Format-EvCount $totalHang 1000), $freshCrash48, $lastAppTailLoc)

        $top3 = @($crashMap.GetEnumerator() | ForEach-Object {
            $topModName = ""
            if ($_.Value.Mods.Count -gt 0) {
                $topModName = ($_.Value.Mods.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 1).Key
            }
            [PSCustomObject]@{ Name = $_.Key; Total = ($_.Value.Crash + $_.Value.Hang); Crash = $_.Value.Crash; Hang = $_.Value.Hang; Fresh48 = $_.Value.Fresh48; Last = $_.Value.Last; TopMod = $topModName }
        } | Sort-Object Total -Descending | Select-Object -First 3)

        $sysCrashFresh = $false; $sysCrash14 = $false
        if ($top3.Count -gt 0) {
            Add-LogK "L5_TopHdr"
            foreach ($tItem in $top3) {
                $dllTailLoc = if ($tItem.TopMod -and -not $tItem.TopMod.Equals($tItem.Name, [System.StringComparison]::OrdinalIgnoreCase)) { K "L5_ModDll" @($tItem.TopMod) } else { "" }
                Add-LogK "L5_TopItem" @($tItem.Name, $tItem.Total, $tItem.Fresh48, $tItem.Crash, $tItem.Hang, $tItem.Last.ToString("dd.MM.yyyy HH:mm"), $dllTailLoc)
                if ($tItem.Name -match '^(explorer|svchost|dwm|audiodg|SearchHost|ShellExperienceHost)\.exe$') {
                    if ($tItem.Fresh48 -ge 3) { $sysCrashFresh = $true }
                    if ($tItem.Total -ge 3)   { $sysCrash14 = $true }
                }
            }
        } else {
            Add-LogK "L5_Clean"
        }

        if ($aiTel) {
            $aiTel.AppCrashTotal14    = $sumApp
            $aiTel.AppCrashFresh48    = $freshCrash48
            $aiTel.AppCrashUniqueApps = $crashMap.Count
            $aiTel.SysCrashFresh      = $sysCrashFresh
            $aiTel.TopCrashApp        = if ($top3.Count -gt 0) { [string]$top3[0].Name } else { "" }
            $aiTel.TopCrashCount      = if ($top3.Count -gt 0) { [int]$top3[0].Total }   else { 0 }
            $aiTel.TopFaultDll        = if ($top3.Count -gt 0 -and $top3[0].TopMod -and -not $top3[0].TopMod.Equals($top3[0].Name, [System.StringComparison]::OrdinalIgnoreCase)) { [string]$top3[0].TopMod } else { "" }
            $aiTel.TopCrashList       = ($top3 | ForEach-Object { "$($_.Name)($($_.Total)x)" }) -join ", "
            $aiTel.FaultGpuDlls       = (@($gpuDllHits) -join ", ")
            $aiTel.FaultOverlayDlls   = (@($overlayDllHits) -join ", ")
            $aiTel.FaultAudioDlls     = (@($audioDllHits) -join ", ")
        }

        $appLevel = 0; $appStatusLoc = K "St_Clean"; $appActionLoc = K "C5_OkAct"
        if ($sumApp -gt 0 -and $top3.Count -gt 0) {
            $lead = $top3[0]
            $leadDtLoc = Format-ShortDateLoc $lead.Last
            if ($sysCrashFresh) {
                $appLevel = 2; $appStatusLoc = K "C5_FreshSt" @($freshCrash48); $appActionLoc = K "C5_FreshAct" @($sumApp, $lead.Name, $lead.Total, $leadDtLoc)
            } elseif ($freshCrash48 -ge 8) {
                $appLevel = 1; $appStatusLoc = K "C5_FreshSt" @($freshCrash48); $appActionLoc = K "C5_FreshAct" @($sumApp, $lead.Name, $lead.Total, $leadDtLoc)
            } elseif ($sysCrash14 -or $sumApp -ge 3 -or $freshCrash48 -gt 0) {
                $appLevel = 1; $appStatusLoc = K "C5_WarnSt" @($sumApp); $appActionLoc = K "C5_WarnAct" @($lead.Name, $lead.Total, $leadDtLoc)
            } else {
                $appLevel = 1; $appStatusLoc = K "C5_OldSt" @($sumApp); $appActionLoc = K "C5_OldAct" @($leadDtLoc, $lead.Name)
            }
        }

        $overlayGroups = [ordered]@{
            "RTSS/Afterburner"  = @("RTSS", "RTSSHooksLoader64", "MSIAfterburner")
            "Discord"           = @("Discord", "DiscordPTB", "DiscordCanary")
            "NVIDIA Overlay"    = @("NVIDIA Overlay", "NVIDIA Share", "nvsphelper64")
            "Steam Overlay"     = @("GameOverlayUI", "steamwebhelper")
            "Overwolf"          = @("Overwolf", "OverwolfBrowser")
            "OBS Studio"        = @("obs64", "obs32")
            "AMD Overlay"       = @("RadeonSoftware", "AMDRSServ", "amdow", "AMDRSSrcExt")
            "Intel Overlay"     = @("IntelGraphicsSoftware", "ArcControl", "IGCC")
            "Xbox Game Bar"     = @("GameBar")
            "Medal/SteelSeries" = @("Medal", "MedalEncoder", "SteelSeriesGGClient")
        }
        $activeOverlays = New-Object System.Collections.ArrayList
        try {
            $runNames = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
            Get-Process -ErrorAction SilentlyContinue | ForEach-Object { [void]$runNames.Add($_.ProcessName) }
            foreach ($ovKey in $overlayGroups.Keys) {
                foreach ($pName in $overlayGroups[$ovKey]) {
                    if ($runNames.Contains($pName)) { [void]$activeOverlays.Add($ovKey); break }
                }
            }
        } catch {}
        $ovListLoc = if ($activeOverlays.Count -gt 0) { ($activeOverlays -join ", ") } else { K "L5_OvNone" }
        if ($aiTel) {
            $aiTel.OverlayCount = $activeOverlays.Count
            $aiTel.OverlayList  = if ($activeOverlays.Count -gt 0) { ($activeOverlays -join ", ") } else { "" }
        }
        if ($activeOverlays.Count -ge 2) {
            Add-LogK "L5_OvWarn" @($activeOverlays.Count, $ovListLoc)
            Add-LogK "L5_OvNote"
            if ($appLevel -eq 0 -and $activeOverlays.Count -ge 3) {
                $appLevel = 1; $appStatusLoc = K "C5_OvSt" @($activeOverlays.Count); $appActionLoc = K "C5_OvAct" @($ovListLoc)
            }
        } else {
            Add-LogK "L5_OvOk" @($activeOverlays.Count, $ovListLoc)
        }

        $appDetLoc = K "C5_DetFmt" @((Format-EvCount $sumApp 1000), $freshCrash48, $activeOverlays.Count)
        $appCol = if ($appLevel -eq 2) { $ColRed } elseif ($appLevel -eq 1) { $ColYellow } else { $ColGreen }
        Set-Card 5 $appStatusLoc $appCol $appDetLoc $appActionLoc
        Add-Verdict (K "Comp_5") $appLevel $appDetLoc $appActionLoc
        Add-LogRaw ""
    } catch {
        Add-LogK "Log_Err" @($_.Exception.Message)
        Add-LogRaw ""
        Set-Card 5 (K "St_Err") $ColYellow (K "C5_ErrDet") (K "St_CheckLog")
    }

    # =========================================================================
    # 6. BATTERY, POWER PLAN, FAST STARTUP, SLEEP (S0/S3), BLOCKERS & UPTIME
    # =========================================================================
    Set-StepK "Step_6"
    $state.Progress = 54
    Set-Card 6 (K "St_Checking") $ColBlue "Battery, Power, S0/S3..." (K "St_Analyzing")
    try {
        Add-LogK "L6_Hdr"
        $os = Get-CimInstance Win32_OperatingSystem
        $up = (Get-Date) - $os.LastBootUpTime
        $upDays = [int][math]::Floor($up.TotalDays)
        $upLoc = K "L6_UptimeFmt" @($up.Days, $up.Hours, $up.Minutes)
        if ($aiTel) { $aiTel.UptimeDays = $upDays }

        $hibOn = Get-RegVal "HKLM:\SYSTEM\CurrentControlSet\Control\Power" "HibernateEnabled"
        $fastBootReg = Get-RegVal "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power" "HiberbootEnabled"
        $fastStartupActive = (($null -eq $hibOn -or [int]$hibOn -ne 0) -and ($null -ne $fastBootReg -and [int]$fastBootReg -eq 1))
        if ($aiTel) { $aiTel.ActivePlanName = $activePlanRaw; $aiTel.FastStartupOn = $fastStartupActive }
        $fsLoc = if ($fastStartupActive) { K "L6_FsOn" } else { K "L6_FsOff" }
        Add-LogK "L6_PlanLine" @($activePlanLoc, $fsLoc, $upLoc)

        $pwrLevel = 0; $pwrNotes = New-Object System.Collections.ArrayList
        if ($activePlanGuid -eq "a1841308-3541-4fab-bc81-f71556f20b4a") {
            $pwrLevel = 1; [void]$pwrNotes.Add((K "Plan_PowerSaver"))
            if ($aiTel) { $aiTel.PowerSaverOn = $true }
        }
        if ($upDays -ge 14) { if ($pwrLevel -lt 1) { $pwrLevel = 1 }; [void]$pwrNotes.Add((K "R_UptimeLong" @($upDays))) }

        $bat = Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue | Select-Object -First 1
        $batMainStLoc = K "C6_AcSt"; $batSumLoc = KJ " | " @($activePlanLoc, $upLoc)
        if ($bat) {
            $chg = $bat.EstimatedChargeRemaining
            $designCap = 0; $fullCap = 0; $cycles = $null; $batModel = ""
            $batTempDir = Join-Path $env:windir "Temp"
            if (-not (Test-Path -LiteralPath $batTempDir)) { $batTempDir = $env:TEMP }
            $batXmlPath = Join-Path $batTempDir ("pc_hm_bat_" + [guid]::NewGuid().ToString("N") + ".xml")
            try {
                $null = Run-ExternalProcess "$env:windir\System32\powercfg.exe" "/batteryreport /xml /output `"$batXmlPath`"" $null
                if (Test-Path -LiteralPath $batXmlPath) {
                    [xml]$bXml = Get-Content -LiteralPath $batXmlPath -Raw -Encoding UTF8
                    $bNodes = @($bXml.BatteryReport.Batteries.Battery)
                    foreach ($bNode in $bNodes) {
                        if ($bNode.DesignCapacity -match '\d+')     { $designCap += [int]$bNode.DesignCapacity }
                        if ($bNode.FullChargeCapacity -match '\d+') { $fullCap   += [int]$bNode.FullChargeCapacity }
                        if ($null -eq $cycles -and $bNode.CycleCount -match '^\d+$' -and [int]$bNode.CycleCount -gt 0) { $cycles = [int]$bNode.CycleCount }
                        if (-not $batModel -and $bNode.Id) { $batModel = "$($bNode.Manufacturer) $($bNode.Id)".Trim() }
                    }
                }
            } catch {} finally { if (Test-Path -LiteralPath $batXmlPath) { Remove-Item -LiteralPath $batXmlPath -Force -ErrorAction SilentlyContinue } }

            if ($designCap -le 0 -or $fullCap -le 0) {
                try {
                    $bStat = Get-CimInstance -Namespace root\wmi -ClassName BatteryStaticData -ErrorAction SilentlyContinue | Select-Object -First 1
                    $bFull = Get-CimInstance -Namespace root\wmi -ClassName BatteryFullChargedCapacity -ErrorAction SilentlyContinue | Select-Object -First 1
                    $bCyc  = Get-CimInstance -Namespace root\wmi -ClassName BatteryCycleCount -ErrorAction SilentlyContinue | Select-Object -First 1
                    if ($bStat.DesignedCapacity -gt 0)    { $designCap = [int]$bStat.DesignedCapacity }
                    if ($bFull.FullChargedCapacity -gt 0) { $fullCap   = [int]$bFull.FullChargedCapacity }
                    if ($null -eq $cycles -and $bCyc -and $bCyc.CycleCount -gt 0) { $cycles = [int]$bCyc.CycleCount }
                } catch {}
            }
            $cycLoc = if ($null -ne $cycles) { K "L6_Cycles" @($cycles) } else { K "L6_NoCycles" }
            if ($designCap -gt 0 -and $fullCap -gt 0) {
                $health = [math]::Min(100, [math]::Round(($fullCap / $designCap) * 100, 1))
                $wear = [math]::Round(100 - $health, 1)
                if ($aiTel) { $aiTel.BatteryHealthPct = $health; $aiTel.BatteryCycles = if ($null -ne $cycles) { [int]$cycles } else { -1 } }
                Add-LogK "L6_BatLine" @($batModel, $chg, $fullCap, $designCap, $health, $wear, $cycLoc)
                $batMainStLoc = K "C6_BatSt" @($health)
                $batSumLoc    = K "C6_BatDet" @($wear, $upLoc)
                if ($health -lt 55) { $pwrLevel = 2; [void]$pwrNotes.Add((K "R_BatHeavy" @($wear))) }
                elseif ($health -lt 78 -or ($null -ne $cycles -and $cycles -ge 500)) { if ($pwrLevel -lt 1) { $pwrLevel = 1 }; [void]$pwrNotes.Add((K "R_BatMod" @($wear))) }
            } else {
                Add-LogK "L6_BatNoCap" @($chg)
                $batMainStLoc = K "C6_ChgSt" @($chg); $batSumLoc = K "C6_UpDet" @($upLoc)
            }
        }

        try {
            $pAvail = (Run-ExternalProcess "$env:windir\System32\powercfg.exe" "/a" $oemEnc).StdOut
            $sleepLoc = if ($pAvail -match 'S0 Low Power Idle|S0\s*\(|низким энергопотреблением S0') { K "L6_SleepS0" }
                        elseif ($pAvail -match '\bS3\b') { K "L6_SleepS3" }
                        else { K "St_NA" }

            $pReqOut = (Run-ExternalProcess "$env:windir\System32\powercfg.exe" "/requests" $oemEnc).StdOut
            $activeBlockers = New-Object System.Collections.ArrayList
            $curCat = ""
            foreach ($rLine in ($pReqOut -split "\r?\n")) {
                $tr = $rLine.Trim()
                if (-not $tr) { continue }
                if ($tr -match '^([A-Z]+):$') { $curCat = $Matches[1]; continue }
                if ($tr -match '^(None\.|Нет\.)$') { continue }
                if ($curCat -and $tr -match '^\[') { [void]$activeBlockers.Add("$curCat`: $tr") }
            }
            $blkLoc = if ($activeBlockers.Count -gt 0) { K "L6_BlkSome" @($activeBlockers.Count, (($activeBlockers | Select-Object -First 3) -join "; ")) } else { K "L6_BlkNone" }
            Add-LogK "L6_SleepLine" @($sleepLoc, $blkLoc)
        } catch {}

        $pwrActionLoc = if ($pwrLevel -eq 2) { K "C6_BatRep" } elseif ($pwrLevel -eq 1) { KJ ", " $pwrNotes.ToArray() } else { K "St_NoReplace" }
        $pwrCol = if ($pwrLevel -eq 2) { $ColRed } elseif ($pwrLevel -eq 1) { $ColYellow } else { $ColGreen }
        Set-Card 6 $batMainStLoc $pwrCol $batSumLoc $pwrActionLoc
        Add-Verdict (K "Comp_6") $pwrLevel $batSumLoc $pwrActionLoc
        Add-LogRaw ""
    } catch {
        Add-LogK "Log_Err" @($_.Exception.Message)
        Add-LogRaw ""
        Set-Card 6 (K "St_Err") $ColYellow (K "C6_ErrDet") (K "St_CheckLog")
    }

    # =========================================================================
    # 7. BIOS, RTC/CMOS (TIMEZONE & LAPTOP AWARE), BSOD BUGCHECK & MINIDUMP
    # =========================================================================
    Set-StepK "Step_7"
    $state.Progress = 62
    Set-Card 7 (K "St_Checking") $ColBlue "BIOS, RTC, BSOD, Minidump..." (K "St_Analyzing")
    try {
        Add-LogK "L7_Hdr"
        $mb   = Get-CimInstance Win32_BaseBoard | Select-Object -First 1
        $bios = Get-CimInstance Win32_BIOS | Select-Object -First 1
        $bDate = if ($bios.ReleaseDate) { $bios.ReleaseDate.ToString("dd.MM.yyyy") } else { "—" }
        Add-LogK "L7_Board" @($mb.Manufacturer, $mb.Product, $bios.SMBIOSBIOSVersion, $bDate)

        $tpmLoc = K "St_Off"; $sbLoc = "Legacy"; $virtLoc = K "St_Off"; $rebarLoc = K "St_Off"
        $tpmOnFlag = $false; $sbOnFlag = $false; $rebarOnFlag = $false
        try {
            $tpm = Get-CimInstance -Namespace root\cimv2\Security\MicrosoftTpm -ClassName Win32_Tpm -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($tpm -and $tpm.IsEnabled_InitialValue) {
                $tpmVer = (("$($tpm.SpecVersion)") -split ',')[0].Trim()
                $tpmLoc = K "St_OnVal" @($tpmVer); $tpmOnFlag = $true
            }
        } catch {}
        try {
            $sbVal = Confirm-SecureBootUEFI -ErrorAction Stop
            $sbLoc = if ($sbVal) { $sbOnFlag = $true; K "St_On" } else { K "St_Off" }
        } catch {}
        try { if (($cpuObjForBios -and $cpuObjForBios.VirtualizationFirmwareEnabled) -or ($csInfo -and $csInfo.HypervisorPresent)) { $virtLoc = K "St_On" } } catch {}
        try {
            $maxBar = [uint64]0
            foreach ($gId in $gpuPnpIds) {
                if ($gId -notlike 'PCI\*') { continue }
                $esc = $gId.Replace('\', '\\')
                @(Get-CimInstance -Query "ASSOCIATORS OF {Win32_PnPEntity.DeviceID='$esc'} WHERE ResultClass=Win32_DeviceMemoryAddress" -ErrorAction SilentlyContinue) | ForEach-Object {
                    $stA = [uint64]$_.StartingAddress; $enA = [uint64]$_.EndingAddress
                    if ($enA -ge $stA) { $sz = ($enA - $stA) + [uint64]1; if ($sz -gt $maxBar) { $maxBar = $sz } }
                }
            }
            if ($maxBar -ge [uint64]536870912) { $rebarLoc = K "L7_RebarOn" @([math]::Round($maxBar / 1GB, 1)); $rebarOnFlag = $true }
            elseif ($maxBar -gt 0) { $rebarLoc = K "St_Off" }
            elseif ($nvSmiExePath) {
                $barOut = (Run-ExternalProcess $nvSmiExePath "-q -d MEMORY" ([System.Text.Encoding]::ASCII)).StdOut
                if ($barOut -match 'BAR1 Memory Usage[\s\S]*?Total\s*:\s*(\d+)\s*MiB') {
                    if ([int]$Matches[1] -ge 512) { $rebarLoc = K "L7_RebarOnMb" @($Matches[1]); $rebarOnFlag = $true } else { $rebarLoc = K "St_Off" }
                }
            }
        } catch {}
        $biosLineLoc = K "L7_TechFmt" @($tpmLoc, $sbLoc, $rebarLoc, $virtLoc)
        if ($aiTel) { $aiTel.TpmOn = $tpmOnFlag; $aiTel.SecureBootOn = $sbOnFlag; $aiTel.RebarOn = $rebarOnFlag }
        Add-LogK "L7_Tech" @($biosLineLoc)

        $biosYear = if ($bios -and $bios.ReleaseDate) { [int]$bios.ReleaseDate.Year } else { 0 }
        $cmosSuspect = $false; $cmosWarn = $false; $cmosTzConflict = $false
        $cmosNoteLoc = K "L7_RtcOk"
        $cmosResetLastDt = $null; $cmosDriftLastDt = $null; $cmosTzLastDt = $null; $timeSvcErrs = 0; $timeSvcLastDt = $null
        try {
            $kgEvs = @(Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-Kernel-General'; Id=1; StartTime=$since14} -MaxEvents 300 -ErrorAction SilentlyContinue)
            $nowYear = (Get-Date).Year
            foreach ($ke in $kgEvs) {
                if ($ke.Properties -and $ke.Properties.Count -ge 2) {
                    $newT = $ke.Properties[0].Value
                    $oldT = $ke.Properties[1].Value
                    $reasonCode = if ($ke.Properties.Count -ge 3) { try { [int]$ke.Properties[2].Value } catch { -1 } } else { -1 }
                    if (($newT -is [DateTime]) -and ($oldT -is [DateTime])) {
                        $deltaH = ($newT - $oldT).TotalHours
                        $absMin = [math]::Abs(($newT - $oldT).TotalMinutes)
                        $rem30  = $absMin % 30.0
                        $isTzMultiple = ($absMin -ge 27.0 -and $absMin -le 1500.0 -and ($rem30 -le 3.0 -or (30.0 - $rem30) -le 3.0))
                        $isEpochOrBiosReset = ($oldT.Year -le 2010 -and $newT.Year -eq $nowYear) -or
                                              ($biosYear -gt 0 -and $biosYear -le ($nowYear - 2) -and $oldT.Year -le ($biosYear + 1) -and $newT.Year -eq $nowYear)

                        if ($isEpochOrBiosReset) {
                            $cmosSuspect = $true
                            if ($null -eq $cmosResetLastDt -or $ke.TimeCreated -gt $cmosResetLastDt) {
                                $cmosResetLastDt = $ke.TimeCreated
                                $rtcHintLoc = if ($isLaptop) { K "L7_RtcHintLap" } else { K "L7_RtcHintPc" }
                                $cmosNoteLoc = K "L7_RtcReset" @($oldT.Year, $ke.TimeCreated.ToString('dd.MM.yyyy HH:mm'), $rtcHintLoc)
                            }
                        } elseif ($isTzMultiple) {
                            $cmosTzConflict = $true
                            if (-not $cmosSuspect -and -not $cmosWarn -and ($null -eq $cmosTzLastDt -or $ke.TimeCreated -gt $cmosTzLastDt)) {
                                $cmosTzLastDt = $ke.TimeCreated
                                $signTz = if ($deltaH -ge 0) { "+" } else { "" }
                                $cmosNoteLoc = K "L7_RtcTz" @($signTz, [math]::Round($deltaH, 1), $ke.TimeCreated.ToString('dd.MM.yyyy HH:mm'))
                            }
                        } elseif (($reasonCode -notin @(1, 2) -and [math]::Abs($deltaH) -ge 2.0) -or $deltaH -le -0.5) {
                            $cmosWarn = $true
                            if ($null -eq $cmosDriftLastDt -or $ke.TimeCreated -gt $cmosDriftLastDt) {
                                $cmosDriftLastDt = $ke.TimeCreated
                                if (-not $cmosSuspect) { $cmosNoteLoc = K "L7_RtcDrift" @([math]::Round($deltaH, 1), $ke.TimeCreated.ToString('dd.MM.yyyy HH:mm')) }
                            }
                        }
                    }
                }
            }
        } catch {}
        try {
            $tsEvs = @(Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-Time-Service'; Level=@(2, 3); StartTime=$since14} -MaxEvents 100 -ErrorAction SilentlyContinue)
            $timeSvcErrs = $tsEvs.Count
            $timeSvcLastDt = Get-LatestEventTime $tsEvs
        } catch {}
        if ($aiTel) { $aiTel.CmosDead = $cmosSuspect; $aiTel.CmosWarn = $cmosWarn; $aiTel.CmosTzConflict = $cmosTzConflict; $aiTel.TimeSvcErrs = $timeSvcErrs }
        $tsDisp = Format-EvCount $timeSvcErrs 100
        $tsTailLoc = if ($timeSvcLastDt) { K "L2_LatestTail" @($timeSvcLastDt.ToString('dd.MM.yyyy HH:mm')) } else { "" }
        Add-LogK "L7_RtcLine" @($cmosNoteLoc, $tsDisp, $tsTailLoc)
        if ($cmosSuspect) {
            if ($isLaptop) { Add-LogK "L7_RtcCritLap" } else { Add-LogK "L7_RtcCritPc" }
        }

        $bsodRaw = New-Object System.Collections.ArrayList
        foreach ($bProv in @('Microsoft-Windows-WER-SystemErrorReporting', 'BugCheck')) {
            try {
                @(Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName=$bProv; Id=1001; StartTime=$since14} -MaxEvents 50 -ErrorAction SilentlyContinue) | ForEach-Object {
                    if ($_.Message -match '(0x[0-9a-fA-F]{1,8})') {
                        $normHex = "0x" + ($Matches[1].Substring(2).ToLower().PadLeft(8, '0'))
                        [void]$bsodRaw.Add([PSCustomObject]@{ TimeCreated = $_.TimeCreated; Hex = $normHex; RawHex = $Matches[1] })
                    }
                }
            } catch {}
        }
        $bsodList = New-Object System.Collections.ArrayList
        foreach ($cand in ($bsodRaw | Sort-Object TimeCreated -Descending)) {
            $isDup = $false
            foreach ($kept in $bsodList) {
                if ($kept.Hex -eq $cand.Hex -and [math]::Abs(($kept.TimeCreated - $cand.TimeCreated).TotalSeconds) -le 120) { $isDup = $true; break }
            }
            if (-not $isDup) { [void]$bsodList.Add($cand) }
        }

        $kpList = @()
        try { $kpList = @(Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-Kernel-Power'; Id=41; StartTime=$since14} -MaxEvents 50 -ErrorAction SilentlyContinue) } catch {}

        # Парсинг XML Kernel-Power 41 по именам полей: BugcheckCode, PowerButtonTimestamp, ConnectedStandbyInProgress
        $kpBsodLinked = 0
        $kpPowerLossList = New-Object System.Collections.ArrayList
        $kpButtonResetList = New-Object System.Collections.ArrayList
        $kpButtonResetS0 = 0

        foreach ($kpEv in $kpList) {
            $bcVal = [uint64]0; $pbTs = [uint64]0; $csS0 = $false
            try {
                [xml]$kXml = $kpEv.ToXml()
                foreach ($dn in $kXml.Event.EventData.Data) {
                    $nm = [string]$dn.Name; $tx = ("$($dn.'#text')").Trim()
                    if ($nm -eq 'BugcheckCode') {
                        if ($tx -match '^0x([0-9a-fA-F]+)$') { $bcVal = [Convert]::ToUInt64($Matches[1], 16) }
                        elseif ($tx -match '^\d+$') { $bcVal = [uint64]$tx }
                    } elseif ($nm -eq 'PowerButtonTimestamp') {
                        if ($tx -match '^\d+$') { $pbTs = [uint64]$tx }
                    } elseif ($nm -eq 'ConnectedStandbyInProgress') {
                        if ($tx -match '^(true|1)$') { $csS0 = $true }
                    }
                }
            } catch {}

            if ($bcVal -ne 0) {
                $kpBsodLinked++
                $kpHex = ("0x{0:x8}" -f ($bcVal -band 0xFFFFFFFF))
                $alreadyInBsod = $false
                foreach ($kept in $bsodList) {
                    if ($kept.Hex -eq $kpHex -and [math]::Abs(($kept.TimeCreated - $kpEv.TimeCreated).TotalSeconds) -le 120) { $alreadyInBsod = $true; break }
                }
                if (-not $alreadyInBsod) {
                    [void]$bsodList.Add([PSCustomObject]@{ TimeCreated = $kpEv.TimeCreated; Hex = $kpHex; RawHex = $kpHex })
                }
            } elseif ($pbTs -gt 0) {
                [void]$kpButtonResetList.Add($kpEv)
                if ($csS0) { $kpButtonResetS0++ }
            } else {
                [void]$kpPowerLossList.Add($kpEv)
            }
        }
        $bsodList = New-Object System.Collections.ArrayList (, @($bsodList | Sort-Object TimeCreated -Descending))

        $minidumps = @(Get-ChildItem "$env:windir\Minidump\*.dmp" -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge $since14 })
        $lkrAllDumps = @()
        try {
            if (Test-Path "$env:windir\LiveKernelReports") {
                $lkrAllDumps = @(Get-ChildItem -LiteralPath "$env:windir\LiveKernelReports" -Filter '*.dmp' -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge $since14 })
            }
        } catch {}

        $bsodFresh48    = @($bsodList | Where-Object { $_.TimeCreated -ge $since48h }).Count
        $bsodLastDt     = Get-LatestEventTime $bsodList
        $kpPwrFresh48   = @($kpPowerLossList | Where-Object { $_.TimeCreated -ge $since48h }).Count
        $kpPwrLastDt    = Get-LatestEventTime $kpPowerLossList
        $kpBtnLastDt    = Get-LatestEventTime $kpButtonResetList

        $bsodTailLoc = if ($bsodLastDt)  { K "L2_LatestTail" @($bsodLastDt.ToString('dd.MM.yyyy HH:mm')) } else { "" }
        $kpTailLoc   = if ($kpPwrLastDt) { K "L2_LatestTail" @($kpPwrLastDt.ToString('dd.MM.yyyy HH:mm')) } else { "" }
        Add-LogK "L7_BsodSum" @($bsodList.Count, $bsodTailLoc, $kpPowerLossList.Count, $kpTailLoc, $kpButtonResetList.Count, $minidumps.Count)
        if ($kpList.Count -gt 0) {
            $s0TagLoc = if ($kpButtonResetS0 -gt 0) { K "L7_Kp41S0Tag" @($kpButtonResetS0) } else { "" }
            Add-LogK "L7_Kp41Split" @($kpList.Count, $kpBsodLinked, $kpButtonResetList.Count, $s0TagLoc, $kpPowerLossList.Count)
        }
        if ($minidumps.Count -gt 0 -and ([System.Management.Automation.PSTypeName]'MinidumpHelper').Type) {
            $minidumps | Sort-Object LastWriteTime -Descending | Select-Object -First 3 | ForEach-Object {
                $mdRes = [MinidumpHelper]::Inspect($_.FullName)
                $mdBcLoc  = if ($mdRes.BugCheckHex) { $mdRes.BugCheckHex } else { K "St_NA" }
                $mdParLoc = if ($mdRes.BugCheckParams) { K "L7_MdParams" @($mdRes.BugCheckParams) } else { "" }
                $mdDrvLoc = if ($mdRes.SuspectDrivers) {
                    if ($mdRes.IsHeuristic) { K "L7_MdHeur" @($mdRes.SuspectDrivers) } else { $mdRes.SuspectDrivers }
                } else { K "L7_MdUnknown" }
                Add-LogK "L7_MdLine" @($_.Name, $_.LastWriteTime.ToString("dd.MM.yyyy HH:mm"), $mdBcLoc, $mdDrvLoc, $mdParLoc)
            }
        }
        $lkrSubStr = ""
        if ($lkrAllDumps.Count -gt 0) {
            $lkrSubStr = (($lkrAllDumps | Group-Object { $_.Directory.Name } | Sort-Object Count -Descending | ForEach-Object { "$($_.Name)($($_.Count))" }) -join ", ")
            $lkrLastDt = ($lkrAllDumps | Sort-Object LastWriteTime -Descending | Select-Object -First 1).LastWriteTime
            Add-LogK "L7_LiveKr" @($lkrAllDumps.Count, $lkrSubStr, $lkrLastDt.ToString("dd.MM.yyyy HH:mm"))
        } else {
            Add-LogK "L7_LiveKrOk"
        }

        $lastBugHex = ""
        if ($bsodList.Count -gt 0) {
            $bsodList | Select-Object -First 4 | ForEach-Object {
                $humanLoc = Translate-BugCheckLoc $_.Hex
                if (-not $lastBugHex) { $lastBugHex = $_.Hex }
                Add-LogK "L7_BsodRow" @($_.TimeCreated.ToString("dd.MM.yyyy HH:mm"), $_.Hex, $humanLoc)
            }
        }
        if ($aiTel) {
            $aiTel.BsodCount14       = $bsodList.Count; $aiTel.BsodFresh48 = $bsodFresh48; $aiTel.LastBsodHex = $lastBugHex
            $aiTel.Kp41Count14       = $kpPowerLossList.Count; $aiTel.Kp41Fresh48 = $kpPwrFresh48
            $aiTel.Kp41PowerLoss14   = $kpPowerLossList.Count; $aiTel.Kp41PowerLoss48 = $kpPwrFresh48
            $aiTel.Kp41ButtonReset14 = $kpButtonResetList.Count; $aiTel.Kp41ButtonResetS0 = $kpButtonResetS0
            $aiTel.LiveKernelTotal14 = $lkrAllDumps.Count; $aiTel.LiveKernelSummary = $lkrSubStr
        }

        $mbLevel = 0; $mbStatusLoc = K "St_Stable"; $mbActionLoc = K "C7_OkAct"
        if ($bsodFresh48 -gt 0 -or $bsodList.Count -ge 2) {
            $mbLevel = 2; $mbStatusLoc = "BSOD: $($bsodList.Count)"
            $mbActionLoc = K "C7_BsodCritAct" @($lastBugHex, (Format-ShortDateLoc $bsodLastDt))
        } elseif ($cmosSuspect) {
            $mbLevel = 2
            $mbStatusLoc = if ($isLaptop) { K "C7_RtcLapSt" } else { K "C7_RtcPcSt" }
            $mbActionLoc = if ($isLaptop) { K "C7_RtcLapAct" @((Format-ShortDateLoc $cmosResetLastDt)) } else { K "C7_RtcPcAct" @((Format-ShortDateLoc $cmosResetLastDt)) }
        } elseif ($kpPwrFresh48 -ge 2 -or $kpPowerLossList.Count -ge 3) {
            $mbLevel = 2; $mbStatusLoc = "KP41: $($kpPowerLossList.Count)"
            $mbActionLoc = K "C7_KpCritAct" @((Format-ShortDateLoc $kpPwrLastDt))
        } elseif ($bsodList.Count -eq 1) {
            $mbLevel = 1; $mbStatusLoc = K "C7_Bsod1St"
            $mbActionLoc = K "C7_Bsod1Act" @($lastBugHex, (Format-ShortDateLoc $bsodLastDt))
        } elseif ($kpPowerLossList.Count -gt 0) {
            $mbLevel = 1; $mbStatusLoc = K "C7_Kp1St" @($kpPowerLossList.Count)
            $mbActionLoc = K "C7_Kp1Act" @((Format-ShortDateLoc $kpPwrLastDt))
        } elseif ($kpButtonResetList.Count -ge 3) {
            $mbLevel = 1; $mbStatusLoc = K "C7_KpBtnSt" @($kpButtonResetList.Count)
            $s0Bit = if ($kpButtonResetS0 -gt 0) { K "C7_KpBtnS0Bit" } else { "" }
            $mbActionLoc = K "C7_KpBtnAct" @($kpButtonResetList.Count, $s0Bit)
        } elseif ($lkrAllDumps.Count -gt 0) {
            $mbLevel = 1; $mbStatusLoc = K "C7_LiveKrSt" @($lkrAllDumps.Count)
            $mbActionLoc = K "C7_LiveKrAct" @($lkrSubStr)
        } elseif ($cmosWarn) {
            $mbLevel = 1; $mbStatusLoc = K "C7_DriftSt"
            $mbActionLoc = if ($isLaptop) { K "C7_DriftLapAct" @((Format-ShortDateLoc $cmosDriftLastDt)) } else { K "C7_DriftPcAct" @((Format-ShortDateLoc $cmosDriftLastDt)) }
        } elseif ($cmosTzConflict) {
            $mbActionLoc = K "C7_TzAct"
        }

        $mbCol = if ($mbLevel -eq 2) { $ColRed } elseif ($mbLevel -eq 1) { $ColYellow } else { $ColGreen }
        Set-Card 7 $mbStatusLoc $mbCol $biosLineLoc $mbActionLoc
        Add-Verdict (K "Comp_7") $mbLevel $biosLineLoc $mbActionLoc
        Add-LogRaw ""
    } catch {
        Add-LogK "Log_Err" @($_.Exception.Message)
        Add-LogRaw ""
        Set-Card 7 (K "St_Err") $ColYellow (K "C7_ErrDet") (K "St_CheckLog")
    }

    # =========================================================================
    # 8. EXTENDED NETWORK AUDIT (LINK, MTU, DISCARDS, EEE, PROXY, VPN, DNS) & PnP
    # =========================================================================
    Set-StepK "Step_8"
    $state.Progress = 69
    Set-Card 8 (K "St_Checking") $ColBlue "Link, MTU, DNS, Proxy, PnP..." (K "St_Analyzing")
    try {
        Add-LogK "L8_Hdr"
        $badDev = @(Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object { $_.Status -in @('Error','Degraded') })
        if ($aiTel) { $aiTel.PnpBadCount = $badDev.Count }
        if ($badDev.Count -gt 0) {
            Add-LogK "L8_PnpBad" @($badDev.Count)
            $badDev | ForEach-Object { Add-LogK "L8_PnpItem" @($_.FriendlyName, $_.Status) }
        } else { Add-LogK "L8_PnpOk" }

        $netWarn = $false; $netWarnLoc = $null; $linkShortLoc = K "C8_NoNet"; $linkShortRaw = "Offline"; $activeDnsIp = $null
        $adapters = @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object {
            $_.Status -eq 'Up' -and -not $_.Virtual -and
            $_.InterfaceDescription -notmatch 'Virtual|TAP|Wintun|ZeroTier|Radmin|Hyper-V|Bluetooth|Loopback|VPN|WireGuard|Clash|Mihomo'
        })
        foreach ($ad in $adapters) {
            $isWifi = ($ad.PhysicalMediaType -match '802\.11|Wireless' -or $ad.Name -match 'Wi-Fi|Беспроводн')
            $bps = if ($null -ne $ad.Speed) { [int64]$ad.Speed } else { [int64]0 }
            $dup = if ($isWifi) { "" } elseif ($ad.FullDuplex -eq $true) { " (Full-Duplex)" } elseif ($ad.FullDuplex -eq $false) { " (Half-Duplex!)" } else { "" }
            Add-LogK "L8_NetLine" @([string]$ad.Name, $(if($isWifi){"Wi-Fi"}else{"Ethernet"}), [string]$ad.LinkSpeed, $dup, [string]$ad.InterfaceDescription)
            $linkShortLoc = "$($ad.LinkSpeed)"; $linkShortRaw = "$($ad.LinkSpeed)"
            if (-not $isWifi -and $bps -gt 0 -and $bps -le 100000000) {
                Add-LogK "L8_Cap100"
                $netWarn = $true; $netWarnLoc = K "C8_Cap100" @($ad.LinkSpeed)
                if ($aiTel) { $aiTel.NetLinkCapped100 = $true }
            }

            try {
                $stNet = Get-NetAdapterStatistics -Name $ad.Name -ErrorAction SilentlyContinue
                $ipIf  = Get-NetIPInterface -InterfaceIndex $ad.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue | Select-Object -First 1
                $mtuLoc = if ($ipIf -and $ipIf.NlMtu -gt 0) { $ipIf.NlMtu } else { K "St_NA" }

                $eeeLoc = K "St_NA"
                $advProps = @(Get-NetAdapterAdvancedProperty -Name $ad.Name -ErrorAction SilentlyContinue | Where-Object {
                    $_.RegistryKeyword -match '(?<![A-Za-z])EEE(?![A-Za-z])|EEELink|EnergyEfficient|Green|PowerSav|SelectiveSuspend|ULP|MIMO|SMPS' -or
                    $_.DisplayName -match '(?<![A-Za-z])EEE(?![A-Za-z])|Energy-Efficient|EnergyEfficient|Green|Энергосбережен|Power Saving|MIMO|SMPS'
                })
                if ($advProps.Count -gt 0) {
                    $eeeLoc = (($advProps | Select-Object -First 2 | ForEach-Object { "$($_.DisplayName)=$($_.DisplayValue)" }) -join "; ")
                }

                $pmOffLoc = ""; $pmTurnOffEnabled = $false
                try {
                    $pmObj = Get-NetAdapterPowerManagement -Name $ad.Name -ErrorAction SilentlyContinue
                    if ($pmObj -and $null -ne $pmObj.AllowComputerToTurnOffDevice) {
                        $pmStr = [string]$pmObj.AllowComputerToTurnOffDevice
                        $pmOffLoc = K "L8_PmOff" @($pmStr)
                        if ($pmStr -eq 'Enabled') { $pmTurnOffEnabled = $true }
                    }
                } catch {}

                if ($stNet) {
                    $rxDisc = [int64]$stNet.ReceivedDiscardedPackets
                    $txDisc = [int64]$stNet.OutboundDiscardedPackets
                    $rxErr  = [int64]$stNet.ReceivedPacketErrors
                    $txErr  = [int64]$stNet.OutboundPacketErrors
                    $pktFlagLoc = ""
                    if (($rxErr + $txErr) -ge 50 -or (-not $isWifi -and ($rxDisc + $txDisc) -ge 500)) {
                        $pktFlagLoc = K "L8_PktWarnFlag"
                        $netWarn = $true
                        if ($null -eq $netWarnLoc) { $netWarnLoc = K "C8_PktErr" @(($rxDisc + $txDisc), ($rxErr + $txErr)) }
                        if ($aiTel) { $aiTel.NetDiscardHigh = $true }
                    }
                    Add-LogK "L8_PktLine" @($mtuLoc, $rxDisc, $txDisc, $rxErr, $txErr, $pktFlagLoc)
                } else {
                    Add-LogK "L8_MtuOnly" @($mtuLoc)
                }
                Add-LogK "L8_EeeLine" @($eeeLoc, $pmOffLoc)

                if ($isWifi -and $bps -gt 0) {
                    $wifiMbps = [math]::Round($bps / 1000000.0, 1)
                    $mimoSmpsOn = $false
                    foreach ($ap in $advProps) {
                        if (("$($ap.RegistryKeyword) $($ap.DisplayName)") -match 'MIMO|SMPS') {
                            if ("$($ap.DisplayValue)" -notmatch '(?i)(No\s*SMPS|Без\s*SMPS|Disabled|Откл)') { $mimoSmpsOn = $true }
                        }
                    }
                    $wifiPwrSaveActive = ($mimoSmpsOn -or $pmTurnOffEnabled)
                    $isHighCapWifi = ("$($ad.InterfaceDescription)" -match '(?i)160\s*MHz|\bAX\d*|\bBE\d*|Wi-Fi\s*[67]|802\.11(ac|ax|be)|\b(9560|9260|1550|1650|1675|1690|AX200|AX201|AX210|AX211|BE200|MT792|RZ6\d{2}|RTL8852)\b')
                    if ($wifiPwrSaveActive -and (($isHighCapWifi -and $wifiMbps -le 434.0) -or ($wifiMbps -le 150.0))) {
                        Add-LogK "L8_WifiPwrWarn" @($wifiMbps)
                        $netWarn = $true
                        if ($null -eq $netWarnLoc) { $netWarnLoc = K "C8_WifiPwr" @([string]$ad.LinkSpeed) }
                        if ($aiTel) {
                            $aiTel.NetWifiPowerThrottled = $true
                            $aiTel.NetWifiSpeedMbps      = [double]$wifiMbps
                        }
                    }
                }
            } catch {}

            if (-not $activeDnsIp) {
                $dnsObj = Get-DnsClientServerAddress -InterfaceIndex $ad.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue
                if ($dnsObj -and $dnsObj.ServerAddresses.Count -gt 0) { $activeDnsIp = $dnsObj.ServerAddresses[0] }
            }
        }

        try {
            $pxEnable = Get-RegVal "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings" "ProxyEnable"
            $pxServer = [string](Get-RegVal "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings" "ProxyServer")
            $pxPac    = [string](Get-RegVal "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings" "AutoConfigURL")
            $pxLoc = if ([int]$pxEnable -eq 1 -and $pxServer) { K "L8_ProxyOn" @($pxServer) } elseif ($pxPac) { "PAC ($pxPac)" } else { K "St_Off" }

            $virtAdapters = @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object {
                $_.Virtual -or $_.InterfaceDescription -match 'TAP|TUN|Wintun|WireGuard|ZeroTier|Radmin|OpenVPN|Clash|Mihomo|VPN|Tailscale|Amnezia|Hyper-V'
            })
            $virtLoc = if ($virtAdapters.Count -gt 0) {
                K "L8_VirtCnt" @($virtAdapters.Count, (($virtAdapters | Select-Object -First 4 | ForEach-Object { "$($_.Name)[$($_.Status)]" }) -join ", "))
            } else { K "St_None" }
            Add-LogK "L8_ProxyVirt" @($pxLoc, $virtLoc)
        } catch {}

        if (-not $activeDnsIp) {
            $anyDns = Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.ServerAddresses.Count -gt 0 } | Select-Object -First 1
            if ($anyDns) { $activeDnsIp = $anyDns.ServerAddresses[0] }
        }

        $dnsMs = $null
        if ($activeDnsIp) {
            try {
                $swDns = [System.Diagnostics.Stopwatch]::StartNew()
                $null = Resolve-DnsName -Name "cloudflare.com" -Server $activeDnsIp -Type A -DnsOnly -QuickTimeout -ErrorAction Stop
                $swDns.Stop()
                $dnsMs = [int][math]::Round($swDns.Elapsed.TotalMilliseconds, 0)
                Add-LogK "L8_DnsOk" @($activeDnsIp, $dnsMs)
                if ($aiTel) { $aiTel.DnsMs = $dnsMs }
                if ($dnsMs -ge 150) { $netWarn = $true; if ($null -eq $netWarnLoc) { $netWarnLoc = K "C8_SlowDns" @($dnsMs) } }
            } catch {
                try {
                    $swDns2 = [System.Diagnostics.Stopwatch]::StartNew()
                    $null = Resolve-DnsName -Name "cloudflare.com" -Type A -DnsOnly -QuickTimeout -ErrorAction Stop
                    $swDns2.Stop()
                    $dnsMs = [int][math]::Round($swDns2.Elapsed.TotalMilliseconds, 0)
                    Add-LogK "L8_DnsSys" @($dnsMs)
                    if ($aiTel) { $aiTel.DnsMs = $dnsMs }
                } catch { Add-LogK "L8_DnsFail" @($activeDnsIp) }
            }
        }

        # TCP Window Auto-Tuning check (warn strictly on Disabled)
        try {
            $tcpSet = Get-NetTCPSetting -SettingName Internet -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($tcpSet -and "$($tcpSet.AutoTuningLevelLocal)" -eq 'Disabled') {
                Add-LogK "L8_TcpAutoBad"
                $netWarn = $true
                if ($null -eq $netWarnLoc) { $netWarnLoc = K "C8_TcpAutoBad" }
                if ($aiTel) { $aiTel.NetTcpAutoTuneDisabled = $true }
            }
        } catch {}

        # Native C# Ping: DefaultGateway + 1.1.1.1 (7 packets each, Min/Avg/Max/Jitter/Loss)
        $gwIp = $null
        try {
            $physIfIndices = @($adapters | ForEach-Object { $_.ifIndex })
            $allDefRoutes = @(Get-NetRoute -DestinationPrefix "0.0.0.0/0" -AddressFamily IPv4 -ErrorAction SilentlyContinue |
                              Where-Object { $_.NextHop -and $_.NextHop -ne "0.0.0.0" })
            $defRoute = $null
            if ($physIfIndices.Count -gt 0) {
                $defRoute = $allDefRoutes | Where-Object { $_.InterfaceIndex -in $physIfIndices } |
                            Sort-Object RouteMetric, InterfaceMetric | Select-Object -First 1
            }
            if (-not $defRoute) {
                $defRoute = $allDefRoutes | Sort-Object RouteMetric, InterfaceMetric | Select-Object -First 1
            }
            if ($defRoute) { $gwIp = [string]$defRoute.NextHop }
        } catch {}

        $pingMs = $null; $lossPct = 0; $jitterMs = 0.0
        $gwPingMs = $null; $gwLossPct = 0; $gwJitterMs = 0.0
        if (([System.Management.Automation.PSTypeName]'NetPingHelper').Type) {
            if ($gwIp) {
                $gwRes = [NetPingHelper]::Measure($gwIp, 20, 400)
                if ($gwRes.Reachable) {
                    $gwPingMs   = [int][math]::Round($gwRes.AvgMs, 0)
                    $gwLossPct  = $gwRes.LossPct
                    $gwJitterMs = $gwRes.JitterMs
                    Add-LogK "L8_PingGw" @($gwIp, $gwRes.MinMs, $gwRes.AvgMs, $gwRes.MaxMs, $gwRes.JitterMs, $gwRes.LossPct, $gwRes.Received, $gwRes.Sent)
                    if ($gwLossPct -gt 0) {
                        $netWarn = $true
                        if ($null -eq $netWarnLoc) { $netWarnLoc = K "C8_LanLoss" @($gwLossPct) }
                    }
                } else {
                    Add-LogK "L8_PingFail" @($gwIp)
                }
            }
            $extRes = [NetPingHelper]::Measure("1.1.1.1", 20, 400)
            if ($extRes.Reachable) {
                $pingMs   = [int][math]::Round($extRes.AvgMs, 0)
                $lossPct  = $extRes.LossPct
                $jitterMs = $extRes.JitterMs
                Add-LogK "L8_Ping" @($extRes.MinMs, $extRes.AvgMs, $extRes.MaxMs, $extRes.JitterMs, $extRes.LossPct, $extRes.Received, $extRes.Sent)
            } else {
                Add-LogK "L8_PingFail" @("1.1.1.1")
            }
        }

        if ($aiTel) {
            $aiTel.NetPingMs       = if ($null -ne $pingMs)   { [int]$pingMs }   else { -1 }
            $aiTel.NetLossPct      = if ($null -ne $pingMs)   { [int]$lossPct }  else { 0 }
            $aiTel.NetJitterMs     = [double]$jitterMs
            $aiTel.NetGwPingMs     = if ($null -ne $gwPingMs) { [int]$gwPingMs } else { -1 }
            $aiTel.NetGwLossPct    = if ($null -ne $gwPingMs) { [int]$gwLossPct } else { 0 }
            $aiTel.NetGwJitterMs   = [double]$gwJitterMs
            $aiTel.NetLinkSpeedStr = $linkShortRaw
            $firstAd = $adapters | Select-Object -First 1
            if ($firstAd) { $aiTel.NetIsWifi = ($firstAd.PhysicalMediaType -match '802\.11|Wireless' -or $firstAd.Name -match 'Wi-Fi|Беспроводн') }
        }
        $drvLevel = 0; $drvStatusLoc = K "St_Ok"; $drvActionLoc = K "C8_OkAct"
        if ($badDev.Count -gt 0) { $drvLevel = 1; $drvStatusLoc = "PnP: $($badDev.Count)"; $drvActionLoc = K "C8_PnpAct" }
        elseif ($netWarn) { $drvLevel = 1; $drvStatusLoc = K "St_Warn"; $drvActionLoc = $netWarnLoc }

        $dnsDetLoc  = if ($null -ne $dnsMs)  { K "C8_Ms" @($dnsMs) }  else { K "St_NA" }
        $pingDetLoc = if ($null -ne $pingMs) { K "C8_Ms" @($pingMs) } else { K "St_NA" }
        $drvDetLoc  = K "C8_DetFmt" @($linkShortLoc, $dnsDetLoc, $pingDetLoc)
        Set-Card 8 $drvStatusLoc $(if($drvLevel -gt 0){$ColYellow}else{$ColGreen}) $drvDetLoc $drvActionLoc
        Add-Verdict (K "Comp_8") $drvLevel $drvDetLoc $drvActionLoc
        Add-LogRaw ""
    } catch {
        Add-LogK "Log_Err" @($_.Exception.Message)
        Add-LogRaw ""
        Set-Card 8 (K "St_Err") $ColYellow (K "C8_ErrDet") (K "St_CheckLog")
    }

    # =========================================================================
    # 9. SECURITY, HVCI (MBEC-AWARE), BITLOCKER & UPDATES (TWEAK-AWARE)
    # =========================================================================
    Set-StepK "Step_9"
    $state.Progress = 74
    Set-Card 9 (K "St_Checking") $ColBlue "AV, HVCI, BitLocker, WU..." (K "St_Analyzing")
    try {
        Add-LogK "L9_Hdr"
        $otherAv = @()
        try {
            $otherAv = @(Get-CimInstance -Namespace root\SecurityCenter2 -ClassName AntiVirusProduct -ErrorAction SilentlyContinue |
                         Where-Object { $_.displayName -notmatch 'Windows Defender|Защитник Windows' } | ForEach-Object { $_.displayName })
        } catch {}

        $defActive = $false; $defLoc = K "L9_DefOff"
        try {
            $mp = Get-MpComputerStatus -ErrorAction SilentlyContinue
            if ($mp -and $mp.AntivirusEnabled -and $mp.RealTimeProtectionEnabled) {
                $defActive = $true
                $sigAge = if ($mp.AntivirusSignatureLastUpdated) { $mp.AntivirusSignatureLastUpdated.ToString("dd.MM.yyyy") } else { "—" }
                $defLoc = K "L9_DefOn" @($sigAge)
            }
        } catch {}
        $otherAvLoc = if ($otherAv.Count -gt 0) { K "L9_AvOther" @(($otherAv -join ", ")) } else { "" }
        Add-LogK "L9_AvBase" @($defLoc, $otherAvLoc)

        $hvciOn = $false; $vbsOn = $false
        try {
            $dg = Get-CimInstance -Namespace root\Microsoft\Windows\DeviceGuard -ClassName Win32_DeviceGuard -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($dg) {
                if ($dg.VirtualizationBasedSecurityStatus -eq 2) { $vbsOn = $true }
                if ($dg.SecurityServicesRunning -contains 2) { $hvciOn = $true }
            }
        } catch {}
        $hvciLoc = if ($hvciOn) {
            if ($cpuHasMbec) { K "L9_HvciMbec" } else { K "L9_HvciOld" }
        } elseif ($vbsOn) { K "L9_HvciVbs" } else { K "L9_HvciOff" }
        Add-LogK "L9_HvciLine" @($hvciLoc)

        $blShortLoc = K "St_Off"
        try {
            $blVols = @(Get-CimInstance -Namespace root\CIMV2\Security\MicrosoftVolumeEncryption -ClassName Win32_EncryptableVolume -ErrorAction SilentlyContinue)
            $blC = $blVols | Where-Object { $_.DriveLetter -eq 'C:' } | Select-Object -First 1
            if ($blC) {
                $pStat = [int]$blC.ProtectionStatus
                $cStat = try { [int]($blC | Invoke-CimMethod -MethodName GetConversionStatus -ErrorAction SilentlyContinue).ConversionStatus } catch { -1 }
                $eMeth = try { [int]($blC | Invoke-CimMethod -MethodName GetEncryptionMethod -ErrorAction SilentlyContinue).EncryptionMethod } catch { 0 }
                $methLoc = switch ($eMeth) {
                    1 { "AES-128+Diff" } 2 { "AES-256+Diff" }
                    3 { BI "AES-128 (прогр.)" "AES-128 (SW)" } 4 { BI "AES-256 (прогр.)" "AES-256 (SW)" }
                    5 { BI "Аппаратное (eDrive)" "Hardware (eDrive)" }
                    6 { BI "XTS-AES-128 (прогр.)" "XTS-AES-128 (SW)" } 7 { BI "XTS-AES-256 (прогр.)" "XTS-AES-256 (SW)" }
                    default { "—" }
                }
                if ($pStat -eq 1 -or $cStat -in @(1, 2)) {
                    $isSoftBl = ($eMeth -ne 5)
                    $blWarnLoc = if ($isSoftBl) { K "L9_BlSoft" } else { K "L9_BlHw" }
                    Add-LogK "L9_BlOn" @($methLoc, $blWarnLoc)
                    $blShortLoc = K "St_On"
                    if ($aiTel -and $isSoftBl) { $aiTel.BitLockerSoftOn = $true }
                } else { Add-LogK "L9_BlOff" }
            } else { Add-LogK "L9_BlUnk" }
        } catch { Add-LogK "L9_BlErr" }

        $lastUpdDate = $null; $lastKb = ""
        try {
            $hf = Get-HotFix -ErrorAction SilentlyContinue | Where-Object { $null -ne $_.InstalledOn } | Sort-Object InstalledOn -Descending | Select-Object -First 1
            if ($hf) { $lastUpdDate = $hf.InstalledOn; $lastKb = $hf.HotFixID }
        } catch {}
        $updDateLoc = if ($lastUpdDate) { $lastUpdDate.ToString("dd.MM.yyyy") + $(if ($lastKb) { " ($lastKb)" } else { "" }) } else { K "St_NA" }
        $wuDisabled = ((Get-SvcStartType "wuauserv") -eq 4)
        $drvWuExcl  = Get-RegVal "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate" "ExcludeWUDriversInQualityUpdate"
        Add-LogK "L9_UpdLine" @($updDateLoc, $(if($wuDisabled){K "St_Disabled"}else{K "St_Active"}), $(if($drvWuExcl -eq 1 -or $wuDisabled){K "St_Off"}else{K "St_On"}))
        if ($isTestSigningOn) { Add-LogK "L9_TestSignOn" @($testSignStr) } else { Add-LogK "L9_TestSignOff" }

        if ($aiTel) {
            $aiTel.HvciOn = $hvciOn; $aiTel.DefenderOn = $defActive
            $aiTel.OtherAvPresent = ($otherAv.Count -gt 0); $aiTel.WuDisabled = $wuDisabled
        }
        $secLevel = 0; $secStatusLoc = K "St_Ok"; $secActionLoc = K "C9_OkAct"; $secCol = $ColGreen
        $avMissing = (-not $defActive -and $otherAv.Count -eq 0)
        if ($avMissing -or $wuDisabled -or $isTestSigningOn) {
            $sParts = New-Object System.Collections.ArrayList
            if ($avMissing) { [void]$sParts.Add((K "C9_DefOff")) }
            if ($wuDisabled) { [void]$sParts.Add((K "C9_WuOff")) }
            if ($isTestSigningOn) { [void]$sParts.Add((K "C9_TestSign")) }
            $partsLoc = KJ ", " $sParts.ToArray()
            if ($isTweaked) { $secLevel = 3; $secStatusLoc = K "St_TweakOk"; $secCol = $ColPurple; $secActionLoc = K "C9_TweakAct" @($partsLoc) }
            else { $secLevel = 1; $secStatusLoc = K "C9_RiskSt"; $secCol = $ColYellow; $secActionLoc = K "C9_RiskAct" @($partsLoc) }
        }

        $avShortLoc = if ($otherAv.Count -gt 0) { K "C9_AvOwn" } elseif ($defActive) { K "C9_DefOnShort" } else { K "C9_DefOffShort" }
        $secDetLoc  = K "C9_DetFmt" @($avShortLoc, $(if($hvciOn){K "St_On"}else{K "St_Off"}), $blShortLoc)
        Set-Card 9 $secStatusLoc $secCol $secDetLoc $secActionLoc
        Add-Verdict (K "Comp_9") $secLevel $secDetLoc $secActionLoc
        Add-LogRaw ""
    } catch {
        Add-LogK "Log_Err" @($_.Exception.Message)
        Add-LogRaw ""
        Set-Card 9 (K "St_Err") $ColYellow (K "C9_ErrDet") (K "St_CheckLog")
    }

    # =========================================================================
    # 10. WMI REPOSITORY, PERFOS COUNTERS & VSS RESTORE POINTS (14D / 48H)
    # =========================================================================
    Set-StepK "Step_10"
    $state.Progress = 79
    Set-Card 10 (K "St_Checking") $ColBlue "winmgmt, PerfOS, VSS 14d..." (K "St_Analyzing")
    try {
        Add-LogK "L10_Hdr"

        $wRes = Run-ExternalProcess "$env:windir\System32\wbem\winmgmt.exe" "/verifyrepository" $oemEnc
        $wOut = $wRes.StdOut.Trim()
        $wmiBad = ($wRes.ExitCode -ne 0) -or ($wOut -match '(?i)inconsistent|не\s*согласован|error|fail|ошибк')
        if ($wmiBad) { Add-LogK "L10_WmiBad" } else { Add-LogK "L10_WmiOk" }

        $perfDisabled = Get-RegVal "HKLM:\SYSTEM\CurrentControlSet\Services\PerfOS\Performance" "Disable Performance Counters"
        $perfTestObj = $null
        try { $perfTestObj = Get-CimInstance Win32_PerfFormattedData_PerfOS_System -ErrorAction SilentlyContinue | Select-Object -First 1 } catch {}
        $perfBroken = ($null -ne $perfDisabled -and [int]$perfDisabled -ne 0) -or ($null -eq $perfTestObj)
        if ($perfBroken) { Add-LogK "L10_PerfBad" } else { Add-LogK "L10_PerfOk" }

        $rps = @()
        try { $rps = @(Get-CimInstance -Namespace root\default -ClassName SystemRestore -ErrorAction SilentlyContinue) } catch {}
        $vssErrs = @()
        try { $vssErrs = @(Get-WinEvent -FilterHashtable @{LogName='Application'; ProviderName='VSS'; Level=2; StartTime=$since14} -MaxEvents 100 -ErrorAction SilentlyContinue) } catch {}

        $srDisableVal = Get-RegVal "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore" "DisableSR"
        $srSessVal    = Get-RegVal "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore" "RPSessionInterval"
        $srDisabled   = ($rps.Count -eq 0) -or ($srDisableVal -eq 1) -or ($null -ne $srSessVal -and [int]$srSessVal -eq 0)

        $vssFresh48 = @($vssErrs | Where-Object { $_.TimeCreated -ge $since48h }).Count
        $vssLastDt  = Get-LatestEventTime $vssErrs
        $vssDisp    = Format-EvCount $vssErrs.Count 100
        $vssTailLoc = if ($vssLastDt) { K "L10_VssTail" @($vssFresh48, $vssLastDt.ToString('dd.MM.yyyy HH:mm')) } else { "" }

        if ($aiTel) {
            $aiTel.WmiBroken          = $wmiBad
            $aiTel.PerfBroken         = $perfBroken
            $aiTel.VssErr14           = if ($srDisabled -and $rps.Count -eq 0) { 0 } else { $vssErrs.Count }
            $aiTel.VssFresh48         = if ($srDisabled -and $rps.Count -eq 0) { 0 } else { $vssFresh48 }
            $aiTel.RestorePointsCount = $rps.Count
        }

        $rpDateLoc = K "St_None"
        if ($rps.Count -gt 0) {
            $latestRp = $rps | Sort-Object SequenceNumber -Descending | Select-Object -First 1
            try {
                $rpDt = if ($latestRp.CreationTime -is [DateTime]) { $latestRp.CreationTime } else { [Management.ManagementDateTimeConverter]::ToDateTime($latestRp.CreationTime) }
                $rpDateLoc = $rpDt.ToString("dd.MM.yyyy")
            } catch { $rpDateLoc = K "St_Present" }
            Add-LogK "L10_VssHasRp" @($rps.Count, $rpDateLoc, $latestRp.Description, $vssDisp, $vssTailLoc)
        } else {
            $vssNormLoc = if ($vssErrs.Count -gt 0) { K "L10_VssNorm" } else { "" }
            Add-LogK "L10_VssNoRp" @($vssDisp, $vssTailLoc, $vssNormLoc)
        }

        $wmiLevel = 0; $wmiStatusLoc = K "St_Ok"; $wmiActionLoc = K "C10_OkAct"; $wmiCol = $ColGreen
        if ($wmiBad) {
            $wmiLevel = 2; $wmiStatusLoc = K "C10_WmiBadSt"; $wmiCol = $ColRed; $wmiActionLoc = K "C10_WmiBadAct"
        } elseif ($perfBroken) {
            $wmiLevel = 1; $wmiStatusLoc = K "C10_PerfSt"; $wmiCol = $ColYellow; $wmiActionLoc = K "C10_PerfAct"
        } elseif ($rps.Count -eq 0) {
            if ($isTweaked) {
                $wmiLevel = 3; $wmiStatusLoc = K "St_TweakOk"; $wmiCol = $ColPurple
                $wmiActionLoc = if ($vssErrs.Count -gt 0) { K "C10_NoRpVss" @($vssDisp) } else { K "C10_NoRpTwk" }
            } else {
                $wmiLevel = 0; $wmiStatusLoc = K "St_Ok"; $wmiCol = $ColGreen
                $wmiActionLoc = if ($vssErrs.Count -gt 0) { K "C10_NoRpVss" @($vssDisp) } else { K "C10_NoRpStk" }
            }
        } elseif ($vssFresh48 -ge 3 -or $vssErrs.Count -ge 5) {
            $wmiLevel = 2; $wmiStatusLoc = K "C10_VssCritSt"; $wmiCol = $ColRed; $wmiActionLoc = K "C10_VssCritAct" @($vssDisp, (Format-ShortDateLoc $vssLastDt))
        } elseif ($vssErrs.Count -gt 0) {
            $wmiLevel = 1; $wmiStatusLoc = K "St_Warn"; $wmiCol = $ColYellow; $wmiActionLoc = K "C10_VssWarnAct" @((Format-ShortDateLoc $vssLastDt), $vssDisp)
        }

        $wmiDetLoc = K "C10_DetFmt" @($(if($wmiBad){K "St_Fail"}else{"OK"}), $rps.Count, $rpDateLoc, $vssDisp)
        Set-Card 10 $wmiStatusLoc $wmiCol $wmiDetLoc $wmiActionLoc
        Add-Verdict (K "Comp_10") $wmiLevel $wmiDetLoc $wmiActionLoc
        Add-LogRaw ""
    } catch {
        Add-LogK "Log_Err" @($_.Exception.Message)
        Add-LogRaw ""
        Set-Card 10 (K "St_Err") $ColYellow (K "C10_ErrDet") (K "St_CheckLog")
    }

    # =========================================================================
    # PRE-DEEP SNAPSHOT FOR ZERO-BLOAT AUTO-CLEANUP
    # =========================================================================
    $tiWasRunning   = $false
    $snapUserTemp   = $null; $snapWinTemp = $null; $snapCbsDir = $null
    $dismLogPath    = "$env:windir\Logs\DISM\dism.log"
    $cbsLogPath     = "$env:windir\Logs\CBS\CBS.log"
    $dismSizeBefore = [int64]0; $cbsSizeBefore = [int64]0

    if ($state.Deep) {
        try {
            $tiSvc = Get-Service -Name "TrustedInstaller" -ErrorAction SilentlyContinue
            if ($tiSvc -and $tiSvc.Status -eq 'Running') { $tiWasRunning = $true }
        } catch {}
        $snapUserTemp = Get-DirNameSnapshot $env:TEMP
        $snapWinTemp  = Get-DirNameSnapshot "$env:windir\Temp"
        $snapCbsDir   = Get-DirNameSnapshot "$env:windir\Logs\CBS"
        if (Test-Path $dismLogPath) { try { $dismSizeBefore = (Get-Item -LiteralPath $dismLogPath).Length } catch {} }
        if (Test-Path $cbsLogPath)  { try { $cbsSizeBefore  = (Get-Item -LiteralPath $cbsLogPath).Length  } catch {} }
    }

    # =========================================================================
    # 11. PENDING REBOOT & WINSXS FOOTPRINT
    # =========================================================================
    Set-StepK "Step_11"
    $state.Progress = 84
    Set-Card 11 (K "St_Checking") $ColBlue "Pending Reboot, WinSxS..." (K "St_Analyzing")
    try {
        Add-LogK "L11_Hdr"

        $cbsPending  = Test-Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending"
        $cbsInProg   = Test-Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootInProgress"
        $wuRequired  = Test-Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired"
        $pfrOps      = Get-RegVal "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager" "PendingFileRenameOperations"
        $pfrCount    = if ($pfrOps) { @($pfrOps | Where-Object { $_.Trim() -ne "" }).Count } else { 0 }

        $hasPendingReboot = ($cbsPending -or $cbsInProg -or $wuRequired)
        Add-LogK "L11_Pend" @($(if($cbsPending){K "St_Yes"}else{K "St_No"}), $(if($wuRequired){K "St_Yes"}else{K "St_No"}), $pfrCount)
        if ($hasPendingReboot) { Add-LogK "L11_PendWarn" }

        $sxsTempMB = Get-FolderSizeMB "$env:windir\WinSxS\Temp"
        $sxsActual = ""; $sxsActualLoc = $null; $sxsCleanupRec = $false; $sxsAnalyzed = $false
        if ($state.Deep) {
            Set-StepK "Step_11b"
            try {
                $aRes = Run-ExternalProcess "$env:windir\System32\dism.exe" "/English /Online /Cleanup-Image /AnalyzeComponentStore" ([System.Text.Encoding]::ASCII)
                $aOut = $aRes.StdOut
                if ($aOut -match 'Actual Size of Component Store\s*:\s*(.+)') { $sxsActual = $Matches[1].Trim(); $sxsAnalyzed = $true }
                $sxsBackup = if ($aOut -match 'Backups and Disabled Features\s*:\s*(.+)') { $Matches[1].Trim() } else { "—" }
                $sxsCache  = if ($aOut -match 'Cache and Temporary Data\s*:\s*(.+)') { $Matches[1].Trim() } else { "—" }
                if ($aOut -match 'Component Store Cleanup Recommended\s*:\s*Yes') { $sxsCleanupRec = $true }
                $sxsActualLoc = if ($sxsActual) { BI ($sxsActual -replace '\bGB\b','ГБ' -replace '\bMB\b','МБ' -replace '\bKB\b','КБ') $sxsActual } else { K "St_NA" }
                $sxsBackupLoc = if ($sxsBackup -ne "—") { BI ($sxsBackup -replace '\bGB\b','ГБ' -replace '\bMB\b','МБ' -replace '\bKB\b','КБ') $sxsBackup } else { "—" }
                $sxsCacheLoc  = if ($sxsCache -ne "—") { BI ($sxsCache -replace '\bGB\b','ГБ' -replace '\bMB\b','МБ' -replace '\bKB\b','КБ') $sxsCache } else { "—" }
                Add-LogK "L11_SxsDeep" @($sxsActualLoc, $sxsBackupLoc, $sxsCacheLoc, $(if($sxsCleanupRec){K "St_Yes"}else{K "St_No"}))
                Add-LogK "L11_SxsTempDeep" @($sxsTempMB)
            } catch { Add-LogK "L11_SxsErr" @($sxsTempMB) }
        } else {
            Add-LogK "L11_SxsNoDeep" @($sxsTempMB)
        }

        if ($aiTel) {
            $aiTel.PendingReboot          = $hasPendingReboot
            $aiTel.PendingFileRenameCount = $pfrCount
            $aiTel.WinSxSNeedsClean       = $sxsCleanupRec
            $aiTel.WinSxSAnalyzed         = $sxsAnalyzed
            $aiTel.WinSxSTempMB           = [double]$sxsTempMB
            $aiTel.WinSxSActualStr        = $sxsActual
        }

        $sxsLevel = 0; $sxsStatusLoc = K "St_Clean"; $sxsActionLoc = K "C11_OkAct"
        $sxsNotes = New-Object System.Collections.ArrayList
        if ($hasPendingReboot) { $sxsLevel = 1; [void]$sxsNotes.Add((K "C11_NeedReboot")) }
        if ($sxsCleanupRec)    { $sxsLevel = 1; [void]$sxsNotes.Add((K "C11_NeedClean")) }
        if (-not $sxsAnalyzed -and $sxsTempMB -ge 2048) { $sxsLevel = 1; [void]$sxsNotes.Add((K "C11_TempMb" @($sxsTempMB))) }
        if ($sxsLevel -eq 1) { $sxsStatusLoc = K "St_Warn"; $sxsActionLoc = KJ ", " $sxsNotes.ToArray() }

        $sxsShortLoc = if ($sxsActual) { BI ("WinSxS:" + ($sxsActual -replace '\bGB\b','ГБ' -replace '\bMB\b','МБ' -replace '\bKB\b','КБ')) ("WinSxS:" + $sxsActual) } else { BI "Temp:${sxsTempMB}МБ" "Temp:${sxsTempMB}MB" }
        $sxsDetLoc = K "C11_DetFmt" @($sxsShortLoc, $(if($hasPendingReboot){K "St_Yes"}else{K "St_No"}), $pfrCount)
        Set-Card 11 $sxsStatusLoc $(if($sxsLevel -gt 0){$ColYellow}else{$ColGreen}) $sxsDetLoc $sxsActionLoc
        Add-Verdict (K "Comp_11") $sxsLevel $sxsDetLoc $sxsActionLoc
        Add-LogRaw ""
    } catch {
        Add-LogK "Log_Err" @($_.Exception.Message)
        Add-LogRaw ""
        Set-Card 11 (K "St_Err") $ColYellow (K "C11_ErrDet") (K "St_CheckLog")
    }

    # =========================================================================
    # 12. WINDOWS INTEGRITY (DISM /ScanHealth + SFC /verifyonly + ZERO-BLOAT CLEAN)
    # =========================================================================
    $autoCleanedMB = 0.0
    if ($state.Deep) {
        if ($aiTel) { $aiTel.DeepRan = $true }
        Set-StepK "Step_12a"
        $state.Progress = 88
        Set-Card 12 "DISM..." $ColBlue "DISM /ScanHealth..." (K "St_Wait")
        Add-LogK "L12_Hdr"

        $dismOk = $false; $sfcOk = $false; $sfcModifiedCount = 0

        try {
            $dRes = Run-ExternalProcess "$env:windir\System32\dism.exe" "/English /Online /Cleanup-Image /ScanHealth" ([System.Text.Encoding]::ASCII)
            $dCleanLines = @($dRes.StdOut -split "\r?\n" | ForEach-Object { $_.Trim() } | Where-Object {
                $_ -ne "" -and $_ -notmatch '^\[[=\s\d\.%]+\]$' -and
                $_ -notmatch '^Deployment Image Servicing' -and $_ -notmatch '^Version:' -and $_ -notmatch '^Image Version:'
            })
            $dText = $dCleanLines -join " | "
            if ($dRes.ExitCode -eq 0 -and ($dText -match "No component store corruption detected")) {
                $dismOk = $true
                Add-LogK "L12_DismOk"
            } else {
                Add-LogK "L12_DismWarn" @($dRes.ExitCode, $dText)
            }
        } catch { Add-LogK "Log_Err" @("DISM: $($_.Exception.Message)") }

        Set-StepK "Step_12b"
        $state.Progress = 93
        Set-Card 12 "SFC..." $ColBlue "SFC /verifyonly..." (K "St_Wait")

        try {
            $sfcStart = Get-Date
            $sRes = Run-ExternalProcess "$env:windir\System32\sfc.exe" "/verifyonly" ([System.Text.Encoding]::Unicode)
            if ($sRes.ExitCode -eq 0) {
                $sfcOk = $true
                Add-LogK "L12_SfcOk"
            } else {
                Add-LogK "L12_SfcMod"
                if (Test-Path $cbsLogPath) {
                    $foundFiles = New-Object System.Collections.ArrayList
                    $tailLines = Get-Content -LiteralPath $cbsLogPath -Tail 5000 -Encoding UTF8 -ErrorAction SilentlyContinue
                    $minTime = $sfcStart.AddSeconds(-15)
                    $invCult = [System.Globalization.CultureInfo]::InvariantCulture
                    foreach ($line in $tailLines) {
                        if ($line -match '^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}),') {
                            $dt = [DateTime]::MinValue
                            if ([DateTime]::TryParseExact($Matches[1], "yyyy-MM-dd HH:mm:ss", $invCult, [System.Globalization.DateTimeStyles]::None, [ref]$dt) -and $dt -ge $minTime) {
                                if ($line -match 'Corrupt file:\s*(.+)$') { [void]$foundFiles.Add($Matches[1].Trim()) }
                                elseif ($line -match 'Cannot repair|do not match|hashes for file member') { [void]$foundFiles.Add($line.Trim()) }
                            }
                        }
                    }
                    $uniq = @($foundFiles | Select-Object -Unique | Select-Object -First 20)
                    $sfcModifiedCount = $uniq.Count
                    foreach ($uItem in $uniq) { Add-LogRaw "    * $uItem" }
                }
            }
        } catch { Add-LogK "Log_Err" @("SFC: $($_.Exception.Message)") }

        if ($aiTel) { $aiTel.DismCorrupt = (-not $dismOk); $aiTel.SfcModified = (-not $sfcOk) }

        Set-StepK "Step_12c"
        $state.Progress = 97
        $reclaimedBytes = [int64]0; $cleanedItemsCount = 0; $cbsNoteLoc = ""

        try {
            foreach ($pair in @(
                @{ Dir = $env:TEMP; Snap = $snapUserTemp; Skip = "pc_hm_run_" },
                @{ Dir = "$env:windir\Temp"; Snap = $snapWinTemp; Skip = "" }
            )) {
                if ($pair.Snap -and (Test-Path $pair.Dir)) {
                    Get-ChildItem -LiteralPath $pair.Dir -Force -ErrorAction SilentlyContinue | ForEach-Object {
                        if ($pair.Snap.Contains($_.Name)) { return }
                        if ($pair.Skip -and $_.Name -like "$($pair.Skip)*") { return }
                        try {
                            $sz = if ($_.PSIsContainer) {
                                (Get-ChildItem -LiteralPath $_.FullName -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
                            } else { $_.Length }
                            Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction Stop
                            if ($sz) { $reclaimedBytes += [int64]$sz }
                            $cleanedItemsCount++
                        } catch {}
                    }
                }
            }

            $cbsDir = "$env:windir\Logs\CBS"
            if ($snapCbsDir -and (Test-Path $cbsDir)) {
                Get-ChildItem -LiteralPath $cbsDir -Filter "CbsPersist_*" -Force -ErrorAction SilentlyContinue | ForEach-Object {
                    if (-not $snapCbsDir.Contains($_.Name)) {
                        try {
                            $sz = $_.Length
                            Remove-Item -LiteralPath $_.FullName -Force -ErrorAction Stop
                            $reclaimedBytes += [int64]$sz
                            $cleanedItemsCount++
                        } catch {}
                    }
                }
            }

            if (Test-Path $dismLogPath) {
                try {
                    $dismAfter = (Get-Item -LiteralPath $dismLogPath).Length
                    if ($dismAfter -gt $dismSizeBefore) {
                        $deltaDism = $dismAfter - $dismSizeBefore
                        Remove-Item -LiteralPath $dismLogPath -Force -ErrorAction Stop
                        $reclaimedBytes += [int64]$deltaDism
                        $cleanedItemsCount++
                    }
                } catch {}
            }

            if (Test-Path $cbsLogPath) {
                $cbsAfter = 0
                try { $cbsAfter = (Get-Item -LiteralPath $cbsLogPath).Length } catch {}
                if (($cbsAfter - $cbsSizeBefore) -gt 1048576) {
                    if (-not $tiWasRunning) {
                        try {
                            $tiNow = Get-Service -Name "TrustedInstaller" -ErrorAction SilentlyContinue
                            if ($tiNow -and $tiNow.Status -ne 'Stopped') {
                                Stop-Service -Name "TrustedInstaller" -Force -ErrorAction SilentlyContinue
                                $tiNow.WaitForStatus('Stopped', [TimeSpan]::FromSeconds(6))
                            }
                            Start-Sleep -Milliseconds 350
                            Remove-Item -LiteralPath $cbsLogPath -Force -ErrorAction Stop
                            $reclaimedBytes += [int64]$cbsAfter
                            $cleanedItemsCount++
                            $cbsNoteLoc = K "L12_CbsReset"
                        } catch { $cbsNoteLoc = K "L12_CbsBusy" }
                    } else { $cbsNoteLoc = K "L12_TiActive" }
                }
            }

            $autoCleanedMB = [math]::Round($reclaimedBytes / 1MB, 1)
            Add-LogK "L12_CleanLine" @($cleanedItemsCount, $autoCleanedMB, $cbsNoteLoc)
        } catch { Add-LogK "Log_AutoCleanWarn" @($_.Exception.Message) }
        Add-LogRaw ""

        if ($dismOk -and $sfcOk) {
            Set-Card 12 (K "St_Perfect") $ColGreen "DISM:OK | SFC:OK" (K "C12_OkAct")
            Add-Verdict (K "Comp_12") 0 "DISM OK, SFC OK" (K "C12_NoAction")
        } elseif ($dismOk -and -not $sfcOk) {
            $modLoc = if ($sfcModifiedCount -gt 0) { BI "DISM:OK | SFC:$sfcModifiedCount ф." "DISM:OK | SFC:$sfcModifiedCount files" } else { BI "DISM:OK | SFC:изм." "DISM:OK | SFC:mod." }
            if ($isTweaked) {
                Set-Card 12 (K "St_TweakOk") $ColPurple $modLoc (K "C12_TweakAct")
                Add-Verdict (K "Comp_12") 3 $modLoc (K "C12_TweakSum")
            } else {
                Set-Card 12 (K "C12_ModSt") $ColYellow $modLoc (K "C12_ModAct")
                Add-Verdict (K "Comp_12") 1 $modLoc (K "C12_ModSum")
            }
        } else {
            Set-Card 12 (K "C12_BadSt") $ColRed (K "C12_BadDet") (K "C12_BadAct")
            Add-Verdict (K "Comp_12") 2 "DISM Error" (K "C12_BadSum")
        }
    } else {
        Add-LogK "L12_Skipped"
        Add-LogRaw ""
        Set-Card 12 (K "St_Skipped") $ColMuted (K "St_FastMode") (K "C12_SkipAct")
    }

    $cFreeAfterMB = 0
    try { $cFreeAfterMB = [math]::Round((Get-Volume -DriveLetter C).SizeRemaining / 1MB, 1) } catch {}

    # =========================================================================
    # SUMMARY TABLE & AI TELEMETRY HANDOFF
    # =========================================================================
    Add-LogRaw "====================================================================================="
    Add-LogK "Sum_Hdr" @($(if($isTweaked){"TWEAK-AWARE"}else{"STOCK WINDOWS"}))
    Add-LogRaw "====================================================================================="
    foreach ($vItem in $verdicts) {
        $tagLoc = switch ($vItem.Level) {
            2 { K "Sum_TagCrit" }
            1 { K "Sum_TagWarn" }
            3 { K "Sum_TagTweak" }
            default { K "Sum_TagOk" }
        }
        Add-LogK "Sum_Row" @($tagLoc, $vItem.Component, $vItem.Action)
    }
    Add-LogRaw "-------------------------------------------------------------------------------------"
    Add-LogK "Sum_DiskDelta" @($autoCleanedMB, [math]::Round($cFreeAfterMB / 1024, 2))
    Add-LogRaw "====================================================================================="
    Add-LogK "Sum_Finished" @([string](Get-Date -Format "HH:mm:ss"))
    Add-LogK "Sum_HintAi"

    $critItems = @($verdicts | Where-Object { $_.Level -eq 2 })
    $warnItems = @($verdicts | Where-Object { $_.Level -eq 1 })

    if ($aiTel) {
        $aiTel.StandardCritCount = $critItems.Count
        $aiTel.StandardWarnCount = $warnItems.Count
        $state.AiTelemetry = $aiTel
    }

    if ($critItems.Count -gt 0) {
        $subNodes = @($critItems | ForEach-Object { K "Banner_ItemColon" @($_.Component, $_.Action) })
        $state.Banner = @{
            Bg = "#261215"; Border = "#7F1D1D"; BadgeBg = "#450A0A"; Color = $ColRed
            Tag = (K "Banner_CritTag"); Title = (K "Banner_CritTitle"); Sub = (KJ " • " $subNodes)
        }
    } elseif ($warnItems.Count -gt 0) {
        $subNodes = @($warnItems | ForEach-Object { K "Banner_ItemParen" @($_.Component, $_.Action) })
        $state.Banner = @{
            Bg = "#241D0F"; Border = "#78350F"; BadgeBg = "#451A03"; Color = $ColYellow
            Tag = (K "Banner_WarnTag"); Title = (K "Banner_WarnTitle"); Sub = (KJ " • " $subNodes)
        }
    } else {
        $skippedFast = New-Object System.Collections.ArrayList
        if (-not $state.Deep) { [void]$skippedFast.Add("DISM/SFC/WinSxS") }
        if (-not $state.SsdBench) { [void]$skippedFast.Add((BI "тест SSD" "SSD bench")) }
        if ($skippedFast.Count -gt 0) {
            $state.Banner = @{
                Bg = "#0F241A"; Border = "#166534"; BadgeBg = "#14532D"; Color = $ColGreen
                Tag = (K "Banner_OkTag"); Title = (K "Banner_OkTitleFast")
                Sub = (K "Banner_OkSubFast" @((KJ ", " $skippedFast.ToArray())))
            }
        } else {
            $state.Banner = @{
                Bg = "#0F241A"; Border = "#166534"; BadgeBg = "#14532D"; Color = $ColGreen
                Tag = (K "Banner_OkTag"); Title = (K "Banner_OkTitle")
                Sub = $(if($isTweaked){K "Banner_OkSubTweak"}else{K "Banner_OkSubStock"})
            }
        }
    }

    $state.Progress = 100
    Set-StepK "Progress_Done"
    $state.Done = $true
}


foreach ($cId in 1..12) {
    $cardsUI[$cId].Border.Tag = $cId
    $cardsUI[$cId].Border.Add_MouseLeftButtonUp({
        param($senderObj, $eventArgs)
        $clickedId = [int]$senderObj.Tag
        if ($script:FullLogBuilder.Length -eq 0) {
            $LblProgress.Text = T "Filter_NeedScan"
            return
        }
        if ($script:SelectedCard -eq $clickedId) {
            $script:SelectedCard = 0
        } else {
            $script:SelectedCard = $clickedId
        }
        Apply-LogView
    })
}

$BtnShowAll.Add_Click({
    $script:SelectedCard = 0
    Apply-LogView
})

$BtnStart.Add_Click({
    $BtnStart.IsEnabled        = $false
    $BtnAiAnalyze.IsEnabled    = $false
    $BtnAiAnalyze.Content      = T "Btn_AiShow"
    $BtnClean.IsEnabled        = $false
    $ChkDeep.IsEnabled         = $false
    $ChkSsdBench.IsEnabled     = $false
    $ChkAiAuto.IsEnabled       = $false
    $BtnSave.IsEnabled         = $false
    $BtnCopy.IsEnabled         = $false
    $AiVerdictPanel.Visibility = "Collapsed"
    Reset-LogBuffers
    $TxtLog.Clear()

    $state.Done         = $false
    $state.Progress     = 0
    $state.Deep         = [bool]$ChkDeep.IsChecked
    $state.SsdBench     = [bool]$ChkSsdBench.IsChecked
    $state.AiAuto       = [bool]$ChkAiAuto.IsChecked
    $state.AiTelemetry  = $null
    $state.AiResult     = $null
    $state.AiResultLang = ""
    $state.AiLogged     = $false
    $state.StepLoc      = @{ K = "Step_0" }
    $state.Profile      = @{ Bg = "#171C27"; Border = "#2A3345"; Color = "#60A5FA"; Text = @{ K = "Profile_Analyzing" } }
    $state.Banner       = @{
        Bg = "#111B2E"; Border = "#1E3A8A"; BadgeBg = "#172554"; Color = "#60A5FA"
        Tag   = @{ K = "Banner_ScanTag" }
        Title = @{ K = "Banner_ScanTitle" }
        Sub   = @{ K = "Banner_ScanSub" }
    }

    1..12 | ForEach-Object {
        $state.Cards[$_] = @{ Status = @{ K = "St_Queue" }; Color = "#6B7280"; Detail = @{ K = "St_Wait" }; Verdict = "—"; BorderColor = "#222A39" }
    }
    Render-DynamicState
    Update-CardSelectionVisuals

    $rs = [runspacefactory]::CreateRunspace()
    $rs.ApartmentState = "MTA"
    $rs.Open()
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    [void]$ps.AddScript($workerScript).AddArgument($state)
    $script:runspace    = $rs
    $script:psInstance  = $ps
    $script:asyncResult = $ps.BeginInvoke()
    $timer.Start()
})

$BtnAiAnalyze.Add_Click({
    if ($null -eq $state.AiTelemetry) { return }
    if ($AiVerdictPanel.Visibility -eq "Visible") {
        $AiVerdictPanel.Visibility = "Collapsed"
        $BtnAiAnalyze.Content = T "Btn_AiShow"
    } else {
        Show-AiVerdict $true
        $state.StepLoc = @{ K = "Ai_DoneStatus" }
        $LblProgress.Text = T "Ai_DoneStatus"
    }
})

$BtnAiClose.Add_Click({
    $AiVerdictPanel.Visibility = "Collapsed"
    $BtnAiAnalyze.Content = T "Btn_AiShow"
})

$BtnClean.Add_Click({
    $ans = [System.Windows.MessageBox]::Show((T "Clean_Prompt"), (T "Clean_Title"), "YesNo", "Question")
    if ($ans -ne "Yes") { return }

    $BtnClean.IsEnabled = $false
    $BtnStart.IsEnabled = $false
    $state.StepLoc = @{ K = "Clean_Running" }
    $LblProgress.Text = T "Clean_Running"

    try {
        $beforeFree = (Get-Volume -DriveLetter C).SizeRemaining
        $cleanStats = @{ Bytes = [int64]0; Count = 0 }

        function Clear-DirSafe([string]$path, [string]$excludePrefix, $statsObj) {
            if (-not (Test-Path $path)) { return }
            $items = Get-ChildItem -LiteralPath $path -Force -ErrorAction SilentlyContinue
            foreach ($it in $items) {
                if ($excludePrefix -and $it.Name -like "$excludePrefix*") { continue }
                try {
                    if ($it.PSIsContainer) {
                        $sz = (Get-ChildItem -LiteralPath $it.FullName -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
                        Remove-Item -LiteralPath $it.FullName -Recurse -Force -ErrorAction Stop
                        if ($sz) { $statsObj.Bytes += [int64]$sz }
                        $statsObj.Count++
                    } else {
                        $sz = $it.Length
                        Remove-Item -LiteralPath $it.FullName -Force -ErrorAction Stop
                        $statsObj.Bytes += [int64]$sz
                        $statsObj.Count++
                    }
                } catch {}
            }
        }

        Clear-DirSafe $env:TEMP "pc_hm_run_" $cleanStats
        Clear-DirSafe "$env:windir\Temp" "" $cleanStats

        $cbsDir = "$env:windir\Logs\CBS"
        if (Test-Path $cbsDir) {
            Get-ChildItem -LiteralPath $cbsDir -Filter "CbsPersist_*" -Force -ErrorAction SilentlyContinue | ForEach-Object {
                try {
                    $sz = $_.Length
                    Remove-Item -LiteralPath $_.FullName -Force -ErrorAction Stop
                    $cleanStats.Bytes += [int64]$sz
                    $cleanStats.Count++
                } catch {}
            }
        }

        $dismLog = "$env:windir\Logs\DISM\dism.log"
        if (Test-Path $dismLog) {
            try {
                $sz = (Get-Item -LiteralPath $dismLog).Length
                Remove-Item -LiteralPath $dismLog -Force -ErrorAction Stop
                $cleanStats.Bytes += [int64]$sz
                $cleanStats.Count++
            } catch {}
        }

        $afterFree = (Get-Volume -DriveLetter C).SizeRemaining
        $realDiffMB = [math]::Round(($afterFree - $beforeFree) / 1MB, 1)
        $calcMB     = [math]::Round($cleanStats.Bytes / 1MB, 1)
        $shownMB    = if ($realDiffMB -gt $calcMB) { $realDiffMB } else { $calcMB }
        $freeNowGB  = [math]::Round($afterFree / 1GB, 2)

        $cleanRec = @{ K = "Clean_LogLine"; A = @($cleanStats.Count, $shownMB, $freeNowGB) }
        [void]$script:RawLogRecords.Add($cleanRec)
        $cleanLine = Render-Loc $cleanRec $script:CurrentLang
        Append-RenderedLineToBuffers $cleanLine
        if ($script:SelectedCard -eq 0) {
            $TxtLog.AppendText("`r`n$cleanLine`r`n")
            $TxtLog.ScrollToEnd()
        }
        $state.StepLoc = @{ K = "Clean_DoneBar"; A = @($shownMB, $freeNowGB) }
        $LblProgress.Text = Render-Loc $state.StepLoc $script:CurrentLang
        [System.Windows.MessageBox]::Show((T "Clean_DoneMsg" @($cleanStats.Count, $shownMB, $freeNowGB)), (T "Clean_DoneTitle"), "OK", "Information") | Out-Null
    } catch {
        [System.Windows.MessageBox]::Show((T "Clean_ErrMsg" @($_.Exception.Message)), (T "Err_Title"), "OK", "Warning") | Out-Null
    } finally {
        $BtnClean.IsEnabled = $true
        $BtnStart.IsEnabled = $true
    }
})

$BtnSave.Add_Click({
    try {
        $file = Join-Path ([Environment]::GetFolderPath("Desktop")) ("PC_Health_v5.7.2_GLOBAL_" + $script:CurrentLang + "_" + (Get-Date -Format "yyyy-MM-dd_HH-mm") + ".txt")
        $exportTxt = if ($script:FullLogBuilder.Length -gt 0) { $script:FullLogBuilder.ToString() } else { $TxtLog.Text }
        [System.IO.File]::WriteAllText($file, $exportTxt, (New-Object System.Text.UTF8Encoding($true)))
        [System.Windows.MessageBox]::Show((T "Save_Msg" @($file)), (T "Save_Title"), "OK", "Information") | Out-Null
    } catch {
        [System.Windows.MessageBox]::Show((T "Save_ErrMsg" @($_.Exception.Message)), (T "Save_ErrTitle"), "OK", "Warning") | Out-Null
    }
})

$BtnCopy.Add_Click({
    $copied = $false
    for ($tryIdx = 0; $tryIdx -lt 3; $tryIdx++) {
        try {
            $copyTxt = if ($script:FullLogBuilder.Length -gt 0) { $script:FullLogBuilder.ToString() } else { $TxtLog.Text }
            [System.Windows.Clipboard]::SetText($copyTxt)
            $copied = $true
            break
        } catch {
            Start-Sleep -Milliseconds 80
        }
    }
    if ($copied) { $LblProgress.Text = T "Progress_Copied" }
    else { $LblProgress.Text = T "Progress_CopyBusy" }
})

$window.Add_Closed({
    $timer.Stop()
    if ($script:psInstance) {
        try { $script:psInstance.Stop() } catch {}
        try { $script:psInstance.Dispose() } catch {}
        $script:psInstance = $null
    }
    if ($script:runspace) {
        try { $script:runspace.Close() } catch {}
        try { $script:runspace.Dispose() } catch {}
        $script:runspace = $null
    }
    Get-ChildItem $env:TEMP -Filter 'pc_hm_ssd_bench_*.tmp' -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
    Get-ChildItem $env:TEMP -Filter 'pc_hm_bat_*.xml' -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
    Get-ChildItem "$env:windir\Temp" -Filter 'pc_hm_bat_*.xml' -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
})

[void]$window.ShowDialog()
} catch {
    [System.Windows.MessageBox]::Show((T "Err_UiInit" @($_.Exception.Message)), "PC Health Monitor v5.7.2 GLOBAL", "OK", "Error") | Out-Null
}
