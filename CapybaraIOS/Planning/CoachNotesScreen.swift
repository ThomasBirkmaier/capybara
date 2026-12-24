import SwiftUI
import CapybaraTraining

/// "Coach notes" (issue #662): the notebook Claude keeps about an athlete, as a page made for
/// reading — what matters today on top (complaints, the work week, agreements), then the
/// decisions with their reasons, preferences and past complaints, and (issue #1073) the coach's
/// journal. Read-only: the notebook changes in the conversation with Claude, never here. "Changed"
/// marks what was edited since the page was last opened. Entries that stopped counting (a complaint
/// past its recheck, an agreement or decision past its end) are shown as such, by the same rules
/// the extension reads them with (`CoachNotes+Currency`).
struct CoachNotesScreen: View {
    /// `nil` for the own profile, else a coached athlete's.
    let profileID: UUID?

    @Environment(CoachNotesStore.self) private var store
    /// When the page was opened before this visit — frozen on appear, so the marks stay while
    /// the athlete reads even though opening the page counts as having seen it.
    @State private var seenBefore: Date?
    @State private var hasAppeared = false

    var body: some View {
        ScrollView {
            if let notes = store.notes(for: profileID) {
                VStack(alignment: .leading, spacing: CapyTheme.cardGap) {
                    if store.needsAppUpdate(for: profileID) { CoachNotesUpdateHint() }
                    CoachNotesPage(notes: notes, changes: notes.changes(since: seenBefore))
                }
                .padding(.top, CapyTheme.space12)
                .padding(.horizontal, CapyTheme.screenMargin)
                .padding(.bottom, CapyTheme.sectionGap)
            } else if store.needsAppUpdate(for: profileID) {
                CoachNotesUpdateHint()
                    .padding(.top, CapyTheme.space12)
                    .padding(.horizontal, CapyTheme.screenMargin)
            } else {
                CapyEmptyState.page(
                    "No coach notes yet",
                    message: "Claude starts the notebook when you plan together."
                )
            }
        }
        .background(CapyTheme.background)
        .navigationTitle("Coach notes")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !hasAppeared else { return }
            hasAppeared = true
            seenBefore = store.lastSeen(for: profileID)
            store.markSeen(for: profileID)
        }
    }
}

/// Shown when the folder holds a notebook of a newer format than this build reads: what is below
/// (if anything) is the last copy it could read.
private struct CoachNotesUpdateHint: View {
    var body: some View {
        VStack(alignment: .leading, spacing: CapyTheme.space4) {
            Text("Newer notebook in the folder")
                .font(.capyCardTitle)
                .foregroundStyle(CapyTheme.cautionText)
            Text("Update Capybara to see the current coach notes.")
                .font(.capyLabel)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(CapyTheme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .capyCardBackground(CapyTheme.caution.opacity(0.10))
        .accessibilityElement(children: .combine)
    }
}

/// The page itself, apart from the store so previews and screenshots can feed it any notebook.
struct CoachNotesPage: View {
    let notes: CoachNotes
    let changes: CoachNotes.Changes
    /// The day the rules are applied to; the page is read today unless a preview says otherwise.
    var now = Date()

    private var calendar: Calendar { .current }
    private var today: String { CoachNotes.day(from: now, calendar: calendar) }

    var body: some View {
        VStack(alignment: .leading, spacing: CapyTheme.cardGap) {
            Text("Updated \(notes.updatedAt.formatted(.dateTime.day().month(.abbreviated))) with Claude")
                .font(.capyLabel)
                .foregroundStyle(CapyTheme.muted)
                .padding(.horizontal, CapyTheme.space4)
            let open = notes.issuesRightNow(today: today, calendar: calendar)
            if !open.isEmpty {
                CoachNotesCard(title: "Right now", changed: open.contains { changes.issues.contains($0.id) }) {
                    ForEach(Array(open.enumerated()), id: \.element.id) { index, issue in
                        if index > 0 { CapyRowDivider(insidePaddedCard: true) }
                        CoachIssueView(
                            issue: issue,
                            isUnconfirmed: issue.currency(today: today, calendar: calendar) == .unconfirmed,
                            recheckDay: issue.recheckDay(calendar: calendar)
                        )
                    }
                }
            }
            if let week = notes.week {
                CoachNotesCard(title: "Your week", changed: changes.week) {
                    CoachWeekView(days: notes.weekDays, note: week.note)
                }
            }
            if !notes.journal.isEmpty {
                CoachJournalCard(entries: notes.journalNewestFirst, changed: changes.journal)
            }
            if !notes.agreements.isEmpty {
                CoachNotesCard(title: "Agreements", changed: !changes.agreements.isEmpty) {
                    ForEach(notes.agreementsForDisplay(today: today)) {
                        CoachAgreementRow(agreement: $0, hasEnded: $0.hasEnded(today: today))
                    }
                }
            }
            if !notes.decisions.isEmpty {
                CoachDecisionsCard(
                    decisions: notes.decisionsForDisplay(today: today), today: today, changed: changes.decisions
                )
            }
            if let preferences = notes.preferences, !preferences.isEmpty {
                CoachNotesCard(title: "Preferences", changed: changes.preferences) {
                    CoachPreferencesView(preferences: preferences)
                }
            }
            let past = notes.pastIssues(today: today, calendar: calendar)
            if !past.isEmpty {
                CoachPastIssuesCard(
                    issues: past, changed: past.contains { changes.issues.contains($0.id) }, calendar: calendar
                )
            }
        }
    }
}

// MARK: - Card

/// One section of the notebook: a subhead title, "Changed" when something in it is new, and
/// the content with even spacing.
struct CoachNotesCard<Content: View>: View {
    let title: LocalizedStringKey
    var changed = false
    @ViewBuilder var content: Content

    var body: some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title)
                        .capySubhead()
                        .foregroundStyle(CapyTheme.muted)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: CapyTheme.space8)
                    if changed {
                        CapyTag(label: String(localized: "Changed"))
                    }
                }
                content
            }
        }
    }
}

// MARK: - Complaints

private struct CoachIssueView: View {
    let issue: CoachNotes.Issue
    /// Issue #1073: its recheck day has come; Claude asks about it before planning around it.
    var isUnconfirmed = false
    var recheckDay: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: CapyTheme.space8) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    title
                    Spacer(minLength: CapyTheme.space8)
                    tags
                }
                VStack(alignment: .leading, spacing: CapyTheme.space4) {
                    title
                    tags
                }
            }
            if !issue.summary.isEmpty {
                CoachLongText(text: issue.summary, font: .capyRowTitle)
            }
            let facts = self.facts
            if !facts.isEmpty {
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: CapyTheme.space8) {
                        ForEach(facts, id: \.label) { fact in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: fact.label).foregroundStyle(CapyTheme.muted)
                                Text(verbatim: fact.value)
                            }
                        }
                    }
                    .font(.capyLabel)
                } else {
                    Grid(
                        alignment: .leadingFirstTextBaseline, horizontalSpacing: CapyTheme.space12,
                        verticalSpacing: 6
                    ) {
                        ForEach(facts, id: \.label) { fact in
                            GridRow {
                                Text(verbatim: fact.label)
                                    .foregroundStyle(CapyTheme.muted)
                                    .gridColumnAlignment(.leading)
                                Text(verbatim: fact.value)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .font(.capyLabel)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var title: some View {
        Text(verbatim: issue.title)
            .font(.capyCardTitle)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var tags: some View {
        HStack(spacing: CapyTheme.space4) {
            if isUnconfirmed {
                CapyTag(label: String(localized: "Check due"), tint: CapyTheme.caution)
            }
            CoachIssueStatusTag(status: issue.status)
        }
    }

    private var facts: [(label: String, value: String)] {
        var facts: [(label: String, value: String)] = []
        if let since = issue.since.flatMap({ CoachNotesFormat.dayWithDistance($0) }) {
            facts.append((String(localized: "Since"), since))
        }
        if let helps = issue.helps, !helps.isEmpty {
            facts.append((String(localized: "Helps"), helps))
        }
        if let check = issue.check, !check.isEmpty {
            facts.append((String(localized: "Check"), check))
        }
        if let recheck = recheckDay.flatMap({ CoachNotesFormat.day($0) }) {
            facts.append((String(localized: "Ask again"), recheck))
        }
        return facts
    }
}

private struct CoachIssueStatusTag: View {
    let status: CoachNotes.IssueStatus

    var body: some View {
        switch status {
        case .limited: CapyTag(label: String(localized: "Limited"), tint: CapyTheme.cautionText)
        case .watch: CapyTag(label: String(localized: "Watch"), tint: nil)
        case .resolved: CapyTag(label: String(localized: "Resolved"), tint: CapyTheme.success)
        }
    }
}

// MARK: - Week

private struct CoachWeekView: View {
    let days: [(key: String, kind: CoachNotes.DayKind?)]
    let note: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: CapyTheme.space12) {
            if typeSize.isAccessibilitySize {
                VStack(spacing: CapyTheme.space4) {
                    ForEach(days, id: \.key) { day in
                        HStack {
                            Text(verbatim: CoachNotesFormat.weekdayName(day.key, wide: true))
                                .font(.capyLabel)
                            Spacer(minLength: CapyTheme.space8)
                            Text(verbatim: CoachNotesFormat.kindName(day.kind))
                                .font(.capyLabel)
                                .foregroundStyle(CapyTheme.muted)
                        }
                        .padding(.horizontal, CapyTheme.space12)
                        .padding(.vertical, CapyTheme.space8)
                        .background(cellShape.fill(fill(day.kind)))
                    }
                }
            } else {
                HStack(spacing: CapyTheme.space4) {
                    ForEach(days, id: \.key) { day in
                        VStack(spacing: 3) {
                            Text(verbatim: CoachNotesFormat.weekdayName(day.key, wide: false))
                                .font(.capyTag)
                            Text(verbatim: CoachNotesFormat.kindName(day.kind))
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(CapyTheme.muted)
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, CapyTheme.space8)
                        .padding(.horizontal, 2)
                        .background(cellShape.fill(fill(day.kind)))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(verbatim: spoken(day)))
                    }
                }
            }
            if let note, !note.isEmpty {
                CoachLongText(text: note, font: .capyRowTitle, muted: true)
            }
        }
    }

    private func spoken(_ day: (key: String, kind: CoachNotes.DayKind?)) -> String {
        CoachNotesFormat.weekdayName(day.key, wide: true) + ": " + CoachNotesFormat.kindName(day.kind)
    }

    private var cellShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: CapyTheme.radiusChip, style: .continuous)
    }

    /// Home-office days carry the accent wash (that's where long sessions go), free days the green,
    /// office and everything else stay neutral.
    private func fill(_ kind: CoachNotes.DayKind?) -> Color {
        switch kind {
        case .home: CapyTheme.tint
        case .free: CapyTheme.success.opacity(0.16)
        case .office, .other: CapyTheme.surfaceRaised
        case nil: CapyTheme.surfaceRaised.opacity(0.4)
        }
    }
}

// MARK: - Agreements

private struct CoachAgreementRow: View {
    let agreement: CoachNotes.Agreement
    /// Issue #1073: past its `until` day; shown dimmed after the ones that hold.
    var hasEnded = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space12) {
            Circle()
                .fill(CapyTheme.muted)
                .frame(width: 6, height: 6)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                CoachLongText(text: agreement.text, font: .capyRowTitle, muted: hasEnded)
                if hasEnded, let until = agreement.until.flatMap({ CoachNotesFormat.day($0) }) {
                    Text("Ended \(until)")
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                } else if let until = agreement.until.flatMap({ CoachNotesFormat.day($0) }) {
                    Text("Until \(until)")
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                } else if let since = agreement.since.flatMap({ CoachNotesFormat.day($0) }) {
                    Text("Since \(since)")
                        .font(.capyCaption)
                        .foregroundStyle(CapyTheme.muted)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Decisions

private struct CoachDecisionsCard: View {
    let decisions: [CoachNotes.Decision]
    /// `yyyy-MM-dd`; a decision past its `until` day is marked "Ended".
    let today: String
    let changed: Set<String>
    @State private var showsAll = false
    @Environment(\.dynamicTypeSize) private var typeSize

    /// How many decisions show before "Show all".
    private static let recentCount = 3

    var body: some View {
        CoachNotesCard(title: "Decisions", changed: !changed.isEmpty) {
            ForEach(showsAll ? decisions : Array(decisions.prefix(Self.recentCount))) { decision in
                row(decision)
            }
            if decisions.count > Self.recentCount {
                Button {
                    withAnimation(CapyTheme.Motion.tap) { showsAll.toggle() }
                } label: {
                    Text(verbatim: showsAll
                        ? String(localized: "Show fewer") : String(localized: "Show all \(decisions.count)"))
                        .font(.capyLabel)
                        .foregroundStyle(CapyTheme.accentText)
                        .frame(minHeight: CapyTheme.minTarget, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.capyPress)
            }
        }
    }

    @ViewBuilder
    private func row(_ decision: CoachNotes.Decision) -> some View {
        let date = CoachNotes.date(fromDay: decision.date)
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: CapyTheme.space4) {
                if let date {
                    Text(verbatim: date.formatted(.dateTime.day().month(.abbreviated).year()))
                        .font(.capyTag)
                        .foregroundStyle(CapyTheme.muted)
                }
                text(decision)
            }
            .accessibilityElement(children: .combine)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: date?.formatted(.dateTime.day().month(.abbreviated)) ?? decision.date)
                        .font(.capyTag)
                    if let date {
                        Text(verbatim: date.formatted(.dateTime.year()))
                            .font(.caption2.weight(.medium))
                    }
                }
                .foregroundStyle(CapyTheme.muted)
                .frame(width: 56, alignment: .leading)
                text(decision)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func text(_ decision: CoachNotes.Decision) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: decision.title)
                .font(.capyRowTitle.weight(.semibold))
                .foregroundStyle(decision.hasEnded(today: today) ? CapyTheme.muted : CapyTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
            // Issue #1073: past its `until` day; no longer counts.
            if decision.hasEnded(today: today) {
                CapyTag(label: String(localized: "Ended"), tint: nil)
            } else if decision.isOpenInPlan {
                // Issue #1062: a decision Claude noted but hasn't put into the plan yet.
                CapyTag(label: String(localized: "Not in plan yet"), tint: CapyTheme.caution)
            }
            if let reason = decision.reason, !reason.isEmpty {
                CoachLongText(text: reason, font: .capyLabel, muted: true)
            }
        }
    }
}

// MARK: - Preferences

private struct CoachPreferencesView: View {
    let preferences: CoachNotes.Preferences

    var body: some View {
        VStack(alignment: .leading, spacing: CapyTheme.space12) {
            if !preferences.likes.isEmpty {
                group("Likes", entries: preferences.likes, label: CapyTheme.successText, wash: CapyTheme.successTint)
            }
            if !preferences.avoids.isEmpty {
                group("Leave out", entries: preferences.avoids, label: CapyTheme.muted, wash: CapyTheme.surfaceRaised)
            }
        }
    }

    /// A chip's label and its wash: the label pairs as in `CapyTag` (`successText` on
    /// `successTint`, `muted` on `surfaceRaised`), so it reaches 4.5:1 in every scheme.
    private func group(
        _ title: LocalizedStringKey, entries: [String], label: Color, wash: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: CapyTheme.space8) {
            Text(title)
                .font(.capyCaption)
                .foregroundStyle(CapyTheme.muted)
            CapyFlow(spacing: 6) {
                ForEach(entries, id: \.self) { entry in
                    Text(verbatim: entry)
                        .font(.capyLabel)
                        .foregroundStyle(label)
                        .padding(.horizontal, CapyTheme.space12)
                        .padding(.vertical, CapyTheme.space8)
                        .capyTagBackground(wash)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

// MARK: - Past complaints

private struct CoachPastIssuesCard: View {
    /// Resolved complaints and (issue #1073) open ones that lapsed without a recheck.
    let issues: [CoachNotes.Issue]
    /// One of them was edited (usually: just resolved) since the page was last opened.
    var changed = false
    let calendar: Calendar
    @State private var isOpen = false

    var body: some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                Button {
                    withAnimation(CapyTheme.Motion.tap) { isOpen.toggle() }
                } label: {
                    HStack {
                        Text("Past issues: \(issues.count)")
                            .font(.capyLabel)
                            .foregroundStyle(CapyTheme.muted)
                        Spacer(minLength: CapyTheme.space8)
                        if changed {
                            CapyTag(label: String(localized: "Changed"))
                        }
                        Image(systemName: "chevron.down")
                            .font(.capyCaption.weight(.semibold))
                            .foregroundStyle(CapyTheme.accentText)
                            .rotationEffect(.degrees(isOpen ? 180 : 0))
                    }
                    .frame(minHeight: CapyTheme.minTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.capyPress)
                .accessibilityHint(isOpen ? Text("Hides them") : Text("Shows them"))
                if isOpen {
                    ForEach(issues) { issue in
                        CapyRowDivider(insidePaddedCard: true)
                        VStack(alignment: .leading, spacing: CapyTheme.space4) {
                            Text(verbatim: issue.title)
                                .font(.capyRowTitle.weight(.semibold))
                            if issue.status == .resolved {
                                if let span = CoachNotesFormat.span(from: issue.since, to: issue.resolvedOn) {
                                    Text(verbatim: span)
                                        .font(.capyCaption)
                                        .foregroundStyle(CapyTheme.muted)
                                }
                            } else if let lapsed = issue.lapseDay(calendar: calendar)
                                .flatMap({ CoachNotesFormat.day($0) }) {
                                // Issue #1073: never confirmed again, so it stopped counting.
                                Text("Not confirmed, no longer counted since \(lapsed)")
                                    .font(.capyCaption)
                                    .foregroundStyle(CapyTheme.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if !issue.summary.isEmpty {
                                CoachLongText(text: issue.summary, font: .capyLabel, muted: true)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}
