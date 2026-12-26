import Foundation

/// A file on the shelf: a reference to it, never a copy.
public struct ShelfItem: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    /// The name when last seen, shown once the file is missing.
    public var name: String
    var bookmark: Data

    /// Nil if the system cannot make a reference to it.
    public init?(_ url: URL) {
        guard let bookmark = try? url.bookmarkData() else { return nil }
        (id, name, self.bookmark) = (UUID(), url.lastPathComponent, bookmark)
    }

    /// Where the file is now, following moves and renames. Nil when it is gone, in
    /// the Trash, or on a disk that is not connected. May wait on the disk.
    public func locate() -> (url: URL, stale: Bool)? {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                                 bookmarkDataIsStale: &stale),
              !url.pathComponents.contains(where: { $0 == ".Trash" || $0 == ".Trashes" }),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return (url, stale)
    }

    /// The same item with its name and reference brought up to date.
    public func refreshed(at url: URL, stale: Bool) -> ShelfItem {
        var item = self
        item.name = url.lastPathComponent
        if stale, let bookmark = try? url.bookmarkData() { item.bookmark = bookmark }
        return item
    }
}

public enum Shelf {
    /// Items for the files not on the shelf yet, and how many could not be added.
    /// May wait on the disk.
    public static func items(for urls: [URL], besides existing: [ShelfItem]) -> (new: [ShelfItem], failed: Int) {
        var seen = Set(existing.compactMap { $0.locate().map { key($0.url) } })
        var new: [ShelfItem] = [], failed = 0
        for url in urls where url.isFileURL && seen.insert(key(url)).inserted {
            if let item = ShelfItem(url) { new.append(item) } else { failed += 1 }
        }
        return (new, failed)
    }

    /// In a folder the system or an app empties. Such a file soon vanishes, and
    /// taking it can keep its source from saving it, as with a new screenshot.
    public static func isTemporary(_ url: URL) -> Bool {
        let parts = url.standardizedFileURL.pathComponents.dropFirst().drop { $0 == "private" }
        if parts.first == "tmp" || (parts.first == "var" && ["folders", "tmp"].contains(parts.dropFirst().first)) { return true }
        if parts.contains("TemporaryItems") || parts.contains(".TemporaryItems") { return true }
        // A sandboxed app's own: Library/Containers/<app>/Data/tmp.
        guard let start = parts.firstIndex(of: "Containers"), parts.count > start - parts.startIndex + 3 else { return false }
        return Array(parts[(start + 2)...(start + 3)]) == ["Data", "tmp"]
    }

    /// The same for every way of writing one file's path.
    public static func key(_ url: URL) -> String { url.resolvingSymlinksInPath().standardizedFileURL.path }
}

/// Tells a drag of files from any other movement with the button down. The drag
/// pasteboard keeps its last contents, so only a change since the press counts.
public struct DragWatch: Equatable, Sendable {
    private var baseline: Int?
    public private(set) var carrying = false

    public init() {}

    /// The button went down. A drag that starts on the open island is its own.
    public mutating func pressed(count: Int, onIsland: Bool) { (baseline, carrying) = (onIsland ? nil : count, false) }

    public mutating func dragged(count: Int, hasFiles: () -> Bool) {
        if !carrying, let baseline, count != baseline { carrying = hasFiles() }
    }

    public mutating func released() { (baseline, carrying) = (nil, false) }
}
