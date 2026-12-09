import Foundation
import Testing
@testable import CapybaraTraining

/// The privacy policy link in Settings › About (issue #883).
struct AppLinksTests {
    @Test("The privacy policy link opens the product page's privacy page over HTTPS")
    func sr_e64bfc_ak_dsyj_privacyPolicyAddress() throws {
        let url = try #require(AppLinks.privacyPolicy)
        #expect(url.absoluteString == "https://thomasbirkmaier.github.io/capybara-web/privacy.html")
        #expect(url.scheme == "https")
        #expect(url.query == nil)
        #expect(url.fragment == nil)
    }
}
