# AGENTS.md

Entry point and operating guide for AI agents contributing to **open-swsc**.

## 1. Project Overview

**open-swsc** is an open-source, modern macOS utility for the **Microsoft SideWinder Strategic Commander** (abbreviated **MSSC** or **SWSC**), a classic left-hand USB HID controller originally released by Microsoft in 2000 for Real-Time Strategy (RTS) games.

The goal is to restore and modernize the capabilities of the original Microsoft software on current macOS versions without requiring kernel extensions:

- Native macOS application built with **Swift** and **SwiftUI** (Menu Bar presence + modern configuration window).
- User-space USB HID communication via **IOKit** (`IOHIDManager` / `IOHIDDevice`).
- Input synthesis (keyboard shortcuts, macros, mouse/scroll actions) via **CoreGraphics** (`CGEvent`).
- Support for the controller's full hardware feature set: 3-axis puck (`X`, `Y`, `Rz`), 6 programmable buttons, 3 thumb `Shift` modifiers, 3-position profile selector switch, Zoom `+`/`-` rocker, `REC` macro button, and full hardware LED control (amber button LEDs, red `REC` LED, and hardware blink timing).

**Current status:** Stages 1–6 (`#4`–`#18`) are implemented and verified offline (`SWSCKit`, `SWSCRuntime`, `OpenSWSC.app`, `swsc-probe`, app icon, release packaging scripts, and documentation). Empirical HID protocol details are verified on physical hardware ([Section 6 of the hardware reference](docs/mssc-hardware-reference.md#6-empirical-hardware-verification)); end-to-end live `OpenSWSC.app` / TCC / physical `REC` hardware sign-off remains for final release tagging.

## 2. Repository Language & Communication Rules

- **Repository language:** Everything inside the repository MUST be written in **English** — including documentation, code comments, identifiers, commit messages, Pull Request titles/descriptions, and PR review comments.
- **Maintainer conversation:** Conversations with the maintainer may occur in Brazilian Portuguese (`pt-BR`) or English, depending on how the maintainer initiates them. Always keep repository artifacts strictly in English.

## 3. Decision-Making Policy

- **Never guess** on product scope, UX, architecture, or non-trivial trade-offs.
- When a requirement is ambiguous or a decision is needed, **clarify with the maintainer first**. Provide concise, well-reasoned options and a clear recommendation so the maintainer can make the final choice.

## 4. Knowledge & Documentation Policy

- All relevant project knowledge — hardware findings, protocol details, architectural decisions, constraints, and setup instructions — MUST be persisted in the repository (`README.md`, `AGENTS.md`, or dedicated documents under `docs/`).
- Keep documentation updated in the same PR whenever code, protocol discoveries, or workflows change.

### Documentation Map

| File | Purpose |
| --- | --- |
| [`README.md`](README.md) | Public overview, goals, status, build/test/packaging commands, `swsc-probe` usage, and links to project docs. |
| [`AGENTS.md`](AGENTS.md) | Operating rules, workflow conventions, and context entry point for AI agents. |
| [`docs/user-guide.md`](docs/user-guide.md) | End-user guide covering installation, macOS Input Monitoring & Accessibility permissions, profiles, Shift layers, hardware calibration, LEDs, and on-the-fly `REC` recording. |
| [`docs/release-and-signing.md`](docs/release-and-signing.md) | Build, local TCC-stable signing, release `.dmg`/`.zip` packaging (`scripts/release.sh`), Developer ID signing, Apple notarization, icon regeneration, and the GitHub Actions CI and release workflows. |
| [`docs/mssc-hardware-reference.md`](docs/mssc-hardware-reference.md) | Hardware specifications, live-captured USB HID descriptor, report layouts, macOS IOKit behavior, and the verified empirical results (with captured frames) for the MSSC/SWSC. |
| [`docs/architecture.md`](docs/architecture.md) | System architecture for Stages 3–6: target boundaries, Swift 6 concurrency model, runtime data flow, safety invariants, macOS permissions, and testing strategy. |
| [`docs/profile-schema.md`](docs/profile-schema.md) | Profile, binding, action, macro, and hardware-tuning JSON Schema v1 specification and validation invariants. |
| [`docs/roadmap.md`](docs/roadmap.md) | Delivery roadmap (Stages 1–6), dependency waves, GitHub Issues backlog (`#4`–`#18`), and parallel team coordination protocol. |
| [`docs/adr/`](docs/adr/0001-mvp-scope-and-rec-phasing.md) | Architecture Decision Records (`0001` MVP scope & `REC` phasing, `0002` SwiftPM + scripted `.app` bundle, `0003` bitmask Shift layers, signal conditioning, and axis modes). |

## 5. Git, Branching, and Pull Request Workflow

Every change to the repository MUST follow this workflow:

1. **Never commit directly to `main`.** Always work in a dedicated feature branch (e.g., `docs/<topic>`, `feat/<topic>`, `fix/<topic>`, `chore/<topic>`) or a git worktree.
2. **Keep commits clean and atomic**, with clear English commit messages.
3. **Open a Pull Request** on GitHub (`txhiago/open-swsc`) targeting `main`, summarizing the motivation, changes, and verification performed.
4. **Independent Agent Review:** Before merging any PR, invoke an independent AI review agent (with fresh context) to critically review the diff, accuracy, and adherence to project conventions.
5. **Address Feedback:** Resolve valid issues raised during review and push updates to the PR branch.
6. **Merge Policy:**
   - **Default (no manual review requested):** Once the independent review agent approves the PR and all checks/feedback are resolved, **squash-merge** the PR into `main` and **delete the feature branch**, then continue to the next task.
   - **Manual review requested:** If the maintainer explicitly asks for a manual review on a task, leave the PR open after independent agent review and notify the maintainer.

## 6. Technical Direction (Current Baseline)

- **Platform:** macOS (user-space only; no kexts or custom DriverKit extensions).
- **Language & UI:** Swift + SwiftUI (Menu Bar app + configuration window).
- **Hardware I/O:** `IOKit.hid` (`IOHIDManager`, `IOHIDDevice`, `IOHIDDeviceSetReport` for HID Feature Reports).
- **Event Synthesis:** `CoreGraphics` (`CGEvent`), accounting for macOS **Input Monitoring** and **Accessibility** permissions.
- **Target Device Identifiers:** Microsoft Vendor ID `0x045e` (`1118`), Product ID `0x0033` (`51`).
- **Minimum OS & Toolchain:** macOS 14+, Swift 6 language mode (`swift-tools-version: 6.0`), strict concurrency. No external package dependencies.
- **App Packaging ([ADR-0002](docs/adr/0002-swiftpm-app-bundle-packaging.md)):** `Package.swift` is the single source of truth; `OpenSWSC.app` is assembled from SwiftPM build output via `scripts/bundle-app.sh` and packaged into `.dmg`/`.zip` releases via `scripts/release.sh` (no committed `.xcodeproj`).

## 7. Package Structure

The repository is a Swift Package (`Package.swift`) with scripted `.app` and release packaging as detailed in [`docs/architecture.md`](docs/architecture.md#2-package--target-architecture):

| Path | Target | Status | Purpose |
| --- | --- | --- | --- |
| `Sources/SWSCKit/Protocol/` | `SWSCKit` (library) | Built | Pure, `Sendable` value types for the HID protocol: `HardwareConstants`, `InputReport` (decoding), `LEDStateReport` / `BlinkTimingReport` (encoding/decoding), `DeadzoneAnalyzer`, hex helpers, `ReportError`. No IOKit. |
| `Sources/SWSCKit/Transport/` | `SWSCKit` | Built | Pure transport vocabulary shared by the CLI and tests: `HIDOpenMode`, `HIDReportKind`, `IOReturnCode`, `HIDTransportError` (with actionable guidance), `HIDDeviceInfo`, `InputMonitoringAccess`, `InputReportEvent`. No IOKit. |
| `Sources/SWSCKit/IOKitTransport/` | `SWSCKit` | Built | Thin `@MainActor` IOKit layer: device enumeration (`HIDDeviceBrowser`), open/close in shared or seize mode, raw input report callback, `SetReport`/`GetReport` (`HIDDeviceConnection`), Input Monitoring check & request (`InputMonitoringAccess.current()`/`request()`), and hot-plug monitoring (`HIDHotPlugMonitor`). Raw reports only (no `IOHIDElement` values). |
| `Sources/SWSCKit/ProbeCLI/` | `SWSCKit` | Built | Argument parsing, options, help texts, exit codes, and the pure input event handling behind `monitor` / `deadzone` (`MonitorEventFilter`, `DeadzoneSampler`) for `swsc-probe` (kept in the library so it is unit-testable). |
| `Sources/SWSCKit/Profiles/` | `SWSCKit` | Built | Pure `Codable`/`Sendable` schema v1 shared control vocabulary (`PhysicalButton`, `MappableButton`, `ProfileSwitchPosition`, `ShiftMask`, `DebounceConfig`, `ResponseCurve`, `LEDMode`), profile/binding/action/macro/hardware-tuning models, `BuiltInProfiles`, and atomic JSON `ProfileStore`. No platform UI/HID/CG imports. |
| `Sources/SWSCKit/Engine/` | `SWSCKit` | Built | Pure, clock-injected `ButtonDebouncer`, `AxisConditioner`, `MappingEngine`, `LEDPolicyEvaluator`, and `MacroRecordingStateMachine`. No platform UI/HID/CG imports. |
| `Sources/SWSCRuntime/` | `SWSCRuntime` (library) | Built | `@MainActor` macOS integration: `CGEventSynthesizer` + `ActiveOutputTracker`, `DeviceSessionManager`, `FrontmostAppMonitor`, `PermissionsMonitor`, `LoginItemManager`, `GlobalKeyRecorder`, `MacroRunner`, `MacroRecordingCoordinator`, `ContinuousAxisTicker`, and `RuntimeCoordinator`. |
| `Sources/OpenSWSCCore/` | `OpenSWSCCore` (library) | Built | Platform-independent app state behind the UI: `@Observable` `AppModel` (with `EditableControl` and `MainSection`), `VisualizerState`, `HardwareSettingsModel`, `ProfileEdits`, and `EditorFormatting`. Imports only `Foundation`, `Observation`, `SWSCKit`, and `SWSCRuntime`. |
| `Sources/OpenSWSC/` | `OpenSWSC` (executable) | Built | Native SwiftUI Menu Bar app (`MenuBarExtra` with custom monochrome template icons) and its views: live controller visualizer, profile/binding/macro editor, hardware tuning & LED settings, and permissions onboarding. State and formatting live in `OpenSWSCCore`. |
| `Sources/swsc-probe/` | `swsc-probe` (executable) | Built | CLI entry point, run-loop/signal/stdin helpers, and the `info`, `monitor`, `deadzone`, `led`, `blink` commands. |
| `Packaging/OpenSWSC/` & `scripts/` | Packaging | Built | `Info.plist`, `AppIcon.icns`, reproducible icon generator (`scripts/generate-app-icon.swift`), `.app` bundle assembler (`scripts/bundle-app.sh`), `.dmg`/`.zip`/notarization release script (`scripts/release.sh`), release artifact verifier (`scripts/verify-release.sh`), lint gate (`scripts/lint.sh`), and line coverage gate (`scripts/check-coverage.sh`). |
| `.github/workflows/` | CI / Release | Built | `ci.yml`: lint, warnings-as-errors build, tests with the >= 85% line coverage gate, and release bundle check on pull requests and pushes to `main` (`macos-15`). `release.yml`: on `v*` tags or manual runs, the same gate, then a universal ad-hoc signed `.dmg`/`.zip`/`.sha256`, verified, uploaded, and published as a GitHub Release. See [`docs/release-and-signing.md`](docs/release-and-signing.md#7-github-actions-ci-and-automated-releases). |
| `Tests/SWSCKitTests/` | `SWSCKitTests` | Built | Offline Swift Testing suites with byte-level fixtures for every report, CLI parser, profiles, built-in templates, mapping engine, and macro recording state machine. `CapturedHardwareFixturesTests.swift` holds frames captured verbatim from the real device. |
| `Tests/SWSCRuntimeTests/` | `SWSCRuntimeTests` | Built | Offline Swift Testing suites using fake transport, fake `CGEvent` sink, fake global key recorder, and injected clocks (never touches USB hardware or posts real OS events). |
| `Tests/OpenSWSCCoreTests/` | `OpenSWSCCoreTests` | Built | Offline Swift Testing suites for `AppModel` (temporary-directory `ProfileStore`, fake runtime, fake login item manager, manual scheduler) and the pure visualizer, settings, profile edit, and editor formatting helpers. Never launches the app, touches `~/Library/Application Support`, calls `SMAppService`, or triggers TCC prompts. |

### Build & Test

```sh
swift build
swift test
./scripts/check-coverage.sh          # tests + >= 85% line coverage per library target (CI gate)
swift run swsc-probe --help
./scripts/bundle-app.sh
./scripts/release.sh --ad-hoc
./scripts/verify-release.sh dist     # verify release artifacts (add --universal for fat binaries)
./scripts/lint.sh
```

With Command Line Tools only (no Xcode), `swift test` may need `-Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing` (see `README.md`). Tests use **Swift Testing** (`import Testing`), not XCTest. `swift test --filter OpenSWSCCoreTests` runs only the app-state suites.

CI ([`.github/workflows/ci.yml`](.github/workflows/ci.yml)) runs `./scripts/lint.sh --ci`, `swift build --build-tests -Xswiftc -warnings-as-errors`, `./scripts/check-coverage.sh --min-coverage 85`, and a release bundle + `codesign --verify` check on every pull request. Every pull request must keep it green: `SWSCKit`, `SWSCRuntime`, `OpenSWSCCore`, and their aggregate each need >= 85% line coverage, so add tests with new code. Releases come from [`.github/workflows/release.yml`](.github/workflows/release.yml) (`v*` tag push or manual run).

### Lint & Formatting

- `./scripts/lint.sh` is the lint gate (`--ci` makes a missing `swiftlint` or `swift format` a failure). It checks, in order: the import boundaries from the Code Guidelines below, `bash -n` on `scripts/*.sh`, `plutil -lint` on `Packaging/OpenSWSC/Info.plist`, `swift format lint --strict`, and `swiftlint lint --strict`. Every warning fails.
- **`swift format` owns layout** ([`.swift-format`](.swift-format): 4-space indentation, 120-column lines, ordered imports, multi-line trailing commas). Run `swift format format --in-place --configuration .swift-format --recursive Sources Tests` before committing. The configuration uses only keys and rules available since `swift-format` 600 (Swift 6.0 / Xcode 16), so every Swift 6 toolchain formats identically.
- **SwiftLint owns static quality and safety checks** ([`.swiftlint.yml`](.swiftlint.yml)); its pure-layout rules are disabled so the two tools never disagree. `force_unwrapping`, `force_try`, and `force_cast` are enforced in `Sources/` and `Tests/`: prefer `guard let`, `try #require(...)` in tests, and `UUID.fixture(_:)` for literal fixture identifiers. A `// swiftlint:disable` directive needs a one-line justification next to it and the narrowest scope (`:this` / `:next`).
- Build with `-Xswiftc -warnings-as-errors` to match CI: compiler warnings are not allowed.
- CI builds with the oldest supported toolchain on `macos-15` (Xcode 16.x, Swift 6.1). Pass closures, not method references, to SwiftUI `Binding(get:set:)` (write `set: { choose($0) }`, not `set: choose`): Swift 6.1 crashes in IR generation (signal 6) on the `@isolated(any)` reabstraction thunk a method reference needs there.

### Code Guidelines

- **Decouple protocol & engine from platform frameworks:** only files under `Sources/SWSCKit/IOKitTransport/` may `import IOKit`. `Sources/SWSCKit/Protocol/`, `Transport/`, `Profiles/`, and `Engine/` MUST remain pure Swift with zero `IOKit`, `CoreGraphics`, `ApplicationServices`, `AppKit`, `ServiceManagement`, or `SwiftUI` imports. Confine `CoreGraphics`/`ApplicationServices`/`ServiceManagement` and `NSWorkspace` monitoring to `SWSCRuntime/`, and `SwiftUI` plus UI-level `AppKit` bridges (`NSApplication`, `NSOpenPanel`/`NSSavePanel`, `NSEvent`, `NSImage`) to `OpenSWSC/`. `Sources/OpenSWSCCore/` MUST NOT import `SwiftUI`, `AppKit`, `IOKit`, `CoreGraphics`, `ApplicationServices`, or `ServiceManagement`: keep app state there (`Observation` instead of `SwiftUI`) and reach the system only through `SWSCRuntime` protocols, so it stays testable offline. Report layouts, bit packing, validation, profiles, and mapping logic MUST be covered by offline fixture tests (hand-written byte vectors and captured frames, not round trips alone).
- **Raw reports, not elements:** read and write whole HID reports. Always place the report ID both in the `SetReport`/`GetReport` parameter and in `buffer[0]`.
- **Failed callbacks:** an input report callback whose `IOReturn` is not `kIOReturnSuccess` carries an empty or stale buffer. It is classified as `InputReportEvent.Outcome.transportError` and never decoded, printed as a report, or sampled.
- **Swift 6 concurrency:** IOKit objects are confined to the main actor and scheduled on the main run loop. C callbacks receive an unretained context and hop with `MainActor.assumeIsolated`; every `open` has a matching `close()` that unregisters callbacks before releasing the context. Unregister with the **same `context` pointer** used to register (IOKit matches registrations by context; passing `nil` leaves the old callback in place).
- **Verified hardware facts:** Section 6 of the hardware reference is verified on a real device. Build on these facts instead of descriptor assumptions:
  - The profile switch is inverted on the wire: keep the raw `InputReport.profileSwitch`, and use `InputReport.physicalProfilePosition` (`4 - raw`) for anything user-facing.
  - LED slot values are `0` off, `1` on, `2` fast blink; `3` is rejected with a USB STALL (`kUSBHostReturnPipeStalled`, `0xe0005000`). The probe may still send `3` for experiments, but product code must stay within `HardwareConstants.ledFirmwareValueRange`.
  - Button LEDs are amber (not green as the descriptor says); `REC` is red.
  - Blink timing is ~13.6 ms per unit (`HardwareConstants.blinkTimingUnitMilliseconds`); ignore the descriptor's Unit Exponent.
  - Expect contact bounce on aged units (offer optional debouncing) and incidental puck movement while `Shift` buttons are pressed.
- **Input safety invariant:** `ActiveOutputTracker` must guarantee zero stuck virtual keys, modifiers, or mouse buttons across USB disconnects, profile switches, pauses, Shift-release ordering, macro cancellation, and app exit.
- **Hardware in tests & exclusive USB access:** automated tests (`swift test`) must never open the physical controller or post real `CGEvent`s. Add new real-device captures as literal byte vectors in `CapturedHardwareFixturesTests.swift`. For `needs-hardware-test` issues, only one task/agent may access the physical controller at a time.
- **Errors:** surface the exact `IOReturn` (name + hex) and actionable guidance (e.g. Input Monitoring for `kIOReturnNotPermitted`, another process for `kIOReturnExclusiveAccess`).
