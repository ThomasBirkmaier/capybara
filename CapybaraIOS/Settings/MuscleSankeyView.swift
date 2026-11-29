import SwiftUI
import CapybaraTraining

// MARK: - Single-source sankey

/// A single-source sankey: the exercise (one source card, left) fanning into weighted ribbons
/// toward its muscle groups (labels, right). Ribbon thickness at the source is proportional to
/// each group's share; it funnels to a thin band at the target label so the flows stay legible
/// even at 90/5/5.
struct MuscleSankey: View {
    let exerciseName: String
    let loads: [MuscleLoad]

    /// Source card / target-row heights scale with Dynamic Type so accessibility sizes get a
    /// taller layout instead of clipping the source/target text. Relative fonts mirror the
    /// source card text (`.caption`) and target label text (`.footnote`) respectively.
    @ScaledMetric(relativeTo: .caption) private var sourceHeight: CGFloat = 104
    @ScaledMetric(relativeTo: .footnote) private var slotHeight: CGFloat = 44

    private var metrics: MuscleSankeyLayout.Metrics {
        MuscleSankeyLayout.Metrics(sourceHeight: sourceHeight, slotHeight: slotHeight)
    }

    var body: some View {
        GeometryReader { proxy in
            let layout = MuscleSankeyLayout(
                percents: loads.map { Double($0.percent) }, size: proxy.size, metrics: metrics
            )
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    for (ribbon, load) in zip(layout.ribbons, loads) {
                        context.fill(
                            ribbonPath(ribbon),
                            with: .linearGradient(
                                Gradient(colors: [
                                    load.group.tint.opacity(0.85), load.group.tint.opacity(0.35)
                                ]),
                                startPoint: CGPoint(x: ribbon.startX, y: 0),
                                endPoint: CGPoint(x: ribbon.endX, y: 0)
                            )
                        )
                    }
                }
                .accessibilityHidden(true)
                sourceCard
                    .frame(width: layout.sourceFrame.width, height: layout.sourceFrame.height)
                    .offset(x: layout.sourceFrame.minX, y: layout.sourceFrame.minY)
                ForEach(Array(zip(layout.targets, loads).enumerated()), id: \.offset) { _, pair in
                    let (target, load) = pair
                    targetLabel(load)
                        .frame(width: target.frame.width, height: target.frame.height,
                               alignment: .leading)
                        .offset(x: target.frame.minX, y: target.frame.minY)
                }
            }
        }
        .frame(height: MuscleSankeyLayout.height(count: loads.count, metrics: metrics))
    }

    /// Builds the ribbon's fill `Path` from the package's pure band geometry — the curve control
    /// points are trivially derived from `midX`, so this stays in the shell alongside `Path`
    /// itself (the package is SwiftUI-free).
    private func ribbonPath(_ ribbon: MuscleSankeyLayout.Ribbon) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: ribbon.startX, y: ribbon.sourceTop))
        path.addCurve(
            to: CGPoint(x: ribbon.endX, y: ribbon.targetTop),
            control1: CGPoint(x: ribbon.midX, y: ribbon.sourceTop),
            control2: CGPoint(x: ribbon.midX, y: ribbon.targetTop)
        )
        path.addLine(to: CGPoint(x: ribbon.endX, y: ribbon.targetTop + ribbon.targetThickness))
        path.addCurve(
            to: CGPoint(x: ribbon.startX, y: ribbon.sourceTop + ribbon.sourceThickness),
            control1: CGPoint(x: ribbon.midX, y: ribbon.targetTop + ribbon.targetThickness),
            control2: CGPoint(x: ribbon.midX, y: ribbon.sourceTop + ribbon.sourceThickness)
        )
        path.closeSubpath()
        return path
    }

    private var sourceCard: some View {
        VStack(spacing: 6) {
            Image(systemName: "figure.strengthtraining.traditional")
                .font(.title2)
                .foregroundStyle(CapyTheme.accent)
            Text(exerciseName.isEmpty ? String(localized: "Exercise") : exerciseName)
                .font(.caption.weight(.medium))
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .multilineTextAlignment(.center)
                .foregroundStyle(.primary)
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            // Rounded on the left, square on the right: the ribbons leave from the card's right
            // edge, so a rounded right side would open an unsightly gap to the sankey strands.
            sourceShape
                .fill(CapyTheme.surfaceRaised)
                .overlay(sourceShape.strokeBorder(CapyTheme.accent.opacity(0.25), lineWidth: 1))
        )
    }

    private var sourceShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: CapyTheme.radiusChip,
            bottomLeadingRadius: CapyTheme.radiusChip,
            bottomTrailingRadius: 0,
            topTrailingRadius: 0,
            style: .continuous
        )
    }

    private func targetLabel(_ load: MuscleLoad) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(load.group.tint)
                .frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 1) {
                Text(load.group.displayName)
                    .font(.footnote.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(verbatim: "\(load.percent) %")
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }
}
