import CoreGraphics

/// Where the island sits on a screen, closed and open. The origin is bottom-left.
public struct IslandGeometry: Equatable {
    public static let pill = CGSize(width: 100, height: 6)
    /// The open shape's width, and its height below the top strip.
    public static let openSize = CGSize(width: 420, height: 150)
    /// The least height of the strip beside the notch.
    static let stripHeight: CGFloat = 24
    /// The open width with a column beside the player.
    public static let wideWidth: CGFloat = 600
    /// The pill grows to this height to hold a sign.
    static let signHeight: CGFloat = 30
    /// Between the signs where there is no notch to go around.
    static let pillGap: CGFloat = 36

    /// Closed: between the notch and a sign, and between the sign and the outer edge.
    public static let innerGap: CGFloat = 5, outerGap: CGFloat = 7
    /// Closed: the progress ring, the artwork inside it, and the artwork without one.
    public static let ringSide: CGFloat = 24, ringedArt: CGFloat = 18, plainArt: CGFloat = 22
    /// Open: the space around the content, and the player's artwork.
    public static let margin: CGFloat = 20, contentTop: CGFloat = 6, contentBottom: CGFloat = 14
    public static let openArt: CGFloat = 56

    public let screen: CGRect
    /// The notch, or nil on a screen without one.
    public let notch: CGSize?

    public init(screen: CGRect, notch: CGSize?) { (self.screen, self.notch) = (screen, notch) }

    /// From what the screen reports: the top inset and the free areas beside the notch.
    public init(screen: CGRect, topInset: CGFloat, leftWidth: CGFloat?, rightWidth: CGFloat?) {
        var notch: CGSize?
        if topInset > 0, let leftWidth, let rightWidth, screen.width > leftWidth + rightWidth {
            notch = CGSize(width: screen.width - leftWidth - rightWidth, height: topInset)
        }
        self.init(screen: screen, notch: notch)
    }

    private func top(_ size: CGSize) -> CGRect {
        CGRect(x: (screen.midX - size.width / 2).rounded(), y: screen.maxY - size.height,
               width: size.width, height: size.height)
    }

    /// What the signs go around.
    public var gap: CGFloat { notch?.width ?? Self.pillGap }

    /// Closed, reaching out this far on each side of the notch.
    public func closed(left: CGFloat = 0, right: CGFloat = 0) -> CGRect {
        guard left > 0 || right > 0 else { return top(notch ?? Self.pill) }
        let size = CGSize(width: gap + left + right, height: max(notch?.height ?? 0, Self.signHeight))
        return CGRect(x: screen.midX - gap / 2 - left, y: screen.maxY - size.height, width: size.width, height: size.height)
    }

    public enum ArtworkPlace: Equatable, Sendable { case left(ring: Bool), right(ring: Bool), open(wide: Bool) }

    /// Where the artwork is, from the middle of the notch and down from the top of
    /// the screen. One picture moves between these as the island opens and closes.
    public func artwork(_ place: ArtworkPlace) -> CGRect {
        func closed(_ side: CGFloat, _ ring: Bool) -> CGRect {
            let size = ring ? Self.ringedArt : Self.plainArt
            let middle = side * (gap / 2 + Self.innerGap + Self.ringSide / 2)
            return CGRect(x: middle - size / 2, y: (max(notch?.height ?? 0, Self.signHeight) - size) / 2,
                          width: size, height: size)
        }
        switch place {
        case .left(let ring): return closed(-1, ring)
        case .right(let ring): return closed(1, ring)
        case .open(let wide):
            return CGRect(x: -open(wide: wide).width / 2 + Self.margin, y: strip + Self.contentTop,
                          width: Self.openArt, height: Self.openArt)
        }
    }

    /// The open shape's top strip, level with the notch: the clock and, beside the
    /// notch, room for small things. The content starts below it.
    public var strip: CGFloat { max(notch?.height ?? 0, Self.stripHeight) }

    public func open(wide: Bool = false) -> CGRect {
        top(CGSize(width: wide ? Self.wideWidth : Self.openSize.width, height: Self.openSize.height + strip))
    }

    /// Room around the open shape for its shadow.
    public static let shadowMargin: CGFloat = 24

    /// The window: always this size, so only the shape inside it moves. It lets
    /// clicks through except over the open shape.
    public var window: CGRect {
        let open = open(wide: true), margin = Self.shadowMargin
        return CGRect(x: open.minX - margin, y: open.minY - margin,
                      width: open.width + 2 * margin, height: open.height + margin)
    }

    /// Whether the pointer is over an area from `closed` or `open`. Closed, only
    /// the notch or pill counts, never the signs beside it. The top edge is in.
    public func isOver(_ point: CGPoint, _ area: CGRect) -> Bool {
        point.x >= area.minX && point.x <= area.maxX && point.y >= area.minY && point.y <= area.maxY
    }
}
