#!/usr/bin/env python3
# Copyright 2026 100visionapps. Licensed under the Apache License, Version 2.0.
"""Puts a `plume-render ... --mixed --tabletop --alpha` picture in a room: a wooden table and a softly lit living room
painted behind it with the same camera, so a showcase reads like what you see through the headset.

Usage:
  plume-render scene.tilt layer.png --size 1920x1200 --mixed --tabletop --alpha --fov 52 --pitch -0.78
  python3 -I Tools/showcase_compose.py layer.png out.png --fov 52 --pitch -0.78 [--mood day|evening]

The table matches the tabletop mode: top at 0.75 m, centred 0.9 m ahead, 1.6 x 1.1 m; the eye is at 1.55 m.
This is a mock of passthrough for store art and tests of the look, not a capture.
"""
import argparse
import numpy as np
from PIL import Image, ImageFilter

EYE_Y, TABLE_Y, TABLE_Z, TABLE_W, TABLE_D, THICK = 1.55, 0.75, -0.9, 1.6, 1.1, 0.045
WALL_Z, FLOOR_Y = -2.8, 0.0


def smooth_noise(shape, scale, seed):
    rng = np.random.default_rng(seed)
    small = rng.random((max(2, shape[0] // scale), max(2, shape[1] // scale)))
    im = Image.fromarray((small * 255).astype(np.uint8)).resize((shape[1], shape[0]), Image.BICUBIC)
    return np.asarray(im, dtype=np.float32) / 255


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("layer")
    ap.add_argument("out")
    ap.add_argument("--fov", type=float, default=90)
    ap.add_argument("--pitch", type=float, default=-0.72)
    ap.add_argument("--mood", default="day")
    ap.add_argument("--eye-height", type=float, default=EYE_Y)
    ap.add_argument("--eye-back", type=float, default=0.9)
    a = ap.parse_args()
    eye_y, cz = a.eye_height, TABLE_Z + a.eye_back

    layer = Image.open(a.layer).convert("RGBA")
    W, H = layer.size
    f = np.tan(np.radians(a.fov) / 2)
    xs = (np.arange(W) + 0.5) / W * 2 - 1
    ys = 1 - (np.arange(H) + 0.5) / H * 2
    X, Y = np.meshgrid(xs * f * W / H, ys * f)
    Z = -np.ones_like(X)
    c, s = np.cos(a.pitch), np.sin(a.pitch)
    dy, dz = Y * c - Z * s, Y * s + Z * c
    dx = X

    golden = a.mood == "golden"
    day = a.mood in ("day", "golden")
    wall_lo = np.array([0.80, 0.74, 0.66] if day else [0.16, 0.15, 0.20])
    wall_hi = np.array([0.93, 0.89, 0.83] if day else [0.24, 0.22, 0.30])
    floor_c = np.array([0.55, 0.46, 0.38] if day else [0.13, 0.11, 0.11])
    out = np.zeros((H, W, 3), np.float32)

    # The wall behind, then the floor in front of it.
    t_wall = (WALL_Z - cz) / np.where(dz < -1e-6, dz, -1e-6)
    wy = eye_y + dy * t_wall
    wx = dx * t_wall
    g = np.clip(wy / 2.6, 0, 1)[..., None]
    wall = wall_lo * (1 - g) + wall_hi * g
    # A window glow up and to the left (warm lamp glow in the evening).
    glow_c = np.array([1.0, 0.97, 0.9] if day else [1.0, 0.72, 0.45])
    glow = np.exp(-(((wx + 1.4) / 1.1) ** 2 + ((wy - 1.7) / 0.9) ** 2))[..., None]
    wall = wall * (1 - 0.5 * glow) + glow_c * 0.5 * glow
    out[:] = wall
    t_floor = (FLOOR_Y - eye_y) / np.where(dy < -1e-6, dy, -1e-6)
    fz = cz + dz * t_floor
    floor_hit = (dy < 0) & (fz > WALL_Z)
    fx = dx * t_floor
    planks = 0.92 + 0.08 * np.sin(fx * 14 + smooth_noise((H, W), 40, 3) * 3)
    out[floor_hit] = (floor_c * planks[..., None])[floor_hit]

    # The table top: oak with grain along its length, a soft light pool.
    t_top = (TABLE_Y - eye_y) / np.where(dy < -1e-6, dy, -1e-6)
    tx, tz = dx * t_top, cz + dz * t_top
    on_top = (dy < 0) & (np.abs(tx) <= TABLE_W / 2) & (np.abs(tz - TABLE_Z) <= TABLE_D / 2)
    # Planks along the table's length, each a little different, with long fine grain and thin seams.
    plank = np.floor((tz - TABLE_Z + TABLE_D / 2) / 0.137)
    shade = 0.93 + 0.07 * np.sin(plank * 12.9898) * np.cos(plank * 4.1)
    n = smooth_noise((H, W), 90, 7)
    grain = 0.5 + 0.5 * np.sin(tz * 520 + np.sin(tx * 2.3 + plank) * 3 + n * 9)
    seam = np.abs(((tz - TABLE_Z + TABLE_D / 2) / 0.137) % 1 - 0.5) > 0.485
    oak = np.array([0.71, 0.53, 0.36]) if day else np.array([0.36, 0.25, 0.19])
    wood = oak * (shade * (0.95 + 0.05 * grain))[..., None]
    wood[seam] *= 0.78
    pool = np.exp(-((tx / 1.0) ** 2 + ((tz - TABLE_Z) / 0.8) ** 2))[..., None]
    wood = wood * (0.82 + 0.3 * pool)
    # The front edge band (the table's thickness), seen below the near edge.
    t_front = (TABLE_Z + TABLE_D / 2 - cz) / np.where(dz < -1e-6, dz, -1e-6)
    ey = eye_y + dy * t_front
    ex = dx * t_front
    on_edge = (~on_top) & (dz < 0) & (ey <= TABLE_Y) & (ey >= TABLE_Y - THICK) & (np.abs(ex) <= TABLE_W / 2)
    background = out.copy()
    out[on_top] = wood[on_top]
    out[on_edge] = oak * 0.6
    # Depth of field: the room softly out of focus, the table sharp.
    soft = np.asarray(Image.fromarray((background * 255).clip(0, 255).astype(np.uint8))
                      .filter(ImageFilter.GaussianBlur(W / 180)), np.float32) / 255
    keep = (on_top | on_edge)[..., None]
    out = np.where(keep, out, soft)

    # The painting on top (the layer's colour is premultiplied by its alpha).
    lay = np.asarray(layer, np.float32) / 255
    rgb, alpha = lay[..., :3], lay[..., 3:4]
    out = rgb + out * (1 - alpha)   # plume-render --alpha writes premultiplied RGBA
    if not day:
        # Lit windows and lanterns bloom: blur the bright warm pixels and add them back.
        warm = (rgb[..., 0] > 0.7) & (rgb[..., 1] > 0.45) & (rgb[..., 2] < 0.55) & (rgb[..., 0] > rgb[..., 2] * 1.5)
        src = np.where(warm[..., None], rgb, 0)
        im = Image.fromarray((src * 255).astype(np.uint8))
        glow = sum(np.asarray(im.filter(ImageFilter.GaussianBlur(r)), np.float32) / 255 * w
                   for r, w in ((W / 300, 0.9), (W / 90, 0.7), (W / 30, 0.5)))
        out = out + glow * np.array([1.0, 0.8, 0.5])

    if golden:
        # Late sun through the window: everything warmer, the room a touch darker than noon.
        out = out * np.array([1.06, 0.93, 0.78]) * 0.92
    # Vignette and a little warmth.
    vy, vx = np.meshgrid(np.linspace(-1, 1, H), np.linspace(-1, 1, W), indexing="ij")
    vig = 1 - 0.28 * np.clip(vx ** 2 * 0.6 + vy ** 2, 0, 1)
    out = out * vig[..., None]
    out = np.clip(out ** 0.95 * np.array([1.02, 1.0, 0.97]), 0, 1)
    Image.fromarray((out * 255).astype(np.uint8)).save(a.out)
    print("composed", a.out)


if __name__ == "__main__":
    main()
