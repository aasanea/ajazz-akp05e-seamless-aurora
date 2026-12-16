# ✨ AJAZZ AKP05E Seamless Aurora Compositor

<div align="center">

### Gap-Free `800×112` Touch-Strip & Synchronized `~10 FPS` Full-Device Animated Aurora for AJAZZ AKP05E
*A zero-firmware-mod, RAM-only C++ `SDLibrary1.dll` proxy that eliminates the three black vertical gaps on the AJAZZ AKP05E bottom LCD and drives a unified 48-frame animated aurora across all 10 upper keys and the full `800×112` touch-strip simultaneously — while keeping every stock plugin (`Audio %`, `Brightness`, `Profile`, `Page`, `OBS`, `Discord`) 100% live.*

**🇬🇧 English** | **[🇸🇦 النسخة العربية (Arabic README)](README.ar.md)**

<br/>

[![License: MIT](https://img.shields.io/badge/License-MIT-F59E0B?style=for-the-badge&logo=opensourceinitiative&logoColor=white&labelColor=0F172A)](LICENSE)
[![C++17 / MSVC x64](https://img.shields.io/badge/C%2B%2B17-MSVC%20x64-22D3EE?style=for-the-badge&logo=cplusplus&logoColor=white&labelColor=0F172A)](src/proxy.cpp)
[![Hardware](https://img.shields.io/badge/Device-AJAZZ%20AKP05E-A855F7?style=for-the-badge&logo=usb&logoColor=white&labelColor=0F172A)](docs/PROTOCOL.md)
[![Safety: RAM-Only](https://img.shields.io/badge/Safety-RAM--Only%20(Zero%20Flash)-10B981?style=for-the-badge&logo=shield&logoColor=white&labelColor=0F172A)](SECURITY.md)
[![Touch-Strip](https://img.shields.io/badge/Touch--Strip-800x112%20Zero%20Gaps-38BDF8?style=for-the-badge&labelColor=0F172A)](#-before-vs-after)
[![Performance](https://img.shields.io/badge/Synced%20FPS-9.14%20FPS%20All%2011%20LCDs-10B981?style=for-the-badge&labelColor=0F172A)](#-measured-hardware-benchmarks)
[![Platform](https://img.shields.io/badge/Platform-Windows%2010%20%2F%2011-0078D4?style=for-the-badge&logo=windows&logoColor=white&labelColor=0F172A)](#-quick-start)

<br/>

![AJAZZ AKP05E Synchronized 48-Frame Animated Aurora Demo](docs/media/hero-aurora-demo.gif)

</div>

---

## 📑 Table of Contents

- [🎯 Why This Exists — Before vs. After](#-why-this-exists--before-vs-after)
- [✨ Key Features](#-key-features)
- [🏗️ Architecture & Live Pipeline](#️-architecture--live-pipeline)
- [📊 Measured Hardware Benchmarks](#-measured-hardware-benchmarks)
- [🛡️ Zero-Brick Safety Architecture](#️-zero-brick-safety-architecture)
- [🚀 Quick Start (Turnkey Isolated Install)](#-quick-start-turnkey-isolated-install)
- [🎛️ Runtime Modes & Live Tuning](#️-runtime-modes--live-tuning)
- [🎨 Custom Backgrounds & Themes](#-custom-backgrounds--themes)
- [📚 Deep-Dive Documentation](#-deep-dive-documentation)
- [↩️ Instant Rollback](#️-instant-rollback)
- [📄 License & Disclaimer](#-license--disclaimer)

---

## 🎯 Why This Exists — Before vs. After

The AJAZZ AKP05E (`VID 0x0300`, `PID 0x3004`, `AKP05EV25` / `MBox-N4`) has a **single continuous `800×112` IPS display** behind its bottom touch-strip — proven every time the device boots its gap-free vendor splash logo.

However, the official Windows `Stream Dock AJAZZ` app renders the touch-strip as **four isolated `176×112` tiles** (`4 × 176 = 704 px`), permanently wasting **`96 px`** across **three black vertical gaps** and providing no native animated background support.

![Before vs After Seamless Touch-Strip Comparison](docs/media/before-vs-after.png)

This project solves **both limitations cleanly in user space**:

1. **Zero Black Gaps (`800×112` Full-Width Compositing):** Intercepts the four `176×112` bottom-slot JPEGs in `SDLibrary1.dll`, extracts every live icon and dynamic text overlay via pixel-delta keying, composites them onto a single unified `800×112` canvas at `x = (12, 212, 412, 612)`, and transmits the complete strip via volatile RAM (`slot=1`, `CRT\0\0BAT`).
2. **Unified `~10 FPS` Full-Device Animation:** Drives a synchronized `48`-frame periodic aurora wave across **all `10` upper `112×112` keys + the full `800×112` touch-strip** locked to the **exact same frame index** and committed atomically via a single `CRT\0\0STP` packet.

---

## ✨ Key Features

- **100% Gap-Free `800×112` Touch-Strip:** Completely eliminates the three vertical black gutters while centering all four dial labels directly above the physical rotary encoders.
- **Synchronized Full-Device Animation (`~9.14 FPS` Real Hardware Rate):** All `10` upper keys and the `800×112` bottom strip advance in atomic lockstep (`48` seamless periodic frames, zero phase drift, zero loop seam).
- **100% Live Plugin Preservation:** Real-time dynamic overlays (`MASTER 50%`, `MUSIC 24%`, `MUTED`, `BRIGHTNESS`, `PROFILE`, `PAGE`, OBS/Discord/System Monitor indicators) are extracted dynamically via pixel-delta keying (`alpha = clamp((diff - 12) / 36, 0, 1)`) and composited over the moving aurora without touching any plugin.
- **Zero-Backlog Self-Pacing (`SDDevice + 0x138`):** Reads the exact `SDDevice::pending_queue_bytes` counter before queuing the next frame, guaranteeing zero HID queue buildup, zero tail-MCU rainbow macroblock corruption, and instant button/dial responsiveness.
- **Zero `Program Files` Modification & Zero Vendor Binaries Redistributed:** Mirrors the user's own installed app into `%LOCALAPPDATA%\AJAZZ-Seamless`, generates `exports.h` locally from the user's own `SDLibrary1.dll` (`1,275` PE-forwarded exports + `3` hooks), and keeps `Program Files` 100% signed and untouched.
- **Runtime Mode Switching Without Recompiling:** Toggle `ANIM_FULL`, `ANIM_STRIP`, `STATIC`, or `BYPASS` (plus custom `FPS` and `UPPER_PER_TICK`) via `aurora\mode.txt` or `scripts\switch-mode.ps1`.

---

## 🏗️ Architecture & Live Pipeline

```mermaid
flowchart LR
    APP["Stream Dock AJAZZ.exe<br/>(All Stock Plugins & Live Overlays)"]
    HOOK["SDLibrary1.dll Proxy (src/proxy.cpp)<br/>3 Hooked Exports · 1,275 Forwarded"]
    KEY["Pixel-Delta Keying<br/>Slots 1..4 (176×112) & 6..15 (112×112)"]
    PACK["48-Frame Periodic Aurora Pack<br/>RAM-Cached RGB24 (Zero Disk I/O)"]
    PACE["USB Queue-Drain Self-Pacer<br/>Polls SDDevice + 0x138 == 0"]
    ORIG["SDLibrary1_orig.dll<br/>(Unmodified Vendor Library)"]
    HID["USB HID Output Reports<br/>RAM-Only BAT (0x05) + Atomic STP (0x0D)"]
    HW["AJAZZ AKP05E Hardware<br/>10 Upper Keys + 800×112 Gap-Free LCD"]

    APP -->|"appendSendData / addClearAllCommand"| HOOK
    HOOK -->|"Decode Rot180 JPEG → Upright RGB24"| KEY
    PACK -->|"Synchronized Frame f ∈ [0..47]"| KEY
    KEY -->|"GDI+ Rot180 Baseline JPEG (~35.4 KB/frame)"| PACE
    PACE -->|"10 Upper Keys + 1 Strip (slot=1) + 1 STP"| ORIG
    ORIG --> HID --> HW
```

For full binary ABI details (`ImageStruct` `0x60` layout, `Qt5Core` `QByteArray` refcount-safe cloning, `DllMain` OS Loader-Lock safety, and `MCU row 0` tail-corruption forensics), see **[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)** and **[docs/PROTOCOL.md](docs/PROTOCOL.md)**.

---

## 📊 Measured Hardware Benchmarks

Verified on physical **AJAZZ AKP05E** (`VID 0x0300`, `PID 0x3004`, firmware `V3.AKP05E.01.007`, `Stream Dock AJAZZ 3.10.191.0421`):

| Metric | Measured Production Result | Notes |
| :--- | :--- | :--- |
| **Sustained Full-Device Frame Rate** | **`9.14 FPS`** (target `10 FPS`) | All `10` upper keys + `800×112` strip locked to exact same frame |
| **Loop Continuity** | **`48` frames** (`max_abs_diff ≤ 5`) | `frame 47 → frame 00` mathematically seamless (`phase = 2πf/48`) |
| **Bottom Strip JPEG (`800×112`)** | **`~8.5 KB`** (`q=74`, fallback `q=62`) | Well below the `65,535 B` 16-bit `BAT` packet ceiling |
| **All 10 Upper Keys Combined (`112×112`)** | **`~26.8 KB`** (`~2.68 KB`/key, `q=62`) | Crisp legibility on physical LCD keys |
| **Total USB Payload / Frame** | **`~35.4 KB`** (`~324 KB/s` sustained) | Zero USB HID saturation |
| **Frame Build Time (`avg_build_ms`)** | **`0.0 – 0.6 ms`** | Pure C++ `/O2` RGB24 keying + GDI+ encode |
| **USB Queue Drain Wait (`avg_drain_ms`)** | **`0.0 ms`** | Verified `SDDevice + 0x138` stays drained |
| **Backpressure / HID Errors** | **`0`** across **`29,200+` frames** | Continuous multi-hour hardware soak test |
| **Memory Footprint (48 Raw Frames)** | **`~31 MB` RAM** | Zero disk I/O during playback |

---

## 🛡️ Zero-Brick Safety Architecture

| Property | This Project (Safe) | Unsafe Flash / Firmware Mods |
| :--- | :--- | :--- |
| **Device Memory Target** | **Volatile RAM framebuffer ONLY** (`CRT\0\0BAT` + `CRT\0\0STP`) | Permanent SPI Flash (`BGPIC`, `BGCLE`, firmware patch) |
| **Flash Wear / Brick Risk** | **Zero** — power-cycling restores stock boot logo immediately | Repeated writes wear Flash; bad write can brick |
| **`Program Files` Installation** | **100% Untouched & Signed** (mirrored to `%LOCALAPPDATA%\AJAZZ-Seamless`) | Overwrites signed system binaries |
| **Vendor Binaries in Repo** | **None** — `exports.h` generated locally from your own install | Redistributes proprietary DLLs |
| **Rollback Time** | **< 5 seconds** (`.\scripts\uninstall.ps1`) | Requires reinstall / re-flash |

Read our full security policy in **[SECURITY.md](SECURITY.md)**.

---

## 🚀 Quick Start (Turnkey Isolated Install)

### Prerequisites

1. **Windows 10 / 11 (x64)** with official **Stream Dock AJAZZ Global** installed (`C:\Program Files (x86)\Stream Dock AJAZZ Global`).
2. **Visual Studio Build Tools 2022 / 2026** (C++ x64 Desktop Build Tools — `cl.exe`, `link.exe`, `dumpbin.exe`).
3. **Python 3.10+** with `Pillow` and `numpy`:
   ```powershell
   pip install pillow numpy
   ```

### 1-Command Installation

```powershell
git clone https://github.com/aasanea/ajazz-akp05e-seamless-aurora.git
cd ajazz-akp05e-seamless-aurora

# Close the official Stream Dock AJAZZ tray app first, then run:
powershell -ExecutionPolicy Bypass -File .\scripts\install.ps1
```

**What `install.ps1` does automatically:**
1. Mirrors `C:\Program Files (x86)\Stream Dock AJAZZ Global` → `%LOCALAPPDATA%\AJAZZ-Seamless` (**never writes to `Program Files`**).
2. Renames the mirrored `SDLibrary1.dll` → `SDLibrary1_orig.dll`.
3. Runs `tools\gen_exports.py` on your original DLL to generate `exports.h` (`1,278` exports) and compiles `src\proxy.cpp` via `scripts\build.ps1`.
4. Generates all `48` synchronized aurora frames (`98` raw RGB24 files) into `%LOCALAPPDATA%\AJAZZ-Seamless\aurora\frames\`.
5. Launches `%LOCALAPPDATA%\AJAZZ-Seamless\Stream Dock AJAZZ.exe` detached and verifies live `[HEARTBEAT]` output in `aurora\trace.log`.

> **Tip for Best Gap-Free Visuals on Your Profiles:**  
> To remove the dark card borders inside Stream Dock's own button tiles, export full-bleed matching slices with:
> ```powershell
> python .\tools\generate_aurora.py --out "%LOCALAPPDATA%\AJAZZ-Seamless\aurora\frames" --tile-pack .\my-tiles
> ```
> Then assign the `176×112` slices (`slot_0..3.png`) to your bottom `y=0` touch-strip buttons in Stream Dock.

---

## 🎛️ Runtime Modes & Live Tuning

Switch modes at any time **without recompiling** using `scripts\switch-mode.ps1` (or by editing `%LOCALAPPDATA%\AJAZZ-Seamless\aurora\mode.txt`):

| Mode | Default `FPS` | `UPPER_PER_TICK` | Behavior |
| :--- | :---: | :---: | :--- |
| **`ANIM_FULL`** *(default)* | `10` | `10` | Full-device atomic synchronized animation (`10` upper keys + `800×112` strip) |
| **`ANIM_STRIP`** | `12` | `0` | Ultra-smooth `12 FPS` animated bottom strip; upper keys static passthrough |
| **`STATIC`** | `0` | `0` | Static gap-free `800×112` seamless strip (zero animation thread) |
| **`BYPASS`** | `0` | `0` | Instant kill-switch — passes all original packets untouched to `SDLibrary1_orig.dll` |

```powershell
# Full-device synchronized animation (default)
.\scripts\switch-mode.ps1 -Mode ANIM_FULL -Fps 10 -UpperPerTick 10

# Bottom 800x112 touch-strip animated only (12 FPS), upper keys static
.\scripts\switch-mode.ps1 -Mode ANIM_STRIP -Fps 12

# Gap-free static touch-strip (zero background animation)
.\scripts\switch-mode.ps1 -Mode STATIC

# Instant passthrough bypass
.\scripts\switch-mode.ps1 -Mode BYPASS
```

---

## 🎨 Custom Backgrounds & Themes

`tools/generate_aurora.py` works out of the box with its built-in procedural aurora, **or** you can animate your own custom `600×240` upper background and `800×112` bottom strip image:

```powershell
python .\tools\generate_aurora.py `
  --upper-bg .\path\to\my_600x240_upper.png `
  --strip-bg .\path\to\my_800x112_strip.png `
  --out "%LOCALAPPDATA%\AJAZZ-Seamless\aurora\frames" `
  --preview-gif .\preview.gif
```

Because the proxy computes `diff = |incoming_pixel - static_ref_pixel|` against `ref_strip_800x112.raw` and `ref_upper_560x224.raw`, regenerating the pack with your custom theme automatically updates both the animation frames **and** the live keying references.

---

## 📚 Deep-Dive Documentation

| Document | Contents |
| :--- | :--- |
| **[README.ar.md](README.ar.md)** | Complete Arabic edition of this guide (النسخة العربية الكاملة) |
| **[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)** | `ImageStruct` `0x60` binary layout, `Qt5Core` ABI cloning, `SDDevice + 0x138` self-pacing, `DllMain` Loader-Lock safety, `MCU row 0` forensics |
| **[docs/PROTOCOL.md](docs/PROTOCOL.md)** | AJAZZ AKP05E (`0x0300:0x3004`) USB HID 1025-byte report layout, `BAT` (`0x05`), `STP` (`0x0D`), wire slot map |
| **[docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md)** | MSVC detection, Windows Defender exclusions for self-compiled DLLs, firmware variants, log diagnostics |
| **[SECURITY.md](SECURITY.md)** | RAM-only safety guarantees, threat model, responsible disclosure |
| **[CONTRIBUTING.md](CONTRIBUTING.md)** | Coding standards, testing new Mirabox/Ajazz models, PR checklist |

---

## ↩️ Instant Rollback

Return to the untouched official `Program Files` app in one command:

```powershell
# Stop isolated instance and launch untouched official Program Files app
.\scripts\uninstall.ps1

# Or stop, delete %LOCALAPPDATA%\AJAZZ-Seamless completely, and launch official app
.\scripts\uninstall.ps1 -RemoveFiles
```

---

## 📄 License & Disclaimer

Released under the **[MIT License](LICENSE)** © 2026 **Abdullah Alsanea ([@aasanea](https://github.com/aasanea))**.

> **Disclaimer:** This is an independent community open-source project and is not affiliated with, endorsed by, or supported by AJAZZ, Mirabox, or HotSpot. All trademarks belong to their respective owners. No proprietary vendor binaries are distributed in this repository.
