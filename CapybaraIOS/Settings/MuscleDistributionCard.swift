import SwiftUI
import CapybaraTraining

/// One editable muscle-load row. Percent is an integer 5…100 in 5-point steps; the rows must
/// add up to exactly 100 % (or the list be empty = unassigned) before the exercise can be saved.
struct MuscleLoad: Identifiable {
    let id = UUID()
    var group: MuscleGroup
    var percent: Int
}

/// The exercise editor's muscle-distribution card (design "Exercise Sankey"): a single-source
/// sankey — the exercise on the left fanning into weighted ribbons toward its muscle groups on
/// the right — over the editable share rows. Both sankey and rows span the full card width. Each
/// row is a full-width slider: drag the bar to set its share in 5 % steps, swipe the row left to
/// remove the group. A hard stop keeps the running total at 100 % — a share can only grow into
/// the headroom another share frees up. The header total turns green once the shares reach
/// 100 %. Draws every share in `MuscleGroup.tint`, the strength color: a share is strength data,
/// and each row and ribbon carries its group's name.
struct MuscleDistributionCard: View {
    let exerciseName: String
    @Binding var loads: [MuscleLoad]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var sum: Int { loads.reduce(0) { $0 + $1.percent } }
    private var isComplete: Bool { sum == 100 }

    var body: some View {
        CapyCard {
            VStack(alignment: .leading, spacing: 16) {
                header
                if !loads.isEmpty {
                    MuscleSankey(exerciseName: exerciseName, loads: loads)
                    rows
                }
                addButton
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center) {
            HStack(spacing: 6) {
                Text("Muscle distribution")
                    .font(.capyCardTitle)
                    .foregroundStyle(CapyTheme.ink)
                Image(systemName: "info.circle")
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
            }
            Spacer()
            if !loads.isEmpty {
                VStack(alignment: .trailing, spacing: 1) {
                    Text(verbatim: "\(sum) %")
                        .font(.capyNum)
                        .foregroundStyle(isComplete ? CapyTheme.success : CapyTheme.cautionText)
                    Text("Total")
                        .font(.caption2)
                        .foregroundStyle(CapyTheme.muted)
                }
                .capyNumericText(value: Double(sum))
                .capyAnimation(CapyTheme.Motion.tap, value: sum)
            }
        }
    }

    // MARK: - Rows

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach($loads) { $row in
                if row.id != loads.first?.id {
                    Rectangle()
                        .fill(CapyTheme.separator)
                        .frame(height: CapyTheme.hairlineWidth)
                }
                MuscleLoadRow(
                    row: $row,
                    available: availableGroups(for: row),
                    maxPercent: maxPercent(for: row),
                    onRemove: { remove(row) }
                )
            }
        }
    }

    private var addButton: some View {
        Group {
            if loads.count < MuscleGroup.allCases.count {
                Button(action: addLoad) {
                    HStack(spacing: 10) {
                        Image(systemName: "plus.circle.fill")
                            .font(.title3)
                            .foregroundStyle(CapyTheme.accentText)
                        Text("Add muscle group")
                            .font(.capyLabel.weight(.medium))
                            .foregroundStyle(CapyTheme.accentText)
                        Spacer()
                    }
                    .padding(.vertical, CapyTheme.space8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.capyPress)
            }
        }
    }

    // MARK: - Editing

    /// Groups still selectable in `row`'s menu: everything not already used by another row
    /// (plus `row`'s own current group so it stays selectable).
    private func availableGroups(for row: MuscleLoad) -> [MuscleGroup] {
        let usedElsewhere = Set(loads.filter { $0.id != row.id }.map(\.group))
        return MuscleGroup.allCases.filter { !usedElsewhere.contains($0) }
    }

    /// Hard stop for `row`: the highest share it may reach is 100 % minus everything the other
    /// rows already claim — so the running total can never exceed 100 %. To push a share past
    /// this ceiling the user must first free headroom by lowering another share.
    private func maxPercent(for row: MuscleLoad) -> Int {
        100 - (sum - row.percent)
    }

    /// Appends a row for the first unused group, pre-filling the remaining percent to 100 %
    /// so the common flows (one group at 100 %, or 70/30, 55/30/15…) land on a valid sum.
    /// Review S12: at 100 % already the new row takes its 5 % from the largest share, so the sum
    /// stays 100 % and the new row keeps the 5 % floor (it used to get a ceiling of 0 %).
    private func addLoad() {
        let used = Set(loads.map(\.group))
        guard let next = MuscleGroup.allCases.first(where: { !used.contains($0) }) else { return }
        let remaining = 100 - sum
        if remaining < 5 {
            guard let largest = loads.indices.max(by: { loads[$0].percent < loads[$1].percent }),
                  loads[largest].percent - (5 - remaining) >= 5 else { return }
            withAnimation(reduceMotion ? nil : CapyTheme.Motion.tap) {
                loads[largest].percent -= 5 - remaining
                loads.append(MuscleLoad(group: next, percent: 5))
            }
            return
        }
        withAnimation(reduceMotion ? nil : CapyTheme.Motion.tap) {
            loads.append(MuscleLoad(group: next, percent: min(100, remaining)))
        }
    }

    private func remove(_ row: MuscleLoad) {
        withAnimation(reduceMotion ? nil : CapyTheme.Motion.tap) {
            loads.removeAll { $0.id == row.id }
        }
    }
}

// MARK: - Row

/// A full-width slider row. One `simultaneousGesture` (so the List still scrolls vertically)
/// decides on the first horizontal move, by where the drag began, whether it is a slider scrub
/// (started on the bar → set the share in 5 % steps, capped at `maxPercent`) or a swipe-to-remove
/// (started anywhere else → follow the finger, delete past the threshold).
private struct MuscleLoadRow: View {
    @Binding var row: MuscleLoad
    let available: [MuscleGroup]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let maxPercent: Int
    let onRemove: () -> Void

    private enum DragMode { case scrub, swipe, scroll }

    @State private var offsetX: CGFloat = 0
    @State private var barFrame: CGRect = .zero
    @State private var rowWidth: CGFloat = 0
    @State private var mode: DragMode?
    @State private var stepFeedback = 0

    private var tint: Color { row.group.tint }
    private let swipeThreshold: CGFloat = 88

    var body: some View {
        ZStack(alignment: .trailing) {
            Image(systemName: "trash.fill")
                .font(.title3)
                .foregroundStyle(CapyTheme.destructive)
                .padding(.horizontal, CapyTheme.space12)
                .opacity(offsetX < -12 ? 1 : 0)
            content
                .background(CapyTheme.surface)
                .offset(x: offsetX)
        }
        .coordinateSpace(.named(row.id))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { rowWidth = $0 }
        .simultaneousGesture(drag)
        .capyHaptic(.formStep, trigger: stepFeedback)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                groupMenu
                Spacer(minLength: 8)
                Text(verbatim: "\(row.percent) %")
                    .font(.capyLabel.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(CapyTheme.ink)
                    .capyNumericText(value: Double(row.percent))
                    .capyAnimation(CapyTheme.Motion.tap, value: row.percent)
            }
            MuscleShareSlider(tint: tint, fraction: Double(row.percent) / 100)
                .onGeometryChange(for: CGRect.self) { [space = row.id] proxy in
                    proxy.frame(in: .named(space))
                } action: { barFrame = $0 }
                // Review L38: the share is set by dragging; VoiceOver and Switch Control adjust it
                // in the same 5 % steps, and remove the row by name.
                .accessibilityElement()
                .accessibilityLabel(Text(row.group.displayName))
                .accessibilityValue(Text(verbatim: "\(row.percent) %"))
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: step(by: 5)
                    case .decrement: step(by: -5)
                    @unknown default: break
                    }
                }
                .accessibilityAction(named: Text("Remove"), onRemove)
        }
        .padding(.vertical, CapyTheme.space12)
        .contentShape(Rectangle())
    }

    /// One 5 % step for VoiceOver, within the same bounds as the drag.
    private func step(by delta: Int) {
        let target = min(maxPercent, max(5, row.percent + delta))
        guard target != row.percent else { return }
        row.percent = target
        stepFeedback += 1
    }

    private var groupMenu: some View {
        Menu {
            Picker("Muscle group", selection: $row.group) {
                ForEach(available, id: \.self) { group in
                    Label(group.displayName, systemImage: group.symbolName).tag(group)
                }
            }
            Divider()
            Button(role: .destructive, action: onRemove) {
                Label("Remove", systemImage: "trash")
            }
        } label: {
            HStack(spacing: 5) {
                // Issue #957: the label in ink, its color only in the slider; a group's color
                // isn't a text color.
                Text(row.group.displayName)
                    .font(.capyLabel.weight(.semibold))
                    .foregroundStyle(CapyTheme.ink)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.capyMicro.weight(.semibold))
                    .foregroundStyle(CapyTheme.faint)
            }
        }
    }

    // MARK: Gesture

    private var drag: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .named(row.id))
            .onChanged { value in
                if mode == nil {
                    guard abs(value.translation.width) > abs(value.translation.height) else {
                        mode = .scroll
                        return
                    }
                    mode = barFrame.contains(value.startLocation) ? .scrub : .swipe
                }
                switch mode {
                case .scrub: scrub(toX: value.location.x)
                case .swipe: offsetX = max(min(0, value.translation.width), -rowWidth)
                case .scroll, .none: break
                }
            }
            .onEnded { value in
                defer { mode = nil }
                guard mode == .swipe else { return }
                if value.translation.width < -swipeThreshold {
                    withAnimation(reduceMotion ? nil : CapyTheme.Motion.tap) { offsetX = -rowWidth }
                    onRemove()
                } else {
                    withAnimation(reduceMotion ? nil : CapyTheme.Motion.move) { offsetX = 0 }
                }
            }
    }

    /// Maps a finger x-position on the bar to a share snapped to the nearest 5 %, floored at
    /// 5 % and capped at `maxPercent` (the hard stop). Emits a selection tick on every change.
    private func scrub(toX x: CGFloat) {
        guard barFrame.width > 0 else { return }
        let fraction = (x - barFrame.minX) / barFrame.width
        let stepped = (Double(fraction) * 100 / 5).rounded() * 5
        let target = min(maxPercent, max(5, Int(stepped.rounded())))
        if target != row.percent {
            row.percent = target
            stepFeedback += 1
        }
    }
}

// MARK: - Slider bar

/// A full-width slider: a track, a flat fill to `fraction` of the width in the group's tint,
/// and a draggable thumb pinned at the fill's end. Display only — the row owns the drag gesture.
private struct MuscleShareSlider: View {
    let tint: Color
    let fraction: Double

    private static let trackRadius: CGFloat = 4

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let clamped = min(1, max(0, fraction))
            let fillWidth = max(10, width * clamped)
            let thumbX = min(max(fillWidth - 11, 0), width - 22)
            ZStack(alignment: .leading) {
                // Issue #957: a flat track at the tag radius instead of a capsule.
                RoundedRectangle(cornerRadius: Self.trackRadius, style: .continuous)
                    .fill(CapyTheme.surfaceRaised)
                    .frame(height: 10)
                RoundedRectangle(cornerRadius: Self.trackRadius, style: .continuous)
                    .fill(tint)
                    .frame(width: fillWidth, height: 10)
                // Issue #956: flat, no shadow; the tinted ring sets the thumb off the track.
                Circle()
                    .fill(CapyTheme.surface)
                    .overlay(Circle().strokeBorder(tint, lineWidth: 3))
                    .frame(width: 22, height: 22)
                    .offset(x: thumbX)
            }
            .frame(maxHeight: .infinity, alignment: .center)
            .capyAnimation(CapyTheme.Motion.tap, value: fraction)
        }
        .frame(height: 26)
    }
}
