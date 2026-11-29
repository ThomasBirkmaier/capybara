import Foundation
import Testing
@testable import CapybaraTraining

/// `FolderIdentity.isSameFolder`: the backup folder warns only when it really is the Claude
/// exchange folder, not when two folders merely share a name (issue #567).
@Suite("FolderIdentity")
struct FolderIdentityTests {

    @Test("two folders with the same name in different places are different folders")
    func sr_f7dfc47b_ak_y37f_sameNameDifferentParent() {
        let backup = URL(filePath: "/iCloud/Backup/Capybara", directoryHint: .isDirectory)
        let claude = URL(filePath: "/iCloud/Claude/Capybara", directoryHint: .isDirectory)
        #expect(!FolderIdentity.isSameFolder(backup, claude))
    }

    @Test("the same folder picked twice is the same folder")
    func sr_f7dfc47b_ak_y37f_samePath() {
        let first = URL(filePath: "/iCloud/Capybara", directoryHint: .isDirectory)
        let second = URL(filePath: "/iCloud/Capybara", directoryHint: .isDirectory)
        #expect(FolderIdentity.isSameFolder(first, second))
    }

    @Test("a trailing slash or a `..` detour doesn't make it a different folder")
    func sr_f7dfc47b_ak_y37f_normalizedSpellings() {
        let plain = URL(filePath: "/iCloud/Capybara", directoryHint: .notDirectory)
        let slashed = URL(filePath: "/iCloud/Capybara/", directoryHint: .isDirectory)
        let detour = URL(filePath: "/iCloud/Other/../Capybara", directoryHint: .isDirectory)
        #expect(FolderIdentity.isSameFolder(plain, slashed))
        #expect(FolderIdentity.isSameFolder(plain, detour))
    }

    @Test("a folder inside the other one is a different folder")
    func sr_f7dfc47b_ak_y37f_nestedFolder() {
        let parent = URL(filePath: "/iCloud/Capybara", directoryHint: .isDirectory)
        let child = URL(filePath: "/iCloud/Capybara/Capybara", directoryHint: .isDirectory)
        #expect(!FolderIdentity.isSameFolder(parent, child))
    }

    @Test("a symlinked path resolves to the folder it points at")
    func sr_f7dfc47b_ak_y37f_symlinkResolves() throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "FolderIdentityTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let real = root.appending(path: "Real", directoryHint: .isDirectory)
        let link = root.appending(path: "Link", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        #expect(FolderIdentity.isSameFolder(real, link))
    }
}
