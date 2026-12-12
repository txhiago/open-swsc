# AGENTS.md

Entry point and operating guide for AI agents contributing to **open-swsc**.

## 1. Project Overview

**open-swsc** is an open-source, modern macOS utility for the **Microsoft SideWinder Strategic Commander** (abbreviated **MSSC** or **SWSC**), a classic left-hand USB HID controller originally released by Microsoft in 2000 for Real-Time Strategy (RTS) games.

The goal is to restore and modernize the capabilities of the original Microsoft software on current macOS versions without requiring kernel extensions:

- Native macOS application built with **Swift** and **SwiftUI** (Menu Bar presence + modern configuration window).
- User-space USB HID communication via **IOKit** (`IOHIDManager` / `IOHIDDevice`).
- Input synthesis (keyboard shortcuts, macros, mouse/scroll actions) via **CoreGraphics** (`CGEvent`).
- Support for the controller's full hardware feature set: 3-axis puck (`X`, `Y`, `Rz`), 6 programmable buttons, 3 thumb `Shift` modifiers, 3-position profile selector switch, Zoom `+`/`-` rocker, `REC` macro button, and full hardware LED control (amber button LEDs, red `REC` LED, and hardware blink timing).

**Current status:** Stage 1 (`SWSCKit` + `swsc-probe`) and Stage 2 (empirical hardware verification, [Section 6 of the hardware reference](docs/mssc-hardware-reference.md#6-empirical-hardware-verification)) are complete. Stage 3 (architecture of the mapping engine and the SwiftUI Menu Bar app) is next.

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
| [`README.md`](README.md) | Public overview, goals, status, build/test commands, `swsc-probe` usage, and links to project docs. |
| [`AGENTS.md`](AGENTS.md) | Operating rules, workflow conventions, and context entry point for AI agents. |
| [`docs/mssc-hardware-reference.md`](docs/mssc-hardware-reference.md) | Hardware specifications, live-captured USB HID descriptor, report layouts, macOS IOKit behavior, and the verified empirical results (with captured frames) for the MSSC/SWSC. |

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

## 7. Package Structure

The repository is a Swift Package (`Package.swift`) with three targets:

| Path | Target | Purpose |
| --- | --- | --- |
| `Sources/SWSCKit/Protocol/` | `SWSCKit` (library) | Pure, `Sendable` value types for the HID protocol: `HardwareConstants`, `InputReport` (decoding), `LEDStateReport` / `BlinkTimingReport` (encoding/decoding), `DeadzoneAnalyzer`, hex helpers, `ReportError`. No IOKit. |
| `Sources/SWSCKit/Transport/` | `SWSCKit` | Pure transport vocabulary shared by the CLI and tests: `HIDOpenMode`, `HIDReportKind`, `IOReturnCode`, `HIDTransportError` (with actionable guidance), `HIDDeviceInfo`, `InputMonitoringAccess`, `InputReportEvent`. No IOKit. |
| `Sources/SWSCKit/IOKitTransport/` | `SWSCKit` | Thin `@MainActor` IOKit layer: device enumeration (`HIDDeviceBrowser`), open/close in shared or seize mode, raw input report callback, `SetReport`/`GetReport` (`HIDDeviceConnection`), Input Monitoring check. Raw reports only (no `IOHIDElement` values). |
| `Sources/SWSCKit/ProbeCLI/` | `SWSCKit` | Argument parsing, options, help texts, exit codes, and the pure input event handling behind `monitor` / `deadzone` (`MonitorEventFilter`, `DeadzoneSampler`) for `swsc-probe` (kept in the library so it is unit-testable). |
| `Sources/swsc-probe/` | `swsc-probe` (executable) | CLI entry point, run-loop/signal/stdin helpers, and the `info`, `monitor`, `deadzone`, `led`, `blink` commands. |
| `Tests/SWSCKitTests/` | `SWSCKitTests` | Offline Swift Testing suites with byte-level fixtures for every report and the CLI parser. `CapturedHardwareFixturesTests.swift` holds frames captured verbatim from the real device. |

### Build & Test

```sh
swift build
swift test
swift run swsc-probe --help
```

With Command Line Tools only (no Xcode), `swift test` may need `-Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing` (see `README.md`). Tests use **Swift Testing** (`import Testing`), not XCTest.

### Code Guidelines

- **Decouple protocol from IOKit:** only files under `Sources/SWSCKit/IOKitTransport/` may `import IOKit`. Report layouts, bit packing, validation, and analysis live in the pure `Protocol/` layer and MUST be covered by offline fixture tests (hand-written byte vectors, not round trips alone).
- **Raw reports, not elements:** read and write whole HID reports. Always place the report ID both in the `SetReport`/`GetReport` parameter and in `buffer[0]`.
- **Failed callbacks:** an input report callback whose `IOReturn` is not `kIOReturnSuccess` carries an empty or stale buffer. It is classified as `InputReportEvent.Outcome.transportError` and never decoded, printed as a report, or sampled.
- **Swift 6 concurrency:** IOKit objects are confined to the main actor and scheduled on the main run loop. C callbacks receive an unretained context and hop with `MainActor.assumeIsolated`; every `open` has a matching `close()` that unregisters callbacks before releasing the context. Unregister with the **same `context` pointer** used to register (IOKit matches registrations by context; passing `nil` leaves the old callback in place).
- **Verified hardware facts:** Section 6 of the hardware reference is verified on a real device. Build on these facts instead of descriptor assumptions:
  - The profile switch is inverted on the wire: keep the raw `InputReport.profileSwitch`, and use `InputReport.physicalProfilePosition` (`4 - raw`) for anything user-facing.
  - LED slot values are `0` off, `1` on, `2` fast blink; `3` is rejected with a USB STALL (`kUSBHostReturnPipeStalled`, `0xe0005000`). The probe may still send `3` for experiments, but product code must stay within `HardwareConstants.ledFirmwareValueRange`.
  - Button LEDs are amber (not green as the descriptor says); `REC` is red.
  - Blink timing is ~13.6 ms per unit (`HardwareConstants.blinkTimingUnitMilliseconds`); ignore the descriptor's Unit Exponent.
  - Expect contact bounce on aged units (offer optional debouncing) and incidental puck movement while `Shift` buttons are pressed.
- **Hardware in tests:** automated tests must never open the physical controller. Add new real-device captures as literal byte vectors in `CapturedHardwareFixturesTests.swift`.
- **Errors:** surface the exact `IOReturn` (name + hex) and actionable guidance (e.g. Input Monitoring for `kIOReturnNotPermitted`, another process for `kIOReturnExclusiveAccess`).
