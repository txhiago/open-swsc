# OpenSWSC User Guide

**OpenSWSC** brings the **Microsoft SideWinder Strategic Commander** (USB `045e:0033`) to modern macOS (14 Sonoma and later) as a native Menu Bar application — no kernel extensions or legacy drivers required.

---

## 1. Requirements

- **macOS 14 (Sonoma)** or later (Apple Silicon or Intel).
- A **Microsoft SideWinder Strategic Commander** connected directly to USB or via a standard USB-A to USB-C adapter/hub.

## 2. Installation

### Option A: From a Release `.dmg` (Recommended)

1. Download `OpenSWSC-<version>-<arch>.dmg` from the [GitHub Releases](https://github.com/txhiago/open-swsc/releases) page.
2. Open the `.dmg` and drag **OpenSWSC.app** into **Applications**.
3. Launch **OpenSWSC** from Applications or Spotlight.
   - Look for the Strategic Commander silhouette icon in your macOS **Menu Bar** (top right of the screen).
   - Because OpenSWSC is a Menu Bar utility (`LSUIElement`), it stays out of your Dock until you open **Open Configuration…**.

> **Ad-hoc signed releases:** GitHub Release builds are ad-hoc signed and not notarized, so macOS Gatekeeper blocks the first launch. Open OpenSWSC once, then click **Open Anyway** in *System Settings > Privacy & Security* (or run `xattr -dr com.apple.quarantine /Applications/OpenSWSC.app` in Terminal). Each ad-hoc build has a new signature, so after an upgrade you may need to turn OpenSWSC off and on again under **Input Monitoring** and **Accessibility** ([Section 3](#3-macos-privacy-permissions)). For Developer ID signing and notarization details, see [`docs/release-and-signing.md`](release-and-signing.md).

### Option B: Building from Source

```sh
git clone https://github.com/txhiago/open-swsc.git
cd open-swsc
./scripts/bundle-app.sh --release
open .build/OpenSWSC.app
```

## 3. macOS Privacy Permissions

OpenSWSC runs completely in user space and needs two standard macOS privacy permissions:

| Permission | Why OpenSWSC Needs It | System Settings Path |
| --- | --- | --- |
| **Input Monitoring** | Read USB HID input reports from the Strategic Commander while another app or game is in front, and capture keystrokes during on-the-fly `REC` macro recording. | *System Settings > Privacy & Security > Input Monitoring* |
| **Accessibility** | Send your mapped keyboard shortcuts, macros, mouse clicks, cursor motion, and scroll events to the frontmost app. | *System Settings > Privacy & Security > Accessibility* |

### Guided Setup

1. Click the OpenSWSC icon in the Menu Bar and choose **Open Configuration…** (or **Permissions Needed…** if a warning badge appears).
2. Open the **Permissions** sidebar section.
3. Click **Request** or **Open System Settings** for **Input Monitoring** and **Accessibility**, then enable **OpenSWSC** in both lists.
4. macOS may prompt you to quit and reopen OpenSWSC after enabling **Input Monitoring** so the permission takes effect.

> **Safety guarantee:** If Accessibility is not granted or is revoked while a control is held, OpenSWSC automatically stops sending press events and releases any held virtual keys or mouse buttons so nothing ever gets stuck.

## 4. Menu Bar Status & Launch at Login

The Menu Bar icon uses a monochrome Strategic Commander silhouette that adapts automatically to macOS Light and Dark Mode:

| Icon State | Meaning |
| --- | --- |
| **Filled silhouette** | Strategic Commander connected and actively mapping. |
| **Outline silhouette** | Waiting for the controller (unplugged or connecting). |
| **Silhouette + `||` badge** | Mapping is paused (controller LEDs are turned off and no keys/clicks are sent). |
| **Silhouette + `REC` ring/dot** | On-the-fly macro recording is active (waiting for target button or capturing keystrokes). |
| **Silhouette + `!` triangle** | Missing permission (Input Monitoring / Accessibility) or USB connection error. |

Click the Menu Bar icon to:

- Check the connected controller, active profile, physical profile switch position (`1`–`3`), and active `Shift` layer.
- Switch or pin a profile manually (or return to **Automatic (Follow Active App)**).
- Toggle **Pause Mapping** (`⌘P`) immediately (or click **Cancel Recording** during an active `REC` session).
- Open **Open Configuration…** (`⌘,`), click **Copy Diagnostics**, or **Quit OpenSWSC** (`⌘Q`, safely releasing all outputs and turning off LEDs if enabled).

### Launch at Login

To start OpenSWSC automatically when you log in to macOS, open **Open Configuration… > Hardware & LEDs > Transport & Diagnostics** and enable **Launch OpenSWSC at Login** (powered by macOS `SMAppService`). If macOS reports *Requires approval*, click **Open Login Items Settings** to allow it under *System Settings > General > Login Items*.

## 5. Controller Layout & Live Visualizer

Open **Open Configuration… > Controls & Profiles** to see the **Live Controller Visualizer** on the left and the **Profile & Binding Editor** on the right:

- **3-Axis Floating Puck (`X`, `Y`, `Rz`):** Slides left/right (`X`), forward/back (`Y`), and twists counter-clockwise/clockwise (`Rz`). The reticle shows live raw and conditioned deflection along with the active deadzone ring.
- **6 Programmable Action Buttons (`Button 1`–`6`):** Arranged in two curved rows of three on the puck, each with a warm **amber** hardware LED.
- **3 Thumb `Shift` Modifiers (`Shift 1`, `Shift 2`, `Shift 3`):** Layer modifiers held with the thumb.
- **3-Position Profile Switch (`1`, `2`, `3`):** Physical hardware slider at the top of the unit. OpenSWSC automatically maps the inverted hardware wire value (`3/2/1`) to the printed positions `1`, `2`, and `3`.
- **Zoom Rocker (`Zoom +`, `Zoom -`):** Two mappable buttons beside the switch.
- **`REC` Button:** Dedicated hardware macro-recording button with a **red** LED (can also be switched to a regular mappable button in global `REC` settings).

Click any control in the visualizer to inspect and edit its binding on the right. Pressed controls highlight in **teal**; the selected control uses your macOS accent color.

## 6. Profiles, Starter Templates, and App Switching

### Built-In Starter Profiles

On first launch (when no profiles exist yet), OpenSWSC creates the **macOS Productivity** starter profile so you can test the controller immediately. From the profile toolbar's **New from Template** menu, you can add any of the three built-in templates at any time:

| Template | Switch 1 | Switch 2 | Switch 3 |
| --- | --- | --- | --- |
| **macOS Productivity** | Editing & app switching (`⌘C`/`⌘V`/`⌘Z`/`⇧⌘Z`, Spotlight, `⌘Tab`; `Shift 1` for Cut/Select All/Save/Find/Tabs; smooth 2D puck scroll & `⇧⌘[`/`⇧⌘]` tab twist) | Mission Control, Spaces (`⌃←/→/↑/↓` discrete puck), Back/Forward, Cycle Windows, Quick Look | Browser & reading (Reload, Location, Prev/Next/Reopen/Close Tab) |
| **RTS Generic** | Control groups `1`–`6` (`Base` recall, `Shift 1` `⌃1`–`⌃6` assign, `Shift 2` `⇧1`–`⇧6` add, `Shift 3` Attack/Stop/Patrol/Hold/Move/Cancel; Arrow-key discrete puck pan & `Tab`/`⇧Tab` twist) | Economy & production (`Build`, `Adv Build`, `Idle Worker`, `Base`, `Rally`, `Tech`; `Shift 1` unit training & upgrades) | Camera bookmarks (`F1`–`F4`, `Shift 1` `⌃F1`–`⌃F4`), Last Event (`Space`), Menu (`F10`) |
| **Creative / Timeline** | Video/audio timeline (`Space`, Split `⌘B`, Undo/Redo, Marker `M`, Delete; `Shift 1` J/K/L transport & Mark In/Out; smooth 2D scroll & `←`/`→` frame-nudge twist) | Canvas & brush tools (Brush, Eraser, Undo/Redo, Eyedropper, Hand hold; continuous middle-mouse drag canvas pan on puck & `[`/`]` brush-size twist) | Review & export (`Space`, Prev/Next Frame, Marker, Save, Export `⌘E`) |

### Automatic Switching & Manual Pinning

- Assign one or more macOS apps (by bundle identifier or via the app picker) to a profile so OpenSWSC activates it automatically whenever that app comes to the front.
- While **OpenSWSC** itself is frontmost, OpenSWSC preserves your last active app's profile by default (`ignoreSelfAppForAutoSwitch`) so you can edit and test live without losing your active profile.
- Pin a profile from the Menu Bar to lock it regardless of the frontmost app; choose **Automatic (Follow Active App)** to resume app-based switching.
- Use **Import...** and **Export...** to back up or share human-readable JSON profiles (stored under `~/Library/Application Support/open-swsc/profiles/`).

## 7. Layers, Bindings, and Macros

### Profile Switch & Shift Layers

Each profile is organized by `(Profile Switch Position 1–3, Shift Layer)`:

- **Classic Mode (default):** 4 Shift states per switch position (`Base`, `Shift 1`, `Shift 2`, `Shift 3`) = **12 layers** per profile.
- **Advanced Multi-Shift Mode:** Enable **Advanced Multi-Shift Combinations** in the layer bar to bind simultaneous thumb combinations (`Shift 1 + 2`, `Shift 1 + 3`, `Shift 2 + 3`, `Shift 1 + 2 + 3`) = **24 layers** per profile.
- **Layer Inheritance:** Unbound buttons on a shifted layer automatically inherit their action from that switch position's `Base` layer. Choose **Disabled** on a shifted layer to explicitly suppress an inherited `Base` action.

### Supported Actions

- **Keyboard Shortcut (`Key Tap`)** and **Key Hold** (with macOS modifiers: `⌘`, `⇧`, `⌥`, `⌃`, `fn`).
- **Multi-Step Macro:** Ordered steps (`Key Down`, `Key Up`, `Key Tap`, `Mouse Click`, `Delay`) with playback modes (**Play Once**, **Repeat While Held**, **Toggle Repeat**) and overlap policies (**Cancel Previous** or **Ignore While Running**).
- **Mouse Click**, **Mouse Hold**, and **Scroll Step**.
- **Puck `X`/`Y` Modes:**
  - *Disabled*
  - *Discrete Directions:* Separate actions for Left, Right, Forward, and Back with configurable engage/release thresholds.
  - *Continuous Scroll:* Smooth 2D scrolling with speed, invert X/Y, and response curve.
  - *Continuous Mouse:* Smooth cursor motion with optional **Hold Mouse Button** while deflected (ideal for middle-mouse viewport or canvas panning).
- **Twist `Rz` Modes:** *Disabled*, *Discrete Directions* (CCW / CW), or *Continuous Scroll*.

## 8. Hardware Calibration & Tuning

Open **Open Configuration… > Hardware & LEDs** to tune signal conditioning globally (or per-profile where overridden):

- **Per-Axis Deadzone & Hysteresis (`X`, `Y`, `Rz`):**
  - The resting puck reports `(0, 0, 0)` on healthy units, but worn springs or heavy hands benefit from a small **Deadzone** (for continuous modes) and **Engage / Release Thresholds** (for discrete directions).
  - Run `swift run swsc-probe deadzone --seconds 10` from Terminal without touching the puck if you want measured baseline recommendations.
- **Response Curves:** Choose **Linear**, **Quadratic** (finer control near center), or **Cubic** (strongest precision near center with steep outer ramp) for continuous puck motion and scrolling.
- **Shift Movement Suppression:** Pressing the thumb `Shift` keys can slightly nudge the floating puck. Set a short suppression window (`0–300 ms`) to ignore incidental puck movement right as `Shift` changes state.
- **Asymmetric Button Debouncing:** Classic 2000-era microswitches often exhibit contact bounce. Tune global `Shift` **Press** and **Release** debounce (`0–150 ms`) and add optional per-button debounce overrides for any of the 12 physical buttons (`Shift` release debounce also prevents accidental layer flicker when releasing `Shift` and an action button together).
- **USB Open Mode (Shared vs Exclusive / Seize):**
  - **Shared (Recommended):** Opens the controller cooperatively alongside macOS `WindowServer` and other utilities without locking it.
  - **Exclusive (Seize):** Claims exclusive HID access (`kIOHIDOptionsTypeSeizeDevice`) if another game or driver interferes with raw controller input.

## 9. Hardware LED Indicators & Blink Cadence

The Strategic Commander has **6 amber button LEDs** (`Button 1`–`6`) and **1 red `REC` LED** controlled via USB HID Feature Reports:

- **Button LED Policies:**
  - **Mapped indicators (default):** Amber LEDs `1`–`6` light solid when the button is bound on the active layer (classic behavior).
  - **Always solid:** Keeps all six amber button LEDs lit solid whenever the controller is active.
  - **Always off:** Keeps amber button LEDs off during normal operation (while still allowing active `REC` macro recording and manual **Test Blink**).
- **Active Macro Blink:** Enable **Blink button LED while its macro is running** (on by default) so a button's amber LED blinks while its macro executes.
- **Blink Cadence:** Both **Blink On Time** and **Blink Off Time** map directly to the controller's hardware timer (`~13.6 ms` per firmware unit, `14–3468 ms` per phase, with **Fast**, **Balanced**, and **Slow** presets). Click **Test Blink** to preview the cadence across all 7 LEDs for 3 seconds.
- **Turn all LEDs off on quit or system sleep:** Enabled by default so your desk stays dark when your Mac sleeps or when you quit OpenSWSC.

## 10. On-the-Fly Macro Recording (`REC` Button)

When **REC Button Mode** is set to **On-the-Fly Macro Recorder** (the default), you can record keyboard macros right from the physical controller while working in any app:

1. **Press `REC`:**
   - All active holds and running macros release cleanly and normal controller output pauses silently.
   - The **red `REC` LED blinks fast** and **amber LEDs `1`–`6` light solid**, signaling OpenSWSC is waiting for a target slot.
2. **Choose the target slot:**
   - Optionally hold `Shift 1`, `Shift 2`, or `Shift 3` (and set the physical profile switch `1`–`3`) to target any shifted layer.
   - Press **`Button 1`–`6`** to lock that slot.
   - The **red `REC` LED turns solid** and **only the chosen button's amber LED blinks fast**.
3. **Type your keyboard sequence:**
   - Every key press and release (including modifier chords) is captured passively across macOS without interfering with the foreground app.
   - Delays between keystrokes are recorded either in **Real-time** (clamped to your configured maximum delay) or as a **Fixed delay** (configurable in the `REC` Inspector).
4. **Press `REC` again to save:**
   - The macro is saved immediately into that profile/layer/button, normal LEDs restore, and pressing the button plays your new macro right away.
   - If the OpenSWSC window is open, a banner shows the saved macro with an **Inspect** button to fine-tune individual steps or delays in the Macro Editor.

### Cancelling & Safety Guarantees

- Press **`REC`** during target selection, press **`Esc`** while recording (if *Cancel on Escape* is enabled), or click **Cancel** in the Menu Bar / window banner to abort without overwriting the existing binding.
- Recording with **zero keystrokes** keeps the existing binding untouched.
- Recording automatically cancels safely on inactivity timeout (default `30 s`), USB disconnect, system sleep, pause, profile switch, or permission loss.
- Both **Input Monitoring** and **Accessibility** must be granted before on-the-fly recording can start.

## 11. Troubleshooting & Diagnostics

### Quick Checklist

- **Controller stays "Waiting for the controller":**
  - Verify the USB cable/adapter is seated firmly and try another USB port.
  - Check *System Settings > Privacy & Security > Input Monitoring* and ensure **OpenSWSC** is enabled (quit and reopen after changing).
- **`kIOReturnNotPermitted` (`0xe00002e2`):**
  - macOS denied HID access. Enable **OpenSWSC** under **Input Monitoring**, quit OpenSWSC completely, and reopen it. If you rebuilt an ad-hoc development copy, toggle the checkbox off and back on (or sign with a persistent local certificate — see [`docs/release-and-signing.md`](release-and-signing.md#3-keeping-macos-tcc-permissions-stable-across-local-rebuilds)).
- **`kIOReturnExclusiveAccess` (`0xe00002c5`):**
  - Another process (a game, HID utility, or `swsc-probe --seize`) holds exclusive access to the controller. Quit that process and click **Retry Connection** in OpenSWSC, or switch OpenSWSC's USB mode to **Shared (Recommended)**.
- **Buttons highlight in the visualizer, but nothing types in other apps:**
  - Enable **OpenSWSC** in *System Settings > Privacy & Security > Accessibility*.
  - Confirm mapping is not **Paused** in the Menu Bar.

### Diagnostics & Hardware Probe

- Click **Copy Diagnostics** in **Hardware & LEDs > Transport & Diagnostics** to copy a redacted status summary (app version, connection state, permissions, active profile/layer, LED state, and warnings) for bug reports.
- For low-level USB HID debugging, see the `swsc-probe` CLI commands in [`README.md`](../README.md#hardware-probe-swsc-probe) and the verified hardware specification in [`docs/mssc-hardware-reference.md`](mssc-hardware-reference.md).
