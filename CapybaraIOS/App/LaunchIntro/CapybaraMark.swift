import SwiftUI

/// The app icon's capybara line as SwiftUI shapes (issue #641), for the launch intro. Every shape
/// maps `CapybaraMarkGeometry.viewBox` onto the largest centred square of its rect, so shapes
/// stacked in one frame line up and a gradient over that frame runs across the whole mark.
private nonisolated struct MarkMapping {
    let scale: CGFloat
    let origin: CGPoint

    init(_ rect: CGRect) {
        let box = CapybaraMarkGeometry.viewBox
        scale = min(rect.width, rect.height) / box.width
        origin = CGPoint(
            x: rect.midX - box.midX * scale,
            y: rect.midY - box.midY * scale
        )
    }

    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: origin.x + x * scale, y: origin.y + y * scale)
    }

    func point(_ vertex: CGPoint) -> CGPoint { point(vertex.x, vertex.y) }
}

/// The open outline, from the first bar's foot round the body to the third bar's foot. Drawn in
/// with `.trim(from: 0, to:)`.
nonisolated struct CapybaraOutlineShape: Shape {
    func path(in rect: CGRect) -> Path {
        let map = MarkMapping(rect)
        var path = Path()
        let runs = [CapybaraMarkGeometry.back, CapybaraMarkGeometry.ear, CapybaraMarkGeometry.head]
        for run in runs {
            let points = run.map { map.point($0.0, $0.1) }
            guard let first = points.first else { continue }
            // Each run starts where the previous one ended (a sharp corner), so only the very
            // first needs a move.
            if path.isEmpty { path.move(to: first) } else { path.addLine(to: first) }
            Self.addCatmullRom(points, to: &path)
        }
        return path
    }

    /// A smooth curve through `points` (uniform Catmull–Rom as cubic Béziers), ends clamped.
    private static func addCatmullRom(_ points: [CGPoint], to path: inout Path) {
        let last = points.count - 1
        guard last > 0 else { return }
        for index in 0..<last {
            let before = points[max(index - 1, 0)]
            let from = points[index]
            let next = points[index + 1]
            let after = points[min(index + 2, last)]
            path.addCurve(
                to: next,
                control1: CGPoint(x: from.x + (next.x - before.x) / 6, y: from.y + (next.y - before.y) / 6),
                control2: CGPoint(x: next.x - (after.x - from.x) / 6, y: next.y - (after.y - from.y) / 6)
            )
        }
    }
}

/// The closed eye.
nonisolated struct CapybaraEyeShape: Shape {
    func path(in rect: CGRect) -> Path {
        let map = MarkMapping(rect)
        var path = Path()
        path.move(to: map.point(CapybaraMarkGeometry.eyeStart))
        path.addQuadCurve(
            to: map.point(CapybaraMarkGeometry.eyeEnd),
            control: map.point(CapybaraMarkGeometry.eyeControl)
        )
        return path
    }
}

/// The nose, a turned ellipse; filled, not stroked.
nonisolated struct CapybaraNoseShape: Shape {
    func path(in rect: CGRect) -> Path {
        let map = MarkMapping(rect)
        let radii = CapybaraMarkGeometry.noseRadii
        let ellipse = Path(ellipseIn: CGRect(
            x: -radii.width * map.scale, y: -radii.height * map.scale,
            width: 2 * radii.width * map.scale, height: 2 * radii.height * map.scale
        ))
        let center = map.point(CapybaraMarkGeometry.noseCenter)
        let transform = CGAffineTransform(rotationAngle: CGFloat(CapybaraMarkGeometry.noseDegrees) * .pi / 180)
            .concatenating(CGAffineTransform(translationX: center.x, y: center.y))
        return ellipse.applying(transform)
    }
}

/// One bar growing out of the ground line. `progress` (0…1) is the share of its full height and
/// animates as the path itself, so the line keeps its width while the bar grows (no scale).
/// Bars two and three start with the short stroke from the previous bar's foot, as in the icon.
nonisolated struct CapybaraBarShape: Shape {
    let index: Int
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let bars = CapybaraMarkGeometry.bars
        guard bars.indices.contains(index) else { return Path() }
        let bar = bars[index]
        let base = CapybaraMarkGeometry.baseline
        // A spring may overshoot a little; the height follows it, but never below the ground.
        let height = max(0, (base - bar.top) * progress)
        guard height > 1 else { return Path() }
        let map = MarkMapping(rect)
        let top = base - height
        let radius = min(CapybaraMarkGeometry.barCornerRadius, height / 2, (bar.right - bar.left) / 2)
        var path = Path()
        if index > 0 {
            path.move(to: map.point(bars[index - 1].right, base))
            path.addLine(to: map.point(bar.left, base))
        } else {
            path.move(to: map.point(bar.left, base))
        }
        path.addLine(to: map.point(bar.left, top + radius))
        path.addQuadCurve(to: map.point(bar.left + radius, top), control: map.point(bar.left, top))
        path.addLine(to: map.point(bar.right - radius, top))
        path.addQuadCurve(to: map.point(bar.right, top + radius), control: map.point(bar.right, top))
        path.addLine(to: map.point(bar.right, base))
        return path
    }
}

/// The whole mark in one frame: outline drawn to `outline`, bars at `bars[i]` of their height,
/// eye and nose at `face` opacity, in the icon's blue → purple → pink gradient.
struct CapybaraMark: View {
    var outline: CGFloat = 1
    var bars: [CGFloat] = [1, 1, 1]
    var face: Double = 1

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let style = StrokeStyle(
                lineWidth: CapybaraMarkGeometry.lineWidth * side / CapybaraMarkGeometry.viewBox.width,
                lineCap: .round, lineJoin: .round
            )
            ZStack {
                CapybaraOutlineShape()
                    .trim(from: 0, to: outline)
                    .stroke(Self.gradient, style: style)
                ForEach(0..<CapybaraMarkGeometry.bars.count, id: \.self) { index in
                    CapybaraBarShape(index: index, progress: bars.indices.contains(index) ? bars[index] : 1)
                        .stroke(Self.gradient, style: style)
                }
                ZStack {
                    CapybaraEyeShape().stroke(Self.gradient, style: style)
                    CapybaraNoseShape().fill(Self.gradient)
                }
                .opacity(face)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        // Dark mode: the icon's soft neon glow. Light mode: none.
        .shadow(color: colorScheme == .dark ? CapyTheme.accent.opacity(0.6) : .clear, radius: 6)
    }

    /// The icon's gradient, bottom left to top right over the mark's frame.
    private static let gradient = LinearGradient(
        colors: [CapyTheme.introBlue, CapyTheme.accent, CapyTheme.accentAlt],
        // The icon's gradient axis (190, 860) → (840, 230) in the grid, relative to the view box.
        startPoint: UnitPoint(x: 40.0 / 730, y: 685.0 / 730),
        endPoint: UnitPoint(x: 690.0 / 730, y: 55.0 / 730)
    )
}
