import LinkPresentation
import Photos
import UIKit
import CapybaraTraining

/// The ride's share image on its way out (issue #482): as a PNG named after the ride, so Files
/// and other apps show "Endurance 60 min.png", with a link preview carrying the image and the
/// name, so the share sheet's header shows the picture instead of a placeholder. Image files get
/// the share sheet's "Save Image" action, which needs `NSPhotoLibraryAddUsageDescription`.
final class RideImageItem: NSObject, UIActivityItemSource {
    let url: URL
    let image: UIImage
    let title: String

    init(url: URL, image: UIImage, title: String) {
        self.url = url
        self.image = image
        self.title = title
    }

    /// Writes `image` as `<name>.png` into a fresh export directory; nil when that fails.
    static func make(image: UIImage, name: String) -> RideImageItem? {
        let base = RideFitBuilder.safeFileName(name)
        let title = base.isEmpty ? String(localized: "Ride") : base
        guard let data = image.pngData() else { return nil }
        do {
            BlockPDFRenderer.sweepStaleExports()
            let url = try BlockPDFRenderer.makeExportDirectory().appendingPathComponent(title + ".png")
            try data.write(to: url, options: .atomic)
            return RideImageItem(url: url, image: image, title: title)
        } catch {
            return nil
        }
    }

    func activityViewControllerPlaceholderItem(_ controller: UIActivityViewController) -> Any {
        url
    }

    func activityViewController(
        _ controller: UIActivityViewController, itemForActivityType activityType: UIActivity.ActivityType?
    ) -> Any? {
        url
    }

    func activityViewControllerLinkMetadata(_ controller: UIActivityViewController) -> LPLinkMetadata? {
        let metadata = LPLinkMetadata()
        metadata.title = title
        metadata.originalURL = url
        metadata.url = url
        metadata.imageProvider = NSItemProvider(object: image)
        metadata.iconProvider = NSItemProvider(object: image)
        return metadata
    }
}

/// "Save to Photos" for the share image (issue #482), straight into the library with add-only
/// access — no detour through Files.
enum RidePhotoSaver {
    enum Outcome {
        case saved
        case denied
        case failed
    }

    static func save(_ image: UIImage) async -> Outcome {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return .denied }
        do {
            // Runs on the library's queue, never on the main actor.
            try await PHPhotoLibrary.shared().performChanges { @Sendable in
                _ = PHAssetChangeRequest.creationRequestForAsset(from: image)
            }
            return .saved
        } catch {
            return .failed
        }
    }
}
