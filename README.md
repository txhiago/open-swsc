# open-swsc

An open-source, modern macOS utility for the **Microsoft SideWinder Strategic Commander** (MSSC / SWSC).

> **Project Status:** Initial setup & hardware documentation phase.

## Vision

The Microsoft SideWinder Strategic Commander is a unique left-hand USB controller from 2000 featuring a 3-axis floating puck (`X`, `Y`, `Rz`), 6 programmable LED-lit buttons, 3 thumb `Shift` modifiers, a 3-position profile switch, a Zoom rocker, and a `REC` macro button. Official Microsoft support ended decades ago and never targeted macOS — yet the device speaks standard USB HID and is natively recognized by modern macOS.

**open-swsc** aims to bring the Strategic Commander back to life on macOS as a native **Swift + SwiftUI** application (Menu Bar app + modern configuration window) using `IOKit` and `CoreGraphics` in user space — with no kernel extensions required.

### Planned Capabilities

- Full support for all hardware inputs (3-axis puck, 6 action buttons, 3 `Shift` modifiers, 3-position profile switch, Zoom `+`/`-`, and `REC`).
- Up to 72+ programmable bindings per profile (layering `Shift` modifiers and the 3-position profile switch).
- Keyboard shortcuts, multi-step macros (including on-the-fly recording via `REC`), and mouse/scroll/axis mappings with configurable deadzones.
- Hardware LED control (per-button green LEDs, red `REC` LED, solid/blinking states, and configurable blink cadence).
- Automatic profile switching based on the active macOS application.

## Documentation

- [`AGENTS.md`](AGENTS.md) — Project rules, workflow conventions, and context entry point for AI agents.
- [`docs/mssc-hardware-reference.md`](docs/mssc-hardware-reference.md) — Hardware specifications, live-captured USB HID descriptor, decoded Input/Feature reports, and macOS integration notes.

## License

This project is licensed under the [MIT License](LICENSE).
