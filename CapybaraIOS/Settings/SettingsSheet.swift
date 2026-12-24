import SwiftUI

/// Settings as a sheet (issue #515): opened from the gear on Today instead of its own tab.
struct SettingsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SettingsScreen()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }
}

/// The gear that opens `SettingsSheet`, in Today's header (issue #572: the only gear, shown as a
/// round glass button like the system's toolbar buttons).
struct SettingsHeaderButton: View {
    @Environment(AppRouter.self) private var router

    var body: some View {
        Button {
            router.isSettingsPresented = true
        } label: {
            Image(systemName: "gearshape")
                .font(.capyRowTitle.weight(.semibold))
                // The circle keeps its size, so the gear stops growing before it leaves it.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(CapyTheme.ink)
                .frame(width: CapyTheme.minTarget, height: CapyTheme.minTarget)
                .contentShape(Circle())
        }
        .buttonStyle(.capyPress)
        .glassEffect(.regular.interactive(), in: Circle())
        .accessibilityLabel(Text("Settings"))
    }
}
