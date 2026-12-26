import Foundation
import Testing
@testable import PadCore

private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
    try JSONDecoder().decode(type, from: Data(json.utf8))
}

@Test func buttonsFromEarlierBuildsStillLoad() throws {
    let settings = try decode(Settings.self, #"{"version":1,"buttons":["previous","mute"]}"#)
    #expect(settings.global.buttons == [Action(.previous), Action(.mute)])
}

@Test func unknownActionSurvivesARoundTrip() throws {
    let action = try decode(Action.self, #"{"type":"teleport","value":"home"}"#)
    #expect(action.kind == nil && action.stroke() == nil)
    let again = try JSONDecoder().decode(Action.self, from: JSONEncoder().encode(action))
    #expect(again == action)
}

@Test func everyKeyActionHasAStroke() {
    let keyed: [Action.Kind] = [.lockScreen, .spotlight, .copy, .cut, .paste, .undo, .redo, .selectAll, .save, .find,
                                .newTab, .closeTab, .reopenTab, .nextTab, .previousTab, .newWindow, .closeWindow,
                                .minimiseWindow]
    let strokes = keyed.map { Action($0).stroke() }
    #expect(!strokes.contains(nil))
    #expect(Set(strokes.compactMap { $0.map { "\($0.code) \($0.flags)" } }).count == keyed.count)
}

@Test func screenshotVariants() {
    let area = Action(.screenshot, value: "area", clipboard: true).stroke()
    #expect(area == KeyStroke(21, KeyStroke.command | KeyStroke.shift | KeyStroke.control))
    #expect(Action(.screenshot).stroke() == KeyStroke(20, KeyStroke.command | KeyStroke.shift))
}

@Test func recordedKeysKeepTheirStrokeAndLabel() {
    let stroke = KeyStroke(21, KeyStroke.command | KeyStroke.shift)
    let action = Action(.keys, value: stroke.label(typed: "4"), stroke: stroke)
    #expect(action.stroke() == stroke)
    #expect(action.title == "⇧⌘4")
}

@Test func typingChunksKeepCharactersWhole() {
    let text = String(repeating: "a", count: 19) + "👨‍👩‍👧é\nb"
    let chunks = typingChunks(text)
    #expect(chunks == [String(repeating: "a", count: 19), "👨‍👩‍👧é", "\n", "b"])
}

@Test func customWidthsOnlyUpToThreeButtons() {
    #expect(ButtonRow.widths(count: 3, custom: [0.2, 0.6, 0.2]) == [0.2, 0.6, 0.2])
    #expect(ButtonRow.widths(count: 4, custom: [0.4, 0.2, 0.2, 0.2]) == [0.25, 0.25, 0.25, 0.25])
    #expect(ButtonRow.widths(count: 2, custom: [0.9, 0.9]) == [0.5, 0.5])
}

@Test func tapPicksTheButtonByWidth() {
    let widths = [0.2, 0.6, 0.2]
    #expect([0.19, 0.21, 0.79, 0.81, 1.0].map { ButtonRow.index(at: $0, widths: widths) } == [0, 1, 1, 2, 2])
}

@Test func movingADividerKeepsNeighboursWide() {
    let moved = ButtonRow.moving(divider: 0, to: 0.99, in: [0.3, 0.3, 0.4])
    #expect(abs(moved[0] - 0.5) < 1e-9 && abs(moved[1] - 0.1) < 1e-9 && moved[2] == 0.4)
}

@Test func linksGetAScheme() {
    let cases = [
        "  example.com/a \n": "https://example.com/a",
        "localhost:3000": "https://localhost:3000",
        "example.com:8080/x": "https://example.com:8080/x",
        "http://a.test": "http://a.test",
        "mailto:someone@example.com": "mailto:someone@example.com",
        "tel:12345": "tel:12345",
        "x-apple.systempreferences:com.apple.preference.security": "x-apple.systempreferences:com.apple.preference.security",
    ]
    for (typed, expected) in cases { #expect(linkAddress(typed) == expected) }
    #expect(linkAddress("  ") == nil)
}

@Test func unknownFieldsSurviveARoundTrip() throws {
    let json = #"{"type":"mute","later":{"on":true,"n":2,"x":1.5,"list":["a",null]}}"#
    var action = try decode(Action.self, json)
    action.value = "kept"
    let written = try JSONDecoder().decode([String: JSONValue].self, from: JSONEncoder().encode(action))
    #expect(written["later"] == .object(["on": .bool(true), "n": .integer(2), "x": .number(1.5),
                                         "list": .array([.string("a"), .null])]))
    #expect(written["value"] == .string("kept"))
}

@Test func anyHeldActivationKeyCounts() {
    let combo = ActivationKeys([ActivationKey(.command, .right), ActivationKey(.option, .right)])
    #expect(combo.isAnyPhysicallyDown(flags: 0) { $0 == 61 })
    #expect(!combo.isAnyPhysicallyDown(flags: 0) { _ in false })
}
