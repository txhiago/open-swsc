import SWSCKit

/// Finds the first Strategic Commander, opens it, and prints actionable errors on failure.
@MainActor
struct DeviceSession {
    let browser: HIDDeviceBrowser
    let connection: HIDDeviceConnection

    enum OpenOutcome {
        case opened(DeviceSession)
        case failed(ProbeExitCode)
    }

    static func open(mode: HIDOpenMode) -> OpenOutcome {
        let access = InputMonitoringAccess.current()
        if let guidance = access.guidance {
            Console.error("note: Input Monitoring access is '\(access.rawValue)'. \(guidance)")
        }

        let browser = HIDDeviceBrowser()
        let devices = browser.devices()
        guard let device = devices.first else {
            browser.close()
            let error = HIDTransportError.deviceNotFound(
                vendorID: HardwareConstants.vendorID,
                productID: HardwareConstants.productID
            )
            Console.error("error: \(error)")
            return .failed(ProbeExitCode(error))
        }
        if devices.count > 1 {
            Console.error("note: \(devices.count) matching devices found; using the first one.")
        }

        do {
            let connection = try HIDDeviceConnection.open(device, mode: mode)
            Console.out("Opened \(device.info.product ?? "device") in \(mode.rawValue) mode (\(mode.ioKitOptionName)).")
            return .opened(DeviceSession(browser: browser, connection: connection))
        } catch {
            browser.close()
            Console.error("error: \(error)")
            return .failed(ProbeExitCode(error))
        }
    }

    func close() {
        connection.close()
        browser.close()
    }

    /// Sends a Feature Report and prints the bytes and the IOReturn.
    @discardableResult
    func sendFeature(_ bytes: [UInt8], label: String) -> IOReturnCode {
        let code = connection.setReport(bytes, kind: .feature)
        Console.out(
            "SetReport feature ID \(bytes.first.map(String.init) ?? "?") [\(label)]: \(HexFormatting.string(bytes)) -> \(code)"
        )
        if !code.isSuccess, let guidance = HIDTransportError.guidance(for: code) {
            Console.error(guidance)
        }
        return code
    }
}
