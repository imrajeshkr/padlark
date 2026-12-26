import Foundation
import Testing
@testable import PadCore

/// Points along straight segments, with a repeatable wobble like a hand's.
private func draw(_ corners: [(Double, Double)], wobble: Double = 0, scale: Double = 1,
                  at: (Double, Double) = (0, 0), steps: Int = 15) -> [Point] {
    var points: [Point] = []
    for (a, b) in zip(corners, corners.dropFirst()) {
        for step in 0..<steps {
            let t = Double(step) / Double(steps)
            let n = Double(points.count)
            points.append(Point(at.0 + scale * (a.0 + t * (b.0 - a.0) + wobble * sin(n * 1.7)),
                                at.1 + scale * (a.1 + t * (b.1 - a.1) + wobble * cos(n * 2.3))))
        }
    }
    let last = corners[corners.count - 1]
    points.append(Point(at.0 + scale * last.0, at.1 + scale * last.1))
    return points
}

private let corners: [String: [(Double, Double)]] = [
    "up": [(0.5, 0.2), (0.5, 0.6)],
    "down": [(0.5, 0.6), (0.5, 0.2)],
    "right": [(0.3, 0.4), (0.7, 0.4)],
    "left": [(0.7, 0.4), (0.3, 0.4)],
    "L": [(0.3, 0.7), (0.3, 0.3), (0.6, 0.3)],
    "V": [(0.3, 0.6), (0.45, 0.3), (0.6, 0.6)],
    "Z": [(0.3, 0.6), (0.6, 0.6), (0.3, 0.3), (0.6, 0.3)],
    "caret": [(0.3, 0.3), (0.45, 0.6), (0.6, 0.3)],
]

private func shape(_ name: String) -> Shape {
    let samples = [(0.0, 1.0), (0.008, 0.9), (0.012, 1.1)].compactMap {
        Recognizer.normalize(draw(corners[name]!, wobble: $0.0, scale: $0.1))
    }
    return Shape(name: name, samples: samples)
}

private let library = corners.keys.sorted().map(shape)

@Test func variedDrawingsMatchTheirShape() {
    for (name, path) in corners {
        for (scale, offset, wobble) in [(0.5, (0.2, 0.1), 0.01), (1.2, (-0.05, 0.0), 0.015), (0.8, (0.1, 0.2), 0.02)] {
            let drawn = draw(path, wobble: wobble * scale, scale: scale, at: offset, steps: 9)
            #expect(Recognizer.match(drawn, in: library)?.name == name, "\(name) at \(scale)")
        }
    }
}

@Test func straightLineIsNotStretched() {
    let line = Recognizer.normalize(draw(corners["right"]!, wobble: 0.01))!
    let height = line.map(\.y).max()! - line.map(\.y).min()!
    #expect(height < 0.1)
}

@Test func scribbleAndUntaughtShapesMatchNothing() {
    let scribble = draw([(0.3, 0.3), (0.7, 0.6), (0.35, 0.55), (0.65, 0.25), (0.5, 0.7), (0.3, 0.45), (0.7, 0.4)])
    let circle = (0...60).map { Point(0.5 + 0.2 * cos(Double($0) / 60 * 2 * .pi), 0.4 + 0.2 * sin(Double($0) / 60 * 2 * .pi)) }
    #expect(Recognizer.match(scribble, in: library) == nil)
    #expect(Recognizer.match(circle, in: library) == nil)
    #expect(Recognizer.match(draw(corners["up"]!), in: []) == nil)
}

@Test func twinShapesAreNotAClearMatch() {
    let twin = Shape(name: "L2", samples: shape("L").samples)
    #expect(Recognizer.match(draw(corners["L"]!), in: [shape("L"), twin]) == nil)
}

@Test func teachingWarnsAboutANearIdenticalShape() {
    var teaching = Teaching()
    let nearL: [(Double, Double)] = [(0.31, 0.69), (0.3, 0.3), (0.63, 0.31)]
    var last = Teaching.Result.again(drawn: 0)
    for wobble in [0.0, 0.005, 0.01] { last = teaching.add(draw(nearL, wobble: wobble), existing: library) }
    guard case let .done(samples, similar) = last else { Issue.record("not done"); return }
    #expect(samples.count == 3 && similar == "L")
}

@Test func teachingRejectsAnOddDrawingAndAcceptsANewShape() {
    var teaching = Teaching()
    let hook: [(Double, Double)] = [(0.6, 0.6), (0.6, 0.2), (0.3, 0.2), (0.3, 0.4)]
    let first = teaching.add(draw(hook), existing: library)
    let odd = teaching.add(draw(corners["up"]!), existing: library)
    _ = teaching.add(draw(hook, wobble: 0.008), existing: library)
    let done = teaching.add(draw(hook, wobble: 0.01), existing: library)
    #expect(first == .again(drawn: 1))
    #expect(odd == .different(drawn: 1))
    guard case let .done(_, similar) = done else { Issue.record("not done"); return }
    #expect(similar == nil)
}

@Test func shapesSurviveSaving() throws {
    var settings = Settings()
    settings.global.shapes = [Shape(name: "L", action: Action(.spotlight), samples: shape("L").samples)]
    let loaded = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(settings))
    #expect(loaded.global.shapes[0].action == Action(.spotlight))
    #expect(Recognizer.match(draw(corners["L"]!), in: loaded.global.shapes)?.name == "L")
}

/// Lands, moves through `points`, lifts.
private func record(_ points: [(Double, Double)], active: Bool = true, extra: Bool = false) -> [Point]? {
    var recorder = StrokeRecorder()
    for (index, point) in points.enumerated() {
        var touches = [Touch(id: 1, x: point.0, y: point.1)]
        if extra, index == 1 { touches.append(Touch(id: 2, x: 0.5, y: 0.5)) }
        _ = recorder.feed(touches, active: active)
    }
    return recorder.feed([], active: active)
}

@Test func strokesComeOnlyFromOneFingerInTheMiddle() {
    let path = [(0.4, 0.3), (0.5, 0.4), (0.95, 0.5)]
    #expect(record(path)?.count == 3)
    #expect(record([(0.95, 0.3), (0.5, 0.4)]) == nil)   // starts on a slider
    #expect(record([(0.5, 0.96), (0.5, 0.4)]) == nil)    // starts on a button
    #expect(record([(0.5, 0.4), (0.52, 0.4)]) == nil)   // a tap
    #expect(record(path, extra: true) == nil)
    #expect(record(path, active: false) == nil)
}

@Test func tremblingInPlaceIsNotAShape() {
    let jitter = (0..<200).map { (0.5 + 0.004 * sin(Double($0)), 0.4 + 0.004 * cos(Double($0) * 1.3)) }
    #expect(record(jitter) == nil)
    let zigzag = (0..<40).map { (0.5 + ($0 % 2 == 0 ? 0 : 0.05), 0.4) }
    #expect(record(zigzag) == nil)   // long path, small box
}

@Test func jitterPointsAreDropped() {
    #expect(record([(0.4, 0.3), (0.401, 0.301), (0.402, 0.3), (0.6, 0.5)])?.count == 2)
}

@Test func strokesKeepThePadsProportions() {
    var recorder = StrokeRecorder()
    _ = recorder.feed([Touch(id: 1, x: 0.3, y: 0.2)], active: true, aspect: 1.6)
    _ = recorder.feed([Touch(id: 1, x: 0.5, y: 0.4)], active: true, aspect: 1.6)
    let stroke = recorder.feed([], active: true, aspect: 1.6)!
    #expect(abs((stroke[1].x - stroke[0].x) - 0.32) < 1e-9 && abs((stroke[1].y - stroke[0].y) - 0.2) < 1e-9)
}

@Test func twoMissesRestartFromTheLatestDrawing() {
    var teaching = Teaching()
    let first = teaching.add(draw(corners["up"]!), existing: [])
    let miss = teaching.add(draw(corners["L"]!), existing: [])
    let again = teaching.add(draw(corners["L"]!), existing: [])
    let next = teaching.add(draw(corners["L"]!, wobble: 0.005), existing: [])
    #expect(first == .again(drawn: 1) && miss == .different(drawn: 1))
    #expect(again == .restarted && next == .again(drawn: 2))
}

@Test func defaultNameFillsTheFirstGap() {
    let shapes = ["Shape 1", "Shape 3", "Lock"].map { Shape(name: $0, samples: []) }
    #expect(Shape.defaultName(for: shapes) == "Shape 2")
    #expect(Shape.defaultName(for: []) == "Shape 1")
}
