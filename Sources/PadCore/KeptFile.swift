import Foundation

/// One JSON file. Only a missing file is a fresh start: a bad one is moved aside,
/// and one that cannot be read or moved is never written over.
public struct KeptFile<Value: Codable> {
    public struct Blocked: LocalizedError {
        public var errorDescription: String? { "the existing file is being left untouched" }
    }

    public let url: URL
    private var blocked = false

    public init(_ url: URL) { self.url = url }

    /// `problem` is text for the user when the file on disk could not be used.
    public mutating func load() -> (value: Value?, problem: String?) {
        blocked = false
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return (nil, nil)
        } catch {
            blocked = true
            return (nil, "Could not be read, so changes are not saved.")
        }
        if let value = try? JSONDecoder().decode(Value.self, from: data) { return (value, nil) }
        let aside = url.appendingPathExtension("corrupt-\(Int(Date().timeIntervalSince1970))")
        do {
            try FileManager.default.moveItem(at: url, to: aside)
            return (nil, "The old file was not usable and was kept as \(aside.lastPathComponent).")
        } catch {
            blocked = true
            return (nil, "The file is not usable, so changes are not saved.")
        }
    }

    public func save(_ value: Value) throws {
        if blocked { throw Blocked() }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
    }
}
