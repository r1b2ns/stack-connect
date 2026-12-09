import SwiftUI

/// Everything the app knows about one service, in one place. Adding a service
/// means adding one descriptor here instead of a case to every
/// `switch providerType`.
struct ServiceDescriptor {
    let provider: ProviderType
    let category: AccountCategory
    let displayName: String
    let iconName: String
    let color: Color
    /// Accounts can be exported to an encrypted `.scexport` file.
    let supportsExport: Bool
    /// The service's account list offers importing a `.scexport` file.
    let supportsImport: Bool
    /// Accounts carry an `AccountRole`.
    let supportsAccountRole: Bool
    /// The capabilities of `category` this service supports.
    let capabilities: ServiceCapabilities

    func supports(_ capability: StoreCapability) -> Bool {
        capabilities.supports(capability)
    }

    func supports(_ capability: GrowthCapability) -> Bool {
        capabilities.supports(capability)
    }

    func supports(_ capability: CodeCapability) -> Bool {
        capabilities.supports(capability)
    }
}

/// The registry of services. The single `switch` over `ProviderType` that
/// describes a service lives here; `ProviderType`'s own properties forward to
/// it.
///
/// Descriptors are built on each call so localized names follow the current
/// locale, as `String(localized:)` did inside `ProviderType` before.
enum ServiceRegistry {

    static func descriptor(for provider: ProviderType) -> ServiceDescriptor {
        switch provider {
        case .apple:
            return ServiceDescriptor(
                provider: .apple,
                category: .stores,
                displayName: String(localized: "App Store Connect"),
                iconName: "apple.logo",
                color: .blue,
                supportsExport: true,
                supportsImport: true,
                supportsAccountRole: true,
                capabilities: .stores([.apps, .releases, .builds, .testers, .listings, .reviews, .team, .signing, .analytics])
            )
        case .googlePlay:
            return ServiceDescriptor(
                provider: .googlePlay,
                category: .stores,
                displayName: String(localized: "Google Play"),
                iconName: "play.fill",
                color: .green,
                supportsExport: true,
                supportsImport: true,
                // The role is an App Store Connect concept: Google Play
                // accounts always keep `.unspecified`.
                supportsAccountRole: false,
                // No signing; analytics comes later (Play reporting API).
                capabilities: .stores([.apps, .releases, .builds, .testers, .listings, .reviews, .team])
            )
        case .firebase:
            return ServiceDescriptor(
                provider: .firebase,
                category: .growth,
                displayName: String(localized: "Firebase"),
                iconName: "flame.fill",
                color: .orange,
                supportsExport: false,
                supportsImport: false,
                // Firebase keeps the role picker it always had.
                supportsAccountRole: true,
                capabilities: .growth([.projects, .flags, .audiences, .metrics, .messaging])
            )
        case .github, .gitlab, .azureDevOps:
            return codeHostDescriptor(for: provider)
        }
    }

    /// GitHub, GitLab and Azure DevOps: read-only, token-based, never
    /// exported (the token is personal), no role.
    private static func codeHostDescriptor(for provider: ProviderType) -> ServiceDescriptor {
        // Brand-like tints under a white glyph (SF Symbols has no brand logos).
        let color: Color
        let iconName: String
        switch provider {
        case .gitlab:
            color = Color(red: 0.89, green: 0.26, blue: 0.15)
            iconName = "arrow.triangle.branch"
        case .azureDevOps:
            color = Color(red: 0.0, green: 0.47, blue: 0.84)
            iconName = "infinity"
        default:
            color = Color(red: 0.14, green: 0.16, blue: 0.18)
            iconName = "chevron.left.forwardslash.chevron.right"
        }
        return ServiceDescriptor(
            provider: provider,
            category: .code,
            displayName: provider.codeHost?.displayName ?? "",
            iconName: iconName,
            color: color,
            supportsExport: false,
            supportsImport: false,
            supportsAccountRole: false,
            capabilities: .code(Set(CodeCapability.allCases))
        )
    }

    /// Every service, in `ProviderType.allCases` order.
    static var all: [ServiceDescriptor] {
        ProviderType.allCases.map(descriptor(for:))
    }

    /// The services of `category`, in `ProviderType.allCases` order.
    static func services(in category: AccountCategory) -> [ServiceDescriptor] {
        all.filter { $0.category == category }
    }
}
