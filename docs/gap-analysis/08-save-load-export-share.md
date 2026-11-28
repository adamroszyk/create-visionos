# 08. Save, load, undo commands, export, sharing, playback and sample content (prefix `SAV`)

Analyst scope: `Save/**`, `SketchMemoryScript.cs`, `SketchBinaryReader.cs`, `JsonGlue.cs`, `Sketch/**`, `Tasks/**`,
`Commands/**`, `Export/**`, `Sharing/**`, `Poly/**`, `Playback/**`, `Gif Creation/**`, `ScreenshotManager.cs`, sample content and
`Support/Python`. Upstream pinned at commit c5fb867. Plume at the working tree of 2026-10-09.

Path legend (to keep the tables readable):

| Short | Full path |
|---|---|
| `U/` | `TiltBrush/Assets/Scripts/` (upstream) |
| `UA/` | `TiltBrush/Assets/` (upstream, for `.unity`, `.asset`, `ThirdParty`, `Resources`) |
| `TF/` | `plume-visionos/Packages/PlumeCore/Sources/TiltFormat/` |
| `SM/` | `plume-visionos/Packages/PlumeCore/Sources/SketchModel/` |
| `PR/` | `plume-visionos/Packages/PlumeRender/Sources/PlumeRender/` |
| `APP/` | `plume-visionos/App/Plume/` |
| `SPEC` | `plume-visionos/docs/specs/app-model-persistence-spec.md` |

Every `Main.unity` value below is in `UA/Scenes/Main.unity`. `docs/03-roadmap.md` does not exist in the repo (CLAUDE.md and
CONTEXT.md refer to it), so task IDs quoted here (`SKB-05`, `EXP-02`, ...) are the ones in `SPEC` section 8.

---

## 1. Upstream scope

### 1.1 Files, container and metadata

**Location of user data** (`U/App.cs:1607-1830`). `UserPath()` = `<Documents>/Tilt Brush` (Windows/Mac/Linux), `/sdcard/Tilt Brush`
(Android), `persistentDataPath/Tilt Brush` (iOS). Subfolders: `Sketches/` (`UserSketchPath`, :1795), `Sketches/Autosave/`
(:1799), `Exports/` (`UserExportPath`, overridable by `Config.m_ExportPath`, :1807), `Snapshots/` (:1815), `Videos/`, `VRVideos/`,
`Media Library/{Models,Images,Videos}` (:1779-1793, README copied from `Resources/MediaLibraryReadme.txt`), config `Tilt Brush.cfg`.

**`.tilt` container** (`U/Save/TiltFile.cs`):
- 16-byte header `{u32 0x546C6974 "tilT", u16 headerSize=16, u16 headerVersion=1, u32, u32}` followed by a ZIP written with
  compression level 0 (method Stored) and Zip64 off (`:32-54, 94-97`). Zip offsets are relative to byte 16 (the zip starts after
  the header).
- Entries, in write order: `thumbnail.png`, optional hi-res PNG written under the *same* name `thumbnail.png` (a duplicate entry;
  `FN_HI_RES = "hires.png"` is never used; capture is off by default, `Main.unity:27304-27305`), `data.sketch`, `metadata.json`
  (`U/Save/SketchSnapshot.cs:173-207`). Legacy `main.json` is read as a fallback (`U/Save/SaveLoadScript.cs:448-455`).
- Directory form (`name.tilt/` containing the same files) is read and written depending on `DevOptions.PreferredTiltFormat`
  (Zip / Directory / Inherit) (`TiltFile.cs:69-76, 245-268, 299-305`). Validity of a directory = `metadata.json` + `data.sketch` +
  `thumbnail.png` exist.
- `AtomicWriter` writes `<path>_part`, renames the existing target to `<path>_previous`, renames `_part` to the target, deletes
  `_previous`; rollback on dispose (`:58-224`, commit `:157-176`).
- MIME `application/vnd.google-tiltbrush.tilt`, thumbnail `image/png` (`:42-43`).

**`data.sketch`** (`U/Save/SketchWriter.cs`). Sentinel `0xC576A5CD`, version 5 written, 5-6 accepted (`:88-93`); header = sentinel,
version, reserved 0, `u32 extraSize` + bytes; `i32 numStrokes`; each stroke: `i32 brushIndex, 4xf32 colour, f32 size, u32
strokeExtMask, u32 cpExtMask`, then one 4-byte word per set bit in `0xFFFF` (Flags=1, Scale=2, Group=4, Seed=8) and one
`u32 length + bytes` blob per set bit in the high half, then `i32 numCP` and `numCP x (3f pos, 4f quat, + one 4-byte word per CP
extension bit: Pressure=1, Timestamp=2)` = 36 bytes with the standard mask (`:15-93, 150-223, 278-427`). The writer always sets
`Flags|Seed`, adds `Scale` if `brushScale != 1` and `Group` if group != None; no layer and no per-point-colour extension
(those are Open Brush additions that Plume reads and writes). Old files lacking `Seed` get `seed = f(index, brushGuid.GetHashCode(),
colour.GetHashCode(), size.GetHashCode())` with multiplier 397 (`:321-331`). Strokes are written in `m_MemoryList` order (head
timestamp ascending); on load, if any stroke head timestamp is lower than its predecessor the list is sorted and the console says
"Bad timing data detected. Please re-save." (`:252-263`). Erased strokes are skipped; if an erased stroke was the lead of an undo
group the next stroke loses `IsGroupContinue` (`EnumerateAdjustedSnapshots`, `:118-143`).

**`metadata.json`** (`U/Save/SketchMetadata.cs`, `MetadataUtils.cs`). `kSchemaVersion = 2` (`SketchMetadata.cs:604`). Fields:
`EnvironmentPreset` (GUID), `AudioPreset`, `Authors[]`, `BrushIndex[]` (GUIDs; written through `GetForcePrecededBy` which
downgrades each brush to its oldest `looksIdentical` ancestor, `SketchSnapshot.cs:157-169, 192`), `RequiredCapabilities[]`,
`ThumbnailCameraTransformInRoomSpace`, `SceneTransformInRoomSpace` and `CanvasTransformInSceneSpace` (only written when not
identity), `SchemaVersion`, `ModelIndex[]`, `ImageIndex[]`, `Videos[]`, `Mirror`, `GuideIndex[]`, `Palette.Entries` (alpha forced
255), `Lights`, `Environment`, `CameraPaths[]`, `SourceId`, `AssetId`, `ApplicationName`, `ApplicationVersion`. Upgrade pipeline
`VerifyMetadataVersion` (`MetadataUtils.cs:213-318`): legacy `Set` to `ModelIndex[].InSet`, schema 0 to 1 (pin/tint/group defaults,
Poly models unpinned), 1 to 2 (`InSet` becomes an identity `RawTransforms` entry). Widget arrays are sorted by translation
(`dot(t, (65536, 256, 1))`, `MetadataUtils.cs:43-49`) and groups renumbered consecutively by `GroupIdMapping`
(`U/Sketch/GroupManager.cs:106-119`). Load refuses a file whose `RequiredCapabilities` are not in the (empty) `PlaybackCapabilities`
enum (`SaveLoadScript.cs:539-550`, `U/Playback/IScenePlayback.cs:19-24`). Metadata is serialized with a compact-array JSON writer
and trailing newline (`U/JsonGlue.cs:14-120`).

**Platform switches** (`UA/PlatformConfigPC.asset`, `UA/PlatformConfigMobile.asset`, lines 20-32, class `U/PlatformConfig.cs`):

| Setting (lines 20-35 of each asset) | PC | Mobile (Quest) |
|---|---|---|
| `MemoryWarningVertCount` | 2147483647 | 1000000 |
| `EnableAutosave` | 1 | 0 |
| `QuickLoadMaxDistancePerFrame` | 40 | 4 |
| `EnableExportGlb / Json / Fbx / Usd` | 1 / 1 / 1 / 1 | 1 / 0 / 0 / 0 |
| `MaxSnapshotDimension` | 16000 | 4096 |
| `EnableExportMemoryOptimization` | 1 | 1 |

`Main.unity:3265` `m_EnableGlbVersion2: 1` (GLB is glTF 2.0), `:3264` `m_EnableReferenceModelExport: 1`, `:3257`
`m_AutosaveRestoreEnabled: 0` (crash restore ships OFF).

### 1.2 Save flow (`U/Save/SaveLoadScript.cs`, `SketchSnapshot.cs`)

1. `Save` command (`SketchControlsScript.cs:3506-3535`): disk check (`FileUtils.HasFreeSpace`, **500 MB** minimum, `FileUtils.cs:33`;
   the implementation only exists for Windows and Android and returns true elsewhere, `:149-186`), deselect any selection (so the
   selection canvas is baked; pushed on the undo stack), regenerate the thumbnail from the last thumbnail pose
   (`GenerateReplacementSaveIcon`, `:3391`), then `SaveOverwrite()`. `SaveNew` (`:3536-3547`) always writes `Untitled_N.tilt`; a
   bounding-box thumbnail is used when `iParam1 == 1` (`GenerateBoundingBoxSaveIcon`, `:3448-3476`).
2. `SaveLow` (`SaveLoadScript.cs:350-370`) refuses when disk is low, aborts any autosave, remembers the target as `m_LastSceneFile`.
3. `ThreadedSave` (`:372-423`): cancel Drive transfers for the file, build a `SketchSnapshot` (time-sliced: strokes are copied with
   `GetCopyForSaveThread` in slices of `kNanoSecondsPerSnapshotSlice = 250` (the code divides by 1e6, so it is 250 microseconds per
   frame), app state `Saving`), capture icons, then write on a worker thread (`Future<string>`), then update `LastThumbnail_SS`, the
   saved-stack-count baseline (`SetLastOperationStackCount`) and the initial sketch pose, notify `SketchCatalog`.
4. UX: new file shows "Added to Sketchbook!" at the brush hand; overwrite shows "Saved!" plus a sound; errors show "Failed to save
   sketch" (`NotifySaveFinished`, `:426-446`). `Save` is available only if the file is valid and saving is allowed and (the world
   pose differs from the saved pose, or there are visible changes and `IsMemoryDirty()`); `Save` forces `SaveNew` when the source is
   read-only (`SketchControlsScript.cs:4225-4244`; `SaveOverwriteOrNewIfNotAllowed`, `SaveLoadScript.cs:279-294`).
5. Naming: `Untitled_<n>` with a per-session counter that starts at 0 and probes up to 9999 (`:238-255`); `Tiltasaurus_<prompt>[_<n>]`
   (`:258-277`); files copied in from outside get ` (xxxx-xxxx)` (last 8 hex digits of the file's MD5) inserted before `.tilt`
   (`:49-78`, `U/App.cs:1303-1342`); `HumanName` = file name without suffix and extension (`DiskSceneFileInfo.cs:132-148`). There is
   **no rename** and **no sketch folders** in upstream: the sketchbook is one flat list.
6. `SketchHasChanges()` (`SketchControlsScript.cs:4296-4306`) = visible strokes, changed environment, changed lights, or any active
   model, stencil, image, video or camera-path widget. "New sketch" is only available when this is true (`:4260`). Loading from the
   sketchbook when `IsMemoryDirty()` shows a "save?" popup (`LoadConfirmUnsaved`, `:4037-4046`; buttons `GUI/SaveAndConfirmButton.cs`).

### 1.3 Autosave (`SaveLoadScript.cs:144-150, 675-803`)

- Enabled iff not previously failed, `PlatformConfig.EnableAutosave` and not `Flags.DisableAutosave`.
- Timer `m_AutosaveTriggerSeconds = 3` (`Main.unity:27300`). `SketchChanged()` (operation-stack change) resets it; `Update()` also
  resets it every frame while the main pointer is creating a stroke, and only while `AppState == Standard`. An in-flight autosave
  is aborted when anything changes.
- The coroutine builds a snapshot (no icon capture; thumbnail = static `m_AutosaveThumbnail` PNG; the thumbnail camera is still set
  to `ReasonableThumbnail_SS` so a later quick-save frames correctly), writes it on a worker thread to `m_AutosaveFileInfo` (the
  same file for the whole session). Any write error sets `m_AutosaveFailed` (autosave stays off until restart) and shows "Error
  with autosave! Autosave disabled."
- File name `Autosave_{0:yyyy-MM-dd_HH-mm-ss}.tilt` (start time of the session), ring of `m_AutosaveFileCount = 5` (`Main.unity:27301-27302`):
  `NewAutosaveFile()` (called from `ClearMemory`, intro completion and loading, `SketchMemoryScript.cs:591`, `App.cs:899,1419`)
  deletes the oldest files so that 4 remain, then targets the new name.
- Restore marker: an empty file `Sketches/Autosave/AutosaveRestore` is created after the first autosave and deleted after a
  successful save, New, or load (`App.cs:357-377, 1811`). On start, if `Config.m_AutosaveRestoreEnabled` (0 in the shipped scene) and
  the marker exists, the newest autosave is copied to a new `Untitled_N.tilt` and a hint is shown (`App.cs:619-630`).

### 1.4 Load flow (`SaveLoadScript.cs:513-646`, `SketchControlsScript.cs:3478-3504`)

`LoadSketch` clears disco mode, widgets, camera paths, resets the grabbed pose, then `SaveLoadScript.Load`: validate header; read
metadata (a JSON error only logs a warning and reports "Suggest re-saving"); refuse unknown `RequiredCapabilities`; look up
`EnvironmentPreset` and start a forced scene transition (custom environment + `Lights` applied if present); `App.Scene.Pose =
SceneTransformInRoomSpace` (canvas transform is ignored unless experimental); `LastThumbnail_SS = inverse(scenePose) *
ThumbnailCameraTransformInRoomSpace`; read strokes with each `BrushIndex` mapped through `GetForceSupersededBy` (follow
`m_SupersededBy` while `m_LooksIdentical`, `:498-506`); `ClearRedo()` + `ClearMemory()` (not additive); then models, guides
(stencils), lights, palette (even when null), images and videos (not for Poly files), mirror (symmetry widget), camera paths.
Media widgets are created afterwards behind an overlay. Strokes are then **played back** (section 1.6). A loaded sketch is
auto-simplified if its weighted control-point count exceeds the quality target (`QualityControls.AutoAdjustSimplifierLevel`,
`U/QualityControls.cs:384-413`, called at `SketchWriter.cs:264`). `New Sketch` (`SketchControlsScript.cs:4180-4222`) runs `ClearMemory`
(stack, redo, groups, tilt meter, autosave rotation, sketch clock = 0, `LastThumbnail_SS = null`), destroys widgets, resets
symmetry and, if lights/environment changed, the preset.

Opening from outside (`U/App.cs:1303-1342`): a request queue fed by `Config.m_SketchFiles` (`:606-616`), the local HTTP endpoint
`/load?<path>` (`:566-578`, PC only) and the `tiltbrush://remix/<assetId>` protocol (Poly). A file outside `Sketches/` is copied
there with the MD5 suffix before loading "to discourage saving to gallery, which would strip attribution" (:1322-1329).

### 1.5 Thumbnails ("save icons")

- `SaveLoadScript.cs:117-138, 217-218`: icon render texture **256 x 256** ARGB32 (`m_SaveGifWidth/Height = 256`,
  `Main.unity:27308`); optional hi-res 1920x1080 and a 5-frame orbit gif icon (`m_SaveGifTextureCount = 5`, must be odd) exist but
  both capture flags are 0 (`Main.unity:27304-27305, 27310`). `SketchSnapshot.CreateSnapshotIcons` renders through the save-icon
  camera and encodes PNG RGB24 (`ScreenshotManager.SaveToMemory`, `ScreenshotManager.cs:403-428`).
- Camera pose, in order: last thumbnail pose `LastThumbnail_SS` (stored scene-relative; recomputed on load); else
  `GenerateBestGuessSaveIconTransform` (`SketchControlsScript.cs:3412-3446`): camera at the head, looking at the centre of the bounds
  of the first and last control points of the last `m_NumStrokesForSaveIcon = 50` strokes (`Main.unity:27268`), or at the models if
  there are no strokes; the `SaveNew(1)` variant `GenerateBoundingBoxSaveIcon` puts the camera at the canvas bounds centre, identity
  rotation, backed off along -Z by `(max(w,h)/2) * tan(fov/2) * 1.375` (:3448-3476).
- The user can move the camera with the Save Icon tool (`U/Tools/SaveIconTool.cs`, `CameraRigState` keeps the roll of the
  auto-orient joint so portrait/landscape survive).
- Sketchbook reads `thumbnail.png` into a 128x128 RGB24 mipmapped texture (`FileSketchSet.cs:28-41, 78`), 3 icons per frame
  (`ICON_LOAD_PER_FRAME`, :25), with the authors list from metadata.

### 1.6 Sketch catalog, sets and deletion

`SketchCatalog` (`U/Save/SketchCatalog.cs:19-80`) owns four `SketchSet`s: User (`FileSketchSet`), Curated and Liked (`PolySketchSet`),
Drive (`GoogleDriveSketchSet`). `FileSketchSet` enumerates `*.tilt` files and `*.tilt` directories with a valid header, sorts by last
write time **newest first** (`CompareTo`, `:148-150`; directories use `data.sketch` mtime, `DiskSceneFileInfo.cs:107-125`), and watches
the folder with a `FileSystemWatcher` (create/delete/change; one add per frame, `:263-367`). Delete is a hard `File.Delete` or
`Directory.Delete` after a popup (`DiskSceneFileInfo.cs:161-188`, `SketchControlsScript.cs:3815-3822`). Read-only infos (embedded
Credits, Drive, Poly) cannot be overwritten (`SceneFileInfo.ReadOnly`, `DiskSceneFileInfo.cs:79`).

### 1.7 Undo stack and commands (`U/SketchMemoryScript.cs`, `U/Commands/*`)

- Two stacks of `BaseCommand` (`SketchMemoryScript.cs:69-71`). `PerformAndRecordCommand` (`:289-309`): `ClearRedo()` (dispose all redo
  commands), pop the top while it accepts the new command in `Merge` (cascading downwards), run `Redo()` of the **original** command
  only, push the survivor; `discardIfNotMerged` disposes a command nobody absorbed. `RecordCommand` (`:313-325`) is the same without
  executing (the effect already happened: live strokes). `StepBack`/`StepForward` (`:674-686`). The stack is unbounded.
- `BaseCommand` (`BaseCommand.cs:27-113`): children; `Undo()` = children reversed then self; `Redo()` = self then children; `NeedsSave`
  (any child); `IsNoop` (only `SwitchEnvironmentCommand`); `Merge` base = swallow no-ops; `Dispose` (children reversed).
- Dirty check `IsMemoryDirty` (`:198-210`): compare stack depth with the depth at last save/load; if different, look at the commands
  above (or on the redo stack below) the baseline and return true if any `NeedsSave`.
- Input (`SketchControlsScript.cs:1337-1412`): undo/redo are ignored while a stroke is being created, while the matching hand is grabbing the world
  (undo: wand hand, redo: brush hand), while Activate is held, during a selection toss animation, while the UI blocks and while the
  gaze panels are hidden (`CanUndo`/`CanRedo`, `:1391-1408`); hold repeats after
  `m_UndoRedoHold_DurationBeforeStart = 0.5 s` every `m_UndoRedoHold_RepeatInterval = 0.15 s` (`Main.unity:27260-27261`).
  Erase batches: strokes queued by the eraser are deleted at end of frame as one parent command per frame (`SketchMemoryScript.cs:238-268`).
- Repaint: `MemorizeStrokeRepaint` queues `RepaintStrokeCommand`s under one parent per frame (`:483-507`).
- The 29 files and their semantics are tabulated in section 2.2.

### 1.8 Playback (`U/Playback/*`, `SketchMemoryScript.cs:731-770`, `App.cs:918-973`)

- On load, strokes are replayed through the brush pointers. Default mode `Distance` (`Main.unity:27221`): `ScenePlaybackByStrokeDistance`
  consumes `metersRemaining += MetersPerSecond * dt` where `MetersPerSecond = m_DefaultSketchLoadSpeed (54, Main.unity:27229) *
  0.1 = 5.4`, clamped to `QuickLoadMaxDistancePerFrame` (40 PC / 4 Quest); a control point is "ready" when the stroke-local distance from the
  last point (divided by `brushScale`) can be paid (`ScenePlaybackByDistance.cs:20-140`). Brushes flagged `m_PlayBackAtStrokeGranularity`
  (the hull brushes) and quick-load draw whole strokes (`:34`).
- Quick load: holding the Panic (trigger) command during load switches to state `QuickLoad`, fades to black, pauses rendering and
  finishes (`App.cs:1371-1415, 960-973, 1118-1140`). `SpeedUpMemoryDrawingSpeed` (x1.25) exists but nothing calls it.
- `ScenePlaybackByTimeLayered` (timestamps; supports scrubbing back by un-rendering strokes whose tail > t) exists but is unreachable
  because the shipping `m_DefaultSketchPlaybackMode` is `Distance`.
- `StrokePlayback.Update` drops simplified control points when the auto-simplifier level > 0 (`StrokePlayback.cs:83-86`).

### 1.9 Export (`U/Export/*`, `UA/ThirdParty/GlTF/*`)

- Entry: `Export.ExportScene()` (`Export.cs:88-204`). Creates `Exports/<SketchName>[_n]/` and one subfolder per format
  (`<fmt>[_n]/<name>.<fmt>`, `MakeExportPath` `:36-44`); shows a progress overlay; writes `README.url` (Quest: `README.txt`) pointing at
  a Google Doc. Formats (with PC / Quest switches from `PlatformConfig`): `json` (raw), `fbx` (`FBX_SUPPORTED`), `usd`
  (`USD_SUPPORTED`), experimental-only `wrl`, `stl`, `obj` (via FBX SDK, "never tested"), and `glb` always (extension `glb`, or `glb1`
  if `m_EnableGlbVersion2` is false; `:176-194`, called with `doExtras: false, includeLocalMediaContent: true`).
- Collection (`ExportCollector.GetExportPayload`, `ExportCollector.cs:39-102`): environment, lights (`unityLight.color * intensity`), brush
  meshes, model meshes, image quads, "empty xforms" for things that cannot be exported. Brush meshes come from `ExportMainCanvas()`
  (`ExportUtils.cs:448-471`): all strokes with `IsGeometryEnabled` on the main or selection canvas whose brush has `m_AllowExport`
  (all 85 brush assets have it `= 1`), split by group, then by brush GUID, then packed into `GeometryPool`s of at most **65,534
  vertices** (strokes above that are dropped with a warning; `ToGeometryBatches`, `:189-231`). Names: node
  `brush_<DurableName>_g<group>_b<batch>`, unique `<DurableName>_<guid>_<group>_i<batch>` (`ExportCollector.cs:238-285`).
- Basis and units (`ExportUtils.cs:493-527`, `U/Util/AxisConvention.cs:22-82`): `exportUnitsFromAppUnits = 0.1` (decimetres to metres,
  `ExportUtils.cs:266`). `AxisConvention.GetFromUnity(dst)` builds a matrix whose columns are `dst.right, dst.up, dst.forward`:
  `kGltf2` right (-1,0,0), up (0,1,0), forward (0,0,1) = diag(-1,1,1); `kUsd` forward (0,0,-1) = diag(1,1,-1); `kFbxAccordingToUnity`
  = diag(-1,1,1); `kStl` and `kVrml` right (1,0,0), up (0,0,1), forward (0,-1,0) = (x,y,z) to (x,-z,y) (a proper rotation). When the
  basis has negative determinant (glTF, USD, FBX) the exporter swaps triangle indices 1 and 2 (`ReverseTriangleWinding`, `:576-590`);
  normals use the same basis matrix because mirror and winding flip cancel (`:524`). Colours are written as the stroke's Color32
  vertex colours **unconverted (sRGB bytes)** in glTF; the FBX and USD paths convert to linear (`ExportFbx.cs:128-135`, `ExportUsd.cs:279-281,319`).
- **glTF 2.0 / GLB** (`ExportGlTF.cs`, `GlTF_Material.cs`, `GlTF_Globals.cs`, `GlTF_Attributes.cs`):
  - `asset { generator "Tilt Brush <version>.<buildstamp>", version "2.0" }` (`ExportUtils.cs:260`, `GlTF_Globals.cs:672-676`);
    `extensionsUsed ["GOOGLE_tilt_brush_material"]` only (no `KHR_materials_unlit`, no other extension anywhere in the repo);
    GLB chunking 4-byte aligned (`GlTF_Globals.cs:746-800`).
  - One material per brush: `name`, `extensions.GOOGLE_tilt_brush_material.guid`, `alphaMode` (None to OPAQUE, AlphaMask to MASK,
    Additive and AlphaBlend both to BLEND), `alphaCutoff` from float param `Cutoff`, `doubleSided: true` when the brush has culling off,
    and `pbrMetallicRoughness` only if the brush has MainTex or BumpMap: `baseColorTexture`, `metallicFactor 0`, `roughnessFactor =
    1 - Shininess`, `normalTexture` (`GlTF_Material.cs:164-236`).
  - Attributes: `POSITION`, `NORMAL` (renamed `_TB_UNITY_NORMAL` when the layout's normal semantic is Position, i.e. particle
    brushes), `COLOR_0` UNSIGNED_BYTE normalized, `TANGENT`, `TEXCOORD_n` (non-2-component or non-UV channels get the `_TB_UNITY_`
    prefix; a conforming `TEXCOORD_0` VEC2 duplicate is added for UV semantics), timestamps as `_TB_TIMESTAMP` (`GlTF_Attributes.cs:20-130`;
    `texcoord2 = (headTime, tailTime, interpolated)` seconds, appended when `UserConfig.Export.ExportStrokeTimestamp`, default true,
    `ExportUtils.cs:147-183`, `U/UserConfig.cs:169-173`).
  - Scene graph: brush meshes as flat nodes, or under `group_<id>` nodes for glTF 2 and `id != 0` (`ExportGlTF.cs:192-200`); meshes are shared per
    `GeometryPool`; model meshes get a `model_<name>_<n>` parent; image quads use `PbrTransparent` material; unexportable media become
    empty nodes (`empty_<name>_<i>`).
  - **Textures are not embedded.** `GlTF_Image` writes a `uri` (`GlTF_Image.cs`); brush textures are `http(s)://www.tiltbrush.com/shaders/...`
    URIs when `AllowHttpUri` is true, which is the case for the default GLB export (`ExportGlTF.cs:72-82`, comment at `Export.cs:184-186`);
    only Sketchfab uploads set `selfContained: true` and copy textures next to the file.
  - `SetExtras` (scene `extras` `TB_EnvironmentGuid`, `TB_SkyColorA/B`, `TB_FogColor`, ...) runs only when `doExtras` is true, and the
    GLB export passes false (`ExportGlTF.cs:119-122, 168-189`; `Export.cs:187-190`).
- **FBX** (`ExportFbx.cs`, Autodesk FBX SDK): binary `FBX201400` by default (`UserConfig.cs:157-167`), system unit metre, x axis negated,
  per-group nodes, linear vertex colours, a simplified albedo `ExportTexture` per brush for DCC tools, `RequiredToolkitVersion` property.
- **USD** (`ExportUsd.cs`, USD.NET): `/Sketch/Strokes/Group_<id>/{Geom,Curves}/<Brush>_<n>`: a `BrushSample` mesh (extra `brush` GUID and
  `stroke:` offsets/counts/start and end times per stroke) **and** a linear `BasisCurves` with per-knot time and pressure, normals from
  control-point orientation and linear colours; `ExportMaterialSample` networks with brush params as inputs; models are referenced
  and instanceable under `/Sketch/Models` (`:36-103, 289-340, 512-584, 690-882`).
- **Raw JSON** (`ExportRaw.cs`): strokes with base64 vertex/normal/uv/colour/tangent/triangle arrays, x flipped and winding reversed, plus
  the brush table. PlatformConfig comment: "not very useful any more" (`PlatformConfig.cs:70`).
- **STL** (ASCII, `kStl`, scale 100, `ExportStl.cs`), **VRML** (`ExportVrml.cs`, chunks split by colour). Experimental only.
- Import side that shares `Export/`: `ImportMaterialCollector.cs` and `TiltBrushUriLoader.cs` (glTF/OBJ/FBX models as reference widgets,
  `ModelCatalog.cs:196-204` accepts `.obj .fbx .gltf2 .gltf .glb` and `.usd/.usda/.usdc` in experimental), `ImportUsd.cs` (experimental).

### 1.10 Sharing and online (`U/Sharing/*`, `U/Poly/*`)

| Subsystem | Files | What it does | Still works today? |
|---|---|---|---|
| Google Poly | `VrAssetService.cs:48-70, 636-730`, `PolySketchSet.cs`, `AssetLister.cs`, `AssetGetter.cs`, `Poly/PolyAssetCatalog.cs`, `PolyRawAsset.cs`, `SketchControlsScript.cs:28-30` | browse curated and liked sketches (`format=TILT`), download models by `AssetId`, upload sketches (glTF + `.tilt` + thumbnail), `tiltbrush://remix/` | **No** (poly.googleapis.com shut down) |
| Showcase fallback | `Resources/DefaultShowcaseSketches/*.json` (5 files) | cached Poly asset records so the Curated tab is populated offline | **No** (URLs point at `vrassets-pa.googleusercontent.com`) |
| Sketchfab | `VrAssetService.cs:553-607`, `SketchfabService.cs`, `OAuth2Identity.cs` | OAuth2, zip of self-contained `sketch.gltf` + textures + `sketch.tilt`, POST model, background colour option | Yes in principle (API v3), needs OAuth client secrets |
| Google Drive | `DriveAccess.cs`, `DriveSync.cs`, `GoogleDriveSketchSet.cs`, `GoogleUserSettings.cs` | two-way sync of Sketches, Snapshots, Videos, MediaLibrary, Exports (`SyncedFolderType`), read-only Drive sketch set | Yes in principle, needs Google OAuth client; irrelevant on visionOS |
| OAuth plumbing | `OAuth2CredentialRequest.cs`, `LocalHttpCodeReceiver.cs`, `HttpServer.cs`, `HttpFileServer.cs`, `PlayerPrefsDataStore.cs`, `ProfileButton.cs`, `ReplaceTiltBrushAppName.cs`, `Support/Html/Authentication` | loopback web server for the OAuth redirect, `/load` endpoint, token store | Only as part of the above |
| YouTube | `YouTube.cs` | video upload, chat widget | Legacy |
| Upload UI | `UploadPopUpWindow.cs:20-60` | states Blank, Loggedout, Confirming, Uploading, UploadComplete, UploadFailed, UploadingDenied, Waiting, EmbeddedMediaWarning(Poly/Sketchfab), NothingToUploadWarning, ConnectionError, OutOfDate | Tied to the above |
| Multiplayer | `U/Multiplayer.cs` | empty `// TODO` class | n/a |

### 1.11 Snapshots, GIF, video

`MultiCamTool` styles Snapshot (`.png`), AutoGif (350x350, preset orbit paths), TimeGif (500x500, 5 s at 10 fps) and Video; files are named
`<SketchName>_NN` with the smallest unused index (binary search), snapshots in `Snapshots/`, videos in `Videos/`
(`U/Tools/MultiCamTool.cs:92-106, 351-354, 1079-1132`). `GifEncodeTask` quantizes to a palette with ordered dither (strength 1/8 default,
palette per frame optional) on a thread and writes the GIF with its own encoder (`Gif Creation/GifEncodeTask.cs:14-200`). Video goes
through ffmpeg (`U/Rendering/VideoRecorder.cs`, `FfmpegPipe.cs`). `ScreenshotManager` (`:14-427`) is the camera rig used by
snapshots, save icons and gifs: renders to a temporary RT (HDR float if the camera allows HDR), converts portrait/landscape FOV
(`fovX = 2 atan(w/h tan(fovY/2))`, `:205-217`), keeps even dimensions, stereo rig with 22 mm inter-axial offset and convergence 10x.

### 1.12 Sample and showcase content, tooling

- `Support/Sketches/Intro` (2 sketches, 8.3 MB and 3.1 MB), `PerfTest` (35, one per brush), `Promoted` (11 artist sketches, 0.4 to 7.3 MB).
- `Assets/Resources/EmbeddedSketches`: `Credits.tilt` and `NoodlesCabin.tilt` in **directory form with `.bytes` files** (Unity TextAssets),
  loaded read-only (`SketchControlsScript.cs:3689-3693`, `Main.unity:27227-27228`); `Empty/` (tilt, gltf, bin, png) is referenced by no code
  in this commit.
- `Assets/Resources/DefaultShowcaseSketches/*.json` (Crystal Odyssey, Home Office, Lost and Found, Spaceship, Winter Fishing): Poly records.
- `Assets/Resources/{DefaultImages (logo), DefaultModels (Andy, Tiltasaurus), DefaultVideos (animated-logo.mp4)}`: copied into the Media
  Library on first run (`App.cs:1763-1790`).
- `Support/Python/tbdata` (`brush_lookup.py`, `bvh.py`, `glb.py`, `printing.py` = the 3D-print brush replacement pipeline) and `unitybuild`
  (Unity build/push tooling); `Support/bin/*.py` (`hack_tilt.py`, `tilt_metadata_tool.py`, `printing_tool.py`, `compare_glb.py`,
  `unpack_glb.py`, `gltf_export_shaders.py`, `gltf_export_textures.py`, `convert_gltf1.py`, `check_brush_cullmodes.py`, `animateTriangles.py`,
  `import_tiltasaurus.py`, ...). All Python 2 (`print` statements) and depend on the separate tilt-brush-toolkit.
- `Support/exportManifest.json` + `Support/GlTFShaders`: the shader/texture manifest used to fill `BrushDescriptor.TextureUris`,
  `FloatParams`, `ColorParams` for export (`U/Brushes/BrushDescriptor.cs:210-300`).

---

## 2. Gap table

Status words: **Done**, **Partial**, **Stub**, **Missing**, **Wrong**. Pri: P0 first five minutes of painting, P1 core parity, P2
secondary. Effort: S under a day, M a few days, L a week or more. "absent (searched: ...)" lists the greps performed in
`App/Plume`, `Packages/PlumeCore/Sources` and `Packages/PlumeRender/Sources`.

### 2.1 Container, codec and model (PlumeCore)

| ID | Feature / behaviour | Upstream (path:line) | Plume status | What is missing or wrong | Pri | Effort |
|---|---|---|---|---|---|---|
| SAV-01 | `.tilt` zip container: `tilT` header, stored zip, entry order thumbnail/sketch/metadata | `U/Save/TiltFile.cs:32-54,94-97,270-307`; `SketchSnapshot.cs:173-207` | **Done**: `TF/TiltFile.swift:9-135`; `MiniZip/MiniZip.swift:197-337`; tests `TiltFormatTests.swift:61-78` | Nothing. The hi-res duplicate `thumbnail.png` is deliberately not written; reading takes the first duplicate (`TiltFile.swift:85`) | P0 | n/a |
| SAV-02 | Directory-form `.tilt` read, `main.json` fallback | `TiltFile.cs:262-267,299-305`; `SaveLoadScript.cs:448-455` | **Done**: `TF/TiltFile.swift:66-75` | Nothing | P2 | n/a |
| SAV-03 | Directory-form write and `_part`/`_previous` swap; `PreferredTiltFormat` Zip/Directory/Inherit | `TiltFile.cs:58-224` | **Missing**: absent (searched: `_part`, `_previous`, `directory` in `TF/`; `TiltFile.swift:118-128` writes zip only) | Needed only if directory-form sketches copied in through Files should stay directory form (SPEC 4.3 "Inherit") | P2 | S |
| SAV-04 | Safe write: free-space check (500 MB), atomic replace, off-main write | `SaveLoadScript.cs:360,398-404`; `FileUtils.cs:33,149-186`; `TiltFile.cs:157-176` | **Partial**: `TF/TiltFile.swift:118-128` (temp + `replaceItemAt`) | No `fsync`, no free-space check, no `NSFileCoordinator`, no serial queue or request coalescing, nothing calls it from a background task (SPEC 4.3, SKB-04) | P0 | S |
| SAV-05 | `data.sketch` v5 codec incl. extension masks, 36-byte CP fast path, unknown-extension skip | `SketchWriter.cs:15-93,150-223,278-427` | **Done**: `TF/SketchBinary.swift:10-212`, `StrokeRecord.swift` (plus Open Brush layer bit 1<<4 and per-point colour bit 1<<16) | Nothing. Verified: 35 PerfTest `data.sketch` byte-identical (`TiltFormatTests.swift:39-45`); through `Sketch` only `Flat.tilt` is asserted (`SketchModelTests.swift:160-173`) | P0 | n/a |
| SAV-06 | Stroke list ordered by head timestamp; unsorted files are re-sorted with a warning | `SketchWriter.cs:252-263`; `SketchMemoryScript.cs:357-391,772-778` | **Partial**: `SM/Sketch.swift:186-196` keeps file order | No stable sort on import, no time-ordered insertion for new strokes (SPEC MDL-05 `SketchClock`) | P1 | S |
| SAV-07 | Seed backfill for files without `Seed` | `SketchWriter.cs:321-331` | **Done**: `TF/SketchBinary.swift:49-54`, `DotNetHash.swift`; `TiltFormatTests.swift:182-200` | Nothing | P0 | n/a |
| SAV-08 | `metadata.json` lossless model, schema upgrades 0 to 1 to 2, legacy `Models`/`Images`/`Set`/`ThumbnailCameraTransform` | `SketchMetadata.cs:21-298,603-706`; `MetadataUtils.cs:213-318` | **Done**: `TF/SketchMetadata.swift:323-499`; tests `TiltFormatTests.swift:113-168` | Writes `SchemaVersion` 3 (`SketchMetadata.swift:329,479`) where TB writes 2 (`SketchMetadata.cs:604`); harmless for TB (it only tests `< 1`, `< 2`) but not checked against Open Brush. `ApplicationName` is overwritten with "Plume" (`SketchMetadata.swift:493`) | P0 | n/a |
| SAV-09 | Brush supersede: upgrade on load, downgrade to oldest look-identical ancestor on save | `SaveLoadScript.cs:498-506`; `SketchSnapshot.cs:157-169,192` | **Done**: `SM/Sketch.swift:175-197,236-246`; `SketchModelTests.swift:104-129` | Nothing | P0 | n/a |
| SAV-10 | `IsGroupContinue` repair when a lead stroke is erased | `SketchWriter.cs:118-143` | **Done**: `SM/Sketch.swift:211-232`; `SketchModelTests.swift:142-158` | Nothing | P0 | n/a |
| SAV-11 | Groups: `SketchGroupTag`, `GroupManager.NewUnusedGroup/GetGroupFromId`, consecutive renumbering on save | `U/Sketch/GroupManager.cs:14-119`; `SketchWriter.cs:195-197` | **Partial**: raw `UInt32` on the record, preserved verbatim (`SM/Sketch.swift:45-48`, comment `:203-205`) | No allocator for new groups, no group semantics (select whole group, ungroup). TB renumbers to 1..N, Plume keeps the original ids (deliberate, so widget `GroupIds` stay linked) | P1 | S |
| SAV-12 | Metadata for non-stroke content: `ModelIndex`, `ImageIndex`, `Videos`, `GuideIndex`, `Mirror`, `Palette`, `Lights`, `Environment`, `CameraPaths` (collect on save, apply on load) | `SaveLoadScript.cs:552-642`; `MetadataUtils.cs:61-211` | **Partial**: typed in `TF/SketchMetadata.swift:60-319`; `Videos` and `CameraPaths` are raw JSON (`:491-492`); no consumer in `App/` or `PlumeRender` | The save-time merge (`MetadataUtils.Get*`: group by file/type, sort by translation, pin states) and load-time consumers belong to the stencil, media, palette and camera-path owners (SPEC MDL-17, MDL-20) | P1 | M |
| SAV-13 | Refuse files whose `RequiredCapabilities` are unknown | `SaveLoadScript.cs:476-487,539-550`; `IScenePlayback.cs:19-24` | **Missing**: absent (searched: `RequiredCapabilities`; only `SketchMetadata.swift:474`, which deletes the key on write) | Reading stays lenient (Plume can show files TB would refuse); never write the key (already true) | P2 | S |

### 2.2 App-level persistence (the app has no save or load)

| ID | Feature / behaviour | Upstream (path:line) | Plume status | What is missing or wrong | Pri | Effort |
|---|---|---|---|---|---|---|
| SAV-20 | Save to disk: Save (overwrite), Save New, disabled when clean | `SaveLoadScript.cs:279-294,326-370`; `SketchControlsScript.cs:3506-3547,4225-4244` | **Missing**: absent (searched `App/Plume` for `TiltDocument`, `makeDocument`, `write(to`, `fileExporter`, `NSFileCoordinator`; `Sketch.makeDocument` `SM/Sketch.swift:206` and `TiltDocument.write` `TF/TiltFile.swift:118` exist and are never called) | Whole save pipeline: snapshot on main actor, encode off main, `markSaved(token)`, result toast. A painted sketch is lost when the space closes | P0 | M |
| SAV-21 | User data layout: `Sketches/`, `Sketches/Autosave/`, `Exports/`, `Snapshots/`, `Media Library/{Models,Images,Videos}` | `U/App.cs:1607-1830` | **Missing**: `Info.plist:72` sets `UIFileSharingEnabled` but no code creates a folder (searched: `FileManager.default.url(for`, `documentDirectory`) | SPEC 4.1 layout and `SketchLibrary` (SKB-01) | P0 | S |
| SAV-22 | Sketch naming: `Untitled_N` (lowest unused, per-session counter), `Tiltasaurus_<prompt>`, MD5 suffix for imported copies, `HumanName` strips extension and suffix | `SaveLoadScript.cs:33-35,49-78,238-277`; `DiskSceneFileInfo.cs:132-148` | **Missing**: absent | SPEC picks "Untitled n" with " 2", " 3" collisions; decide on MD5 suffix for imports (SAV-46) | P0 | S |
| SAV-23 | Autosave: 3 s debounce (also while painting), time-sliced snapshot, worker-thread write, `Autosave_{yyyy-MM-dd_HH-mm-ss}.tilt`, ring of 5, disable on first error, off on Quest | `SaveLoadScript.cs:144-150,675-792`; `SketchSnapshot.cs:26,65-113`; `Main.unity:27300-27302`; `PlatformConfigMobile.asset:22` | **Missing**: absent (searched: `autosave`, `Autosave`) | SPEC 4.2/4.4, SKB-06. Plume's `Sketch` is value-typed so the snapshot is cheap (copy-on-write); upstream disabled autosave on Quest (the comment suggests tuning the interval or the 250 us slice instead, `PlatformConfig.cs:49-51`), so measure on device (APP-27) | P0 | M |
| SAV-24 | Crash restore: marker file `Sketches/Autosave/AutosaveRestore`, newest autosave copied to a new `Untitled_N`, hint | `App.cs:357-377,545,619-630,1811`; `SaveLoadScript.cs:794-803`; `Main.unity:3257` | **Missing**: absent | **Upstream ships this disabled** (`m_AutosaveRestoreEnabled: 0`). On visionOS the system can end the space or kill the app, so enabling it is worthwhile (SPEC 4.4) | P1 | M |
| SAV-25 | Checkpoint saves on lifecycle events (space closing, app background, Crown press, memory warning, open other, New) | none in upstream (explicit Save + autosave only; `LoadConfirmUnsaved` popup `SketchControlsScript.cs:4037-4046`) | **Missing**: absent (searched: `scenePhase`, `onDisappear`, `willResignActive`, `didReceiveMemoryWarning`); the renderer reports closing only to `AppModel.spaceState` (`APP/Rendering/RenderSession.swift:131-133`) | visionOS ends the immersive space at any time; without a checkpoint the stroke data is discarded (SPEC 1.6, 4.2; APP-05, APP-10) | P0 | S |
| SAV-26 | Dirty tracking: per-command `NeedsSave`, baseline depth, "world moved" counts for Save | `SketchMemoryScript.cs:163-165,198-210`; `SketchControlsScript.cs:4225-4244,4296-4306` | **Partial**: `SM/Commands.swift:142-158` (`markSaved`, `hasUnsavedChanges`; tests `SketchModelTests.swift:32,88`) | App never calls them; no soft-dirty (scene pose, palette, immersion mode: SPEC 3.4) | P0 | S |
| SAV-27 | Do not silently discard: "save changes?" before Load/New; New only enabled when there are changes | `SketchControlsScript.cs:4037-4046,4260`; `GUI/SaveAndConfirmButton.cs`; `GUI/NewSketchButton.cs` | **Missing**: "New blank canvas" and the sample picker wipe the document immediately (`APP/AppModel.swift:136-156`) | Prompt (Save, Don't Save, Cancel) or auto-checkpoint first | P0 | S |
| SAV-28 | New sketch reset: clear stack, groups, widgets, symmetry, lights/environment, thumbnail camera, last filename, rotate autosave file | `SketchControlsScript.cs:4180-4222`; `SketchMemoryScript.cs:555-594` | **Partial**: `APP/AppModel.swift:136-141`, `PaintDocument.swift:51-56` clear strokes and undo and show the blank canvas | No reset of environment, lights, mirror, stencils, palette, scene pose, file association, autosave target | P0 | S |
| SAV-29 | Load a sketch into the **editable** model (strokes undoable, erasable, repaintable, savable); clears undo and redo | `SaveLoadScript.cs:513-646`; `SketchWriter.cs:226-274`; `SketchMemoryScript.cs:357-391` | **Wrong**: `AppModel.select` wipes the model then loads display geometry only (`APP/AppModel.swift:143-156`, `APP/Rendering/RenderSession.swift:70-80` -> `PR/Geometry/SketchLoader.swift:15-72`); the UI says "to paint over" (`APP/StudioView.swift:160`); `Sketch(document:catalog:)` (`SM/Sketch.swift:175`) is never used by the app | Loaded strokes are not in `PaintDocument.sketch`, so they cannot be undone, erased, saved or exported. `LoadedSketch.strokes` also drops skipped strokes (`SketchLoader.swift:56-67`), so record-index to render-key mapping is lost; `PackedStroke.key = 0` means "assign on append" (`PackedStroke.swift:27`) and the app never learns the keys | P0 | M |
| SAV-30 | Persist and restore the scene pose (`SceneTransformInRoomSpace`) and the user's world-grab result | `SaveLoadScript.cs:568-581,602`; `SketchSnapshot.cs:103`; `SketchControlsScript.cs:4231-4244` | **Wrong**: loaded sketches are auto-placed `frontOfUser(distance 1.3, maxSize 1.2)` (`APP/Rendering/RenderSession.swift:88-91`); the saved pose is neither read nor written (round-trips only as raw JSON) | Needs pose commit + placement rule (file pose vs room pin via ARKit WorldAnchor, SPEC APP-25) | P1 | M |
| SAV-31 | Load applies `EnvironmentPreset` (+custom environment and lights), Palette, Mirror, GuideIndex, ModelIndex, ImageIndex, Videos, CameraPaths | `SaveLoadScript.cs:552-642` | **Missing**: typed in `TF/SketchMetadata.swift` but no consumer (searched `App/Plume`, `PR/`: `environmentPreset`, `palette`, `mirror`, `guides`) | The hook list: which field applies when, in which order (environment first, then pose, strokes, widgets). Owners are the environments, stencils, media, symmetry and camera-path areas | P1 | L |
| SAV-32 | Control-point timestamps from the sketch clock; duplicates re-stamped to "now" | `SketchMemoryScript.cs:989-996`; `App.cs:309` (`CurrentSketchTime`); `Playback/ScenePlaybackByTime.cs:38-40` | **Wrong**: `timestampMs` is milliseconds since *this stroke* began (`PR/Paint/StrokeController.swift:195`), so every new stroke's head timestamp is 0 | After painting over a loaded sketch the strokes are appended with head timestamps lower than their predecessors; TB logs "Bad timing data detected" and re-sorts them on load (`SketchWriter.cs:252-263`), changing order and undo grouping. Needs `SketchClock` (base = max loaded timestamp + 1; SPEC 2.7, MDL-05) | P0 | S |
| SAV-33 | Read-only sketches (embedded Credits, Drive, Poly): Save becomes Save New | `DiskSceneFileInfo.cs:79,132-148`; `SaveLoadScript.cs:176`; `SketchControlsScript.cs:3689-3693` | **Missing**: absent | Needed for any bundled showcase (SPEC SKB-15) | P1 | S |
| SAV-34 | Authors and application stamp in metadata (`Authors` from user config, `ApplicationName/Version`, `SourceId`) | `SketchSnapshot.cs:87-112`; `U/UserConfig.cs` (`User.Author`) | **Partial**: name and version written (`SketchMetadata.swift:493-494`); authors preserved only | No author setting; `SourceId` stays raw | P2 | S |

### 2.3 Thumbnails and the sketchbook

| ID | Feature / behaviour | Upstream (path:line) | Plume status | What is missing or wrong | Pri | Effort |
|---|---|---|---|---|---|---|
| SAV-40 | Thumbnail capture on save: 256x256 opaque PNG; camera at last pose, else head position looking at centre of the last 50 strokes' end points; bounding-box variant | `SketchSnapshot.cs:115-152`; `SketchControlsScript.cs:3391-3476,3520,3541`; `SaveLoadScript.cs:152-165,820-830`; `Main.unity:27268` | **Missing**: `Sketch.thumbnail` exists (`SM/Sketch.swift:97`) but is never set. A mono offscreen renderer with PNG output exists (`PR/View/OffscreenViewProvider.swift`, CLI `Packages/PlumeRender/Sources/PlumeRenderCLI/main.swift:81`) but is not wired into the app | SPEC 4.5 wants 512x512, framing 20 degrees above horizontal, FOV 60 and calls it "a port of SketchControlsScript.cs:3391-3476"; the C# does not do that (see section 4, item 12). Mixed-immersion background must be opaque | P0 | M |
| SAV-41 | Persist `ThumbnailCameraTransformInRoomSpace`; Save Icon tool lets the user aim the thumbnail camera | `U/Tools/SaveIconTool.cs:28-200`; `SaveLoadScript.cs:152-165,580-581` | **Missing** (field round-trips raw) | Tool is P2 (SPEC 4.5); at least write the pose actually used | P2 | M |
| SAV-42 | Autosave placeholder thumbnail but valid thumbnail camera | `SaveLoadScript.cs:101,224,708-721` | **Missing** | Static PNG in the bundle | P1 | S |
| SAV-43 | Sketchbook "My Sketches": enumerate `Sketches/*.tilt` (zip or directory) with valid header, newest first by mtime, file watcher, async 128px icons (3 per frame), authors | `SaveLoadScript.cs:39-46`; `FileSketchSet.cs:24-406`; `SketchCatalog.cs:19-80`; `GUI/SketchbookPanel.cs`, `SketchesPanel.cs` | **Missing**: the app lists the 36 bundled fixtures only (`APP/AppModel.swift:16-31`, `APP/StudioView.swift:150-181`) | SPEC 4.6/SKB-08/09: byte-range probe + index + grid window. Needs a way to show many thumbnails in a SwiftUI window (and later in-scene) | P0 | M |
| SAV-44 | Delete sketch (confirm popup, hard delete, watcher notified) | `DiskSceneFileInfo.cs:161-188`; `FileSketchSet.cs:243-261`; `SketchControlsScript.cs:3815-3822` | **Missing** | SPEC uses "Recently Deleted" with 30-day retention (better than upstream's hard delete) | P0 | S |
| SAV-45 | Save as new / duplicate; rename | `SaveLoadScript.cs:314-344`; `SketchControlsScript.cs:3536-3547` | **Missing** | Rename and duplicate are not upstream features; PRD FR-FIL-01 adds them | P1 | S |
| SAV-46 | Open from outside the app: Files/Share/"Open in", `/load?path`, `--sketch` list, `tiltbrush://remix/`; outside files copied into `Sketches/` with MD5 suffix | `App.cs:566-578,606-616,1303-1342` | **Stub**: `Info.plist:9-22,53-54` declares the document type and in-place opening, but there is no `onOpenURL`, `handlesExternalEvents` or `fileImporter` (searched `App/Plume`), so "Open in Plume" does nothing | SPEC 4.7/SKB-10: import copy, security scope, directory form, Inbox cleanup | P1 | M |
| SAV-47 | Load limits: `MemoryWarningVertCount` (PC unlimited, Quest 1,000,000), memory-exceeded state, "this could be bad" popup, Duplicate blocked over the limit | `SketchMemoryScript.cs:149-196`; `PlatformConfigMobile.asset:20`; `SketchControlsScript.cs:3900-3913,4004-4062` | **Missing**: `NeonPulseDense.tilt` (873 KB) loads with no check (`SketchLoader.swift:15-72` only gathers stats) | SPEC 4.9 budgets (3 M / 10 M vertices) are untested on device | P1 | M |
| SAV-48 | Auto-simplify on load when the weighted control-point count exceeds the quality target | `SketchWriter.cs:264`; `QualityControls.cs:384-413`; `StrokePlayback.cs:83-86` | **Missing**: absent (searched `simplif`) | Performance area owns the simplifier; load must call it before regeneration | P1 | M |

### 2.4 Playback on load

| ID | Feature / behaviour | Upstream (path:line) | Plume status | What is missing or wrong | Pri | Effort |
|---|---|---|---|---|---|---|
| SAV-50 | Load playback: strokes draw themselves in at 54 units/s = 5.4 m/s pointer-space distance, per-frame cap 40 m (Quest 4 m); hull brushes play per stroke | `ScenePlaybackByDistance.cs:20-140`; `SketchMemoryScript.cs:731-770`; `SketchControlsScript.cs:3478-3496`; `Main.unity:27221,27229`; `PlatformConfig*.asset:23` | **Missing**: `SketchLoader` regenerates all strokes at once and `RenderSession.postContent` appends them in one batch (`RenderSession.swift:88-92`); PRD FR-APP-06 is P1 | Progressive append of whole `PackedStroke`s is easy; per-control-point animation needs incremental `updatePositionLS` from the StrokeKit brushes (they exist for live painting) | P1 | M |
| SAV-51 | Quick load: hold the trigger to skip to the end | `App.cs:960-973,1118-1140,1371-1415`; `SketchMemoryScript.cs:724-728` | **Missing** | A pinch-hold gesture; no black fade in passthrough (use the glow or an opacity ramp) | P1 | S |
| SAV-52 | Timestamp playback and scrubbing (`ScenePlaybackByTimeLayered`) | `ScenePlaybackByTime.cs:61-189`; `SketchMemoryScript.cs:739-742,782-802` | **Missing** | Unreachable in the shipping upstream (`m_DefaultSketchPlaybackMode` = Distance). Only if the product wants a timeline; requires correct timestamps (SAV-32) | P2 | M |

### 2.5 Undo and commands

The full inventory is in 2.6; these rows summarise it by behaviour.

| ID | Feature / behaviour | Upstream (path:line) | Plume status | What is missing or wrong | Pri | Effort |
|---|---|---|---|---|---|---|
| SAV-60 | Undo engine: command tree, merge cascade, `RecordCommand` vs `PerformAndRecordCommand`, `discardIfNotMerged`, ClearRedo, Dispose | `SketchMemoryScript.cs:289-325,548-553,674-686`; `BaseCommand.cs:27-113` | **Done**: `SM/Commands.swift:23-133` (adds a depth cap of 256, `:74`, and dispose reasons `:16-21`); tests `SketchModelTests.swift:27-102` | Nothing in the engine. Spec 3.3 wants 200 commands / 192 MB; current cap is count only | P0 | n/a |
| SAV-61 | Undo/redo behaviour: ignored while stroking, grabbing, tossing; hold to repeat (0.5 s, then 0.15 s); sound at the command position | `SketchControlsScript.cs:1337-1412`; `Main.unity:27260-27261`; `BrushStrokeCommand.cs` (OnUndo/OnRedo audio) | **Partial**: Studio buttons call `PaintDocument.undo/redo` (`APP/StudioView.swift:139-142`) | No lock while painting, no repeat, no sound, no keyboard shortcut or UndoManager bridge (SPEC 3.6), palette Undo is not rendered (PlumeUI is logic only) | P0 | S |
| SAV-62 | BrushStrokeCommand | `BrushStrokeCommand.cs:18-115` | **Partial**: `SM/Commands.swift:165-197` | No stencil lift (`AdjustLift`), merge ignores "same stencil" (comment `:184`), no tilt-meter or audio hooks. Mirror followers only flow if the symmetry tool sets `continuation` (`PaintDocument.swift:42`) | P0 | S |
| SAV-63 | Erase: end-of-frame batch of `DeleteStrokeCommand` under one parent | `SketchMemoryScript.cs:238-268,458-474`; `DeleteStrokeCommand.cs` | **Partial**: `DeleteStrokesCommand` `SM/Commands.swift:200-229` (gesture merge instead of per-frame, a documented deviation); test `SketchModelTests.swift:60-80` | No caller: no eraser tool (searched `App/Plume` for `DeleteStrokesCommand`) | P0 | S |
| SAV-64 | Repaint (recolour/rebrush) with `ClampLuminance(colorLuminanceMin)` and geometry rebuild | `RepaintStrokeCommand.cs:19-55`; `SketchMemoryScript.cs:483-507` | **Partial**: `SM/Commands.swift:232-257` | No luminance clamp, no tool, and the renderer cannot swap a stroke (SAV-70) | P1 | M |
| SAV-65 | Selection family: Select (grab-group merge rules, deselect bakes the transform), Invert, DeleteSelection, DuplicateSelection (stamp merge), Flip, GroupStrokesAndWidgets | `SelectCommand.cs:31-231`; `InvertSelectionCommand.cs`; `DeleteSelectionCommand.cs`; `DuplicateSelectionCommand.cs:20-178`; `FlipSelectionCommand.cs:24-109`; `GroupStrokesAndWidgetsCommand.cs:21-71` | **Missing** (analogue: `TransformStrokesCommand` `SM/Commands.swift:261-291` bakes a similarity transform into control points) | Selection model and renderer-side regroup are required; Flip needs pose reflection (`ReflectPoseKeepHandedness`) not a similarity transform, then regeneration | P1 | L |
| SAV-66 | Widget commands: Create (spawn animation, tilt-meter cost), Hide (toss/delete), Move (final-flag merge rules, custom dimension), Pin | `CreateWidgetCommand.cs`; `HideWidgetCommand.cs`; `MoveWidgetCommand.cs:18-179`; `PinWidgetCommand.cs:16-79` | **Missing** | Depends on stencil, image, model and video widgets (other areas); the merge rules are the part to port verbatim | P1 | M |
| SAV-67 | `StencilsVisibleCommand`, `SymmetryWidgetVisibleCommand` | `StencilsVisibleCommand.cs`; `SymmetryWidgetVisibleCommand.cs` | **Missing** | Trivial once the features exist (SPEC `MirrorVisibleCommand`) | P1 | S |
| SAV-68 | Environment commands: SwitchEnvironment (merge keeps first "previous", no-op detection, restores custom environment and lights), ModifyLight/Fog/Skybox (coalesce until `final`), UnlockSkybox | `SwitchEnvironmentCommand.cs:16-70`; `ModifyLightCommand.cs`; `ModifyFogCommand.cs`; `ModifySkyboxCommand.cs`; `UnlockSkyboxCommand.cs` | **Partial**: `SwitchEnvironmentCommand` `SM/Commands.swift:294-321` carries environment GUID + immersion mode and sets `isNoop` | No `merge` (TB: `m_NextEnvironment = command.m_NextEnvironment`), no custom environment/lights restore, never issued by the app; the four Modify/Unlock commands are **Missing** | P1 | M |
| SAV-69 | Camera-path commands (BaseKnot, CreatePathKnot, RemovePathKnot, MovePositionKnot, ModifyPositionKnot, MoveConstrainedKnot, ModifySpeedKnot, ModifyFovKnot) | `Commands/*Knot*.cs`, `CreatePathKnotCommand.cs:18-126` | **Missing** | Only with the camera-path feature (P2) | P2 | L |
| SAV-70 | Renderer sync for model edits: purged strokes freed on dispose, modified strokes replaced | `Stroke.Uncreate/Recreate`; `BatchManager` | **Missing**: `PaintDocument` observes only `.strokesActivated` (`APP/PaintDocument.swift:27-32`); `.strokesRemoved` and `.strokesModified` never reach the engine and `RenderCommand` has no remove or update case (`PR/Core/RenderEngine.swift:24-35`); `renderKey` is never pruned (`PaintDocument.swift:22`) | GPU memory of redo-discarded and trimmed strokes is never released; Repaint, Transform and Flip cannot render | P1 | M |

### 2.6 Command inventory (deliverable 1)

All 29 files in `U/Commands/`. "Merge" lists what `Merge(other)` absorbs. Plume column is `SM/Commands.swift`.

| # | Upstream command (file:line) | Redo / undo effect | NeedsSave | Merge rule (upstream) | Issued from (upstream) | Plume equivalent | Status |
|---|---|---|---|---|---|---|---|
| 1 | `BaseCommand` (`BaseCommand.cs:27`) | container, children | any child | swallow no-ops | `PerformAndRecordCommand` parents | `SketchCommand` `:23-62` | **Done** |
| 2 | `BaseKnotCommand` (`BaseKnotCommand.cs:18,30`) | base for knot commands (`Knot`, `MergesWithCreateCommand`) | n/a | n/a | camera path | none | **Missing** |
| 3 | `BrushStrokeCommand` (`:18`) | show/hide stroke; `AdjustLift` of stencil; tilt meter; audio | yes | absorbs a later stroke with `IsGroupContinue` and the **same stencil** (`:102-114`) | `SketchMemoryScript.cs:414,446` | `BrushStrokeCommand` `:165` | **Partial** (no stencil, tilt meter, audio) |
| 4 | `CreatePathKnotCommand` (`:18`) | create/insert a knot, loop handling | yes | absorbs `BaseKnotCommand`s flagged `MergesWithCreateCommand` for its knot (`:111`) | `CameraPathWidget.cs:462,476` | none | **Missing** |
| 5 | `CreateWidgetCommand` (`:18`) | instantiate widget (stencil, model, image, video, camera path) with intro animation `m_SpawnAggression 0.8`, tilt-meter cost | yes | none | `StencilButton.cs:25`, `ModelButton.cs:136`, `LoadReferenceImageButton.cs:35`, `VideoButton.cs:20`, `WidgetManager.cs:437` | none | **Missing** |
| 6 | `DeleteSelectionCommand` (`:19`) | hide selected strokes and widgets, reset selection transform; undo restores and re-selects | yes | none (absorbed by Select or MoveWidget) | `SelectionManager.cs:486,495` | none | **Missing** |
| 7 | `DeleteStrokeCommand` (`:18`) | hide/show one stroke (batch subset enable/disable) | yes | none (children of a per-frame parent) | `SketchMemoryScript.cs:244` | `DeleteStrokesCommand` `:200` | **Done** in model (no caller) |
| 8 | `DuplicateSelectionCommand` (`:20`) | clone strokes and widgets into the selection canvas, new group ids, timestamps = now | yes | if duplicated in place ("stamp"), absorbs following `MoveWidgetCommand`s (`:157-176`) | `ClipboardManager.cs:59` | none | **Missing** |
| 9 | `FlipSelectionCommand` (`:24`) | reflect control points about a plane (`ReflectPoseKeepHandedness`), regenerate; flip is its own inverse | yes | `return false` | `SelectionManager.cs:667` | none | **Missing** |
| 10 | `GroupStrokesAndWidgetsCommand` (`:21`) | assign a (new) group to strokes and widgets | yes | none | `SelectionManager.cs:699` | none | **Missing** |
| 11 | `HideWidgetCommand` (`:18`) | hide widget (toss or delete), restore transform on undo | yes | none | `GrabWidget.cs:721,753`; `WidgetManager.cs:456` | none | **Missing** |
| 12 | `InvertSelectionCommand` (`:25`) | select the unselected / deselect the selected | no | `return false` | `SelectionManager.cs:646` | none | **Missing** |
| 13 | `ModifyFogCommand` (`:18`) | set fog colour and density | yes | coalesce until `final` (`:46`) | `BackdropButton.cs:134-144`; `FogDensitySlider.cs:42,64` | none | **Missing** |
| 14 | `ModifyFovKnotCommand` (`:16`) | set a camera-path FOV knot | yes | coalesce until `final` | `CameraPathTool.cs:247`; `CameraPathWidget.cs:203,434` | none | **Missing** |
| 15 | `ModifyLightCommand` (`:18`) | set ambient/shadow/no-shadow light colour and rotation | yes | coalesce per light until `final` (`:76`) | `LightGizmo.cs:134,152`; `LightsPanel.cs:201-205,463-474` | none | **Missing** |
| 16 | `ModifyPositionKnotCommand` (`:18`) | knot tangent magnitude + rotation, loop partner | yes | coalesce same knot until `final` | `CameraPathTool.cs:221`; `CameraPathWidget.cs:153,409` | none | **Missing** |
| 17 | `ModifySkyboxCommand` (`:18`) | gradient colours A/B and orientation | yes | coalesce until `final` | `SkyboxControl.cs:65,105`; `BackdropButton.cs:105-127` | none | **Missing** |
| 18 | `ModifySpeedKnotCommand` (`:16`) | camera-path speed knot | yes | coalesce until `final` | `CameraPathTool.cs:240`; `CameraPathWidget.cs:197,430` | none | **Missing** |
| 19 | `MoveConstrainedKnotCommand` (`:18`) | move a rotation/speed/FOV knot along the path | yes | same knot until `final` | `CameraPathTool.cs:232`; `CameraPathWidget.cs:187,424` | none | **Missing** |
| 20 | `MovePositionKnotCommand` (`:18`) | move a position knot, re-evaluate looping | yes | same knot until `final` | `CameraPathWidget.cs:137,403` | none | **Missing** |
| 21 | `MoveWidgetCommand` (`:18`) | set widget/selection/mirror pose and custom dimension | yes | if not final: absorbs same-widget Move, Hide (then final), Pin, DeleteSelection when type is Selection; completes a toss in progress; any failed merge sets `final` (`:114-177`) | `GrabWidget.cs:583,925,944,979,1487,1507`; `SymmetryWidget.cs:364`; stencils | none (closest: `TransformStrokesCommand` `:261`) | **Missing** |
| 22 | `PinWidgetCommand` (`:16`) | pin/unpin | no | an unpin absorbs a following Move, Hide or re-Pin (`:52-78`) | `PinTool.cs:131`; `GrabWidget.cs:1193`; `WidgetManager.cs:1211` | none | **Missing** |
| 23 | `RemovePathKnotCommand` (`:18`) | remove/restore a knot at its index/T | yes | none | `CameraPathWidget.cs:499-505` | none | **Missing** |
| 24 | `RepaintStrokeCommand` (`:19`) | recolour (luminance clamped) and rebrush, regenerate | yes | none (children of a per-frame parent) | `SketchMemoryScript.cs:494` | `RepaintStrokeCommand` `:232` | **Partial** (no clamp, no tool) |
| 25 | `SelectCommand` (`:31`) | move strokes/widgets in or out of the selection canvas; deselect with a transform bakes it | only a deselect with non-identity transform (`:42-50`) | `final` blocks; while grabbing a group absorbs Move, DeleteSelection and grab-group Selects (`isEndGrabbingGroup` finalizes); a deselect absorbs Group and DeleteStroke; same-direction non-initial Select (`:194-229`) | `SelectionManager.cs:395,413,478,681`; `SelectionTool.cs:158,192` | none | **Missing** |
| 26 | `StencilsVisibleCommand` (`:16`) | toggle stencils disabled | no | none | `SketchControlsScript.cs:3797` | none | **Missing** |
| 27 | `SwitchEnvironmentCommand` (`:16`) | start environment transition; undo restores previous environment, custom backdrop and lights | when env changed or custom backdrop/lights existed | `m_NextEnvironment` = newest; `IsNoop` when nothing changed (`:63-70`) | `LightingButton.cs:46` | `SwitchEnvironmentCommand` `:294` | **Partial** (different payload, no merge) |
| 28 | `SymmetryWidgetVisibleCommand` (`:16`) | toggle mirror on/off | no | none | `PointerManager.cs:591` | none | **Missing** |
| 29 | `UnlockSkyboxCommand` (`:16`) | switch sky to gradient mode | no | none | `UnlockSkyboxButton.cs:102` | none | **Missing** |
| + | (no upstream equivalent) | rigid/similarity transform of strokes baked into control points | yes | none | n/a | `TransformStrokesCommand` `:261` | Plume-only |

Tally of the 29: **Done 2** (BaseCommand, DeleteStroke), **Partial 3** (BrushStroke, Repaint, SwitchEnvironment), **Missing 24**.

### 2.7 Export

| ID | Feature / behaviour | Upstream (path:line) | Plume status | What is missing or wrong | Pri | Effort |
|---|---|---|---|---|---|---|
| SAV-80 | Export flow: `Exports/<Name>/<fmt>/`, progress, info card, README | `Export.cs:34-204`; `SketchControlsScript.cs:3356-3363,3716-3723,4266-4270` | **Missing**: absent (searched `fileExporter`, `ShareLink`, `export`, `Exports`) | SPEC 5.1/EXP-06: format sheet, progress with cancel, `fileExporter` or `ShareLink`, Quick Look | P1 | M |
| SAV-81 | Export collector: active strokes whose brush allows export, group then brush split, 65,534-vertex batches, dm to m, basis change, winding flip, widget payloads | `ExportCollector.cs:39-102,228-285`; `ExportUtils.cs:189-231,448-527` | **Missing**: no `SketchExport` target (`Package.swift`); building blocks exist: `StrokeGenerator.regenerate` (`SketchLoader.swift:75-90`), `GeometryPool`, `PlumeMath/AxisConvention.swift` | SPEC EXP-02. `BrushDescriptor` has no `allowExport` field (`BrushKit/BrushDescriptor.swift`); harmless, all 85 upstream assets are `m_AllowExport: 1` | P1 | M |
| SAV-82 | GLB (glTF 2.0) export | `Export.cs:176-194`; `ExportGlTF.cs:72-253`; `GlTF_Material.cs:164-236`; `GlTF_Globals.cs:650-800`; `GlTF_Attributes.cs:20-130` | **Missing** (writer); catalogue data present: `export` params for 73 of 85 brushes (`BrushDescriptor.swift:157-166`) and textures under `Resources/Brushes` | SPEC EXP-05 (3 d). Upstream conventions are in 1.9; several differ from the spec text (section 4, items 9-11) | P1 | M |
| SAV-83 | USD / USDZ export + Quick Look | `ExportUsd.cs:25-883` (PC only); native route in 2.9 | **Missing**: absent; `MiniZip.ZipWriter` has no alignment (`MiniZip.swift:197-207`, SPEC EXP-01) | Upstream USD = meshes **and** BasisCurves with per-knot time and pressure (`ExportUsd.cs:289-340`); Plume plan = USDZ with `UsdPreviewSurface` (SPEC 5.2, EXP-03/04) | P1 | M |
| SAV-84 | OBJ, STL, VRML | `ExportStl.cs:14-57`; `ExportVrml.cs`; `Export.cs:165-173` | **Missing** | Experimental upstream. STL (z-up, cm) and OBJ are cheap and useful for printing | P2 | S |
| SAV-85 | Per-vertex stroke timestamps in export (`_TB_TIMESTAMP`) | `ExportUtils.cs:147-183`; `UserConfig.cs:169-173`; `GlTF_Attributes.cs:83-90` | **Missing** | Needs real timestamps (SAV-32) | P2 | S |
| SAV-86 | Reference image and model export (image quads with PBR transparent material, models only if exportable, empties otherwise) | `ExportCollector.cs:55-98,291-358` | **Missing** | Depends on media widgets | P2 | M |
| SAV-87 | Particle and billboard brush export | `GlTF_Attributes.cs:41-51`; `FbxUtils.cs` (`ApplyFbxTexcoordHack`) | **Missing** | Upstream writes the raw particle vertices with offsets in `NORMAL` renamed `_TB_UNITY_NORMAL`; the spec's baked crossed quads are Plume's own design | P2 | M |
| SAV-88 | Share the `.tilt` itself (Share sheet, AirDrop, Files) | none direct (Sketchfab zip contains `sketch.tilt`: `VrAssetService.cs:583-590`) | **Missing**: no `Transferable`/`ShareLink` (searched) | SPEC 5.4/EXP-07; fix the UTType MIME (`Info.plist:94-96` has `application/octet-stream`; upstream `application/vnd.google-tiltbrush.tilt`, `TiltFile.cs:43`) | P1 | S |
| SAV-89 | Preview an exported USDZ in Quick Look | none | **Missing** | `PreviewApplication.open` behaviour while a CompositorServices space is open is unverified (SPEC V24) | P1 | S |

### 2.8 Sharing, online, snapshots

| ID | Feature / behaviour | Upstream (path:line) | Plume status | What is missing or wrong | Pri | Effort |
|---|---|---|---|---|---|---|
| SAV-90 | Cloud upload flow and states | `UploadPopUpWindow.cs:20-60`; `VrAssetService.cs:86-103,362-445`; `SketchControlsScript.cs:3841-3852` | **Missing** | Replace with Share sheet and (optionally) Icosa upload | P2 | M |
| SAV-91 | Sketchfab upload (OAuth2, self-contained glTF 2 `.gltf` + textures + `sketch.tilt` zipped) | `VrAssetService.cs:553-607`; `SketchfabService.cs`; `OAuth2Identity.cs` | **Missing** | Still a live service but needs OAuth credentials; a GLB exported with embedded textures and shared through `ShareLink` covers the use case without a client secret | P2 | M |
| SAV-92 | Icosa Gallery browse, download, publish (Poly's successor) | none (SPEC 6.3, SHR-07..09) | **Missing**: absent | Public REST API; UGC rules (App Review 1.2) | P2 | L |
| SAV-93 | Cloud sketch storage and sync (upstream: Google Drive) | `DriveSync.cs`; `DriveAccess.cs`; `GoogleDriveSketchSet.cs` | **Missing**: no iCloud container, `Plume.entitlements:4` is an empty dict | Replace with iCloud Drive (SPEC 4.8, SKB-12/13): needs the iCloud entitlement and `NSFileCoordinator` writes | P1 | L |
| SAV-94 | SharePlay co-painting | none (upstream `Multiplayer.cs` is an empty TODO) | **Missing**: no `GroupActivities` entitlement, no code | SPEC SPK-05, SHR-01..06; spatial Personas are unavailable with CompositorServices (SPEC 6.1) | P2 | L |
| SAV-95 | Snapshot to PNG (`<Sketch>_NN.png`), max dimension 4096 (Quest) / 16000 (PC) | `MultiCamTool.cs:1079-1132`; `ScreenshotManager.cs:403-428`; `PlatformConfig*.asset` (`MaxSnapshotDimension`) | **Missing** | UI-free offscreen render exists (`OffscreenViewProvider.writePNG`); Photos needs add-only permission and `NSPhotoLibraryAddUsageDescription` (absent from `Info.plist`). Camera tool UX belongs to the cameras area | P1 | M |
| SAV-96 | Animated GIF (AutoGif 350x350 orbit, TimeGif 500x500 5 s at 10 fps) with custom palette quantizer and dither | `MultiCamTool.cs:92-106,151-166`; `GifEncodeTask.cs:14-200` | **Missing** | ImageIO `CGImageDestination` writes GIFs natively; HEVC is the better format on visionOS | P2 | M |

### 2.9 Sample and showcase content

| ID | Feature / behaviour | Upstream (path:line) | Plume status | What is missing or wrong | Pri | Effort |
|---|---|---|---|---|---|---|
| SAV-100 | Bundled sample sketches | `Support/Sketches/{Intro (2), PerfTest (35), Promoted (11)}` | **Partial**: 36 dev fixtures (35 PerfTest + `OneStroke.tilt`) are copied into the app bundle (`project.yml:60-65`) and listed in Studio (`APP/AppModel.swift:16-31`) | `Promoted` and `Intro` are artists' work and cannot ship (`docs/legal-and-licensing.md:19`). The fixtures are bundled in **all** configurations; SPEC SKB-03 wants the loader compiled out of Release | P1 | M |
| SAV-101 | Showcase set in the sketchbook (Curated tab) and its offline fallback | `SketchCatalog.cs:30-33`; `PolySketchSet.cs:319`; `Resources/DefaultShowcaseSketches/*.json` | **Missing** | The JSON points at dead Poly URLs. Needs original or licensed showcase sketches shipped read-only (SPEC SKB-15, on-demand pack) | P1 | M |
| SAV-102 | Intro sketch and tutorial sketch, Credits and "Ashley's" embedded sketches | `PlatformConfig.cs:57`; `App.cs:452`; `SketchControlsScript.cs:3689-3693`; `Main.unity:27227-27228` | **Missing** | Credits become Acknowledgements (APP-12); intro belongs to onboarding | P2 | S |
| SAV-103 | Default media seeding and `MediaLibraryReadme.txt` | `App.cs:1763-1790`; `Resources/Default*` | **Missing** | Media library is a media-area item; list for completeness | P2 | S |

### 2.10 Persistence audit (deliverable 2): what the library does versus what the app offers

| Capability | PlumeCore / PlumeRender (library) | App (`App/Plume`) | Evidence |
|---|---|---|---|
| Read `.tilt` (zip, directory, legacy names, duplicate entries) | **Strong**: all 36 fixtures parse and match the Python dumper | Used only by the display-only loader | `TiltFormatTests.swift:13-37`; `SketchLoader.swift:16-18` |
| Write `.tilt` | **Strong**: header + stored zip, TB entry order, atomic temp + replace | **Not called** | `TiltFile.swift:109-128`; `TiltFormatTests.swift:61-92` |
| Lossless re-save of unedited strokes | **Strong**: per-stroke masks (`perStroke`) keep unedited strokes byte-identical, edited ones get standard masks | n/a | `SketchBinary.swift:113-123`; `SketchModelTests.swift:160-173` |
| Metadata round trip (unknown keys, key order, Open Brush extras) | **Strong** | n/a | `SketchMetadata.swift:1-12`; `TiltFormatTests.swift:113-142` |
| Brush upgrade/downgrade, group-continue repair, layer compaction | **Strong** (model level) | Not used | `Sketch.swift:175-268` |
| Stroke model with stable IDs, active flag, change events | **Strong** | `PaintDocument` mirrors only visibility; holds only strokes painted this session | `Sketch.swift:88-166`; `PaintDocument.swift:14-63` |
| Undo/redo with merge, dispose, dirty token | **Strong** for the commands that exist | Buttons only; dirty token unused | `Commands.swift:23-159` |
| Load a file into the editable model | Available (`Sketch(document:)`) | **No**: display-only geometry, model wiped | `AppModel.swift:143-156` |
| Save / Save As / autosave / lifecycle checkpoints / crash restore | absent (no `StudioKit`, `SketchIO` or `SketchLibrary` target) | absent | `Package.swift` targets; greps in SAV-20..25 |
| Thumbnails | `Sketch.thumbnail` field; offscreen PNG renderer exists | absent | `Sketch.swift:97`; `OffscreenViewProvider.swift` |
| Sketchbook (list, index, thumbnails, delete, duplicate, rename) | absent | Lists 36 bundled fixtures | `AppModel.swift:16-31` |
| Open from Files / Share / Open in | absent | `Info.plist` declares type + `LSSupportsOpeningDocumentsInPlace` + `UIFileSharingEnabled`; no handler | `Info.plist:9-22,53,72` |
| iCloud / app groups / SharePlay | absent | `Plume.entitlements` is `<dict/>` | `Plume.entitlements:4` |
| Scene pose, environment, lights, palette, immersion mode saved per sketch | `Sketch.immersionMode` persists as `PlumeExtras.ImmersionMode`; others raw | `AppModel.setImmersion` never touches `Sketch.immersionMode` | `Sketch.swift:98,262`; `AppModel.swift:158-162` |
| Stroke clock / sort order / pressure | Model keeps whatever it is given | Live strokes: per-stroke relative timestamps, constant pressure 1 | `StrokeController.swift:192-195` |
| Free-space, fsync, file coordination | absent | absent | SAV-04 |

Note on "byte-identical round trip": what is proven is `data.sketch` bytes (35 PerfTest files at `TiltFormat` level, 1 at `Sketch` level). The complete `.tilt` is not byte-identical by design (metadata re-encoded, `ApplicationName`, new thumbnail).

### 2.11 Export matrix (deliverable 3)

| Format | Upstream availability | What it contains and conventions | What Plume needs | visionOS native route | Plume status | Recommendation |
|---|---|---|---|---|---|---|
| **GLB (glTF 2.0)** | PC and Quest, default (`Export.cs:176-194`) | See 1.9: per-brush materials with `GOOGLE_tilt_brush_material`, sRGB `COLOR_0` bytes, `TEXCOORD_n`/`_TB_UNITY_*`/`_TB_TIMESTAMP`, group nodes, external texture URIs (http for brush textures by default), flat nodes, dm to m, x negated and winding swapped | Own writer (~500-700 lines, SPEC 5.3) with **embedded** PNG textures (upstream references files or `tiltbrush.com` URLs, which breaks offline) | None to write; none to read (RealityKit and Quick Look do not open glTF) | Missing (SAV-82) | P1; this is the DCC/web interchange format |
| **USDZ** | not upstream (upstream has `.usd` only) | Plume plan: `UsdPreviewSurface` materials per brush and colour bucket, y-up, metres, stored 64-byte-aligned zip (SPEC 5.2) | `USDAWriter` + `ZipWriter(alignment: 64)` (EXP-01/03/04); mapping of the 4 blend modes (alphaMask and additive need approximations) | Quick Look via `PreviewApplication.open` (visionOS 2+), `Model3D` view, `ShareLink`, Files; ModelIO `MDLAsset.export(to:)` can write `.usd/.usda/.usdc/.usdz` (VERIFY on visionOS 26, and its material fidelity) | Missing (SAV-83) | P1; the only format Quick Look shows natively |
| **USD** (`.usd`) | PC only (`ExportUsd.cs`) | Meshes **and** BasisCurves with per-knot times and pressures, stroke-batch offsets and times, brush GUID custom data, models instanced | n/a | Same writer can emit `.usda` | Missing | P2; stroke curves with times are valuable for pipelines, but not for first release |
| **FBX** | PC only, `FBX_SUPPORTED` (`ExportFbx.cs`) | Binary FBX201400 via the Autodesk FBX SDK, metres, x negated, linear vertex colours, albedo `ExportTexture`, Toolkit property | A proprietary native SDK | None | n/a | Do not build (section 3) |
| **glTF 1.0 / `.glb1`** | when `m_EnableGlbVersion2` is false | techniques, programs, shaders, hosted shader URIs, CESIUM_RTC, b3dm | n/a | None | n/a | Do not build (section 3) |
| **`.gltf` + `.bin` + textures** (self-contained) | Sketchfab upload only (`VrAssetService.cs:553-607`) | as GLB but text JSON and copied textures | optional | None | Missing | Only if Sketchfab upload is built (SAV-91) |
| **Raw JSON** | PC only | base64 arrays, x flipped, debug | n/a | n/a | n/a | Do not build (section 3) |
| **OBJ / STL / VRML** | experimental only | STL: ASCII, z-up, scale 100; VRML chunks by colour; OBJ via FBX SDK | tiny writers | ModelIO can export OBJ, STL, PLY (`MDLAsset.canExportFileExtension`, VERIFY) | Missing (SAV-84) | P2: STL and OBJ for printing; skip VRML |
| **`.tilt`** | Save; zipped inside Sketchfab uploads | the sketch | `Transferable` with `FileRepresentation`, UTType fix | `ShareLink`, AirDrop, Files, `fileExporter` | Missing (SAV-88) | P1 |
| **PNG snapshot** | MultiCam (`Snapshots/`) | camera render, 256..16000 px | offscreen render of the sketch without UI | ImageIO, Photos add-only (`PHPhotoLibrary`), `PhotosPicker` for import | Missing (SAV-95) | P1 |
| **GIF** | MultiCam AutoGif/TimeGif | 350 or 500 px, palette + dither | frames from offscreen renderer | ImageIO GIF destination (native) | Missing (SAV-96) | P2 |
| **MP4 video** | `VideoRecorder` + ffmpeg (camera area) | camera-path video, ODS | n/a here | AVAssetWriter (HEVC, MV-HEVC for spatial video); whether the compositor output can be recorded is unverified | Missing (cameras area) | P2, coordinate with the cameras analyst |
| **Thumbnail PNG inside `.tilt`** | every save | 256x256 RGB | SAV-40 | ImageIO | Missing | P0 |

### 2.12 Sharing and online features classified (deliverable 4)

| Feature | Verdict | Reason | Replacement |
|---|---|---|---|
| Google Poly browse/like/upload/remix link | **Obsolete** | Service shut down; the offline showcase JSON points at dead URLs | Icosa Gallery (P2) |
| Google Drive sync, Drive sketch set | **Obsolete for Plume** | Google OAuth client, desktop-style folder sync | iCloud Drive via ubiquity container (P1) |
| Sketchfab upload | **Optional** | Live API but needs client secrets and a login flow | `ShareLink` of a GLB; optional direct upload later (P2) |
| YouTube upload and chat widgets | **Obsolete** | Streamer feature, Google OAuth | none |
| Local HTTP server (`/load`, OAuth redirect, `HttpFileServer`) | **Obsolete** | Desktop remote control and OAuth loopback | none (App Intents or URL scheme if wanted) |
| `tiltbrush://remix/<id>` | **Obsolete** | Poly | custom URL scheme or Universal Link for Icosa |
| Files / `.tilt` interchange | **Worth building** | Core interoperability with Tilt Brush and Open Brush | `fileImporter`, `onOpenURL`, `ShareLink`, `UIFileSharingEnabled` (already in plist) |
| Photos (snapshots) | **Worth building** | Native home for images | `PHPhotoLibrary` add-only |
| iCloud sync | **Worth building** | Replaces Drive, cross-device sketches | entitlement + `NSMetadataQuery` |
| SharePlay | **Worth building (later)** | Not upstream; nearby co-painting | `GroupActivities` + shared `WorldAnchor`, subject to spike SPK-05 |
| Icosa Gallery | **Worth building (later)** | Poly's community successor; Open Brush uses it | REST client, Keychain token |

### 2.13 Counts

72 rows (tables 2.1 to 2.9; the inventory 2.6 and matrices 2.10 to 2.12 are extra).

| Status | Count | | Priority | Count | | Effort | Count |
|---|---|---|---|---|---|---|---|
| Done | 8 | | P0 | 24 | | S | 28 |
| Partial | 13 | | P1 | 30 | | M | 30 |
| Stub | 1 | | P2 | 18 | | L | 6 |
| Missing | 47 | | | | | n/a (Done rows) | 8 |
| Wrong | 3 | | | | | | |

Status by priority: P0 = 7 Done, 6 Partial, 2 Wrong, 9 Missing; P1 = 6 Partial, 1 Wrong, 1 Stub, 22 Missing; P2 = 1 Done, 1 Partial, 16 Missing.

The three **Wrong** rows are the ones that silently corrupt or hide data: SAV-29 (loaded sketches are display-only), SAV-30 (saved scene pose ignored, sketch re-placed), SAV-32 (per-stroke timestamps).

Ordering by dependency (what unblocks what): SAV-29 (editable load) -> SAV-32 (sketch clock) -> SAV-20/21/22/26 (save) -> SAV-25 and SAV-23 (checkpoints and autosave) -> SAV-40 (thumbnail) -> SAV-43/44 (sketchbook) -> SAV-81/82/83 (export). The open P0 rows (those not Done) are 5 M and 12 S items, roughly 20 to 25 engineer-days, the same order of magnitude as the matching SPEC section 8 tasks (SKB-01 to SKB-09, MDL-02/03/05, APP-05/10).

---

## 3. Not applicable on visionOS / out of scope

| Item | Where upstream | Reason |
|---|---|---|
| Google Poly service (browse, likes, upload, asset catalog, `tiltbrush://remix/`, poly.google.com links) | `VrAssetService.cs:48-70,636-730`, `PolySketchSet.cs`, `AssetLister.cs`, `AssetGetter.cs`, `Poly/*`, `SketchControlsScript.cs:28-30,3841-3960` | Shut down. Models by `AssetId` in `ModelIndex` must still round-trip as raw metadata (already true), they can never be fetched |
| `DefaultShowcaseSketches/*.json` | `Resources/DefaultShowcaseSketches` | Records of dead Poly assets; replaced by bundled showcase (SAV-101) |
| Google Drive, Google identity, OAuth plumbing | `Sharing/Drive*.cs`, `GoogleDriveSketchSet.cs`, `GoogleUserSettings.cs`, `OAuth2*.cs`, `LocalHttpCodeReceiver.cs`, `PlayerPrefsDataStore.cs`, `Support/Html/Authentication` | Needs a Google OAuth client and a desktop loopback server; iCloud replaces it |
| Local HTTP server, `/load` remote control | `Sharing/HttpServer.cs`, `HttpFileServer.cs`, `App.cs:566-578` | Desktop automation; not sandbox-friendly |
| YouTube upload and chat | `Sharing/YouTube.cs` | Streaming feature tied to Google accounts |
| FBX export | `Export/ExportFbx.cs`, `FbxUtils.cs`, `Support/fbx` | Autodesk's proprietary native SDK (`FBX_SUPPORTED`); Plume forbids third-party dependencies without an ADR (CLAUDE.md). GLB and USDZ cover DCC workflows |
| glTF 1.0 / `.glb1` and its techniques, programs, shader URIs, CESIUM_RTC, b3dm | `GlTF_Globals.cs`, `GlTF_Technique.cs`, `GlTF_Program.cs`, `GlTF_Shader.cs`; `Export.cs:177-178` | Legacy Poly path |
| Raw JSON export | `Export/ExportRaw.cs` | Debug only ("not very useful any more", `PlatformConfig.cs:70`) |
| VRML export | `Export/ExportVrml.cs` | Experimental, obsolete format |
| Batch export commands, offline render and ODS (omnidirectional stereo) | `SketchControlsScript.cs:3295-3363` (`ExportAll`, `ExportListed`, `LoadAndExport`), `App.cs:606-680` | Developer and video-pipeline tooling |
| Hi-res and orbit-GIF save icons | `SaveLoadScript.cs:117-138`; `SketchSnapshot.cs:122-138` | Disabled in the shipped scene (`Main.unity:27304-27305`); the hi-res path writes a second entry named `thumbnail.png` |
| `AutosaveRestore` as shipped | `Main.unity:3257` | Upstream default is OFF; Plume re-introduces it deliberately (SAV-24) |
| Windows/Android file mechanics: `GetDiskFreeSpaceEx`, recycle bin, `/sdcard` migration, `MONO_MANAGED_WATCHER`, `FileSystemWatcher` quirks | `FileUtils.cs:28-186,277`; `App.cs:1607-1680`; `SketchCatalog.cs:44-50` | Replaced by `URLResourceKey` capacity checks and `DispatchSource` file watching |
| Demo mode auto-upload (`PublishAutomatically`) | `U/UserConfig.cs:140-153`; `DemoManager.cs` | Kiosk feature |
| `Multiplayer.cs` | `U/Multiplayer.cs` | Empty class |
| Python 2 tooling and Unity build scripts | `Support/Python/{tbdata,unitybuild}`, `Support/bin/*.py`, `Support/TiltBrushCpp`, `Support/steam`, `Support/gltfViewer.html` | Python 2, Steam/Windows packaging, depend on the external toolkit. Plume's equivalents are `Packages/PlumeCore/Fixtures/tools/tilt_dump.py` and `Tools/import_upstream.py`. The 3D-print brush replacement table (`tbdata/printing.py`) is the only idea worth keeping, for a future STL export (SAV-84) |
| Tiltasaurus file-name prefix and prompt game | `SaveLoadScript.cs:258-277`; `Tiltasaurus.cs` | Separate P2 feature (research/04); not part of persistence |

---

## 4. Implementation notes

**Files that would change**

| Area | Plume files |
|---|---|
| Save, load, autosave, sketchbook | new `StudioKit` target (`SketchLibrary`, `SketchIO`, `AutosaveScheduler`, `SketchProbe`, `SketchbookIndexer`) in `Packages/PlumeCore` (SPEC 1.1); `APP/AppModel.swift`, `APP/PaintDocument.swift`, `APP/Rendering/RenderSession.swift`, `APP/StudioView.swift` (replace the fixture list), `APP/PlumeApp.swift` (`onOpenURL`, `scenePhase`), `project.yml` |
| Loading into the model | `PR/Geometry/SketchLoader.swift` must return strokes **keyed by record index** (including skipped ones as `nil`) so `Sketch` ids and render keys line up; `PackedStroke.key` (`:27`) is assigned on append, so pass explicit keys |
| Timestamps | `PR/Paint/StrokeController.swift:195` (use a sketch clock passed in `LiveFrameContext`), new `SketchClock` in `SM/` |
| Renderer sync | `PR/Core/RenderEngine.swift:24-35` add `removeStrokes([UInt64])` and `replaceStroke(key, PackedStroke)`; `APP/PaintDocument.swift:27-32` forward `.strokesRemoved`, `.strokesModified` |
| Export | new `SketchExport` target (collector, `USDAWriter`, `USDZPackager`, `GLBWriter`), `Packages/PlumeCore/Sources/MiniZip/MiniZip.swift` (`ZipWriter` alignment), new export UI in `APP/` |
| Entitlements and plist | `APP/Plume.entitlements` (iCloud, group-session), `APP/Info.plist` (`NSPhotoLibraryAddUsageDescription`, MIME fix at `:94-96`) |

**Exact values a porter needs**

- Header bytes: `74 69 6C 54` ("tilT" little-endian `0x546C6974`), `10 00` size 16, `01 00` version 1, 8 zero bytes; then a normal ZIP whose offsets are relative to byte 16 (ADR 0005). Entries stored, no Zip64, order `thumbnail.png`, `data.sketch`, `metadata.json`.
- `data.sketch`: sentinel `0xC576A5CD`, version 5; control point 36 bytes; seed backfill multiplier 397.
- Autosave: 3 s debounce, ring 5, name `Autosave_yyyy-MM-dd_HH-mm-ss.tilt`, error disables for the session. Free-space floor 500 MB (upstream) vs SPEC 2 x size + 16 MB.
- Undo repeat: 0.5 s then every 0.15 s. Playback: 54 units/s x 0.1 = 5.4 m/s of pointer-space distance, frame cap 40 m.
- Thumbnail: upstream 256x256 opaque RGB PNG; sketchbook decodes at 128x128; best-guess camera = head position, `LookRotation(boundsCenter - head)`, bounds from the first and last control point of the **last 50 strokes**.
- Export: unit factor 0.1; glTF basis diag(-1,1,1) + swap triangle indices 1 and 2; USD diag(1,1,-1) + swap; both have determinant -1. Batch limit 65,534 vertices (a 32-bit-index GLB or USDZ has no such need, SPEC uses 1 M to 4 M). Alpha: None=OPAQUE, AlphaMask=MASK (cutoff float `Cutoff`), Additive and AlphaBlend=BLEND. Roughness = 1 - `Shininess`. `doubleSided` = brush has culling off.
- Names: node `brush_<DurableName>_g<group>_b<batch>`; texture file `<namespace>_<file>`; USD `/Sketch/Strokes/Group_<id>/Geom/<Brush>_<n>`.
- `FileUtils.SanitizeFilename` keeps ASCII only (`FileUtils.cs:211-219`); Plume should keep Unicode and strip only `/ : \` and leading dots.

**Gotchas**

1. *Loaded strokes are invisible to the model.* Fixing SAV-29 first unblocks save, undo of loaded content, erase, export and thumbnails; everything else in this report depends on it.
2. *Sketch clock.* Without SAV-32 a saved "paint over" sketch is out of order and Tilt Brush rewrites its order when opening it. Pressure is also constant 1 (`StrokeController.swift:192,194`), so saved pressure carries no information.
3. *Deliberate deviations already in Plume code that interop testers should know*: group ids not renumbered (`Sketch.swift:203-205`), `SchemaVersion` 3, private key is `PlumeExtras` with only `ImmersionMode` (`Sketch.swift:89,262`) although SPEC 4.10 specifies key `Plume` with `DocumentId`, `Immersion.Mode`, `Amount`; erase merges per gesture rather than per frame; undo depth capped.
4. *`UndoStack.reset` marks saved* (`Commands.swift:131`), correct for load/new, but make sure an explicit "revert" does not rely on it.
5. *Snapshots*: `Sketch` is a class with value-typed strokes in a dictionary; copy-on-write makes `makeSaveSnapshot` cheap, but it must still be taken on the main actor and carry the undo token (SPEC 4.3).
6. *Colour space of exported vertex colours.* Upstream writes sRGB bytes in `COLOR_0` and the Toolkit decides how to read them from the generator string, which must match `^Tilt Brush ([0-9]+)\.([0-9]+)` (`TiltBrushToolkit/Scripts/Gltf/ImportGltf.cs:413-424, 1369-1401`; "all known versions of Tilt Brush emit srgb colors to gltf"). A glTF with generator `Plume ...` and *linear* colours (SPEC 5.1 step 6) is read by the Toolkit as "unknown space" and guessed sRGB, so it would render too dark there. Pick one convention on purpose (open question 5).
7. *USDZ needs 64-byte aligned stored entries* and the first entry must be the layer; `ZipWriter` has no alignment yet (EXP-01).
8. *ModelIO export is unverified on visionOS.* Treat `MDLAsset.export` as a cross-check, not the primary writer, until tried on device (SPEC V21-V25 already list the USD questions).

**Corrections to statements in `SPEC` / research (checked against this commit)**

Items 9-13 are claims about upstream in `SPEC` or `docs/research/03-fileformat-data.md` that the code does not support. Numbering continues from the gotchas above.

9. SPEC 5.1 step 6 and research/03:480 call `KHR_materials_unlit` "TB precedent". No file in the repo mentions it; upstream marks additive brushes `alphaMode BLEND` only (`GlTF_Material.cs:240-253`).
10. SPEC 5.3 "Scene `extras` (TB `ExportGlTF.cs:168-189`)": `SetExtras` is called only when `doExtras` is true and the GLB export passes `false` (`Export.cs:187-190`, `ExportGlTF.cs:119-122`). Upstream GLBs carry no scene extras.
11. SPEC 5.3 attributes `_TB_UV0` / `_TB_UV1`: upstream attribute names are `TEXCOORD_n`, `_TB_UNITY_TEXCOORD_n`/`_TB_UNITY_NORMAL` for non-conforming layouts and `_TB_TIMESTAMP` (`GlTF_Attributes.cs:20-130`). Textures are not embedded upstream (`GlTF_Image.cs`), and brush textures are `tiltbrush.com` URLs in the default export.
12. SPEC 4.5 says the automatic thumbnail camera is "a port of `SketchControlsScript.cs:3391-3476`: fit the bounding sphere of active strokes, look from the user's last head yaw, 20 degrees above horizontal, FOV 60". The C# looks from the **head position** toward the bounds of the last 50 strokes' end points (`:3412-3446`); the bounding-box variant is camera at the bounds centre backed off by `* 1.375` (`:3448-3476`). The 20 degree/FOV 60 framing is a new design, which is fine, but it is not a port.
13. SPEC 4.4 describes crash restore as Tilt Brush behaviour; it ships disabled (`Main.unity:3257`) and autosave itself is off on Quest.

---

## 5. Open questions for the product owner

1. **Autosave policy.** Always on with silent checkpoints (spec) or explicit Save with a "Save, Don't Save, Cancel" prompt (Tilt Brush)? What is the acceptable loss window (PRD says 10 s, spec says 3 s debounce + 60 s idle file write)?
2. **Where do sketches live in v1.** App Documents only (visible in Files), or iCloud Drive from day one? iCloud adds an entitlement, provisioning, conflict UI (SKB-12/13, 5 d).
3. **Loading model.** Should a sketch opened from the sketchbook be fully editable (upstream behaviour, and required for undo/erase/save), with the current "paint over a backdrop" mode kept only for samples? This is the single biggest P0 and changes the data flow between `PaintDocument`, `RenderSession` and `SketchLoader`.
4. **Playback on load.** Ship the animated reveal (FR-APP-06, P1), with a quick-load gesture and a reduced-motion setting, or load instantly?
5. **glTF colour convention.** Match Tilt Brush (sRGB bytes in `COLOR_0`, generator string `Tilt Brush ...` so the Toolkit decodes correctly) or follow the glTF spec (linear) and accept that the Toolkit will mis-read it? Same question for the generator string and the `GOOGLE_tilt_brush_material` extension (keep, for Toolkit and Icosa viewers).
6. **Export scope for the first release.** USDZ + GLB only? STL/OBJ for 3D printing (S each)? Confirm FBX is out for good (proprietary SDK). Should GLB be a single self-contained file with embedded textures (recommended) rather than upstream's file-plus-URLs?
7. **Particle and billboard brushes in export.** Bake into crossed quads (spec), export raw like upstream, or skip with a warning?
8. **Share targets.** Is Sketchfab direct upload worth building, or is `ShareLink` of a GLB enough? Is Icosa Gallery (browse and publish) part of v1 or a later release?
9. **Open from Files.** Import a copy (spec default, safe) or edit in place (SKB-14)? Keep the MD5-suffix naming for imported copies?
10. **Sample content.** Who produces the showcase sketches (Promoted ones cannot ship without written artist permission)? Do the 36 PerfTest fixtures stay in Release builds (they are bundled unconditionally at `project.yml:60-65`)?
11. **Thumbnail.** 512x512 (spec) or 256x256 (upstream, safest for Open Brush)? Neutral studio background in mixed immersion, or the environment?
12. **Undo depth.** Keep unbounded like upstream, cap at 256 as coded, or use the 200 command / 192 MB budget in the spec? Should hitting the cap warn the user?
13. **Timeline.** Is timestamp playback or scrubbing ever wanted? If not, the timestamps only need to be correct, not the player.
14. **Naming.** `Untitled_N` (upstream, interoperable file names) or `Untitled n` with spaces (spec)? Should rename and duplicate (not upstream) ship in v1 (PRD FR-FIL-01 says yes)?
