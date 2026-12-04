import CapybaraTraining
import Foundation

/// The summary parts the block, week and revision verdicts share.
extension PlanTools {

    /// Issue #856: per new ride template, whether its rides are compared with the earlier ones
    /// of the template whose rides they continue (`comparableWith`) or start a new version
    /// (`newVersion`); neither for a template of its own. null without new templates.
    static func templateVersions(_ templates: [RideTemplate]?, custom: [RideTemplate]) -> JSONValue {
        let versions = InterchangeTemplateVersion.versions(of: templates ?? [], custom: custom)
        guard !versions.isEmpty else { return .null }
        return .array(versions.map { version in
            .compact([
                "id": .string(version.id),
                "comparableWith": .text(version.comparableWith),
                "newVersion": version.newVersion ? .bool(true) : .null
            ])
        })
    }

    /// Issue #720: the block the plan replaces (`replacesBlockId`) or that the app will offer to
    /// update instead of creating a new one; null without one.
    static func replacement(_ replacement: InterchangeBlockReplacement?) -> JSONValue {
        guard let replacement else { return .null }
        let note = replacement.isExplicit
            ? "Capybara updates this block in place (it hasn't begun); its id stays."
            : "The app also offers to update this block instead of creating a second one. To replace it "
                + "for sure, set \"replacesBlockId\" to its id."
        return .object([
            "blockId": .string(replacement.blockId.uuidString),
            "block": .string(replacement.blockName),
            "explicit": .bool(replacement.isExplicit),
            "note": .string(note)
        ])
    }
}
