import SwiftUI

// MARK: - Model

/// JSON-driven content for the ``ReleaseNotesView``.
///
/// Example JSON:
/// ```json
/// {
///   "version": "1.2.0",
///   "title": "What's New",
///   "highlights": [
///     {
///       "icon": "sparkles",
///       "color": "blue",
///       "title": "Release Notes",
///       "description": "See what changed every time you update the app."
///     },
///     {
///       "icon": "person.badge.key.fill",
///       "color": "blue",
///       "title": "…",
///       "description": "…",
///       "featureFlag": "appleIdSignIn"
///     }
///   ]
/// }
/// ```
///
/// A highlight with a `featureFlag` (a `FeatureFlag` case name) is shown only
/// while that flag is ON: see ``visible(featureFlags:)``.
struct ReleaseNotes: Codable, Equatable {

    /// Marketing version these notes describe (e.g. `"1.2.0"`).
    let version: String

    /// Optional headline. Falls back to a localized default when `nil`.
    let title: String?

    /// The list of highlighted changes shown to the user.
    let highlights: [Highlight]

    struct Highlight: Codable, Equatable, Identifiable {
        let icon: String
        let color: String
        let title: String
        let description: String
        /// The `FeatureFlag` case name (e.g. `"appleIdSignIn"`) that must be
        /// ON for this highlight to show. `nil`: always shown. An unknown
        /// name hides it (never reveal something by mistake).
        var featureFlag: String? = nil

        var id: String { icon + title }

        /// Maps the JSON color name to a SwiftUI `Color`. Unknown values
        /// fall back to the app accent color.
        var iconColor: Color {
            switch color.lowercased() {
            case "blue": return .blue
            case "green": return .green
            case "orange": return .orange
            case "red": return .red
            case "purple": return .purple
            case "pink": return .pink
            case "yellow": return .yellow
            case "teal": return .teal
            case "indigo": return .indigo
            case "mint": return .mint
            case "cyan": return .cyan
            case "gray", "grey": return .gray
            case "accent", "accentcolor": return .accentColor
            default: return .accentColor
            }
        }
    }
}

// MARK: - Loading

extension ReleaseNotes {

    /// Decodes ``ReleaseNotes`` from raw JSON data.
    static func decode(from data: Data) throws -> ReleaseNotes {
        try JSONDecoder().decode(ReleaseNotes.self, from: data)
    }

    /// Decodes ``ReleaseNotes`` from a JSON string.
    static func decode(from json: String) throws -> ReleaseNotes {
        guard let data = json.data(using: .utf8) else {
            throw CocoaError(.coderInvalidValue)
        }
        return try decode(from: data)
    }

    /// Loads ``ReleaseNotes`` from a bundled JSON file.
    /// - Parameters:
    ///   - name: Resource file name without extension. Defaults to `"ReleaseNotes"`.
    ///   - bundle: Bundle to search. Defaults to `.main`.
    static func load(
        named name: String = "ReleaseNotes",
        in bundle: Bundle = .main
    ) -> ReleaseNotes? {
        guard let url = bundle.url(forResource: name, withExtension: "json") else {
            Log.print.error("[ReleaseNotes] Missing \(name).json in bundle")
            return nil
        }

        do {
            let data = try Data(contentsOf: url)
            return try decode(from: data)
        } catch {
            Log.print.error("[ReleaseNotes] Failed to decode \(name).json: \(error.localizedDescription)")
            return nil
        }
    }
}

// MARK: - Feature flags

extension ReleaseNotes {

    /// These notes without the highlights whose feature flag is OFF (or
    /// unknown), or `nil` when no highlight is left to show.
    func visible(featureFlags: FeatureFlags) -> ReleaseNotes? {
        let shown = highlights.filter { $0.isVisible(featureFlags: featureFlags) }
        guard !shown.isEmpty else { return nil }
        return ReleaseNotes(version: version, title: title, highlights: shown)
    }
}

extension ReleaseNotes.Highlight {

    func isVisible(featureFlags: FeatureFlags) -> Bool {
        guard let featureFlag else { return true }
        guard let flag = FeatureFlag(caseName: featureFlag) else {
            Log.print.error("[ReleaseNotes] Unknown feature flag \(featureFlag, privacy: .public): highlight hidden")
            return false
        }
        return featureFlags.isEnabled(flag)
    }
}

extension FeatureFlag {

    /// The flag named `caseName` (its case name, e.g. `"appleIdSignIn"`, not
    /// its `UserDefaults` key).
    init?(caseName: String) {
        guard let flag = FeatureFlag.allCases.first(where: { $0.rawValue == "featureFlag.\(caseName)" }) else { return nil }
        self = flag
    }
}
