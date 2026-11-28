#!/usr/bin/env python3
# Copyright 2026 100visionapps.
# Licensed under the Apache License, Version 2.0. See LICENSE.
#
# Draws Plume's visionOS app icon: three 1024 px layers for AppIcon.solidimagestack.
#   Back   (opaque)       a deep night sky with a soft glow behind the feather
#   Middle (transparent)  the ribbon of light the quill has just painted, twisting in 3D, and a few motes
#   Front  (transparent)  a glowing feather quill, its nib at the end of the ribbon
# visionOS masks the stack to a circle and adds its own glass, highlights and parallax, so nothing here bakes in
# an edge, a rim light or a drop shadow, and everything that matters sits inside the central ~80 %.
#
#   python3 Tools/icon/make_icon.py <out-dir> [--preview]
# writes back.png, middle.png, front.png (and preview.png with --preview: the masked composite, a parallax
# offset and the small sizes the Home View uses).

import math
import os
import sys

import cv2
import numpy as np
from scipy.ndimage import gaussian_filter

S = 1024          # layer size
SS = 2            # supersampling
N = S * SS        # working size


def hexc(h):
    h = h.lstrip('#')
    return np.array([int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)], np.float32)


def lerp_colors(stops, u):
    """stops: [(pos, rgb)], u in 0...1."""
    u = min(max(u, 0.0), 1.0)
    for (p0, c0), (p1, c1) in zip(stops, stops[1:]):
        if u <= p1:
            k = (u - p0) / max(p1 - p0, 1e-6)
            k = k * k * (3 - 2 * k)
            return c0 * (1 - k) + c1 * k
    return stops[-1][1]


class Layer:
    """Premultiplied RGB + alpha in float, at the working size."""

    def __init__(self):
        self.rgb = np.zeros((N, N, 3), np.float32)
        self.a = np.zeros((N, N), np.float32)

    def over(self, rgb, a):
        """Composites a premultiplied (rgb, a) on top."""
        self.rgb = rgb + self.rgb * (1 - a[..., None])
        self.a = a + self.a * (1 - a)

    def add_glow(self, src_rgb, src_a, sigma, gain):
        """Adds a blurred copy of a source as light (it also raises alpha, so it shows on a transparent layer)."""
        g = np.stack([gaussian_filter(src_rgb[..., i], sigma * SS) for i in range(3)], -1) * gain
        ga = np.clip(gaussian_filter(src_a, sigma * SS) * gain, 0, 1)
        self.rgb = self.rgb + g * (1 - self.a[..., None])
        self.a = self.a + ga * (1 - self.a)

    def export(self, opaque=False):
        a = np.clip(self.a, 0, 1)
        rgb = np.clip(self.rgb, 0, None)
        # Soft-clip highlights so overlapping light does not band.
        rgb = 1 - np.exp(-rgb * 1.25) if False else np.clip(rgb, 0, 1)
        if opaque:
            out = np.concatenate([rgb, np.ones_like(a)[..., None]], -1)
        else:
            straight = np.where(a[..., None] > 1e-5, rgb / np.maximum(a[..., None], 1e-5), 0)
            out = np.concatenate([np.clip(straight, 0, 1), a[..., None]], -1)
        img = (out * 255 + 0.5).astype(np.uint8)
        img = cv2.resize(img, (S, S), interpolation=cv2.INTER_AREA)
        return img  # RGBA


def P(x, y):
    return np.array([x * N, y * N], np.float32)


def bezier(pts, t):
    """Cubic Bézier through 4 control points, t array."""
    p0, p1, p2, p3 = pts
    t = t[:, None]
    return ((1 - t) ** 3) * p0 + 3 * ((1 - t) ** 2) * t * p1 + 3 * (1 - t) * t * t * p2 + t ** 3 * p3


def tangents(c):
    d = np.gradient(c, axis=0)
    return d / np.maximum(np.linalg.norm(d, axis=1, keepdims=True), 1e-6)


# ---------------------------------------------------------------------------------------------------------- back

def back_layer(p):
    y, x = np.mgrid[0:N, 0:N].astype(np.float32) / N
    top, bottom = hexc(p['sky_top']), hexc(p['sky_bottom'])
    k = np.clip(y * 1.05 - 0.02, 0, 1)[..., None]
    rgb = top * (1 - k) + bottom * k
    # A soft nebula glow behind the feather, and a warmer one low down where the ribbon is.
    for (cx, cy, r, col, gain) in p['glows']:
        d2 = ((x - cx) ** 2 + (y - cy) ** 2) / (r * r)
        rgb = rgb + hexc(col) * (np.exp(-d2) * gain)[..., None]
    # Very faint stars, kept away from the centre.
    rng = np.random.default_rng(7)
    stars = np.zeros((N, N), np.float32)
    for _ in range(p['stars']):
        sx, sy = rng.random(2)
        if (sx - 0.5) ** 2 + (sy - 0.5) ** 2 > 0.47 ** 2:
            continue
        cv2.circle(stars, (int(sx * N), int(sy * N)), int(rng.uniform(1.0, 2.6) * SS), float(rng.uniform(0.25, 0.7)), -1, cv2.LINE_AA)
    stars = gaussian_filter(stars, 0.8 * SS)
    rgb = rgb + stars[..., None] * hexc('#cfd8ff')
    L = Layer()
    L.rgb = rgb.astype(np.float32)
    L.a = np.ones((N, N), np.float32)
    return L


# ---------------------------------------------------------------------------------------------------------- ribbon

def ribbon(p):
    """The painted stroke: a ribbon that twists as it travels, lit on its front face, darker on its back."""
    L = Layer()
    n = 900
    t = np.linspace(0, 1, n)
    c = bezier([P(*q) for q in p['ribbon_ctrl']], t)
    T = tangents(c)
    Nrm = np.stack([-T[:, 1], T[:, 0]], 1)
    # Width: grows from a fine start, full in the middle, tapers into the nib.
    w = p['ribbon_w'] * N * (np.sin(np.pi * np.clip(t, 0, 1)) ** 0.55) * (0.35 + 0.65 * np.clip(t * 2.2, 0, 1))
    w = w * (1 - 0.75 * np.clip((t - 0.80) / 0.20, 0, 1) ** 1.6)   # taper to the nib
    theta = p['twist0'] + p['twist'] * t
    ct = np.cos(theta)
    half = w * ct
    left, right = c + Nrm * half[:, None], c - Nrm * half[:, None]
    # Depth for painter's order: the face turned away is "behind".
    rgb = np.zeros((N, N, 3), np.float32)
    a = np.zeros((N, N), np.float32)
    order = np.argsort(np.sin(theta[:-1]))  # back segments first
    stops = [(s, hexc(h)) for s, h in p['ribbon_colors']]
    for i in order:
        quad = np.array([left[i], left[i + 1], right[i + 1], right[i]])
        face = 1.0 if ct[i] >= 0 else 0.0
        base = lerp_colors(stops, t[i])
        light = 0.55 + 0.45 * abs(ct[i])  # broadside catches more light
        col = base * light if face else base * 0.5 * light + hexc('#5b2bd0') * 0.3
        alpha = 0.97 * min(1.0, (t[i] / 0.22) ** 1.5)   # the stroke fades in where it began
        m = np.zeros((N, N), np.uint8)
        cv2.fillConvexPoly(m, np.round(quad * 16).astype(np.int32), 255, cv2.LINE_AA, 4)
        # (one mask per quad is slow; restrict to the bounding box)
        x0, y0 = np.floor(quad.min(0)).astype(int) - 2
        x1, y1 = np.ceil(quad.max(0)).astype(int) + 3
        x0, y0 = max(x0, 0), max(y0, 0)
        mm = m[y0:y1, x0:x1].astype(np.float32) / 255 * alpha
        rgb[y0:y1, x0:x1] = col * mm[..., None] + rgb[y0:y1, x0:x1] * (1 - mm[..., None])
        a[y0:y1, x0:x1] = mm + a[y0:y1, x0:x1] * (1 - mm)
    # A bright core line down the middle of the front face: the "light" in the stroke.
    core = np.zeros((N, N), np.float32)
    pts = []
    for i in range(n):
        if ct[i] > 0.25 and 0.05 < t[i] < 0.97:
            pts.append(c[i])
        elif pts:
            cv2.polylines(core, [np.round(np.array(pts) * 16).astype(np.int32)], False, 1.0, int(p['core_w'] * SS), cv2.LINE_AA, 4)
            pts = []
    if pts:
        cv2.polylines(core, [np.round(np.array(pts) * 16).astype(np.int32)], False, 1.0, int(p['core_w'] * SS), cv2.LINE_AA, 4)
    core = gaussian_filter(core, 2.2 * SS) * a
    rgb = rgb + core[..., None] * hexc('#fff6ea') * 0.85
    L.over(rgb, a)
    L.add_glow(rgb, a, 10, 0.55)
    L.add_glow(rgb, a, 34, 0.45)
    return L, c[-1], T[-1]


def motes(L, p):
    rng = np.random.default_rng(11)
    rgb = np.zeros((N, N, 3), np.float32)
    a = np.zeros((N, N), np.float32)
    for (x, y, r, col) in p['motes']:
        m = np.zeros((N, N), np.float32)
        cv2.circle(m, (int(x * N), int(y * N)), int(r * SS), 1.0, -1, cv2.LINE_AA)
        m = gaussian_filter(m, r * SS * 0.35)
        rgb += m[..., None] * hexc(col)
        a = np.maximum(a, m)
    L.over(rgb * 0.9, a * 0.9)
    L.add_glow(rgb, a, 9, 0.8)


# ---------------------------------------------------------------------------------------------------------- feather

def feather(p):
    """A quill feather drawn in light: a bright shaft, and vanes of fine glowing barbs."""
    L = Layer()
    n = 700
    t = np.linspace(0, 1, n)
    spine = bezier([P(*q) for q in p['spine_ctrl']], t)   # nib (t = 0) to tip (t = 1)
    T = tangents(spine)
    Nrm = np.stack([-T[:, 1], T[:, 0]], 1)
    stops = [(s, hexc(h)) for s, h in p['feather_colors']]
    t0 = p['calamus']       # the bare quill near the nib
    buckets = 28
    masks = [np.zeros((N, N), np.uint8) for _ in range(buckets)]
    vane = np.zeros((N, N), np.uint8)
    rng = np.random.default_rng(3)
    k_step = p['barb_step']
    for side, sgn, scale in (('L', 1, p['left_scale']), ('R', -1, 1.0)):
        poly_outer = []
        i = int(t0 * n)
        while i < n - 2:
            u = (t[i] - t0) / (1 - t0)
            env = math.sin(math.pi * min(u, 1) ** 0.72) ** 0.62
            env *= 1 - 0.18 * u                       # a little narrower toward the tip
            Lb = p['barb_len'] * N * env * scale
            if Lb < 2:
                i += k_step
                continue
            # Splits in the vane, like a real feather.
            if any(a0 < u < a1 for (sd, a0, a1) in p['splits'] if sd == side):
                i += k_step
                continue
            ang = math.radians(p['barb_angle'] + 12 * u)  # barbs lean toward the tip
            d_out = Nrm[i] * sgn
            d = d_out * math.cos(ang) + T[i] * math.sin(ang)
            s0 = spine[i]
            bend = T[i] * Lb * 0.28 + d_out * Lb * 0.05
            mid = s0 + d * Lb * 0.5 + bend * 0.5
            end = s0 + d * Lb + bend
            jitter = rng.normal(0, 0.012 * Lb, 2)
            end = end + jitter
            bt = np.linspace(0, 1, 9)[:, None]
            curve = (1 - bt) ** 2 * s0 + 2 * (1 - bt) * bt * mid + bt ** 2 * end
            poly_outer.append(end)
            col_u = min(1, u * 0.85 + 0.12 * rng.random())
            b = min(buckets - 1, int(col_u * buckets))
            cv2.polylines(masks[b], [np.round(curve * 16).astype(np.int32)], False, 255,
                          max(1, int(p['barb_w'] * SS)), cv2.LINE_AA, 4)
            i += k_step
        # The vane as a soft fill, so the silhouette reads at small sizes.
        if poly_outer:
            j0, j1 = int(t0 * n), n - 1
            shape = np.concatenate([spine[j0:j1:4], np.array(poly_outer)[::-1]])
            cv2.fillPoly(vane, [np.round(shape * 16).astype(np.int32)], 255, cv2.LINE_AA, 4)
    rgb = np.zeros((N, N, 3), np.float32)
    a = np.zeros((N, N), np.float32)
    vane_f = gaussian_filter(vane.astype(np.float32) / 255, 3 * SS)
    vane_col = np.zeros((N, N, 3), np.float32)
    # Vane colour follows the spine: approximate by projecting on the nib->tip axis.
    yy, xx = np.mgrid[0:N, 0:N].astype(np.float32)
    nib, tip = spine[0], spine[-1]
    axis = (tip - nib) / np.linalg.norm(tip - nib)
    proj = np.clip(((xx - nib[0]) * axis[0] + (yy - nib[1]) * axis[1]) / np.linalg.norm(tip - nib), 0, 1)
    for ch in range(3):
        vane_col[..., ch] = np.interp(proj, [s for s, _ in stops], [c[ch] for _, c in stops])
    rgb += vane_col * (vane_f * p['vane_fill'])[..., None]
    a = np.maximum(a, vane_f * p['vane_fill'])
    for b, m in enumerate(masks):
        mf = m.astype(np.float32) / 255
        col = lerp_colors(stops, (b + 0.5) / buckets)
        rgb = np.maximum(rgb, mf[..., None] * col * p['barb_gain'])
        a = np.maximum(a, mf * 0.95)
    # The shaft (rachis): bright, tapering from nib to tip.
    shaft = np.zeros((N, N), np.float32)
    for i in range(0, n - 1, 2):
        wdt = p['shaft_w'] * (1 - 0.8 * t[i]) * SS
        cv2.line(shaft, tuple(np.round(spine[i] * 16).astype(int)), tuple(np.round(spine[i + 2 if i + 2 < n else n - 1] * 16).astype(int)),
                 1.0, max(1, int(wdt)), cv2.LINE_AA, 4)
    shaft = gaussian_filter(shaft, 0.6 * SS)
    rgb = rgb * (1 - shaft[..., None]) + shaft[..., None] * hexc('#fffaf2')
    a = np.maximum(a, shaft)
    L.over(rgb, np.clip(a, 0, 1))
    L.add_glow(rgb, a, 6, p['feather_glow'][0])
    L.add_glow(rgb, a, 26, p['feather_glow'][1])
    # A spark at the nib, where the light comes out.
    spark = np.zeros((N, N), np.float32)
    cx, cy = spine[0]
    cv2.circle(spark, (int(cx), int(cy)), int(p['spark_r'] * SS), 1.0, -1, cv2.LINE_AA)
    for ang in (0, 90, 45, 135):
        r = p['spark_r'] * (3.2 if ang % 90 == 0 else 1.9) * SS
        dx, dy = math.cos(math.radians(ang)) * r, math.sin(math.radians(ang)) * r
        cv2.line(spark, (int(cx - dx), int(cy - dy)), (int(cx + dx), int(cy + dy)), 0.8, max(1, int(1.6 * SS)), cv2.LINE_AA)
    spark = gaussian_filter(spark, 1.4 * SS)
    srgb = spark[..., None] * hexc('#fffbe8')
    L.over(srgb, spark)
    L.add_glow(srgb, spark, 12, 1.0)
    return L, spine


PARAMS = dict(
    sky_top='#0b0a24', sky_bottom='#24104a',
    glows=[(0.58, 0.40, 0.42, '#3b2b9a', 0.55), (0.30, 0.72, 0.30, '#6a1f6e', 0.35), (0.55, 0.50, 0.18, '#5a46c8', 0.18)],
    stars=60,
    # The ribbon: from the left edge, a rising loop of light ending at the nib.
    ribbon_ctrl=[(0.15, 0.52), (0.15, 0.85), (0.60, 0.87), (0.40, 0.745)],
    ribbon_w=0.088, twist0=-0.42 * math.pi, twist=0.9 * math.pi, core_w=6,
    ribbon_colors=[(0.0, '#ffc86b'), (0.3, '#ff7a6b'), (0.6, '#ff4fa3'), (0.85, '#a96bff'), (1.0, '#8fe9ff')],
    # The feather: nib low-left, tip high-right.
    spine_ctrl=[(0.40, 0.745), (0.48, 0.52), (0.56, 0.33), (0.755, 0.205)],
    calamus=0.13, barb_len=0.155, barb_angle=52, barb_step=3, barb_w=2.6, left_scale=0.86, barb_gain=1.0,
    splits=[('R', 0.42, 0.46), ('L', 0.62, 0.655), ('R', 0.74, 0.77)],
    vane_fill=0.20, shaft_w=7.5, spark_r=9, feather_glow=(0.28, 0.22),
    feather_colors=[(0.0, '#7fe6ff'), (0.35, '#62b8ff'), (0.65, '#9d86ff'), (1.0, '#ff86d6')],
    motes=[(0.24, 0.30, 5, '#ffd7a8'), (0.20, 0.44, 3, '#b7c6ff'), (0.80, 0.62, 4, '#ff9fd0'), (0.70, 0.78, 3, '#9fe8ff'),
           (0.86, 0.40, 2.5, '#ffffff')],
)


def build(p=PARAMS):
    back = back_layer(p)
    mid, _, _ = ribbon(p)
    motes(mid, p)
    front, _ = feather(p)
    return back.export(opaque=True), mid.export(), front.export()


def preview(back, mid, front, path):
    def comp(dx=0, dy=0, depth=(0, 6, 14)):
        base = back.astype(np.float32) / 255
        out = base[..., :3].copy()
        for img, dd in ((mid, depth[1]), (front, depth[2])):
            f = img.astype(np.float32) / 255
            M = np.float32([[1, 0, dx * dd], [0, 1, dy * dd]])
            f = cv2.warpAffine(f, M, (S, S))
            out = f[..., :3] * f[..., 3:] + out * (1 - f[..., 3:])
        return out

    def circle(img, size):
        im = cv2.resize(img, (size, size), interpolation=cv2.INTER_AREA)
        yy, xx = np.mgrid[0:size, 0:size]
        r = size / 2
        m = np.clip(r - np.sqrt((xx - r + 0.5) ** 2 + (yy - r + 0.5) ** 2), 0, 1)[..., None]
        bg = np.full_like(im, 0.82)
        # A hint of the system glass: a soft top highlight (the real one is the system's).
        hl = np.clip(1 - ((yy / size - 0.18) ** 2 / 0.05 + ((xx / size - 0.5) ** 2) / 0.12), 0, 1)[..., None] * 0.10
        return np.clip(im + hl, 0, 1) * m + bg * (1 - m)

    W = 512
    tiles = [circle(comp(), W), circle(comp(-1, -0.6), W), circle(comp(1, 0.6), W)]
    small = np.full((W, 600, 3), 0.82, np.float32)
    x = 16
    for sz in (256, 128, 64, 40):
        c = circle(comp(), sz)
        y = (W - sz) // 2
        small[y:y + sz, x:x + sz] = c
        x += sz + 20
    row = np.concatenate(tiles + [small], 1)
    dark = row.copy()
    dark[np.all(np.abs(row - 0.82) < 1e-6, -1)] = 0.12
    sheet = np.concatenate([row, dark], 0)
    cv2.imwrite(path, cv2.cvtColor((sheet * 255).astype(np.uint8), cv2.COLOR_RGB2BGR))


def main():
    out = sys.argv[1]
    os.makedirs(out, exist_ok=True)
    back, mid, front = build()
    for name, img in (('back', back), ('middle', mid), ('front', front)):
        bgr = cv2.cvtColor(img, cv2.COLOR_RGBA2BGRA)
        if name == 'back':
            bgr = bgr[..., :3]
        cv2.imwrite(os.path.join(out, f'{name}.png'), bgr)
    if '--preview' in sys.argv:
        preview(back, mid, front, os.path.join(out, 'preview.png'))


if __name__ == '__main__':
    main()
