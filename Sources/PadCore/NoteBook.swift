import Foundation

public struct Note: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public internal(set) var text: String

    public var isBlank: Bool { text.allSatisfy(\.isWhitespace) }

    /// The first line with something on it.
    public var title: String {
        let line = text.prefix(2000).split(whereSeparator: \.isNewline).first { !$0.allSatisfy(\.isWhitespace) }
        return line.map { String($0.trimmingCharacters(in: .whitespaces).prefix(60)) } ?? "New note"
    }
}

/// A few plain-text notes, one of them on show. There is always at least one.
public struct NoteBook: Codable, Equatable, Sendable {
    public private(set) var notes: [Note]
    public private(set) var selected: UUID

    public init() {
        let first = Note(id: UUID(), text: "")
        (notes, selected) = ([first], first.id)
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        notes = try values.decode([Note].self, forKey: .notes)
        selected = try values.decode(UUID.self, forKey: .selected)
        guard let first = notes.first else {
            self = NoteBook()
            return
        }
        if !notes.contains(where: { $0.id == selected }) { selected = first.id }
    }

    public var current: Note { notes.first { $0.id == selected } ?? notes[0] }

    public mutating func select(_ id: UUID) {
        if notes.contains(where: { $0.id == id }) { selected = id }
    }

    /// Shows a blank note, making one only if there is none yet.
    public mutating func add() {
        if let blank = notes.first(where: \.isBlank) {
            selected = blank.id
        } else {
            let note = Note(id: UUID(), text: "")
            notes.insert(note, at: 0)
            selected = note.id
        }
    }

    public mutating func edit(_ text: String) {
        if let index = notes.firstIndex(where: { $0.id == selected }) { notes[index].text = text }
    }

    /// Deletes the note on show and moves to its neighbour.
    public mutating func deleteCurrent() {
        guard let index = notes.firstIndex(where: { $0.id == selected }) else { return }
        notes.remove(at: index)
        if notes.isEmpty { self = NoteBook() } else { selected = notes[min(index, notes.count - 1)].id }
    }
}
