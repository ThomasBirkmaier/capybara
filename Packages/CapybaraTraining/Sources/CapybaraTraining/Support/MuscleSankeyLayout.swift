import CoreGraphics

/// Pure single-source sankey geometry for the exercise editor's muscle-distribution card (the
/// shell's `MuscleSankey`/`MuscleSankeyView.swift`) — no measuring, so a shell's `Canvas` ribbons
/// and overlaid source card / target labels agree by construction. Targets are evenly stacked
/// over the content height; each ribbon leaves the source edge proportionally and funnels to a
/// thin band centered on its target.
///
/// This is a geometry-only extraction: the package is SwiftUI-free, so `Color`, `Path` and the
/// shell-owned `MuscleLoad` type stay in the shell — this carries only plain numbers in, plain
/// `CGRect`/`CGFloat` band geometry out. The shell zips `ribbons`/`targets` (both in the same
/// order as the `percents` passed in) against its own `[MuscleLoad]` by index to pick up tints
/// and build the `Path`s.
nonisolated public struct MuscleSankeyLayout: Sendable {
    /// Text-size-dependent source/target heights (the shell derives these via `@ScaledMetric` so
    /// the layout grows with Dynamic Type instead of clipping).
    public struct Metrics: Sendable {
        public let sourceHeight: CGFloat
        public let slotHeight: CGFloat

        public init(sourceHeight: CGFloat, slotHeight: CGFloat) {
            self.sourceHeight = sourceHeight
            self.slotHeight = slotHeight
        }
    }

    /// One target label's frame, alongside the percent it was built from (echoed back so the
    /// shell can zip its per-load UI data against the geometry by index without a second pass).
    public struct Target: Sendable {
        public let percent: Double
        public let frame: CGRect
    }

    /// One ribbon's band geometry: the source-edge band's top/thickness, the target-edge band's
    /// top/thickness, and the shared x-coordinates (`startX`/`endX`/the curves' control-point
    /// `midX`) a `Path`'s `addCurve` calls need. Tint and the `Path` itself are the shell's job.
    public struct Ribbon: Sendable {
        public let percent: Double
        public let sourceTop: CGFloat
        public let sourceThickness: CGFloat
        public let targetTop: CGFloat
        public let targetThickness: CGFloat
        public let startX: CGFloat
        public let endX: CGFloat
        public let midX: CGFloat
    }

    private static let sourceWidth: CGFloat = 92
    private static let targetColumnRatio: CGFloat = 0.44
    private static let maxTargetThickness: CGFloat = 18
    private static let minTargetThickness: CGFloat = 4

    public let sourceFrame: CGRect
    public let targets: [Target]
    public let ribbons: [Ribbon]

    /// The view's overall content height: at least tall enough for the source card, otherwise
    /// one `slotHeight` per target (`max(count, 1)` guards a still-valid height with zero
    /// targets).
    public static func height(count: Int, metrics: Metrics) -> CGFloat {
        max(metrics.sourceHeight, CGFloat(max(count, 1)) * metrics.slotHeight)
    }

    /// - Parameters:
    ///   - percents: one share per target, same order as the returned `targets`/`ribbons`.
    ///   - size: the available drawing size (a `GeometryReader` proxy's size in the shell).
    ///   - metrics: the Dynamic-Type-scaled source/target heights.
    public init(percents: [Double], size: CGSize, metrics: Metrics) {
        let height = Self.height(count: percents.count, metrics: metrics)
        let targetWidth = (size.width * Self.targetColumnRatio).rounded()
        let startX = Self.sourceWidth
        let endX = size.width - targetWidth
        let midX = (startX + endX) / 2

        sourceFrame = CGRect(
            x: 0, y: (height - metrics.sourceHeight) / 2,
            width: Self.sourceWidth, height: metrics.sourceHeight
        )

        // Evenly stacked target labels, group centered over the full content height.
        let slot = percents.isEmpty ? height : height / CGFloat(percents.count)
        var targets: [Target] = []
        for (index, percent) in percents.enumerated() {
            let centerY = slot * (CGFloat(index) + 0.5)
            targets.append(Target(percent: percent, frame: CGRect(
                x: endX, y: centerY - metrics.slotHeight / 2,
                width: targetWidth, height: metrics.slotHeight
            )))
        }
        self.targets = targets

        // Source-edge ribbons stacked proportionally by share; target end funnels to a thin band.
        // `max(1, …)` keeps the divisor finite when every percent is zero (a 0/0 NaN would
        // otherwise silently propagate into the shell's `Path`).
        let total = max(1, percents.reduce(0, +))
        var cursorY = sourceFrame.minY
        var ribbons: [Ribbon] = []
        for (index, percent) in percents.enumerated() {
            let sourceThickness = metrics.sourceHeight * CGFloat(percent) / CGFloat(total)
            let sourceTop = cursorY
            cursorY += sourceThickness

            let targetCenter = targets[index].frame.midY
            let targetThickness = max(
                Self.minTargetThickness, min(sourceThickness, Self.maxTargetThickness)
            )
            let targetTop = targetCenter - targetThickness / 2

            ribbons.append(Ribbon(
                percent: percent,
                sourceTop: sourceTop, sourceThickness: sourceThickness,
                targetTop: targetTop, targetThickness: targetThickness,
                startX: startX, endX: endX, midX: midX
            ))
        }
        self.ribbons = ribbons
    }
}
