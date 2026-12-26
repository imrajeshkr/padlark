import CoreGraphics
import Foundation
import Testing
@testable import PadCore

/// Lands a finger, optionally moves it, lifts it; returns the button fired.
private func tap(x: Double, y: Double = 0.97, to: (Double, Double)? = nil, duration: Double = 0.1,
                 active: Bool = true, fingers: Int = 1) -> Int? {
    var recognizer = TapRecognizer()
    let touches = (0..<fingers).map { Touch(id: $0, x: x, y: y) }
    _ = recognizer.feed(touches, at: 0, active: active, widths: [1.0 / 3, 1.0 / 3, 1.0 / 3])
    if let to { _ = recognizer.feed([Touch(id: 0, x: to.0, y: to.1)], at: 0.05, active: active, widths: [1.0 / 3, 1.0 / 3, 1.0 / 3]) }
    return recognizer.feed([], at: duration, active: active, widths: [1.0 / 3, 1.0 / 3, 1.0 / 3])
}

@Test func topRowTapPicksTheColumn() {
    #expect(tap(x: 0.1) == 0)
    #expect(tap(x: 0.5) == 1)
    #expect(tap(x: 1.0) == 2)
}

@Test func onlyShortStillSingleTopRowTapsFire() {
    #expect(tap(x: 0.5, y: 0.5) == nil)
    #expect(tap(x: 0.5, duration: 0.5) == nil)
    #expect(tap(x: 0.5, to: (0.6, 0.97)) == nil)
    #expect(tap(x: 0.5, fingers: 2) == nil)
    #expect(tap(x: 0.5, active: false) == nil)
}

@Test func physicalClickCancelsTheTap() {
    var recognizer = TapRecognizer()
    _ = recognizer.feed([Touch(id: 1, x: 0.5, y: 0.97)], at: 0, active: true, widths: [1.0 / 3, 1.0 / 3, 1.0 / 3])
    recognizer.cancel()
    let fired = recognizer.feed([], at: 0.1, active: true, widths: [1.0 / 3, 1.0 / 3, 1.0 / 3])
    #expect(fired == nil)
}

@Test func onlyTheClickAfterAButtonTapIsSwallowed() {
    var filter = TapClickFilter()
    var results: [Bool] = []
    results.append(filter.mouseDown(at: 1, fromTrackpad: true, fingersDown: false))       // no tap before
    filter.buttonTapped(at: 2)
    results.append(filter.mouseDown(at: 2.05, fromTrackpad: true, fingersDown: false))    // tap-to-click
    results.append(filter.mouseUp())
    results.append(filter.mouseUp())
    filter.buttonTapped(at: 3)
    results.append(filter.mouseDown(at: 3.05, fromTrackpad: true, fingersDown: true))     // physical click
    filter.buttonTapped(at: 4)
    results.append(filter.mouseDown(at: 5, fromTrackpad: true, fingersDown: false))       // too late
    filter.buttonTapped(at: 6)
    results.append(filter.mouseDown(at: 6.05, fromTrackpad: false, fingersDown: false))  // a mouse
    results.append(filter.mouseDown(at: 6.1, fromTrackpad: true, fingersDown: false))    // disarmed by it
    #expect(results == [false, true, true, false, false, false, false, false])
}

private func temporaryStore() -> SettingsStore {
    SettingsStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
}

@Test func settingsSurviveSaveAndLoad() throws {
    var store = temporaryStore()
    let fresh = store.load()
    #expect(fresh.settings == Settings() && fresh.problem == nil)
    var settings = Settings()
    settings.activation = ActivationKeys([ActivationKey(.option, .left)])
    settings.global.buttons[0] = Action(.mute)
    try store.save(settings)
    let reloaded = store.load()
    #expect(reloaded.settings == settings)
}

@Test func missingFieldsTakeDefaults() throws {
    var store = temporaryStore()
    try store.save(Settings())
    try Data(#"{"version":1,"showIndicator":false}"#.utf8).write(to: store.url)
    let loaded = store.load().settings
    #expect(loaded.indicator == .none)
    #expect(loaded.global.buttons == Settings().global.buttons)
}

@Test func corruptOrNewerFileIsKeptAside() throws {
    for content in ["not json", #"{"version":99}"#, #"{"version":1,"buttons":[]}"#] {
        var store = temporaryStore()
        try store.save(Settings())
        try Data(content.utf8).write(to: store.url)
        let loaded = store.load()
        #expect(loaded.settings == Settings() && loaded.problem != nil)
        let folder = store.url.deletingLastPathComponent()
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(names.count == 1 && names[0].hasPrefix("settings.json.corrupt-"))
    }
}

@Test func unreadableFileIsNeverOverwritten() throws {
    var store = temporaryStore()
    // A directory where the file should be: it exists but cannot be read.
    try FileManager.default.createDirectory(at: store.url, withIntermediateDirectories: true)
    let loaded = store.load()
    #expect(loaded.problem != nil)
    #expect(throws: SettingsStore.Blocked.self) { try store.save(Settings()) }
}

@Test func unmovableBadFileIsNeverOverwritten() throws {
    var store = temporaryStore()
    try store.save(Settings())
    try Data("not json".utf8).write(to: store.url)
    let folder = store.url.deletingLastPathComponent().path
    try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder) }
    let loaded = store.load()
    #expect(loaded.problem != nil)
    #expect(throws: SettingsStore.Blocked.self) { try store.save(Settings()) }
}

private func topTap(_ hub: PadHub, liftAt time: Double? = nil) -> Action? {
    _ = hub.frame(device: 1, [Touch(id: 1, x: 0.5, y: 0.97)], at: 0)
    return time.flatMap { hub.frame(device: 1, [], at: $0).button }
}

private func readyHub() -> PadHub {
    let hub = PadHub()
    hub.setActive(true)
    hub.setButtons([Action(.previous), Action(.playPause), Action(.next)])
    return hub
}

@Test func clickAfterTheLiftIsSwallowedAtOnce() {
    let hub = readyHub()
    let fired = topTap(hub, liftAt: 0.1)
    let click = hub.mouseDown(fromTrackpad: true, now: { 0.11 })
    #expect(fired == Action(.playPause))
    #expect(click == PadHub.Click(swallow: true, waited: false))
}

@Test func clickThatOvertakesTheLiftWaitsForIt() {
    let hub = readyHub()
    _ = topTap(hub)
    DispatchQueue.global().asyncAfter(deadline: .now() + 0.02) { _ = hub.frame(device: 1, [], at: 0.1) }
    let click = hub.mouseDown(fromTrackpad: true, now: { 0.1 }, patience: 2)
    #expect(click == PadHub.Click(swallow: true, waited: true))
}

@Test func physicalPressInTheTopRowFiresAtThePress() {
    let hub = readyHub()
    _ = topTap(hub)
    let click = hub.mouseDown(fromTrackpad: true, now: { 0.05 }, patience: 0.01)
    let fired = hub.frame(device: 1, [], at: 0.1).button
    #expect(click == PadHub.Click(swallow: true, waited: true, button: Action(.playPause), buttonIndex: 1))
    #expect(fired == nil)
}

@Test func edgeColumnInTheTopRowSlidesOnceItMovesVertically() {
    var engine = SliderEngine()
    _ = engine.feed([Touch(id: 1, x: 1.0, y: 0.95)], active: true)
    let still = engine.feed([Touch(id: 1, x: 1.0, y: 0.93)], active: true)
    #expect(still == [] && engine.owned == nil)
    let slid = engine.feed([Touch(id: 1, x: 1.0, y: 0.83)], active: true)
    #expect(slid == [Step(.right, -1), Step(.right, -1)] && engine.owned == .right)
}

@Test func middleOfTheTopRowNeverSlides() {
    var engine = SliderEngine()
    _ = engine.feed([Touch(id: 1, x: 0.5, y: 0.95)], active: true)
    let steps = engine.feed([Touch(id: 1, x: 0.5, y: 0.4)], active: true)
    #expect(steps == [])
}

@Test func aStillTapInTheCornerIsStillAButtonAndASlideIsNot() {
    #expect(tap(x: 0.98, y: 0.95) == 2)
    #expect(tap(x: 0.98, y: 0.95, to: (0.98, 0.9)) == nil)
}

@Test func aVerticalSlideNearPreviousOrNextDrivesThatSide() {
    func slide(from x: Double, to end: (Double, Double)) -> [Step] {
        var engine = SliderEngine()
        _ = engine.feed([Touch(id: 1, x: x, y: 0.97)], active: true)
        return engine.feed([Touch(id: 1, x: end.0, y: end.1)], active: true)
    }
    #expect(slide(from: 0.68, to: (0.68, 0.86)) == [Step(.right, -1), Step(.right, -1)])
    #expect(slide(from: 0.33, to: (0.33, 0.91)) == [Step(.left, -1)])
    #expect(slide(from: 0.6, to: (0.6, 0.5)) == [])          // further in than 35%
    #expect(slide(from: 0.68, to: (0.95, 0.91)) == [])       // mostly sideways
}

@Test func fullPadIsDrawnLifeSize() {
    let screen = CGSize(width: 1512, height: 982)
    let size = lifeSize(padMM: CGSize(width: 130, height: 80), screenMM: CGSize(width: 302.4, height: 196),
                        screenPoints: screen)
    #expect(size == CGSize(width: 650, height: 400))
    #expect(lifeSize(padMM: .zero, screenMM: CGSize(width: 300, height: 200), screenPoints: screen) == nil)
    let huge = lifeSize(padMM: CGSize(width: 1000, height: 500), screenMM: CGSize(width: 302.4, height: 196),
                        screenPoints: screen)
    #expect(huge!.width <= screen.width && huge!.height <= screen.height)
}

@Test func aTapJustUnderTheRowStillCounts() {
    #expect(tap(x: 0.5, y: 0.95) == 1)
    #expect(tap(x: 0.5, y: 0.86) == 1)      // within the slack under the 12% row
    #expect(tap(x: 0.5, y: 0.84) == nil)
}

@Test func theRowHeightSettingMovesEveryBoundary() throws {
    let tall = Sliders().config(edgeWidth: 0.09, rowHeight: 0.2)
    var recognizer = TapRecognizer()
    _ = recognizer.feed([Touch(id: 1, x: 0.5, y: 0.82)], at: 0, active: true, widths: [1], row: tall)
    let fired = recognizer.feed([], at: 0.1, active: true, widths: [1], row: tall)
    #expect(fired == 0)
    var stroke = StrokeRecorder()
    _ = stroke.feed([Touch(id: 1, x: 0.5, y: 0.85)], active: true, sliders: tall)
    _ = stroke.feed([Touch(id: 1, x: 0.5, y: 0.4)], active: true, sliders: tall)
    let drawn = stroke.feed([], active: true, sliders: tall)
    #expect(drawn == nil)
    let old = try JSONDecoder().decode(Settings.self, from: Data(#"{"version":4,"edgeWidth":0.18,"topHeight":9}"#.utf8))
    #expect(old.edgeWidth == 0.09 && old.rowHeight == SliderEngine.rowHeightRange.upperBound)
}

private let bottomRow = Sliders().config(edgeWidth: 0.09, buttonsAtBottom: true)

private func play(_ path: [(Double, Double)], _ config: SliderConfig = bottomRow) -> (steps: [Step], button: Int?) {
    var pad = PadBank()
    var steps: [Step] = []
    for (index, point) in path.enumerated() {
        steps += pad.feed(device: 1, [Touch(id: 1, x: point.0, y: point.1)], at: Double(index) * 0.02,
                          active: true, widths: [0.33, 0.34, 0.33], sliders: config).steps
    }
    let button = pad.feed(device: 1, [], at: 0.1, active: true, widths: [0.33, 0.34, 0.33], sliders: config).button
    return (steps, button)
}

@Test func aBottomRowTapIsAButtonAndASlideAlongItIsTheSlider() {
    let tap = play([(0.5, 0.05)])
    #expect(tap.steps == [] && tap.button == 1)
    let along = play([(0.5, 0.05), (0.61, 0.05)])
    #expect(along.steps == [Step(.bottom, 1), Step(.bottom, 1)] && along.button == nil)
    #expect(play([(0.1, 0.05), (0.04, 0.05)]).steps == [Step(.bottom, -1)])
    #expect(play([(0.5, 0.95)]).button == nil)      // the top is free now
}

@Test func upFromABottomCornerIsTheSideSliderAndTheMiddleIsNot() {
    #expect(play([(0.95, 0.05), (0.95, 0.16)]).steps == [Step(.right, 1), Step(.right, 1)])
    #expect(play([(0.3, 0.05), (0.3, 0.16)]).steps == [Step(.left, 1), Step(.left, 1)])
    #expect(play([(0.5, 0.05), (0.5, 0.4)]).steps == [])
}

@Test func aTopRowSharesNothingWithTheBottomSlider() {
    let top = Sliders().config(edgeWidth: 0.09)
    #expect(play([(0.5, 0.95), (0.7, 0.95)], top).steps == [])
    #expect(play([(0.5, 0.05), (0.61, 0.05)], top).steps == [Step(.bottom, 1), Step(.bottom, 1)])
}

@Test func theNewDefaultsReplaceTheSavedOldOnes() throws {
    let old = try JSONDecoder().decode(Settings.self, from: Data(#"{"version":5,"topHeight":0.07,"global":{"sliders":{"left":{"function":"brightness","sensitivity":1},"right":{"function":"volume","sensitivity":1},"bottom":{"function":"off","sensitivity":1}}}}"#.utf8))
    #expect(old.rowHeight == 0.12 && old.buttonPosition == .bottom)
    #expect(old.global.sliders.bottom.function == .trackPosition)
}
