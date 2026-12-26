import PadCore
import SwiftUI

/// The one battery picture: an outline filled to the real level, with a bolt while
/// plugged in. Green only while charging or full.
struct BatteryIcon: View {
    let look: BatteryLook
    let label: String
    var height: CGFloat = 11

    var body: some View {
        let width = height * 2, line = max(height / 11, 1)
        let level = CGFloat(min(max(look.percent, 0), 100)) / 100
        let outline = RoundedRectangle(cornerRadius: height * 0.3, style: .continuous)
        HStack(spacing: line) {
            ZStack {
                outline.stroke(Color(white: 0.92, opacity: 0.55), lineWidth: line)
                RoundedRectangle(cornerRadius: height * 0.16, style: .continuous)
                    .fill(look.green ? Color(nsColor: .systemGreen) : Color(white: 0.92))
                    .frame(width: (width - 4 * line) * level)
                    .frame(width: width - 4 * line, alignment: .leading)
                    .padding(.vertical, 2 * line)
            }
            .frame(width: width, height: height)
            // Over the outline, so the glyph never changes its size.
            .overlay {
                if look.bolt {
                    // A dark halo keeps it clear over the fill and the empty part.
                    let rim = max(line * 0.8, 0.8)
                    Image(systemName: "bolt.fill").font(.system(size: height * 0.85, weight: .black))
                        .foregroundStyle(Color(white: 0.98))
                        .shadow(color: .black, radius: rim / 2).shadow(color: .black, radius: rim / 2)
                        .shadow(color: .black, radius: rim / 2)
                }
            }
            Capsule().fill(Color(white: 0.92, opacity: 0.55)).frame(width: 1.5 * line, height: height * 0.4)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }
}
