import AppKit
import PadCore
import SwiftUI

final class IslandModel: ObservableObject {
    /// The view shown on opening; "more" lists the tools without an icon.
    static let now = "now", more = "more"

    @Published var open = false
    @Published var view = IslandModel.now
    @Published var board = IslandBoard()
    @Published var tools: [IslandTool] = []
    @Published var media = MediaSnapshot()
    /// A position just asked for or being dragged, shown until the player agrees.
    @Published var scrub: Double?
    private var held: SeekHold?

    /// Keeps a position just sought on show until the player reports it.
    func hold(_ target: Double, duration: Double) {
        scrub = target
        held = SeekHold(item: track, target: target, duration: duration, speed: media.item?.playing == true ? 1 : 0,
                        at: Date().timeIntervalSince1970)
        DispatchQueue.main.asyncAfter(deadline: .now() + SeekHold.limit) { [weak self] in self?.settleHold() }
    }

    func settleHold() {
        guard let held else { return }
        let now = Date().timeIntervalSince1970
        if let shown = held.shows(item: track, reported: media.item?.position(at: now), at: now) {
            if scrub != shown { scrub = shown }
        } else {
            drop()
        }
    }

    func drop() {
        held = nil
        if scrub != nil { scrub = nil }
    }
    @Published var geometry: IslandGeometry?
    var reduceMotion = false
    /// The view to open on instead of Now.
    var landing: String?
    /// Whether controls may tick on the trackpad.
    var haptics = true

    var send: (MediaCommand) -> Void = { _ in }
    var seek: (_ to: Double, _ duration: Double) -> Void = { _, _ in }
    /// A text field asks for the keyboard, or is done with it.
    var typing: (Bool) -> Void = { _ in }
    /// A row's button, by the feature that put the row up.
    var act: (String) -> Void = { _ in }

    var strip: CGFloat { geometry?.strip ?? 0 }
    var notchWidth: CGFloat { geometry?.notch?.width ?? 0 }
    /// Wider when there is a column beside the player, whichever view shows.
    var needsWide: Bool {
        media.item != nil && !board.rows.isEmpty || tools.contains { $0.id == view && $0.wide }
    }
    var latch = WidthLatch()
    var wide: Bool { latch.wide(needed: needsWide, open: open) }
    var openSize: CGSize { geometry?.open(wide: wide).size ?? .zero }
    var size: CGSize { open ? openSize : closedRect.size }
    private var closedRect: CGRect {
        let reach = board.reach
        return geometry?.closed(left: reach.left, right: reach.right) ?? .zero
    }
    /// How far the shape's middle is from the notch's: the two sides hug what they hold.
    var shift: CGFloat {
        let reach = board.reach
        return open ? 0 : (reach.right - reach.left) / 2
    }

    /// Progress of what is playing. A position asked for wins over the reported one.
    func running(at now: Double) -> RunningTime? {
        guard let item = media.item else { return nil }
        // A position asked for counts even where the player reports none.
        if let scrub, let duration = item.duration {
            return RunningTime(total: duration, elapsed: scrub, at: now, speed: 0)
        }
        return item.running(at: now)
    }

    /// What the closed island's one clock follows: a running timer, else what is
    /// playing. Everything ticking there draws at the same instants.
    func closedClock(at now: Double) -> RunningTime? {
        let parts = board.sides.map { [$0.left, $0.right] } ?? []
        for part in parts {
            switch part {
            case .ring(_, let time), .left(let time), .ringLeft(let time):
                if time.ticks(from: now) != nil { return time }
            default: break
            }
        }
        return running(at: now)
    }

    /// Where the one picture of what is playing belongs, if it shows at all.
    var artworkPlace: IslandGeometry.ArtworkPlace? {
        if open { return view == Self.now && media.item != nil ? .open(wide: wide) : nil }
        guard let sides = board.sides else { return nil }
        let ring = media.item?.running(at: 0) != nil
        return sides.left == .artwork ? .left(ring: ring) : sides.right == .artwork ? .right(ring: ring) : nil
    }

    /// The shape's spring: closing is quicker. Just a short fade with Reduce Motion.
    func spring(opening: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.12)
            : .spring(response: opening ? 0.4 : 0.3, dampingFraction: opening ? 0.8 : 0.92)
    }

    func animate(opening: Bool, _ change: () -> Void) {
        reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        withAnimation(spring(opening: opening), change)
    }

    /// Shows a flash and takes it down again.
    func flash(_ id: String, _ sign: Sign) {
        animate(opening: true) { board.flash(id, sign, at: ProcessInfo.processInfo.systemUptime) }
        DispatchQueue.main.asyncAfter(deadline: .now() + IslandBoard.flashSeconds) { [weak self] in
            guard let self else { return }
            animate(opening: false) { self.board.expire(at: ProcessInfo.processInfo.systemUptime) }
        }
    }

    /// Tells one item from the next, for the crossfade.
    var track: String { "\(media.title)\u{0}\(media.artist)\u{0}\(media.item?.duration ?? 0)" }
}

private extension Color {
    static let text = Color(white: 0.92)
    static let dim = Color(white: 0.60)
    static let tile = Color(white: 0.15)
    /// What a ring or a bar fills.
    static let track = Color(white: 0.27)
}

struct IslandView: View {
    @ObservedObject var model: IslandModel
    /// Fixed for rendering to a file; the clock otherwise.
    var now: Date?
    /// Told of every draw of something that ticks, for `--check-ticks`.
    static var ticked: () -> Void = {}

    var body: some View {
        ZStack(alignment: .top) {
            // With Reduce Motion one state fades into the next: nothing moves or grows.
            island.id(model.reduceMotion ? "\(model.open) \(model.size) \(model.shift)" : "")
                .transition(.opacity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }

    private var island: some View {
        let radius: CGFloat = model.open ? 32 : 11
        let shape = UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius, style: .continuous)
        return ZStack(alignment: .top) {
            shape.fill(Color.black)
                .shadow(color: .black.opacity(model.open ? 0.45 : 0), radius: model.open ? 12 : 0, y: 4)
            // Everything inside is placed from the middle of the notch.
            ZStack(alignment: .top) {
                if model.open {
                    // Laid out at its final size; the growing shape uncovers it.
                    opened.frame(width: model.openSize.width, height: model.openSize.height)
                        .transition(contentTransition)
                } else if let sides = model.board.sides {
                    signs(sides).frame(height: model.size.height)
                        .transition(.opacity.animation(.easeOut(duration: 0.2)))
                }
                if let place = model.artworkPlace, let geometry = model.geometry {
                    hero(place, geometry.artwork(place))
                        .transition(model.open ? contentTransition : .opacity.animation(.easeOut(duration: 0.2)))
                }
            }
            .offset(x: -model.shift)
            .frame(width: model.size.width, height: model.size.height, alignment: .top)
            .clipShape(shape)
        }
        .frame(width: model.size.width, height: model.size.height)
        .contentShape(Rectangle())
        .offset(x: model.shift)
    }

    /// In a little after the shape, out ahead of it.
    private var contentTransition: AnyTransition {
        let slide: CGFloat = model.reduceMotion ? 0 : -8
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(y: slide)).animation(.easeOut(duration: 0.22).delay(0.1)),
            removal: .opacity.animation(.easeIn(duration: 0.09)))
    }

    /// The picture of what is playing: the same view closed and open, so it moves
    /// and grows from one to the other. Its ring gives way to the scrubber.
    private func hero(_ place: IslandGeometry.ArtworkPlace, _ rect: CGRect) -> some View {
        let ringed = place == .left(ring: true) || place == .right(ring: true)
        let extra = IslandGeometry.ringSide - IslandGeometry.ringedArt
        return artwork(side: rect.width, radius: model.open ? 13 : ringed ? rect.width / 2 : 6)
            .overlay {
                // Open, it is still there, unseen and not ticking, so that it leaves
                // and comes back around the picture.
                if model.media.item?.running(at: 0) != nil {
                    ticking({ model.running(at: $0) }, moving: ringed) { time, now in
                        ProgressRing(fraction: time?.fraction(at: now) ?? 0, line: 2)
                    }
                    .padding(-extra / 2)
                    .animation(ringed ? .easeOut(duration: 0.15).delay(0.12) : .easeOut(duration: 0.12)) {
                        $0.opacity(ringed ? 1 : 0)
                    }
                }
            }
            .offset(x: rect.midX, y: rect.minY)
    }

    private func signs(_ sides: (left: SignPart, right: SignPart)) -> some View {
        let gap = model.geometry?.gap ?? 0, reach = model.board.reach
        let side = max(reach.left, reach.right)
        return HStack(spacing: 0) {
            sign(sides.left, .trailing).padding(.trailing, IslandGeometry.innerGap).frame(width: side, alignment: .trailing)
            // The notch.
            Color.clear.frame(width: gap)
            sign(sides.right, .leading).padding(.leading, IslandGeometry.innerGap).frame(width: side, alignment: .leading)
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(Color.text)
        .frame(maxHeight: .infinity)
    }

    /// `inner` is the side of the notch: what is narrower than its room keeps to it.
    private func sign(_ part: SignPart, _ inner: Alignment) -> some View {
        Group {
            switch part {
            case .symbol(let name): Image(systemName: name).font(.system(size: 13)).frame(width: part.width)
            case .battery(let look, let label): BatteryIcon(look: look, label: label)
            case .text(let text): Text(verbatim: text).minimumScaleFactor(0.7)
            case .level(let level):
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.track)
                    Capsule().fill(Color.text).frame(width: part.width * min(max(level, 0), 1))
                }
                .frame(height: 5)
            case .countdown(let end): countdown(until: end)
            // Drawn on its own, over this space.
            case .artwork: Color.clear
            // Gone while paused; no digits for music, only the ring moves on.
            case .bars:
                if model.media.item?.playing == true { bars(playing: true) } else { Color.clear.frame(height: 1) }
            case .left(let time): ticking({ _ in time }) { left($0, $1) }
            case .ring(let symbol, let time):
                ticking({ _ in time }) { ProgressRing(fraction: $0?.fraction(at: $1) ?? 0, line: 2) }
                    .overlay(Image(systemName: symbol).font(.system(size: 10, weight: .semibold)))
                    .frame(height: part.width)
            case .ringLeft(let time):
                ticking({ _ in time }) { time, now in
                    HStack(spacing: SignPart.smallGap) {
                        ProgressRing(fraction: time?.fraction(at: now) ?? 0, line: 2)
                            .frame(width: SignPart.smallRing, height: SignPart.smallRing)
                        left(time, now)
                    }
                }
            }
        }
        .lineLimit(1)
        .frame(width: part.width, alignment: inner)
    }

    private func left(_ time: RunningTime?, _ now: Double) -> some View {
        Text(verbatim: clockText(time?.shown(at: now).left ?? 0)).monospacedDigit().fixedSize()
    }

    /// Draws again as the shown second changes, and not at all while nothing moves.
    private func ticking<Content: View>(_ time: @escaping (Double) -> RunningTime?, perSecond: Double = 1,
                                        moving: Bool = true, @ViewBuilder _ content: @escaping (RunningTime?, Double) -> Content) -> some View {
        let clock = model.open ? time : model.closedClock
        // A value, not a closure: after a pause and a resume the schedule differs,
        // so it is read again.
        let schedule = SecondChanges(clock: moving ? clock(Date().timeIntervalSince1970) : nil, perSecond: perSecond)
        return TimelineView(schedule) { context in
            let now = (now ?? context.date).timeIntervalSince1970
            let _ = Self.ticked()
            content(time(now), now)
        }
    }

    /// Time left, ticking once a second while shown.
    private func countdown(until end: Double) -> some View {
        TimelineView(.periodic(from: Date(timeIntervalSince1970: end), by: 1)) { context in
            Text(clockText((end - (now ?? context.date).timeIntervalSince1970).rounded(.up))).monospacedDigit()
        }
    }

    @ViewBuilder private func bars(playing: Bool) -> some View {
        if playing && now == nil && !model.reduceMotion {
            Bars().frame(width: 14, height: 12)
        } else {
            HStack(spacing: 2) {
                ForEach([0.45, 1, 0.7, 0.3], id: \.self) { level in
                    Capsule().fill(playing ? Color.text : Color.dim).frame(width: 2, height: playing ? 12 * level : 3)
                }
            }
            .frame(width: 14, height: 12)
        }
    }

    private var opened: some View {
        // Ticks while it is on screen.
        TimelineView(.everyMinute) { context in
            let date = now ?? context.date
            VStack(spacing: 0) {
                top(date).frame(height: model.strip)
                content(date)
                    .padding(.horizontal, IslandGeometry.margin)
                    .padding(.top, IslandGeometry.contentTop).padding(.bottom, IslandGeometry.contentBottom)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .foregroundStyle(Color.text)
        }
    }

    @ViewBuilder private func content(_ date: Date) -> some View {
        if model.view == IslandModel.now {
            nowView(date)
        } else if let tool = model.tools.first(where: { $0.id == model.view }) {
            tool.view()
        } else {
            moreView
        }
    }

    /// The player with what is relevant beside it; without music, those rows; with
    /// nothing at all, the clock.
    @ViewBuilder private func nowView(_ date: Date) -> some View {
        let rows = model.board.rows
        if let item = model.media.item {
            HStack(spacing: 20) {
                playing(item)
                if !rows.isEmpty { column(rows).frame(width: 164).frame(maxHeight: .infinity, alignment: .top) }
            }
            .transition(.opacity)
        } else if !rows.isEmpty {
            column(rows).transition(.opacity)
        } else {
            clock(date).transition(.opacity)
        }
    }

    private func column(_ rows: [(id: String, row: NowRow)]) -> some View {
        VStack(spacing: 6) {
            ForEach(rows, id: \.id) { entry in
                HStack(spacing: 6) {
                    if let battery = entry.row.battery {
                        BatteryIcon(look: battery, label: "\(entry.row.title) \(battery.percent) percent", height: 9)
                    } else {
                        Image(systemName: entry.row.symbol).font(.system(size: 11)).frame(width: 16)
                    }
                    Text(verbatim: entry.row.title).foregroundStyle(Color.dim).lineLimit(1)
                    Spacer(minLength: 2)
                    switch entry.row.detail {
                    case .text(let text): Text(verbatim: text)
                    case .countdown(let end): countdown(until: end)
                    }
                    if let action = entry.row.action {
                        Button { model.act(entry.id) } label: {
                            Image(systemName: action).font(.system(size: 10)).frame(width: 18, height: 18)
                        }
                        .buttonStyle(Pressable())
                    }
                }
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.tile))
            }
        }
    }

    private var moreView: some View {
        let rest = model.tools.dropFirst(StripIcons.fit(tools: model.tools.count, in: stripSide).shown)
        // Rows of five, lower when there are three.
        let columns = Array(repeating: GridItem(.fixed(70), spacing: 7), count: min(max(rest.count, 1), 5))
        let height: CGFloat = rest.count > 10 ? 38 : 52
        return LazyVGrid(columns: columns, spacing: 7) {
            ForEach(rest) { tool in
                Button { show(tool.id) } label: {
                    VStack(spacing: height < 50 ? 1 : 4) {
                        Group {
                            if let icon = tool.icon {
                                icon(height < 50 ? 11 : 14)
                            } else {
                                Image(systemName: tool.symbol).font(.system(size: height < 50 ? 14 : 17))
                            }
                        }
                        .frame(height: height < 50 ? 17 : 21)
                        Text(tool.title).font(.system(size: 10))
                    }
                    .frame(width: 70, height: height)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.tile))
                }
                .buttonStyle(Pressable())
            }
        }
    }

    /// Room for the clock on one side of the notch and icons on the other.
    private var stripSide: CGFloat { max((model.openSize.width - model.notchWidth) / 2 - IslandGeometry.margin, 0) }

    /// The strip level with the notch. Nothing goes behind the notch itself.
    private func top(_ date: Date) -> some View {
        let side = stripSide, fit = StripIcons.fit(tools: model.tools.count, in: side)
        let bigClock = model.view == IslandModel.now && model.media.item == nil && model.board.rows.isEmpty
        return HStack(spacing: 0) {
            HStack(spacing: 6) {
                // The clock below already says it.
                if !bigClock {
                    Text(date, format: .dateTime.hour().minute())
                    Text(date, format: .dateTime.weekday(.abbreviated).day()).foregroundStyle(Color.dim)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            .frame(width: side, alignment: .leading)
            Spacer(minLength: 0)
            HStack(spacing: StripIcons.gap) {
                if !model.tools.isEmpty {
                    icon(IslandModel.now, "house", "Now")
                    ForEach(model.tools.prefix(fit.shown)) { icon($0.id, $0.symbol, $0.title, picture: $0.icon) }
                    if fit.more { icon(IslandModel.more, "ellipsis", "More") }
                }
            }
            .frame(width: side, alignment: .trailing)
        }
        .font(.system(size: 11, weight: .medium))
        .padding(.horizontal, IslandGeometry.margin)
    }

    private func icon(_ view: String, _ symbol: String, _ title: String,
                      picture: ((CGFloat) -> AnyView)? = nil) -> some View {
        Button { show(view) } label: {
            Group {
                if let picture { picture(9) } else { Image(systemName: symbol) }
            }
            .frame(width: StripIcons.width, height: 20).contentShape(Rectangle())
                .background(Capsule().fill(Color(white: 1, opacity: model.view == view ? 0.16 : 0)))
        }
        .buttonStyle(Pressable())
        .accessibilityLabel(title)
    }

    private func show(_ view: String) {
        model.animate(opening: true) { model.view = view }
    }

    private func clock(_ date: Date) -> some View {
        VStack(spacing: 0) {
            Text(date, format: .dateTime.hour().minute()).font(.system(size: 44, weight: .light))
            Text(date, format: .dateTime.weekday(.wide).day().month(.wide)).font(.system(size: 13))
                .foregroundStyle(Color.dim)
        }
    }

    private func playing(_ item: NowPlaying) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                // The picture comes here from beside the notch.
                Color.clear.frame(width: IslandGeometry.openArt)
                titles
                bars(playing: item.playing)
            }
            .frame(height: IslandGeometry.openArt)
            Spacer(minLength: 0)
            scrubber(item).frame(height: 16)
            Spacer(minLength: 0)
            HStack(spacing: 28) {
                control("backward.fill", 17, "Previous", .previous)
                control(item.playing ? "pause.fill" : "play.fill", 25, item.playing ? "Pause" : "Play", .toggle)
                control("forward.fill", 17, "Next", .next)
            }
        }
    }

    private var titles: some View {
        ZStack {
            VStack(alignment: .leading, spacing: 2) {
                // Verbatim: the text comes from whatever is playing.
                Text(verbatim: model.media.title.isEmpty ? "Untitled" : model.media.title)
                    .font(.system(size: 15, weight: .semibold))
                if !model.media.artist.isEmpty {
                    Text(verbatim: model.media.artist).font(.system(size: 12)).foregroundStyle(Color.dim)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .id(model.track)
            .transition(.opacity)
        }
        .animation(.easeInOut(duration: 0.3), value: model.track)
        .lineLimit(1)
    }

    @ViewBuilder private func scrubber(_ item: NowPlaying) -> some View {
        // A bar to drag wherever a position can be sought, reported or not.
        if let duration = item.duration, item.running(at: 0) != nil || item.canSeek {
            let width = SignPart.clockWidth(duration) + 8      // and a minus
            ticking({ model.running(at: $0) }, perSecond: 2) { time, now in
                let shown = time?.shown(at: now) ?? (elapsed: 0, left: duration)
                HStack(spacing: 8) {
                    Text(verbatim: clockText(shown.elapsed)).frame(width: width, alignment: .leading)
                    GeometryReader { bar in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.track)
                            Capsule().fill(Color.text).frame(width: bar.size.width * (time?.fraction(at: now) ?? 0))
                        }
                        .frame(height: 5)
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { model.scrub = Self.target($0.location.x, bar.size.width, duration) }
                            .onEnded { model.seek(Self.target($0.location.x, bar.size.width, duration), duration) })
                        .disabled(!item.canSeek)
                    }
                    Text(verbatim: "\u{2212}" + clockText(shown.left)).frame(width: width, alignment: .trailing)
                }
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(Color.dim)
            }
        } else {
            // No length to move along: a live stream, or a player that does not say.
            Capsule().fill(Color.tile).frame(height: 5)
        }
    }

    private static func target(_ x: CGFloat, _ width: CGFloat, _ duration: Double) -> Double {
        // Short of the very end, which would skip to the next item.
        min(max(Double(x / max(width, 1)), 0) * duration, max(duration - 1, 0))
    }

    private func control(_ symbol: String, _ size: CGFloat, _ name: String, _ command: MediaCommand) -> some View {
        Button { model.send(command) } label: {
            Image(systemName: symbol).font(.system(size: size)).frame(width: 46, height: 34).contentShape(Rectangle())
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(Pressable())
        .accessibilityLabel(name)
    }

    private func artwork(side: CGFloat, radius: CGFloat) -> some View {
        let picture = model.media.art.map(ObjectIdentifier.init)
        return ZStack {
            if let art = model.media.art {
                Image(nsImage: art).resizable().scaledToFill().id(picture).transition(.opacity)
            } else {
                Color.track.overlay(Image(systemName: "music.note").font(.system(size: side * 0.42)).foregroundStyle(Color.text))
            }
        }
        .animation(.easeInOut(duration: 0.3), value: picture)
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

/// Fills clockwise from the top.
struct ProgressRing: View {
    let fraction: Double
    let line: CGFloat

    var body: some View {
        ZStack {
            Circle().inset(by: line / 2).stroke(Color.track, lineWidth: line)
            Circle().inset(by: line / 2).trim(from: 0, to: fraction)
                .stroke(Color.text, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }
}

/// The moments the shown second changes; just the start while nothing moves.
struct SecondChanges: TimelineSchedule {
    let clock: RunningTime?
    let perSecond: Double

    func entries(from start: Date, mode: TimelineScheduleMode) -> AnySequence<Date> {
        let now = start.timeIntervalSince1970
        guard let ticks = clock?.ticks(from: now, perSecond: perSecond) else { return AnySequence([start]) }
        return AnySequence([start].lazy.map { $0 } + stride(from: ticks.first, through: ticks.end, by: ticks.every).lazy
            .map(Date.init(timeIntervalSince1970:)))
    }
}

/// Lightens under the pointer and gives a little when pressed.
struct Pressable: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: ButtonStyleConfiguration
        @State private var over = false

        var body: some View {
            configuration.label
                .background(Capsule().fill(Color(white: 1, opacity: over ? 0.10 : 0)))
                .scaleEffect(configuration.isPressed ? 0.92 : 1)
                .animation(.easeOut(duration: 0.12), value: over)
                .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
                .onHover { over = $0 }
        }
    }
}

/// Playing bars. Core Animation moves them in the window server, so the app does
/// no work, and they exist only while something plays.
private struct Bars: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 14, height: 12))
        view.wantsLayer = true
        // Calm: slow, and never far from half height.
        for (index, seconds) in [1.1, 1.4, 0.95, 1.25].enumerated() {
            let bar = CALayer()
            bar.backgroundColor = NSColor(white: 0.92, alpha: 1).cgColor
            bar.cornerRadius = 1
            bar.anchorPoint = CGPoint(x: 0, y: 0.5)
            bar.frame = CGRect(x: CGFloat(index) * 4, y: 0, width: 2, height: 12)
            let move = CABasicAnimation(keyPath: "transform.scale.y")
            (move.fromValue, move.toValue, move.duration) = (0.35, 0.7, seconds)
            move.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            (move.autoreverses, move.repeatCount) = (true, .infinity)
            move.isRemovedOnCompletion = false
            bar.add(move, forKey: "level")
            view.layer?.addSublayer(bar)
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}
