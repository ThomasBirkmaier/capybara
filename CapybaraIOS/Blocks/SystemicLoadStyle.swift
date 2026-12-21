import SwiftUI
import CapybaraTraining

/// The colors and names the block page's "Load" tile and the detail page share (issues #977,
/// #980). The leading exercises are strength data, told apart only by opacity (design language
/// §2.1); the rest is grey.
enum SystemicLoadStyle {
    static let leadingCount = 3
    private static let opacities: [Double] = [1, 0.72, 0.5]

    static func fill(_ index: Int) -> Color {
        CapyTheme.strength.opacity(opacities.indices.contains(index) ? opacities[index] : 0.4)
    }

    static var restFill: Color { CapyTheme.faint }

    static func restName(_ count: Int) -> String {
        String(localized: "Other (\(count))")
    }

    /// "Shoulders 13.8 … Core 1.2"
    static func spreadText(_ spread: BlockSystemicLoad.MuscleSpread) -> String {
        "\(spread.most.displayName) \(IOSFormat.setsPerWeek(spread.mostHardSets)) … "
            + "\(spread.fewest.displayName) \(IOSFormat.setsPerWeek(spread.fewestHardSets))"
    }
}

/// A 100 % bar split into parts by their value, 2 pt apart, with rounded ends. Decorative: the
/// rows beside it carry the numbers.
struct SystemicLoadBar: View {
    struct Part {
        let value: Double
        let fill: Color
    }

    let parts: [Part]

    private static let gap: CGFloat = 2

    var body: some View {
        GeometryReader { proxy in
            let shown = parts.filter { $0.value > 0 }
            let total = shown.reduce(0) { $0 + $1.value }
            let room = max(0, proxy.size.width - Self.gap * CGFloat(max(0, shown.count - 1)))
            HStack(spacing: Self.gap) {
                ForEach(Array(shown.enumerated()), id: \.offset) { _, part in
                    Rectangle()
                        .fill(part.fill)
                        .frame(width: total > 0 ? room * part.value / total : 0)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .leading)
            .clipShape(Capsule())
        }
        .accessibilityHidden(true)
    }
}
