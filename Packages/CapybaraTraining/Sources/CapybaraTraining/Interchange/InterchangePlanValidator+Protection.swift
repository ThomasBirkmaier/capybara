import Foundation

/// One of the athlete's own ride templates a plan replaces by its id (review M3): the preview
/// shows it old against new, as it shows a changed 1RM factor.
nonisolated public struct InterchangeTemplateReplacement: Equatable, Sendable {
    public var id: String
    public var oldName: String
    public var newName: String
    public var oldSeconds: Int
    public var newSeconds: Int
    /// Planned, not yet started ride days that will ride the new version.
    public var plannedDays: Int

    public init(id: String, oldName: String, newName: String, oldSeconds: Int, newSeconds: Int, plannedDays: Int) {
        self.id = id
        self.oldName = oldName
        self.newName = newName
        self.oldSeconds = oldSeconds
        self.newSeconds = newSeconds
        self.plannedDays = plannedDays
    }
}

/// The checks that keep an import from changing or doubling something unseen (review M3–M5):
/// a replaced own ride template, a block that looks imported already or overlaps one, rides for
/// a coached athlete (strength only), and a ride whose day and week scaling add up beyond the range.
extension InterchangePlanValidator.Run {

    /// Warns for every own template the plan's `rideTemplates` replace and returns them.
    nonisolated mutating func checkReplacedTemplates() -> [InterchangeTemplateReplacement] {
        var replacements: [InterchangeTemplateReplacement] = []
        for template in plan.rideTemplates ?? [] {
            let id = template.id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let own = library.customRideTemplates.first(where: { $0.id == id }),
                  !replacements.contains(where: { $0.id == id }) else { continue }
            let replacement = InterchangeTemplateReplacement(
                id: id, oldName: own.name, newName: template.name,
                oldSeconds: own.totalSeconds, newSeconds: template.totalSeconds,
                plannedDays: library.plannedRideTemplateDays[id] ?? 0
            )
            replacements.append(replacement)
            let days = replacement.plannedDays
            let affected = days == 0
                ? "No planned day uses it yet."
                : "\(days) planned day\(days == 1 ? "" : "s") in your blocks will ride the new version."
            // Issue #856: other segment durations start a new version of the unit.
            let structure = own.segmentSeconds == template.segmentSeconds
                ? ""
                : " Its segments change in number or length, so earlier rides stay a version of their own "
                    + "and aren't compared with the new ones."
            warning(
                .rideTemplateReplaced, InterchangePlanPath.join("rideTemplates", id),
                "Replaces the athlete's own template \"\(own.name)\". \(affected)\(structure)"
            )
        }
        return replacements
    }

    /// Warns when the block looks like one the athlete already has (same name, same first strength
    /// day: probably imported twice) or overlaps one of their blocks.
    nonisolated mutating func checkExistingBlocks() {
        let strengthDays = plan.weeks.flatMap(\.days).filter { !$0.isRide }.map { calendar.startOfDay(for: $0.date) }
        guard let first = strengthDays.min(), let last = strengthDays.max() else { return }
        let name = InterchangePlanLibrary.normalizedName(plan.block.name)
        // Issue #720: the block the plan names to replace isn't a second block on the same days.
        for span in library.blockSpans where plan.replacesBlockId == nil || span.id != plan.replacesBlockId {
            let spanFirst = calendar.startOfDay(for: span.firstDay)
            let spanLast = calendar.startOfDay(for: span.lastDay)
            if InterchangePlanLibrary.normalizedName(span.name) == name, spanFirst == first {
                warning(
                    .blockAlreadyImported, "block",
                    "A block \"\(span.name)\" starting on the same day already exists — "
                        + "was this plan imported before?"
                )
            } else if first <= spanLast, spanFirst <= last {
                let from = InterchangePlanValidator.dayLabel(spanFirst, calendar: calendar)
                let until = InterchangePlanValidator.dayLabel(spanLast, calendar: calendar)
                warning(
                    .blockOverlaps, "block",
                    "The block overlaps \"\(span.name)\" (\(from) – \(until)); both would plan the same days."
                )
            }
        }
    }

    /// A coached athlete gets strength plans only: the guide's rule, enforced (review M5).
    nonisolated mutating func checkCoachedAthleteRides() {
        guard let athlete = library.athlete, athlete.isCoached else { return }
        if !(plan.rideTemplates ?? []).isEmpty {
            error(
                .coachedAthleteRide, "rideTemplates",
                "\(athlete.name) is a coached athlete; their plans hold strength days only, no ride templates."
            )
        }
        for (weekIndex, week) in plan.weeks.enumerated() {
            for day in week.days where day.isRide {
                let path = InterchangePlanPath.join(
                    InterchangePlanValidator.weekName(week, index: weekIndex),
                    InterchangePlanValidator.dayLabel(day.date, calendar: calendar)
                )
                error(
                    .coachedAthleteRide, path,
                    "\(athlete.name) is a coached athlete; their plans hold strength days only, no rides."
                )
            }
        }
    }

    /// The app adds a day's `scalePercent` to its week's `rideScalePercent` and clamps the sum
    /// (`TrainingDay.effectiveRidePlanPercent`); say so instead of clamping silently (review M5).
    nonisolated mutating func checkRideScaleSum(_ session: InterchangeCyclingSession, weekPercent: Int?, path: String) {
        guard session.templateId != nil else { return }
        let range = InterchangeRidePlan.scalePercentRange
        let day = session.scalePercent ?? 0
        let week = weekPercent ?? 0
        guard range.contains(day), range.contains(week) else { return }  // each alone is an error already
        let sum = day + week
        guard !range.contains(sum) else { return }
        let applied = min(range.upperBound, max(range.lowerBound, sum))
        warning(
            .rideScaleClamped, path,
            "scalePercent \(day) plus the week's rideScalePercent \(week) is \(sum); the app rides \(applied) "
                + "(the sum stays within \(range.lowerBound)…\(range.upperBound))."
        )
    }
}
