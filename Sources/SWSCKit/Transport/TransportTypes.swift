// Pure transport vocabulary shared by the IOKit layer, the CLI and tests.
// This file must not import IOKit.

/// How the HID device is opened.
public enum HIDOpenMode: String, CaseIterable, Sendable {
    /// `kIOHIDOptionsTypeNone`: shared access; macOS (e.g. `WindowServer`) keeps receiving events.
    case shared
    /// `kIOHIDOptionsTypeSeizeDevice`: exclusive access; other clients stop receiving events.
    case seize

    /// The IOKit option constant this mode maps to.
    public var ioKitOptionName: String {
        switch self {
        case .shared: return "kIOHIDOptionsTypeNone"
        case .seize: return "kIOHIDOptionsTypeSeizeDevice"
        }
    }
}

/// HID report type.
public enum HIDReportKind: String, Sendable {
    case input
    case output
    case feature
}

/// macOS Input Monitoring (`kIOHIDRequestTypeListenEvent`) access status for this process.
public enum InputMonitoringAccess: String, Sendable {
    case granted
    case denied
    /// Not determined yet; macOS may prompt the user on first access.
    case unknown

    /// Actionable guidance for non-granted states, or `nil` when access is granted.
    public var guidance: String? {
        switch self {
        case .granted:
            return nil
        case .denied:
            return "Input Monitoring is denied. Enable your terminal app (Terminal, iTerm, ...) in "
                + "System Settings > Privacy & Security > Input Monitoring, then quit and relaunch the terminal."
        case .unknown:
            return "Input Monitoring has not been decided yet. If opening or reading the device fails, enable your "
                + "terminal app in System Settings > Privacy & Security > Input Monitoring and relaunch it."
        }
    }
}

/// Metadata of a discovered HID device, read from its IOKit registry properties.
public struct HIDDeviceInfo: Equatable, Sendable {
    public var vendorID: Int?
    public var productID: Int?
    public var versionNumber: Int?
    public var manufacturer: String?
    public var product: String?
    public var serialNumber: String?
    public var transport: String?
    public var locationID: Int?
    public var primaryUsagePage: Int?
    public var primaryUsage: Int?
    public var maxInputReportSize: Int?
    public var maxFeatureReportSize: Int?
    public var maxOutputReportSize: Int?
    public var reportIntervalMicroseconds: Int?
    /// `DeviceOpenedByEventSystem`: whether the macOS event system (`WindowServer`) has the device open.
    public var openedByEventSystem: Bool?

    public init(
        vendorID: Int? = nil,
        productID: Int? = nil,
        versionNumber: Int? = nil,
        manufacturer: String? = nil,
        product: String? = nil,
        serialNumber: String? = nil,
        transport: String? = nil,
        locationID: Int? = nil,
        primaryUsagePage: Int? = nil,
        primaryUsage: Int? = nil,
        maxInputReportSize: Int? = nil,
        maxFeatureReportSize: Int? = nil,
        maxOutputReportSize: Int? = nil,
        reportIntervalMicroseconds: Int? = nil,
        openedByEventSystem: Bool? = nil
    ) {
        self.vendorID = vendorID
        self.productID = productID
        self.versionNumber = versionNumber
        self.manufacturer = manufacturer
        self.product = product
        self.serialNumber = serialNumber
        self.transport = transport
        self.locationID = locationID
        self.primaryUsagePage = primaryUsagePage
        self.primaryUsage = primaryUsage
        self.maxInputReportSize = maxInputReportSize
        self.maxFeatureReportSize = maxFeatureReportSize
        self.maxOutputReportSize = maxOutputReportSize
        self.reportIntervalMicroseconds = reportIntervalMicroseconds
        self.openedByEventSystem = openedByEventSystem
    }

    /// Human-readable `label: value` lines; missing properties are shown as `n/a`.
    public func formattedLines() -> [String] {
        func hex(_ value: Int?, digits: Int = 4) -> String {
            guard let value, value >= 0 else { return value.map(String.init) ?? "n/a" }
            return "\(HexFormatting.prefixed(UInt64(value), minimumDigits: digits)) (\(value))"
        }
        func text(_ value: String?) -> String { value ?? "n/a" }
        func number(_ value: Int?) -> String { value.map(String.init) ?? "n/a" }

        return [
            "Product: \(text(product))",
            "Manufacturer: \(text(manufacturer))",
            "Vendor ID: \(hex(vendorID))",
            "Product ID: \(hex(productID))",
            "Version: \(hex(versionNumber))",
            "Serial number: \(text(serialNumber))",
            "Transport: \(text(transport))",
            "Location ID: \(hex(locationID, digits: 8))",
            "Primary usage page / usage: \(hex(primaryUsagePage, digits: 2)) / \(hex(primaryUsage, digits: 2))",
            "Max report sizes (input / feature / output): "
                + "\(number(maxInputReportSize)) / \(number(maxFeatureReportSize)) / \(number(maxOutputReportSize)) bytes",
            "Report interval: \(reportIntervalMicroseconds.map { "\($0) us" } ?? "n/a")",
            "Opened by macOS event system: \(openedByEventSystem.map { $0 ? "yes" : "no" } ?? "n/a")",
        ]
    }
}

/// An `IOReturn` (`kern_return_t`) status code with a symbolic name when known.
public struct IOReturnCode: RawRepresentable, Hashable, Sendable, CustomStringConvertible {
    public let rawValue: Int32

    public init(rawValue: Int32) {
        self.rawValue = rawValue
    }

    private init(_ unsignedValue: UInt32) {
        rawValue = Int32(bitPattern: unsignedValue)
    }

    public static let success = IOReturnCode(rawValue: 0)
    public static let error = IOReturnCode(0xE000_02BC)
    public static let noDevice = IOReturnCode(0xE000_02C0)
    public static let notPrivileged = IOReturnCode(0xE000_02C1)
    public static let badArgument = IOReturnCode(0xE000_02C2)
    public static let exclusiveAccess = IOReturnCode(0xE000_02C5)
    public static let unsupported = IOReturnCode(0xE000_02C7)
    public static let ioError = IOReturnCode(0xE000_02CA)
    public static let notOpen = IOReturnCode(0xE000_02CD)
    public static let busy = IOReturnCode(0xE000_02D5)
    public static let timeout = IOReturnCode(0xE000_02D6)
    public static let notReady = IOReturnCode(0xE000_02D8)
    public static let notAttached = IOReturnCode(0xE000_02D9)
    public static let notPermitted = IOReturnCode(0xE000_02E2)
    public static let overrun = IOReturnCode(0xE000_02E8)
    public static let deviceError = IOReturnCode(0xE000_02E9)
    public static let aborted = IOReturnCode(0xE000_02EB)
    public static let notResponding = IOReturnCode(0xE000_02ED)
    public static let notFound = IOReturnCode(0xE000_02F0)
    /// The USB pipe stalled: the device firmware rejected the request (USB STALL handshake).
    /// Verified on the Strategic Commander when Feature Report ID `1` carries LED value `3`.
    public static let pipeStalled = IOReturnCode(0xE000_5000)

    private static let names: [IOReturnCode: String] = [
        .success: "kIOReturnSuccess",
        .error: "kIOReturnError",
        .noDevice: "kIOReturnNoDevice",
        .notPrivileged: "kIOReturnNotPrivileged",
        .badArgument: "kIOReturnBadArgument",
        .exclusiveAccess: "kIOReturnExclusiveAccess",
        .unsupported: "kIOReturnUnsupported",
        .ioError: "kIOReturnIOError",
        .notOpen: "kIOReturnNotOpen",
        .busy: "kIOReturnBusy",
        .timeout: "kIOReturnTimeout",
        .notReady: "kIOReturnNotReady",
        .notAttached: "kIOReturnNotAttached",
        .notPermitted: "kIOReturnNotPermitted",
        .overrun: "kIOReturnOverrun",
        .deviceError: "kIOReturnDeviceError",
        .aborted: "kIOReturnAborted",
        .notResponding: "kIOReturnNotResponding",
        .notFound: "kIOReturnNotFound",
        .pipeStalled: "kUSBHostReturnPipeStalled",
    ]

    public var isSuccess: Bool { rawValue == 0 }

    /// The symbolic constant name, or `nil` for codes not in the table.
    public var name: String? { Self.names[self] }

    /// The code as unsigned, 8-digit hex (e.g. `0xe00002e2`).
    public var hexValue: String {
        HexFormatting.prefixed(UInt64(UInt32(bitPattern: rawValue)), minimumDigits: 8)
    }

    /// e.g. `kIOReturnNotPermitted (0xe00002e2)`.
    public var description: String {
        "\(name ?? "IOReturn") (\(hexValue))"
    }
}

/// Errors raised by the HID transport layer, with actionable descriptions.
public enum HIDTransportError: Error, Equatable, Sendable {
    /// No device matching the Vendor/Product ID is connected.
    case deviceNotFound(vendorID: Int, productID: Int)
    /// `IOHIDDeviceOpen` failed.
    case openFailed(mode: HIDOpenMode, code: IOReturnCode)
    /// `IOHIDDeviceSetReport` / `IOHIDDeviceGetReport` failed.
    case reportTransferFailed(operation: String, kind: HIDReportKind, reportID: UInt8, code: IOReturnCode)
    /// The operation needs an open device, but the connection is closed.
    case connectionClosed
    /// The device was unplugged.
    case deviceRemoved

    /// The underlying `IOReturn`, when there is one.
    public var code: IOReturnCode? {
        switch self {
        case let .openFailed(_, code), let .reportTransferFailed(_, _, _, code):
            return code
        case .deviceNotFound, .connectionClosed, .deviceRemoved:
            return nil
        }
    }

    /// Extra, actionable guidance for well-known failure codes.
    public static func guidance(for code: IOReturnCode) -> String? {
        switch code {
        case .notPermitted, .notPrivileged:
            return "macOS denied access to the device. Grant Input Monitoring to your terminal app in "
                + "System Settings > Privacy & Security > Input Monitoring, then quit and relaunch the terminal "
                + "and run the command again."
        case .exclusiveAccess:
            return "Another process has exclusive access to the device. Quit other apps or tools that may have "
                + "seized the controller (games, HID utilities, another swsc-probe run with --seize) and retry. "
                + "If you used --seize, also try without it."
        case .noDevice, .notAttached:
            return "The device is no longer available. Check the USB connection and retry."
        case .pipeStalled:
            return "The controller firmware rejected the report with a USB STALL. This usually means a value the "
                + "firmware does not accept, such as LED slot value 3 in Feature Report ID 1 (only 0 = off, "
                + "1 = on, 2 = fast blink are accepted). The device keeps its previous state; resend with a "
                + "supported value."
        default:
            return nil
        }
    }
}

extension HIDTransportError: CustomStringConvertible {
    public var description: String {
        var text: String
        switch self {
        case let .deviceNotFound(vendorID, productID):
            text =
                "No Strategic Commander found (USB \(HexFormatting.prefixed(UInt64(vendorID), minimumDigits: 4)):"
                + "\(HexFormatting.prefixed(UInt64(productID), minimumDigits: 4))). Check that it is plugged in."
        case let .openFailed(mode, code):
            text = "Failed to open the device in \(mode.rawValue) mode (\(mode.ioKitOptionName)): \(code)."
        case let .reportTransferFailed(operation, kind, reportID, code):
            text = "\(operation) failed for \(kind.rawValue) report ID \(reportID): \(code)."
        case .connectionClosed:
            text = "The device connection is closed."
        case .deviceRemoved:
            text = "The device was disconnected."
        }
        if let code, let guidance = Self.guidance(for: code) {
            text += "\n" + guidance
        }
        return text
    }
}

/// One Input Report delivered by the transport layer.
public struct InputReportEvent: Sendable {
    /// The bytes exactly as delivered by IOKit (including the Report ID byte).
    public let rawBytes: [UInt8]
    /// Monotonic arrival time.
    public let receivedAt: ContinuousClock.Instant
    /// The `IOReturn` passed to the report callback.
    public let result: IOReturnCode
    /// What this event carries. Events whose callback `result` is not `kIOReturnSuccess` are
    /// never decoded: IOKit may hand over an empty buffer or the stale bytes of the previous
    /// report (for example with `kIOReturnAborted` on teardown or `kIOReturnOverrun`).
    public let outcome: Outcome

    /// Classification of a single input report callback.
    public enum Outcome: Equatable, Sendable {
        /// The callback succeeded and the bytes decoded into a report.
        case report(InputReport)
        /// The callback succeeded but the bytes are not a valid Input Report ID 1.
        case undecodable(ReportError)
        /// The callback reported a failure status; the buffer must not be used.
        case transportError(IOReturnCode)
    }

    public init(rawBytes: [UInt8], receivedAt: ContinuousClock.Instant, result: IOReturnCode) {
        self.rawBytes = rawBytes
        self.receivedAt = receivedAt
        self.result = result
        if !result.isSuccess {
            outcome = .transportError(result)
        } else {
            do {
                outcome = .report(try InputReport(bytes: rawBytes))
            } catch {
                outcome = .undecodable(error)
            }
        }
    }

    /// The decoded report, or `nil` for undecodable reports and failed callbacks.
    public var report: InputReport? {
        if case let .report(report) = outcome { return report }
        return nil
    }
}
