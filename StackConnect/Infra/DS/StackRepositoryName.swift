import SwiftUI

// MARK: - Privacy lock (presentation rule)

extension CodeRepositoryVisibility {
    /// Whether a repository row shows the privacy lock next to the name.
    /// Private and internal repositories (internal: GitLab / GitHub
    /// Enterprise, visible only to signed-in members) get it; a public one
    /// shows nothing.
    var showsPrivacyLock: Bool { self != .public }
}

extension Optional where Wrapped == CodeRepositoryVisibility {
    /// An unknown visibility (a project item missing from its account's
    /// cache) shows nothing: never guess the lock.
    var showsPrivacyLock: Bool { self?.showsPrivacyLock ?? false }
}

// MARK: - Lock

/// The small padlock after a private repository's name. Inherits the
/// surrounding font (scaled one step down), always secondary, read as
/// "Private" by VoiceOver.
struct StackPrivacyLock: View {

    var body: some View {
        Image(systemName: "lock.fill")
            .imageScale(.small)
            .foregroundStyle(.secondary)
            .accessibilityLabel(Self.accessibilityLabel)
    }

    static var accessibilityLabel: String {
        String(localized: "Private", comment: "Code host: a private repository.")
    }
}

// MARK: - Name

/// A repository's name in a list row: `{name} {🔒}` when private, the name
/// alone when public. The lock sits right after the name and never
/// disappears: the name truncates first.
///
/// Style it as the row's title (`.font`, `.fontWeight`, `.foregroundStyle`):
/// the name takes it, the lock keeps its own secondary colour.
struct StackRepositoryName: View {

    let name: String
    let isPrivate: Bool
    var lineLimit: Int? = 1

    init(_ name: String, isPrivate: Bool, lineLimit: Int? = 1) {
        self.name = name
        self.isPrivate = isPrivate
        self.lineLimit = lineLimit
    }

    init(_ name: String, visibility: CodeRepositoryVisibility?, lineLimit: Int? = 1) {
        self.init(name, isPrivate: visibility.showsPrivacyLock, lineLimit: lineLimit)
    }

    init(_ repository: CodeRepository, lineLimit: Int? = 1) {
        self.init(repository.name, visibility: repository.visibility, lineLimit: lineLimit)
    }

    /// A multi-line limit grows the row instead of truncating (as
    /// `StackCheckRow` does); `nil` or 1 leaves the layout to the list.
    private var wraps: Bool { (lineLimit ?? 1) > 1 }

    var body: some View {
        if isPrivate {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(verbatim: name)
                    .lineLimit(lineLimit)
                    .fixedSize(horizontal: false, vertical: wraps)
                StackPrivacyLock()
                    .fixedSize()
                    .layoutPriority(1)
            }
        } else {
            Text(verbatim: name)
                .lineLimit(lineLimit)
                .fixedSize(horizontal: false, vertical: wraps)
        }
    }
}

#Preview {
    List {
        StackRepositoryName("trailhead-ios", isPrivate: true)
            .font(.body)
            .fontWeight(.medium)
        StackRepositoryName("design-tokens", isPrivate: false)
            .font(.body)
            .fontWeight(.medium)
        StackRepositoryName("a-very-long-repository-name-that-does-not-fit-on-one-line-at-all", isPrivate: true)
        StackRepositoryName("a-very-long-repository-name-that-wraps-on-two-lines-in-a-checklist-row", isPrivate: true, lineLimit: 2)
    }
}
