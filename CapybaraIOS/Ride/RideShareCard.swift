import SwiftUI
import CapybaraTraining

/// The image to share after a ride (issue #473, mockup "10 · Image for Strava (4:5)"): date,
/// unit and the result in one sentence; the whole ride's average power and heart rate — the
/// figures Strava shows for the same file (issue #482) — duration · distance · work,
/// efficiency with its trend; the trace and the zone bar; a small "Capybara" mark. No name, no
/// location. Rendered once with `ImageRenderer` at 1080 × 1350 and handed to the share sheet
/// only on the rider's tap, so it can go to Photos, Strava or any other app.
struct RideShareCard: View {
    let date: Date
    let name: String
    let headline: String
    let summary: RideAnalysis.Summary
    let comparison: RideAnalysis.Comparison?
    let profile: PowerProfile?

    /// 360 × 450 points × 3 = 1080 × 1350 pixels.
    static let size = CGSize(width: 360, height: 450)
    static let scale: CGFloat = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .capySubhead()
                    .foregroundStyle(CapyTheme.muted)
                Text(name.isEmpty ? String(localized: "Ride") : name)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(CapyTheme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(headline)
                    .font(.system(size: 13))
                    .foregroundStyle(CapyTheme.muted)
                    .lineLimit(2)
            }
            HStack(alignment: .top, spacing: 12) {
                figure(
                    RideSummaryText.watts(summary.avgPower), String(localized: "Avg power"),
                    tint: TargetCorridor.Metric.power.tint
                )
                figure(
                    RideSummaryText.bpm(summary.avgHeartRate), String(localized: "Avg heart rate"),
                    tint: TargetCorridor.Metric.heartRate.tint
                )
                figure(efficiencyText, String(localized: "Efficiency"), tint: CapyTheme.ride)
            }
            Text(verbatim: durationLine)
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(CapyTheme.muted)
            RideTraceView(summary: summary, profile: profile, height: 120, animates: false)
            if !zones.isEmpty {
                RideZoneBar(seconds: zones, animates: false)
            }
            Spacer(minLength: 0)
            HStack {
                Spacer()
                Text(verbatim: "Capybara")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(CapyTheme.accentText)
            }
        }
        .padding(24)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .background(CapyTheme.background)
        .environment(\.colorScheme, .dark)
    }

    /// "1:02:13 · 31.4 km · 512 kJ" — the distance only when the trainer recorded a speed (#479).
    private var durationLine: String {
        var parts = [IOSFormat.stopwatch(summary.durationSeconds)]
        if let distance = summary.distanceMeters { parts.append(RideSummaryText.kilometers(distance)) }
        parts.append(RideSummaryText.kilojoules(summary.kilojoules))
        return parts.joined(separator: " · ")
    }

    /// Power zones when FTP is known, else heart-rate zones.
    private var zones: [Int] {
        summary.powerZoneSeconds.isEmpty ? summary.heartRateZoneSeconds : summary.powerZoneSeconds
    }

    /// "1.42 ↑" against the previous ride of the same unit.
    private var efficiencyText: String {
        guard let efficiency = summary.efficiency else { return "—" }
        let value = String(format: "%.2f", locale: .current, efficiency)
        guard let change = comparison?.efficiency?.change, change != 0 else { return value }
        return value + (change > 0 ? " ↑" : " ↓")
    }

    private func figure(_ value: String, _ title: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: value)
                .font(.system(size: 20, weight: .semibold).monospacedDigit())
                .foregroundStyle(CapyTheme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            HStack(spacing: 4) {
                Circle().fill(tint).frame(width: 6, height: 6)
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(CapyTheme.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
