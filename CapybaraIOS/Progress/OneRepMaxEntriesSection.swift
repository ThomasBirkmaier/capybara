import SwiftUI
import SwiftData
import CapybaraTraining

/// Issue #978: a main lift's 1RM entries on its page in Progress, the one place to enter, correct
/// and delete them (they used to sit behind a second "1-rep maxes" list in History). The title
/// with a plus to add one, the entries newest first in one list card (tap to correct; delete
/// from the context menu or the VoiceOver actions, confirmed), and the rule below.
struct OneRepMaxEntriesSection: View {
    let exercise: Exercise

    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Exercise.sortOrder) private var allMetrics: [Exercise]
    @Query private var profiles: [AthleteProfile]
    @Query private var allPhysiology: [StrengthSnapshot]
    @Query private var allBlocks: [TrainingBlock]
    var prefs = WeightUnitPreference()

    @State private var showAdd = false
    @State private var pendingEdit: OneRepMax.OneRepMaxChange?
    @State private var pendingDeletion: OneRepMax.OneRepMaxChange?

    /// The lift's own athlete (issue #579), else the own profile.
    private var profile: AthleteProfile? {
        exercise.profile ?? profiles.ownProfile
    }

    private var snapshots: [StrengthSnapshot] {
        allPhysiology.filter { $0.profile?.id == profile?.id }
    }

    /// Seed for a new entry: the current effective 1RM, or a sane default when there is none yet.
    private var seedKilograms: Double {
        let current = PhysiologyResolver.snapshot(for: Date(), in: snapshots)
        return OneRepMax.effective(for: exercise, allMetrics: allMetrics, snapshot: current) ?? 100
    }

    /// Change-points newest first.
    private var history: [OneRepMax.OneRepMaxChange] {
        OneRepMax.changePoints(for: exercise.id, snapshots: snapshots).reversed()
    }

    private var editing: OneRepMaxEditing {
        OneRepMaxEditing(
            exercise: exercise, profile: profile, snapshots: snapshots,
            blocks: allBlocks.filter { $0.profile?.id == profile?.id }, context: modelContext
        )
    }

    var body: some View {
        let entries = history
        VStack(alignment: .leading, spacing: CapyTheme.sectionTitleGap) {
            CapySectionHeader(title: String(localized: "Working 1RM"), addLabel: String(localized: "Add 1RM")) {
                showAdd = true
            }
            CapyRowGroup {
                if entries.isEmpty {
                    CapyEmptyState.row(
                        "Add your current one-rep max to start tracking it.",
                        systemImage: "chart.line.uptrend.xyaxis"
                    )
                    .padding(.horizontal, CapyTheme.cardPadding)
                    .padding(.vertical, CapyTheme.space8)
                } else {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, change in
                        if index > 0 { CapyRowDivider() }
                        entryRow(change)
                    }
                }
            }
        }
        .sheet(isPresented: $showAdd) {
            NavigationStack {
                OneRepMaxEntrySheet(title: "New 1RM", seedKilograms: seedKilograms) { kilograms, date in
                    editing.add(kilograms, at: date)
                }
            }
            .presentationDetents([.medium])
        }
        .sheet(item: $pendingEdit) { change in
            NavigationStack {
                OneRepMaxEntrySheet(
                    title: "Edit 1RM", initialKilograms: change.kilograms, initialDate: change.date,
                    seedKilograms: seedKilograms
                ) { kilograms, date in
                    editing.edit(change, to: kilograms, at: date)
                }
            }
            .presentationDetents([.medium])
        }
        .confirmationDialog(
            "Delete this 1RM entry?",
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingDeletion
        ) { change in
            Button("Delete entry", role: .destructive) {
                CapyHaptics.play(.deleteConfirmed)
                editing.delete(change)
                pendingDeletion = nil
            }
        } message: { change in
            Text("Removes the \(weightLabel(change)) entry; the previous value takes over.")
        }
    }

    private func entryRow(_ change: OneRepMax.OneRepMaxChange) -> some View {
        Button {
            pendingEdit = change
        } label: {
            HStack(spacing: CapyTheme.space12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(change.date.formatted(date: .abbreviated, time: .omitted))
                        .font(.capyRowTitle)
                        .foregroundStyle(CapyTheme.ink)
                    if let caption = change.source.caption {
                        Text(verbatim: caption)
                            .font(.capyRowSubtitle)
                            .foregroundStyle(CapyTheme.muted)
                    }
                }
                Spacer(minLength: CapyTheme.space8)
                ValueUnitText(
                    IOSFormat.weight(change.kilograms, unit: prefs.unit), unit: prefs.unit.unitLabel, size: .rowValue
                )
            }
            .capyGroupRow()
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(role: .destructive) {
                pendingDeletion = change
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text("Edits the entry."))
        .accessibilityAction(named: Text("Delete")) {
            pendingDeletion = change
        }
    }

    /// "100 kg", unit-aware, for the delete confirmation.
    private func weightLabel(_ change: OneRepMax.OneRepMaxChange) -> String {
        "\(IOSFormat.weight(change.kilograms, unit: prefs.unit)) \(prefs.unit.unitLabel)"
    }
}
