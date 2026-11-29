import Foundation

/// Share-safe file-name sanitising for the app shell's exports (`BlockPDFRenderer.pdfFileName(for:)`
/// — issue #197/#198's plan/report PDFs). Strips path-hostile characters from a user-entered title;
/// a title that sanitises down to nothing falls back to a caller-supplied default rather than
/// producing an empty or all-whitespace file name.
///
/// Per issue #321, user-facing strings do not live in the package: `fallback` takes a plain,
/// non-localized default here, and a caller that shows the result to the user supplies its own
/// localized string at the call site — the same shape issue #321 gave `StarterBlockSeeder.seed(name:)`.
nonisolated public enum ExportFileName {
    /// The characters stripped out: `/ \ : ? % * | " < >` — illegal or awkward in a file name
    /// across the platforms an exported file could travel to via the share sheet.
    private static let hostileCharacters = CharacterSet(charactersIn: "/\\:?%*|\"<>")

    /// `title` with every hostile character removed and surrounding whitespace trimmed; falls
    /// back to `fallback` if that leaves nothing (a title made only of hostile characters, or
    /// only whitespace). A clean title passes through unchanged.
    public static func sanitized(_ title: String, fallback: String = "Export") -> String {
        let stripped = title
            .components(separatedBy: hostileCharacters)
            .joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty ? fallback : stripped
    }
}
