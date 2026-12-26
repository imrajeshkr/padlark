import AppKit
import AVFoundation
import PadCore
import SwiftUI

/// Never a real camera: Mirror's states are drawn with a grey picture.
private final class NoCamera: MirrorCamera {
    var access: AVAuthorizationStatus { .denied }
    func ask(_ answer: @escaping (Bool) -> Void) {}
    func start(_ answer: @escaping (Bool) -> Void) {}
    func stop() {}
    var failed: () -> Void = {}
    let layer: CALayer? = {
        let layer = CAGradientLayer()
        layer.colors = [NSColor(white: 0.55, alpha: 1).cgColor, NSColor(white: 0.25, alpha: 1).cgColor]
        return layer
    }()
}

/// `--render-extras file.png`: Terminal, Color and Mirror in the open island,
/// and the settings, all with made-up content. No shell or camera is used.
@MainActor func renderExtras(to url: URL) {
    _ = NSApplication.shared
    let geometry = IslandGeometry(screen: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                  topInset: 32, leftWidth: 664, rightWidth: 664)
    let now = Date(timeIntervalSince1970: 1_798_000_000), temporary = FileManager.default.temporaryDirectory
    func terminal(_ text: String, _ state: TerminalFeature.State = .running, paste: String? = nil, focused: Bool = false) -> IslandTool {
        var screen = TerminalScreen(columns: 81, rows: 8)
        screen.feed(Array(text.replacing("\n", with: "\r\n").utf8))
        let feature = TerminalFeature()
        feature.preview(state, screen, paste: paste.map(TerminalPaste.init), focused: focused)
        return feature.tool!
    }
    func color(_ colors: [PickedColor], copied: PickedColor.Format? = nil, problem: String? = nil) -> IslandTool {
        let feature = ColorFeature(directory: temporary)
        feature.preview(colors, copied: copied, problem: problem)
        return feature.tool!
    }
    func mirror(_ state: MirrorFeature.State) -> IslandTool {
        let feature = MirrorFeature(camera: NoCamera())
        feature.preview(state)
        return feature.tool!
    }
    let colors: [PickedColor] = [(0xE4, 0x6A, 0x3C), (0x2B, 0x6C, 0xB0), (0xF4, 0xD0, 0x3F), (0x11, 0x11, 0x11), (0xFF, 0xFF, 0xFF),
                                 (0x3C, 0xA0, 0x6B), (0x8E, 0x44, 0xAD), (0x7F, 0x8C, 0x8D), (0xC0, 0x39, 0x2B), (0x16, 0xA0, 0x85),
                                 (0xF3, 0x9C, 0x12), (0x5D, 0x6D, 0x7E)].map { PickedColor(red: UInt8($0.0), green: UInt8($0.1), blue: UInt8($0.2)) }
    let esc = "\u{1B}["
    let listing = "me@mac ~ % ls\n\(esc)1;34mDocuments\(esc)0m   \(esc)1;34mMusic\(esc)0m   notes.txt   \(esc)32mrun.sh\(esc)0m   \(esc)36mlink\(esc)0m\n"
        + "me@mac ~ % make\n\(esc)33mwarning:\(esc)0m a made-up warning \(esc)2m(faint)\(esc)0m \(esc)4munderlined\(esc)0m \(esc)7m inverse \(esc)0m\n"
        + "\(esc)31;1merror:\(esc)0m \(esc)3mitalic\(esc)0m \(esc)48;5;240m grey \(esc)0m \(esc)38;2;255;160;90mrgb\(esc)0m 日本語 caf\u{65}\u{301} 👍 ok\n"
        + "me@mac ~ % "
    let full = "\(esc)?1049h\(esc)HFirst line of a file\n~\n~\n~\n\(esc)7m-- made-up editor --\(esc)0m"
    let tools: [IslandTool] = [
        terminal(listing), terminal(listing, focused: true), terminal(full), terminal(listing, .ended), terminal("", .failed),
        terminal(listing, paste: "cd build\nmake clean\nmake\n./run", focused: true),
        color(colors), color(Array(colors.prefix(2)), copied: .rgb), color([]),
        color(colors, problem: "Another copy of Padlark is open, so changes here are not saved."),
        mirror(.running), mirror(.starting), mirror(.asking), mirror(.denied), mirror(.unavailable), mirror(.paused),
    ]
    func model(_ tools: [IslandTool], _ view: String, wide: Bool = false) -> IslandModel {
        let model = IslandModel()
        (model.geometry, model.tools, model.view, model.open) = (geometry, tools, view, true)
        if wide { model.latch.note(needed: true, open: true) }
        return model
    }
    // Every tool there is, as the island lists them, with none of them started.
    let battery = BatteryFeature(), holder = IslandModel()
    battery.start(holder)
    defer { withExtendedLifetime(holder) {} }
    let every = Island.tools.map { $0.id == battery.id ? battery.tool! : $0 }
    let models = tools.map { model([$0], $0.id) } + [
        model(every, IslandModel.more), model(every, IslandModel.more, wide: true),
    ]

    func settings(_ change: (inout PadCore.Settings) -> Void = { _ in }, chosen: String? = nil, shell: Bool = false, height: CGFloat) -> some View {
        var settings = PadCore.Settings()
        change(&settings)
        let life = TerminalLife()
        if shell { life.preview() }
        return Form { IslandSettings(settings: .constant(settings), chosen: chosen, life: life) }
            .formStyle(.grouped).frame(width: 528, height: height).environment(\.colorScheme, .light)
    }
    let island = VStack(spacing: 14) {
        ForEach(Array(models.enumerated()), id: \.offset) { _, model in
            IslandView(model: model, now: now).frame(width: model.size.width, height: model.size.height)
        }
        ColorDot(color: colors[0], selected: true, feature: ColorFeature(directory: temporary), over: true)
            .padding(8).background(Color.black)
    }
    .padding(20).frame(width: 640)
    let pages = VStack(spacing: 20) {
        settings(height: 1560)
        settings(chosen: "Minimal", shell: true, height: 420)
        settings({ $0.apply(IslandSet.all[2].change($0, known: Island.switches.map(\.0))) }, chosen: "Student", height: 480)
    }
    .padding(20)
    let sheet = HStack(alignment: .top, spacing: 0) { island; pages }.background(Color(white: 0.55))
    let host = NSHostingView(rootView: sheet)
    host.frame = NSRect(origin: .zero, size: host.fittingSize)
    let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = host
    // Lets SwiftUI lay out and scroll. The window is never shown.
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 1))
    guard let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width * 2),
                                       pixelsHigh: Int(host.bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                       hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                                       bitsPerPixel: 0) else { return }
    image.size = host.bounds.size
    host.cacheDisplay(in: host.bounds, to: image)
    try? image.representation(using: .png, properties: [:])?.write(to: url)
}
