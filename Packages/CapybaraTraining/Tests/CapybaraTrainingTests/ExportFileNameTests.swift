import Testing
@testable import CapybaraTraining

/// `ExportFileName.sanitized(_:fallback:)`: the share-safe file-name sanitising behind
/// `BlockPDFRenderer.pdfFileName(for:)` (issue #324's extraction — the localized fallback stays
/// a shell-supplied parameter per issue #321).
@Suite("ExportFileName")
struct ExportFileNameTests {

    @Test("a title made only of hostile characters falls back")
    func sr_0b267af4_ak_np5j_hostileOnlyTitleFallsBack() {
        #expect(ExportFileName.sanitized("???", fallback: "Training plan") == "Training plan")
        #expect(ExportFileName.sanitized("//", fallback: "Training plan") == "Training plan")
    }

    @Test("a whitespace-only title falls back")
    func sr_0b267af4_ak_np5j_whitespaceOnlyTitleFallsBack() {
        #expect(ExportFileName.sanitized("   ", fallback: "Training plan") == "Training plan")
    }

    @Test("hostile characters are stripped, whitespace collapsed from the ends, no extension added")
    func sr_0b267af4_ak_np5j_mixedTitleStripsAndTrims() {
        #expect(ExportFileName.sanitized("My/Block: Peak?", fallback: "Training plan") == "MyBlock Peak")
    }

    @Test("a clean title passes through unchanged")
    func sr_0b267af4_ak_np5j_cleanTitlePassesThroughUnchanged() {
        #expect(ExportFileName.sanitized("Peak Week", fallback: "Training plan") == "Peak Week")
    }

    @Test("the fallback parameter has a plain, non-localized default")
    func sr_0b267af4_ak_np5j_fallbackHasAPlainDefault() {
        #expect(ExportFileName.sanitized("???") == "Export")
    }
}
