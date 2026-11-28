#!/usr/bin/env python3
# Copyright 2026 100visionapps. Licensed under the Apache License, Version 2.0.
"""Import brush (and environment) data from a Tilt Brush checkout into Plume.

Usage:
  python3 -I Tools/import_upstream.py /path/to/tilt-brush [--no-textures]

Outputs (relative to the Plume repo root):
  Packages/PlumeCore/Sources/BrushKit/Resources/brushes.json      brush catalog
  Packages/PlumeCore/Sources/BrushKit/Resources/environments.json environment presets
  Resources/Brushes/<Name>-<guid>/...                              textures + icon (PNG)
  Resources/THIRD_PARTY_ASSETS.md                                  attribution list

Picker data: Assets/Manifest.asset lists the brushes the GUI shows (`Brushes`, in GUI order) and the
older compat versions (`CompatibilityBrushes`, hidden). Each descriptor records `guiOrder` (its index in
`Brushes`, null when absent), `hiddenInGui` (BrushCatalog.cs:107-157: a brush that is not in `Brushes`
is added to the catalog hidden) and `compatOnly` (listed in `CompatibilityBrushes` and not in `Brushes`:
DotMarker, Plasma, Taffy, FlatDeprecated, ...). `description` is the display name (`m_Description`).

Experimental brushes: Assets/Resources/X/Brushes/** holds 51 more descriptors (folder "X", `path` relative to
Assets/Resources, e.g. "X/Brushes/Charcoal/Charcoal.asset"; the 85 descriptors under Assets/Resources/Brushes
keep a `path` relative to Assets/Resources/Brushes and come first in the catalog). They are `experimental`
and `hiddenInGui`. Assets/Manifest_Experimental.asset is appended to the manifest in experimental mode
(App.cs:1850-1861 `GetMergedManifest`: `manifest.AppendFrom(m_ManifestExperimental)`, which is
`Brushes.Except(rhs).Union(rhs)`: duplicates removed, first occurrence wins), so `experimentalGuiOrder` is the
index of the descriptor in that de-duplicated list (null when absent). The experimental picker is the
standard `Brushes` list without the brushes that are also in the experimental list, followed by the
experimental list: see BrushKit `BrushCatalog.pickerBrushes(experimental:)`.

Geometry params: simple classes (TubeBrush, FlatGeometryBrush, ...) keep scalar params. The experimental
ParentBrush classes (CandyCane, HolidayTree, PlaitBrush, SnowflakeBrush) are parsed with a small YAML reader
that also keeps their lists and mappings: an object reference (`{fileID, guid, type}`) becomes the referenced
descriptor's brush GUID string (the raw Unity asset GUID when it is not an imported descriptor), a colour or
vector stays a mapping (`{r, g, b, a}`, `{x, y, z}`, `{rgba}`), a block list stays a list. Nulls are dropped.

How it works: Unity references assets by GUID through .meta files. We build the
GUID -> path map, then follow BrushDescriptor -> m_BrushPrefab (geometry MonoBehaviour and
its serialized params) and m_Material (.mat -> shader + textures + floats/colors), and merge
Support/exportManifest.json (per-brush params used by the glTF/GLSL exporter).
This script only reads the upstream tree; it never executes anything from it.
"""
import json, os, re, shutil, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT_CATALOG = os.path.join(ROOT, "Packages/PlumeCore/Sources/BrushKit/Resources/brushes.json")
OUT_ENVS = os.path.join(ROOT, "Packages/PlumeCore/Sources/BrushKit/Resources/environments.json")
OUT_TEX = os.path.join(ROOT, "Resources/Brushes")
OUT_ATTR = os.path.join(ROOT, "Resources/THIRD_PARTY_ASSETS.md")

GUID_RE = re.compile(r"guid: ([0-9a-f]{32})")

def build_guid_map(tb):
    m = {}
    for d, _, files in os.walk(os.path.join(tb, "Assets")):
        for f in files:
            if not f.endswith(".meta"):
                continue
            p = os.path.join(d, f)
            try:
                with open(p, "r", encoding="utf-8", errors="replace") as fh:
                    for line in fh:
                        if line.startswith("guid:"):
                            m[line.split()[1]] = p[:-5]
                            break
            except OSError:
                pass
    return m

def scalar(v):
    v = v.strip()
    if v in ("", "~"):
        return None
    try:
        if re.fullmatch(r"-?\d+", v):
            return int(v)
        return float(v)
    except ValueError:
        return v

def parse_inline(v):
    """{x: 0.05, y: 0.2} or {fileID: 1, guid: abc, type: 3} -> dict"""
    v = v.strip()
    if v.startswith("{") and v.endswith("}"):
        out = {}
        for part in v[1:-1].split(","):
            if ":" in part:
                k, val = part.split(":", 1)
                out[k.strip()] = scalar(val)
        return out
    return scalar(v)

def parse_mono_sections(path):
    """Split a Unity YAML file into documents; return list of (header, lines)."""
    docs, cur, hdr = [], [], None
    with open(path, "r", encoding="utf-8", errors="replace") as fh:
        for line in fh:
            if line.startswith("--- !u!"):
                if hdr is not None:
                    docs.append((hdr, cur))
                hdr, cur = line.strip(), []
            elif hdr is not None:
                cur.append(line.rstrip("\n"))
    if hdr is not None:
        docs.append((hdr, cur))
    return docs

def top_fields(lines, indent=2):
    """Parse 'key: value' pairs at a fixed indent; lists of '- {..}' / '- value' are collected."""
    out, key = {}, None
    pad = " " * indent
    for line in lines:
        if line.startswith(pad) and not line.startswith(pad + " ") and not line.startswith(pad + "-"):
            body = line[indent:]
            if ":" in body:
                k, v = body.split(":", 1)
                key = k.strip()
                out[key] = parse_inline(v) if v.strip() else []
        elif key is not None and line.startswith(pad + "- "):
            if not isinstance(out[key], list):
                out[key] = []
            out[key].append(parse_inline(line[indent + 2:]))
        elif key is not None and line.startswith(pad + "  ") and ":" in line and isinstance(out.get(key), list) and not out[key]:
            # nested mapping like m_Guid:\n    m_storage: ...
            k, v = line.strip().split(":", 1)
            out[key] = {k.strip(): scalar(v)}
    return out

def ref_guid(f, key):
    """GUID of a Unity object reference field ({fileID: x, guid: y, type: z}), else None."""
    v = f.get(key)
    if isinstance(v, dict):
        return v.get("guid")
    if isinstance(v, str):
        m = GUID_RE.search(v)
        return m.group(1) if m else None
    return None

def script_class(guid_map, guid):
    p = guid_map.get(guid)
    return os.path.splitext(os.path.basename(p))[0] if p and p.endswith(".cs") else None

def parse_material(path, guid_map):
    docs = parse_mono_sections(path)
    lines = docs[0][1]
    f = top_fields(lines)
    shader_guid = ref_guid(f, "m_Shader")
    shader_path = guid_map.get(shader_guid) if shader_guid else None
    shader_name = None
    if shader_path and shader_path.endswith(".shader"):
        with open(shader_path, encoding="utf-8", errors="replace") as fh:
            mm = re.search(r'Shader\s+"([^"]+)"', fh.read())
            shader_name = mm.group(1) if mm else None
    # textures / floats / colors
    textures, floats, colors, unresolved = {}, {}, {}, []
    mode, cur_tex = None, None
    for line in lines:
        s = line.strip()
        if s == "m_TexEnvs:": mode = "tex"; continue
        if s == "m_Floats:": mode = "float"; continue
        if s == "m_Colors:": mode = "color"; continue
        if mode == "tex":
            mt = re.match(r"- (\w+):$", s)
            if mt: cur_tex = mt.group(1); continue
            if s.startswith("m_Texture:") and cur_tex:
                g = GUID_RE.search(s)
                if g and g.group(1) in guid_map:
                    textures[cur_tex.lstrip("_")] = guid_map[g.group(1)]
                elif g:
                    unresolved.append(cur_tex.lstrip("_"))  # referenced, but not in the checkout
        elif mode == "float":
            mf = re.match(r"- (\w+): (.+)$", s)
            if mf: floats[mf.group(1).lstrip("_")] = scalar(mf.group(2))
        elif mode == "color":
            mc = re.match(r"- (\w+): \{r: ([^,]+), g: ([^,]+), b: ([^,]+), a: ([^}]+)\}", s)
            if mc: colors[mc.group(1).lstrip("_")] = [float(mc.group(i)) for i in range(2, 6)]
    kw = f.get("m_ShaderKeywords")
    return dict(shader=shader_name, shaderPath=shader_path, keywords=(kw.split() if isinstance(kw, str) else []),
                textures=textures, floats=floats, colors=colors, unresolvedTextures=unresolved)

UNITY_BOILERPLATE = ("m_ObjectHideFlags", "m_CorrespondingSourceObject", "m_PrefabInstance", "m_PrefabAsset",
                     "m_GameObject", "m_Enabled", "m_EditorHideFlags", "m_Script", "m_Name", "m_EditorClassIdentifier")

def _indent(line):
    return len(line) - len(line.lstrip(" "))

def _flow(v):
    """Inline value: `{a: 1, b: 2}` -> dict, `[]` -> list, anything else -> scalar."""
    v = v.strip()
    if v == "[]":
        return []
    return parse_inline(v)

def _yaml_block(lines, i, indent):
    """Block mapping at `indent` starting at lines[i]. Unity writes the items of a list at the SAME indent as
    its key. Returns (dict, next index)."""
    out = {}
    while i < len(lines):
        line = lines[i]
        if not line.strip():
            i += 1
            continue
        cur = _indent(line)
        if cur < indent:
            break
        s = line.strip()
        if cur > indent or s.startswith("- ") or ":" not in s:
            i += 1  # stray continuation line
            continue
        key, _, val = s.partition(":")
        key, i = key.strip(), i + 1
        if val.strip():
            out[key] = _flow(val)
            continue
        # `key:` with no inline value: a list at the same indent, or a nested mapping, or null.
        if i < len(lines) and lines[i].startswith(" " * indent + "- "):
            items = []
            while i < len(lines) and lines[i].startswith(" " * indent + "- "):
                head = lines[i][indent + 2:]
                i += 1
                if ":" in head and not head.lstrip().startswith("{"):
                    k, _, v = head.partition(":")
                    item = {k.strip(): _flow(v)} if v.strip() else {}
                    # The remaining keys of this item are indented by 2 more than the dash.
                    rest, i = _yaml_block(lines, i, indent + 2)
                    item.update(rest)
                    items.append(item)
                else:
                    items.append(_flow(head))
            out[key] = items
        elif i < len(lines) and _indent(lines[i]) > indent and lines[i].strip():
            out[key], i = _yaml_block(lines, i, _indent(lines[i]))
        else:
            out[key] = None
    return out, i

def _plain(value, brush_of_asset):
    """JSON-safe form of a parsed value: references -> brush GUID strings, nulls dropped."""
    if isinstance(value, dict):
        if "guid" in value and "fileID" in value:
            g = value["guid"]
            return brush_of_asset.get(g) or g
        if "fileID" in value and "guid" not in value:
            return None  # {fileID: 0}: null reference
        out = {k: _plain(v, brush_of_asset) for k, v in value.items()}
        return {k: v for k, v in out.items() if v is not None}
    if isinstance(value, list):
        return [x for x in (_plain(v, brush_of_asset) for v in value) if x is not None]
    return value

def parse_prefab_geometry(path, guid_map, rich=False, brush_of_asset=None):
    """Find the brush MonoBehaviour in a prefab; return (className, serializedParams).

    `rich` (used for Assets/Resources/X/Brushes) parses lists, mappings and references (see the module doc),
    keeps fields that do not start with `m_` (CandyCane's `kCaneColors`) and, when no class name contains
    "Brush", falls back to the script in Scripts/Brushes (CandyCane, HolidayTree).
    """
    best, fallback = None, None
    for hdr, lines in parse_mono_sections(path):
        if "!u!114 " not in hdr:
            continue
        f = top_fields(lines)
        cls = script_class(guid_map, ref_guid(f, "m_Script"))
        if not cls:
            continue
        if rich:
            fields, _ = _yaml_block(lines, next((n for n, l in enumerate(lines) if _indent(l) == 2 and l.strip()), len(lines)), 2)
            params = {k: _plain(v, brush_of_asset or {}) for k, v in fields.items() if k not in UNITY_BOILERPLATE}
            params = {k: v for k, v in params.items() if v is not None}
        else:
            params = {k: v for k, v in f.items() if k.startswith("m_") and k not in UNITY_BOILERPLATE}
        if cls.endswith("Brush") or cls.endswith("BrushScript") or "Brush" in cls:
            best = (cls, params)
        elif rich and "/Scripts/Brushes/" in (guid_map.get(ref_guid(f, "m_Script")) or ""):
            fallback = (cls, params)
    return best or fallback or (None, {})

def parse_manifest_lists(tb, asset_guid_to_brush):
    """Assets/Manifest.asset -> (GUI brush GUIDs in list order, compat brush GUIDs in list order).

    Entries are references to descriptor assets (asset-meta GUIDs); they are mapped to the brush
    `m_Guid` (the GUID stored in .tilt files). Null entries are skipped, as BrushCatalog.cs:177-187 does.
    """
    path = os.path.join(tb, "Assets/Manifest.asset")
    f = top_fields(parse_mono_sections(path)[0][1])
    def resolve(key):
        out = []
        for item in f.get(key, []):
            ag = item.get("guid") if isinstance(item, dict) else None
            if not ag:
                continue
            bg = asset_guid_to_brush.get(ag)
            assert bg, f"Manifest.{key} references a descriptor that was not imported: {ag}"
            out.append(bg)
        return out
    gui, compat = resolve("Brushes"), resolve("CompatibilityBrushes")
    assert len(set(gui)) == len(gui), "duplicate brush in Manifest.Brushes"
    return gui, compat

def parse_experimental_manifest(tb, asset_guid_to_brush):
    """Assets/Manifest_Experimental.asset `Brushes` -> brush GUIDs in list order, duplicates removed.

    App.GetMergedManifest appends this manifest to the standard one (TiltBrushManifest.AppendUnique:
    `lhs.Except(rhs).Union(rhs)`), so a descriptor listed twice keeps its first position. Null entries and
    descriptors that were not imported are skipped (with a warning), never fatal.
    """
    path = os.path.join(tb, "Assets/Manifest_Experimental.asset")
    if not os.path.exists(path):
        return []
    f = top_fields(parse_mono_sections(path)[0][1])
    out = []
    for item in f.get("Brushes", []):
        ag = item.get("guid") if isinstance(item, dict) else None
        if not ag:
            continue
        bg = asset_guid_to_brush.get(ag)
        if not bg:
            print(f"warning: Manifest_Experimental references a descriptor that was not imported: {ag}", file=sys.stderr)
            continue
        if bg not in out:
            out.append(bg)
    return out

BLEND = {0: "opaque", 1: "alphaMask", 2: "additive", 3: "alphaBlend"}

def to_png(src, dst):
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    if src.lower().endswith(".png"):
        shutil.copyfile(src, dst)
        return True
    # macOS 'sips' converts tga/psd/tif/jpg to png
    r = subprocess.run(["sips", "-s", "format", "png", src, "--out", dst], capture_output=True)
    return r.returncode == 0

def main():
    if len(sys.argv) < 2:
        print(__doc__); sys.exit(2)
    tb = os.path.abspath(sys.argv[1])
    copy_tex = "--no-textures" not in sys.argv
    guid_map = build_guid_map(tb)
    desc_script = None
    for g, p in guid_map.items():
        if p.endswith("Brushes/BrushDescriptor.cs"):
            desc_script = g
    assert desc_script, "BrushDescriptor.cs not found"

    manifest = json.load(open(os.path.join(tb, "Support/exportManifest.json")))["brushes"]

    def collect(root):
        out = []
        for d, _, files in os.walk(root):
            for fn in files:
                if not fn.endswith(".asset"):
                    continue
                p = os.path.join(d, fn)
                docs = parse_mono_sections(p)
                if not docs: continue
                f = top_fields(docs[0][1])
                sc = f.get("m_Script")
                if not isinstance(sc, dict) or sc.get("guid") != desc_script:
                    continue
                f["__path"] = p
                out.append(f)
        return sorted(out, key=lambda x: x["__path"])

    # The 85 standard descriptors first (their catalog order is part of the contract), then the experimental X ones.
    res_root = os.path.join(tb, "Assets/Resources")
    std_descriptors = collect(os.path.join(res_root, "Brushes"))
    x_descriptors = collect(os.path.join(res_root, "X/Brushes"))
    for f in std_descriptors: f["__experimentalFolder"] = False
    for f in x_descriptors: f["__experimentalFolder"] = True
    descriptors = std_descriptors + x_descriptors

    # descriptor asset GUID -> brush GUID (for m_Supersedes)
    asset_guid_to_brush = {}
    for f in descriptors:
        meta = f["__path"] + ".meta"
        with open(meta) as fh:
            g = GUID_RE.search(fh.read()).group(1)
        bg = f.get("m_Guid", {}).get("m_storage") if isinstance(f.get("m_Guid"), dict) else None
        asset_guid_to_brush[g] = bg

    gui_list, compat_list = parse_manifest_lists(tb, asset_guid_to_brush)
    gui_order = {g: i for i, g in enumerate(gui_list)}
    compat_only = set(compat_list) - set(gui_list)
    experimental_order = {g: i for i, g in enumerate(parse_experimental_manifest(tb, asset_guid_to_brush))}
    all_guids = [f.get("m_Guid", {}).get("m_storage") for f in descriptors]
    if len(set(all_guids)) != len(all_guids):
        print("warning: duplicate brush GUIDs among descriptors", file=sys.stderr)

    brushes, attributions, missing_textures = [], [], []
    for f in descriptors:
        guid = f.get("m_Guid", {}).get("m_storage")
        in_x = f["__experimentalFolder"]
        # Standard descriptors: path relative to Assets/Resources/Brushes, folder = first component ("Basic", ...).
        # Experimental ones: path relative to Assets/Resources ("X/Brushes/Charcoal/Charcoal.asset"), folder "X".
        rel = os.path.relpath(f["__path"], res_root if in_x else os.path.join(res_root, "Brushes"))
        name = f.get("m_DurableName") or f.get("m_Name")
        prefab = guid_map.get(ref_guid(f, "m_BrushPrefab") or "")
        geom_class, geom_params = (parse_prefab_geometry(prefab, guid_map, rich=in_x, brush_of_asset=asset_guid_to_brush)
                                   if prefab and prefab.endswith(".prefab") else (None, {}))
        mat_path = guid_map.get(ref_guid(f, "m_Material") or "")
        mat = parse_material(mat_path, guid_map) if mat_path and mat_path.endswith(".mat") else {}
        sup = ref_guid(f, "m_Supersedes")
        folder = f"{name}-{guid}"
        tex_out = {}
        if copy_tex:
            for slot, src in (mat.get("textures") or {}).items():
                dst_rel = f"{folder}/{slot}.png"
                if to_png(src, os.path.join(OUT_TEX, dst_rel)):
                    tex_out[slot] = dst_rel
                    attributions.append((dst_rel, os.path.relpath(src, tb)))
                else:
                    missing_textures.append(f"{name}: {slot} <- {os.path.relpath(src, tb)}")
            bt = guid_map.get(ref_guid(f, "m_ButtonTexture") or "")
            if bt and to_png(bt, os.path.join(OUT_TEX, f"{folder}/icon.png")):
                tex_out["Icon"] = f"{folder}/icon.png"
                attributions.append((f"{folder}/icon.png", os.path.relpath(bt, tb)))
            elif ref_guid(f, "m_ButtonTexture"):
                missing_textures.append(f"{name}: Icon <- {bt}")
        else:
            tex_out = {k: f"{folder}/{k}.png" for k in (mat.get("textures") or {})}
        for slot in (mat.get("unresolvedTextures", []) if in_x else []):  # the standard ones are long known
            missing_textures.append(f"{name}: {slot} <- referenced by the material but not in the checkout")
        if in_x and mat and not mat.get("shader"):
            print(f"warning: {name}: material has no shader in the checkout", file=sys.stderr)
        man = manifest.get(guid, {})
        def vec2(k):
            v = f.get(k); return [v.get("x"), v.get("y")] if isinstance(v, dict) else None
        brushes.append({
            "guid": guid,
            "name": name,
            "description": f.get("m_Description") if isinstance(f.get("m_Description"), str) else None,
            "folder": "X" if in_x else rel.split(os.sep)[0],
            "path": rel,
            "experimental": True if in_x else (rel.split(os.sep)[0] not in ("Basic", "Blocks") or not bool(man)),
            "shipping": bool(man),
            "guiOrder": gui_order.get(guid),
            "experimentalGuiOrder": experimental_order.get(guid),
            "hiddenInGui": guid not in gui_order,
            "compatOnly": guid in compat_only,
            "supersedes": asset_guid_to_brush.get(sup) if sup else None,
            "looksIdentical": bool(f.get("m_LooksIdentical")),
            "nondeterministic": bool(f.get("m_Nondeterministic")),
            "geometry": {"class": geom_class, "params": geom_params},
            "material": {
                "shader": mat.get("shader"),
                "shaderFile": os.path.relpath(mat["shaderPath"], tb) if mat.get("shaderPath") else None,
                "keywords": mat.get("keywords", []),
                "textures": tex_out,
                "floats": mat.get("floats", {}),
                "colors": mat.get("colors", {}),
            },
            "blendMode": BLEND.get(f.get("m_BlendMode"), f.get("m_BlendMode")),
            "renderBackfaces": bool(f.get("m_RenderBackfaces")),
            "backIsInvisible": bool(f.get("m_BackIsInvisible")),
            "backfaceHueShift": f.get("m_BackfaceHueShift"),
            "audioReactive": bool(f.get("m_AudioReactive")),
            "brushSizeRange": vec2("m_BrushSizeRange"),
            "pressureSizeRange": vec2("m_PressureSizeRange"),
            "pressureOpacityRange": vec2("m_PressureOpacityRange"),
            "sizeVariance": f.get("m_SizeVariance"),
            "previewPressureSizeMin": f.get("m_PreviewPressureSizeMin"),
            "opacity": f.get("m_Opacity"),
            "colorLuminanceMin": f.get("m_ColorLuminanceMin"),
            "colorSaturationMax": f.get("m_ColorSaturationMax"),
            "particleSpeed": f.get("m_ParticleSpeed"),
            "particleRate": f.get("m_ParticleRate"),
            "particleInitialRotationRange": f.get("m_ParticleInitialRotationRange"),
            "randomizeAlpha": bool(f.get("m_RandomizeAlpha")),
            "sprayRateMultiplier": f.get("m_SprayRateMultiplier"),
            "rotationVariance": f.get("m_RotationVariance"),
            "positionVariance": f.get("m_PositionVariance"),
            "sizeRatio": vec2("m_SizeRatio"),
            "m11Compatibility": bool(f.get("m_M11Compatibility")),
            "solidMinLengthMeters": f.get("m_SolidMinLengthMeters_PS"),
            "tubeStoreRadiusInTexcoord0Z": bool(f.get("m_TubeStoreRadiusInTexcoord0Z")),
            "textureAtlasV": f.get("m_TextureAtlasV"),
            "tileRate": f.get("m_TileRate"),
            "useBloomSwatchOnColorPicker": bool(f.get("m_UseBloomSwatchOnColorPicker")),
            "emissiveFactor": f.get("m_EmissiveFactor"),
            "boundsPadding": f.get("m_BoundsPadding"),
            "supportsSimplification": bool(f.get("m_SupportsSimplification")),
            "headMinPoints": f.get("m_HeadMinPoints"), "headPointStep": f.get("m_HeadPointStep"),
            "tailMinPoints": f.get("m_TailMinPoints"), "tailPointStep": f.get("m_TailPointStep"),
            "middlePointStep": f.get("m_MiddlePointStep"),
            "export": {k: man.get(k) for k in ("blendMode", "enableCull", "floatParams", "vectorParams", "colorParams", "shaderVersion")} if man else None,
        })

    os.makedirs(os.path.dirname(OUT_CATALOG), exist_ok=True)
    with open(OUT_CATALOG, "w") as fh:
        json.dump({"source": "googlevr/tilt-brush@" + git_rev(tb), "brushes": brushes}, fh, indent=1, sort_keys=False)
        fh.write("\n")

    envs = import_environments(tb, guid_map)
    with open(OUT_ENVS, "w") as fh:
        json.dump({"source": "googlevr/tilt-brush@" + git_rev(tb), "environments": envs}, fh, indent=1)
        fh.write("\n")

    if copy_tex:
        with open(OUT_ATTR, "w") as fh:
            fh.write("# Third-party assets\n\nCopied from Tilt Brush (https://github.com/googlevr/tilt-brush), "
                     "Copyright 2020 Google LLC, Apache License 2.0, by `Tools/import_upstream.py`.\n\n"
                     "| Plume path (Resources/Brushes/...) | Upstream path |\n|---|---|\n")
            for dst, src in sorted(attributions):
                fh.write(f"| `{dst}` | `{src}` |\n")
    print(f"brushes: {len(brushes)} (shipping {sum(b['shipping'] for b in brushes)}), environments: {len(envs)}")
    print(f"picker: {len(gui_list)} manifest brushes (guiOrder 0..{len(gui_list) - 1}), "
          f"{len(compat_only)} compat-only, {sum(b['hiddenInGui'] for b in brushes)} hidden of {len(brushes)} descriptors")
    unlisted = [b["name"] for b in brushes if b["folder"] == "X" and b["experimentalGuiOrder"] is None]
    print(f"experimental: {len(x_descriptors)} X descriptors; Manifest_Experimental lists {len(experimental_order)} unique brushes "
          f"(experimentalGuiOrder 0..{len(experimental_order) - 1}, {len(x_descriptors) - len(unlisted)} of them X); "
          f"{len(unlisted)} X descriptors are in no manifest: {', '.join(unlisted)}")
    for m in missing_textures:
        print(f"warning: texture not imported: {m}", file=sys.stderr)
    classes = {}
    for b in brushes:
        classes.setdefault(b["geometry"]["class"], []).append(b["name"])
    for c, names in sorted(classes.items(), key=lambda x: -len(x[1])):
        print(f"  {c}: {len(names)}")

def import_environments(tb, guid_map):
    """Parse Environment ScriptableObjects (Assets/Scripts/Environment.cs)."""
    env_script = next((g for g, p in guid_map.items() if p.endswith("Scripts/Environment.cs")), None)
    out = []
    base = os.path.join(tb, "Assets/Resources")
    for d, _, files in os.walk(base):
        for fn in files:
            if not fn.endswith(".asset"): continue
            p = os.path.join(d, fn)
            docs = parse_mono_sections(p)
            if not docs: continue
            f = top_fields(docs[0][1])
            if ref_guid(f, "m_Script") != env_script: continue
            lines = docs[0][1]
            text = "\n".join(lines)
            guid = re.search(r"m_storage: ([0-9a-f-]{36})", text)
            rs, lights, cur, mode = {}, [], None, None
            for line in lines:
                if line.startswith("  m_RenderSettings:"): mode = "rs"; continue
                if line.startswith("  m_Lights:"): mode = "lights"; continue
                if line.startswith("  m_") and not line.startswith("   "):
                    mode = None
                if mode == "rs":
                    m = re.match(r"\s{4}(m_\w+): (.+)$", line)
                    if m: rs[m.group(1)[2:]] = parse_inline(m.group(2))
                elif mode == "lights":
                    m = re.match(r"\s{2}- (m_\w+): (.+)$", line)
                    if m:
                        cur = {}
                        lights.append(cur)
                        cur[m.group(1)[2:]] = parse_inline(m.group(2))
                        continue
                    m = re.match(r"\s{4}(m_\w+): (.+)$", line)
                    if m and cur is not None: cur[m.group(1)[2:]] = parse_inline(m.group(2))
            def color(c):
                return [c.get("r"), c.get("g"), c.get("b"), c.get("a")] if isinstance(c, dict) else None
            def quat(q):
                return [q.get("x"), q.get("y"), q.get("z"), q.get("w")] if isinstance(q, dict) else None
            refl = re.search(r"m_ReflectionCubemap: \{fileID: \d+, guid: ([0-9a-f]{32})", text.replace("\n      ", " "))
            sky = re.search(r"m_SkyboxCubemap: \{fileID: \d+, guid: ([0-9a-f]{32})", text.replace("\n      ", " "))
            out.append({
                "name": f.get("m_Name"),
                "guid": guid.group(1) if guid else None,
                "description": f.get("m_Description") if isinstance(f.get("m_Description"), str) else None,
                "fog": {"enabled": bool(rs.get("FogEnabled")), "color": color(rs.get("FogColor")),
                        "density": rs.get("FogDensity")},
                "clearColor": color(rs.get("ClearColor")),
                "ambientColor": color(rs.get("AmbientColor")),
                "skybox": {"exposure": rs.get("SkyboxExposure"), "tint": color(rs.get("SkyboxTint")),
                           "cubemap": os.path.relpath(guid_map[sky.group(1)], tb) if sky and sky.group(1) in guid_map else None,
                           "colorA": color(f.get("m_SkyboxColorA")), "colorB": color(f.get("m_SkyboxColorB"))},
                "environmentPrefab": rs.get("EnvironmentPrefab"),
                "reflection": {"intensity": rs.get("ReflectionIntensity"),
                               "cubemap": os.path.relpath(guid_map[refl.group(1)], tb) if refl and refl.group(1) in guid_map else None},
                "lights": [{"color": color(l.get("Color")), "intensity": l.get("Intensity"),
                            "rotation": quat(l.get("Rotation")), "type": l.get("Type"),
                            "shadows": bool(l.get("ShadowsEnabled"))} for l in lights],
                "teleportBoundsHalfWidth": f.get("m_TeleportBoundsHalfWidth"),
                "path": os.path.relpath(p, tb),
            })
    return sorted(out, key=lambda e: e["name"] or "")

def git_rev(tb):
    try:
        return subprocess.run(["git", "-C", tb, "rev-parse", "--short", "HEAD"], capture_output=True, text=True).stdout.strip()
    except Exception:
        return "unknown"

if __name__ == "__main__":
    main()
