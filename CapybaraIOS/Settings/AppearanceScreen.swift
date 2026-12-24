import SwiftUI
import CapybaraTraining
import CapybaraDesignTokens

/// Settings › Appearance (issue #954): the five color schemes, each with a small preview drawn
/// in its own colors, and a checkmark at the picked one. Light and dark follow the system.
///
/// Picking stores the scheme at once; the app applies it when Settings closes (`RootTabView`),
/// so the open Settings keep their colors meanwhile and the previews show the new ones. While a
/// strength session or a ride is open the schemes can't be picked (`ThemeSwitchGate`).
struct AppearanceScreen: View {
    @Environment(ThemeStore.self) private var themeStore
    @Environment(AppRouter.self) private var router
    @Environment(SensorHub.self) private var sensors
    @AppStorage(ActiveWorkoutState.storageKey) private var workoutStateRaw = ""
    @AppStorage(ActiveRideState.storageKey) private var rideStateRaw = ""

    private var isLocked: Bool {
        ThemeSwitchGate.isLocked(
            hasActiveWorkout: !workoutStateRaw.isEmpty,
            hasActiveRide: !rideStateRaw.isEmpty,
            hasSessionScreen: router.workoutRoute != nil,
            holdsDevices: sensors.isHeldByRide
        )
    }

    var body: some View {
        let isLocked = self.isLocked
        // Issue #957: the mockup's Appearance screen: a "Colors" subhead, the five schemes in one
        // row card, the footnote below it.
        ScrollView {
            VStack(alignment: .leading, spacing: CapyTheme.space8) {
                Text("Colors")
                    .capySubhead()
                    .foregroundStyle(CapyTheme.muted)
                    .padding(.horizontal, CapyTheme.textInset)
                    .accessibilityAddTraits(.isHeader)
                CapyRowGroup {
                    ForEach(Array(AppearanceTheme.allCases.enumerated()), id: \.element) { index, theme in
                        if index > 0 {
                            CapyRowDivider(afterBadge: false)
                                .padding(.leading, Self.previewSize + CapyTheme.space12)
                        }
                        themeRow(theme)
                    }
                }
                .disabled(isLocked)
                .opacity(isLocked ? 0.5 : 1)
                footer(isLocked: isLocked)
                    .font(.capyCaption)
                    .foregroundStyle(CapyTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, CapyTheme.textInset)
            }
            .padding(.top, CapyTheme.space24)
            .padding(.horizontal, CapyTheme.screenMargin)
            .padding(.bottom, CapyTheme.sectionGap)
        }
        .background(CapyTheme.background)
        .navigationTitle("Appearance")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// The side of a scheme's preview (`AppearanceThemePreview`).
    static let previewSize: CGFloat = 44

    private func themeRow(_ theme: AppearanceTheme) -> some View {
        let isSelected = theme == themeStore.selected
        return Button {
            themeStore.select(theme)
        } label: {
            HStack(spacing: CapyTheme.space12) {
                AppearanceThemePreview(theme: theme)
                VStack(alignment: .leading, spacing: 2) {
                    Text(theme.displayName)
                        .font(.capyRowTitle)
                        .foregroundStyle(CapyTheme.ink)
                    Text(theme.summary)
                        .font(.capyRowSubtitle)
                        .foregroundStyle(CapyTheme.muted)
                }
                Spacer(minLength: CapyTheme.space8)
                // In the picked scheme's own accent: the first glimpse of it.
                Image(systemName: "checkmark")
                    .font(.capyRowTitle.weight(.semibold))
                    .foregroundStyle(CapyTheme.color(of: theme) { $0.accentText })
                    .frame(width: CapyTheme.rowSymbol)
                    .opacity(isSelected ? 1 : 0)
            }
            .padding(.horizontal, CapyTheme.cardPadding)
            .padding(.vertical, CapyTheme.space12)
            .frame(minHeight: 66)
            .background(CapyTheme.surface)
            .contentShape(Rectangle())
        }
        .buttonStyle(.capyPress)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private func footer(isLocked: Bool) -> some View {
        if isLocked {
            Text("You can change the colors once the session or ride has ended.")
        } else if themeStore.selected != themeStore.applied {
            Text("The new colors apply when you close Settings.")
        } else {
            Text("""
                Colors on charts always mean strength or ride. Heart rate and power zones keep their colors \
                in every scheme.
                """)
        }
    }
}

/// The scheme in miniature (issues #954, #957, as in the mockup): its ground with a hairline edge,
/// a card in its surface color with the accent on it, and a strength and a ride block below, in
/// the scheme's own colors for the current light/dark mode.
struct AppearanceThemePreview: View {
    let theme: AppearanceTheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(color { $0.surface })
                .frame(height: 14)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(color { $0.accent })
                        .frame(width: 14, height: 6)
                        .padding(.leading, CapyTheme.space4)
                }
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(color { $0.strength })
                    .frame(width: 15, height: 12)
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(color { $0.ride })
                    .frame(width: 15, height: 12)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 7)
        .frame(width: AppearanceScreen.previewSize, height: AppearanceScreen.previewSize)
        .background(shape.fill(color { $0.background }))
        .overlay(shape.strokeBorder(color { $0.hairline }, lineWidth: CapyTheme.hairlineWidth))
        .accessibilityHidden(true)
    }

    private func color(_ role: @escaping @Sendable (ThemePalette) -> ThemeColor) -> Color {
        CapyTheme.color(of: theme, role)
    }
}
