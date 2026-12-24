import CapybaraTraining
import Foundation

extension ExchangeQueries {

    // MARK: - Blocks

    /// Every block, oldest first, with its weeks and how many days were done.
    public func blocks() -> JSONValue {
        .object([
            "blocks": .array(data.trainingBlocks.map(blockSummary)),
            "source": source
        ])
    }

    func blockSummary(_ block: ExchangeData.Block) -> JSONValue {
        let days = block.cycles.flatMap(\.days)
        return .compact([
            "id": .string(block.id.uuidString),
            "name": .string(block.name),
            "status": .string(block.status.rawValue),
            "archived": block.archived == true ? .bool(true) : .null,
            "startDate": dayLabel(block.startDate),
            "endDate": days.map(\.date).max().map(dayLabel) ?? .null,
            "weeks": .integer(block.cycles.count),
            "days": dayCounts(days)
        ])
    }

    /// Planned, completed and skipped days, split into strength and rides.
    func dayCounts(_ days: [ExchangeData.Day]) -> JSONValue {
        func counts(_ subset: [ExchangeData.Day]) -> JSONValue {
            .object([
                "total": .integer(subset.count),
                "completed": .integer(subset.filter { $0.status == .completed }.count),
                "skipped": .integer(subset.filter { $0.status == .skipped }.count),
                "open": .integer(subset.filter { $0.status == .planned }.count)
            ])
        }
        return .object([
            "strength": counts(days.filter { !ExchangeData.isRide($0) }),
            "rides": counts(days.filter { ExchangeData.isRide($0) })
        ])
    }

    /// The block an argument names (id, exact name or a unique part of it); without one, the running
    /// block, else the last one that started. The free-rides container only by id.
    public func resolveBlock(_ argument: String?) throws(ExchangeError) -> ExchangeData.Block {
        let trimmed = argument?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let blocks = data.trainingBlocks
        if trimmed.isEmpty {
            let started = blocks.filter { $0.status != .planning }
            let running = runningBlockId.flatMap { id in blocks.first { $0.id == id } }
            guard let block = running ?? started.last(where: { $0.status == .active }) ?? started.last ?? blocks.last
            else {
                throw ExchangeError("The export holds no block yet.")
            }
            return block
        }
        if let id = UUID(uuidString: trimmed) {
            guard let block = data.blocks.first(where: { $0.id == id }) else {
                throw ExchangeError("No block with id \(trimmed). Use list_blocks for the ids.")
            }
            return block
        }
        // Issue #649: the start of a block id, as a weekly sheet's code prints it (`B10C0A`).
        if trimmed.count >= InterchangeSheetCode.blockDigits, trimmed.allSatisfy(\.isHexDigit) {
            let prefixed = blocks.filter { $0.id.uuidString.hasPrefix(trimmed.uppercased()) }
            if prefixed.count == 1, let block = prefixed.first { return block }
        }
        let exact = blocks.filter { $0.name.compare(trimmed, options: .caseInsensitive) == .orderedSame }
        let matches = exact.isEmpty ? blocks.filter { $0.name.localizedCaseInsensitiveContains(trimmed) } : exact
        guard matches.count == 1, let block = matches.first else {
            let names = matches.map { "\($0.name) (\($0.id.uuidString))" }.joined(separator: ", ")
            throw ExchangeError(matches.isEmpty
                ? "No block named like \"\(trimmed)\". Use list_blocks for the names."
                : "\"\(trimmed)\" matches several blocks: \(names). Pass the id.")
        }
        return block
    }
}
