import SwiftUI

/// Screens of the Authenticator pushed on the `HomeCoordinator` stack the
/// module is shown in (the Authenticator tab, the Settings tab, or the split
/// view's columns), through `HomeRoute`.
enum AuthenticatorRoute: Hashable {
    /// The detail of one code.
    case account(id: UUID)
    /// Settings › Authenticator.
    case settings
}

/// How the Add sheet opens.
enum AuthenticatorAddStart: Hashable {
    /// The option list (Scan / Enter key / Choose photo, suggestions).
    case options
    /// Straight to the camera (empty state's "Scan QR code").
    case scan
    /// Straight to the form (empty state's "Enter setup key").
    case manual
}

/// Sheets of the codes list.
enum AuthenticatorSheet: Identifiable, Hashable {
    case add(AuthenticatorAddStart)

    var id: String {
        switch self {
        case .add(let start): return "add.\(start)"
        }
    }
}

/// Module-local navigation state of the codes list: its sheets. Pushes go
/// through the `HomeCoordinator` from the environment
/// (`navigateToAuthenticator(_:)`), so they land on the right stack in the
/// tab bar and in the split view.
@MainActor
final class AuthenticatorCoordinator: ObservableObject {

    @Published var sheet: AuthenticatorSheet?

    func presentAdd(_ start: AuthenticatorAddStart = .options) {
        sheet = .add(start)
    }

    func dismissSheet() {
        sheet = nil
    }
}

// MARK: - Add flow

/// Steps of the Add sheet, pushed on its own stack.
enum AuthenticatorAddRoute: Hashable {
    case scanner
    /// The setup key form; `link` preselects a connected account (Suggested).
    case manualEntry(link: AuthenticatorLinkSuggestion?)
    /// A scanned / picked QR code, ready to be saved.
    case confirm(AuthenticatorDraft)
    /// The scanner reading a Google Authenticator export; `seed` is an export
    /// code already read from a photo.
    case importScanner(seed: GoogleAuthenticatorMigrationBatch?)
    /// The codes found by an import, to pick from.
    case importPreview(AuthenticatorImportResult, source: AuthenticatorImportSource)
}

/// A connected account offered in Add › Suggested.
struct AuthenticatorLinkSuggestion: Hashable, Identifiable {
    let accountId: String
    let accountName: String
    let issuer: String
    let provider: ProviderType

    var id: String { accountId }
}

/// Navigation of the Add sheet: its stack and the way out.
@MainActor
final class AuthenticatorAddCoordinator: ObservableObject, SystemSettingsOpening {

    @Published var path: [AuthenticatorAddRoute] = []

    private let onFinish: () -> Void
    private let onImport: (Int) -> Void
    private let systemSettings: SystemSettingsOpening

    /// `onImport`: codes were imported (their count), after which the sheet
    /// closes like `onFinish`.
    init(
        onFinish: @escaping () -> Void,
        onImport: @escaping (Int) -> Void = { _ in },
        systemSettings: SystemSettingsOpening = SystemSettingsOpener()
    ) {
        self.onFinish = onFinish
        self.onImport = onImport
        self.systemSettings = systemSettings
    }

    /// The scanner without camera access: the app's page in iOS Settings.
    func openSystemSettings() {
        systemSettings.openSystemSettings()
    }

    func showScanner() {
        path.append(.scanner)
    }

    func showManualEntry(link: AuthenticatorLinkSuggestion? = nil) {
        path.append(.manualEntry(link: link))
    }

    /// A scanned code: replaces the scanner (Back returns before it).
    func showConfirm(_ draft: AuthenticatorDraft) {
        if path.last == .scanner {
            path.removeLast()
        }
        path.append(.confirm(draft))
    }

    func showImportScanner(seed: GoogleAuthenticatorMigrationBatch? = nil) {
        path.append(.importScanner(seed: seed))
    }

    /// The codes of an import: replaces the scanner it came from.
    func showImportPreview(_ result: AuthenticatorImportResult, source: AuthenticatorImportSource) {
        switch path.last {
        case .scanner, .importScanner:
            path.removeLast()
        default:
            break
        }
        path.append(.importPreview(result, source: source))
    }

    /// Saved or cancelled: closes the sheet.
    func finish() {
        onFinish()
    }

    /// `count` codes were imported: closes the sheet.
    func finishImport(count: Int) {
        onImport(count)
    }
}

// MARK: - HomeCoordinator

extension HomeCoordinator {
    func navigateToAuthenticator(_ route: AuthenticatorRoute) {
        switch route {
        case .account(let id):
            push(HomeRoute.authenticatorAccount(id: id))
        case .settings:
            push(HomeRoute.authenticatorSettings)
        }
    }
}
