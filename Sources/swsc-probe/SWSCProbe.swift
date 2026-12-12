import Foundation
import SWSCKit

/// Entry point of the `swsc-probe` hardware validation CLI.
@main
struct SWSCProbe {
    @MainActor
    static func main() {
        // Report a closed output pipe as EPIPE (handled by `Console`) instead of terminating.
        signal(SIGPIPE, SIG_IGN)
        let arguments = Array(CommandLine.arguments.dropFirst())
        let command: ProbeCommand
        do {
            command = try ProbeArgumentParser.parse(arguments)
        } catch {
            Console.error("error: \(error.message)")
            let helpCommand = error.subcommand.map { "swsc-probe \($0.rawValue) --help" } ?? "swsc-probe --help"
            Console.error("Run '\(helpCommand)' for usage.")
            exit(ProbeExitCode.usage.rawValue)
        }

        let code: ProbeExitCode
        switch command {
        case let .help(topic):
            Console.out(ProbeHelp.text(for: topic))
            code = .success
        case let .info(options):
            code = InfoCommand.run(options)
        case let .monitor(options):
            code = MonitorCommand.run(options)
        case let .deadzone(options):
            code = DeadzoneCommand.run(options)
        case let .led(options):
            code = LEDCommand.run(options)
        case let .blink(options):
            code = BlinkCommand.run(options)
        }
        exit(code.rawValue)
    }
}
