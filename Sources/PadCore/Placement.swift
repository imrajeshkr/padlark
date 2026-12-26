import CoreGraphics
import Foundation

public enum IndicatorMode: String, Codable, CaseIterable, Sendable { case indicator, fullPad, none }
public enum IndicatorPosition: String, Codable, CaseIterable, Sendable { case bottom, pointer }

/// Where a panel goes on the screen holding the pointer: low in the middle, or
/// below and right of the pointer, always fully on screen.
public func panelOrigin(size: CGSize, position: IndicatorPosition, pointer: CGPoint, screen: CGRect) -> CGPoint {
    switch position {
    case .bottom:
        return CGPoint(x: screen.midX - size.width / 2, y: screen.minY + 80)
    case .pointer:
        let gap = 20.0
        // Flip to the other side of the pointer when there is no room.
        let x = pointer.x + gap + size.width <= screen.maxX ? pointer.x + gap : pointer.x - gap - size.width
        let y = pointer.y - gap - size.height >= screen.minY ? pointer.y - gap - size.height : pointer.y + gap
        return CGPoint(x: min(max(x, screen.minX), screen.maxX - size.width),
                       y: min(max(y, screen.minY), screen.maxY - size.height))
    }
}

/// The size in points that draws the trackpad life-size on a screen, shrunk to
/// fit if need be. Nil when either physical size is unknown.
public func lifeSize(padMM: CGSize, screenMM: CGSize, screenPoints: CGSize) -> CGSize? {
    guard padMM.width > 0, padMM.height > 0, screenMM.width > 0, screenPoints.width > 0 else { return nil }
    let perMM = screenPoints.width / screenMM.width
    let size = CGSize(width: padMM.width * perMM, height: padMM.height * perMM)
    let fit = min(1, 0.9 * screenPoints.width / size.width, 0.9 * screenPoints.height / size.height)
    return CGSize(width: (size.width * fit).rounded(), height: (size.height * fit).rounded())
}
