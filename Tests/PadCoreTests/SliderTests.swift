import Foundation
import Testing
@testable import PadCore

private func slide(_ config: SliderConfig, from: (Double, Double), to: (Double, Double)) -> [Step] {
    var engine = SliderEngine()
    _ = engine.feed([Touch(id: 1, x: from.0, y: from.1)], active: true, config: config)
    return engine.feed([Touch(id: 1, x: to.0, y: to.1)], active: true, config: config)
}

private var allEdges: Sliders {
    var sliders = Sliders()
    sliders.bottom.function = .scroll
    return sliders
}

@Test func bottomSliderIsPositionInTrackByDefault() {
    #expect(Sliders().bottom.function == .trackPosition)
    var off = Sliders()
    off.bottom.function = .off
    #expect(slide(off.config, from: (0.3, 0.05), to: (0.42, 0.05)) == [])
}

@Test func bottomSliderStepsSideways() {
    #expect(slide(allEdges.config, from: (0.3, 0.05), to: (0.41, 0.05)) == [Step(.bottom, 1), Step(.bottom, 1)])
    #expect(slide(allEdges.config, from: (0.5, 0.05), to: (0.44, 0.3)) == [Step(.bottom, -1)])
}

@Test func sideEdgesTakeTheBottomCorners() {
    #expect(slide(allEdges.config, from: (0.05, 0.05), to: (0.05, 0.11)) == [Step(.left, 1)])
}

@Test func sensitivityScalesTravelAndIsClamped() {
    var sliders = Sliders()
    sliders.right.sensitivity = 2
    #expect(slide(sliders.config, from: (0.95, 0.2), to: (0.95, 0.3)).count == 4)
    sliders.right.sensitivity = 100
    #expect(sliders.config.travel[.right] == SliderEngine.stepTravel / 2)
}

@Test func offEdgeDoesNothing() {
    var sliders = Sliders()
    sliders.right.function = .off
    #expect(slide(sliders.config, from: (0.95, 0.2), to: (0.95, 0.5)) == [])
}

@Test func m2SettingsFileGetsDefaultSliders() throws {
    let data = Data(#"{"version":1,"showIndicator":true}"#.utf8)
    let settings = try JSONDecoder().decode(Settings.self, from: data)
    #expect(settings.global.sliders == Sliders())
    #expect(settings.haptics)
}

@Test func keyStrokesGoBothWays() {
    #expect(KeyStroke.step(.undoRedo, forward: false) == KeyStroke(6, KeyStroke.command))
    #expect(KeyStroke.step(.undoRedo, forward: true) == KeyStroke(6, KeyStroke.command | KeyStroke.shift))
    #expect(KeyStroke.step(.desktops, forward: false)?.code == 123)
    for function in [SliderFunction.zoom, .tabs, .desktops, .undoRedo, .apps] {
        #expect(KeyStroke.step(function, forward: true) != KeyStroke.step(function, forward: false))
    }
    #expect(KeyStroke.step(.volume, forward: true) == nil)
}

@Test func trackPositionText() {
    #expect(Player.describe("65 200\n") == "1:05 / 3:20")
    #expect(Player.describe("") == nil)
}

@Test func keyCodesFollowTheLayout() {
    // German-like: z and y swapped, "+" where US has "]", no "=" key.
    let german: [UInt16: String] = [16: "z", 6: "y", 30: "+", 44: "-"]
    let ascii: [UInt16: String] = [6: "z", 24: "=", 27: "-"]
    let codes = KeyCodes.resolve([{ german[$0] }, { ascii[$0] }])
    #expect([codes.z, codes.zoomIn, codes.zoomOut] == [16, 30, 44])
    #expect(KeyCodes.resolve([]) == KeyCodes())
    #expect(KeyStroke.step(.undoRedo, forward: false, codes: codes)?.code == 16)
}

@Test func sentModifierAvoidsTheHeldSide() {
    let command = Modifier.command
    #expect(command.freeKey { _ in false } == 55)
    #expect(command.freeKey { $0 == 55 } == 54)
    #expect(command.freeKey { _ in true } == nil)
    // "Either Command" held on the left: the flags say which side, the other is free.
    #expect(command.freeKey { command.flagsShow($0, in: 0x10_0108) } == 54)
}

@Test func sentModifierKeepsWhatTheUserHolds() {
    let command = Modifier.command
    let leftHeld: UInt64 = 0x10_0108
    #expect(command.flags(pressing: 54, held: leftHeld) == 0x10_0018)
    #expect(command.flags(releasingWhileHeld: leftHeld) == 0x10_0008)
    #expect(command.flags(releasingWhileHeld: 0x100) == 0)      // nothing left held
    #expect(Modifier.control.flags(pressing: 59, held: leftHeld) == 0x14_0009)
}

@Test func switcherRefusesStepsFromAnEndedGesture() {
    var state = SwitcherState()
    let gesture = state.generation
    let accepted = state.accepts(gesture)
    state.holding(55)
    let released = state.end()
    let stale = state.accepts(gesture)
    let again = state.end()
    #expect(accepted && !stale)
    #expect(released == 55 && again == nil)
}

@Test func playingPlayerWinsThenPaused() {
    #expect(Player.choose([(.music, "paused\n"), (.spotify, "playing\n")]) == .spotify)
    #expect(Player.choose([(.music, "stopped\n"), (.spotify, "paused\n")]) == .spotify)
    #expect(Player.choose([(.music, "stopped"), (.spotify, "stopped")]) == .music)
    #expect(Player.choose([]) == nil)
}

@Test func seeksCoalesce() {
    var queue = SeekQueue()
    let first = queue.add(5)
    let second = queue.add(5)
    let total = queue.drain()
    let next = queue.add(-5)
    #expect([first, second, next] == [true, false, true])
    #expect(total == 10)
}

@Test func edgeWidthIsAdjustableAndClamped() {
    let wide = Sliders().config(edgeWidth: 0.4)
    #expect(slide(wide, from: (0.65, 0.2), to: (0.65, 0.26)) == [Step(.right, 1)])
    #expect(slide(Sliders().config, from: (0.65, 0.2), to: (0.65, 0.26)) == [])
    #expect(Sliders().config(edgeWidth: 1).edgeWidth == SliderEngine.edgeWidthRange.upperBound)
}
