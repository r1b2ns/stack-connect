import Foundation

/// A long value, or the change of one, to open on its own screen.
struct RemoteConfigValueRoute: Hashable, Sendable {

    enum Content: Hashable, Sendable {
        case single(String)
        case change(from: String, to: String, RemoteConfigTextChange)
    }

    /// `nil` for the template's own JSON.
    let parameter: String?
    /// "Default Value", "Value for iOS users".
    let title: String
    /// "#46 → #47", or "#47" for a single value.
    let versions: String
    let isJSON: Bool
    let content: Content
}
