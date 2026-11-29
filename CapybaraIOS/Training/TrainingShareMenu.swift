import SwiftUI
import CapybaraTraining

extension View {
    /// The finished strength session's one share menu (issue #513): Add to Calendar, Send to
    /// Strava and the block report as PDF, gathered behind a single toolbar button instead of two
    /// separate icons. Each entry only appears when its export can be built; nothing leaves the
    /// device until the athlete picks a target in the following sheet. The mechanics stay in the
    /// three export modifiers, which this menu triggers.
    func trainingShareMenu(day: TrainingDay?) -> some View {
        modifier(TrainingShareMenu(day: day))
    }
}

private struct TrainingShareMenu: ViewModifier {
    let day: TrainingDay?

    @State private var calendarRequest = 0
    @State private var stravaRequest = 0
    @State private var reportRequest = 0

    /// True while the block report renders; the menu shows a spinner and holds off a second tap.
    @State private var isRenderingReport = false

    private var canAddToCalendar: Bool { CalendarExportToolbar.isAvailable(for: day) }

    private var canSendToStrava: Bool {
        guard let day else { return false }
        return FitExportSource.isAvailable(for: day)
    }

    private var blockID: UUID? { day?.cycle?.block?.id }

    func body(content: Content) -> some View {
        content
            .toolbar {
                if day?.status == .completed, canAddToCalendar || canSendToStrava || blockID != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            if canAddToCalendar {
                                Button("Add to Calendar", systemImage: "calendar.badge.plus") {
                                    calendarRequest += 1
                                }
                            }
                            if canSendToStrava, let day {
                                if day.fitSharedAt == nil {
                                    Button("Send to Strava", systemImage: "paperplane") { stravaRequest += 1 }
                                } else {
                                    Button("Send to Strava again", systemImage: "paperplane.fill") {
                                        stravaRequest += 1
                                    }
                                }
                            }
                            if blockID != nil {
                                Button("Block report (PDF)", systemImage: "doc.richtext") {
                                    reportRequest += 1
                                }
                                .disabled(isRenderingReport)
                            }
                        } label: {
                            if isRenderingReport {
                                ProgressView()
                                    .accessibilityLabel(Text("Share"))
                            } else {
                                Label("Share", systemImage: "square.and.arrow.up")
                            }
                        }
                    }
                }
            }
            .modifier(CalendarExportToolbar(day: day, request: calendarRequest))
            .modifier(StravaExportToolbar(day: day, request: stravaRequest))
            .modifier(BlockExportToolbar(
                blockID: blockID, menuLabel: "Export report", request: reportRequest,
                onBusyChange: { isRenderingReport = $0 }
            ))
    }
}
