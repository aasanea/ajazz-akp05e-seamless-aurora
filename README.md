<div align="center">

# ⚡ AJAZZ AKP05E — Seamless Aurora

### A gap-free 800×112 touch-strip compositor with a synchronized 48-frame aurora for the ten upper keys

*One continuous animated surface across the whole deck — RAM-only, zero flash writes, zero changes to the official install.*

[![Release: v1.0.0](https://img.shields.io/badge/Release-v1.0.0-6366F1?style=for-the-badge&logo=github&logoColor=white&labelColor=0F172A)](https://github.com/aasanea/ajazz-akp05e-seamless-aurora/releases/tag/v1.0.0)
[![License: MIT](https://img.shields.io/badge/License-MIT-F59E0B?style=for-the-badge&logo=opensourceinitiative&logoColor=white&labelColor=0F172A)](LICENSE)
[![C++17 / MSVC x64](https://img.shields.io/badge/C++17-MSVC%20x64-38BDF8?style=for-the-badge&logo=cplusplus&logoColor=white&labelColor=0F172A)](#-requirements)
[![RAM-Only Zero Flash](https://img.shields.io/badge/RAM--Only-Zero%20Flash%20Writes-10B981?style=for-the-badge&labelColor=0F172A)](#-safety-first-zero-brick-architecture)
[![800x112 Gap-Free](https://img.shields.io/badge/800x112-Gap--Free-22D3EE?style=for-the-badge&labelColor=0F172A)](#-before-vs-after)
[![~10 FPS Synced](https://img.shields.io/badge/~10%20FPS-Synced-A855F7?style=for-the-badge&labelColor=0F172A)](#-measured-hardware-benchmarks)
[![Windows 10/11](https://img.shields.io/badge/Windows%2010%2F11-x64-0078D4?style=for-the-badge&logo=windows&logoColor=white&labelColor=0F172A)](#-requirements)

**[🇸🇦 النسخة العربية (Arabic README)](README.ar.md)**

</div>

![AJAZZ AKP05E — Seamless Aurora animation demo](docs/media/hero-aurora-demo.gif)

---

## 📑 Table of Contents

- [Before vs. After](#-before-vs-after)
- [Real Hardware Captures](#-real-hardware-captures)
- [Features](#-features)
- [Architecture & Live Pipeline](#-architecture--live-pipeline)
- [Measured Hardware Benchmarks](#-measured-hardware-benchmarks)
- [Safety First: Zero-Brick Architecture](#-safety-first-zero-brick-architecture)
- [Quick Start](#-quick-start)
- [Runtime Modes](#-runtime-modes)
- [Custom Theme Guide](#-custom-theme-guide)
- [Requirements](#-requirements)
- [Documentation](#-documentation)
- [Disclaimer](#-disclaimer)
- [Credits & License](#-credits--license)

---

## 🖼️ Before vs. After

![Stock four-tile strip with black gaps versus the seamless 800x112 compositor](docs/media/before-vs-after.png)

The official layout addresses the bottom touch strip as **four independent
176×112 tiles**. Four tiles cover 704 px of an 800-px strip, so **96 px is never
painted** — that is the 3 × 32 px black seams you see between the tiles, and no
plugin setting can remove them, because each tile is a separate image with its
own opaque bounds.

This project takes a different route. A proxy DLL sits in front of the vendor
library, captures the plugin's live tiles as they are drawn, keys them over a
pre-rendered 48-frame aurora, and pushes **one 800×112 image to slot 1** — the
full-width strip region. The seams do not get "filled": the whole strip becomes a
single continuous picture, and the tiles you see are your live plugin content
composited on top of it.

| | Stock runtime | Seamless Aurora |
| :--- | :--- | :--- |
| Strip addressing | 4 × 176×112 tiles on slots 1–4 | **1 × 800×112** on slot 1 |
| Painted width | 704 px | **800 px** |
| Unpainted gaps | 96 px (3 black seams) | **0 px** |
| Animation | per-tile, independent | **48 frames, one commit per tick** |
| Upper keys | plugin faces only | plugin faces + aurora background, keyed |
| Live overlays (`50%`, `24%`, `MUTED`, `PROFILE`, `PAGE`) | drawn by the plugin | **kept live**, keyed per pixel |
| Persistence | flash artwork | **RAM only — nothing persisted** |
| Vendor install | — | **untouched** |

**Your live content is not replaced.** Every pixel of a plugin tile is compared
against the reference background for that region. Where the plugin painted
something that differs from the background, that pixel wins, with an alpha ramp
between a difference of 12 and 48 so anti-aliased text stays smooth. Where the
plugin painted nothing (or painted its own black fill), the animated aurora shows
through. Percentages, mute state, page names and profile badges keep updating at
plugin speed, on top of a moving background.

---

## 📸 Real Hardware Captures

Captured directly from a physical **AJAZZ AKP05E** unit and the live running `SDLibrary1.dll` compositor buffers (EXIF-stripped, zero mockup overlays):

### Physical Hardware (Before) vs. Live `800×112` Proxy Frame (After)

![Real AJAZZ AKP05E hardware before photo vs live 800x112 SDLibrary1.dll proxy output](docs/media/live-hardware-strip-proof.png)

### Live Full-Device Synchronized Compositor Loop (`10` Upper Keys + `800×112` Strip)

![Live AJAZZ AKP05E synchronized aurora capture across 10 upper keys and seamless 800x112 strip](docs/media/live-device-aurora.gif)

---

## ✨ Features

- **Gap-free 800×112 strip** — the four stock bands are composed into one image
  addressed at slot 1; the 96 px of dead space becomes animated background.
- **Synchronized 48-frame loop** — the strip and all ten upper keys are encoded
  from the same frame index and latched by a single commit, so the wave crosses
  from the strip up into the keypad as one surface.
- **Pixel-delta keying** — live plugin artwork (values, labels, mute state, page
  and profile badges) survives on top of the animation, with a soft alpha ramp
  instead of a hard threshold.
- **Zero flash writes** — only volatile `BAT` (RAM image) and `STP` (commit)
  packets are ever emitted. `BGPIC` / `BGCLE`, the persistent-storage commands,
  are never constructed anywhere in the source.
- **Zero-brick by construction** — no firmware, no vendor tree writes, no
  modifications to `Program Files`. Rollback is stopping an app and deleting a
  folder.
- **Self-pacing off the hardware** — the loop reads the device's pending-queue
  byte counter (`SDDevice + 0x138`) and paces itself to whatever the USB bus
  actually drains, instead of sleeping against a fixed timer.
- **Priority dirty-key flush** — button presses and page switches repaint
  immediately on the current frame rather than waiting for the next frame
  boundary.
- **Four runtime modes** — `ANIM_FULL`, `ANIM_STRIP`, `STATIC`, `BYPASS`, plus
  live `FPS` and `UPPER_PER_TICK` overrides, all through one text file.
- **Turnkey, isolated installer** — mirrors the official app into
  `%LOCALAPPDATA%\AJAZZ-Seamless`, builds the proxy against your own copy of the
  vendor DLL, generates all 98 frame assets, and launches the isolated instance.
- **Procedural theme generator** — a 48-frame obsidian/teal/cyan/violet aurora
  with no external images required, and optional hooks for your own 800×112 and
  560×224 backgrounds.
- **Portable** — every runtime asset is resolved relative to the proxy DLL's own
  directory, so the install can live anywhere.
- **Readable diagnostics** — one plain-text log with a periodic `[HEARTBEAT]`
  line (frame rate, payload sizes, build time, drain wait, backpressure count).

---

## 🏗️ Architecture & Live Pipeline

```mermaid
flowchart LR
    A["Stream Dock AJAZZ.exe"] --> B["SDLibrary1.dll<br/>proxy · 1,278 exports, 3 hooked"]
    B --> C["pixel-delta keying<br/>+ 48-frame aurora"]
    C --> D["SDDevice + 0x138<br/>queue-drain self-pacing"]
    D --> E["SDLibrary1_orig.dll"]
    E --> F["USB HID<br/>BAT (type 5) / STP (type 13)"]
    F --> G["AJAZZ AKP05E<br/>5x2 keys + 800x112 strip"]
    B -.->|"1,275 pass-through exports"| E
```

**How a tick works**

1. The official runtime hands its 176×112 strip tiles and 112×112 key images to
   `SDDevice::appendSendData`. The proxy intercepts those three entry points; the
   other 1,275 exports are forwarded straight to the renamed vendor DLL through
   the PE export table.
2. Each incoming JPEG is decoded, rotated back upright, and classified by its
   wire slot into a foreground buffer.
3. On a tick, the compositor keys the stored foregrounds over the current frame
   of the 48-frame pack (soft alpha ramp for differences 12→48, pure-black corner
   mask on the keys), flips 180° for the panel's physical orientation, and
   encodes baseline JPEG through GDI+.
4. Before drawing, the loop polls `SDDevice + 0x138` — the pending-queue byte
   counter decremented by the runtime's own HID writer — until it reads zero, so
   a new frame is never queued on top of an undrained one.
5. The tick emits the ten key packets and the strip packet, waits ~2 ms for the
   last MCU row to land, then emits exactly **one** `STP` commit. Incoming commits
   from the runtime are swallowed while the compositor owns commits, so nothing
   can present a half-updated deck.
6. The vendor DLL's HID writer serializes the queue onto the wire. Nothing in
   this project speaks USB or touches firmware.

Deeper reading: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for the module
model, the `ImageStruct` (`0x60`-byte) layout, lock discipline and the loader-lock
rule; [docs/PROTOCOL.md](docs/PROTOCOL.md) for the packet format, slot map,
180° JPEG geometry and size ceilings.

---

## 📊 Measured Hardware Benchmarks

Measured on the reference AKP05E deck with the official app running from the
isolated mirror, `ANIM_FULL` defaults (10 FPS target, all 10 keys + strip per
tick), 48-frame loop, Windows 11 x64.

| Metric | Measured | Notes |
| :--- | :---: | :--- |
| Sustained frame rate | **9.14 FPS** | all 11 displays updated per frame; paced by USB drain, not by the timer |
| Payload per frame | **~35.4 KB** | strip ~8–9 KB + 10 keys ~2.6 KB each |
| Bandwidth | **~323 KB/s** | 35.4 KB × 9.14 FPS |
| Tick build time | **0.2 ms** | compose + GDI+ JPEG encode + enqueue, averaged |
| Queue-drain wait | **0.0 ms** | mean `avg_drain_ms` — the loop is waiting on the bus, not on itself |
| Sustained soak stability | **331,300+ frames** | verified continuous live hardware run (~10 h at locked `9.14 FPS`, zero crashes, zero steady-state backpressure) |
| Commits per tick | **1** | single `STP`, no raw commit leaks |
| Flash writes | **0** | no `BGPIC` / `BGCLE` emitted at any point |
| Resident frame pack | ~31 MB | 48 × 268,800 B + 48 × 376,320 B |

Frame rate is self-paced and will settle wherever your bus settles: on the
reference machine the USB pipe sustains ~9.1 FPS for 11 images, so the loop sits
just under the 10 FPS target with a zero drain wait. On a hub shared with other
HID traffic it lands lower and `avg_drain_ms` rises — that is the signal to move
to `ANIM_STRIP` or lower `-UpperPerTick`.

The same numbers are visible live in `aurora\trace.log`:

```text
[HEARTBEAT] rendered_frames=29000 frame=24 target_fps=10 real_fps=9.14 upper_per_tick=10 strip_jpg=8640 upper_bytes=26840 upper_sent=10 avg_build_ms=0.2 avg_drain_ms=0.0 backpressure=0
```

---

## 🛡️ Safety First: Zero-Brick Architecture

The panel accepts a persistent background command (`BGPIC`) that writes an image
into its SPI flash. It would make a scene survive a power cycle — and it is
exactly what this project refuses to use. Everything here travels as volatile
RAM images that the next frame, a restart, or a pulled cable simply discards.

| | **RAM-Only `BAT` / `STP`** — what this project does | **Flash `BGPIC`** — never used |
| :--- | :--- | :--- |
| Where the picture lives | device RAM, addresses slot 1 / slots 6–15 | SPI flash, sector-erased before write |
| Survives power-off | no — panel returns to its stored artwork | yes |
| Erase cycles consumed | none | one per write (finite endurance) |
| Partial-write outcome | next frame replaces it | can leave the panel unable to draw its own boot screen |
| Recovery if it goes wrong | restart the app / reconnect the cable | vendor tooling at best |
| Touches the vendor's flash blob | never | yes |
| Rate of exposure | 0 writes for the whole session | every time a background is set |
| Audit | `BGPIC` / `BGCLE` appear in the source in comments only | — |

**Nothing in the official install is modified.**

| Protection | How |
| :--- | :--- |
| `Program Files` untouched | The installer mirrors `C:\Program Files (x86)\Stream Dock AJAZZ Global` into `%LOCALAPPDATA%\AJAZZ-Seamless` and never writes to the original. |
| Isolated process | The mirrored exe loads the mirrored (proxied) DLL; the official exe is not involved. |
| No background services, no drivers | Two processes at most: the app you launch, and its own threads. No service, no kernel component, no scheduled task. |
| No network | No socket is opened anywhere in the source. The proxy writes two files, both inside its own `aurora\` folder. |
| Instant rollback | `scripts\uninstall.ps1` stops the isolated instance, relaunches the untouched official exe, and (with `-RemoveFiles`) deletes the mirror. No uninstaller, no registry keys, no reboot. |
| No vendor binaries redistributed | This repository ships source tools that build against **your** licensed copy; see [Disclaimer](#-disclaimer). |

---

## 🚀 Quick Start

Three commands, no administrator rights. Run them from a normal PowerShell (not
elevated), from the repository root.

### 1 · Install (mirror, build, generate, launch)

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\install.ps1
```

What it does, in order:

1. mirrors the official app directory into `%LOCALAPPDATA%\AJAZZ-Seamless`;
2. renames the mirrored `SDLibrary1.dll` to `SDLibrary1_orig.dll`;
3. calls `scripts\build.ps1`, which generates `build\exports.h` from that DLL with
   `tools\gen_exports.py`, compiles `src\proxy.cpp` with MSVC x64, and verifies
   the **1,278**-export count;
4. copies the compiled proxy in as `SDLibrary1.dll`;
5. generates the 48-frame pack into `<install>\aurora\frames\` with
   `tools\generate_aurora.py`;
6. launches the isolated `Stream Dock AJAZZ.exe` and checks that a device
   connects and the trace log starts reporting.

Options:

| Parameter | Default | Purpose |
| :--- | :--- | :--- |
| `-InstallDir` | `%LOCALAPPDATA%\AJAZZ-Seamless` | where the mirror lives |
| `-SourceDir` | `C:\Program Files (x86)\Stream Dock AJAZZ Global` | the official install to mirror |
| `-NoLaunch` | off | install without starting the app |

### 2 · Tune the look at runtime

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\switch-mode.ps1 -Mode ANIM_FULL -Fps 10 -UpperPerTick 10
```

A configuration change restarts only the isolated instance; the official app is
never touched. See [Runtime Modes](#-runtime-modes).

### 3 · Roll back at any time

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\uninstall.ps1
```

Stops the isolated instance and relaunches the untouched official exe. Add
`-RemoveFiles` to delete the mirror and the generated frames. The panel returns
to the stock four-tile layout — the only thing that was ever on the glass was
RAM, so there is nothing to restore on the device.

---

## 🎛️ Runtime Modes

Set with `scripts\switch-mode.ps1`, persisted in `<install>\aurora\mode.txt`,
parsed once at the first hook call.

| Mode | Frame rate | Upper keys per tick | Animates | Use when |
| :--- | :---: | :---: | :--- | :--- |
| **`ANIM_FULL`** *(default)* | **10 FPS** | **10** (all keys) | strip + all ten keys, one commit | the normal showcase: one wave across the whole deck |
| `ANIM_STRIP` | 12 FPS | 0 | strip only; keys pass through as the plugin drew them | a plugin needs pixel-exact key faces, or the bus is busy |
| `STATIC` | — | 0 | nothing; one gap-free 800×112 still | a quiet desk, or to verify the composite without animation |
| `BYPASS` | — | 0 | nothing; every packet forwarded untouched | compare against stock, or isolate a plugin issue |

Overrides, valid on any mode line (`mode.txt` is substring- and
case-insensitive):

| Key | Range | Effect |
| :--- | :---: | :--- |
| `FPS=` | 1 – 15 | Target cap for timed ticks (clamped) |
| `UPPER_PER_TICK=` | 0 – 10 | Keys composed per tick in `ANIM_FULL`; forces 0 outside it |

- `UPPER_PER_TICK` below 10 gives **split cadence**: a round-robin slice of keys
  per tick, still a single commit each, trading perfect upper-key sync for a
  smaller burst per tick.
- `FPS` and `UPPER_PER_TICK` are ignored in `STATIC` / `BYPASS` (no animation
  thread runs).
- The animation thread only advances the 48-frame loop on a timed tick; a tick
  woken by a plugin update repaints the dirty items **without** advancing the
  phase, which is why button presses feel instant.

---

## 🎨 Custom Theme Guide

The frames are generated, not shipped — `tools\generate_aurora.py` builds the
whole pack procedurally, so a fresh clone can produce a full theme with no
external images:

```powershell
python tools\generate_aurora.py --out "%LOCALAPPDATA%\AJAZZ-Seamless\aurora\frames"
```

Use your own artwork instead of the procedural background:

| Flag | Input | Result |
| :--- | :--- | :--- |
| `--strip-bg <PNG>` | your **800 × 112** strip background | replaces the strip base frame |
| `--upper-bg <PNG>` | your **560 × 224** keypad background (5 × 112 by 2 × 112) | replaces the keypad base frame |
| `--preview-gif <path>` | — | writes a looping preview of the generated pack |
| `--tile-pack <dir>` | — | exports four full-bleed 176×112 strip slices at x = `12, 212, 412, 612` |

```powershell
python tools\generate_aurora.py `
  --out "%LOCALAPPDATA%\AJAZZ-Seamless\aurora\frames" `
  --strip-bg ".\strip-800x112.png" `
  --upper-bg ".\keys-560x224.png" `
  --tile-pack ".\tiles" `
  --preview-gif ".\preview.gif"
```

Notes:

- Phase is `2π · f / 48` for `f = 0 … 47`; every term is periodic over the loop,
  so frame 47 flows into frame 0 with no seam. Output is deterministic — the
  same inputs give byte-identical frames.
- The composed strip puts the four stock bands at x = `12, 212, 412, 612`; any
  pixel the plugin does not paint shows the background, which is how the 96 px of
  gaps disappear. `--tile-pack` exports slices on that same grid if you also want
  matching tiles in the stock app.
- Backgrounds must match the sizes above exactly. A wrong-sized image is rejected
  rather than cropped; see
  [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md#8-custom-backgrounds).
- `--seed` changes the procedural noise pattern; the default seed is fixed, so
  repeated runs stay byte-identical.
- Restart the isolated app after regenerating — the pack is loaded once at init
  (~31 MB).

The shipped look is a procedural obsidian base with teal, cyan and violet
aurora bands driven by a 48-step phase, so it loops cleanly on any wallpaper or
desk theme.

---

## 🧰 Requirements

| Requirement | Details |
| :--- | :--- |
| **OS** | Windows 10 or 11, x64 |
| **Official app** | Stream Dock AJAZZ installed and activated — the mirror is made from it, and the proxy builds against its `SDLibrary1.dll` |
| **Compiler** | MSVC Build Tools with the **Desktop development with C++** workload (x64 toolset; `cl` + `link` + Windows SDK) |
| **Python** | 3.10 or newer, with `numpy` and `Pillow` (`python -m pip install numpy Pillow`) |
| **PowerShell** | Windows PowerShell 5.1 (built in) or PowerShell 7 |
| **Hardware** | AJAZZ AKP05E deck (5 × 2 keys + 800×112 touch strip) connected over USB |
| **Privileges** | None — no admin shell, no service, no driver |

Not required: Visual Studio IDE, `dumpbin`, a code-signing certificate, network
access at runtime.

---

## 📚 Documentation

| Document | What it covers |
| :--- | :--- |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | isolated mirror model, export forwarding, `ImageStruct` layout, keying math, the 48-frame phase, tick assembly, lock discipline, loader-lock rule, backpressure behaviour |
| [docs/PROTOCOL.md](docs/PROTOCOL.md) | packet types `5` / `13`, command tags, slot map, 180° JPEG geometry and MCU grid, size ceilings, commit rules, heartbeat fields |
| [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md) | build failures, missing heartbeat, low FPS, garbled strip, mode switching, app updates, custom backgrounds, startup shortcut, rollback, antivirus, verifying zero flash writes |
| [README.ar.md](README.ar.md) | the Arabic edition of this page |
| [SECURITY.md](SECURITY.md) | supported versions, private reporting, scope, hardening notes |
| [CONTRIBUTING.md](CONTRIBUTING.md) | fork/branch/PR flow, the no-binaries and no-personal-data rules, pre-submit checks |
| [LICENSE](LICENSE) | MIT |

---

## ⚠️ Disclaimer

- **Unofficial community project.** Not affiliated with, endorsed by, or
  supported by AJAZZ, the Stream Dock vendor, or any of their partners. Product
  and company names are used only to describe what the software interoperates
  with.
- **You must own a licensed copy of the official application.** The mirror is
  made from your installation, and the proxy is compiled against the library that
  ships with it. Nothing here bypasses licensing, activation, or access control.
- **No vendor binaries are distributed.** This repository contains no DLL, EXE,
  object file, export table, or extracted artwork from the vendor. `exports.h` is
  generated locally from your own `SDLibrary1.dll` by `tools\gen_exports.py` and
  is ignored by Git.
- **No firmware modification.** The project never issues the persistent-storage
  commands `BGPIC` / `BGCLE` and never writes to the panel's flash. Only volatile
  RAM images are sent.
- **Use at your own risk.** Provided under the MIT License, without warranty of
  any kind. If an official app update changes the library's exports, rebuild and
  reinstall (see [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md#7-after-an-official-app-update)).

---

## 🙏 Credits & License

- **Author:** Abdullah Alsanea — [@aasanea](https://github.com/aasanea)
- **Design notes:** the isolated mirror, export-forwarded proxy, RAM-only command
  set and 48-frame phase math were derived by observing the behaviour of the
  official runtime on the reference deck. No vendor code or asset is included.
- **Built with:** MSVC x64, GDI+ (JPEG encode/decode), Qt5Core (ABI-compatible
  `QByteArray` construction), Python with NumPy and Pillow for the frame
  generator, PowerShell 5.1 for the installer.
- **License:** [MIT](LICENSE) © 2026 Abdullah Alsanea.

If this project made your deck look the way you wanted, a star and a
[bug report](.github/ISSUE_TEMPLATE/bug_report.md) are both welcome.
