# iPhone Duo foldable capture

Status, local probe findings, Phase 1 shipped display selectors, failure modes
and the phased hinge-aware capture plan for the foldable iPhone Duo simulator
(`com.apple.CoreSimulator.SimDeviceType.iPhone-Duo`, model `iPhone19,4`,
`capabilities.plist` `minRuntimeVersion` 27.1).

**Live iPhone Duo screenshot and recording measurements are unmeasured on this
machine**: only the iOS 27.0 runtime is installed and iPhone Duo requires
iOS 27.1. Every Duo pixel/MP4 row below is explicitly marked unmeasured; no
dimensions or artifacts were fabricated.

## Local probe output (2026-12-29)

Command: `bash -n cli/scripts/probe-foldable-capture.sh && cli/scripts/probe-foldable-capture.sh`

```
== foldable capture probe ==
xcode: Xcode 27.2 Build version 27B52
simctl-io: --display supported
simctl-io: --mask supported
simctl-io-screenshot-help: exit=148 first-line=Invalid device: screenshot
simctl-io-recordVideo-help: exit=148 first-line=Invalid device: recordVideo
runtimes:
  - iOS 27.0 (27.0 - 24A434) identifier=com.apple.CoreSimulator.SimRuntime.iOS-27-0 available=true
duo-device-type:
  - iPhone Duo identifier=com.apple.CoreSimulator.SimDeviceType.iPhone-Duo minRuntime=27.1.0 model=iPhone19,4
duo-runtime:
  - none compatible with iPhone Duo installed
duo-devices:
  - none
SKIP: no compatible foldable/iPhone Duo simulator runtime installed; detected runtimes: iOS 27.0 (27.0 - 24A434) identifier=com.apple.CoreSimulator.SimRuntime.iOS-27-0 available=true; Duo device type: iPhone Duo identifier=com.apple.CoreSimulator.SimDeviceType.iPhone-Duo minRuntime=27.1.0 model=iPhone19,4
```

Exit code: `0`. Nothing was created, booted or erased. `simctl io screenshot
--help` and `simctl io recordVideo --help` are not valid simctl invocations
(simctl parses `screenshot` as the device), so the script records their exit
code and first line instead of failing; the per-operation flags come from
`simctl io --help`, which documents `--display=<selector>` and `--mask=<policy>`
for both `screenshot` and `recordVideo`.

## Device profile: the two integrated displays

Source: `/Library/Developer/CoreSimulator/Profiles/DeviceTypes/iPhone Duo.simdevicetype/Contents/Resources/capabilities.plist`
(read with `plutil -p` on 2026-12-27).

| screenID | displayType | deviceName | displayName | width | height | scale | nativeOrientation | nativeRotation | cornerRadius (UL/UR/LL/LR) | surfaceType |
|---:|---|---|---|---:|---:|---:|---:|---:|---|---:|
| 1 | integrated | `primary` | LCD | 1398 | 2034 | 3 | 0 | 0 | 8 / 59 / 8 / 59 | 1 |
| 3 | integrated | `primary-1` | LCD-1 | 2007 | 2853 | 3 | 270 | 270 | 55 / 55 / 55 / 55 | 2 |

Notes:

- Screen 1 (`primary`, LCD, 1398x2034@3x) has two 8pt corners on one side and
  two 59pt corners on the other: the square/low-radius side is the hinge edge.
- Screen 3 (`primary-1`, LCD-1, 2007x2853@3x) has a uniform 55pt radius and
  `nativeOrientation` / `nativeRotation` 270; its portrait capture is expected
  to come out rotated (2853x2007) unless simctl normalizes it. That is an open
  question the probe answers once iOS 27.1 is installed.
- Both integrated screens ship with `powerState` = 1. The plist also declares
  three non-integrated displays (`screenID` 2 `external-0` TVOut, `screenID` 4
  `wireless0` Wireless, `screenID` 5 `resizable` Resizable scene), all with
  `powerState` = 0. CosmoKit selects **integrated** displays only.
- Which screen is the cover and which is the inner panel is not labelled by the
  plist; sizes suggest the 1398x2034 panel is the cover and 2007x2853 the inner
  panel, but CosmoKit names displays by simctl `deviceName` (`primary`,
  `primary-1`) so no wrong cover/inner label is printed.

## Phase 1 shipped behavior (CLI + MCP)

Shipped on 2026-12-29 by the display-capture lane:

- `cosmokit capture [name|udid] [--display <internal|external|id|name|all>]`
  and `cosmokit record [name|udid] [--display <internal|external|id|name>]`.
  `--display internal|external` (case-insensitive) is passed through to
  `simctl io <udid> screenshot|recordVideo` as `--display=internal|external`.
  Screen ID, display device name, and `all` (capture only) remain accepted for
  explicit selection.
- Without `--display`, a device with 2+ integrated displays (`capture`) writes
  one PNG per integrated display, suffixed with the simctl display device name
  (`-primary.png`, `-primary-1.png`); `record` captures the first integrated
  display so one command still yields one movie. Single-display simulators keep
  the previous file names and flags unchanged.
- `CapturePayload` gains optional `display` and `displays` (name, screenID,
  path per display); `RecordPayload` gains optional `display`. Omitted values
  stay absent from the JSON so existing output is unchanged.
- MCP `capture_screenshot` and `record_video` accept an optional `display`
  argument with `enum: ["internal", "external"]`; invalid values are rejected
  before invoking the CLI. The schema stays within the 20,096-byte `tools/list`
  budget.
- `StreamServer` fallback screenshot passes the first integrated display's
  screen ID when the device has 2+ integrated displays.

## Probe script and matrix

Script: `cli/scripts/probe-foldable-capture.sh` (`set -euo pipefail`)
Usage: `bash cli/scripts/probe-foldable-capture.sh [--device <udid|name>]`

- Always prints: Xcode version, whether `simctl io --help` mentions
  `--display` / `--mask`, the `screenshot --help` and `recordVideo --help`
  results, installed runtimes (`simctl list runtimes --json`), foldable/Duo
  device types (`simctl list devicetypes --json`), compatible Duo runtimes, and
  existing Duo devices (`simctl list devices --json`).
- When no available runtime supports a Duo/foldable device type, it prints a
  single `SKIP:` line listing detected runtimes and Duo status and exits 0
  without creating or booting any simulator.
- When a compatible runtime is installed (or `--device <udid|name>` is given),
  it uses an existing Duo device, or creates a temporary `CosmoKit Duo Probe`
  device on the compatible runtime, boots it if needed, and runs
  `cosmokit --json capture` and `cosmokit --json record --duration 2` across
  default (no `--display`), `--display internal`, and `--display external`.
  PNG dimensions are measured with `sips`; MP4 size with `stat` and metadata
  with `ffprobe` when available (fallback `mdls`). It shuts down any simulator
  it booted, deletes any simulator it created, and removes the temporary
  artifact directory on exit (`KEEP_ARTIFACTS=1` keeps artifacts).
- `COSMOKIT_BIN=/path/to/cosmokit` selects a binary; otherwise it uses
  `cli/.build/debug|release/cosmokit` or `swift run --package-path cli cosmokit`.

Probe matrix — every Duo row below is **unmeasured** until iOS 27.1 is
installed and the script is run again:

| Case | Exit | First stderr line | Measured artifact | Status |
|---|---|---|---|---|
| `capture-default` | — | — | pixels: — | unmeasured: iOS 27.1 runtime missing |
| `capture-internal` | — | — | pixels: — | unmeasured: iOS 27.1 runtime missing |
| `capture-external` | — | — | pixels: — | unmeasured: iOS 27.1 runtime missing |
| `record-default` | — | — | size/metadata: — | unmeasured: iOS 27.1 runtime missing |
| `record-internal` | — | — | size/metadata: — | unmeasured: iOS 27.1 runtime missing |
| `record-external` | — | — | size/metadata: — | unmeasured: iOS 27.1 runtime missing |

To fill the matrix: install the iOS 27.1 simulator runtime, run
`bash cli/scripts/probe-foldable-capture.sh` (or pass `--device <udid|name>`
for a specific Duo) and paste each `case=` line into the table. Also record the
`simctl io <udid> enumerate` output for folded and unfolded postures, since
`dominate`/`powerState` and the `--display internal|external` aliases may change
with posture.

## Foldable capture failure modes

1. **Dual inner/cover framebuffers.** The Duo exposes two integrated displays
   (`screenID` 1 and 3). A flat `simctl io screenshot` / `recordVideo` without
   `--display` can be ambiguous; `simctl io --help` says screenshot,
   recordVideo and `screenConfig` require `--display` when no single default
   display is determined. Capturing only one panel silently drops the other.
2. **Fold/unfold posture transitions mid-recording.** Moving between folded and
   unfolded can power one panel off and change which display is active or
   `dominate`. A recording started on one display may freeze, stop, or switch
   framebuffer at the fold; touch coordinates and window focus follow the active
   panel.
3. **Aspect-ratio and resolution changes.** The two panels differ
   (1398x2034 vs 2007x2853 at 3x, and `nativeRotation` 270 on `primary-1`).
   Unfolded content can span both panels with a different logical size than
   either panel alone; capture output may be rotated relative to the UI tree,
   and `screenConfig geometry` can resize the resizable display.
4. **Crease and hinge bezel masking.** Screen 1 has asymmetric corners
   (8/59pt) marking the hinge side, and `--mask` policies (`ignored`, `black`,
   `alpha`; `alpha` is documented as black for recordVideo) change whether the
   hinge cutout is transparent, black, or filled by the raw framebuffer.
   Overlays, screenshots and videos can disagree about the visible area.
5. **StreamServer / Driver coordinate scaling across displays.** The live
   stream scales a screenshot by a factor and maps page coordinates back to
   simulator points (`StreamServer.swift` around lines 427-447 and 507-518),
   assuming one framebuffer size for the whole session. On the Duo, the active
   panel's dimensions/rotation and per-display scale differ, so click/drag
   targets computed from the wrong panel land offset, especially after
   folding or rotating (`primary-1` nativeRotation 270). The `Driver` likewise
   reports trees in the active panel's point space, not a stitched canvas.

## Phased hinge-aware capture plan

### Phase 1 — Display-targeted CLI and MCP (shipped)

`--display internal|external` plus explicit id/name/all selectors on
`cosmokit capture`/`record`; per-display PNG files and JSON `displays` on
multi-display capture; optional `display` on `CapturePayload`, `RecordPayload`
and MCP `capture_screenshot`/`record_video`; StreamServer fallback passes the
first integrated display ID. This unblocks capture on the Duo without changing
single-display behavior.

### Phase 2 — CLI capture metadata and posture awareness

- Read `simctl io <udid> enumerate` (JSON or text) before capture/record to
  discover displays, `powerState`, active/dominate flags and geometry, and
  record the chosen `screenID`, `deviceName`, width/height/scale,
  `nativeRotation` and mask policy in `CapturePayload` / `RecordPayload`
  (`displayInfo` or similar additive fields, omitted on single-display
  devices).
- Resolve `--display internal|external` against the enumerated active panel
  when simctl's alias is ambiguous under posture changes, and emit a clear
  error when the requested panel is powered off (instead of capturing a blank
  or failing with simctl's raw message).
- Add an optional `--posture`-style probe/helper (or documented
  `simctl` posture command once Apple exposes one) and metadata fields
  (`posture`, `hingeMask`, `orientation`) to capture output for downstream
  tools.
- Keep the capture manifest (per-display file paths and pixel sizes) stable so
  the macOS app and MCP callers can consume it.

### Phase 3 — StreamServer display and resize handling

- Thread a display selector through `StreamServer` so the web stream and its
  fallback screenshot target the same panel, and expose the active display
  and its geometry on the stream metadata endpoint.
- On incoming frames, track per-display dimensions/rotation; when the panel or
  geometry changes (fold/unfold, `screenConfig geometry`, rotation), update the
  canvas size and recompute the coordinate transform instead of reusing a
  cached scale.
- Fix the touch mapping (`StreamServer.swift` around 427-447 and 507-518) to
  use the active display's `nativeRotation`, scale and point size: map page
  pixels → display pixels → simulator points for that panel, and reject or
  clamp touches outside the visible mask.
- Treat hinge/crease masking consistently between stream frames and
  screenshots (`--mask=black` for flattened views, raw/alpha for assets) and
  document which policy the stream uses.
- Add a display selection/resize control in the stream control UI when 2+
  integrated displays are detected; optionally show both panels in the folded
  view.

### Phase 4 — CosmoKit macOS app hinge-aware framing and export

The macOS app lives in the nested repo `CosmoKit/` (role `macos`), gitignored
here and not modified by this job. It has the same missing-display flaw; fix
it in a separate job using this document:

| Call site | Need |
|---|---|
| `CosmoKit/Core/Simulator/SimulatorAppsService.swift:976` | pass an explicit `--display` to `simctl io` and capture per-display files instead of one flat screenshot |
| `CosmoKit/Core/Simulator/SimulatorAppsService.swift:1055` | same for recording: explicit `--display` and per-display output files |
| `CosmoKit/Core/Simulator/SimctlRunner.swift:322` | thread the display selector through the simctl invocation (and surface simctl's "requires --display" error clearly) |
| `CosmoKit/Core/TouchOverlay/TouchOverlayDeviceScreenCalibrationService.swift:138` | calibrate the touch overlay per display and map touch coordinates to the active panel |
| `CosmoKit/Core/Simulator/DeviceFrameProvider.swift` | add an iPhone Duo device frame covering both panels and the hinge (no Duo frame exists today) |

Framing and export work:

- Render folded and unfolded layouts from per-display screenshots: place
  `primary` and `primary-1` side by side with the hinge/crease gap, honoring
  asymmetric hinge corners and `nativeRotation` 270.
- Offer export modes: single active panel, both panels with hinge mask, and a
  flat stitched canvas for side-by-side marketing shots; carry posture and
  display metadata into exported file names and manifests.
- Handle mid-recording posture changes by exporting segments or a composed
  canvas per posture, and keep videos from claiming a single fixed size when the
  active panel changed.

### Phase 5 — iOS 27.1 verification checklist

Once the iOS 27.1 simulator runtime is installed:

1. Run `bash -n cli/scripts/probe-foldable-capture.sh && cli/scripts/probe-foldable-capture.sh`
   and confirm it no longer prints `SKIP:`; verify it prints a `device:` line
   and six `case=` result blocks (capture/record × default/internal/external).
2. Boot an iPhone Duo and run `xcrun simctl io <udid> enumerate`; confirm the
   active display, `powerState`, `screenID`s and `--display internal|external`
   aliases, then repeat folded and unfolded.
3. Run the probe matrix above and paste the real exit codes, first stderr
   lines, PNG pixel sizes and MP4 size/metadata into the table; replace every
   `unmeasured` row.
4. Check whether default capture without `--display` works or fails asking for
   `--display`, and whether `primary-1` output is rotated (compare PNG pixels to
   `nativeRotation` 270).
5. Run `cli/scripts/probe-foldable-capture.sh --device <udid>` against a
   specific device and confirm it leaves pre-existing simulators in their prior
   boot state and removes only its temporary artifacts (and any simulator it
   created).
6. Re-run `swift test --package-path cli`, `swift build --package-path cli`,
   `npm run lint`, `npm run build`, and record any behavior changes that require
   updating Phase 1 defaults or Phase 2/3 work.
