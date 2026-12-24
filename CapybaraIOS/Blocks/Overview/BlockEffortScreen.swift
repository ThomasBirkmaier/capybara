import SwiftUI
import CapybaraTraining

/// Behind the block page's "Effort vs. plan" tile (issue #980): logged against planned RPE per
/// week, one line for main lifts with their variations and one for accessories, then per
/// exercise, largest difference first, in the same two groups. From half an RPE point above the
/// plan a figure reads as a warning; its sign always says the direction.
struct BlockEffortScreen: View {
    let blockID: UUID

    @Environment(AppRouter.self) private var router
    private var prefs = WeightUnitPreference()

    init(blockID: UUID) {
        self.blockID = blockID
    }

    private var text: BlockOverviewText { BlockOverviewText(unit: prefs.unit) }

    var body: some View {
        BlockReviewReader(blockID: blockID) { _, review in
            BlockPageScroll {
                let effort = review.effort
                if effort.exercises.isEmpty {
                    CapyEmptyState.row(
                        "RPE vs. plan shows here after the first set with a planned and a logged RPE.",
                        systemImage: "gauge.with.dots.needle.50percent", framed: true
                    )
                } else {
                    weeksCard(effort.weeks)
                    let main = effort.exercises.filter { $0.group == .main }
                    let accessories = effort.exercises.filter { $0.group == .accessory }
                    if !main.isEmpty {
                        BlockPageSection(title: "Main lifts & variations") {
                            exercisesCard(main, blockID: review.blockID)
                        }
                    }
                    if !accessories.isEmpty {
                        BlockPageSection(title: "Accessories") {
                            exercisesCard(accessories, blockID: review.blockID)
                        }
                    }
                }
            }
        }
        .navigationTitle("Effort vs. plan")
        .navigationBarTitleDisplayMode(.inline)
        // #1009: how the figures are made, behind an ⓘ instead of a line under the cards.
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                CapyInfoButton(
                    "How effort is measured",
                    lines: "Logged minus planned RPE, the mean over every rated set. Yellow from +0.5."
                )
            }
        }
    }

    private func weeksCard(_ weeks: [PlanAdherence.WeekRPE]) -> some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space8) {
                StatsCardTitle("RPE vs. plan per week")
                HStack(spacing: CapyTheme.space12) {
                    if weeks.contains(where: { $0.main != nil }) {
                        StatsLegendKey(
                            kind: .trend(band: false), label: String(localized: "Main lifts & variations"),
                            color: WeeklyRPEChart.mainColor
                        )
                    }
                    if weeks.contains(where: { $0.accessory != nil }) {
                        StatsLegendKey(
                            kind: .trend(band: false), label: String(localized: "Accessories"),
                            color: WeeklyRPEChart.accessoryColor
                        )
                    }
                }
                WeeklyRPEChart(weeks: weeks)
                    .frame(height: 160)
            }
        }
    }

    private func exercisesCard(_ exercises: [PlanAdherence.ExerciseRPE], blockID: UUID) -> some View {
        CapyRowGroup {
            ForEach(Array(exercises.enumerated()), id: \.element.id) { index, exercise in
                if index > 0 { CapyRowDivider() }
                Button {
                    router.openBlockPage(.exercise(exercise.id), of: blockID)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space12) {
                        Text(verbatim: exercise.name)
                            .font(.capyRowTitle)
                            .foregroundStyle(CapyTheme.ink)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(verbatim: text.sets(exercise.ratedSets))
                            .font(.capyCaption)
                            .monospacedDigit()
                            .foregroundStyle(CapyTheme.muted)
                        Text(verbatim: text.effort(exercise.rpeDeviation))
                            .font(.capyNum)
                            .foregroundStyle(text.effortColor(exercise.rpeDeviation))
                            .frame(minWidth: 44, alignment: .trailing)
                        CapyRowChevron()
                    }
                    .capyGroupRow()
                }
                .buttonStyle(.capyPress)
                .accessibilityElement(children: .combine)
                .accessibilityHint(Text("Shows the exercise's charts"))
            }
        }
    }
}
