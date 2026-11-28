import re, glob, json, csv, sys, os
HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.normpath(os.path.join(HERE, "..", "..", "docs", "gap-analysis"))
os.chdir(OUT)
AREAS = {
 "01a": "Brush materials & sprites", "01b": "Rendering pipeline & post-fx",
 "02": "Brush geometry & pointer", "03": "GUI framework & hand menu",
 "04": "Colour picker, brushes & tools panels", "05": "Other panels, sketchbook & settings",
 "06": "Tools, input & controls", "07": "Widgets, stencils, mirror, media & camera",
 "08": "Save, load, export & share", "09": "Environments, audio, onboarding & platform",
}
STATUS = ["Done","Partial","Stub","Missing","Wrong"]
rows, bad = [], []
for path in sorted(glob.glob("0*.md")):
    key = re.match(r"(\d+[ab]?)-", path).group(1)
    if key == "00": continue
    for ln, line in enumerate(open(path, encoding="utf-8"), 1):
        if not re.match(r"^\|\s*[A-Z]{3}-\d+", line): continue
        cells = [c.strip() for c in line.strip().strip("|").split("|")]
        if len(cells) < 7:
            bad.append((path, ln, len(cells))); continue
        if len(cells) > 7:            # a pipe inside a cell: merge the middle text cells
            head, tail = cells[:3], cells[-4:]
            mid = cells[3:-4]
            cells = head + [" | ".join(mid)] + tail
            # re-split into 7: id, feature, upstream, status, missing, pri, effort
            cells = [cells[0], cells[1], cells[2], " | ".join(cells[3:-3]) if len(cells) > 7 else cells[3], cells[-3], cells[-2], cells[-1]]
        id_, feat, up, st, miss, pri, eff = cells[:7]
        m = re.search(r"\b(Done|Partial|Stub|Missing|Wrong)\b", st, re.I)
        status = m.group(1).capitalize() if m else "?"
        pm = re.search(r"P[012]", pri); em = re.search(r"\b([SML])\b", eff)
        rows.append(dict(id=id_, area=key, area_name=AREAS.get(key, key), feature=feat, upstream=up, plume=st,
                         gap=miss, priority=pm.group(0) if pm else "?", effort=em.group(1) if em else "?",
                         status=status, file=path, line=ln))
json.dump(rows, open(os.path.join(HERE, "gaps.json"),"w"))
print("rows parsed:", len(rows), " malformed:", len(bad), bad[:5])
from collections import Counter
for a in sorted({r["area"] for r in rows}):
    rs=[r for r in rows if r["area"]==a]
    c=Counter(r["status"] for r in rs); p=Counter(r["priority"] for r in rs)
    print(f"{a:4} {AREAS.get(a,a)[:40]:40} n={len(rs):3}  status={dict(c)}  pri={dict(p)}")
print("TOTAL status:", dict(Counter(r["status"] for r in rows)), " priority:", dict(Counter(r["priority"] for r in rows)), " effort:", dict(Counter(r["effort"] for r in rows)))
print("unknown status:", [r["id"] for r in rows if r["status"]=="?"][:10], " unknown pri:", [r["id"] for r in rows if r["priority"]=="?"][:10])
