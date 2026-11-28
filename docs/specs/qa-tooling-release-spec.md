# Plume: quality, tooling, CI and release specification

| | |
|---|---|
| Status | Draft v1, 2026-10-09 |
| Scope | Bootstrapping a new M4 Mac, build, test (Mac, simulator, device), profiling, CI/CD, coding standards, TestFlight and App Store release |
| Follows | `docs/CONTEXT.md` (D1–D10 are settled). ADR 0003 (canvas space), `docs/legal-and-licensing.md`, `docs/00-content-brief.md` |
| Inputs | `project.yml`, `Packages/PlumeCore` (Package.swift, Tests, Fixtures, `tilt_dump.py`), `Tools/import_upstream.py`, research 01 §6.12, 02 §8, 03 §7, 05 §1.8 and §7 |
| Sibling specs | The input/UI spec (`docs/specs/input-ui-spec.md`; VERIFY the final filename) owns the detailed interaction scripts. This spec owns the general smoke, performance, thermal, memory, content and release scripts and the acceptance criteria for them. |

Task IDs: `TOOL-xx` (tooling/CI), `QA-xx` (test infrastructure and test passes), `REL-xx` (release). `ext:` in a dependency column means work owned by another spec. `VERIFY(QA-01: …)` marks a claim that must be confirmed on Xcode 26 or a device. §6.5 gives the tag policy.

---

## 0. Research findings that shape this plan

| # | Finding | Consequence | Source |
|---|---|---|---|
| F1 | Apple: "UI testing isn't available to apps you build using the visionOS SDK." | XCUITest cannot drive the native Plume app. UI automation uses an **in-app scenario runner** driven through `simctl`/`devicectl` (§2.6) plus hosted unit tests. `PlumeUITests` stays as a spike only. VERIFY(QA-01: `XCUI_UI_TESTING_AVAILABLE` on Xcode 26.x visionOS SDK). | developer.apple.com/documentation/xcuiautomation |
| F2 | GitHub `macos-26` (arm64) image 20260907: Xcode 26.0.1–26.6 (default 26.6), visionOS SDK 26.5 with Xcode 26.5/26.6, visionOS **simulator runtimes 26.2, 26.4, 26.5**, device "Apple Vision Pro". `macos-15` image: default Xcode 16.4, plus 26.0.1–26.3 and visionOS runtimes 2.3–2.5, 26.1, 26.2. | Run app CI on `macos-26` with Xcode 26.6. The runtime is preinstalled, and `xcodebuild -downloadPlatform visionOS` is only a fallback. | github.com/actions/runner-images (macos-26-arm64 / macos-15-arm64 READMEs) |
| F3 | Xcode 26 ships the **Metal toolchain as a separate component**. Without it, builds fail with "missing Metal Toolchain" or hang. | Bootstrap and CI run `xcodebuild -downloadComponent MetalToolchain` and check it with `xcrun --find metal`. VERIFY(QA-01: exact component name and whether it is preinstalled on runner images). | CircleCI KB "Metal Toolchain missing in Xcode 26"; Apple forums 802155 |
| F4 | The simulator's Metal device is "similar to an Apple family 2 GPU": no programmable blending; depth, stencil and MSAA textures must use private storage only; no 2× MSAA; no writes to sRGB textures; constant-buffer offsets aligned to 256 B; at most 14 constant buffers of at most 64 KB. Also "You can't use Xcode to analyze the memory footprint or measure performance when running in Simulator." | The simulator is for behaviour, not pixels or performance. Golden images and performance gates run on Apple-GPU Macs and on the device. PlumeRender needs a capability-checked simulator path. | developer.apple.com/documentation/metal/developing-metal-apps-that-run-in-simulator |
| F5 | GitHub arm64 macOS runners are VMs, and GitHub lists Metal Performance Shaders as unsupported there because of Virtualization-framework limits. Metal under a paravirtual GPU is limited or uncertain. | Golden-image tests are **authoritative only on a real Apple GPU** (the M4 reference Mac or an optional self-hosted runner). Hosted CI runs them in `auto` mode, which skips on paravirtual or missing GPUs. | docs.github.com runner reference; eclecticlight.co (paravirtual GPU) |
| F6 | MetricKit on visionOS delivers **diagnostics only**: crashes, hangs, high energy use (CPU exceptions) and disk writes. It reports no performance metrics. | Performance telemetry comes from our own signposts and device test passes. Crash reporting uses MetricKit diagnostics plus Xcode Organizer (§7.6). | developer.apple.com/documentation/metrickit |
| F7 | `com.apple.developer.kernel.increased-memory-limit` is documented for visionOS 2.5+, but forum reports say the key was rejected at visionOS validation. A forum answer gives the per-app limit as about **5 GB**. Apple says to use `os_proc_available_memory()`. | Memory budgets assume no entitlement and a 5 GB ceiling (VERIFY). REL-07 tests the entitlement with a real upload. A runtime memory governor is required. | Apple entitlement docs; forums 750251, 801491 |
| F8 | App Store uploads must be built with Xcode 26+ / visionOS 26 SDK (since 2026-04-28). Required-reason API declarations in privacy manifests have been enforced since 2024-05-01. New age-rating questions took effect 2026-01-31. | Covered in the release plan (§7). | developer.apple.com/news/upcoming-requirements |
| F9 | Measured locally: re-running `tilt_dump.py` on the committed fixtures reproduces `goldens.json` **byte for byte** (`LC_ALL=C` glob order). | CI checks this byte-for-byte (`make goldens-check`). | local run, 2026-10-09 |
| F10 | Upstream content at `c5fb867`: brush audio 57 MB (126 WAV), UI and tool audio about 45 MB (including 35 MB of intro music), cubemaps 100 MB (PSD/EXR/PNG), 15 environment prefabs plus FBX meshes. Logos and intro assets are present (`TiltBrushLogo*.png`, `Environments/Intro`, `TiltBrush_Intro*.wav`, `EmbeddedSketches`). | Content must be converted (WAV→AAC/CAF, cubemaps→compressed) to meet an asset budget. A denylist audit keeps logos and intro content out (§2.10). | local survey of `../TiltBrush` |

---

## 1. Bootstrap on a new M4 Mac

### 1.1 Prerequisites
- Apple-silicon Mac (M4, 24 GB or more recommended) on **macOS 26.2 or later**. Xcode 26.4+ needs 26.2+, and Xcode 27 needs 26.6+ (research 05 §7).
- An Apple Developer Program team with Admin access for signing, plus an Apple Vision Pro (M2 or M5) for device work.
- About 60 GB free disk: Xcode, the visionOS runtime, DerivedData and fixtures.
- Clone into a **path without spaces** (`~/Developer/Plume`). All scripts quote paths, but Make functions split on spaces. The current working copy (`…/iOS and VisionOS Projects/Plume`) works only for recipes that use `$(CURDIR)` quoted.

### 1.2 Exact commands
```bash
# 0. OS
sw_vers                                   # expect ProductVersion >= 26.2

# 1. Xcode 26.x (Mac App Store or developer.apple.com/download/all). Xcode 27 may be installed side by side,
#    but D10 pins builds to Xcode 26.x until an ADR changes it.
sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer
sudo xcodebuild -license accept
sudo xcodebuild -runFirstLaunch
xcodebuild -downloadPlatform visionOS     # visionOS simulator runtime matching this Xcode
xcodebuild -downloadComponent MetalToolchain   # VERIFY(QA-01: component name on 26.x)
xcodebuild -version
xcrun --find metal                        # must resolve
xcrun simctl list runtimes | grep -i visionos

# 2. Homebrew and helpers
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
echo 'eval "$(/opt/homebrew/bin/brew shellenv)"' >> ~/.zprofile
eval "$(/opt/homebrew/bin/brew shellenv)"
brew install xcodegen                     # convenience; builds use the pinned copy in .tools/ (make tools)
brew install imagemagick                  # optional: quick local `compare` of images

# 3. Clone
mkdir -p ~/Developer && cd ~/Developer
git clone git@github.com:<org>/plume.git Plume                    # remote created in TOOL-07
git clone https://github.com/googlevr/tilt-brush.git TiltBrush     # optional reference checkout (sibling dir)
git -C TiltBrush checkout --detach c5fb8671934fe4f164ce315c675367d46267b1b5
cd Plume

# 4. Signing team: Xcode > Settings > Accounts > add your Apple ID.
#    Team ID: developer.apple.com > Account > Membership details.
DEVELOPMENT_TEAM=ABCDE12345 make bootstrap
```

### 1.3 What `make bootstrap` does (in order)
1. `scripts/doctor.sh` checks the following and fails with a fix-it line for each problem:
   - Xcode ≥ 26.0 is selected;
   - a visionOS runtime is present;
   - `xcrun --find metal` resolves;
   - `python3` ≥ 3.9;
   - free disk space ≥ 30 GB;
   - Rosetta is not required.
2. `scripts/install-tools.sh` installs the pinned XcodeGen (`XCODEGEN_VERSION` and `XCODEGEN_SHA256` from `scripts/versions.env`) into `.tools/bin/`. The release zip is downloaded and checked against its SHA-256.
3. `git config core.hooksPath scripts/hooks` installs the commit-msg and pre-commit hooks.
4. `scripts/setup-signing.sh` writes `Config/Local.xcconfig` (gitignored) with `DEVELOPMENT_TEAM` from the environment, or prompts for it. If the file already exists, it is left alone.
5. If `$(TILTBRUSH_DIR)` (default `../TiltBrush`) contains `Assets/Resources/Brushes`:
   - `make import-upstream` runs `python3 -I Tools/import_upstream.py`, then the content audit, then shows `git diff --stat`;
   - it refuses to run if the checkout is not at `UPSTREAM_TILTBRUSH_SHA`;
   - if the checkout is absent, it prints a note and skips.
6. `make generate` runs `xcodegen generate` and produces `Plume.xcodeproj`.
7. `make test-core` runs `swift test` for PlumeCore and must pass.
8. It prints the next steps: `make run-sim`, then open `Plume.xcodeproj`.

### 1.4 Signing setup (required project.yml change, TOOL-03)
`project.yml` currently has `DEVELOPMENT_TEAM: ${DEVELOPMENT_TEAM}`. XcodeGen expands that at generation time, which would bake one developer's team into the committed `Plume.xcodeproj`. The fix:

```yaml
# project.yml (coordinator applies)
configFiles:
  Debug: Config/Base.xcconfig
  Release: Config/Base.xcconfig
settings:
  base:
    # remove DEVELOPMENT_TEAM from here; it comes from Config/Local.xcconfig
    CODE_SIGN_STYLE: Automatic
targets:
  Plume:
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: $(PLUME_BUNDLE_PREFIX).plume     # likewise .tests, .uitests, .lab
```
```
// Config/Base.xcconfig (committed)
PLUME_BUNDLE_PREFIX = com.100visionapps
DEVELOPMENT_TEAM =
#include? "Local.xcconfig"
```
```
// Config/Local.xcconfig (gitignored; created by scripts/setup-signing.sh)
DEVELOPMENT_TEAM = ABCDE12345
// Contributors outside the 100visionapps team also override:
// PLUME_BUNDLE_PREFIX = com.example.yourname
```
Add these entries to `.gitignore`: `Config/Local.xcconfig`, `.tools/`, `*.trace`.

### 1.5 First run in the simulator
```bash
make run-sim          # = generate, sim.sh ensure, xcodebuild build, simctl install, simctl launch
# or interactively:
open Plume.xcodeproj   # scheme "Plume", destination "Apple Vision Pro" (visionOS 26.x simulator) > Run
```
Expected result:
- the Studio window appears;
- "Enter" opens the immersive space in `.mixed` immersion over a simulated scene;
- gaze+pinch works through the Mac pointer.

Hand tracking is not available in the simulator, so painting there uses replayed input (§2.7).

### 1.6 First run on a Vision Pro
1. **Pairing over Wi-Fi.** The Mac and the Vision Pro must be on the same network, with no client isolation.
   1. On the Vision Pro, open Settings → General → Remote Devices.
   2. In Xcode, open Window → Devices and Simulators (shown as "Device Hub" in newer Xcode; VERIFY(QA-01: which Xcode version renamed it)), select the Vision Pro, choose Pair, and enter the code shown in the headset.
2. **Developer Mode.** On the Vision Pro, open Settings → Privacy & Security → Developer Mode → On, restart, and confirm. The toggle appears only after the headset has been paired with Xcode.
3. **Developer Strap (optional).** This is a USB-C wired connection. Installs and Instruments sessions are faster over it, so use it for perf work. VERIFY(QA-01: whether the strap is compatible with the M5 Vision Pro).
4. **Run.** Select the device as the destination and press Run. Automatic signing registers the device to the team.
   - On first entry to the immersive space, accept the hand-tracking and world-sensing prompts.
   - The microphone prompt appears only when an audio-reactive mode is enabled.
5. **From the command line:**
   - `xcrun devicectl list devices` to find the device;
   - `make run-device DEVICE=<udid>`;
   - `make test-device DEVICE=<udid>`.

### 1.7 Makefile (complete; recipes are TAB-indented)
```make
# Plume Makefile. Spec: docs/specs/qa-tooling-release-spec.md section 1.7. Run from the repo root.
SHELL := /bin/bash
.SHELLFLAGS := -eu -o pipefail -c
.DEFAULT_GOAL := help
MAKEFLAGS += --no-print-directory
include scripts/versions.env

CORE          := Packages/PlumeCore
RENDER        := Packages/PlumeRender
PROJECT       := Plume.xcodeproj
SCHEME        := Plume
BUNDLE_ID     := com.100visionapps.plume
DD            := build/DerivedData
RESULTS       := build/results
FIXTURES_DIR  := build/fixtures
SIM_NAME      ?= Plume Vision Pro
DEVICE        ?=
TILTBRUSH_DIR ?= ../TiltBrush
GOLDEN_MODE   ?= required
XCODEGEN      := .tools/bin/xcodegen
STAMP         := $(shell date +%Y%m%d-%H%M%S)
SIM_APP       := $(DD)/Build/Products/Debug-xrsimulator/Plume.app
XCB           := xcodebuild -project $(PROJECT) -scheme $(SCHEME) -derivedDataPath $(DD)

.PHONY: help bootstrap doctor tools generate test-core test-sim test-device test-render lint format \
        golden goldens-check import-upstream content-check fixtures run-sim run-device perf-core \
        profile archive verify-report clean

help: ## List targets
	@grep -hE '^[a-z-]+:.*## ' Makefile | awk -F':.*## ' '{printf "  %-16s %s\n", $$1, $$2}'

bootstrap: ## First-time setup: tools, hooks, signing, optional upstream import, project, core tests
	scripts/doctor.sh
	scripts/install-tools.sh
	git config core.hooksPath scripts/hooks
	scripts/setup-signing.sh
	@if [ -d "$(TILTBRUSH_DIR)/Assets/Resources/Brushes" ]; then \
	  $(MAKE) import-upstream TILTBRUSH_DIR="$(TILTBRUSH_DIR)"; \
	else echo "note: no Tilt Brush checkout at $(TILTBRUSH_DIR); skipping import-upstream"; fi
	$(MAKE) generate
	$(MAKE) test-core
	@echo "bootstrap OK. Next: make run-sim"

doctor: ## Check the toolchain
	scripts/doctor.sh

tools: ## Install pinned tools into .tools/
	scripts/install-tools.sh

generate: ## Regenerate Plume.xcodeproj from project.yml (commit the result)
	@test -x "$(XCODEGEN)" || scripts/install-tools.sh
	"$(XCODEGEN)" generate --spec project.yml --quiet

test-core: ## PlumeCore unit + golden-data tests on the Mac
	@mkdir -p "$(RESULTS)"
	swift test --package-path "$(CORE)" --parallel --xunit-output "$(RESULTS)/core.xml"

test-sim: generate ## Hosted app tests + scenario smoke tests in the visionOS simulator
	@mkdir -p "$(RESULTS)"
	UDID="$$(scripts/sim.sh ensure "$(SIM_NAME)")"; \
	$(XCB) -testPlan Plume-CI -destination "id=$$UDID" CODE_SIGNING_ALLOWED=NO -quiet build-for-testing && \
	$(XCB) -testPlan Plume-CI -destination "id=$$UDID" -resultBundlePath "$(RESULTS)/sim-$(STAMP).xcresult" test-without-building && \
	scripts/run-scenario.sh --udid "$$UDID" --app "$(SIM_APP)" --out "$(RESULTS)/scenarios-$(STAMP)" App/Scenarios/ci/*.json

test-device: generate ## Device test plan + device scenarios (DEVICE=<udid>)
	@test -n "$(DEVICE)" || { echo "usage: make test-device DEVICE=<udid>  (xcrun devicectl list devices)"; exit 2; }
	@mkdir -p "$(RESULTS)"
	scripts/fetch-fixtures.sh --dest "$(FIXTURES_DIR)" --set device
	$(XCB) -testPlan Plume-Device -destination "platform=visionOS,id=$(DEVICE)" -allowProvisioningUpdates \
	  -resultBundlePath "$(RESULTS)/device-$(STAMP).xcresult" test
	scripts/device.sh scenario --device "$(DEVICE)" --out "$(RESULTS)/device-scenarios-$(STAMP)" App/Scenarios/device/*.json

test-render: ## PlumeRender golden-image tests on the Mac GPU (GOLDEN_MODE=required|auto|update)
	@mkdir -p "$(RESULTS)"
	cd "$(RENDER)" && TEST_RUNNER_PLUME_GOLDEN_MODE="$(GOLDEN_MODE)" TEST_RUNNER_PLUME_RESULTS_DIR="$(CURDIR)/$(RESULTS)/golden" \
	  xcodebuild test -scheme PlumeRender -destination 'platform=macOS,arch=arm64' \
	  -derivedDataPath "$(CURDIR)/build/DerivedData-render" -resultBundlePath "$(CURDIR)/$(RESULTS)/render-$(STAMP).xcresult"

lint: ## swift-format lint + repo rules (headers, imports, VERIFY ids, trademark strings)
	scripts/lint.sh

format: ## Format all tracked Swift files in place
	git ls-files -z -- '*.swift' | xargs -0 xcrun swift-format format --in-place --parallel --configuration .swift-format

golden: ## Re-record REGRESSION goldens (mesh + image) and print a review report
	PLUME_GOLDEN_MODE=update swift test --package-path "$(CORE)" --filter 'RegressionGolden'
	$(MAKE) test-render GOLDEN_MODE=update
	scripts/golden-report.sh

goldens-check: ## Format goldens must reproduce byte-for-byte from tilt_dump.py
	scripts/goldens-check.sh

import-upstream: ## Re-import brushes/environments/content from TILTBRUSH_DIR (pinned SHA only)
	@sha="$$(git -C "$(TILTBRUSH_DIR)" rev-parse HEAD)"; test "$$sha" = "$(UPSTREAM_TILTBRUSH_SHA)" || \
	  { echo "error: $(TILTBRUSH_DIR) is at $$sha, expected $(UPSTREAM_TILTBRUSH_SHA)"; exit 1; }
	python3 -I Tools/import_upstream.py "$(TILTBRUSH_DIR)"
	python3 -I scripts/content-audit.py --upstream "$(TILTBRUSH_DIR)"
	git --no-pager diff --stat -- Resources "$(CORE)/Sources/BrushKit/Resources"

content-check: ## License/trademark audit + asset-size budget on the source tree
	python3 -I scripts/content-audit.py
	python3 -I scripts/asset-budget.py --source

fixtures: ## Download external fixtures (Promoted sketches; SHA-256 pinned)
	scripts/fetch-fixtures.sh --dest "$(FIXTURES_DIR)" --set all

run-sim: generate ## Build, install and launch in the simulator
	UDID="$$(scripts/sim.sh ensure "$(SIM_NAME)")"; \
	$(XCB) -destination "id=$$UDID" CODE_SIGNING_ALLOWED=NO -quiet build && \
	scripts/sim.sh install "$$UDID" "$(SIM_APP)" && scripts/sim.sh launch "$$UDID" "$(BUNDLE_ID)"

run-device: generate ## Build, install and launch on DEVICE=<udid>
	@test -n "$(DEVICE)" || { echo "usage: make run-device DEVICE=<udid>"; exit 2; }
	$(XCB) -destination "platform=visionOS,id=$(DEVICE)" -allowProvisioningUpdates -quiet build
	scripts/device.sh install --device "$(DEVICE)" "$(DD)/Build/Products/Debug-xros/Plume.app"
	scripts/device.sh launch --device "$(DEVICE)" "$(BUNDLE_ID)"

perf-core: fixtures ## PlumeCore perf tests in release mode (strict budgets only on the reference Mac)
	PLUME_EXTERNAL_FIXTURES="$(CURDIR)/$(FIXTURES_DIR)" swift test --package-path "$(CORE)" -c release \
	  -Xswiftc -enable-testing --filter 'PerfTests|PromotedCorpusTests'

profile: ## Record an Instruments trace on DEVICE (TEMPLATE="Metal System Trace", SECONDS=30)
	scripts/profile.sh --device "$(DEVICE)" --template "$${TEMPLATE:-Metal System Trace}" --seconds "$${SECONDS:-30}"

archive: generate ## Release archive (+ TestFlight upload when ASC_* env vars are set)
	scripts/archive.sh

verify-report: ## List all VERIFY tags with their task IDs
	scripts/verify-report.sh

clean: ## Remove build outputs (keeps .tools, fixture cache, simulators)
	rm -rf build/DerivedData build/DerivedData-render build/results build/logs "$(CORE)/.build" "$(RENDER)/.build"
```
Product directories: `Debug-xrsimulator` (simulator) and `Debug-xros` (device). Test-process environment variables pass through `xcodebuild` only when they carry the `TEST_RUNNER_` prefix.

### 1.8 `scripts/` helpers
| Script | Interface | Behaviour |
|---|---|---|
| `versions.env` | sourced by bash, included by make (`KEY=value`, no spaces or quotes) | `XCODE_VERSION=26.6`, `XCODE_MIN=26.0`, `VISIONOS_SIM_OS=26.5`, `XCODEGEN_VERSION=2.44.1` (VERIFY(TOOL-02: latest release)), `XCODEGEN_SHA256=<set in TOOL-02>`, `UPSTREAM_TILTBRUSH_SHA=c5fb8671934fe4f164ce315c675367d46267b1b5` |
| `doctor.sh` | none | Environment checks (§1.3 step 1). Exit 1 with fix-it lines. |
| `install-tools.sh` | none | Pinned XcodeGen into `.tools/bin`, verified by SHA-256. |
| `setup-signing.sh` | env `DEVELOPMENT_TEAM` | Creates `Config/Local.xcconfig` if missing. |
| `sim.sh` | `ensure <name>` → prints UDID; `install <udid> <app>`; `launch <udid> <bundle> [args]`; `container <udid> <bundle>`; `shutdown <udid>`; `reset <udid>` | Resolves the newest available visionOS runtime and the "Apple Vision Pro" device type from `xcrun simctl list -j` (runtime match: `platform == "visionOS"` or identifier contains `xrOS`), then runs `simctl create` if the device is missing, `simctl boot`, and `simctl bootstatus -b`. |
| `device.sh` | `list`; `install --device <id> <app>`; `launch --device <id> <bundle> [args]`; `push`/`pull` (app data container); `scenario --device <id> --out <dir> <json…>` | Wraps `xcrun devicectl` (`device install app`, `device process launch`, `device copy to/from --domain-type appDataContainer`). VERIFY(TOOL-14: devicectl flag spellings on Xcode 26). |
| `run-scenario.sh` | `--udid <id> --app <path> --out <dir> <scenario.json…>` | For each scenario: copy it into the app container's `Documents/Scenarios/`; launch with `-PlumeScenario Documents/Scenarios/<name>.json -PlumeScenarioExit YES -PlumeSkipOnboarding YES` (`simctl launch --console-pty --terminate-running-process`); wait up to the scenario's `timeoutSec` (via `lib/with-timeout.sh`, since macOS has no `timeout`); pull `Documents/ScenarioResults/<name>/`; fail unless `result.json.status == "pass"`. |
| `lib/with-timeout.sh` | `<seconds> <cmd…>` | perl `alarm` wrapper. |
| `lint.sh` | none | Runs §6.2 in order. Exit 1 on the first failing rule group. Prints a summary. |
| `goldens-check.sh` | none | `cd Packages/PlumeCore/Fixtures && LC_ALL=C python3 -I tools/tilt_dump.py TiltBrush/PerfTest/*.tilt TiltBrush/OneStroke.tilt \| cmp - TiltBrush/goldens.json` |
| `golden-report.sh` | none | Lists changed regression goldens with metrics: max position delta per stroke, ΔE statistics per image. Writes `build/results/golden/review/*` (ref / new / heatmap triplets) for PlumeLab's Golden Review window. |
| `fetch-fixtures.sh` | `--dest <dir> --set ci\|device\|all` | Downloads `Packages/PlumeCore/Fixtures/external.json` entries from the upstream GitHub raw URL at the pinned SHA, checks SHA-256, and is idempotent (Appendix A). |
| `content-audit.py` | `[--upstream <dir>] [--build-denylist]` | License and trademark audit (§2.10.3). |
| `asset-budget.py` | `--source` / `--bundle <Plume.app>` / `--thinning-report <txt>` | Asset-size budget (§2.10.2). |
| `verify-report.sh` | none | Table of `VERIFY(` occurrences (file:line, task ID, text). Fails on code tags without a task ID. |
| `build-number.sh` | none | Prints `git rev-list --count HEAD`. |
| `archive.sh` | env `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_PATH`, `DEVELOPMENT_TEAM` | Archive, export and optional upload (§5.4). |
| `profile.sh` | `--device --template --seconds [--attach Plume]` | `xcrun xctrace record --template "<t>" --device <id> --attach Plume --time-limit <s>s --output build/traces/<t>-<stamp>.trace` |
| `ci/select-xcode.sh` | `<version>` | Selects `/Applications/Xcode_<v>.app`, falling back to the newest installed Xcode with the same major version, and emits a `::warning::`. |
| `ci/ensure-visionos-runtime.sh` | none | If `simctl list runtimes` has no visionOS 26.x runtime, runs `xcodebuild -downloadPlatform visionOS` (with timeout and 2 retries). |
| `ci/ensure-metal-toolchain.sh` | none | `xcrun --find metal \|\| xcodebuild -downloadComponent MetalToolchain` (with timeout and 2 retries), then compiles a one-line `.metal` file to prove the toolchain works. |
| `ci/xcresult-summary.sh` | `<xcresult>` | `xcrun xcresulttool get test-results summary --path <x> --compact`, rendered as Markdown for `$GITHUB_STEP_SUMMARY`. |
| `ci/coverage-summary.sh` | `<package path>` | `llvm-cov report` for PlumeCore targets. Fails below the thresholds in §2.1. |
| `ci/clone-upstream.sh` | `<dest>` | `git clone --filter=blob:none --no-checkout` of `googlevr/tilt-brush`, checkout of the pinned SHA, sparse to `Assets/` and `Support/exportManifest.json`. |
| `hooks/commit-msg`, `hooks/pre-commit` | git hooks | Commit-format regex (§6.6). `pre-commit` runs `swift-format lint` on staged Swift files plus the header and import rules. |

`Tools/PlumeTools/` is a SwiftPM package that depends on PlumeCore by path. It provides these command-line tools:
- `imagediff`: perceptual image diff (§2.4).
- `synth-sketch`: synthetic `.tilt` corpus generator (§2.3).
- `meshgold`: inspect and diff mesh goldens.
- `replay`: inspect, convert and trim input recordings.
- `palette-report`: computes the palette acceptance metrics (§2.8).

---

## 2. Test pyramid and test paths

### 2.1 Matrix
Legend: ✔ runs there; ◐ partial or report-only; ✗ not possible; blank means not applicable.

| Category | Mac `swift test` | PlumeLab-mac / PlumeRender (xcodebuild, macOS) | visionOS simulator | Vision Pro device | CI job | Gating |
|---|---|---|---|---|---|---|
| Unit (PlumeCore) | ✔ | | ✔ (Plume-CI plan builds the xrsimulator slice) | ✗ (fixtures found via `#filePath`) | `core` (3 lanes), `app-sim` | Every PR; coverage ≥ 80 % lines on PlumeCore |
| Format goldens (`tilt_dump.py`) | ✔ | | ✔ | | `core`, `lint` (`goldens-check`) | Every PR |
| Mesh goldens: Unity reference | ✔ | | | | `core` | Every PR from M2 |
| Mesh goldens: regression | ✔ | | | | `core` | Every PR |
| Golden images (regression) | | ✔ (Apple GPU is authoritative) | ✗ (Metal family ≈ apple2) | ◐ visual spot checks | `app-sim` (`auto`, skips on paravirtual); required locally or on a self-hosted runner for render PRs | Render PRs |
| Parity references (Unity screenshots) | | ◐ report | | | manual | Milestone review |
| App unit tests (hosted, `PlumeTests`) | | | ✔ | ✔ (`Plume-Device` subset) | `app-sim` | Every PR; ≥ 50 % line coverage of app model and logic files |
| XCUITest | | | ✗ (F1) | ✗ | — | — |
| Scenario smoke (in-app runner) | | | ✔ (`simctl`) | ✔ (`devicectl`) | `app-sim` | Every PR |
| Replay-input | ✔ (logic) | | ✔ (full app path) | ◐ demo / QA | `core`, `app-sim` | Every PR |
| Wrist palette (§2.8) | ✔ synthetic hands | | ✔ replay | ✔ acceptance P-1…P-8 | `core`, `app-sim`; device manual | Device gate for M2 |
| Immersion styles (§2.9) | ✔ composite-policy test | ✔ golden per style | ✔ style-cycle scenario | ✔ live switching | `app-sim`; device manual | M1 / M2 |
| Content validation (§2.10) | ✔ C-1…C-7 | ✔ environment renders | ✔ decode through app loaders | ◐ listen and look | `core`, `lint`, `app-sim` | Every PR |
| Perf micro-benchmarks (Mac) | ✔ (strict only on the reference M4) | | ✗ (F4) | | nightly | Report; strict locally |
| Perf / XCTMetric (§4.8) | | | ✗ | ✔ `Plume-Perf` | manual on device | M3+ |
| Device manual scripts (§2.11) | | | | ✔ | — | Each milestone |
| Accessibility (§2.12) | | | ✔ ornament-parity test + Accessibility Inspector | ✔ | `app-sim` (parity) | M3+ |
| Fuzz and sanitizers | ✔ | | | | `core` (short), nightly (long, TSan, ASan) | Every PR / nightly |
| Interop (OB, TB) | | | | ✔ + PC / Quest | manual | Each release |

### 2.2 Unit tests (PlumeCore)
- XCTest only. swift-tools 5.9 and the Xcode 15.2 floor rule out Swift Testing in PlumeCore. App targets may use Swift Testing for logic tests, but performance tests stay on XCTest.
- One test target per module. This exists today; `StrokeKitTests` and `SketchModelTests` are placeholders.
- Shared helpers move into a new **`PlumeTestSupport`** target, a regular target that is not a product (QA-04). It contains:
  - the fixture locator (today's `Fixtures.swift`, generalised);
  - external fixtures (`PLUME_EXTERNAL_FIXTURES`, which falls back to `build/fixtures`, and skips with `XCTSkip` when absent and not on CI);
  - golden I/O with `PLUME_GOLDEN_MODE=verify|update` (`update` is refused when `PLUME_CI=1`);
  - tolerance comparators;
  - the synthetic hand generator (§2.8);
  - a seeded RNG for property tests.
- Rules:
  - no wall-clock dependence;
  - no network;
  - temporary files under `FileManager.temporaryDirectory/<UUID>`;
  - every test runs in under 2 s; anything slower is tagged `Perf` or `Corpus` and filtered into nightly.

### 2.3 Golden-data tests

**Two classes of golden, never mixed:**

| Class | Produced by | Location | Updated by |
|---|---|---|---|
| **Reference goldens** (independent truth) | `tilt_dump.py` (format); the Unity dumper (mesh); Unity screenshots (parity) | `Fixtures/TiltBrush/goldens.json`; `Fixtures/MeshGoldens/Unity/<corpus>/`; `Packages/PlumeRender/Tests/ParityReferences/unity/` | Only by re-running the reference tool at a recorded commit. Never written by Swift code. |
| **Regression goldens** (Plume snapshots) | Plume itself (`make golden`) | `Fixtures/MeshGoldens/Regression/`; `Packages/PlumeRender/Tests/GoldenImages/<gpuClass>/` | `make golden` plus human review (§2.3.4) |

#### 2.3.1 Format goldens
- **Today.** `goldens.json` is 36 entries from `tilt_dump.py`. It is reproducible byte for byte (F9).
- **CI check.** `make goldens-check` runs in `lint`.
- **Adding fixtures.**
  1. Drop the `.tilt` into `Fixtures/TiltBrush/PerfTest/`.
  2. Regenerate: `cd Packages/PlumeCore/Fixtures && LC_ALL=C python3 -I tools/tilt_dump.py TiltBrush/PerfTest/*.tilt TiltBrush/OneStroke.tilt > TiltBrush/goldens.json`.
  3. Update the counts in `testFixturesPresent`.
- **External corpus (QA-05).**
  - The Promoted sketches are fetched, never committed; Appendix A pins them.
  - Their dumper output goes to `build/fixtures/promoted-goldens.json`, generated on the fly in nightly.
  - Swift parses each one and compares with the same fields as `TiltFormatFixtureTests`.
- **Open Brush fixtures** (03 §7) go under `Fixtures/OpenBrush/` with their own `goldens.json` from the same dumper.

#### 2.3.2 Mesh goldens (the main acceptance gate for brush ports, research 01 §6.12)
- **Corpus A: PerfTest.** The 35 committed sketches.
- **Corpus B: synthetic** (QA-10). `synth-sketch` writes one `.tilt` per brush GUID. Each holds six strokes:
  1. straight;
  2. tight curl;
  3. reversal;
  4. pressure ramp;
  5. `brushScale = 2.5`;
  6. mirrored, i.e. reflected control points.

  Seeds are fixed and the files go under `Fixtures/Synthetic/`.
- **Golden file format** (`.meshgold`, v1). The whole file is raw DEFLATE (RFC 1951), so .NET `DeflateStream` writes it, Apple `COMPRESSION_ZLIB` reads it, and Python reads it with `zlib.decompress(b, -15)`. Layout (little-endian):
  ```
  "PMG1" u32 version=1 u32 strokeCount
  per stroke: u32 strokeIndex, 16B brushGuid, u32 seed, u32 layoutFlags, u32 vertCount, u32 indexCount,
              f32[3n] pos, f32[3n] normal?, f32[4n] tangent?, f32[k·n] uv0 (k=2|3|4), f32[k·n] uv1?, u8[4n] color, u32[indexCount] indices (subset-relative)
  ```
  A sidecar `<name>.meshgold.json` records:
  - the source checkout (repo URL plus commit), Unity version and date;
  - per-stroke counts and a SHA-256 per array;
  - the descriptor flags (`m_Nondeterministic`).
- **Comparator** (QA-13, in `StrokeKitTests/MeshGoldenTests`):
  - vertex count, index count and the index array must match **exactly**;
  - positions within 1e-4 canvas units (decimetres);
  - normals and tangents within 1e-3;
  - UVs within 1e-4;
  - colours exact (±1 LSB).
  - Per-brush overrides live in `Fixtures/MeshGoldens/tolerances.json`; for example, QuadStrip Stretch UVs are flagged in 01 §6.12.
  - Nondeterministic descriptors and Hull "simplify" modes compare only the hull surface (vertex set within tolerance, area within 0.1 %), never the triangulation.
- **Size budget.** At most 20 MB of committed `.meshgold`. Anything beyond moves to a release asset fetched by `fetch-fixtures.sh`.

#### 2.3.3 Obtaining Unity reference meshes (QA-11): editor script for a PC
- **Where it runs.**
  - Windows PC with an **Open Brush** checkout and the Unity version that checkout pins (Unity 6000.6 on OB main as of Sept 2026).
  - Also run against the **googlevr/tilt-brush** checkout at `c5fb867` (Unity 2018.4) for any brush whose C# differs between TB and OB, because Plume ports TB's C# (D9). Record both commits in the sidecar.
- **Source.** The script lives in Plume at `Tools/unity/PlumeGoldenDump.cs` and `Tools/unity/PlumeGoldenDriver.cs`. Copy it into the checkout's `Assets/Editor/` and `Assets/Scripts/Plume/`; it is never committed upstream.
```csharp
// Tools/unity/PlumeGoldenDump.cs  (Editor)
[MenuItem("Plume/Dump Golden Meshes…")]
static void Run() {
  var inDir = EditorUtility.OpenFolderPanel("Corpus (.tilt)", "", "");
  var outDir = EditorUtility.OpenFolderPanel("Output", "", "");
  EditorPrefs.SetString("Plume.GoldenIn", inDir); EditorPrefs.SetString("Plume.GoldenOut", outDir);
  EditorPrefs.SetBool("Plume.GoldenRun", true);
  EditorApplication.isPlaying = true;               // runtime driver takes over
}

// Tools/unity/PlumeGoldenDriver.cs  (runtime; [RuntimeInitializeOnLoadMethod] adds it when Plume.GoldenRun is set)
IEnumerator Start() {
  yield return new WaitUntil(() => App.Instance != null && App.CurrentState == App.AppState.Standard);
  QualityControls.m_Instance.SimplificationLevel = 0f;   // full detail, no RDP simplification (VERIFY API name per checkout)
  foreach (var path in Directory.GetFiles(inDir, "*.tilt").OrderBy(p => p, StringComparer.Ordinal)) {
    SaveLoadScript.m_Instance.Load(new DiskSceneFileInfo(path));     // regenerates geometry exactly as on load (D9)
    yield return new WaitUntil(() => !App.Instance.IsLoading());
    yield return null;                                               // let batches flush
    using var w = new MeshGoldWriter(Path.Combine(outDir, Path.GetFileNameWithoutExtension(path) + ".meshgold"));
    int i = 0;
    foreach (var s in SketchMemoryScript.AllStrokes()) {
      if (s.m_BatchSubset != null) {                                 // batched brushes
        var sub = s.m_BatchSubset; var g = sub.m_ParentBatch.Geometry;
        w.WriteStroke(i, s, g, sub.m_StartVertIndex, sub.m_VertLength, sub.m_iTriIndex, sub.m_nTriIndex);
      } else if (s.m_Object && s.m_Object.GetComponent<MeshFilter>() is MeshFilter mf) {
        w.WriteStroke(i, s, mf.sharedMesh);                          // non-batched (e.g. hulls in some versions)
      } else w.WriteEmpty(i, s);
      i++;
    }
    w.WriteSidecar(unityVersion: Application.unityVersion, commit: GitHead(), descriptorFlags: ...);
    SketchMemoryScript.m_Instance.ClearMemory();                     // reset between files (VERIFY name)
  }
  EditorPrefs.SetBool("Plume.GoldenRun", false);
  UnityEditor.EditorApplication.isPlaying = false;
}
```
- `MeshGoldWriter` writes:
  - the `GeometryPool` arrays (`m_Vertices`, `m_Normals`, `m_Tangents`, `m_Texcoord0/1` sized from `Layout`, `m_Colors`, `m_Tris`) rebased to the subset;
  - floats as raw IEEE bits, never `ToString`;
  - output wrapped in `DeflateStream`.
- `SketchMemoryScript.SanityCheckGeometryGeneration` (`SketchMemoryScript.cs:901-982`) is the template for the alternative pointer-replay path (`BeginLineFromMemory` → `UpdateLineFromStroke` → read `CurrentBrushScript`). Use that path if batch subsets prove unreliable in a given checkout.
- Geometry pools are canvas-local, so no transform is applied. That matches D3.
- **Parity screenshots** use the same driver with a second menu item, `Plume/Capture Parity Screenshots`:
  - camera poses come from `Tools/unity/cameras.json`, the same canvas-space poses PlumeLab uses;
  - capture is 1024², bloom on, UI and pointer hidden, the "Standard" environment, and a frozen shader time where the checkout allows it (VERIFY per checkout);
  - output is PNG into `ParityReferences/unity/`.

#### 2.3.4 Regression-golden workflow (approve and update)
1. A change alters output, so the regression-golden test fails in CI. The artifact `golden-diffs` contains ref / new / heatmap triplets and a `metrics.json`.
2. Locally, run `make golden`. It rewrites the regression goldens and runs `scripts/golden-report.sh`.
3. Review in PlumeLab → Golden Review (flicker toggle, heatmap, ΔE histogram) or in `build/results/golden/review/`.
4. Commit with type `golden(<scope>):` and a body that states the cause. Do not mix it with unrelated code.
5. The PR gets the label `goldens-updated`. CODEOWNERS for `**/MeshGoldens/**`, `**/GoldenImages/**`, `**/ParityReferences/**` and `Fixtures/**/goldens.json` must approve.
6. **Reference** goldens never go through `make golden`. If a reference golden disagrees with Plume, Plume is wrong until shown otherwise. The exception must be documented in `tolerances.json`, with a reason and a task ID.

### 2.4 Golden-image tests (PlumeRender offscreen, run from PlumeLab / xcodebuild on macOS)
- **Harness (QA-07).** `Packages/PlumeRender/Tests/PlumeRenderTests/GoldenImageTests.swift` uses the same offscreen path that PlumeLab uses (`OffscreenRenderer`, ext: render spec). Settings:
  - single view, no foveation, 4× MSAA, 512×512;
  - fixed `time = 1.0 s`, silent audio textures, bloom on.
- **Cameras.** Three canonical cameras per sketch (front, three-quarter, back) are fitted to the sketch bounds and stored in `Tests/cameras.json`. By default, PRs render the front view only, and nightly renders all three.
- **Image sets:**
  1. PerfTest sketches in `mixed` mode: RGBA over a transparent clear, with alpha kept.
  2. PerfTest sketches in `full` mode with the Standard environment.
  3. A brush gallery: one 256² tile per brush from corpus B.
  4. One render per environment in `full` mode (§2.10, C-4).
  5. `RND-GOLD-03`: a single-sided brush seen from the front and from behind, checking the ADR 0003 winding flip.
  6. Composite-policy checks (§2.9).
- **GPU classes.** References live in `Tests/GoldenImages/<gpuClass>/…`, where `gpuClass` is derived from `MTLDevice.name`:
  - `apple-m4` is the authoritative reference Mac;
  - `paravirtual` is optional, generated on CI and approved like any other golden.

  `GOLDEN_MODE` values:
  - `required` fails if there is no reference for the current class;
  - `auto` (the hosted-CI default) skips with `XCTSkip` when the device is nil or paravirtual and no reference exists;
  - `update` records new references.
- **Perceptual diff (`Tools/PlumeTools imagediff`, QA-06).**
  - Method: sRGB8 → CIELAB (D65), per-pixel CIEDE2000.
  - Default thresholds: fail if more than 0.2 % of pixels have ΔE > 5.0 or the mean ΔE exceeds 0.8.
  - Alpha is compared separately: fail if more than 0.2 % of pixels have |Δα| > 8/255.
  - Outputs: a heatmap PNG and a `metrics.json`. Per-image overrides go in `Tests/GoldenImages/thresholds.json`, each with a reason and a task ID.
  - For local triage only: `compare -metric AE -fuzz 2% ref.png out.png diff.png` (ImageMagick).
- **Parity references** (Unity screenshots, QA-31) are **review-only**:
  - The threshold is loose: report when the mean ΔE exceeds 6.
  - The results are reviewed at each milestone by graphics and design, with an accepted-differences list in `ParityReferences/accepted.json`.

### 2.5 App unit tests (`PlumeTests`, hosted in Plume.app)
- **Coverage:**
  - app model and state;
  - document lifecycle (Sketchbook list, autosave, open from Files);
  - command dispatch;
  - palette registry and ornament parity (§2.12);
  - immersion state machine;
  - MetricKit store (REL-05);
  - permission-denied fallbacks;
  - content loaders (§2.10).
- **Hosted context.** Tests run in the app process, so they reach `AppModel` through a `TestHarness` with an `@MainActor` API: `loadSketch`, `unloadSketch`, `applyInput(_:)` and `renderOffscreenFrame()`. The harness is compiled only under `#if DEBUG`.
- **Test plans** (TOOL-11). Wire them into `project.yml` with `schemes.Plume.test.testPlans`:
  - `Plume-CI` (default): PlumeTests + PlumeCore package tests. Simulator only. Environment `MTL_DEBUG_LAYER=1`, `MTL_SHADER_VALIDATION=1`.
  - `Plume-Device`: PlumeTests minus the `#filePath`-fixture tests. Fixtures are bundled from `build/fixtures` through an optional folder resource.
  - `Plume-Perf`: performance tests only (§4.8). Release-like optimisation (`-O`), no validation layers.
- **Removal of `PlumeUITests`.** Remove `PlumeUITests` from the scheme's test action until QA-01 confirms XCUITest support. Keep the target only if the spike succeeds.

### 2.6 UI tests: scenario runner instead of XCUITest
Because of F1, end-to-end UI flows run through an **in-app scenario runner**. It is compiled only in Debug builds.
- **Activation.** Launch arguments `-PlumeScenario <path>`, `-PlumeScenarioExit YES`, `-PlumeSkipOnboarding YES`.
- **Scenario format** (`App/Scenarios/{ci,device,perf}/*.json`):
```json
{ "format": "plume.scenario", "version": 1, "name": "smoke-launch", "timeoutSec": 120,
  "steps": [
    {"op": "openImmersiveSpace", "style": "mixed"},
    {"op": "waitFrames", "count": 120},
    {"op": "loadSketch", "fixture": "PerfTest/Simple.tilt"},
    {"op": "waitForSignpost", "category": "Load", "name": "LoadComplete", "timeoutSec": 20},
    {"op": "replayInput", "recording": "Recordings/first-stroke.plumerec.jsonl"},
    {"op": "assert", "that": "sketch.strokeCount", "equals": 4},
    {"op": "setImmersionStyle", "style": "full"},
    {"op": "captureFrame", "name": "after-full"},
    {"op": "exit"} ] }
```
- **Ops:**
  - `openImmersiveSpace`, `dismissImmersiveSpace`, `setImmersionStyle`;
  - `openWindow` (Sketchbook, Settings);
  - `loadSketch`, `saveSketch`, `newSketch`;
  - `replayInput`, `injectUIEvent` (palette target ID);
  - `undo`, `redo`;
  - `selectBrush`, `selectEnvironment`;
  - `waitFrames`, `waitForSignpost`;
  - `assert` (a whitelisted key-path set);
  - `captureFrame`: an offscreen re-render of the current scene with a fixed camera, because drawables are not read back;
  - `snapshotState` (a JSON of model state for state-loss checks);
  - `exit`.
- **Output** (`Documents/ScenarioResults/<name>/result.json`):
  - `status`;
  - per-step timings;
  - `frameStats` (count, missed, median interval in ms, maximum interval in ms);
  - `capabilities` (supported layouts, foveation, `MTLDevice` name and families, `HandTrackingProvider.isSupported`);
  - `errors`;
  - captured PNGs.
- **Driving it.** `simctl` or `devicectl` through `run-scenario.sh` / `device.sh scenario`.
- **CI scenarios:**
  - `smoke-launch`;
  - `first-stroke-replay`;
  - `undo-redo-save-reload`;
  - `immersion-cycle`;
  - `environments-all` (from M4);
  - `palette-replay`;
  - `content-audio-decode`.

### 2.7 Replay-input tests
- **Recording format** (`.plumerec.jsonl`, QA-12): JSON Lines. The first line is a header; each following line is one frame.
  ```
  {"format":"plume.input-recording","version":1,"app":"0.2.0 (214)","device":"<model>","os":"26.5","profile":"hands","dominant":"right","refreshHz":90,"space":"room"}
  {"t":12.345678,"raw":{"hands":{"l":{"tracked":true,"joints":[[x,y,z,qx,qy,qz,qw],…]},"r":{…}},"spatial":[{"phase":"began","ta":17,"ray":[…],"pose":[…]}],"acc":[…]},
   "frame":{"bp":[px,py,pz,qx,qy,qz,qw,s],"bt":1,"wp":[…],"act":"began","pr":0.82,"bg":"inactive","wg":"inactive","ui":[…]}}
  ```
  - `raw` holds device samples (hand joints in room space, spatial events, accessory poses). It is needed for gesture-detector and palette tests.
  - `frame` holds the derived `InputFrame`, needed for tool tests.
  - Floats use Swift's shortest round-trip text.
  - Codable DTOs live in `PlumeInput` (`InputRecording`, `RawInputSample`). `InputFrame`, `RolePose`, `UIEvent` and `TrTransform` need `Codable` (ext: input spec).
- **Recording.** On device, through Settings → Developer → Record Input or the palette lab (§2.8). Files go to `Documents/Recordings/` and are pulled with `device.sh pull`.
- **Replay levels:**
  1. **Mac logic** (`swift test`). `ReplayInputSource` is frame-stepped with no clock. It feeds gesture detectors, the tool layer (where it lives in PlumeCore) and SketchModel. Assertions:
     - the resulting `StrokeRecord` list (count, CP count, brush, colour; positions within 1e-5);
     - or a regression golden of the produced `.tilt`.
  2. **Simulator.** The scenario `replayInput` drives the real app path through the `InputRouter` and the render loop. Recorded `t` is mapped to the frame clock. Assertions use model state and `captureFrame` images.
  3. **Device.** The same scenario runs in the headset for QA and demos, and is never gating.
- **Committed recordings** (≤ 2 MB each, in `Packages/PlumeCore/Fixtures/Recordings/`):
  - `first-stroke`;
  - `fast-flick`;
  - `tracking-loss-mid-stroke`;
  - `two-hand-grab-scale-rotate`;
  - `undo-redo-burst`;
  - `palette-*` (§2.8);
  - `left-handed-*`.

### 2.8 Wrist palette (hand menu) test suite
The palette is the Metal-rendered menu beside the non-dominant wrist (D8; research 04). It is used through fingertip poke or gaze+pinch on tracking areas. Behaviour:
- It is visible when the non-dominant hand is raised and facing the head, but **not palm-up**.
- It hides on a fist or when the hand drops.
- A pinch that lands on the UI never starts a stroke (`UIEvent.isUIClaimed`).

The input/UI spec owns thresholds such as press depth, hysteresis and visibility angles, and the interaction scripts. This suite verifies them.

#### 2.8.1 Mac unit tests with synthetic hand sequences (QA-15)
`PlumeTestSupport.SyntheticHand` generates `HandPose` sequences at 90 Hz in room space. Its parameters:
- approach speed (5–60 cm/s);
- press depth (0–25 mm);
- dwell time;
- Gaussian joint noise (σ = 1–3 mm);
- dropouts (`isTracked == false` for N frames);
- fingertip occlusion;
- wrist rotation sweeps (palm-sideways → palm-up);
- fist closure;
- dominant-hand crossover through the palette volume while painting;
- `mirrored()`, which reflects across the head's sagittal plane for the left-handed variant.

Each test runs both chiralities automatically, and each property test runs 1,000 seeded sequences.

| Test | Assertion |
|---|---|
| `pokeActivatesExactlyOnce` | One activation per press beyond press depth, on the intended target; none on release jitter (hysteresis). |
| `noActivationBelowPressDepth` | Hover-only approaches never activate. |
| `uiClaimNeverStartsStroke` | For every activation (poke or gaze-pinch with `trackingAreaID`), the tool layer never begins a stroke in the same frame or the next 3 frames. |
| `crossoverDoesNotActivate` | A painting hand sweeping through the palette volume with `activate` already down gives 0 UI activations. |
| `visibilityHysteresis` | A sweep across the show/hide angle with noise produces no more than 1 show and 1 hide per sweep. |
| `palmUpNeverShows` | A palm-up pose never shows the palette (avoids the system Home affordance). |
| `fistHides` / `dropHides` | Hide within the frame budget given in the input spec. |
| `trackingLossFreezesThenHides` | No activation during loss. Hidden after the configured grace period. No ghost activation within 100 ms of reacquisition. |
| `handednessSwitch` | Changing `dominant` moves the palette to the other wrist. Stale tracking areas are released. |
| `latchStability` | With the hand held in pose under noise, the palette's pose relative to the wrist has RMS jitter ≤ 2 mm / 1°, and the latch state does not toggle. |

These tests live in `PlumeInputTests/PaletteInteractionTests`. This requires the palette state machine and hit-testing to be pure Swift in `PlumeInput` (a request to the input/UI spec). If they live in the app instead, the same cases run in `PlumeTests` in the simulator.

#### 2.8.2 Simulator replay tests (QA-17)
- Scenario `palette-replay` replays committed device recordings through the full app path (tracking areas, Metal palette, command dispatch, ornament mirror) and asserts:
  - brush, colour and size changes as expected;
  - stroke count unchanged by UI interactions;
  - `UIClaimedActivation` signpost count equal to the activation count.
- The recordings are `palette-poke-all-tabs`, `palette-gaze-pinch`, `palette-crossover-paint`, `palette-tracking-loss` and `palette-left-handed`.
- Manual check: in the simulator, gaze+pinch on the palette with the Mac pointer shows the system hover highlight (tracking areas are fixed in visionOS 26).

#### 2.8.3 Palette lab debug overlay (QA-16)
- **Enabling it.** Debug builds and internal TestFlight builds only (Settings → Developer → Palette Lab, or `-PlumePaletteLab YES`). It is rendered by the engine above the palette.
- **What it draws:**
  - wrist, index-tip and thumb-tip joints, coloured by tracked state;
  - the palette plane, hit volumes and target IDs;
  - a fingertip sphere with a press-depth bar and the hysteresis band;
  - the state machine (`hidden → showing → shown(latched) → pressing → released → hiding`) with time in state;
  - the visibility cone with the live angle against the show/hide thresholds;
  - a tracking-area ID map;
  - live counters: pokes, activations, misses, double-activations, false strokes, UI-claimed activations.
- **Drill mode.** It highlights a random target and the tester pokes or pinches it. Hits, misses, wrong targets and latency are logged automatically, so success rates come out measured, not tallied.
- **Logging.** Events go to `Documents/PaletteLab/<date>.jsonl`. The overlay can also start or stop an input recording. `PlumeTools palette-report <log>` prints the P-1…P-8 metrics.

#### 2.8.4 Device acceptance suite (QA-09 early, QA-18 at the M2 gate)
- **Who runs it.** Three testers; at least one runs the full suite in left-handed mode. Each runs it on the device generations available (M2; plus M5 from M3).
- **Scripts.** Follow the input/UI spec. The metrics come from the palette lab.

| ID | Criterion | Pass |
|---|---|---|
| P-1 | Poke success (drill mode, ≥ 100 pokes per tester across all tabs, targets ≥ 2.5 cm) | ≥ 95 % correct single activations within 150 ms. Wrong target ≤ 2 %. Double activation ≤ 1 %. |
| P-2 | Gaze+pinch on palette (≥ 100 per tester) | ≥ 97 % correct. Wrong target ≤ 2 %. |
| P-3 | **No false strokes** from UI interaction | **0** strokes created across 500 UI interactions per tester (stroke-count delta and `UIClaimedActivation` log). Accidental UI activations while painting: ≤ 1 per 10 min of scripted painting. |
| P-4 | Latch stability | 5 holds of 60 s in the palette pose give **0** unintended hide/show transitions. Palette-to-wrist jitter ≤ 2 mm RMS and ≤ 1° RMS. |
| P-5 | Visibility rules | Show ≤ 200 ms after raising into pose. Hide ≤ 150 ms after fist or drop. Palm-up shows the palette in 0/20 trials. Never shown on the dominant hand (0/20). |
| P-6 | Tracking loss | No palette stuck visible > 1 s after loss. 0 activations during loss. Reappears ≤ 300 ms after reacquisition with 0 ghost activations. A painting-hand loss mid-stroke ends the stroke cleanly (no spike longer than 2 cm). |
| P-7 | Left-handed mode | P-1…P-6 repeated with `dominant = left` meet the same thresholds. Switching handedness at runtime leaves no stale palette or tracking areas. |
| P-8 | Cost | Palette update + hit-test ≤ 0.5 ms CPU and ≤ 0.3 ms GPU per frame (signposts). |

- **Early gate (QA-09, end of M1).** The palette prototype on device must reach P-1 ≥ 90 %, P-3 = 0 and the P-5 palm-up rule before M2 palette work begins.
- **M2 gate (QA-18).** All P-1…P-8 pass. With accessories (M4, QA-32), P-1…P-6 are re-run in the Muse + bare-hand profile and the PS VR2 grip profile, following the input/UI spec.

### 2.9 Immersion style switching (VR full ↔ MR mixed ↔ progressive)
| Level | Test | Pass |
|---|---|---|
| Mac (QA-20) | **Composite-policy test.** Light, Fire, NeonPulse and Hypercolor strokes are rendered over a transparent clear (ADR D6, spike SPK-02). | Every pixel with luminance > 0.02 has alpha > 0 and depth ≠ clear value. Premultiplied: rgb ≤ α·(1+ε) after composite. Full mode: α = 1 everywhere. |
| Mac (QA-20) | Golden images per style: mixed (RGBA), full (with environment), progressive (synthetic portal stencil mask). | §2.4 thresholds. |
| Simulator (QA-20) | Scenario `immersion-cycle`: open in mixed, then mixed → full → progressive → mixed ×10, rendering 120 frames per style, with `snapshotState` before and after each switch and `captureFrame` per style. | No errors. State snapshots identical (strokes, undo depth, brush, colour, size, scene transform, selection, environment). Full-mode capture shows sky and environment; mixed-mode capture has α = 0 background. Progressive renders (fixed in visionOS 26). |
| Device (QA-21, repeated in QA-29/32/33) | **Live switch** while idle, during a stroke, and during a two-hand grab. | No state loss (same snapshot checklist). An in-progress stroke completes or ends cleanly. **Hitch:** the largest frame interval within ±1 s of the switch is ≤ 2 × nominal (≤ 22.2 ms at 90 Hz), and ≥ 95 % of frames in that window are on time. `ImmersionSwitch` interval (request → first frame in the new style) ≤ 300 ms. VERIFY(QA-08: baseline at M1, then tighten). |
| Device | **Glow in MR.** Additive brushes over bright and dark passthrough. | All additive P0 brushes are visible (operator checklist plus Developer Capture stills). No vanishing glow. Hands occlude glows plausibly. |
| Device | **Environments in VR.** All shipped environments in full immersion. | Each loads in ≤ 1 s, matches its PlumeLab golden visually (sky, fog, lights), and leaves no residual sky after switching back to mixed. |
| Device | **Digital Crown, progressive.** | Turning the crown changes portal extent smoothly. No seams or edge artifacts with bloom on (02 R9). The system exit (crown press) and Home view restore cleanly. |

### 2.10 Content validation: all Tilt Brush content imported and used
- **Scope:** brushes (textures, icons, audio layers), environments (cubemaps, reflection maps, meshes, lights, fog), UI and tool sounds, UI icons and colour palettes, all produced by `import_upstream.py` and its extensions (ext: content pipeline).
- **Exclusions:** the Tilt Brush logo, splash, intro sketch and intro music (legal; content brief §9).

#### 2.10.1 Content tests (QA-22 for brushes, UI and audio; QA-23 for environments)
Content tests run in `swift test` as `BrushKitTests/ContentTests` (ImageIO and AVFoundation are allowed in test targets) and in the simulator as `PlumeTests/ContentLoaderTests`, which use the app's real loaders.

| ID | Check |
|---|---|
| C-1 | **Every manifest reference resolves.** Every path-valued field in `brushes.json`, `environments.json`, `sounds.json`, `ui-icons.json` and `palettes.json` resolves to a file in `Resources/` or in package resources, with an **exact-case** match against the directory listing (device file systems may be case-sensitive). No absolute paths, no `..`. |
| C-2 | **Every brush has its textures and icon.** For every `shipping` or user-visible brush, every `material.textures` entry exists and decodes (CGImageSource, non-zero size, expected channel count), and `icon.png` exists. |
| C-3 | **Every brush has its audio layers.** The importer records `audio.layers` and `audio.upstreamCount` (from `m_BrushAudioLayers`). The test asserts `layers.count == upstreamCount` and that every file decodes. Brushes with zero upstream layers must be listed in `audio-exempt.json`, so missing audio is never silent. |
| C-4 | **Every environment loads.** Every environment (15 upstream): the skybox cubemap and reflection cubemap resolve and decode (6 faces or the format the renderer expects); meshes load; ≤ 2 lights with finite values; fog fields are finite. The renderer loads each one: a Mac golden image (§2.4) and the sim scenario `environments-all`. |
| C-5 | **Audio decodes.** Every audio file opens with `AVAudioFile`: sample rate in {44100, 48000}, 1–2 channels, duration > 0, peak ≤ 0 dBFS. Loop layers are ≥ 0.5 s and loop-click-free (the first and last 2 ms RMS differ by less than −30 dB). |
| C-6 | **Used, no orphans.** Every file under `Resources/` is referenced by at least one manifest, and every manifest entry is reachable from the app: user-visible brushes appear in the brush-picker model; environments appear in the environment picker; every `UISound.allCases` maps to a file; every `PaletteTab`/`ToolKind` icon exists; `palettes.json` feeds the colour presets. |
| C-7 | **Palettes.** `palettes.json` parses; components are in [0, 1]; the swatch count equals the upstream count. |
| C-8 | **Import determinism (weekly).** Re-running the import at the pinned SHA gives a zero `git diff`. |

#### 2.10.2 Asset-size budget in CI (TOOL-21)
- **Configuration:** `Resources/asset-budget.json`.
- **When it runs:**
  - `asset-budget.py --source` in `lint`;
  - `--bundle` on the simulator build in `app-sim`;
  - `--thinning-report` on the release export (App Thinning Size Report).
- **Failure rules:**
  - any category over its budget;
  - any file over 8 MB (warning over 4 MB);
  - a PR that adds more than +2 MB in total without the label `assets-approved`.

| Category | Budget | Today / upstream |
|---|---|---|
| Brush textures and icons | 25 MB | 19 MB (measured) |
| Brush audio (AAC in CAF/M4A) | 15 MB | 57 MB upstream WAV |
| UI and tool sounds | 3 MB | about 6 MB upstream WAV (intro music excluded) |
| Environment cubemaps and textures (compressed, e.g. ASTC/KTX2 or HEIC; content-spec choice) | 60 MB | 100 MB upstream PSD/EXR/PNG |
| Environment meshes | 10 MB | FBX upstream |
| UI icons and palettes | 5 MB | — |
| **Total `Resources/`** | **120 MB** | — |
| **Plume.app, Release, thinned** | **200 MB** | — |

#### 2.10.3 License and trademark audit (TOOL-22; runs in `lint`, `import-upstream` and the release check REL-10)
`scripts/content-audit.py` fails when any of the following holds:
1. A file under `Resources/` is not listed in `Resources/THIRD_PARTY_ASSETS.md` (with its upstream path and license) or in `Resources/ORIGINAL_ASSETS.md`.
2. An imported upstream path matches the **denylist** (`Tools/content-denylist.json`):
   - `Assets/Textures/TiltBrushLogo*`, `Assets/Textures/logo*`, `Assets/Textures/*watermark*`;
   - `Assets/Textures/{GoogleLogo,BlocksLogo,sketchfablogo,logo_drive_*}*`;
   - `Assets/Textures/IntroPanel_*`;
   - `Assets/Shaders/TiltBrushLogo_Progress.shader`;
   - `Assets/Environments/Intro/**`, `Assets/Resources/EnvironmentPrefabs/Intro.prefab`, `Assets/Prefabs/Intro/**`, `Assets/Prefabs/IntroMessage.prefab`, `Assets/Materials/IntroMaterials/**`;
   - `Assets/Audio/Music/TiltBrush_Intro*`;
   - `Assets/Resources/EmbeddedSketches/**`;
   - `Support/Sketches/**` (test fixtures only, never bundled);
   - `Assets/ThirdParty/**` (other licenses; needs explicit approval);
   - `Assets/Textures/Tiltasaurus*` (needs review).
3. A bundled file's SHA-256 matches the **hash denylist**. `--build-denylist ../TiltBrush` hashes every denylisted upstream file at the pinned SHA, which catches renamed copies.
4. A bundled filename matches `(?i)(tilt.?brush|logo|watermark|intro)`, unless it is allowlisted with a reason.
5. A `.tilt` is present in the bundle without an entry in `Resources/LICENSED_CONTENT.md` (commissioned or licensed showcase sketches only).
6. `NOTICE` lacks the Tilt Brush attribution, or an Open Brush–derived file exists without a `NOTICE` update.
7. A user-facing string (`*.xcstrings`, `*.strings`, `Info.plist` display names and UTType descriptions) contains "Tilt Brush" other than in the allowed descriptive phrases ("based on the Tilt Brush technology", "Tilt Brush sketch(es)", ".tilt").

**Open item for legal and product (REL-10).** Upstream **UI icons** are Apache-2.0, so copying them is licensed. The content brief, however, says to "avoid copying the Tilt Brush look or iconography". The audit allows UI icons only after counsel signs off on that question; logos are denied either way.

### 2.11 Device manual test scripts (owned here; interaction scripts are in the input/UI spec)
Each run records:
- device model and generation;
- visionOS build;
- app version and build;
- room lighting;
- the tester.

Results go to `docs/qa/results/<milestone>/<script>-<date>.md` using the template from QA-24.

- **DS-SMOKE (10 min, every TestFlight build):**
  1. Fresh install.
  2. Launch and complete onboarding.
  3. Accept the hand prompt.
  4. Enter mixed.
  5. Paint 5 strokes with three brushes.
  6. Undo and redo.
  7. Save, quit (swipe away), relaunch, reopen.
  8. Open PerfTest `Light.tilt` from Files.
  9. Switch to full and then progressive.
  10. Settings → Acknowledgements shows NOTICE.
  11. Deny the hand permission on a second device or user, and confirm the gaze+pinch fallback paints.
- **DS-PERF (20 min):**
  1. With the HUD on, load S, M and L tier sketches (§4.4) and record first-pixels and load-complete times.
  2. Paint for 60 s per tier.
  3. Record the frame-interval histogram, GPU P95, render-thread CPU P95 and missed frames (from the result JSON or HUD export).
  4. Take one Metal System Trace (30 s) per tier with `make profile`.
- **DS-THERM (30 min, worn):**
  1. Room at 20–25 °C, on battery.
  2. Load the L-tier sketch in full immersion with bloom on.
  3. Run the `auto-paint` scenario, which replays a 5-minute recording 6 times.
  4. Log `ThermalState` events and frame stats.
- **DS-MEM (15 min):**
  1. Load S → M → L → XL in turn, unloading between each. After each unload, the footprint must return to baseline ± 50 MB.
  2. Do 500 undo/redo operations.
  3. Import 10 reference images.
  4. In Xcode, run Debug → Simulate Memory Warning (VERIFY(QA-27: availability for visionOS device)). The governor must trim.
  5. Record `phys_footprint` and `os_proc_available_memory()` every second.
- **DS-IMM:** the device rows of §2.9.
- **DS-PAL:** §2.8.4, using the input/UI spec scripts.
- **DS-CONTENT:**
  1. Listen to every brush audio layer while painting.
  2. Cycle through every environment in full immersion.
  3. Verify UI sounds.
  4. Check palette presets against upstream screenshots.
- **DS-INTEROP:** follow 03 §7, item 9.

### 2.12 Accessibility audits
- **Ornament parity (automated, QA-28).**
  - For every `PaletteAction.allCases`, a hosted test asserts that the Studio ornament registry exposes a control with a non-empty `accessibilityLabel` and the identifier `palette.<action>`. This enforces D8.
  - It also asserts that every P0 action can be reached without the Metal UI.
- **Simulator (manual, M3+).** Run Accessibility Inspector → Audit on every SwiftUI window (Studio, Sketchbook, Settings, Export). Fix every issue or file it. (`performAccessibilityAudit()` is XCUITest-only, so it is unavailable; F1.)
- **Device (manual, M3+):**
  - VoiceOver: create, save and open a sketch; change brush, colour and size through the ornament.
  - Dwell Control and Pointer Control (eyes, head, wrist, index finger): the same flow.
  - Reduce Motion: world-grab inertia off.
  - Increase Contrast and Reduce Transparency: windows stay legible.
  - Largest Dynamic Type: no truncation in windows.
  - Seated use.
- **Pass criteria:** every P0 action is reachable through VoiceOver in the ornament; 0 unlabelled controls; Accessibility Inspector reports no contrast or label errors.

---

## 3. Simulator vs device capabilities

### 3.1 Capability table
| Capability | visionOS 26.x simulator | Vision Pro device | Test consequence |
|---|---|---|---|
| CompositorServices render loop | ✔ Renders. **One view only**, so `.layered` is unavailable ("the Compositor only renders one view") | ✔ Two views; layered + amplification | The sim covers loop, state and shader compilation. Stereo and layered layout are device-only. VERIFY(QA-01: `capabilities.supportedLayouts` in the 26.x sim) |
| Foveation (rasterization rate maps) | ✗ "Foveation is not available" | ✔ | Bloom-under-foveation and rate-map-aware post are device-only |
| Immersion styles | ✔ mixed (simulated scenes), full, **progressive (fixed in 26, 151925874)** | ✔ incl. Digital Crown | §2.9. Crown feel is device-only. VERIFY(QA-01: how the sim's immersion control maps to progressive) |
| Mixed-mode compositing over passthrough | ◐ Over simulated scene backgrounds | ✔ Real passthrough, hand segmentation | Glow visibility and hand occlusion are device-only |
| Hand tracking (`HandTrackingProvider`) | ✗ `isSupported == false` | ✔ (stops for a hand holding a controller) | Replay (§2.7) in the sim; palette and painting acceptance on device |
| Accessory tracking (Muse, PS VR2 Sense) | ✗ "Simulator doesn't support accessory tracking" | ✔ visionOS 26 | All accessory tests are device-only (M4) |
| GameController connection | ◐ VERIFY(QA-01: Mac-connected controllers forwarded to the app) | ✔ | Button mapping is unit-tested through `InputFrame`; feel on device |
| Gaze+pinch (`onSpatialEvent`) | ✔ Mac pointer | ✔ | Sim smoke covers UI-claim logic |
| Tracking areas / hover effects | ✔ **Fixed in visionOS 26** (152101959) | ✔ (shared-layout hover bug 155811050) | Palette hover in sim is manual. Hit accuracy is device-only |
| `WorldTrackingProvider` (device anchor) | ✔ reported supported [S] | ✔ | Render loop runs in sim |
| `WorldAnchor` add / persist across launches | ◐ VERIFY(QA-01) | ✔ Persists across runs | Persistence acceptance is device-only |
| Plane / scene reconstruction | ✗ | ✔ | Not used in P0 |
| Audio input (microphone) | ◐ VERIFY(QA-01: uses the Mac input device; prompt shown) | ✔ With permission | Audio-reactive input on device (M4). Decode tests anywhere |
| Metal GPU family | ≈ `apple2` feature set: no programmable blending; private-only depth, stencil and MSAA; no 2× MSAA; no sRGB writes; constant-buffer offsets 256 B, ≤ 14 buffers, ≤ 64 KB | Apple GPU of the M2 (VERIFY: `apple8`) or M5 (VERIFY: `apple10`) | The sim path is gated by runtime capability checks plus `#if targetEnvironment(simulator)`. Golden images never come from the sim |
| Performance, memory footprint, jetsam | ✗ Not measurable ("can't … measure performance in Simulator"); host memory, no jetsam | ✔ | All perf and memory gates are device-only |
| Thermal state | ✗ | ✔ | DS-THERM |
| Display refresh | Host display | 90 Hz typical; 96/100 Hz; **up to 120 Hz on M5** | Read the actual interval (§4.1) |
| XCUITest | ✗ (F1) | ✗ | Scenario runner |
| `simctl` / `devicectl` | ✔ boot, install, launch, container, `privacy`; `io screenshot` VERIFY(QA-01) | ✔ `devicectl` install, launch, copy | Scripts in §1.8 |
| GPU frame capture | ◐ VERIFY(QA-01) | ✔ | Shader debugging on device or in PlumeLab |

### 3.2 What each milestone must verify on device
| Milestone | Device verification (gating) |
|---|---|
| **M0** Bootstrap | None gating. Recommended: one signed Debug install to prove pairing and signing. |
| **M1** First Light (QA-08) | Configuration log shows `.layered` + foveation enabled and vertex amplification active. Stereo correct (no eye swap, correct IPD scale: 1 canvas unit = 10 cm). Reverse-Z depth and reprojection stable while walking. A loaded PerfTest `.tilt` matches its PlumeLab golden visually in mixed and full. `RND-GOLD-03` winding is correct on device. Additive glow visible over passthrough (SPK-02 policy). Measured refresh logged (§4.1). ≥ 99 % on-time frames for 60 s with `Simple.tilt`. Baseline memory and GPU numbers recorded. Palette prototype early gate (QA-09). |
| **M2** First Stroke (QA-18, QA-21, QA-22) | Hand-permission flow, plus the deny → gaze+pinch fallback. Painting with hands on the basic brushes (the input/UI spec scripts). Undo and redo. Save and reload, including a relaunch. **Palette gate P-1…P-8.** Live immersion switch without state loss or hitch (§2.9). Live stroke ≤ 0.3 ms CPU. 10 min of painting without a thermal state ≥ `.serious`. Brush audio audible and in sync. |
| **M3** MVP Alpha (QA-29) | Full P0 regression on **M2 and M5** hardware. All §4 gates for S and M tiers; L-tier load ≤ 5 s. DS-THERM 30 min. DS-MEM including the governor. Accessibility on device. WorldAnchor persistence across relaunch (if P0). Interruptions (Home, crown exit, notifications, sleep/wake, Travel Mode). MetricKit diagnostic received after a forced crash in an internal build. |
| **M4** Beta (QA-32) | Muse (pressure curve, haptics, tip latency against `predictAnchor`) and PS VR2 (hand tracking stops on the holding hand). Palette suite in both accessory profiles. Selection and stencils. All environments in VR (C-4 device). Export USDZ → Quick Look on iPhone and Vision Pro. Audio-reactive brushes with the microphone. L tier ≥ 98 % on-time frames. |
| **M5** 1.0 (QA-33) | Release-candidate build from TestFlight on both generations. Upgrade from the previous TestFlight build keeps the Sketchbook. All gates repeated, with a 30-min soak on each generation. Palette and immersion suites re-run. Content audit clean on the archived bundle. |

---

## 4. Performance and quality gates

### 4.1 Frame rate: read the actual refresh, never assume 90 Hz
- There is no frame-rate API. The interval comes from consecutive `LayerRenderer.Frame.Timing.presentationTime` values. The render loop keeps a 240-frame ring of intervals:
  - `nominalInterval` = the median;
  - `measuredHz` = 1 / `nominalInterval`.
  - A `RefreshChanged` signpost fires when `measuredHz` moves by more than 3 %.
- A frame is **missed** if either:
  - its interval exceeds 1.5 × `nominalInterval`; or
  - command-buffer completion is later than `timing.renderingDeadline`.

  It logs the `FrameMissed` event.
- **On-time rate** = 1 − missed / total over a test window.
- **Targets:**
  - ≥ 99 % on time while painting S and M tier sketches;
  - ≥ 98 % for L tier;
  - no frame longer than 3 × nominal outside load and switch windows.
- `minimumFrameRepeatCount` is an emergency fallback only. Using it fails the gate.

### 4.2 GPU and CPU frame budgets (as a share of the measured interval; 90 Hz values shown)
| Budget | Share | 90 Hz (11.1 ms) | 100 Hz | 120 Hz (M5) | Measured by |
|---|---|---|---|---|---|
| App GPU per frame (P95) | 63 % | **7.0 ms** | 6.3 ms | 5.2 ms | `gpuEndTime − gpuStartTime`, summed per frame (`GPUFrame` event) |
| Render-thread CPU, excluding wait (P95) | 36 % | **4.0 ms** | 3.6 ms | 3.0 ms | `Frame` interval minus `WaitInput` |
| Live stroke update | — | **≤ 0.3 ms** | | | `Stroke/LiveUpdate` |
| Palette update + hit-test | — | ≤ 0.5 ms CPU, ≤ 0.3 ms GPU | | | `Palette` signposts |
| Main thread | — | No hang > 100 ms while immersed; SwiftUI updates ≤ 4 ms P95 | | | Time Profiler, `MXHangDiagnostic` |
| Pose age at encode (predicted) | — | ≤ 1 frame | | | `Input/PoseAge` |

Under thermal pressure (`.serious`), the quality ladder engages (ext: render spec):
1. `maxRenderQuality` down one step;
2. bloom starting at ¼ resolution;
3. particles at half resolution;
4. RDP simplification tier.

The ladder must recover the on-time rate within 5 s.

### 4.3 Memory budgets and jetsam
- **Ceiling.** Assume about **5 GB** per app (forum-reported, VERIFY(QA-27)). Apple says limits change at runtime, so the **governor** reads `os_proc_available_memory()` every second:
  - **Below 1 GB:** trim undo history. Erased geometry is never kept resident; undo regenerates from control points (D9).
  - **Below 512 MB:** additionally drop CPU caches and the thumbnails cache, and refuse new media imports with a message.
  - **Below 256 MB:** additionally autosave and switch to a reduced-quality tier.
- **Budgets** (`phys_footprint`, measured on device):

| State | Budget |
|---|---|
| Launch, empty sketch, mixed immersion | ≤ 350 MB |
| S tier loaded | ≤ 500 MB |
| M tier loaded | ≤ 900 MB |
| L tier loaded | ≤ 1.5 GB |
| XL synthetic (1M control points) | ≤ 2.5 GB |
| Hard design cap (governor fully engaged) | 3.0 GB |

- **Entitlement.** `com.apple.developer.kernel.increased-memory-limit` is documented for visionOS 2.5+, but its validation outcome is uncertain (F7).
  - REL-07 uploads a build with it to settle the question.
  - Even if it is granted, the budgets above stay as they are, because Apple says to work correctly without it.
- **Leak gate.** Load → unload cycles return to baseline ± 50 MB. The Leaks instrument shows 0 leaks from Plume code.

### 4.4 Load-time targets per sketch size (device, M2 generation)
Tiers are calibrated on the upstream Promoted corpus (`tilt_dump.py` counts, measured 2026-10-09):

| Tier | Bounds | Calibration sketches | First pixels | Load complete | During progressive load |
|---|---|---|---|---|---|
| S | ≤ 1k strokes, ≤ 25k CPs | TiltMech (869 / 21,393), Blue_Tit (471 / 9,403) | ≤ 0.5 s | ≤ 1.0 s | ≥ 97 % on-time frames |
| M | ≤ 5k strokes, ≤ 125k CPs | Chaman (3,364 / 112,537), Estella_Tse_Butterfly (3,377 / 117,265), 3Dominus_SpaceX (4,881 / 123,215) | ≤ 1.0 s | ≤ 3.0 s | ≥ 97 % |
| L | ≤ 11k strokes, ≤ 200k CPs | Van_Gogh_Wheatfield (5,271 / 195,084), Liz_Edwards_Wonder_Woman (10,206 / 147,354) | ≤ 1.5 s | ≤ 5.0 s | ≥ 95 % |
| XL | Synthetic: 30k strokes, 1M CPs | `synth-sketch --xl` | ≤ 2.0 s | ≤ 15 s | ≥ 90 %, no jetsam |

- **Measurement.** From the open request to the `Load/FirstPixels` and `Load/LoadComplete` signposts.
- **Mac reference (M4, `make perf-core`, `-c release`):**
  - parse L tier ≤ 150 ms (03 §7, item 8);
  - regenerate L tier ≤ 1.5 s across 4 P-cores;
  - ≥ 5M vertices/s per core for QuadStrip, Flat and Tube (01 §6.10).

  These are VERIFY(QA-25) baselines, to be tightened after M2.

### 4.5 Thermal tests
- **Instrumentation.** `ProcessInfo.thermalState` and `thermalStateDidChangeNotification` are logged as `Thermal/ThermalState` events.
- **Protocol.** DS-THERM (§2.11).
- **Pass:**
  - no `.serious` before 20 min;
  - no `.critical` within 30 min;
  - on-time frames ≥ 97 % over the run;
  - every quality-ladder transition is logged and judged visually acceptable by the tester.
- **Generations.** M3 and M5 runs happen on both the M2 and M5 generations.

### 4.6 Instruments templates
| Template | Use |
|---|---|
| **Metal System Trace** | GPU per-pass timing (scene, transparent, bloom, composite), encoder overlap, drawable present, frame pacing. Primary tool for §4.2. |
| **Time Profiler** | Render-thread and load hot paths, brush regeneration, main-thread stalls. |
| **Allocations** (with VM Tracker) | Footprint by category, growth over undo, transient allocations per frame (target: 0 heap allocations per steady-state frame on the render thread). |
| **Leaks** | Load/unload cycles. |
| **os_signpost / Points of Interest** | Our categories (§4.7). |
| **Game Performance** | Thread states plus Metal plus display, if offered for visionOS (VERIFY(QA-01)). |
| Custom `Tools/instruments/Plume.tracetemplate` | Metal System Trace + os_signpost (subsystem filter) + Thermal State + Allocations. Committed. |
| RealityKit Trace | **Not relevant.** The immersive renderer is CompositorServices + Metal with no RealityKit (D2). Use it only if the P2 RealityKit viewer ships. |

- **Command line:** `xcrun xctrace record --template 'Metal System Trace' --device <udid> --attach Plume --time-limit 30s --output build/traces/mst.trace` (`make profile`).
- **Other tools:**
  - GPU frame capture through Xcode or a debug-menu `MTLCaptureManager` trigger;
  - `MTL_HUD_ENABLED=1` for the Metal Performance HUD (VERIFY(QA-01: supported on visionOS)).

### 4.7 `os_signpost` categories (subsystem `com.100visionapps.plume`, `OSSignposter`, TOOL-13)
| Category | Intervals | Events (payload) |
|---|---|---|
| `Frame` | `Frame`, `WaitInput`, `Update`, `EncodeScene`, `EncodePost`, `EncodeUI` | `GPUFrame` (ms), `FrameMissed` (interval, deadline miss), `RefreshChanged` (Hz) |
| `Input` | `HandQuery`, `AccessoryPredict`, `SpatialEventDrain` | `PoseAge` (ms), `TrackingLost` (role) |
| `Palette` | `PaletteUpdate` | `Show`, `Hide`, `PokeActivate` (target), `PinchActivate` (target), `Miss`, `UIClaimedActivation` |
| `Stroke` | `LiveUpdate` (verts), `Finalize`, `BatchPublish` | `StrokeBegan` (source) |
| `Load` | `SketchLoad`, `Parse`, `Regenerate`, `Upload` | `FirstPixels`, `LoadComplete` (strokes, CPs, verts) |
| `Save` | `Serialize`, `Thumbnail`, `Write` (bytes) | — |
| `Immersion` | `ImmersionSwitch` (from, to) | — |
| `Memory` | — | `Footprint` (MB, 1 Hz), `MemoryWarning`, `GovernorTrim` (level) |
| `Thermal` | — | `ThermalState` (state) |
| `Content` | `EnvironmentLoad`, `AudioDecode` | — |

Signposts are on in every configuration; they are cheap when Instruments is not recording. The debug HUD reads the same counters.

### 4.8 Automated performance tests
- **Mac** (`PlumeCoreTests`, filter `PerfTests`):
  - `measure(metrics: [XCTClockMetric(), XCTMemoryMetric()])` for reporting;
  - explicit assertions against `Fixtures/perf-budgets.json`, applied only when `PLUME_PERF_STRICT=1` (set on the reference M4; `swift test` has no XCTest baselines).
- **Device** (`Plume-Perf` test plan, QA-26, hosted in the app):
```swift
final class LoadPerfTests: XCTestCase {
  func testLoadMediumTier() throws {
    let url = try ExternalFixtures.bundled("Chaman.tilt")
    let opts = XCTMeasureOptions(); opts.iterationCount = 5
    measure(metrics: [XCTClockMetric(), XCTCPUMetric(), XCTMemoryMetric(),
                      XCTOSSignpostMetric(subsystem: "com.100visionapps.plume", category: "Load", name: "SketchLoad")],
            options: opts) {
      let done = expectation(description: "loaded")
      TestHarness.shared.loadSketch(url) { done.fulfill() }
      wait(for: [done], timeout: 30)
      TestHarness.shared.unloadSketch()
    }
    try PerfBudget.assert(.loadComplete(tier: .m), measured: TestHarness.shared.lastLoadStats)  // explicit gate
  }
}
```
- **Device suite contents:**
  - load for S, M and L tiers;
  - live-stroke CPU (replay `first-stroke` × 50);
  - steady-state render (a 10 s offscreen-equivalent frame loop with GPU timestamps);
  - save time (L tier ≤ 1 s);
  - memory after load.
- **Gating vs trends.** Explicit `PerfBudget` assertions do the gating. XCTMetric output goes into the xcresult for trend comparison. Xcode baselines are not used, because XcodeGen regeneration may drop `xcbaselines` (VERIFY(TOOL-11)).
- **Not used:**
  - `XCTApplicationLaunchMetric` (needs XCUITest; F1);
  - simulator performance numbers (F4).

### 4.9 Gate summary
| Gate | M1 | M2 | M3 | M4 | M5 |
|---|---|---|---|---|---|
| On-time frames (painting) | ≥ 99 % with `Simple.tilt` | ≥ 99 % S | ≥ 99 % S/M | + ≥ 98 % L | All, on both generations |
| GPU/CPU budgets §4.2 | Measure only | Live stroke + palette | Full | Full + accessories | Full |
| Memory §4.3 | Baseline | S/M | S/M/L + governor | + XL | All |
| Load §4.4 | Measure | S | S/M/L | All | All |
| Thermal §4.5 | — | 10 min | 30 min (M2 gen) | 30 min | 30 min on both generations |
| Palette P-1…P-8 | Early gate (P-1 ≥ 90 %, P-3, P-5) | **Gate** | Re-run | Accessory profiles | Re-run |
| Immersion switch §2.9 | Sim cycle | Device gate | Re-run | + environments | Re-run |
| Content C-1…C-8, budget, audit | C-1/C-2 | C-1…C-3, C-5…C-7 | All brushes and UI | + C-4 environments | All, on the archive |

---

## 5. CI/CD

### 5.1 Workflow design
| Job | Runner | Trigger | Purpose | Required check |
|---|---|---|---|---|
| `changes` | `ubuntu-latest` | All | Skips heavy jobs on docs-only PRs | — |
| `lint` | `macos-26`, Xcode 26.6 | All | swift-format, repo rules, project drift, `goldens-check`, content audit + source budget | ✔ |
| `core (latest)` | `macos-latest` (image default Xcode) | Code changes | `swift test`; tracks GitHub's moving default | ✔ |
| `core (xcode26)` | `macos-26`, Xcode 26.6 | Code changes | `swift test` + coverage + `-warnings-as-errors` build | ✔ |
| `core (floor)` | `macos-14`, Xcode 15.2 | Code changes | D10 floor (swift-tools 5.9). `continue-on-error` until QA-01 confirms the image is available | ✗ until verified |
| `app-sim` | `macos-26`, Xcode 26.6 | Code changes | Metal toolchain + runtime check, XcodeGen, build-for-testing, `Plume-CI` tests, scenarios, PlumeLab build, golden images (`auto`), bundle budget | ✔ |
| `nightly` | `macos-26` | Cron 03:17 UTC, manual | TSan, ASan, Promoted corpus (format goldens, parse/regenerate perf report), long fuzz, all-camera golden images | — (failures open an issue) |
| `upstream-drift` | `macos-26` | Weekly cron, manual | Sparse clone at pinned SHA → `import-upstream` → `git diff --exit-code` | — |
| `release` (separate `release.yml`) | `macos-26` | Tag `v*`, manual | Archive, export, TestFlight upload (§5.4) | — |

**Cost control.** GitHub bills macOS minutes at a multiple of Linux minutes (VERIFY(TOOL-08: current multiplier)). Mitigations:
- the path filter;
- `cancel-in-progress` for PRs;
- heavy suites only nightly;
- no DerivedData cache (fragile and large).

### 5.2 Caching and artifacts
- **Caches:**
  - `.tools/` (XcodeGen), keyed by `hashFiles('scripts/versions.env')`;
  - `build/fixtures` (Promoted sketches), keyed by `hashFiles('Packages/PlumeCore/Fixtures/external.json')`.
  - SwiftPM caches are not needed, because there are no external dependencies.
- **Artifacts** (retention 14 days on PRs; nightly perf JSON 90 days):
  - `core-<lane>`: xunit XML and coverage text;
  - `app-sim-results`: `app-sim.xcresult`, scenario `result.json` and PNGs, `build/logs`, `golden/` (ref / new / heatmap triplets and `metrics.json` for any failure), the bundle budget report;
  - `nightly-results`: sanitizer logs, `perf-core.json`, `promoted-goldens.json`.
- **Job summaries.** The xcresult summary and the coverage table are written to `$GITHUB_STEP_SUMMARY`.

### 5.3 `.github/workflows/ci.yml` (copy verbatim; TOOL-08 pins each `actions/*` to a commit SHA)
```yaml
# Plume CI. Spec: docs/specs/qa-tooling-release-spec.md section 5.
# Runner facts (GitHub image READMEs, 2026-09-07): macos-26 has Xcode 26.0.1-26.6 (default 26.6) and
# visionOS simulator runtimes 26.2/26.4/26.5; macos-15 defaults to Xcode 16.4. Only actions/* are used.
name: CI

on:
  pull_request:
    branches: [main, "release/**"]
  push:
    branches: [main, "release/**"]
  schedule:
    - cron: "17 3 * * *"   # nightly
    - cron: "41 4 * * 0"   # weekly upstream drift
  workflow_dispatch:
    inputs:
      full:
        description: "Also run nightly and weekly jobs"
        type: boolean
        default: false

concurrency:
  group: ci-${{ github.workflow }}-${{ github.ref }}
  cancel-in-progress: ${{ github.event_name == 'pull_request' }}

permissions:
  contents: read

env:
  XCODE_LATEST: "26.6"
  NSUnbufferedIO: "YES"
  PLUME_CI: "1"

jobs:
  changes:
    name: Detect changes
    runs-on: ubuntu-latest
    outputs:
      code: ${{ steps.filter.outputs.code }}
    steps:
      - uses: actions/checkout@v4
        with:
          fetch-depth: 0
      - id: filter
        shell: bash
        run: |
          if [ "${{ github.event_name }}" != "pull_request" ]; then echo "code=true" >> "$GITHUB_OUTPUT"; exit 0; fi
          if git diff --name-only "${{ github.event.pull_request.base.sha }}" HEAD | grep -qvE '^docs/|\.md$'; then
            echo "code=true" >> "$GITHUB_OUTPUT"
          else
            echo "code=false" >> "$GITHUB_OUTPUT"
          fi

  lint:
    name: Lint and repo checks
    runs-on: macos-26
    timeout-minutes: 20
    steps:
      - uses: actions/checkout@v4
      - name: Select Xcode
        run: scripts/ci/select-xcode.sh "$XCODE_LATEST"
      - name: Cache pinned tools
        uses: actions/cache@v4
        with:
          path: .tools
          key: tools-${{ runner.os }}-${{ hashFiles('scripts/versions.env') }}
      - name: Install pinned tools
        run: scripts/install-tools.sh
      - name: swift-format and repo rules
        run: make lint
      - name: Xcode project matches project.yml
        run: |
          make generate
          git diff --exit-code -- Plume.xcodeproj || { echo "::error::Plume.xcodeproj is stale. Run 'make generate' and commit."; exit 1; }
      - name: Format goldens reproduce from tilt_dump.py
        run: make goldens-check
      - name: Content license/trademark audit and asset budget
        run: make content-check
      - name: VERIFY tag report
        run: scripts/verify-report.sh >> "$GITHUB_STEP_SUMMARY"

  core:
    name: PlumeCore (${{ matrix.lane }})
    needs: changes
    if: needs.changes.outputs.code == 'true'
    runs-on: ${{ matrix.os }}
    timeout-minutes: 30
    continue-on-error: ${{ matrix.experimental }}
    strategy:
      fail-fast: false
      matrix:
        include:
          - lane: latest
            os: macos-latest
            xcode: ""            # image default
            strict: false
            experimental: false
          - lane: xcode26
            os: macos-26
            xcode: "26.6"
            strict: true
            experimental: false
          - lane: floor
            os: macos-14
            xcode: "15.2"
            strict: false
            experimental: true   # VERIFY(QA-01): image and Xcode 15.2 availability; then set false
    steps:
      - uses: actions/checkout@v4
      - name: Select Xcode
        if: matrix.xcode != ''
        run: scripts/ci/select-xcode.sh "${{ matrix.xcode }}"
      - name: Toolchain
        run: xcodebuild -version && swift --version
      - name: Build with warnings as errors
        if: matrix.strict
        run: swift build --package-path Packages/PlumeCore --build-tests -Xswiftc -warnings-as-errors
      - name: swift test
        run: |
          mkdir -p build/results
          if [ "${{ matrix.strict }}" = "true" ]; then
            swift test --package-path Packages/PlumeCore --parallel --enable-code-coverage --xunit-output build/results/core.xml
            scripts/ci/coverage-summary.sh Packages/PlumeCore | tee build/results/coverage.txt >> "$GITHUB_STEP_SUMMARY"
          else
            swift test --package-path Packages/PlumeCore --parallel --xunit-output build/results/core.xml
          fi
      - name: Upload results
        if: always()
        uses: actions/upload-artifact@v4
        with:
          name: core-${{ matrix.lane }}
          path: build/results
          retention-days: 14

  app-sim:
    name: App build and visionOS simulator tests
    needs: [changes, lint]
    if: needs.changes.outputs.code == 'true'
    runs-on: macos-26
    timeout-minutes: 75
    env:
      SIM_NAME: "Plume CI Vision Pro"
    steps:
      - uses: actions/checkout@v4
      - name: Select Xcode
        run: scripts/ci/select-xcode.sh "$XCODE_LATEST"
      - name: Ensure Metal toolchain and visionOS runtime
        run: |
          scripts/ci/ensure-metal-toolchain.sh
          scripts/ci/ensure-visionos-runtime.sh
      - name: Cache pinned tools
        uses: actions/cache@v4
        with:
          path: .tools
          key: tools-${{ runner.os }}-${{ hashFiles('scripts/versions.env') }}
      - name: Generate project
        run: |
          scripts/install-tools.sh
          make generate
      - name: Cache external fixtures
        uses: actions/cache@v4
        with:
          path: build/fixtures
          key: fixtures-${{ hashFiles('Packages/PlumeCore/Fixtures/external.json') }}
      - name: Fetch external fixtures
        run: scripts/fetch-fixtures.sh --dest build/fixtures --set ci
      - name: Create and boot simulator
        run: echo "SIM_UDID=$(scripts/sim.sh ensure "$SIM_NAME")" >> "$GITHUB_ENV"
      - name: Build for testing
        run: |
          mkdir -p build/logs build/results
          xcodebuild build-for-testing -project Plume.xcodeproj -scheme Plume -testPlan Plume-CI \
            -destination "id=$SIM_UDID" -derivedDataPath build/DerivedData \
            CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO SWIFT_TREAT_WARNINGS_AS_ERRORS=YES \
            > build/logs/build-for-testing.log 2>&1 || { tail -200 build/logs/build-for-testing.log; exit 1; }
      - name: Hosted tests (Plume-CI test plan)
        run: |
          xcodebuild test-without-building -project Plume.xcodeproj -scheme Plume -testPlan Plume-CI \
            -destination "id=$SIM_UDID" -derivedDataPath build/DerivedData \
            -resultBundlePath build/results/app-sim.xcresult
      - name: Scenario smoke tests
        run: |
          scripts/run-scenario.sh --udid "$SIM_UDID" \
            --app build/DerivedData/Build/Products/Debug-xrsimulator/Plume.app \
            --out build/results/scenarios App/Scenarios/ci/*.json
      - name: PlumeLab builds (macOS)
        run: |
          xcodebuild build -project Plume.xcodeproj -scheme PlumeLab -destination 'platform=macOS,arch=arm64' \
            -derivedDataPath build/DerivedData CODE_SIGNING_ALLOWED=NO -quiet
      - name: Golden images (skips on paravirtual GPU)
        run: make test-render GOLDEN_MODE=auto
      - name: Asset budget on built bundle
        run: python3 -I scripts/asset-budget.py --bundle build/DerivedData/Build/Products/Debug-xrsimulator/Plume.app
      - name: Summarize results
        if: always()
        run: |
          if [ -d build/results/app-sim.xcresult ]; then
            scripts/ci/xcresult-summary.sh build/results/app-sim.xcresult >> "$GITHUB_STEP_SUMMARY"
          fi
      - name: Upload results
        if: always()
        uses: actions/upload-artifact@v4
        with:
          name: app-sim-results
          path: |
            build/results
            build/logs
          retention-days: 14
      - name: Shut down simulator
        if: always()
        run: xcrun simctl shutdown "$SIM_UDID" || true

  nightly:
    name: Nightly (sanitizers, corpus, fuzz, all goldens)
    if: (github.event_name == 'schedule' && github.event.schedule == '17 3 * * *') || (github.event_name == 'workflow_dispatch' && inputs.full)
    runs-on: macos-26
    timeout-minutes: 90
    steps:
      - uses: actions/checkout@v4
      - name: Select Xcode
        run: scripts/ci/select-xcode.sh "$XCODE_LATEST"
      - name: Cache external fixtures
        uses: actions/cache@v4
        with:
          path: build/fixtures
          key: fixtures-${{ hashFiles('Packages/PlumeCore/Fixtures/external.json') }}
      - name: Fetch all external fixtures
        run: scripts/fetch-fixtures.sh --dest build/fixtures --set all
      - name: Thread sanitizer
        run: swift test --package-path Packages/PlumeCore --sanitize=thread
      - name: Address sanitizer
        run: swift test --package-path Packages/PlumeCore --sanitize=address
      - name: Promoted corpus and perf report (non-gating on hosted runners)
        run: |
          mkdir -p build/results
          (cd Packages/PlumeCore/Fixtures && LC_ALL=C python3 -I tools/tilt_dump.py ../../../build/fixtures/Promoted/*.tilt) \
            > build/results/promoted-goldens.json
          PLUME_EXTERNAL_FIXTURES="$PWD/build/fixtures" PLUME_PERF_REPORT="$PWD/build/results/perf-core.json" \
            swift test --package-path Packages/PlumeCore -c release -Xswiftc -enable-testing --filter 'PromotedCorpusTests|PerfTests'
      - name: Long fuzz
        run: PLUME_FUZZ_ITERATIONS=200000 swift test --package-path Packages/PlumeCore --filter FuzzTests
      - name: Upload results
        if: always()
        uses: actions/upload-artifact@v4
        with:
          name: nightly-results
          path: build/results
          retention-days: 90

  upstream-drift:
    name: Upstream import drift (weekly)
    if: (github.event_name == 'schedule' && github.event.schedule == '41 4 * * 0') || (github.event_name == 'workflow_dispatch' && inputs.full)
    runs-on: macos-26
    timeout-minutes: 60
    steps:
      - uses: actions/checkout@v4
      - name: Sparse clone of upstream at the pinned SHA
        run: scripts/ci/clone-upstream.sh build/tilt-brush
      - name: Re-import and audit
        run: |
          make import-upstream TILTBRUSH_DIR=build/tilt-brush
          git diff --exit-code -- Resources Packages/PlumeCore/Sources/BrushKit/Resources
```
Notes:
- **Simulator signing.** `CODE_SIGNING_ALLOWED=NO` is the plan for simulator builds; arm64 simulator binaries still get linker ad-hoc signatures. If hosted tests refuse to load, use `CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=` instead (VERIFY(QA-01)).
- **Coverage threshold** is enforced inside `coverage-summary.sh`.
- **Nightly failures.** A follow-up `nightly-report` step (TOOL-17) opens or updates a GitHub issue. That step needs `issues: write` on its job only.

### 5.4 TestFlight pipeline and code signing
- **Simulator CI:** no signing (above).
- **TestFlight.** `.github/workflows/release.yml` (TOOL-19) runs on a `v*` tag push or manually. It uses the GitHub environment `testflight`, which has required reviewers. Secrets:
  - `ASC_KEY_ID`, `ASC_ISSUER_ID`;
  - `ASC_KEY_P8_BASE64`, decoded to `$RUNNER_TEMP/AuthKey_<id>.p8` and deleted in an `always()` step;
  - `DEVELOPMENT_TEAM`.

  Cloud-managed signing through an API key needs a key role that may create certificates and profiles (VERIFY(REL-01: Admin vs App Manager)).
```bash
BUILD=$(scripts/build-number.sh)
xcodebuild archive -project Plume.xcodeproj -scheme Plume -configuration Release \
  -destination 'generic/platform=visionOS' -archivePath build/Plume.xcarchive \
  -allowProvisioningUpdates -authenticationKeyPath "$KEY" -authenticationKeyID "$ASC_KEY_ID" \
  -authenticationKeyIssuerID "$ASC_ISSUER_ID" DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" CURRENT_PROJECT_VERSION="$BUILD"
xcodebuild -exportArchive -archivePath build/Plume.xcarchive -exportOptionsPlist Config/ExportOptions-TestFlight.plist \
  -exportPath build/export -allowProvisioningUpdates -authenticationKeyPath "$KEY" \
  -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID"
```
- **`Config/ExportOptions-TestFlight.plist`:**
  - `method = app-store-connect`;
  - `destination = upload`;
  - `teamID`;
  - `uploadSymbols = true`;
  - `manageAppVersionAndBuildNumber = false`;
  - `testFlightInternalTestingOnly = true` for alpha builds (VERIFY(TOOL-19: key availability));
  - `thinning = <thin-for-all-variants>`, which produces the App Thinning Size Report for `asset-budget.py`.
- **After upload:**
  - zip `build/Plume.xcarchive/dSYMs`;
  - attach it and the thinning report to a GitHub Release on the tag (dSYMs must outlive the 90-day artifact limit);
  - create the annotated tag `v<version>-b<build>`.

### 5.5 Optional Xcode Cloud (TOOL-20)
- **Primary path.** GitHub Actions plus the API key. Only **one** system may upload builds, because it owns build-number authority.
- **If Xcode Cloud is adopted:**
  - `ci_scripts/ci_post_clone.sh` runs `brew install xcodegen` (pinned via `XCODEGEN_VERSION`), `xcodegen generate` (which must match the committed project) and `xcodebuild -downloadComponent MetalToolchain`.
  - Workflows:
    - "TestFlight Internal": start condition = branch `release/*`; action = Archive (visionOS); post-action = TestFlight internal group "Core".
    - "TestFlight External": manual start; post-action = external groups.
  - Build numbers come from Xcode Cloud (`CI_BUILD_NUMBER`), and `build-number.sh` defers to it when set.
- **Risks.**
  - visionOS archive errors on Xcode Cloud were reported in 2024 (forum 750973).
  - The Metal toolchain was reported "not installed" on Xcode Cloud with Xcode 26 (forum 802155).

  Adopt Xcode Cloud only if TOOL-20 archives and uploads cleanly 3 times in a row.

### 5.6 Branch and PR policy
- **Trunk-based.** `main` is protected:
  - a PR is required, with 1 approval (CODEOWNERS where applicable);
  - the required checks `Lint and repo checks`, `PlumeCore (latest)`, `PlumeCore (xcode26)` and `App build and visionOS simulator tests` must pass;
  - the branch must be up to date;
  - linear history, squash merge;
  - stale approvals are dismissed on new pushes;
  - no force pushes.
- **Branches.** Named `<type>/<TASK-ID>-<slug>` (`feat/STK-12-quadstrip`). Keep to one task per PR where possible, ideally ≤ 400 changed lines excluding goldens and generated files.
- **CODEOWNERS:**
  - `project.yml`, `Plume.xcodeproj/`, `.github/`, `scripts/`, `Config/` → tooling owner;
  - `**/Fixtures/**`, `**/GoldenImages/**`, `**/ParityReferences/**` → QA owner;
  - `docs/adr/`, `docs/CONTEXT.md` → tech lead;
  - `Resources/`, `Tools/import_upstream.py`, `Tools/content-denylist.json`, `NOTICE` → content and legal owner.
- **Labels:**
  - `goldens-updated` (required when goldens change);
  - `assets-approved` (more than +2 MB of assets);
  - `needs-device-check` (renderer, input, palette or immersion changes; the PR body must record the device, visionOS build and result);
  - `verify-resolved`;
  - `release-blocker`.
- **Release branches.**
  - `release/<major>.<minor>` is cut at the first external TestFlight of a version.
  - Only fixes cherry-picked from `main` go there.
  - Tags are `v<version>-b<build>`.
- **Generated files.** `Plume.xcodeproj` is generated and committed; hand edits are rejected by the drift check.

---

## 6. Coding standards

### 6.1 Formatter: **swift-format** (chosen over SwiftLint)
- **Why swift-format:**
  - it ships in the Xcode 16+/26 toolchain (`xcrun swift-format`), so there is no extra dependency or plugin;
  - it formats as well as lints;
  - it is Apple-maintained.
- **Why not SwiftLint:** it would add a Homebrew or SPM-plugin dependency, and its overlapping rules would conflict with the formatter.
- **Repo-specific rules** are implemented in `scripts/lint/` (§6.2).
- **Config** `.swift-format` (JSON allows no comments; rationale follows the block):
```json
{
  "version": 1,
  "lineLength": 120,
  "indentation": { "spaces": 2 },
  "tabWidth": 2,
  "maximumBlankLines": 1,
  "respectsExistingLineBreaks": true,
  "lineBreakBeforeControlFlowKeywords": false,
  "lineBreakBeforeEachArgument": false,
  "lineBreakBeforeEachGenericRequirement": false,
  "prioritizeKeepingFunctionOutputTogether": true,
  "indentConditionalCompilationBlocks": true,
  "lineBreakAroundMultilineExpressionChainComponents": false,
  "indentSwitchCaseLabels": false,
  "spacesAroundRangeFormationOperators": false,
  "multiElementCollectionTrailingCommas": true,
  "fileScopedDeclarationPrivacy": { "accessLevel": "private" },
  "rules": {
    "AllPublicDeclarationsHaveDocumentation": false,
    "AlwaysUseLowerCamelCase": false,
    "AmbiguousTrailingClosureOverload": true,
    "BeginDocumentationCommentWithOneLineSummary": false,
    "DoNotUseSemicolons": true,
    "DontRepeatTypeInStaticProperties": true,
    "FileScopedDeclarationPrivacy": true,
    "FullyIndirectEnum": false,
    "GroupNumericLiterals": false,
    "IdentifiersMustBeASCII": true,
    "NeverForceUnwrap": false,
    "NeverUseForceTry": false,
    "NeverUseImplicitlyUnwrappedOptionals": true,
    "NoAccessLevelOnExtensionDeclaration": true,
    "NoAssignmentInExpressions": true,
    "NoBlockComments": false,
    "NoCasesWithOnlyFallthrough": true,
    "NoEmptyTrailingClosureParentheses": true,
    "NoLabelsInCasePatterns": true,
    "NoLeadingUnderscores": false,
    "NoParensAroundConditions": true,
    "NoPlaygroundLiterals": true,
    "NoVoidReturnOnFunctionSignature": true,
    "OmitExplicitReturns": false,
    "OneCasePerLine": true,
    "OneVariableDeclarationPerLine": false,
    "OnlyOneTrailingClosureArgument": true,
    "OrderedImports": true,
    "ReplaceForEachWithForLoop": true,
    "ReturnVoidInsteadOfEmptyTuple": true,
    "TypeNamesShouldBeCapitalized": true,
    "UseEarlyExits": false,
    "UseExplicitNilCheckInConditions": true,
    "UseLetInEveryBoundCaseVariable": true,
    "UseShorthandTypeNames": true,
    "UseSingleLinePropertyGetter": true,
    "UseSynthesizedInitializer": true,
    "UseTripleSlashForDocumentationComments": true,
    "UseWhereClausesInForLoops": false,
    "ValidateDocumentationComments": false
  }
}
```
- **Rationale for the non-default choices:**
  - The 2-space indent matches the existing code.
  - `GroupNumericLiterals`, `OneVariableDeclarationPerLine` and `AlwaysUseLowerCamelCase` are off so line-by-line ports stay greppable against the C# source.
  - `NeverForceUnwrap` and `NeverUseForceTry` are off because tests and fixtures use both.
- **One-time reformat (TOOL-10).** Today PlumeCore has 35 lines over 120 characters. TOOL-10 runs `make format` once in a dedicated `style:` commit.
- **CI command.** `xcrun swift-format lint --strict --parallel --configuration .swift-format` over `git ls-files '*.swift'`.

### 6.2 Repo rules (`scripts/lint.sh`, run in order)
1. **swift-format lint** (strict).
2. **Forbidden imports in PlumeCore.** `Packages/PlumeCore/Sources/**` must not import `Metal|MetalKit|RealityKit|ARKit|SwiftUI|UIKit|AppKit|CompositorServices|AVFoundation|GameController`.
3. **Swift-tools pin.** `Packages/PlumeCore/Package.swift` must start with `// swift-tools-version:5.9`.
4. **File headers.** Every `.swift`, `.metal`, `.py` and `.sh` file under `Packages/`, `App/`, `Tools/` and `scripts/` must carry a header (§6.4). Files containing `Port of ` must carry the Google line and an upstream path.
5. **VERIFY tags** in code follow §6.5.
6. **Trademark strings** (§2.10.3, rule 7).
7. **No `print(`** in `App/` and `Packages/*/Sources` (use `Logger`). No `fatalError("TODO`.
8. **Concurrency escape hatches.** Each `@unchecked Sendable` and `nonisolated(unsafe)` needs a `// SAFETY:` comment on the preceding line. The lint fails on any without one and reports the total count.
9. **Content audit and source asset budget** (`make content-check`).

### 6.3 Swift 6 concurrency rules
- **Modes:**
  - App targets use the Swift 6 language mode, `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` and `SWIFT_APPROACHABLE_CONCURRENCY = YES` (already in project.yml).
  - PlumeCore uses swift-tools 5.9 with `StrictConcurrency` and must build **warning-free** on Xcode 26 (`-warnings-as-errors` lane).
- **Render thread:**
  - The render loop runs on a dedicated thread or task executor (Apple's pattern), never on the main actor.
  - No `await`, locks taken from SwiftUI, or allocations in the per-frame path.
  - Communication goes through single-producer rings or `Mutex`/`OSAllocatedUnfairLock`-guarded snapshots. PlumeCore uses `OSAllocatedUnfairLock` (macOS 13 floor); app and render code may use `Synchronization.Mutex`.
- **Spatial events.** `onSpatialEvent` arrives on the main thread. Convert it immediately to value `UIEvent`s and enqueue them for the render thread. Never touch renderer state from the callback.
- **ARKit streams.** `anchorUpdates` are consumed in dedicated tasks that publish the latest value into a lock-protected snapshot. Per-frame queries (`handAnchors(at:)`, `predictAnchor`) happen on the render thread.
- **Confinement and isolation.** Brush builders are non-`Sendable` and confined. Model values are `Sendable` structs. `SketchStore` is an actor. Load uses `withTaskGroup` over stroke chunks with an ordered single consumer (01 §6.9).
- **Tasks.** No `Task.detached` without an explicit priority and a cancellation path. No `DispatchQueue.main.sync` anywhere.
- **`@preconcurrency import`** only for Apple modules missing annotations, with a comment naming the module issue.
- **Escape hatches.** `@unchecked Sendable` and `nonisolated(unsafe)` require `// SAFETY: <invariant>` and reviewer acknowledgement in the PR.
- **Thread Sanitizer** runs nightly on PlumeCore. Run it on the app on demand (Debug scheme option).

### 6.4 File headers and attribution
```swift
// Copyright 2026 100visionapps. Licensed under the Apache License, Version 2.0.
//
// <One paragraph: what this file is for.>
```
```swift
// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// Port of Assets/Scripts/Brushes/QuadStripBrush.cs (googlevr/tilt-brush@c5fb867).
```
- **Open Brush–derived code** adds `// Portions derived from Open Brush (icosa-foundation/open-brush), Apache-2.0.` and must update `NOTICE` in the same PR.
- **Python and shell** use the same text with `#`.
- **Metal** uses `//`.
- **Assets** are listed in `THIRD_PARTY_ASSETS.md` (generated) or `ORIGINAL_ASSETS.md`.
- **Lint regex** (first two lines): `^(//|#) Copyright 20\d\d 100visionapps\.`

### 6.5 VERIFY-tag policy
- **Code syntax:** `// VERIFY(<TASK-ID>): <claim> — <how to confirm>`.
  - The task ID must exist in a spec task table.
  - Bare `VERIFY` in code fails lint.
- **Docs syntax:** `VERIFY(<TASK-ID>: <claim>)`, or `VERIFY(<claim>)` in research documents.
- **Reporting.** `make verify-report` lists all tags, and CI writes the report to the job summary.
- **Resolving a tag:**
  1. Remove it in the same PR that acts on the finding.
  2. Record the finding (date, Xcode build, visionOS build, device) in the owning research doc, spec or ADR.
  3. Add `Verified: <TASK-ID> (<env>)` to the commit footer.
  4. Label the PR `verify-resolved`.
- **Gates:**
  - A milestone may not close with open code VERIFY tags that belong to that milestone's tasks.
  - At **M5**, `App/` and `Packages/` contain **zero** VERIFY tags.

### 6.6 Commit message format (Conventional Commits, enforced by `scripts/hooks/commit-msg`)
```
<type>(<scope>): <imperative summary, max 72 chars>

<body: what and why, wrapped at 72>

Refs: STK-12, QA-13
Upstream: Assets/Scripts/Brushes/QuadStripBrush.cs@c5fb867
Verified: QA-01 (Xcode 26.6, visionOS 26.5 sim)
Co-Authored-By: <name> <email>
```
- **Types:**
  - `feat`, `fix`, `perf`, `refactor`, `test`, `docs`, `build`, `ci`, `chore`, `style`, `revert`;
  - `port`: a line-by-line C# port; requires the `Upstream:` footer;
  - `golden`: a golden update; the body explains the cause.
- **Scopes:** a module name (`PlumeMath`, `MiniZip`, `TiltFormat`, `BrushKit`, `StrokeKit`, `SketchModel`, `PlumeInput`, `PlumeRender`) or `app`, `lab`, `tools`, `ci`, `content`, `release`, `docs`.
- **Hook regex:** `^(feat|fix|perf|refactor|test|docs|build|ci|chore|style|revert|port|golden)(\([A-Za-z0-9-]+\))?!?: .{1,72}$`

### 6.7 PR checklist (`.github/pull_request_template.md`)
- [ ] The title follows §6.6. The task ID is in the description.
- [ ] Tests were added or updated. `make test-core` passes locally. `make test-sim` passes if app code changed.
- [ ] No new warnings. `make lint` passes. `make format` has been run.
- [ ] Goldens: none changed, **or** the `goldens-updated` label is set, the review artifacts were inspected and the cause is explained.
- [ ] Render changes: `make test-render` passes on an Apple-GPU Mac (`GOLDEN_MODE=required`).
- [ ] Device-only behaviour (render, input, palette, immersion): `needs-device-check` is set, and the device model, visionOS build and result are noted.
- [ ] Concurrency: no new `@unchecked Sendable` or `nonisolated(unsafe)`, or each has a `SAFETY:` note.
- [ ] Ported code carries the attribution header and an `Upstream:` footer.
- [ ] Assets: content audit clean; budget delta noted; `assets-approved` set if over +2 MB.
- [ ] VERIFY tags added or resolved are listed with their task IDs.
- [ ] User-facing strings follow the trademark rules (no "Tilt Brush" except the allowed phrases).
- [ ] Performance-sensitive paths have signposts. Numbers are attached if a budget may move.

---

## 7. Release plan

### 7.1 Versioning
- `MARKETING_VERSION` follows SemVer:

| Version | Milestone | Distribution |
|---|---|---|
| 0.1.x | M1 | Internal device builds only |
| 0.2.x | M2 | Internal device builds only |
| 0.3.x | M3 Alpha | TestFlight internal |
| 0.9.x | M4 Beta | TestFlight external |
| 1.0.0 | M5 | App Store |

- **Build number:** `CURRENT_PROJECT_VERSION = git rev-list --count HEAD`, set at archive time. Builds come only from `main` or `release/*`. App Store Connect rejects duplicates, which acts as the guard.
- **`.tilt` writer:** `ApplicationName` is the product name and `ApplicationVersion` is `MARKETING_VERSION`.
- **Tags:** `v<marketing>-b<build>` on every uploaded build. A GitHub Release holds dSYMs, the thinning report and the release notes.

### 7.2 TestFlight: internal, then external
- **Internal (REL-06, M3).**
  - Testers: up to 100 App Store Connect users, in groups "Core" (team) and "QA".
  - Entry criteria:
    - all CI checks green;
    - the QA-29 device pass;
    - DS-SMOKE on the uploaded build;
    - REL-02 name cleared (legal: trademark search before TestFlight);
    - REL-03, REL-04, REL-05 and REL-08 done.
  - Each build carries "What to Test" notes and the scenario and palette scripts.
- **External (REL-09, M4).**
  - Testers: up to 10,000, in groups "Artists" (Tilt Brush/Open Brush artists with Vision Pro), "Accessibility" and "M5 hardware".
  - Requirements:
    - Beta App Review for the first build of each version;
    - beta app description, feedback email, privacy policy URL;
    - review notes with a demo video (§7.5);
    - the content audit clean (REL-10).
  - Feedback (screenshots and comments) is triaged twice a week into the issue tracker with the label `beta`.
- **Exit to App Store (M5).** 14 days on external TestFlight with crash-free sessions ≥ 99.5 % (Organizer), no open `release-blocker` issues, and QA-33 passed.

### 7.3 App Store metadata checklist (REL-11)
- [ ] **Name** (≤ 30 characters, final name from REL-02; no "Tilt Brush", "Vision Pro" or "visionOS"). Subtitle (≤ 30 characters). Promotional text.
- [ ] **Description.** Descriptive references only ("based on the Tilt Brush technology", "opens Tilt Brush sketches (.tilt)"), reviewed by counsel.
- [ ] **Keywords** (≤ 100 characters). No trademarked names used as names. "tilt" only if counsel approves.
- [ ] **Category:** Graphics & Design (secondary: Entertainment).
- [ ] **Age rating** (2026 questionnaire). Expected lowest tier when there is no user-to-user content exchange or web access in 1.0. Re-answer if Icosa browsing (P2) ships.
- [ ] **Privacy nutrition label:** "Data Not Collected" (§7.6). Privacy policy URL (required). Support URL. Copyright `© 2026 100visionapps`.
- [ ] **Export compliance:** `ITSAppUsesNonExemptEncryption = NO` in Info.plist. Only OS-provided encryption is used (HTTPS for future Icosa).
- [ ] **Content rights:** the app contains third-party content (Apache-2.0 assets); declare the rights. No Promoted sketches are bundled.
- [ ] **Screenshots:** visionOS 3840×2160, 5 planned (content brief §7). App preview 15–30 s (Developer Capture / Reality Composer Pro capture).
- [ ] **Required device capabilities.** Info.plist must contain `UIRequiredDeviceCapabilities` (Apple). Proposed `[arm64]`, and do **not** add `arkit` or `GCRequiresControllerUserInteraction`, because hands and the gaze fallback suffice and updates can only relax requirements. VERIFY(REL-03: Xcode 26 visionOS template default; the "visionOS Full Space apps only" note on Apple's capabilities page).
- [ ] **Usage strings** present and specific: `NSHandsTrackingUsageDescription`, `NSWorldSensingUsageDescription`, `NSMicrophoneUsageDescription` (requested only when an audio-reactive mode is enabled) and `NSAccessoryTrackingUsageDescription` (VERIFY(REL-03: key name)).
- [ ] **Accessibility Nutrition Labels:** declare only what is true; do not claim VoiceOver for painting. VERIFY(REL-11: available for visionOS listings).
- [ ] **Spatial accessory support** shown on the product page if App Store Connect offers it for visionOS 26 (VERIFY(REL-11)).
- [ ] **UTType description.** `project.yml` uses "Tilt Sketch", which may read as a confusingly similar coined name. Propose "Tilt Brush sketch", a descriptive use, pending counsel (REL-03).

### 7.4 Privacy manifest (`App/Plume/PrivacyInfo.xcprivacy`, REL-04)
```xml
<dict>
  <key>NSPrivacyTracking</key><false/>
  <key>NSPrivacyTrackingDomains</key><array/>
  <key>NSPrivacyCollectedDataTypes</key><array/>
  <key>NSPrivacyAccessedAPITypes</key>
  <array>
    <dict><key>NSPrivacyAccessedAPIType</key><string>NSPrivacyAccessedAPICategoryUserDefaults</string>
          <key>NSPrivacyAccessedAPITypeReasons</key><array><string>CA92.1</string></array></dict>
    <dict><key>NSPrivacyAccessedAPIType</key><string>NSPrivacyAccessedAPICategoryFileTimestamp</string>
          <key>NSPrivacyAccessedAPITypeReasons</key><array><string>C617.1</string><string>3B52.1</string></array></dict>
    <dict><key>NSPrivacyAccessedAPIType</key><string>NSPrivacyAccessedAPICategoryDiskSpace</string>
          <key>NSPrivacyAccessedAPITypeReasons</key><array><string>E174.1</string></array></dict>
    <dict><key>NSPrivacyAccessedAPIType</key><string>NSPrivacyAccessedAPICategorySystemBootTime</string>
          <key>NSPrivacyAccessedAPITypeReasons</key><array><string>35F9.1</string></array></dict>
  </array>
</dict>
```
- **Reasons:**
  - UserDefaults: settings.
  - File timestamps: Sketchbook sorting inside the container (C617.1) and files the user opened from Files (3B52.1).
  - Disk space: checked before save and export (E174.1).
  - System boot time: `mach_absolute_time`/`systemUptime` for frame and filter timing (35F9.1).
- VERIFY(REL-04: reason codes against Apple's current list at submission).

### 7.5 App Review risks
| Risk | Mitigation |
|---|---|
| **Permission prompts** (hands, world sensing, microphone) appear without context, or the app fails when they are denied (5.1.1). | Request on first entry to the immersive space, after a one-line explanation. Request the microphone only when an audio-reactive mode is enabled. If hands are denied, gaze+pinch painting still works, as DS-SMOKE verifies. |
| **"Tilt Brush" trademark** in the name, keywords, screenshots or UTType (4.1 copycats; 5.2.1 IP; Google brand guidelines). | Final name cleared by REL-02. Descriptive mentions only, after counsel review. No logo or intro assets (content audit). The UTType renamed (§7.3). The NOTICE and Acknowledgements screen. |
| **Upstream UI iconography** looking like Tilt Brush. | Counsel decision (§2.10.3). Plan a restyle before 1.0 if the decision is no. |
| **User-generated content** (1.2). | 1.0 has no user-to-user exchange: sketches are local, and sharing goes through the system share sheet only. If Icosa gallery browsing ships (P2), add filtering, reporting, blocking and published contact information first, and re-answer the age rating. |
| **Reviewer without accessories** (2.1). | Every feature is usable with hands. Review notes include a 60 s demo video, the steps "Enter → pinch to paint → raise left hand for palette" and a note that Muse and PS VR2 are optional. |
| **Comfort and safety** in full immersion. | The default is `.mixed`. World-grab has no forced camera motion. Reduce Motion is honoured. |
| **Bundled artwork rights.** | Only commissioned or licensed showcase sketches (`LICENSED_CONTENT.md`). Promoted sketches are fixtures only. |
| **Memory termination** on large sketches (2.1 crashes). | Governor (§4.3), the XL test, and MetricKit `MemoryExceptionDiagnostic` monitoring in beta. |

### 7.6 Crash reporting: MetricKit only (no third-party SDKs) (REL-05)
- **Subscriber.** `MXMetricManager.shared.add(DiagnosticsSubscriber())` at launch (the MXMetricManager API on visionOS 26; `MetricManager` async sequences become available when targeting visionOS 27).
- **What visionOS delivers:** diagnostics only (F6): crash, hang, CPU-exception (energy) and disk-write diagnostics, delivered immediately.
- **Storage.**
  - `payload.jsonRepresentation()` is written to `Library/Application Support/Diagnostics/`.
  - It is a ring buffer of the last 20 payloads, capped at 5 MB, excluded from backup.
  - Each payload is tagged with app version, build, OS build and device model only. No user, sketch or file names.
- **Export.** Settings → About → Diagnostics → "Export diagnostics…" is a user-initiated share sheet. The bundle contains:
  - the stored payloads;
  - the last 30 min of our own `OSLogStore` entries for subsystem `com.100visionapps.plume`, at privacy level `.public` only.
- **Additional sources.** Xcode Organizer crash and hang reports, from TestFlight and App Store users who opt in to share with developers, plus TestFlight feedback. Symbolication uses the dSYMs uploaded with the archive and stored on the GitHub Release.
- **Privacy note.**
  - Plume transmits nothing automatically. No analytics, no identifiers, no third-party SDKs.
  - MetricKit payloads stay on the device unless the user exports them. The privacy label therefore remains "Data Not Collected". VERIFY(REL-04: counsel confirms that user-initiated export falls under Apple's optional-disclosure criteria).
  - Apple's own TestFlight and Organizer collection is governed by the user's system setting, not by our label.
- **Performance telemetry** in the field is not available from MetricKit on visionOS. Rely on beta testers' HUD exports and device test passes.

### 7.7 Go / no-go (REL-13)
- All §4.9 M5 gates are green on both device generations.
- QA-33 passed. Crash-free sessions ≥ 99.5 % over 14 days of external TestFlight.
- Content audit and budget are clean on the release archive. NOTICE and Acknowledgements are correct.
- Zero VERIFY tags in `App/` and `Packages/`.
- Metadata complete. Counsel sign-off on name, description, keywords and icons.
- Phased release enabled (7 days). A rollback plan is in place: pause the phased release, ship a hotfix from `release/1.0`.
- Post-launch, review Organizer crashes and hangs daily for 14 days, plus beta-channel exports.

---

## 8. Task breakdown

Estimates are ideal engineer-days. "Where it runs": M4 = the reference M4 Mac; CI = GitHub Actions; Sim = visionOS simulator; Dev = Vision Pro; PC = Windows plus Unity.

| ID | Title | Est | Depends on | Milestone | Acceptance criteria | Where it runs |
|---|---|---|---|---|---|---|
| TOOL-01 | Provision the M4 Mac and write `scripts/doctor.sh` | 0.5 | — | M0 | `make doctor` passes: Xcode ≥ 26.0, visionOS runtime, `xcrun --find metal`, python3 ≥ 3.9 | M4 |
| TOOL-02 | `scripts/versions.env`, `install-tools.sh` (pinned XcodeGen with SHA-256) | 0.5 | TOOL-01 | M0 | `.tools/bin/xcodegen --version` equals the pin; a checksum mismatch fails | M4, CI |
| TOOL-03 | Signing via `Config/Base.xcconfig` + `Local.xcconfig`; project.yml edits (§1.4); `setup-signing.sh` | 0.5 | TOOL-02 | M0 | Committed project has no team ID; a device build signs with the local team; the bundle prefix is overridable | M4 |
| TOOL-04 | Makefile with all §1.7 targets | 1 | TOOL-02, TOOL-03 | M0 | Every target runs on the M4; `make help` lists them; works from a path with spaces | M4 |
| TOOL-05 | `sim.sh`, `run-scenario.sh`, `lib/with-timeout.sh` | 1 | TOOL-04 | M0 | `sim.sh ensure` is idempotent and prints a UDID; a scenario timeout kills the app and fails | M4, CI |
| TOOL-06 | Commit the generated `Plume.xcodeproj`; drift check | 0.25 | TOOL-03 | M0 | `make generate && git diff --exit-code` is clean on a fresh clone | CI |
| TOOL-07 | GitHub remote, branch protection, CODEOWNERS, PR template, labels, git hooks | 0.5 | — | M0 | Protection as in §5.6; the hook rejects a bad commit message | GitHub |
| TOOL-08 | `ci.yml` part 1: changes, lint, core matrix, artifacts; actions pinned by SHA | 1.5 | TOOL-04, TOOL-10 | M0 | Green on `main`; floor-lane outcome recorded; required checks configured | CI |
| TOOL-09 | `ci.yml` part 2: `app-sim` job (toolchain and runtime check, build-for-testing, tests, scenarios, summary) | 1.5 | TOOL-05, TOOL-08, QA-03 | M0 | PR run under 40 min; xcresult and scenario artifacts uploaded; summary rendered | CI |
| TOOL-10 | `.swift-format` + one-time reformat + `scripts/lint/*` (§6.2) | 1.5 | — | M0 | `make lint` clean on main; each rule has a failing-fixture self-test | M4, CI |
| TOOL-11 | Test plans `Plume-CI`, `Plume-Device`, `Plume-Perf`; scheme wiring; `PlumeUITests` removed from the test action | 0.5 | TOOL-04 | M0 | `xcodebuild -testPlan` works for all three; VERIFY on `xcbaselines` survival recorded | M4 |
| TOOL-12 | `Tools/PlumeTools` package skeleton (imagediff, synth-sketch, meshgold, replay, palette-report) | 1 | — | M1 | `swift run --package-path Tools/PlumeTools <tool> --help` works for each | M4, CI |
| TOOL-13 | `OSSignposter` categories (§4.7), frame-stats ring, measured-refresh HUD hooks | 1 | ext: render loop | M1 | Signposts visible in Instruments on device; HUD shows measured Hz, GPU P95 and missed frames | Dev |
| TOOL-14 | `device.sh` (devicectl) + `profile.sh` (xctrace) + `Plume.tracetemplate` | 1 | TOOL-05 | M1 | Install, launch, push and pull and a 30 s Metal System Trace capture all work from the CLI | M4 + Dev |
| TOOL-15 | Coverage summary and thresholds (PlumeCore ≥ 80 %, app logic ≥ 50 %) | 0.5 | TOOL-08 | M1 | Threshold breach fails CI; table in the job summary | CI |
| TOOL-16 | `fetch-fixtures.sh` + `external.json` (Appendix A) + CI cache | 0.5 | TOOL-08 | M1 | All 11 Promoted sketches fetched and SHA-verified; second run cached | CI, M4 |
| TOOL-21 | `asset-budget.py` + `asset-budget.json`; CI wiring (source, bundle, thinning) | 0.5 | TOOL-08 | M1 | An over-budget fixture fails; +2 MB without label fails | CI |
| TOOL-22 | `content-audit.py` + path and hash denylist at the pinned SHA | 1 | — | M1 | Planting `TiltBrushLogoWhite.png` (renamed) fails the audit; current tree passes | CI, M4 |
| TOOL-17 | Nightly and weekly jobs (sanitizers, corpus, long fuzz, upstream drift, issue on failure) | 1 | TOOL-16, QA-19 | M2 | Nightly green for 5 consecutive nights; a seeded failure opens an issue | CI |
| TOOL-18 | Optional self-hosted Apple-GPU runner for golden images (private repo only, `workflow_dispatch` and nightly only) | 1 | QA-07 | M2 | `GOLDEN_MODE=required` passes on the runner; never runs fork PRs | M4 (runner) |
| TOOL-19 | `release.yml` (archive, export, upload, dSYMs, tag) + `build-number.sh` + ExportOptions | 2 | REL-01 | M3 | A tagged run produces a TestFlight build and a GitHub Release with dSYMs | CI |
| TOOL-20 | Xcode Cloud evaluation (optional) | 1 | REL-01 | M4 | 3 consecutive clean visionOS archives and uploads, or a written no-go | Xcode Cloud |
| QA-01 | Toolchain and simulator fact-check spike: fills every VERIFY(QA-01) cell | 1 | TOOL-01 | M0 | §3.1 and F1–F5 VERIFY cells resolved with evidence; floor-lane decision made | M4, Sim, CI |
| QA-02 | `PlumeTests` hosted target + `TestHarness` + first app-model tests | 0.5 | ext: app shell | M0 | Runs in the sim via `Plume-CI`; under 60 s | Sim |
| QA-03 | Scenario runner (launch args, ops, `result.json`, `captureFrame`) + `smoke-launch` | 2 | QA-02 | M0 | CI: launch → mixed immersive space → 120 frames → exit 0, with capabilities logged | Sim, CI |
| QA-04 | `PlumeTestSupport` (fixtures, external fixtures, golden I/O, comparators, `SyntheticHand`) | 1.5 | — | M1 | Existing tests migrated; update mode refused under `PLUME_CI` | Mac |
| QA-05 | Format-golden reproducibility check + Promoted corpus goldens (nightly) | 0.5 | TOOL-16 | M1 | `make goldens-check` in lint; nightly parses all 11 Promoted sketches | CI |
| QA-06 | `imagediff` (CIEDE2000, alpha check, heatmap, JSON) | 1.5 | TOOL-12 | M1 | Unit tests on synthetic image pairs; deterministic output | Mac |
| QA-07 | Golden-image harness in PlumeRenderTests (cameras, GPU classes, modes, `RND-GOLD-03`) | 2.5 | QA-06, ext: PlumeRender offscreen | M1 | `make test-render` passes on the M4; `auto` skips on CI paravirtual | M4, CI |
| QA-08 | M1 device verification pass (§3.2) | 1 | QA-07, TOOL-13, TOOL-14 | M1 | Every M1 row checked; results file committed | Dev |
| QA-09 | Wrist-palette prototype early gate | 1 | QA-12, ext: palette prototype | M1 | P-1 ≥ 90 %, P-3 = 0 and palm-up 0/20 on device | Dev |
| QA-12 | Input recording (JSONL, Codable DTOs) + recording and replay sources | 2 | ext: PlumeInput Codable | M1 | Round-trip lossless; a device recording replays identically on the Mac (stroke CPs equal) | Mac, Dev |
| QA-20 | Immersion-style tests: composite-policy (Mac), golden per style, sim `immersion-cycle` | 1.5 | QA-07, QA-03 | M1 | §2.9 Mac and simulator rows pass in CI | M4, Sim, CI |
| QA-10 | Synthetic stroke corpus (all brushes × 6 shapes) + XL generator | 1.5 | TOOL-12 | M2 | Files load in Plume and in Open Brush; deterministic bytes | Mac |
| QA-11 | Unity golden-mesh dumper (C#) + v1 goldens for PerfTest and the synthetic corpus | 3 | QA-10 | M2 | `.meshgold` + sidecars for both corpora from OB and TB checkouts; ≤ 20 MB | PC |
| QA-13 | Mesh-golden comparator + StrokeKit golden tests + tolerance table | 2 | QA-04, QA-11 | M2 | Every ported family compared; mismatches listed by brush and stroke | Mac, CI |
| QA-14 | Replay suite: first stroke, undo/redo, save/reload, two-hand grab | 2 | QA-12, QA-03 | M2 | Passes in `swift test` and as sim scenarios | Mac, Sim, CI |
| QA-15 | Palette Mac unit tests with synthetic hands (§2.8.1) | 2 | QA-04, ext: palette state machine | M2 | All tests in both chiralities; 1,000-seed property runs pass | Mac, CI |
| QA-16 | Palette lab overlay + drill mode + `palette-report` | 2 | QA-12, TOOL-12 | M2 | Overlay on device; report computes P-1…P-8 from a session log | Dev |
| QA-17 | Palette simulator replay tests (§2.8.2) | 1 | QA-14, QA-16 | M2 | `palette-replay` scenario green in CI | Sim, CI |
| QA-18 | **M2 on-device palette gate** (P-1…P-8, 3 testers, left-handed) | 1.5 | QA-15, QA-16 | M2 | All criteria met; results committed; blocks M2 exit | Dev |
| QA-19 | Fuzz expansion (MiniZip and TiltFormat mutators; iterations via env) | 1 | QA-04 | M2 | 200k-iteration nightly run without crash or over-allocation | Mac, CI |
| QA-21 | Device immersion-switching pass (§2.9 device rows) | 1 | QA-20 | M2 | Hitch ≤ 2 × nominal; no state loss; glow visible in MR; crown progressive OK | Dev |
| QA-22 | Content tests C-1…C-3, C-5…C-7 (brushes, UI sounds, icons, palettes) | 2 | QA-04, ext: content import | M2 | Tests green in `swift test` and in the sim loaders; exemptions listed | Mac, Sim, CI |
| QA-24 | Device scripts (DS-SMOKE, DS-PERF, DS-THERM, DS-MEM, DS-CONTENT) + results template | 1 | TOOL-13, TOOL-14 | M2 | Scripts dry-run on device once; template used for M2 results | Dev |
| QA-25 | PlumeCore perf tests + `perf-budgets.json` (strict on the reference M4) | 1 | QA-04, TOOL-16 | M2 | Baselines recorded; strict mode passes on the M4; nightly report produced | M4, CI |
| QA-26 | `Plume-Perf` XCTMetric suite on device (§4.8) | 2 | TOOL-13, TOOL-16 | M3 | S/M/L load, live stroke, save and memory with explicit budget assertions | Dev |
| QA-27 | XL sketch + memory governor and jetsam validation | 1 | QA-10, ext: governor | M3 | XL loads with no jetsam; governor levels trigger as specified; leak gate holds | Dev |
| QA-28 | Accessibility: ornament-parity test + Inspector audit + device pass | 1.5 | ext: ornament | M3 | §2.12 criteria met | Sim, Dev, CI |
| QA-29 | **M3 Alpha regression** + perf, thermal and memory gates on M2 and M5 hardware | 3 | QA-18, QA-21, QA-26, QA-27 | M3 | All §4.9 M3 cells green; results committed | Dev |
| QA-30 | Interop pass (OB desktop and Quest, TB 24 open Plume saves; Plume opens OB saves) | 1 | ext: save | M3 | No warnings or data loss in either direction | Dev, PC, Quest |
| QA-31 | Unity parity captures + parity review for P0 brushes | 2 | QA-07, QA-11 | M3 | `accepted.json` signed off by graphics and design | PC, M4 |
| QA-23 | Environment validation C-4: Mac goldens + sim `environments-all` + device VR pass | 1.5 | QA-22, ext: environment renderer | M4 | All environments load and render; device ≤ 1 s each | M4, Sim, Dev |
| QA-32 | **M4 Beta pass:** accessories, palette in accessory profiles, selection, stencils, environments, export, microphone | 3 | QA-23, QA-29 | M4 | All §3.2 M4 rows; §4.9 M4 cells green | Dev |
| QA-33 | **1.0 RC pass:** clean install and upgrade, 30-min soak on both generations, palette, immersion and content re-gate | 3 | QA-32 | M5 | All §4.9 M5 cells green | Dev |
| REL-01 | App Store Connect: app record, bundle IDs, API key (role), agreements | 0.5 | TOOL-03 | M3 | Key works for archive and upload from CI | ASC |
| REL-02 | Final name: trademark search (Class 9/42), App Store availability, set PRODUCT_NAME | 2 | — | M3 | Counsel sign-off recorded; name set in one place | Legal |
| REL-03 | Info.plist release audit (usage strings, capabilities, encryption key, UTType, GC keys) | 0.5 | REL-02 | M3 | Validation passes; VERIFY(REL-03) items resolved | M4 |
| REL-04 | `PrivacyInfo.xcprivacy`, nutrition-label answers, privacy policy page | 1 | — | M3 | Upload validation passes; label "Data Not Collected" confirmed by counsel | M4, ASC |
| REL-05 | MetricKit subscriber + diagnostics store + export | 1.5 | ext: Settings window | M3 | A forced crash in an internal build yields an exportable payload | Dev |
| REL-07 | Increased-memory-limit entitlement decision (upload validation) | 0.5 | REL-01 | M3 | Documented accept/reject; budgets unchanged | ASC |
| REL-08 | Age rating, export compliance, content-rights answers | 0.25 | REL-01 | M3 | Saved in ASC | ASC |
| REL-06 | TestFlight internal (first build, groups, What to Test) | 0.5 | TOOL-19, REL-01…REL-05, REL-08 | M3 | Internal testers install; DS-SMOKE passes on the TestFlight build | Dev |
| REL-09 | TestFlight external (Beta App Review, groups, feedback triage) | 1 | REL-06, QA-29 | M4 | Beta review approved; ≥ 30 external testers active | ASC |
| REL-10 | License and acknowledgements release check (NOTICE, THIRD_PARTY_ASSETS, in-app screen, audit, icon decision) | 0.5 | TOOL-22 | M4 | Audit clean on the archive; counsel decision on UI icons recorded | CI, Legal |
| REL-11 | App Store metadata (screenshots, preview, copy, keywords, URLs, accessibility labels) | 3 | REL-02 | M5 | §7.3 checklist complete; counsel review of copy | ASC |
| REL-12 | App Review package (notes, demo video, reviewer instructions) | 0.5 | REL-11 | M5 | Submitted with the RC build | ASC |
| REL-13 | Go/no-go, phased release, release branch and tag, post-launch monitoring | 1 | QA-33, REL-12 | M5 | §7.7 satisfied; monitoring rota for 14 days | All |

**Task count per milestone:**

| Milestone | TOOL | QA | REL | Total | Ideal days |
|---|---|---|---|---|---|
| M0 | 11 | 3 | 0 | **14** | 12.75 |
| M1 | 7 | 8 | 0 | **15** | 17 |
| M2 | 2 | 13 | 0 | **15** | 23 |
| M3 | 1 | 6 | 8 | **15** | 19.25 |
| M4 | 1 | 2 | 2 | **5** | 7 |
| M5 | 0 | 1 | 3 | **4** | 7.5 |
| Total | 22 | 33 | 13 | **68** | 86.5 |

---

## 9. Definition of Done

### 9.1 Task
- The code is merged to `main` through a PR that meets §6.7. All required checks are green. There are no new warnings, and lint and format are clean.
- Tests:
  - new behaviour is covered at the lowest possible level of the pyramid (§2.1);
  - goldens are added or updated through the §2.3.4 workflow;
  - coverage thresholds hold.
- The task's acceptance criteria (§8) are demonstrated. Evidence (CI link, results file or device note) is in the PR.
- Device-only behaviour is checked on device and noted (`needs-device-check`).
- VERIFY tags introduced or resolved are reflected in `make verify-report`, and the findings are recorded.
- Ported code carries headers and an `Upstream:` footer. Assets are listed and audited.
- Docs are updated if behaviour, commands or budgets changed (this spec, `CONTEXT.md`, or an ADR when a settled decision moves).

### 9.2 Epic (a group of tasks delivering one capability, e.g. "wrist palette" or "brush family X")
- Every task is Done.
- End-to-end coverage exists at each applicable level:
  - Mac tests;
  - a simulator scenario or replay;
  - a device script run once with recorded results.
- Signposts cover the epic's hot paths. Its budget lines in §4 are measured and within budget, or a tracked exception exists with an owner.
- No open bugs labelled `release-blocker` or `P0` against the epic.
- Accessibility parity: every user action has an ornament or SwiftUI path.
- Content used by the epic passes C-1…C-7 and the audit.

### 9.3 Milestone
- Every task tagged with the milestone is Done (§8), including those owned by other specs.
- The milestone device verification (§3.2) and the gate cells (§4.9) are green on the required hardware, and the results files are committed under `docs/qa/results/<milestone>/`.
- CI on `main` has been green for 3 consecutive days. Nightly has been green for the last 3 runs, or has tracked issues.
- No code VERIFY tags belong to this milestone's tasks.
- The build is tagged (`v<version>-b<build>`). From M3 on, it is distributed through TestFlight with "What to Test" notes.
- There is a one-page milestone report: what shipped, measured numbers against budgets, open risks, and changes to this spec.
- **M2 specifically:** the on-device palette gate (QA-18) and the immersion-switch pass (QA-21) passed.
- **M5 specifically:** §7.7 go/no-go is signed off.

---

## Appendix A. External fixtures (`Packages/PlumeCore/Fixtures/external.json`)
- **Source URL pattern:** `https://raw.githubusercontent.com/googlevr/tilt-brush/c5fb8671934fe4f164ce315c675367d46267b1b5/Support/Sketches/Promoted/<file>`.
- **Usage rule:** these are artists' work and are used **only** as test fixtures (legal). They are never bundled or shown in marketing.

| File | Strokes | Control points | SHA-256 | Tier | Sets |
|---|---|---|---|---|---|
| Blue_Tit.tilt | 471 | 9,403 | 06bfc882f8655d3a443bc1591167bb828c6ef1a3ef6d1fd61f5b1d345c644b3c | S | ci, device, all |
| TiltMech.tilt | 869 | 21,393 | 1625fbf79f2fec01eea521c5196d4c8596bc412f978b3ae2fb97246343b74603 | S | ci, device, all |
| Liz_Edwards_Portrait.tilt | 1,952 | 37,773 | 0bd7bc259219043917fc3316f92126a330c05d89e4125ed877de3b796f8802e8 | M | all |
| Stay_Strong_Americans.tilt | 2,377 | 64,398 | acdc4901cb77158f5c868b236532cbb5e608385b3f560ef7980fba9d05de1880 | M | all |
| Fox_Rabbit_and_Eyeball.tilt | 2,311 | 68,375 | a4ee9b045c8fd7a087bb9e77c604bf70330378ddeaec5ec60a3f8d3a3d69996c | M | all |
| Chaman.tilt | 3,364 | 112,537 | 744e076538ca42c9601a7c2fd87dd7f3e6e50ff65eb1ce71decab5d0bc0fc298 | M | device, all |
| Estella_Tse_Butterfly.tilt | 3,377 | 117,265 | d13077383b8eda70a1cff14b96748a0e7d77553a71b7b9fc80085efe2adb834a | M | all |
| 3Dominus_SpaceX.tilt | 4,881 | 123,215 | a458999debecd7f0f7ba591c3db1c7df770d771905a749d5fb80196c15951c98 | M | all |
| Liz_Edwards_Spaceship.tilt | 10,573 | 131,627 | 39ac7624b774068b1692cfdaece294c42276304bc2779cbb33890f71dd7b0692 | L | all |
| Liz_Edwards_Wonder_Woman.tilt | 10,206 | 147,354 | bd8d69b36745b4b39bdd9c802dd28d789341050208a24d8e9c257200b17398de | L | device, all |
| Van_Gogh_Wheatfield.tilt | 5,271 | 195,084 | 022897f4a276e603b47ed55da0cc2f2b068ec346ac10b4f954a86d2a5ce39cff | L | device, all |

## Appendix B. Sources (consulted 2026-10-09)
- XCUIAutomation (UI testing not available for visionOS-SDK apps): https://developer.apple.com/documentation/xcuiautomation
- Developing Metal apps that run in Simulator: https://developer.apple.com/documentation/metal/developing-metal-apps-that-run-in-simulator
- MetricKit (visionOS diagnostics only): https://developer.apple.com/documentation/metrickit
- `UIRequiredDeviceCapabilities`: https://developer.apple.com/documentation/bundleresources/information-property-list/uirequireddevicecapabilities ; https://developer.apple.com/support/required-device-capabilities/
- Increased memory limit entitlement: https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.kernel.increased-memory-limit ; forums https://developer.apple.com/forums/thread/750251 , https://developer.apple.com/forums/thread/801491 ; `os_proc_available_memory`: https://developer.apple.com/documentation/os/os_proc_available_memory
- Upcoming SDK requirements: https://developer.apple.com/news/upcoming-requirements/
- Required-reason APIs: https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api
- Device Hub (visionOS simulator interaction): https://developer.apple.com/documentation/xcode/interacting-with-your-visionos-app-in-device-hub
- GitHub runner images: https://github.com/actions/runner-images/blob/main/images/macos/macos-26-arm64-Readme.md ; https://github.com/actions/runner-images/blob/main/images/macos/macos-15-arm64-Readme.md ; runner limits: https://docs.github.com/en/actions/reference/runners/github-hosted-runners
- Xcode 26 Metal toolchain component: https://support.circleci.com/hc/en-us/articles/40865586354971 ; https://developer.apple.com/forums/thread/802155
- Xcode Cloud visionOS archive report: https://developer.apple.com/forums/thread/750973
- `xcodebuild -downloadPlatform` / `-importPlatform`: https://developer.apple.com/forums/thread/817687 , https://developer.apple.com/forums/thread/765478
- Simulator and CompositorServices limits, frame timing, accessories: research 05 §1.2, §1.8, §3 (with their Apple sources)
