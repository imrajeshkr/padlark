import AppKit
import AVFoundation
import PadCore
import SwiftUI
import Testing
@testable import Padlark

@MainActor private func wait(_ seconds: Double = 8, for condition: () -> Bool) async -> Bool {
    let end = Date(timeIntervalSinceNow: seconds)
    while !condition(), Date() < end { try? await Task.sleep(for: .milliseconds(20)) }
    return condition()
}

private func temporary() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(path: "padlark-\(UUID().uuidString)").resolvingSymlinksInPath()
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

private func alive(_ pid: pid_t) -> Bool { kill(pid, 0) == 0 }

@Test func everySwitchIsPartOfASet() {
    // A new feature belongs in the sets too, or they always turn it off.
    let inSets = IslandSet.all.reduce(into: Set<String>()) { $0.formUnion($1.features) }
    #expect(Set(Island.switches.map(\.0)).isSubset(of: inSets))
    #expect(inSets.subtracting(Island.switches.map(\.0)).isEmpty)
    // And has one place in the settings, with those that ask apart.
    let shown = IslandSettings.groups.flatMap(\.ids)
    #expect(shown.count == Island.switches.count && Set(shown) == Set(Island.switches.map(\.0)))
    #expect(Set(IslandSettings.groups.dropFirst(2).flatMap(\.ids)) == PadCore.Settings.islandAskFirst)
}

// The shell: /bin/sh in an empty folder that is also its home.

@MainActor @Suite(.serialized) struct ShellTests {
    private func shell(_ folder: URL) throws -> ShellSession {
        let session = try ShellSession(shell: "/bin/sh", folder: folder.path,
                                       environment: ["HOME": folder.path, "PATH": "/usr/bin:/bin", "TERM": "xterm-256color", "PS1": "$ "],
                                       columns: 80, rows: 8)
        session.run()
        return session
    }

    private func text(_ session: ShellSession) -> String {
        let screen = session.current
        return screen.text(from: .init(line: 0, column: 0), to: .init(line: screen.lines.upperBound, column: 0))
    }

    private func number(_ name: String, in folder: URL) -> pid_t? {
        (try? String(contentsOf: folder.appending(path: name), encoding: .utf8)).flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    @Test func runsCommandsInAnOrdinaryTerminal() async throws {
        // The app ignores these; the shell and its programs must not.
        let before = signal(SIGINT, SIG_IGN)
        defer { signal(SIGINT, before) }
        let folder = try temporary()
        defer { try? FileManager.default.removeItem(at: folder) }
        let session = try shell(folder)
        defer { session.end() }
        session.send(Array("echo $((40+2)) $0; stty size; pwd\r".utf8))
        #expect(await wait { text(session).contains("42 -sh") && text(session).contains("\n8 80\n") && text(session).contains("\n\(folder.path)\n") })
        #expect(session.folder?.resolvingSymlinksInPath().path == folder.path)
        // Not under this app's name, so not with its permissions.
        if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") {
            typealias Responsible = @convention(c) (pid_t) -> pid_t
            #expect(unsafeBitCast(symbol, to: Responsible.self)(session.pid) == session.pid)
        }
        session.resize(columns: 60, rows: 9)
        session.send(Array("stty size\r".utf8))
        #expect(await wait { text(session).contains("\n9 60\n") })
        session.send(Array("sleep 60; echo stopped $?\r".utf8))
        try await Task.sleep(for: .milliseconds(400))
        session.send([3])
        session.send(Array("echo after\r".utf8))
        #expect(await wait(3) { text(session).contains("\nafter\n") })
    }

    @Test func lineEditingOfAnInteractiveShellDrawsRight() async throws {
        let folder = try temporary()
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("PS1='> '\n".utf8).write(to: folder.appending(path: ".zshrc"))
        let session = try ShellSession(shell: "/bin/zsh", folder: folder.path,
                                       environment: ["HOME": folder.path, "PATH": "/usr/bin:/bin", "TERM": "xterm-256color", "LC_CTYPE": "UTF-8"],
                                       columns: 40, rows: 8)
        session.run()
        defer { session.end() }
        #expect(await wait { text(session).hasPrefix(">") })
        session.send(Array("echo one two".utf8))
        // A word back, a letter in between, then the end of the line and enter.
        session.send(TerminalKey.wordLeft.bytes(cursorKeys: false) + Array("X".utf8) + [5, 13])
        #expect(await wait { text(session).hasPrefix("> echo one Xtwo\none Xtwo\n>") })
        // The last command again, longer than the width, then deleted.
        session.send(TerminalKey.up.bytes(cursorKeys: session.current.cursorKeys) + Array(String(repeating: "y", count: 40).utf8))
        #expect(await wait { text(session).contains("echo one Xtwo" + String(repeating: "y", count: 40)) })
        session.send([21])
        #expect(await wait { text(session).trimmingCharacters(in: .whitespacesAndNewlines) == "> echo one Xtwo\none Xtwo\n>" })
    }

    @Test func leavesNoProcessBehind() async throws {
        let folder = try temporary()
        defer { try? FileManager.default.removeItem(at: folder) }
        let session = try shell(folder)
        // Job control gives each its own group. One ignores being asked to stop, one
        // has lost its parent, and one is in front.
        for line in ["set -m", "sleep 300 & echo $! > plain", "(trap '' HUP TERM; echo $(exec sh -c 'echo $PPID') > deaf; while :; do sleep 1; done) &",
                     "(sleep 300 & echo $! > orphan)", "sh -c 'echo $$ > front; exec sleep 300'"] {
            session.send(Array((line + "\r").utf8))
            try await Task.sleep(for: .milliseconds(150))
        }
        let names = ["plain", "deaf", "orphan", "front"]
        #expect(await wait { names.allSatisfy { number($0, in: folder) != nil } })
        let pids = names.compactMap { number($0, in: folder) } + [session.pid]
        #expect(pids.count == 5 && pids.allSatisfy(alive))
        let start = Date()
        session.end()
        #expect(Date().timeIntervalSince(start) < 1.5)
        // At once, not some time later: the app is about to quit.
        #expect(pids.filter(alive).isEmpty)
        session.end()
    }

    @Test func endingByItselfIsNoticedAndCleansUp() async throws {
        let folder = try temporary()
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = IslandModel()
        let feature = TerminalFeature { [self] _, _ in try shellNotRunning(folder) }
        feature.start(model)
        #expect(feature.session == nil && feature.state == .idle)     // not before it is opened
        feature.fit(columns: 80, rows: 8)
        let session = try #require(feature.session)
        feature.send(Array("nohup sleep 300 >/dev/null 2>&1 & echo $! > left\r".utf8))
        #expect(await wait { number("left", in: folder) != nil })
        let left = try #require(number("left", in: folder))
        feature.pasted("echo one\necho two")
        #expect(feature.paste?.lines == 2)
        try await Task.sleep(for: .milliseconds(200))
        #expect(!text(session).contains("echo one"))
        feature.confirmPaste()
        #expect(await wait { text(session).contains("\none\n") })
        feature.send(Array("\rexit\r".utf8))
        #expect(await wait { feature.state == .ended })
        #expect(!alive(left) && !alive(session.pid))
        feature.stop()
        #expect(feature.state == .idle && feature.session == nil)
    }

    @Test func keysReachTheShellOnlyThroughTheView() async throws {
        _ = NSApplication.shared
        let folder = try temporary()
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = IslandModel(), feature = TerminalFeature { [self] _, _ in try shellNotRunning(folder) }
        feature.start(model)
        defer { feature.stop() }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 120), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let view = TerminalView(feature)
        view.frame = NSRect(x: 0, y: 0, width: 560, height: 120)
        window.contentView = view
        #expect(await wait { feature.state == .running })
        func press(_ text: String, code: UInt16 = 0, _ flags: NSEvent.ModifierFlags = []) {
            view.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
                                                context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!)
        }
        for letter in "echo $((6*7))z" { press(String(letter)) }
        press("\u{7F}", code: 51)
        press("\r", code: 36)
        #expect(await wait { feature.session.map { text($0).contains("\n42\n") } == true })
        press("\u{4}", code: 2, .control)
        #expect(await wait { feature.state == .ended })
        window.contentView = nil
    }

    private func shellNotRunning(_ folder: URL) throws -> ShellSession {
        try ShellSession(shell: "/bin/sh", folder: folder.path, environment: ["HOME": folder.path, "PATH": "/usr/bin:/bin", "PS1": "$ "],
                         columns: 80, rows: 8)
    }

    @Test func aFloodOfOutputStaysBoundedAndStops() async throws {
        let folder = try temporary()
        defer { try? FileManager.default.removeItem(at: folder) }
        let session = try shell(folder)
        var draws = 0
        session.changed = { draws += 1 }
        session.send(Array("yes\r".utf8))
        try await Task.sleep(for: .seconds(1))
        #expect(draws > 3 && draws < 40)
        #expect(session.current.lines.count < 2300)
        session.end()
        #expect(!alive(session.pid))
    }

    @Test func aClosedTerminalIsNeverUsedAgain() async throws {
        let folder = try temporary()
        defer { try? FileManager.default.removeItem(at: folder) }
        for last in ["exit", "exec sleep 20 <&- >&- 2>&-"] {
            let session = try shell(folder)
            #expect(await wait { text(session).contains("$") })
            let before = open("/dev/null", O_RDONLY)     // the lowest free number, as a mark
            close(before)
            session.send(Array((last + "\r").utf8))
            try await Task.sleep(for: .milliseconds(700))
            // Whatever gets the freed number must not be written to, resized or closed.
            let files = (0..<12).map { open(folder.appending(path: "f\($0)").path, O_CREAT | O_RDWR, 0o600) }
            session.send(Array("stray\r".utf8))
            session.resize(columns: 50, rows: 5)
            #expect(!session.busy)
            try await Task.sleep(for: .milliseconds(200))
            session.end()
            session.send(Array("stray\r".utf8))
            session.resize(columns: 40, rows: 4)
            try await Task.sleep(for: .milliseconds(200))
            for file in files {
                #expect(fcntl(file, F_GETFD) >= 0 && lseek(file, 0, SEEK_END) == 0)
                close(file)
            }
            #expect(!alive(session.pid))
        }
    }

    @Test func onlyRunningProgramsMakeItBusy() async throws {
        let folder = try temporary()
        defer { try? FileManager.default.removeItem(at: folder) }
        let life = TerminalLife(), feature = TerminalFeature(life: life) { [self] _, _ in try shellNotRunning(folder) }
        let model = IslandModel()
        feature.start(model)
        #expect(!life.running && !life.busy)
        feature.fit(columns: 80, rows: 8)
        let session = try #require(feature.session)
        #expect(await wait { text(session).contains("$") })
        #expect(life.running && !life.busy && !EndingToggle<EmptyView>.asks(on: false, endsShell: true, life: life))
        feature.send(Array("sleep 60\r".utf8))
        #expect(await wait { life.busy })
        #expect(EndingToggle<EmptyView>.asks(on: false, endsShell: true, life: life))
        #expect(!EndingToggle<EmptyView>.asks(on: true, endsShell: true, life: life) && !EndingToggle<EmptyView>.asks(on: false, endsShell: false, life: life))
        feature.send([3])
        #expect(await wait { !life.busy })
        feature.send(Array("sleep 60 &\r".utf8))
        #expect(await wait { life.busy })
        feature.stop()
        #expect(!life.running && !life.busy)
    }

    @Test func theShellSaysWhoseItIs() { #expect(ShellSession.environment["PADLARK_TERMINAL"] == "1") }

    @Test func aMissingShellFails() {
        #expect(throws: ShellSession.Failed.self) { try ShellSession(shell: "/nonexistent/sh", columns: 80, rows: 8) }
    }
}

// Colours and Mirror

@MainActor @Test func aPickIsCopiedAndKept() throws {
    let folder = try temporary(), board = NSPasteboard(name: .init("padlark-test-\(UUID().uuidString)"))
    defer {
        try? FileManager.default.removeItem(at: folder)
        board.releaseGlobally()
    }
    let model = IslandModel(), feature = ColorFeature(directory: folder, board: board)
    feature.start(model)
    feature.picked(NSColor(srgbRed: 1, green: 0.5, blue: 0, alpha: 1))
    #expect(board.string(forType: .string) == "#FF8000")
    feature.copy(feature.book.colors[0], .hsl)
    feature.picked(NSColor(white: 0, alpha: 1))
    #expect(board.string(forType: .string) == "hsl(0, 0%, 0%)")
    feature.stop()
    let again = ColorFeature(directory: folder, board: board)
    again.start(model)
    #expect(again.book.colors.map { $0.text(.hex) } == ["#000000", "#FF8000"])
    again.remove(again.book.colors[0])
    #expect(again.selected?.text(.hex) == "#FF8000")
    again.clear()
    #expect(again.selected == nil && again.book.colors.isEmpty)
}

private final class FakeCamera: MirrorCamera {
    var access = AVAuthorizationStatus.authorized
    var asked = 0, on = false
    var answers: [(Bool) -> Void] = []
    var failed: () -> Void = {}
    var layer: CALayer?
    func ask(_ answer: @escaping (Bool) -> Void) { asked += 1; answers.append(answer) }
    func start(_ answer: @escaping (Bool) -> Void) { on = true; answer(true) }
    func stop() { on = false }
}

@MainActor @Test func theCameraIsOnOnlyWhileMirrorShows() {
    let system = NotificationCenter()
    let model = IslandModel(), camera = FakeCamera(), mirror = MirrorFeature(camera: camera, system: system)
    mirror.start(model)
    #expect(!camera.on && camera.asked == 0)
    model.open = true
    #expect(!camera.on)
    model.view = "mirror"
    #expect(camera.on && mirror.state == .running)
    model.view = IslandModel.now
    #expect(!camera.on)
    model.view = "mirror"
    model.open = false
    #expect(!camera.on && mirror.state == .off)
    model.open = true
    #expect(camera.on)
    NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
    #expect(!camera.on && mirror.state == .paused)
    for name in ["com.apple.screenIsLocked", "com.apple.screensaver.didstart"] {
        mirror.look()
        #expect(camera.on)
        system.post(name: .init(name), object: nil)
        #expect(!camera.on && mirror.state == .paused)
    }
    mirror.look()
    camera.failed()
    #expect(!camera.on && mirror.state == .unavailable)
    mirror.look()
    mirror.stop()
    #expect(!camera.on && mirror.state == .off)
}

@MainActor @Test func theCameraIsAskedForOnceAndALateYesDoesNotTurnItOn() {
    let model = IslandModel(), camera = FakeCamera(), mirror = MirrorFeature(camera: camera)
    camera.access = .notDetermined
    mirror.start(model)
    #expect(camera.asked == 0)
    (model.view, model.open) = ("mirror", true)
    #expect(camera.asked == 1 && mirror.state == .asking)
    model.open = false
    camera.answers[0](true)
    #expect(!camera.on && mirror.state == .off)
    model.open = true
    camera.answers[1](false)
    #expect(!camera.on && mirror.state == .denied)
    mirror.stop()
}
