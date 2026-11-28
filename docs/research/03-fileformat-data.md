# 03: Data layer. The .tilt format, scene model, undo/commands, import/export

Scope: the data side of a native visionOS 26 rewrite of Tilt Brush (Swift, RealityKit and/or CompositorServices + Metal). Brush geometry, shaders, interaction and platform research are covered in other reports and are only touched on here where the data layer depends on them.

Source: Google Tilt Brush (Unity 2018, Apache-2.0). Paths are relative to `SRC/Assets/Scripts/` unless they start with `SRC/`. Open Brush (icosa-foundation/open-brush, `main` branch, fetched 2026-10-09) is cited as `OB:<path>`. The OB facts come from WebFetch summaries of raw GitHub files, not a local checkout, so they have no line numbers.

"VERIFY" marks an API or behaviour that I could not confirm from source and that must be checked before anyone relies on it.

---

## 0. Executive summary

* **Container.** A `.tilt` file is a 16-byte `tilT` header followed by an ordinary uncompressed ZIP (no Zip64). The ZIP holds `thumbnail.png`, `data.sketch` and `metadata.json`. A `.tilt` can also be a directory containing the same three files.
* **Strokes.** `data.sketch` is a little-endian binary stream: a header, a stroke count, then for each stroke a fixed header, two extension bitmasks, the extension payloads and an array of 36-byte control points. Unknown extensions can always be skipped. Open Brush (OB) adds two stroke extensions: `Layer` (bit 4) and `ControlPointColors` (bit 16, length-prefixed). It still writes version 5.
* **Metadata.** `metadata.json` is Newtonsoft JSON holding everything that is not a stroke: brush GUID table, environment, scene and thumbnail transforms, models, images, videos, guides, mirror, palette, lights and camera paths. OB adds `Layers`, `LightIndex`, `TextWidgets`, `SoundClips`, `Portals`, `GaussianCaptures`, per-widget `LayerIds`, image extras, `Environment.Skybox` and `SchemaVersion` 3.
* **Undo.** The undo system is a composite-command tree on two stacks. A new command first tries to merge into the command on top of the stack, and merges cascade downward. Deleted strokes are hidden, not freed. The stack has no depth limit.
* **Export.** Tilt Brush exports JSON, FBX (Autodesk SDK), USD (`.usd` via USD.NET, **not** USDZ, and not Quick Look-ready), glTF/GLB, and experimental STL/VRML/OBJ. For visionOS, write our own USDA and USDZ packager and our own GLB writer. Both are small, and both reuse the zip writer we need anyway.
* **Swift approach.** Put everything in a pure-Swift `TiltFormat` package with no RealityKit dependency:
  * our own minimal zip reader/writer, which handles the 16-byte prefix and stored entries, and inflates deflated entries with `Compression`;
  * a zero-copy binary reader/writer for `data.sketch` over memory-mapped data;
  * Codable metadata that keeps unknown JSON keys so that saves round-trip losslessly.

  Keep Unity-space data in the model and convert only at the render boundary.

---

## 1. Byte-level `.tilt` specification

### 1.1 Container

`Save/TiltFile.cs:30-311`

| Offset | Size | Field | Value | Source |
|---|---|---|---|---|
| 0 | 4 | `sentinel` (uint32 LE) | `0x546c6974`; the bytes are `74 69 6C 54`, ASCII `"tilT"` | `TiltFile.cs:32`, `:46-52` |
| 4 | 2 | `headerSize` (uint16 LE) | `16` (`sizeof(TiltZipHeader)`) | `:53` |
| 6 | 2 | `headerVersion` (uint16 LE) | `1` | `:54` |
| 8 | 4 | `unused1` | 0 | `:50` |
| 12 | 4 | `unused2` | 0 | `:51` |
| `headerSize` | … | ZIP stream starting with a local file header `PK\3\4` (`0x04034b50`) | | `:33` |

Validation is in `IsHeaderValid()` (`TiltFile.cs:270-307`):
1. The sentinel must equal `tilT`, and `headerVersion` must be exactly 1.
2. `headerSize` must be at least 16. Any extra header bytes are skipped (`:283`).
3. The next uint32 must be the PKZIP local-header signature.

Directory-form `.tilt` files are valid if `metadata.json`, `data.sketch` and `thumbnail.png` all exist (`:299-305`).

ZIP specifics on write (`TiltFile.cs:77-98`, `:139-146`):
* SharpZipLib `ZipOutputStream` with `SetLevel(0)`. Every entry is written with `CompressionMethod.Stored`.
* `UseZip64.Off`. Entry timestamps are `DateTime.Now`. Filenames are ASCII only (`SaveLoadScript.cs:80-95`).
* The output stream is a seekable `FileStream`, so SharpZipLib patches sizes and CRC back into the local headers. I expect no data descriptors (VERIFY on samples).
* **Offsets.** SharpZipLib counts offsets from the start of *its own* stream. The central-directory offsets are therefore most likely relative to byte 16, not to the start of the file. SharpZipLib's `ZipFile` (`ZipSubfileReader.cs:31-47`) and Python's `zipfile` (used by the toolkit, see §1.6) both detect and correct this "prepended data" delta. ZIPFoundation and similar libraries probably do not. **VERIFY on a sample** by comparing the EOCD `cdOffset` with `eocdPos - cdSize`. In any case, the reader must compute `delta = (eocdPos - cdSize) - cdOffset` and add it to every offset, as Python does. A delta of 0 means absolute offsets, which must also work.

Atomic save (`TiltFile.cs:56-224`):
1. Write to `path + "_part"`.
2. Rename the existing file to `path + "_previous"`.
3. Rename `_part` to `path`.
4. Delete `_previous`.

`AtomicWriter` can also emit the directory form when `DevOptions.PreferredTiltFormat` is `Directory`, or when it is `Inherit` and the existing `.tilt` is a directory (`:70-101`).

### 1.2 Subfiles

| Name | Status | Contents | Source |
|---|---|---|---|
| `thumbnail.png` | Written first when present. Required for the directory form only. | PNG save icon from a render texture. Autosaves use a fixed placeholder PNG (`SaveLoadScript.cs:720`). Size comes from Unity scene settings (VERIFY on samples). | `TiltFile.cs:39`, `SketchSnapshot.cs:176-180` |
| `hires.png` | Name defined (`TiltFile.cs:40`) but **never written under that name** | **Bug.** When `m_CaptureHiResSaveIcon` is on (default off), the hi-res PNG is written as a **second entry named `thumbnail.png`** (`SketchSnapshot.cs:182-186`). Readers must tolerate duplicate names and use the first entry. | |
| `data.sketch` | Required | Binary stroke data (§1.3) | `TiltFile.cs:38`, `SketchSnapshot.cs:189-191` |
| `metadata.json` | Required | JSON (§1.4). Written **after** `data.sketch`, because `BrushIndex` is produced while the strokes are written (`SketchSnapshot.cs:188-197`). | `TiltFile.cs:36` |
| `main.json` | Read-only fallback | Pre-release name for `metadata.json` (`TiltFile.cs:37`, `SaveLoadScript.cs:448-455`) | |

Entry order on disk: `thumbnail.png`, then `data.sketch`, then `metadata.json`. Readers open entries by name, so other entries are ignored. Every TB/OB reader opens only named subfiles, which means **extra private entries are safe** (see §5.4).

### 1.3 `data.sketch` binary layout

Sources: `Save/SketchWriter.cs:15-40` (format comment), `:150-223` (write), `:278-427` (read), and `SketchBinaryReader.cs:56-90` and `SketchBinaryWriter.cs:50-84` (explicit little-endian primitives; float is IEEE-754 bit-cast).

```
uint32  sentinel = 0xC576A5CD               // bytes CD A5 76 C5; introduced in v5
int32   version  ∈ [5, 6]                   // TB and OB write 5; 6 is "reserved", accepted on read
int32   reserved = 0                        // not validated on read
uint32  extraHeaderSize                     // always 0 when written; skipped on read
byte    extraHeader[extraHeaderSize]
int32   numStrokes
repeat numStrokes:
  int32   brushIndex                         // index into metadata.BrushIndex[]; out of range → Guid.Empty
  float32 color[4]                           // r,g,b,a (sRGB-encoded floats; see §1.7)
  float32 brushSize                          // room-space pointer size when drawn
  uint32  strokeExtensionMask
  uint32  controlPointExtensionMask
  // stroke extension payloads in ascending bit order:
  //   bits 0..15  → exactly 4 bytes each
  //   bits 16..31 → uint32 length L, then L bytes
  int32   numControlPoints
  repeat numControlPoints:
    float32 pos[3]                           // canvas space, Unity left-handed, decimetres
    float32 orient[4]                        // quaternion x,y,z,w
    4 bytes per set bit in controlPointExtensionMask, ascending bit order
```

Stroke extensions (`SketchWriter.cs:65-74`, and OB `SketchWriter.cs`):

| Bit | Name | Payload | Written when | Default if absent |
|---|---|---|---|---|
| 0 | `Flags` | uint32 bitfield: bit0 `Deprecated1`, bit1 `IsGroupContinue` (`SketchMemoryScript.cs:45-56`) | always | 0 |
| 1 | `Scale` | float32 `brushScale` (pointer-to-canvas scale; canvas size = `brushSize * brushScale`, `Stroke.cs:107-111`) | `scale != 1` | 1.0 |
| 2 | `Group` | uint32 group id; 0 = none | `group != None` | 0 |
| 3 | `Seed` | int32 RNG seed for procedural brushes | always | Deterministic backfill (see below) |
| 4 | `Layer` **(OB only)** | uint32 layer index. 0 = main canvas; *n* = `Layers[n]` | always (OB) | 0 |
| 16 | `ControlPointColors` **(OB only)** | length-prefixed block (below) | when per-point colours exist | none |
| other 0-15 | unknown | skip 4 bytes | | |
| other 16-31 | unknown | skip `uint32 L` and L bytes | | |

Control-point extensions (`SketchWriter.cs:76-81`):

| Bit | Name | Payload | Default |
|---|---|---|---|
| 0 | `Pressure` | float32, where 1.0 is nominal | 1.0 |
| 1 | `Timestamp` | uint32 milliseconds of sketch time | 0 |
| others | unknown | 4 bytes each, skipped | |

TB and OB always write the CP mask `0b11`. That gives **36 bytes per control point** (pos 12 + quat 16 + pressure 4 + timestamp 4), matching the in-memory `PointerManager.ControlPoint` struct (`PointerManager.cs:47-56`). The C# fast path copies the bytes straight into memory when the mask equals `0b11` and the host is little-endian (`SketchWriter.cs:204-211`, `:376-385`).

OB `ControlPointColors` block (bit 16), from the OB `SketchWriter.cs` summary:
```
uint32 L                  // = 4 + 4 + ceil(count/8) + 4*nonNullCount  (bytes after this prefix)
uint32 colorOverrideMode  // ColorOverrideMode: 0 None, 1 Replace, 2 Multiply, 3 Add
int32  count              // = number of per-point entries (normally numControlPoints)
byte   presentBits[ceil(count/8)]   // bit i at byte i/8, bit (i%8), LSB-first; 1 = has colour
uint32 rgba[nonNullCount] // packed r | g<<8 | b<<16 | a<<24 (Color32), only for present entries
```
(`OB:Assets/Scripts/StrokeData.cs` gives `List<Color32?> m_OverrideColors` and `ColorOverrideMode`.) Parse the block inside its own `L`-byte sub-reader. If parsing fails, keep the raw bytes.

**Seed backfill** for files without `Seed` (`SketchWriter.cs:321-331`). `i` is the stroke index in the file:
```
seed = i; seed = seed*397 ^ brushGuid.GetHashCode(); seed = seed*397 ^ color.GetHashCode(); seed = seed*397 ^ brushSize.GetHashCode()   // unchecked int32
```
Reproducing this exactly needs the .NET/Mono hash functions:
* `Guid.GetHashCode` is `_a ^ ((_b<<16)|(ushort)_c) ^ ((_f<<24)|_k)`.
* Unity's `Color.GetHashCode` is `((Vector4)c).GetHashCode()`, which is `x.h ^ (y.h<<2) ^ (z.h>>2) ^ (w.h>>1)`.
* .NET Framework `float.GetHashCode` returns 0 for ±0 and otherwise the raw bits.

(VERIFY all three against a C# run.) This only affects old files and only brushes that use randomness.

**Read-side invariants and fix-ups:**
* Strokes are expected in ascending head-timestamp order. If they are not, they are sorted and the user sees "Bad timing data detected. Please re-save." (`SketchWriter.cs:252-262`).
* `IsGroupContinue` strokes must directly follow their lead stroke and share its head timestamp (`SketchMemoryScript.cs:48-55`). The by-time list insertion keeps them together (`:367-384`).
* Zero-length strokes are dropped with a warning (`SketchMemoryScript.cs:361-364`).

**Write-side normalisation** (`SketchWriter.cs:118-143`). Only strokes whose geometry is enabled (not erased or undone) are written. If an erased stroke was the lead of an undo group, the `IsGroupContinue` flag is cleared on the next surviving stroke. Group ids are remapped to consecutive ids from 1, using a mapping shared with widgets (`Sketch/GroupManager.cs:105-119`). The brush index table is built in order of first use. Each GUID is then replaced by its oldest "looks-identical" predecessor (`SketchSnapshot.cs:157-169`, `:192`) and upgraded again on load (`SaveLoadScript.cs:498-506`, `:588`).

### 1.4 `metadata.json` schema (Tilt Brush)

Serialisation conventions:
* Writer is `CustomJsonWriter`: indented, with "terse" one-line arrays for vectors, and a trailing newline (`JsonGlue.cs:43-122`).
* Converters are in `JsonGlue.cs:126-288`.
* Reading uses Newtonsoft defaults: **property names match case-insensitively** and unknown properties are ignored. Every deserialisation error is logged and marked handled, so loading is lenient (`SaveLoadScript.cs:655-661`).

| JSON shape | Encoding |
|---|---|
| `Vector3` | `[x, y, z]` |
| `Quaternion` | `[x, y, z, w]` |
| `Color` | `[r, g, b, a]` floats (may be HDR) |
| `Color32` | `[r, g, b, a]` 0-255; floats are accepted and truncated on read (`JsonGlue.cs:165-170`) |
| `TrTransform` | `[[tx,ty,tz], [qx,qy,qz,qw], scale]` (`JsonGlue.cs:213-254`, `Util/TrTransform.cs:23-28`) |
| `Guid` | string in .NET `"D"` format: lowercase hex with hyphens (`JsonGlue.cs:256-268`) |

Top-level `SketchMetadata` (`Save/SketchMetadata.cs:603-706`):

| Key | Type | Written | Notes |
|---|---|---|---|
| `EnvironmentPreset` | string (GUID "D") | always | **Must be a parseable GUID.** The loader calls `new Guid(...)` (`SaveLoadScript.cs:553`). An unknown GUID only warns and skips the environment (`:552-566`). |
| `AudioPreset` | string | if non-null (never, in practice) | `SketchSnapshot.cs:92` |
| `Authors` | string[] | if set | |
| `BrushIndex` | Guid[] | always | `data.sketch` `brushIndex` → GUID. **Must be non-null**, otherwise the load fails (`SketchWriter.cs:288-291`, `SaveLoadScript.cs:588`). |
| `RequiredCapabilities` | string[] | if non-null | Load is **refused** if any entry is not a `PlaybackCapabilities` name. That enum is empty (`Playback/IScenePlayback.cs:19-24`), so **never write this key** (`SaveLoadScript.cs:539-550`). |
| `ThumbnailCameraTransformInRoomSpace` | TrTransform | always | Save-icon camera pose in room space |
| `SceneTransformInRoomSpace` | TrTransform | only if ≠ identity (`:619-621`) | Pose of the scene (user navigation) in room space |
| `CanvasTransformInSceneSpace` | TrTransform | only if ≠ identity (`:624-626`) | Experimental. A warning is shown and the value is ignored outside experimental builds (`SaveLoadScript.cs:571-579`). |
| `ThumbnailCameraTransform` | `{position:[3], orientation:[4]}` | read-only (legacy) | Becomes `ThumbnailCameraTransformInRoomSpace` (`:629-640`) |
| `SchemaVersion` | int | always (TB writes 2, `:604`) | Upgrades run when the value is < 1 or < 2 (§1.5) |
| `Models` | `TiltModels70[]` | read-only (v7.0) | Upgraded into `ModelIndex` (`:651-655`, `:303-328`) |
| `ModelIndex` | `TiltModels75[]` | if any models or missing models | Sorted by location (`MetadataUtils.cs:68-111`) |
| `Images` | `TiltImages75b[]` | read-only (7.5b) | Upgraded into `ImageIndex` (`:665-669`, `:545-562`) |
| `ImageIndex` | `TiltImages75[]` | if any images | Sorted by `FileName` (`MetadataUtils.cs:158-211`) |
| `Mirror` | `{Transform: TrTransform}` | effectively always | Symmetry widget local transform (`Widgets/SymmetryWidget.cs:328-340`) |
| `GuideIndex` | `Guides[]` | if any stencils | Grouped by type, sorted (`MetadataUtils.cs:134-156`) |
| `Palette` | `{Entries: Color32[]}` | if any custom colours | Alpha is forced to 255 on read. The 9.0b `Colors` key is ignored (`:465-482`). |
| `Lights` | `CustomLights` | only if the user changed lights (`LightsControlScript.cs:103-115`) | |
| `Environment` | `CustomEnvironment` | only if the user changed the environment (`SceneSettings.cs:671-679`) | |
| `SourceId` | string | if set | Poly asset this sketch was derived from |
| `Set` | string[] | read-only (v12) | Converted into `ModelIndex[].InSet` (`MetadataUtils.cs:225-248`) |
| `AssetId` | string | if set | Poly upload id (now dead) |
| `Videos` | `TiltVideo[]` | always (may be `[]`) | `MetadataUtils.cs:113-132` |
| `CameraPaths` | `CameraPathMetadata[]` | always (may be `[]`) | Only paths with at least one position knot (`Widgets/CameraPathWidget.cs:517-523`) |
| `ApplicationName`, `ApplicationVersion` | string | always (24.0b+) | e.g. "Open Source Tilt Brush" (`App.cs:51`) |

Nested types:

* **`TiltModels75`** (`SketchMetadata.cs:335-403`). Keys: `FilePath` (relative to `Media Library/Models`, see `Model.cs:57-70`), or `AssetId` (Poly; preferred if both are set); `InSet` (legacy bool, never written when false); `PinStates` bool[]; `Transforms` (pre-M13: translation = mesh-bounds centre, scale = normalised size; read-only); `RawTransforms` (M13+: pivot-based, scale = signed widget size; non-finite entries are dropped, `MetadataUtils.cs:30-41`); `GroupIds` uint[]. Each instance gets one entry in each parallel array. Pre-M13 conversion needs the mesh bounds (`Widgets/ModelWidget.cs:459-476`, `:359-369`).
* **`Guides`** (`:406-462`). `Type` string: `Plane`, `Cube`, `Sphere`, `Capsule`, `Cone`, `Cylinder`, `InteriorDome`, `Pyramid` or `Ellipsoid` (`WidgetManager.cs:25-35`); parsed case-insensitively. Also accepted are the hashed 8.x names `ldeocipaedc` (Cube), `jminadgooco` (Sphere) and `pmhghhkcdmp` (Capsule); anything unknown becomes Cube. `States[]` entries are `{Transform (scale always 0), Extents: Vector3, Pinned: bool, GroupId: uint}` (`Widgets/StencilWidget.cs:63-82`).
* **`TiltImages75`** (`:565-579`). `FileName` (no path; looked up in `Media Library/Images`, `Widgets/ImageWidget.cs:175-203`), `AspectRatio` (w/h), `PinStates`, `TintStates`, `Transforms` (scale = signed widget size; negative means mirrored, `Widgets/Media2dWidget.cs:50-56`), `GroupIds`. **PinStates and TintStates are indexed without null checks** (`ImageWidget.cs:193-196`), so always write them.
* **`TiltVideo`** (`:587-597`). `FilePath` (relative to the Media Library video folder), `AspectRatio`, `Pinned`, `Transform`, `Paused`, `Time`, `Volume`, `GroupId`.
* **`CameraPathMetadata`** (`:533-540`). `PathKnots[{Xf, TangentMagnitude}]`, `RotationKnots[{Xf, PathTValue}]`, `SpeedKnots[{Xf, PathTValue, Speed}]`, `FovKnots[{Xf, PathTValue, Fov}]`. The doc comment at `:255-297` (`KnotIndex`/`KnotT`) is out of date; the code is authoritative. **Quirk:** knot `Xf` is the *world/room* transform (`TrTransform.FromTransform`, `CameraPathPositionKnot.cs:149-154` and its siblings), not canvas-local.
* **`CustomLights`** (`:485-495`). `Ambient` Color32, plus `Shadow` and `NoShadow`, each `{Orientation: quat (scene space), Color: Color (HDR)}`.
* **`CustomEnvironment`** (`:498-505`). `GradientColors` Color32[2] or null, `GradientSkew` quat, `FogColor` Color32, `FogDensity` float, `ReflectionIntensity` float.

### 1.5 Versions and legacy handling

* **Changelog.** Inline at `SketchMetadata.cs:21-298`. The app-version milestones are: v7.0 Models, v7.5 Model/Image index, v7.5b/v8 guides, v9.1 palette, v10 lights/environment/SourceId, v12 Set, v13 AssetId/RawTransforms, v14.2 Set deprecated, v15 SchemaVersion 1 with pin/tint, v19 InSet removed, v22 videos/camera paths/group ids, 24.0b app name/version.
* **Metadata upgrade pipeline** (`MetadataUtils.cs:213-318`):
  * `Set` is converted into `InSet` on models.
  * Schema < 1: guides become pinned. Images become pinned, tinted and ungrouped. Local models become pinned; Poly models become unpinned.
  * Schema < 2: each `InSet` becomes an identity `RawTransforms` entry with `Pinned`.
  * **Consequence:** any file we write must declare `SchemaVersion` ≥ 2. Otherwise our pin and tint states are overwritten on load.
* **Binary.** Versions below 5 (pre-sentinel) are rejected. The C# `isLegacy` re-save path is now dead code (`SketchWriter.cs:226-234`, `SaveLoadScript.cs:664-669`). Missing `Seed` triggers the backfill. Missing Flags, Scale and Group take their defaults.
* **Brushes.** Superseded brushes that look identical are upgraded on load and downgraded on save (see §1.3). Unknown GUIDs remain in the stroke but have no brush. The Swift app must keep such strokes so they round-trip.

### 1.6 Open Brush deltas (compatibility target)

Binary (`OB:Assets/Scripts/Save/SketchWriter.cs`):
* **Stroke extension bit 4 `Layer`** (uint32), always written.
* **Bit 16 `ControlPointColors`** (layout in §1.3).
* OB still writes `version = 5`, even though its own comment says to bump to 6 when a length-prefixed extension is added. The reader accepts 5-6.
* The stroke extension write order is Flags, Scale, Group, Seed, Layer, ControlPointColors (ascending bits).
* Original TB readers skip both new extensions cleanly (`SketchWriter.cs:358-367`), so OB files load in TB as a flat single-layer sketch.
* OB also has a second `WriteMemory`/`GetStrokes` overload that writes **inline brush GUIDs instead of an index**. I could not determine where it is used (VERIFY; most likely not for `.tilt` saves).
* On load OB supports `targetLayer` overrides and timestamp offsets for additive merges. Those are load behaviour, not format changes.

Metadata (`OB:Assets/Scripts/Save/SketchMetadata.cs`, `MetadataUtils.cs`, `SceneScript.cs`, `SaveLoadScript.cs`):

| Addition | Shape | Notes |
|---|---|---|
| `SchemaVersion` | 3 | The 2→3 upgrade is a no-op version bump |
| `Layers` | `[{Name: string, Visible: bool, Transform: TrTransform}]` | **Index 0 is the main canvas.** Deleted layers are omitted. On load, layer 0 maps to MainCanvas and others are created in order. A layer `Transform.scale == 0` is coerced to 1, then `canvas.LocalPose = Transform` (relative to the scene). Strokes referencing a missing index get layers created on demand (`GetOrCreateLayer`). Index semantics with deleted layers may be inconsistent in OB (`GetIndexOfCanvas` uses raw list indices while serialisation skips deleted ones). **VERIFY**, and always write compacted indices. |
| `LayerIds` / `LayerId` | int | On ModelIndex (array), ImageIndex (array), Guides.State, TiltVideo, TiltLights, TiltText, TiltSoundClip, TiltPortal, TiltGaussianCapture |
| `ModelIndex[].Subtrees` | string[] | Per-instance sub-object path within a split model |
| `ModelIndex[].SplitMeshPaths`, `NotSplittableMeshPaths` | string[] | Per model |
| `ModelIndex[].AssetId` | string | Now an **Icosa Gallery** asset id; Poly is dead |
| `ImageIndex[].FilePath` | string | Relative path, may include subfolders. `FileName` is still written. |
| `ImageIndex[].TwoSidedFlags`, `ExtrusionDepths`, `ExtrusionColors` | bool[], float[], Color[] | Always written |
| `ImageIndex[].Opacities` | float[] | Only written when some image has opacity < 1 |
| `Videos[].TwoSided` | bool | |
| `LightIndex` | `[{LightColor: Color?, Intensity: float?, PunctualLightType: LightType, Range?, InnerConeAngle?, OuterConeAngle?, Pinned, Transform, GroupId, LayerId}]` | `LightType` is the Unity enum, probably serialised as an int (Spot=0, Directional=1, Point=2, …). **VERIFY.** |
| `TextWidgets` | `[{Transform, Text, FillColor, StrokeColor, Font, ExtrudeDepth, Mode, Pinned, GroupId, LayerId}]` | `Mode` is the `TextWidgetMode` enum (VERIFY its encoding) |
| `SoundClips` | `[{FilePath, AspectRatio, Pinned, Transform, Paused, Time, Volume, Loop, SpatialBlend, MinDistance, MaxDistance, GroupId, LayerId}]` | |
| `Portals` | `[{ShapeType: StencilType, Transform, Destination, Pinned, GroupId, LayerId}]` | New and probably experimental |
| `GaussianCaptures` | `[{ShapeType, Transform, AspectRatio: Vector3, NumRings?, ViewsPerRing?, SubdivX/Y/Z?, Pinned, GroupId, LayerId}]` | New and probably experimental |
| `Environment.Skybox` | string | Custom skybox reference (path semantics VERIFY) |
| `ApplicationName` | "Open Brush" | |

Things OB did **not** change: the container (OB `TiltFile.cs` matches TB, including `hires.png` unused, stored, no Zip64, and the `_part`/`_previous` commit), `Mirror` (still only `Transform`), `CustomLights`, the camera path classes, `Palette`, `RequiredCapabilities` handling and the brush supersede chain. OB adds `IsLoadable()`, which requires a valid header, `data.sketch` and metadata; a thumbnail is not required for the zip form.

The OB Python toolkit (`icosa-foundation/open-brush-toolkit/Python/tiltbrush/tilt.py`) opens `.tilt` files with plain `ZipFile`. It does not check `tilT` and relies on `zipfile`'s prepended-data handling. It knows stroke extensions 0x1-0x8 and CP extensions 0x1-0x2, and handles everything else as generic 4-byte or length-prefixed fields. It is Python 2 code and its length-prefixed path looks unfinished, so do not treat it as a reference implementation.

### 1.7 Spaces, units, colours

* **Units.** 1 app unit = 0.1 m (`App.cs:42-43`). Exports multiply by 0.1 (`Export/ExportUtils.cs:266`).
* **Axes.** Unity is left-handed: +X right, +Y up, +Z forward. RealityKit and USD are right-handed with +Y up. Convert with `p' = (x, y, -z)` and `q' = (-qx, -qy, qz, qw)` (the same mirror TB uses for USD, `Util/AxisConvention.cs:43-47`). glTF2 instead flips X (`:68-72`).
* **Spaces.**
  * Control points are in **canvas** space. In OB that is the layer canvas; each layer has a `LocalPose` in scene space. In TB the main canvas is ≈ identity in scene space.
  * Scene → room is `SceneTransformInRoomSpace`.
  * Widgets (models, images, videos, guides, mirror) store canvas-local TRS.
  * Camera path knots and the thumbnail camera are stored in room/world space.
  * Custom light orientations are in scene space (`LightsControlScript.cs:110-115`).
* **Brush scale is baked.** Moving or scaling a selection transforms every control point and multiplies `brushScale` (`Stroke.cs:273-285`).
* **Colour.** Stroke `color` holds Unity "gamma" (sRGB-encoded) floats. Exporters call `.linear` (`Export/ExportUsd.cs:281`, `:319`). JSON `Color32` values are LDR and float `Color` values may be HDR (`SketchMetadata.cs:170-172`).

### 1.8 Writer checklist: files Tilt Brush and Open Brush can read

1. 16-byte `tilT` header (v1, size 16), then a ZIP with **stored** entries, no Zip64, no data descriptors, ASCII names. Entry order: `thumbnail.png`, `data.sketch`, `metadata.json`. Use central-directory offsets relative to the zip start (byte 16), as TB does. Absolute offsets also work in SharpZipLib and Python (§1.1).
2. `data.sketch` v5. Stroke mask = Flags | Seed | Layer, plus Scale if ≠ 1, Group if ≠ 0, and ControlPointColors only when present. CP mask = Pressure | Timestamp. Strokes sorted by head timestamp, with each `IsGroupContinue` follower directly after its lead.
3. `metadata.json` with:
   * a valid `EnvironmentPreset` GUID, a non-null `BrushIndex` and `ThumbnailCameraTransformInRoomSpace`;
   * `SchemaVersion: 3` (≥ 2 is required; OB writes 3);
   * no `RequiredCapabilities`;
   * GUIDs in lowercase "D" format (Swift `uuidString` is uppercase, so lowercase it);
   * `ImageIndex` with full `PinStates`, `TintStates` and `GroupIds` arrays, and `ModelIndex` using `RawTransforms` (never `Transforms`);
   * forward slashes in relative paths (normalise `\` on read, as `Model.cs:64` does);
   * contiguous layer indices with `Layers[0]` as the main canvas;
   * camera knots converted back to room space.
4. Preserve unknown JSON keys and unknown stroke/CP extensions from files we loaded. That keeps OB-only data intact when we save files we don't fully understand.

---

## 2. Scene model: entities the Swift app must represent

| Entity | TB source of truth | Persisted as | Notes for Swift |
|---|---|---|---|
| **Stroke** | `StrokeData.cs:20-34`, `Stroke.cs:23-129` | `data.sketch` record | Value type: brush GUID, colour, size, scale, flags, seed, group, layer, control points, (OB) override colours, unknown extensions. Runtime-only state: `isActive` (false when erased or undone; still in the time-ordered list), render handle, `controlPointsToDrop` (simplifier). Stable `StrokeID` for commands. |
| **Stroke time order** | `SketchMemoryScript.m_MemoryList` (`:73-89`, insertion `:357-391`) | implicit file order | Array sorted by head timestamp. Appending is O(1) in the common case. Drives playback. |
| **Group** | `SketchGroupTag` cookie (`GroupManager.cs:20-103`) | `Group` ext + widget `GroupIds` | Opaque `UInt32`. Remapped to 1…n on save. Selecting one member selects the whole group (`Commands/SelectCommand.cs:79-123`). Different from the `IsGroupContinue` undo grouping. |
| **Selection** | `SelectionManager`, SelectionCanvas | not persisted | Set of stroke and widget IDs plus a selection transform. On deselect the transform is **baked** into control points and widget transforms (`SelectionManager.cs:532-552`, `Stroke.cs:328-353`). TB asserts nothing is selected while saving (`SaveLoadScript.cs:352`), so the Swift app must bake on the fly at save time. |
| **Layer (OB)** | `SceneScript` layer canvases | `Layers[]` + `Layer` ext + `LayerId(s)` | `{name, visible, localPose}`. Index 0 is main. |
| **Image widget** | `ImageWidget`, `ReferenceImage` | `ImageIndex` | file ref, aspect, TRS + signed size, pinned, legacy tint, group, layer; OB: two-sided, opacity, extrusion. Quad size is the prefab base scale × size, with width × aspect (`Media2dWidget.cs:123-131`; base scale VERIFY). |
| **Model widget** | `ModelWidget`, `Model` | `ModelIndex` | location (relative path or asset id), TRS + signed size, pinned, group, layer; OB: subtree, split mesh paths. Missing models are kept as placeholders and re-saved (`ModelCatalog.MissingModels`, `MetadataUtils.cs:108-110`). |
| **Video widget** | `VideoWidget` | `Videos` | path, aspect, TRS + size, pinned, paused, time, volume, group, layer, two-sided |
| **Guide / stencil** | `StencilWidget` | `GuideIndex` | type, TR (scale 0), extents, pinned, group, layer |
| **Mirror / symmetry** | `SymmetryWidget` | `Mirror` | transform only (TB and OB) |
| **Camera path** | `CameraPathWidget`, `CameraPath` | `CameraPaths` | position knots (+tangent magnitude), rotation/speed/FOV knots with path parameter `t` |
| **Environment** | `SceneSettings`, `Environment` assets | `EnvironmentPreset` + optional `Environment` overrides | Needs a preset table (GUID → sky gradient, fog, lights, reflection, mesh); that table belongs to the rendering report |
| **Custom lights** | `LightsControlScript` | `Lights` | ambient + shadow and no-shadow directional lights |
| **Punctual lights (OB)** | OB light widgets | `LightIndex` | |
| **Text, sound, portal, gaussian capture (OB)** | OB widgets | respective arrays | Preserve and round-trip even if not rendered at first |
| **Palette** | `CustomColorPaletteStorage` | `Palette.Entries` | |
| **Scene/room/thumbnail transforms** | `App.Scene.Pose`, save-icon tool | top-level transforms | |
| **Document info** | `SceneFileInfo` | `Authors`, `SourceId`, `AssetId`, `ApplicationName/Version` | |
| **Raw extras** | none | unknown JSON keys and binary extensions | Must be preserved (§6.2) |

Recommended Swift shape (render-agnostic, `Sendable` values, mutated only through commands):

```swift
struct StrokeID: Hashable, Sendable { let raw: UInt32 }
struct WidgetID: Hashable, Sendable { let raw: UInt32 }
struct GroupTag: Hashable, Sendable { let raw: UInt32; static let none = GroupTag(raw: 0) }

struct Stroke: Sendable {
  var brush: UUID                       // after supersede-upgrade
  var color: SIMD4<Float>               // sRGB-encoded
  var brushSize: Float
  var brushScale: Float = 1
  var flags: StrokeFlags = []
  var seed: Int32
  var group: GroupTag = .none
  var layer: Int = 0
  var points: [ControlPoint]            // 36-byte packed, see §6.3
  var colorOverride: ColorOverride?     // OB
  var extraStrokeExt: [RawExtension] = []
  var extraCPWords: [UInt32]? = nil     // nCP * popcount(unknown cp bits), only if present
  var isActive = true                   // false = erased or undone (kept for redo/playback)
}

@MainActor final class SketchModel {
  private(set) var strokes: [StrokeID: Stroke]
  private(set) var timeOrder: [StrokeID]           // by head timestamp, edit order for ties
  var layers: [Layer]; var widgets: [WidgetID: Widget]
  var environment: EnvironmentState; var lights: CustomLights?; var mirror: TrTransform?
  var palette: [Color32]; var cameraPaths: [CameraPath]
  var sceneInRoom: TrTransform; var thumbnailInRoom: TrTransform
  var info: DocumentInfo
  var rawMetadata: JSONObject                       // unknown keys preserved
  let changes = AsyncStream<SketchChange>.makeStream()   // render layer subscribes
}
```

Keep the model in **Unity file space** (left-handed, decimetres). Conversion to RealityKit happens in one place, the renderer's root transform or the geometry output. That keeps saves bit-exact and leaves the brush generator's maths unchanged. Coordinate this with the brush-geometry report: a mirrored root transform flips triangle winding.

---

## 3. Command / undo system

### 3.1 TB design

* **`BaseCommand`** (`Commands/BaseCommand.cs:27-114`) is a composite. Creating a command with a `parent` appends it to the parent's children; the constructor must not mutate state (`:42-51`).
  * `Redo()` runs `OnRedo` on the parent, then the children in order. `Undo()` undoes the children in reverse order, then the parent (`:70-87`).
  * `NeedsSave` is true if any child needs saving (`:55-59`). `IsNoop` exists for merge results (`:65`).
  * `Merge(other)` returns true if the command absorbs `other`. The base version only swallows no-ops (`:98-100`). `Dispose()` recurses (`:106-111`).
* **Stacks** (`SketchMemoryScript.cs:68-71`, `:289-325`, `:548-553`, `:674-686`):
  * `PerformAndRecordCommand(cmd)` clears redo, pops the top and asks `top.Merge(cmd)`. **On success the merged parent becomes the candidate and the loop continues down the stack**, so merges cascade. It then executes only the new `delta` and pushes the surviving parent.
  * `RecordCommand` does the same without executing; it is used for strokes that were already drawn live.
  * `discardIfNotMerged` drops commands that only make sense as merges.
  * Clearing redo disposes the commands, which frees undone strokes (`BrushStrokeCommand.OnDispose`, `:36-39`).
* **Dirty tracking.** The stack count is compared with the count at the last save, and `NeedsSave` is checked on the difference (`SketchMemoryScript.cs:198-210`).
* **Batching.** Eraser deletions and repaints are collected during a frame and committed as one parent `BaseCommand` (`SketchMemoryScript.cs:238-267`, `:458-498`).
* **Memory.** Undo depth is **unbounded**. Erased and undone strokes keep their GPU geometry, only disabled (`BatchSubset` disabled or `HideBrush`). Each undo object also gets a clone mesh for the undo animation (`:696-704`). Saves skip inactive strokes. On Vision Pro, cap the history and purge dead strokes.

### 3.2 Command inventory

| Command | Effect | NeedsSave | Merge rule |
|---|---|---|---|
| `BrushStrokeCommand` (`Commands/BrushStrokeCommand.cs`) | show/hide a new stroke; stencil lift | yes | absorbs following strokes flagged `IsGroupContinue` on the same stencil (`:102-114`) |
| `DeleteStrokeCommand` | hide/show one stroke | yes | none (child of a frame batch) |
| `RepaintStrokeCommand` | swap colour/brush and regenerate (`:37-52`) | yes | none (frame batch) |
| `SelectCommand` | move objects to or from the selection canvas | only for a deselect with a transformed selection (`:42-49`) | absorbs moves/deletes/selects while grabbing a group; deselect absorbs Group/DeleteStroke; same-direction non-initial selects merge (`:194-229`) |
| `DeleteSelectionCommand` | hide the selected strokes and widgets | yes | none |
| `DuplicateSelectionCommand` | clone strokes and widgets into new groups | yes | "stamp" mode absorbs subsequent moves (`:157-176`) |
| `FlipSelectionCommand` | mirror control points across a plane (self-inverse) | yes | none |
| `InvertSelectionCommand` | swap selection membership | no | none |
| `GroupStrokesAndWidgetsCommand` | set group, remembering the old groups | yes | none |
| `MoveWidgetCommand` | widget, selection or symmetry transform + custom dimension | yes | coalesces moves until `final`; absorbs Hide, Pin and DeleteSelection; finishes toss animations (`:114-177`) |
| `CreateWidgetCommand` | spawn a widget (intro anim); dispose destroys it | yes | none |
| `HideWidgetCommand` | hide/restore a widget | yes | none |
| `PinWidgetCommand` | pin/unpin | base | an unpin absorbs a following move/hide/re-pin (`:52-78`) |
| `ModifyLightCommand` / `ModifyFogCommand` / `ModifySkyboxCommand` | environment tweaks | yes | coalesce until `final` |
| `SwitchEnvironmentCommand` | preset change with saved custom overrides | when anything changed (`:33-40`) | merges consecutive switches; can become a no-op |
| `UnlockSkyboxCommand`, `StencilsVisibleCommand`, `SymmetryWidgetVisibleCommand` | UI toggles | base | none |
| Camera path: `CreatePathKnot`, `RemovePathKnot`, `MovePositionKnot`, `ModifyPositionKnot`, `MoveConstrainedKnot`, `ModifySpeedKnot`, `ModifyFovKnot` (+ `BaseKnotCommand`) | knot editing | yes | coalesce until `final`; knot edits merge into their `CreatePathKnot` (`CreatePathKnotCommand.cs:111-118`) |

OB adds more (layer add/delete/rename/merge, move-to-layer, text, lights and others). Enumerate them from `OB:Assets/Scripts/Commands/` when implementing; I did not fetch that folder.

### 3.3 Swift equivalent

```swift
@MainActor
class SketchCommand {
  private(set) var children: [SketchCommand] = []
  init(parent: SketchCommand? = nil) { parent?.children.append(self) }   // no side effects
  var needsSave: Bool { children.contains { $0.needsSave } }
  var isNoop: Bool { false }
  final func redo(_ m: SketchModel) { onRedo(m); children.forEach { $0.redo(m) } }
  final func undo(_ m: SketchModel) { children.reversed().forEach { $0.undo(m) }; onUndo(m) }
  /// Absorb `other` (already executed or about to be); return true if merged.
  func merge(_ other: SketchCommand) -> Bool { other.isNoop }
  final func adopt(_ child: SketchCommand) { children.append(child) }
  /// .redoDiscarded: command will never be redone (free undone strokes).
  /// .historyTrimmed: command will never be undone (free strokes it deleted).
  final func dispose(_ m: SketchModel, _ r: DisposeReason) {
    children.reversed().forEach { $0.dispose(m, r) }; onDispose(m, r)
  }
  func onRedo(_ m: SketchModel) {}; func onUndo(_ m: SketchModel) {}
  func onDispose(_ m: SketchModel, _ r: DisposeReason) {}
}

@MainActor final class UndoStack {
  private var done: [SketchCommand] = [], undone: [SketchCommand] = []
  private var savedMarker: ObjectIdentifier?          // identity of top at last save
  var maxDepth = 256                                  // plus a memory budget in practice
  func perform(_ cmd: SketchCommand, on m: SketchModel, execute: Bool = true,
               discardIfNotMerged: Bool = false) {
    clearRedo(m)
    var survivor = cmd, merged = false
    while let top = done.last, top.merge(survivor) { done.removeLast(); survivor = top; merged = true }
    if discardIfNotMerged && !merged { cmd.dispose(m, .redoDiscarded); return }
    if execute { cmd.redo(m) }
    done.append(survivor); trim(m)
  }
  func undo(_ m: SketchModel) { guard let c = done.popLast() else { return }; c.undo(m); undone.append(c) }
  func redo(_ m: SketchModel) { guard let c = undone.popLast() else { return }; c.redo(m); done.append(c) }
  private func clearRedo(_ m: SketchModel) { undone.reversed().forEach { $0.dispose(m, .redoDiscarded) }; undone.removeAll() }
  private func trim(_ m: SketchModel) { while done.count > maxDepth { done.removeFirst().dispose(m, .historyTrimmed) } }
}
```

* Commands hold **IDs plus before/after values**, never render objects. Undo of a stroke command is a flag flip (`isActive`), and the renderer reacts through change events. This matches TB's "disable subset" trick and keeps undo O(1).
* Dirty state uses the identity of the top command at the last save. That is more robust than counts once trimming exists.
* Bridge to `UndoManager` only for system shortcuts and menus: register a single "Undo <name>" action that calls `UndoStack.undo`. Do not let `UndoManager` own the history, because its grouping cannot express TB's top-merge semantics.
* Live strokes use `perform(execute: false)` (TB's `RecordCommand`). The eraser accumulates `DeleteStroke` children into one parent per frame or gesture.

---

## 4. Export

### 4.1 What TB has (`Export/Export.cs:88-204`)

| Format | Implementation | Usefulness for us |
|---|---|---|
| JSON (`ExportRaw.cs`) | `{strokes:[{brush, v, n, uv0/uv1, c, t, tri}], brushes:[{name, guid}]}`, base64 binary arrays, x sign-flipped (`:134-163`, `:240-252`) | Debug format only |
| FBX / OBJ (`ExportFbx.cs`, `FbxUtils.cs`) | Autodesk FBX SDK; OBJ is experimental | Not portable to visionOS |
| **USD** (`ExportUsd.cs`, behind `USD_SUPPORTED`) | USD.NET writes `.usd` | See 4.2 |
| **glTF/GLB** (`ExportGlTF.cs` + `ThirdParty/GlTF/*`) | glTF 2 (or glTF 1 for Poly). One node per group, meshes merged per brush, models/images as nodes, empties for "reference things" (`ExportGlTF.cs:202-253`). Materials: `alphaMode` (additive → `BLEND`), `doubleSided` if culling is off, best-effort `pbrMetallicRoughness` from `MainTex`/`BumpMap`/`Shininess`, and an extension `GOOGLE_tilt_brush_material {guid}` (`GlTF_Material.cs:167-249`, `GlTF_Globals.cs:27`). Scene extras `TB_EnvironmentGuid`, `TB_SkyColorA/B`, `TB_FogColor`, … (`ExportGlTF.cs:168-189`). Brush-faithful rendering needs the Tilt Brush Toolkit shaders, which are matched by GUID. | Convention worth copying |
| STL, VRML | experimental | No |
| Camera-path USD (`Rendering/UsdPathSerializer.cs:24-160`) | Time-sampled `/Sketch/VideoCamera` in metres, 1 timecode per second; older files used decimetres (`:146-153`) | Optional |

All exporters work on **generated geometry** (`ExportCollector.GetExportPayload`, `ExportUtils.cs:258-430`), not on control points. That makes them depend on the brush-geometry port. Several brushes put shader-specific data in normals or texcoords, such as particle centres and vertex IDs (`ExportUsd.cs:111-121`, `FbxUtils.ApplyFbxTexcoordHack`). Without the custom vertex shaders that data looks wrong.

### 4.2 Is TB's USD export usable for USDZ / Quick Look? Not as-is.

* Prim layout: `/Sketch` with `tiltBrush:*` attributes; `/Sketch/Strokes/Group_<id>/{Geom,Curves}/<Brush>_<n>` meshes plus `BasisCurves` of the raw control points with `knot:times`/`knot:pressures`; materials under `/Sketch/Strokes/Materials`; instanced models under `/Sketch/Models` (`ExportUsd.cs:646-683`, `:690-880`).
* Meshes are `orientation = LeftHanded`, double-sided, with linear vertex colours in `primvars:displayColor` (`:248-286`). How RealityKit honours `leftHanded` needs checking (VERIFY).
* Materials are `UsdPreviewSurface` in **specular workflow**. `diffuseColor` is connected to a `UsdPrimvarReader_float3("displayColor")`, and opacity comes from the brush's "export texture" alpha (`:376-419`, `:512-624`). RealityKit/Quick Look most likely ignore primvar readers other than `st`, so **vertex colours would be lost** (VERIFY).
* Textures are referenced as loose sibling files; it is not a USDZ package. Units are converted to metres (`ExportUsd.cs:325-327`, `ExportUtils.cs:266`), but `metersPerUnit`/`upAxis` are not authored by this code (VERIFY what USD.NET writes by default; USD's default is 0.01).
* Additive and animated brushes have no `UsdPreviewSurface` equivalent.

### 4.3 visionOS options

1. **USDZ: write it ourselves (recommended).** Emit a `.usda` text layer and package it with our zip writer:
   * stored entries, the first entry is the root layer, each file's data is 64-byte aligned (pad with the local-header extra field);
   * author `metersPerUnit = 1` and `upAxis = "Y"`;
   * convert to right-handed in the vertices so we can author `orientation = rightHanded`;
   * one `Mesh` per (group, brush) batch.

   Materials:
   * **Portable tier:** `UsdPreviewSurface` (metallic workflow). Vertex colour cannot be expressed reliably, so split meshes by (brush, colour) and give each a constant `diffuseColor`/`emissiveColor`. Many sketches use few distinct colours; fall back to colour quantisation if the count explodes.
   * **visionOS tier:** a MaterialX/ShaderGraph network that multiplies geometry colour by the texture and uses an unlit surface for emissive brushes, which is what Reality Composer Pro produces. VERIFY that RealityKit on visionOS 26 loads hand-authored MaterialX in USDZ, and which nodes are supported (`ND_geomcolor`, `ND_realitykit_unlitsurface`, premultiplied alpha).

   Large meshes as USDA text get big. If size matters, use ModelIO to write `.usdc` (below) and package that.
2. **ModelIO.** Build `MDLMesh`/`MDLAsset` and call `MDLAsset.export(to:)`. ModelIO exports `.usd`, `.usda` and `.usdc`. VERIFY whether `.usdz` export is supported on visionOS 26, and how `MDLMaterial`/`MDLScatteringFunction` map to `UsdPreviewSurface` (`MDLAsset.canExportFileExtension("usdz")` at runtime). Fidelity is limited to PBR without vertex-colour shading.
3. **RealityKit entity export.** VERIFY whether visionOS 26 has a public API that writes an `Entity` hierarchy to USDZ. Do not plan around it.
4. **glTF/GLB.** Write it ourselves (~500-700 lines: JSON + one binary buffer, GLB chunking). Follow TB/OB conventions: `GOOGLE_tilt_brush_material.guid` so Tilt Brush Toolkit/Icosa viewers can restore brush shaders, `KHR_materials_unlit` for emissive and additive brushes, `KHR_materials_emissive_strength` where useful, and a node per group or layer. GLTFKit2 (MIT, Warren Moore) is mainly an importer; VERIFY whether it can write before considering it.
5. **`.tilt` itself** is the lossless share format (§1.8). A Quick Look thumbnail extension can show `thumbnail.png` (§6.5).

### 4.4 Degrading brush shaders for PBR/unlit export

The brush-to-class assignments below are illustrative. The authoritative blend mode and cutoff per brush come from the brush descriptors, which the shader report owns.

| TB brush class (examples) | Runtime (RealityKit/Metal) | USDZ portable tier | glTF |
|---|---|---|---|
| Opaque lit (Flat, Marker, Ink, Paper, OilPaint, ThickPaint, DuctTape, Icing, Toon, Velvet, Wire, MatteHull, Lofted) | full port | `diffuseColor` = stroke colour (per colour batch) × `MainTex`; `roughness = 1 - Shininess`; metallic 0 | PBR + vertex colour (`COLOR_0` multiplies `baseColor`) |
| Alpha-cutout (Leaves, CoarseBristles, Splatter, Dots) | full port | `opacity` from texture alpha + `opacityThreshold` = `Cutoff` (VERIFY RealityKit support) | `alphaMode: MASK`, `alphaCutoff` |
| Alpha-blended (Highlighter, SoftHighlighter, Smoke) | port | `opacity` < 1, blended | `BLEND` |
| Additive/emissive (Light, Fire, Embers, Stars, Electricity, NeonPulse, LightWire, Comet, Plasma, Hypercolor, Rainbow, Streamers) | port | `emissiveColor` = colour × texture, `diffuseColor` black, `opacity` from texture. Additive becomes alpha blend, so expect darker halos. | `KHR_materials_unlit` + `BLEND` (the TB precedent) |
| Animated (Waveform, ChromaticWave, Disco, NeonPulse, Electricity, Rainbow) | port | first frame (t = 0) static | static |
| Particles / billboards (Embers, Smoke, Snow, Stars, Bubbles) | GPU billboards | bake camera-independent crossed quads, or skip with a warning | same |
| Unknown GUID | placeholder | skip, or neutral grey | carry the GUID in `extras` |

Exported colours must be linear (the TB exporters do `.linear`). Brush texture assets come from the brush catalogue owned by the brush/shader report.

---

## 5. Import: reference images, models, videos, sharing

### 5.1 Reference images

`ReferenceImageCatalog.cs` scans `Media Library/Images` for `.jpg`, `.jpeg` and `.png` (`:301`). Images are referenced from the sketch **by file name only** (`ImageWidget.FromTiltImage`, `Widgets/ImageWidget.cs:175-203`); OB also records `FilePath`. A missing image becomes a placeholder that keeps `AspectRatio` and `FileName` and still round-trips. `ImageCache.cs` stores downsampled textures and icons in a cache directory keyed by source path (`:43-105`).

On visionOS: decode with ImageIO (`CGImageSourceCreateThumbnailAtIndex` for icons), then use `TextureResource` (VERIFY that the `TextureResource(image:options:)` initialiser exists on visionOS 26). Resolve `FilePath` first, then `FileName`. HEIC is fine locally but cannot be loaded by OB on Quest; warn or transcode when saving for sharing.

### 5.2 Models

* Formats: `.obj`, `.fbx` (Autodesk SDK), `.gltf`, `.glb`, `.gltf2` (Poly), and experimental `.usd/.usda/.usdc` (`ModelCatalog.cs:198-204`, `Model.cs:556-571`).
* `Model.Location` is either `LocalFile` (relative to `Media Library/Models`) or `PolyAssetId` (`Model.cs:29-114`).
* glTF imports scale by `METERS_TO_UNITS` (`Model.cs:118-129`).
* `FbxReader.cs` wraps the FBX SDK.

visionOS options:
* USDZ/USD/Reality files: `Entity(contentsOf:)`.
* OBJ (and PLY/STL): ModelIO `MDLAsset`, then convert to RealityKit `MeshResource`.
* glTF/GLB: GLTFKit2 (MIT) or our own loader.
* FBX: no Apple support; ufbx (MIT, single C file) or simply unsupported.
* Poly asset ids: Poly shut down in 2021, so treat them as missing. OB's replacement is Icosa Gallery (optional online feature; out of scope here).
* Keep `Missing` placeholders so references survive a round trip.

### 5.3 Videos

`TiltVideo.FilePath` is relative to the Media Library video folder. Play with AVFoundation and `VideoMaterial`. Persist paused, time and volume.

### 5.4 Media is referenced, not embedded

A `.tilt` moved to another device loses its images, models and videos unless the user copies `Media Library/` too.

* **Proposal:** mirror the TB/OB folder layout in the app container: `Documents/Media Library/{Models,Images,Videos}` (`App.cs:1779-1793`). Users can then copy OB media folders across directly.
* **Optional "self-contained" save:** add a private zip folder, for example `media/Images/<name>`, inside the `.tilt`. TB, OB and the Python toolkit open only named entries, so they ignore extra entries. VERIFY by loading such a file in OB.

### 5.5 Sharing / cloud (`Sharing/*`, `Poly/*`)

Google Drive backup (`DriveSync`), Poly upload and listing (`VrAssetService`, `PolySketchSet`), Sketchfab and YouTube are all Google-account-specific, and Poly is dead. Not needed for the data layer. Icosa Gallery upload/download is a possible later feature.

---

## 6. Swift design

### 6.1 Package layout

* **`TiltFormat`** (pure Swift: Foundation and Compression only; **no RealityKit**):
  * `TiltContainer` (zip in/out)
  * `SketchBinary` (`data.sketch`)
  * `SketchMetadata` (Codable + raw JSON)
  * `TiltDocument` (assembles the above)
  * `USDZPackager`, `GLBWriter`, `USDAWriter`

  Unit-test it with `swift test` on macOS. The dev Mac in this workspace runs macOS 13 (Darwin 22.6) and cannot build visionOS 26 targets, but it can build and test a plain Swift package if we avoid OS-26-only APIs.
* **`SketchCore`**: `SketchModel`, commands, `UndoStack`, selection and group logic, and conversion between the model and `TiltDocument`.
* **App target**: rendering, RealityKit/CompositorServices, document UI.

### 6.2 Codable metadata with unknown-key preservation

```swift
public struct Quat: Codable, Equatable, Sendable { public var x, y, z, w: Float
  public init(from d: Decoder) throws { var c = try d.unkeyedContainer()
    x = try c.decode(Float.self); y = try c.decode(Float.self); z = try c.decode(Float.self); w = try c.decode(Float.self) }
  public func encode(to e: Encoder) throws { var c = e.unkeyedContainer(); try c.encode(x); try c.encode(y); try c.encode(z); try c.encode(w) }
}
// SIMD3<Float> is Codable as [x,y,z] already, so use it for Vector3.

public struct TrTransform: Codable, Equatable, Sendable {
  public var translation: SIMD3<Float>, rotation: Quat, scale: Float
  public static let identity = TrTransform(translation: .zero, rotation: .init(x: 0, y: 0, z: 0, w: 1), scale: 1)
  public init(from d: Decoder) throws { var c = try d.unkeyedContainer()
    translation = try c.decode(SIMD3<Float>.self); rotation = try c.decode(Quat.self); scale = try c.decode(Float.self) }
  public func encode(to e: Encoder) throws { var c = e.unkeyedContainer()
    try c.encode(translation); try c.encode(rotation); try c.encode(scale) }
  public var isFinite: Bool { /* all components finite */ }
}

public struct Color32: Codable, Equatable, Sendable { public var r, g, b, a: UInt8
  public init(from d: Decoder) throws { var c = try d.unkeyedContainer()    // accepts 50 or 50.0
    func byte() throws -> UInt8 { UInt8(clamping: Int(try c.decode(Double.self))) }
    r = try byte(); g = try byte(); b = try byte(); a = try byte() }
  public func encode(to e: Encoder) throws { var c = e.unkeyedContainer(); try c.encode(r); try c.encode(g); try c.encode(b); try c.encode(a) }
}
public struct ColorF: Codable, Equatable, Sendable { public var r, g, b, a: Float /* [r,g,b,a] */ }

public struct SketchMetadata: Codable, Sendable {
  public var EnvironmentPreset: String?                 // keep property names == JSON keys
  public var AudioPreset: String?
  public var Authors: [String]?
  public var BrushIndex: [String]?                      // lowercase GUID strings; parse to UUID separately
  public var RequiredCapabilities: [String]?
  public var ThumbnailCameraTransformInRoomSpace: TrTransform?
  public var SceneTransformInRoomSpace: TrTransform?
  public var CanvasTransformInSceneSpace: TrTransform?
  public var ThumbnailCameraTransform: LegacyThumbnailXf?   // read-only legacy
  public var SchemaVersion: Int?
  public var Models: [TiltModels70]?                    // read-only legacy
  public var ModelIndex: [TiltModels75]?
  public var Images: [TiltImages75b]?                   // read-only legacy
  public var ImageIndex: [TiltImages75]?
  public var Mirror: MirrorData?
  public var GuideIndex: [Guides]?
  public var Palette: PaletteData?
  public var Lights: CustomLights?
  public var Environment: CustomEnvironment?
  public var SourceId: String?
  public var Set: [String]?                              // read-only legacy
  public var AssetId: String?
  public var Videos: [TiltVideo]?
  public var CameraPaths: [CameraPathMetadata]?
  public var ApplicationName: String?
  public var ApplicationVersion: String?
  // Open Brush
  public var Layers: [LayerMetadata]?
  public var LightIndex: [TiltLight]?
  public var TextWidgets: [TiltText]?
  public var SoundClips: [TiltSoundClip]?
  public var Portals: [TiltPortal]?
  public var GaussianCaptures: [TiltGaussianCapture]?
}
public struct TiltModels75: Codable, Sendable {
  public var FilePath: String?; public var AssetId: String?; public var InSet: Bool?
  public var PinStates: [Bool]?; public var Transforms: [TrTransform]?; public var RawTransforms: [TrTransform]?
  public var GroupIds: [UInt32]?; public var LayerIds: [Int]?; public var Subtrees: [String]?
  public var SplitMeshPaths: [String]?; public var NotSplittableMeshPaths: [String]?
}
public struct TiltImages75: Codable, Sendable {
  public var FileName: String?; public var FilePath: String?; public var AspectRatio: Float?
  public var PinStates: [Bool]?; public var TintStates: [Bool]?; public var Transforms: [TrTransform]?
  public var GroupIds: [UInt32]?; public var LayerIds: [Int]?
  public var TwoSidedFlags: [Bool]?; public var ExtrusionDepths: [Float]?; public var ExtrusionColors: [ColorF]?
  public var Opacities: [Float]?
}
// …Guides{Type: String, States:[{Transform, Extents, Pinned, GroupId, LayerId}]}, TiltVideo, CameraPath*, etc.
```

Robustness rules:
* **Lenient decoding.** Write a custom `init(from:)` per type that uses `try? decodeIfPresent` per field, so one malformed field does not lose the document. This mirrors Newtonsoft's handled errors.
* **Case-insensitive keys.** Use `JSONDecoder.keyDecodingStrategy = .custom` and map incoming keys to the canonical spelling through a lowercase lookup table.
* **Unknown keys.** Also parse the bytes into a `JSONValue` tree (an enum: object, array, number, string, bool, null). On save, start from that tree. Replace or remove every *known* key with freshly encoded values and leave unknown keys untouched. Apply the same rule to unknown keys inside array elements where practical: `ModelIndex`, `ImageIndex`, `Layers`, `LightIndex`.
* **Upgrades.** Port `MetadataUtils.VerifyMetadataVersion` exactly (§1.5). Convert legacy `Models`, `Images`, `Set`, `InSet` and `ThumbnailCameraTransform`. Drop non-finite transforms.
* **Encoding.** Use `.sortedKeys` off and `.prettyPrinted`, and never encode NaN or Inf (sanitise first). Write GUIDs as `uuid.uuidString.lowercased()`. Strip a UTF-8 BOM on read.

### 6.3 Streaming, zero-copy `data.sketch` reader and writer

```swift
/// Matches TB/OB on-disk layout when cpMask == 0b11. Do NOT use SIMD3/SIMD4 here: their stride is 16.
@frozen public struct ControlPoint: Equatable, Sendable {
  public var px, py, pz: Float
  public var qx, qy, qz, qw: Float
  public var pressure: Float
  public var timestampMs: UInt32
}
// static_assert at startup: MemoryLayout<ControlPoint>.stride == 36, littleEndian host

struct ByteReader {
  let buf: UnsafeRawBufferPointer; var at = 0
  mutating func need(_ n: Int) throws { guard n >= 0, at + n <= buf.count else { throw TiltError.truncated(at) } }
  mutating func u32() throws -> UInt32 { try need(4); defer { at += 4 }
    return UInt32(littleEndian: buf.loadUnaligned(fromByteOffset: at, as: UInt32.self)) }
  mutating func i32() throws -> Int32 { Int32(bitPattern: try u32()) }
  mutating func f32() throws -> Float { Float(bitPattern: try u32()) }
  mutating func bytes(_ n: Int) throws -> UnsafeRawBufferPointer { try need(n); defer { at += n }
    return UnsafeRawBufferPointer(rebasing: buf[at ..< at + n]) }
}

public enum SketchBinary {
  public static let sentinel: UInt32 = 0xC576_A5CD
  public static func read(_ data: Data) throws -> SketchStrokes {     // data may be an mmapped slice
    try data.withUnsafeBytes { raw in
      var r = ByteReader(buf: raw)
      guard try r.u32() == sentinel else { throw TiltError.badSketchSentinel }
      let version = try r.i32(); guard (5...6).contains(version) else { throw TiltError.unsupportedVersion(version) }
      _ = try r.i32()                                   // reserved
      let extraHeader = Data(try r.bytes(Int(try r.u32())))
      let n = Int(try r.i32()); guard n >= 0 else { throw TiltError.corrupt("numStrokes") }
      var strokes = [RawStroke](); strokes.reserveCapacity(min(n, raw.count / 40))
      for i in 0..<n {
        var s = RawStroke(index: i)
        s.brushIndex = try r.i32()
        s.color = SIMD4(try r.f32(), try r.f32(), try r.f32(), try r.f32())
        s.brushSize = try r.f32()
        s.strokeMask = try r.u32(); s.cpMask = try r.u32()
        var bits = s.strokeMask
        while bits != 0 {
          let bit = bits & (0 &- bits); bits &= bits &- 1          // lowest set bit, ascending
          switch bit {
          case 1 << 0: s.flags = try r.u32()
          case 1 << 1: s.scale = try r.f32()
          case 1 << 2: s.group = try r.u32()
          case 1 << 3: s.seed = try r.i32()
          case 1 << 4: s.layer = try r.u32()                        // Open Brush
          case 1 << 16:                                             // Open Brush ControlPointColors
            let blob = try r.bytes(Int(try r.u32()))
            if let co = try? ColorOverride(parsing: blob) { s.colorOverride = co }
            else { s.unknown.append(.blob(bit, Data(blob))) }          // keep raw if unparseable
          default:
            if bit & 0xFFFF != 0 { s.unknown.append(.word(bit, try r.u32())) }
            else { s.unknown.append(.blob(bit, Data(try r.bytes(Int(try r.u32()))))) }
          }
        }
        let nCP = Int(try r.i32()); let cpBytes = 4 * (7 + s.cpMask.nonzeroBitCount)
        guard nCP >= 0, nCP <= (raw.count - r.at) / cpBytes else { throw TiltError.truncated(r.at) }
        if s.cpMask == 0b11 {                                         // fast path: memcpy
          let src = try r.bytes(nCP * 36)
          s.points = Array(unsafeUninitializedCapacity: nCP) { dst, count in
            UnsafeMutableRawBufferPointer(dst).copyMemory(from: src); count = nCP }
        } else {
          s.points.reserveCapacity(nCP)
          for _ in 0..<nCP {
            var cp = ControlPoint(px: try r.f32(), py: try r.f32(), pz: try r.f32(),
                                  qx: try r.f32(), qy: try r.f32(), qz: try r.f32(), qw: try r.f32(),
                                  pressure: 1, timestampMs: 0)
            var b = s.cpMask
            while b != 0 { let bit = b & (0 &- b); b &= b &- 1
              switch bit { case 1: cp.pressure = try r.f32(); case 2: cp.timestampMs = try r.u32()
                           default: s.extraCPWords.append(try r.u32()) } }
            s.points.append(cp)
          }
        }
        strokes.append(s)
      }
      return SketchStrokes(version: version, extraHeader: extraHeader, strokes: strokes)
    }
  }
}
```

* **Writer.** A `ByteWriter` appends little-endian words to a `Data` that reserves `16 + Σ(40 + ext + 36·nCP)` bytes, then bulk-copies `[ControlPoint]`. Choose masks per §1.8. Re-emit unknown extensions in bit order so files we did not edit are byte-identical.
* **Streaming.** Memory-map the `.tilt` (`Data(contentsOf:options: .alwaysMapped)`). Because the entry is stored, `data.sketch` is just a slice, so parsing never copies the file. For very large sketches, a first pass can record only `(offset, nCP)` per stroke and decode points lazily or in parallel chunks. Writing goes to a temporary file through a buffered `FileHandle`, with CRC32 computed while streaming and the local header patched afterwards (the SharpZipLib approach).
* **Seed backfill.** Implement it as specified in §1.3 and test it against values generated in C#.

### 6.4 ZIP handling on Apple platforms

Foundation has no zip API. `AppleArchive` reads and writes `.aar` only. `NSFileCoordinator(.forUploading)` can zip a directory, but it uses deflate, adds no `tilT` header and gives no control over the layout.

| Option | License | Fit |
|---|---|---|
| **Own minimal zip codec (recommended)** | ours | Roughly 400 lines. Reader: find the EOCD by scanning the last 64 KiB + 22 bytes; parse the central directory; apply the prefix `delta`; support Stored and Deflate (raw DEFLATE through `Compression`'s `COMPRESSION_ZLIB`/`InputFilter`); verify CRC32 with a table-driven Swift implementation; on duplicate names, take the first. Writer: stored entries, CRC32, no data descriptor, no Zip64, optional 64-byte alignment for USDZ. One codec serves `.tilt`, USDZ and the embedded-media extension. |
| ZIPFoundation | MIT | Mature, SPM, supports in-memory archives. Probably does **not** correct the prefix delta (VERIFY), so the workaround is to open `Archive(data:)` on `data[16...]` (VERIFY the exact initialiser in the current release and whether visionOS is supported). That loses zero-copy for large files. |
| minizip-ng | zlib | C library; handles SFX/prepended data; heavier to integrate |
| marmelroy/Zip | MIT | File-level unzip only; unsuitable |

### 6.5 File management on visionOS

* **UTType.** We don't own the format, so declare an **imported** type. Do not conform to `public.zip-archive`, otherwise the Files app may offer to unzip it.
  ```xml
  <key>UTImportedTypeDeclarations</key><array><dict>
    <key>UTTypeIdentifier</key><string>com.google.tiltbrush.tilt</string>   <!-- VERIFY no existing system/registered id -->
    <key>UTTypeDescription</key><string>Tilt Brush Sketch</string>
    <key>UTTypeConformsTo</key><array><string>public.data</string><string>public.content</string></array>
    <key>UTTypeTagSpecification</key><dict>
      <key>public.filename-extension</key><array><string>tilt</string></array>
      <key>public.mime-type</key><array><string>application/vnd.google-tiltbrush.tilt</string></array>  <!-- TiltFile.cs:43 -->
    </dict></dict></array>
  ```
  `extension UTType { static let tiltSketch = UTType(importedAs: "com.google.tiltbrush.tilt") }`. Add `CFBundleDocumentTypes` with `LSHandlerRank = Alternate`, `LSSupportsOpeningDocumentsInPlace = YES` and `UIFileSharingEnabled = YES`, so `Documents/` (sketches and Media Library) is visible in Files. Directory-form `.tilt` cannot share the UTType; accept it through `.fileImporter` with `.folder` and detect it.
* **Document model.** A painting app that is mostly an immersive space fits a **custom sketchbook** better than `DocumentGroup`. Use `Documents/Sketches/*.tilt` (local, or the iCloud ubiquity container `Documents/`), add `.fileImporter`/`.fileExporter`/`ShareLink` for external files, and handle `onOpenURL` for "Open in". `ReferenceFileDocument` would work, but `snapshot()` copies the whole stroke set (TB also snapshots on the main thread, then writes on a worker, `SaveLoadScript.cs:372-423`).
* **Saving.** Build the snapshot on the main actor (strokes are value types, so the copy is cheap copy-on-write), encode and zip off-main, and write atomically to a temporary file in the same directory followed by `FileManager.replaceItemAt`. Run the whole write under `NSFileCoordinator` when the file is in iCloud. Security-scoped URLs from Files need `startAccessingSecurityScopedResource()`, and recents need bookmarks.
* **iCloud.** Use the ubiquity container (`FileManager.url(forUbiquityContainerIdentifier:)`). List with `NSMetadataQuery` (`NSMetadataQueryUbiquitousDocumentsScope`). Download placeholders with `startDownloadingUbiquitousItem`. Resolve conflicts with `NSFileVersion`. Enable Media Library sync only on opt-in, because it can be large.
* **Autosave.** TB writes rolling autosaves to an `Autosave/` folder N seconds after each change (`SaveLoadScript.cs:675-792`). Do the same, and also autosave on `scenePhase == .background`, because visionOS can suspend the app at any time.
* **Thumbnails.** A Quick Look Thumbnail extension (`QLThumbnailProvider`) can return `thumbnail.png` straight from the stored zip entry (VERIFY that thumbnail extensions are supported on visionOS). The in-app sketchbook reads only the thumbnail plus small metadata fields, both of which are byte-range reads.
* **License.** TB and OB are Apache-2.0. Ported format code is a derivative work, so keep the NOTICE and attribution.

---

## 7. Compatibility goals and test plan

**Goals**
1. Load every TB file from v7.0 onward and every current OB file, including the directory form, `main.json`, legacy metadata keys, missing seeds, unknown extensions and duplicate `thumbnail.png`.
2. Save files that OB (desktop/Quest) and TB 23/24 open with no warnings (§1.8 checklist). Round-trip unknown OB data losslessly.
3. For a file we loaded but did not edit, a re-save produces a byte-identical `data.sketch` and JSON-equivalent metadata.

**Fixtures**
* `Support/Sketches/Intro/*.tilt` (2 files).
* `Support/Sketches/PerfTest/*.tilt`: 35 files, one or more per brush (Bristles … Wire). Gives per-brush coverage.
* `Support/Sketches/Promoted/*.tilt`: 11 large real sketches, including Van_Gogh_Wheatfield and TiltMech. Gives performance and variety.
* `Assets/Scripts/Export/Tests/OneStroke.tilt`.
* `Assets/Resources/EmbeddedSketches/{Credits.tilt,NoodlesCabin.tilt}`: directory form, with each subfile stored as `*.bytes`. Also `Empty/Empty.tilt.bytes`.

These blobs are **not** in the local sparse clone (`blob:none` partial clone with a narrow sparse set). Fetch them with `git -C tb-src sparse-checkout add /Support/Sketches /Assets/Scripts/Export/Tests /Assets/Resources/EmbeddedSketches`, and check `.gitattributes` for LFS first.

OB fixtures to author in Open Brush or download from Icosa Gallery: layers including a deleted layer, per-point colours, a text widget, a punctual light, an image with opacity, a model subtree, OB-only brushes. Keep them under `Tests/Fixtures/OpenBrush/`.

**Tests** (Swift Testing, in the `TiltFormat` package)
1. **Container.** Parse the header for all fixtures; assert the prefix delta (expected 16; this settles the VERIFY in §1.1); entry list and order; CRCs; duplicate-name handling; directory form; corrupt cases (bad sentinel, truncated EOCD, entry past EOF).
2. **Binary.** For each fixture, check that the bytes consumed equal the entry size, and that every stroke's brush index is within `BrushIndex`. Run golden summaries (stroke count, CP count, mask histogram, first and last timestamps) against a reference dumper. Write that dumper as ~150 lines of Python 3, independent of the toolkit, and run it with `python3 -I` on the fixtures to produce JSON goldens.
3. **Round trip.** Read → write gives an identical `data.sketch`. Metadata read → write → read gives a deep-equal model plus identical unknown keys.
4. **Upgrade.** Synthetic metadata for each legacy era (v7.0 `Models`, 7.5b `Images`, `Set`/`InSet`, `ThumbnailCameraTransform`, hashed guide names, SchemaVersion 0/1) produces the expected upgraded result.
5. **Seed backfill.** Compare with values produced by a short C# program run under Mono or .NET Framework semantics.
6. **Fuzzing.** Mutate fixtures (bit flips, truncation, huge counts). The reader must throw, never crash or over-allocate.
7. **Coordinates.** Check the Unity → RealityKit conversion of points and quaternions, the layer/scene/room composition, and camera knots converted room → canvas → room.
8. **Performance.** Parse the largest promoted sketch from mmap; record time and peak memory in CI and on device; set a budget (for example, < 150 ms for 1M control points; VERIFY on hardware).
9. **Interop (manual, each release).** Open our saved files in OB desktop and Quest and in TB 24 (open-source build). Open OB-saved files in our app. Load exported USDZ in Quick Look on visionOS and iOS, and exported GLB in Blender and three.js.

---

## 8. Risks and open questions

1. **Zip prefix offsets** (§1.1). Libraries that assume absolute offsets will fail on real `.tilt` files. Mitigated by our own codec and the delta test.
2. **Layer index semantics** in OB when layers were deleted (§1.6). Write compact indices; test against OB.
3. **Unknown or forward fields.** OB is still adding fields (Portals, GaussianCaptures, image extrusion). Many have no version notes, and the enum encodings for `LightType`/`TextWidgetMode` are unverified. Preserving raw JSON and binary extensions is essential.
4. **Brush GUID coverage.** OB adds brushes, and TB's experimental brushes exist too. Unknown GUIDs must round-trip and render as placeholders. The brush catalogue (owned by the brush report) needs the supersede chain.
5. **Media portability.** Media is referenced, not embedded. Needs the Media Library layout, missing-media placeholders, and the optional embedded-media extension.
6. **Seed backfill fidelity** depends on .NET hash quirks. It only affects old files and random brushes.
7. **Camera path space quirk.** Knots are in room space. If this is handled wrongly, paths jump when the scene transform differs.
8. **Memory.** TB's unbounded undo keeps erased geometry resident. We need a cap or memory budget and `historyTrimmed` disposal; check this against Vision Pro memory limits.
9. **USDZ fidelity.** No vertex colours through `UsdPreviewSurface`; additive and animated brushes degrade. Hand-authored MaterialX support in RealityKit needs verification.
10. **API claims marked VERIFY**: ModelIO `.usdz` export; RealityKit entity export; `TextureResource(image:)`; ZIPFoundation prefix handling and initialisers; GLTFKit2 export; QL thumbnail extensions on visionOS; `opacityThreshold` in RealityKit.
11. **Toolchain.** The local Mac runs macOS 13 and cannot build visionOS 26. Keep `TiltFormat` portable so it can be developed and tested there, and do app builds on newer hardware or CI.
