import Foundation
import FoundationModels
import os

// MARK: Asking the model

@Generable(description: "Which value, if any, belongs in each form field")
nonisolated struct GeneratedSlotMatches {
    var matches: [GeneratedSlotMatch]
}

@Generable(description: "The value for one form field")
nonisolated struct GeneratedSlotMatch {
    @Guide(description: "The field's number from the list.")
    var field: Int

    @Guide(description: "The number of the value from the list of values, or -1 when none fits.")
    var value: Int
}

/// Matches the fields the rules couldn't. Only the fields' labels and the values' names are sent ("Father’s
/// date of birth"), never a value from the vault.
actor FieldAssistant {
    private let logger = Logger(subsystem: "liziyue.Dossier", category: "Forms")

    func suggest(for fields: [FieldDescriptor], slots: [(slot: String, label: String)], preferPrivateCloud: Bool) async -> [String: FieldMatch] {
        guard !fields.isEmpty, !slots.isEmpty else { return [:] }
        let fieldList = fields.enumerated().map { index, field in
            let section = field.context.isEmpty ? "" : " [section: \(field.context)]"
            let options = field.options.isEmpty ? "" : " [choices: \(field.options.prefix(6).joined(separator: ", "))]"
            return "\(index). \(field.label)\(section)\(options)"
        }.joined(separator: "\n")
        let valueList = slots.enumerated().map { "\($0.offset). \($0.element.label)" }.joined(separator: "\n")
        let instructions = """
            You match the fields of a government, travel or rental application form to the applicant's saved \
            values. Match a field only when it clearly asks for that value. Fields about another person (spouse, \
            parent, child) match only that person's values. Signatures, yes/no eligibility questions, \
            declarations, passwords and fields about the preparer or interpreter get -1.
            """
        let prompt = "Fields:\n\(fieldList)\n\nValues:\n\(valueList)"
        do {
            let session: LanguageModelSession
            let pcc = PrivateCloudComputeLanguageModel()
            if preferPrivateCloud, pcc.isAvailable, !pcc.quotaUsage.isLimitReached {
                session = LanguageModelSession(model: pcc, instructions: instructions)
            } else if SystemLanguageModel.default.isAvailable {
                session = LanguageModelSession(model: SystemLanguageModel.default, instructions: instructions)
            } else {
                return [:]
            }
            let response = try await session.respond(to: prompt, generating: GeneratedSlotMatches.self, options: GenerationOptions(samplingMode: .greedy))
            var result: [String: FieldMatch] = [:]
            for match in response.content.matches where fields.indices.contains(match.field) && slots.indices.contains(match.value) {
                let field = fields[match.field]
                result[field.id] = FieldMatch(slot: slots[match.value].slot, part: FormMatcher.datePart(field), source: .model)
            }
            return result
        } catch {
            logger.error("Field matching failed: \(String(describing: error), privacy: .public)")
            return [:]
        }
    }
}
