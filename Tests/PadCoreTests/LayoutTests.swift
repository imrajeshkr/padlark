import Foundation
import Testing
@testable import PadCore

private let line = [Recognizer.normalize([Point(0, 0), Point(0, 1)])!]

@Test func version1SettingsMoveIntoTheGlobalLayout() throws {
    var old = Layout()
    old.buttons = [Action(.mute), Action(.openLink, value: "example.com")]
    old.sliders.bottom.function = .zoom
    old.buttonWidths = [0.3, 0.7]
    old.shapes = [Shape(name: "Line", action: Action(.spotlight), samples: line)]
    var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as! [String: Any]
    object["version"] = 1
    object["haptics"] = false
    let settings = try JSONDecoder().decode(Settings.self, from: JSONSerialization.data(withJSONObject: object))
    let expected = try JSONDecoder().decode(Layout.self, from: JSONEncoder().encode(old))
    #expect(settings.global == expected)
    #expect(settings.version == Settings.currentVersion && settings.isValid && !settings.haptics && settings.apps.isEmpty)
}

@Test func theFrontAppPicksTheLayout() {
    var settings = Settings()
    var safari = Layout()
    Template.browsing.apply(to: &safari)
    settings.apps = [AppLayout(bundleID: "com.apple.Safari", name: "Safari", layout: safari)]
    #expect(settings.layout(for: "com.apple.Safari") == safari)
    #expect(settings.layout(for: "com.apple.TextEdit") == settings.global)
    #expect(settings.layout(for: nil) == settings.global)
}

@Test func templatesAreValidAndKeepShapes() {
    for template in Template.allCases {
        var layout = Layout()
        layout.shapes = [Shape(name: "Line", samples: line)]
        template.apply(to: &layout)
        #expect(layout.isValid && layout.shapes.count == 1, "\(template)")
    }
}

@Test func layoutFilesRoundTripAndRejectRubbish() throws {
    var layout = Layout()
    layout.shapes = [Shape(name: "Line", action: Action(.copy), samples: line)]
    let loaded = try LayoutFile.read(LayoutFile(layout).data())
    #expect(loaded.buttons == layout.buttons && loaded.shapes.map(\.name) == ["Line"])
    var tooMany = layout
    tooMany.buttons = Array(repeating: Action(.mute), count: 9)
    var oddSamples = layout
    oddSamples.shapes[0].samples = [[Point(0, 0)]]
    for data in [Data("x".utf8), try LayoutFile(tooMany).data(), try LayoutFile(oddSamples).data(),
                 Data(repeating: 32, count: LayoutFile.maxBytes + 1)] {
        #expect(throws: LayoutFile.Unusable.self) { try LayoutFile.read(data) }
    }
}

@Test func everyAssignmentIsListedInFull() {
    var layout = Layout()
    layout.buttons = [
        Action(.openApp, value: "/Applications/A.app"), Action(.openFile, value: "/tmp/f"),
        Action(.openFolder, value: "/tmp"), Action(.openLink, value: "file:///etc/hosts"),
        Action(.typeText, value: "echo hi\nrm x"), Action(.runShortcut, value: "Send"),
        Action(.keys, value: "Copy", stroke: KeyStroke(12, KeyStroke.command)), Action(.mute),
    ]
    var unknown = Action(.none)
    unknown.type = "shell"
    layout.shapes = [Shape(name: "Line", action: unknown, samples: line)]
    let lines = layout.assignments { "⌘key\($0.code)" }
    #expect(lines == [
        "Left edge: Display brightness", "Right edge: Volume", "Bottom edge: Position in track",
        "Button 1: open app /Applications/A.app", "Button 2: open file /tmp/f", "Button 3: open folder /tmp",
        "Button 4: open link file:///etc/hosts", "Button 5: type “echo hi⏎rm x”", "Button 6: run Shortcut “Send”",
        "Button 7: press ⌘key12", "Button 8: Mute", "Shape “Line”: unknown action “shell”",
    ])
    layout.relabelKeys { "⌘key\($0.code)" }
    #expect(layout.buttons[6].value == "⌘key12")
}

@Test func hiddenCharactersAreSpelledOut() {
    #expect(visible("a\u{202E}b\tc\u{1B}") == "a\\u{202E}b⇥c\\u{1B}")
}

@Test func panelStaysOnTheScreenWithThePointer() {
    let size = CGSize(width: 200, height: 50)
    let screen = CGRect(x: 1000, y: 0, width: 800, height: 600)
    func at(_ x: Double, _ y: Double, _ position: IndicatorPosition = .pointer) -> CGPoint {
        panelOrigin(size: size, position: position, pointer: CGPoint(x: x, y: y), screen: screen)
    }
    #expect(at(1100, 300) == CGPoint(x: 1120, y: 230))
    #expect(at(1790, 10) == CGPoint(x: 1570, y: 30))
    #expect(at(1100, 300, .bottom) == CGPoint(x: 1300, y: 80))
}

@Test func importedKeysCannotHideModifiers() {
    var layout = Layout()
    layout.buttons = [Action(.keys, stroke: KeyStroke(12, KeyStroke.command | 0x80_0000 | 0x8000_0000))]
    layout.relabelKeys { $0.label(typed: "q") }
    #expect(layout.buttons[0].value == "fn ⌘Q")
    #expect(layout.buttons[0].flags == KeyStroke.command | 0x80_0000)
    #expect(KeyStroke(123, KeyStroke.arrow | KeyStroke.control).label(typed: nil) == "⌃←")
}

@Test func unprintableKeysAreNamed() {
    #expect(KeyStroke(76, KeyStroke.command).label(typed: "\u{3}") == "⌘Keypad Enter")
    #expect(KeyStroke(115, KeyStroke.arrow).label(typed: "\u{1}") == "Home")
    #expect(KeyStroke(53, 0).label(typed: "\u{1B}") == "Esc")
    #expect(KeyStroke(200, 0).label(typed: "\u{F700}") == "key 200")
    #expect(KeyStroke(200, 0).label(typed: nil) == "key 200")
}

@Test func everyNewlineShowsAsReturn() {
    #expect(visible("a\u{0B}b\u{0C}c\u{85}d\u{2028}e\u{2029}f\r") == "a⏎b⏎c⏎d⏎e⏎f⏎")
}

@Test func importingWithoutShapesKeepsThem() {
    var mine = Layout()
    mine.shapes = [Shape(name: "Mine", samples: line)]
    var file = Layout()
    file.buttons = [Action(.mute)]
    #expect(mine.importing(file).shapes == mine.shapes && mine.importing(file).buttons == file.buttons)
    file.shapes = [Shape(name: "Theirs", samples: line)]
    #expect(mine.importing(file).shapes == file.shapes)
}

@Test func tooManyShapesStillLoadButDoNotImport() throws {
    var settings = Settings()
    settings.global.shapes = (0...Layout.maxShapes).map { Shape(name: "\($0)", samples: line) }
    #expect(settings.isValid)
    let data = try LayoutFile(settings.global).data()
    #expect(throws: LayoutFile.Unusable.self) { try LayoutFile.read(data) }
}

@Test func layoutWaitsForTheGestureToEnd() {
    var latch = LayoutLatch(app: "a")
    let whileBusy = latch.update(front: "b", busy: true)
    #expect(!whileBusy && latch.app == "a")
    let after = latch.update(front: "b", busy: false)
    #expect(after && latch.app == "b")
}

@Test func resetForgetsFingersThatNeverLifted() {
    let hub = PadHub()
    _ = hub.frame(device: 1, [Touch(id: 1, x: 0.5, y: 0.5)], at: 0)
    hub.reset()
    #expect(hub.allTouches.isEmpty)
}

@Test func storedEdgeWidthIsClamped() throws {
    let settings = try JSONDecoder().decode(Settings.self, from: Data(#"{"version":2,"edgeWidth":5}"#.utf8))
    #expect(settings.edgeWidth == SliderEngine.edgeWidthRange.upperBound)
}
