import Foundation

/// Known app CLIs only; command arguments are escaped by the calling feature.
enum RemoteCLICommand {
    static let executables = [
        "maplebar", "/Applications/MapleBar.app/Contents/Helpers/MapleBarCLI",
        "codexbar", "/Applications/CodexBar.app/Contents/Helpers/CodexBarCLI",
    ]

    static func fallback(arguments: [String]) -> String {
        self.executables.flatMap { executable in
            arguments.map { "'\(executable)' \($0)" }
        }.joined(separator: " || ")
    }

    /// Choose once: a failed cost scan must not start a second scan with another CLI.
    static func selected(arguments: String) -> String {
        let branches = self.executables.dropLast().enumerated().map { index, executable in
            "\(index == 0 ? "if" : "elif") command -v '\(executable)' >/dev/null 2>&1; " +
                "then exec '\(executable)' \(arguments); "
        }.joined()
        return branches + "else exec '\(self.executables.last!)' \(arguments); fi"
    }
}
