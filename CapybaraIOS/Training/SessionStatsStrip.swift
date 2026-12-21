import SwiftUI
import CapybaraTraining

/// Quiet finish-time analytics (issue #269), shown under the header only once a session is
/// `.completed`: the stopwatch duration, the "time between sets" average (completion-to-
/// completion gaps excluding any that span a pause — see `RestTimeAnalytics`), and the #268
/// time-to-first-set marker. No card chrome — a row of small chips (issue #526). Each entry only
/// renders when its value exists, so a legacy pre-#268/#269 session (nil across the board)
/// renders nothing at all — `EmptyView`, not an empty strip.
struct SessionStatsStrip: View {
    let day: TrainingDay
    /// Issue #526: the header's clock already shows the duration on a live screen, so the strip
    /// drops its own; History (no header clock) keeps it.
    var showsDuration = true
    /// Issue #1030: false inside a page that already keeps the screen margin.
    var insetsHorizontally = true

    private struct Entry: Identifiable {
        let id: String
        let label: LocalizedStringKey
        let value: String
    }

    private var entries: [Entry] {
        var result: [Entry] = []
        if showsDuration, let duration = day.durationSeconds {
            result.append(Entry(id: "duration", label: "Duration", value: IOSFormat.stopwatch(duration)))
        }
        if let averageGap = day.averageSetGapSeconds {
            result.append(
                Entry(id: "gap", label: "Ø between sets", value: IOSFormat.stopwatch(averageGap))
            )
        }
        if let timeToFirstSet = day.timeToFirstSetSeconds {
            result.append(
                Entry(id: "firstSet", label: "First set", value: IOSFormat.stopwatch(timeToFirstSet))
            )
        }
        return result
    }

    var body: some View {
        if entries.isEmpty {
            EmptyView()
        } else {
            HStack(spacing: CapyTheme.space8) {
                // Issue #526: two or three small chips instead of a "·"-separated caption line.
                ForEach(entries) { entry in
                    HStack(spacing: CapyTheme.space4) {
                        Text(entry.label)
                            .foregroundStyle(CapyTheme.muted)
                        Text(entry.value)
                            .monospacedDigit()
                            .foregroundStyle(CapyTheme.ink)
                    }
                    .font(.capyTag)
                    .padding(.horizontal, CapyTheme.space8)
                    .padding(.vertical, CapyTheme.space4)
                    .capyTagBackground()
                }
            }
            .padding(.horizontal, insetsHorizontally ? CapyTheme.screenMargin : 0)
            .accessibilityElement(children: .combine)
        }
    }
}
