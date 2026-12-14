import Foundation

/// The fields of a Google Cloud service-account JSON key file, read offline
/// before any network call. Shared by the Google Play (`GooglePlayServiceAccount`)
/// and Firebase (`FirebaseServiceAccountKeyFormat`) format checks, which each
/// decide which fields they require and word their own messages.
///
/// Every field is optional so a missing one can be reported precisely instead
/// of as a generic decoding failure. Identifiers are trimmed and blank means
/// absent; `type` is kept as written and `privateKey` byte-for-byte (only
/// blank-checked).
///
/// Security: never log `privateKey` nor the raw JSON.
struct GoogleServiceAccountKeyFile: Equatable, Sendable {

    /// The only `type` a service-account key file declares.
    static let serviceAccountType = "service_account"

    /// As written in the file (not trimmed).
    let type: String?
    let projectId: String?
    let privateKeyId: String?
    /// The PEM exactly as decoded from JSON (real newlines), `nil` when blank.
    let privateKey: String?
    let clientEmail: String?

    /// Why the text is not a readable key file at all.
    enum DecodeError: Error, Equatable {
        case empty
        /// Not a JSON object, or a known field of the wrong JSON type.
        case malformedJSON
    }

    /// Decodes `json` (surrounding whitespace ignored).
    static func decode(_ json: String) throws -> GoogleServiceAccountKeyFile {
        let trimmed = json.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DecodeError.empty }

        let wire: Wire
        do {
            wire = try JSONDecoder().decode(Wire.self, from: Data(trimmed.utf8))
        } catch {
            // Deliberately not logging `error`: decoding errors can echo the
            // offending JSON fragment, which may be key material.
            throw DecodeError.malformedJSON
        }

        let privateKey = wire.privateKey.flatMap {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0
        }
        return GoogleServiceAccountKeyFile(
            type: wire.type,
            projectId: nonBlank(wire.projectId),
            privateKeyId: nonBlank(wire.privateKeyId),
            privateKey: privateKey,
            clientEmail: nonBlank(wire.clientEmail)
        )
    }

    /// `false` only when the file declares a `type` other than `service_account`
    /// (an OAuth client, an `authorized_user` file, …). A file without `type`
    /// passes: the required fields decide.
    var isServiceAccountType: Bool {
        type.map { $0 == Self.serviceAccountType } ?? true
    }

    // MARK: - Private

    private struct Wire: Decodable {
        let type: String?
        let clientEmail: String?
        let privateKeyId: String?
        let privateKey: String?
        let projectId: String?

        enum CodingKeys: String, CodingKey {
            case type
            case clientEmail = "client_email"
            case privateKeyId = "private_key_id"
            case privateKey = "private_key"
            case projectId = "project_id"
        }
    }

    private static func nonBlank(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
