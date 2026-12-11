import SwiftUI

/// A code host's brand: the badge's two letters and its tint. The one source
/// of these colours: the accounts' descriptors (`ServiceRegistry`), the app's
/// `CodeHostBadge` and the CI run Live Activity all read them here.
///
/// Compiled into BOTH the app and the widget extension (project.yml lists
/// this file in the extension's sources): keep it free of app types. Raw
/// values match `CodeHostKind` and `CIRunActivityAttributes.Host`.
enum StackCodeHostBrand: String, Hashable, Sendable {
    case github
    case gitlab
    case azureDevOps

    /// Brand abbreviations, never translated.
    var badgeText: String {
        switch self {
        case .github:      return "GH"
        case .gitlab:      return "GL"
        case .azureDevOps: return "Az"
        }
    }

    /// Brand-like tints under white letters (SF Symbols has no brand logos).
    var color: Color {
        switch self {
        case .github:      return Color(red: 0.14, green: 0.16, blue: 0.18)
        case .gitlab:      return Color(red: 0.89, green: 0.26, blue: 0.15)
        case .azureDevOps: return Color(red: 0.0, green: 0.47, blue: 0.84)
        }
    }
}

/// A code host's badge: its two letters on a rounded square in its colour
/// ("GL" on orange-red). VoiceOver reads `accessibilityName` ("GitLab").
struct StackHostBadge: View {

    let brand: StackCodeHostBrand
    var size: CGFloat = 40
    let accessibilityName: String

    var body: some View {
        Text(verbatim: brand.badgeText)
            .font(.system(size: size * 0.36, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(brand.color.gradient, in: RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .accessibilityLabel(Text(verbatim: accessibilityName))
    }
}

#Preview {
    HStack {
        StackHostBadge(brand: .github, size: 32, accessibilityName: "GitHub")
        StackHostBadge(brand: .gitlab, size: 32, accessibilityName: "GitLab")
        StackHostBadge(brand: .azureDevOps, size: 32, accessibilityName: "Azure DevOps")
    }
    .padding()
}
