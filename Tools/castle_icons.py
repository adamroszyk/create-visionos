#!/usr/bin/env python3
# Copyright 2026 100visionapps. Licensed under the Apache License, Version 2.0.
"""Brush icons for Plume's Castle brushes: each piece rendered in white and turned into a white-on-black glyph like
the Tilt Brush icons (the palette multiplies them by the ink colour).

Usage:
  swift build --scratch-path /tmp/pr --product plume-render      (from Packages/PlumeRender)
  python3 -I Tools/castle_icons.py --bin /tmp/pr/debug/plume-render [--work /tmp/castle-icons] [--only tower,keep]
  python3 -I Tools/castle_icons.py --craft --bin ...     (the procedural stroke brushes: `plume-render --craft --list`)

Writes Resources/Brushes/<icon path> (128 x 128) for every procedural piece (`plume-render --castle --list`).
"""
import argparse, json, os, subprocess
from PIL import Image, ImageOps

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CATALOG = os.path.join(ROOT, "Packages/PlumeCore/Sources/BrushKit/Resources/plume_brushes.json")
BRUSHES = os.path.join(ROOT, "Resources/Brushes")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--bin", required=True)
    ap.add_argument("--work", default="/tmp/castle-icons")
    ap.add_argument("--only", default="")
    ap.add_argument("--craft", action="store_true", help="the procedural stroke brushes instead of the kit pieces")
    args = ap.parse_args()
    os.makedirs(args.work, exist_ok=True)
    only = {n for n in args.only.split(",") if n}
    # Every piece the app registers (the Castle entries of plume_brushes.json and the themes in BrushKit/Kits).
    mode, flag = ("--craft", "--kind") if args.craft else ("--castle", "--piece")
    listing = subprocess.run([args.bin, mode, "--list"], check=True, capture_output=True, text=True).stdout
    for line in listing.splitlines():
        piece, icon = line.split("\t")
        if only and piece not in only:
            continue
        tilt = os.path.join(args.work, piece + ".tilt")
        png = os.path.join(args.work, piece + ".png")
        subprocess.run([args.bin, mode, tilt, flag, piece, "--white"], check=True, capture_output=True)
        subprocess.run([args.bin, "--diorama", tilt, png, "--size", "768x768", "--yaw", "215", "--pitch", "26",
                        "--zoom", "2.2", "--no-scene"], check=True, capture_output=True)
        im = ImageOps.grayscale(Image.open(png).convert("RGB"))
        # The background is near black: keep what is clearly lit, crop to it with a margin, square it up.
        mask = im.point(lambda v: 255 if v > 40 else 0)
        box = mask.getbbox() or (0, 0, im.width, im.height)
        side = int(max(box[2] - box[0], box[3] - box[1]) * 1.12)
        cx, cy = (box[0] + box[2]) // 2, (box[1] + box[3]) // 2
        crop = im.crop((cx - side // 2, cy - side // 2, cx + side // 2, cy + side // 2))
        crop = crop.point(lambda v: 0 if v < 40 else v)
        crop = ImageOps.autocontrast(crop, cutoff=1).resize((128, 128), Image.LANCZOS)
        out = os.path.join(BRUSHES, icon)
        os.makedirs(os.path.dirname(out), exist_ok=True)
        crop.convert("RGB").save(out)
        print("icon", piece)


if __name__ == "__main__":
    main()
