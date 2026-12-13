// Global keyboard event capture via a passive `CGEventTap` for Stage 6 on-the-fly `REC` recording.
// Source of truth: `docs/architecture.md` (Sections 2 & 7) and ADR-0001.
// Confined to `SWSCRuntime/System/`; never imported by `SWSCKit` or touched by offline tests.

import CoreGraphics
import Foundation
import SWSCKit

/// Failures when starting live global keyboard capture.
public enum GlobalKeyRecorderError: Error, Equatable, Sendable, CustomStringConvertible {
    /// `CGEvent.tapCreate` returned `nil` (typically missing Input Monitoring / Accessibility permission,
    /// or TCC has not yet picked up a newly granted permission until the app relaunches).
    case eventTapCreationFailed
    /// `CFMachPortCreateRunLoopSource` returned `nil`.
    case runLoopSourceCreationFailed

    public var description: String {
        switch self {
        case .eventTapCreationFailed:
            return
                "Could not create the macOS keyboard event tap. Verify Input Monitoring and Accessibility access for OpenSWSC (relaunch OpenSWSC if you just granted permission)."
        case .runLoopSourceCreationFailed:
            return "Could not attach the macOS keyboard event tap to the main run loop."
        }
    }
}

/// Captures system-wide keyboard key-down and key-up events during on-the-fly macro recording.
///
/// `LiveGlobalKeyRecorder` installs a passive `.listenOnly` `CGEventTap` on the main run loop;
/// automated tests inject a fake conforming to this protocol and never install a live tap.
@MainActor
public protocol GlobalKeyRecording: AnyObject {
    /// `true` while keyboard events are actively being captured.
    var isRecording: Bool { get }
    /// Called on the main actor for each captured key-down or key-up event.
    var onKeyEvent: (@MainActor (CapturedKeyEvent) -> Void)? { get set }
    /// Called on the main actor when macOS temporarily disables the tap (e.g. timeout) and it is re-enabled.
    var onTapDisabled: (@MainActor () -> Void)? { get set }
    /// Starts global keyboard capture. Idempotent when already recording.
    func start() throws(GlobalKeyRecorderError)
    /// Stops capture and tears down the event tap. Idempotent when stopped.
    func stop()
}

/// Production `GlobalKeyRecording` backed by a passive `.listenOnly` `CGEventTap` scheduled on `CFRunLoopGetMain()`.
///
/// ## Threading and memory safety
/// - Scheduled strictly on the main run loop (`.commonModes`), so the C callback always runs on the main
///   thread and hops via `MainActor.assumeIsolated`.
/// - Retains `self` via `Unmanaged.passRetained` while running; `stop()` disables the tap, removes its
///   run loop source, invalidates the `CFMachPort`, and releases the retained reference last.
/// - Passive `.listenOnly` observation never blocks or delays the user's keyboard even if the process stalls.
@MainActor
public final class LiveGlobalKeyRecorder: GlobalKeyRecording {
    public private(set) var isRecording = false
    public var onKeyEvent: (@MainActor (CapturedKeyEvent) -> Void)?
    public var onTapDisabled: (@MainActor () -> Void)?

    private let now: @MainActor () -> ContinuousClock.Instant
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var retainedSelf: Unmanaged<LiveGlobalKeyRecorder>?

    public init(now: @escaping @MainActor () -> ContinuousClock.Instant = { ContinuousClock.now }) {
        self.now = now
    }

    public func start() throws(GlobalKeyRecorderError) {
        guard !isRecording else { return }

        let mask =
            (CGEventMask(1) << CGEventType.keyDown.rawValue)
            | (CGEventMask(1) << CGEventType.keyUp.rawValue)
        let context = Unmanaged.passRetained(self)

        guard
            let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .listenOnly,
                eventsOfInterest: mask,
                callback: globalKeyRecorderCallback,
                userInfo: context.toOpaque()
            )
        else {
            context.release()
            throw .eventTapCreationFailed
        }

        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            context.release()
            throw .runLoopSourceCreationFailed
        }

        eventTap = tap
        runLoopSource = source
        retainedSelf = context
        isRecording = true

        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    public func stop() {
        guard isRecording else { return }
        isRecording = false

        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        if let tap = eventTap {
            CFMachPortInvalidate(tap)
        }

        runLoopSource = nil
        eventTap = nil
        // Release last: the mach port is invalidated and removed from the run loop, so no callback can run.
        retainedSelf?.release()
        retainedSelf = nil
    }

    // MARK: - Pure CoreGraphics mapping (unit-tested offline)

    /// Extracts canonical `KeyModifier` flags from `CGEventFlags`.
    public nonisolated static func keyModifiers(from flags: CGEventFlags) -> [KeyModifier] {
        var result: [KeyModifier] = []
        if flags.contains(.maskCommand) { result.append(.command) }
        if flags.contains(.maskShift) { result.append(.shift) }
        if flags.contains(.maskAlternate) { result.append(.option) }
        if flags.contains(.maskControl) { result.append(.control) }
        if flags.contains(.maskSecondaryFn) { result.append(.function) }
        return result
    }

    /// Converts raw `CGEvent` keyboard fields into a pure `CapturedKeyEvent`, or `nil` for non-key events
    /// or out-of-range virtual key codes.
    public nonisolated static func capturedEvent(
        type: CGEventType,
        keyCode: Int64,
        flags: CGEventFlags,
        isAutoRepeat: Int64,
        at instant: ContinuousClock.Instant
    ) -> CapturedKeyEvent? {
        let kind: CapturedKeyEvent.Kind
        switch type {
        case .keyDown:
            kind = .keyDown
        case .keyUp:
            kind = .keyUp
        default:
            return nil
        }
        guard let virtualKey = UInt16(exactly: keyCode) else { return nil }
        return CapturedKeyEvent(
            kind: kind,
            keyCode: virtualKey,
            modifiers: keyModifiers(from: flags),
            isAutoRepeat: isAutoRepeat != 0,
            instant: instant
        )
    }

    // MARK: - Callback delivery

    fileprivate func deliverEvent(type: CGEventType, keyCode: Int64, flags: CGEventFlags, isAutoRepeat: Int64) {
        guard isRecording else { return }
        guard
            let captured = Self.capturedEvent(
                type: type,
                keyCode: keyCode,
                flags: flags,
                isAutoRepeat: isAutoRepeat,
                at: now()
            )
        else {
            return
        }
        onKeyEvent?(captured)
    }

    fileprivate func handleTapDisabled() {
        guard isRecording, let tap = eventTap else { return }
        CGEvent.tapEnable(tap: tap, enable: true)
        onTapDisabled?()
    }
}

/// Plain global C callback (no captures) scheduled on `CFRunLoopGetMain()`.
private func globalKeyRecorderCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let recorder = Unmanaged<LiveGlobalKeyRecorder>.fromOpaque(userInfo)

    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        MainActor.assumeIsolated {
            recorder.takeUnretainedValue().handleTapDisabled()
        }
        return Unmanaged.passUnretained(event)
    }

    if type == .keyDown || type == .keyUp {
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let isAutoRepeat = event.getIntegerValueField(.keyboardEventAutorepeat)
        let flags = event.flags
        MainActor.assumeIsolated {
            recorder.takeUnretainedValue().deliverEvent(
                type: type,
                keyCode: keyCode,
                flags: flags,
                isAutoRepeat: isAutoRepeat
            )
        }
    }

    return Unmanaged.passUnretained(event)
}
