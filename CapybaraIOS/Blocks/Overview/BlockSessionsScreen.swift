import SwiftUI
import CapybaraTraining

/// Behind the block page's "Done" tile (issue #980): the sessions week by week, the skipped
/// ones, plan against actual for the strength sets, and the rides. A week opens the block's
/// sessions in the Plan tab (issue #1013).
struct BlockSessionsScreen: View {
    let blockID: UUID

    @Environment(AppRouter.self) private var router
    private var prefs = WeightUnitPreference()

    init(blockID: UUID) {
        self.blockID = blockID
    }

    private var text: BlockOverviewText { BlockOverviewText(unit: prefs.unit) }

    var body: some View {
        BlockReviewReader(blockID: blockID) { block, review in
            BlockPageScroll {
                if review.sessions.strip.weeks.isEmpty {
                    CapyEmptyState.row("No weeks planned yet.", systemImage: "calendar", framed: true)
                } else {
                    weeksCard(review, block: block)
                }
                if !review.sessions.skipped.isEmpty {
                    BlockPageSection(title: "Skipped") {
                        skippedCard(review.sessions.skipped)
                    }
                }
                if !review.adherence.days.isEmpty {
                    CapyCard {
                        PlanActualKPIView(summary: review.adherence)
                    }
                }
                if let ride = review.ride {
                    CapyCard {
                        VStack(alignment: .leading, spacing: CapyTheme.space12) {
                            StatsCardTitle("Bike")
                            CapyTileRow {
                                CapyFigure(title: CountCaption.rides(ride.rides), value: "\(ride.rides)")
                                CapyFigure(
                                    title: String(localized: "Time"),
                                    value: IOSFormat.stopwatch(ride.durationSeconds)
                                )
                                CapyFigure(
                                    title: String(localized: "Work"),
                                    value: RideSummaryText.kilojoules(ride.kilojoules)
                                )
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Done")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func weeksCard(_ review: BlockReview.Review, block: TrainingBlock) -> some View {
        let weeks = review.sessions.strip.weeks
        // Issue #1013: the weeks lead to the sessions themselves, in the Plan tab. Issue #1020:
        // from Progress that switches the tab, so they carry the arrow, and Back from the block
        // there returns here (issue #1147); on a review in Plan itself the tap stays there, with
        // the chevron.
        let switchesTab = router.selectedTab != .planning
        return CapyRowGroup {
            ForEach(Array(weeks.enumerated()), id: \.element.id) { index, week in
                if index > 0 { CapyRowDivider() }
                Button {
                    let athlete = block.profile?.isCoachedAthlete == true ? block.profile?.id : nil
                    router.openBlockSessions(block.id, isClosed: review.isClosed, coachedAthleteID: athlete)
                } label: {
                    weekRow(week, index: index, isClosed: review.isClosed, switchesTab: switchesTab)
                }
                .buttonStyle(.capyPress)
                .accessibilityElement(children: .combine)
                .accessibilityHint(switchesTab ? Text("Shows the sessions in Plan") : Text("Shows the sessions"))
            }
        }
    }

    private func weekRow(
        _ week: BlockWeekStrip.Week, index: Int, isClosed: Bool, switchesTab: Bool
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8) {
            Text(verbatim: text.weekName(week.name, index: index))
                .font(.capyRowTitle)
                .foregroundStyle(CapyTheme.ink)
            if week.isDeload {
                CapyTag(label: String(localized: "Deload"), fill: LoadText.deloadColor)
            }
            if week.isCurrent && !isClosed {
                CapyTag(label: String(localized: "Now"))
            }
            Spacer(minLength: CapyTheme.space8)
            Text(verbatim: text.weekLine(week, isClosed: isClosed))
                .font(.capyRowValue)
                .foregroundStyle(CapyTheme.muted)
                .multilineTextAlignment(.trailing)
            CapyLinkMark(switchesTab: switchesTab)
                .font(.capyCaption.weight(.semibold))
                .foregroundStyle(CapyTheme.faint)
        }
        .capyGroupRow()
        .contentShape(Rectangle())
    }

    private func skippedCard(_ days: [BlockReview.SkippedDay]) -> some View {
        CapyRowGroup {
            ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                if index > 0 { CapyRowDivider(afterBadge: true) }
                HStack(spacing: CapyTheme.space12) {
                    Image(systemName: day.isRide ? "bicycle" : "dumbbell")
                        .font(.capyRowTitle)
                        .foregroundStyle(CapyTheme.muted)
                        .frame(width: CapyTheme.rowSymbol)
                        .accessibilityHidden(true)
                    Text(verbatim: text.skipped(day))
                        .font(.capyRowTitle)
                        .foregroundStyle(CapyTheme.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .capyGroupRow()
                .accessibilityElement(children: .combine)
            }
        }
    }
}
