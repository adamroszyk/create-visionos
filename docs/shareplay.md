# Paint Together (SharePlay)

Status: built 2026-10-13. Unit-tested in the simulator (`PaintTogetherTests`, 20 tests), app builds and launches. **Never run in a real FaceTime call**: everything marked "device" below is unverified.

Two to five people on a FaceTime call paint one canvas in one shared immersive space, with their spatial Personas around it. Each person's finished strokes appear for everyone; undo, redo, erase, "New canvas" and opening a sketch are shared too.

## Code

| File | What |
|---|---|
| `App/Plume/SharePlay/PaintTogetherActivity.swift` | The `GroupActivity` (`com.100visionapps.plume.paint-together`, type `.createTogether`). Also `Transferable`, so the share sheet can start it without a call. |
| `App/Plume/SharePlay/PaintTogetherWire.swift` | Pure: the wire format, envelopes (chunking) and reassembly. |
| `App/Plume/SharePlay/PaintTogetherState.swift` | Pure: the shared canvas rules (ordering, merge, newcomer catch-up). Input: local actions and received messages. Output: effects. |
| `App/Plume/SharePlay/PaintTogether.swift` | The app side: `GroupSession`, `SystemCoordinator`, `GroupSessionMessenger`, and carrying effects out on `PaintDocument` and the renderer. |
| `App/Plume/SharePlay/PaintTogetherViews.swift` | The Paint Together button (Home, session bar) and the window host (`.paintTogetherHost(model)` in `PlumeApp`). |

Hooks in shared code: `PaintDocument` (`onStrokeCommitted`, `onStrokesActivated`, `onReplaced`, `insertShared`, `setSharedActive`), `RenderSession.sharedPlacement`, `ZoomCommand.lockView` (PlumeRender `ZoomRuntime`), and in `RenderEngine` a fix so a stroke hidden while still queued for upload stays hidden (`pendingHidden`).

## Coordinates

Strokes live in canvas space (Unity left-handed decimetres, ADR 0003). Each device draws them through its own placement (`worldFromTbRoom`) and zoom view. Normally these differ per person: a blank canvas sits at the world origin, a loaded sketch is fitted in front of you, environments are placed in front of you, and two fists move and zoom the painting.

While a session runs:
- **One placement for everyone.** `RenderSession.sharedPlacement = .fixed(S * 0.1)`: the canvas origin at the immersive space's origin, Unity to visionOS axes, 1 canvas unit = 10 cm, no fit scaling, no floor offset (floor detection differs per room). It replaces every per-person placement (blank, loaded sketch, "Place in front of me").
- **The view is locked.** `ZoomCommand.lockView(true)` resets the zoom view to identity and ignores two-fist grabs and every command that moves the view (zoom, auto zoom, nest here). A nest still draws. Syncing grabs instead was rejected: one person moving the painting under everyone else's brush is confusing, and the shared space already lets people walk around it.
- **The system aligns the spaces.** `SystemCoordinator.configuration.supportsGroupImmersiveSpace = true` with `spatialTemplatePreference = .surround` (participants around the painting). The system then places every participant's immersive-space origin at the same physical spot of the shared space, so the same canvas coordinates land in the same place for everyone. **Device:** that the CompositorServices/ARKit world origin of a Metal immersive space is that shared origin.

When the session ends, the placement override and the lock are lifted (the current placement stays until the next canvas change).

## Wire format (version 1)

- `PaintMessage` (Codable enum) in `PaintWireFrame { version, message }`, encoded as a binary property list. A frame of another version is refused and the user is told to update Plume on every device.
- Messages: `hello(established, reply)`, `requestSnapshot`, `snapshot(canvas, strokes)`, `strokes(canvas, strokes)`, `visibility(canvas, changes)`, `newCanvas(canvas)`.
- A stroke (`WireStroke`): `id` (origin participant UUID + serial), brush GUID, `record` = a one-stroke Tilt `data.sketch` (`SketchBinary`, brush index 0; the same bytes a .tilt stores, so seed, flags, colour, size, scale, group, layer, control points with pressure and time round-trip exactly and every device regenerates identical geometry, ADR 0009), `active`, and the `stamp` of its last visibility change.
- Envelopes: every encoded message is cut into pieces of at most 32 000 bytes with a 29-byte header (`"PLTG"`, version, transfer UUID, index, count) and reassembled per sender in any order. **Device:** the real `GroupSessionMessenger` size limit.

## Rules

- **Ordering.** Every change carries a Lamport stamp (`ShareStamp`: time, then peer UUID). A stroke's shown/hidden state is last-writer-wins by stamp; a change that overtakes its stroke is held until the stroke arrives. Any delivery order converges (tested with shuffled delivery).
- **Canvases.** Every stroke message names its canvas (the stamp of the "new canvas" or "opened a sketch" that began it). Older canvas: dropped. Newer canvas than ours: we missed something, so we ask that sender for a snapshot.
- **Joining.** The participant who started the activity (`isLocallyInitiated`) has the canvas. A newcomer says hello; everyone with the canvas replies; the newcomer asks one of them for a snapshot (the whole canvas, hidden strokes included, chunked) and buffers live messages until it arrives. Its own sketch is saved by autosave and replaced. Strokes it paints while joining are put back on the shared canvas afterwards. No answer in 5 s: ask the next one; after six tries, keep its own canvas (with the oldest possible canvas stamp, so it gives way to anyone else's).
- **Attribution.** Received strokes go into the document with `insertShared`: saved with the sketch, rendered under keys from `1 << 60` up, never on the local undo stack, so undo only takes back your own strokes. Undo, redo and erase of any stroke are sent as visibility changes.
- **Saving.** The shared canvas autosaves on every device as a new sketch.
- **Immersion.** The group's immersion style (`groupImmersionStyle`) is followed.

## Not done / unverified

- Everything in a real FaceTime call: activation, joining, Personas, alignment, message size, latency, immersion style following. None of it can run in the simulator.
- Environment, nest and zoom are not shared (each device keeps its own environment; zoom is locked).
- Live strokes in progress are not streamed; others see a stroke when it is finished.
- `NSSupportsGroupActivities` in Info.plist and the `com.apple.developer.group-session` entitlement are set; the App ID needs the Group Activities capability enabled in the developer portal before a device build.
