# open-swsc Profile & Settings JSON Schema (v1)

Specification for the pure Swift domain model (`Sources/SWSCKit/Profiles/`) and on-disk JSON persistence (`ProfileStore`) implemented in Issue `#4` (Stage 3.1).

## 1. Storage Layout

All user configuration lives under standard macOS Application Support (injectable URL in `ProfileStore` for offline unit tests):

```text
~/Library/Application Support/open-swsc/
├── settings.json              # Global AppSettings (schemaVersion: 1)
└── profiles/
    ├── <profile-uuid>.json    # One atomic JSON file per Profile (schemaVersion: 1)
    └── ...
```

### Persistence Guarantees
- **Atomic writes:** Write UTF-8 JSON (pretty-printed, sorted keys for clean diffs) to a sibling temporary file in the same directory and replace atomically so crashes never leave half-written files.
- **Individual import/export:** A single `<profile-uuid>.json` file is directly portable as an exported profile. On import, `ProfileStore` validates the schema and assigns a fresh UUID if a profile with the same ID already exists (or offers replace semantics in the UI).
- **Schema versioning:** Every file carries `"schemaVersion": 1`. Readers reject unknown future versions (`schemaVersion > currentSchemaVersion`) with a typed `ProfileStoreError.unsupportedSchemaVersion` instead of silently dropping data.

## 2. Core Vocabulary

### 2.1 Physical Controls & Layers

| Swift Type | JSON Representation | Values / Semantics |
| --- | --- | --- |
| `PhysicalButton` | String enum (1-based HID mapping `1...12`) | All 12 physical buttons: `"button1"`..`"button6"` (`1...6`), `"zoomIn"` (`7`), `"zoomOut"` (`8`), `"shift1"` (`9`), `"shift2"` (`10`), `"shift3"` (`11`), `"rec"` (`12`). Used by signal conditioning (`ButtonDebouncer`) and `buttonDebounceOverrides`, plus `InputReport.isPressed(_:)` / `pressedPhysicalButtons`. |
| `MappableButton` | String enum (subset of `PhysicalButton`) | Programmable non-modifier buttons: `"button1"`, `"button2"`, `"button3"`, `"button4"`, `"button5"`, `"button6"`, `"zoomIn"`, `"zoomOut"`, `"rec"`. |
| `ProfileSwitchPosition` | Integer (`1`, `2`, `3`) | Printed housing position (`1`, `2`, `3`), mapped from `InputReport.physicalProfilePosition` (`4 - raw`). Never stores raw wire values. |
| `ShiftMask` | Integer bitmask (`0...7`) | Bit `0` = `Shift 1`, Bit `1` = `Shift 2`, Bit `2` = `Shift 3`. Classic 4 layers = `0`, `1`, `2`, `4`; multi-shift combos = `3`, `5`, `6`, `7` ([ADR-0003](adr/0003-shift-layer-bitmask-and-axis-modes.md)). |
| `LayerKey` | String `"p<1..3>-s<0..7>"` (e.g., `"p1-s0"`, `"p2-s1"`, `"p1-s3"`) | Deterministic dictionary key combining `ProfileSwitchPosition` and `ShiftMask`. |
| `LEDMode` | String enum (`rawValue` / wire map) | `"off"` (`0`), `"solid"` (`1`), `"fastBlink"` (`2`). Firmware-rejected wire value `3` is unrepresentable. |

> **Canonical key note:** Encoding `LayerKey` as `"p1-s0"` (switch position `1`, shift mask `0`) keeps JSON objects flat, readable, and deterministic across sorted-key serialization while remaining trivially parseable and validated by `Codable`.

### 2.2 Profile Envelope Types (`Profile`, `Layer`, `ButtonBinding`, `ProfileCollection`)

- **`Profile`:**
  - `schemaVersion: Int` — must equal `1`.
  - `id: UUID` — stable profile identifier.
  - `name: String` — trimmed, non-empty display name.
  - `associatedBundleIDs: [String]` — lowercased, deduplicated macOS app bundle identifiers matched by `ProfileResolver`.
  - `fallbackToBaseLayer: Bool` — profile-level toggle; when `true`, an unbound control (`"none"` or missing key) on a shifted layer (`ShiftMask != 0`) falls back to the same switch position's base layer (`p<N>-s0`). Individual controls opt out of fallback using `"action": { "type": "disabled" }`.
  - `tuningOverride: HardwareTuning?` — optional per-profile override; `nil` inherits `AppSettings.globalTuning`.
  - `defaultAxes: AxisConfig` — profile-wide default axis configuration for `X`/`Y` and `Rz`.
  - `layers: [LayerKey: Layer]` — sparse map of configured layers.
- **`Layer`:**
  - `buttons: [MappableButton: ButtonBinding]` — sparse map of button bindings for this layer.
  - `axesOverride: AxisConfig?` — optional per-layer override for `X`/`Y` and `Rz` (inherits `Profile.defaultAxes` when `nil`).
- **`ButtonBinding`:**
  - `label: String?` — optional short display label shown on the interactive controller visualizer.
  - `action: Action` — action executed by this control.
- **`ProfileCollection`:** in-memory aggregate holding `[Profile]` and `AppSettings`, managed by `ProfileStore`.

### 2.3 Keyboard & Mouse Primitives

- **`KeyCombo`:**
  - `keyCode: UInt16` — macOS virtual key code (`CGKeyCode`, hardware-layout-stable, e.g., `0x00` = ANSI `A`, `0x7B` = Left Arrow).
  - `modifiers: [KeyModifier]` — subset of `"command"`, `"shift"`, `"option"`, `"control"`, `"function"`.
  - `displayHint: String?` — optional human-readable label (e.g., `"⌘S"`) cached for display; synthesis always uses `keyCode` + `modifiers`.
- **`MouseButton`:** `"left"`, `"right"`, `"middle"`, `"button4"`, `"button5"`.

### 2.4 Button Actions (`Action`)

Discriminated union encoded with `"type"`:

| `type` | Fields | Behavior |
| --- | --- | --- |
| `"none"` | *(none)* | Unbound (falls back to base layer if `fallbackToBaseLayer` is enabled on the profile). |
| `"disabled"` | *(none)* | Explicitly absorbs input without falling back to the base layer. |
| `"keyHold"` | `combo: KeyCombo` | Holds modifiers + key while the physical control is held; releases on originating-control release. |
| `"keyTap"` | `combo: KeyCombo` | Sends a complete press+release tap on press edge. |
| `"mouseButtonHold"` | `button: MouseButton` | Holds the mouse button while physical control is held. |
| `"mouseClick"` | `button: MouseButton`, `clickCount: Int` (`1...3`) | Sends single/double/triple click on press edge. |
| `"scrollStep"` | `deltaX: Int`, `deltaY: Int` | Sends one discrete scroll impulse on press edge (useful for `Zoom +/-` or buttons). |
| `"macro"` | `macro: MacroDefinition` | Triggers `MacroRunner` with the embedded macro sequence. |

### 2.5 Macro Model (`MacroDefinition` & `MacroStep`)

Used identically by MVP UI-authored macros (Stage 5) and Stage 6 `REC`-recorded macros ([ADR-0001](adr/0001-mvp-scope-and-rec-phasing.md)):

- `name: String`
- `playbackMode: MacroPlaybackMode` — `"playOnce"`, `"repeatWhileHeld"`, `"toggleRepeat"`
- `overlapPolicy: MacroOverlapPolicy` — `"cancelPrevious"`, `"ignoreWhileRunning"`
- `steps: [MacroStep]`:
  - `{"type": "keyDown", "keyCode": 1, "modifiers": []}`
  - `{"type": "keyUp", "keyCode": 1, "modifiers": []}`
  - `{"type": "keyTap", "combo": { ... }}`
  - `{"type": "mouseClick", "button": "left", "clickCount": 1}`
  - `{"type": "delay", "milliseconds": 50}` (validated `0...60_000`)

### 2.6 Axis Bindings (`AxisConfig`)

Each profile (`defaultAxes`) and optional layer override (`axesOverride`) defines an `AxisConfig` with two fields (`xy` and `rz`):

- **`xy` (`PuckXYBinding`):**
  - `{"type": "disabled"}`
  - `{"type": "discreteDirections", "left": Action?, "right": Action?, "forward": Action?, "back": Action?}`
    *(Sign convention verified in Stage 2: left = `X < 0`, right = `X > 0`, forward = `Y < 0`, back = `Y > 0`.)*
  - `{"type": "continuousScroll", "speed": Double, "invertX": Bool, "invertY": Bool, "curve": ResponseCurve}`
  - `{"type": "continuousMouse", "speed": Double, "invertX": Bool, "invertY": Bool, "curve": ResponseCurve, "holdMouseButton": MouseButton?}`
    *(When `holdMouseButton` is non-nil, e.g. `"middle"` or `"right"`, the runtime holds that button while the puck is deflected, posts button-matched `*MouseDragged` events, and releases the button cleanly when centered.)*
- **`rz` (`TwistBinding`):**
  - `{"type": "disabled"}`
  - `{"type": "discreteDirections", "counterClockwise": Action?, "clockwise": Action?}`
    *(Sign convention verified in Stage 2: CCW = `Rz < 0`, CW = `Rz > 0`.)*
  - `{"type": "continuousScroll", "axis": "vertical" | "horizontal", "speed": Double, "invert": Bool, "curve": ResponseCurve}`
- **`ResponseCurve`:** `"linear"`, `"quadratic"`, `"cubic"`.

## 3. Hardware Tuning & Global Settings

### 3.1 Per-Profile / Global `HardwareTuning`

`DebounceConfig` is a shared `Codable`, `Equatable`, `Sendable` struct `{ "pressMs": Int, "releaseMs": Int }`.

| Field | Default | Valid Range | Rationale (Stage 2 Verified) |
| --- | --- | --- | --- |
| `xyDiscreteEngage` | `260` | `20...500` | Clears verified `-242` thumb-to-puck nudge on `Shift 3`. |
| `xyDiscreteRelease` | `180` | `10...(engage - 1)` | Hysteresis prevents boundary chatter. |
| `rzDiscreteEngage` | `300` | `20...500` | Clears verified `-170...+274` incidental `Rz` during `X`/`Y` circles. |
| `rzDiscreteRelease` | `200` | `10...(engage - 1)` | Hysteresis prevents boundary chatter. |
| `xyContinuousDeadzone` | `120` | `10...450` | Comfortable ergonomic center zone (noise floor is `0`). |
| `rzContinuousDeadzone` | `220` | `10...450` | Absorbs slight hand twist while sliding `X`/`Y`. |
| `shiftTransitionPuckSuppressionMs` | `0` *(opt-in up to `300`, recommended `120` if lowering X/Y deadzone)* | `0...300` | Optionally ignores new puck deflections immediately after a `Shift` change. |
| `shiftDebounce` (`DebounceConfig`) | `pressMs: 0`, `releaseMs: 30` | `0...150` each | Zero press latency; absorbs verified `Shift 2` contact bounce. |
| `buttonDebounceOverrides` (`[PhysicalButton: DebounceConfig]`) | `{}` (empty -> non-Shift default `0 / 0`, Shift default `shiftDebounce`) | `0...150` each | Keyed by `PhysicalButton` (all 12 buttons including `shift1`, `shift2`, `shift3`) so an individual worn switch like `shift2` can be tuned without altering other buttons. |

### 3.2 LED Policy & Blink Cadence (`LEDSettings`)

- `policy` (`LEDPolicy`): `"mappedIndicators"` (default — amber LEDs `1...6` light solid when bound in active layer), `"alwaysOff"`, `"alwaysSolid"`.
- `blinkOnActiveMacro`: `Bool` (default `true` — blinks the originating button's amber LED while a macro is playing).
- `blinkOnMilliseconds`: `Int` (default `400`, valid range `14...3468`) -> quantized to hardware units `UInt8(min(max(Int((Double(ms) / HardwareConstants.blinkTimingUnitMilliseconds).rounded()), 1), 255))` (always `1...255`, never `0`).
- `blinkOffMilliseconds`: `Int` (default `400`, valid range `14...3468`) -> quantized identically to `1...255`.
- `turnOffLEDsOnQuitOrSleep`: `Bool` (default `true` — writes `LEDStateReport.allOff` on app quit and `NSWorkspace.willSleepNotification`).

### 3.3 Global `AppSettings` (`settings.json`)

- `schemaVersion`: `1`
- `defaultProfileID`: `UUID?`
- `hidOpenMode`: `"shared"` (default, verified alongside `WindowServer`) or `"seize"`
- `recButtonMode`: `"macroRecorder"` (Stage 6 default) or `"regularButton"` (MVP v1.0 mode)
- `showAdvancedMultiShiftLayers`: `Bool` (default `false`)
- `ignoreSelfAppForAutoSwitch`: `Bool` (default `true`)
- `launchAtLogin`: `Bool` (default `false`, wired in Stage 6.2)
- `globalTuning`: `HardwareTuning` (inherited by profiles unless a profile specifies an override)
- `ledSettings`: `LEDSettings`
- `macroRecordingSettings`: `MacroRecordingSettings` (optional in legacy schema v1 files; defaults applied when omitted):
  - `delayMode`: `"realTime"` (default) or `"fixed"`
  - `fixedDelayMilliseconds`: `Int` (default `30`, valid range `0...5000`; `0` omits delay steps in `"fixed"` mode)
  - `cancelOnEscape`: `Bool` (default `true` — cancels recording when unmodified `Escape` is pressed)
  - `timeoutSeconds`: `Int` (default `30`, valid range `5...300` — auto-cancels after inactivity)

## 4. Validation Invariants

`ProfileStore` and model initializers enforce these invariants on both decode and save:
1. `schemaVersion == 1` (reject `0` or `> 1` with `ProfileStoreError.unsupportedSchemaVersion`).
2. `xyDiscreteEngage` and `rzDiscreteEngage` are in `20...500`; `xyDiscreteRelease` is in `10...(xyDiscreteEngage - 1)` and `rzDiscreteRelease` is in `10...(rzDiscreteEngage - 1)`; `xyContinuousDeadzone` and `rzContinuousDeadzone` are in `10...450`.
3. All `DebounceConfig` values (`pressMs`, `releaseMs`) are in `0...150 ms`, and `shiftTransitionPuckSuppressionMs` is in `0...300 ms`.
4. `blinkOnMilliseconds` and `blinkOffMilliseconds` are in `14...3468`, and their quantized units always stay within `HardwareConstants.blinkTimingRange` (`1...255`, never `0`).
5. `MacroStep.delay(milliseconds:)` is in `0...60_000`, `MacroRecordingSettings.fixedDelayMilliseconds` is in `0...5_000`, `MacroRecordingSettings.timeoutSeconds` is in `5...300`, and `mouseClick.clickCount` is in `1...3`.
6. Every `LayerKey` string parses cleanly to `ProfileSwitchPosition` (`1...3`) and `ShiftMask` (`0...7`).
7. Profile `name` is trimmed and non-empty; duplicate `associatedBundleIDs` inside a single profile are normalized (lowercased, deduplicated).

## 5. Complete Example Profile JSON

```json
{
  "schemaVersion": 1,
  "id": "8F3C6E7B-9A1D-4F24-9C52-1C942F6E11A0",
  "name": "RTS Generic",
  "associatedBundleIDs": [
    "com.blizzard.starcraft2"
  ],
  "fallbackToBaseLayer": true,
  "tuningOverride": null,
  "defaultAxes": {
    "xy": {
      "type": "discreteDirections",
      "left": { "type": "keyHold", "combo": { "keyCode": 123, "modifiers": [], "displayHint": "←" } },
      "right": { "type": "keyHold", "combo": { "keyCode": 124, "modifiers": [], "displayHint": "→" } },
      "forward": { "type": "keyHold", "combo": { "keyCode": 126, "modifiers": [], "displayHint": "↑" } },
      "back": { "type": "keyHold", "combo": { "keyCode": 125, "modifiers": [], "displayHint": "↓" } }
    },
    "rz": {
      "type": "disabled"
    }
  },
  "layers": {
    "p1-s0": {
      "buttons": {
        "button1": {
          "label": "Group 1",
          "action": { "type": "keyTap", "combo": { "keyCode": 18, "modifiers": [], "displayHint": "1" } }
        },
        "button2": {
          "label": "Attack-Move",
          "action": { "type": "keyTap", "combo": { "keyCode": 0, "modifiers": [], "displayHint": "A" } }
        },
        "zoomIn": {
          "label": "Zoom In",
          "action": { "type": "scrollStep", "deltaX": 0, "deltaY": 3 }
        },
        "zoomOut": {
          "label": "Zoom Out",
          "action": { "type": "scrollStep", "deltaX": 0, "deltaY": -3 }
        }
      },
      "axesOverride": null
    },
    "p1-s1": {
      "buttons": {
        "button1": {
          "label": "Assign Group 1",
          "action": { "type": "keyTap", "combo": { "keyCode": 18, "modifiers": ["control"], "displayHint": "⌃1" } }
        }
      },
      "axesOverride": null
    }
  }
}
```
