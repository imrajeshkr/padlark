import Foundation
import Testing
@testable import PadCore

/// A folder of its own for each test, gone afterwards.
private func inFolder(_ body: (URL) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "padlark-\(UUID().uuidString)").resolvingSymlinksInPath()
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(folder)
}

private func names(_ folder: URL) throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() }

@Test func notesSurviveARestartAndABadFileIsKeptAside() throws {
    try inFolder { folder in
        var file = KeptFile<NoteBook>(folder.appending(path: "sub/notes.json"))
        let fresh = file.load()
        #expect(fresh.value == nil && fresh.problem == nil)
        var book = NoteBook()
        book.edit("One")
        try file.save(book)
        let again = file.load()
        #expect(again.value == book && again.problem == nil)
        try Data("not json".utf8).write(to: file.url)
        let bad = file.load()
        #expect(bad.value == nil && bad.problem != nil)
        let kept = try #require(try names(folder.appending(path: "sub")).first { $0.contains("corrupt") })
        #expect(try String(contentsOf: folder.appending(path: "sub/\(kept)"), encoding: .utf8) == "not json")
        try file.save(book)     // the bad one is out of the way
    }
}

@Test func anUnreadableFileIsNeverWrittenOver() throws {
    try inFolder { folder in
        var file = KeptFile<NoteBook>(folder.appending(path: "notes.json"))
        try Data("precious".utf8).write(to: file.url)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.url.path)
        let loaded = file.load()
        #expect(loaded.value == nil && loaded.problem != nil)
        #expect(throws: KeptFile<NoteBook>.Blocked.self) { try file.save(NoteBook()) }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.url.path)
        #expect(try String(contentsOf: file.url, encoding: .utf8) == "precious")
    }
}

@Test func thereIsAlwaysANoteAndBlanksDoNotPileUp() throws {
    var book = NoteBook()
    book.add()
    #expect(book.notes.count == 1)
    book.edit("  \n\n  Title here \nmore")
    #expect(book.current.title == "Title here")
    let first = book.selected
    book.add()
    book.add()
    #expect(book.notes.count == 2 && book.current.title == "New note")
    book.edit("Second")
    book.deleteCurrent()
    #expect(book.selected == first && book.notes.count == 1)
    book.deleteCurrent()
    #expect(book.notes.count == 1 && book.current.isBlank)
    let empty = try JSONDecoder().decode(NoteBook.self, from: Data(#"{"notes":[],"selected":"\#(UUID().uuidString)"}"#.utf8))
    #expect(empty.notes.count == 1 && empty.current.id == empty.selected)
}

@Test func theShelfFollowsAFileAndLeavesItAlone() throws {
    try inFolder { folder in
        let file = folder.appending(path: "a.txt"), moved = folder.appending(path: "b.txt")
        try Data("a".utf8).write(to: file)
        let added = Shelf.items(for: [file, file, URL(string: "https://example.com")!], besides: [])
        #expect(added.new.count == 1 && added.failed == 0 && Shelf.items(for: [file], besides: added.new).new.isEmpty)
        // As after a restart.
        let item = try #require(try JSONDecoder().decode([ShelfItem].self, from: JSONEncoder().encode(added.new)).first)
        #expect(item.locate()?.url.lastPathComponent == "a.txt")
        try FileManager.default.moveItem(at: file, to: moved)
        let found = try #require(item.locate())
        #expect(found.url.lastPathComponent == "b.txt" && item.refreshed(at: found.url, stale: true).name == "b.txt")
        #expect(try names(folder) == ["b.txt"])
        try FileManager.default.removeItem(at: moved)
        #expect(item.locate() == nil && item.name == "a.txt")
        #expect(Shelf.items(for: [file], besides: []).failed == 1)
    }
}

@Test func aFileInTheTrashIsMissing() throws {
    try inFolder { folder in
        let file = folder.appending(path: "a.txt"), trash = folder.appending(path: ".Trash")
        try Data("a".utf8).write(to: file)
        let item = try #require(ShelfItem(file))
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: file, to: trash.appending(path: "a.txt"))
        #expect(item.locate() == nil)
    }
}

@Test func onlyANewDragOfFilesFromOutsideCounts() {
    var drag = DragWatch()
    drag.dragged(count: 5) { true }      // no press seen
    #expect(!drag.carrying)
    drag.pressed(count: 5, onIsland: false)
    drag.dragged(count: 5) { true }      // files left over from an earlier drag
    #expect(!drag.carrying)
    drag.dragged(count: 6) { false }     // text, or a window
    #expect(!drag.carrying)
    drag.dragged(count: 6) { true }
    #expect(drag.carrying)
    drag.released()
    #expect(!drag.carrying)
    drag.pressed(count: 6, onIsland: true)
    drag.dragged(count: 7) { true }      // taken from the shelf
    #expect(!drag.carrying)
}

@Test func filesInTemporaryFoldersAreTold() {
    for path in ["/tmp/a", "/private/tmp/a", "/var/folders/ab/cd/T/TemporaryItems/NSIRD_screencaptureui_x/Screenshot.png",
                 "/private/var/folders/ab/cd/T/a.png", "/Volumes/Disk/.TemporaryItems/a",
                 "/Users/me/Library/Containers/app/Data/tmp/a"] {
        #expect(Shelf.isTemporary(URL(fileURLWithPath: path)), "\(path)")
    }
    for path in ["/Users/me/tmp/a", "/Users/me/Desktop/a.png", "/Volumes/tmp/a", "/var/log/a",
                 "/Users/me/Library/Containers/app/Data/Documents/a", "/Users/me/Containers", "/Users/me/Containers/x"] {
        #expect(!Shelf.isTemporary(URL(fileURLWithPath: path)), "\(path)")
    }
}

@Test func readingsAreSpacedOnlyWhileDownloading() {
    var pace = ReadPace()
    #expect(pace.wait(at: 10, downloading: true) == 0)
    #expect(pace.wait(at: 10.5, downloading: true) == 1)
    #expect(pace.wait(at: 11.5, downloading: true) == 0)
    #expect(pace.wait(at: 11.6, downloading: false) == 0)
}

private let start = Date(timeIntervalSince1970: 1_000_000)
private func entry(_ name: String, size: Int? = 1, added: Double = 0, changed: Double = 0) -> DownloadEntry {
    DownloadEntry(url: URL(fileURLWithPath: "/d/\(name)"), added: start + added, changed: start + changed, size: size)
}
private func finished(_ before: [DownloadEntry], _ after: [DownloadEntry]) -> Int {
    var tracker = DownloadsTracker()
    let first = tracker.update(before)
    return first + tracker.update(after)
}

@Test func aDownloadFinishesWhenItsFileArrives() {
    let old = entry("old.pdf")
    #expect(finished([], [old]) == 0)
    #expect(finished([old, entry("a.pdf.crdownload")], [old, entry("a.pdf")]) == 1)
    #expect(finished([old, entry("Unconfirmed 1.crdownload")], [old, entry("b.pdf")]) == 1)
    #expect(finished([entry("a.pdf", size: 0), entry("xyz.pdf.part")], [entry("a.pdf")]) == 1)        // Firefox
    #expect(finished([entry("a.zip.download", size: nil), entry("a.zip")], [entry("a.zip")]) == 1)    // Safari, in two steps
    #expect(finished([old, entry("a.pdf.crdownload")], [old]) == 0)                                   // cancelled
    #expect(finished([entry("a.pdf", size: 0), entry("xyz.pdf.part")], []) == 0)
    #expect(finished([entry("a.part"), entry("b.part")], [entry("a"), entry("b")]) == 2)
    #expect(finished([entry("a.part"), entry("Unconfirmed 1.crdownload")], [entry("a")]) == 1)        // one of them cancelled
}

@Test func aDeadDownloadStopsCounting() {
    var tracker = DownloadsTracker()
    _ = tracker.update([entry("a.part", changed: 0), entry("b.part", changed: 100), entry("c")])
    #expect(tracker.active(at: start + 110).count == 2 && tracker.nextStall(at: start + 110) == 10)
    #expect(tracker.active(at: start + 121).map(\.name) == ["b.part"])
    #expect(tracker.active(at: start + 500).isEmpty && tracker.nextStall(at: start + 500) == nil)
}

@Test func recentDownloadsAreNewestFirstWithoutPartialFiles() {
    let many = (0..<30).map { entry("f\($0)", added: Double($0)) }
    let recent = DownloadsFolder.recent(many + [entry("x.part", added: 99), entry("x", size: 0, added: 98)])
    #expect(recent.count == DownloadsFolder.shown && recent.first?.name == "f29")
    #expect(DownloadsFolder.recent([entry("empty", size: 0)]).count == 1)
}

@Test func aFolderIsReadAndASafariDownloadIsAsFreshAsItsContents() throws {
    try inFolder { folder in
        let package = folder.appending(path: "a.zip.download"), inside = package.appending(path: "a.zip")
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: inside)
        try Data().write(to: folder.appending(path: ".hidden"))
        let later = Date(timeIntervalSinceNow: 1000)
        try FileManager.default.setAttributes([.modificationDate: later], ofItemAtPath: inside.path)
        let entries = try DownloadsFolder.read(folder)
        #expect(entries.count == 1 && entries[0].isPartial && entries[0].finalName == "a.zip")
        #expect(abs(entries[0].changed.timeIntervalSince(later)) < 2)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
        #expect { try DownloadsFolder.read(folder) } throws: { ($0 as? CocoaError)?.code == .fileReadNoPermission }
    }
}

@Test func featuresThatAskForAccessStartOff() throws {
    let old = Data(#"{"version":6,"islandOff":["timer"]}"#.utf8)
    var settings = try JSONDecoder().decode(Settings.self, from: old)
    let others = Settings.islandAskFirst.subtracting(["downloads", "meetings", "devices"])
    #expect(settings.islandHidden == others.union(["timer", "downloads", "meetings", "devices"]))
    settings.setIsland("downloads", on: true)
    settings.setIsland("meetings", on: true)
    settings.setIsland("devices", on: true)
    settings.setIsland("timer", on: true)
    settings.setIsland("shelf", on: false)
    settings = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(settings))
    #expect(settings.islandHidden == others.union(["shelf"]))
    settings.setIsland("downloads", on: false)
    #expect(settings.islandHidden == others.union(["shelf", "downloads"]))
}
