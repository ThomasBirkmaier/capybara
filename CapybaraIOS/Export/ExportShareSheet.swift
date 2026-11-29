import SwiftUI
import UIKit

/// The rendered PDF wrapped for `.sheet(item:)`, and the UIKit share-sheet presenter — shared by
/// the block exports' `BlockExportToolbar` modifier so it doesn't have to carry its own private
/// copy.

/// Identifiable wrapper so a rendered file can drive `.sheet(item:)`.
struct ExportedPDF: Identifiable {
    let url: URL
    var id: URL { url }
}

/// The system share sheet (`UIActivityViewController`) — `ShareLink` wants its item up front, so an
/// on-demand-rendered file goes through the UIKit controller instead.
struct ShareSheet: UIViewControllerRepresentable {
    let activityItems: [Any]
    /// Called once the sheet closes with the chosen activity (an app's share extension reports
    /// its own identifier) and whether it completed — `false` when the athlete cancelled. nil =
    /// nobody cares (the PDF exports).
    var onComplete: ((_ activity: UIActivity.ActivityType?, _ completed: Bool) -> Void)?

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
        if let onComplete {
            controller.completionWithItemsHandler = { activity, completed, _, _ in
                Task { @MainActor in onComplete(activity, completed) }
            }
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
