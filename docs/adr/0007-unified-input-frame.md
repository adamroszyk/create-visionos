# ADR 0007: One logical InputFrame fed by device sources

- Status: Accepted
- Date: 2026-10-09

## Decision
- Tools and UI consume only `InputFrame` (PlumeInput). Its fields mirror Tilt Brush `InputManager.SketchCommands`, so tool logic ports one to one.
- Sources:
  - ARKit hand tracking: `handAnchors(at: trackableAnchorTime)`.
  - CompositorLayer `onSpatialEvent`: gaze+pinch with `selectionRay` and `trackingAreaIdentifier`.
  - GameController plus ARKit `AccessoryTrackingProvider`: Logitech Muse (`GCStylus`, with tip pressure and haptics) and PS VR2 Sense.
  - `ReplayInputSource`, for the simulator, CI and bug repro.
- An `InputProfile` (hands, stylus+hand, controllers) is picked from the connected devices and the held chirality.
- **The pinch rule:** a pinch whose spatial event carries a `trackingAreaIdentifier` is UI and never starts a stroke.

## Consequences
- The simulator, which has no hands, can still exercise tools through replay.
- Accessory support slots in without touching tools.
