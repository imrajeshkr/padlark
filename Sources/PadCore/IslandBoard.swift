import CoreGraphics

/// One side of the closed island.
public enum SignPart: Equatable, Sendable {
    case symbol(String), text(String), level(Double), countdown(until: Double), bars
    case battery(BatteryLook, String)
    /// What is playing, with its progress around it when it has a length.
    case artwork
    /// A symbol inside a progress ring; time left; both in one, for one side.
    case ring(String, RunningTime), left(RunningTime), ringLeft(RunningTime)

    public static let smallRing: CGFloat = 12, smallGap: CGFloat = 4

    /// The room its content takes. It depends on the longest time that will be
    /// shown, not the current one, so the island is steady while digits change.
    public var width: CGFloat {
        switch self {
        case .symbol: 20
        case .battery: 26
        case .bars: 14
        case .artwork, .ring: IslandGeometry.ringSide
        case .level: 40
        case .countdown: Self.clockWidth(3599)
        case .left(let time): Self.clockWidth(time.total)
        case .ringLeft(let time): Self.smallRing + Self.smallGap + Self.clockWidth(time.total)
        case .text(let text): min(max(text.reduce(0) { $0 + Self.width(of: $1) }, 20), 72).rounded(.up)
        }
    }

    /// Close enough for the island to hug a word.
    private static func width(of character: Character) -> CGFloat {
        switch character {
        case "%", "m", "w", "M", "W": 11
        case " ", "i", "l", "I", "'", ".": 3.8
        default: 7.6
        }
    }

    /// For 12 pt medium digits of equal width.
    public static func clockWidth(_ longest: Double) -> CGFloat {
        clockText(longest).reduce(0) { $0 + ($1 == ":" ? 3.5 : 7.6) }.rounded(.up)
    }
}

/// Something shown beside the notch. Alone it uses both sides; sharing, only `compact`.
public struct Sign: Equatable, Sendable {
    /// Lower comes first.
    public var rank: Int
    public var leading, trailing, compact: SignPart

    public init(rank: Int, leading: SignPart, trailing: SignPart, compact: SignPart? = nil) {
        (self.rank, self.leading, self.trailing, self.compact) = (rank, leading, trailing, compact ?? leading)
    }
}

/// A line in the open island's column of what is relevant now.
public struct NowRow: Equatable, Sendable {
    public enum Detail: Equatable, Sendable { case text(String), countdown(until: Double) }

    public var rank: Int
    public var symbol, title: String
    public var detail: Detail
    /// The symbol of the row's one button.
    public var action: String?
    /// Drawn in place of the symbol.
    public var battery: BatteryLook?

    public init(rank: Int, symbol: String, title: String, detail: Detail, action: String? = nil,
                battery: BatteryLook? = nil) {
        (self.rank, self.symbol, self.title, self.detail, self.action) = (rank, symbol, title, detail, action)
        self.battery = battery
    }
}

/// What the features have put up. The frame knows nothing else about them.
public struct IslandBoard: Equatable, Sendable {
    public static let flashSeconds = 2.0
    public static let maxRows = 3

    private var staying: [String: Sign] = [:]
    private var rowsByFeature: [String: NowRow] = [:]
    private var flashing: (id: String, sign: Sign, until: Double)?

    public init() {}

    public static func == (a: IslandBoard, b: IslandBoard) -> Bool {
        a.staying == b.staying && a.rowsByFeature == b.rowsByFeature && a.flashing?.sign == b.flashing?.sign
    }

    public mutating func stay(_ id: String, _ sign: Sign?) { staying[id] = sign }
    public mutating func row(_ id: String, _ row: NowRow?) { rowsByFeature[id] = row }

    /// Covers whatever stays for a moment. The latest flash wins.
    public mutating func flash(_ id: String, _ sign: Sign, at now: Double) {
        flashing = (id, sign, now + Self.flashSeconds)
    }

    /// Ends a flash whose time is up. A newer one keeps going.
    public mutating func expire(at now: Double) {
        if let flashing, now >= flashing.until - 0.001 { self.flashing = nil }
    }

    public mutating func remove(_ id: String) {
        staying[id] = nil
        rowsByFeature[id] = nil
        if flashing?.id == id { flashing = nil }
    }

    /// What each side shows: a flash, else one thing on both sides, else the first two.
    public var sides: (left: SignPart, right: SignPart)? {
        if let flashing { return (flashing.sign.leading, flashing.sign.trailing) }
        let order = staying.sorted { ($0.value.rank, $0.key) < ($1.value.rank, $1.key) }.map(\.value)
        guard let first = order.first else { return nil }
        return order.count == 1 ? (first.leading, first.trailing) : (first.compact, order[1].compact)
    }

    /// How far the island reaches out on each side of the notch: each hugs its own
    /// content, so neither has a hole in it.
    public var reach: (left: CGFloat, right: CGFloat) {
        let padding = IslandGeometry.innerGap + IslandGeometry.outerGap
        return sides.map { ($0.left.width + padding, $0.right.width + padding) } ?? (0, 0)
    }

    public var rows: [(id: String, row: NowRow)] {
        rowsByFeature.sorted { ($0.value.rank, $0.key) < ($1.value.rank, $1.key) }.prefix(Self.maxRows)
            .map { ($0.key, $0.value) }
    }
}
