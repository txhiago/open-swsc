import SWSCKit

/// `swsc-probe info`: permission status, device metadata, open result, optional feature reads.
@MainActor
enum InfoCommand {
    static func run(_ options: InfoOptions) -> ProbeExitCode {
        let access = InputMonitoringAccess.current()
        Console.out("Input Monitoring access: \(access.rawValue)")
        if let guidance = access.guidance {
            Console.out("  \(guidance)")
        }

        let browser = HIDDeviceBrowser()
        defer { browser.close() }
        let devices = browser.devices()
        let vendor = HexFormatting.prefixed(UInt64(HardwareConstants.vendorID), minimumDigits: 4)
        let product = HexFormatting.prefixed(UInt64(HardwareConstants.productID), minimumDigits: 4)
        Console.out("Matching devices (\(vendor):\(product)): \(devices.count)")

        for (index, device) in devices.enumerated() {
            Console.out("Device #\(index):")
            for line in device.info.formattedLines() {
                Console.out("  \(line)")
            }
        }

        guard let device = devices.first else {
            let error = HIDTransportError.deviceNotFound(
                vendorID: HardwareConstants.vendorID,
                productID: HardwareConstants.productID
            )
            Console.error("error: \(error)")
            return ProbeExitCode(error)
        }

        Console.out("Opening device #0 in \(options.openMode.rawValue) mode (\(options.openMode.ioKitOptionName))...")
        let connection: HIDDeviceConnection
        do {
            connection = try HIDDeviceConnection.open(device, mode: options.openMode)
        } catch {
            Console.out("  Open: failed")
            Console.error("error: \(error)")
            return ProbeExitCode(error)
        }
        defer { connection.close() }
        Console.out("  Open: success")

        if options.readFeatures {
            readFeature(connection, reportID: HardwareConstants.ledStateReportID, label: "LED states")
            readFeature(connection, reportID: HardwareConstants.blinkTimingReportID, label: "blink timing")
        }
        return .success
    }

    private static func readFeature(_ connection: HIDDeviceConnection, reportID: UInt8, label: String) {
        let length = max(HardwareConstants.featureReportLength, connection.info.maxFeatureReportSize ?? 0)
        switch connection.getReport(kind: .feature, reportID: reportID, length: length) {
        case let .success(bytes):
            Console.out("  GetReport feature ID \(reportID) (\(label)): \(HexFormatting.string(bytes))")
            if let decoded = decode(bytes, reportID: reportID) {
                Console.out("    decoded: \(decoded)")
            }
        case let .failure(error):
            Console.out("  GetReport feature ID \(reportID) (\(label)): \(error)")
        }
    }

    private static func decode(_ bytes: [UInt8], reportID: UInt8) -> String? {
        if reportID == HardwareConstants.ledStateReportID, let report = try? LEDStateReport(bytes: bytes) {
            return "slot values (0-5 green, 6 REC): " + report.slotValues.map(String.init).joined(separator: " ")
        }
        if reportID == HardwareConstants.blinkTimingReportID,
            let report = try? BlinkTimingReport(bytes: bytes, allowZero: true)
        {
            return "on time \(report.onTime), off time \(report.offTime) (device units)"
        }
        return nil
    }
}
