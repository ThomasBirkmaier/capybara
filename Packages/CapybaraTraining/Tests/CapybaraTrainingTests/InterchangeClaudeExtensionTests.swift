import Testing
import Foundation
@testable import CapybaraTraining

/// Issue #620: the app copies the Claude Desktop extension it carries into the exchange folder.
@Suite("InterchangeClaudeExtension")
struct InterchangeClaudeExtensionTests {

    private func makeDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "capybara-ext-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A bundle folder as the build phase leaves it.
    private func makeBundle(stamp: String, extensionBytes: String = "zip") throws -> URL {
        let bundle = try makeDirectory()
        try Data(extensionBytes.utf8).write(to: bundle.appending(path: InterchangeClaudeExtension.extensionFileName))
        try Data("# Anleitung".utf8).write(to: bundle.appending(path: InterchangeClaudeExtension.guideFileName))
        try Data(stamp.utf8).write(to: bundle.appending(path: InterchangeClaudeExtension.stampFileName))
        return bundle
    }

    private func copy(_ bundle: URL, into exchange: URL) throws -> Bool {
        try InterchangeClaudeExtension.copyIfNeeded(from: bundle, into: exchange) { data, url in
            try data.write(to: url, options: .atomic)
        }
    }

    private func folderFile(_ exchange: URL, _ name: String) -> String? {
        let url = exchange.appending(path: InterchangeClaudeExtension.folderName).appending(path: name)
        return (try? Data(contentsOf: url)).flatMap { String(data: $0, encoding: .utf8) }
    }

    @Test("A new folder gets the extension, the guide and the stamp")
    func sr_b8670872_ak_jx7v_firstCopy() throws {
        let exchange = try makeDirectory()
        let bundle = try makeBundle(stamp: "1.6.0 abc\n")
        #expect(try copy(bundle, into: exchange))
        #expect(folderFile(exchange, InterchangeClaudeExtension.extensionFileName) == "zip")
        #expect(folderFile(exchange, InterchangeClaudeExtension.guideFileName) == "# Anleitung")
        #expect(folderFile(exchange, InterchangeClaudeExtension.stampFileName) == "1.6.0 abc\n")
    }

    @Test("The same stamp copies nothing; a new one replaces the files")
    func sr_b8670872_ak_w4fg_onlyOnChange() throws {
        let exchange = try makeDirectory()
        #expect(try copy(try makeBundle(stamp: "1.6.0 abc"), into: exchange))
        #expect(try !copy(try makeBundle(stamp: "1.6.0 abc", extensionBytes: "other"), into: exchange))
        #expect(folderFile(exchange, InterchangeClaudeExtension.extensionFileName) == "zip")
        #expect(try copy(try makeBundle(stamp: "1.7.0 def", extensionBytes: "new"), into: exchange))
        #expect(folderFile(exchange, InterchangeClaudeExtension.extensionFileName) == "new")
        #expect(folderFile(exchange, InterchangeClaudeExtension.stampFileName) == "1.7.0 def")
    }

    @Test("A bundle without the packed extension copies nothing")
    func sr_b8670872_ak_w4fg_noBundle() throws {
        let exchange = try makeDirectory()
        let empty = try makeDirectory()
        #expect(try !copy(empty, into: exchange))
        #expect(!FileManager.default.fileExists(
            atPath: exchange.appending(path: InterchangeClaudeExtension.folderName).path(percentEncoded: false)
        ))
    }

    @Test("The stamp is written last, so a failed copy is retried")
    func sr_b8670872_ak_jx7v_stampLast() throws {
        let exchange = try makeDirectory()
        let bundle = try makeBundle(stamp: "1.6.0 abc")
        var written: [String] = []
        _ = try InterchangeClaudeExtension.copyIfNeeded(from: bundle, into: exchange) { data, url in
            written.append(url.lastPathComponent)
            try data.write(to: url)
        }
        #expect(written.last == InterchangeClaudeExtension.stampFileName)
        #expect(written.count == InterchangeClaudeExtension.fileNames.count)
    }

    @Test("The stamp's first word is the version")
    func sr_b8670872_ak_jx7v_stampVersion() {
        #expect(InterchangeClaudeExtension.version(ofStamp: "1.6.0 abc123\n") == "1.6.0")
        #expect(InterchangeClaudeExtension.version(ofStamp: "  \n") == nil)
    }

    @Test("The stamp's second word is the content hash")
    func sr_b8670872_ak_jx7v_stampHash() {
        #expect(InterchangeClaudeExtension.hash(ofStamp: "1.8.0 abc123\n") == "abc123")
        #expect(InterchangeClaudeExtension.hash(ofStamp: "1.8.0\n") == nil)
    }

    @Test("Review M2: a newer or changed waiting extension is offered, an older one never")
    func sr_b8670872_ak_w4fg_offersUpdate() {
        func offers(_ running: String?, _ waiting: String?) -> Bool {
            InterchangeClaudeExtension.offersUpdate(runningVersion: "1.8.0", runningStamp: running, waitingStamp: waiting)
        }
        #expect(offers("1.8.0 aaa", "1.9.0 bbb"))
        #expect(offers(nil, "1.10.0 bbb"))            // numeric, not lexical
        #expect(!offers("1.8.0 aaa", "1.7.0 bbb"))    // no downgrade
        #expect(!offers("1.8.0 aaa", "1.8.0 aaa"))
        #expect(offers("1.8.0 aaa", "1.8.0 bbb\n"))   // same number, new content
        #expect(!offers(nil, "1.8.0 bbb"))            // a hand-built server can't tell
        #expect(!offers("1.8.0 aaa", nil))
        #expect(!offers("1.8.0 aaa", " \n"))
    }
}
