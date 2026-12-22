import Foundation

/// The texts of the Remote Config version history, in one place: the screens
/// and the tests read them from here.
enum RemoteConfigHistoryCopy {

    // MARK: - List

    static var title: String {
        String(localized: "remoteConfig.history.title", defaultValue: "Version History",
               comment: "Remote Config: title of the screen (and of the row that opens it) listing the published versions of the template.")
    }

    /// "#47": the same in every language.
    static func number(_ number: String) -> String { "#\(number)" }

    /// "#47 · 2 hours ago · Mateus Rocha", under the entry row's title.
    static func entrySubtitle(_ version: RemoteConfigVersionInfo) -> String {
        joined([number(version.number), version.date.map { $0.formatted(.relative(presentation: .named).locale(.app)) }, version.author.map(author)])
    }

    /// "Mateus Rocha · 10:12 · Console".
    static func rowDetail(_ version: RemoteConfigVersionInfo) -> String {
        joined([author(version.author), version.date.map { $0.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: .app)) },
                version.origin.map(origin)])
    }

    static func joined(_ parts: [String?]) -> String {
        parts.compactMap { $0 }.joined(separator: " · ")
    }

    /// The day's header; with the year when it isn't this one (the active
    /// version is never deleted, so it can be old).
    static func dayTitle(_ day: Date?, calendar: Calendar = .current) -> String {
        guard let day else {
            return String(localized: "remoteConfig.history.unknownDate", defaultValue: "Unknown date",
                          comment: "Remote Config version history: header of the versions Firebase has no date for.")
        }
        guard calendar.component(.year, from: day) != calendar.component(.year, from: Date()) else {
            return StackDayTitle.title(day, calendar: calendar)
        }
        return day.formatted(Date.FormatStyle(date: .long, time: .omitted, locale: .app))
    }

    static func author(_ author: RemoteConfigVersionInfo.Author?) -> String {
        switch author {
        case .person(let name, let email):
            return name ?? email ?? unknownAuthor
        case .serviceAccount:
            return String(localized: "remoteConfig.history.serviceAccount", defaultValue: "Service account",
                          comment: "Remote Config version history: the author of a version published with a Google service account (not a person).")
        case nil:
            return unknownAuthor
        }
    }

    private static var unknownAuthor: String {
        String(localized: "remoteConfig.history.unknownAuthor", defaultValue: "Unknown author",
               comment: "Remote Config version history: Firebase doesn't say who published the version.")
    }

    static func origin(_ origin: RemoteConfigVersionInfo.Origin) -> String {
        switch origin {
        case .console:
            return String(localized: "remoteConfig.history.origin.console", defaultValue: "Console",
                          comment: "Remote Config version history: the version was published in the Firebase console.")
        case .restAPI:
            return "API"
        case .adminSDK:
            return "Admin SDK"
        case .other(let raw):
            return raw
        }
    }

    static var noNote: String {
        String(localized: "remoteConfig.history.noNote", defaultValue: "No note",
               comment: "Remote Config version history: the version was published without a description.")
    }

    static var current: String {
        String(localized: "remoteConfig.history.current", defaultValue: "Current",
               comment: "Remote Config version history: badge of the version users have now.")
    }

    static var forced: String {
        String(localized: "remoteConfig.history.forced", defaultValue: "Forced",
               comment: "Remote Config version history: badge of a version published without checking for someone else's changes (a forced update).")
    }

    static func rollback(to source: String?) -> String {
        guard let source else {
            return String(localized: "remoteConfig.history.rollback", defaultValue: "Rollback",
                          comment: "Remote Config version history: badge of a version that went back to an older one Firebase doesn't name.")
        }
        return String(localized: "remoteConfig.history.rollbackTo", defaultValue: "Rollback to #\(source)",
                      comment: "Remote Config version history: badge of a version that went back to an older one. Argument: that version's number.")
    }

    static var retention: String {
        String(localized: "remoteConfig.history.retention", defaultValue: "Firebase keeps up to 300 versions, and past versions for 90 days.",
               comment: "Remote Config version history: footer at the end of the list.")
    }

    static var pageFailed: String {
        String(localized: "remoteConfig.history.pageFailed", defaultValue: "Couldn't load older versions.",
               comment: "Remote Config version history: the next page of the list failed; a Retry button follows.")
    }

    // MARK: - States

    static var neverPublishedTitle: String {
        String(localized: "remoteConfig.history.neverPublished.title", defaultValue: "Nothing Published Yet",
               comment: "Remote Config version history: title when the project's Remote Config was never published.")
    }

    static var neverPublishedMessage: String {
        String(localized: "remoteConfig.history.neverPublished.message",
               defaultValue: "This project's Remote Config hasn't been published. Its versions will show here.",
               comment: "Remote Config version history: text when the project's Remote Config was never published.")
    }

    static var onlyVersionTitle: String {
        String(localized: "remoteConfig.history.onlyVersion.title", defaultValue: "No History Yet",
               comment: "Remote Config version history: title under the only version kept, with nothing to compare it with.")
    }

    static var onlyVersionMessage: String {
        String(localized: "remoteConfig.history.onlyVersion.message",
               defaultValue: "Only the current version is kept. The next publish will show here with what changed.",
               comment: "Remote Config version history: text under the only version kept (Firebase deletes past versions after 90 days).")
    }

    static var openConsole: String {
        String(localized: "remoteConfig.history.openConsole", defaultValue: "Open in Firebase Console",
               comment: "Remote Config version history: button that opens the project's Remote Config in the Firebase console.")
    }

    // MARK: - Failures

    static func expiredTitle(_ number: String) -> String {
        String(localized: "remoteConfig.history.expired.title", defaultValue: "Version #\(number) No Longer Exists",
               comment: "Remote Config version history: title when the version was deleted by Firebase after the list was read. Argument: the version's number.")
    }

    static var expiredMessage: String {
        String(localized: "remoteConfig.history.expired.message", defaultValue: "Firebase no longer keeps this version.",
               comment: "Remote Config version history: text when the version was deleted by Firebase (past versions are kept for 90 days).")
    }

    static var reloadList: String {
        String(localized: "remoteConfig.history.reloadList", defaultValue: "Reload List",
               comment: "Remote Config version history: button that reads the version list again after a version expired.")
    }

    static var rateLimitedTitle: String {
        String(localized: "remoteConfig.rateLimited.title", defaultValue: "Too Many Requests",
               comment: "Remote Config: title when Google limits the requests (HTTP 429).")
    }

    static var rateLimitedMessage: String {
        String(localized: "remoteConfig.rateLimited.message", defaultValue: "Google is limiting requests. Try again in a minute.",
               comment: "Remote Config: text when Google limits the requests (HTTP 429).")
    }

    static var noCredentialsTitle: String {
        String(localized: "remoteConfig.noCredentials.title", defaultValue: "No Credentials",
               comment: "Remote Config: title when the account has no key saved on this device.")
    }

    static var apiDisabledMessage: String {
        String(localized: "remoteConfig.apiDisabled.message",
               defaultValue: "The Firebase Remote Config API is not enabled for this project. Enable it in the Google Cloud Console, then try again.",
               comment: "Remote Config: Google says its API is disabled in the user's project; an Enable API button follows. 'Firebase Remote Config API' and 'Google Cloud Console' are Google's names.")
    }
}
