import Foundation

/// A colour picked from the screen, in sRGB.
public struct PickedColor: Codable, Hashable, Sendable {
    public enum Format: String, Codable, CaseIterable, Sendable { case hex = "HEX", rgb = "RGB", hsl = "HSL" }

    public var red, green, blue: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8) { (self.red, self.green, self.blue) = (red, green, blue) }

    /// From components of 0 to 1; anything outside is brought in.
    public init(srgb red: Double, _ green: Double, _ blue: Double) {
        func byte(_ value: Double) -> UInt8 { value.isFinite ? UInt8((min(max(value, 0), 1) * 255).rounded()) : 0 }
        self.init(red: byte(red), green: byte(green), blue: byte(blue))
    }

    public func text(_ format: Format) -> String {
        switch format {
        case .hex: return String(format: "#%02X%02X%02X", Int(red), Int(green), Int(blue))
        case .rgb: return "rgb(\(red), \(green), \(blue))"
        case .hsl:
            let hsl = hsl
            return "hsl(\(hsl.hue), \(hsl.saturation)%, \(hsl.lightness)%)"
        }
    }

    /// Whole degrees and percent.
    public var hsl: (hue: Int, saturation: Int, lightness: Int) {
        let r = Double(red) / 255, g = Double(green) / 255, b = Double(blue) / 255
        let high = max(r, g, b), low = min(r, g, b), spread = high - low, light = (high + low) / 2
        guard spread > 0 else { return (0, 0, Int((light * 100).rounded())) }
        let sixth = high == r ? (g - b) / spread : high == g ? (b - r) / spread + 2 : (r - g) / spread + 4
        let hue = Int((sixth * 60).rounded())
        return ((hue + 360) % 360, Int((spread / (1 - abs(2 * light - 1)) * 100).rounded()), Int((light * 100).rounded()))
    }
}

/// The latest picks, newest first, without repeats.
public struct ColorBook: Codable, Equatable, Sendable {
    public static let limit = 12

    public private(set) var colors: [PickedColor] = []
    /// The format last copied, which the next pick is copied in.
    public var format = PickedColor.Format.hex

    public init() {}

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        colors = Array(try values.decode([PickedColor].self, forKey: .colors).prefix(Self.limit))
        format = (try? values.decode(PickedColor.Format.self, forKey: .format)) ?? .hex
    }

    public mutating func add(_ color: PickedColor) {
        colors = Array(([color] + colors.filter { $0 != color }).prefix(Self.limit))
    }

    public mutating func remove(_ color: PickedColor) { colors.removeAll { $0 == color } }
    public mutating func clear() { colors = [] }
}
