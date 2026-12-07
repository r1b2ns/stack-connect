import Foundation

/// A two-factor (TOTP) account of the Authenticator.
///
/// Stored whole — secret and metadata — as ONE Keychain item per account
/// (`KeychainAuthenticatorStore`), device-only. Never log `secret`, nor a
/// code derived from it.
struct AuthenticatorAccount: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    /// The service ("GitHub", "Apple ID").
    var issuer: String
    /// The login at that service ("dana@northwind.example").
    var accountName: String
    /// The raw HMAC key (Base32-decoded setup key).
    let secret: Data
    let algorithm: OTPAlgorithm
    let digits: Int
    let period: TimeInterval
    /// Position in the codes list (ascending).
    var sortOrder: Int
    /// `AccountModel.id` of the connected StackConnect account this code
    /// signs in to, if the user linked one.
    var linkedAccountId: String?
    let createdAt: Date

    init(
        id: UUID = UUID(),
        issuer: String,
        accountName: String,
        secret: Data,
        algorithm: OTPAlgorithm = .sha1,
        digits: Int = 6,
        period: TimeInterval = 30,
        sortOrder: Int = 0,
        linkedAccountId: String? = nil,
        createdAt: Date = .now
    ) {
        self.id = id
        self.issuer = issuer
        self.accountName = accountName
        self.secret = secret
        self.algorithm = algorithm
        self.digits = digits
        self.period = period
        self.sortOrder = sortOrder
        self.linkedAccountId = linkedAccountId
        self.createdAt = createdAt
    }

    /// The title shown first: the issuer, or the account name when the
    /// setup key came without one.
    var displayTitle: String {
        issuer.isEmpty ? accountName : issuer
    }

    /// The code for `date`.
    func code(at date: Date) -> String {
        TOTPGenerator.code(secret: secret, at: date, algorithm: algorithm, digits: digits, period: period)
    }

    /// Everything a row needs to draw the code at `date`.
    func codeState(at date: Date) -> AuthenticatorCodeState {
        let remaining = TOTPGenerator.secondsRemaining(at: date, period: period)
        return AuthenticatorCodeState(
            code: code(at: date),
            secondsRemaining: remaining,
            progress: TOTPGenerator.progressRemaining(at: date, period: period),
            isExpiring: remaining <= AuthenticatorCodeState.expiringThreshold
        )
    }
}

/// A code at one instant: the digits and the countdown.
struct AuthenticatorCodeState: Equatable, Sendable {
    /// Seconds left under which the code and ring turn red.
    static let expiringThreshold = 5

    let code: String
    let secondsRemaining: Int
    /// Fraction of the period left (1 → fresh, 0 → changing).
    let progress: Double
    let isExpiring: Bool

    /// "123 456".
    var formattedCode: String { TOTPGenerator.formatted(code) }
}

/// A TOTP account being added (from a QR code or typed by hand), not saved yet.
struct AuthenticatorDraft: Equatable, Hashable, Sendable {
    var issuer: String
    var accountName: String
    var secret: Data
    var algorithm: OTPAlgorithm = .sha1
    var digits: Int = 6
    var period: TimeInterval = 30
}
