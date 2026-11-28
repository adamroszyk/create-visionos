# Legal and licensing

Status: working rules for the team, not legal advice. Have counsel review before App Store submission.

## Code license

- Tilt Brush (https://github.com/googlevr/tilt-brush) is Apache License 2.0, © 2020 Google LLC.
- Plume ports Tilt Brush algorithms (brush geometry, the `.tilt` codec, StatelessRng, TrTransform and so on). Ported files are derivative works, so:
  - Plume as a whole ships under **Apache-2.0** (`LICENSE` at the repo root).
  - Every ported file keeps a header naming the upstream source and Google's copyright line:
    `// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.`
  - `NOTICE` carries the attribution, and the app shows it in Settings → Acknowledgements (task `APP-ACK-01`).
- Apache-2.0 allows commercial, closed-distribution apps. We may keep later original code proprietary if we split it into separately licensed modules. Decide this before 1.0 (open question in the PRD).

## Assets

- Brush textures, environment meshes and sounds in the Tilt Brush repo are covered by the same Apache-2.0 license.
- Copied assets are listed in `Resources/THIRD_PARTY_ASSETS.md`, with their upstream path and license.
- Sample sketches under `Support/Sketches/Promoted` in the upstream repo are artists' work published in the repo. Use them **only as test fixtures**, never as marketing or bundled content, unless the artist gives written permission.

## Trademark ("Tilt Brush" name and logo)

From the upstream `BRAND_GUIDELINES.md`:

- **Don't** use "Tilt Brush", or anything confusingly similar, in the product name, company name, domain, App Store keywords used as a name, or social handles.
- **Don't** use the Tilt Brush logo anywhere.
- **Allowed** descriptive references, for example: "Plume is based on the Tilt Brush technology", "opens Tilt Brush sketches (.tilt)".
- Don't use the name as a verb or possessive, and don't stylize it differently from the surrounding text.

"Plume" is a **working codename**. Before TestFlight, run a trademark search for the final name in Class 9 and Class 42 and check the App Store (PRD open question Q1). The name is set in one place: `project.yml` → `settings.base.PRODUCT_NAME` and `INFOPLIST_KEY_CFBundleDisplayName`.

## Apple

- Don't use "Vision Pro" or "visionOS" in the app name (App Store Review Guidelines 2.3.x / Apple trademark list). "for Apple Vision Pro" is allowed in marketing copy if it follows Apple's guidelines.
- Microphone use (for audio-reactive brushes) needs `NSMicrophoneUsageDescription`. Hand tracking needs `NSHandsTrackingUsageDescription`, and world sensing needs `NSWorldSensingUsageDescription`.

## Open Brush interoperability

- Open Brush (icosa-foundation) is also Apache-2.0. We read and write its published `.tilt` extensions for compatibility.
- If we copy any Open Brush code, its file header must say so and `NOTICE` must be updated.
- Sharing to the Icosa Gallery is subject to their API terms (P2 feature).
