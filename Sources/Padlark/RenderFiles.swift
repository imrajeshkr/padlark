import AppKit
import PadCore
import SwiftUI

/// `--render-files file.png`: Shelf, Notes and Downloads in the open island, and
/// the download signs, with made-up files. Drawn from real views, off screen: the
/// image renderer leaves out scroll views and AppKit text.
@MainActor func renderFileTools(to url: URL) {
    _ = NSApplication.shared
    let geometry = IslandGeometry(screen: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                  topInset: 32, leftWidth: 664, rightWidth: 664)
    let now = Date(timeIntervalSince1970: 1_798_000_000)
    // Names only: nothing here exists, so nothing is read.
    let place = URL(fileURLWithPath: "/nonexistent")
    let names = ["Invoice 2026-12.pdf", "Holiday photo.heic", "notes.txt",
                 "A made-up report with a very long name that cannot fit, final version 3.docx",
                 "archive.zip", "song.mp3", "Budget.xlsx", "clip.mov", "Averyverylongnamewithoutanyspacesatall_0001.png"]
    let temporary = FileManager.default.temporaryDirectory
    func shelf(_ count: Int, missing: Bool = false, drag: ShelfFeature.Drag = .none, problem: String? = nil) -> IslandTool {
        let feature = ShelfFeature(directory: temporary)
        // Any existing folder will do for the reference; only the name is shown.
        feature.preview(names.prefix(count).enumerated().compactMap { index, name in
            guard var item = ShelfItem(temporary) else { return nil }
            item.name = name
            return (item, missing && index == 1 ? nil : place.appending(path: name))
        }, drag: drag, problem: problem)
        return feature.tool!
    }
    func notes(_ texts: [String], asking: Bool = false, problem: String? = nil) -> IslandTool {
        let feature = NotesFeature(directory: temporary)
        feature.preview(texts, asking: asking, problem: problem)
        return feature.tool!
    }
    func entry(_ name: String) -> DownloadEntry {
        DownloadEntry(url: place.appending(path: name), added: now, changed: now, size: 10)
    }
    func downloads(_ access: DownloadsFeature.Access, _ count: Int = 0, active: [String] = [],
                   fraction: Double? = nil) -> IslandTool {
        let feature = DownloadsFeature(folder: place)
        feature.preview(access, recent: names.prefix(count).map(entry), active: active.map(entry), fraction: fraction)
        return feature.tool!
    }
    let long = (1...12).map { "Line \($0) of a longer note, wrapping when it does not fit the width of the page." }
        .joined(separator: "\n")
    let tools: [(IslandTool, Bool)] = [
        (shelf(0), false), (shelf(0, drag: .welcome), false), (shelf(0, drag: .temporary), false), (shelf(2, missing: true), false), (shelf(9), false),
        (shelf(9, missing: true, drag: .welcome), true), (shelf(3, drag: .temporary), false),
        (shelf(9, problem: "Another copy of Padlark is open, so changes here are not saved."), false),
        (notes([]), false), (notes(["Shopping\nmilk\nbread"]), false),
        (notes(["Short", "Ideas for the garden, a long first line that must be cut", "Third", "Fourth", "Fifth", long]), false),
        (notes(["Other", "Shopping\nmilk\nbread"], asking: true), false),
        (notes(["Text"], problem: "The old file was not usable and was kept as notes.json.corrupt-1798000000."), true),
        (downloads(.waiting), false), (downloads(.denied), false), (downloads(.unreadable), false), (downloads(.granted), false),
        (downloads(.granted, 3), false), (downloads(.granted, 9, active: ["film.mov.crdownload"], fraction: 0.42), false),
        (downloads(.granted, 9, active: ["film.mov.download", "Unconfirmed 1234.crdownload"]), true),
    ]
    var models = tools.map { tool, wide -> IslandModel in
        let model = IslandModel()
        (model.geometry, model.open, model.tools, model.view) = (geometry, true, [tool], tool.id)
        if wide { model.latch.note(needed: true, open: true) }
        return model
    }
    let arrow = SignPart.symbol("arrow.down.circle")
    for sign in [Sign(rank: 3, leading: .ring("arrow.down", RunningTime(total: 100, elapsed: 42, at: 0, speed: 0)), trailing: .text("42%")), Sign(rank: 3, leading: arrow, trailing: .symbol("ellipsis")),
                 Sign(rank: 0, leading: .symbol("arrow.down.circle.fill"), trailing: .text("Saved"))] {
        let model = IslandModel()
        model.geometry = geometry
        model.board.stay("downloads", sign)
        models.append(model)
    }
    let tiles = VStack(spacing: 14) {
        FileTile(name: names[3], state: .ready(place.appending(path: names[3])), remove: {}, hovered: true)
        FileTile(name: names[1], state: .missing, remove: {}, hovered: true)
        FileTile(name: names[0], state: .pending)
    }
    .padding(8).background(Color.black).environment(\.colorScheme, .dark)
    let sheet = VStack(spacing: 14) {
        ForEach(Array(models.enumerated()), id: \.offset) { _, model in
            IslandView(model: model, now: now).frame(width: model.size.width, height: model.size.height)
        }
        tiles
    }
    .padding(20)
    .frame(width: 620)
    .background(Color(white: 0.55))
    let host = NSHostingView(rootView: sheet)
    host.frame = NSRect(origin: .zero, size: host.fittingSize)
    let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = host
    // Lets SwiftUI lay out lazy content. The window is never shown.
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.6))
    guard let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width * 2),
                                       pixelsHigh: Int(host.bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                       hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                                       bitsPerPixel: 0) else { return }
    image.size = host.bounds.size
    host.cacheDisplay(in: host.bounds, to: image)
    try? image.representation(using: .png, properties: [:])?.write(to: url)
}
