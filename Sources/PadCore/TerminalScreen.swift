/// A small terminal: text, colours, cursor movement, erasing, scrolling regions and
/// scrollback. Titles, clipboard access and questions from programs are ignored, so
/// nothing here ever makes input of its own.
public struct TerminalScreen: Sendable {
    public enum Color: Equatable, Sendable { case standard, palette(UInt8), rgb(UInt8, UInt8, UInt8) }

    public struct Style: Equatable, Sendable {
        public var ink = Color.standard, paper = Color.standard
        public var bold = false, faint = false, italic = false, underline = false, inverse = false, struck = false
        public init() {}
    }

    public struct Cell: Equatable, Sendable {
        public var text: Character = " "
        public var style = Style()
        /// 2 for a wide character, 0 for the place it covers.
        public var width: UInt8 = 1
    }

    /// What lies past the end of `cells` is blank.
    public struct Line: Equatable, Sendable {
        public var cells: [Cell] = []
        /// It goes on in the next line because it did not fit.
        public var wrapped = false
        public init() {}
    }

    /// A place in everything kept. Lines keep their number while others scroll away.
    public struct Place: Comparable, Sendable {
        public var line, column: Int
        public init(line: Int, column: Int) { (self.line, self.column) = (line, column) }
        public static func < (a: Self, b: Self) -> Bool { (a.line, a.column) < (b.line, b.column) }
    }

    private struct Cursor { var row = 0, column = 0, style = Style() }

    public static let historyLimit = 2000
    /// Old lines go in batches: moving all the others for each one would be slow.
    private static let batch = 200

    public private(set) var columns, rows: Int
    private var history: [Line] = []
    private var dropped = 0
    private var grid: [Line]
    private var cursor = Cursor(), saved = Cursor()
    /// The next character starts a new line: the last column has just been filled.
    private var full = false
    private var top = 0, bottom: Int
    /// The normal screen while a full-screen program has the other one.
    private var normal: (grid: [Line], cursor: Cursor)?
    private var autowrap = true
    public private(set) var cursorShown = true
    /// Programs choose between two codes for the arrow keys, and whether pastes are marked.
    public private(set) var cursorKeys = false, marksPaste = false

    private enum State: Sendable { case text, escape, skipOne, control, string, stringEscape }
    private var state = State.text
    private var collected: [UInt8] = []
    private var pending: [UInt8] = []

    public init(columns: Int, rows: Int) {
        (self.columns, self.rows) = (max(columns, 2), max(rows, 1))
        grid = Array(repeating: Line(), count: self.rows)
        bottom = self.rows - 1
    }

    // MARK: Reading

    /// A program has asked for the whole screen, as editors and pagers do.
    public var fullScreen: Bool { normal != nil }
    /// The numbers of the lines there are. The last `rows` of them are the screen.
    public var lines: Range<Int> { dropped..<dropped + history.count + rows }
    public var place: Place { Place(line: dropped + history.count + cursor.row, column: min(cursor.column, columns - 1)) }

    public subscript(line: Int) -> Line {
        let index = line - dropped
        if index < 0 || index >= history.count + rows { return Line() }
        return index < history.count ? history[index] : grid[index - history.count]
    }

    /// The text between two places, the second not included. Lines that only
    /// wrapped are joined again.
    public func text(from start: Place, to end: Place) -> String {
        var text = ""
        for number in max(start.line, lines.lowerBound)..<max(min(end.line + 1, lines.upperBound), max(start.line, lines.lowerBound)) {
            let line = self[number]
            let from = number == start.line ? min(max(start.column, 0), line.cells.count) : 0
            let to = number == end.line ? min(max(end.column, from), line.cells.count) : line.cells.count
            var part = String(line.cells[from..<to].filter { $0.width > 0 }.map(\.text))
            if !line.wrapped { while part.last == " " { part.removeLast() } }
            text += part
            if number < end.line, !line.wrapped { text += "\n" }
        }
        return text
    }

    // MARK: Changing

    /// Forgets everything but the line with the cursor.
    public mutating func clear() {
        guard normal == nil else { return }
        dropped += history.count + cursor.row
        history = []
        grid = [grid[cursor.row]] + Array(repeating: Line(), count: rows - 1)
        cursor.row = 0
    }

    /// Lines keep their text; what does not fit is out of sight until there is room.
    public mutating func resize(columns: Int, rows: Int) {
        let columns = max(columns, 2), rows = max(rows, 1)
        guard columns != self.columns || rows != self.rows else { return }
        func fit(_ grid: inout [Line], _ cursor: inout Cursor) -> [Line] {
            var above: [Line] = []
            if grid.count > rows {
                let extra = min(max(cursor.row - rows + 1, 0), grid.count - rows)
                above = Array(grid.prefix(extra))
                grid = Array(grid.dropFirst(extra).prefix(rows))
                cursor.row -= extra
            }
            grid += Array(repeating: Line(), count: rows - grid.count)
            (cursor.row, cursor.column) = (min(max(cursor.row, 0), rows - 1), min(cursor.column, columns - 1))
            return above
        }
        if var other = normal {
            history += fit(&other.grid, &other.cursor)
            normal = other
            _ = fit(&grid, &cursor)
        } else {
            history += fit(&grid, &cursor)
        }
        (self.columns, self.rows, top, bottom, full) = (columns, rows, 0, rows - 1, false)
        saved.row = min(saved.row, rows - 1)
        saved.column = min(saved.column, columns - 1)
    }

    public mutating func feed(_ bytes: some Sequence<UInt8>) {
        for byte in bytes { take(byte) }
    }

    private mutating func take(_ byte: UInt8) {
        // Cancel and escape end whatever was being said; so does a new character.
        if byte == 0x18 || byte == 0x1A { return state = .text }
        switch state {
        case .text:
            if byte >= 0x80 { return decode(byte) }
            if !pending.isEmpty { broken() }
            if byte == 0x1B { state = .escape } else if byte < 0x20 { control(byte) } else if byte < 0x7F { put(Unicode.Scalar(byte)) }
        case .escape:
            escape(byte)
        case .skipOne:
            state = .text
        case .control:
            switch byte {
            case 0x1B: state = .escape
            case 0x00..<0x20: control(byte)
            case 0x20...0x3F: if collected.count < 256 { collected.append(byte) }
            case 0x40...0x7E:
                state = .text
                sequence(byte)
            default: state = .text
            }
        case .string:
            if byte == 0x07 { state = .text } else if byte == 0x1B { state = .stringEscape }
        case .stringEscape:
            state = .text
            if byte != 0x5C { escape(byte) }
        }
    }

    /// UTF-8, which may arrive in pieces.
    private mutating func decode(_ byte: UInt8) {
        if byte & 0xC0 != 0x80, !pending.isEmpty { broken() }
        pending.append(byte)
        let length = pending[0] >= 0xF0 ? 4 : pending[0] >= 0xE0 ? 3 : pending[0] >= 0xC0 ? 2 : 1
        guard pending.count >= length else { return }
        let text = String(decoding: pending, as: UTF8.self).unicodeScalars
        if text.count == 1, let scalar = text.first {
            pending = []
            // The C1 controls have no place in UTF-8 text.
            if scalar.value >= 0xA0 { put(scalar) }
        } else {
            broken()
        }
    }

    private mutating func broken() {
        pending = []
        put("\u{FFFD}")
    }

    private mutating func control(_ byte: UInt8) {
        switch byte {
        case 0x08: move(column: min(cursor.column, columns - 1) - 1)
        case 0x09: move(column: (cursor.column / 8 + 1) * 8)
        case 0x0A...0x0C: lineFeed()
        case 0x0D: move(column: 0)
        default: break
        }
    }

    private mutating func escape(_ byte: UInt8) {
        state = .text
        switch byte {
        case 0x5B: (state, collected) = (.control, [])                   // [
        case 0x5D, 0x50, 0x58, 0x5E, 0x5F: state = .string               // ] P X ^ _
        case 0x20, 0x23, 0x25, 0x28...0x2F: state = .skipOne             // character sets
        case 0x1B: state = .escape
        case 0x37: saved = cursor                                        // 7
        case 0x38: restore()                                             // 8
        case 0x44: lineFeed()                                            // D
        case 0x45: move(column: 0); lineFeed()                           // E
        case 0x4D: reverseLineFeed()                                     // M
        case 0x63: reset()                                               // c
        default: break
        }
    }

    private mutating func reset() {
        let kept = (history, dropped)
        self = TerminalScreen(columns: columns, rows: rows)
        (history, dropped) = kept
    }

    private mutating func restore() { (cursor, full) = (saved, false) }

    // MARK: Cursor and scrolling

    private mutating func move(row: Int? = nil, column: Int? = nil) {
        if let row { cursor.row = min(max(row, 0), rows - 1) }
        if let column { cursor.column = min(max(column, 0), columns - 1) }
        full = false
    }

    private mutating func lineFeed() {
        full = false
        if cursor.row == bottom { scrollUp(1) } else if cursor.row < rows - 1 { cursor.row += 1 }
    }

    private mutating func reverseLineFeed() {
        full = false
        if cursor.row == top { scrollDown(1, from: top) } else if cursor.row > 0 { cursor.row -= 1 }
    }

    private func blank() -> Line {
        var line = Line()
        if cursor.style.paper != .standard { line.cells = Array(repeating: blankCell, count: columns) }
        return line
    }

    private var blankCell: Cell {
        var cell = Cell()
        cell.style.paper = cursor.style.paper
        return cell
    }

    private mutating func scrollUp(_ count: Int) {
        for _ in 0..<min(count, bottom - top + 1) {
            let line = grid.remove(at: top)
            grid.insert(blank(), at: bottom)
            guard top == 0, normal == nil else { continue }
            history.append(line)
            if history.count >= Self.historyLimit + Self.batch {
                history.removeFirst(Self.batch)
                dropped += Self.batch
            }
        }
    }

    private mutating func scrollDown(_ count: Int, from row: Int) {
        for _ in 0..<min(count, bottom - row + 1) {
            grid.remove(at: bottom)
            grid.insert(blank(), at: row)
        }
    }

    // MARK: Text

    private mutating func put(_ scalar: Unicode.Scalar) {
        let width = Self.width(scalar)
        if width == 0 { return combine(scalar) }
        if full || cursor.column + width > columns {
            if autowrap {
                grid[cursor.row].wrapped = true
                lineFeed()
                cursor.column = 0
            } else {
                cursor.column = columns - width
            }
            full = false
        }
        let column = cursor.column
        pad(cursor.row, to: column + width)
        split(at: column)
        split(at: column + width)
        grid[cursor.row].cells[column] = Cell(text: Character(scalar), style: cursor.style, width: UInt8(width))
        if width == 2 { grid[cursor.row].cells[column + 1] = Cell(style: cursor.style, width: 0) }
        cursor.column += width
        if cursor.column >= columns { (cursor.column, full) = (columns - 1, true) }
    }

    /// An accent or joiner belongs to the character before it.
    private mutating func combine(_ scalar: Unicode.Scalar) {
        var column = full ? cursor.column : cursor.column - 1
        let count = grid[cursor.row].cells.count
        guard column >= 0, column < count else { return }
        if grid[cursor.row].cells[column].width == 0, column > 0 { column -= 1 }
        var text = String(grid[cursor.row].cells[column].text)
        guard text.unicodeScalars.count < 8 else { return }
        text.unicodeScalars.append(scalar)
        if text.count == 1 { grid[cursor.row].cells[column].text = Character(text) }
    }

    private mutating func pad(_ row: Int, to count: Int) {
        let missing = count - grid[row].cells.count
        if missing > 0 { grid[row].cells += Array(repeating: Cell(), count: missing) }
    }

    /// Half of a wide character is about to go: the other half goes too.
    private mutating func split(at column: Int) {
        guard column > 0, column < grid[cursor.row].cells.count, grid[cursor.row].cells[column].width == 0 else { return }
        grid[cursor.row].cells[column].width = 1
        (grid[cursor.row].cells[column - 1].text, grid[cursor.row].cells[column - 1].width) = (" ", 1)
    }

    private mutating func erase(_ range: Range<Int>) {
        let range = range.clamped(to: 0..<columns)
        guard !range.isEmpty else { return }
        split(at: range.lowerBound)
        split(at: range.upperBound)
        if range.upperBound >= columns {
            grid[cursor.row].wrapped = false
            if cursor.style.paper == .standard {
                grid[cursor.row].cells.removeLast(max(grid[cursor.row].cells.count - range.lowerBound, 0))
                return
            }
        }
        pad(cursor.row, to: range.upperBound)
        for column in range { grid[cursor.row].cells[column] = blankCell }
    }

    // MARK: Control sequences

    private mutating func sequence(_ final: UInt8) {
        let mark = collected.first.flatMap { (0x3C...0x3F).contains($0) ? $0 : nil }
        // Something between the numbers and the letter makes it another command.
        guard !collected.contains(where: { (0x20...0x2F).contains($0) }) else { return }
        let numbers = Self.numbers(mark == nil ? collected[...] : collected.dropFirst())
        if let mark {
            if mark == 0x3F, final == 0x68 || final == 0x6C { numbers.forEach { mode($0.first ?? 0, on: final == 0x68) } }
            return
        }
        func number(_ index: Int, _ usual: Int = 1) -> Int {
            let value = index < numbers.count ? numbers[index].first ?? 0 : 0
            return value == 0 ? usual : value
        }
        let count = number(0)
        switch final {
        case 0x41: move(row: max(cursor.row - count, cursor.row >= top ? top : 0))             // A
        case 0x42, 0x65: move(row: min(cursor.row + count, cursor.row <= bottom ? bottom : rows - 1))  // B e
        case 0x43, 0x61: move(column: cursor.column + count)                                   // C a
        case 0x44: move(column: cursor.column - count)                                         // D
        case 0x45: move(row: cursor.row + count, column: 0)                                    // E
        case 0x46: move(row: cursor.row - count, column: 0)                                    // F
        case 0x47, 0x60: move(column: count - 1)                                               // G `
        case 0x48, 0x66: move(row: count - 1, column: number(1) - 1)                           // H f
        case 0x64: move(row: count - 1)                                                        // d
        case 0x4A: eraseScreen(number(0, 0))                                                   // J
        case 0x4B:                                                                             // K
            switch number(0, 0) {
            case 0: erase(cursor.column..<columns)
            case 1: erase(0..<cursor.column + 1)
            default: erase(0..<columns)
            }
            full = false
        case 0x4C where (top...bottom).contains(cursor.row): scrollDown(count, from: cursor.row)     // L
        case 0x4D where (top...bottom).contains(cursor.row):                                   // M
            for _ in 0..<min(count, bottom - cursor.row + 1) {
                grid.remove(at: cursor.row)
                grid.insert(blank(), at: bottom)
            }
        case 0x50:                                                                             // P
            let end = min(cursor.column + count, grid[cursor.row].cells.count)
            guard cursor.column < end else { break }
            split(at: cursor.column)
            split(at: end)
            grid[cursor.row].cells.removeSubrange(cursor.column..<end)
        case 0x40:                                                                             // @
            guard cursor.column < grid[cursor.row].cells.count else { break }
            split(at: cursor.column)
            grid[cursor.row].cells.insert(contentsOf: Array(repeating: blankCell, count: min(count, columns - cursor.column)),
                                          at: cursor.column)
            grid[cursor.row].cells.removeLast(max(grid[cursor.row].cells.count - columns, 0))
            if grid[cursor.row].cells.last?.width == 2 { grid[cursor.row].cells[columns - 1] = Cell() }
        case 0x58: erase(cursor.column..<cursor.column + min(count, columns))                  // X
        case 0x53: scrollUp(count)                                                             // S
        case 0x54: scrollDown(count, from: top)                                                // T
        case 0x6D: style(numbers)                                                              // m
        case 0x72:                                                                             // r
            let from = count - 1, to = min(number(1, rows), rows) - 1
            guard from < to else { break }
            (top, bottom) = (from, to)
            move(row: 0, column: 0)
        case 0x73: saved = cursor                                                              // s
        case 0x75: restore()                                                                   // u
        default: break
        }
    }

    private mutating func eraseScreen(_ part: Int) {
        func clear(_ rows: Range<Int>) { for row in rows { grid[row] = blank() } }
        switch part {
        case 0:
            erase(cursor.column..<columns)
            clear(cursor.row + 1..<rows)
        case 1:
            clear(0..<cursor.row)
            erase(0..<cursor.column + 1)
        case 2: clear(0..<rows)
        case 3 where normal == nil:
            dropped += history.count
            history = []
        default: break
        }
        full = false
    }

    private mutating func mode(_ number: Int, on: Bool) {
        switch number {
        case 1: cursorKeys = on
        case 7: autowrap = on
        case 25: cursorShown = on
        case 2004: marksPaste = on
        case 47, 1047, 1049:
            if on, normal == nil {
                normal = (grid, cursor)
                grid = Array(repeating: Line(), count: rows)
            } else if !on, let back = normal {
                (grid, cursor, normal) = (back.grid, back.cursor, nil)
            }
            (top, bottom, full) = (0, rows - 1, false)
        default: break
        }
    }

    /// `1;38:5:9` as [[1], [38, 5, 9]].
    private static func numbers(_ bytes: ArraySlice<UInt8>) -> [[Int]] {
        bytes.split(separator: 0x3B, omittingEmptySubsequences: false).prefix(32).map { part in
            part.split(separator: 0x3A, omittingEmptySubsequences: false).prefix(8).map { digits in
                digits.reduce(0) { (0x30...0x39).contains($1) ? min($0 * 10 + Int($1 - 0x30), 9999) : $0 }
            }
        }
    }

    private mutating func style(_ numbers: [[Int]]) {
        var index = 0
        /// The rest of a 256-colour or RGB choice, written either way.
        func color(_ part: [Int]) -> Color? {
            var values: [Int]
            if part.count > 1 {
                values = Array(part.dropFirst())
                // `2:colourspace:r:g:b`
                if values.first == 2, values.count > 4 { values.remove(at: 1) }
            } else {
                values = numbers.dropFirst(index + 1).prefix(4).map { $0.first ?? 0 }
                index += values.first == 5 ? 2 : values.first == 2 ? 4 : 0
            }
            func byte(_ value: Int) -> UInt8 { UInt8(clamping: value) }
            if values.first == 5, values.count > 1 { return .palette(byte(values[1])) }
            if values.first == 2, values.count > 3 { return .rgb(byte(values[1]), byte(values[2]), byte(values[3])) }
            return nil
        }
        while index < numbers.count {
            let part = numbers[index], code = part.first ?? 0
            switch code {
            case 0: cursor.style = Style()
            case 1: cursor.style.bold = true
            case 2: cursor.style.faint = true
            case 3: cursor.style.italic = true
            case 4: cursor.style.underline = part.count < 2 || part[1] != 0
            case 7: cursor.style.inverse = true
            case 9: cursor.style.struck = true
            case 21: cursor.style.underline = true
            case 22: (cursor.style.bold, cursor.style.faint) = (false, false)
            case 23: cursor.style.italic = false
            case 24: cursor.style.underline = false
            case 27: cursor.style.inverse = false
            case 29: cursor.style.struck = false
            case 30...37: cursor.style.ink = .palette(UInt8(code - 30))
            case 38: if let color = color(part) { cursor.style.ink = color }
            case 39: cursor.style.ink = .standard
            case 40...47: cursor.style.paper = .palette(UInt8(code - 40))
            case 48: if let color = color(part) { cursor.style.paper = color }
            case 49: cursor.style.paper = .standard
            case 58: _ = color(part)
            case 90...97: cursor.style.ink = .palette(UInt8(code - 82))
            case 100...107: cursor.style.paper = .palette(UInt8(code - 92))
            default: break
            }
            index += 1
        }
    }

    /// Cells a character takes: 0, 1 or 2.
    static func width(_ scalar: Unicode.Scalar) -> Int {
        let value = scalar.value
        if value < 0x300 { return value == 0xAD ? 0 : 1 }
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .enclosingMark, .format, .lineSeparator, .paragraphSeparator: return 0
        default: break
        }
        switch value {
        case 0x1100...0x115F, 0x2E80...0x303E, 0x3041...0xA4CF, 0xA960...0xA97F, 0xAC00...0xD7A3, 0xF900...0xFAFF,
             0xFE30...0xFE6F, 0xFF00...0xFF60, 0xFFE0...0xFFE6, 0x17000...0x18AFF, 0x1B000...0x1B2FF,
             0x20000...0x3FFFD: return 2
        case 0x1160...0x11FF: return 0
        default: return scalar.properties.isEmojiPresentation ? 2 : 1
        }
    }
}

/// The 256 colours terminals agree on; the first sixteen are toned for black.
public func terminalPalette(_ index: UInt8) -> (red: UInt8, green: UInt8, blue: UInt8) {
    let first: [(UInt8, UInt8, UInt8)] = [
        (0x3A, 0x3A, 0x3C), (0xE8, 0x6A, 0x62), (0x7F, 0xC4, 0x7F), (0xDD, 0xB6, 0x5E),
        (0x7A, 0xA7, 0xE8), (0xC9, 0x8B, 0xD9), (0x6F, 0xC3, 0xC3), (0xCF, 0xCF, 0xCF),
        (0x7C, 0x7C, 0x80), (0xFF, 0x8A, 0x80), (0xA0, 0xE0, 0xA0), (0xF5, 0xD0, 0x7A),
        (0x9C, 0xC2, 0xFF), (0xE0, 0xA8, 0xF0), (0x90, 0xDE, 0xDE), (0xFF, 0xFF, 0xFF),
    ]
    let index = Int(index)
    if index < 16 { return first[index] }
    if index >= 232 {
        let grey = UInt8(8 + (index - 232) * 10)
        return (grey, grey, grey)
    }
    func level(_ step: Int) -> UInt8 { step == 0 ? 0 : UInt8(55 + step * 40) }
    let cube = index - 16
    return (level(cube / 36), level(cube / 6 % 6), level(cube % 6))
}

/// Keys that do not stand for a character.
public enum TerminalKey: Sendable {
    case up, down, right, left, home, end, delete, forwardDelete, enter, tab, backTab, wordLeft, wordRight

    /// `cursorKeys` is the program's choice of code for the arrows.
    public func bytes(cursorKeys: Bool) -> [UInt8] {
        func arrow(_ letter: String) -> String { (cursorKeys ? "\u{1B}O" : "\u{1B}[") + letter }
        let text = switch self {
        case .up: arrow("A")
        case .down: arrow("B")
        case .right: arrow("C")
        case .left: arrow("D")
        case .home: arrow("H")
        case .end: arrow("F")
        case .delete: "\u{7F}"
        case .forwardDelete: "\u{1B}[3~"
        case .enter: "\r"
        case .tab: "\t"
        case .backTab: "\u{1B}[Z"
        case .wordLeft: "\u{1B}b"
        case .wordRight: "\u{1B}f"
        }
        return Array(text.utf8)
    }
}

/// Text from the clipboard on its way to a shell.
public struct TerminalPaste: Equatable, Sendable {
    public static let limit = 100_000

    public let text: String
    public let tooLong: Bool

    /// Without control characters, which could act as keys the user never saw. A
    /// line's own ending goes too, so it does not run by itself.
    public init(_ raw: String) {
        tooLong = raw.utf8.count > Self.limit
        var kept = String.UnicodeScalarView()
        for scalar in (tooLong ? "" : raw).replacing("\r\n", with: "\n").unicodeScalars {
            if scalar == "\r" || scalar == "\n" { kept.append("\n") } else if scalar == "\t" || !(scalar.value < 0x20 || (0x7F..<0xA0).contains(scalar.value)) { kept.append(scalar) }
        }
        var text = String(kept)
        if text.last == "\n" { text.removeLast() }
        self.text = text
    }

    public var lines: Int { text.split(separator: "\n", omittingEmptySubsequences: false).count }
    public var asksFirst: Bool { lines > 1 }

    public func bytes(marked: Bool) -> [UInt8] {
        let body = text.replacing("\n", with: "\r")
        return Array((marked ? "\u{1B}[200~" + body + "\u{1B}[201~" : body).utf8)
    }
}
