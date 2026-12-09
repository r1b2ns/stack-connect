import SwiftUI

/// A project's color: a palette key, never a raw hex, so the palette can be
/// retuned (light / dark, contrast) without touching stored projects. Raw
/// values are persisted and must never change; an unknown value (a newer
/// palette) decodes as `.blue`.
enum ProjectColor: String, Codable, CaseIterable, Hashable, Sendable {
    case blue
    case indigo
    case purple
    case pink
    case red
    case orange
    case yellow
    case green
    case teal
    case gray

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ProjectColor(rawValue: raw) ?? .blue
    }

    var color: Color {
        switch self {
        case .blue:   return .blue
        case .indigo: return .indigo
        case .purple: return .purple
        case .pink:   return .pink
        case .red:    return .red
        case .orange: return .orange
        case .yellow: return .yellow
        case .green:  return .green
        case .teal:   return .teal
        case .gray:   return .gray
        }
    }

    var displayName: String {
        switch self {
        case .blue:   return String(localized: "Blue", comment: "Project color name.")
        case .indigo: return String(localized: "Indigo", comment: "Project color name.")
        case .purple: return String(localized: "Purple", comment: "Project color name.")
        case .pink:   return String(localized: "Pink", comment: "Project color name.")
        case .red:    return String(localized: "Red", comment: "Project color name.")
        case .orange: return String(localized: "Orange", comment: "Project color name.")
        case .yellow: return String(localized: "Yellow", comment: "Project color name.")
        case .green:  return String(localized: "Green", comment: "Project color name.")
        case .teal:   return String(localized: "Teal", comment: "Project color name.")
        case .gray:   return String(localized: "Gray", comment: "Project color name.")
        }
    }
}

// MARK: - Service of a link

/// The service a project link belongs to: its badge, its section in the
/// project's services, its name in "service · account" subtitles.
enum ProjectLinkService: Hashable, Sendable {
    case appStore
    case googlePlay
    case firebase
    case repository(CodeHostKind)

    static let allCases: [ProjectLinkService] = [.appStore, .googlePlay, .firebase]
        + CodeHostKind.allCases.map(ProjectLinkService.repository)

    /// The account provider of the service.
    var provider: ProviderType? {
        switch self {
        case .appStore:              return .apple
        case .googlePlay:            return .googlePlay
        case .firebase:              return .firebase
        case .repository(let host):  return host.providerType
        }
    }

    var displayName: String {
        provider?.displayName ?? ""
    }

    var systemImage: String {
        provider?.iconName ?? "chevron.left.forwardslash.chevron.right"
    }

    var color: Color {
        provider?.color ?? .gray
    }
}
