import Foundation

extension UUID {
    /// Builds a fixture identifier from a hard-coded UUID literal.
    ///
    /// An invalid literal is a test-authoring bug, so it stops the run with a message naming the literal.
    static func fixture(_ literal: String) -> UUID {
        guard let uuid = UUID(uuidString: literal) else {
            preconditionFailure("Invalid fixture UUID literal: \(literal)")
        }
        return uuid
    }
}
