import SwiftUI

// MARK: - Counts

/// The header's labelled counts: "**31** stars", "**1.2K** forks". The
/// localized string decides the word, its plural form and the order; the
/// bold run (the number) is swapped for the compact count ("1.2K"), so the
/// view can draw it bold in the primary colour and the word in secondary.
enum CodeRepositoryCountLabel {

    static func stars(_ count: Int, locale: Locale = .app) -> AttributedString {
        compacting(CodeDiscoveryCopy.starCount(count, locale: locale), count: count, locale: locale)
    }

    static func forks(_ count: Int, locale: Locale = .app) -> AttributedString {
        compacting(CodeDiscoveryCopy.forkCount(count, locale: locale), count: count, locale: locale)
    }

    /// "128", "1.2K".
    static func compact(_ count: Int, locale: Locale = .app) -> String {
        count.formatted(.number.notation(.compactName).locale(locale))
    }

    /// `label` with its bold run (the number) replaced by the compact count.
    /// A translation without a bold run is left as it is.
    static func compacting(_ label: AttributedString, count: Int, locale: Locale) -> AttributedString {
        var label = label
        guard let run = label.runs.first(where: { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true }) else {
            return label
        }
        var number = AttributedString(compact(count, locale: locale))
        number.mergeAttributes(run.attributes)
        label.replaceSubrange(run.range, with: number)
        return label
    }

    /// The count's run in the primary colour, the rest left to the view's
    /// (secondary) style.
    static func emphasized(_ label: AttributedString) -> AttributedString {
        var label = label
        for run in label.runs where run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true {
            label[run.range].foregroundColor = .primary
        }
        return label
    }
}

// MARK: - Owner line

/// What the header's top lines say about where the repository lives.
struct CodeRepositoryHeaderInfo: Equatable {
    /// "octocat" / "group/subgroup" / "organization/project"; the host's
    /// name when the path has no owner.
    let owner: String
    /// "Public", "Private", "Internal": a small tag after the owner.
    let visibility: String
    /// "Fork of owner/name", when the repository is a fork.
    let forkedFrom: String?

    init(repository: CodeRepository, extras: CodeRepositoryExtras?) {
        let namespace = repository.namespace
        owner = namespace.isEmpty ? repository.host.displayName : namespace
        visibility = repository.visibility.title
        forkedFrom = extras?.forkedFrom.flatMap { $0.isEmpty ? nil : CodeDiscoveryCopy.forkedFrom($0) }
    }
}

// MARK: - Action buttons

/// How one of the header's action buttons looks for a state: Star, Add to
/// Project, Fork, Watch.
struct CodeRepositoryActionAppearance: Equatable {
    /// The wide button's text; `nil` for the square icon buttons.
    var title: String?
    let systemImage: String
    let tint: Color
    let accessibilityLabel: String
    var isSelected = false
    var isBusy = false

    /// A filled yellow star once starred.
    static func star(_ state: CodeRepositoryActionsState) -> Self {
        let isStarred = state.isStarred == true
        return Self(systemImage: isStarred ? "star.fill" : "star",
                    tint: isStarred ? .yellow : .primary,
                    accessibilityLabel: isStarred ? CodeRepositoryActionsCopy.starred : CodeRepositoryActionsCopy.star,
                    isSelected: isStarred,
                    isBusy: state.isStarring)
    }

    /// A filled, tinted bell while watching.
    static func watch(_ state: CodeRepositoryActionsState) -> Self {
        let isWatching = state.isWatching == true
        return Self(systemImage: isWatching ? "bell.fill" : "bell",
                    tint: isWatching ? .accentColor : .primary,
                    accessibilityLabel: isWatching ? CodeRepositoryActionsCopy.watching : CodeRepositoryActionsCopy.watch,
                    isSelected: isWatching,
                    isBusy: state.isTogglingWatch)
    }

    static func fork(_ state: CodeRepositoryActionsState) -> Self {
        Self(systemImage: "arrow.triangle.branch", tint: .primary, accessibilityLabel: CodeRepositoryActionsCopy.fork)
    }

    /// "+ Add to Project", or "✓ In Project" once linked.
    static func project(_ state: CodeRepositoryActionsState) -> Self {
        let title = state.isInProject ? CodeRepositoryActionsCopy.inProject : CodeRepositoryActionsCopy.addToProject
        return Self(title: title,
                    systemImage: state.isInProject ? "checkmark" : "plus",
                    tint: state.isInProject ? .green : .primary,
                    accessibilityLabel: title,
                    isSelected: state.isInProject)
    }
}

// MARK: - Visibility

extension CodeRepositoryVisibility {
    var title: String {
        switch self {
        case .public:   return String(localized: "Public", comment: "Code host repository visibility.")
        case .private:  return String(localized: "Private", comment: "Code host: a private repository.")
        case .internal: return String(localized: "Internal", comment: "Code host repository visibility: visible to every signed-in user of the instance.")
        }
    }
}
