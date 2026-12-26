import AppKit
import PadCore

/// The track slider under the finger: one target position, moved on every frame
/// and drawn by the pad and the island, and one seek when the finger lifts.
/// Main thread only.
final class Scrubbing {
    private let island: Island
    /// Shows the fraction into the track (nil: no line) and the text.
    var show: (_ fraction: Double?, _ text: String, _ stamp: Double) -> Void = { _, _, _ in }
    var haptics = true
    /// Asks what is playing, when the island is not watching.
    var fetch: () -> NowPlaying? = { MediaAdapter.bundled?.nowPlaying() }
    /// A held position ran out or was dropped: draw the line again.
    var changed: () -> Void = {}

    private struct Session {
        var edge: PadCore.Edge
        var item: String
        var x: Double
        var landedAt: Double
        var scrub: Scrub?
        /// What to move in when the island is not watching.
        var fetched: NowPlaying?
        /// The item cannot seek, or nothing is playing.
        var refused = false
        var sought = 0.0
    }
    private var gesture = SlideGesture()
    private var session: Session?
    private var generation = 0
    private var hold: (hold: SeekHold, duration: Double)?
    private var lags: [Double] = []
    private let worker = DispatchQueue(label: "local.padlark.scrub", qos: .userInitiated)

    init(island: Island) { self.island = island }

    /// The position to show on the pad when no finger is moving it.
    var fraction: Double? {
        if let scrub = session?.scrub, scrub.moved { return scrub.target / scrub.duration }
        if session?.refused == true { return nil }
        if let hold, let shown = hold.hold.shows(item: key(nil), reported: island.position, at: date) {
            return shown / hold.duration
        }
        return island.trackFraction
    }

    private var date: Double { Date().timeIntervalSince1970 }

    /// Tells items apart: by the island's titles, else by length.
    private func key(_ fetched: NowPlaying?) -> String {
        island.item != nil ? island.itemKey : "\(fetched?.duration ?? hold?.duration ?? 0)"
    }

    /// Where playback is: a position just sought wins over the player's old one.
    private func live(_ item: NowPlaying) -> Double? {
        let reported = item.position(at: date)
        return hold?.hold.shows(item: key(item), reported: reported, at: date) ?? reported
    }

    /// One trackpad frame. `owned` is the track slider the finger belongs to,
    /// nil if it has none or the pad is off.
    func frame(_ fingers: [(key: FingerKey, touch: Touch)], owned: PadCore.Edge?, stamp: Double) {
        for step in gesture.frame(fingers.map(\.key), owned: owned) {
            switch step {
            case .begin: begin(owned!, touch: fingers[0].touch)
            case .move: move(fingers[0].touch, stamp: stamp)
            case .commit: commit()
            case .cancel: cancel()
            }
        }
    }

    /// The pad went off. Seeks only if the user let go of the activation key.
    func stop(seek: Bool) { end(gesture.stop(seek: seek)) }
    func reset() { end(gesture.reset()) }

    private func end(_ steps: [SlideGesture.Step]) {
        for step in steps { step == .commit ? commit() : cancel() }
    }

    private func begin(_ edge: PadCore.Edge, touch: Touch) {
        generation += 1
        lags = []
        let x = edge == .bottom ? touch.x : touch.y
        session = Session(edge: edge, item: island.itemKey, x: x, landedAt: x)
        if let item = island.item { return start(item) }
        // The island is not watching: ask once, then move without asking again.
        let asked = generation
        worker.async { [weak self, fetch] in
            let item = fetch()
            DispatchQueue.main.async {
                guard let self, self.generation == asked, self.session != nil, let item else { return }
                self.session?.fetched = item
                self.start(item)
            }
        }
    }

    private func start(_ item: NowPlaying) {
        guard var current = session else { return }
        if item.canSeek, let duration = item.duration, item.position(at: date) != nil {
            current.scrub = Scrub(duration: duration, x: current.x, at: ProcessInfo.processInfo.systemUptime)
        } else {
            current.refused = true
            show(nil, "This one can't seek", 0)
        }
        session = current
    }

    private func move(_ touch: Touch, stamp: Double) {
        guard var current = session else { return }
        current.x = current.edge == .bottom ? touch.x : touch.y
        defer { session = current }
        guard var scrub = current.scrub, let item = island.item ?? current.fetched,
              let position = live(item) else { return }
        let ticked = scrub.move(to: current.x, at: stamp, live: position)
        current.scrub = scrub
        // Nothing is shown until the finger leaves the dead zone.
        guard scrub.moved else { return }
        if ticked, haptics { _ = MultitouchHaptics().tick() }
        if Scrub.seekWhileSliding, scrub.worthSeeking, stamp - current.sought > 0.4 {
            current.sought = stamp
            TrackSeeker.shared.seek(to: scrub.target, duration: scrub.duration)
        }
        island.showScrub(scrub.target)
        show(scrub.target / scrub.duration, "\(clockText(scrub.target)) / \(clockText(scrub.duration))", stamp)
    }

    /// The finger lifted or the key was let go: go there.
    private func commit() {
        guard let current = session else { return }
        session = nil
        generation += 1
        if let scrub = current.scrub {
            guard scrub.worthSeeking else { return island.showScrub(nil) }
            TrackSeeker.shared.seek(to: scrub.target, duration: scrub.duration)
            let speed = (island.item ?? current.fetched)?.playing == true ? 1.0 : 0
            hold = (SeekHold(item: key(current.fetched), target: scrub.target, duration: scrub.duration,
                             speed: speed, at: date), scrub.duration)
            island.hold(scrub.target, duration: scrub.duration)
            DispatchQueue.main.asyncAfter(deadline: .now() + SeekHold.limit) { [weak self] in self?.changed() }
            if !lags.isEmpty {
                note(String(format: "scrub lag to draw: avg %.1f ms, max %.1f ms, %d frames",
                            lags.reduce(0, +) / Double(lags.count) * 1000, lags.max()! * 1000, lags.count))
            }
        } else if !current.refused {
            // No position to be had here: move by steps, as Music and Spotify can.
            let steps = Int((current.x - current.landedAt) / SliderEngine.stepTravel)
            if steps != 0 { TrackSeeker.shared.step(steps) }
        }
    }

    private func cancel() {
        guard session != nil else { return }
        session = nil
        generation += 1
        island.showScrub(nil)
        changed()
    }

    /// The player moved on to something else: drop the slide and the held position.
    func itemChanged() {
        if let session, session.item != island.itemKey { end(gesture.stop(seek: false)) }
        if let hold, hold.hold.shows(item: key(nil), reported: nil, at: date) == nil { self.hold = nil }
    }

    /// Something else skipped or sought.
    func dropHold() {
        guard hold != nil else { return }
        hold = nil
        changed()
    }

    func drawn(after lag: Double) {
        if session?.scrub != nil, lags.count < 2000 { lags.append(lag) }
    }
}
