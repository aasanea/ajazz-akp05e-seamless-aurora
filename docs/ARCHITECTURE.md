# Architecture

Developer reference for **AJAZZ AKP05E — Seamless Aurora**. This document
describes how the compositor proxy is structured, what it touches inside the
official Stream Dock runtime, and why every design decision is constrained the
way it is.

- Audience: contributors, reviewers, and anyone who wants to audit the code
  before running it.
- Companion documents: [PROTOCOL.md](PROTOCOL.md) for the wire format,
  [TROUBLESHOOTING.md](TROUBLESHOOTING.md) for operational issues.

---

## 1. Design Goals

| Goal | How it is achieved |
| :--- | :--- |
| **No black gaps in the touch strip** | All four strip tiles are composed into one 800×112 image and sent to slot 1 as a single RAM image. |
| **One scene, not eleven widgets** | The strip and all ten upper keys are drawn from the same frame index inside the same tick, then committed by one `STP` packet. |
| **Restore live plugins** | Plugin artwork is keyed over the animated background instead of being replaced, so live values (`50%`, `24%`, `MUTED`, `PROFILE`, `PAGE`) keep updating. |
| **Zero-brick** | Only volatile RAM image commands are emitted. No flash, no background-image command, no clear-all-into-flash. |
| **Zero footprint on the vendor install** | The official directory is mirrored into `%LOCALAPPDATA%\AJAZZ-Seamless` and never modified. |
| **Portable** | Every runtime asset is resolved relative to the proxy DLL's own directory. |
| **Debuggable** | A single plain-text log with a periodic `[HEARTBEAT]` line reports frame rate, payload sizes, build cost, drain wait, and backpressure count. |

---

## 2. The Isolated Mirror Model

The official application lives in a protected directory
(`C:\Program Files (x86)\Stream Dock AJAZZ Global`). Windows UAC protects that
tree, the official updater owns it, and a mistake there is hard to undo. The
installer therefore never writes to it.

```mermaid
flowchart TB
    subgraph SRC["Official install (read-only, never modified)"]
        S1["Stream Dock AJAZZ.exe"]
        S2["SDLibrary1.dll"]
        S3["Qt5*.dll, resources, plugins"]
    end

    subgraph DST["%LOCALAPPDATA%\\AJAZZ-Seamless (isolated mirror)"]
        D1["Stream Dock AJAZZ.exe"]
        D2["SDLibrary1.dll  (our proxy)"]
        D3["SDLibrary1_orig.dll  (renamed vendor copy)"]
        D4["aurora\\frames\\  (48 strip + 48 upper + 2 refs)"]
        D5["aurora\\mode.txt"]
        D6["aurora\\trace.log"]
    end

    SRC -->|"robocopy mirror"| DST
    D2 -->|"PE export forwarding + LoadLibraryA"| D3
```

Properties of this model:

- **The mirror is a full copy.** The isolated copy is self-contained: exe, DLLs,
  resources, plugin folders. The official directory is never loaded at runtime by
  the isolated process.
- **`SDLibrary1_orig.dll` is the vendor binary, renamed.** The proxy is named
  `SDLibrary1.dll`, so the loader binds the exe to us. We bind to the vendor
  binary ourselves by name at first use.
- **Rollback is deleting a folder.** Nothing outside the install directory was
  changed, so `scripts\uninstall.ps1` just stops the isolated process, optionally
  deletes the folder, and relaunches the official exe from Program Files.
- **An official app update requires a re-mirror.** Re-running
  `scripts\install.ps1` refreshes the mirror and rebuilds the proxy against the
  new DLL (see [TROUBLESHOOTING.md](TROUBLESHOOTING.md)).

### Runtime layout

Everything the proxy needs at runtime sits next to it:

```text
%LOCALAPPDATA%\AJAZZ-Seamless\
├─ Stream Dock AJAZZ.exe          mirrored
├─ SDLibrary1.dll                 proxy (built from src/proxy.cpp)
├─ SDLibrary1_orig.dll            mirrored vendor DLL, renamed
├─ Qt5*.dll, plugins, resources   mirrored
└─ aurora\
   ├─ frames\
   │  ├─ ref_strip_800x112.raw    268,800 B
   │  ├─ ref_upper_560x224.raw    376,320 B
   │  ├─ strip_00.raw … strip_47.raw   48 × 268,800 B
   │  └─ upper_00.raw … upper_47.raw   48 × 376,320 B
   ├─ mode.txt                    optional; absent = built-in defaults
   └─ trace.log                   append-only, written by the proxy
```

`src/proxy.cpp` resolves all three runtime paths from `GetModuleFileNameA(g_self)`
(captured in `DllMain`), so the install can live anywhere on disk.

---

## 3. Module Graph

```mermaid
flowchart LR
    A["Stream Dock AJAZZ.exe"] --> B["SDLibrary1.dll<br/>proxy"]
    B --> C["ingest: decode 180°,<br/>classify by wire slot"]
    C --> D["compositor: pixel-delta keying<br/>over 48-frame aurora"]
    D --> E["encoder: GDI+ baseline JPEG,<br/>180° flip, q ladder"]
    E --> F["SDDevice + 0x138<br/>queue-drain self-pacing"]
    F --> G["SDLibrary1_orig.dll<br/>appendSendData"]
    G --> H["USB HID: BAT / STP"]
    H --> I["AJAZZ AKP05E<br/>5×2 keys + 800×112 strip"]

    B -.->|"1,275 forwarded exports"| G
```

The three intercepted symbols are the only place the exe talks to us about
images. Everything else — device enumeration, plugin host, settings, the Qt
bridge — is a plain forward to the vendor DLL.

---

## 4. The DLL Proxy

### 4.1 Export forwarding

`SDLibrary1.dll` exports **1,278** decorated C++ symbols. The build generates the
forwarding table from the user's own DLL:

```text
tools\gen_exports.py --dll <SDLibrary1.dll> --out build\exports.h
```

The script parses the PE export directory in pure Python (no `dumpbin` needed)
and emits one line per export:

```cpp
#pragma comment(linker, "/export:?symbol@@...=SDLibrary1_orig.dll.?symbol@@...")
```

Three symbols are **not** forwarded. They are defined by `src/proxy.cpp` and
exported under their original decorated names, so the linker resolves the exe's
imports against the hook:

| # | Decorated symbol | Role |
| :-: | :--- | :--- |
| 1 | `?appendSendData@SDDevice@@QEAAHAEBUImageStruct@@_N@Z` | image queue append, single packet |
| 2 | `?appendSendData@SDDevice@@QEAAHAEBV?$QList@UImageStruct@@@@_N@Z` | image queue append, list of packets |
| 3 | `?addClearAllCommand@SDDevice@@QEAAXXZ` | clear-all command |

Result: **1,275 forwarded + 3 hooked = 1,278 exports**. `scripts\build.ps1`
asserts the count after linking, so a mismatch fails the build instead of
shipping a DLL that cannot resolve an import.

Hooks are reached through `extern "C"` definitions named
`hook_appendSendData_single`, `hook_appendSendData_list`, and
`hook_addClearAllCommand`; those names are frozen because `exports.h` maps the
decorated symbols onto them.

### 4.2 Binding to the vendor DLL

On first use (`ensure_initialized`, guarded by `std::call_once`) the proxy:

1. builds the sibling path `...\SDLibrary1_orig.dll` from its own module path,
2. `LoadLibraryA`s it,
3. resolves the three original methods with `GetProcAddress`,
4. resolves three Qt5Core symbols from the already-loaded `Qt5Core.dll`,
5. locates GDI+'s `image/jpeg` encoder,
6. loads the frame pack and parses `mode.txt`.

If any of the original functions cannot be resolved, the hooks degrade to
returning `-1` rather than crashing the host; the trace log names what was
missing.

### 4.3 Qt5Core ABI dependency

`ImageStruct` contains `QByteArray` members by value. We construct packets
ourselves, so we must build and destroy those members with the *same* Qt build
the vendor DLL uses. The proxy imports three mangled symbols at runtime:

| Symbol | Meaning |
| :--- | :--- |
| `??0QByteArray@@QEAA@PEBDH@Z` | `QByteArray(char const*, int)` |
| `??0QByteArray@@QEAA@AEBV0@@Z` | `QByteArray(QByteArray const&)` — copy constructor |
| `??1QByteArray@@QEAA@XZ` | `~QByteArray()` |

Constructing a `QByteArray` by hand instead of calling the copy constructor
(`??0QByteArray@@QEAA@AEBV0@@Z`) leaves the implicit-share header inconsistent and
corrupts the heap: the 8-byte field at `+0x30` must be a real `QArrayData*` with a
reference count. Every template is therefore seeded by calling the real
constructor, and every constructed member is destroyed with the real destructor
before the packet goes out of scope.

### 4.4 `ImageStruct` — 0x60 bytes

The structure is 96 bytes, 8-byte aligned. Offsets below are verified against
packets emitted by the official runtime.

| Offset | Size | Field | Handling |
| :---: | :---: | :--- | :--- |
| `+0x00` | 4 | packet type | We set it: `5` = RAM image (`BAT`), `13` = commit (`STP`). |
| `+0x04` | 40 | opaque header fields | Copied verbatim from the captured template. |
| `+0x2C` | 1 | wire key / slot | We set it (see the slot map in [PROTOCOL.md](PROTOCOL.md)). |
| `+0x2D` | 3 | padding | Zeroed. |
| `+0x30` | 8 | `QByteArray payload` | Built with `??0QByteArray@@QEAA@PEBDH@Z` from our JPEG bytes. |
| `+0x38` | 24 | `QRect` + trailing POD | Copied verbatim from the template. |
| `+0x50` | 8 | `QByteArray` (aux) | Copy-constructed from the template, destroyed after the call. |
| `+0x58` | 8 | `QByteArray` (aux) | Copy-constructed from the template, destroyed after the call. |

Reading the payload back out of an incoming packet uses the same map: type at
`+0x00`, slot byte at `+0x2C`, a `QArrayData*` pointer at `+0x30`, then inside
that header `size` at `+0x04` and `offset` at `+0x10`; the bytes start at
`header + offset`. Lengths are validated (non-zero, ≤ 4 MiB, offset in
`[16, 4096)`) before anything is read.

Two 96-byte templates are kept for the lifetime of the process:

- `g_tmpl_t5` — type 5. Captured from the first real type-5 packet and reduced to
  a clean template whose only non-zero payload field is the one we write.
- `g_tmpl_stp` — type 13. Captured from the first real `STP` packet; its 1,024-byte
  `CRT\0\0STP` payload is kept and reused for every commit.

Capturing rather than synthesising means fields whose meaning is unknown
(timestamps, sequence numbers, device hints) travel through unchanged.

---

## 5. Packet Egress

Every outbound packet goes through exactly one function,
`append_packet(self, type, slot, data, len, urgent)`:

```text
memset(pkt, 0, 0x60)
memcpy(pkt + 0x00, tmpl + 0x00, 0x30)      // header + slot byte
memcpy(pkt + 0x38, tmpl + 0x38, 0x18)      // QRect + trailing POD
*(int32*)(pkt + 0x00) = type               // 5 or 13
pkt[0x2C]             = slot               // wire key
QByteArray(pkt + 0x30, data, len)          // payload
QByteArray(pkt + 0x50, tmpl[0x50])         // copy ctor
QByteArray(pkt + 0x58, tmpl[0x58])         // copy ctor
lock(g_send_mu); g_append_single(self, pkt, urgent); unlock
~QByteArray(pkt + 0x58); ~QByteArray(pkt + 0x50); ~QByteArray(pkt + 0x30)
```

`len >= 65,500` is rejected before any allocation: that is the hard packet
ceiling of the transport.

Nothing else in the file calls `g_append_single` without `g_send_mu`; the
pass-through helpers (`forward_single`, `forward_list`, `forward_clear_all`)
each acquire it exactly once.

---

## 6. Ingest Path

Incoming packets are classified by type and slot:

| Incoming | Action |
| :--- | :--- |
| type 5, slot 1–4, JPEG, 176×112 | Decode, rotate 180° to upright, store RGB24 in `g_strip_slots[0..3]`. |
| type 5, slots 6–15, JPEG, 112×112 | Decode, rotate 180°, store RGB24 in `g_upper_slots[0..9]` in logical order (row 0 = wire 11–15, row 1 = wire 6–10). |
| type 13 (`STP`) | Capture as template on first sight, then **swallow** (return 0) while the compositor owns commits. |
| anything else | Forward untouched under `g_send_mu`. |

Decoding goes through GDI+: the JPEG is copied into an `HGLOBAL`, wrapped in an
`IStream`, decoded with `Gdiplus::Bitmap::FromStream`, checked for the expected
dimensions, rotated 180°, then read back through `LockBits`. GDI+'s 24bppRGB
memory order is **B, G, R** with a 4-byte-aligned stride, so the copy loop
swaps the channel order and drops the padding into a packed R, G, B buffer. The
dimension check is the guard against a mis-sized packet being drawn into the
wrong slot.

Frames are stored upright because compositing and keying are easier in upright
space; the 180° flip is applied once on the way in and once on the way out.

`addClearAllCommand` clears every stored foreground, pauses the animation thread
for 250 ms, marks the strip dirty, and forwards the clear under `g_send_mu` — so
a page switch or profile change never shows stale plugin artwork.

---

## 7. Compositing: Pixel-Delta Keying

The reference frame `ref_strip_800x112.raw` is the static background the
generator produced for the strip; `ref_upper_560x224.raw` is the equivalent for
the keypad canvas. They exist so the compositor can tell **what a plugin actually
drew** from **what the background looks like underneath**.

For every pixel of a stored tile:

```text
d = max(|in.r - ref.r|, |in.g - ref.g|, |in.b - ref.b|)
a = clamp((d - 12) / 36, 0, 1)          // integer form: 0 if d<=12, 36 if d>=48, else d-12
out = bg * (1 - a) + in * a              // blend_channel, rounded
```

- `d ≤ 12` — the plugin painted something indistinguishable from the background
  (its own transparent fill, or a black key face). Keep the animated pixel.
- `13 ≤ d ≤ 47` — partial coverage, linearly ramped. Anti-aliased glyph edges get
  a proportional alpha, which is what removes the flicker a hard threshold
  produces.
- `d ≥ 48` — solid glyph or widget. Full replacement.

Upper keys add one rule: a pixel whose channels sum to `< 10` is forced to pure
black, preserving the rounded button-corner mask the panel expects around each
key face. Without it the aurora bleeds into the corner radius and the key looks
square.

Layout of the strip composite (upright, 800 px):

```text
x =   0                                                                     799
     |←12→|←──176──→|←24→|←──176──→|←24→|←──176──→|←24→|←──176──→|←12→|
           slot 1            slot 2            slot 3            slot 4
```

`SLOT_X = {12, 212, 412, 612}`. The tiles sit at the same positions the stock
runtime uses for its four bands, but the 96 px that the stock layout leaves as
black seams (12 + 24 + 24 + 24 + 12) are now covered by the aurora background
instead of black. The composite is copied from the animation frame first
(`out.assign`), then keyed in place, so any pixel a plugin does not paint keeps
its animated colour.

The keypad canvas is 560×224 = 5 columns × 2 rows of 112×112. Key `idx` maps to
`row = idx < 5 ? 0 : 1`, `col = idx < 5 ? idx : idx - 5`, and its wire slot is
`row == 0 ? 11 + col : 6 + col`.

---

## 8. The 48-Frame Loop

The animation is a closed loop of `NUM_FRAMES = 48` frames, generated offline by
`tools\generate_aurora.py`. Phase advances uniformly:

```text
φ(f) = 2π · f / 48 ,   f = 0 … 47
```

Because every spatial term in the generator is a sum of sines/cosines whose
temporal argument is a multiple of φ, `φ(48) ≡ φ(0) (mod 2π)`: frame 47 flows into
frame 0 with no jump, so the loop can run for hours without a visible seam. The
same `f` drives the strip pack and the keypad pack, which is why the wave crosses
from the bottom strip up into the keys as one continuous surface.

The proxy does not evaluate the phase; it indexes:

```cpp
frame = (frame + 1) % 48;   // only on timed ticks
```

A dirty-only tick (see §9) reuses the current `frame`, so a button press repaints
instantly without advancing the loop.

Resident cost: `48 × 268,800 = 12,902,400 B` plus `48 × 376,320 = 18,063,360 B`,
about 31 MB, loaded once at init. Frames are read with an exact-size check
(`load_file_exact`); a wrong-sized file is treated as missing and logged, and the
compositor falls back to pass-through.

---

## 9. Tick Assembly: Full Sync vs Split Cadence

One tick is one call to `anim_tick`. Its order is fixed:

```mermaid
sequenceDiagram
    participant T as anim_thread_proc
    participant Q as SDDevice queue counter (+0x138)
    participant P as proxy compositor
    participant O as SDLibrary1_orig.dll
    participant D as AKP05E

    T->>Q: read pending_queue_bytes
    loop until 0 or 350 ms
        T->>T: Sleep(2)
    end
    T->>P: anim_tick(frame f)
    P->>O: type=5, slots 11..15, 6..10 (10 keys, frame f)
    P->>O: type=5, slot 1 (800x112 strip, frame f)
    P->>P: Sleep(2)  // let the last MCU row land
    P->>O: type=13 STP (one commit)
    O->>D: USB HID burst
    T->>T: rendered++, maybe heartbeat
```

- **`ANIM_FULL` (default, 10 FPS, `UPPER_PER_TICK=10`)** — full sync: all ten keys
  and the strip are encoded from frame `f` and committed by a single `STP`. The
  whole deck changes state at one commit boundary, which is what makes the wave
  read as one surface.
- **`ANIM_STRIP` (12 FPS, `UPPER_PER_TICK=0`)** — only slot 1 is composed; upper
  keys pass through with the plugin's own artwork. Cheaper, and a good choice if
  a plugin needs pixel-exact key faces.
- **`STATIC`** — the strip is composed once from frame 0 and no animation thread
  starts.
- **`BYPASS`** — no interception at all; the proxy is a forwarding shim.
- **Split cadence** (`UPPER_PER_TICK` < 10 in `ANIM_FULL`) — at most N keys per
  tick, round-robin via `upper_cursor`, then the strip, then one `STP`. Useful on
  a busy bus: it trades perfect upper-key sync for smaller bursts (each key is
  ~2.6 KB).

Dirty handling: a plugin image arriving sets `g_strip_dirty` or
`g_upper_dirty[idx]` and wakes the animation thread through `g_wake_evt`. If a
tick is due by time it advances the frame; if the wake was only a dirty flag
(`dirty_pending && !time_due`), the tick repaints the dirty items on the current
frame and does not advance the phase. Page switches and button presses therefore
land within microseconds instead of waiting for the next frame boundary.

One `STP` per tick is a hard invariant. Incoming `STP` packets are swallowed
while the compositor is active, so the runtime can never inject a commit in the
middle of a burst and show a half-updated deck.

---

## 10. Self-Pacing off `SDDevice + 0x138`

The transport is a USB HID interrupt pipe; pushing faster than it drains builds a
queue and eventually makes `appendSendData` refuse packets. Rather than sleep a
fixed interval per frame, the animation thread reads the device's pending-queue
byte counter, which the runtime's own HID writer decrements:

```cpp
uint64_t pending = *(volatile uint64_t*)((uint8_t*)dev + 0x138);
```

`wait_queue_drained(dev, 350)` polls that field in 2 ms steps until it reaches
zero or 350 ms elapse, and records how long the wait took. After a tick the
thread waits until `now - last_tick_end ≥ MIN_TICK_GAP_MS` (4 ms), then checks
`now ≥ next_tick` where `next_tick = tick_end + 1000 / fps`.

The effect: the loop runs at `min(target_fps, whatever the bus sustains)`. On the
reference hardware the bus sustains ~9.14 FPS for 11 images per frame, so the
measured rate settles just under the 10 FPS target with a drain wait of 0.0 ms
and no refusals — the thread is paced by the device, not by a timer.

The offset is verified, not guessed. It is the one place where the proxy reads a
private field of the vendor object, and it is read-only. If a future vendor build
moves it, the read returns a non-zero value and the loop degrades to its 350 ms
cap; the only symptom is a lower frame rate, never a crash.

---

## 11. Threading and Lock Discipline

| Lock | Protects | Held during |
| :--- | :--- | :--- |
| `g_comp_mu` | `g_strip_slots`, `g_upper_slots`, `*_has`, dirty flags, pause deadline | slot copy in/out, clear-all reset |
| `g_send_mu` | every call into `appendSendData` / `addClearAllCommand`, template capture | packet emission only |
| `g_log_mu` | the trace log file handle | one `fprintf` + `fclose` |

Rules that keep it deadlock-free:

1. **Never hold `g_comp_mu` while calling into the vendor DLL.** Slots are copied
   out under `g_comp_mu`, the lock is released, then encoding and emission happen
   without it.
2. **`g_send_mu` is acquired exactly once per emission path.** A list hook that
   must decompose its entries calls the single-entry path, which acquires the
   lock per entry — never a second lock acquisition while already holding it.
3. **Lock order is always `g_comp_mu` → release → `g_send_mu`.** No path takes
   them nested in the opposite order.
4. The animation thread is the only producer of `STP`; the exe's threads are only
   consumers of the hooks.

Two threads exist: the exe's own threads (calling the hooks) and
`anim_thread_proc`, created once via `compare_exchange_strong` on
`g_anim_started` after frames and templates are ready.

### DllMain and the loader lock

```cpp
BOOL WINAPI DllMain(HINSTANCE hinst, DWORD reason, LPVOID) {
    if (reason == DLL_PROCESS_ATTACH) {
        g_self = hinst;
        DisableThreadLibraryCalls(hinst);
    } else if (reason == DLL_PROCESS_DETACH) {
        g_stop_anim.store(true, std::memory_order_release);
    }
    return TRUE;
}
```

`DllMain` does no I/O, loads no library, creates no thread, and — on detach —
does not wait. Joining the animation thread from `DLL_PROCESS_DETACH` is a
classic loader-lock deadlock: the thread may be blocked in `LoadLibrary` or in a
GDI+ call that itself needs the loader lock. The stop flag is enough; the process
is tearing down, and the OS reclaims the thread. All real work (GDI+ init,
`LoadLibraryA`, frame files, config) is deferred to the first hook call.

---

## 12. Failure and Backpressure Behaviour

| Condition | Reaction | Recovery |
| :--- | :--- | :--- |
| `appendSendData` returns non-zero | Tick aborted; `g_backpressure_count++`; `[BACKPRESSURE]` logged at most once per 2 s; `Sleep(500)`; `next_tick` reset | Next tick retries from the current frame |
| `appendSendData` returns `-100` (encode failure) | Tick skipped; `[ERROR] … encode failed` rate-limited | Retried next tick |
| JPEG ≥ 65,500 B | Packet refused locally (`append_packet` returns `-1`); `encode_bounded` retries at the fallback quality first | Next tick |
| Frame files missing or wrong size | The corresponding path is disabled (`g_frames_ok` / `g_upper_frames_ok`); hooks fall back to forwarding | Fix the files and restart |
| `SDLibrary1_orig.dll` or a Qt symbol missing | Hooks return `-1`; `[ERROR]` lines say what could not be resolved | Reinstall / rebuild |
| Device pointer null | Thread idles at 20 ms | Picked up when the exe first calls a hook |

Quality ladder: `encode_bounded` encodes at the primary quality and, if the
result exceeds the soft limit (45,000 B for the strip, 10,000 B per key),
re-encodes once at a lower quality. Anything that still reaches 65,500 B is
dropped rather than sent. Measured sizes on the reference frames: strip ≈ 8–9 KB,
upper key ≈ 2.6 KB.

Encoding cost is small because neither the composite nor the encoder allocates
per pixel: measured average build time for a full 11-image tick is **0.2 ms**.

---

## 13. Trace Log

`aurora\trace.log` is append-only text, one line per event, opened and closed per
write (no long-lived handle, so the file can be read while the app runs).

| Prefix | Emitted when | Notable fields |
| :--- | :--- | :--- |
| `[ANIM]` | thread start/stop | `mode`, `target_fps`, `upper_per_tick`, `frames` |
| `[ERROR]` | missing asset, encode or resolve failure | free text, rate-limited per 2 s |
| `[BACKPRESSURE]` | device refused a packet | `appendSendData ret=…` |
| `[HEARTBEAT]` | every 50 rendered frames | see below |

```text
[HEARTBEAT] rendered_frames=… frame=… target_fps=… real_fps=… upper_per_tick=… strip_jpg=… upper_bytes=… upper_sent=… avg_build_ms=… avg_drain_ms=… backpressure=…
```

- `rendered_frames` — monotonic count since start.
- `frame` — current index in the 48-frame loop.
- `target_fps` / `upper_per_tick` — the parsed config (not the live rate).
- `real_fps` — measured over the heartbeat window; compare with `target_fps`.
- `strip_jpg` — encoded strip payload size for the last tick in the window.
- `upper_bytes` / `upper_sent` — total key payload and number of keys sent in the
  last tick.
- `avg_build_ms` — mean tick duration since start (compose + encode + emit).
- `avg_drain_ms` — mean time spent waiting for `SDDevice + 0x138` to reach zero.
- `backpressure` — cumulative refused packets since start. `0` is the expected
  steady state.

Field-by-field interpretation lives in [TROUBLESHOOTING.md](TROUBLESHOOTING.md).

---

## 14. Why Not the Flash Path

The device also accepts a flash background-image command (`BGPIC`) with a
companion clear (`BGCLE`). It would let you store a persistent scene on the
device, and it is exactly what this project refuses to use:

- flash has limited erase cycles and a failed write can leave a panel that no
  longer renders,
- the vendor app also owns that blob, and a bad write is not undoable from
  software,
- every `BAT` packet is volatile: a power cut, a crash, or a kill restores the
  previous scene.

Everything the compositor emits is `type=5` (RAM image) and `type=13` (commit).
`BGPIC`, `BGCLE`, and the flash command surface are never constructed anywhere in
`src/proxy.cpp`. That is the whole safety argument, and it is checkable by
reading one file.

---

## 15. Data Flow Summary

```mermaid
flowchart LR
    IN["Plugin paints 176x112 or<br/>112x112 RGBA-on-black tile"] --> DEC["GDI+ decode, 180° to upright,<br/>BGR→RGB, stride strip"]
    DEC --> SLOT["g_strip_slots[0..3]<br/>g_upper_slots[0..9]"]
    FR["48-frame pack<br/>(procedural aurora)"] --> COMP
    SLOT --> COMP["composite_strip / composite_tile<br/>key_pixel a = (d-12)/36, corners masked"]
    REF["ref_strip / ref_upper"] --> COMP
    COMP --> ENC["GDI+ JPEG, 180° flip, q ladder,<br/>65,500 B ceiling"]
    ENC --> PKT["ImageStruct 0x60<br/>type=5, slot"]
    PKT --> SND["g_send_mu → appendSendData"]
    SND --> STP["Sleep(2) → type=13 STP"]
```

Per-frame budget at `ANIM_FULL` defaults: 1 strip (~8–9 KB) + 10 keys (~2.6 KB
each) ≈ **35.4 KB**, ~0.2 ms of CPU, 0.0 ms of drain wait, one commit.
