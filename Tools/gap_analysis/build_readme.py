import json, csv, re, subprocess, datetime, os, collections
HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.normpath(os.path.join(HERE, "..", "..", "docs", "gap-analysis"))
os.chdir(OUT)
subprocess.run(["python3", "-I", os.path.join(HERE, "merge_gaps.py")], capture_output=True)
rows = json.load(open(os.path.join(HERE, "gaps.json")))
# Progress overlay: rows fixed (or partly fixed) by implementation work since the analysis.
_prog = {p["id"]: p for p in json.load(open("progress.json"))} if os.path.exists("progress.json") else {}
_ids = {r["id"] for r in rows}
for _r in rows:
    _p = _prog.get(_r["id"])
    if _p:
        _r["status_before"] = _r["status"]
        _r["status"] = _p["status"]
        _r["progress"] = _p
_unknown = sorted(set(_prog) - _ids)
if _unknown: print("progress.json ids not in the gap tables:", _unknown)
def stat(r):
    p = r.get("progress")
    if not p: return r["status"]
    return f"{r['status']} (was {r['status_before']}; wave {p['wave']})"
DAYS = {"S": 0.5, "M": 3, "L": 8}
num = lambda r: int(re.search(r"-(\d+)", r["id"]).group(1))

THEMES = collections.OrderedDict([
 ("T1", ("Brush identity: textures, shaders, lighting, glow", "What a brush *looks* like: per-brush shaders and textures (\"sprites\"), lighting, bloom, particles, animation, plus the cursor, size ring and preview line that tell you which brush you hold.")),
 ("T2", ("In-scene UI system (the hand-anchored menu)", "The Metal UI render pass, icon atlas, tracking areas and spatial events, hand placement of the palette, event-to-action routing, popups, and the rule that a UI pinch never paints.")),
 ("T3", ("Panel content: colour picker, brush book, tools, size", "The spatial colour picker, custom palette, brush book (pages, icons, order, names), tools panel, undo/redo buttons, size mapping and defaults.")),
 ("T4", ("Painting tools and input", "Pointer orientation, pressure sources, pinch behaviour, eraser, mirror/symmetry, straight edge, stencils, selection, widget grabbing, two-hand world grab, tool state machine.")),
 ("T5", ("Persistence and sketch lifecycle", "Save, autosave, lifecycle flush, editable loaded sketches, sketchbook, thumbnails, delete, open-in, dirty tracking, undo commands.")),
 ("T6", ("Environments, audio, onboarding, settings", "Scene lighting rig, sky and environments, the audio engine and all sounds, haptics, onboarding flow, settings, accessibility.")),
 ("T7", ("Media, camera, export and online", "Reference images/models/video, camera tools, export formats, sharing, plus later-phase features.")),
])
def theme(r):
    a, n, i = r["area"], num(r), r["id"]
    if a in ("01a", "01b"): return "T1"
    if a == "02":
        if n in (7, 8, 9): return "T1"
        if n in (3, 4, 5, 6, 15, 16, 17): return "T3"
        return "T4"
    if a == "03": return "T2"
    if a == "04": return "T2" if n in (65, 68, 71) else "T3"
    if a == "05":
        if n in (90, 91, 26): return "T2"
        return "T5" if n <= 17 else "T6"
    if a == "06": return "T4"
    if a == "07":
        if n == 77: return "T5"
        if n <= 41: return "T4"
        return "T7"
    if a == "08": return "T7" if n >= 80 else "T5"
    if a == "09":
        if n in (1, 2, 3): return "T1"
        if n in (49, 50, 51, 52, 66): return "T5"
        return "T6"
    return "T7"
for r in rows: r["theme"] = theme(r)

def esc(s): return s.replace("|", "\\|").replace("\n", " ")
def clean(s): return re.sub(r"\*\*|`", "", s).strip()
def eff(rs): return sum(DAYS.get(r["effort"], 0) for r in rs if r["status"] != "Done")
areas = collections.OrderedDict()
for r in rows: areas.setdefault(r["area"], (r["area_name"], r["file"]))
report_file = {a: f for a, (n, f) in areas.items()}

# ---------- CSV ----------
with open("all-gaps.csv", "w", newline="", encoding="utf-8") as f:
    w = csv.writer(f)
    w.writerow(["id", "theme", "area", "priority", "status", "status_before", "fixed_in_wave", "effort", "feature", "upstream", "plume_status_detail", "gap", "progress_note", "report"])
    for r in sorted(rows, key=lambda r: (r["theme"], r["priority"], r["area"], num(r))):
        pr = r.get("progress", {})
        w.writerow([r["id"], r["theme"], r["area_name"], r["priority"], r["status"], r.get("status_before", ""), pr.get("wave", ""),
                    r["effort"], clean(r["feature"]), clean(r["upstream"]), clean(r["plume"]), clean(r["gap"]), pr.get("note", ""), r["file"]])

# ---------- all-gaps.md ----------
with open("all-gaps.md", "w", encoding="utf-8") as f:
    f.write("# Every gap, grouped by workstream\n\nGenerated from the per-area reports (see `README.md`). One row per feature or behaviour; "
            "`Done` rows are kept so you can see what already matches upstream. Full detail (upstream `path:line`, notes) is in the report named in each row's ID prefix; "
            "`all-gaps.csv` has the same data in machine-readable form.\n\n")
    for t, (name, desc) in THEMES.items():
        rs = [r for r in rows if r["theme"] == t]
        if not rs: continue
        f.write(f"## {t}: {name}\n\n{desc}\n\n")
        for p in ("P0", "P1", "P2"):
            ps = sorted([r for r in rs if r["priority"] == p], key=lambda r: (r["area"], num(r)))
            if not ps: continue
            f.write(f"### {t} / {p} ({len(ps)})\n\n| ID | Feature | Status | What is missing or wrong | Effort |\n|---|---|---|---|---|\n")
            for r in ps:
                f.write(f"| {r['id']} | {esc(clean(r['feature']))} | {stat(r)} | {esc(clean(r['gap']))} | {r['effort'] if r['effort'] != '?' else '-'} |\n")
            f.write("\n")

# ---------- README.md ----------
tot = collections.Counter(r["status"] for r in rows); pri = collections.Counter(r["priority"] for r in rows)
open_rows = [r for r in rows if r["status"] != "Done"]
L = []
a = L.append
a("# Plume versus Tilt Brush: gap analysis\n")
a(f"Generated {datetime.date.today().isoformat()} from nine independent analyses of the upstream repo "
  "(`googlevr/tilt-brush` at `c5fb867`, cloned to `../TiltBrush`) against this repo. Every claim in the area reports cites "
  "upstream `path:line` and Plume `path:line`.\n")
fixed = [r for r in rows if r.get("progress")]
fixed_done = [r for r in fixed if r["status"] == "Done"]
fixed_part = [r for r in fixed if r["status"] == "Partial"]
a(f"**{len(rows)} features compared. {tot['Done']} now match upstream ({len(fixed_done)} of them fixed since the analysis); {len(open_rows)} do not**: "
  f"{tot['Missing']} missing, {tot['Partial']} partial, {tot['Stub']} stubs (logic exists, nothing uses it), {tot['Wrong']} implemented incorrectly. "
  f"By priority: **{pri['P0']} P0** (expected in the first five minutes), {pri['P1']} P1, {pri['P2']} P2. "
  f"Rough effort to close everything that is open: P0 about {eff([r for r in rows if r['priority']=='P0']):.0f} engineer-days, "
  f"all priorities about {eff(rows):.0f} (weights S=0.5, M=3, L=8 days; an order of magnitude, not a plan).\n")
a("Files: [`all-gaps.md`](all-gaps.md) (every row, grouped by workstream), [`all-gaps.csv`](all-gaps.csv) (same, for tracking), and one report per area:\n")
for k, (n, fn) in areas.items():
    a(f"- [{n}]({fn})")
a("")
a("## 1. By area\n")
a("| Area | Rows | P0 | P1 | P2 | Missing | Partial | Stub | Wrong | Done |\n|---|---|---|---|---|---|---|---|---|---|")
for k, (n, fn) in areas.items():
    rs = [r for r in rows if r["area"] == k]; c = collections.Counter(r["status"] for r in rs); p = collections.Counter(r["priority"] for r in rs)
    a(f"| [{n}]({fn}) | {len(rs)} | {p['P0']} | {p['P1']} | {p['P2']} | {c['Missing']} | {c['Partial']} | {c['Stub']} | {c['Wrong']} | {c['Done']} |")
a("")
a("### Fixed since the analysis\n")
a(f"Implementation work so far closed **{len(fixed_done)}** rows and partly closed **{len(fixed_part)}** (see [`progress.json`](progress.json): wave 1 = brush materials and textures, picker, size model, stroke recording; wave 2 = size ring and preview, particles, HDR glow, bloom, editable loaded sketches; wave 3 = every brush shader: Standard/Diffuse lighting, normal maps, ribbons, audio visualizers, Toon and the other bespoke shaders, the 51 experimental brushes and their geometry). Fixed rows are marked in the tables below as `Done (was Missing; wave N)`. Everything marked fixed is verified on the Mac GPU and the simulator, **not yet on the headset**.\n")
a("| Wave | Rows closed | Rows partly closed |\n|---|---|---|")
for _w in sorted({r["progress"]["wave"] for r in fixed}):
    a(f"| {_w} | {sum(1 for r in fixed_done if r['progress']['wave'] == _w)} | {sum(1 for r in fixed_part if r['progress']['wave'] == _w)} |")
a("")
a("## 2. Your complaints, and what is behind each\n")
a(open(os.path.join(HERE, "src", "complaints.md")).read())
a("## 3. Workstreams\n")
a("Every row is assigned to one workstream (nearest fit; some rows span two). Effort uses the same rough weights.\n")
a("| | Workstream | Open rows | P0 open | Rough effort (P0 / all, days) |\n|---|---|---|---|---|")
for t, (name, desc) in THEMES.items():
    rs = [r for r in rows if r["theme"] == t and r["status"] != "Done"]
    p0 = [r for r in rs if r["priority"] == "P0"]
    a(f"| {t} | **{name}**: {desc} | {len(rs)} | {len(p0)} | {eff(p0):.0f} / {eff(rs):.0f} |")
a("")
a(open(os.path.join(HERE, "src", "order.md")).read())
a("## 5. Implemented incorrectly (status Wrong)\n")
a("These exist but behave differently from upstream. They are the cheapest wins (many are size S) and the most misleading, so they come first.\n")
a("| ID | Feature | What is wrong | Effort |\n|---|---|---|---|")
for r in sorted([r for r in rows if r["status"] == "Wrong"], key=lambda r: (r["priority"], r["area"], num(r))):
    a(f"| {r['id']} ({r['priority']}) | {esc(clean(r['feature']))} | {esc(clean(r['gap']))} | {r['effort']} |")
a("")
a(open(os.path.join(HERE, "src", "corrections.md")).read())
a("## 7. All P0 gaps (what a Tilt Brush user expects within five minutes)\n")
a("`Done` rows omitted. Full list including P1 and P2: [`all-gaps.md`](all-gaps.md).\n")
for t, (name, desc) in THEMES.items():
    rs = sorted([r for r in rows if r["theme"] == t and r["priority"] == "P0" and r["status"] != "Done"], key=lambda r: (r["area"], num(r)))
    if not rs: continue
    a(f"### {t}: {name} ({len(rs)})\n")
    a("| ID | Feature | Status | What is missing or wrong | Effort |\n|---|---|---|---|---|")
    for r in rs:
        a(f"| {r['id']} | {esc(clean(r['feature']))} | {stat(r)} | {esc(clean(r['gap']))} | {r['effort']} |")
    a("")
open("README.md", "w", encoding="utf-8").write("\n".join(L) + "\n")
print("README.md", len(L), "lines;", len(rows), "rows;", "areas:", list(areas))
print("theme counts:", {t: sum(1 for r in rows if r["theme"] == t) for t in THEMES})
