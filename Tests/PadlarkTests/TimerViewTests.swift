import AppKit
import PadCore
import SwiftUI
import Testing
@testable import Padlark

/// Defaults of its own, so nothing of the app's is read or changed.
@MainActor private func withDefaults(_ body: (UserDefaults) async throws -> Void) async throws {
    let name = "padlark-test-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    try await body(defaults)
}

@MainActor @Test func theLastUsedTimeIsOfferedAgain() async throws {
    try await withDefaults { defaults in
        let model = IslandModel(), timer = TimerFeature(defaults: defaults)
        #expect(timer.setting.minutes == 25)
        timer.start(model)
        timer.begin(minutes: 45)
        #expect(timer.timer?.total == 2700)
        timer.extend()
        #expect(timer.timer?.total == 3000)
        let again = TimerFeature(defaults: defaults)
        #expect(again.setting.minutes == 45 && again.timer?.total == 3000)
        timer.cancel()
        again.cancel()
        #expect(TimerFeature(defaults: defaults).timer == nil && TimerFeature(defaults: defaults).setting.minutes == 45)
        // Set but not started: still there after a slip off the panel.
        timer.setting.set(12)
        model.open = true
        #expect(timer.setting.minutes == 45)
        timer.setting.set(12)
        model.open = false
        model.open = true
        #expect(timer.setting.minutes == 12)
        timer.stop()
    }
}

@MainActor @Test func aFinishedTimerIsWhatTheIslandOpensOn() async throws {
    try await withDefaults { defaults in
        // As an older version wrote it, over for long enough to stay quiet.
        let end = Date().timeIntervalSince1970 - 600
        defaults.set(Data(#"{"endDate":\#(end),"left":300}"#.utf8), forKey: "islandTimer")
        let model = IslandModel(), timer = TimerFeature(defaults: defaults)
        timer.start(model)
        #expect(model.landing == "timer")
        timer.extend()
        #expect(model.landing == nil && timer.timer?.total == 300 && timer.setting.minutes == 25)
        timer.cancel()
        #expect(model.landing == nil && timer.timer == nil)
        timer.stop()
    }
}

@MainActor @Test func typingGivesTheKeyboardBack() async throws {
    let model = IslandModel(), timer = TimerFeature(defaults: nil)
    var asked: [Bool] = []
    model.typing = { asked.append($0) }
    timer.start(model)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 130), styleMask: .borderless,
                          backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: TimerView(feature: timer))
    func editor() async -> NSTextView? {
        for _ in 0..<100 {
            window.contentView?.layoutSubtreeIfNeeded()
            if let text = window.firstResponder as? NSTextView { return text }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return nil
    }
    try await Task.sleep(for: .milliseconds(50))
    #expect(!(window.firstResponder is NSTextView) && asked.isEmpty)

    timer.beginTyping()
    var text = try #require(await editor())
    #expect(text.string == "25" && text.selectedRange().length == 2)
    text.insertText("4x2", replacementRange: text.selectedRange())
    #expect(text.string == "42" && timer.setting.minutes == 42)
    text.doCommand(by: #selector(NSResponder.moveUp(_:)))
    #expect(text.string == "43" && timer.setting.minutes == 43)
    text.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    #expect(!timer.setting.typing && timer.setting.minutes == 25 && timer.timer == nil && asked == [true, false])

    window.makeFirstResponder(nil)
    try await Task.sleep(for: .milliseconds(100))
    timer.beginTyping()
    text = try #require(await editor())
    text.insertText("999", replacementRange: text.selectedRange())
    text.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    #expect(timer.timer?.total == 10_800 && asked == [true, false, true, false])
    timer.cancel()
}

@MainActor @Test func theRulerSetsMinutesByHandAndByVoiceOver() {
    let ruler = TimerRulerView(minutes: 25)
    ruler.reduceMotion = { true }
    var minutes = 25, ticks = 0
    ruler.changed = { minutes = $0 }
    ruler.tick = { ticks += 1 }
    ruler.scroll(x: 0, y: 0, phase: .began, at: 1)
    ruler.scroll(x: -23, y: 1, phase: .changed, at: 1.1)
    #expect(minutes == 27 && ticks == 1)
    ruler.scroll(x: 0, y: 0, phase: .ended, at: 1.2)
    ruler.scroll(x: -300, y: 0, phase: [], momentum: true, at: 1.3)
    #expect(minutes == 27 && ruler.link == nil)
    // Vertical: nothing.
    ruler.scroll(x: 0, y: 5, phase: .began, at: 2)
    ruler.scroll(x: -80, y: 90, phase: .changed, at: 2.1)
    ruler.scroll(x: 0, y: 0, phase: .ended, at: 2.2)
    #expect(minutes == 27)
    let now = ProcessInfo.processInfo.systemUptime
    // A plain wheel: one step a notch, however hard; up is more.
    ruler.scroll(x: 0, y: -7, phase: [], precise: false, at: now + 3)
    #expect(minutes == 26 && ticks == 2)
    ruler.scroll(x: 0, y: 0.1, phase: [], precise: false, at: now + 4)
    ruler.scroll(x: 0, y: 0.1, phase: [], precise: false, at: now + 5)
    #expect(minutes == 28 && ticks == 4)
    ruler.scroll(x: 0.1, y: 0, phase: [], precise: false, at: now + 6)
    #expect(minutes == 27)
    ruler.show(67)
    ruler.scroll(x: 0, y: -1, phase: [], precise: false, at: now + 7)
    #expect(minutes == 65)
    ruler.show(26)
    minutes = 26
    #expect(ruler.accessibilityPerformIncrement() && minutes == 27)
    #expect(ruler.accessibilityValue() as? Int == 27 && ruler.accessibilityValueDescription() == "27 minutes")
    ruler.show(180)
    #expect(!ruler.accessibilityPerformIncrement() && ruler.accessibilityPerformDecrement() && minutes == 175)
}

@MainActor @Test func theKeyboardGoesBackOnlyAfterTheGesture() async throws {
    let model = IslandModel(), timer = TimerFeature(defaults: nil), ruler = TimerRulerView(minutes: 25)
    var asked: [Bool] = []
    model.typing = { asked.append($0) }
    timer.start(model)
    ruler.reduceMotion = { true }
    (ruler.changed, ruler.grabbed, ruler.letGo) = ({ timer.slid(to: $0) }, { timer.holdRuler() }, { timer.giveBack() })
    timer.beginTyping()
    ruler.scroll(x: 0, y: 0, phase: .began, at: 1)
    ruler.scroll(x: -40, y: 0, phase: .changed, at: 1.1)
    #expect(!timer.setting.typing && timer.setting.minutes == 29 && asked == [true])
    ruler.scroll(x: 0, y: 0, phase: .ended, at: 1.2)
    ruler.scroll(x: -9, y: 0, phase: [], momentum: true, at: 1.21)
    #expect(asked == [true])
    #expect(await until { asked == [true, false] })
    // Clicked again before the last gesture is over: the keyboard stays.
    ruler.scroll(x: 0, y: 1, phase: [], precise: false, at: 3)
    timer.beginTyping()
    try await Task.sleep(for: .milliseconds(400))
    #expect(timer.setting.typing && asked == [true, false, true])
    timer.stop()
    #expect(asked == [true, false, true, false])
}

@MainActor @Test func aRulerTakenAwayMidGlideIsSilent() async throws {
    func leave(after act: (TimerFeature) -> Void) async throws -> (minutes: Int, ticks: Int, shown: Int) {
        let timer = TimerFeature(defaults: nil), ruler = TimerRulerView(minutes: 25)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 40), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = ruler
        var ticks = 0
        ruler.reduceMotion = { false }
        (ruler.changed, ruler.tick) = ({ timer.slid(to: $0) }, { ticks += 1 })
        let now = ProcessInfo.processInfo.systemUptime
        ruler.scroll(x: 0, y: 0, phase: .began, at: now - 0.05)
        for frame in 1...4 { ruler.scroll(x: -8, y: 0, phase: .changed, at: now - 0.05 + Double(frame) * 0.01) }
        ruler.scroll(x: 0, y: 0, phase: .ended, at: now)
        #expect(ruler.link != nil)
        act(timer)
        ticks = 0
        window.contentView = NSView()
        try await Task.sleep(for: .milliseconds(50))
        #expect(ruler.link == nil)
        let result = (timer.setting.minutes, ticks, ruler.minutes)
        timer.cancel()
        return result
    }
    let left = try await leave { _ in }
    #expect(left.minutes == left.shown && left.minutes > 35 && left.ticks == 0)
    let started = try await leave { $0.begin(minutes: 5) }
    #expect(started.minutes == 5 && started.ticks == 0)
}

@MainActor @Test func aRebuiltViewKeepsTheTyping() async throws {
    // What a change of size does with Reduce Motion: the same view under a new identity.
    struct Host: View {
        @ObservedObject var timer: TimerFeature
        let size: Int
        var body: some View { TimerView(feature: timer).id(size) }
    }
    let model = IslandModel(), timer = TimerFeature(defaults: nil)
    var asked: [Bool] = []
    model.typing = { asked.append($0) }
    timer.start(model)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 130), styleMask: .borderless,
                          backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let host = NSHostingView(rootView: Host(timer: timer, size: 1))
    window.contentView = host
    timer.beginTyping()
    #expect(await until { host.layoutSubtreeIfNeeded(); return window.firstResponder is NSTextView })
    let first = timer.field
    (window.firstResponder as? NSTextView)?.insertText("4", replacementRange: NSRange(location: 0, length: 2))
    host.rootView = Host(timer: timer, size: 2)
    #expect(await until { host.layoutSubtreeIfNeeded(); return timer.field !== first && window.firstResponder is NSTextView })
    try await Task.sleep(for: .milliseconds(100))
    #expect(timer.setting.typing && asked == [true])
    let text = try #require(window.firstResponder as? NSTextView)
    text.insertText("2", replacementRange: text.selectedRange())
    #expect(text.string == "42" && timer.setting.minutes == 42)
    timer.stop()
}

@MainActor @Test func aClockChangeReachesTheOpenView() {
    let timer = TimerFeature(defaults: nil)
    var told = 0
    let watch = timer.objectWillChange.sink { told += 1 }
    NotificationCenter.default.post(name: .NSSystemClockDidChange, object: nil)
    #expect(told == 1)
    watch.cancel()
}

@MainActor private func until(_ condition: () -> Bool) async -> Bool {
    let end = Date(timeIntervalSinceNow: 4)
    while !condition(), Date() < end { try? await Task.sleep(for: .milliseconds(20)) }
    return condition()
}
