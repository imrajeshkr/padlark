import AppKit
import PadCore
import SwiftUI

/// `--render-aware file.png`: the awareness signs, meetings, devices and stats, all
/// made up, and the island's settings. Off screen, from real views.
@MainActor func renderAwareness(to url: URL) {
    _ = NSApplication.shared
    let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let notched = IslandGeometry(screen: screen, topInset: 32, leftWidth: 664, rightWidth: 664)
    let plain = IslandGeometry(screen: screen, notch: nil)
    // Mid-morning wherever this runs.
    let now = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_798_000_000)) + 9.5 * 3600
    let link = URL(string: "https://meet.google.com/abc-defg-hij")
    func meeting(_ title: String, _ minutes: Double, link: URL? = nil, allDay: Bool = false) -> Meeting {
        Meeting(id: title, title: title, start: now + minutes * 60, end: now + minutes * 60 + 1800, allDay: allDay, link: link)
    }
    let soon = meeting("Garden plans", 8, link: link)
    let day = [meeting("Morning call", -10, link: link), soon, meeting("A made-up review with a title far too long to fit on one line", 95, link: link),
               meeting("Lunch", 180), meeting("Somebody's birthday", 0, allDay: true)]
    var models: [IslandModel] = []

    func closed(_ signs: [Sign], flash: Sign? = nil, music: Bool = false, on geometry: IslandGeometry = notched) {
        let model = IslandModel()
        model.geometry = geometry
        if music { play(model) }
        for (index, sign) in signs.enumerated() { model.board.stay("\(index)", sign) }
        if let flash { model.board.flash("flash", flash, at: 0) }
        models.append(model)
    }
    func play(_ model: IslandModel) {
        model.media = MediaSnapshot(item: NowPlaying(playing: true, durationMicros: 214e6, elapsedTimeMicros: 71e6,
                                                     timestampEpochMicros: now.timeIntervalSince1970 * 1e6),
                                    title: "Paper Boats", artist: "Nobody in Particular")
        model.board.stay("music", Sign(rank: 4, leading: .artwork, trailing: .bars))
    }
    func sign(_ minutes: Double) -> Sign { MeetingsFeature.sign(MeetingPlan([meeting("Any", minutes)]), at: now)! }
    let mic = MicCameraFeature.look(mic: true, camera: false)!, camera = MicCameraFeature.look(mic: false, camera: true)!
    let both = MicCameraFeature.look(mic: true, camera: true)!

    closed([mic.sign])
    closed([camera.sign])
    closed([mic.sign], music: true)
    closed([RecorderFeature.sign])
    closed([mic.sign, RecorderFeature.sign])
    closed([sign(10)])
    closed([sign(8)])
    closed([sign(-1)])
    closed([sign(8)], music: true)
    closed([mic.sign, sign(8)])
    closed([], flash: NetworkFeature.sign(online: false))
    closed([], flash: NetworkFeature.sign(online: true))
    for name in ["Ann\u{2019}s AirPods Pro", "Ann\u{2019}s AirPods", "WH-1000XM5", "A speaker with a long name"] {
        closed([], flash: BluetoothAudioFeature.sign(name))
    }
    closed([mic.sign], on: plain)
    closed([sign(8)], on: plain)

    // Plenty of tools, so "more" shows how full it gets.
    func calendar(_ access: Access, _ meetings: [Meeting] = []) -> IslandTool {
        let feature = MeetingsFeature()
        feature.preview(access, meetings)
        return IslandTool(id: feature.id, title: "Up Next", symbol: "calendar") { AnyView(MeetingsView(feature: feature, now: now)) }
    }
    func devices(_ access: Access, _ list: [BluetoothDevice] = []) -> IslandTool {
        let feature = DevicesFeature()
        feature.preview(access, list)
        return feature.tool!
    }
    func stats(_ figures: StatsFeature.Figures?) -> IslandTool {
        let feature = StatsFeature()
        if let figures { feature.preview(figures) }
        // Without the view's own readings of this Mac.
        return IslandTool(id: feature.id, title: "Stats", symbol: "gauge.medium") { AnyView(StatsView(feature: feature, live: false)) }
    }
    func blank(_ title: String, _ symbol: String) -> IslandTool { IslandTool(id: title, title: title, symbol: symbol) { AnyView(EmptyView()) } }
    let plenty = [blank("Shelf", "tray"), blank("Notes", "note.text"), blank("Downloads", "arrow.down.circle"), calendar(.granted),
                  blank("Timer", "timer"), blank("Awake", "cup.and.saucer"), blank("Battery", "battery.75percent"), devices(.granted), stats(nil)]
    func opened(_ tool: IslandTool? = nil, rows: [(String, NowRow)] = [], music: Bool = false, tools: [IslandTool] = [], more: Bool = false) {
        let model = IslandModel()
        (model.geometry, model.open, model.tools) = (notched, true, tool.map { [$0] } ?? tools)
        model.view = more ? IslandModel.more : tool?.id ?? IslandModel.now
        if music { play(model) }
        for (id, row) in rows { model.board.row(id, row) }
        models.append(model)
    }
    let soonRow = ("meetings", MeetingsFeature.row(MeetingPlan([soon]), at: now)!)
    let laterRow = ("meetings", MeetingsFeature.row(MeetingPlan([meeting("Workshop", 45)]), at: now)!)
    opened(rows: [soonRow, ("mic", both.row), ("recorder", RecorderFeature.row)], music: true, tools: plenty)
    opened(rows: [soonRow, ("mic", mic.row)], tools: plenty)
    opened(rows: [laterRow], music: true, tools: plenty)
    for access in [Access.notAsked, .waiting, .denied, .granted] { opened(calendar(access)) }
    opened(calendar(.granted, [soon]))
    opened(calendar(.granted, day))
    let list = [BluetoothDevice(address: "00-00-00-00-00-01", name: "Ann\u{2019}s AirPods Pro", kind: .audio, battery: ["L 80%", "R 85%", "Case 60%"]),
                BluetoothDevice(address: "00-00-00-00-00-02", name: "Magic Keyboard", kind: .keyboard, battery: ["71%"]),
                BluetoothDevice(address: "00-00-00-00-00-03", name: "A mouse with quite a long made-up name, longer than the row", kind: .mouse, battery: ["9%"]),
                BluetoothDevice(address: "00-00-00-00-00-04", name: "Game pad", kind: .controller)]
    for access in [Access.notAsked, .waiting, .denied, .granted] { opened(devices(access)) }
    opened(devices(.granted, Array(list.prefix(2))))
    opened(devices(.granted, list))
    opened(stats(nil))
    opened(stats(.init(cpu: 0.12, down: 1_240_000, up: 38_000, memoryUsed: 11.2e9, memoryTotal: 17_179_869_184, diskFree: 212e9, diskTotal: 494e9)))
    opened(stats(.init(cpu: 1, down: 118e6, up: 104e6, memoryUsed: 131e9, memoryTotal: 137_438_953_472, diskFree: 1.4e12, diskTotal: 8e12)))
    opened(tools: plenty, more: true)
    opened(tools: plenty + [blank("Terminal", "terminal"), blank("Color", "eyedropper"), blank("Mirror", "person.crop.square")], more: true)

    let settings = SettingsModel(directory: FileManager.default.temporaryDirectory.appending(path: "padlark-render-\(UUID().uuidString)"))
    let sheet = HStack(alignment: .top, spacing: 20) {
        VStack(spacing: 12) { ForEach(Array(models.prefix(26).enumerated()), id: \.offset) { cell($1, now) } }
        VStack(spacing: 12) {
            ForEach(Array(models.dropFirst(26).enumerated()), id: \.offset) { cell($1, now) }
            SettingsView(model: settings, tab: "Island", height: 1100).background(Color(nsColor: .windowBackgroundColor))
        }
    }
    .padding(20)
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

@MainActor private func cell(_ model: IslandModel, _ now: Date) -> some View {
    IslandView(model: model, now: now).frame(width: 600, height: model.size.height)
        .overlay(alignment: .top) {
            if let notch = model.geometry?.notch {
                Rectangle().stroke(Color.white.opacity(0.35), lineWidth: 0.5).frame(width: notch.width, height: notch.height)
            }
        }
}
