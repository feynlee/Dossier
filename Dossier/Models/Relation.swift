import Foundation

/// A family member's relationship to a document's holder.
nonisolated enum Relation: String, CaseIterable, Codable, Sendable {
    case father, mother, spouse, child, sibling, other

    var label: String {
        switch self {
        case .father: "Father"
        case .mother: "Mother"
        case .spouse: "Spouse"
        case .child: "Child"
        case .sibling: "Sibling"
        case .other: "Family member"
        }
    }

    var order: Int { Self.allCases.firstIndex(of: self) ?? 0 }
}
