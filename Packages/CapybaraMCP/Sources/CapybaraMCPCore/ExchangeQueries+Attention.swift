import CapybaraTraining
import Foundation

/// Issue #1072: what a coach would bring up at the start of a conversation, computed from the
/// export and the notebook so Claude raises it on its own, even when the athlete asks something
/// else. Facts and numbers only, never a verdict or a rule; the athlete enters nothing for it.
extension ExchangeQueries {
    /// One point to raise: its kind, the day it hangs on and one sentence of what is the case and
    /// what to do about it.
    struct AttentionItem: Equatable {
        var kind: String
        var date: Date?
        var text: String
    }

    /// Sessions are looked at this many days back at most; older ones are past talking about.
    static let attentionLookbackDays = 14
    /// How the athlete feels counts as not asked once the newest journal entry on it (or on the
    /// week) is older than this.
    static let wellbeingAskDays = 14
    /// A focus left unchanged this long is worth a question whether it still holds.
    static let focusStaleDays = 112
    /// A sport without a session this long before or in a block that plans it is a gap to ask about.
    static let sportGapDays = 14
    /// A first set at least this far above its planned RPE counts as harder than planned.
    static let harderThanPlannedRPE = 1.0
    /// The list stops at this many points; the rest only as a count.
    static let attentionLimit = 8

    /// The journal kinds whose newest entry says when the athlete was last asked how they feel.
    static let wellbeingKinds = ["wellbeing", "week"]

    /// The athlete's notebook as `export_status` found it.
    public enum Notebook {
        case read(CoachNotes)
        case missing
        /// There is one, but it can't be used now; the reason in words.
        case unreadable(String)

        var notes: CoachNotes? {
            if case .read(let notes) = self { return notes }
            return nil
        }
    }

    /// `export_status` › `attention`: the points in order of weight, at most `attentionLimit`.
    /// `waitingExtension` is the version of a newer extension in the folder.
    public func attention(notebook: Notebook, waitingExtension: String?) -> JSONValue {
        let items = attentionItems(notebook: notebook, waitingExtension: waitingExtension)
        // Every kind keeps its first point, so a cut never hides a whole subject (testing round 2:
        // seven session points hid the only wellbeing one).
        let kindFirsts = Set(items.indices.filter { index in
            !items[..<index].contains { $0.kind == items[index].kind }
        })
        let room = max(Self.attentionLimit - kindFirsts.count, 0)
        var kept = Set(kindFirsts)
        for index in items.indices where !kept.contains(index) && kept.count < kindFirsts.count + room {
            kept.insert(index)
        }
        let shown = items.indices.filter(kept.contains).map { items[$0] }.map { item in
            JSONValue.compact([
                "kind": .string(item.kind),
                "date": item.date.map { dayLabel($0) } ?? .null,
                "text": .string(item.text)
            ])
        }
        let rest = items.indices.filter { !kept.contains($0) }.map { items[$0] }
        var kinds: [(kind: String, count: Int)] = []
        for item in rest {
            if let index = kinds.firstIndex(where: { $0.kind == item.kind }) {
                kinds[index].count += 1
            } else {
                kinds.append((item.kind, 1))
            }
        }
        return .compact([
            "items": .array(Array(shown)),
            "more": .integer(rest.isEmpty ? nil : rest.count),
            // What the cut points are about, so Claude knows whether to ask for them (testing round 1).
            "moreKinds": rest.isEmpty ? .null
                : .string(kinds.map { "\($0.count) \($0.kind)" }.joined(separator: ", "))
        ])
    }

    func attentionItems(notebook: Notebook, waitingExtension: String?) -> [AttentionItem] {
        let notes = notebook.notes
        var items: [AttentionItem] = []
        if let waitingExtension {
            items.append(AttentionItem(
                kind: "extension", date: nil,
                text: "A newer Capybara extension (\(waitingExtension)) waits in Claude Desktop/ of the folder; "
                    + "ask the athlete to install it."
            ))
        }
        items += issueItems(notes)
        // A long break weighs more than any one session in it (review finding 37).
        items += gapItems()
        items += sessionItems(notes)
        items += limitItems(notes)
        items += focusItems()
        items += decisionItems(notes)
        switch notebook {
        case .read:
            items += wellbeingItems(notes)
        case .missing:
            items += wellbeingItems(nil)
            items.append(AttentionItem(
                kind: "notebook", date: nil,
                text: "No notebook yet. Ask about the work week and any complaints, "
                    + "and keep what you learn with update_coach_notes."
            ))
        case .unreadable(let reason):
            // Without the notebook nothing here knows what was already talked about.
            items.append(AttentionItem(
                kind: "notebook", date: nil,
                text: "The notebook can't be read now (\(reason)). Complaints, decisions and the journal "
                    + "are left out here; read coach_notes before planning."
            ))
        }
        return items
    }

    // MARK: - Notebook

    private var today: String { ExchangeDates.day(now, calendar: calendar) }

    private func parsedDay(_ text: String) -> Date? { ExchangeDates.parseDay(text, calendar: calendar) }

    /// Complaints whose re-check day has come, and ones that lapsed lately (named until
    /// `CoachNotes.Rules.lapseDays` after, then they drop out for good).
    private func issueItems(_ notes: CoachNotes?) -> [AttentionItem] {
        guard let notes else { return [] }
        let due = notes.unconfirmedIssues(today: today, calendar: calendar).map { issue in
            AttentionItem(
                kind: "issue", date: parsedDay(issue.recheckDay(calendar: calendar)),
                text: "Complaint \"\(issue.title)\" is due for a re-check. "
                    + "Ask how it is now, then set a new re-check date or resolve it."
            )
        }
        let lapsed = notes.recentlyLapsedIssues(today: today, calendar: calendar).map { issue in
            AttentionItem(
                kind: "issue", date: issue.lapseDay(calendar: calendar).flatMap(parsedDay),
                text: "Complaint \"\(issue.title)\" lapsed without a re-check and no longer counts for planning. "
                    + "Ask once whether it is gone, then resolve it or note it again."
            )
        }
        return due + lapsed
    }

    private func decisionItems(_ notes: CoachNotes?) -> [AttentionItem] {
        guard let notes else { return [] }
        return notes.decisions.filter { $0.isOpenInPlan && !$0.hasEnded(today: today) }.map { decision in
            AttentionItem(
                kind: "decision", date: parsedDay(decision.date),
                text: "Decision \"\(decision.title)\" is noted but in no plan yet. "
                    + "Offer the revision or week plan that carries it."
            )
        }
    }

    private func wellbeingItems(_ notes: CoachNotes?) -> [AttentionItem] {
        // Only while training goes on: someone on a long break isn't asked every conversation.
        guard trainsNow else { return [] }
        let newest = Self.wellbeingKinds.compactMap { notes?.latestJournalDay(kind: $0) }.max()
        if let newest, let day = parsedDay(newest), days(from: day, to: now) < Self.wellbeingAskDays {
            return []
        }
        let since = newest.map { "Last asked on \($0)." } ?? "Not asked yet."
        return [AttentionItem(
            kind: "wellbeing", date: newest.flatMap(parsedDay),
            text: "\(since) Ask in one question how the athlete is doing (sleep, stress, drive) "
                + "and note the answer in the journal."
        )]
    }

    // MARK: - Focus

    private func focusItems() -> [AttentionItem] {
        guard let section = data.context.focus else { return [] }
        guard let current = section.current else {
            return [AttentionItem(
                kind: "focus", date: nil,
                text: "No focus set. Propose one from focus › figures (per main lift and the bike), "
                    + "save it only after the athlete's go."
            )]
        }
        // Issue #1146: a focus that begins on a later day counts from that day.
        let since = max(current.appliedAt, current.focus.from ?? current.appliedAt)
        let age = days(from: since, to: now)
        guard age >= Self.focusStaleDays else { return [] }
        return [AttentionItem(
            kind: "focus", date: since,
            text: "The focus is unchanged for \(age / 7) weeks. Ask whether it still holds."
        )]
    }

    // MARK: - Sessions

    /// Sessions of the last `attentionLookbackDays` worth talking about, newest first: skipped,
    /// past their day and not logged, started and not finished, on a weekday the block doesn't
    /// train on, or off their plan. The days that passed with nothing logged share one point, so a
    /// break doesn't fill the list (review finding 37). A day the journal names (`dayId`), or one on
    /// or before the newest weekly entry, is already talked about.
    private func sessionItems(_ notes: CoachNotes?) -> [AttentionItem] {
        let start = daysBefore(Self.attentionLookbackDays)
        let named = Set((notes?.journal ?? []).compactMap { $0.dayId?.uppercased() })
        let weekReviewed = notes?.latestJournalDay(kind: "week").flatMap(parsedDay)
        var open: [PlacedDay] = []
        var items: [AttentionItem] = []
        for placed in countedDays.reversed() {
            let day = placed.day
            let past = day.status == .planned ? day.date < calendar.startOfDay(for: now) : day.date <= now
            guard day.date >= start, past, !named.contains(day.id.uuidString.uppercased()) else { continue }
            if let weekReviewed, day.date <= weekReviewed { continue }
            if isMissed(placed), importedOnDay(of: day) == nil {
                open.append(placed)
                continue
            }
            let findings = sessionFindings(placed)
            guard !findings.isEmpty else { continue }
            items.append(AttentionItem(
                kind: "session", date: day.date,
                text: "\(sessionName(day)) on \(weekdayName(calendar.component(.weekday, from: day.date))) "
                    + "\(dayText(day.date)): " + findings.joined(separator: "; ")
                    + ". Ask what happened (session_review has the numbers) and note it in the journal."
            ))
        }
        guard let newest = open.first else { return items }
        let list = open.reversed().map { placed in
            "\(weekdayName(calendar.component(.weekday, from: placed.day.date))) \(dayText(placed.day.date)) "
                + sessionName(placed.day)
        }
        let missed = AttentionItem(
            kind: "session", date: newest.day.date,
            text: (open.count == 1 ? "One session passed" : "\(open.count) sessions passed")
                + " with nothing logged: " + list.joined(separator: ", ")
                + ". Ask once whether they were trained without the app or left out; "
                + "a forgotten log can still be entered in the app."
        )
        let position = items.firstIndex { ($0.date ?? .distantPast) < newest.day.date } ?? items.endIndex
        items.insert(missed, at: position)
        return items
    }

    func sessionName(_ day: ExchangeData.Day) -> String {
        ExchangeData.isRide(day) ? day.cycling?.name ?? "Ride" : "Strength day"
    }

    /// What sets the day apart from its plan, in short phrases; empty for a day that went as
    /// planned, and for a planned day whose day hasn't passed (review finding 32).
    func sessionFindings(_ placed: PlacedDay) -> [String] {
        let day = placed.day
        if day.status == .skipped { return ["skipped"] }
        var findings: [String] = []
        if day.status == .planned {
            guard hasRecordedSets(day) else {
                guard day.date < calendar.startOfDay(for: now) else { return [] }
                let imported = importedOnDay(of: day).map { activity in
                    "; an imported \(activity.sport) that day"
                        + (activity.row.string("name").map { " (\($0))" } ?? "")
                } ?? ""
                return ["its day passed and nothing is logged" + imported]
            }
            findings.append("started, not finished")
        }
        if !ExchangeData.isRide(day), outsideTrainingWeekdays(placed) {
            findings.append("trained on a day outside the block's training weekdays")
        }
        if ExchangeData.isRide(day) {
            findings += day.cycling.flatMap(InterchangeRideDigest.init).map { rideFindings($0, day: day) } ?? []
        } else {
            findings += (day.exercises ?? []).flatMap(slotFindings)
        }
        return findings
    }

    /// Whether a strength day lies outside its block's training weekdays, while those weekdays
    /// still describe the block: once week plans moved most of its strength days elsewhere, the
    /// field is out of date and says nothing (testing round 1).
    private func outsideTrainingWeekdays(_ placed: PlacedDay) -> Bool {
        let weekdays = placed.block.trainingWeekdays
        let weekday = calendar.component(.weekday, from: placed.day.date)
        guard !weekdays.isEmpty, !weekdays.contains(weekday) else { return false }
        return trainingWeekdaysHold(placed.block)
    }

    /// Whether a block's training weekdays still describe it: at least
    /// `trainingWeekdaysHoldShare` of its strength days lie on them.
    func trainingWeekdaysHold(_ block: ExchangeData.Block) -> Bool {
        let weekdays = block.trainingWeekdays
        let strength = block.cycles.flatMap(\.days).filter { !ExchangeData.isRide($0) }
        guard !weekdays.isEmpty, !strength.isEmpty else { return true }
        let onThem = strength.filter { weekdays.contains(calendar.component(.weekday, from: $0.date)) }.count
        return Double(onThem) >= Double(strength.count) * Self.trainingWeekdaysHoldShare
    }

    /// The weekdays a block's strength days actually lie on (Apple numbering, 1 = Sunday), most
    /// used first; for a block whose training weekdays no longer hold (testing round 2).
    func strengthWeekdays(_ block: ExchangeData.Block) -> [Int] {
        var counts: [Int: Int] = [:]
        for day in block.cycles.flatMap(\.days) where !ExchangeData.isRide(day) {
            counts[calendar.component(.weekday, from: day.date), default: 0] += 1
        }
        return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
    }

    /// The share of a block's strength days that must lie on its training weekdays for a day off
    /// them to be worth a word.
    static let trainingWeekdaysHoldShare = 0.8

    /// An imported activity of the day's sport on its calendar day (review finding mcp 4c).
    func importedOnDay(of day: ExchangeData.Day) -> ExchangeData.Activity? {
        let rideSports = [ActivitySport.ride.rawValue, ActivitySport.indoorRide.rawValue]
        return data.activities.first { activity in
            calendar.isDate(activity.start, inSameDayAs: day.date)
                && rideSports.contains(activity.sport) == ExchangeData.isRide(day)
        }
    }

    private func slotFindings(_ slot: ExchangeData.Slot) -> [String] {
        let name = data.exerciseName(ExchangeData.performedExerciseId(slot)) ?? slot.name ?? "an exercise"
        let planned = data.plannedSets(slot)
        let done = data.loggedSets(slot).filter { ExchangeData.isPerformed($0) }
        var findings: [String] = []
        if let swapped = slot.loggedExerciseId, swapped != slot.exerciseId,
           let plannedName = data.exerciseName(slot.exerciseId) {
            findings.append("\(name) instead of \(plannedName)")
        }
        guard !planned.isEmpty else { return findings }
        if done.isEmpty { return findings + ["\(name) left out"] }
        if done.count < planned.count {
            findings.append("\(name) \(done.count) of \(planned.count) sets"
                + (slot.status == .skipped ? ", then skipped" : ""))
        }
        let deltas = Self.rpeDeltas(planned: planned, done: done)
        // An app before fatigue over the sets planned every set at the same kg, so the RPE climbs
        // by about `rpeRisePerSet` a set as planned (testing round 2): only a rise beyond that counts.
        let allowance = data.knowsSetFatigue ? 0 : Self.rpeRisePerSet * Double(max(deltas.count - 1, 0))
        if let first = deltas.first, first >= Self.harderThanPlannedRPE {
            findings.append("\(name) first set RPE \(Self.signed(first)) over plan")
        } else if let last = deltas.last, let first = deltas.first, deltas.count > 1,
                  last - first - allowance >= Self.rpeDriftFinding, last - allowance >= Self.harderThanPlannedRPE {
            findings.append("\(name) RPE rose to \(Self.signed(last)) over plan by the last set"
                + (allowance > 0 ? " (\(Self.plain(allowance)) of it the fatigue over the sets)" : ""))
        }
        if deltas.count == done.count, let easiest = deltas.max(), easiest <= -Self.easierThanPlannedRPE {
            findings.append("\(name) every set RPE \(Self.signed(easiest)) or more under plan")
        }
        let short = done.filter { set in
            let plan = Self.plannedRow(for: set, in: planned)
            guard let plan, !plan.flag("amrap"), let target = plan.int("reps"), target > 0,
                  let reps = set.int("reps"), (plan.double("durationSeconds") ?? 0) == 0 else { return false }
            return reps < target
        }
        if !short.isEmpty { findings.append("\(name) reps under plan in \(short.count) of \(done.count) sets") }
        return findings
    }

    /// How much the RPE climbs per set at the same kg (the athletes' logs behind #1091: +0.52), the
    /// rise an export without fatigue over the sets leaves out of its plan.
    static let rpeRisePerSet = 0.5
    /// A set at least this much further above its plan than the first counts as a drift.
    static let rpeDriftFinding = 1.0
    /// Every set at least this far under its planned RPE counts as easier than planned.
    static let easierThanPlannedRPE = 1.5

    /// The planned row a logged set answers: the row of its `setIndex`, else the first.
    static func plannedRow(for set: ExchangeData.Row, in planned: [ExchangeData.Row]) -> ExchangeData.Row? {
        let index = set.int("setIndex") ?? 0
        return planned.indices.contains(index) ? planned[index] : planned.first
    }

    /// Per performed set with an RPE against a planned RPE, the logged minus the planned RPE.
    static func rpeDeltas(planned: [ExchangeData.Row], done: [ExchangeData.Row]) -> [Double] {
        done.compactMap { set in
            guard let rpe = set.double("rpe"), let plannedRPE = plannedRow(for: set, in: planned)?.double("rpe"),
                  plannedRPE > 0 else { return nil }
            return rpe - plannedRPE
        }
    }

    /// The first performed set's RPE minus the planned RPE of the same set; nil without both.
    static func firstSetRPEDelta(planned: [ExchangeData.Row], done: [ExchangeData.Row]) -> Double? {
        guard let first = firstWorkSet(planned: planned, done: done), let rpe = first.double("rpe") else { return nil }
        guard let plannedRPE = plannedRow(for: first, in: planned)?.double("rpe") else { return nil }
        return rpe - plannedRPE
    }

    /// The first done set whose planned row carries an RPE: a lighter row before it (issue #1117)
    /// has no plan to be read against.
    static func firstWorkSet(planned: [ExchangeData.Row], done: [ExchangeData.Row]) -> ExchangeData.Row? {
        done.first { (plannedRow(for: $0, in: planned)?.double("rpe") ?? 0) > 0 }
    }

    /// A ride's RPE from this on counts as all-out.
    static let allOutRPE = 9.5
    /// A work interval below this share of its target power fell short. Issue #1140: an
    /// interval ridden in ERG falls short only when it is also under `RideAnalysis.inTargetShare`
    /// in target. The trainer takes 3–5 s to ramp up, which pulls a 30-second interval's mean
    /// down by several percent; the app's in-target count leaves that ramp out (#1059).
    static let shortIntervalShare = 0.95
    /// Below this share in target a ride ridden wholly in ERG is worth a word; above it the
    /// trainer's lag at each interval's start explains the gap.
    static let ergInTargetFinding = 0.8

    private func rideFindings(_ digest: InterchangeRideDigest, day: ExchangeData.Day) -> [String] {
        var findings: [String] = []
        let result = day.cycling?.result
        if let percent = result?.scaling?.overallPercent, percent < 0 {
            findings.append("turned down \(percent) %")
        }
        if digest.brakeWatts < 0 { findings.append("heart-rate brake \(digest.brakeWatts) W") }
        if let moved = Self.effortsByHand(digest) { findings.append("efforts moved by hand: \(moved)") }
        if digest.skippedSegments > 0 { findings.append("\(digest.skippedSegments) segments skipped") }
        let done = digest.intervals.filter(\.isDone)
        let short = done.filter { interval in
            guard let target = interval.targetWatts, target > 0, let power = interval.avgPower else { return false }
            guard power < Double(target) * Self.shortIntervalShare else { return false }
            guard interval.modeUsed == .erg, let share = interval.inTarget else { return true }
            return share < RideAnalysis.inTargetShare
        }
        if !short.isEmpty {
            // Two measures, named apart (testing round 2): average power against the target, and
            // the app's count of intervals in the target band (`intervalsInTarget`).
            findings.append("\(short.count) of \(done.count) intervals averaged under "
                + "\(Int(Self.shortIntervalShare * 100)) % of their target power "
                + "(\(digest.intervalsInTarget) of \(digest.intervalCount) in target by the app's count)")
        }
        let allERG = !done.isEmpty && done.allSatisfy { $0.modeUsed == .erg }
        if let share = digest.inTarget, share < RideAnalysis.inTargetShare,
           !allERG || share < Self.ergInTargetFinding {
            findings.append("\(Int((share * 100).rounded())) % in target")
        }
        if let rpe = result?.rpe, rpe >= Self.allOutRPE {
            findings.append("RPE \(Self.plain(rpe)) after the ride")
        }
        return findings
    }

    /// A number as written: whole without decimals, else one decimal.
    static func plain(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }

    static func signed(_ value: Double) -> String {
        let text = value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
        return value > 0 ? "+" + text : text
    }

    // MARK: - Gaps

    /// Per sport: no session for `sportGapDays` or more while the running block, or one that
    /// starts within that many days, plans it.
    private func gapItems() -> [AttentionItem] {
        let horizon = now.addingTimeInterval(Double(Self.sportGapDays) * 86_400)
        let upcoming = countedDays.filter { $0.day.status == .planned && $0.day.date >= calendar.startOfDay(for: now) }
            .filter { $0.day.date <= horizon || $0.block.status == .active }
        var items: [AttentionItem] = []
        for ride in [false, true] {
            guard let next = upcoming.first(where: { ExchangeData.isRide($0.day) == ride }) else { continue }
            // Before the first session ever there is no break to ask about.
            guard let last = lastSession(ride: ride) else { continue }
            let gap = days(from: last, to: now)
            guard gap >= Self.sportGapDays else { continue }
            let sport = ride ? "ride" : "strength session"
            let since = "No \(sport) for \(gap) days (last on \(dayText(last)))"
            items.append(AttentionItem(
                kind: "gap", date: last,
                text: "\(since); \(next.block.name) plans the next on \(dayText(next.day.date)). "
                    + "Ask whether it was a break; after more than four weeks plan the comeback (topic injury)."
            ))
        }
        return items
    }

    /// The newest performed session of the sport: a logged day, and for rides an imported one too.
    private func lastSession(ride: Bool) -> Date? {
        let logged = countedDays.last { placed in
            placed.day.status == .completed && ExchangeData.isRide(placed.day) == ride && placed.day.date <= now
        }?.day.date
        guard ride else { return logged }
        let rideSports = [ActivitySport.ride.rawValue, ActivitySport.indoorRide.rawValue]
        let imported = data.activities.last { rideSports.contains($0.sport) && $0.start <= now }?.start
        return [logged, imported].compactMap { $0 }.max()
    }

    /// The start of the calendar day `days` days before today: counted in days, not seconds, so a
    /// clock change in between moves it by no hour (review CR22).
    private func daysBefore(_ days: Int) -> Date {
        let today = calendar.startOfDay(for: now)
        return calendar.date(byAdding: .day, value: -days, to: today) ?? today
    }

    /// Whether the athlete trains now: a session, logged or imported, in the last `wellbeingAskDays`.
    /// A block left running through a long break doesn't count.
    private var trainsNow: Bool {
        let start = daysBefore(Self.wellbeingAskDays)
        let logged = placedDays.contains { $0.day.status == .completed && $0.day.date >= start && $0.day.date <= now }
        return logged || data.activities.contains { $0.start >= start && $0.start <= now }
    }

    /// Whole calendar days from `start` to `end`.
    func days(from start: Date, to end: Date) -> Int {
        let from = calendar.startOfDay(for: start)
        return calendar.dateComponents([.day], from: from, to: calendar.startOfDay(for: end)).day ?? 0
    }

    func dayText(_ date: Date) -> String { ExchangeDates.day(date, calendar: calendar) }
}
