import Foundation
import IOKit
import IOKit.hid

/// A stable identity for one attached `IOHIDDevice`, valid from its attach until its removal.
///
/// The value is the address of the `IOHIDDevice` object. `HIDHotPlugMonitor` keeps every
/// attached device alive until IOKit reports its removal, so the address cannot be reused by
/// another device while the token is in use. A replugged controller gets a new `IOHIDDevice`
/// object and therefore a new token.
public struct HIDDeviceToken: Hashable, Sendable, CustomStringConvertible {
    public let rawValue: UInt

    public init(rawValue: UInt) {
        self.rawValue = rawValue
    }

    init(_ device: IOHIDDevice) {
        rawValue = UInt(bitPattern: Unmanaged.passUnretained(device).toOpaque())
    }

    public var description: String {
        "HIDDeviceToken(\(HexFormatting.prefixed(UInt64(rawValue), minimumDigits: 1)))"
    }
}

extension DiscoveredHIDDevice {
    /// The hot-plug identity of this device (see `HIDDeviceToken`).
    public var token: HIDDeviceToken {
        HIDDeviceToken(device)
    }
}

/// Watches Strategic Commander attach and removal events through a live `IOHIDManager`.
///
/// Unlike `HIDDeviceBrowser`, which only enumerates, this monitor registers the matching and
/// removal callbacks, schedules the manager on the **main run loop**, and opens it with
/// `IOHIDManagerOpen`. The manager is created with `kIOHIDManagerOptionIndependentDevices`, so
/// it never opens or schedules the matched devices itself: `HIDDeviceConnection` keeps opening
/// each device individually (shared or seize) and reports the exact `IOReturn`.
///
/// Devices that are already connected when `start()` succeeds are reported through the attach
/// handler too, either while `start()` runs or as soon as the main run loop runs.
///
/// ## Lifecycle
///
/// Every `start()` creates a fresh `IOHIDManager`; `stop()` closes it and drops it, so a closed
/// manager is never reopened. Internally the monitor moves through
/// `stopped -> starting -> running -> stopped`:
///
/// - Attach and removal events are delivered while `starting` and `running`, so callbacks that
///   IOKit delivers synchronously from `IOHIDManagerScheduleWithRunLoop` or `IOHIDManagerOpen`
///   are not lost.
/// - A re-entrant `stop()` (for example from the attach handler) while `starting` only moves to
///   `stoppingDuringStart`: no further events are delivered, and the teardown runs once
///   `IOHIDManagerOpen` has returned, so `IOHIDManagerClose` never runs while
///   `IOHIDManagerOpen` is still on the stack.
///
/// ## Threading and memory safety
///
/// - The class is `@MainActor` and the manager is scheduled on `CFRunLoopGetMain()`, so the
///   plain global C callbacks below run on the main thread and enter the main actor through
///   `MainActor.assumeIsolated`.
/// - While starting or running, the monitor keeps itself alive through a retained `Unmanaged`
///   context pointer. The teardown unregisters both callbacks with that **same** pointer (never
///   `nil`), unschedules the manager, closes it when it was opened, and only then releases the
///   reference (exactly once per `start()`).
/// - Always call `stop()`; otherwise the monitor is intentionally leaked while running.
@MainActor
public final class HIDHotPlugMonitor {
    private enum Lifecycle {
        case stopped
        /// Inside `start()`, before `IOHIDManagerOpen` returned.
        case starting
        case running
        /// `stop()` was called while `starting`; the teardown runs when `start()` unwinds.
        case stoppingDuringStart
    }

    public let vendorID: Int
    public let productID: Int

    /// `true` between a successful `start()` and `stop()`.
    public var isRunning: Bool {
        lifecycle == .running
    }

    private var lifecycle: Lifecycle = .stopped
    /// The manager of the current `start()` session; `nil` while stopped.
    private var manager: IOHIDManager?
    private var retainedSelf: Unmanaged<HIDHotPlugMonitor>?
    private var attachHandler: (@MainActor (HIDDeviceToken, DiscoveredHIDDevice) -> Void)?
    private var removalHandler: (@MainActor (HIDDeviceToken, DiscoveredHIDDevice) -> Void)?
    /// Attached devices by token. Holding the `DiscoveredHIDDevice` keeps the `IOHIDDevice`
    /// (and therefore the token's address) alive until its removal.
    private var attached: [HIDDeviceToken: DiscoveredHIDDevice] = [:]

    public init(
        vendorID: Int = HardwareConstants.vendorID,
        productID: Int = HardwareConstants.productID
    ) {
        self.vendorID = vendorID
        self.productID = productID
    }

    /// Called on the main actor for every matching device that appears (including the ones
    /// already connected when monitoring starts). Called at most once per token.
    /// Pass `nil` to drop the handler.
    public func onDeviceAttached(_ handler: (@MainActor (HIDDeviceToken, DiscoveredHIDDevice) -> Void)?) {
        attachHandler = handler
    }

    /// Called on the main actor when an attached matching device is unplugged.
    /// Called at most once per token, and only for tokens reported as attached.
    /// Pass `nil` to drop the handler.
    public func onDeviceRemoved(_ handler: (@MainActor (HIDDeviceToken, DiscoveredHIDDevice) -> Void)?) {
        removalHandler = handler
    }

    /// Currently attached matching devices, sorted by location ID for a stable order.
    public var attachedDevices: [DiscoveredHIDDevice] {
        attached.values.sorted { ($0.info.locationID ?? 0) < ($1.info.locationID ?? 0) }
    }

    /// The attached device with `token`, or `nil` once it was removed (or never seen).
    public func device(for token: HIDDeviceToken) -> DiscoveredHIDDevice? {
        attached[token]
    }

    /// Creates a fresh manager, registers the callbacks, schedules the manager on the main run
    /// loop, and opens it. Does nothing unless stopped (including re-entrant calls).
    ///
    /// When a handler calls `stop()` while `start()` runs, `start()` returns without error once
    /// everything is torn down, and `isRunning` stays `false`.
    ///
    /// - Throws: `HIDTransportError.openFailed(mode: .shared, code:)` with the exact `IOReturn`
    ///   of `IOHIDManagerOpen`. On failure every step is undone before throwing.
    public func start() throws(HIDTransportError) {
        guard lifecycle == .stopped else { return }

        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOHIDManagerOptions.independentDevices.rawValue)
        let matching: [String: Int] = [
            kIOHIDVendorIDKey: vendorID,
            kIOHIDProductIDKey: productID,
        ]
        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)
        self.manager = manager

        let context = Unmanaged.passRetained(self)
        retainedSelf = context
        lifecycle = .starting
        IOHIDManagerRegisterDeviceMatchingCallback(manager, hidHotPlugMatchingCallback, context.toOpaque())
        IOHIDManagerRegisterDeviceRemovalCallback(manager, hidHotPlugRemovalCallback, context.toOpaque())
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)

        let code = IOReturnCode(rawValue: IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone)))
        // `IOHIDManagerOpen` has returned: a deferred `stop()` can now tear down safely.
        let stopRequested = lifecycle == .stoppingDuringStart
        guard code.isSuccess else {
            lifecycle = .stopped
            tearDown(closeManager: false)
            throw HIDTransportError.openFailed(mode: .shared, code: code)
        }
        if stopRequested {
            lifecycle = .stopped
            tearDown(closeManager: true)
            return
        }
        lifecycle = .running
    }

    /// Unregisters both callbacks, unschedules and closes the manager, and forgets the attached
    /// devices (without calling the removal handler). Safe to call more than once, and from a
    /// handler while `start()` runs (the teardown is then deferred until `start()` unwinds).
    public func stop() {
        switch lifecycle {
        case .stopped, .stoppingDuringStart:
            return
        case .starting:
            lifecycle = .stoppingDuringStart
        case .running:
            lifecycle = .stopped
            tearDown(closeManager: true)
        }
    }

    private func tearDown(closeManager: Bool) {
        if let manager {
            // IOKit removes a registration only when the context matches the one it was
            // registered with, so both calls pass the same retained pointer (never `nil`).
            let context = retainedSelf?.toOpaque()
            IOHIDManagerRegisterDeviceMatchingCallback(manager, nil, context)
            IOHIDManagerRegisterDeviceRemovalCallback(manager, nil, context)
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
            if closeManager {
                IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            }
        }
        manager = nil
        attached.removeAll()
        // Balance `passRetained` last: no IOKit registration refers to this object anymore.
        retainedSelf?.release()
        retainedSelf = nil
    }

    private var deliversEvents: Bool {
        lifecycle == .starting || lifecycle == .running
    }

    fileprivate func deliverMatch(_ device: IOHIDDevice) {
        guard deliversEvents else { return }
        let token = HIDDeviceToken(device)
        guard attached[token] == nil else { return }
        let discovered = DiscoveredHIDDevice(device: device)
        attached[token] = discovered
        attachHandler?(token, discovered)
    }

    fileprivate func deliverRemoval(_ device: IOHIDDevice) {
        guard deliversEvents else { return }
        let token = HIDDeviceToken(device)
        guard let discovered = attached.removeValue(forKey: token) else { return }
        removalHandler?(token, discovered)
    }
}

// C callbacks. They are plain global functions (no captures) so they convert to C function pointers.
// The manager is scheduled on the main run loop, so these always run on the main thread.

private func hidHotPlugMatchingCallback(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    device: IOHIDDevice
) {
    guard let context else { return }
    let monitor = Unmanaged<HIDHotPlugMonitor>.fromOpaque(context)
    // `IOHIDDevice` is not `Sendable`, but this callback already runs on the main thread, so the
    // reference never crosses threads.
    nonisolated(unsafe) let device = device
    MainActor.assumeIsolated {
        monitor.takeUnretainedValue().deliverMatch(device)
    }
}

private func hidHotPlugRemovalCallback(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    device: IOHIDDevice
) {
    guard let context else { return }
    let monitor = Unmanaged<HIDHotPlugMonitor>.fromOpaque(context)
    // `IOHIDDevice` is not `Sendable`, but this callback already runs on the main thread, so the
    // reference never crosses threads.
    nonisolated(unsafe) let device = device
    MainActor.assumeIsolated {
        monitor.takeUnretainedValue().deliverRemoval(device)
    }
}
