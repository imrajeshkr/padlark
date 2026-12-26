import Foundation
import Testing
@testable import PadCore

@Test func rulerStepsByOneMinuteThenByFive() {
    let all = TimerRuler.steps.map(TimerRuler.minutes(step:))
    #expect(all == Array(1...60) + Array(stride(from: 65, through: 180, by: 5)))
    for minutes in TimerRuler.minutes {
        let place = TimerRuler.place(of: minutes)
        #expect((TimerRuler.first...TimerRuler.last).contains(place))
        #expect(!all.contains(minutes) || TimerRuler.minutes(at: place) == minutes)
    }
    #expect(TimerRuler.minutes(at: -9) == 1 && TimerRuler.minutes(at: 500) == 180 && TimerRuler.minutes(at: .nan) == 1)
    #expect(TimerRuler.minutes(at: 60.4) == 60 && TimerRuler.minutes(at: 60.6) == 65)
}

@Test func steppingGoesToTheNextStepEvenFromBetweenTwo() {
    #expect([25, 60, 65, 67, 180].map { TimerRuler.next($0, up: true) } == [26, 65, 70, 70, 180])
    #expect([25, 1, 65, 67, 61].map { TimerRuler.next($0, up: false) } == [24, 1, 60, 65, 60])
}

@Test func numbersStandAtEvenPlaces() {
    let numbered = TimerRuler.steps.filter(TimerRuler.isMajor(step:)).map(TimerRuler.minutes(step:))
    #expect(numbered == [1] + Array(stride(from: 5, through: 60, by: 5)) + [90, 120, 150, 180])
}

@Test func typingTakesDigitsOnlyAndStaysInRange() {
    var setting = TimerSetting(25)
    setting.beginTyping()
    #expect(setting.type("4") == "4" && setting.minutes == 4)
    #expect(setting.type("4a2.") == "42" && setting.minutes == 42)
    #expect(setting.type("425") == "180" && setting.minutes == 180)
    #expect(setting.type("99999999999999999999") == "180")
    #expect(setting.type("007") == "7")
    #expect(setting.type("٣٠") == "30")
    #expect(setting.type("0") == "" && setting.minutes == 25)      // nothing typed: as before
    _ = setting.type("90")
    setting.endTyping()
    #expect(!setting.typing && setting.minutes == 90)
    setting.beginTyping()
    _ = setting.type("3")
    setting.endTyping(cancel: true)
    #expect(!setting.typing && setting.minutes == 90)
    #expect(TimerSetting().minutes == 25 && TimerSetting(0).minutes == 1 && TimerSetting(999).minutes == 180)
    #expect(TimerSetting(25).end(from: 1000) == 2500)
}

@Test func theRulerFollowsTheFingerAndSnapsWhenItRests() {
    var slide = RulerSlide(25)
    slide.grab(at: 0)
    slide.move(by: 2.3, at: 0.01)
    #expect(slide.place == 27.3 && !slide.gliding)
    slide.release(at: 1)        // long still: no fling
    #expect(slide.gliding)
    var last = slide.place
    for frame in 1...60 {
        slide.advance(to: 1 + Double(frame) / 60)
        #expect(slide.place <= last)
        last = slide.place
    }
    #expect(slide.place == 27 && !slide.gliding)
}

@Test func aFlingCarriesOnAndEndsOnAStep() {
    var slide = RulerSlide(20)
    slide.grab(at: 0)
    for frame in 1...10 { slide.move(by: 0.45, at: Double(frame) * 0.01) }
    let lifted = slide.place
    slide.release(at: 0.105)
    slide.advance(to: 0.115)
    // As fast as the finger was, 45 steps a second.
    #expect(abs((slide.place - lifted) / 0.01 - 45) < 5)
    var time = 0.115
    while slide.advance(to: time), time < 5 { time += 1.0 / 120 }
    #expect(time < 3 && slide.place == slide.place.rounded() && (36...40).contains(slide.place))
}

@Test func theRulerStopsAtItsEndsAndUnderAFinger() {
    var slide = RulerSlide(80)
    slide.grab(at: 0)
    slide.move(by: 50, at: 0.02)
    #expect(slide.place == TimerRuler.last)
    slide.release(at: 0.03)
    #expect(!slide.gliding)
    slide.grab(at: 1)
    slide.move(by: -6, at: 1.05)
    slide.release(at: 1.06)
    slide.grab(at: 1.2)
    let caught = slide.place
    slide.advance(to: 2)
    #expect(!slide.gliding && slide.place == caught)
    slide.release(at: 2)
    slide.advance(to: 4)
    #expect(slide.place == caught.rounded())
}

@Test func fingersThatRestAndThenMoveStillEndOnAStep() {
    var slide = RulerSlide(20)
    slide.go(to: 40, at: 0, animated: true)
    slide.grab(at: 0.05)        // may begin
    slide.grab(at: 0.06)        // began
    let caught = slide.place
    #expect(caught != caught.rounded())
    slide.release(at: 0.2)
    slide.advance(to: 3)
    #expect(slide.place == caught.rounded() && !slide.gliding)
    slide.grab(at: 4)
    slide.release(at: 4.1)
    #expect(!slide.gliding)
}

@Test func turningBackNeverFlingsTheOldWay() {
    for start in [20.0, 80] {        // the second runs into the end first
        var slide = RulerSlide(start)
        slide.grab(at: 0)
        for frame in 1...8 { slide.move(by: 1, at: Double(frame) * 0.01) }
        for frame in 9...10 { slide.move(by: -0.4, at: Double(frame) * 0.01) }
        let lifted = slide.place
        slide.release(at: 0.105)
        slide.advance(to: 5)
        #expect(slide.place < lifted - 3)
    }
}

@Test func withoutMomentumTheRulerSnapsAtOnce() {
    var slide = RulerSlide(20)
    slide.grab(at: 0)
    slide.move(by: 3.4, at: 0.01)
    slide.release(at: 0.02, momentum: false)
    #expect(slide.place == 23 && !slide.gliding)
    slide.go(to: 40, at: 1, animated: false)
    #expect(slide.place == 40 && !slide.gliding)
}

@Test func touchingTheRulerLeavesATypedTimeAlone() {
    var slide = RulerSlide(TimerRuler.place(of: 67))
    slide.grab(at: 0)
    slide.release(at: 0.1)
    #expect(slide.place == TimerRuler.place(of: 67) && !slide.gliding)
}

@Test func aVerticalScrollNeverMovesTheRuler() {
    var axis = ScrollAxis()
    let sideways = [(1.0, 0.0), (2, 1), (5, 40)].map { axis.take(x: $0.0, y: $0.1) }
    #expect(sideways == [0, 3, 5])
    axis = ScrollAxis()
    let vertical = [(1.0, -3.0), (30, 0)].map { axis.take(x: $0.0, y: $0.1) }
    #expect(vertical == [0, 0])
}

@Test func ticksComeOncePerStepAndNotInABuzz() {
    var ticks = StepTicks()
    let steps = [(5, 0), (6, 0.1), (6, 0.3), (7, 0.4), (8, 0.41), (8, 0.6), (9, 0.7)]
    // Not where it starts, nor right after another.
    #expect(steps.map { ticks.shouldTick(step: $0.0, at: $0.1) } == [false, true, false, true, false, false, true])
}

@Test func extendingARunningTimerMakesItLongerAsAWhole() throws {
    var timer = Countdown(seconds: 600, at: 0)
    timer.extend(by: 300, most: 10_800, at: 100)
    #expect(timer.total == 900 && timer.remaining(at: 100) == 800)
    // It is all still there after a restart, though more is left than was set.
    let data = try JSONEncoder().encode(timer.saved(at: 100, date: 5000))
    let again = Countdown(try JSONDecoder().decode(Countdown.Saved.self, from: data), at: 0, date: 5000)
    #expect(again.total == 900 && again.remaining(at: 0) == 800)
}

@Test func extendingWorksWhilePausedAndStopsAtTheLimit() {
    var timer = Countdown(seconds: 600, at: 0)
    timer.pause(at: 100)
    timer.extend(by: 300, most: 10_800, at: 999)
    #expect(timer.paused && timer.total == 900 && timer.remaining(at: 999) == 800)
    var long = Countdown(seconds: 10_800, at: 0)
    #expect(long.room(for: 300, most: 10_800, at: 30) == 0)
    long.extend(by: 300, most: 10_800, at: 120.5)
    // Whole seconds only, so ring and sign agree.
    #expect(long.total == 10_920 && long.remaining(at: 120.5) == 10_799.5)
    var over = Countdown(seconds: 60, at: 0)
    over.extend(by: 300, most: 10_800, at: 61)
    #expect(over.finished(at: 61) && over.total == 60)
}
