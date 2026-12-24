import SwiftUI
import CapybaraTraining

// MARK: - Journal

/// Issue #1073: the coach's journal, newest first: what Claude noted about sessions, weeks, how the
/// athlete felt, pain and missed or moved sessions. The newest few show, the rest behind "Show all".
struct CoachJournalCard: View {
    let entries: [CoachNotes.JournalEntry]
    let changed: Set<String>
    @State private var showsAll = false

    /// How many entries show before "Show all".
    private static let recentCount = 3

    private var visible: [CoachNotes.JournalEntry] {
        showsAll ? entries : Array(entries.prefix(Self.recentCount))
    }

    var body: some View {
        CoachNotesCard(title: "Journal", changed: !changed.isEmpty) {
            ForEach(Array(visible.enumerated()), id: \.element.id) { index, entry in
                if index > 0 { CapyRowDivider(insidePaddedCard: true) }
                CoachJournalRow(entry: entry)
            }
            if entries.count > Self.recentCount {
                Button {
                    withAnimation(CapyTheme.Motion.tap) { showsAll.toggle() }
                } label: {
                    Text(verbatim: showsAll
                        ? String(localized: "Show fewer") : String(localized: "Show all \(entries.count)"))
                        .font(.capyLabel)
                        .foregroundStyle(CapyTheme.accentText)
                        .frame(minHeight: CapyTheme.minTarget, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.capyPress)
            }
        }
    }
}

private struct CoachJournalRow: View {
    let entry: CoachNotes.JournalEntry

    var body: some View {
        VStack(alignment: .leading, spacing: CapyTheme.space4) {
            HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8) {
                Text(verbatim: CoachNotesFormat.dayWithDistance(entry.date) ?? entry.date)
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
                if let kind = entry.kind, !kind.isEmpty {
                    CapyTag(label: CoachNotesFormat.journalKindName(kind), tint: nil)
                }
            }
            CoachLongText(text: entry.text, font: .capyRowTitle)
            if let figures = CoachNotesFormat.figures(entry.values) {
                Text(verbatim: figures)
                    .font(.capyLabel)
                    .foregroundStyle(CapyTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Long texts

/// Issue #1073: notebook texts have no length limit, so a long one shows its first lines with
/// "More". VoiceOver reads the whole text either way; the button is only for the eye.
struct CoachLongText: View {
    let text: String
    let font: Font
    var muted = false
    @State private var isOpen = false

    /// Lines a long text shows before "More".
    private static let shortLines = 4
    /// From this length on (or `shortLines` line breaks) a text counts as long.
    private static let longCharacters = 280

    private var isLong: Bool {
        text.count > Self.longCharacters || text.count(where: \.isNewline) >= Self.shortLines
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: text)
                .font(font)
                .foregroundStyle(muted ? CapyTheme.muted : CapyTheme.ink)
                .lineLimit(isLong && !isOpen ? Self.shortLines : nil)
                .fixedSize(horizontal: false, vertical: true)
            if isLong {
                Button {
                    withAnimation(CapyTheme.Motion.tap) { isOpen.toggle() }
                } label: {
                    Text(verbatim: isOpen ? String(localized: "Less") : String(localized: "More"))
                        .font(.capyLabel)
                        .foregroundStyle(CapyTheme.accentText)
                        .frame(minHeight: CapyTheme.minTarget, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.capyPress)
                // Review CR29: stays reachable for Voice Control and Switch Control; VoiceOver
                // reads the whole text anyway.
            }
        }
    }
}
