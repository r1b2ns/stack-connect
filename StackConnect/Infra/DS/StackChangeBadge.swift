import SwiftUI

/// What a change did to an item, as a tag: "Added", "Changed", "Removed"…
struct StackChangeBadge: View {

    enum Kind: Hashable, CaseIterable {
        case added
        case changed
        case removed
        case moved
        case reordered
        case renamed
        case formattingOnly
    }

    let kind: Kind

    var body: some View {
        StackToneBadge(title: kind.title, tone: kind.tone)
            .fixedSize()
    }
}

extension StackChangeBadge.Kind {

    var title: String {
        switch self {
        case .added:
            return String(localized: "remoteConfig.change.added", defaultValue: "Added", comment: "Badge of a parameter, condition or group added in a version.")
        case .changed:
            return String(localized: "remoteConfig.change.changed", defaultValue: "Changed", comment: "Badge of a parameter, condition or group changed in a version.")
        case .removed:
            return String(localized: "remoteConfig.change.removed", defaultValue: "Removed", comment: "Badge of a parameter, condition or group removed in a version.")
        case .moved:
            return String(localized: "remoteConfig.change.moved", defaultValue: "Moved", comment: "Badge of a parameter that only went to another group.")
        case .reordered:
            return String(localized: "remoteConfig.change.reordered", defaultValue: "Reordered", comment: "Badge of conditions whose order changed.")
        case .renamed:
            return String(localized: "remoteConfig.change.renamed", defaultValue: "Renamed", comment: "Badge of a condition that only got another name.")
        case .formattingOnly:
            return String(localized: "remoteConfig.change.formattingOnly", defaultValue: "Formatting only",
                          comment: "Badge of a value whose content is the same: only spaces, line breaks or the order of JSON keys changed.")
        }
    }

    fileprivate var tone: StackToneBadge.Tone {
        switch self {
        case .added: return .positive
        case .removed: return .negative
        case .changed: return .attention
        case .moved, .reordered, .renamed: return .info
        case .formattingOnly: return .neutral
        }
    }
}

#Preview {
    VStack { ForEach(StackChangeBadge.Kind.allCases, id: \.self) { StackChangeBadge(kind: $0) } }
}
