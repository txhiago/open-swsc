# Microsoft SideWinder Strategic Commander — Hardware & HID Reference

Technical reference for the **Microsoft SideWinder Strategic Commander** (commonly abbreviated **MSSC** or **SWSC**), including live USB HID properties captured directly from a physical unit connected to macOS.

## 1. Device Overview

The Microsoft SideWinder Strategic Commander (released circa 2000) is a left-hand ergonomic USB controller originally designed for Real-Time Strategy (RTS) games on PC, intended to replace keyboard hotkeys and camera panning while the right hand operates a standard mouse.

### Physical Controls

- **3-Axis Floating Puck:** The upper hand-rest slides along the **X** (left/right) and **Y** (forward/back) axes and twists around the **Z** axis (**Rz**, clockwise/counter-clockwise), returning to center mechanically.
- **6 Programmable Action Buttons (Buttons 1–6):** Ergonomically arranged under the fingers, each equipped with a controllable **green LED**.
- **3 Shift Modifier Buttons:** Positioned under the thumb to create modifier layers.
- **3-Position Profile Selector Switch:** Physical sliding switch with positions `1`, `2`, and `3`.
- **Zoom Rocker (`+` / `-`):** Two-way rocker switch typically used for camera zoom.
- **Macro Record Button (`REC`):** Dedicated button with a controllable **red LED**, originally used for on-the-fly macro recording.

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
| `0..9` | 10 bits | **X Axis** | Generic Desktop (`0x01`) / X (`0x30`) | Signed `-512` to `+511` (Physical `0..1023`) |
| `10..19` | 10 bits | **Y Axis** | Generic Desktop (`0x01`) / Y (`0x31`) | Signed `-512` to `+511` (Physical `0..1023`) |
| `20..29` | 10 bits | **Rz Axis** | Generic Desktop (`0x01`) / Rz (`0x35`) | Signed `-512` to `+511` (Physical `0..1023`) |
| `30..31` | 2 bits | *Padding* | Constant | Unused |
| `32..43` | 12 bits | **Buttons 1–12** | Button (`0x09`) / `0x01..0x0C` | 1 bit per button (`0` = released, `1` = pressed). Covers the 6 main buttons, Zoom `+`/`-`, `REC`, and 3 `Shift` buttons. |
| `44..45` | 2 bits | **Profile Selector** | Button (`0x09`) / `0x0D`, `0x0E`, `0x0F` | Array value `1`, `2`, or `3` corresponding to switch positions 1, 2, 3. |
| `46..47` | 2 bits | *Padding* | Constant | Unused |

*Implementation note:* When unpacking the three 10-bit signed axes (`X`, `Y`, `Rz`) manually from raw bytes, sign-extend from bit 9 to produce signed integers in `-512..+511`.

### 4.2 Feature Report — Report ID `1`: LED States (3 bytes total)

Controls all 7 hardware LEDs using HID Feature Reports (`IOHIDDeviceSetReport` with `kIOHIDReportTypeFeature`). Byte `0` is Report ID (`0x01`), followed by 16 bits (2 bytes) of payload:

| Payload Bits | Width | LED Group | HID LED Usages | Logical Range |
| --- | --- | --- | --- | --- |
| `0..11` | 6 × 2 bits | **6 Green Button LEDs** | Generic Indicator (`0x4B`) → Indicator Green (`0x49`) → Usage Multi Mode Indicator (`0x3C`) | `0..2` per LED |
| `12..13` | 1 × 2 bits | **1 Red `REC` LED** | Generic Indicator (`0x4B`) → Indicator Red (`0x48`) → Usage Multi Mode Indicator (`0x3C`) | `0..2` |
| `14..15` | 2 bits | *Padding* | Constant | Unused |

Each 2-bit LED field declares three mode usages from the HID LED Usage Page (`0x08`), in order:

- `0x41` — **Indicator Off**
- `0x3D` — **Indicator On**
- `0x40` — **Indicator Fast Blink** (blinking)

*Firmware quirks & notes:*

- The descriptor encodes `Generic Indicator` (`0x4B`), `Indicator Green` (`0x49`), and `Indicator Red` (`0x48`) using `Usage Minimum` (`0x19`) without a paired `Usage Maximum` (`0x29`) before each `Collection (Logical)` (`0xA1 0x02`). Because strict HID element parsers (`IOHIDElement`) may not bind these usages cleanly, sending raw buffers via `IOHIDDeviceSetReport` is strongly preferred.
- The LED fields are declared as `Feature (Data, Array, Absolute, No Preferred, Null State)` (`0xB1 0x60`) with Logical Minimum `0` and Logical Maximum `2`. The exact wire values (`0/1/2` vs `1/2/3`) and physical LED index ordering must be validated empirically on the connected unit (see Section 6).

### 4.3 Feature Report — Report ID `2`: LED Blink Timing (3 bytes total)

Configures the hardware blink cadence for any LED currently set to the blinking state. Byte `0` is Report ID (`0x02`), followed by 16 bits (2 bytes) of payload:

| Payload Bits | Report Byte | Width | Field | HID Usage | Logical Range |
| --- | --- | --- | --- | --- | --- |
| `0..7` | Byte `1` | 8 bits | **Fast Blink On Time** | LED (`0x08`) / `0x45` | `1..255` |
| `8..15` | Byte `2` | 8 bits | **Fast Blink Off Time** | LED (`0x08`) / `0x46` | `1..255` |

*Firmware quirks & notes:*

- The descriptor specifies Unit `0x1001` (SI Linear: Seconds) with Unit Exponent `0x02` (`55 02`). Under USB HID 1.11 (§6.2.2.7), `Unit Exponent` is a signed 4-bit nibble, so `0x02` literally decodes to `10^+2` (100 s), whereas `10^-2` (10 ms) would be `0x0E`. This is likely a firmware authoring mistake; the real-world tick duration per unit must be timed empirically on the hardware.
- Both fields use `0xB1 0x60` (`Feature (Data, Array, Absolute, No Preferred, Null State)`) with range `1..255`, making `0` out-of-range (Null State). Use raw `IOHIDDeviceSetReport` and avoid passing `0` unless empirically verified.

## 5. macOS Integration Notes

- **No Kernel Driver Needed:** macOS automatically binds `AppleUserUSBHostHIDDevice` to the device. User-space Swift code can enumerate, read, and send Feature Reports directly through `IOKit.hid` (`IOHIDManager` / `IOHIDDevice`).
- **Numbered Report Buffers:** Because the device uses numbered Report IDs (`1` and `2`), pass the Report ID both as the `reportID` parameter and in byte `0` of the 3-byte report buffer passed to `IOHIDDeviceSetReport`.
- **WindowServer Interaction:** In `ioreg`, `WindowServer` opens the device (`DeviceOpenedByEventSystem = Yes`) as a `MultiAxisPointer` / `GameControllerPointer`. During implementation, we should verify whether opening the device with `kIOHIDOptionsTypeNone` suffices or whether `kIOHIDOptionsTypeSeizeDevice` is needed to prevent macOS or other applications from reacting to raw device events simultaneously.
- **macOS Privacy Permissions:**
  - **Input Monitoring** (`IOHIDCheckAccess` / `IOHIDRequestAccess`): Required on modern macOS to read HID input events reliably while the app runs in the background (e.g., as a Menu Bar utility).
  - **Accessibility** (`AXIsProcessTrusted`): Required to synthesize global keyboard shortcuts, macros, and pointer/scroll events via `CGEvent`.

## 6. Pending Empirical Hardware Verification

Before building the full mapping engine, a minimal hardware probe should verify and record the following details back into this document. The `swsc-probe` CLI (see [`README.md`](../README.md#hardware-probe-swsc-probe)) provides the `monitor`, `deadzone`, `led`, `blink`, and `info --seize` commands for these checks:

- [ ] Exact mapping of HID Buttons `1..12` to physical controls (Buttons `1..6`, Zoom `+`, Zoom `-`, `REC`, `Shift 1`, `Shift 2`, `Shift 3`).
- [ ] Physical direction signs for `X`, `Y`, and `Rz` (e.g., whether pushing forward produces negative or positive `Y`, and clockwise twist produces positive or negative `Rz`).
- [ ] Resting center values and typical sensor noise/jitter for `X`, `Y`, and `Rz` (to choose sensible default deadzones).
- [ ] Exact wire encoding for Feature Report ID `1` (`0/1/2` mapping to Off/On/Blink) and physical mapping of the 6 green LED slots to Buttons `1..6`.
- [ ] Real-world timing scale of `Fast Blink On Time` and `Fast Blink Off Time` in Feature Report ID `2`.
- [ ] Behavior of `kIOHIDOptionsTypeNone` vs `kIOHIDOptionsTypeSeizeDevice` with macOS `WindowServer` and foreground apps.
