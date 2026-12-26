import AppKit
import EventKit
import PadCore
import SwiftUI

/// Where a feature that needs the user's permission stands.
enum Access {
    case notAsked, waiting, denied, granted
}

/// The next calendar event: a sign just before it, a row in Now, and today's list.
/// Off until switched on, because the calendar needs the user's permission; it is
/// asked for only then, or by the button in the view.
final class MeetingsFeature: IslandFeature, ObservableObject {
    let id = "meetings"
    @Published private(set) var access = Access.notAsked
    @Published private(set) var plan = MeetingPlan()
    private weak var model: IslandModel?
    private var store: EKEventStore?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var next, reread: DispatchWorkItem?
    private var shown: (sign: Sign?, row: NowRow?) = (nil, nil)
    /// Changes when it stops or reads again, so a late reading is dropped.
    private var run = 0
    private let disk = DispatchQueue(label: "local.padlark.calendar", qos: .utility)

    var tool: IslandTool? {
        IslandTool(id: id, title: "Up Next", symbol: "calendar") { [self] in AnyView(MeetingsView(feature: self)) }
    }

    func start(_ model: IslandModel) {
        self.model = model
        check()
    }

    func stop() {
        run += 1
        for (center, observer) in observers { center.removeObserver(observer) }
        next?.cancel()
        reread?.cancel()
        (observers, store, model, shown) = ([], nil, nil, (nil, nil))
        (access, plan) = (.notAsked, MeetingPlan())
    }

    /// Shows made-up events, for rendering.
    func preview(_ access: Access, _ meetings: [Meeting] = []) { (self.access, plan) = (access, MeetingPlan(meetings)) }

    func ask() {
        guard model != nil, EKEventStore.authorizationStatus(for: .event) == .notDetermined else { return check() }
        access = .waiting
        let store = EKEventStore()
        store.requestFullAccessToEvents { [weak self] _, _ in
            // Holds the store until the user has answered.
            withExtendedLifetime(store) {}
            DispatchQueue.main.async { self?.check() }
        }
    }

    /// Looks at the permission, which never asks for it, and reads if it is there.
    func check() {
        guard model != nil else { return }
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess:
            if access != .granted { access = .granted }
            if store == nil {
                store = EKEventStore()
                observe()
                read()
            }
        case .notDetermined:
            if access != .waiting { access = .notAsked }
        default:
            if access != .denied { access = .denied }
        }
    }

    private func observe() {
        let workspace = NSWorkspace.shared.notificationCenter
        for (center, name, object) in [(NotificationCenter.default, Notification.Name.EKEventStoreChanged, store as Any?),
                                       (.default, .NSCalendarDayChanged, nil), (.default, .NSSystemClockDidChange, nil),
                                       (.default, .NSSystemTimeZoneDidChange, nil),
                                       (workspace, NSWorkspace.didWakeNotification, nil)] {
            observers.append((center, center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                self?.readSoon()
            }))
        }
    }

    /// A sync reports many changes at once.
    private func readSoon() {
        reread?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.read() }
        reread = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    private func read() {
        guard let store else { return }
        run += 1
        let run = run
        disk.async { [weak self] in
            let plan = MeetingPlan(Self.events(in: store, from: Date()))
            DispatchQueue.main.async {
                guard let self, self.run == run else { return }
                if self.plan != plan { self.plan = plan }
                self.show()
            }
        }
    }

    /// The rest of today, and the first hours of tomorrow for the sign before midnight.
    private static func events(in store: EKEventStore, from now: Date) -> [Meeting] {
        let calendar = Calendar.current
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) else { return [] }
        return store.events(matching: store.predicateForEvents(withStart: now, end: tomorrow + 7200, calendars: nil)).compactMap { event in
            let declined = event.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } ?? false
            guard event.status != .canceled, !declined, let start = event.startDate, let end = event.endDate else { return nil }
            return Meeting(id: "\(event.eventIdentifier ?? "") \(start.timeIntervalSince1970)",
                           title: event.title.flatMap { $0.isEmpty ? nil : $0 } ?? "Untitled", start: start, end: end,
                           allDay: event.isAllDay,
                           link: MeetingLink.find(url: event.url, location: event.location, notes: event.notes))
        }
    }

    /// Puts up what belongs there now, and wakes once, when that changes.
    private func show() {
        guard let model else { return }
        let now = Date()
        let look = (sign: Self.sign(plan, at: now), row: Self.row(plan, at: now))
        if look != shown {
            shown = look
            model.animate(opening: look.sign != nil) {
                model.board.stay(id, look.sign)
                model.board.row(id, look.row)
            }
        }
        next?.cancel()
        next = nil
        guard let change = plan.nextChange(after: now) else { return }
        let work = DispatchWorkItem { [weak self] in self?.show() }
        next = work
        // The clock on the wall, which goes on through sleep.
        DispatchQueue.main.asyncAfter(wallDeadline: .now() + change.timeIntervalSince(now) + 0.1, execute: work)
    }

    static func sign(_ plan: MeetingPlan, at now: Date) -> Sign? {
        guard let meeting = plan.sign(at: now), let minutes = MeetingPlan.minutes(to: meeting, at: now) else { return nil }
        let text = SignPart.text(minutes == 0 ? "Now" : "in \(minutes) min")
        return Sign(rank: 2, leading: .symbol("calendar"), trailing: text, compact: text)
    }

    static func row(_ plan: MeetingPlan, at now: Date) -> NowRow? {
        guard let meeting = plan.row(at: now) else { return nil }
        let detail = MeetingPlan.minutes(to: meeting, at: now).map { $0 == 0 ? "Now" : "\($0) min" }
            ?? meeting.start.formatted(date: .omitted, time: .shortened)
        return NowRow(rank: 0, symbol: "calendar", title: meeting.title, detail: .text(detail),
                      action: meeting.link == nil ? nil : "video.fill")
    }

    /// The row's button.
    func act() { plan.row(at: Date())?.link.map(join) }

    /// Always in the browser, even where an app has claimed the address.
    func join(_ link: URL) {
        guard MeetingLink.isMeeting(link), let any = URL(string: "https://example.com"),
              let browser = NSWorkspace.shared.urlForApplication(toOpen: any) else { return }
        NSWorkspace.shared.open([link], withApplicationAt: browser, configuration: NSWorkspace.OpenConfiguration())
    }
}

struct MeetingsView: View {
    @ObservedObject var feature: MeetingsFeature
    /// Fixed for rendering to a file; the clock otherwise.
    var now: Date?

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear { feature.check() }
    }

    @ViewBuilder private var content: some View {
        switch feature.access {
        case .notAsked:
            ToolMessage(symbol: "calendar", title: "Your next meeting, here",
                        text: "Padlark needs to read your calendar. It stays on this Mac.") {
                SmallButton("Allow\u{2026}") { feature.ask() }
            }
        case .waiting:
            ToolMessage(symbol: "calendar", title: "Waiting for access to your calendar",
                        text: "macOS asks you first. Padlark only reads events and never sends them anywhere.") {}
        case .denied:
            ToolMessage(symbol: "lock", title: "No access to your calendar",
                        text: "Allow Padlark full access under Privacy & Security > Calendars.") {
                SmallButton("Open Settings") { openPrivacy("Privacy_Calendars") }
            }
        case .granted:
            // Ticks only while it is on screen.
            TimelineView(.everyMinute) { context in
                let now = now ?? context.date, meetings = feature.plan.remaining(at: now)
                if meetings.isEmpty {
                    ToolMessage(symbol: "calendar", title: "Nothing more today", text: "Events from your calendar show up here.") {}
                } else {
                    ToolList { ForEach(meetings) { row($0, now) } }
                }
            }
        }
    }

    private func row(_ meeting: Meeting, _ now: Date) -> some View {
        let running = !meeting.allDay && meeting.start <= now
        return ToolRow {
            Text(verbatim: meeting.allDay ? "All day" : running ? "Now" : meeting.start.formatted(date: .omitted, time: .shortened))
                .monospacedDigit().foregroundStyle(running ? Ink.text : Ink.dim)
                .frame(width: 60, alignment: .leading)
            Text(verbatim: meeting.title)
            Spacer(minLength: 4)
            if let link = meeting.link {
                Button { feature.join(link) } label: {
                    Label("Join", systemImage: "video.fill").labelStyle(.titleAndIcon).font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 9).frame(height: 22)
                        .background(Capsule().fill(Color(white: 0.27)))
                }
                .buttonStyle(Pressable())
            }
        }
    }
}

func openPrivacy(_ pane: String) {
    URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)").map { _ = NSWorkspace.shared.open($0) }
}

/// Rounded lines one under the other, scrolling when there are more than fit.
struct ToolList<Rows: View>: View {
    @ViewBuilder var rows: Rows

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 6) { rows }.padding(.bottom, 10)
        }
        .mask(EdgeFade(axis: .vertical))
    }
}

struct ToolRow<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 8) { content }
            .font(.system(size: 12, weight: .medium)).lineLimit(1)
            .padding(.leading, 12).padding(.trailing, 6)
            .frame(maxWidth: .infinity, minHeight: 34, maxHeight: 34, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Ink.tile))
    }
}
