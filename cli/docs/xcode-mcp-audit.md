# Xcode MCP Coverage Audit & CosmoKit Differentiation Matrix

**Scope:** Evaluates Apple's official Xcode Model Context Protocol bridge (`xcrun mcpbridge`, Xcode 26.3–27) against `cosmokit` CLI/MCP (`cli/Sources/CosmoKitCLI/MCPServer.swift`, `AppControl.swift`, `ChatClient.swift`, `StreamServer.swift`) and the CosmoKit macOS app, and defines the permission-gated narrow mobile-QA MCP surface (`cosmokit mcp --profile qa`).

**Local verification baseline:** `Xcode 27.2` (`Build 27B52`), `macOS 27.0.1` (`Build 26A434`), `/Applications/Xcode.app/Contents/Developer/usr/bin/mcpbridge`.

---

## 1. Executive Summary

Apple's `xcrun mcpbridge` gives external coding agents (Claude Code, Codex, Cursor) native access to Xcode workspaces—file operations, scheme/destination switching, builds, XCTest runs, compiler diagnostics, SwiftUI `#Preview` snapshots, documentation search, and Xcode 27 debugger control.

`xcrun mcpbridge` is **project- and build-centric**, not **mobile-QA-centric**:
- It requires an open `Xcode.app` workspace window (`tabIdentifier`), an explicit Intelligence MCP toggle, and an interactive trust prompt.
- It can render a static SwiftUI preview (`RenderPreview`), build a scheme (`BuildProject`), and run XCTest suites (`RunAllTests` / `RunSomeTests`), **but it cannot drive a live booted simulator for QA**: it has no simulator screenshot/video capture, no live browser review stream with crosshair feedback, no reproducible device presets, no status bar/appearance/permission/biometric/APNs/deep-link/GPS/UserDefaults/keychain quick toggles, and no MITM proxy network throttling or offline simulation.

Pairing **`xcrun mcpbridge`** (code, build, test, diagnostics, debugger) with **`cosmokit mcp --profile qa`** (narrow, permission-gated mobile QA) gives agents end-to-end build-to-QA coverage without duplicating IDE tools or bloating agent context (~19.8 KB full surface reduced to `< 6.5 KB` under `--profile qa`).

---

## 2. Official Xcode MCP (`xcrun mcpbridge`) Inventory (Xcode 26.3–27)

Apple distributes `xcrun mcpbridge` inside Xcode (`xcode-select` active toolchain) as a newline-delimited JSON-RPC 2.0 stdio bridge to Xcode's internal MCP service (alongside macOS 27 local MCP companions such as `lldb-mcp` and Safari's built-in MCP server).

### 2.1 Tool Groups

| Group | Version | Tools | Capabilities |
| --- | --- | --- | --- |
| **File & Project Navigator Ops** | Xcode 26.3+ | `XcodeRead`, `XcodeWrite`, `XcodeUpdate`, `XcodeLS`, `XcodeGlob`, `XcodeGrep`, `XcodeMakeDir`, `XcodeRM`, `XcodeMV` | Reads/writes/patches files through Xcode's project structure (auto-registering new files in groups/targets), searches contents and globs, and creates/moves/removes project items. |
| **Build, Scheme & Test** | Xcode 26.3+ / 27+ | `BuildProject`, `GetBuildLog`, `GetTestList`, `RunAllTests`, `RunSomeTests`, `XcodeSwitchScheme` *(27+)*, `XcodeListSchemes` *(27+)*, `XcodeListRunDestinations` *(27+)*, `XcodeSwitchRunDestination` *(27+)* | Builds the active scheme, retrieves filtered compiler logs, enumerates/runs full or targeted XCTest suites, and switches schemes and run destinations. |
| **Workspace & Diagnostics** | Xcode 26.3+ | `XcodeListWindows`, `XcodeListNavigatorIssues`, `XcodeRefreshCodeIssuesInFile` | Lists open Xcode windows and `tabIdentifier`s, reads Issue Navigator warnings/errors, and refreshes live compiler diagnostics for a file. |
| **Previews, REPL & Docs** | Xcode 26.3+ | `RenderPreview`, `ExecuteSnippet`, `DocumentationSearch` | Renders static SwiftUI `#Preview` snapshots, builds/runs inline Swift snippets, and performs semantic searches across Apple Developer Documentation and WWDC transcripts. |
| **Debugger & Execution State** | Xcode 27+ / macOS 27 | `RunProject`, `StopProject`, `InvokeDebuggerCommand`, `GetConsoleOutput` (+ standalone `lldb-mcp`) | Launches/stops active scheme targets, attaches LLDB to inspect state or run debugger commands, and reads debugger console output. |

### 2.2 Runtime Constraints & Friction Points

Verified directly against Apple documentation and `xcrun mcpbridge` on `Xcode 27.2`:

1. **Requires running `Xcode.app` & open workspace `tabIdentifier`:** Almost all workspace tools require a `tabIdentifier` returned by `XcodeListWindows`. Invoking `xcrun mcpbridge` without an open project fails with `"Xcode tools require an open workspace"`.
2. **Requires Intelligence MCP setting:** External agents are blocked until the user sets **Xcode > Settings > Intelligence > Model Context Protocol > Allow External Agents to Use Xcode Tools** to *While Xcode is Open* or *Always* (or runs `sudo xcrun mcp-server enable` for headless service mode). When disabled, `xcrun mcpbridge` returns:
   `Xcode MCP access is disabled; turn it on in Xcode Settings > Intelligence > Model Context Protocol, or run sudo xcrun mcp-server enable, then retry.`
3. **Interactive trust prompt:** Xcode displays an authorization/trust alert when an external agent connects to `Xcode.app`, blocking unattended/CI flows unless pre-authorized.
4. **IDE instance binding:** Multi-Xcode environments require `MCP_XCODE_PID` (and optionally `MCP_XCODE_SESSION_ID`) to avoid connecting to the wrong Xcode instance.
5. **Static preview scope:** `RenderPreview` snapshots isolated SwiftUI `#Preview` blocks in Xcode's canvas; it cannot capture running apps with real navigation stacks, UIKit/system permission sheets, push notification banners, or throttled network responses.

---

## 3. CosmoKit Architecture & Loopback Surface

### 3.1 `cosmokit mcp` Tool Surface (`cli/Sources/CosmoKitCLI/MCPServer.swift`)

`cosmokit mcp` currently registers **56 tools** over newline-delimited JSON-RPC 2.0 on stdin/stdout (53 when `COSMOKIT_CHAT=off`), plus **2 narrow QA consolidation tools** (`device_preset` and `quick_state`):

- **Discovery (2):** `list_simulators`, `list_runtimes`
- **Lifecycle (3):** `boot_simulator`, `shutdown_simulator`, `erase_simulator`
- **Apps (6):** `list_apps`, `install_app`, `uninstall_app`, `launch_app`, `terminate_app`, `app_container`
- **Capture & Recording (2):** `capture_screenshot`, `record_video`
- **State & Security (8):** `set_appearance`, `set_status_bar`, `clear_status_bar`, `set_permission`, `set_biometric_enrollment`, `match_biometric`, `install_certificate`, `reset_keychain`
- **Content & Input (5):** `open_url`, `send_push`, `add_media`, `get_pasteboard`, `set_pasteboard`
- **Location (4):** `set_location`, `list_location_scenarios`, `run_location_scenario`, `clear_location`
- **Defaults, Logs, Proxy & Network (6):** `read_defaults`, `write_default`, `delete_default`, `get_logs`, `proxy_status`, `network_conditions`
- **XCUITest UI Driver, Stream, Feedback & Doctor (17):** `agent_start`, `agent_stop`, `agent_status`, `ui_tree`, `ui_tap`, `ui_press`, `ui_swipe`, `ui_type`, `ui_button`, `ui_alert`, `ui_screenshot`, `ui_find`, `ui_wait`, `ui_do`, `agent_stream`, `feedback`, `doctor`
- **Agent Chat Window (3, omitted when `COSMOKIT_CHAT=off`):** `chat_read`, `chat_reply`, `chat_status`
- **Mobile-QA Narrow Surface (2):** `device_preset`, `quick_state`

### 3.2 CosmoKit.app Loopback Routes (`AppControl.swift` & `ChatClient.swift`)

When the CosmoKit macOS app (`>= 4.8.0`) is running, `AppControl` discovers `agent-control.json` in `~/Library/Containers/<bundleID>/Data/Library/Application Support/CosmoKit/agent-control.json` (or `~/Library/Application Support/CosmoKit/agent-control.json`), verifies PID liveness via `kill(pid, 0)`, and authenticates `http://127.0.0.1:<port>` requests with `Authorization: Bearer <token>`:

| Route | Method | Caller | Purpose |
| --- | --- | --- | --- |
| `/v1/status` | `GET` | `AppControl.status()` | Reads CosmoKit MITM proxy running state, port, active throttle preset/custom parameters, and offline flag. |
| `/v1/throttle` | `POST` | `AppControl.throttle(preset:custom:)` | Applies a throttle preset (`edge`, `threeG`, `lte`, `veryBad`, `off`, `offline`) or custom `latencyMs`, `downloadKbps`, `uploadKbps`, `failureRatePercent` (returns HTTP 409 `proxyNotRunning` if proxy is off). |
| `/v1/offline` | `POST` | `AppControl.offline(on:)` | Toggles proxy offline mode (`{"on": true\|false}`). |
| `/v1/chat/agents` | `POST` | `ChatClient.registerIfNeeded()` | Registers a chat thread for `clientName` and `workingDir`. |
| `/v1/chat/agents/<threadId>/heartbeat` | `POST` | `ChatClient.heartbeat()` | Keeps the agent thread marked online in CosmoKit's Agent window. |
| `/v1/chat/threads` | `GET` | `ChatClient.status()` | Lists active chat threads and unread counts (`chat_status`). |
| `/v1/chat/threads/<threadId>/messages` | `GET` / `POST` | `ChatClient.read(wait:)` / `reply(_:)` | Long-polls unread human messages (`?unread=1&wait=...`) and posts agent replies (`chat_read`, `chat_reply`). |
| `/v1/chat/threads/<threadId>/feedback-mirror` | `POST` | `ChatClient.mirror(_:)` | Mirrors `feedback` pins into the Agent window chat thread. |

Additionally, `StreamServer.swift` binds an isolated loopback HTTP server on `http://127.0.0.1:<port>/s/<token>/` (random 12-hex-char session token) serving live MJPEG frames, crosshair element inspection, feedback pins, and `/act` UI actions (`tap`, `swipe`, `type`, `button`).

---

## 4. Differentiation Matrix Across Mobile QA Workflows

Each capability is classified relative to `xcrun mcpbridge`:
- **Overlap:** Xcode MCP already covers an equivalent capability directly.
- **Complementary:** Both tools serve different halves of the workflow (e.g., Xcode builds/runs unit tests; CosmoKit drives live simulator UI and QA state).
- **CosmoKit-Only Differentiation:** Unavailable in `xcrun mcpbridge` (and in `simctl` alone for app/driver/stream/proxy features).

### 4.1 Target Mobile QA Workflows

| QA Workflow | CosmoKit CLI / MCP Capability | CosmoKit macOS App Capability | Equivalent in `xcrun mcpbridge` | Classification | Why It Matters |
| --- | --- | --- | --- | --- | --- |
| **1. Live App Captures** | `capture_screenshot` (`simctl io screenshot` PNG), `ui_screenshot` (driver PNG + inline base64 `image` MCP block), `ui_tree` (`act`/`nav`/`debug` compact hierarchy with `screen` hash, ~92.7% smaller than raw JSON) | Clean captures (`⌃⌥⌘S`), **Pro:** watermark-free screenshots, **device frames & bezels**, custom frame colors, **App Store screenshot sizing** (iPhone/iPad/Mac) | `RenderPreview` (static SwiftUI `#Preview` snapshot only) | **CosmoKit-Only Differentiation** (with `RenderPreview` **Complementary** for isolated SwiftUI views) | `RenderPreview` cannot capture a live multi-screen app, UIKit/WebKit/Metal content, system alerts, or bezel-framed App Store assets; `ui_tree` lets agents inspect layout cheaply before taking a PNG. |
| **2. Timed Video Recordings & Live Browser Feedback Stream** | `record_video` (fixed `--duration` MP4 via `simctl io recordVideo`), `agent_stream` (loopback MJPEG `/s/<token>/` with Control mode click/drag/type/buttons + Feedback mode crosshair pins), `feedback` (`next`/`list`/`ack`/`clear`/`prompt`), `chat_read`/`chat_reply`/`chat_status` | Video recording (**Pro:** watermark-free, **audio recording**, **touch indicators**, custom aspect ratios) + Agent chat window | None | **CosmoKit-Only Differentiation** | Agents cannot send Ctrl-C over MCP, so `record_video` enforces deterministic `--duration` recordings; `agent_stream` + `feedback` turns visual QA into a human-in-the-loop review loop with resolved element refs and coordinates. |
| **3. Reproducible Device Presets** | `device_preset` (`cosmokit preset`: applies repeatable device + QA environment presets—appearance, status bar, permissions, locale/location) | **Dev Presets**, unlimited app profiles (Pro), saved push/deep-link/location presets, menu bar quick boot/re-send | `XcodeListRunDestinations`, `XcodeSwitchRunDestination` *(Xcode 27+)* (build destination only) | **CosmoKit-Only Differentiation** (run-destination selection is **Complementary**) | Switching a build destination in Xcode only picks a target device; CosmoKit presets reproduce the entire QA device state deterministically before screenshots or smoke tests. |
| **4. Quick State Toggles: Appearance & Status Bar** | `quick_state` + `set_appearance` (`light`/`dark`), `set_status_bar` (`9:41` time, battery level/state, Wi-Fi/cellular bars/mode, data network, operator), `clear_status_bar` | Simulator tools panel (appearance, status bar overrides) | None | **CosmoKit-Only Differentiation** | Essential for clean marketing/QA captures and dark-mode regression checks without rebuilding or opening Simulator menus. |
| **4. Quick State Toggles: Privacy Permissions & Biometrics** | `quick_state` + `set_permission` (`grant`/`revoke`/`reset` for `all`, `calendar`, `contacts`, `location`, `photos`, `microphone`, `motion`, `reminders`, `siri`, etc.), `set_biometric_enrollment`, `match_biometric` (`match`/`nomatch`) | Simulator tools panel (permissions, Face ID / Touch ID enrollment & match) | None | **CosmoKit-Only Differentiation** | Lets QA agents test onboarding permission denials, Face ID fallback paths, and reset privacy prompts programmatically. |
| **4. Quick State Toggles: APNs Push, Deep Links & GPS** | `quick_state` + `send_push` (validated `aps` JSON <= 4096 B), `open_url`, `set_location`, `list_location_scenarios`, `run_location_scenario`, `clear_location`, `add_media`, `get_pasteboard`/`set_pasteboard` | Saved push payloads (real APNs to devices + simulator), deep links, GPS route replay, media/pasteboard | None | **CosmoKit-Only Differentiation** | Tests universal links, notification handling, and moving GPS routes inside a live app without Xcode schemes or manual Simulator UI. |
| **4. Quick State Toggles: App Defaults, Keychain CA & MITM Network Conditions** | `read_defaults`, `write_default`, `delete_default`, `install_certificate` (`add-root-cert`/`add-cert`), `reset_keychain`, `proxy_status`, `network_conditions` (`GET /v1/status`, `POST /v1/throttle` [`edge`/`3g`/`lte`/`verybad`/`off`/custom], `POST /v1/offline`) | **Built-in HTTPS MITM Proxy**, request inspection & **request overrides**, network throttling/offline, UserDefaults editor, keychain CA trust | None (`InvokeDebuggerCommand` can mutate in-memory vars while paused, not persistent defaults or network proxy) | **CosmoKit-Only Differentiation** | Lets agents flip feature flags in `UserDefaults`, trust a debugging CA, and test `3g`/`verybad`/offline resilience end-to-end through CosmoKit's AppControl proxy. |

### 4.2 Supporting Infrastructure & Boundary Capabilities

| Domain | CosmoKit Tools | Equivalent in `xcrun mcpbridge` | Classification | Notes |
| --- | --- | --- | --- | --- |
| **Source Code & Project Editing** | *(None — intentionally out of scope)* | `XcodeRead`, `XcodeWrite`, `XcodeUpdate`, `XcodeLS`, `XcodeGlob`, `XcodeGrep`, `XcodeMakeDir`, `XcodeRM`, `XcodeMV`, `DocumentationSearch` | **Complementary** | Xcode MCP owns workspace files and Apple docs; CosmoKit owns simulator QA. |
| **Build, Schemes & XCTest Unit Tests** | `doctor` (checks `xcodebuild`/driver setup), `agent_start` (builds cached XCUITest driver once) | `XcodeListWindows`, `XcodeListSchemes`, `XcodeSwitchScheme`, `BuildProject`, `GetBuildLog`, `GetTestList`, `RunAllTests`, `RunSomeTests` | **Complementary** | Use Xcode MCP to build `.app` and run unit/UI test targets; use CosmoKit to install/launch and run agent-driven exploratory QA. |
| **Simulator & App Lifecycle** | `list_simulators`, `list_runtimes`, `boot_simulator`, `shutdown_simulator`, `erase_simulator`, `list_apps`, `install_app`, `uninstall_app`, `launch_app`, `terminate_app`, `app_container` | `XcodeListRunDestinations`, `XcodeSwitchRunDestination`, `RunProject`, `StopProject` | **Complementary / Partial Overlap** | `RunProject` overlaps with `boot`+`install`+`launch` for the active Xcode scheme, but cannot target arbitrary `.app` bundles, inspect containers, list simulators/runtimes, or erase simulators without Xcode open. |
| **Logs & Debugging** | `get_logs` (bounded `30s`/`5m`/`1h`, last 500 lines), `doctor` | `XcodeListNavigatorIssues`, `XcodeRefreshCodeIssuesInFile`, `InvokeDebuggerCommand`, `GetConsoleOutput`, `ExecuteSnippet` | **Complementary** | Xcode MCP owns compile-time issues and LLDB breakpoints; `get_logs` inspects unified OSLog across background/push/extension processes even when Xcode is not attached. |
| **Interactive UI Driving** | `agent_start`, `agent_stop`, `agent_status`, `ui_tree`, `ui_tap`, `ui_press`, `ui_swipe`, `ui_type`, `ui_button`, `ui_alert`, `ui_find`, `ui_wait`, `ui_do` | None (`RunSomeTests` only runs pre-written `XCTest` files) | **CosmoKit-Only Differentiation** | Dynamic ref-based + screen-hash-guarded (`--screen`) UI automation without writing or recompiling an `XCTest` file per QA check. |

---

## 5. Permission-Gated MCP Model (`cosmokit mcp`)

To prevent accidental destructive actions (erasing simulators, resetting keychains, uninstalling apps, deleting defaults) and reduce `tools/list` context overhead when paired with `xcrun mcpbridge`, `cosmokit mcp` supports scope-based permission gating.

### 5.1 Scopes

| Scope | Intent | Covered Tools |
| --- | --- | --- |
| `read` | Non-mutating discovery, inspection, logs, and status | `list_simulators`, `list_runtimes`, `list_apps`, `app_container`, `list_location_scenarios`, `read_defaults`, `get_logs`, `proxy_status`, `get_pasteboard`, `agent_status`, `doctor`, `chat_read`, `chat_status` |
| `capture` | Screenshots, video recordings, and browser feedback stream | `capture_screenshot`, `record_video`, `ui_screenshot`, `agent_stream`, `feedback` |
| `state` | Reproducible QA presets, device/app state toggles, and network conditions | `device_preset`, `quick_state`, `set_appearance`, `set_status_bar`, `clear_status_bar`, `set_permission`, `set_biometric_enrollment`, `match_biometric`, `install_certificate`, `open_url`, `send_push`, `add_media`, `set_pasteboard`, `set_location`, `run_location_scenario`, `clear_location`, `write_default`, `network_conditions` |
| `ui` | XCUITest driver lifecycle, accessibility tree, and UI gestures | `agent_start`, `agent_stop`, `ui_tree`, `ui_tap`, `ui_press`, `ui_swipe`, `ui_type`, `ui_button`, `ui_alert`, `ui_find`, `ui_wait`, `ui_do`, `chat_reply` |
| `destructive` | Data-erasing or teardown operations | `erase_simulator`, `shutdown_simulator`, `uninstall_app`, `terminate_app`, `reset_keychain`, `delete_default` |

*(Lifecycle/app helpers `boot_simulator`, `install_app`, `launch_app` remain available in `full` and as needed in `qa` or via `--allow`.)*

### 5.2 Built-in Profiles

| Profile | Flag / Env | Exposed Surface | Context Budget (`tools/list`) | Use Case |
| --- | --- | --- | --- | --- |
| `full` *(default)* | `cosmokit mcp` or `--profile full` | All scopes (`read`, `capture`, `state`, `ui`, `destructive`) — backwards-compatible default | ~19.8 KB (56+ tools) | Standalone full simulator administration. |
| `qa` | `cosmokit mcp --profile qa` | Narrow mobile-QA surface: `capture_screenshot`, `record_video`, `device_preset`, `quick_state`, `network_conditions`, `agent_stream`, `feedback`, `ui_tree`/`ui_*`, `doctor`, and read helpers; excludes `destructive` tools and redundant low-level sprawl | `< 6,500` bytes | **Recommended pairing with `xcrun mcpbridge`** for Claude Code and Codex QA loops. |
| `readonly` | `cosmokit mcp --profile readonly` | Strictly non-mutating `read` scope only | Minimal | Safe triage, log/defaults inspection, and preflight checks. |

### 5.3 Overrides & Fail-Closed Enforcement

- **CLI flags & env vars:** `--profile <full|qa|readonly>`, `--allow <scope|tool>`, `--deny <scope|tool>` (and `COSMOKIT_MCP_PROFILE`, `COSMOKIT_MCP_ALLOW`, `COSMOKIT_MCP_DENY`), with `--deny` taking precedence over `--allow`.
- **Fail-closed startup:** Unknown profile, scope, or tool names reject `cosmokit mcp` startup immediately with `ErrorCode.usage` rather than falling back to `full`.
- **Runtime call enforcement:** Calling any tool outside the effective policy returns JSON-RPC `result` with `"isError": true` and `error.code == "permissionDenied"`.

---

## 6. Copy-Pasteable Client Configurations (`xcrun mcpbridge` + `cosmokit mcp --profile qa`)

Pair Xcode's official bridge (for code edits, builds, XCTest runs, and LLDB) with CosmoKit's narrow QA profile (for captures, video recordings, presets, state toggles, UI driving, and proxy conditions).

### 6.1 Claude Code

```sh
# 1. Add Apple's official Xcode MCP bridge
claude mcp add --transport stdio xcode -- xcrun mcpbridge

# 2. Add CosmoKit's narrow mobile-QA MCP server
claude mcp add --transport stdio cosmokit -- cosmokit mcp --profile qa

# 3. Verify both servers are registered
claude mcp list
```

*(Optionally pass `--allow destructive` only when an agent explicitly needs `erase_simulator` or `reset_keychain`, or `--deny state` for capture-only visual reviews.)*

### 6.2 Codex

```sh
# 1. Add Apple's official Xcode MCP bridge
codex mcp add xcode -- xcrun mcpbridge

# 2. Add CosmoKit's narrow mobile-QA MCP server
codex mcp add cosmokit -- cosmokit mcp --profile qa

# 3. Verify both servers are registered
codex mcp list
```

### 6.3 Prerequisites Checklist

1. **Xcode MCP:** Open your `.xcodeproj` / `.xcworkspace` in Xcode and set **Xcode > Settings > Intelligence > Model Context Protocol > Allow External Agents to Use Xcode Tools** to **While Xcode is Open** (or **Always**), then approve the Xcode trust prompt when your agent connects.
2. **CosmoKit QA:** Boot a simulator (or let `device_preset` / `boot_simulator` pick one). Keep CosmoKit.app (`>= 4.8.0`) open with the proxy enabled only when using `network_conditions` (`POST /v1/throttle`, `POST /v1/offline`) or `chat_*` tools; all `simctl`, preset, capture, video, and XCUITest driver tools work without CosmoKit.app open.
