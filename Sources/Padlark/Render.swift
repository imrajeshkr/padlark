import AppKit
import PadCore
import SwiftUI

/// `--render-pad file.png`: the pad in many states, on a light desktop on the
/// left and a dark one on the right.
func renderPad(to url: URL) {
    _ = NSApplication.shared
    let body = NSSize(width: 624, height: 384)   // about life-size
    let size = NSSize(width: body.width + 2 * PadView.margin, height: body.height + 2 * PadView.margin)
    struct State {
        var active = true
        var owned: PadCore.Edge?
        var path: [(Double, Double)] = []
        var message = ""
        var pressed: Int?
        var atBottom = true
        var buttons = [Action(.previous), Action(.playPause), Action(.next)]
        var widths: [Double] = []
        var sliders = Sliders()
        var rowHeight = SliderEngine.rowHeight
        var position: Double? = 0.42
    }
    func sliders(_ left: SliderFunction, _ right: SliderFunction, _ bottom: SliderFunction) -> Sliders {
        var result = Sliders()
        (result.left, result.right, result.bottom) = (EdgeSlider(left), EdgeSlider(right), EdgeSlider(bottom))
        return result
    }
    let spiral = (0...60).map { step -> (Double, Double) in
        let angle = Double(step) / 60 * 2 * .pi
        return (0.5 + 0.16 * cos(angle), 0.55 + 0.22 * sin(angle))
    }
    let many = [Action(.copy), Action(.cut), Action(.paste), Action(.selectAll), Action(.save), Action(.find),
                Action(.undo), Action(.redo)]
    let states = [
        State(),
        State(owned: .right, path: [(0.96, 0.6)], message: "Volume 60%"),
        State(path: [(0.5, 0.06)], pressed: 1),
        State(owned: .bottom, path: [(0.62, 0.06)], message: "+5 s"),
        State(path: spiral),
        State(buttons: many, sliders: sliders(.scroll, .tabs, .off)),
        State(path: [(0.3, 0.94)], atBottom: false, sliders: sliders(.keyboardBrightness, .volume, .trackPosition)),
        State(buttons: [Action(.openApp, value: "/Applications/A Very Long Application Name.app"), Action(.mute),
                        Action(.lockScreen)], widths: [0.6, 0.3, 0.1], sliders: sliders(.off, .volume, .undoRedo)),
        State(buttons: many, sliders: sliders(.off, .off, .off), rowHeight: 0.04),
        State(active: false, rowHeight: 0.25, position: nil),
    ]
    let gap: CGFloat = 4
    let sheet = NSSize(width: 2 * (size.width + gap), height: CGFloat(states.count) * (size.height + gap))
    guard let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(sheet.width), pixelsHigh: Int(sheet.height),
                                       bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                       colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
          let context = NSGraphicsContext(bitmapImageRep: image) else { return }
    NSGraphicsContext.current = context
    NSGradient(starting: NSColor(white: 0.97, alpha: 1), ending: NSColor(white: 0.74, alpha: 1))?
        .draw(in: NSRect(x: 0, y: 0, width: sheet.width / 2, height: sheet.height), angle: 70)
    NSGradient(starting: NSColor(white: 0.04, alpha: 1), ending: NSColor(white: 0.22, alpha: 1))?
        .draw(in: NSRect(x: sheet.width / 2, y: 0, width: sheet.width / 2, height: sheet.height), angle: 70)
    for (row, state) in states.enumerated() {
        let view = PadView(frame: NSRect(origin: .zero, size: size))
        view.buttons = state.buttons
        view.widths = ButtonRow.widths(count: state.buttons.count, custom: state.widths)
        (view.sliders, view.buttonsAtBottom, view.rowHeight) = (state.sliders, state.atBottom, state.rowHeight)
        view.levels = state.sliders.left.function == .scroll ? [:] : [.left: 0.7, .right: 0.6]
        view.keyNames = "left Command"
        (view.active, view.owned, view.message, view.trackPosition) = (state.active, state.owned, state.message, state.position)
        for point in state.path { view.touches = [Touch(id: 0, x: point.0, y: point.1)] }
        if let pressed = state.pressed { view.flash(button: pressed) }
        guard let shot = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
        view.cacheDisplay(in: view.bounds, to: shot)
        for column in 0..<2 {
            shot.draw(in: NSRect(origin: NSPoint(x: CGFloat(column) * (size.width + gap),
                                                 y: sheet.height - CGFloat(row + 1) * (size.height + gap)), size: size),
                      from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }
    context.flushGraphics()
    try? image.representation(using: .png, properties: [:])?.write(to: url)
}

/// `--check-scrub file.png`: a made-up slide through `Scrubbing` into a pad in a
/// nearly invisible window, to see that the line is drawn and timed. Never seeks.
func checkScrub(to url: URL) {
    _ = NSApplication.shared
    let size = NSSize(width: 664, height: 424)
    let window = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: false)
    window.alphaValue = 0.01
    window.ignoresMouseEvents = true
    let view = PadView(frame: NSRect(origin: .zero, size: size))
    view.wantsLayer = true
    view.buttons = [Action(.previous), Action(.playPause), Action(.next)]
    view.widths = ButtonRow.widths(count: 3, custom: [])
    view.sliders.bottom = EdgeSlider(.trackPosition)
    view.active = true
    window.contentView = view
    window.orderFrontRegardless()

    let scrubbing = Scrubbing(island: Island())
    let item = NowPlaying(playing: false, durationMicros: 214e6, elapsedTimeMicros: 71e6)
    scrubbing.fetch = { item }
    scrubbing.haptics = false
    var lags: [Double] = [], shown: [Double] = []
    view.drawn = { lags.append($0) }
    scrubbing.show = { fraction, text, stamp in
        if let fraction { shown.append(fraction) }
        view.showTrack(fraction, text: text, stamp: stamp)
    }
    let key = FingerKey(device: 0, id: 1)
    for frame in 0..<80 {
        let touch = Touch(id: 1, x: 0.3 + Double(frame) * 0.005, y: 0.06)
        view.touches = [touch]
        scrubbing.frame([(key, touch)], owned: .bottom, stamp: ProcessInfo.processInfo.systemUptime)
        RunLoop.main.run(until: Date().addingTimeInterval(0.008))
    }
    if let shot = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
        view.cacheDisplay(in: view.bounds, to: shot)
        try? shot.representation(using: .png, properties: [:])?.write(to: url)
    }
    // A cancel, so nothing is sought.
    scrubbing.reset()
    window.orderOut(nil)
    let average = lags.isEmpty ? 0 : lags.reduce(0, +) / Double(lags.count) * 1000
    print(String(format: "line positions=%d (%.3f to %.3f) timed draws=%d avg=%.1f ms max=%.1f ms",
                 shown.count, shown.first ?? 0, shown.last ?? 0, lags.count, average, (lags.max() ?? 0) * 1000))
}

/// `--check-ticks`: the closed island in a nearly invisible window, playing,
/// paused and resumed, counting how often the ticking parts are drawn.
@MainActor func checkTicks() {
    _ = NSApplication.shared
    let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let model = IslandModel()
    model.geometry = IslandGeometry(screen: screen, topInset: 32, leftWidth: 664, rightWidth: 664)
    let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 640, height: 240), styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: false)
    window.alphaValue = 0.01
    window.ignoresMouseEvents = true
    window.contentView = NSHostingView(rootView: IslandView(model: model))
    window.orderFrontRegardless()
    var draws: [Double] = []
    IslandView.ticked = { draws.append(Date().timeIntervalSince1970) }

    func run(_ label: String) {
        RunLoop.main.run(until: Date().addingTimeInterval(1))   // the change itself
        draws = []
        RunLoop.main.run(until: Date().addingTimeInterval(4))
        // Draws within 50 ms of each other are one wake.
        var wakes = 0, last = 0.0
        for time in draws where time - last > 0.05 { (wakes, last) = (wakes + 1, time) }
        print("\(label): draws=\(draws.count) wakes=\(wakes) in 4 s")
    }
    func music(playing: Bool) {
        let micros = Date().timeIntervalSince1970 * 1e6
        model.media = MediaSnapshot(item: NowPlaying(playing: playing, durationMicros: 214e6, elapsedTimeMicros: 71e6,
                                                     timestampEpochMicros: micros), title: "t", artist: "a")
    }
    let sign = Sign(rank: 4, leading: .artwork, trailing: .bars)
    func timer(paused: Bool) {
        let time = RunningTime(total: 300, elapsed: 20.4, at: Date().timeIntervalSince1970, speed: paused ? 0 : 1)
        model.board.stay("timer", Sign(rank: 1, leading: .ring("timer", time), trailing: .left(time), compact: .ringLeft(time)))
    }
    model.board.stay("music", sign)
    for (label, playing) in [("music playing", true), ("music paused", false), ("music resumed", true)] {
        music(playing: playing)
        run(label)
    }
    model.board.stay("music", nil)
    model.media = MediaSnapshot()
    for (label, paused) in [("timer running", false), ("timer paused", true), ("timer resumed", false)] {
        timer(paused: paused)
        run(label)
    }
    model.board.stay("music", sign)
    music(playing: true)
    run("music and timer")
    window.orderOut(nil)
}

/// `--render-battery file.png`: the four battery states, at strip size and large.
@MainActor func renderBattery(to url: URL) {
    _ = NSApplication.shared
    let states = [("Charging", BatteryState(percent: 40, charging: true, pluggedIn: true)),
                  ("Full, plugged in", BatteryState(percent: 100, charging: false, pluggedIn: true)),
                  ("Held, not charging", BatteryState(percent: 80, charging: false, pluggedIn: true)),
                  ("On battery", BatteryState(percent: 63, charging: false, pluggedIn: false)),
                  ("On battery, low", BatteryState(percent: 12, charging: false, pluggedIn: false))]
    let sheet = VStack(alignment: .leading, spacing: 14) {
        ForEach(states, id: \.0) { name, state in
            HStack(spacing: 24) {
                Text(name).font(.system(size: 12)).foregroundStyle(.white).frame(width: 130, alignment: .leading)
                ForEach([9, 11, 22, 44], id: \.self) { height in
                    BatteryIcon(look: state.look, label: state.spoken, height: CGFloat(height))
                }
            }
        }
    }
    .padding(20)
    .background(Color.black)
    .environment(\.colorScheme, .dark)
    let renderer = ImageRenderer(content: sheet)
    renderer.scale = 3
    guard let image = renderer.cgImage else { return }
    try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
}

/// `--render-island file.png`: every island state on a grey desktop, with made-up
/// media, on a 1512 pt screen with and without a notch.
@MainActor func renderIsland(to url: URL) {
    _ = NSApplication.shared
    let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let notched = IslandGeometry(screen: screen, topInset: 32, leftWidth: 664, rightWidth: 664)
    let plain = IslandGeometry(screen: screen, notch: nil)
    let now = Date(timeIntervalSince1970: 1_798_000_000)
    let art = NSImage(size: NSSize(width: 100, height: 100), flipped: false) { rect in
        NSGradient(starting: NSColor(white: 0.8, alpha: 1), ending: NSColor(white: 0.25, alpha: 1))?.draw(in: rect, angle: 45)
        return true
    }
    func media(playing: Bool = true, title: String = "Paper Boats", artist: String = "Nobody in Particular",
               length: Double? = 214, at elapsed: Double = 71, art: NSImage? = art) -> MediaSnapshot {
        MediaSnapshot(item: NowPlaying(playing: playing, durationMicros: length.map { $0 * 1e6 },
                                       elapsedTimeMicros: elapsed * 1e6, timestampEpochMicros: now.timeIntervalSince1970 * 1e6),
                      title: title, artist: artist, art: art)
    }
    let long = "A made-up song with quite a long title that has to be cut somewhere"
    let end = now.timeIntervalSince1970 + 272
    func musicSign() -> Sign { Sign(rank: 4, leading: .artwork, trailing: .bars) }
    func timerSign(_ total: Double = 600, left: Double = 272, paused: Bool = false) -> Sign {
        let time = RunningTime(total: total, elapsed: total - left, at: now.timeIntervalSince1970, speed: paused ? 0 : 1)
        return Sign(rank: 1, leading: .ring(paused ? "pause.fill" : "timer", time), trailing: .left(time), compact: .ringLeft(time))
    }
    let rows = [
        ("timer", NowRow(rank: 1, symbol: "timer", title: "Timer", detail: .countdown(until: end), action: "pause.fill")),
        ("keepAwake", NowRow(rank: 2, symbol: "cup.and.saucer.fill", title: "Awake", detail: .text("On"), action: "xmark")),
        ("battery", NowRow(rank: 3, symbol: "", title: "Charging", detail: .text("71%"),
                           battery: BatteryLook(percent: 71, bolt: true, green: true))),
    ]
    // The real tool views; the timer's are in `renderTimer`. The battery's is read from this Mac.
    let timer = TimerFeature(defaults: nil), awake = KeepAwakeFeature(), battery = BatteryFeature()
    let holder = IslandModel()
    battery.start(holder)
    defer { withExtendedLifetime(holder) {} }
    let tools = [timer.tool!, awake.tool!, battery.tool!]
    struct State {
        var geometry: IslandGeometry
        var open = false
        var media = MediaSnapshot()
        var signs: [Sign] = []
        var flash: Sign?
        var rows: [(String, NowRow)] = []
        var tools: [IslandTool] = []
        var view = IslandModel.now
    }
    let states: [State] = [
        State(geometry: notched),
        State(geometry: notched, media: media(), signs: [musicSign()]),
        State(geometry: notched, media: media(length: 4980, at: 4000, art: nil), signs: [musicSign()]),
        State(geometry: notched, media: media(length: nil), signs: [musicSign()]),
        State(geometry: notched, signs: [timerSign()]),
        State(geometry: notched, signs: [timerSign(left: 552, paused: true)]),
        State(geometry: notched, media: media(), signs: [musicSign(), timerSign()]),
        State(geometry: notched, media: media(length: nil), signs: [musicSign(), timerSign(5400, left: 4000)]),
        State(geometry: notched, media: media(), signs: [musicSign()],
              flash: Sign(rank: 0, leading: .symbol("speaker.wave.2.fill"), trailing: .level(0.6))),
        State(geometry: notched, flash: Sign(rank: 0, leading: .symbol("capslock.fill"), trailing: .text("On"))),
        State(geometry: notched, open: true, media: media(), tools: tools),
        State(geometry: notched, open: true, media: media(title: long, artist: long), tools: tools),
        State(geometry: notched, open: true, media: media(title: long), rows: rows, tools: tools),
        State(geometry: notched, open: true, media: media(playing: false), rows: [rows[0]], tools: tools),
        State(geometry: notched, open: true, media: media(playing: false, title: "", artist: "", length: 4980, at: 4000, art: nil)),
        State(geometry: notched, open: true, media: media(title: "Live radio", length: nil), tools: tools),
        State(geometry: notched, open: true, rows: rows, tools: tools),
        State(geometry: notched, open: true, tools: tools),
        State(geometry: notched, open: true, tools: tools + [timer.tool!].map { IslandTool(id: "x", title: "Notes", symbol: "note.text", view: $0.view) }, view: IslandModel.more),
        State(geometry: notched, open: true, tools: tools, view: "keepAwake"),
        State(geometry: notched, open: true, tools: tools, view: "battery"),
        State(geometry: notched, flash: Sign(rank: 0, leading: .battery(BatteryLook(percent: 71, bolt: true, green: true), ""), trailing: .text("71%"))),
        State(geometry: notched, flash: Sign(rank: 0, leading: .symbol("bell.fill"), trailing: .text("Time's up"))),
        State(geometry: plain),
        State(geometry: plain, signs: [timerSign()]),
        State(geometry: plain, media: media(), signs: [musicSign()]),
        State(geometry: plain, open: true, media: media()),
    ]
    let sheet = VStack(spacing: 14) {
        ForEach(Array(states.enumerated()), id: \.offset) { _, state in
            let model = IslandModel()
            let _ = {
                (model.geometry, model.open, model.media) = (state.geometry, state.open, state.media)
                (model.tools, model.view) = (state.tools, state.view)
                for (index, sign) in state.signs.enumerated() { model.board.stay("\(index)", sign) }
                if let flash = state.flash { model.board.flash("flash", flash, at: 0) }
                for (id, row) in state.rows { model.board.row(id, row) }
            }()
            IslandView(model: model, now: now).frame(width: 640, height: model.size.height)
                .overlay(alignment: .top) {
                    if let notch = state.geometry.notch {
                        Rectangle().stroke(Color.white.opacity(0.35), lineWidth: 0.5).frame(width: notch.width, height: notch.height)
                    }
                }
        }
    }
    .padding(20)
    .frame(width: 680)
    .background(Color(white: 0.55))
    let renderer = ImageRenderer(content: sheet)
    renderer.scale = 2
    guard let image = renderer.cgImage else { return }
    try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
}
