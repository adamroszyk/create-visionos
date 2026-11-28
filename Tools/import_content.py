#!/usr/bin/env python3 -I
"""Imports Tilt Brush environment content into Plume (`make import-upstream` runs this next to
Tools/import_upstream.py).

For each environment prefab (Assets/Resources/EnvironmentPrefabs/<Name>.prefab) it:
  * walks the prefab's GameObjects and bakes every active mesh renderer into TB room space (Unity
    left-handed, 1 unit = 1 decimetre) using the prefab transforms and the FBX import scale rules;
  * reads each Unity material (.mat) into a small description Plume's `Environment.metal` understands;
  * reads ParticleSystem components (the dust motes) into a parameter record;
  * writes `Resources/Environments/<Name>/<name>.plumemesh` and converts the textures it needs to
    `Resources/Environments/Textures/` (downscaled; macOS `sips`).

File format (`.plumemesh`, little endian): see Packages/PlumeRender/.../Environment/PlumeMesh.swift.

    "PLMS" | u32 version=1 | u32 jsonLength | u32 vertexCount | u32 indexCount | u32 0
    json (UTF-8, space padded to a multiple of 16)
    vertexCount * 44 bytes: f32 position[3], f32 normal[3], f32 uv0[2], f32 uv1[2], u8 color[4]
    indexCount * u32

Coordinate conventions (kept from Unity so the renderer matches the C# reference):
  * positions and normals are in TB room space: Unity left-handed, +Y up, 1 unit = 10 cm;
  * triangles keep Unity's winding (front faces are clockwise seen from the front);
  * uv0 / uv1 have Unity's origin (bottom left): the shader flips v for Metal.

Only environments that parse cleanly are written; anything unsupported is reported and skipped.
Usage: python3 -I Tools/import_content.py [path to the Tilt Brush checkout (default ../TiltBrush)]
"""

import glob
import json
import math
import os
import re
import struct
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import fbx_reader  # noqa: E402

REPO = os.path.dirname(HERE)
OUT = os.path.join(REPO, "Resources", "Environments")
MAX_TEXTURE = 1024
# Sky panoramas (lat-long, what Unity turns into skybox cubemaps): longest side in pixels. The Milky Way
# (12000 x 6000 upstream) is the only big one; the renderer samples them directly, without mips.
SKY_MAX = 2048
SKY_MAX_BY_NAME = {"milkyway": 4096}
PRESETS_JSON = os.path.join(REPO, "Packages", "PlumeCore", "Sources", "BrushKit", "Resources", "environments.json")

# Meshes that stay when the environment is shown over passthrough (the "props": things you would
# want standing in your own room). Everything else is the stage and backdrop of the full environment.
# Prefabs that must never ship: "Intro" carries the Tilt Brush and "by Google" logo quads
# (docs/legal-and-licensing.md) and no preset references it anyway.
NEVER_IMPORT = {"Intro"}

# Environments whose content Plume cannot draw correctly yet. They stay selectable (sky, fog and lights) but
# ship no meshes, so nothing renders wrongly:
#   AmbientGrid*  needs the scale-driven additive AmbientGrid shader (and 9.5 MB of mesh each)
UNSUPPORTED = {
    "AmbientGrid": "needs the AmbientGrid shader",
    "AmbientGrid_Blue": "needs the AmbientGrid shader",
}

# Prefab objects left out: visible only from below the ground, or placed by a script at run time.
SKIP_RENDERERS = {
    "Geo_GroundBackfaces": "only seen from below the ground",
    "Flare": "sun flare quad, placed by VRFlare.cs at run time",
    "Flare (1)": "sun flare quad, placed by VRFlare.cs at run time",
    "Flare (2)": "sun flare quad, placed by VRFlare.cs at run time",
}

# World-space nudges (decimetres) applied to one prefab object, with the reason.
#   DressForm: the FBX authors Geo_Form seated on the stand's pole (y 80.9 raw units, the neck cap on top);
#   the upstream prefab raises it to y 114.1, which leaves the torso floating 33 cm above the pole. Plume
#   seats it: (80.909 - 114.146) x 0.105 (the prefab's y scale) = -3.49 dm.
NODE_ADJUST = {
    ("DressForm", "Geo_Form"): (0.0, -3.49, 0.0),
}

# Textures kept larger or as JPEG: name -> longest side. Everything else is at most MAX_TEXTURE px.
TEXTURE_MAX = {"MoonColor.jpg": 2048}
PHOTOGRAPHIC = {"MoonColor", "stockman_woman_b"}

PROP_NODES = {
    "DressForm": {"Geo_Form", "Geo_Metal"},
    "Pedestal": {"Pedestal"},
    "Snowman": {"Geo_Snowman"},
    "Space": {"Moon"},
}


# --------------------------------------------------------------------------------------- Unity data

class Project:
    def __init__(self, root):
        self.assets = os.path.join(root, "Assets")
        if not os.path.isdir(self.assets):
            raise SystemExit("not a Tilt Brush checkout: %s" % root)
        self.guid_path = {}
        for p in glob.glob(os.path.join(self.assets, "**", "*.meta"), recursive=True):
            try:
                with open(p, "r", errors="ignore") as f:
                    head = f.read(400)
            except OSError:
                continue
            m = re.search(r"^guid: ([0-9a-f]{32})", head, re.M)
            if m:
                self.guid_path[m.group(1)] = p[:-5]
        self._recycle = {}

    def path(self, guid):
        return self.guid_path.get(guid)

    def recycle_names(self, asset_path):
        """fileID -> sub-asset name from a model's .meta (fileIDToRecycleName)."""
        if asset_path in self._recycle:
            return self._recycle[asset_path]
        out = {}
        with open(asset_path + ".meta", "r", errors="ignore") as f:
            txt = f.read()
        m = re.search(r"fileIDToRecycleName:\n((?:    \d+: .*\n)+)", txt)
        if m:
            for line in m.group(1).splitlines():
                k, v = line.strip().split(": ", 1)
                out[int(k)] = v
        self._recycle[asset_path] = out
        return out

    def fbx_scale(self, fbx_path, scene):
        """Unity units per raw FBX unit: globalScale * (file unit scale in metres when 'Convert Units')."""
        with open(fbx_path + ".meta", "r", errors="ignore") as f:
            txt = f.read()
        gs = float(re.search(r"globalScale: ([-\d.eE+]+)", txt).group(1))
        use = int(re.search(r"useFileScale: (\d)", txt).group(1))
        return gs * (scene.unit_scale * 0.01 if use else 1.0)


def yaml_docs(path):
    with open(path, "r", errors="ignore") as f:
        txt = f.read()
    parts = re.split(r"^--- !u!(\d+) &(\d+)", txt, flags=re.M)
    return {int(parts[i + 1]): (int(parts[i]), parts[i + 2]) for i in range(1, len(parts), 3)}


def field(body, name):
    m = re.search(r"^\s*" + name + r":[ \t]*(.*)$", body, re.M)
    return m.group(1).strip() if m else None


def vec(s):
    return [float(x) for x in re.findall(r"[-+]?\d*\.?\d+(?:[eE][-+]?\d+)?", s)]


def vec_field(body, name):
    s = field(body, name)
    return vec(s) if s else None


def parse_material(project, guid):
    """A Unity .mat as plain data (None when it cannot be found)."""
    path = project.path(guid)
    if not path or not path.endswith(".mat"):
        return None
    body = open(path, "r", errors="ignore").read()
    shader_guid = re.search(r"m_Shader: \{fileID: \d+, guid: ([0-9a-f]+)", body)
    shader = os.path.basename(project.path(shader_guid.group(1)) or "") if shader_guid else ""
    kw = (field(body, "m_ShaderKeywords") or "").split()
    tex = {}
    for name, g, sx, sy, ox, oy in re.findall(
            r"- (_\w+):\n\s+m_Texture: \{fileID: \d+, guid: ([0-9a-f]+)[^}]*\}\n\s+m_Scale: \{x: ([-\d.]+), y: ([-\d.]+)\}\n\s+m_Offset: \{x: ([-\d.]+), y: ([-\d.]+)\}", body):
        tex[name] = (g, [float(sx), float(sy), float(ox), float(oy)])
    floats = {n: float(v) for n, v in re.findall(r"- (_\w+): ([-\d.eE+]+)\n", body)}
    colors = {}
    for n, r, g, b, a in re.findall(r"- (_\w+): \{r: ([-\d.eE+]+), g: ([-\d.eE+]+), b: ([-\d.eE+]+), a: ([-\d.eE+]+)\}", body):
        colors[n] = [float(r), float(g), float(b), float(a)]
    return {"name": os.path.basename(path)[:-4], "shader": shader, "keywords": kw, "tex": tex,
            "floats": floats, "colors": colors}


# ----------------------------------------------------------------------------------------- Math

def quat_matrix(q):
    x, y, z, w = q
    return [
        [1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
        [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
        [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)],
    ]


def mat_mul(a, b):
    return [[sum(a[i][k] * b[k][j] for k in range(4)) for j in range(4)] for i in range(4)]


def trs(pos, rot, scale):
    r = quat_matrix(rot)
    return [[r[0][0] * scale[0], r[0][1] * scale[1], r[0][2] * scale[2], pos[0]],
            [r[1][0] * scale[0], r[1][1] * scale[1], r[1][2] * scale[2], pos[1]],
            [r[2][0] * scale[0], r[2][1] * scale[1], r[2][2] * scale[2], pos[2]],
            [0, 0, 0, 1]]


def inverse_transpose3(m):
    a = [[m[i][j] for j in range(3)] for i in range(3)]
    det = (a[0][0] * (a[1][1] * a[2][2] - a[1][2] * a[2][1])
           - a[0][1] * (a[1][0] * a[2][2] - a[1][2] * a[2][0])
           + a[0][2] * (a[1][0] * a[2][1] - a[1][1] * a[2][0]))
    if abs(det) < 1e-20:
        return [[1, 0, 0], [0, 1, 0], [0, 0, 1]]
    inv = [[0] * 3 for _ in range(3)]
    inv[0][0] = (a[1][1] * a[2][2] - a[1][2] * a[2][1]) / det
    inv[0][1] = (a[0][2] * a[2][1] - a[0][1] * a[2][2]) / det
    inv[0][2] = (a[0][1] * a[1][2] - a[0][2] * a[1][1]) / det
    inv[1][0] = (a[1][2] * a[2][0] - a[1][0] * a[2][2]) / det
    inv[1][1] = (a[0][0] * a[2][2] - a[0][2] * a[2][0]) / det
    inv[1][2] = (a[0][2] * a[1][0] - a[0][0] * a[1][2]) / det
    inv[2][0] = (a[1][0] * a[2][1] - a[1][1] * a[2][0]) / det
    inv[2][1] = (a[0][1] * a[2][0] - a[0][0] * a[2][1]) / det
    inv[2][2] = (a[0][0] * a[1][1] - a[0][1] * a[1][0]) / det
    return [[inv[j][i] for j in range(3)] for i in range(3)]  # transpose of the inverse


def xform_point(m, p):
    return (m[0][0] * p[0] + m[0][1] * p[1] + m[0][2] * p[2] + m[0][3],
            m[1][0] * p[0] + m[1][1] * p[1] + m[1][2] * p[2] + m[1][3],
            m[2][0] * p[0] + m[2][1] * p[1] + m[2][2] * p[2] + m[2][3])


def xform_normal(n3, v):
    r = (n3[0][0] * v[0] + n3[0][1] * v[1] + n3[0][2] * v[2],
         n3[1][0] * v[0] + n3[1][1] * v[1] + n3[1][2] * v[2],
         n3[2][0] * v[0] + n3[2][1] * v[1] + n3[2][2] * v[2])
    l = math.sqrt(r[0] ** 2 + r[1] ** 2 + r[2] ** 2) or 1.0
    return (r[0] / l, r[1] / l, r[2] / l)


# --------------------------------------------------------------------------------------- Prefab

class Renderer:
    def __init__(self, name, world, mesh_guid, mesh_file_id, material_guid, lod):
        self.name = name
        self.world = world
        self.mesh_guid = mesh_guid
        self.mesh_file_id = mesh_file_id
        self.material_guid = material_guid
        self.lod = lod


BUILTIN_GUID = "0000000000000000e000000000000000"


def read_prefab(project, path):
    """(renderers, particle systems) of a prefab, with world matrices in TB room space."""
    docs = yaml_docs(path)
    game_objects = {i: b for i, (t, b) in docs.items() if t == 1}
    transforms = {}
    by_go = {}
    for i, (t, b) in docs.items():
        if t == 4:
            go = int(re.search(r"m_GameObject: \{fileID: (\d+)\}", b).group(1))
            transforms[i] = {
                "go": go,
                "pos": vec_field(b, "m_LocalPosition"), "rot": vec_field(b, "m_LocalRotation"),
                "scale": vec_field(b, "m_LocalScale"),
                "parent": int(re.search(r"m_Father: \{fileID: (\d+)\}", b).group(1)),
            }
            by_go[go] = i
    if any(t == 1001 for t, _ in docs.values()):
        raise ValueError("nested prefab instances are not supported")

    def world(tid):
        t = transforms[tid]
        local = trs(t["pos"], t["rot"], t["scale"])
        return local if t["parent"] == 0 else mat_mul(world(t["parent"]), local)

    def active(go):
        tid = by_go[go]
        while True:
            if field(game_objects[transforms[tid]["go"]], "m_IsActive") == "0":
                return False
            tid = transforms[tid]["parent"]
            if tid == 0:
                return True

    def comps(go):
        return [int(c) for c in re.findall(r"component: \{fileID: (\d+)\}", game_objects[go])]

    renderers, particles = [], []
    for go, body in game_objects.items():
        if not active(go):
            continue
        name = field(body, "m_Name")
        lod = "any"
        mesh = renderer = ps = None
        for c in comps(go):
            if c not in docs:
                continue
            t, b = docs[c]
            if t == 33:
                m = re.search(r"m_Mesh: \{fileID: (-?\d+), guid: ([0-9a-f]+)", b)
                if m:
                    mesh = (m.group(2), int(m.group(1)))
            elif t == 23:
                renderer = b
            elif t == 198:
                ps = b
            elif t == 114 and "m_LowLod" in b:
                if field(b, "m_LowLod") == "1":
                    lod = "low"
                elif field(b, "m_HighLod") == "1":
                    lod = "high"
        w = world(by_go[go])
        if mesh and renderer and field(renderer, "m_Enabled") != "0":
            mats = re.findall(r"- \{fileID: \d+, guid: ([0-9a-f]+)", renderer)
            renderers.append(Renderer(name, w, mesh[0], mesh[1], mats[0] if mats else None, lod))
        if ps is not None:
            particles.append(parse_particles(project, name, w, ps, docs, comps(go), lod))
    return renderers, particles


def parse_curve(body, module):
    """Keyframes [[time, value], ...] of a module's maxCurve (the first animation curve in the module)."""
    m = re.search(module + r":\s*\n\s+enabled: \d.*?maxCurve:\s*\n\s+serializedVersion: 2\s*\n\s+m_Curve:\s*\n", body, re.S)
    if not m:
        return None
    keys, cur = [], None
    for line in body[m.end():].splitlines():
        s = line.strip()
        if s.startswith("- serializedVersion"):
            cur = {}
            keys.append(cur)
        elif cur is not None and re.match(r"(time|value|inSlope|outSlope|tangentMode|weightedMode|inWeight|outWeight):", s):
            k, v = s.split(":", 1)
            cur[k] = v.strip()
        else:
            break
    return [[float(k["time"]), float(k["value"])] for k in keys if "time" in k and "value" in k]


def module_text(body, name):
    m = re.search(name + r":(.*?)(?=^\s{2}\w+Module:|\Z)", body, re.M | re.S)
    return m.group(1) if m else ""


def module_enabled(body, name):
    return "enabled: 1" in module_text(body, name)[:80]


def min_max(text, key):
    """(state, scalar, minScalar) of a Unity MinMaxCurve field; state 0 constant, 3 random between two constants."""
    m = re.search(r"^\s*" + key + r":\n\s+serializedVersion: 2\n\s+minMaxState: (\d)\n\s+scalar: ([-\d.eE+]+)\n\s+minScalar: ([-\d.eE+]+)", text, re.M)
    return (int(m.group(1)), float(m.group(2)), float(m.group(3))) if m else None


def curve_range(mm, default):
    if mm is None:
        return (default, default)
    state, scalar, lo = mm
    return (min(scalar, lo), max(scalar, lo)) if state == 3 else (scalar, scalar)


def parse_particles(project, name, world, body, docs, comp_ids, lod):
    start_color = re.search(r"startColor:\s+serializedVersion: 2\s+minMaxState: (\d)\s+minColor: (\{[^}]*\})\s+maxColor: (\{[^}]*\})", body)
    color_state = int(start_color.group(1)) if start_color else 0
    color_min = vec(start_color.group(2)) if start_color else [1, 1, 1, 1]
    color_max = vec(start_color.group(3)) if start_color else [1, 1, 1, 1]
    shape = module_text(body, "ShapeModule")
    shape_scale = re.search(r"m_Scale: \{x: ([-\d.eE+]+), y: ([-\d.eE+]+), z: ([-\d.eE+]+)\}", shape)
    shape_type = re.search(r"type: (\d+)", shape)
    radius = re.search(r"\n\s+radius:\n\s+value: ([-\d.eE+]+)", shape) or re.search(r"\n\s+radius: ([-\d.eE+]+)", shape)
    thickness = re.search(r"radiusThickness: ([-\d.eE+]+)", shape)
    emission = re.search(r"rateOverTime:\n\s+serializedVersion: 2\n\s+minMaxState: \d\n\s+scalar: ([-\d.eE+]+)", module_text(body, "EmissionModule"))
    size_on = module_enabled(body, "SizeModule")
    clamp = module_text(body, "ClampVelocityModule") if module_enabled(body, "ClampVelocityModule") else ""
    dampen = re.search(r"dampen: ([-\d.eE+]+)", clamp)
    force = module_text(body, "ForceModule") if module_enabled(body, "ForceModule") else ""
    force_x = min_max(force, "x")
    rotation = module_text(body, "RotationModule") if module_enabled(body, "RotationModule") else ""
    spin = re.search(r"curve:\s+minMaxState: (\d)\s+scalar: ([-\d.eE+]+)\s+minScalar: ([-\d.eE+]+)", rotation)
    material = None
    for c in comp_ids:
        if c in docs and docs[c][0] == 199:
            m = re.search(r"- \{fileID: \d+, guid: ([0-9a-f]+)", docs[c][1])
            material = parse_material(project, m.group(1)) if m else None
    gravity = min_max(body, "gravityModifier")
    start_rot = min_max(body, "startRotation")
    return {
        "name": name,
        "world": world,
        "lod": lod,
        "lifetime": (min_max(body, "startLifetime") or (0, 5.0, 5.0))[1],
        "speed": (min_max(body, "startSpeed") or (0, 0.0, 0.0))[1],
        "sizeRange": curve_range(min_max(body, "startSize"), 1.0),
        "colorState": color_state,
        "colorMin": color_min,
        "colorMax": color_max,
        "maxParticles": int(field(body, "maxNumParticles") or 1000),
        "rate": float(emission.group(1)) if emission else 10.0,
        "prewarm": field(body, "prewarm") == "1",
        "shapeType": int(shape_type.group(1)) if shape_type else 5,
        "shapeScale": [float(shape_scale.group(i)) for i in (1, 2, 3)] if shape_scale else [1, 1, 1],
        "radius": float(radius.group(1)) if radius else 1.0,
        "radiusThickness": float(thickness.group(1)) if thickness else 1.0,
        "gravity": (gravity[1] if gravity else 0.0),
        "dampen": float(dampen.group(1)) if dampen else None,
        "forceScalar": force_x[1] if force_x else 0.0,
        "startRoll": max(abs(v) for v in curve_range(start_rot, 0.0)),
        "spin": max(abs(float(spin.group(2))), abs(float(spin.group(3)))) if spin else 0.0,
        "sizeCurve": parse_curve(body, "SizeModule") if size_on else None,
        "material": material,
    }


# ------------------------------------------------------------------------------------ Baking

class Bake:
    def __init__(self, project, env_name):
        self.project = project
        self.env_name = env_name
        self.verts = []        # tuples: 3f pos, 3f normal, 2f uv0, 2f uv1, 4B color
        self.lookup = {}
        self.indices = []
        self.submeshes = []
        self.textures = {}     # asset path -> output name
        self.fbx_cache = {}

    def texture(self, guid):
        src = self.project.path(guid)
        if not src or not os.path.isfile(src):
            return None
        base = os.path.splitext(os.path.basename(src))[0]
        ext = os.path.splitext(src)[1].lower()
        photographic = ext in (".jpg", ".jpeg") or base in PHOTOGRAPHIC
        out_name = re.sub(r"_PNG$", "", base) + (".jpg" if photographic else ".png")
        self.textures[src] = out_name
        return "Textures/" + out_name

    def scene(self, fbx_path):
        if fbx_path not in self.fbx_cache:
            self.fbx_cache[fbx_path] = fbx_reader.Scene(fbx_path)
        return self.fbx_cache[fbx_path]

    def add_renderer(self, r, props):
        if r.name in SKIP_RENDERERS:
            return SKIP_RENDERERS[r.name]
        delta = NODE_ADJUST.get((self.env_name, r.name))
        if delta:
            r.world = [row[:] for row in r.world]
            for i in range(3):
                r.world[i][3] += delta[i]
        if r.mesh_guid == BUILTIN_GUID:
            return self.add_builtin(r, props)
        mesh_path = self.project.path(r.mesh_guid)
        if not mesh_path or not mesh_path.lower().endswith(".fbx"):
            return "built-in or non-FBX mesh"
        names = self.project.recycle_names(mesh_path)
        mesh_name = names.get(r.mesh_file_id)
        if mesh_name is None:
            return "mesh sub-asset %d not found" % r.mesh_file_id
        try:
            scene = self.scene(mesh_path)
        except ValueError as e:
            return str(e)
        geom = scene.meshes().get(mesh_name)
        if geom is None:
            return "model %s not in %s" % (mesh_name, os.path.basename(mesh_path))
        if scene.up_axis != 1:
            return "FBX up axis %s is not supported" % scene.up_axis
        mat = parse_material(self.project, r.material_guid) if r.material_guid else None
        scale = self.project.fbx_scale(mesh_path, scene)
        data = fbx_reader.read_mesh(geom)
        n3 = inverse_transpose3(r.world)
        first = len(self.indices)
        count = len(data["positions"])
        for tri in range(0, count, 3):
            corner_ids = []
            for k in (0, 2, 1):   # x is mirrored by the Unity importer: reverse the winding
                i = tri + k
                p = data["positions"][i]
                p = (-p[0] * scale, p[1] * scale, p[2] * scale)
                nrm = data["normals"][i] if data["normals"] else (0.0, 1.0, 0.0)
                nrm = (-nrm[0], nrm[1], nrm[2])
                uv0 = data["uv0"][i] if data["uv0"] else (0.0, 0.0)
                uv1 = data["uv1"][i] if data["uv1"] else uv0
                col = data["colors"][i] if data["colors"] else (1.0, 1.0, 1.0, 1.0)
                wp = xform_point(r.world, p)
                wn = xform_normal(n3, nrm)
                key = (round(wp[0], 4), round(wp[1], 4), round(wp[2], 4), round(wn[0], 3), round(wn[1], 3),
                       round(wn[2], 3), round(uv0[0], 5), round(uv0[1], 5), round(uv1[0], 5), round(uv1[1], 5),
                       tuple(int(round(max(0, min(1, c)) * 255)) for c in col))
                vid = self.lookup.get(key)
                if vid is None:
                    vid = len(self.verts)
                    self.lookup[key] = vid
                    self.verts.append((wp, wn, (uv0[0], uv0[1]), (uv1[0], uv1[1]), key[10]))
                corner_ids.append(vid)
            self.indices.extend(corner_ids)
        self.submeshes.append({
            "name": r.name, "mesh": mesh_name, "firstIndex": first, "indexCount": len(self.indices) - first,
            "scope": "prop" if r.name in props else "stage", "lod": r.lod,
            "material": self.material_record(mat, data["uv1"] is not None),
        })
        return None

    def add_builtin(self, r, props):
        """Unity's built-in meshes: the sphere (fileID 10207, diameter 1), placed by the prefab transform."""
        if r.mesh_file_id != 10207:
            return "built-in mesh %d is not supported" % r.mesh_file_id
        mat = parse_material(self.project, r.material_guid) if r.material_guid else None
        lon, lat = 64, 32
        n3 = inverse_transpose3(r.world)
        first = len(self.indices)
        grid = []
        for i in range(lat + 1):
            theta = math.pi * i / lat
            row = []
            for j in range(lon + 1):
                phi = 2 * math.pi * j / lon
                nrm = (math.sin(theta) * math.cos(phi), math.cos(theta), math.sin(theta) * math.sin(phi))
                uv = (j / lon, 1.0 - i / lat)
                wp = xform_point(r.world, (nrm[0] * 0.5, nrm[1] * 0.5, nrm[2] * 0.5))
                wn = xform_normal(n3, nrm)
                key = (round(wp[0], 4), round(wp[1], 4), round(wp[2], 4), round(wn[0], 3), round(wn[1], 3),
                       round(wn[2], 3), round(uv[0], 5), round(uv[1], 5), round(uv[0], 5), round(uv[1], 5), (255, 255, 255, 255))
                vid = self.lookup.get(key)
                if vid is None:
                    vid = len(self.verts)
                    self.lookup[key] = vid
                    self.verts.append((wp, wn, uv, uv, (255, 255, 255, 255)))
                row.append(vid)
            grid.append(row)
        for i in range(lat):
            for j in range(lon):
                a, b, c, d = grid[i][j], grid[i + 1][j], grid[i + 1][j + 1], grid[i][j + 1]
                # Same convention as the FBX meshes: cross(p1 - p0, p2 - p0) points out of the surface.
                self.indices.extend((a, d, b, b, d, c))
        self.submeshes.append({
            "name": r.name, "mesh": "builtin-sphere", "firstIndex": first, "indexCount": len(self.indices) - first,
            "scope": "prop" if r.name in props else "stage", "lod": r.lod,
            "material": self.material_record(mat, True),
        })
        return None

    def material_record(self, mat, has_uv1):
        if mat is None:
            return {"kind": "diffuse", "color": [0.5, 0.5, 0.5, 1]}
        shader = mat["shader"]
        c = mat["colors"].get("_Color", [1, 1, 1, 1])
        rec = {"name": mat["name"], "shader": shader, "color": c, "kind": "diffuse"}
        main = mat["tex"].get("_MainTex")
        if main:
            t = self.texture(main[0])
            if t:
                rec["baseColorTex"] = t
                rec["uvAdjust"] = main[1]
        detail = mat["tex"].get("_DetailAlbedoMap")
        if detail and "_DETAIL_MULX2" in mat["keywords"]:
            t = self.texture(detail[0])
            if t:
                rec["lightMapTex"] = t
                rec["kind"] = "diffuseLightmap" if has_uv1 else "diffuse"
        if shader.startswith("TextureNoFog") or mat["name"].startswith("EnvironmentBlack"):
            rec["kind"] = "black"
        if shader.startswith("SEEmissive"):
            # Sonic Ether emissive: drawn unlit in its emission colour (the sun).
            rec["kind"] = "emissive"
            rec["color"] = mat["colors"].get("_EmissionColor", c)
        rec["specColor"] = mat["colors"].get("_SpecColor", [0, 0, 0, 1])
        rec["gloss"] = mat["floats"].get("_Glossiness", 0.0)
        return rec

    def prop_shadow(self):
        """A soft contact shadow for props that stand on the floor (drawn over passthrough, where there is no
        baked light): centre on the footprint, radius from the widest part. None for floating props (the moon)."""
        ids = set()
        for sm in self.submeshes:
            if sm["scope"] == "prop":
                ids.update(self.indices[sm["firstIndex"]:sm["firstIndex"] + sm["indexCount"]])
        if not ids:
            return None
        pts = [self.verts[i][0] for i in ids]
        low = min(p[1] for p in pts)
        if low > 5.0:
            return None
        foot = [p for p in pts if p[1] < low + 2.0]
        cx = sum(p[0] for p in foot) / len(foot)
        cz = sum(p[2] for p in foot) / len(foot)
        half = max(max(abs(p[0] - cx), abs(p[2] - cz)) for p in pts)
        return {"center": [cx, cz], "radius": max(3.0, 1.9 * half), "opacity": 0.5}

    def write(self, out_dir, lights_json):
        os.makedirs(out_dir, exist_ok=True)
        xs = [v[0][0] for v in self.verts] or [0.0]   # particle-only environments have no vertices
        ys = [v[0][1] for v in self.verts] or [0.0]
        zs = [v[0][2] for v in self.verts] or [0.0]
        meta = {
            "name": self.env_name, "version": 1, "units": "TB room, decimetres, Unity left-handed",
            "bounds": {"min": [min(xs), min(ys), min(zs)], "max": [max(xs), max(ys), max(zs)]},
            "submeshes": self.submeshes,
        }
        meta.update(lights_json)
        shadow = self.prop_shadow()
        if shadow:
            meta["shadow"] = shadow
        blob = json.dumps(meta, separators=(",", ":")).encode()
        blob += b" " * (-len(blob) % 16)
        vdata = bytearray()
        for p, n, a, b, c in self.verts:
            vdata += struct.pack("<3f3f2f2f4B", p[0], p[1], p[2], n[0], n[1], n[2], a[0], a[1], b[0], b[1], *c)
        idata = struct.pack("<%dI" % len(self.indices), *self.indices)
        path = os.path.join(out_dir, self.env_name.lower() + ".plumemesh")
        with open(path, "wb") as f:
            f.write(b"PLMS" + struct.pack("<5I", 1, len(blob), len(self.verts), len(self.indices), 0))
            f.write(blob)
            f.write(vdata)
            f.write(idata)
        return path


def convert_textures(textures, out_dir):
    os.makedirs(out_dir, exist_ok=True)
    for src, name in sorted(textures.items()):
        dst = os.path.join(out_dir, name)
        if os.path.isfile(dst) and os.path.getmtime(dst) >= os.path.getmtime(src):
            continue
        fmt = "jpeg" if name.endswith(".jpg") else "png"
        cmd = ["sips", "-Z", str(TEXTURE_MAX.get(name, MAX_TEXTURE)), "-s", "format", fmt]
        if fmt == "jpeg":
            cmd += ["-s", "formatOptions", "88"]
        r = subprocess.run(cmd + [src, "--out", dst], capture_output=True, text=True)
        if r.returncode != 0 or not os.path.isfile(dst):
            print("  texture %s: sips failed (%s)" % (name, r.stderr.strip()[:120]))


def particle_record(p, project, bake):
    """A particle system as the renderer's recipe. The renderer is stateless (no simulation), so the
    motion is closed-form: a fall at terminal speed plus a sway, or a drift along the emission direction."""
    mat = p["material"]
    w = p["world"]
    cols = [math.sqrt(sum(w[i][j] ** 2 for i in range(3))) or 1.0 for j in range(3)]
    rot = [[w[i][j] / cols[j] for j in range(3)] for i in range(3)]
    local = [p["shapeScale"][j] * cols[j] for j in range(3)]
    extents = [sum(abs(rot[i][j]) * local[j] for j in range(3)) for i in range(3)]   # world-axis box of the emitter
    direction = [rot[0][2], rot[1][2], rot[2][2]]                                      # the shape's +Z
    lifetime = p["lifetime"]
    shape = {5: "box", 0: "sphere" if p["radiusThickness"] > 0 else "sphereShell"}.get(p["shapeType"], "box")
    dust = bool(mat and "Dust" in mat["shader"])
    count = min(p["maxParticles"], int(math.ceil(p["rate"] * lifetime)))
    # Unity's Limit Velocity over Lifetime (limit 0, damping d per frame at 90 fps, as Tilt Brush ran) makes
    # gravity a terminal speed g / (90 d); the force module sways the flakes sideways the same way.
    fall = sway = sway_period = 0.0
    if p["gravity"] and p["dampen"]:
        fall = 9.81 * p["gravity"] / (90.0 * p["dampen"])
        if p["forceScalar"]:
            sway_period = 0.66 * lifetime
            sway = p["forceScalar"] / (90.0 * p["dampen"]) * 0.95 * sway_period / (2 * math.pi)
    colors = [p["colorMax"], p["colorMin"]] if p["colorState"] == 2 else [p["colorMax"], p["colorMax"]]
    rec = {
        "name": p["name"], "lod": p["lod"], "kind": "dust" if dust else "additive",
        "position": [w[0][3], w[1][3], w[2][3]],
        "shape": shape, "boxSize": extents, "radius": p["radius"],
        "lifetime": lifetime, "rate": p["rate"], "maxParticles": p["maxParticles"], "count": count,
        "prewarm": p["prewarm"],
        "sizeMin": p["sizeRange"][0], "sizeMax": p["sizeRange"][1], "sizeCurve": p["sizeCurve"],
        "colorA": colors[0], "colorB": colors[1],
        "speed": p["speed"], "direction": direction,
        "fall": fall, "sway": sway, "swayPeriod": sway_period,
        "rollStart": p["startRoll"], "spin": p["spin"],
    }
    if mat:
        main = mat["tex"].get("_MainTex")
        if main:
            rec["texture"] = bake.texture(main[0])
        rec["tint"] = mat["colors"].get("_TintColor", [0.5, 0.5, 0.5, 0.5])
        rec["bokehDistance"] = mat["floats"].get("_BokehDistance", 1.0)
    return rec


def main(argv):
    root = os.path.abspath(argv[1] if len(argv) > 1 else os.path.join(REPO, "..", "TiltBrush"))
    only = set(argv[2:])
    project = Project(root)
    prefab_dir = os.path.join(project.assets, "Resources", "EnvironmentPrefabs")
    textures = {}
    meshes = {}     # environment name -> FBX files its geometry was baked from
    summary = []
    for prefab in sorted(glob.glob(os.path.join(prefab_dir, "*.prefab"))):
        name = os.path.basename(prefab)[:-7]
        if name in NEVER_IMPORT or (only and name not in only):
            continue
        if name in UNSUPPORTED:
            print("%-14s not imported: %s" % (name, UNSUPPORTED[name]))
            continue
        try:
            renderers, particles = read_prefab(project, prefab)
        except (ValueError, KeyError) as e:
            print("%-14s skipped: %s" % (name, e))
            continue
        bake = Bake(project, name)
        skipped = []
        for r in renderers:
            if r.lod == "low":
                continue   # ground caps for a head outside the environment bounds
            why = bake.add_renderer(r, PROP_NODES.get(name, set()))
            if why:
                skipped.append("%s (%s)" % (r.name, why))
        if not bake.submeshes and not particles:
            print("%-14s no content (%s)" % (name, "; ".join(skipped) or "empty prefab"))
            continue
        records = [particle_record(p, project, bake) for p in particles if p["lod"] != "low"]
        out_dir = os.path.join(OUT, name)
        path = bake.write(out_dir, {"particles": records})
        textures.update(bake.textures)
        meshes[name] = sorted(bake.fbx_cache)
        tris = len(bake.indices) // 3
        summary.append((name, tris, len(bake.verts), len(bake.submeshes), len(records), os.path.getsize(path)))
        print("%-14s %6d tris %6d verts %2d meshes %d particle systems %7.1f KB%s" % (
            name, tris, len(bake.verts), len(bake.submeshes), len(records), os.path.getsize(path) / 1024,
            ("  skipped: " + "; ".join(skipped)) if skipped else ""))
    convert_textures(textures, os.path.join(OUT, "Textures"))
    print("textures: %d in %s" % (len(textures), os.path.join(OUT, "Textures")))
    if not only:
        prune(set(n for n, *_ in summary), set(textures.values()))
        icons = import_icons(project)
        skies = import_skies(project)
        write_notice(project, meshes, textures, icons, skies)


def prune(environments, texture_names):
    """Removes output that a full import no longer produces (renamed or newly unsupported content)."""
    for entry in sorted(os.listdir(OUT)):
        path = os.path.join(OUT, entry)
        if entry in ("Textures", "Icons", "Skies"):
            continue
        if os.path.isdir(path) and entry not in environments:
            for f in os.listdir(path):
                os.remove(os.path.join(path, f))
            os.rmdir(path)
            print("removed stale %s" % entry)
    tex_dir = os.path.join(OUT, "Textures")
    for f in sorted(os.listdir(tex_dir)):
        if f not in texture_names:
            os.remove(os.path.join(tex_dir, f))
            print("removed stale texture %s" % f)


def import_icons(project):
    """The environment picker icons (Resources/Environments/<Name>/icon.png upstream), 128 px."""
    src_root = os.path.join(project.assets, "Resources", "Environments")
    out = os.path.join(OUT, "Icons")
    os.makedirs(out, exist_ok=True)
    copied = {}
    for name in sorted(os.listdir(src_root)):
        d = os.path.join(src_root, name)
        if not os.path.isdir(d):
            continue
        src = next((os.path.join(d, c) for c in ("icon.png", name + ".png") if os.path.isfile(os.path.join(d, c))), None)
        if src is None:
            continue
        dst = os.path.join(out, name + ".png")
        r = subprocess.run(["sips", "-Z", "128", "-s", "format", "png", src, "--out", dst], capture_output=True, text=True)
        if r.returncode == 0:
            copied[name] = src
    print("icons: %d in %s" % (len(copied), out))
    return copied


def sky_name(cubemap_path):
    """"Assets/Resources/Cubemaps/milkyway_PNG.png" -> "milkyway" (the file name of Skies/<name>.jpg)."""
    base = os.path.splitext(os.path.basename(cubemap_path))[0]
    return re.sub(r"_PNG$", "", base)


def import_skies(project):
    """Sky panoramas of the selectable presets (those with a cubemap sky) -> Skies/<name>.jpg."""
    root = os.path.dirname(project.assets)
    with open(PRESETS_JSON) as f:
        presets = json.load(f)["environments"]
    selectable = {"Standard", "NightSky", "Space", "DressForm", "Pedestal", "Snowman", "PinkLemonade",
                  "Pistachio", "Illustrative", "Black", "White", "Blue"}
    out = os.path.join(OUT, "Skies")
    os.makedirs(out, exist_ok=True)
    copied = {}
    for p in presets:
        cube = p["skybox"].get("cubemap")
        if p["name"] not in selectable or not cube:
            continue
        name = sky_name(cube)
        src = os.path.join(root, cube)
        if name in copied or not os.path.isfile(src):
            continue
        dst = os.path.join(out, name + ".jpg")
        size = SKY_MAX_BY_NAME.get(name, SKY_MAX)
        if not (os.path.isfile(dst) and os.path.getmtime(dst) >= os.path.getmtime(src)):
            r = subprocess.run(["sips", "-Z", str(size), "-s", "format", "jpeg", "-s", "formatOptions", "90", src, "--out", dst],
                               capture_output=True, text=True)
            if r.returncode != 0:
                print("  sky %s: sips failed (%s)" % (name, r.stderr.strip()[:120]))
                continue
        copied[name] = src
    for f in sorted(os.listdir(out)):
        if os.path.splitext(f)[0] not in copied:
            os.remove(os.path.join(out, f))
    print("skies: %d in %s" % (len(copied), out))
    return copied


def write_notice(project, meshes, textures, icons, skies):
    """Resources/Environments/THIRD_PARTY_ASSETS.md: where every copied file came from (Apache-2.0)."""
    def rel(path):
        return os.path.relpath(path, os.path.dirname(project.assets))
    lines = [
        "# Third-party assets: environments",
        "",
        "Generated by `Tools/import_content.py`. Copied from Tilt Brush (https://github.com/googlevr/tilt-brush),",
        "Copyright 2020 Google LLC, Apache License 2.0. Meshes are baked (prefab transforms applied) into",
        "`<Name>/<name>.plumemesh`; textures are downscaled to at most %d px; icons to 128 px." % MAX_TEXTURE,
        "The upstream `Intro` environment (it carries the Tilt Brush logo) is deliberately not imported.",
        "",
        "## Meshes",
        "",
        "| Plume file | Upstream source (prefab and FBX models) |",
        "|---|---|",
    ]
    for name in sorted(meshes):
        srcs = ["Assets/Resources/EnvironmentPrefabs/%s.prefab" % name] + [rel(f) for f in meshes[name]]
        lines.append("| `%s/%s.plumemesh` | %s |" % (name, name.lower(), ", ".join("`%s`" % x for x in srcs)))
    lines += ["", "## Textures", "", "| Plume file | Upstream path |", "|---|---|"]
    for src, name in sorted(textures.items(), key=lambda kv: kv[1]):
        lines.append("| `Textures/%s` | `%s` |" % (name, rel(src)))
    lines += ["", "## Skies (lat-long panoramas, downscaled, JPEG)", "", "| Plume file | Upstream path |", "|---|---|"]
    for name, src in sorted(skies.items()):
        lines.append("| `Skies/%s.jpg` | `%s` |" % (name, rel(src)))
    lines += ["", "## Icons", "", "| Plume file | Upstream path |", "|---|---|"]
    for name, src in sorted(icons.items()):
        lines.append("| `Icons/%s.png` | `%s` |" % (name, rel(src)))
    with open(os.path.join(OUT, "THIRD_PARTY_ASSETS.md"), "w") as f:
        f.write("\n".join(lines) + "\n")


if __name__ == "__main__":
    main(sys.argv)
