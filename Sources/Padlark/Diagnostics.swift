import os

private let diagnostics = Logger(subsystem: "local.padlark.app", category: "diag")

/// One line readable with
/// `log show --last 10m --predicate 'subsystem == "local.padlark.app"'`.
/// Everything passed is public: no typed text, key contents or app names.
func note(_ message: String) {
    diagnostics.notice("\(message, privacy: .public)")
}
