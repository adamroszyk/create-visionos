#!/usr/bin/env python3
# Copyright 2026 100visionapps. Licensed under the Apache License, Version 2.0.
"""Contact sheet of every brush, rendered offscreen by `plume-render --paint`.

Usage:
  swift build --scratch-path /tmp/pr-scratch --product plume-render     (from Packages/PlumeRender)
  python3 -I Tools/brush_sheet.py --bin /tmp/pr-scratch/debug/plume-render --out /tmp/sheet \
      [--times 4.0,4.25] [--cols 8] [--tile 256] [--only Fire,Toon] [--no-audio] [--skip-hidden]

Every brush of Packages/PlumeCore/Sources/BrushKit/Resources/brushes.json is painted as a ring with
the real stroke geometry and material, once per `--times` entry (the shader clock and the synthetic
audio groove are frozen at that time: 4.0 is on a beat, 4.25 between beats, so pulsing brushes differ).
One sheet PNG per time is written to --out, plus the single tiles under --out/tiles. Brushes whose
geometry StrokeKit cannot generate yet come out as a labelled blank tile.
"""
import argparse, json, os, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CATALOG = os.path.join(ROOT, "Packages/PlumeCore/Sources/BrushKit/Resources/brushes.json")


def render(args, name, t, out):
    cmd = [args.bin, "--paint", out, "--brush", name, "--color", args.color, "--time", str(t)]
    if args.no_audio:
        cmd.append("--no-audio")
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=120)
    return r.returncode == 0 and os.path.exists(out), (r.stdout + r.stderr).strip().splitlines()[-1:] or [""]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--bin", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--times", default="4.0,4.25")
    ap.add_argument("--cols", type=int, default=8)
    ap.add_argument("--tile", type=int, default=256)
    ap.add_argument("--only", default="")
    ap.add_argument("--color", default="0.3,0.6,1.0")
    ap.add_argument("--no-audio", action="store_true")
    ap.add_argument("--skip-hidden", action="store_true", help="only the brushes of the normal picker")
    args = ap.parse_args()

    brushes = json.load(open(CATALOG))["brushes"]
    only = {n for n in args.only.split(",") if n}
    seen, names = set(), []
    for b in brushes:
        if b["name"] in seen:
            continue   # superseded twins (single/double sided) share a name: the first one is enough
        if only and b["name"] not in only:
            continue
        if args.skip_hidden and b.get("hiddenInGui"):
            continue
        seen.add(b["name"])
        names.append((b["name"], b["material"]["shader"] or "none"))

    times = [float(x) for x in args.times.split(",")]
    tiles_dir = os.path.join(args.out, "tiles")
    os.makedirs(tiles_dir, exist_ok=True)
    font = ImageFont.load_default()

    jobs = [(n, s, t) for t in times for n, s in names]

    def work(job):
        n, s, t = job
        path = os.path.join(tiles_dir, f"{n.replace(' ', '_')}_t{t}.png")
        ok, tail = render(args, n, t, path)
        return job, path if ok else None, tail

    with ThreadPoolExecutor(max_workers=4) as ex:
        results = list(ex.map(work, jobs))
    by_job = {j: (p, tail) for j, p, tail in results}

    for t in times:
        tile = args.tile
        rows = (len(names) + args.cols - 1) // args.cols
        sheet = Image.new("RGB", (args.cols * tile, rows * (tile + 28)), (16, 16, 20))
        d = ImageDraw.Draw(sheet)
        for i, (n, s) in enumerate(names):
            x, y = (i % args.cols) * tile, (i // args.cols) * (tile + 28)
            p, tail = by_job[(n, s, t)]
            if p:
                im = Image.open(p).convert("RGB").resize((tile, tile), Image.LANCZOS)
                sheet.paste(im, (x, y + 28))
            else:
                d.rectangle([x + 1, y + 29, x + tile - 2, y + 27 + tile], outline=(90, 40, 40))
                d.text((x + 8, y + 40), "no image: " + (tail[0][:34] if tail else ""), fill=(200, 90, 90), font=font)
            d.text((x + 4, y + 3), n, fill=(240, 240, 240), font=font)
            d.text((x + 4, y + 15), s.replace("Brush/", ""), fill=(140, 150, 170), font=font)
        out = os.path.join(args.out, f"sheet_t{t}.png")
        sheet.save(out)
        print("wrote", out, f"({len(names)} brushes)")
    failed = [n for (n, s, t), (p, _) in by_job.items() if not p]
    if failed:
        print("no image for:", ", ".join(sorted(set(failed))))


if __name__ == "__main__":
    main()
