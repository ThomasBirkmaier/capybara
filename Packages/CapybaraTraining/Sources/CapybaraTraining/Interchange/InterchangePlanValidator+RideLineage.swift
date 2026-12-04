import Foundation

/// Issue #856: how a plan's new ride template relates to the rides before it. Rides of a
/// template are compared with those of its lineage (`basedOn` followed to its root) while the
/// segments keep their count, order and durations (`RideHistory`).
nonisolated public struct InterchangeTemplateVersion: Equatable, Sendable {
    public var id: String
    /// The root of the template's lineage once the plan is imported.
    public var lineageRoot: String
    /// The template whose rides its rides continue, when they compare: the own template it
    /// replaces (its own id), or else its base, has the same segment durations. Not the lineage's
    /// root, which may have other durations further up the chain.
    public var comparableWith: String?
    /// True when it replaces an own template or names a base, but with other segment durations:
    /// its rides start a new version, apart from the earlier ones.
    public var newVersion: Bool

    /// True when its rides compare with earlier ones (`comparableWith` is set).
    public var comparable: Bool { comparableWith != nil }

    public init(id: String, lineageRoot: String, comparableWith: String?, newVersion: Bool) {
        self.id = id
        self.lineageRoot = lineageRoot
        self.comparableWith = comparableWith
        self.newVersion = newVersion
    }

    /// The own templates once `planTemplates` are imported: the plan's first, then the athlete's
    /// others.
    public static func library(after planTemplates: [RideTemplate], custom: [RideTemplate]) -> [RideTemplate] {
        let trimmed = planTemplates.map { template -> RideTemplate in
            var own = template
            own.id = template.id.trimmingCharacters(in: .whitespacesAndNewlines)
            return own
        }
        let ids = Set(trimmed.map(\.id))
        return trimmed + custom.filter { !ids.contains($0.id) }
    }

    /// One entry per new template of a plan, in the plan's order. A template neither replacing
    /// an own one nor naming a base is a unit of its own: neither comparable nor a new version.
    public static func versions(
        of planTemplates: [RideTemplate], custom: [RideTemplate]
    ) -> [InterchangeTemplateVersion] {
        let after = library(after: planTemplates, custom: custom)
        let fresh = after.prefix(planTemplates.count)
        return fresh.map { template -> InterchangeTemplateVersion in
            let root = RideHistory.lineageRoot(of: template, custom: after)
            let reference: RideTemplate?
            if let replaced = custom.first(where: { $0.id == template.id }) {
                reference = replaced
            } else if let base = template.basedOn {
                reference = RideLibrary.template(id: base, custom: after)
            } else {
                return InterchangeTemplateVersion(
                    id: template.id, lineageRoot: root, comparableWith: nil, newVersion: false
                )
            }
            let same = reference?.segmentSeconds == template.segmentSeconds
            return InterchangeTemplateVersion(
                id: template.id, lineageRoot: root, comparableWith: same ? reference?.id : nil, newVersion: !same
            )
        }
    }
}

/// The lineage rules for a plan's new ride templates (issue #856): `basedOn` names a known
/// template, never the template itself or a circle, and an own template's `basedOn` never
/// changes once set. Setting it for the first time and a structure apart from the base only warn.
extension InterchangePlanValidator.Run {

    nonisolated mutating func checkRideTemplateLineage() {
        let planTemplates = plan.rideTemplates ?? []
        let after = InterchangeTemplateVersion.library(after: planTemplates, custom: library.customRideTemplates)
        let known = RideLibrary.ids(custom: after)
        for template in after.prefix(planTemplates.count) where !template.id.isEmpty {
            let path = InterchangePlanPath.join("rideTemplates", template.id)
            let basePath = InterchangePlanPath.join(path, "basedOn")
            let own = library.customRideTemplates.first { $0.id == template.id }
            if let own, let old = own.basedOn, template.basedOn != old {
                error(
                    .rideTemplateBaseChanged, basePath,
                    "The athlete's own template \"\(own.name)\" is based on \"\(old)\"; keep \"basedOn\" "
                        + "as it is, or its rides would leave their history."
                )
            }
            guard let base = template.basedOn else { continue }
            if base == template.id {
                error(.invalidRideTemplateBase, basePath, "A template can't be based on itself.")
                continue
            }
            guard known.contains(base) else {
                error(
                    .invalidRideTemplateBase, basePath,
                    "No ride template \"\(base)\" — use an id from the export's \"rideTemplates\" or this plan's."
                )
                continue
            }
            if leadsInCircle(template, library: after) {
                error(.invalidRideTemplateBase, basePath, "The \"basedOn\" chain leads back to \"\(template.id)\".")
                continue
            }
            if let own, own.basedOn == nil {
                warning(
                    .rideTemplateBaseAdded, basePath,
                    "Joins the earlier rides of \"\(own.name)\" to the lineage of \"\(base)\"; "
                        + "rides with the same segment durations are compared."
                )
            }
            if let baseTemplate = RideLibrary.template(id: base, custom: after),
               baseTemplate.segmentSeconds != template.segmentSeconds {
                warning(
                    .rideTemplateNewVersion, basePath,
                    "Its segments differ from \"\(baseTemplate.name)\" in number or length, so its rides start "
                        + "a new version and aren't compared with the earlier ones."
                )
            }
        }
    }

    /// Whether following `template`'s `basedOn` comes back to it, or runs longer than a lineage
    /// is followed.
    private nonisolated func leadsInCircle(_ template: RideTemplate, library: [RideTemplate]) -> Bool {
        var next = template.basedOn
        var seen: Set<String> = []
        var steps = 0
        while let id = next {
            if id == template.id || !seen.insert(id).inserted || steps >= RideHistory.maxLineageSteps {
                return true
            }
            next = RideLibrary.template(id: id, custom: library)?.basedOn
            steps += 1
        }
        return false
    }
}
