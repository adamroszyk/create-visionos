#!/usr/bin/env python3 -I
"""Minimal reader for binary FBX files (versions 7100-7700), standard library only.

Used by Tools/import_content.py to turn Tilt Brush environment meshes into `.plumemesh` files. It
reads exactly what an environment needs: per-model geometry (positions, normals, UV sets, vertex
colours, per-polygon material slots), the model hierarchy and the global axis and unit settings.
It does not read skins, animation or materials (Unity materials come from the .mat files).

ASCII FBX is read too (Snowman's mesh and the two ground-cap meshes use it): `parse` returns the same node
tree for both encodings, so nothing downstream cares.
"""

import struct
import zlib
from array import array


class FBXNode:
    __slots__ = ("name", "props", "children")

    def __init__(self, name, props, children):
        self.name = name
        self.props = props
        self.children = children

    def child(self, name):
        for c in self.children:
            if c.name == name:
                return c
        return None

    def kids(self, name):
        return [c for c in self.children if c.name == name]


_ARRAY_TYPES = {"f": ("f", 4), "d": ("d", 8), "l": ("q", 8), "i": ("i", 4), "b": ("b", 1)}


def _read_property(buf, pos):
    t = chr(buf[pos])
    pos += 1
    if t == "Y":
        return struct.unpack_from("<h", buf, pos)[0], pos + 2
    if t == "C":
        return bool(buf[pos]), pos + 1
    if t == "I":
        return struct.unpack_from("<i", buf, pos)[0], pos + 4
    if t == "F":
        return struct.unpack_from("<f", buf, pos)[0], pos + 4
    if t == "D":
        return struct.unpack_from("<d", buf, pos)[0], pos + 8
    if t == "L":
        return struct.unpack_from("<q", buf, pos)[0], pos + 8
    if t in _ARRAY_TYPES:
        code, size = _ARRAY_TYPES[t]
        length, encoding, comp_len = struct.unpack_from("<III", buf, pos)
        pos += 12
        raw = buf[pos:pos + comp_len]
        if encoding == 1:
            raw = zlib.decompress(raw)
        a = array(code)
        a.frombytes(bytes(raw[:length * size]))
        return a, pos + comp_len
    if t == "S":
        n = struct.unpack_from("<I", buf, pos)[0]
        return bytes(buf[pos + 4:pos + 4 + n]).decode("utf-8", "replace"), pos + 4 + n
    if t == "R":
        n = struct.unpack_from("<I", buf, pos)[0]
        return bytes(buf[pos + 4:pos + 4 + n]), pos + 4 + n
    raise ValueError("unknown FBX property type %r" % t)


def _read_node(buf, pos, wide):
    if wide:
        end, nprops, plen = struct.unpack_from("<QQQ", buf, pos)
        pos += 24
    else:
        end, nprops, plen = struct.unpack_from("<III", buf, pos)
        pos += 12
    name_len = buf[pos]
    pos += 1
    if end == 0:
        return None, pos
    name = bytes(buf[pos:pos + name_len]).decode("ascii", "replace")
    pos += name_len
    props = []
    for _ in range(nprops):
        v, pos = _read_property(buf, pos)
        props.append(v)
    children = []
    while pos < end:
        c, pos = _read_node(buf, pos, wide)
        if c is None:
            break
        children.append(c)
    return FBXNode(name, props, children), end


# ASCII arrays that hold integers (everything else is a double array).
_INT_ARRAYS = {"PolygonVertexIndex", "Edges", "UVIndex", "NormalsIndex", "ColorIndex", "Materials", "Smoothing",
               "Indexes", "TangentsIndex", "BinormalsIndex"}


def _split_props(text):
    """Splits "a, "b, c", 3, T" on commas outside quotes and converts the pieces."""
    out, cur, quoted = [], [], False
    for ch in text:
        if ch == '"':
            quoted = not quoted
            cur.append(ch)
        elif ch == "," and not quoted:
            out.append("".join(cur))
            cur = []
        else:
            cur.append(ch)
    out.append("".join(cur))
    props = []
    for tok in out:
        t = tok.strip()
        if not t:
            continue
        if t.startswith('"') and t.endswith('"') and len(t) >= 2:
            props.append(t[1:-1])
            continue
        try:
            props.append(int(t))
        except ValueError:
            try:
                props.append(float(t))
            except ValueError:
                props.append(t)
    return props


def _parse_ascii(path):
    top = FBXNode("", [], [])
    stack = [top]
    with open(path, "r", errors="ignore") as f:
        lines = iter(f)
        for raw in lines:
            line = raw.strip()
            if not line or line.startswith(";"):
                continue
            if line == "}":
                if len(stack) > 1:
                    stack.pop()
                continue
            if ":" not in line:
                continue
            name, rest = line.split(":", 1)
            rest = rest.strip()
            block = rest.endswith("{")
            if block:
                rest = rest[:-1].strip()
            if block and rest.startswith("*"):
                # An array: `Vertices: *3072 {` then `a: 1,2,3,...` over several lines, then `}`.
                count = int(rest[1:])
                chunks = []
                for raw2 in lines:
                    l2 = raw2.strip()
                    if l2 == "}":
                        break
                    chunks.append(l2[2:] if l2.startswith("a:") else l2)
                text = "".join(chunks).replace(" ", "")
                values = [v for v in text.split(",") if v]
                if name in _INT_ARRAYS:
                    arr = array("i", (int(float(v)) for v in values))
                else:
                    arr = array("d", (float(v) for v in values))
                if len(arr) != count:
                    raise ValueError("%s: array %s has %d values, expected %d" % (path, name, len(arr), count))
                stack[-1].children.append(FBXNode(name, [arr], []))
                continue
            node = FBXNode(name, _split_props(rest), [])
            stack[-1].children.append(node)
            if block:
                stack.append(node)
    return top.children


def parse(path):
    """Returns the list of top-level FBXNodes (binary or ASCII FBX)."""
    with open(path, "rb") as f:
        buf = f.read()
    if buf.startswith(b"; FBX") or (not buf.startswith(b"Kaydara") and buf[:200].lstrip().startswith(b";")):
        return _parse_ascii(path)
    if not buf.startswith(b"Kaydara FBX Binary"):
        raise ValueError("%s is not an FBX file" % path)
    version = struct.unpack_from("<I", buf, 23)[0]
    wide = version >= 7500
    pos = 27
    nodes = []
    while pos < len(buf) - 40:
        n, pos = _read_node(buf, pos, wide)
        if n is None:
            break
        nodes.append(n)
    return nodes


def _props70(node):
    out = {}
    p = node.child("Properties70") if node is not None else None
    if p is None:
        return out
    for c in p.kids("P"):
        if len(c.props) >= 5:
            out[c.props[0]] = tuple(c.props[4:])
    return out


class Scene:
    """Models, geometries and connections of one FBX file."""

    def __init__(self, path):
        top = {n.name: n for n in parse(path)}
        self.path = path
        objects = top["Objects"]
        gs = _props70(top.get("GlobalSettings"))
        self.up_axis = gs.get("UpAxis", (1,))[0]
        self.up_sign = gs.get("UpAxisSign", (1,))[0]
        self.front_axis = gs.get("FrontAxis", (2,))[0]
        self.front_sign = gs.get("FrontAxisSign", (1,))[0]
        self.coord_axis = gs.get("CoordAxis", (0,))[0]
        self.coord_sign = gs.get("CoordAxisSign", (1,))[0]
        self.unit_scale = gs.get("UnitScaleFactor", (1.0,))[0]
        self.geometries = {}
        self.models = {}
        for n in objects.children:
            if n.name == "Geometry" and len(n.props) >= 3 and n.props[2] == "Mesh":
                self.geometries[n.props[0]] = n
            elif n.name == "Model":
                self.models[n.props[0]] = n
        self.model_geometry = {}   # model id -> geometry id
        self.model_parent = {}     # model id -> parent model id
        for c in top["Connections"].kids("C"):
            if c.props[0] != "OO":
                continue
            child, parent = c.props[1], c.props[2]
            if child in self.geometries and parent in self.models:
                self.model_geometry[parent] = child
            elif child in self.models and parent in self.models:
                self.model_parent[child] = parent

    @staticmethod
    def model_name(node):
        # "Geo_Form\x00\x01Model" in the binary format, "Model::Geo_Form" in ASCII
        name = node.props[1]
        return name.split("\x00")[0] if "\x00" in name else name.split("::", 1)[-1]

    def meshes(self):
        """{model name: geometry node} for every model that carries a mesh."""
        out = {}
        for mid, gid in self.model_geometry.items():
            out[self.model_name(self.models[mid])] = self.geometries[gid]
        return out


def _layer(geom, kind):
    return geom.kids(kind)


def _expand(values, index, mapping, ref, polygon_of_corner, vertex_of_corner, ncorners, width):
    """Resolves one layer element to a per-corner list of `width`-tuples (index -1 = unassigned = zeros)."""
    zero = (0.0,) * width

    def at(i):
        return tuple(values[i * width:(i + 1) * width]) if 0 <= i < len(values) // width else zero

    if mapping == "ByPolygonVertex":
        if ref == "IndexToDirect":
            return [at(i) for i in index]
        return [at(i) for i in range(ncorners)]
    if mapping == "ByVertice" or mapping == "ByVertex":
        if ref == "IndexToDirect":
            return [at(index[v]) for v in vertex_of_corner]
        return [at(v) for v in vertex_of_corner]
    if mapping == "ByPolygon":
        if ref == "IndexToDirect":
            return [at(index[p]) for p in polygon_of_corner]
        return [at(p) for p in polygon_of_corner]
    if mapping == "AllSame":
        return [at(0)] * ncorners
    raise ValueError("unsupported mapping %r" % mapping)


def read_mesh(geom):
    """Decodes one Geometry node into a triangle soup.

    Returns a dict with parallel per-corner lists (3 corners per triangle, polygons fan-triangulated
    in file order): `positions`, `normals`, `uv0`, `uv1`, `colors` (any may be None) and `materials`
    (per-triangle slot index), plus `uv_names`.
    """
    verts = geom.child("Vertices").props[0]
    pvi = geom.child("PolygonVertexIndex").props[0]
    # Corner -> vertex index, polygon index.
    vertex_of_corner, polygon_of_corner, polys = [], [], []
    start, poly = 0, 0
    for i, raw in enumerate(pvi):
        v = raw ^ -1 if raw < 0 else raw
        vertex_of_corner.append(v)
        polygon_of_corner.append(poly)
        if raw < 0:
            polys.append((start, i + 1))
            start = i + 1
            poly += 1
    ncorners = len(vertex_of_corner)

    def element(kind, data_name, index_name, width):
        found = []
        for e in _layer(geom, kind):
            mapping = e.child("MappingInformationType").props[0]
            ref = e.child("ReferenceInformationType").props[0]
            data = e.child(data_name)
            if data is None:
                continue
            idx = e.child(index_name)
            name = e.child("Name").props[0] if e.child("Name") and e.child("Name").props else ""
            found.append((e.props[0] if e.props else 0, name,
                          _expand(data.props[0], idx.props[0] if idx else None, mapping, ref,
                                  polygon_of_corner, vertex_of_corner, ncorners, width)))
        found.sort(key=lambda t: t[0])
        return found

    positions = [tuple(verts[v * 3:v * 3 + 3]) for v in vertex_of_corner]
    normals = element("LayerElementNormal", "Normals", "NormalsIndex", 3)
    uvs = element("LayerElementUV", "UV", "UVIndex", 2)
    colors = element("LayerElementColor", "Colors", "ColorIndex", 4)

    material_per_polygon = None
    for e in _layer(geom, "LayerElementMaterial"):
        mapping = e.child("MappingInformationType").props[0]
        mats = e.child("Materials").props[0]
        if mapping == "AllSame":
            material_per_polygon = [mats[0]] * len(polys)
        elif mapping == "ByPolygon":
            material_per_polygon = list(mats)
        break

    # Fan triangulation.
    tri_corners, tri_materials = [], []
    for p, (a, b) in enumerate(polys):
        n = b - a
        for k in range(1, n - 1):
            tri_corners.extend((a, a + k, a + k + 1))
            tri_materials.append(material_per_polygon[p] if material_per_polygon else 0)

    def pick(lst):
        return [lst[c] for c in tri_corners] if lst else None

    return {
        "positions": [positions[c] for c in tri_corners],
        "normals": pick(normals[0][2]) if normals else None,
        "uv0": pick(uvs[0][2]) if len(uvs) > 0 else None,
        "uv1": pick(uvs[1][2]) if len(uvs) > 1 else None,
        "uv_names": [u[1] for u in uvs],
        "colors": pick(colors[0][2]) if colors else None,
        "materials": tri_materials,
    }


if __name__ == "__main__":
    import sys
    for p in sys.argv[1:]:
        s = Scene(p)
        print(p)
        print("  up=%s%s front=%s%s coord=%s%s unit=%s" % (
            "+" if s.up_sign > 0 else "-", s.up_axis, "+" if s.front_sign > 0 else "-", s.front_axis,
            "+" if s.coord_sign > 0 else "-", s.coord_axis, s.unit_scale))
        for name, g in s.meshes().items():
            m = read_mesh(g)
            xs = [p[0] for p in m["positions"]]
            ys = [p[1] for p in m["positions"]]
            zs = [p[2] for p in m["positions"]]
            print("  %-20s tris=%d uv=%s min=(%.2f %.2f %.2f) max=(%.2f %.2f %.2f)" % (
                name, len(m["positions"]) // 3, m["uv_names"], min(xs), min(ys), min(zs), max(xs), max(ys), max(zs)))
