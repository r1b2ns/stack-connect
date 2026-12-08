import Foundation

/// Builds the plaintext JSON payload for an account `.scexport` file.
///
/// Single source of truth for the export payload shape, shared by every export
/// call site so the serialization can never diverge (DRY + Open/Closed). The
/// caller assembles the provider-specific `credentials` dict (from its keychain
/// read) and passes it in; this builder is pure and has no keychain/storage
/// dependency, which keeps it trivially testable.
enum AccountExportPayloadBuilder {

    /// Payload key of the Google Play developer account ID.
    static let googlePlayDeveloperIdKey = "googlePlayDeveloperId"

    /// Assembles the export dictionary and serializes it to a pretty-printed JSON
    /// string. Returns `nil` if serialization fails.
    ///
    /// Backward-compat contract: `appsBundles` is written **only when non-empty**.
    /// nil / empty ⇒ the key is omitted ⇒ importers treat it as "all apps".
    static func makeJSON(
        account: AccountModel,
        exportName: String,
        rules: AccountRules,
        expirationDate: Date?,
        appsBundles: [String]?,
        credentials: [String: String]?,
        projects: [ProjectModel] = []
    ) -> String? {
        var exportDict: [String: Any] = [
            "id": account.id,
            "name": exportName,
            "providerType": account.providerType.rawValue,
            "createdAt": ISO8601DateFormatter().string(from: account.createdAt)
        ]

        exportDict["rules"] = [
            "apps": rules.apps.map(\.rawValue),
            "version": rules.version.map(\.rawValue),
            "users": rules.users.map(\.rawValue),
            "review": rules.review.map(\.rawValue),
            "testFlight": rules.testFlight.map(\.rawValue),
            "analytics": rules.analytics.map(\.rawValue),
            "provisioning": rules.provisioning.map(\.rawValue)
        ]

        exportDict["role"] = account.role.rawValue

        if let expirationDate {
            exportDict["expirationDate"] = ISO8601DateFormatter().string(from: expirationDate)
        }

        // Only a non-empty selection restricts. nil/empty ⇒ omit the key so
        // older importers keep treating the file as "all apps allowed".
        if let appsBundles, !appsBundles.isEmpty {
            exportDict["appsBundles"] = appsBundles
        }

        // Google Play developer account ID (plan U3): not secret, written only
        // when set. Older importers ignore the key.
        if account.providerType == .googlePlay, let developerId = account.googlePlayDeveloperId, !developerId.isEmpty {
            exportDict[Self.googlePlayDeveloperIdKey] = developerId
        }

        if let credentials, !credentials.isEmpty {
            exportDict["credentials"] = credentials
        }

        // Projects (flag `projects`): written only when some project links
        // this account. Older importers ignore the key.
        if let projectsObject = AccountProjectsTransfer.jsonObject(for: projects) {
            exportDict[AccountProjectsTransfer.payloadKey] = projectsObject
        }

        guard let data = try? JSONSerialization.data(withJSONObject: exportDict, options: .prettyPrinted),
              let json = String(data: data, encoding: .utf8) else {
            return nil
        }

        return json
    }
}
