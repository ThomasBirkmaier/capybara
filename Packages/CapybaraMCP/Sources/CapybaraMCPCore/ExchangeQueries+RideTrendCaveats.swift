import CapybaraTraining
import Foundation

/// Issue #1140: what to read the ride trend's verdict with. `RideTrend` judges watts per beat
/// alone; higher work watts raise them by themselves in short intervals, where the heart rate
/// lags, and a last ride at the limit or off its targets says little about form.
extension ExchangeQueries {

    /// From this relative change of the compared rides' work watts the verdict needs a caveat: the
    /// noise analysis behind its thresholds (#748) held only at the same power ±3 %.
    static let trendWorkWattsShare = 0.03
    /// From this many work intervals not in target the last compared ride counts as missed.
    static let trendMissedIntervals = 2

    static let trendCaveatHint = """
        The verdict follows the app's rule on watts per beat; read it with these caveats before \
        calling the athlete fitter.
        """

    /// The caveats on a verdict of fitter or less fit over `rides` (oldest first, `digests`
    /// alongside), comparing the rides `RideTrend` compares: those with watts per beat, from 4 on
    /// the first two against the last two, else the first against the last.
    static func trendCaveats(_ rides: [RiddenRide], digests: [InterchangeRideDigest?]) -> [JSONValue] {
        let rated = rides.indices.filter { rides[$0].result.work?.wattsPerBeat != nil }
        guard rated.count >= 2, let lastIndex = rated.last else { return [] }
        let size = rated.count >= 4 ? 2 : 1
        var caveats: [JSONValue] = []
        let firstWatts = meanWorkWatts(rated.prefix(size).map { rides[$0] })
        let lastWatts = meanWorkWatts(rated.suffix(size).map { rides[$0] })
        if let firstWatts, let lastWatts, firstWatts > 0,
           abs(lastWatts - firstWatts) / firstWatts > trendWorkWattsShare {
            let change = Int(((lastWatts - firstWatts) / firstWatts * 100).rounded())
            let verb = lastWatts > firstWatts ? "rose" : "fell"
            caveats.append(caveat("workWattsChanged", """
                work watts \(verb) \(Int(firstWatts.rounded())) → \(Int(lastWatts.rounded())) W \
                (\(change > 0 ? "+" : "")\(change) %): watts per beat rise with the target alone in short \
                intervals, where heart rate lags
                """))
        }
        let last = rides[lastIndex]
        if let rpe = last.result.rpe, rpe >= allOutRPE {
            caveats.append(caveat("lastRideAllOut", "the last compared ride was all-out (RPE \(plain(rpe)))"))
        }
        if let digest = digests.indices.contains(lastIndex) ? digests[lastIndex] : nil,
           digest.intervalCount - digest.intervalsInTarget >= trendMissedIntervals {
            caveats.append(caveat("intervalsMissed", """
                the last compared ride had \(digest.intervalCount - digest.intervalsInTarget) of \
                \(digest.intervalCount) work intervals not in target by the app's count
                """))
        }
        return caveats
    }

    private static func meanWorkWatts(_ rides: [RiddenRide]) -> Double? {
        let watts = rides.compactMap { $0.result.work?.power }
        guard !watts.isEmpty else { return nil }
        return watts.reduce(0, +) / Double(watts.count)
    }

    private static func caveat(_ kind: String, _ text: String) -> JSONValue {
        .object(["kind": .string(kind), "text": .string(text)])
    }
}
