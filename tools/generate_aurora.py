#!/usr/bin/env python3
"""Procedural 48-frame synchronized aurora frame generator.

Builds the frame pack consumed by the seamless-aurora compositor proxy:

    ref_strip_800x112.raw   800x112x3 = 268,800 bytes  RGB24 (keying reference)
    ref_upper_560x224.raw   560x224x3 = 376,320 bytes  RGB24 (5x2 tiles of 112)
    strip_00..47.raw       48 x 268,800 bytes RGB24
    upper_00..47.raw       48 x 376,320 bytes RGB24

Every frame is sampled at ``phase = 2*pi*f/48`` (f = 0..47) from a wave field
that is periodic in ``phase`` with period ``2*pi``, so frame 47 rolls back into
frame 0 seamlessly (measured seam ``max_abs_diff <= 6``).  Spatial content is
band-limited (only low-frequency octaves) so the strip and tiles stay small
when the proxy JPEG-encodes them (strip 800x112 @ q78 < 12 KB, each 112x112
tile @ q74 < 6 KB).

With no inputs the tool synthesizes its own dark teal / cyan / violet aurora
backgrounds from a fixed seed, so the output is fully deterministic and needs
no external assets.  Optional inputs:

    --strip-bg PNG      your own 800x112 background for the touch strip
    --upper-bg PNG      your own 560x224 (or 600x240) keypad background
    --preview-gif PATH  800x360 animation preview, 48 frames @ 100 ms, loop=0
    --tile-pack DIR     clean 176x112 strip slices at x = 12, 212, 412, 612
                        for gap-free background tiles in the device software
"""
from __future__ import annotations

import argparse
import io
import re
import sys
from pathlib import Path
from typing import Iterable

import numpy as np
from PIL import Image

# ---------------------------------------------------------------------------
# Geometry / contract constants
# ---------------------------------------------------------------------------
N_FRAMES = 48
PHASE_STEP = 2.0 * np.pi / N_FRAMES

STRIP_W, STRIP_H = 800, 112
UPPER_W, UPPER_H = 560, 224          # 5 columns x 2 rows of 112x112
TILE = 112
SLOT_X: tuple[int, ...] = (12, 212, 412, 612)
TILE_W_STRIP = 176                   # width of one touch-strip display slot

STRIP_BYTES = STRIP_W * STRIP_H * 3  # 268,800
UPPER_BYTES = UPPER_W * UPPER_H * 3  # 376,320

DEFAULT_SEED = 20261215
REPO_ROOT = Path(__file__).resolve().parent.parent
DEFAULT_OUT = REPO_ROOT / "aurora" / "frames"

# ---------------------------------------------------------------------------
# Motion / tone calibration (same wave, peak and dark-band calibration as the
# original 48-frame pack: breathing peak 22 +/- 4 RGB, strip luma at 80 % of
# the keypad luma, damped modulation below y = 82 for crisp overlay text)
# ---------------------------------------------------------------------------
TARGET_PEAK = 22.0
PEAK_BREATH = 4.0
STRIP_DELTA_SCALE = 1.0
DARK_BAND_Y = 82
DARK_BAND_DELTA = 0.45
DARK_BAND_BASE = 0.93
STRIP_LUMA_TARGET = 0.80

# Procedural backgrounds only: baked gradient that keeps the lower part of the
# strip darker than the upper part even before the delta damping is applied.
STRIP_BAKE_DARK_Y = 82
STRIP_BAKE_DARK_FACTOR = 0.80

JPEG_Q_STRIP = 78
JPEG_Q_TILE = 74
JPEG_STRIP_TARGET_KB = 12.0
JPEG_TILE_TARGET_KB = 6.0

GIF_W, GIF_H = 800, 360
GIF_DURATION_MS = 100
SEAM_LIMIT = 6
VERIFY_SAMPLE_FRAMES = (0, 12, 24, 36)

# ---------------------------------------------------------------------------
# Palette (deep navy base, teal / cyan curtains, violet accents)
# ---------------------------------------------------------------------------
COL_BASE = np.array([3.0, 7.0, 15.0], dtype=np.float32)
COL_TEAL = np.array([6.0, 64.0, 88.0], dtype=np.float32)
COL_VIOLET = np.array([74.0, 28.0, 116.0], dtype=np.float32)


# ---------------------------------------------------------------------------
# Low-frequency (band-limited) noise helpers
# ---------------------------------------------------------------------------
def _bilinear(grid: np.ndarray, h: int, w: int) -> np.ndarray:
    """Bilinearly upsample a small grid to (h, w) float32."""
    gh, gw = grid.shape
    ys = np.linspace(0.0, gh - 1.0, h, dtype=np.float32)
    xs = np.linspace(0.0, gw - 1.0, w, dtype=np.float32)
    y0 = np.floor(ys).astype(np.int32)
    x0 = np.floor(xs).astype(np.int32)
    y1 = np.minimum(y0 + 1, gh - 1)
    x1 = np.minimum(x0 + 1, gw - 1)
    ty = (ys - y0).astype(np.float32)[:, None]
    tx = (xs - x0).astype(np.float32)[None, :]
    a = grid[np.ix_(y0, x0)]
    b = grid[np.ix_(y0, x1)]
    c = grid[np.ix_(y1, x0)]
    d = grid[np.ix_(y1, x1)]
    top = a + (b - a) * tx
    bot = c + (d - c) * tx
    return top + (bot - top) * ty


def _smooth(field: np.ndarray, passes: int = 2) -> np.ndarray:
    """Separable binomial blur (removes any stair-stepping from the upsample)."""
    out = field.astype(np.float32)
    for _ in range(passes):
        out = (np.roll(out, 1, axis=1) + 2.0 * out + np.roll(out, -1, axis=1)) * 0.25
        out = (np.roll(out, 1, axis=0) + 2.0 * out + np.roll(out, -1, axis=0)) * 0.25
    return out


def _value_noise(rng: np.random.Generator, h: int, w: int, rows: int, cols: int,
                 passes: int = 2) -> np.ndarray:
    """Smooth value noise with feature size about (h/rows) x (w/cols)."""
    grid = rng.random((rows, cols), dtype=np.float32)
    return _smooth(_bilinear(grid, h, w), passes)


def _normalize01(field: np.ndarray, lo_pct: float = 2.0, hi_pct: float = 98.0) -> np.ndarray:
    lo = float(np.percentile(field, lo_pct))
    hi = float(np.percentile(field, hi_pct))
    return np.clip((field - lo) / max(hi - lo, 1e-6), 0.0, 1.0)


def _curtain(rng: np.random.Generator, h: int, w: int, cols: int,
             v_top: float, v_bottom: float) -> np.ndarray:
    """Horizontal curtain envelope in [0.55, 1.0], brightest near the top."""
    band = _normalize01(_value_noise(rng, 1, w, 1, cols))[0]   # 1-D envelope across x
    vprof = np.linspace(v_top, v_bottom, h, dtype=np.float32)[:, None]
    return np.clip(0.55 + 0.45 * band[None, :] * vprof, 0.0, 1.0).astype(np.float32)


def _palette(t_teal: np.ndarray, t_violet: np.ndarray, curtain: np.ndarray) -> np.ndarray:
    """Map two noise fields onto the dark teal / cyan / violet palette."""
    a = (t_teal ** 1.6) * curtain
    b = (t_violet ** 1.8) * (1.0 - 0.45 * curtain)
    rgb = COL_BASE + COL_TEAL * a[..., None] + COL_VIOLET * b[..., None]
    return np.clip(np.rint(rgb), 0.0, 255.0).astype(np.uint8)


# ---------------------------------------------------------------------------
# Procedural backgrounds
# ---------------------------------------------------------------------------
def build_procedural_strip(rng: np.random.Generator) -> np.ndarray:
    """Synthesize the 800x112 touch-strip background (RGB24)."""
    field = (
        0.56 * _value_noise(rng, STRIP_H, STRIP_W, 3, 12)
        + 0.26 * _value_noise(rng, STRIP_H, STRIP_W, 5, 24)
        + 0.12 * _value_noise(rng, STRIP_H, STRIP_W, 8, 44)
        + 0.06 * _value_noise(rng, STRIP_H, STRIP_W, 12, 72)
    )
    accent = (
        0.58 * _value_noise(rng, STRIP_H, STRIP_W, 3, 9)
        + 0.30 * _value_noise(rng, STRIP_H, STRIP_W, 5, 18)
        + 0.12 * _value_noise(rng, STRIP_H, STRIP_W, 8, 30)
    )
    curtain = _curtain(rng, STRIP_H, STRIP_W, 8, v_top=1.00, v_bottom=0.72)
    rgb = _palette(_normalize01(field), _normalize01(accent), curtain)

    ramp = np.ones(STRIP_H, dtype=np.float32)
    ramp[STRIP_BAKE_DARK_Y:] = STRIP_BAKE_DARK_FACTOR
    faded = np.clip(np.rint(rgb.astype(np.float32) * ramp[:, None, None]), 0.0, 255.0)
    return faded.astype(np.uint8)


def build_procedural_upper(rng: np.random.Generator) -> np.ndarray:
    """Synthesize the 560x224 keypad background (RGB24, 5x2 tiles)."""
    field = (
        0.56 * _value_noise(rng, UPPER_H, UPPER_W, 3, 8)
        + 0.26 * _value_noise(rng, UPPER_H, UPPER_W, 6, 17)
        + 0.12 * _value_noise(rng, UPPER_H, UPPER_W, 10, 32)
        + 0.06 * _value_noise(rng, UPPER_H, UPPER_W, 14, 48)
    )
    accent = (
        0.58 * _value_noise(rng, UPPER_H, UPPER_W, 4, 7)
        + 0.30 * _value_noise(rng, UPPER_H, UPPER_W, 7, 14)
        + 0.12 * _value_noise(rng, UPPER_H, UPPER_W, 10, 24)
    )
    curtain = _curtain(rng, UPPER_H, UPPER_W, 7, v_top=1.00, v_bottom=0.70)
    return _palette(_normalize01(field), _normalize01(accent), curtain)


def load_strip_bg(path: Path) -> np.ndarray:
    """Load a user supplied 800x112 strip background."""
    with Image.open(path) as im:
        rgb = im.convert("RGB")
        if rgb.size != (STRIP_W, STRIP_H):
            raise ValueError(f"--strip-bg must be {STRIP_W}x{STRIP_H}, got {rgb.size[0]}x{rgb.size[1]}")
        return np.asarray(rgb, dtype=np.uint8).copy()


def load_upper_bg(path: Path) -> np.ndarray:
    """Load a user supplied keypad background (560x224 or 600x240)."""
    with Image.open(path) as im:
        rgb = im.convert("RGB")
        if rgb.size == (UPPER_W, UPPER_H):
            return np.asarray(rgb, dtype=np.uint8).copy()
        if rgb.size == (600, 240):
            out = np.zeros((UPPER_H, UPPER_W, 3), dtype=np.uint8)
            for row in range(2):
                for col in range(5):
                    tile = rgb.crop((col * 120, row * 120, (col + 1) * 120, (row + 1) * 120))
                    tile = tile.resize((TILE, TILE), Image.Resampling.LANCZOS)
                    out[row * TILE:(row + 1) * TILE, col * TILE:(col + 1) * TILE] = np.asarray(tile, dtype=np.uint8)
            return out
    raise ValueError(
        f"--upper-bg must be {UPPER_W}x{UPPER_H} or 600x240, got {rgb.size[0]}x{rgb.size[1]}"
    )


# ---------------------------------------------------------------------------
# Wave field (periodic in phase -> seamless 48-frame loop)
# ---------------------------------------------------------------------------
def build_upper_uv() -> tuple[np.ndarray, np.ndarray]:
    """u in [0,1] across 5 columns; rows occupy v bands [0,0.34] and [0.36,0.70]."""
    bands = ((0.00, 0.34), (0.36, 0.70))
    u = np.empty((UPPER_H, UPPER_W), dtype=np.float32)
    v = np.empty((UPPER_H, UPPER_W), dtype=np.float32)
    xs = np.arange(TILE, dtype=np.float32)
    ys = np.arange(TILE, dtype=np.float32)
    for row in range(2):
        v0, v1 = bands[row]
        vv = v0 + ((ys + 0.5) / TILE) * (v1 - v0)
        for col in range(5):
            uu = (col + (xs + 0.5) / TILE) / 5.0
            u[row * TILE:(row + 1) * TILE, col * TILE:(col + 1) * TILE] = uu[None, :]
            v[row * TILE:(row + 1) * TILE, col * TILE:(col + 1) * TILE] = vv[:, None]
    return u, v


def build_strip_uv() -> tuple[np.ndarray, np.ndarray]:
    """Bottom strip occupies v in [0.74, 1.00], u in [0,1] across 800 px."""
    xs = np.arange(STRIP_W, dtype=np.float32)
    ys = np.arange(STRIP_H, dtype=np.float32)
    u = np.broadcast_to(((xs + 0.5) / STRIP_W)[None, :], (STRIP_H, STRIP_W)).copy()
    v = np.broadcast_to((0.74 + ((ys + 0.5) / STRIP_H) * 0.26)[:, None], (STRIP_H, STRIP_W)).copy()
    return u, v


def raw_delta(u: np.ndarray, v: np.ndarray, phase: float) -> np.ndarray:
    """Return (3, H, W) float32 RGB modulation for ``phase``.

    Every component is periodic in ``phase`` with period 2*pi, so sampling at
    phase = 2*pi*f/48 is mathematically seamless.  Spatial frequencies stay low
    (wavelengths >= ~500 px) which keeps gradients JPEG friendly.
    """
    tau = 2.0 * np.pi
    c1 = np.sin(tau * (1.10 * u + 0.55 * v) - phase + 0.2)
    c2 = np.sin(tau * (0.75 * u - 0.40 * v) - 2.0 * phase + 0.9)
    c3 = np.cos(tau * (1.35 * u + 0.85 * v) - phase + 2.0)
    env = 0.975 + 0.025 * np.sin(tau * (0.60 * u + 0.25 * v) - phase + 0.5)
    dr = env * (0.25 * c1 + 0.15 * c3)
    dg = env * (0.55 * c1 + 0.30 * c2 + 0.20 * c3)
    db = env * (0.45 * c1 + 0.55 * c2 + 0.45 * c3)
    return np.stack([dr, dg, db]).astype(np.float32)


def luma(rgb: np.ndarray) -> np.ndarray:
    a = rgb.astype(np.float32)
    return 0.299 * a[..., 0] + 0.587 * a[..., 1] + 0.114 * a[..., 2]


# ---------------------------------------------------------------------------
# Frame synthesis
# ---------------------------------------------------------------------------
def generate_frames(ref_strip: np.ndarray, ref_upper: np.ndarray) -> tuple[np.ndarray, np.ndarray, dict]:
    """Render the 48 strip and 48 keypad frames from the two references."""
    upper_u, upper_v = build_upper_uv()
    strip_u, strip_v = build_strip_uv()
    phases = [2.0 * np.pi * f / N_FRAMES for f in range(N_FRAMES)]

    # Calibrate every frame to a breathing peak of 22 +/- 4 RGB units.
    upper_deltas: list[np.ndarray] = []
    strip_deltas: list[np.ndarray] = []
    for phase in phases:
        ru = raw_delta(upper_u, upper_v, phase)
        rs = raw_delta(strip_u, strip_v, phase)
        desired_peak = TARGET_PEAK + PEAK_BREATH * float(np.sin(phase + 0.7))
        upper_deltas.append(ru * (desired_peak / max(float(np.max(np.abs(ru))), 1e-6)))
        strip_deltas.append(rs * (desired_peak / max(float(np.max(np.abs(rs))), 1e-6)))

    ref_strip_f = ref_strip.astype(np.float32)
    ref_upper_f = ref_upper.astype(np.float32)

    # Luma calibration: strip at STRIP_LUMA_TARGET of the keypad luma.
    upper_luma_mean = float(np.mean([
        float(luma(np.clip(ref_upper_f + d.transpose(1, 2, 0), 0.0, 255.0)).mean()) for d in upper_deltas
    ]))
    strip_delta_luma_mean = float(np.mean([
        float(luma((d * STRIP_DELTA_SCALE).transpose(1, 2, 0)).mean()) for d in strip_deltas
    ]))
    base_strip_luma = max(float(luma(ref_strip_f).mean()), 1e-6)
    strip_base_scale = (STRIP_LUMA_TARGET * upper_luma_mean - strip_delta_luma_mean) / base_strip_luma
    strip_base_scale = float(np.clip(strip_base_scale, 0.70, 1.0))

    def compose_strip(scale_base: float, ds: np.ndarray) -> np.ndarray:
        st = ref_strip_f * scale_base + (ds * STRIP_DELTA_SCALE).transpose(1, 2, 0)
        st[DARK_BAND_Y:, :, :] = (
            ref_strip_f[DARK_BAND_Y:, :, :] * (scale_base * DARK_BAND_BASE)
            + (ds[:, DARK_BAND_Y:, :] * (STRIP_DELTA_SCALE * DARK_BAND_DELTA)).transpose(1, 2, 0)
        )
        return st

    for _ in range(3):
        probe = np.stack([compose_strip(strip_base_scale, ds) for ds in strip_deltas])
        measured = float(np.mean([float(luma(fr).mean()) for fr in probe]))
        if measured <= 0.0:
            break
        ratio_now = measured / max(upper_luma_mean, 1e-6)
        if abs(ratio_now - STRIP_LUMA_TARGET) < 0.002:
            break
        strip_base_scale = float(np.clip(strip_base_scale * (STRIP_LUMA_TARGET / ratio_now), 0.70, 1.0))

    strip_frames = np.zeros((N_FRAMES, STRIP_H, STRIP_W, 3), dtype=np.uint8)
    upper_frames = np.zeros((N_FRAMES, UPPER_H, UPPER_W, 3), dtype=np.uint8)
    for f in range(N_FRAMES):
        du = upper_deltas[f]
        ds = strip_deltas[f]
        up = np.clip(ref_upper_f + du.transpose(1, 2, 0), 0.0, 255.0)
        upper_frames[f] = np.rint(up).astype(np.uint8)
        st = np.clip(compose_strip(strip_base_scale, ds), 0.0, 255.0)
        strip_frames[f] = np.rint(st).astype(np.uint8)

    info = {
        "strip_base_scale": round(strip_base_scale, 4),
        "upper_luma_mean": round(upper_luma_mean, 3),
        "strip_luma_avg": round(float(np.mean([float(luma(fr).mean()) for fr in strip_frames])), 3),
        "upper_luma_avg": round(float(np.mean([float(luma(fr).mean()) for fr in upper_frames])), 3),
    }
    return strip_frames, upper_frames, info


# ---------------------------------------------------------------------------
# Metrics / verification
# ---------------------------------------------------------------------------
def max_abs_diff(a: np.ndarray, b: np.ndarray) -> int:
    return int(np.max(np.abs(a.astype(np.int16) - b.astype(np.int16))))


def mean_abs_diff(a: np.ndarray, b: np.ndarray) -> float:
    return float(np.mean(np.abs(a.astype(np.float32) - b.astype(np.float32))))


def jpeg_bytes(arr: np.ndarray, quality: int) -> int:
    buf = io.BytesIO()
    Image.fromarray(arr, "RGB").save(buf, "JPEG", quality=quality, optimize=False)
    return len(buf.getvalue())


def measure_jpeg(strip_frames: np.ndarray, upper_frames: np.ndarray) -> dict:
    strip_kb: list[float] = []
    tile_kb: list[float] = []
    for f in range(N_FRAMES):
        strip_kb.append(jpeg_bytes(strip_frames[f], JPEG_Q_STRIP) / 1024.0)
        for row in range(2):
            for col in range(5):
                tile = upper_frames[f][row * TILE:(row + 1) * TILE, col * TILE:(col + 1) * TILE]
                tile_kb.append(jpeg_bytes(tile, JPEG_Q_TILE) / 1024.0)
    s = np.array(strip_kb, dtype=np.float64)
    t = np.array(tile_kb, dtype=np.float64)
    return {
        "strip_min_kb": round(float(s.min()), 3),
        "strip_max_kb": round(float(s.max()), 3),
        "strip_mean_kb": round(float(s.mean()), 3),
        "tile_min_kb": round(float(t.min()), 3),
        "tile_max_kb": round(float(t.max()), 3),
        "tile_mean_kb": round(float(t.mean()), 3),
        "strip_ok": bool(float(s.max()) < JPEG_STRIP_TARGET_KB),
        "tile_ok": bool(float(t.max()) < JPEG_TILE_TARGET_KB),
    }


def cleanup_stale_frames(out_dir: Path) -> list[str]:
    """Remove numbered raw frames at or above N_FRAMES so exactly 0..47 remain."""
    removed: list[str] = []
    pat = re.compile(r"^(strip|upper)_(\d{2})\.raw$")
    for p in sorted(out_dir.glob("*.raw")):
        m = pat.match(p.name)
        if m and int(m.group(2)) >= N_FRAMES:
            p.unlink()
            removed.append(p.name)
    return removed


# ---------------------------------------------------------------------------
# Optional outputs
# ---------------------------------------------------------------------------
def build_preview_gif(path: Path, strip_frames: np.ndarray, upper_frames: np.ndarray) -> dict:
    """Write an 800x360 deck preview (48 frames, 100 ms each, infinite loop)."""
    path.parent.mkdir(parents=True, exist_ok=True)
    ux = (GIF_W - UPPER_W) // 2
    images: list[Image.Image] = []
    for f in range(N_FRAMES):
        canvas = np.zeros((GIF_H, GIF_W, 3), dtype=np.uint8)
        canvas[:] = (2, 4, 8)
        canvas[8:8 + UPPER_H, ux:ux + UPPER_W] = upper_frames[f]
        strip_y = 8 + UPPER_H + 8
        canvas[strip_y:strip_y + STRIP_H, :] = strip_frames[f]
        images.append(
            Image.fromarray(canvas, "RGB").convert(
                "P", palette=Image.Palette.ADAPTIVE, colors=256, dither=Image.Dither.NONE
            )
        )
    images[0].save(
        path,
        save_all=True,
        append_images=images[1:],
        duration=GIF_DURATION_MS,
        loop=0,
        optimize=False,
        disposal=2,
    )
    with Image.open(path) as gif:
        frames = int(getattr(gif, "n_frames", 1))
        size = gif.size
        duration = int(gif.info.get("duration", 0))
        loop = int(gif.info.get("loop", -1))
    if frames != N_FRAMES:
        raise RuntimeError(f"preview gif has {frames} frames, expected {N_FRAMES}")
    if size != (GIF_W, GIF_H):
        raise RuntimeError(f"preview gif is {size[0]}x{size[1]}, expected {GIF_W}x{GIF_H}")
    return {
        "path": str(path),
        "frames": frames,
        "duration_ms": duration,
        "loop": loop,
        "width": size[0],
        "height": size[1],
        "bytes": path.stat().st_size,
    }


def write_tile_pack(directory: Path, ref_strip: np.ndarray) -> list[str]:
    """Slice the reference strip into clean 176x112 full-bleed tiles."""
    directory.mkdir(parents=True, exist_ok=True)
    written: list[str] = []
    for i, x in enumerate(SLOT_X):
        tile = ref_strip[:, x:x + TILE_W_STRIP, :]
        if tile.shape != (STRIP_H, TILE_W_STRIP, 3):
            raise RuntimeError(f"tile slice at x={x} has unexpected shape {tile.shape}")
        out = directory / f"tile_{i:02d}_x{x}_{TILE_W_STRIP}x{STRIP_H}.png"
        Image.fromarray(tile, "RGB").save(out, "PNG", optimize=True)
        written.append(str(out))
    return written


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------
def parse_args(argv: Iterable[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Generate the 48-frame seamless aurora raw frame pack (RGB24).",
    )
    parser.add_argument("--out", type=Path, default=DEFAULT_OUT,
                        help=f"output frames directory (default: {DEFAULT_OUT})")
    parser.add_argument("--strip-bg", type=Path, default=None,
                        help="optional 800x112 RGB background PNG for the touch strip")
    parser.add_argument("--upper-bg", type=Path, default=None,
                        help="optional 560x224 or 600x240 RGB background PNG for the keypad")
    parser.add_argument("--preview-gif", type=Path, default=None,
                        help="optional path for an 800x360, 48-frame, 100 ms preview GIF")
    parser.add_argument("--tile-pack", type=Path, default=None,
                        help="optional directory for 176x112 clean strip tile slices")
    parser.add_argument("--seed", type=int, default=DEFAULT_SEED,
                        help=f"seed for the procedural backgrounds (default: {DEFAULT_SEED})")
    return parser.parse_args(list(argv) if argv is not None else None)


def main(argv: Iterable[str] | None = None) -> int:
    args = parse_args(argv)
    out_dir: Path = args.out
    out_dir.mkdir(parents=True, exist_ok=True)

    rng = np.random.default_rng(args.seed)
    try:
        if args.strip_bg is not None:
            ref_strip = load_strip_bg(args.strip_bg)
            strip_source = f"image:{args.strip_bg}"
        else:
            ref_strip = build_procedural_strip(rng)
            strip_source = f"procedural(seed={args.seed})"
        if args.upper_bg is not None:
            ref_upper = load_upper_bg(args.upper_bg)
            upper_source = f"image:{args.upper_bg}"
        else:
            ref_upper = build_procedural_upper(rng)
            upper_source = f"procedural(seed={args.seed})"
    except (OSError, ValueError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1

    if ref_strip.shape != (STRIP_H, STRIP_W, 3) or ref_upper.shape != (UPPER_H, UPPER_W, 3):
        print("ERROR: reference buffers have unexpected shapes", file=sys.stderr)
        return 1

    removed = cleanup_stale_frames(out_dir)
    strip_frames, upper_frames, calib = generate_frames(ref_strip, ref_upper)

    # Write raw frames.
    (out_dir / "ref_strip_800x112.raw").write_bytes(ref_strip.tobytes(order="C"))
    (out_dir / "ref_upper_560x224.raw").write_bytes(ref_upper.tobytes(order="C"))
    for f in range(N_FRAMES):
        (out_dir / f"strip_{f:02d}.raw").write_bytes(strip_frames[f].tobytes(order="C"))
    for f in range(N_FRAMES):
        (out_dir / f"upper_{f:02d}.raw").write_bytes(upper_frames[f].tobytes(order="C"))

    # Verify exact byte sizes and inventory on disk.
    expected: dict[str, int] = {
        "ref_strip_800x112.raw": STRIP_BYTES,
        "ref_upper_560x224.raw": UPPER_BYTES,
    }
    for f in range(N_FRAMES):
        expected[f"strip_{f:02d}.raw"] = STRIP_BYTES
        expected[f"upper_{f:02d}.raw"] = UPPER_BYTES
    for name, size in expected.items():
        p = out_dir / name
        if not p.is_file():
            print(f"ERROR: missing output {name}", file=sys.stderr)
            return 1
        actual = p.stat().st_size
        if actual != size:
            print(f"ERROR: {name} is {actual} bytes, expected {size}", file=sys.stderr)
            return 1
    on_disk_strip = sorted(p.name for p in out_dir.glob("strip_*.raw"))
    on_disk_upper = sorted(p.name for p in out_dir.glob("upper_*.raw"))
    exp_strip = [f"strip_{f:02d}.raw" for f in range(N_FRAMES)]
    exp_upper = [f"upper_{f:02d}.raw" for f in range(N_FRAMES)]
    if on_disk_strip != exp_strip or on_disk_upper != exp_upper:
        print(f"ERROR: frame inventory mismatch strip={len(on_disk_strip)} upper={len(on_disk_upper)}",
              file=sys.stderr)
        return 1

    # Seamless loop check (frame 47 -> frame 0).
    strip_seam = max_abs_diff(strip_frames[N_FRAMES - 1], strip_frames[0])
    upper_seam = max_abs_diff(upper_frames[N_FRAMES - 1], upper_frames[0])
    strip_adj = max_abs_diff(strip_frames[0], strip_frames[1])
    upper_adj = max_abs_diff(upper_frames[0], upper_frames[1])
    strip_adj_max = max(max_abs_diff(strip_frames[f], strip_frames[(f + 1) % N_FRAMES]) for f in range(N_FRAMES))
    upper_adj_max = max(max_abs_diff(upper_frames[f], upper_frames[(f + 1) % N_FRAMES]) for f in range(N_FRAMES))
    strip_adj_mean = float(np.mean([mean_abs_diff(strip_frames[f], strip_frames[(f + 1) % N_FRAMES])
                                    for f in range(N_FRAMES)]))
    upper_adj_mean = float(np.mean([mean_abs_diff(upper_frames[f], upper_frames[(f + 1) % N_FRAMES])
                                    for f in range(N_FRAMES)]))

    if strip_seam > SEAM_LIMIT or upper_seam > SEAM_LIMIT:
        print(f"ERROR: loop seam too large: strip={strip_seam} upper={upper_seam} (limit {SEAM_LIMIT})",
              file=sys.stderr)
        return 1

    jpeg = measure_jpeg(strip_frames, upper_frames)

    # Optional outputs.
    gif_info: dict | None = None
    if args.preview_gif is not None:
        gif_info = build_preview_gif(args.preview_gif, strip_frames, upper_frames)
    tiles: list[str] = []
    if args.tile_pack is not None:
        tiles = write_tile_pack(args.tile_pack, ref_strip)

    # Summary.
    print("AURORA_FRAMES_DONE")
    print(f"out_dir={out_dir}")
    print(f"backgrounds strip={strip_source} upper={upper_source}")
    print(f"raw_files={len(expected)} strip_frames={len(on_disk_strip)} upper_frames={len(on_disk_upper)} "
          f"strip_bytes={STRIP_BYTES} upper_bytes={UPPER_BYTES} ref_bytes={STRIP_BYTES}/{UPPER_BYTES} "
          f"stale_removed={len(removed)}")
    print(f"phase_step_rad={PHASE_STEP:.9f} frames={N_FRAMES}")
    print(f"seam strip(47->0)={strip_seam} upper(47->0)={upper_seam} limit={SEAM_LIMIT} "
          f"strip(0->1)={strip_adj} upper(0->1)={upper_adj}")
    print(f"adjacent_max strip={strip_adj_max} upper={upper_adj_max} "
          f"adjacent_mean strip={strip_adj_mean:.4f} upper={upper_adj_mean:.4f}")
    print(f"luma strip={calib['strip_luma_avg']} upper={calib['upper_luma_avg']} "
          f"ratio={calib['strip_luma_avg'] / max(calib['upper_luma_avg'], 1e-6):.3f} "
          f"strip_base_scale={calib['strip_base_scale']}")
    print(f"jpeg strip800x112_q{JPEG_Q_STRIP}_KB min/max/mean="
          f"{jpeg['strip_min_kb']}/{jpeg['strip_max_kb']}/{jpeg['strip_mean_kb']} "
          f"target<{JPEG_STRIP_TARGET_KB} ok={jpeg['strip_ok']}")
    print(f"jpeg tile112x112_q{JPEG_Q_TILE}_KB min/max/mean="
          f"{jpeg['tile_min_kb']}/{jpeg['tile_max_kb']}/{jpeg['tile_mean_kb']} "
          f"target<{JPEG_TILE_TARGET_KB} ok={jpeg['tile_ok']}")
    if gif_info is not None:
        print(f"preview_gif={gif_info['path']} bytes={gif_info['bytes']} frames={gif_info['frames']} "
              f"duration_ms={gif_info['duration_ms']} loop={gif_info['loop']} "
              f"{gif_info['width']}x{gif_info['height']}")
    if tiles:
        print(f"tile_pack={args.tile_pack} tiles={len(tiles)}")
        for t in tiles:
            print(f"  {t}")
    if not jpeg["strip_ok"] or not jpeg["tile_ok"]:
        print("WARNING: JPEG size target exceeded (larger background images encode bigger)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
