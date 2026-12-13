// Synthetic `#Preview`s for Hardware Settings: pure local state only, no `AppModel`, `ProfileStore`, or USB access.

#if DEBUG
    import OpenSWSCCore
    import SwiftUI
    import SWSCKit
    import SWSCRuntime

    private enum HardwareSettingsPreviewFixtures {
        static let device = HIDDeviceInfo(
            vendorID: 0x045E,
            productID: 0x0033,
            versionNumber: 0x0100,
            manufacturer: "Microsoft",
            product: "SideWinder Strategic Commander",
            transport: "USB",
            locationID: 0x0110_0000,
            maxInputReportSize: 7,
            maxFeatureReportSize: 3,
            reportIntervalMicroseconds: 8_000,
            openedByEventSystem: true
        )

        static let connectedSnapshot = RuntimeSnapshot(
            isRunning: true,
            connectionState: .connected(device),
            openMode: .shared,
            rawPuck: RawPuckValues(x: -242, y: 120, rz: 260),
            conditionedPuck: ConditionedPuckValues(x: -0.31, y: 0.0, rz: 0.14),
            desiredLEDs: LEDPolicyEvaluator.report(from: [.solid, .solid, .fastBlink, .off, .solid, .off, .off]),
            appliedLEDs: LEDPolicyEvaluator.report(from: [.solid, .solid, .fastBlink, .off, .solid, .off, .off]),
            desiredBlinkTiming: LEDSettings.default.blinkTimingReport,
            appliedBlinkTiming: LEDSettings.default.blinkTimingReport
        )

        static let sampleTuning = HardwareTuning(
            xyDiscreteEngage: 260,
            xyDiscreteRelease: 180,
            rzDiscreteEngage: 300,
            rzDiscreteRelease: 200,
            xyContinuousDeadzone: 120,
            rzContinuousDeadzone: 220,
            shiftTransitionPuckSuppressionMs: 120,
            shiftDebounce: .shiftDefault,
            buttonDebounceOverrides: [.shift2: DebounceConfig(pressMs: 0, releaseMs: 45)]
        )

        static let diagnosticText = """
            OpenSWSC 0.1.0 (1)
            Bundle: io.github.txhiago.open-swsc
            Connection: Connected: SideWinder Strategic Commander, open mode: shared
            LEDs desired: slot values (0-5 buttons 1-6, 6 REC): 1 1 2 0 1 0 0
            """
    }

    private struct PuckAndDebouncePreviewHost: View {
        @State private var tuning = HardwareSettingsPreviewFixtures.sampleTuning
        @State private var usingOverride = false

        var body: some View {
            Form {
                PuckTuningSectionView(
                    draft: $tuning,
                    isUsingProfileOverride: usingOverride,
                    selectedProfileName: "Age of Empires",
                    onCommitDraft: {},
                    onEditingChanged: { _ in },
                    onToggleProfileOverride: { usingOverride = $0 },
                    onResetDefaults: { tuning = .default },
                    onEditPuckBindings: {},
                    calibrationContent: { activeTuning in
                        LiveAxisCalibrationBars(
                            rawPuck: HardwareSettingsPreviewFixtures.connectedSnapshot.rawPuck,
                            tuning: activeTuning,
                            isConnected: true
                        )
                    },
                    curveContent: { activeTuning, curve, axis in
                        let raw = HardwareSettingsPreviewFixtures.connectedSnapshot.rawPuck
                        ResponseCurveChart(
                            deadzone: axis == .xy
                                ? activeTuning.xyContinuousDeadzone : activeTuning.rzContinuousDeadzone,
                            selectedCurve: curve,
                            liveRaw: axis == .xy ? raw.x : raw.rz,
                            isConnected: true
                        )
                    }
                )
                ButtonDebounceSectionView(
                    draft: $tuning,
                    onCommitDraft: {},
                    onEditingChanged: { _ in }
                )
            }
            .formStyle(.grouped)
            .frame(width: 660, height: 760)
        }
    }

    private struct LEDSettingsPreviewHost: View {
        @State private var ledSettings = LEDSettings.default
        @State private var isTesting = false

        var body: some View {
            let snapshot = HardwareSettingsPreviewFixtures.connectedSnapshot
            Form {
                LEDSettingsSectionView(
                    ledSettings: ledSettings,
                    onCommitLEDSettings: { ledSettings = $0 },
                    blinkTestControl: { commitPending in
                        BlinkTestButtonRow(
                            isRunning: snapshot.isRunning,
                            isConnected: snapshot.isConnected,
                            isPaused: snapshot.isPaused,
                            isSuspendedForSleep: snapshot.isSuspendedForSleep,
                            isBlinkTestActive: isTesting,
                            onStartBlinkTest: {
                                commitPending()
                                isTesting = true
                            },
                            onStopBlinkTest: { isTesting = false }
                        )
                    },
                    liveStatusContent: {
                        LiveLEDStatusRows(
                            desiredLEDs: snapshot.desiredLEDs,
                            appliedLEDs: snapshot.appliedLEDs,
                            desiredBlinkTiming: ledSettings.blinkTimingReport,
                            appliedBlinkTiming: ledSettings.blinkTimingReport
                        )
                    }
                )
            }
            .formStyle(.grouped)
            .frame(width: 660, height: 640)
        }
    }

    private struct TransportPreviewHost: View {
        @State private var settings = AppSettings.default
        @State private var loginItemStatus: LoginItemStatus = .notRegistered

        var body: some View {
            Form {
                TransportDiagnosticsSectionView(
                    settings: settings,
                    snapshot: HardwareSettingsPreviewFixtures.connectedSnapshot,
                    storeLocation: URL(fileURLWithPath: "/Users/example/Library/Application Support/open-swsc"),
                    storeWarnings: [],
                    loginItemStatus: loginItemStatus,
                    loginItemError: nil,
                    diagnosticSummary: { HardwareSettingsPreviewFixtures.diagnosticText },
                    onCommitSettings: { settings = $0 },
                    onRetryConnect: {},
                    onToggleLaunchAtLogin: { enabled in
                        loginItemStatus = enabled ? .enabled : .notRegistered
                    },
                    onOpenLoginItemsSettings: {}
                )
            }
            .formStyle(.grouped)
            .frame(width: 660, height: 740)
        }
    }

    #Preview("Puck & Debounce (Connected)") {
        PuckAndDebouncePreviewHost()
    }

    #Preview("LEDs & Blink (Dark Mode)") {
        LEDSettingsPreviewHost()
            .preferredColorScheme(.dark)
    }

    #Preview("Transport & Diagnostics") {
        TransportPreviewHost()
    }
#endif
