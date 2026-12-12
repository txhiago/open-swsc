# AGENTS.md

Entry point and operating guide for AI agents contributing to **open-swsc**.

## 1. Project Overview

**open-swsc** is an open-source, modern macOS utility for the **Microsoft SideWinder Strategic Commander** (abbreviated **MSSC** or **SWSC**), a classic left-hand USB HID controller originally released by Microsoft in 2000 for Real-Time Strategy (RTS) games.

The goal is to restore and modernize the capabilities of the original Microsoft software on current macOS versions without requiring kernel extensions:

- Native macOS application built with **Swift** and **SwiftUI** (Menu Bar presence + modern configuration window).
- User-space USB HID communication via **IOKit** (`IOHIDManager` / `IOHIDDevice`).
- Input synthesis (keyboard shortcuts, macros, mouse/scroll actions) via **CoreGraphics** (`CGEvent`).
- Support for the controller's full hardware feature set: 3-axis puck (`X`, `Y`, `Rz`), 6 programmable buttons, 3 thumb `Shift` modifiers, 3-position profile selector switch, Zoom `+`/`-` rocker, `REC` macro button, and full hardware LED control (green button LEDs, red `REC` LED, and hardware blink timing).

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
| [`README.md`](README.md) | Public overview, goals, status, and links to project docs. |
| [`AGENTS.md`](AGENTS.md) | Operating rules, workflow conventions, and context entry point for AI agents. |
| [`docs/mssc-hardware-reference.md`](docs/mssc-hardware-reference.md) | Hardware specifications, live-captured USB HID descriptor, report layouts, macOS IOKit behavior, and empirical verification checklist for the MSSC/SWSC. |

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
