# ADR-0003: Bitmask Shift Layers, Signal Conditioning, and Axis Operating Modes

- **Status:** Accepted
- **Date:** 2026-12-12
- **Deciders:** Maintainer (`txhiago`), Lead Architect (`swsc-lead-architect`)
- **Related Issues:** `#4`, `#5`, `#6`, `#14`, `#15`

## Context

Empirical hardware verification in Stage 2 (`docs/mssc-hardware-reference.md`, Sections 4.1 and 6) revealed several physical characteristics of the 25-year-old Strategic Commander hardware that directly govern how layers, buttons, and axes must be modeled:

1. **Shift layers & profile switch:** The controller has a 3-position profile switch (inverted on the wire: physical `1/2/3` = raw `3/2/1`) and 3 thumb `Shift` buttons (`Shift 1`, `Shift 2`, `Shift 3` = HID Buttons `9`, `10`, `11`). Classic Microsoft software offered 4 shift layers (`Base`, `Shift 1`, `Shift 2`, `Shift 3` = 72 commands on 6 buttons) plus optional multi-shift combinations (up to 8 shift states = 144 commands).
2. **Switch contact bounce:** On the tested unit, `Shift 2` produced 3 press/release pulses within ~270 ms for a single thumb press. Because the device only sends Input Reports **on change** (`0` reports at rest), naive trailing-edge debounce inside a report-only callback would stall until the next physical event.
3. **Thumb-to-puck mechanical coupling:** Pressing `Shift 3` with the thumb nudged the floating puck to `X = -242` (out of `-512...+511`).
4. **Incidental twist (`Rz`) during `X`/`Y` slides:** Moving the puck in full `X`/`Y` circles induced incidental `Rz` values between `-170` and `+274`, even though a pure twist reaches `-512...+511` independently.
5. **Zero resting jitter:** At rest, the firmware returns exact `(0, 0, 0)` with `0` unsolicited reports in 5 s, meaning sensor noise is negligible (`2..10`), while ergonomic deadzones must be much wider to absorb intentional hand resting and coupling.

## Decision

### 1. Shift Layer Representation (`ShiftMask` Bitmask + Progressive UI)
- Model shift state as a 3-bit `ShiftMask: OptionSet` (`UInt8`, raw values `0...7`):
  - `[]` (`0`): Base (no Shift)
  - `.shift1` (`1 << 0`), `.shift2` (`1 << 1`), `.shift3` (`1 << 2`)
  - Multi-shift combinations (`3`, `5`, `6`, `7`) natively representable with zero schema changes.
- In the SwiftUI Binding Editor, show the **4 classic layers** (`Base`, `Shift 1`, `Shift 2`, `Shift 3`) by default and provide an **"Advanced multi-shift combinations"** toggle to reveal the remaining 4 combinations.
- Always key profile layers by `ProfileSwitchPosition` (`1`, `2`, `3`, derived from `InputReport.physicalProfilePosition`), never the inverted raw wire value.

### 2. Asymmetric Debounce with Explicit Deadline Advancement
- Implement per-button configurable asymmetric debouncing (`pressMs`, `releaseMs`):
  - **Default for Action / Zoom / REC buttons:** `pressMs = 0`, `releaseMs = 0` (zero latency unless the user enables debounce for a worn button).
  - **Default for `Shift 1..3`:** `pressMs = 0` (instant modifier engagement) and `releaseMs = 30 ms` (absorbs mid-hold contact chatter such as `Shift 2` bounce).
- Expose `process(report:at:)`, `advance(to:)`, and `nextDeadline: Instant?` on `ButtonDebouncer` and `MappingEngine` so `RuntimeCoordinator` schedules a one-shot timer to commit pending release edges even when no subsequent HID report arrives.

### 3. Independent Per-Axis Conditioning and Operating Modes
Support three configurable modes for the puck (`X`/`Y` pair and independent `Rz` axis):
- **Discrete Directional:** triggers virtual key/shortcut presses when deflection crosses `engageThreshold` and releases when returning inside `releaseThreshold` (`release < engage`, hysteresis).
  - Recommended defaults safely clear Stage 2's observed mechanical coupling:
    - `X` & `Y`: `engageThreshold = 260`, `releaseThreshold = 180` (above the `-242` thumb-to-puck nudge).
    - `Rz`: `engageThreshold = 300`, `releaseThreshold = 200` (above the `+274` incidental twist).
- **Continuous Scroll:** maps deflection outside an ergonomic deadzone (`X`/`Y` default `120`, `Rz` default `220`) through a selectable response curve (`linear`, `quadratic`, `cubic`) into smooth 2D scroll wheel deltas driven by a demand-only 60 Hz ticker.
- **Continuous Mouse / Drag:** maps deflection to relative cursor movement, optionally holding a configured mouse button (e.g., Middle or Right button) while deflected for RTS camera panning or canvas dragging.
- **Optional Shift-transition puck suppression:** a configurable brief grace window (default `0 ms` off or `120 ms` opt-in; user-tunable `0...300 ms`) that ignores newly engaged puck deflections immediately following a `Shift` transition to suppress thumb nudges on light deadzones.
- **`Zoom +` / `Zoom -`:** modeled as first-class programmable buttons supporting Shift and switch layers.

### 4. Physical-Control Ownership Across Layer Transitions
When a physical control (`Button 1...6`, `Zoom +/-`, `REC`, or discrete axis direction) engages a holdable action under layer `L1`, `MappingEngine` binds the active hold to that **originating physical control**. Releasing a `Shift` modifier before releasing the button releases the `L1` action cleanly when the button is released and never orphans held keys or misfires the unshifted layer's binding.

## Consequences

### Positive
- Directly prevents real-world hardware quirks (`Shift 2` chatter, `Shift 3` thumb coupling, incidental `Rz` twist, report-on-change deadlocks, and stuck keys across Shift transitions).
- Preserves simple classic 4-layer UX by default while future-proofing the schema and engine for all 8 Shift combinations.

### Negative / Mitigations
- Asymmetric release debounce introduces a short delay (`30 ms` default on Shift release) before a Shift layer visually deactivates, and requires a lightweight deadline timer in `RuntimeCoordinator`.
- **Mitigation:** `30 ms` is imperceptible for thumb modifiers, `pressMs = 0` keeps engagement instantaneous, and every button's debounce timings are user-configurable down to `0 ms`.
