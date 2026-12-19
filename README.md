![Dashboard](screenshot.jpg)
# PC Health Monitor `v5.7.2 GLOBAL`

![Platform](https://img.shields.io/badge/Platform-Windows%2011%20%7C%2010-0078D6?style=flat-square&logo=windows)
![Architecture](https://img.shields.io/badge/Single--File-Batch%20%2B%20PowerShell%20%2B%20WPF%20%2B%20C%23-2563EB?style=flat-square)
![Mode](https://img.shields.io/badge/Mode-Read--Only%20%E2%80%A2%20Zero--Bloat-16A34A?style=flat-square)
![Languages](https://img.shields.io/badge/UI%20%26%20Reports-EN%20%7C%20RU%20(Zero--Rescan)-7C3AED?style=flat-square)

**PC Health Monitor** is a portable, single-file hardware, kernel, and Windows 11 diagnostic utility wrapped in a modern dark WPF interface. It performs a comprehensive 12-module system audit strictly in **Read-Only mode**—without modifying system files, registry tweaks, or disabled services—and pairs raw telemetry with an optional, **0-byte-on-disk in-memory Neural AI Analyst**.

---

## Key Highlights

* **Single-File & Portable:** Zero installation, zero external runtimes, drivers, or DLLs. Ships as a self-contained `.bat` file embedding WPF/XAML UI, PowerShell telemetry collectors, and native C# Win32/IOCTL helpers compiled purely in RAM.
* **Strictly Read-Only & Zero-Bloat:** Uses non-destructive verification (`DISM /ScanHealth`, `DISM /AnalyzeComponentStore`, `SFC /verifyonly`). Automatically purges temporary benchmark buffers (64 MB Direct I/O), battery XML reports (stored in a Latin-safe `C:\Windows\Temp` path to support non-ASCII Windows usernames), and fresh DISM/SFC/CBS log growth created during the scan.
* **Tweak-Aware Diagnostics:** Automatically detects intentionally optimized/custom Windows builds (disabled telemetry, Defender, Windows Update, VBS/HVCI, Hibernation, `SysMain`, `MPO`, `testsigning`, Spectre/Meltdown mitigations, custom power plans, or `bcdedit` kernel timers). Intentional tweaks are labeled `OK (Tweaked)` instead of triggering false alarms, while hardware faults are always evaluated strictly.
* **Smart 14-Day Traffic Light (48h / 14d):** Filters Event Logs to the last 14 days so legacy one-off glitches never lock cards into permanent red alerts. Separates fresh/burst faults (`<=48h` → **Critical**) from isolated older events (`2–14d` with timestamps → **Warning**) and currently healthy subsystems (**OK**). Displays `100+` / `200+` / `1000+` when query caps are reached.
* **Bilingual Live Switching (`🌐 RU | EN` — Zero-Rescan):** Auto-detects OS UI language at launch and lets you toggle English/Russian on the fly. All 12 cards, active filters, full logs, and the AI Analyst report re-render instantaneously from in-memory data without re-running hardware or Event Log queries.
* **Interactive Card Filtering:** Click any of the 12 dashboard cards to filter the detailed log down to that specific module `[1/12]–[12/12]`. Click again or hit **Show All** to return to the full report.

---

## 12 Diagnostic Modules

| # | Module | What It Checks (Read-Only) |
| :-: | :--- | :--- |
| **1** | **SSD, TRIM, 4K & NTFS** | P/E & TBW endurance wear % (filters fake `0%` wear on budget SATA/RAID controllers with `>1,000 h`), power-on hours, temperatures, corrected vs. uncorrectable R/W errors, SMART `PredictFailure`, **raw NVMe SMART** via `IOCTL_STORAGE_QUERY_PROPERTY` (Log Page `0x02`: `CriticalWarning`, `MediaErrors`, `AvailableSpare`, `TBW`), **raw SATA SMART** (`Reallocated 0x05`, `Pending 0xC5`, `Uncorrectable 0xC6`, `UDMA CRC 0xC7` with per-disk isolation), NVMe PCIe Gen/Lane bottleneck check, NTFS/ReFS TRIM status, **4K Alignment** (real filesystems only—skips MSR `17408`, EFI, OEM/Recovery), **EFI & WinRE free space audit** (`<50 MB` update risk), NTFS Dirty Bit (`fsutil dirty query`), storage/NTFS EventLog errors (`disk`, `stornvme`, `storahci`, `Ntfs` Level 1–3), and an optional **unbuffered 64 MB Direct I/O speed & write-verify benchmark** (Seq R/W Q1T1, Random 4K IOPS & latency). |
| **2** | **CPU, Microcode & WHEA** | CPU model, cores/threads, clocks, load, **microcode revision** (`Update Revision` with `Previous Update Revision` fallback) + BIOS date (flags outdated Intel 13th/14th Gen desktop microcode `< 0x12B`), hardware **MBEC** detection, **kernel latency snapshot** (`% DPC Time` & `% Interrupt Time`), ACPI ThermalZone temp, **Power/ACPI limit events (`ID 37`)**, emergency hardware thermal shutdowns (**`Kernel-Power 86/87/88`**), and WHEA classification (uncorrectable `ID 18/46`, corrected `ID 19`, and PCIe AER storms `ID 17`). |
| **3** | **GPU, Win11 Stack, PCIe & Displays** | Multi-GPU status & driver dates (hybrid iGPU Code 22 aware), **Microsoft Basic Display Adapter (`basicdisplay.sys`)** detector, PCIe lane width bottleneck detection (`x16` vs. dropped `x1`/`x4`, laptop-aware), `nvidia-smi` telemetry (temp, clocks, VRAM, power, hardware thermal throttling, NVML PCIe link, Optimus sleep wake-up), universal WDDM performance counters (AMD / Intel / NVIDIA), **Windows 11 Gaming Stack** (`HAGS`, `MPO`, `Game Mode`, `VRR`, Windowed Flip Model), **`TdrLevel=0`** disabled recovery check, strict GPU driver fault filter (`Display 4101` TDR, `nvlddmkm 14/153`, AMD & Intel drivers), **silent Windows Update GPU driver overwrite** detector, `LiveKernelReports` GPU/WATCHDOG dump scan, and native WinAPI **display refresh rate audit** (detects high-Hz panels stuck at 60 Hz & mixed-Hz multi-monitor setups). |
| **4** | **RAM, Channels, XMP & Leaks** | Capacity, utilization, DIMM details, **Hardware Reserved RAM** audit (installed physical vs. OS usable RAM), **channel topology** (`Single / Dual / Quad Channel`), honest **JEDEC vs. XMP/EXPO** detection (laptop/SO-DIMM/LPDDR aware), **Memory Compression** & `SysMain` status, Pagefile size/mode (`System Managed` vs. `Manual` vs. `Disabled`) paired with freshness-aware `OOM ID 2004`, `Non-Paged Pool` / `Paged Pool` driver leak detection, and a native Win32 **Handle / GDI / USER object leak scanner** (`GetGuiResources`, `<180K` baseline & `>=15,000` per-process flag) with Top-3 processes. |
| **5** | **Silent Crashes & API Overlays** | 14-day audit of silent `Application Error` (`ID 1000`) & `Application Hang` (`ID 1002`) with **faulting DLL forensics** (traces crashes to GPU driver, overlay hook, or OEM audio APO DLLs), Top-3 unstable processes (Critical reserved strictly for core Windows processes; third-party apps stay Warning), plus a **concurrent graphics overlay/API hook detector** (RTSS/MSI Afterburner, Discord, NVIDIA Overlay, Steam, Overwolf, OBS, AMD, Intel, Xbox Game Bar, Medal/SteelSeries). |
| **6** | **Battery, Power, Sleep & Uptime** | Exact design vs. full-charge capacity (mWh), wear %, and cycle count via temporary XML `powercfg /batteryreport` (with WMI fallback & non-ASCII username support), active power plan (flags throttled Power Saver), Fast Startup status & true kernel uptime (`>=14d` reboot reminder), **Sleep Mode** (`Modern Standby S0` vs. `Classic S3`), and active sleep/wake blockers (`powercfg /requests`). |
| **7** | **BIOS, RTC/CMOS, BSOD & Minidump** | Motherboard & BIOS version/date, platform features (`TPM 2.0`, `Secure Boot`, `Resizable BAR`, `VT-x / AMD-V`), **smart RTC/CMOS audit** (separates 30/60-min timezone conflicts from real BIOS-date/epoch resets and drift with independent timestamps, laptop-aware), deduplicated **BSOD BugCheck** decoding (25+ stop codes), **XML `Kernel-Power 41` breakdown** (separates BSOD-linked events, forced power-button resets / Modern Standby S0 hangs, and pure sudden power cuts), `LiveKernelReports` silent kernel dump scan, and a native **Minidump (`.dmp`) parser** (`MDMP` streams + `PAGEDU64` BugCheck parameters & suspect `.sys` drivers). |
| **8** | **Network & PnP** | Device Manager errored/degraded PnP devices, physical NIC Link Speed (flags wired Ethernet capped at `<=100 Mbps` or Half-Duplex), **Wi-Fi power-saving link throttle detector** (`MIMO SMPS` / Allow Power-Off on high-speed ac/ax/be adapters), **MTU**, **discarded/errored packet counters**, **Energy-Efficient Ethernet (EEE)**, **TCP Window Auto-Tuning** check, **system proxy** & virtual adapter audit (`TUN/TAP/WireGuard/VPN`), direct DNS resolver latency (ms), and native **20-packet fast ping** (`Min/Avg/Max/Jitter/Loss`) to both the **physical router gateway** (bypassing VPN TUN interfaces) and `1.1.1.1`. |
| **9** | **Security, HVCI, BitLocker & Updates** | Windows Defender & 3rd-party AV (`SecurityCenter2`), **Core Isolation (HVCI / VBS)** with MBEC-aware FPS impact notice (~1–2% on Intel 8th Gen+ / Ryzen 3000+ vs. 5–10% on legacy CPUs), **BitLocker / Device Encryption** audit (software vs. hardware eDrive 4K SSD impact & recovery key reminder), **driver signature enforcement** (`testsigning` / `nointegritychecks`), latest installed OS update, Windows Update status, and driver auto-update policy. |
| **10** | **WMI, PerfOS & VSS** | Read-only `winmgmt /verifyrepository`, `PerfOS` counter health check, System Restore points count & date, and 14-day VSS error audit (recognizes background VSS noise as benign when System Restore is disabled). |
| **11** | **WinSxS & Pending Reboot** | Registry audit for `CBS RebootPending`, `WU RebootRequired`, `PendingFileRenameOperations`, `WinSxS\Temp` size, and `DISM /AnalyzeComponentStore` (actual component store size, backups, cache, cleanup recommendation—no false warnings when DISM reports `Cleanup Recommended: No`). |
| **12** | **Windows Integrity (DISM / SFC)** | Read-only `DISM /ScanHealth` + `SFC /verifyonly` with automatic `CBS.log` extraction of modified files, followed by Zero-Bloat cleanup of temporary artifacts generated during the scan. |

---

## Optional In-Memory AI Analyst (`HealthAiEngine`)

Available on demand via the **AI Analyst** button (or enabled automatically via **Auto AI Verdict**), `HealthAiEngine` runs a lightweight embedded C# neural model entirely in RAM (**0 bytes written to disk**, no internet/API calls):

* **MLP Risk Engine:** 24 normalized telemetry inputs → 12 hidden neurons → 5 isolated risk vectors (**Hardware**, **Data**, **Stability**, **Performance**, **OS**) + overall **AI Health Score (0–100)** and **Audit Coverage %** (caps scores honestly when fast mode skips DISM/SFC or SSD benchmark).
* **Hardware Persona Auto-Profiler:** Automatically adapts thresholds for *Gaming Laptop*, *Office Laptop*, *Gaming Desktop*, *Workstation*, or *Home/Office Desktop*.
* **OS Gaming Readiness (0–100):** Evaluates OS configuration and system bottlenecks (Dual-Channel RAM, XMP/EXPO, Pagefile headroom, HVCI/MBEC, Power Saver, display refresh rate, PCIe lane width, WHEA ID 17, DPC latency, TDR, local LAN packet loss, Wi-Fi power saving, TCP Auto-Tuning, and ReBAR)—independent of raw GPU/CPU horsepower.
* **Cascading Forensics & Noise Filter:** Correlates root causes across subsystems (unstable RAM corrupting apps/NTFS, Fast Startup "dirty uptime", `TdrLevel=0` lockups, thermal trip vs. PSU power loss, SATA cable CRC vs. NAND degradation, software BitLocker 4K drop, and local LAN vs. ISP/VPN latency) while filtering benign log noise.
* **4-Phase Triage Playbook & 6–12 Month Forecast:** Orders copy-pasteable repair/tuning commands safely across **Phase 1** (Data Rescue & Hardware Stabilization), **Phase 2** (Clean Reboot & Driver Baseline), **Phase 3** (OS & Filesystem Repair, with safety guards if RAM/SSD is unstable), and **Phase 4** (Optimization, Network & FPS), plus per-disk SSD, battery, and OS stability forecasts.

---

## Safe Maintenance & Reporting Tools

* **Clean Temp & CBS:** Safely clears `%TEMP%` (excluding the active script), `C:\Windows\Temp`, archived `CbsPersist_*` files, and `dism.log` without touching `WinSxS`, personal files, apps, registry, or system tweaks.
* **Save Report / Copy Log:** Always exports the complete diagnostic report (including the AI Analyst block if opened) in the currently selected language (`EN` or `RU`), even while an individual card filter is active.

---

## Quick Start

1. Download and extract `PC_Health_Monitor_v5.7.2_GLOBAL.bat` from the latest release (do not run directly from inside a `.zip` archive).
2. Double-click `PC_Health_Monitor_v5.7.2_GLOBAL.bat` and accept the UAC Administrator prompt (required for SMART/NVMe IOCTL, Event Logs, `powercfg`, `fsutil`, DISM, and SFC).
   > **Note on Windows SmartScreen:** Because this is an unsigned open-source batch script, SmartScreen may display a warning on first launch. Click **More info → Run anyway** (or inspect the plain-text source code in any editor first).
3. Click **Start Diagnostics** (uncheck `DISM + SFC + WinSxS` for a fast ~5–10 second hardware & log audit).
4. Click any card to inspect its dedicated section, click **AI Analyst** for the neural correlation verdict, or press **`🌐 RU | EN`** in the top bar to switch languages instantly.

---

## Requirements

* **OS:** Windows 10 / Windows 11 (64-bit)
* **Runtime:** Built-in Windows PowerShell 5.1 & .NET Framework 4.x (pre-installed on all Windows 10/11 systems)
* **Privileges:** Administrator (auto-elevates via UAC)
* **Network:** Optional (used only for DNS latency and gateway/`1.1.1.1` ping checks; all core diagnostics and AI analysis run 100% offline)

---

## License

MIT License — free to use, inspect, modify, and share.
