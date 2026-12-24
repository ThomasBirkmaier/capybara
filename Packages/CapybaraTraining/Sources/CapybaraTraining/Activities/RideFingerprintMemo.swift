import Foundation

/// The fingerprint of an imported ride that has no stored one yet (right after an import, before
/// `RideFingerprints` has stored it), made once from the series and shared by the load, time and
/// curve caches. Before code review E7 each of them decoded the same series on its own: 3.7 s for
/// 1,017 rides on a first look at Progress right after a large import. Kept in memory only; the
/// stored fingerprint takes over once it is there. Decoded here and dropped, not through
/// `activity.series`, which would keep every activity's series in memory.
@MainActor enum RideFingerprintMemo {
    private struct Key: Hashable {
        var id: UUID
        var seriesBytes: Int
    }

    private static var made: [Key: RideFingerprint] = [:]

    static func fingerprint(of activity: ExternalActivity) -> RideFingerprint {
        let key = Key(id: activity.id, seriesBytes: activity.seriesData?.count ?? 0)
        if let known = made[key] { return known }
        let fingerprint = activity.seriesData.flatMap(ActivitySeries.init(data:))
            .map { RideFingerprint(series: $0, distanceMeters: activity.distanceMeters) } ?? RideFingerprint()
        made[key] = fingerprint
        return fingerprint
    }
}
