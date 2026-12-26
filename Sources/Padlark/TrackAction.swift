import AppKit
import PadCore

/// Moves the play position of whatever is playing through the bundled adapter,
/// else of Music or Spotify through AppleScript, on its own queue: a slow player
/// or the permission prompt delays only seeking.
final class TrackSeeker {
    /// One queue and memory for the pad and the island.
    static let shared = TrackSeeker()

    private let secondsPerStep = 5
    private let worker = DispatchQueue(label: "local.padlark.track", qos: .userInitiated)
    private let lock = NSLock()
    private var queue = SeekQueue()
    private var memory = SeekMemory()   // worker queue only

    /// Called on the seek queue with the text for the indicator.
    var onDone: ((String) -> Void)?

    func step(_ count: Int) {
        guard lock.withLock({ queue.add(count * secondsPerStep) }) else { return }
        worker.async { [self] in
            let seconds = lock.withLock { queue.drain() }
            if seconds != 0 { onDone?(seek(by: seconds)) }
        }
    }

    /// To a position chosen on the island, if the item is still the same length.
    func seek(to seconds: Double, duration: Double) {
        worker.async { [self] in
            guard let adapter = MediaAdapter.bundled, let item = adapter.nowPlaying(), item.canSeek,
                  item.duration == duration,
                  let target = memory.jump(item, to: seconds, at: Date().timeIntervalSince1970) else {
                return note("island seek skipped")
            }
            note("island seek ok=\(adapter.seek(to: target))")
        }
    }

    func seek(by seconds: Int) -> String {
        if let adapter = MediaAdapter.bundled, let item = adapter.nowPlaying() {
            guard item.canSeek, let target = memory.target(item, by: seconds, at: Date().timeIntervalSince1970) else {
                return "This one has no position to move"
            }
            let moved = adapter.seek(to: target)
            note("seek adapter ok=\(moved)")
            guard moved, let length = item.duration else { return "Track position failed" }
            return Player.describe("\(Int(target)) \(Int(length))") ?? "Track position moved"
        }
        return Self.script(by: seconds)
    }

    private static func script(by seconds: Int) -> String {
        // Only running players: scripting one that is not installed opens a dialog.
        let running = Player.allCases.filter {
            !NSRunningApplication.runningApplications(withBundleIdentifier: $0.rawValue).isEmpty
        }
        let player = running.count > 1
            ? Player.choose(running.map { ($0, run($0.stateScript).output) }) : running.first
        guard let player else { return "Track position: Music or Spotify only" }
        let result = run(player.seekScript(by: seconds))
        note("seek failed=\(result.failed)")
        if result.failed {
            return result.output.contains("-1743") ? "Allow Padlark under Privacy > Automation" : "Track position failed"
        }
        return Player.describe(result.output) ?? "Nothing is playing"
    }

    private static func run(_ script: String) -> (output: String, failed: Bool) {
        // Backstop for the cases the script's own timeout does not cover.
        runTool("/usr/bin/osascript", ["-e", script], timeout: 10)
    }
}

/// The system's numbers for what the island's buttons do.
enum MediaCommand: Int { case toggle = 2, next = 4, previous = 5 }

/// The mediaremote-adapter in the app bundle, run by the system's perl.
struct MediaAdapter {
    private let script, framework: String

    /// Nil outside the built app.
    static let bundled: MediaAdapter? = {
        guard let script = Bundle.main.url(forResource: "mediaremote-adapter", withExtension: "pl"),
              let framework = Bundle.main.privateFrameworksURL?.appending(path: "MediaRemoteAdapter.framework"),
              FileManager.default.fileExists(atPath: framework.path) else { return nil }
        return MediaAdapter(script: script.path, framework: framework.path)
    }()

    /// A long-running `stream`, not yet started.
    func stream() -> Process {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/perl")
        process.arguments = [script, framework, "stream", "--micros", "--allow-missing-title", "--debounce=200"]
        process.environment = [:]
        return process
    }

    /// Ends streams left behind by a crash: ours, and already orphaned.
    func killStaleStreams() {
        _ = runTool("/usr/bin/pkill", ["-9", "-P", "1", "-f", streamPattern(script: script)], timeout: 3)
    }

    func send(_ command: MediaCommand) -> Bool { !perl(["send", String(command.rawValue)]).failed }

    private func perl(_ arguments: [String]) -> (output: String, failed: Bool) {
        // An empty environment: nothing of ours steers what perl loads.
        runTool("/usr/bin/perl", [script, framework] + arguments, environment: [:], timeout: 3)
    }

    func nowPlaying() -> NowPlaying? {
        // Untitled media counts too, or a paused Music would be moved instead.
        let result = perl(["get", "--no-artwork", "--micros", "--allow-missing-title"])
        return result.failed ? nil : NowPlaying.parse(result.output)
    }

    func seek(to seconds: Double) -> Bool { !perl(["seek", String(Int(seconds * 1_000_000))]).failed }
}

/// Runs a program and returns its standard output, or with a failure its errors.
/// One that hangs is killed: the adapter ignores a polite request to stop.
private func runTool(_ path: String, _ arguments: [String], environment: [String: String]? = nil,
                     timeout: Double) -> (output: String, failed: Bool) {
    let process = Process()
    process.executableURL = URL(filePath: path)
    process.arguments = arguments
    if let environment { process.environment = environment }
    let output = Pipe(), errors = Pipe()
    process.standardOutput = output
    process.standardError = errors
    do { try process.run() } catch { return (error.localizedDescription, true) }
    let hung = DispatchWorkItem { kill(process.processIdentifier, SIGKILL) }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: hung)
    // Both are far smaller than a pipe holds, so reading one after the other cannot stall.
    let data = output.fileHandleForReading.readDataToEndOfFile()
    let problem = errors.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    hung.cancel()
    let failed = process.terminationStatus != 0
    return (String(decoding: failed ? problem : data, as: UTF8.self), failed)
}
