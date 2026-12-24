import Foundation

/// An import from the paired Edge (issue #799): opens the file channel, finds every activity on
/// the Edge (SR-a0349d), loads the ones the app doesn't have (SR-d6a856) and reads them, so the
/// app shows the usual preview (SR-700df9). A file that doesn't arrive whole is not offered
/// (SR-647bed); a second import while one runs is refused.
@MainActor public final class GarminEdgeImporter {
    /// What the import is doing, for the screen (SR-6d78e9).
    public enum Progress: Equatable, Sendable {
        case connecting
        /// File slots read of all slots to read.
        case searching(read: Int, total: Int)
        /// File `file` of `total` (from 1), with the share of it already received.
        case loading(file: Int, total: Int, share: Double)
    }

    public struct Outcome: Equatable, Sendable {
        /// The loaded activities, read, oldest first.
        public var parsed: [ParsedActivity]
        /// Files that arrived broken or couldn't be read.
        public var failures: [ActivityImportFailure]
        /// Activities found on the Edge, and how many of them the app already had.
        public var found: [GarminEdgeFile]
        public var knownCount: Int
        /// Issue #1116: the files loaded in full, so the files the preview finds in the app
        /// already are remembered (`GarminEdgeSelection.settledFiles`).
        public var loaded: [GarminEdgeFile] = []
        /// What the next search starts from.
        public var memory: GarminEdgeSearchMemory
        /// Why loading stopped early; the files completed before it are in `parsed`.
        public var stopped: GarminEdgeError?
    }

    public private(set) var isRunning = false
    private let minimumSlots: UInt16
    private let margin: UInt16
    /// Issue #1116 (review F2): after this many slots in a row without an answer while the link
    /// is up, the search asks for the Edge's directory; without an answer to that either, the
    /// Edge has gone silent and the import stops as interrupted.
    public static let silentSlotsBeforeCheck = 3

    /// `minimumSlots`: the search reads at least slots 1 to this; `margin`: and this many
    /// beyond the highest slot it ever found in use (SR-a0349d).
    public init(
        minimumSlots: UInt16 = GarminEdgeSearchOrder.minimumSlots, margin: UInt16 = GarminEdgeSearchOrder.margin
    ) {
        self.minimumSlots = minimumSlots
        self.margin = margin
    }

    /// Runs one import over `session`. Throws when the channel can't be opened or the search
    /// breaks off; an interruption while loading ends with the files completed so far.
    public func run(
        _ session: GarminEdgeSession, known: [KnownActivity], memory: GarminEdgeSearchMemory,
        progress: @escaping (Progress) -> Void
    ) async throws -> Outcome {
        guard !isRunning else { throw GarminEdgeError.importRunning }
        isRunning = true
        defer { isRunning = false }

        progress(.connecting)
        try await session.open()
        let search = try await search(session, memory: memory, progress: progress)
        let found = search.found
        let toLoad = GarminEdgeSelection.filesToLoad(found, known: known, settled: memory.settledStarts)
        var outcome = Outcome(
            parsed: [], failures: search.unread, found: found, knownCount: found.count - toLoad.count,
            loaded: toLoad, memory: search.memory, stopped: nil
        )
        for (index, file) in toLoad.enumerated() {
            progress(.loading(file: index + 1, total: toLoad.count, share: 0))
            session.onFileProgress = { received, size in
                let share = size > 0 ? Double(received) / Double(size) : 0
                progress(.loading(file: index + 1, total: toLoad.count, share: share))
            }
            defer { session.onFileProgress = nil }
            do {
                guard let loaded = try await session.read(slot: file.slot, limit: nil) else {
                    outcome.failures.append(.init(fileName: file.fileName, reason: Self.incomplete))
                    continue
                }
                await outcome.append(file: file, data: loaded.data, size: loaded.size)
            } catch let error as GarminEdgeError {
                outcome.stopped = error
                break
            }
        }
        return outcome
    }

    /// What a search found: every activity with its start, the activities the Edge lists that
    /// couldn't be read (review F3), and what the next search starts from.
    private struct Search {
        var found: [GarminEdgeFile] = []
        var unread: [ActivityImportFailure] = []
        var memory: GarminEdgeSearchMemory
    }

    /// Every activity on the Edge with its start: the slots in search order, each by the first
    /// bytes of its file; a slot without a file or that the Edge refuses is skipped. Issue #1116:
    /// a slot the Edge lists is read whatever its number (review F3), one it lists but doesn't
    /// hand over becomes a failure row, and an Edge that stops answering ends the search as
    /// interrupted after `silentSlotsBeforeCheck` slots and an unanswered directory (review F2).
    private func search(
        _ session: GarminEdgeSession, memory: GarminEdgeSearchMemory, progress: (Progress) -> Void
    ) async throws -> Search {
        let listed = try await session.directory().filter(\.isActivity).map(\.slot)
        let listedSet = Set(listed)
        var bound = max(minimumSlots, reach(memory.highestUsedSlot ?? 0))
        var slots = GarminEdgeSearchOrder.slots(listed: listed, emptyLastTime: memory.emptySlots, highest: bound)
        var result = Search(memory: memory)
        var empty: Set<UInt16> = []
        var highestUsed = memory.highestUsedSlot ?? 0
        var silent = 0
        var index = 0
        while index < slots.count {
            let slot = slots[index]
            progress(.searching(read: index, total: slots.count))
            index += 1
            let head: (size: UInt32, data: Data)?
            do {
                head = try await session.read(slot: slot, limit: FitFileHead.readLength)
                silent = 0
            } catch GarminEdgeError.interrupted where session.isConnected {
                head = nil // a slot that never answers counts as one without a file
                silent += 1
                if silent >= Self.silentSlotsBeforeCheck {
                    try await Self.checkAnswers(session)
                    silent = 0
                }
            }
            guard let head else {
                if listedSet.contains(slot) {
                    result.unread.append(.init(fileName: GarminEdgeFile.fileName(slot: slot), reason: Self.unread))
                } else {
                    empty.insert(slot)
                }
                continue
            }
            // A file near the end of the range moves the end on, so the search always reads
            // `margin` slots beyond the highest one in use; a listed one beyond the range doesn't.
            highestUsed = max(highestUsed, slot)
            if slot <= bound, reach(slot) > bound {
                slots += Array(bound + 1...reach(slot)).filter { !listedSet.contains($0) }
                bound = reach(slot)
            }
            if let fit = FitFileHead.parse(head.data), fit.isActivity, let start = fit.created {
                result.found.append(GarminEdgeFile(slot: slot, size: head.size, start: start))
            }
        }
        progress(.searching(read: slots.count, total: slots.count))
        result.memory = GarminEdgeSearchMemory(
            emptySlots: empty, highestUsedSlot: highestUsed, settledStarts: memory.settledStarts
        )
        return result
    }

    /// Still there? An Edge that answers its directory goes on; one that doesn't has gone
    /// silent, and waiting out every slot would take up to an hour.
    private static func checkAnswers(_ session: GarminEdgeSession) async throws {
        do {
            _ = try await session.directory()
        } catch {
            throw GarminEdgeError.interrupted
        }
    }

    private func reach(_ slot: UInt16) -> UInt16 {
        UInt16(min(Int(slot) + Int(margin), Int(UInt16.max)))
    }

    static let incomplete = String(localized: "The file didn't arrive whole; the next import loads it again.")
    static let unread = String(
        localized: "The Edge lists this ride but didn't hand it over; the next import tries again."
    )
}

private extension GarminEdgeImporter.Outcome {
    /// Offers a file only when it arrived whole with a valid checksum and reads as an activity;
    /// read off the main actor, as the file import does.
    mutating func append(file: GarminEdgeFile, data: Data, size: UInt32) async {
        guard data.count == Int(size), GarminCRC.isIntactFIT(data) else {
            failures.append(.init(fileName: file.fileName, reason: GarminEdgeImporter.incomplete))
            return
        }
        let fileName = file.fileName
        let read = await Task.detached(priority: .userInitiated) {
            Result { try ActivityFileReader.read(data, fileName: fileName) }
        }.value
        switch read {
        case .success(let activity): parsed.append(activity)
        case .failure(let error): failures.append(.init(fileName: fileName, reason: error.localizedDescription))
        }
    }
}
