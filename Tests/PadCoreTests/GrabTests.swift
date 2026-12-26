import Foundation
import Testing
@testable import PadCore

private func hub(active: Bool = true) -> PadHub {
    let hub = PadHub()
    hub.setActive(active)
    hub.setButtons([Action(.previous), Action(.playPause), Action(.next)])
    return hub
}

/// A finger resting at x since time 0, then pressed at time 1.
private func press(_ x: Double, y: Double = 0.5, hub: PadHub, fingers: Int = 1, trackpad: Bool = true) -> PadHub.Click {
    let touches = (0..<fingers).map { Touch(id: $0, x: x, y: y) }
    _ = hub.frame(device: 1, touches, at: 0)
    return hub.mouseDown(fromTrackpad: trackpad, now: { 1 })
}

@Test func pressNearASideGrabsItsSliderAndIsSwallowedAsAPair() {
    let pad = hub()
    let click = press(0.65, hub: pad)
    let steps = pad.frame(device: 1, [Touch(id: 0, x: 0.65, y: 0.56)], at: 1.1).steps
    #expect(click.swallow && click.grabbed == .right && !click.waited)
    #expect(steps == [Step(.right, 1)])
    #expect(pad.owned == .right)
    let up = pad.mouseUp()
    let again = pad.mouseUp()
    #expect(up && !again)
    #expect(press(0.35, hub: hub()).grabbed == .left)
}

@Test func pressElsewhereIsANormalClick() {
    #expect(press(0.5, hub: hub()) == PadHub.Click(swallow: false, waited: false))
    #expect(press(0.9, hub: hub(), fingers: 2).swallow == false)
    #expect(press(0.9, hub: hub(active: false)).swallow == false)
    #expect(press(0.9, hub: hub(), trackpad: false).swallow == false)
}

@Test func tapToClickOvertakingItsLiftDoesNotGrab() {
    let pad = hub()
    _ = pad.frame(device: 1, [Touch(id: 0, x: 0.9, y: 0.5)], at: 0)
    DispatchQueue.global().asyncAfter(deadline: .now() + 0.02) { _ = pad.frame(device: 1, [], at: 0.1) }
    let click = pad.mouseDown(fromTrackpad: true, now: { 0.1 }, patience: 2)
    #expect(click == PadHub.Click(swallow: false, waited: true))
}

@Test func offSideCannotBeGrabbed() {
    let pad = hub()
    var sliders = Sliders()
    sliders.right.function = .off
    pad.setSliders(sliders.config)
    #expect(press(0.9, hub: pad).swallow == false)
}

@Test func versionThreeEdgeWidthMovesToTheNewDefault() throws {
    let saved = try JSONDecoder().decode(Settings.self, from: Data(#"{"version":3,"edgeWidth":0.25}"#.utf8))
    let chosen = try JSONDecoder().decode(Settings.self, from: Data(#"{"version":3,"edgeWidth":0.3}"#.utf8))
    #expect(saved.edgeWidth == 0.09 && chosen.edgeWidth == 0.3 && saved.version == Settings.currentVersion)
}

@Test func oldDefaultsMoveToTheNewOnes() throws {
    let old = #"{"version":2,"activation":{"keys":[{"kind":"command","side":"right"}]},"edgeWidth":0.12,"indicator":"indicator"}"#
    let moved = try JSONDecoder().decode(Settings.self, from: Data(old.utf8))
    #expect(moved == Settings())
    let chosen = #"{"version":2,"activation":{"keys":[{"kind":"fn","side":"either"}]},"edgeWidth":0.18,"indicator":"none"}"#
    let kept = try JSONDecoder().decode(Settings.self, from: Data(chosen.utf8))
    #expect(kept.activation == ActivationKeys([ActivationKey(.fn)]) && kept.edgeWidth == 0.18 && kept.indicator == .none)
}

@Test func pressAfterASecondFingerDoesNotSwallow() {
    let pad = hub()
    _ = pad.frame(device: 1, [Touch(id: 0, x: 0.9, y: 0.5), Touch(id: 1, x: 0.5, y: 0.5)], at: 0)
    _ = pad.frame(device: 1, [Touch(id: 0, x: 0.9, y: 0.5)], at: 0.5)
    #expect(pad.mouseDown(fromTrackpad: true, now: { 1 }) == PadHub.Click(swallow: false, waited: false))
}

@Test func pressOnTheButtonRowFiresItOnceAsAPair() {
    let pad = hub()
    let click = press(0.54, y: 0.99, hub: pad)
    let lifted = pad.frame(device: 1, [], at: 1.1).button
    let up = pad.mouseUp()
    let again = pad.mouseUp()
    #expect(click.swallow && click.button == Action(.playPause) && click.grabbed == nil)
    #expect(lifted == nil)
    #expect(up && !again)
    #expect(press(0.95, y: 1.0, hub: hub()).button == Action(.next))
    #expect(press(0.0, y: 0.92, hub: hub()).button == Action(.previous))   // tap slack, not a grab
}

@Test func aQuickPressDoesNotAlsoTap() {
    let pad = hub()
    _ = pad.frame(device: 1, [Touch(id: 0, x: 0.5, y: 0.99)], at: 0)
    let click = pad.mouseDown(fromTrackpad: true, now: { 0.1 }, patience: 0.01)
    let lifted = pad.frame(device: 1, [], at: 0.2).button
    #expect(click.button == Action(.playPause) && lifted == nil)
}

@Test func pressInTheMiddleOrWithoutThePadIsAClick() {
    #expect(press(0.5, y: 0.6, hub: hub()).swallow == false)
    #expect(press(0.5, y: 0.99, hub: hub(active: false)).swallow == false)
    #expect(press(0.5, y: 0.99, hub: hub(), fingers: 2).swallow == false)
    #expect(press(0.5, y: 0.99, hub: hub(), trackpad: false).swallow == false)
}

@Test func slidingDownFromTheRowThenPressingIsNotAButton() {
    let pad = hub()
    _ = pad.frame(device: 1, [Touch(id: 0, x: 0.5, y: 0.99)], at: 0)
    _ = pad.frame(device: 1, [Touch(id: 0, x: 0.5, y: 0.6)], at: 0.5)
    #expect(pad.mouseDown(fromTrackpad: true, now: { 1 }).button == nil)
}

private func bottomHub() -> PadHub {
    let pad = PadHub()
    pad.setActive(true)
    pad.setButtons([Action(.previous), Action(.playPause), Action(.next)])
    pad.setSliders(Sliders().config(edgeWidth: 0.09, buttonsAtBottom: true))
    return pad
}

@Test func pressOnABottomRowFiresAndEndsTheSlide() {
    let pad = bottomHub()
    _ = pad.frame(device: 1, [Touch(id: 0, x: 0.5, y: 0.02)], at: 0)
    #expect(pad.mouseDown(fromTrackpad: true, now: { 1 }).button == Action(.playPause))
    let after = pad.frame(device: 1, [Touch(id: 0, x: 0.8, y: 0.02)], at: 1.1)
    #expect(after.steps == [] && after.button == nil)
}

@Test func slidingAlongTheRowThenPressingFiresNothingAndKeepsTheClick() {
    let pad = bottomHub()
    _ = pad.frame(device: 1, [Touch(id: 0, x: 0.5, y: 0.05)], at: 0)
    _ = pad.frame(device: 1, [Touch(id: 0, x: 0.6, y: 0.05)], at: 0.1)
    let click = pad.mouseDown(fromTrackpad: true, now: { 1 })
    #expect(click.button == nil && click.swallow && click.grabbed == .bottom)
}
