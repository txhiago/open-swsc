# open-swsc Delivery Roadmap & Execution Backlog

Execution plan for **open-swsc** from the completed hardware foundation (Stages 1–2) through MVP v1.0 (Stages 3–5) and full classic parity + release polish (Stage 6). Every remaining work item is tracked as an atomic GitHub Issue on [`txhiago/open-swsc`](https://github.com/txhiago/open-swsc/issues) with explicit module ownership so builders can work in parallel using isolated git worktrees.

## 1. Stage Overview

| Stage | GitHub Milestone | Status | Primary Deliverable |
| --- | --- | --- | --- |
| **Stage 1** | *(PR `#2`)* | Complete | `SWSCKit` HID report codecs + `IOKitTransport` + `swsc-probe` CLI. |
| **Stage 2** | *(PR `#3`)* | Complete | Empirical verification on physical hardware (`045e:0033`) + literal captured frame fixtures. |
| **Stage 3** | [Stage 3: Core Engine & Profiles](https://github.com/txhiago/open-swsc/milestone/1) | Complete (`#4`–`#6`) | Pure Swift profile/action/macro schema v1, `ProfileStore`, signal conditioning (debounce + deadzone/hysteresis), `MappingEngine`, and `LEDPolicyEvaluator`. |
| **Stage 4** | [Stage 4: macOS Runtime & Event Synthesis](https://github.com/txhiago/open-swsc/milestone/2) | Complete (`#7`–`#11`, offline verified) | `SWSCRuntime` library: `CGEventSynthesizer` + stuck-key safety, IOKit hot-plug `DeviceSessionManager`, `FrontmostAppMonitor`, `PermissionsMonitor`, `MacroRunner`, and `RuntimeCoordinator`. |
| **Stage 5 (MVP v1.0)** | [Stage 5: Menu Bar App & Config UI (MVP v1.0)](https://github.com/txhiago/open-swsc/milestone/3) | Complete (`#12`–`#15`, offline verified) | `OpenSWSC.app` via SwiftPM + `scripts/bundle-app.sh`, `MenuBarExtra`, interactive live controller visualizer, profile/binding/macro UI editor, and hardware tuning UI. |
| **Stage 6 (v1.1 / Release)** | [Stage 6: On-the-Fly REC & Release](https://github.com/txhiago/open-swsc/milestone/4) | Complete (`#16`–`#18`, offline verified) | Physical `REC` on-the-fly macro recording with red LED workflow, built-in starter profiles, Launch at Login, app icon, monochrome template Menu Bar icons, release `.dmg`/`.zip`/signing scripts, and user guide. |

## 2. Dependency Graph & Parallel Execution Waves

```mermaid
flowchart LR
    subgraph W1["Wave 1"]
        I4["#4 Stage 3.1<br/>Profiles, Shared Types & Store"]
    end

    subgraph W2["Wave 2 (Parallel)"]
        I5["#5 Stage 3.2<br/>Debouncer & AxisConditioner"]
        I7["#7 Stage 4.1<br/>SWSCRuntime + CGEvent"]
    end

    subgraph W3["Wave 3 (Parallel)"]
        I6["#6 Stage 3.3<br/>MappingEngine + LEDs"]
        I8["#8 Stage 4.2 [USB]<br/>HotPlug + DeviceSession"]
        I9["#9 Stage 4.3<br/>AppMonitor + TCC"]
        I10["#10 Stage 4.4<br/>MacroRunner"]
    end

    subgraph W4["Wave 4"]
        I11["#11 Stage 4.5 [USB]<br/>RuntimeCoordinator"]
    end

    subgraph W5["Wave 5"]
        I12["#12 Stage 5.1 [USB]<br/>Menu Bar App + bundle.sh"]
    end

    subgraph W6["Wave 6 (Parallel)"]
        I13["#13 Stage 5.2<br/>Live Visualizer UI"]
        I14["#14 Stage 5.3<br/>Profile + Macro Editor UI"]
        I15["#15 Stage 5.4<br/>Hardware Tuning UI"]
    end

    subgraph W7["Wave 7 (Parallel Core)"]
        I16["#16 Stage 6.1 [USB]<br/>On-the-Fly REC"]
        I17["#17 Stage 6.2<br/>Presets + Login Item"]
    end

    subgraph W8["Wave 8"]
        I18["#18 Stage 6.3<br/>Icon, DMG & User Guide"]
    end

    I4 --> I5
    I4 --> I7
    I5 --> I6
    I4 --> I6
    I7 --> I8
    I7 --> I9
    I4 --> I9
    I7 --> I10
    I4 --> I10
    I6 --> I11
    I7 --> I11
    I8 --> I11
    I9 --> I11
    I10 --> I11
    I11 --> I12
    I12 --> I13
    I12 --> I14
    I12 --> I15
    I14 --> I16
    I15 --> I16
    I14 --> I17
    I15 --> I17
    I16 --> I18
    I17 --> I18
```

> `[USB]` marks issues carrying the `needs-hardware-test` label. Notice that every `[USB]` issue lives in a **distinct sequential wave** (Waves 3, 4, 5, and 7), guaranteeing only one task accesses the physical Strategic Commander at any time.

## 3. Atomic Backlog Breakdown

### Milestone 1 — Stage 3: Core Engine & Profiles

| Issue | Wave | Scope & Owned Paths | Dependencies | Test Mode |
| --- | --- | --- | --- | --- |
| [`#4`](https://github.com/txhiago/open-swsc/issues/4) | Wave 1 | **Stage 3.1:** Shared control vocabulary (`PhysicalButton`, `MappableButton`, `ProfileSwitchPosition`, `ShiftMask`, `DebounceConfig`, `ResponseCurve`, `LEDMode`) + profile, binding, action, macro, and settings models + atomic JSON `ProfileStore`.<br/>*Owns:* `Sources/SWSCKit/Profiles/`, `Tests/SWSCKitTests/ProfileStoreTests.swift` | None | Offline |
| [`#5`](https://github.com/txhiago/open-swsc/issues/5) | Wave 2 | **Stage 3.2:** Asymmetric `ButtonDebouncer` (with deadline advancement) and `AxisConditioner` (deadzone, hysteresis, curves, Shift suppression), consuming shared vocabulary from `#4`.<br/>*Owns:* `Sources/SWSCKit/Engine/{ButtonDebouncer,AxisConditioner}.swift`, `Tests/SWSCKitTests/SignalConditioningTests.swift` | `#4` | Offline |
| [`#6`](https://github.com/txhiago/open-swsc/issues/6) | Wave 3 | **Stage 3.3:** Pure `MappingEngine`, layer resolver (physical-control ownership invariant), and `LEDPolicyEvaluator` (`0/1/2` only).<br/>*Owns:* `Sources/SWSCKit/Engine/{EngineOutput,LEDPolicyEvaluator,MappingEngine}.swift`, `Tests/SWSCKitTests/MappingEngineTests.swift` | `#4`, `#5` | Offline |

### Milestone 2 — Stage 4: macOS Runtime & Event Synthesis

| Issue | Wave | Scope & Owned Paths | Dependencies | Test Mode |
| --- | --- | --- | --- | --- |
| [`#7`](https://github.com/txhiago/open-swsc/issues/7) | Wave 2 | **Stage 4.1:** Add `SWSCRuntime` + `SWSCRuntimeTests` to `Package.swift`; implement `EventSynthesizing`, `ActiveOutputTracker` (stuck-key safety), and `CGEventSynthesizer`.<br/>*Owns:* `Package.swift`, `Sources/SWSCRuntime/Synthesis/`, `Tests/SWSCRuntimeTests/ActiveOutputTrackerTests.swift` | `#4` | Offline |
| [`#8`](https://github.com/txhiago/open-swsc/issues/8) | Wave 3 | **Stage 4.2:** `HIDHotPlugMonitor` in `SWSCKit/IOKitTransport` + `DeviceSessionManager` (auto-open, `GetReport` initial sync, LED/blink dedup, clean detach).<br/>*Owns:* `Sources/SWSCKit/IOKitTransport/HIDHotPlugMonitor.swift`, `Sources/SWSCRuntime/Lifecycle/{HIDDeviceTransportProtocol,DeviceSessionManager}.swift`, `Tests/SWSCRuntimeTests/DeviceSessionManagerTests.swift` | `#7` | Offline + USB smoke |
| [`#9`](https://github.com/txhiago/open-swsc/issues/9) | Wave 3 | **Stage 4.3:** Add `InputMonitoringAccess.request()` in `IOKitMappings.swift`, plus `FrontmostAppMonitor` (`NSWorkspace` active app + sleep), pure `ProfileResolver`, and `PermissionsMonitor` (Input Monitoring + Accessibility + System Settings deep links).<br/>*Owns:* `Sources/SWSCKit/IOKitTransport/IOKitMappings.swift`, `Sources/SWSCRuntime/System/{FrontmostAppMonitor,ProfileResolver,PermissionsMonitor}.swift`, `Tests/SWSCRuntimeTests/ProfileResolutionTests.swift` | `#4`, `#7` | Offline |
| [`#10`](https://github.com/txhiago/open-swsc/issues/10) | Wave 3 | **Stage 4.4:** `MacroRunner` async cancellable playback engine (play once, repeat while held, toggle repeat, zero stuck keys on cancel).<br/>*Owns:* `Sources/SWSCRuntime/Lifecycle/MacroRunner.swift`, `Tests/SWSCRuntimeTests/MacroRunnerTests.swift` | `#4`, `#7` | Offline |
| [`#11`](https://github.com/txhiago/open-swsc/issues/11) | Wave 4 | **Stage 4.5:** `RuntimeCoordinator`, demand-only 60 Hz `ContinuousAxisTicker`, debounce deadline scheduler, sleep/quit LED cleanup, and `RuntimeSnapshot`.<br/>*Owns:* `Sources/SWSCRuntime/Lifecycle/{ContinuousAxisTicker,RuntimeSnapshot,RuntimeCoordinator}.swift`, `Tests/SWSCRuntimeTests/RuntimeCoordinatorTests.swift` | `#6`, `#7`, `#8`, `#9`, `#10` | Offline + USB smoke |

### Milestone 3 — Stage 5: Menu Bar App & Config UI (MVP v1.0)

| Issue | Wave | Scope & Owned Paths | Dependencies | Test Mode |
| --- | --- | --- | --- | --- |
| [`#12`](https://github.com/txhiago/open-swsc/issues/12) | Wave 5 | **Stage 5.1:** Add `OpenSWSC` executable to `Package.swift`, `Packaging/OpenSWSC/Info.plist`, `scripts/bundle-app.sh`, `MenuBarExtra`, `PermissionsOnboardingView`, `MainWindowView.swift` wired to minimal placeholder root views in `Views/{DeviceVisualizer,ProfileEditor,HardwareSettings}/`, and **background HID / Input Monitoring validation in `OpenSWSC.app`**. | `#11` | Build + USB background validation |
| [`#13`](https://github.com/txhiago/open-swsc/issues/13) | Wave 6 | **Stage 5.2:** Interactive SwiftUI controller visualizer (live puck `X`/`Y`/`Rz`, amber button LEDs, red `REC` LED, click-to-select controls).<br/>*Owns:* `Sources/OpenSWSC/Views/DeviceVisualizer/` | `#12` | Offline |
| [`#14`](https://github.com/txhiago/open-swsc/issues/14) | Wave 6 | **Stage 5.3:** Profile Manager (CRUD, app picker, import/export), Layer/Binding Inspector (4 classic Shift layers + advanced multi-shift toggle), Shortcut Recorder, and step-by-step UI Macro Editor.<br/>*Owns:* `Sources/OpenSWSC/Views/ProfileEditor/` | `#12` | Offline |
| [`#15`](https://github.com/txhiago/open-swsc/issues/15) | Wave 6 | **Stage 5.4:** Hardware Tuning UI (per-axis deadzone/hysteresis/curves, debounce sliders, LED policy & `~13.6 ms/unit` blink cadence, Shared vs Seize mode, diagnostics).<br/>*Owns:* `Sources/OpenSWSC/Views/HardwareSettings/` | `#12` | Offline |

### Milestone 4 — Stage 6: On-the-Fly `REC` & Release

| Issue | Wave | Scope & Owned Paths | Dependencies | Test Mode |
| --- | --- | --- | --- | --- |
| [`#16`](https://github.com/txhiago/open-swsc/issues/16) | Wave 7 | **Stage 6.1:** Pure `MacroRecordingStateMachine` + `GlobalKeyRecorder` (`CGEventTap`) + `MacroRecordingCoordinator` for physical `REC` button recording with red LED feedback.<br/>*Owns:* `Sources/SWSCKit/Engine/MacroRecordingStateMachine.swift`, `Sources/SWSCRuntime/System/GlobalKeyRecorder.swift`, `Sources/SWSCRuntime/Lifecycle/MacroRecordingCoordinator.swift`, tests, plus small integration hooks in `RuntimeCoordinator.swift`, `OpenSWSC/App/`, and `ProfileEditor/` | `#14`, `#15` | Offline + USB E2E test |
| [`#17`](https://github.com/txhiago/open-swsc/issues/17) | Wave 7 | **Stage 6.2:** Built-in starter profiles (`RTS Generic`, `macOS Productivity`, `Creative / Timeline`) + `LoginItemManager` (`SMAppService.mainApp`).<br/>*Owns:* `Sources/SWSCKit/Profiles/BuiltInProfiles.swift`, `Sources/SWSCRuntime/System/LoginItemManager.swift`, tests, plus small UI hooks in `ProfileEditor/` and `HardwareSettings/` | `#14`, `#15` | Offline |
| [`#18`](https://github.com/txhiago/open-swsc/issues/18) | Wave 8 | **Stage 6.3:** App icon (`AppIcon.icns`), Menu Bar template icons, `scripts/release.sh` (`.dmg`/`.zip`/SHA-256), `docs/release-and-signing.md`, and `docs/user-guide.md`. | `#16`, `#17` | Manual packaging check |

## 4. Team Coordination Protocol

1. **One Issue = One Isolated Worktree & PR:** Builders work in dedicated git worktrees branching from latest `main` (e.g., `feat/stage-3-1-profiles`) and link their PR with `Closes #<issue>`.
2. **Respect File Ownership Boundaries:** Tasks in the same wave own disjoint directories/files. Shared files such as `Package.swift` and `MainWindowView.swift` are gated into single-owner wave steps (`#7`, `#12`) — with `#12` creating placeholder root view structs in `Views/{DeviceVisualizer,ProfileEditor,HardwareSettings}/` so Wave 6 PRs (`#13`–`#15`) never touch `MainWindowView.swift`. In Wave 7, core files for `#16` and `#17` are disjoint, and whichever PR merges second rebases its small UI hook in `ProfileEditor/` cleanly.
3. **Exclusive Physical USB Access:** Automated tests (`swift test`) MUST never open the USB device. Manual validation for `needs-hardware-test` issues (`#8`, `#11`, `#12`, `#16`) is coordinated strictly one at a time by the Lead Architect.
4. **Independent Review Before Merge:** Every PR is reviewed by `swsc-pr-reviewer` with fresh context and squash-merged upon approval per [`AGENTS.md`](../AGENTS.md#5-git-branching-and-pull-request-workflow).
