import SwiftUI
import CapybaraTraining

/// The live ride's interval card (issue #957, mockup "Live ride", variant E): the segment's name
/// and "Interval x of n", the countdown as the hero number with ERG | Free beside it, the
/// interval's progress as a flat bar in the ride color, the next segment, and the whole ride's
/// profile in the ride intensities. Flat on the card surface, no gradient. Issue #961: at an
/// interval change the card advances instead of being rebuilt: the segment's name and the next
/// line push up, "Interval x of n" rolls over, all in the one spring (a fade under Reduce Motion).
struct RideIntervalCard: View {
    let segments: [RideSegment]
    let position: RideTimeline.Position
    /// The mode the trainer is in for the running segment (planned or overridden).
    let mode: RideSegment.Mode
    /// The segment's name, or "Paused".
    let title: String
    /// Issue #936: the heart-rate hold steers this segment.
    let holdSteers: Bool
    /// A trainer is paired and the ride runs, so the mode can be switched.
    let showsModeControl: Bool
    /// The zones of the profile strip.
    var profile: PowerProfile?
    let onMode: (RideSegment.Mode) -> Void

    @ScaledMetric(relativeTo: .largeTitle) private var heroSize: CGFloat = RideTypography.heroSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let segment = segments[position.index]
        let next = position.index + 1 < segments.count ? segments[position.index + 1] : nil
        let isLastSeconds = position.remaining <= 5
        let planOffset = segments.startOffsets[position.index] + Int(position.intoSegment)
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space8) {
                header
                HStack(alignment: .center) {
                    Text(RideFormat.clock(Int(position.remaining.rounded(.up))))
                        .font(.capyHero(size: heroSize))
                        .foregroundStyle(isLastSeconds ? CapyTheme.cautionText : CapyTheme.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        // Rolls down each second and, at an interval change, up to the new length.
                        .capyNumericText(value: position.remaining.rounded(.up))
                        .animation(reduceMotion ? nil : CapyTheme.Motion.tap, value: position.remaining)
                    Spacer(minLength: CapyTheme.space8)
                    if showsModeControl {
                        RideModeControl(mode: mode, ergEnabled: segment.ergTarget != nil, onSelect: onMode)
                    } else {
                        // Without a trainer there is nothing to switch; the planned mode is a label.
                        CapyTag(label: segment.mode == .erg
                            ? String(localized: "ERG \(segment.ergTarget ?? 0)")
                            : String(localized: "Free"))
                    }
                }
                RideProgressBar(fraction: segment.seconds > 0 ? position.intoSegment / Double(segment.seconds) : 1)
                if let next {
                    advancing {
                        Text(verbatim: RideHoldText.nextLine(next))
                            .font(.capyCaption)
                            .foregroundStyle(CapyTheme.muted)
                            .lineLimit(1)
                    }
                }
                ViewThatFits(in: .vertical) {
                    RideProfileStrip(segments: segments, progress: planOffset, height: 24, profile: profile)
                        .padding(.top, CapyTheme.space4)
                    EmptyView()
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var header: some View {
        HStack(spacing: CapyTheme.space8) {
            advancing {
                Text(title)
                    .font(.capyLabel.weight(.semibold))
                    .foregroundStyle(CapyTheme.ink)
                    .lineLimit(1)
            }
            if holdSteers {
                Text(RideHoldText.heartTinted(String(localized: "♥ HR hold"), color: CapyTheme.muted))
                    .font(.capyCaption.weight(.medium))
            }
            Spacer(minLength: CapyTheme.space8)
            Text("Interval \(position.index + 1) of \(segments.count)")
                .font(.capyLabel)
                .foregroundStyle(CapyTheme.muted)
                .lineLimit(1)
                .capyNumericText(value: Double(position.index))
                .animation(intervalAnimation, value: position.index)
        }
    }

    /// The one spring, or a short fade under Reduce Motion.
    private var intervalAnimation: Animation {
        CapyTheme.Motion.move(reduceMotion: reduceMotion)
    }

    /// Issue #961: `content` belongs to the running interval: at an interval change the old one
    /// leaves upward while the new one pushes in from below, overlaid so the line never doubles.
    private func advancing<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ZStack(alignment: .leading) {
            content()
                .id(position.index)
                .transition(.capyAdvance(reduceMotion: reduceMotion))
        }
        .clipped()
        .animation(intervalAnimation, value: position.index)
    }
}

/// The interval's progress (issue #957): a flat 6 pt bar in the ride color on a raised track.
struct RideProgressBar: View {
    let fraction: Double

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                shape.fill(CapyTheme.surfaceRaised)
                shape
                    .fill(CapyTheme.ride)
                    .frame(width: proxy.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

/// ERG | Free (spec §7) as a segmented control inside a card (design language §4, issue #957):
/// a `surfaceRaised` track at radius 10, the chosen segment `surface` at radius 8 with its label
/// in `ink`, semibold; the other `muted`.
struct RideModeControl: View {
    let mode: RideSegment.Mode
    /// ERG needs a power target.
    var ergEnabled = true
    var height: CGFloat = CapyTheme.minTarget
    let onSelect: (RideSegment.Mode) -> Void

    private static let inset: CGFloat = 2

    var body: some View {
        HStack(spacing: 0) {
            segment(String(localized: "ERG"), selected: mode == .erg) { onSelect(.erg) }
                .disabled(!ergEnabled)
            segment(String(localized: "Free"), selected: mode == .free) { onSelect(.free) }
        }
        .padding(Self.inset)
        .frame(height: height)
        .background(
            RoundedRectangle(cornerRadius: CapyTheme.radiusChip, style: .continuous)
                .fill(CapyTheme.surfaceRaised)
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Trainer mode"))
    }

    private var segmentShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: CapyTheme.radiusSegment, style: .continuous)
    }

    private func segment(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.capyLabel.weight(selected ? .semibold : .medium))
                .foregroundStyle(selected ? CapyTheme.ink : CapyTheme.muted)
                .padding(.horizontal, CapyTheme.space16)
                .frame(maxHeight: .infinity)
                .background(segmentShape.fill(selected ? CapyTheme.surface : .clear))
                .contentShape(segmentShape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Pause, Skip, Save and Finish at the live ride's foot (spec §7, issue #957): tinted buttons, the
/// label in `accentText` on the `tint` wash, 52 pt tall, side by side.
struct RideActionButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.capyCardTitle)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(isEnabled ? CapyTheme.accentText : CapyTheme.muted)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(isEnabled ? CapyTheme.tint : CapyTheme.surfaceRaised, in: CapyTheme.controlShape)
                .contentShape(CapyTheme.controlShape)
        }
        .buttonStyle(.plain)
    }
}

/// The buttons of the quiet bars above the live ride's actions (form hint, brake, hold, undo;
/// issue #957): the in-card button shape at a full tap target. `prominent` takes the `tint` wash
/// with its label in `accentText`, the other sits on `surfaceRaised` in `ink`.
struct RideBarButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: CapyTheme.radiusControlInCard, style: .continuous)
        configuration.label
            .font(.capyLabel.weight(.semibold))
            .foregroundStyle(prominent ? CapyTheme.accentText : CapyTheme.ink)
            .padding(.horizontal, CapyTheme.space16)
            .frame(minHeight: CapyTheme.minTarget)
            .background(prominent ? CapyTheme.tint : CapyTheme.surfaceRaised, in: shape)
            .contentShape(shape)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

extension View {
    /// A quiet bar above the live ride's actions (issue #957): a card with its text 16 pt in.
    func rideBarBackground(_ fill: Color = CapyTheme.surface) -> some View {
        padding(.leading, CapyTheme.cardPadding)
            .padding(.trailing, CapyTheme.space8)
            .padding(.vertical, CapyTheme.space8)
            .capyCardBackground(fill)
    }
}
