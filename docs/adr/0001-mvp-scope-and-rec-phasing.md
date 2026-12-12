# ADR-0001: MVP v1.0 Scope and On-the-Fly `REC` Phasing

- **Status:** Accepted
- **Date:** 2026-12-12
- **Deciders:** Maintainer (`txhiago`), Lead Architect (`swsc-lead-architect`)
- **Related Issues:** `#10`, `#12`–`#18`

## Context

The Microsoft SideWinder Strategic Commander originally paired a programmable button/axis mapper with an on-the-fly macro recorder driven by the physical `REC` button and red `REC` LED. On modern macOS, those two capabilities have very different system-integration risk profiles:

- **Core mapping, LEDs, and UI-authored macros** rely on `IOKit` raw HID reports (already verified in Stages 1–2) and `CGEvent` synthesis for output.
- **On-the-fly macro recording via the physical `REC` button** additionally requires installing a global keyboard `CGEventTap` to intercept real keystrokes system-wide, managing modal recording states across app focus changes, and coordinating red/amber LED state overrides.

Shipping a daily-usable macOS Menu Bar app early also lets us validate background HID delivery under macOS **Input Monitoring** (an open Stage 2 follow-up) before building more complex global input-interception workflows.

## Decision

We split the remaining work into a focused **MVP v1.0 (Stages 3–5)** followed immediately by **Stage 6 (On-the-Fly `REC` & Release)**:

1. **Included in MVP v1.0 (Stages 3–5):**
   - Full pure-Swift profile model, JSON persistence, signal conditioning (asymmetric debounce + per-axis deadzone/hysteresis), and deterministic `MappingEngine`.
   - `CGEvent` synthesis (keyboard shortcuts, key hold/release, mouse buttons/drag, smooth 2D scroll) with guaranteed stuck-key cleanup.
   - Automatic USB hot-plug reconnect, initial `GetReport` state sync, frontmost-app profile switching, and dynamic amber/red LED control with verified `~13.6 ms/unit` blink cadence.
   - Multi-step **macro playback (`MacroRunner`)** and a **step-by-step UI Macro Editor** in SwiftUI.
   - Native macOS Menu Bar app (`OpenSWSC.app`) with live controller visualizer, profile/binding editor, hardware tuning UI, and permissions onboarding.
   - During MVP v1.0, the physical `REC` button (HID Button `12`) is mapped as a regular programmable button so no hardware control goes unused.

2. **Deferred to Stage 6 (v1.1 / Release Polish):**
   - **On-the-fly macro recording** triggered by the physical `REC` button (`GlobalKeyRecorder` via `CGEventTap`, blinking/solid red `REC` LED workflow, and direct save to the active profile/layer).
   - Built-in starter profile templates (RTS, macOS Productivity, Creative/Timeline), Launch at Login (`SMAppService`), app icon, release DMG packaging, signing/notarization docs, and end-user guide.

## Consequences

### Positive
- Delivers a complete, daily-usable macOS utility (including working macros authored in the UI) much earlier.
- Validates macOS background Input Monitoring and Accessibility behavior in a real `.app` bundle before introducing a global keyboard `CGEventTap`.
- Keeps `MacroDefinition` and `MacroRunner` shared between MVP UI macros and Stage 6 `REC`-recorded macros, avoiding any schema or engine rework.

### Negative / Mitigations
- Full parity with Microsoft's classic hardware `REC` recording arrives in Stage 6 rather than Stage 5.
- **Mitigation:** `Profile` and `MappingEngine` reserve the `REC` button mode (`regularButton` vs `macroRecorder`) and `MacroDefinition` model from Stage 3 onward so Stage 6 slots in additively without breaking existing profile JSON files.
