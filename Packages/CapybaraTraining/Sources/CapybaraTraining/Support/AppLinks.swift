import Foundation

/// Addresses the app opens in the browser, only when the athlete taps them (issue #883). Nothing
/// is sent with them: opening the page is all that leaves the phone.
nonisolated public enum AppLinks {
    /// The privacy policy on the product page, linked from Settings › About. App Review
    /// Guideline 5.1.1(i) asks for it inside the app as well as in App Store Connect.
    public static let privacyPolicy = URL(string: "https://thomasbirkmaier.github.io/capybara-web/privacy.html")
}
