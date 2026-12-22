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

    static func sentences(_ parts: [String?]) -> String {
        parts.compactMap { $0 }.joined(separator: " ")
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

    // MARK: - Version detail

    static func versionTitle(_ number: String) -> String {
        String(localized: "remoteConfig.history.versionTitle", defaultValue: "Version #\(number)",
               comment: "Remote Config version history: title of a version's screen. Argument: its number.")
    }

    /// "Mateus Rocha · Dec 22, 2026 at 10:12 · Console".
    static func headerDetail(_ version: RemoteConfigVersionInfo) -> String {
        let date = version.date.map { $0.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: .app)) } ?? dayTitle(nil)
        return joined([author(version.author), date, version.origin.map(origin)])
    }

    static func changesSince(_ number: String) -> String {
        String(localized: "remoteConfig.history.changesSince", defaultValue: "Changes Since #\(number)",
               comment: "Remote Config version history: header above what changed from the version before. Argument: that version's number.")
    }

    static func rollbackNote(source: String, base: String) -> String {
        String(localized: "remoteConfig.history.rollbackNote",
               defaultValue: "This version has the same content as #\(source). Below is what changed for users, compared with #\(base).",
               comment: "Remote Config version history: note on a rollback. Arguments: the version it went back to, the version before the rollback.")
    }

    /// "#46 → #47".
    static func span(from old: RemoteConfigVersionInfo, to new: RemoteConfigVersionInfo) -> String {
        "\(number(old.number)) → \(number(new.number))"
    }

    static func openVersion(_ number: String) -> String {
        String(localized: "remoteConfig.history.openVersion", defaultValue: "View #\(number)",
               comment: "Remote Config version history: button that shows another version. Argument: its number.")
    }

    static var forcedNote: String {
        String(localized: "remoteConfig.history.forcedNote", defaultValue: "Published without checking for someone else's changes.",
               comment: "Remote Config version history: what the Forced badge means.")
    }

    static var viewContents: String {
        String(localized: "remoteConfig.history.viewContents", defaultValue: "View Contents",
               comment: "Remote Config version history: button that shows the whole content of a version, read-only.")
    }

    static var noChangesTitle: String {
        String(localized: "remoteConfig.history.noChanges.title", defaultValue: "Published With No Changes",
               comment: "Remote Config version history: title when a version has the same content as the one before.")
    }

    static func noChangesMessage(_ number: String) -> String {
        String(localized: "remoteConfig.history.noChanges.message", defaultValue: "The content is the same as #\(number).",
               comment: "Remote Config version history: text when a version has the same content as another. Argument: that version's number.")
    }

    static var unrecognizedTitle: String {
        String(localized: "remoteConfig.history.unrecognized.title", defaultValue: "Something Changed That StackConnect Can't Describe Yet",
               comment: "Remote Config version history: title when only a field the app doesn't know changed.")
    }

    static var unrecognizedMessage: String {
        String(localized: "remoteConfig.history.unrecognized.message", defaultValue: "See the difference in the template's original text.",
               comment: "Remote Config version history: text when only a field the app doesn't know changed.")
    }

    static var viewJSONDiff: String {
        String(localized: "remoteConfig.history.viewJSONDiff", defaultValue: "View Original JSON Diff",
               comment: "Remote Config version history: opens the difference between the original JSON of two versions.")
    }

    static var noEarlierTitle: String {
        String(localized: "remoteConfig.history.noEarlier.title", defaultValue: "No Earlier Version to Compare",
               comment: "Remote Config version history: title of the oldest version kept.")
    }

    static var noEarlierMessage: String {
        String(localized: "remoteConfig.history.noEarlier.message", defaultValue: "Firebase no longer keeps the version before this one.",
               comment: "Remote Config version history: text of the oldest version kept.")
    }

    static var firstVersionTitle: String {
        String(localized: "remoteConfig.history.first.title", defaultValue: "First Version",
               comment: "Remote Config version history: header of the project's first version; its whole content follows.")
    }

    static var searchChanges: String {
        String(localized: "remoteConfig.history.searchChanges", defaultValue: "Search parameters or conditions",
               comment: "Remote Config version history: search field over what changed.")
    }

    // MARK: - Comparison

    static var compare: String {
        String(localized: "remoteConfig.compare.action", defaultValue: "Compare",
               comment: "Remote Config version history: button that starts choosing two versions to compare.")
    }

    static var compareHint: String {
        String(localized: "remoteConfig.compare.hint", defaultValue: "Choose two versions. The comparison always goes from older to newer.",
               comment: "Remote Config version history: above the list while choosing two versions.")
    }

    static func compare(_ older: String, _ newer: String) -> String {
        String(localized: "remoteConfig.compare.two", defaultValue: "Compare #\(older) and #\(newer)",
               comment: "Remote Config version history: button that compares the two versions chosen. Arguments: their numbers.")
    }

    static var chooseTwo: String {
        String(localized: "remoteConfig.compare.chooseTwo", defaultValue: "Choose 2 Versions",
               comment: "Remote Config version history: disabled button while no version is chosen.")
    }

    static var chooseOneMore: String {
        String(localized: "remoteConfig.compare.chooseOneMore", defaultValue: "Choose 1 More",
               comment: "Remote Config version history: disabled button while only one version is chosen.")
    }

    static var compareWith: String {
        String(localized: "remoteConfig.compare.with", defaultValue: "Compare With…",
               comment: "Remote Config version history: menu with what to compare this version with.")
    }

    static var compareWithCurrent: String {
        String(localized: "remoteConfig.compare.withCurrent", defaultValue: "Compare with Current",
               comment: "Remote Config version history: compares this version with the one users have now.")
    }

    static var compareWithAnother: String {
        String(localized: "remoteConfig.compare.withAnother", defaultValue: "Compare with Another Version",
               comment: "Remote Config version history: opens a list to choose the version to compare with.")
    }

    static var chooseVersion: String {
        String(localized: "remoteConfig.compare.chooseVersion", defaultValue: "Choose a Version",
               comment: "Remote Config version history: title of the list to choose the version to compare with.")
    }

    static var chooseAnother: String {
        String(localized: "remoteConfig.compare.chooseAnother", defaultValue: "Choose Another Version",
               comment: "Remote Config version history: replaces the version of a comparison that couldn't be loaded.")
    }

    static var comparisonTitle: String {
        String(localized: "remoteConfig.compare.title", defaultValue: "Comparison",
               comment: "Remote Config version history: title of the screen comparing two versions.")
    }

    static var from: String {
        String(localized: "remoteConfig.compare.from", defaultValue: "From", comment: "Remote Config version history: the older version of a comparison.")
    }

    static var to: String {
        String(localized: "remoteConfig.compare.to", defaultValue: "To", comment: "Remote Config version history: the newer version of a comparison.")
    }

    static var comparisonNote: String {
        String(localized: "remoteConfig.compare.note",
               defaultValue: "The total difference between the two. What changed and changed back in between doesn't show.",
               comment: "Remote Config version history: under the two versions compared.")
    }

    static var sameContentTitle: String {
        String(localized: "remoteConfig.compare.same.title", defaultValue: "No Differences",
               comment: "Remote Config version history: title when the two versions compared are the same.")
    }

    static var sameContentMessage: String {
        String(localized: "remoteConfig.compare.same.message", defaultValue: "Both versions have the same content.",
               comment: "Remote Config version history: text when the two versions compared are the same.")
    }

    static func sideFailedTitle(_ number: String) -> String {
        String(localized: "remoteConfig.compare.failed.title", defaultValue: "Couldn't Load #\(number)",
               comment: "Remote Config version history: title when one of the two versions compared couldn't be loaded. Argument: its number.")
    }

    static func sideLoaded(_ number: String) -> String {
        String(localized: "remoteConfig.compare.failed.loaded", defaultValue: "#\(number) is already loaded.",
               comment: "Remote Config version history: after why one of the two versions couldn't be loaded. Argument: the other version's number.")
    }

    static func retrySide(_ number: String) -> String {
        String(localized: "remoteConfig.compare.failed.retry", defaultValue: "Try Loading #\(number)",
               comment: "Remote Config version history: button that loads the version that failed again. Argument: its number.")
    }

    /// "Current · Dec 22" / "Dec 15 · Mateus Rocha".
    static func comparisonDetail(_ version: RemoteConfigVersionInfo, isCurrent: Bool) -> String {
        let date = version.date.map { $0.formatted(.dateTime.day().month(.abbreviated).locale(.app)) }
        return isCurrent ? joined([current, date]) : joined([date, author(version.author)])
    }

    static var newerVersion: String {
        String(localized: "remoteConfig.history.newer", defaultValue: "Newer Version",
               comment: "Remote Config version history, VoiceOver: arrow to the version published after this one.")
    }

    static var olderVersion: String {
        String(localized: "remoteConfig.history.older", defaultValue: "Older Version",
               comment: "Remote Config version history, VoiceOver: arrow to the version published before this one.")
    }

    // MARK: - Contents

    static func contentsTitle(_ number: String) -> String {
        String(localized: "remoteConfig.history.contentsTitle", defaultValue: "Contents of #\(number)",
               comment: "Remote Config version history: title of a version's whole content. Argument: its number.")
    }

    static func contentsNote(_ date: Date?) -> String {
        guard let date else {
            return String(localized: "remoteConfig.history.readOnly", defaultValue: "Read-only.",
                          comment: "Remote Config version history: note above a version's content, which can't be edited.")
        }
        let day = date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: .app))
        return String(localized: "remoteConfig.history.contentsNote", defaultValue: "As published on \(day). Read-only.",
                      comment: "Remote Config version history: note above a version's content. Argument: a date.")
    }

    static var conditionsInOrder: String {
        String(localized: "remoteConfig.history.conditionsInOrder", defaultValue: "Conditions, in Order",
               comment: "Remote Config version history: section of a version's conditions, the first one evaluated first.")
    }

    static var emptyContents: String {
        String(localized: "remoteConfig.history.emptyContents", defaultValue: "This version has no parameters or conditions.",
               comment: "Remote Config version history: the content of a version is empty.")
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
