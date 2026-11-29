import Foundation

/// The Claude Desktop extension the app carries (issue #620). The app build packs the Mac
/// extension (`capybara.mcpb`), the planning guide and a stamp into the bundle folder
/// `ClaudeExtension/`; the app copies them into `Claude Desktop/` in the exchange folder whenever
/// the stamp there differs, so the Mac gets the extension that belongs to the installed app over
/// iCloud. Installing it in Claude Desktop stays a double-click: the app can't do that.
nonisolated public enum InterchangeClaudeExtension {
    /// The folder in the app bundle the build phase fills.
    public static let bundleFolderName = "ClaudeExtension"
    /// The subfolder of the exchange folder the app copies it into.
    public static let folderName = "Claude Desktop"
    /// "<extension version> <content hash>", written last, so an interrupted copy is retried.
    public static let stampFileName = "version.txt"
    public static let extensionFileName = "capybara.mcpb"
    public static let guideFileName = "claude-desktop-anleitung.md"
    /// Every file the bundle folder holds, stamp last.
    public static let fileNames = [extensionFileName, guideFileName, stampFileName]

    /// The extension version a stamp names (its first word), nil for an empty stamp.
    public static func version(ofStamp stamp: String) -> String? {
        stamp.split(whereSeparator: \.isWhitespace).first.map(String.init)
    }

    /// The content hash a stamp names (its second word), nil without one.
    public static func hash(ofStamp stamp: String) -> String? {
        let words = stamp.split(whereSeparator: \.isWhitespace)
        return words.count > 1 ? String(words[1]) : nil
    }

    /// Review M2: whether the extension waiting in `Claude Desktop/` should replace the running one.
    /// A newer version always does, an older one never (no downgrade after the app went back a
    /// version). With the same version the hashes decide, so a change that forgot the version bump
    /// is still offered; without the running stamp (a hand-built extension) they can't, and nothing
    /// is offered.
    public static func offersUpdate(runningVersion: String, runningStamp: String?, waitingStamp: String?) -> Bool {
        guard let waitingStamp, let waitingVersion = version(ofStamp: waitingStamp) else { return false }
        switch waitingVersion.compare(runningVersion, options: .numeric) {
        case .orderedAscending:
            return false
        case .orderedDescending:
            return true
        case .orderedSame:
            guard let running = runningStamp.flatMap(hash(ofStamp:)), let waiting = hash(ofStamp: waitingStamp)
            else { return false }
            return running != waiting
        }
    }

    /// Copies the bundled files into `<exchange>/Claude Desktop/` unless the stamp there already
    /// matches. `write` does the actual (coordinated) write. Returns whether it copied; a bundle
    /// without the folder (a build whose phase couldn't pack it) copies nothing. Throws when a
    /// bundled file can't be read or written.
    @discardableResult
    public static func copyIfNeeded(
        from bundled: URL, into exchange: URL, write: (Data, URL) throws -> Void
    ) throws -> Bool {
        let bundledStamp = bundled.appending(path: stampFileName)
        guard let stamp = try? Data(contentsOf: bundledStamp), !stamp.isEmpty else { return false }
        let target = exchange.appending(path: folderName, directoryHint: .isDirectory)
        if let existing = try? Data(contentsOf: target.appending(path: stampFileName)), existing == stamp {
            return false
        }
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        for name in fileNames where name != stampFileName {
            let data = try Data(contentsOf: bundled.appending(path: name))
            try write(data, target.appending(path: name))
        }
        try write(stamp, target.appending(path: stampFileName))
        return true
    }
}
