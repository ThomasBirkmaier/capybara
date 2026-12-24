import AppIntents

/// Issue #1093: "Start today's session" for Siri, Spotlight and the Shortcuts app, with no setup.
/// The Lock Screen, Control Center and the Action button reach the same intent through the widget
/// extension's control (`TodaysSessionControl`).
nonisolated struct CapybaraShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartTodaysSessionIntent(),
            phrases: [
                "Start today's session in \(.applicationName)",
                "Open today's session in \(.applicationName)",
                "Start training with \(.applicationName)"
            ],
            shortTitle: "Today's session",
            systemImageName: "play.circle"
        )
    }
}
