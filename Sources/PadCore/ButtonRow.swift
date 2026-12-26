/// Widths of the top row's buttons, as fractions of the pad.
public enum ButtonRow {
    public static let maxButtons = 8
    /// Widths can be chosen up to this many buttons; more are always equal.
    public static let adjustableUpTo = 3
    public static let minWidth = 0.1

    /// The widths in use: the chosen ones if they fit the count, else equal.
    public static func widths(count: Int, custom: [Double]) -> [Double] {
        if count <= adjustableUpTo, custom.count == count, custom.allSatisfy({ $0 >= minWidth - 1e-9 }),
           abs(custom.reduce(0, +) - 1) < 1e-6 {
            return custom
        }
        return Array(repeating: 1 / Double(max(count, 1)), count: max(count, 0))
    }

    public static func index(at x: Double, widths: [Double]) -> Int? {
        guard !widths.isEmpty else { return nil }
        var right = 0.0
        for (index, width) in widths.enumerated() {
            right += width
            if x < right { return index }
        }
        return widths.count - 1
    }

    /// Moves the divider after button `divider`, keeping both neighbours wide enough.
    public static func moving(divider: Int, to position: Double, in widths: [Double]) -> [Double] {
        guard divider >= 0, divider + 1 < widths.count else { return widths }
        let start = widths[..<divider].reduce(0, +)
        let pair = widths[divider] + widths[divider + 1]
        var result = widths
        result[divider] = min(max(position - start, minWidth), pair - minWidth)
        result[divider + 1] = pair - result[divider]
        return result
    }
}
