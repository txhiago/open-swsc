import SWSCKit

/// `swsc-probe blink`: writes Feature Report ID 2 (blink timing) and optionally Feature Report ID 1.
@MainActor
enum BlinkCommand {
    static func run(_ options: BlinkOptions) -> ProbeExitCode {
        let timing: BlinkTimingReport
        let ledReport: LEDStateReport?
        do {
            timing = try BlinkTimingReport(
                onTime: options.onTime, offTime: options.offTime, allowZero: options.allowZero)
            ledReport = try options.led?.report(value: options.mode)
        } catch {
            Console.error("error: \(error)")
            return .usage
        }

        let session: DeviceSession
        switch DeviceSession.open(mode: options.openMode) {
        case let .opened(opened): session = opened
        case let .failed(code): return code
        }
        defer { session.close() }

        if options.allowZero && (options.onTime == 0 || options.offTime == 0) {
            Console.out("warning: sending 0 (HID Null State) because --allow-zero was given.")
        }
        let timingCode = session.sendFeature(timing.bytes, label: "blink on \(timing.onTime), off \(timing.offTime)")
        Console.out("  " + timing.timingDescription)
        guard timingCode.isSuccess else {
            return ProbeExitCode(code: timingCode)
        }

        if let ledReport {
            if ledReport.containsFirmwareRejectedValue {
                Console.out(
                    "note: mode 3 is rejected by the firmware with a USB STALL; the LEDs keep their previous state.")
            }
            let ledCode = session.sendFeature(ledReport.bytes, label: "LED mode \(options.mode)")
            Console.out("  " + ledReport.slotValuesDescription)
            guard ledCode.isSuccess else {
                return ProbeExitCode(code: ledCode)
            }
            Console.out("Run 'swsc-probe led --off' to stop.")
        }
        return .success
    }
}
