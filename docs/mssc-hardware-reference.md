# Microsoft SideWinder Strategic Commander — Hardware & HID Reference

Technical reference for the **Microsoft SideWinder Strategic Commander** (commonly abbreviated **MSSC** or **SWSC**), including live USB HID properties captured directly from a physical unit connected to macOS.

> **Verification status:** every item in [Section 6](#6-empirical-hardware-verification) has been verified empirically on a real unit (USB `0x045e:0x0033`, version `0x0051`) on macOS 27.2.1 (Apple Silicon) with `swsc-probe`. Facts marked *verified* below come from those captures; the raw frames are kept as offline fixtures in `Tests/SWSCKitTests/CapturedHardwareFixturesTests.swift`.

## 1. Device Overview

The Microsoft SideWinder Strategic Commander (released circa 2000) is a left-hand ergonomic USB controller originally designed for Real-Time Strategy (RTS) games on PC, intended to replace keyboard hotkeys and camera panning while the right hand operates a standard mouse.

### Physical Controls

- **3-Axis Floating Puck:** The upper hand-rest slides along the **X** (left/right) and **Y** (forward/back) axes and, separately, twists in place around its own vertical axis (**Rz**, clockwise/counter-clockwise) without sliding, returning to center mechanically. *Verified:* all three axes reach the full `-512..+511` range independently (Section 4.1).
- **6 Programmable Action Buttons (Buttons 1–6):** Ergonomically arranged under the fingers, each equipped with a controllable LED. *Verified:* the LEDs light **amber/orange**, even though the HID descriptor declares `Indicator Green` (Section 4.2).
- **3 Shift Modifier Buttons:** Positioned under the thumb to create modifier layers.
- **3-Position Profile Selector Switch:** Physical sliding switch with positions `1`, `2`, and `3`. *Verified:* the position is reported **inverted** on the wire (Section 4.1).
- **Zoom Rocker (`+` / `-`):** Two-way rocker switch typically used for camera zoom.
- **Macro Record Button (`REC`):** Dedicated button with a controllable **red LED** (*verified*), originally used for on-the-fly macro recording.

### Original Software Capabilities (Functional Baseline)

Microsoft's original Windows software (discontinued after the Windows XP era) provided:

- Up to **72 programmable commands** per application profile (6 action buttons × 4 shift layers `[None, Shift 1, Shift 2, Shift 3]` × 3 switch positions), plus optional multi-shift combinations.
- On-the-fly macro recording triggered via the physical `REC` button, with visual feedback via blinking/solid LEDs.
- Axis mapping (`X`, `Y`, `Rz`) to directional keys, camera rotation, or pointer/scroll actions with configurable deadzones.
- Dynamic LED feedback indicating which buttons have active bindings in the currently held shift/profile layer.
- Automatic profile switching based on the active foreground application.

## 2. USB & macOS IOKit Identification

The following metadata was captured directly via `ioreg -c IOHIDDevice -r -l -w 0` from a physical Strategic Commander connected to macOS:

| Property | Value | Notes |
| --- | --- | --- |
| **Manufacturer** | `Microsoft` | USB string descriptor |
| **Product** | `Microsoft SideWinder Strategic Commander` | USB string descriptor |
| **Vendor ID** | `0x045e` (`1118`) | Microsoft Corp. |
| **Product ID** | `0x0033` (`51`) | SideWinder Strategic Commander |
| **Version Number** | `0x0051` (`81`) | Device BCD/version reported by IOKit |
| **Transport** | `USB` | USB 1.1 HID (compatible with USB 2.0/3.x/USB-C hubs) |
| **USB Interface Class / SubClass** | `3` (HID) / `0` | `BootProtocol = 0` |
| **Primary Usage Page / Usage** | `0x01` (Generic Desktop) / `0x00` (Undefined) | Also advertises Usage Page `0x01` / Usage `0x01` (Pointer) |
| **Report Interval** | `8000` µs | 125 Hz polling rate |
| **Max Input Report Size** | `7` bytes | Report ID `1` (1 byte) + 6 bytes payload |
| **Max Feature Report Size** | `3` bytes | Report ID `1` or `2` (1 byte) + 2 bytes payload |
| **Max Output Report Size** | `1` byte | Unused; LEDs are controlled via Feature Reports |
| **macOS Driver Stack** | `AppleUserUSBHostHIDDevice` → `IOHIDInterface` → `AppleUserHIDEventDriver` | Standard built-in macOS DriverKit HID stack (`com.apple.AppleUserHIDDrivers`) |

## 3. Raw USB HID Report Descriptor

Captured verbatim from the connected device's `ReportDescriptor` property (190 bytes):

```text
05 01 09 00 a1 01 85 01 09 01 a1 00 05 01 09 30 09 31 09 35 16 00 fe 26 ff 01
35 00 46 ff 03 75 0a 95 03 81 02 c0 75 01 95 02 81 01 05 09 19 01 29 0c 15 00
25 01 35 00 45 01 75 01 95 0c 81 02 05 09 15 01 25 03 09 0d 09 0e 09 0f 75 02
95 01 81 20 75 01 95 02 81 01 75 02 95 06 15 00 25 02 05 08 19 4b a1 02 19 49
a1 02 09 3c a1 02 09 41 09 3d 09 40 b1 60 c0 c0 c0 75 02 95 01 15 00 25 02 05
08 19 4b a1 02 19 48 a1 02 09 3c a1 02 09 41 09 3d 09 40 b1 60 c0 c0 c0 75 01
95 02 b1 01 85 02 75 08 95 01 15 01 26 ff 00 35 01 46 ff 00 66 01 10 55 02 09
45 b1 60 09 46 b1 60 c0
```

## 4. Decoded HID Reports

### 4.1 Input Report — Report ID `1` (7 bytes total)

Byte `0` is the Report ID (`0x01`). Bytes `1..6` carry a 48-bit little-endian bit-packed payload:

| Payload Bits | Width | Field | HID Usage | Range / Semantics |
| --- | --- | --- | --- | --- |
| `0..9` | 10 bits | **X Axis** | Generic Desktop (`0x01`) / X (`0x30`) | Signed `-512` to `+511` (Physical `0..1023`). *Verified:* left = `-512`, right = `+511`. |
| `10..19` | 10 bits | **Y Axis** | Generic Desktop (`0x01`) / Y (`0x31`) | Signed `-512` to `+511` (Physical `0..1023`). *Verified:* forward (away from the user) = `-512`, back (toward the user) = `+511`. |
| `20..29` | 10 bits | **Rz Axis** | Generic Desktop (`0x01`) / Rz (`0x35`) | Signed `-512` to `+511` (Physical `0..1023`). *Verified:* counter-clockwise twist = `-512`, clockwise twist = `+511`. |
| `30..31` | 2 bits | *Padding* | Constant | Unused |
| `32..43` | 12 bits | **Buttons 1–12** | Button (`0x09`) / `0x01..0x0C` | 1 bit per button (`0` = released, `1` = pressed). *Verified* mapping in [Button map](#button-map-verified). |
| `44..45` | 2 bits | **Profile Selector** | Button (`0x09`) / `0x0D`, `0x0E`, `0x0F` | Array value `1`, `2`, or `3`. *Verified:* **inverted** relative to the printed position (raw `3` = position `1`), see [Profile switch](#profile-switch-verified-inverted). |
| `46..47` | 2 bits | *Padding* | Constant | Unused |

*Implementation note:* When unpacking the three 10-bit signed axes (`X`, `Y`, `Rz`) manually from raw bytes, sign-extend from bit 9 to produce signed integers in `-512..+511`.

#### Button map (verified)

Captured with `swsc-probe monitor --buttons-only --raw` (profile switch in physical position `1`, so byte `6` carries `0x30` in its high nibble):

| HID Button | Mask | Physical Control | Captured Frame |
| --- | --- | --- | --- |
| `1` | `0x001` | Action Button `1` | `01 00 00 00 00 01 30` |
| `2` | `0x002` | Action Button `2` | `01 00 00 00 00 02 30` |
| `3` | `0x004` | Action Button `3` | `01 00 00 00 00 04 30` |
| `4` | `0x008` | Action Button `4` | `01 00 00 00 00 08 30` |
| `5` | `0x010` | Action Button `5` | `01 00 00 00 00 10 30` |
| `6` | `0x020` | Action Button `6` | `01 00 00 00 00 20 30` |
| `7` | `0x040` | Zoom `+` | `01 00 00 00 00 40 30` |
| `8` | `0x080` | Zoom `-` | `01 00 00 00 00 80 30` |
| `9` | `0x100` | `Shift 1` | `01 00 00 00 00 00 31` |
| `10` | `0x200` | `Shift 2` | `01 00 00 00 00 00 32` |
| `11` | `0x400` | `Shift 3` | `01 0e 03 00 00 00 34` (the thumb also nudged the puck to `X = -242`) |
| `12` | `0x800` | `REC` | `01 00 00 00 00 00 38` |

*Notes:*

- **Contact bounce:** on the tested (aged) unit, `Shift 2` produced 3 press/release pulses within ~270 ms for a single press. The future mapping engine should offer optional per-button debouncing.
- **Thumb-to-puck coupling:** pressing a `Shift` button can nudge the puck (`X = -242` above), so axis mappings need a deadzone that tolerates incidental movement while modifiers are held.

#### Axis signs and extremes (verified)

Captured with `swsc-probe monitor --raw` (each axis moved alone to its mechanical stop):

| Movement | Axis Value | Captured Frame |
| --- | --- | --- |
| Slide left | `X = -512` | `01 00 02 00 00 00 30` |
| Slide right | `X = +511` | `01 ff 01 00 00 00 30` |
| Slide forward (away from the user) | `Y = -512` | `01 00 00 08 00 00 30` |
| Slide back (toward the user) | `Y = +511` | `01 00 fc 07 00 00 30` |
| Twist counter-clockwise (in place) | `Rz = -512` | `01 00 00 00 20 00 30` |
| Twist clockwise (in place) | `Rz = +511` | `01 00 00 f0 1f 00 30` |

`Rz` is independent of sliding: a pure twist moves only `Rz`. Sliding the puck in full `X`/`Y` circles produced only small incidental `Rz` values (observed `-170..+274` in shared mode), so `Rz` mappings need their own deadzone.

#### Profile switch (verified, inverted)

The 2-bit profile value is **inverted** relative to the position printed on the housing: `physicalPosition = 4 - rawValue` for `rawValue` in `1...3` (`0` is the HID Null State and was never observed).

| Physical Position | Raw HID Value (bits `44..45`) | Captured Frame (at rest) |
| --- | --- | --- |
| `1` | `3` | `01 00 00 00 00 00 30` |
| `2` | `2` | `01 00 00 00 00 00 20` |
| `3` | `1` | `01 00 00 00 00 00 10` |

`SWSCKit` keeps the raw value in `InputReport.profileSwitch` and exposes the printed position as `InputReport.physicalProfilePosition`.

#### Report timing, rest state, and `GetReport` (verified)

- **Report on change only:** the firmware sends an Input Report only when a control changes; consecutive reports arrive at multiples of `8` ms (125 Hz, matching the `8000` µs report interval).
- **Rest state:** the released puck returns exactly to `(X: 0, Y: 0, Rz: 0)` (`01 00 00 00 00 00 30` with the switch in position `1`). During 5 s at rest the device sent `0` unsolicited reports (`0` jitter), which indicates an internal firmware deadzone.
- **Initial state on open:** `IOHIDDeviceGetReport(kIOHIDReportTypeInput, ID 1)` works on macOS and returns the current state immediately (including the profile switch), without user movement.
- **Deadzone guidance:** resting sensor noise is `0`, so a small noise margin (`2..10`) covers drift. The deadzone that prevents accidental directional shortcuts is a separate, user-configurable ergonomic threshold.

### 4.2 Feature Report — Report ID `1`: LED States (3 bytes total)

Controls all 7 hardware LEDs using HID Feature Reports (`IOHIDDeviceSetReport` with `kIOHIDReportTypeFeature`). Byte `0` is Report ID (`0x01`), followed by 16 bits (2 bytes) of payload:

| Payload Bits | Width | LED Group | HID LED Usages | Logical Range |
| --- | --- | --- | --- | --- |
| `0..11` | 6 × 2 bits | **6 Button LEDs** (amber on the device) | Generic Indicator (`0x4B`) → Indicator Green (`0x49`) → Usage Multi Mode Indicator (`0x3C`) | `0..2` per LED |
| `12..13` | 1 × 2 bits | **1 Red `REC` LED** | Generic Indicator (`0x4B`) → Indicator Red (`0x48`) → Usage Multi Mode Indicator (`0x3C`) | `0..2` |
| `14..15` | 2 bits | *Padding* | Constant | Unused |

Each 2-bit LED field declares three mode usages from the HID LED Usage Page (`0x08`), in order:

- `0x41` — **Indicator Off**
- `0x3D` — **Indicator On**
- `0x40` — **Indicator Fast Blink** (blinking)

#### Wire encoding (verified)

Tested on slot `0` (Button `1`) with `swsc-probe led`:

| Slot Value | Meaning | Sent Frame | `IOHIDDeviceSetReport` Result |
| --- | --- | --- | --- |
| `0` | Off | `01 00 00` | `kIOReturnSuccess` |
| `1` | On (solid) | `01 01 00` | `kIOReturnSuccess` |
| `2` | Fast Blink (cadence from Feature Report ID `2`) | `01 02 00` | `kIOReturnSuccess` |
| `3` | *Invalid* | `01 03 00` | **USB STALL**: `kUSBHostReturnPipeStalled` (`0xe0005000`); the LEDs keep their previous state |

The descriptor order (Off/On/Fast Blink = `0/1/2`) is therefore the real wire encoding. `SWSCKit` still encodes `3` for experiments, flags it via `LEDStateReport.containsFirmwareRejectedValue`, and `swsc-probe` prints actionable guidance for `kUSBHostReturnPipeStalled`.

#### Slot map and colors (verified)

Captured with `swsc-probe led --walk --value 1`, advancing one slot at a time:

| Slot | Payload Bits | Physical LED | Observed Color |
| --- | --- | --- | --- |
| `0` | `0..1` | Action Button `1` | Amber/orange |
| `1` | `2..3` | Action Button `2` | Amber/orange |
| `2` | `4..5` | Action Button `3` | Amber/orange |
| `3` | `6..7` | Action Button `4` | Amber/orange |
| `4` | `8..9` | Action Button `5` | Amber/orange |
| `5` | `10..11` | Action Button `6` | Amber/orange |
| `6` | `12..13` | `REC` | Red |

The button LEDs are amber/orange even though the descriptor declares `Indicator Green` (`0x49`); the `REC` LED matches its `Indicator Red` (`0x48`) usage.

`IOHIDDeviceGetReport(kIOHIDReportTypeFeature, ID 1)` works and returns the current LED state (`01 00 00` with all LEDs off), in both shared and seize mode.

*Firmware quirks & notes:*

- The descriptor encodes `Generic Indicator` (`0x4B`), `Indicator Green` (`0x49`), and `Indicator Red` (`0x48`) using `Usage Minimum` (`0x19`) without a paired `Usage Maximum` (`0x29`) before each `Collection (Logical)` (`0xA1 0x02`). Because strict HID element parsers (`IOHIDElement`) may not bind these usages cleanly, sending raw buffers via `IOHIDDeviceSetReport` is strongly preferred.
- The LED fields are declared as `Feature (Data, Array, Absolute, No Preferred, Null State)` (`0xB1 0x60`) with Logical Minimum `0` and Logical Maximum `2`. The firmware enforces this range: `0/1/2` are accepted and `3` is rejected with a USB STALL (verified above).

### 4.3 Feature Report — Report ID `2`: LED Blink Timing (3 bytes total)

Configures the hardware blink cadence for any LED currently set to the blinking state. Byte `0` is Report ID (`0x02`), followed by 16 bits (2 bytes) of payload:

| Payload Bits | Report Byte | Width | Field | HID Usage | Logical Range |
| --- | --- | --- | --- | --- | --- |
| `0..7` | Byte `1` | 8 bits | **Fast Blink On Time** | LED (`0x08`) / `0x45` | `1..255` |
| `8..15` | Byte `2` | 8 bits | **Fast Blink Off Time** | LED (`0x08`) / `0x46` | `1..255` |

#### Timing scale (verified): ~13.6 ms per unit

Measured frame by frame on a 30 fps video (930 frames, 10 full cycles) of `swsc-probe blink --led 0 --mode 2`:

| Command | Full Cycles Measured | On / Off Phase (average) | Full Cycle | Scale |
| --- | --- | --- | --- | --- |
| `blink --on 50 --off 50` | 6 | ~681 ms / ~681 ms | ~1.36 s | `13.61` ms/unit |
| `blink --on 100 --off 100` | 4 | ~1358 ms / ~1358 ms | ~2.72 s | `13.58` ms/unit |

One unit lasts **~13.6 ms**, so the useful range `1..255` spans **~13.6 ms to ~3.47 s** per phase. `SWSCKit` exposes this as `HardwareConstants.blinkTimingUnitMilliseconds`.

`IOHIDDeviceGetReport(kIOHIDReportTypeFeature, ID 2)` works and returns the last value written (`02 64 64` = `100 / 100` after the `--on 100 --off 100` run), in both shared and seize mode. Whether the value survives unplugging the device was not tested.

*Firmware quirks & notes:*

- The descriptor specifies Unit `0x1001` (SI Linear: Seconds) with Unit Exponent `0x02` (`55 02`). Under USB HID 1.11 (§6.2.2.7), `Unit Exponent` is a signed 4-bit nibble, so `0x02` literally decodes to `10^+2` (100 s), whereas `10^-2` (10 ms) would be `0x0E`. The measured ~13.6 ms per unit matches neither, which confirms a firmware authoring mistake: ignore the descriptor unit and use the measured scale.
- Both fields use `0xB1 0x60` (`Feature (Data, Array, Absolute, No Preferred, Null State)`) with range `1..255`, making `0` out-of-range (Null State). Use raw `IOHIDDeviceSetReport` and avoid passing `0`; its behavior was not tested.

## 5. macOS Integration Notes

- **No Kernel Driver Needed:** macOS automatically binds `AppleUserUSBHostHIDDevice` to the device. User-space Swift code can enumerate, read, and send Feature Reports directly through `IOKit.hid` (`IOHIDManager` / `IOHIDDevice`).
- **Numbered Report Buffers:** Because the device uses numbered Report IDs (`1` and `2`), pass the Report ID both as the `reportID` parameter and in byte `0` of the 3-byte report buffer passed to `IOHIDDeviceSetReport`.
- **WindowServer Interaction (verified):** In `ioreg`, `WindowServer` opens the device (`DeviceOpenedByEventSystem = Yes`) as a `MultiAxisPointer` / `GameControllerPointer`. On macOS 27.2.1 (Apple Silicon), with the event system holding the device:
  - Both `kIOHIDOptionsTypeNone` (shared) and `kIOHIDOptionsTypeSeizeDevice` (seize) open with `kIOReturnSuccess`.
  - Both modes receive Input Reports without errors (`692` and `690` reports, `0` decode errors, `0` failed callbacks) and run `GetReport`/`SetReport` on Feature Reports `1` and `2`.
  - In shared mode, no cursor movement or foreground-app reaction was observed while moving the puck or pressing buttons, so shared mode is sufficient for the probe.
- **`GetReport` support (verified):** `IOHIDDeviceGetReport` works for Input Report ID `1` (current state on open), Feature Report ID `1` (LED state), and Feature Report ID `2` (blink timing).
- **macOS Privacy Permissions:**
  - **Input Monitoring** (`IOHIDCheckAccess` / `IOHIDRequestAccess`): Expected to be required on modern macOS to read HID input events reliably while the app runs in the background (e.g., as a Menu Bar utility). *Verified so far:* with access still undecided (`unknown`), a foreground `swsc-probe` run from Terminal opened the device and read Input Reports in both modes. Background delivery under Input Monitoring is still to be validated with the Menu Bar app.
  - **Accessibility** (`AXIsProcessTrusted`): Required to synthesize global keyboard shortcuts, macros, and pointer/scroll events via `CGEvent`.

## 6. Empirical Hardware Verification

All checks were run with `swsc-probe` (see [`README.md`](../README.md#hardware-probe-swsc-probe)) against a real unit (USB `0x045e:0x0033`, version `0x0051`) on macOS 27.2.1 (Apple Silicon). The captured frames are kept as offline fixtures in `Tests/SWSCKitTests/CapturedHardwareFixturesTests.swift`.

- [x] **Exact mapping of HID Buttons `1..12` to physical controls.** Buttons `1..6` = Action Buttons `1..6`, `7` = Zoom `+`, `8` = Zoom `-`, `9/10/11` = `Shift 1/2/3`, `12` = `REC`. The profile switch is inverted on the wire (position `1/2/3` = raw `3/2/1`). `Shift 2` showed contact bounce (3 pulses in ~270 ms), so optional debouncing is advised. See [Section 4.1](#41-input-report--report-id-1-7-bytes-total).
- [x] **Physical direction signs for `X`, `Y`, and `Rz`.** Left `X = -512`, right `X = +511`; forward `Y = -512`, back `Y = +511`; counter-clockwise twist `Rz = -512`, clockwise twist `Rz = +511`. Each axis reaches its full range independently.
- [x] **Resting center values and typical sensor noise/jitter.** Exact `(0, 0, 0)` at rest with `0` unsolicited reports in 5 s (report-on-change with an internal firmware deadzone). `GetReport` on Input Report ID `1` returns the current state on open. A `2..10` noise margin is enough; the directional deadzone is a separate ergonomic setting.
- [x] **Exact wire encoding for Feature Report ID `1` and physical mapping of the LED slots.** `0` = off, `1` = on, `2` = fast blink (`kIOReturnSuccess`); `3` fails with a USB STALL (`kUSBHostReturnPipeStalled`, `0xe0005000`) and keeps the previous state. Slots `0..5` = Buttons `1..6` (amber/orange, despite the descriptor's `Indicator Green`), slot `6` = `REC` (red). See [Section 4.2](#42-feature-report--report-id-1-led-states-3-bytes-total).
- [x] **Real-world timing scale of `Fast Blink On Time` / `Off Time` in Feature Report ID `2`.** ~13.6 ms per unit (`13.61` ms at `50/50`, `13.58` ms at `100/100`), so `1..255` spans ~13.6 ms to ~3.47 s per phase; the descriptor's Unit Exponent is a firmware bug. `GetReport` returns the last written value. See [Section 4.3](#43-feature-report--report-id-2-led-blink-timing-3-bytes-total).
- [x] **Behavior of `kIOHIDOptionsTypeNone` vs `kIOHIDOptionsTypeSeizeDevice` with macOS `WindowServer` and foreground apps.** Both modes open and work while `WindowServer` holds the device; no cursor or foreground-app reaction was observed in shared mode. See [Section 5](#5-macos-integration-notes).

### Follow-ups for later stages

- Validate background input delivery and the Input Monitoring prompt from the Menu Bar app (the probe ran in the foreground from Terminal with access `unknown`).
- Decide the default per-button debounce and per-axis ergonomic deadzones in the mapping engine design.
- Blink timing value `0` and whether Feature Report ID `2` survives unplugging were not tested.
