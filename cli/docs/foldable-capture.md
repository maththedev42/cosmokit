# iPhone Duo foldable capture

Findings and probe plan for the foldable iPhone Duo simulator
(`com.apple.CoreSimulator.SimDeviceType.iPhone-Duo`, model `iPhone19,4`,
`profile.plist` `minRuntimeVersion` 27.1). CosmoKit controls iOS Simulator capture through
`xcrun simctl io <udid> screenshot|recordVideo <path>`; the Duo declares two
integrated displays, so capture must pass `--display` once the default is
ambiguous. `simctl io` help states that if a single default display cannot be
determined, `screenshot`, `recordVideo` and `screenConfig` require `--display`.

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
  `nativeOrientation` / `nativeRotation` 270; its portrait capture is therefore
  expected to come out rotated (2853x2007) unless simctl normalizes it. That is
  an open question the probe answers; it is not yet measured.
- Both integrated screens ship with `powerState` = 1. The plist also declares
  three non-integrated displays (`screenID` 2 `external-0` TVOut, `screenID` 4
  `wireless0` Wireless, `screenID` 5 `resizable` Resizable scene), all with
  `powerState` = 0. CosmoKit selects **integrated** displays only.
- Which screen is the cover and which is the inner panel is not labelled by the
  plist; sizes suggest the 1398x2034 panel is the cover and 2007x2853 the inner
  panel, but CosmoKit names displays by simctl `deviceName` (`primary`,
  `primary-1`) so no wrong cover/inner label is printed.

## Probe script and matrix

Script: `cli/scripts/probe-foldable-capture.sh`
Usage: `bash cli/scripts/probe-foldable-capture.sh [udid]`

- With no argument, or when `xcrun simctl list devices --json` shows no booted
  device whose `deviceTypeIdentifier` ends in `iPhone-Duo`, the script prints
  `SKIP: iPhone Duo needs a booted simulator on the iOS 27.1 runtime` and
  exits 0.
- The script never creates, boots or downloads a simulator or runtime.
- On a booted Duo it runs `simctl io <udid> enumerate`, then screenshots and
  3-second `recordVideo` recordings across displays `none` (no `--display`),
  `1` and `3`; screenshots cover `--mask=ignored|black|alpha`. It prints one
  line per case (`case=`, exit code, first stderr line, image pixel size from
  `sips -g pixelWidth -g pixelHeight`, artifact path) and writes artifacts to a
  `mktemp -d` directory whose path it prints.

Status on this machine (2026-12-27): only the iOS 27.0 runtime is installed
(`xcrun simctl list runtimes`: `iOS 27.0 (27.0 - 24A434)`), so no Duo can be
booted and running the script printed:

```
SKIP: iPhone Duo needs a booted simulator on the iOS 27.1 runtime
```

Probe matrix (all cells filled from a real run, or marked `not run`; nothing
below was measured):

| Case | Exit | First stderr line | Pixel size | Status |
|---|---|---|---|---|
| `enumerate` | — | — | n/a | not run: iOS 27.1 runtime missing |
| `screenshot-no-display-mask-ignored` | — | — | — | not run: iOS 27.1 runtime missing |
| `screenshot-no-display-mask-black` | — | — | — | not run: iOS 27.1 runtime missing |
| `screenshot-no-display-mask-alpha` | — | — | — | not run: iOS 27.1 runtime missing |
| `screenshot-display-1-mask-ignored` | — | — | — | not run: iOS 27.1 runtime missing |
| `screenshot-display-1-mask-black` | — | — | — | not run: iOS 27.1 runtime missing |
| `screenshot-display-1-mask-alpha` | — | — | — | not run: iOS 27.1 runtime missing |
| `screenshot-display-3-mask-ignored` | — | — | — | not run: iOS 27.1 runtime missing |
| `screenshot-display-3-mask-black` | — | — | — | not run: iOS 27.1 runtime missing |
| `screenshot-display-3-mask-alpha` | — | — | — | not run: iOS 27.1 runtime missing |
| `record-no-display` | — | — | — | not run: iOS 27.1 runtime missing |
| `record-display-1` | — | — | — | not run: iOS 27.1 runtime missing |
| `record-display-3` | — | — | — | not run: iOS 27.1 runtime missing |

To fill the matrix: install the iOS 27.1 simulator runtime, boot an iPhone Duo,
run `bash cli/scripts/probe-foldable-capture.sh <udid>` and copy each
`case=` line into the table. Video pixel size may report `n/a` because `sips`
does not read QuickTime movies.

## CLI default rule

Derived from the device profile above and `simctl io` help, not from a Duo run
yet:

- `capture`: when `--display` is omitted, capture **every integrated display**
  and write one PNG per display (suffixed by display name) when the device has
  more than one; a single-display device still writes exactly one PNG with the
  old file name, unchanged.
- `record`: when `--display` is omitted, record the **first integrated display**
  (single file), so one command still yields one movie; `--display` accepts a
  simctl display selector (screenID, deviceName, displayName, display or port
  UUID).
- `--display` is passed through as `--display=<selector>` to
  `simctl io <udid> screenshot|recordVideo`.
- CLI call sites that must carry the display choice: `cli/Sources/CosmoKitCLI/CLI.swift`
  (`capture` around line 272, `record` around 279), `StreamServer.swift` (fallback
  screenshot around 190), `MCPServer.swift` (capture tool around lines 38, 40,
  648, 649).

This rule may need adjustment once the probe runs (for example, if the folded
posture powers one display off and only one display is capturable).

## macOS app follow-up

The macOS app lives in the nested repo `CosmoKit/` (role `macos`), which is
gitignored here and not modified by this job. It has the same missing-display
flaw; fix it in a separate job using this document:

| Call site | Need |
|---|---|
| `CosmoKit/Core/Simulator/SimulatorAppsService.swift:976` | pass an explicit `--display` to `simctl io` and write per-display capture files instead of one flat screenshot |
| `CosmoKit/Core/Simulator/SimulatorAppsService.swift:1055` | same for recording: explicit `--display` and per-display output files |
| `CosmoKit/Core/Simulator/SimctlRunner.swift:322` | thread the display selector through the simctl invocation (and surface simctl's "requires --display" error clearly) |
| `CosmoKit/Core/TouchOverlay/TouchOverlayDeviceScreenCalibrationService.swift:138` | calibrate the touch overlay per display and map touch coordinates to the active panel |
| `CosmoKit/Core/Simulator/DeviceFrameProvider.swift` | add an iPhone Duo device frame covering both panels and the hinge (no Duo frame exists today) |

## Open questions the probe answers

1. Which display does `simctl io <udid> screenshot` pick when `--display` is
   omitted on the Duo (or does it fail asking for `--display`)? Same for
   `recordVideo`.
2. Does the posture (folded/unfolded) change each display's `powerState` as
   reported by `simctl io <udid> enumerate`, and does a powered-off panel
   disappear or fail to capture?
3. Is the `recordVideo` output of `screenID` 3 rotated (2853x2007 vs
   2007x2853) because of its `nativeOrientation` 270, and does `--mask` change
   the pixel dimensions of either display?
