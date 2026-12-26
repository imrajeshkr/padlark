import Foundation

/// A calendar event, with only what the island shows.
public struct Meeting: Equatable, Identifiable, Sendable {
    public let id, title: String
    public let start, end: Date
    public let allDay: Bool
    public let link: URL?

    public init(id: String, title: String, start: Date, end: Date, allDay: Bool = false, link: URL? = nil) {
        (self.id, self.title, self.start, self.end, self.allDay, self.link) = (id, title, start, end, allDay, link)
    }
}

/// What to show of the coming events, and when that next changes, so that one
/// wake-up at a time is enough.
public struct MeetingPlan: Equatable, Sendable {
    /// Seconds before the start: the row, then the sign. After it: the sign, then the row.
    static let rowBefore = 3600.0, signBefore = 600.0, signAfter = 120.0, rowAfter = 600.0

    public let meetings: [Meeting]

    public init(_ meetings: [Meeting] = []) {
        self.meetings = meetings.sorted { ($0.allDay ? 1 : 0, $0.start, $0.end, $0.id) < ($1.allDay ? 1 : 0, $1.start, $1.end, $1.id) }
    }

    private func first(at now: Date, before: Double, after: Double) -> Meeting? {
        meetings.first {
            !$0.allDay && now >= $0.start - before && now < min($0.start + after, max($0.end, $0.start + Self.signAfter))
        }
    }

    /// The meeting beside the notch.
    public func sign(at now: Date) -> Meeting? { first(at: now, before: Self.signBefore, after: Self.signAfter) }

    /// The meeting in the Now view: the sign's while there is one.
    public func row(at now: Date) -> Meeting? {
        sign(at: now) ?? first(at: now, before: Self.rowBefore, after: Self.rowAfter)
    }

    /// Whole minutes until the start, or nil when it is further off than the sign.
    /// 0 once it has started.
    public static func minutes(to meeting: Meeting, at now: Date) -> Int? {
        let left = meeting.start.timeIntervalSince(now)
        return left > signBefore ? nil : max(Int((left / 60).rounded(.up)), 0)
    }

    public func nextChange(after now: Date) -> Date? {
        meetings.lazy.filter { !$0.allDay }.flatMap { meeting -> [Date] in
            let minutes = stride(from: Self.signBefore, through: 0, by: -60).map { meeting.start - $0 }
            return [meeting.start - Self.rowBefore] + minutes
                + [meeting.start + Self.signAfter, meeting.start + Self.rowAfter, meeting.end]
        }
        .filter { $0 > now }.min()
    }

    /// Today's events that are not over, those with a time first.
    public func remaining(at now: Date, calendar: Calendar = .current) -> [Meeting] {
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        return meetings.filter { $0.end > now && $0.start < tomorrow }
    }
}

/// Finds the address to join a meeting at. Only https, and only known services:
/// an event's other links are not for joining.
public enum MeetingLink {
    private static let hosts = ["zoom.us", "zoomgov.com", "meet.google.com", "teams.microsoft.com", "teams.live.com",
                                "teams.cloud.microsoft", "webex.com", "whereby.com", "meet.jit.si", "meet.goto.com",
                                "gotomeet.me", "facetime.apple.com", "chime.aws", "around.co", "bluejeans.com"]

    /// The event's own address first, then its place, then its notes.
    public static func find(url: URL?, location: String?, notes: String?) -> URL? {
        for text in [url?.absoluteString, location, notes] {
            if let text, let link = first(in: text) { return link }
        }
        return nil
    }

    static func first(in text: String) -> URL? {
        // Notes may be HTML, so quotes and angle brackets end an address too.
        guard let pattern = try? NSRegularExpression(pattern: #"https://[^\s<>"'\\\)\]]+"#, options: .caseInsensitive) else { return nil }
        let matches = pattern.matches(in: text, range: NSRange(text.startIndex..., in: text))
        return matches.lazy.compactMap { match -> URL? in
            guard let range = Range(match.range, in: text) else { return nil }
            let found = text[range].replacingOccurrences(of: "&amp;", with: "&")
                .trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!"))
            return URL(string: found).flatMap { isMeeting($0) ? $0 : nil }
        }.first
    }

    public static func isMeeting(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, let host = url.host()?.lowercased(),
              url.path().count > 1 else { return false }
        return hosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }
}
