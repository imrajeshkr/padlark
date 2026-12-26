import Foundation
import PadCore

/// Lets one running copy of the app write in a folder. The system drops the lock
/// when that copy ends, however it ends.
enum WriteLock {
    static let name = "writer.lock"
    /// Decided once: what a later copy has loaded is out of date by the time the
    /// first one quits.
    private static var decided: [String: Bool] = [:]

    /// Main thread. Whether this copy may write there.
    static func held(_ folder: URL) -> Bool {
        if let known = decided[folder.path] { return known }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Not passed on to programs the app starts, which could outlive it.
        let file = open(folder.appending(path: name).path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        // Without a file to lock there is nothing to save to either; saving will say so.
        let mine = file < 0 || flock(file, LOCK_EX | LOCK_NB) == 0 || errno != EWOULDBLOCK
        if !mine { close(file) }
        decided[folder.path] = mine
        return mine
    }
}

/// Keeps one value in a file: loads it once, saves it soon after each change, and
/// tries again when saving fails. Main thread.
final class Keeper<Value: Codable> {
    private var file: KeptFile<Value>
    private let retry: TimeInterval
    /// Text for the user, or nil when all is well again.
    var tell: (String?) -> Void = { _ in }
    private(set) var loaded = false
    private var writable = false
    private var loadProblem: String?
    private var unsaved: Value?
    private var pending: DispatchWorkItem?

    init(_ url: URL, retry: TimeInterval = 10) { (file, self.retry) = (KeptFile(url), retry) }

    /// Nil when there is nothing usable stored.
    func load() -> Value? {
        loaded = true
        let folder = file.url.deletingLastPathComponent()
        guard WriteLock.held(folder) else {
            // Even a bad file is the other copy's to move aside.
            loadProblem = "Another copy of Padlark is open, so changes here are not saved."
            tell(loadProblem)
            return (try? Data(contentsOf: file.url)).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
        }
        writable = true
        let stored = file.load()
        loadProblem = stored.problem
        tell(loadProblem)
        return stored.value
    }

    /// Saves within `delay`, which further changes do not put off.
    func keep(_ value: Value, within delay: TimeInterval = 0) {
        guard writable else { return }
        unsaved = value
        if delay == 0 { save() } else if pending == nil { schedule(delay) }
    }

    /// Saves now whatever is not saved yet.
    func save() {
        pending?.cancel()
        pending = nil
        guard let value = unsaved else { return }
        do {
            try file.save(value)
            unsaved = nil
            tell(loadProblem)
        } catch is KeptFile<Value>.Blocked {
            unsaved = nil     // `loadProblem` says so
        } catch {
            tell("Could not save. Trying again.")
            schedule(retry)
        }
    }

    private func schedule(_ delay: TimeInterval) {
        let work = DispatchWorkItem { [weak self] in self?.save() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}
