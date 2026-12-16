# Troubleshooting

Symptoms, causes, and fixes for **AJAZZ AKP05E — Seamless Aurora**. Placeholders
used throughout:

| Placeholder | Meaning | Default |
| :--- | :--- | :--- |
| `<YOUR_INSTALL_DIR>` | isolated mirror of the official app | `%LOCALAPPDATA%\AJAZZ-Seamless` |
| `<OFFICIAL_DIR>` | the untouched vendor install | `C:\Program Files (x86)\Stream Dock AJAZZ Global` |
| `<TRACE_LOG>` | proxy log | `<YOUR_INSTALL_DIR>\aurora\trace.log` |

---

## Quick Matrix

| Symptom | Most likely cause | Jump to |
| :--- | :--- | :--- |
| `build.ps1` stops: MSVC toolset not found | Build Tools not installed, or no C++ workload | [§1](#1-build-fails) |
| `build.ps1` stops: module not found (`numpy` / `PIL`) | Python dependencies missing | [§1](#1-build-fails) |
| `build.ps1` stops: export count mismatch | Wrong `SDLibrary1.dll` supplied | [§1](#1-build-fails) |
| App starts but the deck looks stock | The isolated copy loaded the wrong DLL | [§2](#2-the-app-does-not-look-like-it-is-using-the-proxy) |
| `<TRACE_LOG>` missing, or has no `[HEARTBEAT]` | Wrong mode, missing frames, or app not using the proxy | [§3](#3-no-heartbeat-in-the-trace-log) |
| `real_fps` far below `target_fps`, `backpressure` rising | USB bus saturated | [§4](#4-low-fps--rising-backpressure) |
| Strip shows seams, tearing, or is upside down | Stale build, wrong-sized frames, or a passthrough slot | [§5](#5-garbled-or-rotated-strip) |
| Mode change ignored | `mode.txt` not written where the DLL looks | [§6](#6-switching-modes-has-no-effect) |
| Everything stopped working after an official app update | Mirror is stale | [§7](#7-after-an-official-app-update) |
| Custom background renders at the wrong size or is cropped | Source image is not 800×112 / 560×224 | [§8](#8-custom-backgrounds) |
| Want the deck to animate at login | No startup shortcut yet | [§9](#9-start-the-animated-deck-at-login) |
| Want everything back the way it was | — | [§10](#10-instant-rollback) |
| Antivirus quarantined the built DLL | Self-built, unsigned binary | [§11](#11-antivirus-flags-the-dll) |
| Want proof nothing was written to flash | — | [§12](#12-verify-zero-flash-writes) |

---

## 1. Build Fails

`scripts\build.ps1` performs four steps and fails loudly at the first one that
does not hold: locate MSVC → generate `exports.h` → compile → check the export
count.

### "MSVC x64 toolset not found"

`build.ps1` looks for `vswhere.exe` and asks it for a component with
`Microsoft.VC.Tools.x86.x64`. Install **Visual Studio Build Tools** (not the full
IDE) and select the **Desktop development with C++** workload:

<https://visualstudio.microsoft.com/visual-cpp-build-tools/>

Then run the build from a **new** terminal so `PATH` and the registry lookup pick
up the install:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\build.ps1
```

If the toolset lives somewhere unusual, point the build at it explicitly:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\build.ps1 -OrigDll "C:\Program Files (x86)\Stream Dock AJAZZ Global\SDLibrary1.dll"
```

A harmless `vswhere` warning may appear while `vcvars64.bat` runs; the compile
still succeeds. Only a non-zero `cl` exit code is a failure.

### "No module named numpy" / "No module named PIL"

The frame generator needs `numpy` and `Pillow` on the Python that the scripts
invoke:

```powershell
python -m pip install --upgrade numpy Pillow
python -c "import numpy, PIL; print(numpy.__version__, PIL.__version__)"
```

Use the same interpreter the build uses. If `python` on your machine is a
launcher stub, invoke the real one (`py -3`, or the full path).

### "Export count mismatch" / "expected 1278 exports"

`tools\gen_exports.py` read a DLL whose export table is not the AKP05E library —
usually because `-OrigDll` points at a stale copy, a backup, or a different
Stream Dock model. Check:

```powershell
powershell.exe -NoProfile -Command "(Get-Item 'C:\Program Files (x86)\Stream Dock AJAZZ Global\SDLibrary1.dll').VersionInfo | Format-List FileVersion,ProductVersion"
```

Re-run the official app's installer/updater if the file is missing, then rebuild.
Do not hand-edit `build\exports.h`; it is generated on every build.

### Compile errors mentioning `exports.h`

`build\exports.h` is generated, not committed. If it is absent, the compile fails
with `cannot open source file "exports.h"` — run `scripts\build.ps1` (it
generates the file) rather than invoking `cl` directly.

---

## 2. The App Does Not Look Like It Is Using the Proxy

The isolated copy runs a *mirror* of the official directory. Three things must
all be true:

1. `<YOUR_INSTALL_DIR>\SDLibrary1.dll` is **your built proxy**,
2. `<YOUR_INSTALL_DIR>\SDLibrary1_orig.dll` exists (the renamed vendor copy),
3. you launched `<YOUR_INSTALL_DIR>\Stream Dock AJAZZ.exe`, not the one in
   `<OFFICIAL_DIR>`.

Check the pairing:

```powershell
Get-ChildItem "$env:LOCALAPPDATA\AJAZZ-Seamless\SDLibrary1*.dll" |
    Select-Object Name, Length, LastWriteTime
```

Both files should be present; the proxy is the one with today's timestamp after a
build. If `SDLibrary1_orig.dll` is missing, the hooks cannot resolve the original
methods and the log will say so (`[ERROR] … GetProcAddress`). Re-run
`scripts\install.ps1` to refresh the mirror.

Do not copy `SDLibrary1_orig.dll` from `<OFFICIAL_DIR>` by hand "to fix it" while
the isolated app is running; re-run the installer instead, which stops the
isolated instance first.

---

## 3. No `[HEARTBEAT]` in the Trace Log

The heartbeat is written every **50 rendered frames**. A log with `[ANIM] thread
started` but no heartbeat means the animation thread is running and never
finishing a tick. Walk down this list:

1. **Wrong path.** The log is at `<YOUR_INSTALL_DIR>\aurora\trace.log`, next to
   the DLL that is actually loaded. If the folder does not exist, the proxy was
   never loaded — see [§2](#2-the-app-does-not-look-like-it-is-using-the-proxy).
   The proxy resolves `aurora\` relative to its own directory, so a proxy placed
   in a different folder writes its log next to *that* folder's DLL.
2. **Mode is `BYPASS` or `STATIC`.** Neither starts the animation thread. Check
   `<YOUR_INSTALL_DIR>\aurora\mode.txt` and switch back:
   `powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\switch-mode.ps1 -Mode ANIM_FULL`.
3. **Frames missing or wrong size.** Look for `[ERROR] missing/invalid frames/…`
   or `[ERROR] missing/invalid frame strip_XX.raw`. Each `strip_XX.raw` must be
   exactly 268,800 bytes and each `upper_XX.raw` exactly 376,320 bytes.
   Regenerate:
   `python tools\generate_aurora.py --out "$env:LOCALAPPDATA\AJAZZ-Seamless\aurora\frames"`.
4. **The app never got to the device.** If the log has no `[ANIM]` line either,
   the exe has not called a hook yet. Confirm the panel is connected and that the
   isolated app shows a connected device, and that you are not looking at the
   stock instance.
5. **The log is elsewhere.** Search:
   `Get-ChildItem "$env:LOCALAPPDATA\AJAZZ-Seamless" -Recurse -Filter trace.log`.

Sanity check that the file is being appended to at all:

```powershell
Get-Content "$env:LOCALAPPDATA\AJAZZ-Seamless\aurora\trace.log" -Tail 5
```

---

## 4. Low FPS / Rising Backpressure

Read one heartbeat line and compare three fields:

| Pattern | Meaning | Fix |
| :--- | :--- | :--- |
| `real_fps` ≈ `target_fps`, `avg_drain_ms` ≈ 0 | Healthy | nothing |
| `real_fps` < `target_fps`, `avg_drain_ms` ≫ 0 | Waiting on the USB bus — it is saturated | reduce load: `-Mode ANIM_STRIP`, or `-Mode ANIM_FULL -UpperPerTick 5`, or `-Fps 8` |
| `real_fps` < `target_fps`, `avg_drain_ms` ≈ 0, `avg_build_ms` ≫ 0.2 | Machine is slow or contended | close CPU-heavy apps; check that the frames are not on a slow/network drive |
| `backpressure` climbing | `appendSendData` is refusing packets | lower `-Fps` and/or `-UpperPerTick`; a hub, a long cable, or a busy port can halve the bus rate |

The reference hardware sustains 9.14 FPS with 11 images per tick and
`backpressure=0`. If your panel sits on a hub shared with other HID devices, drop
to `ANIM_STRIP` (12 FPS, 1 image per tick) and compare.

Note the hard caps: `-Fps` is clamped to 1..15 and `-UpperPerTick` to 0..10. A
value outside that range is clamped, not rejected.

Transient backpressure right after a page switch is normal: the plugin burst and
the tick can collide, and the loop recovers with a 500 ms pause. Only a
*monotonically increasing* `backpressure` is a problem.

---

## 5. Garbled or Rotated Strip

| What you see | Cause | Fix |
| :--- | :--- | :--- |
| Three black seams between tiles | The deck is on the stock path: either `mode.txt` says `BYPASS`, or the proxy is not loaded | [§2](#2-the-app-does-not-look-like-it-is-using-the-proxy), then `-Mode ANIM_FULL` |
| Strip upside down, keys upright | Stale proxy build from before the 180° output flip was added | rebuild: `scripts\build.ps1` then re-copy / reinstall |
| Strip blue-tinted or sheared by a few pixels | A JPEG produced outside the proxy (wrong channel order or stride padding) was fed in as a frame | regenerate frames with the bundled tool; do not hand-place JPEGs into `aurora\frames\` |
| Tearing: half the strip on one frame, half on another | A stray commit landed mid-burst, or another process is writing the same device | make sure only one instance runs (the isolated one); see [§10](#10-instant-rollback) for the clean way to stop both |
| Only the left part of the strip animates | Frames regenerated at the wrong width (a 176-wide or 704-wide strip) | the strip is **800×112**; regenerate and check `ref_strip_800x112.raw` is 268,800 B |
| Keys look square (no rounded corners) | The foreground tile has no black corner mask, so keying fills the radius | use the official plugin artwork unmodified; the corner mask assumes pure black corners |
| Whole strip black | `aurora\frames\` unreadable at init | check the log for `[ERROR] missing/invalid frames/ref_strip_800x112.raw` |

A fast geometry check, independent of the panel:

```powershell
(Get-Item "$env:LOCALAPPDATA\AJAZZ-Seamless\aurora\frames\strip_00.raw").Length   # 268800
(Get-Item "$env:LOCALAPPDATA\AJAZZ-Seamless\aurora\frames\upper_00.raw").Length   # 376320
```

Raw frames are packed RGB24, top-down, 3 bytes per pixel: `800 × 112 × 3 = 268800`
and `560 × 224 × 3 = 376320`. Any other size is rejected at load.

---

## 6. Switching Modes Has No Effect

`scripts\switch-mode.ps1` writes `<YOUR_INSTALL_DIR>\aurora\mode.txt` and
restarts the **isolated** app so the proxy re-reads the file. The config is parsed
once, at first use.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\switch-mode.ps1 -Mode ANIM_STRIP
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\switch-mode.ps1 -Mode ANIM_FULL -Fps 10 -UpperPerTick 10
```

If nothing changes:

- Confirm the file exists and says what you expect:
  `Get-Content "$env:LOCALAPPDATA\AJAZZ-Seamless\aurora\mode.txt"`.
- The parser is case-insensitive and substring-based (`ANIM_STRIP`, `ANIM_FULL`,
  `STATIC`, `BYPASS`), and reads `FPS=` and `UPPER_PER_TICK=` anywhere in the
  file. `FPS` is clamped to 1..15, `UPPER_PER_TICK` to 0..10; both are ignored in
  non-animating modes and `UPPER_PER_TICK` is forced to 0 outside `ANIM_FULL`.
- If you edited `mode.txt` by hand while the app was running, restart the
  isolated app — the file is not watched. Pass `-NoRestart` to `switch-mode.ps1`
  when you want the file written without touching the running instance.
- If the scripts wrote to a different install directory than the app you are
  running, pass `-InstallDir` explicitly to both.
- After a switch, the log should show a fresh `[ANIM] thread started mode=…`
  line.

---

## 7. After an Official App Update

An update replaces `<OFFICIAL_DIR>\SDLibrary1.dll`. The isolated mirror still
holds the *old* vendor copy, which is fine but stale, and the proxy's export
table was generated from the old DLL.

Do this:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\uninstall.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\install.ps1
```

`install.ps1` re-mirrors the official directory, rebuilds the proxy against the
new DLL (re-generating `exports.h`), regenerates the frames, and relaunches the
isolated app. If the new vendor DLL renamed or added exports, the build still
succeeds: the count check reports the new total, and the three intercepted
symbols keep their names. If one of those three symbols is gone, the build fails
at link time with an unresolved symbol and the project needs an update — open an
issue with the export count you saw.

Nothing in `<OFFICIAL_DIR>` is touched by any of this.

---

## 8. Custom Backgrounds

`tools\generate_aurora.py` accepts two optional source images:

| Flag | Required size | Applies to |
| :--- | :---: | :--- |
| `--strip-bg <PNG>` | **800 × 112** | the bottom touch strip |
| `--upper-bg <PNG>` | **560 × 224** | the 5 × 2 keypad canvas |
| `--tile-pack <DIR>` | — | writes 176×112 strip slices at x = 12, 212, 412, 612 |

Symptom / fix table:

| Symptom | Cause | Fix |
| :--- | :--- | :--- |
| Tool errors out mentioning the image size | The background is not exactly 800×112 / 560×224 | resize (no crop) and re-run |
| Strip shows the image cropped or doubled | The image was authored for one plug-in tile (176×112) | author at 800×112; the four tiles are composed *into* that canvas |
| Keypad looks stretched | A strip-sized image was passed as `--upper-bg` | `--upper-bg` is 560×224 (5 × 112 by 2 × 112) |
| Background tiles in the stock app still show gaps | The stock app lays out 176-wide tiles itself | use `--tile-pack` output and set the four tiles in the app; the gaps are a property of the stock layout (see [ARCHITECTURE.md](ARCHITECTURE.md) §7) |

Example:

```powershell
python tools\generate_aurora.py `
  --out "$env:LOCALAPPDATA\AJAZZ-Seamless\aurora\frames" `
  --strip-bg ".\\my-strip-800x112.png" `
  --upper-bg ".\\my-keys-560x224.png" `
  --tile-pack ".\\tiles"
```

The generator is deterministic: the same inputs produce byte-identical frames, so
a regenerated pack can be compared with a checksum against a known-good one.
Restart the isolated app afterwards — frames are loaded once at init.

---

## 9. Start the Animated Deck at Login

Use a shortcut in your own startup folder (no admin rights, no scheduled task):

1. Press `Win + R`, type `shell:startup`, press Enter. The folder
   `%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup` opens.
2. Right-click → **New → Shortcut**.
3. Target: `%LOCALAPPDATA%\AJAZZ-Seamless\Stream Dock AJAZZ.exe`
4. Name it, for example, `AJAZZ Seamless Aurora`.

The shortcut must point at the **isolated** copy. If you already have a shortcut
to the official app in `shell:startup`, disable or delete it, otherwise both
instances will fight over the panel.

To start it without waiting for a login (optional, needs a Task Scheduler entry):

```powershell
$exe = Join-Path $env:LOCALAPPDATA "AJAZZ-Seamless\Stream Dock AJAZZ.exe"
schtasks /Create /TN "AJAZZ-Seamless" /SC ONLOGON /RL LIMITED /TR "`"$exe`""
```

Give the app a few seconds after login: the proxy loads ~31 MB of frames at
init, then the first heartbeat appears 50 ticks later.

---

## 10. Instant Rollback

Nothing outside `<YOUR_INSTALL_DIR>` was ever modified, so rollback is a folder
operation:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\uninstall.ps1
```

What it does:

1. stops the **isolated** instance only (the stock app is not running at this
   point, and it is never killed from Program Files),
2. relaunches `<OFFICIAL_DIR>\Stream Dock AJAZZ.exe`,
3. keeps `<YOUR_INSTALL_DIR>` on disk unless you pass `-RemoveFiles`.

To also delete the mirror and the generated frames:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\uninstall.ps1 -RemoveFiles
```

Add `-Force` to skip the confirmation prompt when stopping the instance, and
`-SourceDir` if the official app is installed outside the default location.

Verify the vendor tree is intact (file dates should be those of your last official
update, not today):

```powershell
Get-ChildItem "C:\Program Files (x86)\Stream Dock AJAZZ Global\SDLibrary1.dll" |
    Select-Object Name, Length, LastWriteTime
```

After rollback the panel shows what the official app draws: four stock 176×112
bands with the usual seams. That is the expected "before" state, not damage. No
flash content was changed at any point, so there is nothing to restore on the
device.

---

## 11. Antivirus Flags the DLL

The proxy is built locally, is **not code-signed**, and does exactly the kind of
thing heuristic scanners dislike: it is a DLL that sits in the place of another
DLL, loads its renamed sibling with `LoadLibraryA`, and calls `GetProcAddress` on
Qt symbols. Every one of those behaviours is what makes the design work.

What to do:

- **Do not disable real-time protection.** If you want to proceed, add a
  *folder* exclusion for `<YOUR_INSTALL_DIR>` rather than a global one, and only
  after you have built the binary yourself from the source in this repository.
- **Build it yourself.** `scripts\build.ps1` compiles `src/proxy.cpp` on your
  machine; you never download a binary from this project. Compare the SHA-256 of
  your build with the one you expect:
  `Get-FileHash "$env:LOCALAPPDATA\AJAZZ-Seamless\SDLibrary1.dll" -Algorithm SHA256`.
- **Check what it touches.** The proxy writes exactly two files, both under
  `<YOUR_INSTALL_DIR>\aurora\` (`trace.log`, and `mode.txt` when a mode change is
  requested). It opens no socket and starts no child process.
- If your scanner *quarantines* the file on access, restore it from quarantine
  and add the folder exclusion, or re-run `scripts\install.ps1` after the
  exclusion is in place.

A vendor-signed binary is not something this project can provide: the license
here covers the source, and redistributing vendor binaries is explicitly out of
scope (see [SECURITY.md](../SECURITY.md)).

---

## 12. Verify Zero Flash Writes

Three independent checks, cheapest first.

**1. Read the source.** The only packet constructors are `type=5` and `type=13`:

```powershell
Select-String -Path src\proxy.cpp -Pattern 'BGPIC|BGCLE|type\s*=\s*1[0-9]' -CaseSensitive
```

`BGPIC` and `BGCLE` should match comments only, and the only integer type written
into a packet header is 5 or 13. There is no code path that builds a flash
command.

**2. Watch the traffic at the queue.** The heartbeat reports the packet count it
emitted; the only sizes it ever produces are the strip and key JPEGs plus the
1,024-byte commit:

```text
[HEARTBEAT] … strip_jpg=8640 upper_bytes=26840 upper_sent=10 avg_build_ms=0.2 avg_drain_ms=0.0 backpressure=0
```

A flash write would not be accounted for by `strip_jpg` / `upper_bytes`, and
there is no counter for one because none is ever enqueued.

**3. Observe the power-cycle behaviour.** Set a scene, then pull the panel's USB
cable (or kill the isolated process) and reconnect. The panel comes back with
whatever the official app last stored in flash — *not* the last animated frame.
That is the expected consequence of RAM-only operation, and the clearest
behavioural proof that nothing persistent was written.

If you want a permanent look, use the official app's own background-image
feature. This project deliberately has no such option.

---

## 13. Still Stuck?

Collect, then attach to a
[bug report](../.github/ISSUE_TEMPLATE/bug_report.md):

- the last two `[HEARTBEAT]` lines from `<TRACE_LOG>`,
- any `[ERROR]` / `[BACKPRESSURE]` lines,
- the contents of `mode.txt`,
- the output of `scripts\build.ps1` (last 20 lines),
- the sizes of `aurora\frames\strip_00.raw` and `upper_00.raw`,
- your Windows build and MSVC toolset version.

Scrub anything machine-specific (user names, host names, other plugin names)
before posting.
