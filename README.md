# open-swsc

An open-source, modern macOS utility for the **Microsoft SideWinder Strategic Commander** (MSSC / SWSC).

> **Project Status:** Stage 1 — hardware probe. The repository contains the `SWSCKit` library (HID report decoding/encoding + IOKit transport) and the `swsc-probe` command-line tool used to verify the remaining hardware details on a real device. The SwiftUI app comes later.

## Vision

The Microsoft SideWinder Strategic Commander is a unique left-hand USB controller from 2000 featuring a 3-axis floating puck (`X`, `Y`, `Rz`), 6 programmable LED-lit buttons, 3 thumb `Shift` modifiers, a 3-position profile switch, a Zoom rocker, and a `REC` macro button. Official Microsoft support ended decades ago and never targeted macOS — yet the device speaks standard USB HID and is natively recognized by modern macOS.

**open-swsc** aims to bring the Strategic Commander back to life on macOS as a native **Swift + SwiftUI** application (Menu Bar app + modern configuration window) using `IOKit` and `CoreGraphics` in user space — with no kernel extensions required.

### Planned Capabilities

- Full support for all hardware inputs (3-axis puck, 6 action buttons, 3 `Shift` modifiers, 3-position profile switch, Zoom `+`/`-`, and `REC`).
- Up to 72+ programmable bindings per profile (layering `Shift` modifiers and the 3-position profile switch).
- Keyboard shortcuts, multi-step macros (including on-the-fly recording via `REC`), and mouse/scroll/axis mappings with configurable deadzones.
- Hardware LED control (per-button green LEDs, red `REC` LED, solid/blinking states, and configurable blink cadence).
- Automatic profile switching based on the active macOS application.

## Building and Testing

Requirements: macOS 14 or later and a Swift 6 toolchain (Xcode 16+ or the matching Command Line Tools). The package has no external dependencies.

```sh
swift build
swift test
```

The tests use [Swift Testing](https://developer.apple.com/documentation/testing) and run fully offline: they never open the USB device.

> **Command Line Tools only (no Xcode):** some Command Line Tools releases ship the Swift Testing macro plugin in a subfolder that SwiftPM does not search, and `swift test` fails with `plugin for module 'TestingMacros' not found`. Point the compiler at it explicitly:
>
> ```sh
> swift test -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
> ```

## Hardware Probe (`swsc-probe`)

`swsc-probe` talks to the Strategic Commander (USB `045e:0033`) through raw HID reports and prints everything it sends and receives, so the open questions in [Section 6 of the hardware reference](docs/mssc-hardware-reference.md#6-pending-empirical-hardware-verification) can be answered on a real device.

```sh
# Input Monitoring status, device metadata, and the result of opening the device
swift run swsc-probe info
swift run swsc-probe info --seize
swift run swsc-probe info --read-features         # also read Feature Reports ID 1 (LEDs) and ID 2 (blink timing)

# Stream decoded input reports (X, Y, Rz, buttons 1-12, profile switch)
swift run swsc-probe monitor                      # one line per change, Ctrl-C to stop
swift run swsc-probe monitor --raw --all          # every report, with raw bytes
swift run swsc-probe monitor --buttons-only --duration 30

# Sample the resting puck (do not touch it) and suggest per-axis deadzones
swift run swsc-probe deadzone --seconds 10

# LEDs (Feature Report ID 1): raw slot values 0-3, slots 0-5 = green LEDs, 6/rec = red REC LED
swift run swsc-probe led --off
swift run swsc-probe led --slot rec --value 1
swift run swsc-probe led --slots 1,0,0,0,0,0,2
swift run swsc-probe led --raw 0x15 0x00
swift run swsc-probe led --walk                   # one slot at a time, Enter to advance
swift run swsc-probe led --walk --value 1 --delay 2

# Blink cadence (Feature Report ID 2), optionally putting LEDs into blink mode
swift run swsc-probe blink --on 10 --off 10 --led all
```

Run `swift run swsc-probe --help` or `swift run swsc-probe <subcommand> --help` for every option. All commands open the device in shared mode (`kIOHIDOptionsTypeNone`) unless `--seize` is passed.

**Permissions:** reading input reports may require **Input Monitoring** for the app that runs the probe (Terminal, iTerm, etc.): *System Settings > Privacy & Security > Input Monitoring*. `swsc-probe info` shows the current status, and permission errors (`kIOReturnNotPermitted`) are reported with this guidance.

**Exit codes:** `0` success, `1` no data collected, `64` usage error, `69` device not found or disconnected, `74` open/report I/O failure, `77` permission denied.

## Documentation

- [`AGENTS.md`](AGENTS.md) — Project rules, workflow conventions, and context entry point for AI agents.
- [`docs/mssc-hardware-reference.md`](docs/mssc-hardware-reference.md) — Hardware specifications, live-captured USB HID descriptor, decoded Input/Feature reports, and macOS integration notes.

## License

This project is licensed under the [MIT License](LICENSE).
