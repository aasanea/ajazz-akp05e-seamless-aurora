#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Generate the showcase media for the AKP05E seamless-aurora project.

Every run rebuilds both files from scratch, procedurally and deterministically
(no random numbers, no external images, no network):

    <out-dir>/hero-aurora-demo.gif    800x380, 48 frames @ 100 ms, endless loop
    <out-dir>/before-vs-after.png     1200x420 comparison card

The only dependencies are numpy and Pillow.  Icons, the deck mockup, the
comparison card and the aurora ribbons are all drawn with Pillow primitives and
numpy, so the script also works on machines without the usual desktop fonts
(it falls back to the font bundled with Pillow).

Coordinate convention used throughout this file
-----------------------------------------------
All artwork is composed on a supersampled "device" canvas of logical size
multiplied by S (see ``S`` below) and downsampled once at the end, which gives
clean anti-aliased edges.  Drawing helpers therefore take *device* pixels;
``D(v)`` converts a logical pixel value to device pixels.  Font helpers take a
*logical* point size and scale it internally.

Usage:
    python tools/generate_showcase_media.py [--out-dir docs/media]
"""

from __future__ import annotations

import argparse
import io
import math
import os
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

# --------------------------------------------------------------------------- #
# Configuration
# --------------------------------------------------------------------------- #

S = 2  # supersampling factor

GIF_W, GIF_H = 800, 380
STRIP_H = 112
STRIP_Y = GIF_H - STRIP_H  # 268: top edge of the touch strip inside the deck
FRAME_COUNT = 48
FRAME_MS = 100
GIF_BUDGET = 3_500_000  # hard upper bound in bytes

CARD_W, CARD_H = 1200, 420

# Deck geometry (logical pixels)
TILE = 112
TILE_GAP_X = 40
TILE_GAP_Y = 12
TILE_MARGIN_X = 40  # 2*40 + 5*112 + 4*40 = 800
TILE_MARGIN_Y = 16  # 16 + 112 + 12 + 112 + 16 = 268

# Palette
CARD_BG = (9, 14, 26)
PANEL = (15, 23, 42)
CARD_EDGE = (38, 56, 90)
CARD_TEXT = (232, 238, 248)
MUTED = (148, 163, 184)
AMBER = (251, 191, 36)
EMERALD = (52, 211, 153)
ROSE = (251, 113, 133)
TEAL = (45, 212, 191)
DIM_TEXT = (100, 116, 139)

# Upper keypad: (icon key, accent colour, label)
TILES = (
    ("audio", (45, 212, 191), "AUDIO"),
    ("mic", (56, 189, 248), "MIC"),
    ("scenes", (167, 139, 250), "SCENES"),
    ("lights", (251, 191, 36), "LIGHTS"),
    ("cam", (96, 165, 250), "CAM"),
    ("mute", (251, 113, 133), "MUTE"),
    ("calc", (52, 211, 153), "CALC"),
    ("clip", (129, 140, 248), "CLIP"),
    ("notes", (253, 224, 71), "NOTES"),
    ("apps", (34, 211, 238), "APPS"),
)

STRIP_LABELS = ("MASTER 50%", "MUSIC 24%", "PROFILE", "CHAT 24%")

# Captions of the comparison card (plain ASCII plus an em dash).
CAP_BEFORE = "STOCK STREAM DOCK \u2014 4 x 176x112 tiles, 3 black gaps (96 px wasted)"
CAP_AFTER = "SEAMLESS AURORA COMPOSITOR \u2014 1 x 800x112 unified, zero gaps, ~10 FPS synced"

# Aurora ribbon layers:
#   (amplitude, x-freq, time-harmonic, phase offset, y centre, thickness,
#    colour A, colour B, gain)
# Time-harmonics are integers, which is what makes t + 1 identical to t.
RIBBONS = (
    (0.150, 1.0, 1, 0.00, 0.60, 0.300, (14, 159, 150), (34, 211, 238), 0.95),
    (0.175, 1.0, 1, 0.34, 0.44, 0.210, (34, 211, 238), (139, 92, 246), 0.90),
    (0.200, 1.0, 1, 0.67, 0.52, 0.260, (139, 92, 246), (45, 212, 191), 0.88),
    (0.110, 2.0, 1, 0.15, 0.50, 0.075, (125, 211, 252), (167, 139, 250), 0.55),
)


# --------------------------------------------------------------------------- #
# Fonts
# --------------------------------------------------------------------------- #

_FONT_DIRS = tuple(
    d
    for d in (
        os.path.join(os.environ.get("WINDIR", r"C:\Windows"), "Fonts"),
        "/usr/share/fonts/truetype/dejavu",
        "/usr/share/fonts/truetype/liberation",
        "/usr/share/fonts/truetype/noto",
        "/Library/Fonts",
        "/System/Library/Fonts/Supplemental",
        os.path.join(os.path.expanduser("~"), ".fonts"),
    )
    if os.path.isdir(d)
)

_FONT_FILES = {
    "bold": ("segoeuib.ttf", "arialbd.ttf", "DejaVuSans-Bold.ttf", "LiberationSans-Bold.ttf"),
    "regular": ("segoeui.ttf", "arial.ttf", "DejaVuSans.ttf", "LiberationSans-Regular.ttf"),
    "mono": ("consola.ttf", "DejaVuSansMono.ttf", "LiberationMono-Regular.ttf"),
    "monobold": ("consolab.ttf", "DejaVuSansMono-Bold.ttf", "LiberationMono-Bold.ttf"),
}

_FONT_CACHE: dict = {}


def get_font(kind: str, size: float):
    """Load a TrueType font at a logical pixel size (cached, with fallbacks)."""
    key = (kind, round(float(size), 2))
    if key in _FONT_CACHE:
        return _FONT_CACHE[key]
    px = max(6, int(round(size * S)))
    font = None
    for directory in _FONT_DIRS:
        for name in _FONT_FILES.get(kind, ()):
            path = os.path.join(directory, name)
            if os.path.isfile(path):
                try:
                    font = ImageFont.truetype(path, px)
                    break
                except OSError:
                    continue
        if font is not None:
            break
    if font is None:
        try:
            font = ImageFont.load_default(size=px)
        except TypeError:  # very old Pillow
            font = ImageFont.load_default()
    _FONT_CACHE[key] = font
    return font


def D(v: float) -> float:
    """Logical pixels -> device pixels."""
    return float(v) * S


# --------------------------------------------------------------------------- #
# Low-level drawing helpers (device pixels)
# --------------------------------------------------------------------------- #


def text_width_dev(s: str, font, tracking: float = 0.0) -> float:
    """Advance width of *s* in device pixels, with optional letter spacing."""
    if tracking <= 0.0:
        return font.getlength(s)
    return sum(font.getlength(ch) for ch in s) + tracking * max(0, len(s) - 1)


def text_dev(d: ImageDraw.ImageDraw, xy, s: str, font, fill, anchor: str = "mm",
             tracking: float = 0.0, shadow=None) -> None:
    """Draw text at device coordinates with optional letter spacing and shadow.

    ``shadow`` is ``(dx, dy, rgba)`` in device pixels.  Anchor follows Pillow's
    two-letter convention ("ls" = left/baseline, "mm" = centred on both axes).
    """
    x, y = float(xy[0]), float(xy[1])
    if tracking <= 0.0:
        if shadow:
            d.text((x + shadow[0], y + shadow[1]), s, font=font, fill=shadow[2], anchor=anchor)
        d.text((x, y), s, font=font, fill=fill, anchor=anchor)
        return

    total = text_width_dev(s, font, tracking)
    start = x - total * {"l": 0.0, "m": 0.5, "r": 1.0}[anchor[0]]
    vertical = "l" + anchor[1]

    def _run(px: float, py: float, colour) -> None:
        cursor = px
        for ch in s:
            d.text((cursor, py), ch, font=font, fill=colour, anchor=vertical)
            cursor += font.getlength(ch) + tracking

    if shadow:
        _run(start + shadow[0], y + shadow[1], shadow[2])
    _run(start, y, fill)


def fit_font(s: str, kind: str, size: float, max_width: float, tracking: float = 0.0, min_size: float = 8.0):
    """Largest font <= *size* whose rendered width fits within *max_width*."""
    while size > min_size:
        font = get_font(kind, size)
        if text_width_dev(s, font, tracking) <= max_width:
            return font
        size -= 0.5
    return get_font(kind, min_size)


def draw_chip(d: ImageDraw.ImageDraw, cx: float, cy: float, label: str, font,
              tracking: float = 0.0) -> None:
    """Translucent rounded label chip centred on (cx, cy) in device pixels."""
    tw = text_width_dev(label, font, tracking)
    hw = tw / 2.0 + D(12.0)
    hh = D(15.0)
    d.rounded_rectangle(
        (cx - hw, cy - hh, cx + hw, cy + hh),
        radius=hh,
        fill=(4, 10, 20, 104),
        outline=(186, 230, 253, 58),
        width=max(1, int(round(D(1.0)))),
    )
    text_dev(d, (cx, cy - D(0.6)), label, font, (240, 248, 255, 255), anchor="mm",
             tracking=tracking, shadow=(0.0, D(1.3), (1, 5, 12, 175)))


def stroke(d: ImageDraw.ImageDraw, cx: float, cy: float, pts, colour, width: float,
           close: bool = False, caps: bool = True) -> None:
    """Polyline in logical icon units (origin at the icon centre), round caps."""
    dev = [(cx + x * S, cy + y * S) for x, y in pts]
    if close:
        dev.append(dev[0])
    w = max(1, int(round(width * S)))
    d.line(dev, fill=colour, width=w, joint="curve")
    if caps:
        r = w / 2.0
        for px, py in (dev[0], dev[-1]):
            d.ellipse((px - r, py - r, px + r, py + r), fill=colour)


def ring(d: ImageDraw.ImageDraw, cx: float, cy: float, ox: float, oy: float, r: float,
         colour, width: float = 0.0, fill=None) -> None:
    box = (cx + (ox - r) * S, cy + (oy - r) * S, cx + (ox + r) * S, cy + (oy + r) * S)
    if fill is not None:
        d.ellipse(box, fill=fill)
    if width:
        d.ellipse(box, outline=colour, width=max(1, int(round(width * S))))


def arc(d: ImageDraw.ImageDraw, cx: float, cy: float, ox: float, oy: float, r: float,
        start: float, end: float, colour, width: float) -> None:
    box = (cx + (ox - r) * S, cy + (oy - r) * S, cx + (ox + r) * S, cy + (oy + r) * S)
    d.arc(box, start=start, end=end, fill=colour, width=max(1, int(round(width * S))))


def box(d: ImageDraw.ImageDraw, cx: float, cy: float, x0: float, y0: float, x1: float, y1: float,
        radius: float, colour, width: float = 0.0, fill=None) -> None:
    """Rounded rectangle in logical icon units."""
    dev = (cx + x0 * S, cy + y0 * S, cx + x1 * S, cy + y1 * S)
    d.rounded_rectangle(dev, radius=radius * S, outline=colour,
                        width=max(1, int(round(width * S))) if width else 0, fill=fill)


# --------------------------------------------------------------------------- #
# Icon glyphs (logical units, centred on the origin, ~44 px box)
# --------------------------------------------------------------------------- #


def icon_audio(d, cx, cy, col, lw):
    """Speaker cone with two sound arcs."""
    stroke(d, cx, cy, [(-19, -5), (-11, -5), (-2, -13), (-2, 13), (-11, 5), (-19, 5)], col, lw, close=True)
    arc(d, cx, cy, 0, 0, 7.5, -55, 55, col, lw * 0.9)
    arc(d, cx, cy, 0, 0, 14.0, -55, 55, col, lw * 0.9)


def icon_mic(d, cx, cy, col, lw):
    """Microphone capsule in a cradle."""
    box(d, cx, cy, -7.5, -20, 7.5, 2, 7.5, col, width=lw)
    arc(d, cx, cy, 0, 0, 13.5, 0, 180, col, lw)
    stroke(d, cx, cy, [(0, 13.5), (0, 19.0)], col, lw)
    stroke(d, cx, cy, [(-8.5, 19.5), (8.5, 19.5)], col, lw)


def icon_scenes(d, cx, cy, col, lw):
    """Clapperboard: body plus a tilted slate bar."""
    box(d, cx, cy, -19, -9, 19, 17, 4, col, width=lw)
    stroke(d, cx, cy, [(-19, -18), (17, -21), (19, -9), (-19, -9)], col, lw, close=True)
    for x0 in (-11.0, -1.0, 9.0):
        stroke(d, cx, cy, [(x0 + 1.0, -16.5), (x0 - 1.0, -10.0)], col, lw * 0.55, caps=False)


def icon_lights(d, cx, cy, col, lw):
    """Light bulb with rays."""
    ring(d, cx, cy, 0, -3.5, 12.0, col, width=lw)
    stroke(d, cx, cy, [(-6.5, 5.0), (-5.5, 13.5), (5.5, 13.5), (6.5, 5.0)], col, lw, caps=False)
    stroke(d, cx, cy, [(-4.5, 17.5), (4.5, 17.5)], col, lw)
    for ang in (-150, -120, -90, -60, -30):
        a = math.radians(ang)
        stroke(d, cx, cy,
               [(17.0 * math.cos(a), -3.5 + 17.0 * math.sin(a)),
                (21.5 * math.cos(a), -3.5 + 21.5 * math.sin(a))],
               col, lw * 0.85)


def icon_cam(d, cx, cy, col, lw):
    """Camera body, lens and viewfinder hump."""
    box(d, cx, cy, -19, -11, 19, 16, 6, col, width=lw)
    ring(d, cx, cy, 0, 2.5, 8.0, col, width=lw)
    ring(d, cx, cy, 0, 2.5, 2.6, col, fill=col)
    stroke(d, cx, cy, [(-9, -11), (-5.5, -17.5), (5.5, -17.5), (9, -11)], col, lw, caps=False)


def icon_mute(d, cx, cy, col, lw):
    """Microphone struck through by a diagonal slash."""
    box(d, cx, cy, -7.5, -20, 7.5, 2, 7.5, col, width=lw)
    arc(d, cx, cy, 0, 0, 13.5, 0, 180, col, lw)
    stroke(d, cx, cy, [(0, 13.5), (0, 19.0)], col, lw)
    stroke(d, cx, cy, [(-8.5, 19.5), (8.5, 19.5)], col, lw)
    stroke(d, cx, cy, [(-17, 16), (17, -17)], (9, 14, 27, 240), lw * 3.0)  # cut-out
    stroke(d, cx, cy, [(-17, 16), (17, -17)], col, lw * 1.05)


def icon_calc(d, cx, cy, col, lw):
    """Calculator: display bar over a 3x2 key grid."""
    box(d, cx, cy, -15, -19, 15, 19, 5, col, width=lw)
    box(d, cx, cy, -9.5, -13.5, 9.5, -6.5, 2.0, col, fill=col)
    for gy in (0.5, 8.5):
        for gx in (-7.5, 0.0, 7.5):
            ring(d, cx, cy, gx, gy, 1.9, col, fill=col)


def icon_clip(d, cx, cy, col, lw):
    """Scissors: two finger rings and crossing blades."""
    ring(d, cx, cy, -10, 11, 4.6, col, width=lw)
    ring(d, cx, cy, -10, -11, 4.6, col, width=lw)
    stroke(d, cx, cy, [(-7, 8.5), (17, -10)], col, lw)
    stroke(d, cx, cy, [(-7, -8.5), (17, 10)], col, lw)


def icon_notes(d, cx, cy, col, lw):
    """Notepad with ruled lines."""
    box(d, cx, cy, -14, -19, 14, 19, 5, col, width=lw)
    stroke(d, cx, cy, [(-8, -9), (8, -9)], col, lw * 0.9)
    stroke(d, cx, cy, [(-8, -1), (8, -1)], col, lw * 0.9)
    stroke(d, cx, cy, [(-8, 7), (3, 7)], col, lw * 0.9)


def icon_apps(d, cx, cy, col, lw):
    """2x2 app grid with a checkerboard fill for visual weight."""
    cells = ((-15, -15, -3, -3), (3, -15, 15, -3), (-15, 3, -3, 15), (3, 3, 15, 15))
    for i, (x0, y0, x1, y1) in enumerate(cells):
        if i in (0, 3):
            box(d, cx, cy, x0, y0, x1, y1, 3.5, col, fill=col)
        else:
            box(d, cx, cy, x0, y0, x1, y1, 3.5, col, width=lw)


ICONS = {
    "audio": icon_audio,
    "mic": icon_mic,
    "scenes": icon_scenes,
    "lights": icon_lights,
    "cam": icon_cam,
    "mute": icon_mute,
    "calc": icon_calc,
    "clip": icon_clip,
    "notes": icon_notes,
    "apps": icon_apps,
}


# --------------------------------------------------------------------------- #
# Aurora ribbon field
# --------------------------------------------------------------------------- #


def aurora_strip(width: int, height: int, phase: float, intensity: float = 1.0) -> np.ndarray:
    """Render one frame of the seamless aurora band.

    ``phase`` runs over [0, 1); every time-dependent term uses integer
    harmonics of the phase, so phase 1.0 reproduces phase 0.0 exactly and any
    frame count that divides the phase uniformly loops without a seam.

    Returns float32 RGB in 0..1 with shape (height, width, 3).
    """
    t = float(phase) % 1.0
    xs = np.linspace(0.0, 1.0, width, endpoint=False, dtype=np.float32)[None, :]
    ys = np.linspace(0.0, 1.0, height, dtype=np.float32)[:, None]
    tau = 2.0 * np.pi

    # Obsidian base with a faint vertical lift.
    obs_top = np.array([5, 9, 17], dtype=np.float32) / 255.0
    obs_bot = np.array([11, 17, 32], dtype=np.float32) / 255.0
    field = obs_top[None, None, :] + (obs_bot - obs_top)[None, None, :] * np.power(ys, 1.3)[..., None]
    field = np.ascontiguousarray(np.broadcast_to(field, (height, width, 3)), dtype=np.float32)

    for amp, k, m, off, yc, thick, col_a, col_b, gain in RIBBONS:
        # Travelling ribbon: the wave centre drifts with the phase, while a
        # second harmonic makes the ribbon breathe and thicken.
        wave = np.sin(tau * (k * xs - m * t + off))
        wobble = np.sin(tau * (1.6 * k * xs + m * t + 0.7 * off + 0.21))
        centre = yc + amp * wave + 0.32 * amp * wobble
        width_x = thick * (0.82 + 0.26 * np.sin(tau * (1.3 * k * xs - m * t + 0.4 * off + 0.5)))
        dist = ys - centre
        body = np.exp(-np.square(dist / width_x))
        core = np.exp(-np.square(dist / (width_x * 0.30)))
        blend = 0.5 + 0.5 * np.sin(tau * (0.8 * k * xs - m * t + 1.1 * off))
        ca = np.array(col_a, dtype=np.float32) / 255.0
        cb = np.array(col_b, dtype=np.float32) / 255.0
        colour = ca[None, None, :] + (cb - ca)[None, None, :] * blend[..., None]
        field += (body * 0.72 + core * 0.62)[..., None] * colour * gain
        field += core[..., None] * np.array([0.86, 0.94, 1.0], np.float32) * (0.20 * gain)

    # Darken the top and bottom edges so the obsidian base still reads as the
    # surface and the band never looks like a coloured slab.
    edge = np.clip(np.minimum(ys / 0.24, (1.0 - ys) / 0.24), 0.0, 1.0)
    field *= (0.40 + 0.60 * edge)[..., None]
    # Filmic shoulder: keeps ribbon cores saturated instead of clipping white.
    field = 1.0 - np.exp(-field * (1.75 * intensity))
    return np.clip(field, 0.0, 1.0).astype(np.float32)


def _to_image(field: np.ndarray) -> Image.Image:
    return Image.fromarray((field * 255.0 + 0.5).astype(np.uint8), "RGB")


# --------------------------------------------------------------------------- #
# Deck mockup: upper keypad + seamless touch strip
# --------------------------------------------------------------------------- #


def _deck_background(width: int, height: int) -> Image.Image:
    """Dark slate surface with two very faint accent glows (device pixels)."""
    w, h = width * S, height * S
    xs = np.linspace(0.0, 1.0, w, dtype=np.float32)[None, :]
    ys = np.linspace(0.0, 1.0, h, dtype=np.float32)[:, None]
    top = np.array([16, 25, 44], dtype=np.float32) / 255.0
    bot = np.array([9, 14, 27], dtype=np.float32) / 255.0
    field = top[None, None, :] + (bot - top)[None, None, :] * np.power(ys, 0.9)[..., None]
    field = np.ascontiguousarray(np.broadcast_to(field, (h, w, 3)), dtype=np.float32)
    aspect = w / float(h)
    for gx, gy, gr, colour, strength in (
        (0.10, -0.10, 0.62, (45, 212, 191), 0.15),
        (0.92, 0.28, 0.50, (139, 92, 246), 0.13),
    ):
        d2 = (((xs - gx) * aspect) ** 2 + (ys - gy) ** 2) / (gr * gr)
        field += (np.exp(-d2) * strength)[..., None] * (np.array(colour, dtype=np.float32) / 255.0)
    return Image.fromarray(np.clip(field * 255.0 + 0.5, 0, 255).astype(np.uint8), "RGB")


def _make_tile(icon_key: str, accent, label: str) -> Image.Image:
    """One 112x112 rounded-square key with a glowing icon and a label."""
    size = TILE * S
    ys = np.linspace(0.0, 1.0, size, dtype=np.float32)[:, None]
    xs = np.linspace(0.0, 1.0, size, dtype=np.float32)[None, :]
    top = np.array([32, 46, 74], dtype=np.float32) / 255.0
    bot = np.array([17, 26, 45], dtype=np.float32) / 255.0
    field = top[None, None, :] + (bot - top)[None, None, :] * np.power(ys, 1.1)[..., None]
    field = np.ascontiguousarray(np.broadcast_to(field, (size, size, 3)), dtype=np.float32)
    acc = np.array(accent, dtype=np.float32) / 255.0
    d2 = ((xs - 0.50) ** 2 + (ys - 0.40) ** 2) / (0.54 * 0.54)
    field += np.exp(-d2)[..., None] * acc * 0.30

    tile = Image.fromarray(np.clip(field * 255.0 + 0.5, 0, 255).astype(np.uint8), "RGB")
    d = ImageDraw.Draw(tile, "RGBA")

    # border + inner top highlight
    d.rounded_rectangle((D(1.0), D(1.0), D(TILE - 1.0), D(TILE - 1.0)), radius=D(21.0),
                        outline=(accent[0], accent[1], accent[2], 96), width=max(1, int(round(D(1.2)))))
    d.rounded_rectangle((D(2.4), D(2.4), D(TILE - 2.4), D(TILE - 2.4)), radius=D(19.6),
                        outline=(255, 255, 255, 16), width=max(1, int(round(D(0.8)))))

    # icon
    icon_colour = (min(255, int(accent[0] * 0.55 + 255 * 0.45)),
                   min(255, int(accent[1] * 0.55 + 255 * 0.45)),
                   min(255, int(accent[2] * 0.55 + 255 * 0.45)), 255)
    ICONS[icon_key](d, D(TILE / 2.0), D(43.0), icon_colour, 2.35)

    # label
    tracking = D(1.15)
    font = fit_font(label, "bold", 12.5, D(TILE - 22.0), tracking)
    label_colour = (min(255, int(accent[0] * 0.25 + 214 * 0.75)),
                    min(255, int(accent[1] * 0.25 + 220 * 0.75)),
                    min(255, int(accent[2] * 0.25 + 232 * 0.75)), 255)
    text_dev(d, (D(TILE / 2.0), D(94.5)), label, font, label_colour, anchor="ms",
             tracking=tracking, shadow=(0.0, D(1.0), (3, 7, 14, 190)))

    mask = Image.new("L", (size, size), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, size - 1, size - 1), radius=D(22.0), fill=255)
    tile = tile.convert("RGBA")
    tile.putalpha(mask)
    return tile


def build_deck_base() -> Image.Image:
    """Static upper half of the deck (background + 5x2 keypad), device pixels."""
    base = Image.new("RGB", (GIF_W * S, GIF_H * S), (9, 14, 26))
    base.paste(_deck_background(GIF_W, STRIP_Y), (0, 0))
    for index, (icon_key, accent, label) in enumerate(TILES):
        row, col = divmod(index, 5)
        x = TILE_MARGIN_X + col * (TILE + TILE_GAP_X)
        y = TILE_MARGIN_Y + row * (TILE + TILE_GAP_Y)
        tile = _make_tile(icon_key, accent, label)
        base.paste(tile, (int(D(x)), int(D(y))), tile)
    return base


def render_strip(frame_index: int) -> Image.Image:
    """One touch-strip frame (device pixels): continuous aurora + labels + dots."""
    w, h = GIF_W * S, STRIP_H * S
    phase = frame_index / float(FRAME_COUNT)
    strip = _to_image(aurora_strip(w, h, phase))
    d = ImageDraw.Draw(strip, "RGBA")

    zones = len(STRIP_LABELS)
    for i, label in enumerate(STRIP_LABELS):
        cx = (i + 0.5) * (w / zones)
        tracking = D(1.1)
        font = fit_font(label, "bold", 15.0, w / zones - D(46.0), tracking)
        draw_chip(d, cx, D(48.0), label, font, tracking)

    # active-page dot row (five pages, cycling once per loop)
    active = (frame_index * 5 // FRAME_COUNT) % 5
    for i in range(5):
        dx = D(GIF_W / 2.0 + (i - 2) * 15.0)
        dy = D(96.0)
        if i == active:
            r = D(6.6)
            d.ellipse((dx - r, dy - r, dx + r, dy + r), fill=(165, 243, 252, 44))
            r = D(3.2)
            d.ellipse((dx - r, dy - r, dx + r, dy + r), fill=(240, 253, 250, 255))
        else:
            r = D(2.8)
            d.ellipse((dx - r, dy - r, dx + r, dy + r), fill=(226, 232, 240, 112))
    return strip


def render_gif_frames() -> list:
    """All 48 logical-size RGB frames of the hero animation."""
    base = build_deck_base()
    frames = []
    for index in range(FRAME_COUNT):
        canvas = base.copy()
        canvas.paste(render_strip(index), (0, int(D(STRIP_Y))))
        frames.append(canvas.resize((GIF_W, GIF_H), Image.Resampling.LANCZOS))
    return frames


# --------------------------------------------------------------------------- #
# Comparison card
# --------------------------------------------------------------------------- #


def _stock_band() -> Image.Image:
    """Stock layout: four isolated 176x112 tiles + three 32 px black gaps."""
    w, h = GIF_W * S, STRIP_H * S
    band = Image.new("RGB", (w, h), (0, 0, 0))
    tile_w, gap = 176, 32  # 4*176 + 3*32 = 800 -> 96 px lost
    phases = (0.00, 0.27, 0.55, 0.80)
    d = ImageDraw.Draw(band, "RGBA")
    for i, phase in enumerate(phases):
        arr = aurora_strip(tile_w * S, h, phase, intensity=0.92)
        tile = _to_image(arr).convert("RGBA")
        mask = Image.new("L", (tile_w * S, h), 0)
        ImageDraw.Draw(mask).rounded_rectangle((0, 0, tile_w * S - 1, h - 1), radius=D(12.0), fill=255)
        tile.putalpha(mask)
        x = i * (tile_w + gap)
        band.paste(tile, (int(D(x)), 0), tile)
        tracking = D(1.1)
        font = fit_font(STRIP_LABELS[i], "bold", 15.0, D(tile_w - 52.0), tracking)
        draw_chip(d, D(x + tile_w / 2.0), D(48.0), STRIP_LABELS[i], font, tracking)
        d.rounded_rectangle((D(x), 0, D(x + tile_w) - 1, h - 1), radius=D(12.0),
                            outline=(2, 6, 14, 170), width=max(1, int(round(D(1.2)))))
    return band


def build_before_after(frame_index: int = 23) -> Image.Image:
    """1200x420 comparison card (built at 2x and downsampled)."""
    w, h = CARD_W * S, CARD_H * S
    img = Image.new("RGB", (w, h), CARD_BG)
    d = ImageDraw.Draw(img, "RGBA")

    # panel
    d.rounded_rectangle((D(20), D(20), D(CARD_W - 20), D(CARD_H - 20)), radius=D(18),
                        fill=PANEL, outline=CARD_EDGE, width=max(1, int(round(D(1.2)))))

    band_x, band_w, band_h = 200.0, 800.0, float(STRIP_H)
    pill_x, pill_w, pill_h = 44.0, 84.0, 26.0
    cap_x = pill_x + pill_w + 14.0
    cap_max = D(CARD_W - 44 - cap_x)

    # one caption size for both rows so they read as a pair
    cap_size = 21.0
    while cap_size > 12.0:
        font = get_font("bold", cap_size)
        if all(text_width_dev(cap, font, 0.0) <= cap_max for cap in (CAP_BEFORE, CAP_AFTER)):
            break
        cap_size -= 0.5
    cap_font = get_font("bold", cap_size)

    def pill(centre_y: float, text: str, colour) -> None:
        d.rounded_rectangle((D(pill_x), D(centre_y - pill_h / 2.0), D(pill_x + pill_w), D(centre_y + pill_h / 2.0)),
                            radius=D(pill_h / 2.0), fill=(colour[0], colour[1], colour[2], 34),
                            outline=(colour[0], colour[1], colour[2], 155),
                            width=max(1, int(round(D(1.0)))))
        text_dev(d, (D(pill_x + pill_w / 2.0), D(centre_y - 0.6)), text, get_font("bold", 11.0), colour,
                 anchor="mm", tracking=D(1.4))

    # ---------------- before ----------------
    before_y = 84.0
    pill(before_y - 30.0, "BEFORE", AMBER)
    text_dev(d, (D(cap_x), D(before_y - 23.0)), CAP_BEFORE, cap_font, CARD_TEXT, anchor="ls")
    img.paste(_stock_band(), (int(D(band_x)), int(D(before_y))))
    d.rounded_rectangle((D(band_x), D(before_y), D(band_x + band_w), D(before_y + band_h)), radius=D(10),
                        outline=(34, 50, 80), width=max(1, int(round(D(1.0)))))

    # right-hand callout for the wasted pixels
    text_dev(d, (D(1018), D(before_y + 46.0)), "96 px", get_font("bold", 24.0), ROSE, anchor="ls")
    text_dev(d, (D(1018), D(before_y + 72.0)), "3 black gaps", get_font("mono", 12.0), MUTED, anchor="ls")

    # divider
    d.line((D(44), D(214), D(CARD_W - 44), D(214)), fill=(31, 47, 76), width=max(1, int(round(D(1.0)))))

    # ---------------- after ----------------
    after_y = 278.0
    pill(after_y - 30.0, "AFTER", EMERALD)
    text_dev(d, (D(cap_x), D(after_y - 23.0)), CAP_AFTER, cap_font, CARD_TEXT, anchor="ls")
    img.paste(render_strip(frame_index), (int(D(band_x)), int(D(after_y))))
    d.rounded_rectangle((D(band_x), D(after_y), D(band_x + band_w), D(after_y + band_h)), radius=D(10),
                        outline=(56, 189, 248, 90), width=max(1, int(round(D(1.2)))))

    # emerald "0 gaps" badge with a drawn checkmark
    bx0, by0, bx1, by1 = 1016.0, 300.0, 1164.0, 348.0
    d.rounded_rectangle((D(bx0), D(by0), D(bx1), D(by1)), radius=D(24.0), fill=(16, 185, 129, 32),
                        outline=(52, 211, 153, 170), width=max(1, int(round(D(1.2)))))
    badge_font = get_font("bold", 16.0)
    text_w = text_width_dev("0 gaps", badge_font, 0.0)
    check_w, check_gap = D(24.0), D(9.0)
    group_w = check_w + check_gap + text_w
    gx = D((bx0 + bx1) / 2.0) - group_w / 2.0
    cy = D((by0 + by1) / 2.0)
    pts = [(gx, cy + D(0.5)), (gx + D(8.0), cy + D(8.5)), (gx + check_w, cy - D(10.0))]
    d.line(pts, fill=EMERALD, width=max(2, int(round(D(3.2)))), joint="curve")
    for px, py in (pts[0], pts[-1]):
        r = D(1.6)
        d.ellipse((px - r, py - r, px + r, py + r), fill=EMERALD)
    text_dev(d, (gx + check_w + check_gap, cy - D(0.5)), "0 gaps", badge_font, (209, 250, 229), anchor="lm")

    # subtle frame counter
    counter = "frame %03d / %03d" % (frame_index, FRAME_COUNT)
    text_dev(d, (D(CARD_W - 44.0), D(372.0)), counter, get_font("mono", 12.0), DIM_TEXT, anchor="rs")

    return img.resize((CARD_W, CARD_H), Image.Resampling.LANCZOS)


# --------------------------------------------------------------------------- #
# GIF encoding within the size budget
# --------------------------------------------------------------------------- #


def quantize_frames(rgb_frames: list, colours: int) -> list:
    """Map every frame onto one shared palette (keeps GIF delta frames safe)."""
    sample_idx = list(range(0, len(rgb_frames), 4))
    montage = Image.new("RGB", (GIF_W, GIF_H * len(sample_idx)))
    for row, idx in enumerate(sample_idx):
        montage.paste(rgb_frames[idx], (0, row * GIF_H))
    palette = montage.quantize(colors=colours, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE)
    return [
        frame.quantize(palette=palette, dither=Image.Dither.NONE)
        for frame in rgb_frames
    ]


def save_gif(rgb_frames: list, path: Path, budget: int) -> tuple:
    """Write the animation, stepping the palette down until it fits the budget."""
    for colours in (256, 200, 160, 128, 96, 72, 48, 32):
        frames = quantize_frames(rgb_frames, colours)
        buf = io.BytesIO()
        frames[0].save(buf, format="GIF", save_all=True, append_images=frames[1:],
                       duration=FRAME_MS, loop=0, optimize=True)
        data = buf.getvalue()
        if len(data) <= budget:
            path.write_bytes(data)
            return len(data), colours
    raise RuntimeError("GIF could not be compressed under %d bytes" % budget)


# --------------------------------------------------------------------------- #
# Entry point
# --------------------------------------------------------------------------- #


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(
        description="Generate the showcase GIF and the before/after card.",
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    parser.add_argument("--out-dir", default="docs/media",
                        help="directory that receives the generated files (default: docs/media)")
    args = parser.parse_args(argv)

    out_dir = Path(args.out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    gif_path = out_dir / "hero-aurora-demo.gif"
    png_path = out_dir / "before-vs-after.png"

    # comparison card
    card = build_before_after()
    card.save(png_path, format="PNG", optimize=True)
    png_bytes = png_path.stat().st_size

    # hero animation
    frames = render_gif_frames()
    gif_bytes, colours = save_gif(frames, gif_path, GIF_BUDGET)

    # read back and verify the written animation
    with Image.open(gif_path) as check:
        n_frames = int(check.n_frames)
        gif_size = check.size
        duration = check.info.get("duration")
        loop = check.info.get("loop")
    with Image.open(png_path) as check:
        png_size = check.size

    problems = []
    if gif_size != (GIF_W, GIF_H):
        problems.append("gif size %r" % (gif_size,))
    if n_frames != FRAME_COUNT:
        problems.append("gif frames %d" % n_frames)
    if duration != FRAME_MS:
        problems.append("gif duration %r" % (duration,))
    if loop != 0:
        problems.append("gif loop %r" % (loop,))
    if gif_bytes > GIF_BUDGET:
        problems.append("gif bytes %d > %d" % (gif_bytes, GIF_BUDGET))
    if png_size != (CARD_W, CARD_H):
        problems.append("png size %r" % (png_size,))
    if problems:
        raise RuntimeError("verification failed: " + ", ".join(problems))

    print("hero-aurora-demo.gif : %d bytes (%.2f MB), %dx%d, %d frames @ %d ms, loop=%d, palette=%d colours"
          % (gif_bytes, gif_bytes / 1048576.0, gif_size[0], gif_size[1], n_frames, duration, loop, colours))
    print("before-vs-after.png  : %d bytes, %dx%d" % (png_bytes, png_size[0], png_size[1]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
