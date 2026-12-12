import Foundation
import IOKit
import IOKit.hid

/// Enumerates connected Strategic Commander devices through `IOHIDManager`.
///
/// The manager is used for matching and enumeration only; devices are opened individually by
/// `HIDDeviceConnection` so the exact `IOReturn` of `IOHIDDeviceOpen` can be reported.
/// Enumeration reads the IORegistry and does not open the device.
@MainActor
public final class HIDDeviceBrowser {
    private let manager: IOHIDManager
    private var isClosed = false

    public init(
        vendorID: Int = HardwareConstants.vendorID,
        productID: Int = HardwareConstants.productID
    ) {
        manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching: [String: Int] = [
            kIOHIDVendorIDKey: vendorID,
            kIOHIDProductIDKey: productID,
        ]
        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)
    }

    /// Currently connected matching devices, sorted by location ID for a stable order.
    public func devices() -> [DiscoveredHIDDevice] {
        guard !isClosed, let set = IOHIDManagerCopyDevices(manager) else { return [] }
        let count = CFSetGetCount(set)
        guard count > 0 else { return [] }

        var values = [UnsafeRawPointer?](repeating: nil, count: count)
        values.withUnsafeMutableBufferPointer { buffer in
            CFSetGetValues(set, buffer.baseAddress)
        }
        return values
            .compactMap { $0 }
            .map { DiscoveredHIDDevice(device: Unmanaged<IOHIDDevice>.fromOpaque($0).takeUnretainedValue()) }
            .sorted { ($0.info.locationID ?? 0) < ($1.info.locationID ?? 0) }
    }

    /// Closes the manager. Safe to call more than once.
    public func close() {
        guard !isClosed else { return }
        isClosed = true
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    }
}

/// A connected, not-yet-opened HID device.
@MainActor
public final class DiscoveredHIDDevice {
    let device: IOHIDDevice
    /// Registry metadata read at discovery time.
    public let info: HIDDeviceInfo

    init(device: IOHIDDevice) {
        self.device = device
        info = Self.readInfo(device)
    }

    private static func readInfo(_ device: IOHIDDevice) -> HIDDeviceInfo {
        func property(_ key: String) -> CFTypeRef? {
            IOHIDDeviceGetProperty(device, key as CFString)
        }
        func int(_ key: String) -> Int? {
            (property(key) as? NSNumber)?.intValue
        }
        func string(_ key: String) -> String? {
            property(key) as? String
        }
        func bool(_ key: String) -> Bool? {
            (property(key) as? NSNumber)?.boolValue
        }

        return HIDDeviceInfo(
            vendorID: int(kIOHIDVendorIDKey),
            productID: int(kIOHIDProductIDKey),
            versionNumber: int(kIOHIDVersionNumberKey),
            manufacturer: string(kIOHIDManufacturerKey),
            product: string(kIOHIDProductKey),
            serialNumber: string(kIOHIDSerialNumberKey),
            transport: string(kIOHIDTransportKey),
            locationID: int(kIOHIDLocationIDKey),
            primaryUsagePage: int(kIOHIDPrimaryUsagePageKey),
            primaryUsage: int(kIOHIDPrimaryUsageKey),
            maxInputReportSize: int(kIOHIDMaxInputReportSizeKey),
            maxFeatureReportSize: int(kIOHIDMaxFeatureReportSizeKey),
            maxOutputReportSize: int(kIOHIDMaxOutputReportSizeKey),
            reportIntervalMicroseconds: int(kIOHIDReportIntervalKey),
            openedByEventSystem: bool("DeviceOpenedByEventSystem")
        )
    }
}
