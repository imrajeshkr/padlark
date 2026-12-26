import AppKit

enum Permission: CaseIterable {
    case accessibility, inputMonitoring

    var name: String {
        switch self {
        case .accessibility:
            // What this permission is called from macOS 27.
            if #available(macOS 27, *) { "System & App Protection Override" } else { "Accessibility" }
        case .inputMonitoring: "Input Monitoring"
        }
    }

    var granted: Bool {
        switch self {
        case .accessibility: AXIsProcessTrusted()
        case .inputMonitoring: CGPreflightListenEventAccess()
        }
    }

    /// Adds Padlark to the list in System Settings and shows the system prompt.
    func request() {
        switch self {
        case .accessibility:
            _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        case .inputMonitoring:
            _ = CGRequestListenEventAccess()
        }
    }

    func openSettings() {
        let pane = self == .accessibility ? "Privacy_Accessibility" : "Privacy_ListenEvent"
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }
}
