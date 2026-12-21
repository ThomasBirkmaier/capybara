import SwiftUI
import CapybaraTraining

/// The head of every page of a day (issue #1032), as the ride day had it first: "Mon 21 Dec ·
/// Ride" in `muted` (with the block's week between: "Mon 21 Dec · W2 · Strength"), the day's
/// name in the tab title's size, and chips with its key figures. A planned strength day, a trained
/// one, a ride and an imported activity all open with it, so a day looks the same wherever it is
/// opened. `accessory` sits at the end of the date line (the date picker that moves a planned
/// day, Reopen on a finished one).
struct DayPageHeader<Accessory: View>: View {
    let date: Date
    /// "Ride", "Strength", the sport of an imported activity.
    let kind: String
    /// The week of the block the day belongs to ("W2", "Deload"), nil outside a block.
    var week: String?
    let title: String
    var chips: [String] = []
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        VStack(alignment: .leading, spacing: CapyTheme.cardGap) {
            VStack(alignment: .leading, spacing: CapyTheme.space4) {
                HStack {
                    Text(verbatim: [DayPageHeader.dateLine(date), week, kind]
                        .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.capyLabel.weight(.medium))
                        .foregroundStyle(CapyTheme.muted)
                    Spacer(minLength: CapyTheme.space8)
                    accessory()
                }
                Text(verbatim: title)
                    .font(.capyTabTitle)
                    .foregroundStyle(CapyTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            .padding(.top, CapyTheme.space8)

            if !chips.isEmpty {
                CapyFlow(spacing: CapyTheme.space8) {
                    ForEach(chips.indices, id: \.self) { index in
                        CapyChip(label: chips[index])
                    }
                }
            }
        }
    }

    /// "Mon 21 Dec", with the year for a day of another year ("Thu 21 Dec 2023").
    static func dateLine(_ date: Date, now: Date = Date()) -> String {
        let style = Date.FormatStyle.dateTime.weekday(.abbreviated).day().month(.abbreviated)
        let calendar = Calendar.current
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        return date.formatted(sameYear ? style : style.year())
    }
}

extension DayPageHeader where Accessory == EmptyView {
    init(date: Date, kind: String, week: String? = nil, title: String, chips: [String] = []) {
        self.init(date: date, kind: kind, week: week, title: title, chips: chips, accessory: { EmptyView() })
    }
}

// MARK: - Strength days

extension DayHeading.StrengthName {
    /// "Squat · Bench Press", "Squat · Bench Press · Deadlift +2", "Strength".
    var text: String {
        switch self {
        case let .lifts(names, more):
            let joined = names.joined(separator: " · ")
            return more > 0 ? "\(joined) +\(more)" : joined
        case .strength:
            return String(localized: "Strength")
        }
    }
}

extension DayHeading.StrengthFigures {
    /// "5 exercises", "18 sets", "4.2 t", "Done".
    func chips(unit: UnitSystem) -> [String] {
        var chips = [
            exercises == 1 ? String(localized: "1 exercise") : String(localized: "\(exercises) exercises"),
            sets == 1 ? String(localized: "1 set") : String(localized: "\(sets) sets")
        ]
        if let tonnage {
            chips.append("\(IOSFormat.tonnage(tonnage, unit: unit)) \(unit.unitLabel)")
        }
        switch outcome {
        case .done: chips.append(String(localized: "Done"))
        case .skipped: chips.append(String(localized: "Skipped"))
        case nil: break
        }
        return chips
    }
}
