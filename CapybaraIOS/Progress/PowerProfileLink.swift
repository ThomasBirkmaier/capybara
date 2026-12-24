import SwiftUI

/// Issue #1098: where a ride or a chart misses a value of the power profile, the hint opens the
/// power profile right there, as the sheet Progress › Bike opens (`PowerProfileEditSheet`), instead
/// of naming the way to it.
struct PowerProfileLink: View {
    /// Already localized: the hints come from `String(localized:)`.
    private let title: String
    private let systemImage: String?

    @State private var isEditing = false

    init(_ title: String, systemImage: String? = nil) {
        self.title = title
        self.systemImage = systemImage
    }

    var body: some View {
        CapyGuideLink(verbatim: title, systemImage: systemImage, hint: "Opens the power profile") {
            isEditing = true
        }
        .sheet(isPresented: $isEditing) {
            PowerProfileEditSheet()
        }
    }
}
