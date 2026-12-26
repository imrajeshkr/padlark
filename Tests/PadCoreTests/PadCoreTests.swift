import Testing
@testable import PadCore

private func touch(_ x: Double, _ y: Double, id: Int = 1) -> Touch { Touch(id: id, x: x, y: y) }

@Test func slidingAnEdgeStepsBothWays() {
    var engine = SliderEngine()
    #expect(engine.feed([touch(0.95, 0.20)], active: true) == [])
    #expect(engine.feed([touch(0.95, 0.30)], active: true) == [Step(.right, 1), Step(.right, 1)])
    #expect(engine.feed([touch(0.95, 0.32)], active: true) == [])
    #expect(engine.feed([touch(0.95, 0.24)], active: true) == [Step(.right, -1)])
}

@Test func landingZoneOwnsTheFinger() {
    var engine = SliderEngine()
    _ = engine.feed([touch(0.05, 0.2)], active: true)
    #expect(engine.feed([touch(0.5, 0.26)], active: true) == [Step(.left, 1)])
    _ = engine.feed([], active: true)
    _ = engine.feed([touch(0.5, 0.2, id: 2)], active: true)
    #expect(engine.feed([touch(0.95, 0.8, id: 2)], active: true) == [])
}

@Test func secondFingerCancelsUntilAllLift() {
    var engine = SliderEngine()
    _ = engine.feed([touch(0.95, 0.2)], active: true)
    _ = engine.feed([touch(0.95, 0.2), touch(0.5, 0.5, id: 2)], active: true)
    #expect(engine.feed([touch(0.95, 0.6)], active: true) == [])
    _ = engine.feed([], active: true)
    _ = engine.feed([touch(0.95, 0.2, id: 3)], active: true)
    #expect(engine.feed([touch(0.95, 0.26, id: 3)], active: true) == [Step(.right, 1)])
}

@Test func travelBeforeActivationDoesNotCount() {
    var engine = SliderEngine()
    _ = engine.feed([touch(0.95, 0.1)], active: false)
    #expect(engine.feed([touch(0.95, 0.8)], active: false) == [])
    #expect(engine.feed([touch(0.95, 0.86)], active: true) == [Step(.right, 1)])
}

@Test func trackpadsDoNotDisturbEachOther() {
    var bank = PadBank()
    func feed(_ device: Int, _ touches: [Touch]) -> [Step] {
        bank.feed(device: device, touches, at: 0, active: true, widths: [1.0 / 3, 1.0 / 3, 1.0 / 3]).steps
    }
    _ = feed(1, [touch(0.95, 0.2)])
    _ = feed(2, [touch(0.5, 0.5), touch(0.6, 0.5, id: 2)])
    _ = feed(2, [])
    #expect(feed(1, [touch(0.95, 0.26)]) == [Step(.right, 1)])
}

@Test func queuedStepsCoalesce() {
    var queue = StepQueue()
    let empty = queue.add([])
    let first = queue.add([Step(.right, 1), Step(.right, 1)])
    let second = queue.add([Step(.right, 1), Step(.left, 1), Step(.left, -1)])
    let drained = queue.drain()
    let afterDrain = queue.add([Step(.left, -1)])
    #expect([empty, first, second, afterDrain] == [false, true, false, true])
    #expect(drained == [.right: 3])
}
