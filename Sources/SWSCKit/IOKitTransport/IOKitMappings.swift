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

    /// Requests Input Monitoring access with `IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)`.
    ///
    /// Returns `true` when access is granted. While the status is not determined yet, macOS may
    /// show its Input Monitoring prompt and adds the app to System Settings > Privacy & Security >
    /// Input Monitoring; once the user has decided, it returns the stored decision without a prompt.
    ///
    /// Call this only from an explicit user action (for example a "Grant Access" button), never at
    /// launch without context and never from automated tests. `SWSCRuntime` reaches it through
    /// `PermissionsMonitor` so it never imports `IOKit` itself.
    public static func request() -> Bool {
        IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
    }
}
