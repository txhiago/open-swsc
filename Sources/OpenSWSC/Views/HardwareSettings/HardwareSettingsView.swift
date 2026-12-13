// Root of the Hardware Tuning, Button Debounce, LEDs & Blink, and Transport & Diagnostics settings (Issue #15).
// Preserves the `HardwareSettingsView(model: AppModel)` initializer wired by `MainWindowView.swift`.

import OpenSWSCCore
import SWSCKit
import SWSCRuntime
import SwiftUI

/// Sub-tabs inside the Hardware & LEDs section of the Configuration Window.
enum HardwareSettingsTab: String, CaseIterable, Identifiable {
    case puckAndDebounce = "Puck & Debounce"
    case ledsAndBlink = "LEDs & Blink"
    case transportAndDiagnostics = "Transport & Diagnostics"

    var id: String { rawValue }
}

/// Interactive settings for puck thresholds/deadzones, button debounce, LED policy/blink cadence, and HID transport.
struct HardwareSettingsView: View {
    let model: AppModel

    @State private var selectedTab: HardwareSettingsTab = .puckAndDebounce

    var body: some View {
        VStack(spacing: 0) {
            Picker("Hardware Section", selection: $selectedTab) {
                ForEach(HardwareSettingsTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider()

            Form {
                switch selectedTab {
                case .puckAndDebounce:
                    PuckAndDebounceTabContent(model: model)

                case .ledsAndBlink:
                    LEDSettingsSectionView(
                        ledSettings: model.settings.ledSettings,
                        onCommitLEDSettings: { updatedLEDs in
                            var updated = model.settings
                            updated.ledSettings = updatedLEDs
                            model.updateSettings(updated)
                        },
                        blinkTestControl: { commitPending in
                            LiveBlinkTestObserver(model: model, commitPending: commitPending)
                        },
                        liveStatusContent: {
                            LiveLEDStatusObserver(model: model)
                        }
                    )

                case .transportAndDiagnostics:
                    TransportDiagnosticsSectionView(
                        settings: model.settings,
                        snapshot: model.snapshot,
                        storeLocation: model.storeLocation,
                        storeWarnings: model.storeWarnings,
                        loginItemStatus: model.loginItemStatus,
                        loginItemError: model.loginItemError,
                        diagnosticSummary: { model.diagnosticSummary() },
                        onCommitSettings: { updated in
                            model.updateSettings(updated)
                        },
                        onRetryConnect: {
                            model.retryDeviceConnect()
                        },
                        onToggleLaunchAtLogin: { enabled in
                            model.setLaunchAtLogin(enabled)
                        },
                        onOpenLoginItemsSettings: {
                            model.openLoginItemsSettings()
                        }
                    )
                    .onAppear {
                        model.refreshLoginItemStatus()
                    }
                }
            }
            .formStyle(.grouped)
        }
    }
}

// MARK: - Single-Draft Puck & Debounce Tab

/// Owns one `HardwareTuning` draft shared across `PuckTuningSectionView` and `ButtonDebounceSectionView`
/// so puck and debounce edits never conflict, while keeping live 125 Hz `rawPuck` observation isolated.
private struct PuckAndDebounceTabContent: View {
    let model: AppModel

    @State private var draft: HardwareTuning
    @State private var isDragging = false

    init(model: AppModel) {
        self.model = model
        _draft = State(initialValue: model.selectedProfile?.tuningOverride ?? model.settings.globalTuning)
    }

    private var selectedProfile: Profile? { model.selectedProfile }
    private var isUsingProfileOverride: Bool { selectedProfile?.tuningOverride != nil }
    private var currentTuning: HardwareTuning { selectedProfile?.tuningOverride ?? model.settings.globalTuning }

    private var currentScope: HardwareTuningScope {
        if let profile = selectedProfile, profile.tuningOverride != nil {
            return .profile(profile.id)
        }
        return .global
    }

    var body: some View {
        Group {
            PuckTuningSectionView(
                draft: $draft,
                isUsingProfileOverride: isUsingProfileOverride,
                selectedProfileName: selectedProfile?.name,
                onCommitDraft: commitDraft,
                onEditingChanged: handleDragging,
                onToggleProfileOverride: selectedProfile.map { profile in
                    let profileID = profile.id
                    return { enabled in
                        isDragging = false
                        setProfileOverride(enabled: enabled, for: profileID)
                    }
                },
                onResetDefaults: {
                    isDragging = false
                    draft = .default
                    commitTuning(.default, scope: currentScope)
                },
                onEditPuckBindings: {
                    model.selectControl(.puckXY)
                    model.selectedSection = .controls
                },
                calibrationContent: { activeDraft in
                    LivePuckCalibrationObserver(model: model, tuning: activeDraft)
                },
                curveContent: { activeDraft, curve, axis in
                    LiveResponseCurveObserver(model: model, tuning: activeDraft, curve: curve, axis: axis)
                }
            )

            ButtonDebounceSectionView(
                draft: $draft,
                onCommitDraft: commitDraft,
                onEditingChanged: handleDragging
            )
        }
        .onChange(of: currentScope) { _, _ in
            isDragging = false
            draft = currentTuning
        }
        .onChange(of: currentTuning) { _, newValue in
            guard !isDragging else { return }
            draft = newValue
        }
        .onDisappear {
            if isDragging {
                isDragging = false
                commitDraft()
            }
        }
    }

    private func handleDragging(_ editing: Bool) {
        isDragging = editing
        if !editing {
            commitDraft()
        }
    }

    private func commitDraft() {
        commitTuning(draft, scope: currentScope)
    }

    /// Saves tuning either to a specific profile's active `tuningOverride` (never resurrecting a cleared override
    /// or deleted profile) or to `AppSettings.globalTuning`.
    private func commitTuning(_ tuning: HardwareTuning, scope: HardwareTuningScope) {
        switch scope {
        case let .profile(profileID):
            guard var profile = model.profiles.first(where: { $0.id == profileID }) else { return }
            guard profile.tuningOverride != nil, profile.tuningOverride != tuning else { return }
            profile.tuningOverride = tuning
            model.saveProfile(profile)
        case .global:
            guard model.settings.globalTuning != tuning else { return }
            var updated = model.settings
            updated.globalTuning = tuning
            model.updateSettings(updated)
        }
    }

    private func setProfileOverride(enabled: Bool, for profileID: UUID) {
        guard var profile = model.profiles.first(where: { $0.id == profileID }) else { return }
        if enabled {
            if profile.tuningOverride == nil {
                profile.tuningOverride = model.settings.globalTuning
                model.saveProfile(profile)
                draft = model.settings.globalTuning
            }
        } else if profile.tuningOverride != nil {
            profile.tuningOverride = nil
            model.saveProfile(profile)
            draft = model.settings.globalTuning
        }
    }
}

// MARK: - Isolated Live Snapshot Observers

private struct LivePuckCalibrationObserver: View {
    let model: AppModel
    let tuning: HardwareTuning

    var body: some View {
        LiveAxisCalibrationBars(
            rawPuck: model.snapshot.rawPuck,
            tuning: tuning,
            isConnected: model.snapshot.isConnected
        )
    }
}

private struct LiveResponseCurveObserver: View {
    let model: AppModel
    let tuning: HardwareTuning
    let curve: ResponseCurve
    let axis: PuckPreviewAxis

    var body: some View {
        let raw = model.snapshot.rawPuck
        let sample =
            axis == .xy
            ? (abs(raw.x) >= abs(raw.y) ? raw.x : raw.y)
            : raw.rz
        ResponseCurveChart(
            deadzone: axis == .xy ? tuning.xyContinuousDeadzone : tuning.rzContinuousDeadzone,
            selectedCurve: curve,
            liveRaw: sample,
            isConnected: model.snapshot.isConnected
        )
    }
}

private struct LiveBlinkTestObserver: View {
    let model: AppModel
    let commitPending: () -> Void

    var body: some View {
        let snapshot = model.snapshot
        BlinkTestButtonRow(
            isRunning: snapshot.isRunning,
            isConnected: snapshot.isConnected,
            isPaused: snapshot.isPaused,
            isSuspendedForSleep: snapshot.isSuspendedForSleep,
            isBlinkTestActive: snapshot.isBlinkTestActive,
            isMacroRecordingActive: snapshot.macroRecording.isActive,
            onStartBlinkTest: {
                commitPending()
                model.startBlinkTest()
            },
            onStopBlinkTest: {
                model.stopBlinkTest()
            }
        )
    }
}

private struct LiveLEDStatusObserver: View {
    let model: AppModel

    var body: some View {
        let snapshot = model.snapshot
        LiveLEDStatusRows(
            desiredLEDs: snapshot.desiredLEDs,
            appliedLEDs: snapshot.appliedLEDs,
            desiredBlinkTiming: snapshot.desiredBlinkTiming,
            appliedBlinkTiming: snapshot.appliedBlinkTiming
        )
    }
}
