import SwiftUI
import CapybaraTraining

/// "Plan week with Claude" from the week bar (issue #518): refreshes the export right away and
/// explains the next step — describe the week to Claude, who writes a week plan back into the
/// folder; Capybara previews it before anything moves. Only without a folder does it point to the
/// Claude exchange screen, where one is chosen (#973).
struct PlanWeekWithClaudeSheet: View {
    @Environment(ClaudeExchangeController.self) private var exchange
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    step(1, firstStep)
                    step(2, String(localized: """
                        In your Claude project, describe the week, for example “Tuesday and Thursday \
                        in the office, Wednesday is a long day”.
                        """))
                    step(3, String(localized: """
                        Claude writes a week plan (.capyplan) into the folder. Capybara shows every \
                        change first; nothing moves until you tap Apply.
                        """))
                } footer: {
                    Text("Only sessions not trained yet move, and only within their Monday-to-Sunday week.")
                }
                // Issue #973: with a folder there is nothing to tap; the plan comes in on its own.
                if !exchange.hasFolder {
                    Section {
                        Button("Choose folder…") {
                            dismiss()
                            router.planningPath.append(.claudeExchange)
                        }
                        .capyListRow()
                    }
                }
            }
            .textCase(nil)
            .capyListBackground()
            .navigationTitle("Plan week with Claude")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onAppear {
            if exchange.hasFolder { exchange.exportOnRequest() }
        }
    }

    private var firstStep: String {
        exchange.hasFolder
            ? String(localized: "Capybara has just refreshed capybara-context.json in your exchange folder.")
            : String(localized: "Choose an exchange folder first, so Claude can read your plan.")
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space12) {
            Text(verbatim: "\(number)")
                .font(.capyNum)
                .foregroundStyle(CapyTheme.accentText)
            Text(verbatim: text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
        .capyListRow()
    }
}
