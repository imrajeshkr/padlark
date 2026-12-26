import AppKit
import PadCore
import SwiftUI

/// `--render-docs folder`: the pictures in docs/images, drawn off screen from the
/// real views. The song, files and terminal text are made up, and nothing is read
/// from this Mac.
@MainActor func renderDocs(to folder: URL) {
    _ = NSApplication.shared
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let geometry = IslandGeometry(screen: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                  topInset: 32, leftWidth: 664, rightWidth: 664)
    // Mid-morning wherever this runs.
    let now = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_798_000_000)) + 9.7 * 3600
    let temporary = FileManager.default.temporaryDirectory

    let art = NSImage(size: NSSize(width: 120, height: 120), flipped: false) { rect in
        NSGradient(starting: NSColor(white: 0.32, alpha: 1), ending: NSColor(white: 0.78, alpha: 1))?.draw(in: rect, angle: 90)
        for (white, points) in [(1.0, [(60, 92), (60, 44), (30, 44)]), (0.88, [(60, 92), (60, 44), (90, 44)]),
                                (0.97, [(16, 48), (104, 48), (86, 24), (34, 24)])] as [(CGFloat, [(CGFloat, CGFloat)])] {
            let shape = NSBezierPath()
            shape.move(to: NSPoint(x: points[0].0, y: points[0].1))
            for point in points.dropFirst() { shape.line(to: NSPoint(x: point.0, y: point.1)) }
            shape.close()
            NSColor(white: white, alpha: 1).setFill()
            shape.fill()
        }
        return true
    }
    let song = MediaSnapshot(item: NowPlaying(playing: true, durationMicros: 214e6, elapsedTimeMicros: 71e6,
                                              timestampEpochMicros: now.timeIntervalSince1970 * 1e6),
                             title: "Paper Boats", artist: "Nobody in Particular", art: art)

    let level = BatteryState(percent: 63, charging: false, pluggedIn: false)
    func others(_ shown: IslandTool? = nil) -> [IslandTool] {
        [("shelf", "tray"), ("notes", "note.text"), ("timer", "timer"), ("terminal", "terminal")].map { id, symbol in
            shown?.id == id ? shown! : IslandTool(id: id, title: id, symbol: symbol) { AnyView(EmptyView()) }
        } + [IslandTool(id: "battery", title: "Battery", symbol: "", view: { AnyView(EmptyView()) },
                        icon: { AnyView(BatteryIcon(look: level.look, label: level.spoken, height: $0)) })]
    }
    func island(_ tool: IslandTool? = nil, music: Bool = false, open: Bool = true, wide: Bool = false) -> some View {
        let model = IslandModel()
        (model.geometry, model.open, model.tools, model.view) = (geometry, open, others(tool), tool?.id ?? IslandModel.now)
        if music {
            model.media = song
            model.board.stay("music", Sign(rank: 4, leading: .artwork, trailing: .bars))
        }
        if wide { model.latch.note(needed: true, open: true) }
        return IslandView(model: model, now: now).frame(width: model.size.width, height: model.size.height)
    }
    func pad(owned: PadCore.Edge? = nil, message: String = "", path: [(Double, Double)]) -> NSImage {
        let size = NSSize(width: 624 + 2 * PadView.margin, height: 384 + 2 * PadView.margin)
        let view = PadView(frame: NSRect(origin: .zero, size: size))
        view.buttons = [Action(.previous), Action(.playPause), Action(.next)]
        view.widths = ButtonRow.widths(count: 3, custom: [])
        view.levels = [.left: 0.7, .right: 0.6]
        (view.active, view.owned, view.message, view.trackPosition) = (true, owned, message, 0.42)
        for point in path { view.touches = [Touch(id: 0, x: point.0, y: point.1)] }
        let image = NSImage(size: size)
        if let shot = picture(of: view, scale: 2) { image.addRepresentation(shot) }
        return image
    }
    let volume = pad(owned: .right, message: "Volume 60%", path: [(0.96, 0.6)])
    let circle = (0...60).map { step -> (Double, Double) in
        let angle = Double(step) / 60 * 2 * .pi
        return (0.5 + 0.13 * cos(angle), 0.55 + 0.21 * sin(angle))
    }

    let timer = TimerFeature(defaults: nil)
    timer.today = { now.timeIntervalSince1970 }
    timer.preview(TimerSetting(25), typing: false, timer: nil)

    let shelf = ShelfFeature(directory: temporary)
    // Any existing folder will do for the reference; only the name is shown.
    shelf.preview(["Invoice 2026-12.pdf", "Holiday photo.heic", "notes.txt"].compactMap { name in
        guard var item = ShelfItem(temporary) else { return nil }
        item.name = name
        return (item, URL(fileURLWithPath: "/nonexistent").appending(path: name))
    }, drag: .none, problem: nil)

    let terminal = TerminalFeature(), esc = "\u{1B}["
    var screen = TerminalScreen(columns: 81, rows: 8)
    screen.feed(Array(("me@mac ~ % ls\r\n\(esc)1mDocuments\(esc)0m   \(esc)1mMusic\(esc)0m   notes.txt   run.sh\r\n"
        + "me@mac ~ % ./run.sh\r\nBuilding\u{2026}\r\nAll done.\r\nme@mac ~ % ").utf8))
    terminal.preview(.running, screen, paste: nil, focused: true)

    func save(_ name: String, _ width: CGFloat, _ height: CGFloat, scale: CGFloat = 2, _ content: some View) {
        let wall = LinearGradient(colors: [Color(white: 0.72), Color(white: 0.5)], startPoint: .top, endPoint: .bottom)
        let host = NSHostingView(rootView: ZStack(alignment: .top) { wall; content }.frame(width: width, height: height).clipped())
        host.frame = NSRect(x: 0, y: 0, width: width, height: height)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        // Lets SwiftUI lay out lazy content. The window is never shown.
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.6))
        try? picture(of: host, scale: scale)?.representation(using: .png, properties: [:])?.write(to: folder.appending(path: name))
    }
    save("pad.png", 704, 464, Image(nsImage: volume).padding(.top, 20))
    save("shape.png", 704, 464, Image(nsImage: pad(path: circle)).padding(.top, 20))
    save("notch.png", 420, 72, scale: 3, island(music: true, open: false))
    save("player.png", 560, 230, island(music: true))
    save("timer.png", 560, 230, island(timer.tool!))
    save("shelf.png", 560, 230, island(shelf.tool!))
    save("terminal.png", 700, 230, island(terminal.tool!, wide: true))
    save("social.png", 1280, 640, scale: 1, ZStack {
        LinearGradient(colors: [Color(white: 0.2), Color(white: 0.09)], startPoint: .top, endPoint: .bottom)
        VStack(alignment: .leading, spacing: 10) {
            Text("Padlark").font(.system(size: 76, weight: .bold))
            Text("Control your Mac from the trackpad and the notch").font(.system(size: 31, weight: .medium)).foregroundStyle(Color(white: 0.78))
        }
        .foregroundStyle(.white).frame(width: 1160, alignment: .leading).position(x: 640, y: 120)
        Image(nsImage: volume).position(x: 372, y: 415)
        island(music: true).scaleEffect(1.2).position(x: 968, y: 415)
    })
}

@MainActor private func picture(of view: NSView, scale: CGFloat) -> NSBitmapImageRep? {
    guard let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * scale),
                                       pixelsHigh: Int(view.bounds.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
                                       hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                                       bitsPerPixel: 0) else { return nil }
    image.size = view.bounds.size
    view.cacheDisplay(in: view.bounds, to: image)
    return image
}
