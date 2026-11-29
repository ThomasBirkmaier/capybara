import CapybaraTraining
import Foundation

/// Why a tool could not read the exchange folder. The message goes to Claude as is.
nonisolated public struct ExchangeError: Error, Equatable, Sendable {
    public var message: String

    public init(_ message: String) {
        self.message = message
    }
}

/// The Claude exchange folder the app writes into (Settings › Claude exchange), synced to the Mac
/// by iCloud Drive. Reads the two export files (issue #507), re-reading a file only when its size or
/// modification date changed, and writes nothing but new `.capyplan` files (`PlanTools`) and the
/// coach notebook (`CoachNotesTools`).
public final class ExchangeFolder {
    /// iCloud Drive › Capybara-Claude, the folder the app recommends.
    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(
            path: "Library/Mobile Documents/com~apple~CloudDocs/Capybara-Claude", directoryHint: .isDirectory
        )
    }

    public let url: URL
    /// The exchange folder itself: `url`, or for a coached athlete's folder its parent's (review L1).
    public let root: URL

    private struct Stamp: Equatable {
        var size: Int
        var modified: Date
    }

    private var context: (stamp: Stamp, value: InterchangeCompactExport.Context)?
    private var history: (stamp: Stamp, value: InterchangeCompactExport.History)?
    /// Issue #579: the coached athletes' folders, each read (and cached) like this one.
    private var athleteFolders: [String: ExchangeFolder] = [:]

    public init(url: URL, root: URL? = nil) {
        self.url = url
        self.root = root ?? url
    }

    /// The stamp of the extension the app left in `Claude Desktop/` (issue #620), nil without one.
    public func waitingExtensionStamp() -> String? {
        let stamp = root
            .appending(path: InterchangeClaudeExtension.folderName, directoryHint: .isDirectory)
            .appending(path: InterchangeClaudeExtension.stampFileName)
        return try? String(contentsOf: stamp, encoding: .utf8)
    }

    /// `Export/capybara-context.json` (issue #625), or the file in the folder itself while an app
    /// from before #625 still writes it there.
    public var contextURL: URL { exportFile(InterchangeCompactExport.contextFileName) }
    public var historyURL: URL { exportFile(InterchangeCompactExport.historyFileName) }

    /// `Plans/`: where Claude saves plans and the app looks for them (issue #625).
    public var plansURL: URL { InterchangeFolderLayout.plansFolder(in: url) }

    /// `Export/<name>`, falling back to `<name>` in the folder itself when only that exists.
    func exportFile(_ name: String) -> URL {
        let current = InterchangeFolderLayout.exportFile(name, in: url)
        let legacy = url.appending(path: name)
        return Self.isPresent(current) || !Self.isPresent(legacy) ? current : legacy
    }

    /// The file or its iCloud placeholder exists.
    static func isPresent(_ file: URL) -> Bool {
        FileManager.default.fileExists(atPath: file.path)
            || FileManager.default.fileExists(atPath: iCloudPlaceholder(for: file).path)
    }

    /// The context file; throws when the folder or the file is missing or unreadable.
    public func loadContext() throws(ExchangeError) -> InterchangeCompactExport.Context {
        try checkFolder()
        let current = try fileStamp(of: contextURL, missing: """
            No \(InterchangeCompactExport.contextFileName) in \(url.path). In Capybara, choose this folder under \
            Settings › Claude exchange (or tap "Export now"), then wait for iCloud to sync.
            """)
        if let context, context.stamp == current { return context.value }
        let value = try decode(InterchangeCompactExport.Context.self, at: contextURL)
        context = (current, value)
        return value
    }

    /// The history file, or nil when the folder has none yet (the app writes it when it goes to the
    /// background).
    public func loadHistory() throws(ExchangeError) -> InterchangeCompactExport.History? {
        try checkFolder()
        guard Self.isPresent(historyURL) else { return nil }
        let current = try fileStamp(of: historyURL, missing: "\(historyURL.lastPathComponent) disappeared.")
        if let history, history.stamp == current { return history.value }
        let value = try decode(InterchangeCompactExport.History.self, at: historyURL)
        history = (current, value)
        return value
    }

    // MARK: - Coached athletes (issue #579)

    /// `Athletes/<folder>/`: the files of one coached athlete, the same as in this folder.
    public func athleteFolder(named folder: String) -> ExchangeFolder {
        if let cached = athleteFolders[folder] { return cached }
        let child = ExchangeFolder(url: athletesRoot.appending(path: folder, directoryHint: .isDirectory), root: root)
        athleteFolders[folder] = child
        return child
    }

    /// The names of the coached athletes' folders that hold a context file, sorted.
    public func athleteFolderNames() -> [String] {
        let root = athletesRoot
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return names
            .filter { !$0.hasPrefix(".") }
            .filter { name in
                let folder = root.appending(path: name, directoryHint: .isDirectory)
                let name = InterchangeCompactExport.contextFileName
                return Self.isPresent(InterchangeFolderLayout.exportFile(name, in: folder))
                    || Self.isPresent(folder.appending(path: name))
            }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// `Athletes/`, or `athletes/` on a case-sensitive volume an app from before #625 wrote.
    var athletesRoot: URL {
        let current = url.appending(path: InterchangeAthlete.foldersDirectory, directoryHint: .isDirectory)
        let legacy = url.appending(path: InterchangeFolderLayout.Legacy.athletesDirectory, directoryHint: .isDirectory)
        let useCurrent = FileManager.default.fileExists(atPath: current.path)
            || !FileManager.default.fileExists(atPath: legacy.path)
        return useCurrent ? current : legacy
    }

    /// Both files merged into one view (`ExchangeData`).
    public func load() throws(ExchangeError) -> ExchangeData {
        let context = try loadContext()
        return ExchangeData(context: context, history: try loadHistory())
    }

    // MARK: - Reading

    private func checkFolder() throws(ExchangeError) {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw ExchangeError("""
                The exchange folder \(url.path) doesn't exist. Set the folder in the extension's settings in \
                Claude Desktop to the folder chosen in Capybara under Settings › Claude exchange.
                """)
        }
    }

    /// Size and modification date; for a file iCloud hasn't downloaded yet, asks for the download.
    private func fileStamp(of file: URL, missing: String) throws(ExchangeError) -> Stamp {
        let path = file.path
        if let attributes = try? FileManager.default.attributesOfItem(atPath: path),
           let size = attributes[.size] as? Int, let modified = attributes[.modificationDate] as? Date {
            return Stamp(size: size, modified: modified)
        }
        let placeholder = Self.iCloudPlaceholder(for: file)
        if FileManager.default.fileExists(atPath: placeholder.path) {
            try? FileManager.default.startDownloadingUbiquitousItem(at: file)
            throw ExchangeError(
                "\(file.lastPathComponent) is still in iCloud and is being downloaded. Try again in a moment."
            )
        }
        throw ExchangeError(missing)
    }

    /// `.<name>.icloud`: what iCloud Drive leaves in place of a file it keeps only in the cloud.
    static func iCloudPlaceholder(for file: URL) -> URL {
        file.deletingLastPathComponent().appending(path: ".\(file.lastPathComponent).icloud")
    }

    /// Reads the file (the app replaces it atomically, so a read never sees half a file; a file iCloud
    /// keeps only in the cloud is downloaded by the read), then decodes it with the v2 decoder.
    private func decode<T: Decodable>(_ type: T.Type, at file: URL) throws(ExchangeError) -> T {
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch {
            throw ExchangeError("Could not read \(file.lastPathComponent): \(error.localizedDescription)")
        }
        do {
            return try InterchangeExportEncoder.decodeCompact(type, from: data)
        } catch {
            throw ExchangeError(Self.unreadableMessage(
                file: file.lastPathComponent, error: "\(error)", waitingStamp: waitingExtensionStamp()
            ))
        }
    }

    /// Review L1: a file the app wrote with values this extension doesn't know yet usually means the
    /// extension is older than the app, so the message points at the extension waiting in the folder.
    static func unreadableMessage(file: String, error: String, waitingStamp: String?) -> String {
        let waiting = waitingStamp.flatMap(InterchangeClaudeExtension.version(ofStamp:))
        if let waiting, waiting.compare(MCPServer.version, options: .numeric) == .orderedDescending {
            return """
                \(file) can't be read by this Capybara extension (\(MCPServer.version)) (\(error)). The app \
                probably writes something newer: tell the athlete to install the extension \(waiting) waiting \
                in the exchange folder (double-click Claude Desktop/capybara.mcpb, choose "Install", then start \
                a new conversation).
                """
        }
        return """
            \(file) is not a readable capybara.export v2 file (\(error)). Is the app up to date? Tap \
            "Export now" in Capybara.
            """
    }
}
