import AppKit
import PadCore
import SwiftUI
import Testing
@testable import Padlark

@MainActor private func inFolder(_ body: (URL) async throws -> Void) async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "padlark-\(UUID().uuidString)").resolvingSymlinksInPath()
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try await body(folder)
}

@MainActor private func wait(_ seconds: Double = 8, for condition: () -> Bool) async -> Bool {
    let end = Date(timeIntervalSinceNow: seconds)
    while !condition(), Date() < end { try? await Task.sleep(for: .milliseconds(30)) }
    return condition()
}

@MainActor private func stored(_ folder: URL) -> NoteBook? {
    var file = KeptFile<NoteBook>(folder.appending(path: "notes.json"))
    return file.load().value
}

@MainActor @Test func notesAreSavedWhileTypingOnCloseAndOnQuit() async throws {
    try await inFolder { folder in
        let model = IslandModel(), notes = NotesFeature(directory: folder)
        notes.start(model)
        model.open = true
        notes.edit("typed")
        #expect(stored(folder) == nil)
        #expect(await wait { stored(folder)?.current.text == "typed" })
        notes.edit("closed")
        model.open = false
        #expect(stored(folder)?.current.text == "closed")
        notes.edit("quit")
        notes.stop()
        #expect(stored(folder)?.current.text == "quit")
        let again = NotesFeature(directory: folder)
        again.start(model)
        #expect(again.book.current.text == "quit")
        again.delete()
        #expect(again.asking && again.book.current.text == "quit")
        again.delete(confirmed: true)
        #expect(!again.asking && again.book.current.isBlank)
        again.stop()
    }
}

@MainActor @Test func theShelfComesBackAfterARestart() async throws {
    try await inFolder { folder in
        let file = folder.appending(path: "a.txt")
        try Data("a".utf8).write(to: file)
        let model = IslandModel(), store = folder.appending(path: "store"), shelf = ShelfFeature(directory: store)
        shelf.start(model)
        shelf.take([file])
        #expect(await wait { shelf.items.count == 1 })
        let again = ShelfFeature(directory: store)
        again.start(model)
        again.look()
        let id = try #require(again.items.first?.id)
        #expect(await wait { (again.places[id] ?? nil)?.lastPathComponent == "a.txt" })
        try FileManager.default.removeItem(at: file)
        again.look()
        #expect(await wait { again.places[id] == .some(.none) })
        again.clear()
        #expect(again.items.isEmpty)
    }
}

@MainActor @Test func aDownloadIsFollowedFromStartToFinish() async throws {
    try await inFolder { folder in
        let model = IslandModel(), downloads = DownloadsFeature(folder: folder)
        downloads.start(model)
        #expect(await wait { downloads.access == .granted })
        // The event stream needs a moment before it reports.
        try await Task.sleep(for: .seconds(1))
        let partial = folder.appending(path: "a.pdf.crdownload"), whole = folder.appending(path: "a.pdf")
        try Data("a".utf8).write(to: partial)
        #expect(await wait { model.board.rows.first?.row.title == "Download" })
        #expect(model.board.sides?.right == .symbol("ellipsis"))

        let progress = Progress(totalUnitCount: 100)
        progress.kind = .file
        progress.fileOperationKind = .downloading
        progress.fileURL = whole
        progress.publish()
        progress.completedUnitCount = 42
        #expect(await wait { model.board.sides?.right == .text("42%") })
        progress.unpublish()

        try FileManager.default.moveItem(at: partial, to: whole)
        #expect(await wait { model.board.sides?.right == .text("Saved") })
        #expect(await wait { model.board.rows.isEmpty })
        #expect(downloads.recent.map(\.name) == ["a.pdf"])
        downloads.stop()
    }
}

@MainActor @Test func aRefusedFolderIsSaidSo() async throws {
    try await inFolder { folder in
        let model = IslandModel(), downloads = DownloadsFeature(folder: folder)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
        downloads.start(model)
        #expect(await wait { downloads.access == .denied })
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        downloads.read()
        #expect(await wait { downloads.access == .granted })
        downloads.stop()
    }
}

@MainActor @Test func theIslandsOwnViewLeavesDropsToTheOneAroundIt() {
    let host = NSHostingView(rootView: IslandView(model: IslandModel()))
    let drop = FileDropView(around: host)
    #expect(host.registeredDraggedTypes.isEmpty && drop.registeredDraggedTypes == [.fileURL])
}

@MainActor @Test func undoNeverReachesIntoAnotherNote() {
    var book = NoteBook()
    book.edit("first")
    let first = book.current
    book.add()
    book.edit("second")
    let second = book.current
    let page = NoteText.Coordinator(), text = NoteTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
    text.allowsUndo = true
    text.delegate = page
    func type(_ typed: String) {
        page.undo.beginUndoGrouping()
        text.insertText(typed, replacementRange: NSRange(location: 0, length: 0))
        page.undo.endUndoGrouping()
    }
    page.undo.groupsByEvent = false
    page.show(first, in: text)
    type("typed ")
    #expect(text.string == "typed first" && page.undo.canUndo)
    page.show(second, in: text)
    #expect(text.string == "second" && !page.undo.canUndo)
    type("more ")
    page.undo.undo()
    #expect(text.string == "second" && !page.undo.canUndo)
}

@MainActor @Test func aSecondCopyReadsButNeverWrites() async throws {
    try await inFolder { folder in
        // The other copy: its lock, and what it stored.
        let other = open(folder.appending(path: WriteLock.name).path, O_CREAT | O_RDWR, 0o600)
        #expect(flock(other, LOCK_EX | LOCK_NB) == 0)
        defer { close(other) }
        var book = NoteBook()
        book.edit("theirs")
        try KeptFile<NoteBook>(folder.appending(path: "notes.json")).save(book)
        try Data("bad".utf8).write(to: folder.appending(path: "shelf.json"))
        let model = IslandModel(), notes = NotesFeature(directory: folder), shelf = ShelfFeature(directory: folder)
        notes.start(model)
        shelf.start(model)
        #expect(notes.book.current.text == "theirs" && notes.problem?.contains("Another copy") == true && shelf.problem == notes.problem)
        notes.edit("mine")
        notes.stop()
        shelf.clear()
        shelf.stop()
        #expect(stored(folder)?.current.text == "theirs")
        #expect(try String(contentsOf: folder.appending(path: "shelf.json"), encoding: .utf8) == "bad")
    }
}

@MainActor @Test func aFailedSaveIsTriedAgainAndThenForgotten() async throws {
    try await inFolder { folder in
        var said: [String?] = []
        let keeper = Keeper<String>(folder.appending(path: "a.json"), retry: 0.2)
        keeper.tell = { said.append($0) }
        #expect(keeper.load() == nil)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        keeper.keep("text")
        #expect(said.last??.contains("Could not save") == true)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        #expect(await wait { said.last == .some(nil) })
        #expect(try JSONDecoder().decode(String.self, from: Data(contentsOf: folder.appending(path: "a.json"))) == "text")
    }
}

@MainActor @Test func twoQuickDropsOfOneFileKeepItOnce() async throws {
    try await inFolder { folder in
        let file = folder.appending(path: "a.txt"), other = folder.appending(path: "b.txt")
        for url in [file, other] { try Data("a".utf8).write(to: url) }
        let shelf = ShelfFeature(directory: folder.appending(path: "store"))
        shelf.start(IslandModel())
        shelf.take([file])
        shelf.take([file, other])
        #expect(await wait { shelf.items.count >= 2 })
        try await Task.sleep(for: .milliseconds(100))
        #expect(shelf.items.map(\.name).sorted() == ["a.txt", "b.txt"])
        #expect(!shelf.offer([file, URL(fileURLWithPath: "/Users/me/a")]) && shelf.drag == .temporary)
        #expect(shelf.offer([URL(fileURLWithPath: "/Users/me/a")]) && shelf.drag == .welcome)
        shelf.leave()
        #expect(shelf.drag == .none)
    }
}
