import Foundation
import SWSCKit

// Mockable seams between `DeviceSessionManager` and the IOKit transport.
// This file must not import IOKit: the live adapter only uses `SWSCKit` types.

/// A matching device that is attached but not necessarily opened.
public struct HIDDeviceCandidate: Equatable, Sendable {
    /// Hot-plug identity, valid until the device is removed.
    public let token: HIDDeviceToken
    /// Registry metadata read at discovery time.
    public let info: HIDDeviceInfo

    public init(token: HIDDeviceToken, info: HIDDeviceInfo) {
        self.token = token
        self.info = info
    }
}

/// Hot-plug monitoring plus opening of individual devices.
@MainActor
public protocol HIDDeviceTransport: AnyObject {
    /// Starts watching for matching devices. Devices already connected are reported through
    /// `onAttached` as well (possibly later, from the main run loop). Each token is reported
    /// attached at most once and removed at most once.
    func startMonitoring(
        onAttached: @escaping @MainActor (HIDDeviceCandidate) -> Void,
        onRemoved: @escaping @MainActor (HIDDeviceToken) -> Void
    ) throws(HIDTransportError)

    /// Stops watching and drops both handlers. Safe to call more than once.
    func stopMonitoring()

    /// Matching devices currently attached, in a stable order (by location ID).
    func attachedDevices() -> [HIDDeviceCandidate]

    /// Opens the attached device `token` in `mode`.
    ///
    /// - Throws: `HIDTransportError.openFailed` with the exact `IOReturn`, or
    ///   `HIDTransportError.deviceRemoved` when `token` is no longer attached.
    func open(_ token: HIDDeviceToken, mode: HIDOpenMode) throws(HIDTransportError) -> any HIDDeviceConnectionProtocol
}

/// An open device, accessed through raw HID reports. Mirrors `HIDDeviceConnection`.
@MainActor
public protocol HIDDeviceConnectionProtocol: AnyObject {
    /// Registry metadata of the device.
    var info: HIDDeviceInfo { get }
    /// The mode the device was opened with.
    var mode: HIDOpenMode { get }

    /// Called on the main actor when the device is unplugged.
    func onRemoval(_ handler: @escaping @MainActor () -> Void)
    /// Starts delivering Input Reports to `handler` on the main actor.
    func startInputReports(_ handler: @escaping @MainActor (InputReportEvent) -> Void) throws(HIDTransportError)
    /// Stops delivering Input Reports. Safe to call more than once and after `close()`.
    func stopInputReports()
    /// Reads a raw report; the returned bytes include the Report ID byte.
    func getReport(kind: HIDReportKind, reportID: UInt8, length: Int) -> Result<[UInt8], HIDTransportError>
    /// Sends a raw report whose first byte is the Report ID.
    @discardableResult
    func setReport(_ bytes: [UInt8], kind: HIDReportKind) -> IOReturnCode
    /// Unregisters callbacks and closes the device. Safe to call more than once.
    func close()
}

extension HIDDeviceConnection: HIDDeviceConnectionProtocol {}

/// The production transport: `HIDHotPlugMonitor` for attach/removal and
/// `HIDDeviceConnection` for each opened device.
@MainActor
public final class LiveHIDDeviceTransport: HIDDeviceTransport {
    private let monitor: HIDHotPlugMonitor

    public init(
        vendorID: Int = HardwareConstants.vendorID,
        productID: Int = HardwareConstants.productID
    ) {
        monitor = HIDHotPlugMonitor(vendorID: vendorID, productID: productID)
    }

    public func startMonitoring(
        onAttached: @escaping @MainActor (HIDDeviceCandidate) -> Void,
        onRemoved: @escaping @MainActor (HIDDeviceToken) -> Void
    ) throws(HIDTransportError) {
        monitor.onDeviceAttached { token, device in
            onAttached(HIDDeviceCandidate(token: token, info: device.info))
        }
        monitor.onDeviceRemoved { token, _ in
            onRemoved(token)
        }
        do {
            try monitor.start()
        } catch {
            // A failed start must not leave the caller's handlers attached.
            clearHandlers()
            throw error
        }
    }

    public func stopMonitoring() {
        monitor.stop()
        clearHandlers()
    }

    private func clearHandlers() {
        monitor.onDeviceAttached(nil)
        monitor.onDeviceRemoved(nil)
    }

    public func attachedDevices() -> [HIDDeviceCandidate] {
        monitor.attachedDevices.map { HIDDeviceCandidate(token: $0.token, info: $0.info) }
    }

    public func open(_ token: HIDDeviceToken, mode: HIDOpenMode) throws(HIDTransportError)
        -> any HIDDeviceConnectionProtocol
    {
        guard let device = monitor.device(for: token) else { throw HIDTransportError.deviceRemoved }
        return try HIDDeviceConnection.open(device, mode: mode)
    }
}
