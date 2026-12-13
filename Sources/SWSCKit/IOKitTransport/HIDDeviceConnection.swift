import Foundation
import IOKit
import IOKit.hid

/// An open Strategic Commander, accessed exclusively through raw HID reports
/// (`IOHIDDeviceRegisterInputReportCallback`, `IOHIDDeviceSetReport`, `IOHIDDeviceGetReport`).
///
/// `IOHIDElement` is deliberately avoided because of the LED descriptor quirks documented in
/// `docs/mssc-hardware-reference.md`, Section 4.2.
///
/// ## Threading and memory safety
///
/// - The device is scheduled on the **main run loop** and the class is `@MainActor`; IOKit
///   callbacks therefore arrive on the main thread and enter the main actor through
///   `MainActor.assumeIsolated` (which traps if that invariant is ever broken).
/// - While open, the connection keeps itself alive through a retained `Unmanaged` context
///   pointer, so IOKit never calls back into a deallocated object. `close()` unregisters all
///   callbacks, unschedules and closes the device, and only then releases that reference.
/// - IOKit removes a callback registration only when the `context` matches the one it was
///   registered with, so unregistering always passes that same pointer (never `nil`).
/// - The input report buffer is a stable heap allocation owned by the connection and freed
///   only after the callback is unregistered.
/// - Always call `close()` (also on `SIGINT`); otherwise the connection is intentionally leaked.
@MainActor
public final class HIDDeviceConnection {
    /// Registry metadata of the device.
    public let info: HIDDeviceInfo
    /// The mode the device was opened with.
    public let mode: HIDOpenMode
    /// `true` once IOKit reported that the device was unplugged.
    public private(set) var isRemoved = false
    /// `true` until `close()` is called.
    public private(set) var isOpen = true

    private let device: IOHIDDevice
    private let inputBuffer: ReportBuffer
    private var retainedSelf: Unmanaged<HIDDeviceConnection>?
    private var inputHandler: (@MainActor (InputReportEvent) -> Void)?
    private var removalHandler: (@MainActor () -> Void)?
    private var isReceivingInput = false
    private var isRemovalCallbackRegistered = false
    private var isScheduled = false

    private init(device: IOHIDDevice, info: HIDDeviceInfo, mode: HIDOpenMode) {
        self.device = device
        self.info = info
        self.mode = mode
        let capacity = max(HardwareConstants.inputReportLength, info.maxInputReportSize ?? 0)
        inputBuffer = ReportBuffer(capacity: capacity)
    }

    /// Opens `discovered` with `IOHIDDeviceOpen` in the given mode and schedules it on the main run loop.
    ///
    /// - Throws: `HIDTransportError.openFailed` with the exact `IOReturn` (for example
    ///   `kIOReturnNotPermitted` or `kIOReturnExclusiveAccess`).
    public static func open(_ discovered: DiscoveredHIDDevice, mode: HIDOpenMode) throws(HIDTransportError)
        -> HIDDeviceConnection
    {
        let code = IOReturnCode(rawValue: IOHIDDeviceOpen(discovered.device, mode.ioOptions))
        guard code.isSuccess else {
            throw HIDTransportError.openFailed(mode: mode, code: code)
        }

        let connection = HIDDeviceConnection(device: discovered.device, info: discovered.info, mode: mode)
        let context = Unmanaged.passRetained(connection)
        connection.retainedSelf = context
        IOHIDDeviceRegisterRemovalCallback(discovered.device, hidRemovalCallback, context.toOpaque())
        connection.isRemovalCallbackRegistered = true
        IOHIDDeviceScheduleWithRunLoop(discovered.device, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        connection.isScheduled = true
        return connection
    }

    /// Called on the main actor when the device is unplugged.
    public func onRemoval(_ handler: @escaping @MainActor () -> Void) {
        removalHandler = handler
    }

    /// Starts delivering Input Reports to `handler` (on the main actor, while the main run loop runs).
    public func startInputReports(_ handler: @escaping @MainActor (InputReportEvent) -> Void) throws(HIDTransportError)
    {
        guard isOpen, let context = retainedSelf else { throw HIDTransportError.connectionClosed }
        inputHandler = handler
        guard !isReceivingInput else { return }
        isReceivingInput = true
        IOHIDDeviceRegisterInputReportCallback(
            device,
            inputBuffer.pointer,
            inputBuffer.capacity,
            hidInputReportCallback,
            context.toOpaque()
        )
    }

    /// Stops delivering Input Reports. Safe to call more than once and after `close()`.
    public func stopInputReports() {
        inputHandler = nil
        guard isReceivingInput else { return }
        isReceivingInput = false
        // Must be the same context as in `startInputReports`, or IOKit keeps the old registration.
        // `retainedSelf` is still set here: `close()` releases it only after this call.
        IOHIDDeviceRegisterInputReportCallback(
            device,
            inputBuffer.pointer,
            inputBuffer.capacity,
            nil,
            retainedSelf?.toOpaque()
        )
    }

    /// Sends a raw report with `IOHIDDeviceSetReport`.
    ///
    /// `bytes[0]` must be the Report ID; it is passed both as the `reportID` parameter and inside
    /// the buffer, as required for numbered reports.
    @discardableResult
    public func setReport(_ bytes: [UInt8], kind: HIDReportKind = .feature) -> IOReturnCode {
        guard isOpen else { return .notOpen }
        guard let reportID = bytes.first else { return .badArgument }
        // `bytes` is non-empty here, so the buffer always has a base address.
        let result: IOReturn? = bytes.withUnsafeBufferPointer { buffer in
            guard let baseAddress = buffer.baseAddress else { return nil }
            return IOHIDDeviceSetReport(device, kind.ioReportType, CFIndex(reportID), baseAddress, buffer.count)
        }
        guard let result else { return .badArgument }
        return IOReturnCode(rawValue: result)
    }

    /// Reads a raw report with `IOHIDDeviceGetReport`. The returned bytes include the Report ID byte.
    public func getReport(kind: HIDReportKind, reportID: UInt8, length: Int) -> Result<[UInt8], HIDTransportError> {
        guard isOpen else { return .failure(.connectionClosed) }
        var buffer = [UInt8](repeating: 0, count: max(1, length))
        buffer[0] = reportID
        var actualLength = CFIndex(buffer.count)
        // `buffer` holds at least one byte, so it always has a base address.
        let result: IOReturn? = buffer.withUnsafeMutableBufferPointer { pointer in
            guard let baseAddress = pointer.baseAddress else { return nil }
            return IOHIDDeviceGetReport(device, kind.ioReportType, CFIndex(reportID), baseAddress, &actualLength)
        }
        let code = result.map { IOReturnCode(rawValue: $0) } ?? .badArgument
        guard code.isSuccess else {
            return .failure(.reportTransferFailed(operation: "GetReport", kind: kind, reportID: reportID, code: code))
        }
        return .success(Array(buffer.prefix(max(0, min(actualLength, buffer.count)))))
    }

    /// Unregisters callbacks, unschedules and closes the device. Safe to call more than once.
    ///
    /// Each step is tracked separately, so a repeated call never unregisters, unschedules,
    /// closes, or releases twice.
    public func close() {
        guard isOpen else { return }
        isOpen = false
        stopInputReports()
        if isRemovalCallbackRegistered {
            isRemovalCallbackRegistered = false
            // Same context as in `open`, so IOKit actually removes the registration.
            IOHIDDeviceRegisterRemovalCallback(device, nil, retainedSelf?.toOpaque())
        }
        removalHandler = nil
        if isScheduled {
            isScheduled = false
            IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        }
        // Close with default options: the open mode (shared or seize) is not repeated here.
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        // Balance `passRetained` last: no IOKit registration refers to this object anymore.
        retainedSelf?.release()
        retainedSelf = nil
    }

    fileprivate func deliverInputReport(bytes: [UInt8], result: IOReturn) {
        guard isOpen, isReceivingInput, let inputHandler else { return }
        inputHandler(InputReportEvent(rawBytes: bytes, receivedAt: .now, result: IOReturnCode(rawValue: result)))
    }

    fileprivate func deliverRemoval() {
        guard isOpen, !isRemoved else { return }
        isRemoved = true
        removalHandler?()
    }
}

/// Stable heap buffer handed to `IOHIDDeviceRegisterInputReportCallback`.
private final class ReportBuffer {
    let pointer: UnsafeMutablePointer<UInt8>
    let capacity: Int

    init(capacity: Int) {
        self.capacity = capacity
        pointer = .allocate(capacity: capacity)
        pointer.initialize(repeating: 0, count: capacity)
    }

    deinit {
        pointer.deinitialize(count: capacity)
        pointer.deallocate()
    }
}

// C callbacks. They are plain global functions (no captures) so they convert to C function pointers.
// The device is scheduled on the main run loop, so these always run on the main thread.

// swiftlint:disable:next function_parameter_count
private func hidInputReportCallback(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    type: IOHIDReportType,
    reportID: UInt32,
    report: UnsafeMutablePointer<UInt8>,
    reportLength: CFIndex
) {
    guard let context else { return }
    let connection = Unmanaged<HIDDeviceConnection>.fromOpaque(context)
    let bytes = Array(UnsafeBufferPointer(start: report, count: max(0, reportLength)))
    MainActor.assumeIsolated {
        connection.takeUnretainedValue().deliverInputReport(bytes: bytes, result: result)
    }
}

private func hidRemovalCallback(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?
) {
    guard let context else { return }
    let connection = Unmanaged<HIDDeviceConnection>.fromOpaque(context)
    MainActor.assumeIsolated {
        connection.takeUnretainedValue().deliverRemoval()
    }
}
