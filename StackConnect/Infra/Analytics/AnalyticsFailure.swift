import Foundation
import APIProviderFirebase
import StackCoreRust
import StackProtocols

/// Everything analytics may know about why an account-onboarding step failed
/// (`create_account`, `google_sign_in`, `apple_id_sign_in`,
/// `account_wizard_finished`): the `error_category`, plus, when known, the
/// form field a local check rejected, the HTTP status and the server's
/// machine error code, and a short type descriptor of an unclassified error.
///
/// Only fixed or allowlisted values leave the device: never an error message,
/// a server's detail / description text, a key, an ID, a file name or
/// anything the user typed.
struct AnalyticsFailure: Equatable, Sendable {
    var category: AnalyticsErrorCategory
    /// The key field a local format check rejected (App Store Connect key,
    /// Firebase service account key).
    var field: AnalyticsErrorField?
    /// The HTTP status the service answered with.
    var httpStatus: Int?
    /// The server's machine code (`AnalyticsServerError.safeCode`), or a fixed
    /// local reason (e.g. `FirebaseServiceAccountKeyIssue.Code`).
    var errorCode: String?
    /// `AnalyticsErrorType.describe`, only for `unknown` / `network`.
    var errorType: String?

    init(
        category: AnalyticsErrorCategory,
        field: AnalyticsErrorField? = nil,
        httpStatus: Int? = nil,
        errorCode: String? = nil,
        errorType: String? = nil
    ) {
        self.category = category
        self.field = field
        self.httpStatus = httpStatus
        self.errorCode = errorCode
        self.errorType = errorType
    }

    /// Classifies `error` (`AnalyticsErrorCategory(connectionError:)` unless
    /// `category` is given) and reads its HTTP status / server code and, for
    /// `unknown` and `network`, its type.
    init(error: Error, category: AnalyticsErrorCategory? = nil) {
        let category = category ?? AnalyticsErrorCategory(connectionError: error)
        let server = AnalyticsServerError.details(of: error)
        self.init(
            category: category,
            httpStatus: server.httpStatus,
            errorCode: server.errorCode,
            errorType: category == .unknown || category == .network ? AnalyticsErrorType.describe(error) : nil
        )
    }

    static let validation = AnalyticsFailure(category: .validation)
    static let duplicate = AnalyticsFailure(category: .duplicate)
    static let storage = AnalyticsFailure(category: .storage)
    static let unknown = AnalyticsFailure(category: .unknown)

    /// `error_category`, then `error_field`, `http_status`, `error_code`,
    /// `error_type` when known, to merge into an `action` event.
    var parameters: [String: AnalyticsValue] {
        var parameters = category.parameters
        if let field {
            parameters.merge(field.parameters) { _, new in new }
        }
        if let httpStatus {
            parameters[AnalyticsParameterKey.httpStatus] = .int(httpStatus)
        }
        if let errorCode {
            parameters[AnalyticsParameterKey.errorCode] = .string(errorCode)
        }
        if let errorType {
            parameters[AnalyticsParameterKey.errorType] = .string(errorType)
        }
        return parameters
    }
}

// MARK: - Server status and code

/// Reads the HTTP status and the server's machine error code of a failed
/// call. The code is the only thing read from the server's body, and only
/// when it matches `safeCode`'s allowlist.
enum AnalyticsServerError {

    struct Details: Equatable, Sendable {
        var httpStatus: Int?
        var errorCode: String?
    }

    /// Longest `error_code` sent.
    static let maxCodeLength = 60

    static func details(of error: Error) -> Details {
        switch error {
        case let stackError as StackError:
            return details(of: stackError)
        case let firebaseError as APIProviderFirebase.Error:
            if case .requestFailure(let status, let response, _) = firebaseError {
                return Details(httpStatus: status, errorCode: safeCode(response?.error?.status))
            }
            return Details()
        case let authError as FirebaseAuthError:
            if case .tokenExchangeFailed(let status, let body) = authError {
                return Details(httpStatus: status, errorCode: body.flatMap(ServerErrorBody.machineCode))
            }
            return Details()
        case let googleError as GoogleAuthError:
            if case .http(let status, let summary) = googleError {
                return Details(httpStatus: status, errorCode: safeCode(summary?.status ?? summary?.oauthError))
            }
            return Details()
        default:
            return Details()
        }
    }

    /// `code` when it is a machine code: letters, digits, `_`, `.` and `-`
    /// only, 1–60 characters, not all digits. `nil` otherwise (free text).
    static func safeCode(_ code: String?) -> String? {
        guard let code = code?.trimmingCharacters(in: .whitespacesAndNewlines),
              (1...maxCodeLength).contains(code.count),
              code.unicodeScalars.allSatisfy(isCodeScalar),
              !code.unicodeScalars.allSatisfy({ ("0"..."9").contains($0) }) else {
            return nil
        }
        return code
    }

    // MARK: Private

    private static func details(of error: StackError) -> Details {
        switch error {
        case .Http(let status, let message):
            return Details(httpStatus: Int(status), errorCode: ServerErrorBody.machineCode(message))
        case .Auth(let message):
            // The core words these itself, embedding the status and body it
            // got: "validation failed (401): {…}", "(HTTP 401)", "token
            // exchange failed (invalid_grant): …".
            return Details(
                httpStatus: status(in: message),
                errorCode: ServerErrorBody.machineCode(message) ?? oauthCode(in: message)
            )
        case .PendingAgreements(let message):
            // Only ever raised for an App Store Connect 403.
            return Details(httpStatus: 403, errorCode: ServerErrorBody.machineCode(message))
        default:
            return Details()
        }
    }

    private static let statusPattern = try? NSRegularExpression(pattern: #"\((?:HTTP )?([1-5][0-9]{2})(?=[\s)])"#)
    private static let oauthPattern = try? NSRegularExpression(pattern: #"token exchange failed \(([A-Za-z0-9_.\-]{1,60})\)"#)

    private static func status(in message: String) -> Int? {
        firstGroup(of: statusPattern, in: message).flatMap(Int.init)
    }

    private static func oauthCode(in message: String) -> String? {
        safeCode(firstGroup(of: oauthPattern, in: message))
    }

    private static func firstGroup(of regex: NSRegularExpression?, in text: String) -> String? {
        guard let regex,
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    private static func isCodeScalar(_ scalar: Unicode.Scalar) -> Bool {
        ("A"..."Z").contains(scalar) || ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar)
            || scalar == "_" || scalar == "." || scalar == "-"
    }
}

// MARK: - Error type

/// A short, safe descriptor of a Swift error for `error_type`: its type and
/// case (or code), never its message nor any associated value.
///
/// `URLError.-1009`, `DecodingError.keyNotFound`, `StackError.Unsupported`,
/// `GooglePlayServiceAccount.ParseError.malformedJSON`,
/// `NSError.NSCocoaErrorDomain.4`, `NSError.other.12`.
enum AnalyticsErrorType {

    /// Longest `error_type` sent (Firebase caps string values at 100).
    static let maxLength = 100

    /// `NSError` domains sent by name; any other is `other`.
    static let knownDomains: Set<String> = [
        NSURLErrorDomain, NSCocoaErrorDomain, NSPOSIXErrorDomain, NSOSStatusErrorDomain,
        "kCFErrorDomainCFNetwork", "NSXMLParserErrorDomain", "SKErrorDomain",
        "SwiftData.SwiftDataError", "NSSQLiteErrorDomain"
    ]

    static func describe(_ error: Error) -> String {
        sanitized(rawDescription(of: error))
    }

    // MARK: Private

    private static func rawDescription(of error: Error) -> String {
        switch error {
        case let urlError as URLError:
            return "URLError.\(urlError.code.rawValue)"
        case let decodingError as DecodingError:
            return "DecodingError.\(caseName(of: decodingError) ?? "unknown")"
        case let googleError as GoogleAuthError:
            if case .network(let code) = googleError { return "URLError.\(code.rawValue)" }
        case let firebaseError as APIProviderFirebase.Error:
            if case .requestExecutorError(let underlying) = firebaseError {
                return "APIProviderFirebase.requestExecutorError." + rawDescription(of: underlying)
            }
        default:
            break
        }

        if type(of: error) is NSError.Type {
            let nsError = error as NSError
            let domain = knownDomains.contains(nsError.domain) ? nsError.domain : "other"
            return "NSError.\(domain).\(nsError.code)"
        }

        let name = typeName(of: error)
        if let caseName = caseName(of: error) {
            return "\(name).\(caseName)"
        }
        if Mirror(reflecting: error).displayStyle == .enum {
            // A case name that can't be read safely: its bridged code.
            return "\(name).\((error as NSError).code)"
        }
        return name
    }

    /// The type without its module: `StackError`,
    /// `GooglePlayServiceAccount.ParseError`, `APIProviderFirebase.Error`.
    private static func typeName(of error: Error) -> String {
        let components = String(reflecting: type(of: error)).split(separator: ".")
        return components.count > 1 ? components.dropFirst().joined(separator: ".") : components.joined()
    }

    /// The enum case name: the label of a case with associated values (never
    /// the values), or the name of a payload-free case when the type doesn't
    /// customize its description.
    private static func caseName(of error: Any) -> String? {
        let mirror = Mirror(reflecting: error)
        guard mirror.displayStyle == .enum else { return nil }
        let name: String?
        if let label = mirror.children.first?.label {
            name = label
        } else if !(error is CustomStringConvertible), !(error is CustomDebugStringConvertible) {
            name = String(describing: error)
        } else {
            name = nil
        }
        guard let name, isIdentifier(name) else { return nil }
        return name
    }

    private static func isIdentifier(_ text: String) -> Bool {
        guard let first = text.unicodeScalars.first, !("0"..."9").contains(first) else { return false }
        return text.unicodeScalars.allSatisfy {
            ("A"..."Z").contains($0) || ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "_"
        }
    }

    private static func sanitized(_ text: String) -> String {
        let allowed = text.unicodeScalars.filter {
            ("A"..."Z").contains($0) || ("a"..."z").contains($0) || ("0"..."9").contains($0)
                || $0 == "_" || $0 == "." || $0 == "-"
        }
        return String(String.UnicodeScalarView(allowed).prefix(maxLength))
    }
}
