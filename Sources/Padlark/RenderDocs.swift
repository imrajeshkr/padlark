import AppKit
import PadCore
import SwiftUI

/// `--render-docs folder`: the pictures in docs/images, drawn off screen from the
/// real views on a made-up screen. The song, files and terminal text are made up
/// too, and nothing is read from this Mac. With `pages`, the set in docs/linkedin.
@MainActor func renderDocs(to folder: URL, pages: Bool = false) {
    _ = NSApplication.shared
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let free = (Scene.screen.width - Scene.notch.width) / 2
    let geometry = IslandGeometry(screen: CGRect(origin: .zero, size: Scene.screen), topInset: Scene.notch.height, leftWidth: free, rightWidth: free)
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
    // The pages show the views larger.
    let density: CGFloat = pages ? 5 : 3
    func others(_ shown: IslandTool? = nil) -> [IslandTool] {
        [("shelf", "tray"), ("notes", "note.text"), ("timer", "timer"), ("terminal", "terminal")].map { id, symbol in
            shown?.id == id ? shown! : IslandTool(id: id, title: id, symbol: symbol) { AnyView(EmptyView()) }
        } + [shown].compactMap { $0 }.filter { !["shelf", "notes", "timer", "terminal"].contains($0.id) }
          + [IslandTool(id: "battery", title: "Battery", symbol: "", view: { AnyView(EmptyView()) },
                        icon: { AnyView(BatteryIcon(look: level.look, label: level.spoken, height: $0)) })]
    }
    func island(_ tool: IslandTool? = nil, open: Bool = true, wide: Bool = false, sign: Sign? = nil) -> NSImage {
        let model = IslandModel()
        (model.geometry, model.open, model.tools, model.view) = (geometry, open, others(tool), tool?.id ?? IslandModel.now)
        if let sign {
            model.board.stay("sign", sign)
        } else if tool == nil {
            model.media = song
            model.board.stay("music", Sign(rank: 4, leading: .artwork, trailing: .bars))
        }
        if wide { model.latch.note(needed: true, open: true) }
        // Room for the shadow, which the top edge of the screen cuts off.
        let view = IslandView(model: model, now: now).frame(width: model.size.width, height: model.size.height)
            .padding(.horizontal, 30).padding(.bottom, 40)
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(x: 0, y: 0, width: model.size.width + 60, height: model.size.height + 40)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        // Lets SwiftUI lay out lazy content. The window is never shown.
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.6))
        return picture(of: host, density)
    }
    let life = lifeSize(padMM: Scene.padMM, screenMM: Scene.screenMM, screenPoints: Scene.screen) ?? .zero
    func pad(owned: PadCore.Edge? = nil, message: String = "", path: [CGPoint]) -> NSImage {
        let view = PadView(frame: NSRect(x: 0, y: 0, width: life.width + 2 * PadView.margin, height: life.height + 2 * PadView.margin))
        view.buttons = [Action(.previous), Action(.playPause), Action(.next)]
        view.widths = ButtonRow.widths(count: 3, custom: [])
        view.levels = [.left: 0.7, .right: 0.6]
        (view.active, view.owned, view.message, view.trackPosition) = (true, owned, message, 0.33)
        for point in path { view.touches = [Touch(id: 0, x: point.x, y: point.y)] }
        return picture(of: view, density)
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

    let scene = Scene(ScenePieces(closed: island(open: false), player: island(), timer: island(timer.tool!), shelf: island(shelf.tool!),
                                  terminal: island(terminal.tool!, wide: true),
                                  slide: pad(owned: .right, message: "Volume 60%", path: Scene.slide), shape: pad(path: Scene.circle)))
    guard pages else { return scene.write(to: folder) }

    let running = TimerFeature(defaults: nil)
    running.today = { now.timeIntervalSince1970 }
    running.preview(TimerSetting(25), typing: false, timer: Countdown(seconds: 1500, at: TimerFeature.clock - 387.5))
    let empty = ShelfFeature(directory: temporary)
    empty.preview([], drag: .welcome)
    // Names only: nothing here exists, so nothing is read.
    let place = URL(fileURLWithPath: "/nonexistent")
    func entry(_ name: String) -> DownloadEntry { DownloadEntry(url: place.appending(path: name), added: now, changed: now, size: 10) }
    let downloads = DownloadsFeature(folder: place)
    downloads.preview(.granted, recent: ["Tickets.pdf", "Garden photo.heic"].map(entry), active: [entry("Film.mov.download")], fraction: 0.42)
    let notes = NotesFeature(directory: temporary)
    notes.preview(["Books to read", "Garden ideas", "Shopping\nmilk\nbread\napples"], asking: false, problem: nil)
    let meetings = MeetingsFeature(), link = URL(string: "https://meet.google.com/abc-defg-hij")
    meetings.preview(.granted, [("Garden plans", 18.0, link), ("Reading group", 138, link), ("Lunch", 198, nil)].map { title, minutes, link in
        Meeting(id: title, title: title, start: now + minutes * 60, end: now + minutes * 60 + 1800, allDay: false, link: link)
    })
    let devices = DevicesFeature()
    devices.preview(.granted, [
        BluetoothDevice(address: "00-00-00-00-00-01", name: "Headphones", kind: .audio, battery: ["L 80%", "R 85%", "Case 60%"]),
        BluetoothDevice(address: "00-00-00-00-00-02", name: "Keyboard", kind: .keyboard, battery: ["71%"]),
        BluetoothDevice(address: "00-00-00-00-00-03", name: "Mouse", kind: .mouse, battery: ["45%"]),
    ])
    let colors = ColorFeature(directory: temporary)
    colors.preview([(0xE4, 0x6A, 0x3C), (0x2B, 0x6C, 0xB0), (0xF4, 0xD0, 0x3F), (0x3C, 0xA0, 0x6B), (0x8E, 0x44, 0xAD), (0x7F, 0x8C, 0x8D)]
        .map { PickedColor(red: $0.0, green: $0.1, blue: $0.2) }, copied: nil, problem: nil)
    let stats = StatsFeature()
    stats.preview(.init(cpu: 0.12, down: 1_240_000, up: 38_000, memoryUsed: 11.2e9, memoryTotal: 17_179_869_184, diskFree: 212e9, diskTotal: 494e9))
    func closed(_ sign: Sign) -> NSImage { island(open: false, sign: sign) }
    let green = BatteryState(percent: 71, charging: true, pluggedIn: true)
    scene.writePages(PagePieces(
        running: island(running.tool!), drop: island(empty.tool!),
        download: closed(Sign(rank: 3, leading: .ring("arrow.down", RunningTime(total: 100, elapsed: 42, at: 0, speed: 0)), trailing: .text("42%"))),
        downloads: island(downloads.tool!), notes: island(notes.tool!),
        meetings: island(IslandTool(id: "meetings", title: "Up Next", symbol: "calendar") { AnyView(MeetingsView(feature: meetings, now: now)) }),
        devices: island(devices.tool!), colors: island(colors.tool!),
        stats: island(IslandTool(id: "stats", title: "Stats", symbol: "gauge.medium") { AnyView(StatsView(feature: stats, live: false)) }),
        signs: [("Charging", closed(Sign(rank: 0, leading: .battery(green.look, green.spoken), trailing: .text("71%")))),
                ("Offline", closed(NetworkFeature.sign(online: false))),
                ("Headphones", closed(BluetoothAudioFeature.sign("Headphones"))),
                ("Microphone", closed(MicCameraFeature.look(mic: true, camera: false)!.sign)),
                ("Volume", closed(Sign(rank: 0, leading: .symbol("speaker.wave.2.fill"), trailing: .level(0.6))))]), to: folder)
}

/// `density` times as sharp as its size in points.
@MainActor private func picture(of view: NSView, _ density: CGFloat) -> NSImage {
    let image = NSImage(size: view.bounds.size)
    guard let shot = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * density), pixelsHigh: Int(view.bounds.height * density),
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return image }
    shot.size = view.bounds.size
    view.cacheDisplay(in: view.bounds, to: shot)
    image.addRepresentation(shot)
    return image
}
