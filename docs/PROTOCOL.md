# Protocol Reference

Wire-level notes for the image path between the Stream Dock runtime and the
AJAZZ AKP05E panel. Everything here is derived from observing traffic that the
official runtime emits through `SDDevice::appendSendData`, and from the
reconstruction performed by `src/proxy.cpp`.

> Scope: this document covers the **logical** command packets the proxy builds
> and parses. It does not describe, and the project does not reimplement, the
> vendor USB HID framing. See [§1](#1-layers).

---

## 1. Layers

| Layer | Owner | What it carries | Reimplemented here? |
| :--- | :--- | :--- | :--- |
| **USB HID** | vendor DLL + Qt | HID output reports on the interrupt OUT pipe, polled by the panel | ❌ No |
| **Device queue** | `SDDevice` | ordered queue of command packets, drained by a writer thread | ❌ No (we enqueue into it) |
| **Command packet** | `ImageStruct` (0x60 B) | one image transfer or one commit | ✅ Yes |

The proxy sits at the command-packet layer. It never opens a device, never writes
a HID report, and never reimplements the transfer protocol. It hands 96-byte
command descriptors to the vendor's own `appendSendData`, which already knows how
to serialize them; the vendor's writer thread then drains the queue onto the
wire. That is why the transport framing below is described only as far as the
proxy can observe it: **the packet's payload is a complete, standalone file, and
the queue counter at `SDDevice + 0x138` is the byte total still waiting to be
written.**

What we do rely on:

- Reports are emitted in FIFO order and a command packet is never split,
- the queue counter at `+0x138` counts pending bytes and is decremented by the
  writer thread as reports leave,
- `appendSendData` returns non-zero when it will not accept a packet (the queue
  is saturated),
- image payloads travel as-is (a baseline JPEG is what the panel decodes).

### Logical report structure

From the proxy's side, one queued item looks like:

```text
[ type: 4 B ][ opaque header: 40 B ][ slot: 1 B ][ pad: 3 B ][ payload: QByteArray ][ rect + flags: 24 B ][ aux: 2 × QByteArray ]
  +0x00                                                                   ...                              +0x50   +0x58
```

- `type` — `5` for an image, `13` for a commit. The 8-byte command tag that names
  them lives in the opaque header (see [§2](#2-command-tags)).
- `slot` — which region of the panel the packet addresses.
- `payload` — for type 5, a baseline JPEG; for type 13, a fixed 1,024-byte
  commit block.
- `rect + flags` and `aux` — carried through from a captured template; the proxy
  reproduces them but does not interpret them.

---

## 2. Command Tags

Each command packet's payload block begins with an 8-byte ASCII tag padded with
NULs:

| Tag (hex) | Tag (ASCII) | `type` | Meaning |
| :--- | :--- | :---: | :--- |
| `43 52 54 00 00 42 41 54` | `CRT\0\0BAT` | `5` | **Batch image — volatile RAM.** |
| `43 52 54 00 00 53 54 50` | `CRT\0\0STP` | `13` | **Stop / commit — present the batch.** |

Both tags are three letters padded to an 8-byte field. The firmware also
understands persistent-storage commands (`BGPIC` to write a background image to
flash, `BGCLE` to erase it); their tags are deliberately not reproduced here
because this project never builds them. `BAT` and `STP` are the only tags that
appear anywhere in `src/proxy.cpp` — see
[§7](#7-flash-commands--explicitly-not-used).

---

## 3. Slot Map

The panel is a 5×2 keypad above an 800×112 touch strip. The runtime addresses
regions by a one-byte wire key:

| Wire slot | Region | Geometry | Notes |
| :---: | :--- | :---: | :--- |
| `1` | **bottom touch strip, full width** | **800 × 112** | The compositor's main target: one gap-free image for the whole strip. |
| `2` – `4` | strip bands | 176 × 112 each | Incoming only: the stock runtime paints the strip as four bands on slots 1–4. |
| `5` | unused / reserved | — | Never emitted by the proxy. |
| `6` – `10` | keypad **row 1** (lower row), columns 0–4 | 112 × 112 | Wire order runs left to right. |
| `11` – `15` | keypad **row 0** (upper row), columns 0–4 | 112 × 112 | Wire order runs left to right. |
| `0`, `16+` | — | — | Not valid image slots; never emitted. |

```text
           col0    col1    col2    col3    col4
row 0      11      12      13      14      15
row 1       6       7       8       9      10
        ┌───────────────────────────────────────┐
strip   │            1  (800 × 112)             │   slots 2–4 = stock bands
        └───────────────────────────────────────┘
```

Logical index mapping used by the compositor (`idx` 0–9):

```text
row  = idx < 5 ? 0 : 1
col  = idx < 5 ? idx : idx - 5
wire = row == 0 ? 11 + col : 6 + col
```

`SLOT_X` for the four strip bands, when compositing from the incoming 176×112
tiles: `{12, 212, 412, 612}`. The stock runtime paints the same four bands
back-to-back from x = 0, leaving 800 − 4×176 = **96 px** unaddressed; those are
the black seams the compositor removes by sending one 800×112 image to slot 1.

---

## 4. Type 5 — `BAT` (RAM Image Transfer)

A type-5 packet replaces the image of one slot in volatile memory.

| Field | Value |
| :--- | :--- |
| `type` | `5` |
| `slot` (`+0x2C`) | `1`, `6`–`15` |
| Payload | A complete **baseline JPEG** file, `FF D8 … FF D9` |
| Payload tag | `CRT\0\0BAT` (carried in the template header) |
| Dimensions | Implied by the slot: 800×112 for slot 1, 112×112 for 6–15 |
| Persistence | None. Cleared by power loss, a new `BAT`, or `addClearAllCommand` |
| Size ceiling | **65,500 bytes** hard limit |

Rules:

1. **One image per packet.** No chunking, no delta encoding, no compression
   beyond the JPEG itself.
2. **The JPEG dimensions must match the slot.** The panel does not scale; a
   mis-sized JPEG is drawn at the wrong pitch or rejected. The proxy refuses to
   encode anything other than 800×112 or 112×112.
3. **Baseline, not progressive.** Progressive scans have no `SOF0`; the decoder
   in the panel expects baseline.
4. **No EXIF, no ICC, no trailing data.** GDI+'s encoder emits a minimal `JFIF`
   header; the proxy forwards its output unmodified.
5. **Order within a batch is arbitrary**, but all `BAT` packets must precede the
   `STP` that presents them.
6. **A `BAT` is not visible until an `STP` commits it.** Writing slot 1 without a
   commit leaves the previous picture on the glass.

### Measured payload sizes

| Quantity | Value |
| :---: | :---: |
| Strip 800×112 — primary quality | ≈ 8–9 KB (soft limit 45,000 B) |
| Upper key 112×112 — primary quality | ≈ 2.6 KB (soft limit 10,000 B) |
| Full tick, 11 images | **≈ 35.4 KB** |
| Hard ceiling, any single packet | **65,500 B** |

Encoding uses a two-step ladder: encode at the primary quality; if the result is
over the soft limit, discard it and re-encode once at the fallback quality; if
that is still ≥ 65,500 B, the packet is refused locally and never queued. A
refused packet costs one dropped frame, never a malformed transfer.

---

## 5. Type 13 — `STP` (Commit)

A type-13 packet commits everything queued before it. It carries no image.

| Field | Value |
| :--- | :--- |
| `type` | `13` |
| `slot` | `0` (ignored) |
| Payload | 1,024-byte fixed block beginning `CRT\0\0STP` |
| Payload length | 1,024 (`g_stp_payload_len`) |
| Effect | Panels latch the queued RAM images and present them |

### Synchronization rules

1. **Exactly one `STP` per tick.** The animation thread is the only producer.
2. **Incoming `STP` packets are swallowed.** The first one is captured as a
   template; afterwards, while the compositor owns commits (`ANIM_FULL`,
   `ANIM_STRIP`, `STATIC`), any type-13 arriving from the runtime returns `0`
   without being forwarded. This is what guarantees "no raw `STP` leak": a commit
   issued by the runtime mid-burst would present a half-updated deck — some keys
   on frame `f`, others on `f−1`.
3. **Settle window ≈ 2 ms.** After the last image packet is queued, the tick
   sleeps 2 ms before issuing `STP`. This lets the final image's last MCU row
   finish landing before the commit is interpreted. Measured on the reference
   hardware, 2 ms is enough and costs nothing measurable (the drain counter is
   already zero at that point).
4. **Never reorder.** One commit per tick, after all images of that tick, before
   any image of the next. The proxy holds `g_send_mu` per emission, so a
   concurrent plugin update cannot slip between a tick's last `BAT` and its `STP`.
5. **The commit is the frame boundary.** Two ticks are one animation step: the
   strip and all ten keys are encoded from the same frame index `f`, so the
   panel's single latch advances the whole deck at once.

---

## 6. Rotation and JPEG Geometry

The panel is mounted rotated 180° relative to the image buffers the runtime
produces: a buffer that is upright in memory appears upside down on the glass
unless it is flipped. Every JPEG the proxy emits is therefore rotated 180°
(`Gdiplus::RotateFlip(Rotate180FlipNone)`) after compositing, and every JPEG it
ingests from the runtime is rotated 180° back (`RotateFlip`) on arrival so the
stored foreground is upright.

Selection of the MCU grid (what the encoder's `SOF0` actually says):

| Image | Width × Height | MCU (16×16) columns | MCU rows | Chroma |
| :--- | :---: | :---: | :---: | :--- |
| Strip | 800 × 112 | 800 / 16 = **50** | 112 / 16 = **7** | 4:2:0 |
| Upper key | 112 × 112 | 112 / 16 = **7** | 112 / 16 = **7** | 4:2:0 |

- 112 and 800 are both multiples of 16, so there is no partial MCU and no
  padding ambiguity.
- 4:2:0 halves both chroma planes; the luma plane still covers every 16×16 MCU.
- Because the image is stored in baseline top-to-bottom scan order and displayed
  rotated, **display row `y = 0..15` corresponds to the last MCU row in the
  JPEG bitstream** (MCU row 6 of 0..6 for a 112-tall image, row 6 of 0..6 for the
  strip too). This is the fact that explains a strip which looks correct in a
  viewer but lands at the wrong edge on the panel: strip geometry is verified
  against the last MCU row, not the first.
- Practical check when debugging: decode a captured packet, rotate it 180°, and
  compare with what you expect. Never compare an unrotated decode with the panel.

Rendering path (`src/proxy.cpp`):

```text
RGB24 upright buffer
  → Gdiplus::Bitmap(w, h, PixelFormat24bppRGB): R,G,B written as B,G,R, 4-byte stride padding zeroed
  → RotateFlip(Rotate180FlipNone)
  → Save() with the image/jpeg encoder and a quality parameter
  → IStream → HGLOBAL → vector<uint8_t>
```

GDI+'s 24bppRGB memory layout is **B, G, R** with each row padded to a 4-byte
boundary. The input copy swaps channels and zeroes the padding; forgetting either
produces the classic blue-tinted, sheared strip.

---

## 7. Flash Commands — Explicitly Not Used

The protocol also defines persistent-storage commands. They are never
constructed, never encoded, and never forwarded from the proxy:

| Command | Tag | What it does | Why it is excluded |
| :--- | :--- | :--- | :--- |
| `BGPIC` | `CRT\0\0BGP` | Writes a background image into the device's flash (SPI NOR, sector-erased) | Erase cycles are finite; a partial write or power loss during erase can leave the panel unable to draw its own boot screen. The vendor app owns the same blob. |
| `BGCLE` | `CRT\0\0BGC` | Erases the flash-resident background | Same as above; a bad erase is not recoverable from software. |

Consequences of the exclusion, all deliberate:

- **Power-cut safe.** Pull the cable mid-frame and the panel comes back showing
  whatever the official runtime last flashed, not a half-written scene.
- **No erase wear.** The panel's flash sees exactly the writes the official app
  performs, and nothing from this project.
- **No recovery mode needed.** There is no state a user can enter that requires
  vendor tooling to undo.
- **Verifiable.** `BGPIC` / `BGCLE` appear in `src/proxy.cpp` only in comments.

If you want a permanent scene, use the official application's own background
feature. This project animates RAM only.

---

## 8. Trace Heartbeat

Every 50 rendered frames the proxy appends one line to `aurora\trace.log`:

```text
[HEARTBEAT] rendered_frames=… frame=… target_fps=… real_fps=… upper_per_tick=… strip_jpg=… upper_bytes=… upper_sent=… avg_build_ms=… avg_drain_ms=… backpressure=…
```

| Field | Unit | Meaning | Healthy value |
| :--- | :---: | :--- | :--- |
| `rendered_frames` | count | Ticks completed since start | increasing by 50 per line |
| `frame` | 0–47 | Current index in the 48-frame loop | cycles steadily; should differ between consecutive lines |
| `target_fps` | Hz | Configured cap (from `mode.txt` or the mode default) | 10 in `ANIM_FULL`, 12 in `ANIM_STRIP` |
| `real_fps` | Hz | Measured over the last heartbeat window | just under `target_fps` (≈ 9.1 at the reference bus rate) |
| `upper_per_tick` | 0–10 | Keys composed per tick | 10 in `ANIM_FULL` default; 0 in `ANIM_STRIP` |
| `strip_jpg` | bytes | Encoded strip payload of the last tick in the window | 8,000–9,000 |
| `upper_bytes` | bytes | Total key payload of the last tick in the window | ≈ 26,000 when 10 keys are sent |
| `upper_sent` | count | Keys emitted in the last tick | equals `upper_per_tick` in steady state |
| `avg_build_ms` | ms | Mean tick duration: compose + encode + enqueue | ≈ 0.2 |
| `avg_drain_ms` | ms | Mean time waiting for `SDDevice + 0x138` to reach 0 | 0.0 in steady state |
| `backpressure` | count | Cumulative refused packets since start | **0** |

Reading two consecutive lines together is the fastest health check:

```text
[HEARTBEAT] rendered_frames=29000 frame=24 target_fps=10 real_fps=9.14 upper_per_tick=10 strip_jpg=8640 upper_bytes=26840 upper_sent=10 avg_build_ms=0.2 avg_drain_ms=0.0 backpressure=0
[HEARTBEAT] rendered_frames=29050 frame=26 target_fps=10 real_fps=9.14 upper_per_tick=10 strip_jpg=8832 upper_bytes=26830 upper_sent=10 avg_build_ms=0.2 avg_drain_ms=0.0 backpressure=0
```

- `frame` advancing by 2 per 50 rendered ticks means most ticks were dirty-only
  repaints (expected when plugins are updating their text).
- `real_fps` well below `target_fps` **with** `avg_drain_ms` near zero means the
  time went into build, not into waiting — see
  [TROUBLESHOOTING.md](TROUBLESHOOTING.md).
- `backpressure` climbing above 0 means the bus is saturated; lower `-Fps` or
  `-UpperPerTick`.

Other lines in the log: `[ANIM] thread started mode=… target_fps=… upper_per_tick=…
frames=48`, `[ERROR] …` (rate-limited to one per 2 s), and `[BACKPRESSURE]
appendSendData ret=… -> abort tick, sleep 500ms` (also rate-limited).

---

## 9. One Tick, End to End

```text
t+0.0 ms  wait_queue_drained(): poll *(u64*)(SDDevice + 0x138) until 0 or 350 ms
t+0.0 ms  for idx in 0..9:  compose 112x112 from upper_frames[f] + keyed plugin foreground
                             encode JPEG (q primary, fallback), flip 180°
                             enqueue type=5, slot = wire_slot_for_key(idx)
t+0.1 ms  compose 800x112 from strip_frames[f] + 4 keyed strip bands at x=12,212,412,612
                             encode JPEG, flip 180°
                             enqueue type=5, slot = 1
t+0.2 ms  Sleep(2)
t+2.2 ms  enqueue type=13 (STP, 1,024 B)
t+2.2 ms  rendered_frames++, reset next_tick = now + 1000/fps, frame = (frame+1) % 48
```

In `ANIM_STRIP`, the key loop is skipped entirely. In `STATIC`, the strip is
composed once at init and no thread runs. In `BYPASS`, nothing above happens.

---

## 10. Known Limits

- **One panel per process.** The proxy stores the `SDDevice*` it first sees in a
  single global; a second device in the same process would share the state.
- **Slot 5 is unused.** It may carry a firmware-side function; the proxy never
  emits it.
- **The queue counter offset (`+0x138`) is a private field.** It is read-only and
  failure-tolerant (a non-zero value only slows the loop to its 350 ms cap).
- **Only baseline JPEG.** Progressive JPEGs and 4:4:4 chroma are not emitted;
  the panel's decoder is not documented to support them.
- **No alpha channel.** Transparency is expressed as pixel-equality with the
  reference frame, not as an alpha plane. A plugin that paints an animated
  gradient will be keyed as foreground (see [ARCHITECTURE.md](ARCHITECTURE.md) §7).
