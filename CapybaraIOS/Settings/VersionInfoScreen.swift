import CapybaraTraining
import SwiftUI
import UIKit

/// Read-only "About" sub-screen: build/version metadata generated at build time into
/// `BuildInfo` (the "Generate BuildInfo.swift" build phase runs `scripts/build-info/generate.sh`).
/// Tapping a row copies its value to the clipboard — handy when reporting an issue; "Copy all" copies
/// all four values as one labeled, multi-line string. Below them, the one row that leaves the app:
/// "Privacy policy" opens the product page's privacy policy in the browser (issue #883).
struct VersionInfoScreen: View {
    private enum Field {
        case version, branch, commit, buildDate, all
    }

    @State private var copiedField: Field?
    @State private var copyGeneration = 0

    var body: some View {
        List {
            Section {
                row(.version, label: "Version", value: BuildInfo.version)
                row(.branch, label: "Build branch", value: BuildInfo.branch, monospaced: true)
                row(.commit, label: "Commit", value: BuildInfo.commit, monospaced: true)
                row(.buildDate, label: "Build date", value: BuildInfo.buildDate, monospaced: true)
                row(.all, label: "Copy all", copies: allValuesPayload)
            } footer: {
                Text("Identifies the exact build — useful when reporting an issue.")
            }
            // Issue #883: App Review asks for the privacy policy inside the app. Opens the
            // browser only on a tap and sends nothing with it.
            if let privacyPolicy = AppLinks.privacyPolicy {
                Section {
                    Link(destination: privacyPolicy) {
                        HStack {
                            Text("Privacy policy")
                                .foregroundStyle(CapyTheme.ink)
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .foregroundStyle(CapyTheme.muted)
                                .accessibilityHidden(true)
                        }
                        .contentShape(Rectangle())
                    }
                    .capyListRow()
                } footer: {
                    Text("Opens the product page in your browser. Capybara itself has no account and no server.")
                }
            }
        }
        .textCase(nil)
        .capyListBackground()
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// One tappable copy row. Value rows show and copy `value`; an action row
    /// (the aggregate "Copy all") shows no value and copies `copies` instead.
    private func row(
        _ field: Field, label: LocalizedStringKey, value: String? = nil,
        monospaced: Bool = false, copies payload: String? = nil
    ) -> some View {
        Button {
            if let payload = payload ?? value {
                copy(payload, as: field)
            }
        } label: {
            HStack {
                Text(label)
                    .foregroundStyle(CapyTheme.ink)
                Spacer()
                if copiedField == field {
                    Text("Copied")
                        .foregroundStyle(CapyTheme.muted)
                } else if let value {
                    Text(verbatim: value)
                        .monospaced(monospaced)
                        .foregroundStyle(CapyTheme.muted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.capyPress)
        .capyListRow()
    }

    /// Clipboard payload for "Copy all": deliberately plain English labels
    /// (a bug-report artifact, so it stays deterministic across locales).
    private var allValuesPayload: String {
        """
        Version: \(BuildInfo.version)
        Build branch: \(BuildInfo.branch)
        Commit: \(BuildInfo.commit)
        Build date: \(BuildInfo.buildDate)
        """
    }

    /// Uses a generation token (issue #323) so a same-value re-tap before the previous
    /// indicator expired starts its own timer rather than inheriting the stale one: comparing
    /// only `field` let the FIRST tap's timer clear the SECOND tap's indicator early.
    private func copy(_ value: String, as field: Field) {
        UIPasteboard.general.string = value
        copiedField = field
        copyGeneration += 1
        let generation = copyGeneration
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            if CopyFeedback.shouldClear(expiring: generation, current: copyGeneration) {
                copiedField = nil
            }
        }
    }
}

#Preview {
    NavigationStack {
        VersionInfoScreen()
    }
}
