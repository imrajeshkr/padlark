import CoreServices
import Foundation

/// Something in the Downloads folder.
public struct DownloadEntry: Equatable, Identifiable, Sendable {
    public var url: URL
    public var added, changed: Date
    /// Nil for a folder.
    public var size: Int?

    public init(url: URL, added: Date, changed: Date, size: Int?) {
        (self.url, self.added, self.changed, self.size) = (url, added, changed, size)
    }

    public var id: String { url.path }
    public var name: String { url.lastPathComponent }
    /// Safari, Chrome and its relatives, Firefox.
    public var isPartial: Bool { ["download", "crdownload", "part"].contains(url.pathExtension.lowercased()) }
    /// The name it will have when finished.
    public var finalName: String { isPartial ? url.deletingPathExtension().lastPathComponent : name }
}

public enum DownloadsFolder {
    public static let shown = 20

    public static func read(_ folder: URL) throws -> [DownloadEntry] {
        let keys: Set<URLResourceKey> = [.addedToDirectoryDateKey, .contentModificationDateKey, .fileSizeKey, .isDirectoryKey]
        func entry(_ url: URL) -> DownloadEntry? {
            guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
            let changed = values.contentModificationDate ?? .distantPast
            return DownloadEntry(url: url, added: values.addedToDirectoryDate ?? changed, changed: changed,
                                 size: values.isDirectory == true ? nil : values.fileSize ?? 0)
        }
        func contents(_ folder: URL) throws -> [DownloadEntry] {
            try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys),
                                                        options: .skipsHiddenFiles).compactMap(entry)
        }
        return try contents(folder).map { found in
            // Safari's is a folder; the file growing inside it tells whether it is alive.
            guard found.isPartial, found.size == nil, let inside = try? contents(found.url) else { return found }
            var found = found
            found.changed = inside.map(\.changed).reduce(found.changed, max)
            return found
        }
    }

    /// Finished files, newest first.
    public static func recent(_ entries: [DownloadEntry]) -> [DownloadEntry] {
        // Firefox puts an empty file in place while it downloads.
        let downloading = entries.contains(where: \.isPartial)
        return Array(entries.filter { !$0.isPartial && !(downloading && $0.size == 0) }
            .sorted { ($0.added, $1.name) > ($1.added, $0.name) }.prefix(shown))
    }
}

/// Follows the folder from one reading to the next.
public struct DownloadsTracker: Sendable {
    /// A partial file untouched this long is paused or abandoned, not in progress.
    public static let stall = 120.0

    public private(set) var entries: [DownloadEntry] = []
    private var started = false

    public init() {}

    /// How many downloads finished since the last reading. One that vanished without
    /// leaving a file was cancelled.
    public mutating func update(_ next: [DownloadEntry]) -> Int {
        defer { (entries, started) = (next, true) }
        guard started else { return 0 }
        let paths = Set(next.map(\.id)), whole = next.filter { !$0.isPartial && $0.size != 0 }
        let names = Set(whole.map(\.name)), before = Dictionary(entries.map { ($0.id, $0.size) }) { a, _ in a }
        var arrived = whole.filter { file in before[file.id].map { $0 != file.size } ?? true }.map(\.name)
        var finished = 0
        var unnamed = 0
        for partial in entries where partial.isPartial && !paths.contains(partial.id) {
            if names.contains(partial.finalName) {
                finished += 1
                arrived.removeAll { $0 == partial.finalName }
            } else {
                unnamed += 1
            }
        }
        // Saved under another name than the partial file's.
        return finished + min(unnamed, arrived.count)
    }

    public func active(at now: Date) -> [DownloadEntry] {
        entries.filter { $0.isPartial && now.timeIntervalSince($0.changed) < Self.stall }
    }

    /// When the first of the active ones counts as stalled unless it has grown.
    public func nextStall(at now: Date) -> TimeInterval? {
        active(at: now).map { Self.stall - now.timeIntervalSince($0.changed) }.min()
    }
}

/// Spaces out readings of a folder that something is writing to.
public struct ReadPace: Equatable, Sendable {
    public static let busy = 1.5
    private var last: Double?

    public init() {}

    /// How long to wait before the next reading; 0 takes it as made now.
    public mutating func wait(at now: Double, downloading: Bool) -> Double {
        if downloading, let last, now - last < Self.busy { return Self.busy - (now - last) }
        last = now
        return 0
    }
}

/// Calls back on the main queue when a folder's own contents change. Use on the
/// main thread. The system's event stream; nothing is polled.
public final class FolderWatch {
    private var stream: FSEventStreamRef?
    private let folder: String
    private let changed: () -> Void

    public init(_ url: URL, changed: @escaping () -> Void) {
        // Events carry the real path.
        folder = realpath(url.path, nil).map { path in
            defer { free(path) }
            return String(cString: path)
        } ?? url.path
        self.changed = changed
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let watch = Unmanaged<FolderWatch>.fromOpaque(info).takeUnretainedValue()
            let paths = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            let lost = (0..<count).contains { flags[$0] & UInt32(kFSEventStreamEventFlagMustScanSubDirs) != 0 }
            if lost || paths.contains(where: watch.concerns) { watch.changed() }
        }
        stream = FSEventStreamCreate(nil, callback, &context, [folder] as CFArray,
                                     FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.5,
                                     UInt32(kFSEventStreamCreateFlagUseCFTypes))
        guard let stream else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
    }

    deinit {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }

    /// The folder itself or a Safari download in it, not work deep in some subfolder.
    private func concerns(_ path: String) -> Bool {
        let path = path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
        return path == folder || (path.hasSuffix(".download") && (path as NSString).deletingLastPathComponent == folder)
    }
}

/// The progress browsers publish for their downloads, the way Finder shows it.
/// Unchecked: used only on the main thread, where the system also calls it.
public final class DownloadProgress: @unchecked Sendable {
    private var subscriber: Any?
    private var watched: [ObjectIdentifier: (progress: Progress, watch: NSKeyValueObservation)] = [:]
    private let changed: () -> Void
    private var last: (count: Int, percent: Int?) = (0, nil)

    public init(_ folder: URL, changed: @escaping () -> Void) {
        self.changed = changed
        subscriber = Progress.addSubscriber(forFileURL: folder) { [weak self] progress in
            // From the info: a proxy's `fileOperationKind` can still be nil here.
            let kind = progress.userInfo[.fileOperationKindKey]
            guard (kind as? String ?? (kind as? Progress.FileOperationKind)?.rawValue)
                    == Progress.FileOperationKind.downloading.rawValue else { return nil }
            let id = ObjectIdentifier(progress)
            let watch = progress.observe(\.fractionCompleted) { [weak self] _, _ in
                DispatchQueue.main.async { self?.tell() }
            }
            self?.watched[id] = (progress, watch)
            self?.tell()
            return { [weak self] in
                self?.watched[id] = nil
                self?.tell()
            }
        }
    }

    deinit { subscriber.map(Progress.removeSubscriber) }

    public var count: Int { watched.count }

    /// How far they are together; nil if any does not say.
    public var fraction: Double? {
        let all = watched.values.map(\.progress)
        guard !all.isEmpty, !all.contains(where: \.isIndeterminate) else { return nil }
        return min(max(all.map(\.fractionCompleted).reduce(0, +) / Double(all.count), 0), 1)
    }

    /// Only whole percents are worth a redraw.
    private func tell() {
        let now = (count, fraction.map { Int($0 * 100) })
        guard now != last else { return }
        last = now
        changed()
    }
}
