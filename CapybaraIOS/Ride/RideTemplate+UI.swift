import SwiftUI
import CapybaraTraining

extension RideTemplate.Category {
    var title: String {
        switch self {
        case .endurance: return String(localized: "Endurance")
        case .sweetSpot: return String(localized: "Sweet spot")
        case .threshold: return String(localized: "Threshold")
        case .vo2max: return String(localized: "VO2max")
        case .anaerobic: return String(localized: "Anaerobic")
        case .sprint: return String(localized: "Sprint")
        case .test: return String(localized: "Test")
        case .custom: return String(localized: "Own")
        }
    }
}

extension RideTemplate {
    /// "Threshold · 52 min · FTP" — what VoiceOver reads after a library row's name (issue #1000).
    var caption: String {
        var parts = [category.title, RideFormat.minutes(totalSeconds)]
        if let mainReference { parts.append(mainReference.shortTitle) }
        return parts.joined(separator: " · ")
    }
}

extension RelativePowerTarget {
    /// "92–98 % FTP"
    var text: String {
        "\(Int(lowerPercent.rounded()))–\(Int(upperPercent.rounded())) % \(reference.abbreviation)"
    }
}

/// The structure strip of a library ride (issue #463): one bar per segment, width ∝ duration
/// (with a minimum so 10-s sprints stay visible), height ∝ intensity, colour = power zone.
/// Drawn from the relative segments alone, so it needs no profile.
struct RideTemplateStrip: View {
    let template: RideTemplate
    var height: CGFloat = 24
    /// Issue #989: the segment the profile chart reads out; the other bars step back.
    var highlighted: Int?

    /// The gap between two bars: finer when the ride has many segments.
    static func spacing(barCount: Int) -> CGFloat {
        barCount > 40 ? 0.5 : 1.5
    }

    var body: some View {
        let bars = template.strip()
        GeometryReader { proxy in
            let spacing = Self.spacing(barCount: bars.count)
            let usable = max(proxy.size.width - spacing * CGFloat(max(bars.count - 1, 0)), 0)
            HStack(alignment: .bottom, spacing: spacing) {
                ForEach(Array(bars.enumerated()), id: \.offset) { index, bar in
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(RideZoneStyle.color(bar.zone))
                        .frame(width: usable * bar.width, height: proxy.size.height * bar.height)
                        .opacity(RideProfileChartStyle.opacity(index: index, highlighted: highlighted))
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}
