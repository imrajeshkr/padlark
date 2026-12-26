import Foundation
import Testing
@testable import PadCore

// Terminal

private func screen(_ text: String, columns: Int = 10, rows: Int = 3) -> TerminalScreen {
    var screen = TerminalScreen(columns: columns, rows: rows)
    screen.feed(Array(text.utf8))
    return screen
}

private func shown(_ screen: TerminalScreen) -> [String] {
    screen.lines.suffix(screen.rows).map { screen.text(from: .init(line: $0, column: 0), to: .init(line: $0, column: 999)) }
}

@Test func textWrapsScrollsAndKeepsAnEnd() {
    var wrapped = screen("abcdefghijkl")
    #expect(shown(wrapped) == ["abcdefghij", "kl", ""])
    #expect(wrapped.text(from: .init(line: 0, column: 0), to: .init(line: 1, column: 9)) == "abcdefghijkl")
    wrapped.feed(Array("\r\n1\r\n2\r\n3".utf8))
    #expect(shown(wrapped) == ["1", "2", "3"] && wrapped.lines.count == 5)
    // Filling the last column does not wrap until something follows.
    #expect(shown(screen("abcdefghij\rX")) == ["Xbcdefghij", "", ""])
    var long = screen("")
    for number in 0..<5000 { long.feed(Array("\(number)\r\n".utf8)) }
    #expect(long.lines.count < 2300 && long.lines.upperBound == 5001)
    #expect(long.text(from: .init(line: 4990, column: 0), to: .init(line: 4990, column: 9)) == "4990")
}

@Test func cursorMovementAndErasing() {
    #expect(shown(screen("hello\u{1B}[3DXY")) == ["heXYo", "", ""])
    #expect(shown(screen("one\r\ntwo\u{1B}[A\u{1B}[1GX\u{1B}[3;4HY")) == ["Xne", "two", "   Y"])
    #expect(shown(screen("hello\u{1B}[2D\u{1B}[K")) == ["hel", "", ""])
    #expect(shown(screen("hello\u{1B}[2D\u{1B}[1K")) == ["    o", "", ""])
    #expect(shown(screen("a\r\nb\r\nc\u{1B}[H\u{1B}[2J\u{1B}[3J")) == ["", "", ""])
    #expect(shown(screen("a\r\nb\r\nc\u{1B}[2;1H\u{1B}[J")) == ["a", "", ""])
    #expect(shown(screen("abcdef\u{1B}[3G\u{1B}[2P")) == ["abef", "", ""])
    #expect(shown(screen("abcdef\u{1B}[3G\u{1B}[2@")) == ["ab  cdef", "", ""])
    #expect(shown(screen("a\r\nb\r\nc\u{1B}[1;1H\u{1B}[L")) == ["", "a", "b"])
    #expect(shown(screen("a\r\nb\r\nc\u{1B}[1;1H\u{1B}[M")) == ["b", "c", ""])
    #expect(shown(screen("a\r\nb\r\nc\u{1B}[1;2r\u{1B}[2;1H\nd")) == ["b", "d", "c"])
    #expect(shown(screen("ab\tc\u{8}\u{8}d")) == ["ab     dc", "", ""])
    #expect(shown(screen("\u{1B}7ab\u{1B}8c")) == ["cb", "", ""])
    // Far too far is only as far as it goes.
    #expect(shown(screen("\u{1B}[99999999999999999999CZ\u{1B}[9999;9999HY")) == ["         Z", "", "         Y"])
}

@Test func coloursAndStyles() {
    func style(_ codes: String) -> TerminalScreen.Style { screen("\u{1B}[\(codes)mx")[0].cells[0].style }
    #expect(style("31").ink == .palette(1) && style("97").ink == .palette(15) && style("100").paper == .palette(8))
    #expect(style("38;5;200").ink == .palette(200) && style("38;2;1;2;3").ink == .rgb(1, 2, 3))
    #expect(style("38:2::1:2:3").ink == .rgb(1, 2, 3) && style("48:5:9").paper == .palette(9))
    #expect(style("38;5;9;1").bold && style("38;2;1;2;3;4").underline && !style("4:0").underline)
    #expect(style("1;7;0") == TerminalScreen.Style() && style("1;22").bold == false && style("31;39").ink == .standard)
    // Not a colour change at all, but a question about keys.
    #expect(style("31m\u{1B}[>4;2").ink == .palette(1))
    #expect(terminalPalette(16) == (0, 0, 0) && terminalPalette(231) == (255, 255, 255) && terminalPalette(196) == (255, 0, 0))
}

@Test func titlesQuestionsAndNonsenseLeaveNoTrace() {
    #expect(shown(screen("a\u{1B}]0;title\u{7}b\u{1B}]52;c;aGk=\u{1B}\\c\u{1B}P1$r\u{1B}\\d")) == ["abcd", "", ""])
    #expect(shown(screen("a\u{1B}[6n\u{1B}[c\u{1B}(Bb\u{1B}[?9999hc\u{7}")) == ["abc", "", ""])
    var random = SystemRandomNumberGenerator()
    var noisy = TerminalScreen(columns: 7, rows: 4)
    for _ in 0..<300 {
        noisy.feed((0..<200).map { _ in Bool.random(using: &random) ? UInt8.random(in: 0...255) : Array("\u{1B}[;?0159HJKLMPX@STrmhl".utf8).randomElement()! })
        noisy.resize(columns: .random(in: 1...12), rows: .random(in: 1...6))
        #expect(noisy.place.column < noisy.columns && noisy.lines.contains(noisy.place.line))
        _ = noisy.text(from: .init(line: 0, column: 0), to: .init(line: noisy.lines.upperBound, column: 0))
    }
}

@Test func charactersArriveInPiecesAndTakeTheirWidth() {
    var pieces = TerminalScreen(columns: 10, rows: 1)
    for byte in "é日e\u{301}👍".utf8 { pieces.feed([byte]) }
    #expect(shown(pieces) == ["é日e\u{301}👍"] && pieces.place.column == 6)
    #expect(shown(screen("日\u{1B}[2GX")) == [" X", "", ""])
    #expect(shown(screen("abcdefghi日")) == ["abcdefghi", "日", ""])
    var broken = TerminalScreen(columns: 10, rows: 1)
    broken.feed([0xE6, 0x41, 0xFF, 0x42])
    #expect(shown(broken) == ["\u{FFFD}A\u{FFFD}B"])
}

@Test func aFullScreenProgramLeavesTheScreenAsItWas() {
    var both = screen("shell\u{1B}[?1049h\u{1B}[Hvi\r\n\n\n\n")
    #expect(both.fullScreen && both.lines.count == 3)
    both.feed(Array("\u{1B}[?1049l$".utf8))
    #expect(!both.fullScreen && shown(both) == ["shell$", "", ""])
}

@Test func resizingKeepsTheTextAndTheCursorLine() {
    var sized = screen("one\r\ntwo\r\nthree")
    sized.resize(columns: 3, rows: 2)
    #expect(shown(sized) == ["two", "three"] && sized.lines.count == 3)
    sized.resize(columns: 10, rows: 4)
    #expect(shown(sized) == ["two", "three", "", ""])
    sized.clear()
    #expect(shown(sized) == ["three", "", "", ""] && sized.lines.count == 4)
}

@Test func keysAndPastes() {
    #expect(TerminalKey.up.bytes(cursorKeys: false) == Array("\u{1B}[A".utf8) && TerminalKey.up.bytes(cursorKeys: true) == Array("\u{1B}OA".utf8))
    let one = TerminalPaste("ls -l\r\n")
    #expect(!one.asksFirst && one.bytes(marked: false) == Array("ls -l".utf8))
    let two = TerminalPaste("a\r\nb\u{1B}[201~\u{3}")
    #expect(two.asksFirst && two.lines == 2 && two.bytes(marked: false) == Array("a\rb[201~".utf8))
    #expect(two.bytes(marked: true) == Array("\u{1B}[200~a\rb[201~\u{1B}[201~".utf8))
    #expect(TerminalPaste("\n\n").asksFirst)
    #expect(TerminalPaste(String(repeating: "x", count: 200_000)).tooLong)
}

// Colours

@Test func coloursAreWrittenInEachFormat() {
    let orange = PickedColor(red: 228, green: 106, blue: 60)
    #expect(PickedColor.Format.allCases.map { orange.text($0) } == ["#E46A3C", "rgb(228, 106, 60)", "hsl(16, 76%, 56%)"])
    for (r, g, b, text) in [(0, 0, 0, "hsl(0, 0%, 0%)"), (255, 255, 255, "hsl(0, 0%, 100%)"), (0, 0, 255, "hsl(240, 100%, 50%)"),
                            (255, 0, 1, "hsl(0, 100%, 50%)"), (0, 128, 0, "hsl(120, 100%, 25%)")] {
        #expect(PickedColor(red: UInt8(r), green: UInt8(g), blue: UInt8(b)).text(.hsl) == text)
    }
    #expect(PickedColor(srgb: 1.2, -0.1, .nan) == PickedColor(red: 255, green: 0, blue: 0))
}

@Test func recentColoursAreFewAndUnrepeated() throws {
    var book = ColorBook()
    for value in 0..<20 { book.add(PickedColor(red: UInt8(value), green: 0, blue: 0)) }
    #expect(book.colors.count == ColorBook.limit && book.colors.first?.red == 19)
    book.add(PickedColor(red: 15, green: 0, blue: 0))
    #expect(book.colors.count == ColorBook.limit && book.colors.first?.red == 15)
    book.remove(PickedColor(red: 15, green: 0, blue: 0))
    #expect(!book.colors.contains { $0.red == 15 })
    #expect(try JSONDecoder().decode(ColorBook.self, from: JSONEncoder().encode(book)) == book)
    book.clear()
    #expect(book.colors.isEmpty)
}

// Sets

private let switches = ["music", "volume", "timer", "downloads", "terminal", "color", "mirror"]

@Test func aSetNeverTurnsOnWhatNeedsAPermission() {
    for set in IslandSet.all {
        var settings = Settings()
        for id in switches { settings.setIsland(id, on: false) }
        let change = set.change(settings, known: switches)
        #expect(Set(change.on).isDisjoint(with: Settings.islandAskFirst) && Set(change.available).isSubset(of: Settings.islandAskFirst))
        settings.apply(change)
        #expect(Settings.islandAskFirst.isSubset(of: settings.islandHidden))
        #expect(set.change(settings, known: switches).isEmpty)
    }
}

@Test func aSetCanBeUndoneAlsoAfterARestart() throws {
    var settings = Settings()
    settings.setIsland("mirror", on: true)
    settings.setIsland("timer", on: false)
    let before = settings.islandHidden
    let minimal = try #require(IslandSet.all.first { $0.name == "Minimal" })
    let change = minimal.change(settings, known: switches)
    #expect(change.off.contains("mirror") && !change.off.contains("timer") && change.available.isEmpty)
    settings.apply(change)
    #expect(settings.islandHidden.contains("mirror") && !settings.islandHidden.contains("music"))
    settings = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(settings))
    settings.undoIslandSet()
    #expect(settings.islandHidden == before && settings.islandUndo.isEmpty)
}

@Test func aSetLeavesARunningShellAlone() throws {
    let minimal = try #require(IslandSet.all.first { $0.name == "Minimal" })
    var settings = Settings()
    let change = minimal.change(settings, known: switches, inUse: ["terminal"])
    #expect(change.kept == ["terminal"] && !change.off.contains("terminal") && change.off.contains("color"))
    settings.apply(change)
    #expect(!settings.islandHidden.contains("terminal") && settings.islandUndo["terminal"] == nil)
    // Nor does undoing a set that had turned it on.
    settings = Settings()
    settings.setIsland("terminal", on: false)
    settings.apply(try #require(IslandSet.all.first { $0.name == "Developer" }).change(settings, known: switches))
    var busy = settings
    settings.undoIslandSet()
    busy.undoIslandSet(inUse: ["terminal"])
    #expect(settings.islandHidden.contains("terminal") && !busy.islandHidden.contains("terminal"))
}

@Test func olderSettingsStillLoadWithTheNewPartsOff() throws {
    let old = try JSONDecoder().decode(Settings.self, from: Data(#"{"version":6,"islandOff":["timer"],"islandOn":["downloads"]}"#.utf8))
    #expect(old.islandHidden.isSuperset(of: ["timer", "mirror"]) && !old.islandHidden.contains("downloads") && old.islandUndo.isEmpty)
}
