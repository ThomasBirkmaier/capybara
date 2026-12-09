import Foundation
import CryptoKit

/// A short fingerprint of one training day as the export describes it (issue #518): its date,
/// status, note, exercises with their plan and log, and its ride. The context file carries it per
/// day; a week plan sends it back for every day it moves, and the import refuses a day whose
/// fingerprint on the phone no longer matches — the day changed after the export Claude read.
///
/// Computed from `InterchangeExport.Day` (what `InterchangeExportBuilder.dayRecord` builds), so the
/// export and the import fingerprint exactly the same view of a day.
nonisolated public enum InterchangeDayChecksum {
    /// 16 hex digits of SHA-256 over the day's canonical JSON (sorted keys, dates as seconds).
    /// Issue #919: logged-set rows that hold no recorded value are left out. Opening a session
    /// lays out one such row per planned set, so a mere look at a day must not change it.
    public static func checksum(of day: InterchangeExport.Day) -> String {
        checksum(of: day, keepingEmptyRows: false)
    }

    /// The fingerprint as app versions before issue #919 wrote it, with the empty rows; a plan
    /// made from such an export still matches a day nothing happened to since.
    public static func legacyChecksum(of day: InterchangeExport.Day) -> String {
        checksum(of: day, keepingEmptyRows: true)
    }

    private static func checksum(of day: InterchangeExport.Day, keepingEmptyRows: Bool) -> String {
        var day = day
        if !keepingEmptyRows {
            for index in day.exercises.indices {
                day.exercises[index].loggedSets.removeAll { !$0.holdsRecordedValue }
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.nonConformingFloatEncodingStrategy = .convertToString(
            positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan"
        )
        let data = (try? encoder.encode(day)) ?? Data(day.id.uuidString.utf8)
        return SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}

@MainActor
extension InterchangeDayChecksum {
    /// The fingerprint of `day` as it is in the store right now.
    public static func checksum(of day: TrainingDay) -> String {
        checksum(of: InterchangeExportBuilder.dayRecord(day))
    }
}
