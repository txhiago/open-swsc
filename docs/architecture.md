# open-swsc System Architecture

Architectural blueprint for **open-swsc** (Stages 3–6), building on the verified Stage 1 (`SWSCKit` + `swsc-probe`) and Stage 2 ([empirical hardware reference](mssc-hardware-reference.md)) foundations.

## 1. Architectural Principles

1. **Pure Core, Thin Platform Shells:** HID report codecs, profile models, JSON persistence, signal conditioning, mapping logic, LED policy evaluation, and macro recording state machines live in pure Swift inside `SWSCKit` with **zero platform UI or event-synthesis dependencies**. Every pure subsystem is deterministic and tested offline using captured hardware frames.
2. **Strict Framework Boundaries:**
   - `import IOKit` is strictly confined to `Sources/SWSCKit/IOKitTransport/` (including `InputMonitoringAccess.current()` and `InputMonitoringAccess.request()`).
   - `import CoreGraphics`, `import ApplicationServices`, `import AppKit` (system/workspace monitoring via `NSWorkspace`), and `import ServiceManagement` are confined to `Sources/SWSCRuntime/`.
   - `import SwiftUI` and UI-level `AppKit` bridges (`NSApplication` activation policy, `NSOpenPanel`/`NSSavePanel`, `NSEvent` shortcut capture, `NSImage`) are confined to `Sources/OpenSWSC/`.
   - `Sources/OpenSWSCCore/` (the app state behind the UI) MUST NOT import `SwiftUI`, `AppKit`, `IOKit`, `CoreGraphics`, `ApplicationServices`, or `ServiceManagement`; it reaches the system only through `SWSCRuntime` abstractions, so it is unit-tested offline.
   - Pure `SWSCKit` layers (`Protocol/`, `Transport/`, `Profiles/`, `Engine/`) MUST NOT import `IOKit`, `CoreGraphics`, `ApplicationServices`, `AppKit`, `ServiceManagement`, or `SwiftUI`.
3. **Zero External Dependencies:** Everything builds with Apple's macOS 14+ SDK and Swift 6 toolchain (`swift-tools-version: 6.0`, strict concurrency) from a single `Package.swift` ([ADR-0002](adr/0002-swiftpm-app-bundle-packaging.md)).
4. **Grounded in Verified Hardware Behavior:** Architecture decisions explicitly account for every empirical fact from [Section 6 of the hardware reference](mssc-hardware-reference.md#6-empirical-hardware-verification): inverted profile switch, report-on-change 125 Hz cadence, `GetReport` support, `Shift 2` contact bounce, `Shift 3` thumb-to-puck coupling, incidental `Rz` twist, amber button LEDs + red `REC` LED, USB STALL on LED slot value `3`, and `~13.6 ms/unit` blink timing.
5. **Input Safety First (Zero Stuck Keys):** No USB disconnect, profile switch, pause, Shift-release ordering, macro cancellation, or app quit may leave a virtual key, modifier, or mouse button held down on macOS.

## 2. Package & Target Architecture

```mermaid
flowchart TD
    APP["OpenSWSC (executable -> OpenSWSC.app)<br/>SwiftUI MenuBarExtra, Visualizer, Editors"]
    CORE["OpenSWSCCore (library)<br/>AppModel, VisualizerState, editor & settings helpers"]
    PROBE["swsc-probe (CLI executable)<br/>Hardware diagnostics & verification"]
    RT["SWSCRuntime (library)<br/>CGEvent synthesis, hot-plug lifecycle, NSWorkspace, TCC, MacroRunner"]
    KIT["SWSCKit (library)<br/>Protocol, Transport, IOKitTransport, ProbeCLI, Profiles, Engine"]
    KTEST["SWSCKitTests<br/>Offline Swift Testing + Captured Hardware Fixtures"]
    RTEST["SWSCRuntimeTests<br/>Offline Swift Testing with Fake Transport & Sink"]
    CTEST["OpenSWSCCoreTests<br/>Offline Swift Testing with temp-dir ProfileStore & fakes"]

    APP --> CORE
    APP --> RT
    APP --> KIT
    CORE --> RT
    CORE --> KIT
    PROBE --> KIT
    RT --> KIT
    KTEST --> KIT
    RTEST --> RT
    RTEST --> KIT
    CTEST --> CORE
    CTEST --> RT
    CTEST --> KIT
```

### Module Ownership Map

| Target | Directory | Imports Allowed | Responsibility |
| --- | --- | --- | --- |
| `SWSCKit` | `Sources/SWSCKit/Protocol/` | Swift stdlib / Foundation | Pure HID report codecs (`InputReport`, `LEDStateReport`, `BlinkTimingReport`, `HardwareConstants`, `DeadzoneAnalyzer`). |
| `SWSCKit` | `Sources/SWSCKit/Transport/` | Swift stdlib / Foundation | Pure transport vocabulary (`HIDOpenMode`, `IOReturnCode`, `HIDTransportError`, `HIDDeviceInfo`, `InputMonitoringAccess`, `InputReportEvent`). |
| `SWSCKit` | `Sources/SWSCKit/IOKitTransport/` | `IOKit`, `CoreFoundation`, `Foundation` | `@MainActor` IOKit raw-report layer: `HIDDeviceBrowser`, `HIDDeviceConnection`, `InputMonitoringAccess.current()`/`request()`, and Stage 4 `HIDHotPlugMonitor`. |
| `SWSCKit` | `Sources/SWSCKit/ProbeCLI/` | Swift stdlib / Foundation | Argument parsing and pure filters for `swsc-probe`. |
| `SWSCKit` | `Sources/SWSCKit/Profiles/` | `Foundation` | Pure `Codable` / `Sendable` schema v1 shared control vocabulary (`PhysicalButton`, `MappableButton`, `ProfileSwitchPosition`, `ShiftMask`, `DebounceConfig`, `ResponseCurve`, `LEDMode`) + profile/binding/action/macro/settings models, `ProfileStore` atomic JSON persistence, validation, and `BuiltInProfiles`. |
| `SWSCKit` | `Sources/SWSCKit/Engine/` | Swift stdlib / Foundation | Pure deterministic engine: `ButtonDebouncer`, `AxisConditioner`, `MappingEngine`, `LEDPolicyEvaluator`, `EngineOutput`, and Stage 6 `MacroRecordingStateMachine`. |
| `SWSCRuntime` | `Sources/SWSCRuntime/Synthesis/` | `CoreGraphics`, `ApplicationServices`, `SWSCKit` | `EventSynthesizing` protocol, `ActiveOutputTracker`, and `CGEventSynthesizer`. |
| `SWSCRuntime` | `Sources/SWSCRuntime/Lifecycle/` | `Foundation`, `SWSCKit` | `HIDDeviceTransportProtocol`, `DeviceSessionManager`, `MacroRunner`, `ContinuousAxisTicker`, `RuntimeSnapshot`, `RuntimeCoordinator`, and Stage 6 `MacroRecordingCoordinator`. |
| `SWSCRuntime` | `Sources/SWSCRuntime/System/` | `AppKit` (`NSWorkspace`), `ApplicationServices`, `CoreGraphics`, `ServiceManagement`, `SWSCKit` | `FrontmostAppMonitor` (active app + sleep notifications), `ProfileResolver`, `PermissionsMonitor`, Stage 6 `GlobalKeyRecorder` (`CGEventTap`), and `LoginItemManager`. No `IOKit` imports. |
| `OpenSWSCCore` | `Sources/OpenSWSCCore/` | `Foundation`, `Observation`, `SWSCKit`, `SWSCRuntime` | Platform-independent app state behind the UI: `@MainActor @Observable AppModel` (with `EditableControl` and `MainSection`), `VisualizerState`, `HardwareSettingsModel` (`HardwareTuningEdits`, `HardwareSettingsFormatting`), `ProfileEdits`, and `EditorFormatting`. No `SwiftUI`, `AppKit`, `IOKit`, `CoreGraphics`, `ApplicationServices`, or `ServiceManagement` imports. |
| `OpenSWSC` | `Sources/OpenSWSC/App/` | `SwiftUI`, `AppKit` (UI bridges), `SWSCKit`, `SWSCRuntime`, `OpenSWSCCore` | `@main OpenSWSCApp`, `MenuBarView`, `MainWindowView`, `PermissionsOnboardingView`. |
| `OpenSWSC` | `Sources/OpenSWSC/Views/` | `SwiftUI`, `AppKit` (UI bridges), `SWSCKit`, `SWSCRuntime`, `OpenSWSCCore` | `DeviceVisualizer/`, `ProfileEditor/` (uses `NSOpenPanel`/`NSSavePanel`/`NSEvent`), and `HardwareSettings/` view subtrees. |
| `swsc-probe` | `Sources/swsc-probe/` | `Foundation`, `Darwin`, `SWSCKit` | Standalone hardware verification CLI (unaffected by `SWSCRuntime` or `SwiftUI`). |

## 3. End-to-End Runtime Data Flow

```mermaid
flowchart LR
    HW["USB MSSC/SWSC<br/>125 Hz Report-on-Change"] --> IOK["IOKitTransport<br/>HIDHotPlugMonitor + HIDDeviceConnection"]
    IOK --> DSM["DeviceSessionManager<br/>Auto-open, GetReport sync, LED dedup"]
    APPW["FrontmostAppMonitor<br/>NSWorkspace Bundle ID"] --> PRES["ProfileResolver<br/>Manual Pin -> App Match -> Fallback"]
    DSM --> COORD["RuntimeCoordinator (@MainActor)"]
    PRES --> COORD
    COORD --> ENG["SWSCKit MappingEngine<br/>Debounce -> AxisConditioner -> Layer -> LEDPolicy"]
    ENG -->|"Key / Mouse / Scroll"| SYN["CGEventSynthesizer<br/>via ActiveOutputTracker"]
    ENG -->|"Macro Trigger / Cancel"| MAC["MacroRunner<br/>Cancellable Async Sequence"]
    MAC --> SYN
    ENG -->|"Continuous Velocity"| TICK["ContinuousAxisTicker<br/>60 Hz only when deflected"]
    TICK --> SYN
    ENG -->|"Desired LEDStateReport (0/1/2)"| DSM
    DSM -->|"Dedup Feature Report 1 & 2"| IOK
    COORD -->|"RuntimeSnapshot"| UI["OpenSWSC SwiftUI<br/>MenuBarExtra + Visualizer"]
```

## 4. Concurrency & Timing Model (Swift 6)

- **Main-Actor Runtime Domain:** IOKit HID callbacks are already scheduled on the main run loop and hop via `MainActor.assumeIsolated`. The controller reports at most every `8 ms` (`125 Hz`) and only on state change, so processing a 7-byte report through `MappingEngine` takes microseconds. Confining `DeviceSessionManager`, `RuntimeCoordinator`, `MacroRunner`, `FrontmostAppMonitor`, `PermissionsMonitor`, and `AppModel` to `@MainActor` eliminates shared-mutable locks and satisfies Swift 6 strict concurrency cleanly.
- **Pure Value Types Across Boundaries:** Everything in `SWSCKit/Protocol`, `SWSCKit/Transport`, `SWSCKit/Profiles`, and `SWSCKit/Engine`, plus `RuntimeSnapshot`, is `Sendable` and value-typed (or pure struct state machines) so offline tests run in parallel across Swift Testing suites with zero actor hopping.
- **Deadline-Driven Debounce (Report-on-Change Safety):** Because the Strategic Commander sends **zero reports at rest**, a trailing-edge release debounce (such as the `30 ms` default on `Shift 1..3` for `Shift 2` bounce) cannot wait for another HID report to commit. `ButtonDebouncer` and `MappingEngine` expose `nextDeadline: ContinuousClock.Instant?` and `advance(to:)`. Whenever `nextDeadline` is non-nil, `RuntimeCoordinator` arms a lightweight one-shot `Task` to wake at that instant and flush the transition.
- **Demand-Only Continuous Axis Ticker:** `ContinuousAxisTicker` runs at ~60 Hz (`~16.6 ms` ticks) **only while at least one continuous axis (`scroll` or `mouse/drag`) has non-zero velocity**. As soon as the puck returns to `(0, 0, 0)` (or pauses/disconnects), the ticker task cancels immediately so idle CPU usage stays at ~0%. Fractional sub-pixel/sub-line remainders accumulate across ticks so light deflections move smoothly.
- **Clock Injection for Tests:** `ButtonDebouncer`, `MappingEngine`, `MacroRunner`, and `RuntimeCoordinator` accept an injected clock/sleeper so multi-second debounce, suppression, and macro timelines execute instantaneously and deterministically in offline tests.
- **One Output Pipeline (`RuntimeCoordinator`):** every `MappingEngine` call (Input Report, initial `GetReport` sync, deadline, profile/settings change, pause, reset) goes through the same steps: perform `EngineOutput.actions` strictly in order (`scrollStep` as `.line` scrolls, macro sources mapped to `MacroSource`), feed `continuousAxes` to the ticker, write the engine's LED state (blink timing is written before LEDs on every sync), re-arm the one-shot deadline timer (generation-guarded, cancelled on every boundary), then publish a deduplicated `RuntimeSnapshot`. The deadline timer, `ContinuousAxisTicker` (`.pixel` scrolls at 900 points/pixels per second at full deflection), and `MacroRunner` share one injected `MacroScheduling` scheduler and `now` clock. Snapshot notifications are deferred until the outermost call finishes, so `onSnapshotChange` may call back into the coordinator (for example `stop()`).

## 5. Key Safety & Hardware Invariants

### 5.1 Zero Stuck Keys or Mouse Buttons (`ActiveOutputTracker`)
Every virtual output sent through `EventSynthesizing` passes through `ActiveOutputTracker`, which records the active set of held virtual `CGKeyCode`s, modifier flags, and mouse buttons. On **any** boundary transition:
- USB device unplugged (`onDisconnected`)
- Mapping paused by the user
- Active `Profile` changed (frontmost app change or manual switch)
- Physical profile switch (`1 / 2 / 3`) moved
- macOS system sleep (`NSWorkspace.willSleepNotification`)
- Application termination (`applicationWillTerminate`)
- Accessibility permission revoked

`RuntimeCoordinator` cancels running macros, stops `ContinuousAxisTicker`, resets `MappingEngine`, and calls `EventSynthesizing.releaseAll()`, which deterministically releases held keys, then mouse buttons, then modifiers.

The engine's exact releases (most recent hold first) are performed before the `cancelAllMacros` + `releaseAll()` safety net. Disconnect and sleep use `MappingEngine.reset()`; a reconnect or wake re-reads the controller (`synchronize(with:at:)`), so controls still held stay inert until released. An Accessibility revocation (a refused synthesized event, the ticker's refused move, or the permission check) runs the same cleanup once; while blocked, no press-type event is dispatched (held controls stay inert, and no `holdMouseButton` is re-pressed) and continuous output stays stopped. The blocked state is reconciled from the live status on `start()`, wake, `refreshPermissions()`, `requestAccessibility()`, and permission changes; when access returns, a connected session re-synchronizes so a still-deflected `holdMouseButton` drag resumes. `DeviceSessionManager` is seeded with the engine's LEDs, so the desired LEDs are correct before the first report (and when the initial `GetReport` fails). With `LEDSettings.turnOffLEDsOnQuitOrSleep` enabled, sleep and `stop()` write `LEDStateReport.allOff` through `DeviceSessionManager.prepareForSleep(turnOffLEDs:)` / `stop(turnOffLEDs:)` before the release boundary, so no intermediate base-layer LED state is written; otherwise the boundary runs first.

> **macOS `CGEvent` implementation notes:**
> - `CGEvent.post(tap: .cghidEventTap)` silently drops events when Accessibility permission is missing (it does not throw). `CGEventSynthesizer` checks `AXIsProcessTrusted()` proactively and surfaces a non-fatal status so the UI alerts the user instead of failing silently.
> - When `continuousMouse` holds a mouse button (`holdMouseButton != nil`), motion ticks MUST post button-matched drag events (`.leftMouseDragged`, `.rightMouseDragged`, or `.otherMouseDragged`) with updated cursor coordinates and `mouseEventDeltaX`/`mouseEventDeltaY` fields rather than `.mouseMoved`.

### 5.2 Physical-Control Ownership Across Shift Transitions
If the user holds `Shift 1`, presses `Button 1` (triggering holdable key `A`), and releases `Shift 1` **before** releasing `Button 1`:
- `MappingEngine` tracks active holds keyed by **originating physical control** (`PhysicalButton.button1`, or discrete axis direction), NOT by the current layer.
- Releasing `Shift 1` changes the active layer (and updates amber LEDs), but does **not** orphan `A` or misfire the unshifted `Button 1` binding.
- Releasing `Button 1` releases `A` cleanly.

### 5.3 Hardware Protocol Safety
- **Inverted profile switch & HID Null State (`0`):** Engine, profiles, and UI exclusively use `ProfileSwitchPosition` (`1...3`, mapped from `InputReport.physicalProfilePosition = 4 - rawValue`). Raw wire values (`3/2/1`) never leak past `Protocol/`. If an Input Report ever carries the HID Null State (`profileSwitch == 0`, so `physicalProfilePosition == nil`), `MappingEngine` preserves the last known valid `ProfileSwitchPosition` (falling back to `.position1` only if none has been seen yet) without underflowing or dropping active holds.
- **No USB STALL on LEDs:** `LEDMode` in `Profiles/` and `Engine/` has exactly three cases: `.off` (`0`), `.solid` (`1`), and `.fastBlink` (`2`). Firmware-rejected value `3` (`kUSBHostReturnPipeStalled`, `0xe0005000`) is impossible to produce from product code.
- **Hot-plug IOKit lifecycle (`HIDHotPlugMonitor`):** Unlike `HIDDeviceBrowser` (which only calls `IOHIDManagerCopyDevices`), live `IOHIDManagerRegisterDeviceMatchingCallback` / removal callbacks require scheduling on `CFRunLoopGetMain()` and calling `IOHIDManagerOpen(manager, kIOHIDOptionsTypeNone)` (with `kIOHIDManagerOptionIndependentDevices` so `HIDDeviceConnection` continues opening individual devices independently). Teardown MUST unregister both callbacks using the exact same `context` pointer, unschedule from the run loop, and close the manager before releasing the context.
- **LED deduplication & blink timing sync:** `DeviceSessionManager` caches the last successfully written `LEDStateReport` and `BlinkTimingReport` per connection, skipping redundant `IOHIDDeviceSetReport` transfers. On every connect/reconnect, it reads initial controller state via `IOHIDDeviceGetReport(Input, ID 1)`, writes `BlinkTimingReport` (clamped to `1...255`, never `0`, scaled at `~13.6 ms/unit`), and syncs the initial `LEDStateReport`.
- **Clean quit & sleep teardown:** On app quit or `NSWorkspace.willSleepNotification` (configurable via `LEDSettings.turnOffLEDsOnQuitOrSleep`, enabled by default), `DeviceSessionManager` writes `LEDStateReport.allOff` before closing or suspending the session, and re-applies LED/blink state on wake/reconnect.

## 6. macOS Permissions & Packaging

### 6.1 Privacy Permissions (TCC)
- **Input Monitoring (`InputMonitoringAccess.current()` / `InputMonitoringAccess.request()`):** Both `IOHIDCheckAccess` and `IOHIDRequestAccess` are wrapped inside `Sources/SWSCKit/IOKitTransport/IOKitMappings.swift` so `SWSCRuntime` never imports `IOKit`. Required for reliable HID delivery while `OpenSWSC.app` runs in the Menu Bar behind other applications. Stage 2 verified foreground Terminal reading while status was `unknown`; **Issue `#12` (Stage 5.1)** explicitly validates background delivery and the Input Monitoring prompt in a signed `OpenSWSC.app` bundle and records the findings back in [Section 5/6 of the hardware reference](mssc-hardware-reference.md#5-macos-integration-notes).
- **Accessibility (`AXIsProcessTrusted` / `AXIsProcessTrustedWithOptions`):** Required for `CGEvent.post` synthesis (and Stage 6's `CGEventTap` keyboard recorder).
- `PermissionsMonitor` checks both permissions cleanly, surfaces app-specific guidance naming `OpenSWSC`, and provides direct deep links into macOS System Settings.

### 6.2 `.app` Bundle Packaging
Per [ADR-0002](adr/0002-swiftpm-app-bundle-packaging.md):
- `Package.swift` stays the single source of truth.
- `scripts/bundle-app.sh` builds the `OpenSWSC` executable target, assembles `.build/OpenSWSC.app` using `Packaging/OpenSWSC/Info.plist` (`LSUIElement = true`, bundle ID `io.github.txhiago.open-swsc`), copies assets, and signs the bundle (ad-hoc by default, or a local self-signed Keychain development certificate / Developer ID via `SWSC_CODESIGN_IDENTITY` so macOS TCC permissions persist across local dev rebuilds).
- When the Configuration Window opens, the app switches activation policy to `.regular` (making the window easy to Cmd-Tab and use with menus), then restores `.accessory` when the window closes so the Dock stays clean.

## 7. Stage 6 Extension Point: On-the-Fly `REC` Recording

Per [ADR-0001](adr/0001-mvp-scope-and-rec-phasing.md), MVP v1.0 treats physical `REC` (HID Button `12`) as a regular programmable button while reserving `RECButtonMode` (`regularButton` vs `macroRecorder`). In Stage 6 (`#16`), `MacroRecordingStateMachine` plugs cleanly ahead of normal button dispatch inside `RuntimeCoordinator`:

```mermaid
stateDiagram-v2
    [*] --> idle
    idle --> awaitingTarget : Press REC (Red LED = fastBlink)
    awaitingTarget --> idle : Press REC / Cancel / Disconnect
    awaitingTarget --> recording : Press Button 1..6 (Red LED = solid, Target LED = fastBlink)
    recording --> idle : Press REC (Save macro to target layer, restore LEDs)
    recording --> idle : Esc / Disconnect / Profile Switch (Discard safely)
```

## 8. Testing Strategy

| Layer | Test Target | Hardware / OS Side Effects | Strategy |
| --- | --- | --- | --- |
| `SWSCKit/Protocol`, `ProbeCLI` | `SWSCKitTests` | None (100% offline) | Hand-written byte vectors + literal real-device frames in `CapturedHardwareFixturesTests.swift`. |
| `SWSCKit/Profiles`, `Engine` | `SWSCKitTests` | None (100% offline) | Golden JSON fixtures, validation edge cases, injected virtual clocks, replaying real Stage 2 frames (including `Shift 2` bounce and `Shift 3` thumb nudge). |
| `SWSCRuntime` | `SWSCRuntimeTests` | None (100% offline) | Protocol mocks (`FakeHIDTransport`, `FakeEventSynthesizer`, `FakeClock`, `FakeGlobalKeyRecorder`) verifying hot-plug, LED dedup, stuck-key `releaseAll()`, macro cancel, and app-switch profile resolution. |
| `OpenSWSCCore` | `OpenSWSCCoreTests` | None (100% offline) | `AppModel` built with a temporary-directory `ProfileStore` (removed with `defer`), a `RuntimeCoordinator` over fake transport, synthesizer, key recorder, permissions, and `LoginItemManaging`, and a manual scheduler; plus pure tests for `VisualizerState`, `HardwareSettingsModel`, `ProfileEdits`, and `EditorFormatting`. Never launches the app, touches `~/Library/Application Support`, calls `SMAppService`, or triggers TCC prompts. |
| Physical USB & macOS TCC | Manual / `needs-hardware-test` issues (`#8`, `#11`, `#12`, `#16`) | Exclusive USB access (1 task at a time) | Coordinated strictly by the Lead Architect; verified on the physical controller and recorded back into `docs/mssc-hardware-reference.md`. |
