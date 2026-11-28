# Plume: Content Brief

| | |
|---|---|
| Doc owner | Product (100visionapps) |
| Status | Draft v0.1, 2026-10-09 |
| Codename | **Plume** (working name; see [legal-and-licensing.md](legal-and-licensing.md)) |
| Related | [PRD](01-prd.md) · [TDD](02-tdd.md) · [Roadmap](03-roadmap.md) · [Test plan](04-test-plan.md) |

## 1. One-liner

**Paint with light in your room.** Plume is a native Apple Vision Pro app for painting in three dimensions with your hands, a Logitech Muse stylus or PS VR2 Sense controllers. It is based on the Tilt Brush technology and opens existing Tilt Brush and Open Brush sketches.

## 2. Why now

- Tilt Brush defined VR painting from 2016 to 2021. Google archived it and open-sourced it under Apache-2.0. The community fork (Open Brush) keeps it alive on Quest and PC, but there is **no native Vision Pro version**.
- visionOS 26 added what a serious 3D painting app needs:
  - tracked spatial accessories: the Logitech Muse stylus with pressure and haptics, and PS VR2 Sense controllers
  - faster hand tracking
  - Metal immersive rendering with passthrough, progressive immersion and system hover over custom UI
- Vision Pro's passthrough quality makes painting *in your real room* the headline, rather than painting inside a void.

## 3. Audience

| Segment | Who | What they want | How we reach them |
|---|---|---|---|
| **Primary: Vision Pro early adopters** | Owners looking for "show-off" apps that only make sense in spatial computing | Instant delight in the first 60 seconds, no tutorial wall | App Store feature pitch, social clips of painting in a real room |
| **Secondary: VR artists** | Existing Tilt Brush / Open Brush artists with years of `.tilt` sketches | Their brushes behave the same, their sketches open, a pro toolset (stencils, mirror, straight edge, selection) | Discord / Icosa community, "opens your .tilt files" |
| **Tertiary: creative professionals and educators** | Designers, set and stage designers, teachers | Spatial sketching for ideation, export to USDZ/glTF for Reality Composer Pro, Keynote and Quick Look | Apple design community, USDZ export story |

## 4. Positioning

- **Category:** creative / graphics & design.
- **Against Open Brush (Quest/PC):** native, passthrough-first, visionOS-grade UI and stylus support. We share the file format rather than competing on it.
- **Against existing visionOS drawing apps:** Tilt Brush–grade brushes (dozens of animated, glowing, volumetric brushes), proven tools, and file compatibility with a large existing sketch corpus. The [platform research](research/05-platform-research.md) lists the competitors.
- **Proof points:**
  1. Paint over passthrough with bare hands in under 10 seconds from launch.
  2. Pressure-sensitive painting with Logitech Muse.
  3. Open any Tilt Brush sketch.
  4. Export a USDZ that opens in Quick Look on iPhone.

## 5. Brand and tone

- **Personality:** luminous, playful, crafted. The UI recedes and the art glows.
- **Voice:** short, warm, encouraging. Talk to an artist, not a technician. "Pinch to paint", not "Perform a pinch gesture to initiate stroke".
- **Visual language:** visionOS glass for windows. The in-scene palette uses soft emissive edges that echo the brushes. Avoid copying the Tilt Brush look or iconography (trademark), but keep the brush *names* that artists know, which are functional descriptors such as "Ink", "Light", "Smoke" or "Electricity".

## 6. Content inventory (what ships in the app)

| Content | Source | Owner | P |
|---|---|---|---|
| Brush set (curated MVP, then full) | Ported from Tilt Brush descriptors, shaders and textures. See [brush catalog](06-brush-catalog.md). | Graphics | P0 / P1 |
| Brush icons | Upstream PNGs (Apache-2.0), restyled later | Design | P0 |
| Color presets / swatches | New | Design | P0 |
| Onboarding (3 steps: pinch to paint, palette, two-hand grab) | New copy and animation | Design + Eng | P0 |
| Lighting preset for passthrough | New (fixed key and fill) | Graphics | P0 |
| Environments (skybox, ground, lights) | Upstream environment presets, re-exported | Graphics | P1 |
| Showcase sketches | **Commissioned or licensed only.** Upstream "Promoted" sketches are fixtures, not content. | Product | P1 |
| Sound design (UI ticks, grab loop, detents) | New, replacing haptics for bare hands | Audio | P0 (minimal) |
| Help / tips | New | Product | P1 |
| Acknowledgements (Apache NOTICE) | `NOTICE` | Eng | P0 |

## 7. App Store content plan (pre-launch)

- **Name** (≤ 30 chars): TBD. Subtitle (≤ 30 chars), draft: "Paint with light in 3D".
- **Keywords:** 3D painting, draw, sketch, art, spatial, stylus, VR art, sculpt, light painting, tilt (descriptive only; legal review required).
- **Screenshots** (visionOS 3840×2160, ×5):
  1. a hero painting in a real living room
  2. stylus close-up
  3. the brush palette on the hand
  4. a full environment
  5. USDZ in Quick Look on iPhone
- **App preview video:** 15–30 s, captured on device with Reality Composer Pro capture / Developer Capture.
- **Privacy nutrition label:** no data collected (P0). Hand and world data never leave the device.

## 8. Success metrics (first 90 days)

| Metric | Target |
|---|---|
| First stroke within 30 s of first launch | ≥ 85 % of new users |
| D1 / D7 retention | ≥ 35 % / ≥ 15 % |
| Sessions with ≥ 1 saved sketch | ≥ 50 % |
| Crash-free sessions | ≥ 99.5 % |
| Frame rate during painting | 90 fps sustained at the P95 sketch size (see TDD perf budget) |
| App Store rating | ≥ 4.5 |

## 9. Out of scope for content

- Google Poly, Google Drive, YouTube or Sketchfab integrations from the original (services gone or not relevant).
- Any use of the Tilt Brush logo, splash or intro sketch ("powered by" prefabs).
