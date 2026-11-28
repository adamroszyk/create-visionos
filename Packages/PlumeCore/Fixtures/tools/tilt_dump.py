# Independent reference dumper for .tilt files (written from the format spec, not from any toolkit).
import sys, struct, json, zipfile, io, hashlib
def parse(path):
    raw = open(path,'rb').read()
    sent, hsize, hver, _, _ = struct.unpack_from('<IHHII', raw, 0)
    assert sent == 0x546c6974, hex(sent)
    # EOCD
    eocd = raw.rfind(b'PK\x05\x06')
    cnt, cdsize, cdoff = struct.unpack_from('<HII', raw, eocd+10)
    delta = (eocd - cdsize) - cdoff
    z = zipfile.ZipFile(io.BytesIO(raw))
    names = [i.filename for i in z.infolist()]
    methods = sorted(set(i.compress_type for i in z.infolist()))
    meta = json.loads(z.read('metadata.json').decode('utf-8-sig'))
    sk = z.read('data.sketch')
    o = 0
    def u32():
        nonlocal o; v = struct.unpack_from('<I', sk, o)[0]; o += 4; return v
    def i32():
        nonlocal o; v = struct.unpack_from('<i', sk, o)[0]; o += 4; return v
    def f32():
        nonlocal o; v = struct.unpack_from('<f', sk, o)[0]; o += 4; return v
    sentinel = u32(); version = i32(); _ = i32(); extra = u32(); o += extra
    n = i32()
    strokes = []; total_cp = 0; masks = {}
    first_ts = None; last_ts = None
    for s in range(n):
        bi = i32(); col = [f32() for _ in range(4)]; size = f32()
        smask = u32(); cmask = u32()
        ext = {}
        for bit in range(32):
            if not (smask >> bit) & 1: continue
            if bit < 16: ext[bit] = u32()
            else:
                L = u32(); o += L; ext[bit] = ('blob', L)
        ncp = i32()
        ncpext = bin(cmask).count('1')
        cps = []
        for c in range(ncp):
            pos = struct.unpack_from('<3f', sk, o); o += 12
            rot = struct.unpack_from('<4f', sk, o); o += 16
            vals = []
            for bit in range(32):
                if (cmask >> bit) & 1: vals.append(struct.unpack_from('<I', sk, o)[0]); o += 4
            cps.append((pos, rot, vals))
        total_cp += ncp
        k = f'{smask:#x}/{cmask:#x}'; masks[k] = masks.get(k, 0) + 1
        if ncp:
            ts0 = cps[0][2][1] if cmask & 2 else None
            if first_ts is None: first_ts = ts0
            last_ts = cps[-1][2][1] if cmask & 2 else None
        strokes.append(dict(brushIndex=bi, color=col, size=size, smask=smask, cmask=cmask,
                            seed=ext.get(3), flags=ext.get(0), ncp=ncp,
                            p0=list(cps[0][0]) if ncp else None,
                            pressure0=(struct.unpack('<f', struct.pack('<I', cps[0][2][0]))[0] if ncp and cmask & 1 else None)))
    assert o == len(sk), (o, len(sk))
    return dict(file=path.split('/')[-1], headerSize=hsize, headerVersion=hver, zipPrefixDelta=delta,
                entries=names, methods=methods, sketchVersion=version, sketchBytes=len(sk),
                sketchSha1=hashlib.sha1(sk).hexdigest(),
                numStrokes=n, totalControlPoints=total_cp, maskHistogram=masks,
                firstTimestamp=first_ts, lastTimestamp=last_ts,
                brushIndex=meta.get('BrushIndex'), environment=meta.get('EnvironmentPreset'),
                schemaVersion=meta.get('SchemaVersion'), metaKeys=sorted(meta.keys()),
                firstStroke=strokes[0] if strokes else None)
out = [parse(p) for p in sys.argv[1:]]
print(json.dumps(out, indent=1))
