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
        public var foundCount: Int { found.count }
        public var knownCount: Int
        /// What the next search starts from.
        public var memory: GarminEdgeSearchMemory
        /// Why loading stopped early; the files completed before it are in `parsed`.
        public var stopped: GarminEdgeError?
    }

    public private(set) var isRunning = false
    private let minimumSlots: UInt16
    private let margin: UInt16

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
        let (found, newMemory) = try await search(session, memory: memory, progress: progress)
        let toLoad = GarminEdgeSelection.filesToLoad(found, known: known)
        var outcome = Outcome(
            parsed: [], failures: [], found: found, knownCount: found.count - toLoad.count,
            memory: newMemory, stopped: nil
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

    /// Every activity on the Edge with its start: the slots in search order, each by the first
    /// bytes of its file; a slot without a file or that the Edge refuses is skipped.
    private func search(
        _ session: GarminEdgeSession, memory: GarminEdgeSearchMemory, progress: (Progress) -> Void
    ) async throws -> ([GarminEdgeFile], GarminEdgeSearchMemory) {
        let listed = try await session.directory().filter(\.isActivity).map(\.slot)
        var bound = max(minimumSlots, reach(memory.highestUsedSlot ?? 0))
        var slots = GarminEdgeSearchOrder.slots(listed: listed, emptyLastTime: memory.emptySlots, highest: bound)
        var found: [GarminEdgeFile] = []
        var empty: Set<UInt16> = []
        var highestUsed = memory.highestUsedSlot ?? 0
        var index = 0
        while index < slots.count {
            let slot = slots[index]
            progress(.searching(read: index, total: slots.count))
            index += 1
            let head: (size: UInt32, data: Data)?
            do {
                head = try await session.read(slot: slot, limit: FitFileHead.readLength)
            } catch GarminEdgeError.interrupted where session.isConnected {
                head = nil // a slot that never answers counts as one without a file
            }
            guard let head else {
                empty.insert(slot)
                continue
            }
            // A file near the end of the range moves the end on, so the search always reads
            // `margin` slots beyond the highest one in use.
            highestUsed = max(highestUsed, slot)
            if reach(slot) > bound {
                slots += Array(bound + 1...reach(slot))
                bound = reach(slot)
            }
            if let fit = FitFileHead.parse(head.data), fit.isActivity, let start = fit.created {
                found.append(GarminEdgeFile(slot: slot, size: head.size, start: start))
            }
        }
        progress(.searching(read: slots.count, total: slots.count))
        return (found, GarminEdgeSearchMemory(emptySlots: empty, highestUsedSlot: highestUsed))
    }

    private func reach(_ slot: UInt16) -> UInt16 {
        UInt16(min(Int(slot) + Int(margin), Int(UInt16.max)))
    }

    static let incomplete = String(localized: "The file didn't arrive whole; the next import loads it again.")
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
