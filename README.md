# open-swsc

[![CI](https://github.com/txhiago/open-swsc/actions/workflows/ci.yml/badge.svg)](https://github.com/txhiago/open-swsc/actions/workflows/ci.yml)

![Microsoft SideWinder Strategic Commander hardware blueprint for open-swsc](media/open-swsc-blueprint.jpg)

An open-source, modern macOS utility for the **Microsoft SideWinder Strategic Commander** (MSSC / SWSC).

> **Project Status:** Stages 1–6 implemented and verified offline (**589** Swift Testing tests across **102** suites covering `SWSCKit`, `SWSCRuntime`, and `OpenSWSCCore`, zero warnings, and a >= 85% line coverage gate in CI). The repository builds the native macOS Menu Bar app (`OpenSWSC.app`), release `.dmg`/`.zip` archives (`scripts/release.sh`), `SWSCKit`, `SWSCRuntime`, `OpenSWSCCore`, and `swsc-probe`. Physical USB hardware protocol details were verified in Stage 2 ([Section 6 of the hardware reference](docs/mssc-hardware-reference.md#6-empirical-hardware-verification)); end-to-end live app smoke tests with a connected Strategic Commander (`045e:0033`) and macOS TCC grants remain for final release sign-off.

## Overview

The Microsoft SideWinder Strategic Commander is a unique left-hand USB controller from 2000 featuring a 3-axis floating puck (`X`, `Y`, `Rz`), 6 programmable LED-lit buttons, 3 thumb `Shift` modifiers, a 3-position profile switch, a Zoom rocker, and a `REC` macro button. Official Microsoft support ended decades ago and never targeted macOS — yet the device speaks standard USB HID and is natively recognized by modern macOS.

**open-swsc** brings the Strategic Commander back to life on macOS 14+ as a native **Swift + SwiftUI** application (Menu Bar app + configuration window) using `IOKit` and `CoreGraphics` in user space — with no kernel extensions required.

### Capabilities

- **Full hardware support:** 3-axis floating puck (`X`, `Y`, `Rz`), 6 action buttons with amber LEDs, 3 thumb `Shift` modifiers, 3-position profile switch (automatically un-inverted to printed `1`/`2`/`3`), Zoom `+`/`-`, and `REC` with red LED.
- **Layered profiles & automatic app switching:** Up to 12 classic layers (or 24 with Advanced Multi-Shift combinations) per profile, built-in starter templates (`macOS Productivity`, `RTS Generic`, `Creative / Timeline`), frontmost-app auto-switching, manual profile pinning, and JSON import/export.
- **Rich actions & macros:** Keyboard shortcuts, key holds, mouse clicks/holds, scrolling, discrete/continuous puck modes (including middle-mouse drag), step-by-step UI macro editor, and on-the-fly macro recording directly from the physical `REC` button.
- **Hardware calibration & LED control:** Per-axis deadzones/hysteresis/response curves (`Linear`, `Quadratic`, `Cubic`), Shift movement suppression, asymmetric button debouncing, LED policies, configurable hardware blink cadence (`~13.6 ms/unit`), Test Blink, and Launch at Login (`SMAppService`).

## Installing a Release

Download `OpenSWSC-<version>-universal.dmg` from [GitHub Releases](https://github.com/txhiago/open-swsc/releases) (macOS 14+, Apple Silicon and Intel) and drag **OpenSWSC** to **Applications**. Release builds are ad-hoc signed, not notarized: on first launch, open **System Settings > Privacy & Security** and click **Open Anyway** (or run `xattr -dr com.apple.quarantine /Applications/OpenSWSC.app`). After an upgrade, macOS may need the **Input Monitoring** and **Accessibility** grants turned off and on again. Details: [`docs/user-guide.md`](docs/user-guide.md#2-installation) and [`docs/release-and-signing.md`](docs/release-and-signing.md#7-github-actions-ci-and-automated-releases).

## Building, Running, and Packaging

Requirements: macOS 14 or later and a Swift 6 toolchain (Xcode 16+ or the matching Command Line Tools). The package has no external dependencies.

```sh
# Build all targets and run the offline test suite
swift build
swift test

# Run the tests with code coverage and enforce >= 85% line coverage per library target (as CI does)
./scripts/check-coverage.sh

# Build and launch OpenSWSC.app locally (ad-hoc signed)
./scripts/bundle-app.sh
open .build/OpenSWSC.app

# Build a release OpenSWSC.app, .dmg, .zip, and SHA-256 manifest under dist/
./scripts/release.sh --ad-hoc

# Lint: import boundaries, script syntax, Info.plist, swift format, and SwiftLint (brew install swiftlint)
./scripts/lint.sh

# Apply the repository formatting (configuration: .swift-format)
swift format format --in-place --configuration .swift-format --recursive Sources Tests
```

For persistent TCC permissions during local development, universal (`arm64` + `x86_64`) builds, Developer ID signing, and Apple notarization, see [`docs/release-and-signing.md`](docs/release-and-signing.md). For installation and feature walkthroughs, see [`docs/user-guide.md`](docs/user-guide.md).

The tests use [Swift Testing](https://developer.apple.com/documentation/testing) and run fully offline: they never open the USB device. [GitHub Actions](.github/workflows/ci.yml) runs the lint gate, a warnings-as-errors build, the tests with the coverage gate, and a release bundle check on every pull request and push to `main`.

> **Command Line Tools only (no Xcode):** some Command Line Tools releases ship the Swift Testing macro plugin in a subfolder that SwiftPM does not search, and `swift test` fails with `plugin for module 'TestingMacros' not found`. Point the compiler at it explicitly:
>
> ```sh
> swift test -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
> ```

## Hardware Probe (`swsc-probe`)

`swsc-probe` talks to the Strategic Commander (USB `045e:0033`) through raw HID reports and prints everything it sends and receives. It was used to verify every item in [Section 6 of the hardware reference](docs/mssc-hardware-reference.md#6-empirical-hardware-verification) on a real device.

```sh
# Input Monitoring status, device metadata, and the result of opening the device
swift run swsc-probe info
swift run swsc-probe info --seize
swift run swsc-probe info --read-features         # also read Feature Reports ID 1 (LEDs) and ID 2 (blink timing)

# Stream decoded input reports (X, Y, Rz, buttons 1-12, profile switch as "raw (switch N)")
swift run swsc-probe monitor                      # one line per change, Ctrl-C to stop
swift run swsc-probe monitor --raw --all          # every report, with raw bytes
swift run swsc-probe monitor --buttons-only --duration 30

# Sample the resting puck (do not touch it) and suggest per-axis deadzones
swift run swsc-probe deadzone --seconds 10

# LEDs (Feature Report ID 1): 0 = off, 1 = on, 2 = fast blink (3 is rejected with a USB STALL);
# slots 0-5 = amber LEDs of buttons 1-6, 6/rec = red REC LED
swift run swsc-probe led --off
swift run swsc-probe led --slot rec --value 1
swift run swsc-probe led --slots 1,0,0,0,0,0,2
swift run swsc-probe led --raw 0x15 0x00
swift run swsc-probe led --walk                   # one slot at a time, Enter to advance
swift run swsc-probe led --walk --value 1 --delay 2

# Blink cadence (Feature Report ID 2, ~13.6 ms per unit), optionally putting LEDs into blink mode
swift run swsc-probe blink --on 50 --off 50 --led all   # ~680 ms on / ~680 ms off
```

### Verified Hardware Facts

| Area | Verified Behavior |
| --- | --- |
| Buttons | HID `1..6` = action buttons, `7`/`8` = Zoom `+`/`-`, `9..11` = `Shift 1..3`, `12` = `REC` |
| Profile switch | Inverted on the wire: printed position `1/2/3` = raw `3/2/1` |
| Axes | `X` left `-512` / right `+511`, `Y` forward `-512` / back `+511`, `Rz` counter-clockwise `-512` / clockwise `+511` |
| Rest and timing | Exact `(0, 0, 0)` at rest, reports only on change (multiples of 8 ms), `GetReport` returns the current state on open |
| LEDs | `0` off, `1` on, `2` fast blink, `3` = USB STALL (`kUSBHostReturnPipeStalled`); button LEDs amber, `REC` red |
| Blink timing | ~13.6 ms per unit (`1..255` = ~13.6 ms to ~3.47 s per phase) |
| macOS | Shared and seize mode both work while `WindowServer` holds the device; no cursor reaction in shared mode |

Details and captured frames: [`docs/mssc-hardware-reference.md`](docs/mssc-hardware-reference.md).

Run `swift run swsc-probe --help` or `swift run swsc-probe <subcommand> --help` for every option. All commands open the device in shared mode (`kIOHIDOptionsTypeNone`) unless `--seize` is passed.

**Permissions:** reading input reports may require **Input Monitoring** for the app that runs the probe (Terminal, iTerm, etc.): *System Settings > Privacy & Security > Input Monitoring*. `swsc-probe info` shows the current status, and permission errors (`kIOReturnNotPermitted`) are reported with this guidance. In the verification runs, the probe worked from Terminal in the foreground while the status was still `unknown`.

**Exit codes:** `0` success, `1` no data collected, `64` usage error, `69` device not found or disconnected, `74` open/report I/O failure, `77` permission denied.

## Roadmap

Development followed six incremental milestones tracked in [`docs/roadmap.md`](docs/roadmap.md) and [GitHub Issues](https://github.com/txhiago/open-swsc/issues):

- **Stage 1 & Stage 2 (Complete):** `SWSCKit` HID protocol + `IOKitTransport`, `swsc-probe` CLI, and full empirical hardware verification with captured wire fixtures.
- **Stage 3 (`#4`–`#6`, Complete):** Pure Swift profile/action/macro schema v1, `ProfileStore`, asymmetric button debouncing, per-axis deadzone/hysteresis conditioning, deterministic `MappingEngine`, and `LEDPolicyEvaluator`.
- **Stage 4 (`#7`–`#11`, Complete — offline verified):** `SWSCRuntime` macOS integration (`CGEvent` synthesis with zero-stuck-key tracking, IOKit hot-plug `DeviceSessionManager`, frontmost-app profile switching, Input Monitoring & Accessibility monitoring, `MacroRunner`, and `RuntimeCoordinator`).
- **Stage 5 — MVP v1.0 (`#12`–`#15`, Complete — offline verified):** Native SwiftUI Menu Bar app (`OpenSWSC.app` built from SwiftPM via `scripts/bundle-app.sh`), interactive live controller visualizer, profile/binding/UI macro editor, and hardware tuning UI.
- **Stage 6 — v1.1 & Release (`#16`–`#18`, Complete — offline verified):** On-the-fly macro recording via the physical `REC` button and red LED workflow, built-in starter profiles, Launch at Login, app icon, Menu Bar template icons, release `.dmg`/`.zip` + signing/notarization scripts, and user guide.

## Documentation

- [`docs/user-guide.md`](docs/user-guide.md) — End-user guide covering installation, macOS permissions, profiles & Shift layers, hardware calibration, LEDs, and on-the-fly `REC` macro recording.
- [`docs/release-and-signing.md`](docs/release-and-signing.md) — Local builds, stable local code signing for TCC permissions, release `.dmg`/`.zip` packaging, Developer ID signing, Apple notarization, and the GitHub Actions CI and release workflows.
- [`AGENTS.md`](AGENTS.md) — Project rules, workflow conventions, and context entry point for AI agents.
- [`docs/mssc-hardware-reference.md`](docs/mssc-hardware-reference.md) — Hardware specifications, live-captured USB HID descriptor, decoded Input/Feature reports, macOS integration notes, and the empirical verification results.
- [`docs/architecture.md`](docs/architecture.md) — System architecture, target boundaries, Swift 6 concurrency model, safety invariants, and testing strategy.
- [`docs/profile-schema.md`](docs/profile-schema.md) — JSON Schema v1 specification for profiles, bindings, macros, and hardware tuning.
- [`docs/roadmap.md`](docs/roadmap.md) — Detailed delivery roadmap, dependency waves, and GitHub Issues execution backlog.
- [`docs/adr/`](docs/adr/0001-mvp-scope-and-rec-phasing.md) — Architecture Decision Records (`0001`–`0003`).

## License

This project is licensed under the [MIT License](LICENSE).
