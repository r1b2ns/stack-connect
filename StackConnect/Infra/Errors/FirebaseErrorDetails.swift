import Foundation
import APIProviderFirebase

/// The technical lines of a failed Firebase / Google call for the Share
/// Error report (`ErrorReportContext.technicalDetails`): the HTTP status,
/// Google's status, reasons and raw message, and the endpoint (host and path,
/// no query). Never a header, a token or a body other than Google's error.
enum FirebaseErrorDetails {

    static func lines(for error: Error) -> [String] {
        guard case .requestFailure(let status, let response, let url)? = error as? APIProviderFirebase.Error else {
            return []
        }
        var lines = ["HTTP \(status)"]
        if let googleStatus = response?.error?.status {
            lines.append("Status: \(googleStatus)")
        }
        let reasons = (response?.error?.details?.compactMap(\.reason) ?? []) + (response?.error?.errors?.compactMap(\.reason) ?? [])
        if !reasons.isEmpty {
            lines.append("Reason: \(reasons.joined(separator: ", "))")
        }
        if let message = response?.error?.message, !message.isEmpty {
            lines.append("Google: \(message)")
        }
        if let url, let host = url.host {
            lines.append("Endpoint: \(host)\(url.path)")
        }
        return lines
    }
}
