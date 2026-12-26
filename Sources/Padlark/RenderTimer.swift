import AppKit
import PadCore
import SwiftUI

/// `--render-timer file.png`: every state of the timer's view, at both widths.
/// Drawn off screen; nothing is kept and nothing rings.
@MainActor func renderTimer(to url: URL) {
    _ = NSApplication.shared
    let geometry = IslandGeometry(screen: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                  topInset: 32, leftWidth: 664, rightWidth: 664)
    let now = Date(timeIntervalSince1970: 1_798_000_000)
    func timer(_ minutes: Int? = nil, typing: Bool = false, on countdown: Countdown? = nil) -> TimerFeature {
        let feature = TimerFeature(defaults: nil)
        feature.today = { now.timeIntervalSince1970 }
        feature.preview(minutes.map(TimerSetting.init) ?? TimerSetting(), typing: typing, timer: countdown)
        return feature
    }
    func countdown(_ total: Double, left: Double, paused: Bool = false) -> Countdown {
        let clock = TimerFeature.clock
        var result = Countdown(seconds: total, at: clock - (total - left))
        if paused { result.pause(at: clock) }
        return result
    }
    let states: [(String, TimerFeature)] = [
        ("first use", timer()), ("1 min", timer(1)), ("60 min", timer(60)), ("65 min", timer(65)), ("180 min", timer(180)),
        ("typing", timer(42, typing: true)), ("typed, between steps", timer(67)),
        ("running", timer(on: countdown(1500, left: 1112.5))), ("paused", timer(on: countdown(1500, left: 1112.5, paused: true))),
        ("over an hour", timer(on: countdown(10_800, left: 9_912.5))), ("finished", timer(on: countdown(60, left: -5))),
    ]
    let look = BatteryState(percent: 63, charging: false, pluggedIn: false)
    let battery = IslandTool(id: "battery", title: "Battery", symbol: "", view: { AnyView(EmptyView()) },
                             icon: { AnyView(BatteryIcon(look: look.look, label: look.spoken, height: $0)) })
    func island(_ feature: TimerFeature, wide: Bool) -> some View {
        let model = IslandModel(), tools = [feature.tool!, KeepAwakeFeature().tool!, battery]
        (model.geometry, model.open, model.tools, model.view) = (geometry, true, tools, feature.id)
        if wide { model.latch.note(needed: true, open: true) }
        return IslandView(model: model, now: now).frame(width: model.size.width, height: model.size.height)
    }
    let sheet = VStack(alignment: .leading, spacing: 16) {
        ForEach(states, id: \.0) { name, feature in
            VStack(alignment: .leading, spacing: 4) {
                Text(name).font(.system(size: 11)).foregroundStyle(.black)
                HStack(alignment: .top, spacing: 20) {
                    island(feature, wide: false)
                    island(feature, wide: true)
                }
            }
        }
    }
    .padding(20)
    .background(Color(white: 0.55))
    let host = NSHostingView(rootView: sheet)
    host.frame = NSRect(origin: .zero, size: host.fittingSize)
    // Never shown.
    let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = host
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.6))
    guard let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width * 2),
                                       pixelsHigh: Int(host.bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                       hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                                       bitsPerPixel: 0) else { return }
    image.size = host.bounds.size
    host.cacheDisplay(in: host.bounds, to: image)
    try? image.representation(using: .png, properties: [:])?.write(to: url)
}
