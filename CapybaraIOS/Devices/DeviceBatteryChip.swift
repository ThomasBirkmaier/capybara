import SwiftUI
import CapybaraTraining

/// Issue #928: one paired device in the ride screens' device row. A ring around the device's
/// symbol shows how full its battery is (the pedals: the left pedal on the left half, the right
/// on the right), coloured green, orange below 25 % and red below 10 %; the percentage shows
/// beside the ring only then. The trainer runs on mains power: its symbol turns green once
/// connected. While a device connects or wasn't found the track is dashed; a level read earlier
/// and not current shows dimmed. A tap opens the names, every level and when it was read.
struct DeviceBatteryChip: View {
    enum Kind: Equatable {
        case role(PairedSensors.Role)
        case shifting
    }

    let kind: Kind
    @Environment(SensorHub.self) private var sensors
    @State private var showsDetails = false

    var body: some View {
        Button {
            showsDetails = true
        } label: {
            HStack(spacing: 6) {
                ring
                if let shown = display?.shownPercent {
                    Text(verbatim: "\(shown.level) %")
                        .font(.capyCaption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(Self.textColor(BatteryBand.of(shown.level)))
                }
            }
            .padding(.leading, CapyTheme.space4)
            .padding(.trailing, display?.shownPercent == nil ? CapyTheme.space4 : CapyTheme.space12)
            .frame(height: 40)
            // Issue #957: the chip shape, `surface` with a hairline, radius 10.
            .capyChipBackground(isSelected: false)
            .frame(minWidth: CapyTheme.minTarget, minHeight: CapyTheme.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.capyPress)
        .accessibilityLabel(Text(accessibilityText))
        .accessibilityHint(Text("Shows the battery levels"))
        .popover(isPresented: $showsDetails) {
            DeviceBatteryDetails(kind: kind)
                .presentationCompactAdaptation(.popover)
        }
    }

    // MARK: State

    private var link: SensorHub.LinkState? {
        switch kind {
        case .role(let role): sensors.links[role]
        case .shifting: nil
        }
    }

    private var display: DeviceBatteryDisplay? {
        switch kind {
        case .role(let role): sensors.battery(of: role)
        case .shifting: sensors.shiftingBattery
        }
    }

    /// The track is dashed while a ride device isn't connected yet (or wasn't found).
    private var isDashed: Bool {
        guard case .role = kind else { return false }
        return link != .connected
    }

    private var isTrainer: Bool { kind == .role(.trainer) }

    // MARK: Ring

    private static let ringSize: CGFloat = 32
    private static let lineWidth: CGFloat = 2.3

    private var ring: some View {
        ZStack {
            Circle()
                .stroke(
                    CapyTheme.ink.opacity(0.14),
                    style: StrokeStyle(lineWidth: Self.lineWidth, dash: isDashed ? [2, 3] : [])
                )
            if let display, !isDashed || display.isStale {
                arcs(display)
                    .opacity(display.isStale ? 0.45 : 1)
            }
            DeviceSymbol(kind: kind)
                .foregroundStyle(symbolColor)
        }
        .frame(width: Self.ringSize, height: Self.ringSize)
        .capyAnimation(CapyTheme.Motion.move, value: display)
    }

    @ViewBuilder
    private func arcs(_ display: DeviceBatteryDisplay) -> some View {
        ForEach(Array(display.cells.enumerated()), id: \.offset) { _, cell in
            let share = CGFloat(cell.level) / 100
            let arc = Circle()
            switch cell.side {
            case nil:
                arc.trim(from: 0, to: share)
                    .stroke(Self.ringColor(BatteryBand.of(cell.level)), style: Self.arcStyle)
                    .rotationEffect(.degrees(-90))
            case .left?:
                // From the bottom up the left side.
                arc.trim(from: 0, to: share / 2)
                    .stroke(Self.ringColor(BatteryBand.of(cell.level)), style: Self.arcStyle)
                    .rotationEffect(.degrees(90))
            case .right?:
                // From the bottom up the right side.
                arc.trim(from: 0, to: share / 2)
                    .stroke(Self.ringColor(BatteryBand.of(cell.level)), style: Self.arcStyle)
                    .rotationEffect(.degrees(90))
                    .scaleEffect(x: -1, y: 1)
            }
        }
    }

    private static let arcStyle = StrokeStyle(lineWidth: lineWidth, lineCap: .round)

    private var symbolColor: Color {
        if isTrainer { return link == .connected ? CapyTheme.success : CapyTheme.muted }
        if let band = display?.band, band != .fine, display?.isStale == false { return Self.ringColor(band) }
        return link == .notFound || isDashed ? CapyTheme.muted : CapyTheme.ink
    }

    // MARK: Colours

    /// Low: the ride's zone-5 orange (yellow is the power's colour on the ride screens).
    static let low = CapyTheme.zone(5)
    /// Low as text: the caution text color (issue #954), ≥ 4.5:1 on every card.
    static let lowText = CapyTheme.cautionText

    static func ringColor(_ band: BatteryBand) -> Color {
        switch band {
        case .fine: CapyTheme.success
        case .low: low
        case .critical: CapyTheme.destructive
        }
    }

    static func textColor(_ band: BatteryBand) -> Color {
        switch band {
        case .fine: CapyTheme.muted
        case .low: lowText
        case .critical: CapyTheme.destructive
        }
    }

    // MARK: VoiceOver

    private var accessibilityText: String {
        let name = DeviceBatteryDetails.title(of: kind, sensors: sensors)
        let state = switch link {
        case .connected: String(localized: "connected")
        case .notFound: String(localized: "not found")
        case .connecting: String(localized: "connecting")
        case nil: ""
        }
        let levels = DeviceBatteryDetails.levelsText(display)
        return [name, state, levels].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// The popover of a device chip: what it is, its name, each level with a bar, and when it was read.
struct DeviceBatteryDetails: View {
    let kind: DeviceBatteryChip.Kind
    @Environment(SensorHub.self) private var sensors

    var body: some View {
        VStack(alignment: .leading, spacing: CapyTheme.space12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.title(of: kind, sensors: sensors))
                    .font(.capyCardTitle)
                    .foregroundStyle(CapyTheme.ink)
                Text(verbatim: deviceLine)
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
            }
            if let display, !display.cells.isEmpty {
                ForEach(Array(display.cells.enumerated()), id: \.offset) { _, cell in
                    levelRow(cell)
                }
            }
            Text(footnote)
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(CapyTheme.space16)
        .frame(width: 250, alignment: .leading)
    }

    private var display: DeviceBatteryDisplay? {
        switch kind {
        case .role(let role): sensors.battery(of: role)
        case .shifting: sensors.shiftingBattery
        }
    }

    private var device: PairedSensors.Device? {
        switch kind {
        case .role(let role): sensors.paired[role]
        case .shifting: sensors.paired.shifting
        }
    }

    private var deviceLine: String {
        let name = device?.name ?? ""
        guard case .role(let role) = kind else { return name }
        let state = switch sensors.links[role] {
        case .connected: String(localized: "connected")
        case .notFound: String(localized: "not found")
        case .connecting: String(localized: "connecting")
        case nil: String(localized: "paired")
        }
        return "\(name) · \(state)"
    }

    private var footnote: String {
        if kind == .role(.trainer) { return String(localized: "Runs on mains power.") }
        guard let display, let readAt = display.readAt else {
            return String(localized: "No battery level read yet.")
        }
        let when = readAt.formatted(.relative(presentation: .named))
        if display.band == .critical { return String(localized: "Charge it now. Read \(when).") }
        if display.band == .low { return String(localized: "Charge it soon. Read \(when).") }
        return String(localized: "Read \(when).")
    }

    private func levelRow(_ cell: DeviceBatteryDisplay.Cell) -> some View {
        let band = BatteryBand.of(cell.level)
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(Self.label(cell.side))
                    .foregroundStyle(CapyTheme.muted)
                Spacer(minLength: 0)
                Text(verbatim: "\(cell.level) %")
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .foregroundStyle(band == .fine ? CapyTheme.ink : DeviceBatteryChip.textColor(band))
            }
            .font(.capyCaption)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous).fill(CapyTheme.surfaceRaised)
                    RoundedRectangle(cornerRadius: 2, style: .continuous).fill(DeviceBatteryChip.ringColor(band))
                        .frame(width: proxy.size.width * CGFloat(cell.level) / 100)
                }
            }
            .frame(height: 4)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    private static func label(_ side: DeviceBatteryDisplay.Side?) -> String {
        switch side {
        case .left?: String(localized: "Left")
        case .right?: String(localized: "Right")
        case nil: String(localized: "Battery")
        }
    }

    static func title(of kind: DeviceBatteryChip.Kind, sensors: SensorHub) -> String {
        switch kind {
        case .role(.powerMeter): sensors.paired.pedalPartner == nil
            ? PairedSensors.Role.powerMeter.title : String(localized: "Pedals")
        case .role(let role): role.title
        case .shifting: String(localized: "Electronic shifting")
        }
    }

    static func levelsText(_ display: DeviceBatteryDisplay?) -> String {
        guard let display else { return "" }
        return display.cells.map { cell in
            switch cell.side {
            case .left?: String(localized: "left \(cell.level) percent")
            case .right?: String(localized: "right \(cell.level) percent")
            case nil: String(localized: "battery \(cell.level) percent")
            }
        }.joined(separator: ", ")
    }
}

/// The device symbols of the chips: the trainer seen from the side, the pedals' power bolt, the
/// strap's heart and the shifting's cassette (largest cog on the left).
struct DeviceSymbol: View {
    let kind: DeviceBatteryChip.Kind

    var body: some View {
        switch kind {
        case .role(.trainer):
            TrainerShape()
                .stroke(style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                .frame(width: 18, height: 18)
        case .role(.powerMeter):
            // A symbol or label sized to its fixed frame, not to the text around it.
            // swiftlint:disable:next fixed_font_size
            Image(systemName: "bolt.fill").font(.system(size: 13, weight: .semibold))
        case .role(.heartRate):
            // A symbol or label sized to its fixed frame, not to the text around it.
            // swiftlint:disable:next fixed_font_size
            Image(systemName: "heart.fill").font(.system(size: 13, weight: .semibold))
        case .shifting:
            CassetteShape()
                .stroke(style: StrokeStyle(lineWidth: 1.9, lineCap: .round))
                .frame(width: 15, height: 15)
        }
    }
}

/// A smart trainer from the cassette side, on a 24-point grid: the flywheel housing with its hub,
/// the arm out to the left, the leg and the feet.
nonisolated private struct TrainerShape: Shape {
    func path(in rect: CGRect) -> Path {
        let unit = min(rect.width, rect.height) / 24
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * unit, y: rect.minY + y * unit)
        }
        var path = Path()
        path.addEllipse(in: CGRect(origin: point(8.8, 1.8), size: CGSize(width: 12.4 * unit, height: 12.4 * unit)))
        path.addEllipse(in: CGRect(origin: point(12.6, 5.6), size: CGSize(width: 4.8 * unit, height: 4.8 * unit)))
        path.move(to: point(3.2, 7.6))
        path.addLine(to: point(8.6, 7.6))
        path.move(to: point(10.6, 12))
        path.addLine(to: point(6.6, 19.4))
        path.move(to: point(8.6, 15.6))
        path.addLine(to: point(13.6, 19.6))
        path.move(to: point(2.5, 20.2))
        path.addLine(to: point(21.5, 20.2))
        return path
    }
}

/// A cassette seen from behind on a 12-point grid: four cogs, the largest on the left.
nonisolated private struct CassetteShape: Shape {
    func path(in rect: CGRect) -> Path {
        let unit = min(rect.width, rect.height) / 12
        var path = Path()
        for (x, top) in [(2.0, 1.0), (4.7, 1.5), (7.4, 2.5), (10.0, 3.5)] {
            path.move(to: CGPoint(x: rect.minX + x * unit, y: rect.minY + top * unit))
            path.addLine(to: CGPoint(x: rect.minX + x * unit, y: rect.minY + (12 - top) * unit))
        }
        return path
    }
}

#if DEBUG || targetEnvironment(simulator)
#Preview {
    HStack(spacing: CapyTheme.space8) {
        DeviceBatteryChip(kind: .role(.trainer))
        DeviceBatteryChip(kind: .role(.powerMeter))
        DeviceBatteryChip(kind: .role(.heartRate))
        DeviceBatteryChip(kind: .shifting)
    }
    .padding()
    .environment(SensorHub(makeBackend: { SimulatedSensorBackend() }))
}
#endif
