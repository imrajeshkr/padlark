import Foundation
import Testing
@testable import PadCore

@Test func countdownRunsPausesAndResumes() {
    var timer = Countdown(seconds: 60, at: 100)
    #expect(timer.remaining(at: 130) == 30 && !timer.finished(at: 130) && timer.finished(at: 160))
    timer.pause(at: 130)
    #expect(timer.paused && timer.remaining(at: 500) == 30 && !timer.finished(at: 500))
    timer.resume(at: 500)
    #expect(timer.endsAt == 530)
    timer.pause(at: 600)      // already done: stays done
    #expect(timer.finished(at: 600))
}

@Test func countdownSurvivesBeingSavedAndIsBounded() throws {
    // The clock restarts from another value; the date carries the end across.
    let timer = Countdown(seconds: 300, at: 1000)
    let data = try JSONEncoder().encode(timer.saved(at: 1100, date: 50_000))
    let again = Countdown(try JSONDecoder().decode(Countdown.Saved.self, from: data), at: 7, date: 50_050)
    #expect(again.remaining(at: 7) == 150 && again.overdue(at: 7) == nil)
    let late = Countdown(timer.saved(at: 1100, date: 50_000), at: 7, date: 50_230)
    #expect(late.finished(at: 7) && late.overdue(at: 7) == 30)
    let setBack = Countdown(timer.saved(at: 1100, date: 50_000), at: 7, date: 0)
    #expect(setBack.remaining(at: 7) == 300)
    var paused = timer
    paused.pause(at: 1100)
    #expect(Countdown(paused.saved(at: 1200, date: 0), at: 7, date: 9_999).remaining(at: 500) == 200)
    #expect(Countdown(seconds: .infinity, at: 0).remaining(at: 0) == 1)
    #expect(Countdown(seconds: 1e9, at: 0).remaining(at: 0) == Countdown.longest)
}

@Test func batteryTimeReadsAsMinutesThenHours() {
    func time(_ minutes: Int?) -> String? {
        BatteryState(percent: 50, charging: false, pluggedIn: false, minutes: minutes).time
    }
    #expect(time(45) == "45 min" && time(65) == "1:05 h" && time(nil) == nil)
}

@Test func theOpenIslandDoesNotNarrowUnderThePointer() {
    var latch = WidthLatch()
    latch.note(needed: true, open: true)
    latch.note(needed: false, open: true)      // the row was dismissed
    #expect(latch.wide(needed: false, open: true))
    latch.note(needed: false, open: false)
    #expect(!latch.wide(needed: false, open: true))
}

@Test func toolsSitOnTheStripWhileTheyFit() {
    #expect(StripIcons.fit(tools: 3, in: 92) == (3, false))
    #expect(StripIcons.fit(tools: 4, in: 92) == (2, true))
    #expect(StripIcons.fit(tools: 4, in: 180) == (4, false))
    #expect(StripIcons.fit(tools: 1, in: 20) == (0, true))
}

@Test func batteryReadsThePowerSourceDescription() {
    let plugged = BatteryState(description: ["Type": "InternalBattery", "Current Capacity": 71, "Max Capacity": 100,
                                             "Is Charging": true, "Power Source State": "AC Power",
                                             "Time to Full Charge": 42])
    #expect(plugged == BatteryState(percent: 71, charging: true, pluggedIn: true, minutes: 42))
    let low = BatteryState(description: ["Type": "InternalBattery", "Current Capacity": 15, "Max Capacity": 100,
                                         "Power Source State": "Battery Power", "Time to Empty": -1])
    #expect(low?.noteworthy == true && low?.minutes == nil)
    #expect(BatteryState(description: ["Type": "UPS"]) == nil)
    #expect(!BatteryState(percent: 80, charging: false, pluggedIn: true).noteworthy)
}

@Test func switchedOffFeaturesAreRemembered() throws {
    var settings = Settings()
    settings.islandOff = ["capsLock"]
    let again = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(settings))
    #expect(again.islandOff == ["capsLock"] && Settings().islandOff.isEmpty)
}

@Test func drawnTilesMatchWhereTheSlidersTakeAFinger() {
    for atBottom in [true, false] {
        let config = SliderConfig([.left: 0.05, .right: 0.05, .bottom: 0.05], edgeWidth: 0.09,
                                  rowHeight: 0.12, buttonsAtBottom: atBottom)
        let tiles = PadTiles(left: true, right: true, bottom: true, edgeWidth: 0.09, rowHeight: 0.12,
                             buttonsAtBottom: atBottom, widths: [0.5, 0.5])
        for x in stride(from: 0.005, to: 1, by: 0.01) {
            for y in stride(from: 0.005, to: 1, by: 0.01) {
                let point = CGPoint(x: x, y: y)
                let drawn: PadCore.Edge? = tiles.left?.contains(point) == true ? .left
                    : tiles.right?.contains(point) == true ? .right
                    : tiles.bottom?.contains(point) == true ? .bottom : nil
                #expect(SliderEngine.zone(of: Touch(id: 0, x: x, y: y), config) == drawn)
                #expect(tiles.buttons.contains { $0.contains(point) } == config.isInRow(y))
            }
        }
    }
}

@Test func aSwitchedOffEdgeGivesItsRoomToTheMiddle() {
    let tiles = PadTiles(left: false, right: true, bottom: false, edgeWidth: 0.1, rowHeight: 0.2,
                         buttonsAtBottom: false, widths: [1])
    #expect(tiles.left == nil && tiles.middle.minX == 0 && abs(tiles.middle.width - 0.9) < 1e-9)
    #expect(tiles.middle.minY == 0 && tiles.buttons[0].maxY == 1)
}

private func slide(from: Double, to: Double, seconds: Double, duration: Double, position: Double) -> (Scrub, Int) {
    var scrub = Scrub(duration: duration, x: from, at: 0)
    var ticks = 0
    let frames = Int(seconds / 0.008)
    for frame in 1...frames {
        let share = Double(frame) / Double(frames)
        if scrub.move(to: from + (to - from) * share, at: seconds * share, live: position) { ticks += 1 }
    }
    return (scrub, ticks)
}

@Test func aSlowSlideIsFineAndAFastOneGoesFurther() {
    let slow = slide(from: 0.2, to: 0.4, seconds: 2, duration: 600, position: 100).0.target - 100
    let normal = slide(from: 0.2, to: 0.4, seconds: 0.4, duration: 600, position: 100).0.target - 100
    let fast = slide(from: 0.2, to: 0.4, seconds: 0.08, duration: 600, position: 100).0.target - 100
    #expect(slow > 0 && slow < normal && normal < fast)
    #expect(normal > 20 && normal < 60)
    #expect(Scrub.span(20) == 30 && Scrub.span(36_000) == 900)
}

@Test func theTargetStaysInTheTrackAndTicksAlongTheWay() {
    let (end, ticks) = slide(from: 0, to: 1, seconds: 0.5, duration: 214, position: 200)
    #expect(end.target == 213 && end.worthSeeking && ticks >= 1)
    #expect(slide(from: 1, to: 0, seconds: 0.5, duration: 214, position: 10).0.target == 0)
}

@Test func aRestingFingerNeitherRewindsNorSeeks() {
    var still = Scrub(duration: 214, x: 0.5, at: 0)
    var ticked = false
    for second in 1...20 {
        // Playing on, with the finger shaking inside the dead zone.
        let shake = TapRecognizer.maxMovement * 0.6 * (second % 2 == 0 ? 1 : -1)
        ticked = still.move(to: 0.5 + shake, at: Double(second), live: 50 + Double(second)) || ticked
    }
    #expect(!still.moved && !still.worthSeeking && !ticked && still.target == 70)
    // Past the zone only the excess counts, on top of the live position.
    _ = still.move(to: 0.5 + TapRecognizer.maxMovement + 0.004, at: 21, live: 71)
    #expect(still.moved && still.target > 71 && still.target < 72 && !still.worthSeeking)
}

@Test func theTargetIsShownUntilThePlayerAgreesForThatItemOnly() {
    let hold = SeekHold(item: "a", target: 100, duration: 214, speed: 1, at: 10)
    #expect(hold.shows(item: "a", reported: 40, at: 10.5) == 100.5)     // still the old position
    #expect(hold.shows(item: "a", reported: 100.4, at: 10.6) == nil)
    #expect(hold.shows(item: "a", reported: 40, at: 12) == nil)         // gives up
    #expect(hold.shows(item: "b", reported: 0, at: 10.5) == nil)        // another track
}

private let finger = FingerKey(device: 1, id: 7)

@Test func liftingCommitsAndASecondFingerCancelsUntilAllLift() {
    var slide = SlideGesture()
    #expect(slide.frame([finger], owned: .bottom) == [.begin, .move])
    #expect(slide.frame([finger], owned: .bottom) == [.move])
    #expect(slide.frame([], owned: nil) == [.commit])
    _ = slide.frame([finger], owned: .bottom)
    #expect(slide.frame([finger, FingerKey(device: 1, id: 8)], owned: nil) == [.cancel])
    #expect(slide.frame([finger], owned: .bottom) == [])
    #expect(slide.frame([], owned: nil) == [])
    #expect(slide.frame([finger], owned: .bottom) == [.begin, .move])
}

@Test func onlyLettingGoOfTheKeySeeksAndTheSameFingerStartsNothingNew() {
    for seek in [true, false] {
        var slide = SlideGesture()
        _ = slide.frame([finger], owned: .bottom)
        #expect(slide.stop(seek: seek) == [seek ? .commit : .cancel])
        #expect(slide.stop(seek: true) == [])
        // A track change or a re-pressed key with the finger still down.
        #expect(slide.frame([finger], owned: .bottom) == [])
        _ = slide.frame([], owned: nil)
        #expect(slide.frame([finger], owned: .bottom) == [.begin, .move])
    }
}

@Test func theSlideBelongsToOneFingerOnOnePad() {
    for other in [FingerKey(device: 2, id: 7), FingerKey(device: 1, id: 9)] {
        var slide = SlideGesture()
        _ = slide.frame([finger], owned: .bottom)
        #expect(slide.frame([other], owned: .bottom) == [.commit])      // the first one is gone
        #expect(slide.frame([other], owned: .bottom) == [.begin, .move])
        #expect(slide.reset() == [.cancel] && !slide.sliding)
    }
}

@Test func aRestoredCountdownHasAWholeLength() {
    var timer = Countdown(seconds: 300, at: 0)
    timer.pause(at: 100.4)
    let old = Countdown.Saved(endDate: nil, left: 199.6)
    #expect(Countdown(old, at: 0, date: 0).total == 200)
}

@Test func theBatteryPictureSaysWhatIsHappening() {
    func look(_ percent: Int, charging: Bool, plugged: Bool) -> BatteryLook {
        BatteryState(percent: percent, charging: charging, pluggedIn: plugged).look
    }
    #expect(look(40, charging: true, plugged: true) == BatteryLook(percent: 40, bolt: true, green: true))
    #expect(look(100, charging: false, plugged: true) == BatteryLook(percent: 100, bolt: true, green: true))
    #expect(look(80, charging: false, plugged: true) == BatteryLook(percent: 80, bolt: true, green: false))
    #expect(look(100, charging: false, plugged: false) == BatteryLook(percent: 100, bolt: false, green: false))
    #expect(BatteryState(percent: 80, charging: false, pluggedIn: true).spoken == "Battery 80 percent, plugged in, not charging")
}
