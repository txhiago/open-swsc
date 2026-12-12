import IOKit
import IOKit.hid

extension HIDOpenMode {
    /// IOKit open options for `IOHIDDeviceOpen` / `IOHIDDeviceClose`.
    var ioOptions: IOOptionBits {
        switch self {
        case .shared: return IOOptionBits(kIOHIDOptionsTypeNone)
        case .seize: return IOOptionBits(kIOHIDOptionsTypeSeizeDevice)
        }
    }
}

extension HIDReportKind {
    var ioReportType: IOHIDReportType {
        switch self {
        case .input: return kIOHIDReportTypeInput
        case .output: return kIOHIDReportTypeOutput
        case .feature: return kIOHIDReportTypeFeature
        }
    }
}

extension InputMonitoringAccess {
    /// Checks Input Monitoring access with `IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)`.
    /// This never prompts the user.
    public static func current() -> InputMonitoringAccess {
        let access = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)
        if access == kIOHIDAccessTypeGranted {
            return .granted
        }
        if access == kIOHIDAccessTypeDenied {
            return .denied
        }
        return .unknown
    }
}
