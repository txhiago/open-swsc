import Foundation

/// Unbuffered console output, so lines appear immediately even when piped.
///
/// `SIGPIPE` is ignored at startup, so a closed pipe (e.g. `swsc-probe monitor | head -n 5`)
/// surfaces as an `EPIPE` error from the throwing `write(contentsOf:)` instead of killing the
/// process or raising an Objective-C exception. The probe then records it in
/// `isStandardOutputClosed` so long-running commands can stop and close the device cleanly.
@MainActor
enum Console {
    /// `true` once a write to standard output failed (typically because the reader went away).
    private(set) static var isStandardOutputClosed = false

    static func out(_ text: String = "") {
        guard !isStandardOutputClosed else { return }
        do {
            try FileHandle.standardOutput.write(contentsOf: Data((text + "\n").utf8))
        } catch {
            isStandardOutputClosed = true
        }
    }

    static func error(_ text: String) {
        try? FileHandle.standardError.write(contentsOf: Data((text + "\n").utf8))
    }

    /// Formats a floating-point value with a fixed number of decimals.
    nonisolated static func fixed(_ value: Double, decimals: Int = 2) -> String {
        String(format: "%.\(decimals)f", value)
    }

    /// Right-aligns `text` in a column of `width` characters.
    nonisolated static func pad(_ text: String, _ width: Int) -> String {
        text.count >= width ? text : String(repeating: " ", count: width - text.count) + text
    }
}
