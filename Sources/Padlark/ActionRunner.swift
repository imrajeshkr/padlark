import AppKit
import PadCore

/// Performs one Action. Called on the performer's queue, so nothing here waits:
/// opening, running Shortcuts and typing all finish elsewhere.
final class ActionRunner {
    private let dock: Dock = CoreDock()
    private let brightness = LevelAction(name: "Brightness", level: DisplayServicesBrightness())
    private let typing = DispatchQueue(label: "local.padlark.typing", qos: .userInitiated)

    /// Text for the indicator. May be called on any thread.
    var onDone: ((String) -> Void)?

    func perform(_ action: Action, codes: KeyCodes) {
        let text = run(action, codes)
        note("action \(action.kind?.rawValue ?? "unknown") \(text == nil ? "failed" : "sent")")
        onDone?(text ?? "\(action.title): not possible")
    }

    /// Returns the indicator text, or nil if the action cannot be performed.
    private func run(_ action: Action, _ codes: KeyCodes) -> String? {
        guard let kind = action.kind else { return nil }
        let value = action.value ?? ""
        switch kind {
        case .none: break
        case .volumeUp: pressMediaKey(0)
        case .volumeDown: pressMediaKey(1)
        case .mute: pressMediaKey(7)
        case .playPause: pressMediaKey(16)
        case .next: pressMediaKey(17)
        case .previous: pressMediaKey(18)
        case .brightnessUp: return brightness.step(1, on: .right)
        case .brightnessDown: return brightness.step(-1, on: .right)
        case .sleepDisplay: sleepDisplay(title: action.title)
        case .missionControl: return dock.send("com.apple.expose.awake") ? action.title : nil
        case .appWindows: return dock.send("com.apple.expose.front.awake") ? action.title : nil
        case .showDesktop: return dock.send("com.apple.showdesktop.awake") ? action.title : nil
        case .screenshot:
            guard let stroke = action.stroke(codes: codes) else { return nil }
            Keyboard.tap(stroke)
            // Space turns the selection into a window picker.
            if action.capture == .window {
                // Not the typing queue: a long text there would delay the Space.
                DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.3) {
                    Keyboard.tap(KeyStroke(49, 0))
                }
            }
        case .openApp, .openFile, .openFolder:
            guard !value.isEmpty, FileManager.default.fileExists(atPath: value) else { return nil }
            open(URL(filePath: value), action.title)
        case .openLink:
            guard let url = linkAddress(value).flatMap(URL.init(string:)) else { return nil }
            open(url, action.title)
        case .typeText:
            guard !value.isEmpty else { return nil }
            typing.async {
                for chunk in typingChunks(value) {
                    if chunk == "\n" { Keyboard.tap(KeyStroke(36, 0)) } else { Keyboard.type(chunk) }
                    usleep(5_000)
                }
            }
        case .runShortcut:
            guard !value.isEmpty, launch("/usr/bin/shortcuts", ["run", "--", value], action.title) else { return nil }
        case .lockScreen, .spotlight, .copy, .cut, .paste, .undo, .redo, .selectAll, .save, .find, .newTab,
             .closeTab, .reopenTab, .nextTab, .previousTab, .newWindow, .closeWindow, .minimiseWindow, .keys:
            guard let stroke = action.stroke(codes: codes) else { return nil }
            Keyboard.tap(stroke)
        }
        return action.title
    }

    /// Letting go of the activation key wakes a sleeping display, so wait for
    /// that first. Gives up after half a minute of holding.
    private func sleepDisplay(title: String, tries: Int = 0) {
        let held = Keyboard.padHeld
        let queue = DispatchQueue.global(qos: .userInitiated)
        if !held {
            queue.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                _ = self?.launch("/usr/bin/pmset", ["displaysleepnow"], title)
            }
        } else if tries < 300 {
            queue.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                self?.sleepDisplay(title: title, tries: tries + 1)
            }
        }
    }

    private func open(_ url: URL, _ title: String) {
        NSWorkspace.shared.open(url, configuration: .init()) { [weak self] _, error in
            if error != nil {
                note("open failed")
                self?.onDone?("\(title) failed")
            }
        }
    }

    /// Starts a program and returns at once; a failure is reported when it ends.
    private func launch(_ path: String, _ arguments: [String], _ title: String) -> Bool {
        let process = Process()
        process.executableURL = URL(filePath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] in
            note("program exit=\($0.terminationStatus)")
            if $0.terminationStatus != 0 { self?.onDone?("\(title) failed") }
        }
        return (try? process.run()) != nil
    }
}

/// The names of the user's Apple Shortcuts. Blocks: call off the main thread.
func shortcutNames() -> [String] {
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/shortcuts")
    process.arguments = ["list"]
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return [] }
    let kill = DispatchWorkItem { process.terminate() }
    DispatchQueue.global().asyncAfter(deadline: .now() + 10, execute: kill)
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    kill.cancel()
    return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init).sorted()
}
