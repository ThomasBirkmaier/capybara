import Foundation
import Testing

/// `scripts/build-info/generate.sh`, which the app's "Generate BuildInfo.swift" build phase runs
/// to fill Settings › About (issue #888). Each test builds a throwaway Git repository in the
/// temporary folder, runs the script on it the way the build phase does and reads the branch and
/// commit it wrote. Before the fix, a build from a Git worktree showed "unknown" for both.
@Suite("Build info script")
struct BuildInfoScriptTests {
    @Test("A checkout of main names main and the commit")
    func sr_e93d13_ak_vp89_branchCheckout() throws {
        let repo = try Repo()
        defer { repo.remove() }
        let info = try repo.generate(sourceRoot: repo.root)
        #expect(info.branch == "main")
        let head = try repo.shortHead()
        #expect(info.commit == head)
    }

    @Test("A Git worktree names its branch and commit, not unknown")
    func sr_e93d13_ak_nt1k_worktree() throws {
        let repo = try Repo()
        defer { repo.remove() }
        let worktree = repo.base.appending(path: "worktree")
        try repo.git("worktree", "add", "-q", "-b", "app-store-build", worktree.path)
        var isFolder: ObjCBool = false
        // The case the fix is about: in a worktree .git is a file pointing at the repository.
        let dotGit = worktree.appending(path: ".git").path
        #expect(FileManager.default.fileExists(atPath: dotGit, isDirectory: &isFolder))
        #expect(!isFolder.boolValue)

        let info = try repo.generate(sourceRoot: worktree)
        #expect(info.branch == "app-store-build")
        let head = try repo.shortHead()
        #expect(info.commit == head)
    }

    @Test("A detached commit with a tag names the tag")
    func sr_e93d13_ak_qfcy_detachedTag() throws {
        let repo = try Repo()
        defer { repo.remove() }
        try repo.git("tag", "v2.6")
        try repo.git("checkout", "-q", "--detach")
        let info = try repo.generate(sourceRoot: repo.root)
        #expect(info.branch == "v2.6")
        let head = try repo.shortHead()
        #expect(info.commit == head)
    }

    @Test("A folder outside Git gives unknown and still succeeds")
    func sr_e93d13_ak_sbd0_noCheckout() throws {
        let repo = try Repo()
        defer { repo.remove() }
        let plain = repo.base.appending(path: "plain")
        try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
        let info = try repo.generate(sourceRoot: plain)
        #expect(info.branch == "unknown")
        #expect(info.commit == "unknown")
        #expect(info.version == "2.6")
    }

    @Test("About shows the version alone and the date without a time zone; data keeps the build")
    func sr_e93d13_ak_dndr_versionAndDateForAbout() throws {
        let repo = try Repo()
        defer { repo.remove() }
        let info = try repo.generate(sourceRoot: repo.root)
        #expect(info.version == "2.6")
        #expect(info.fullVersion == "2.6 (2)")
        let pattern = #"^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$"#
        #expect(
            info.buildDate.range(of: pattern, options: .regularExpression) != nil,
            "build date was \(info.buildDate)"
        )
    }
}

/// The values the script wrote into BuildInfo.swift.
private struct GeneratedInfo {
    let version: String
    let fullVersion: String
    let branch: String
    let commit: String
    let buildDate: String
}

/// A throwaway repository with one commit on main, under its own temporary folder.
private struct Repo {
    let base: URL
    let root: URL

    /// The repository root (Tests/CapybaraTrainingTests → five levels up).
    static let script = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "scripts/build-info/generate.sh")

    init() throws {
        base = FileManager.default.temporaryDirectory
            .appending(path: "capybara-buildinfo-\(UUID().uuidString)")
        root = base.appending(path: "repo")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try git("init", "-q", "-b", "main")
        try git("-c", "user.name=Alex", "-c", "user.email=alex", "commit", "-q", "--allow-empty", "-m", "first")
    }

    func shortHead() throws -> String {
        String(try git("rev-parse", "HEAD").prefix(7))
    }

    func remove() {
        try? FileManager.default.removeItem(at: base)
    }

    @discardableResult
    func git(_ arguments: String...) throws -> String {
        try run("/usr/bin/env", ["git", "-C", root.path] + arguments)
    }

    /// Runs the script like the build phase and reads the values it wrote.
    func generate(sourceRoot: URL) throws -> GeneratedInfo {
        let output = base.appending(path: "BuildInfo-\(UUID().uuidString).swift")
        try run("/bin/bash", [Self.script.path, sourceRoot.path, output.path, "2.6", "2"])
        let text = try String(contentsOf: output, encoding: .utf8)
        func value(_ name: String) -> String {
            let prefix = "static let \(name) = \""
            guard let line = text.split(separator: "\n").first(where: { $0.contains(prefix) }),
                  let start = line.range(of: prefix)
            else { return "" }
            return String(line[start.upperBound...].dropLast())
        }
        return GeneratedInfo(
            version: value("version"), fullVersion: value("fullVersion"), branch: value("branch"),
            commit: value("commit"), buildDate: value("buildDate")
        )
    }

    @discardableResult
    private func run(_ executable: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        // Neither the machine's nor the user's Git settings (signing, hooks) may change the result.
        var environment = ProcessInfo.processInfo.environment
        environment["GIT_CONFIG_GLOBAL"] = "/dev/null"
        environment["GIT_CONFIG_NOSYSTEM"] = "1"
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        // Not waitUntilExit(): it spins the main run loop, and these tests run on the main actor,
        // so it fires timers that other tests left behind there, such as a SwiftData context's
        // autosave after its container is gone, which traps (issue #1085: the whole test process
        // died with signal 5 under load). The handler runs on a background queue.
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { @Sendable _ in exited.signal() }
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        exited.wait()
        guard process.terminationStatus == 0 else {
            let command = "\(executable) \(arguments.joined(separator: " "))"
            throw ScriptError.failed(command, process.terminationStatus)
        }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private enum ScriptError: Error {
    case failed(String, Int32)
}
