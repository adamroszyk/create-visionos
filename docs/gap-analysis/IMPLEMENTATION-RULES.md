# Rules for implementation agents

Read this together with `docs/gap-analysis/00-briefing.md`, `CLAUDE.md`, `docs/CONTEXT.md` and the area reports named in your task.
The gap rows you are closing are in `docs/gap-analysis/all-gaps.csv` (`grep` your IDs) and in the area report that defines them
(upstream `path:line` and exact values are there; the upstream clone is at `../TiltBrush`).

## Working tree and ownership
- Plume repo: `<local checkout>`. **Paths contain spaces: always quote them.**
- Several agents edit the same working tree **at the same time**. Each task lists the files and folders **you own**. Edit only those.
  If you need a change elsewhere, do **not** make it: describe it precisely in your final report (file, change, why).
- Everything is uncommitted. **Never run `git commit`, `git stash`, `git checkout`, `git reset`, `git clean` or anything else that changes git state.**
- Other agents' edits may make a build or test fail transiently (a half-finished change in a file you do not own). Wait a minute and
  retry; never "fix" a file you do not own. Run the tests of *your* area with `--filter`, and the whole package suite once at the end.

## Build and test isolation (parallel builds collide)
- Always give SwiftPM your own scratch path: `swift test --scratch-path /private/tmp/claude-501/<yourname>-scratch ...`
  (also for `swift build` and `swift run`). Run package commands from `Packages/PlumeCore` or `Packages/PlumeRender`.
- Only the agent that owns `project.yml` / the app may run `xcodegen` and `xcodebuild` (with its own `-derivedDataPath` under
  `/private/tmp/claude-501/`, and `CODE_SIGNING_ALLOWED=NO`, simulator destination `platform=visionOS Simulator,name=Plume Vision Pro`).
  Nobody else runs them. Never touch the headset (`devicectl`).
- Offscreen rendering for visual checks: `swift run --scratch-path ... plume-render <sketch.tilt> out.png [--mixed --stereo]` and
  `plume-render --paint out.png --brush <Name> --size <n>` (from `Packages/PlumeRender`). View the PNGs with the Read tool.

## Quality bar
- Match the surrounding code (2-space indent, the licence header used in neighbouring files, comments only for non-obvious quirks).
  Ported upstream behaviour keeps its attribution header and names the C# source.
- Every behaviour change ships with tests that would fail without it. Keep `swift test` green in `Packages/PlumeCore` and `Packages/PlumeRender`.
- Prefer the exact upstream values and formulas in the reports over guesses; where you must choose, say so in your report.
- No new third-party dependencies. Do not edit `docs/gap-analysis/*` (the coordinator updates row statuses from your report).

## Progress log and final report
- Keep a running log at `/private/tmp/claude-501/-Users-adam-Documents-October-2026-TiltBrush/eeb347f3-1dcb-42f9-af44-8e3138ccf60a/scratchpad/reports/<yourname>.md`
  (files changed so far, what works, what is left). Update it as you go: if you are cut off, the coordinator recovers from it.
- Finish with a report of at most 30 lines: files changed, tests added and the commands/results, gap IDs closed or partly closed,
  decisions and deviations, what remains, and any change you need from another owner.
