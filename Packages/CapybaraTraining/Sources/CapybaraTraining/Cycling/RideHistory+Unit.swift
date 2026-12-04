import CryptoKit
import Foundation

/// Issue #856: what a ride's unit is made of, apart from where it comes from (a day in the
/// store, a template in the library, an exported ride), so one pure function builds the key for
/// all of them (`RideHistory.key(of:)`).
///
/// Two rides of a template are the same unit when their templates share a lineage (`basedOn`
/// followed to its root) and their segments have the same count, order and durations. Nothing
/// else counts: name, category, notes, segment names, cadence and heart-rate targets, power
/// percentages and reference, and ERG or free. A ride written in watts keeps its old rule: the
/// same name (trimmed, any case) and the same segment durations.
nonisolated public struct RideUnitSource: Equatable, Sendable {
    /// The library template the ride plans; nil for a ride written in watts.
    public var templateId: String?
    /// The root of the template's lineage (`RideHistory.lineageRoot`); nil means `templateId`.
    public var lineageRoot: String?
    public var name: String
    /// The segments' durations in seconds, in order.
    public var segmentSeconds: [Int]
    /// How a ride from the Ride tab came about; a free ride has no unit.
    public var origin: RideOrigin?

    public init(
        templateId: String?, lineageRoot: String? = nil, name: String, segmentSeconds: [Int],
        origin: RideOrigin? = nil
    ) {
        self.templateId = templateId
        self.lineageRoot = lineageRoot
        self.name = name
        self.segmentSeconds = segmentSeconds
        self.origin = origin
    }

    /// The unit of `template` itself (the library's detail page): its lineage among `custom`,
    /// the athlete's own templates, and its segments as written.
    public init(template: RideTemplate, custom: [RideTemplate]) {
        self.init(
            templateId: template.id, lineageRoot: RideHistory.lineageRoot(of: template, custom: custom),
            name: template.name, segmentSeconds: template.segmentSeconds
        )
    }
}

extension RideUnitSource {
    /// The unit of `day`. A template day's lineage is resolved through the own templates of the
    /// day's athlete (its block's profile; without one, the template id is the root). Own
    /// templates are never deleted (no screen or import removes one), so a lineage found once
    /// stays. The durations are those the ride was started with (`rideSegments`, written from
    /// the template at the start), else — not started yet, or stored without them — those of its
    /// template as it is now; when that is gone too, the structure is unknown and there is no key.
    ///
    /// `asPlanned` reads the template as it is now first: what a copy of the day would ride.
    @MainActor
    public init(day: TrainingDay, asPlanned: Bool = false) {
        guard let templateId = day.rideTemplateId, !templateId.isEmpty else {
            self.init(
                templateId: nil, name: day.rideName, segmentSeconds: day.rideSegments.map(\.seconds),
                origin: day.rideOrigin
            )
            return
        }
        let custom = day.availableCustomRideTemplates
        let template = RideLibrary.template(id: templateId, custom: custom)
        let ridden = day.rideSegments.map(\.seconds)
        let planned = template?.segmentSeconds ?? []
        let seconds = asPlanned
            ? (planned.isEmpty ? ridden : planned)
            : (ridden.isEmpty ? planned : ridden)
        self.init(
            templateId: templateId,
            lineageRoot: template.map { RideHistory.lineageRoot(of: $0, custom: custom) } ?? templateId,
            name: day.rideName, segmentSeconds: seconds, origin: day.rideOrigin
        )
    }
}

extension RideHistory {

    nonisolated static let templatePrefix = "template:"
    nonisolated static let planPrefix = "plan:"

    /// How many `basedOn` steps a lineage follows at most, against a chain gone wrong.
    nonisolated public static let maxLineageSteps = 8

    /// The key of a unit: `template:<lineage root>|<seconds,…>` for a template ride,
    /// `plan:<name>|<seconds,…>` for a ride written in watts. nil for a free ride, a ride without
    /// segments, and a ride in watts without a name.
    nonisolated public static func key(of source: RideUnitSource) -> String? {
        guard source.origin != .free, !source.segmentSeconds.isEmpty else { return nil }
        let structure = source.segmentSeconds.map(String.init).joined(separator: ",")
        if let templateId = source.templateId, !templateId.isEmpty {
            let root = source.lineageRoot.flatMap { $0.isEmpty ? nil : $0 } ?? templateId
            return "\(templatePrefix)\(root)|\(structure)"
        }
        let trimmed = source.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return nil }
        return "\(planPrefix)\(trimmed)|\(structure)"
    }

    /// Issue #856: the short code of a unit key that the export writes as `cycling.unitKey`: the
    /// first 16 hex digits of SHA-256 over the key's UTF-8. Two rides with the same code are the
    /// same unit, without the key's long list of durations in the file.
    nonisolated public static func unitCode(ofKey key: String) -> String {
        SHA256.hash(data: Data(key.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// The key of `template` as written, with its lineage among the athlete's own `custom`.
    nonisolated public static func key(of template: RideTemplate, custom: [RideTemplate]) -> String? {
        key(of: RideUnitSource(template: template, custom: custom))
    }

    /// The root of `template`'s lineage: its `basedOn` followed through `custom` and the
    /// built-in library while the next template is known, at most `maxLineageSteps` steps and
    /// never in a circle. A base that no longer exists still names the root, so the history
    /// doesn't depend on it. A template without `basedOn` is its own root.
    nonisolated public static func lineageRoot(of template: RideTemplate, custom: [RideTemplate]) -> String {
        var root = template.id
        var seen: Set<String> = [template.id]
        var next = template.basedOn
        var steps = 0
        while let base = next, !base.isEmpty, steps < maxLineageSteps, seen.insert(base).inserted {
            root = base
            next = RideLibrary.template(id: base, custom: custom)?.basedOn
            steps += 1
        }
        return root
    }

    /// The root of the lineage of the template with `id`; `id` itself when no template has it.
    nonisolated public static func lineageRoot(ofId id: String, custom: [RideTemplate]) -> String {
        RideLibrary.template(id: id, custom: custom).map { lineageRoot(of: $0, custom: custom) } ?? id
    }

    /// The lineage root a `template:` key names; nil for any other key.
    nonisolated public static func lineageRoot(ofKey key: String) -> String? {
        guard key.hasPrefix(templatePrefix) else { return nil }
        let body = key.dropFirst(templatePrefix.count)
        guard let bar = body.lastIndex(of: "|") else { return nil }
        let root = String(body[..<bar])
        return root.isEmpty ? nil : root
    }

    /// The segment durations a `template:` or `plan:` key was made of; nil for any other key.
    nonisolated public static func segmentSeconds(ofKey key: String) -> [Int]? {
        guard key.hasPrefix(templatePrefix) || key.hasPrefix(planPrefix),
              let bar = key.lastIndex(of: "|") else { return nil }
        let parts = key[key.index(after: bar)...].split(separator: ",")
        let seconds = parts.compactMap { Int($0) }
        return seconds.isEmpty || seconds.count != parts.count ? nil : seconds
    }

    // MARK: - Other versions

    /// One structure a template lineage was ridden in (issue #856), for the list of other
    /// versions under a unit's history.
    nonisolated public struct Version: Equatable, Identifiable, Sendable {
        /// The key of this version; its history opens with it.
        public var key: String
        /// The newest ride's name.
        public var name: String
        public var segmentSeconds: [Int]
        public var rideCount: Int
        public var lastRide: Date
        public var id: String { key }
        public var totalSeconds: Int { segmentSeconds.reduce(0) { $0 + max(0, $1) } }
    }

    /// The other structures the lineage of `key` was ridden in, by the athlete's own ridden
    /// days, newest last ride first. Empty for a key that isn't a template's. They are never
    /// compared with `key`'s rides; each has its own history.
    public static func otherVersions(ofKey key: String, days: [TrainingDay]) -> [Version] {
        guard let root = lineageRoot(ofKey: key) else { return [] }
        var byKey: [String: [TrainingDay]] = [:]
        for day in days where day.status == .completed && day.rideResult != nil && isOwnTraining(day) {
            guard let other = Self.key(of: day), other != key, lineageRoot(ofKey: other) == root else { continue }
            byKey[other, default: []].append(day)
        }
        return byKey.compactMap { entry -> Version? in
            guard let newest = entry.value.max(by: { riddenAt($0) < riddenAt($1) }) else { return nil }
            return Version(
                key: entry.key, name: newest.rideName, segmentSeconds: segmentSeconds(ofKey: entry.key) ?? [],
                rideCount: entry.value.count, lastRide: riddenAt(newest)
            )
        }
        .sorted { ($0.lastRide, $0.key) > ($1.lastRide, $1.key) }
    }
}
