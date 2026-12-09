import SwiftUI
import CapybaraTraining

/// "Coach notes" (issue #662): the notebook Claude keeps about an athlete, as a page made for
/// reading — what matters today on top (complaints, the work week, agreements), then the
/// decisions with their reasons, preferences and past complaints. Read-only: the notebook changes
/// in the conversation with Claude, never here. "Changed" marks what was edited since the page
/// was last opened.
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
                ContentUnavailableView(
                    "No coach notes yet",
                    systemImage: "book.closed",
                    description: Text("Claude starts the notebook when you plan together.")
                )
                .padding(.top, CapyTheme.space32)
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
                .font(.capyCardHeading)
                .foregroundStyle(CapyTheme.cautionText)
            Text("Update Capybara to see the current coach notes.")
                .font(.capyLabel)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(CapyTheme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: CapyTheme.radiusCardRim, style: .continuous)
                .fill(CapyTheme.caution.opacity(0.10))
        )
        .accessibilityElement(children: .combine)
    }
}

/// The page itself, apart from the store so previews and screenshots can feed it any notebook.
struct CoachNotesPage: View {
    let notes: CoachNotes
    let changes: CoachNotes.Changes

    var body: some View {
        VStack(alignment: .leading, spacing: CapyTheme.cardGap) {
            Text("Updated \(notes.updatedAt.formatted(.dateTime.day().month(.abbreviated))) with Claude")
                .font(.capyLabel)
                .foregroundStyle(.secondary)
                .padding(.horizontal, CapyTheme.space4)
            let open = notes.openIssues
            if !open.isEmpty {
                CoachNotesCard(title: "Right now", changed: open.contains { changes.issues.contains($0.id) }) {
                    ForEach(Array(open.enumerated()), id: \.element.id) { index, issue in
                        if index > 0 { Divider().overlay(CapyTheme.separator) }
                        CoachIssueView(issue: issue)
                    }
                }
            }
            if let week = notes.week {
                CoachNotesCard(title: "Your week", changed: changes.week) {
                    CoachWeekView(days: notes.weekDays, note: week.note)
                }
            }
            if !notes.agreements.isEmpty {
                CoachNotesCard(title: "Agreements", changed: !changes.agreements.isEmpty) {
                    ForEach(notes.agreements) { CoachAgreementRow(agreement: $0) }
                }
            }
            if !notes.decisions.isEmpty {
                CoachDecisionsCard(decisions: notes.decisionsNewestFirst, changed: changes.decisions)
            }
            if let preferences = notes.preferences, !preferences.isEmpty {
                CoachNotesCard(title: "Preferences", changed: changes.preferences) {
                    CoachPreferencesView(preferences: preferences)
                }
            }
            let resolved = notes.resolvedIssues
            if !resolved.isEmpty {
                CoachPastIssuesCard(
                    issues: resolved, changed: resolved.contains { changes.issues.contains($0.id) }
                )
            }
        }
    }
}

// MARK: - Card

/// One section of the notebook: an overline title, "Changed" when something in it is new, and
/// the content with even spacing.
private struct CoachNotesCard<Content: View>: View {
    let title: LocalizedStringKey
    var changed = false
    @ViewBuilder var content: Content

    var body: some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title)
                        .font(.capyOverline)
                        .textCase(.uppercase)
                        .tracking(0.6)
                        .foregroundStyle(.secondary)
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
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: CapyTheme.space8) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    title
                    Spacer(minLength: CapyTheme.space8)
                    CoachIssueStatusTag(status: issue.status)
                }
                VStack(alignment: .leading, spacing: CapyTheme.space4) {
                    title
                    CoachIssueStatusTag(status: issue.status)
                }
            }
            if !issue.summary.isEmpty {
                Text(verbatim: issue.summary)
                    .font(.capyBody)
                    .fixedSize(horizontal: false, vertical: true)
            }
            let facts = self.facts
            if !facts.isEmpty {
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: CapyTheme.space8) {
                        ForEach(facts, id: \.label) { fact in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: fact.label).foregroundStyle(.secondary)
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
                                    .foregroundStyle(.secondary)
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
            .font(.capyCardHeading)
            .fixedSize(horizontal: false, vertical: true)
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
        return facts
    }
}

private struct CoachIssueStatusTag: View {
    let status: CoachNotes.IssueStatus

    var body: some View {
        switch status {
        case .limited: CapyTag(label: String(localized: "Limited"), tint: CapyTheme.cautionText)
        case .watch: CapyTag(label: String(localized: "Watch"), tint: .secondary)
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
                                .foregroundStyle(.secondary)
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
                                .foregroundStyle(.secondary)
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
                Text(verbatim: note)
                    .font(.capyBody)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func spoken(_ day: (key: String, kind: CoachNotes.DayKind?)) -> String {
        CoachNotesFormat.weekdayName(day.key, wide: true) + ": " + CoachNotesFormat.kindName(day.kind)
    }

    private var cellShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
    }

    /// Home-office days carry the accent (that's where long sessions go), free days the green,
    /// office and everything else stay neutral.
    private func fill(_ kind: CoachNotes.DayKind?) -> Color {
        switch kind {
        case .home: CapyTheme.accent.opacity(0.24)
        case .free: CapyTheme.success.opacity(0.16)
        case .office, .other: CapyTheme.surfaceRaised
        case nil: CapyTheme.surfaceRaised.opacity(0.4)
        }
    }
}

// MARK: - Agreements

private struct CoachAgreementRow: View {
    let agreement: CoachNotes.Agreement

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space12) {
            Circle()
                .fill(CapyTheme.accent)
                .frame(width: 6, height: 6)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: agreement.text)
                    .font(.capyBody)
                    .fixedSize(horizontal: false, vertical: true)
                if let since = agreement.since.flatMap({ CoachNotesFormat.day($0) }) {
                    Text("Since \(since)")
                        .font(.capyCaption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Decisions

private struct CoachDecisionsCard: View {
    let decisions: [CoachNotes.Decision]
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
                        .foregroundStyle(CapyTheme.accent)
                        .frame(minHeight: CapyTheme.minTarget, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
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
                        .foregroundStyle(.secondary)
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
                .foregroundStyle(.secondary)
                .frame(width: 56, alignment: .leading)
                text(decision)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func text(_ decision: CoachNotes.Decision) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: decision.title)
                .font(.capyBody.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            if let reason = decision.reason, !reason.isEmpty {
                Text(verbatim: reason)
                    .font(.capyLabel)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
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
                group("Likes", entries: preferences.likes, tint: CapyTheme.success)
            }
            if !preferences.avoids.isEmpty {
                group("Leave out", entries: preferences.avoids, tint: .secondary)
            }
        }
    }

    private func group(_ title: LocalizedStringKey, entries: [String], tint: Color) -> some View {
        VStack(alignment: .leading, spacing: CapyTheme.space8) {
            Text(title)
                .font(.capyCaption)
                .foregroundStyle(.secondary)
            CapyFlow(spacing: 6) {
                ForEach(entries, id: \.self) { entry in
                    Text(verbatim: entry)
                        .font(.capyLabel)
                        .foregroundStyle(tint)
                        .padding(.horizontal, CapyTheme.space12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(tint.opacity(0.14)))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

// MARK: - Past complaints

private struct CoachPastIssuesCard: View {
    let issues: [CoachNotes.Issue]
    /// One of them was edited (usually: just resolved) since the page was last opened.
    var changed = false
    @State private var isOpen = false

    var body: some View {
        CapyCard {
            VStack(alignment: .leading, spacing: CapyTheme.space12) {
                Button {
                    withAnimation(CapyTheme.Motion.tap) { isOpen.toggle() }
                } label: {
                    HStack {
                        Text("Past issues: \(issues.count) resolved")
                            .font(.capyLabel)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: CapyTheme.space8)
                        if changed {
                            CapyTag(label: String(localized: "Changed"))
                        }
                        Image(systemName: "chevron.down")
                            .font(.capyCaption.weight(.semibold))
                            .foregroundStyle(CapyTheme.accent)
                            .rotationEffect(.degrees(isOpen ? 180 : 0))
                    }
                    .frame(minHeight: CapyTheme.minTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(isOpen ? Text("Hides them") : Text("Shows them"))
                if isOpen {
                    ForEach(issues) { issue in
                        Divider().overlay(CapyTheme.separator)
                        VStack(alignment: .leading, spacing: CapyTheme.space4) {
                            Text(verbatim: issue.title)
                                .font(.capyBody.weight(.semibold))
                            if let span = CoachNotesFormat.span(from: issue.since, to: issue.resolvedOn) {
                                Text(verbatim: span)
                                    .font(.capyCaption)
                                    .foregroundStyle(.secondary)
                            }
                            if !issue.summary.isEmpty {
                                Text(verbatim: issue.summary)
                                    .font(.capyLabel)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}
