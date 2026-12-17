import XCTest
@testable import StackConnect

/// The "last delivery" line of Settings › Push › App Store Connect
/// (`AppStorePushDeliveryStatus` mapping + `AppStorePushDeliveryLine`).
/// Runs with `-testLanguage en`: titles are English, the relative date
/// follows the injected locale.
final class AppStorePushDeliveryLineTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var fiftyTwoMinutesAgo: Date { now.addingTimeInterval(-52 * 60) }
    private let english = Locale(identifier: "en_US")

    // MARK: - Mapping (AppStoreWebhookDelivery -> status)

    func testNoDeliveryMapsToNone() {
        XCTAssertEqual(AppStorePushDeliveryStatus(nil), AppStorePushDeliveryStatus.none)
    }

    func testFailedDeliveryCarriesTheStatusCodeAndMessage() {
        let delivery = AppStoreWebhookDelivery(id: "d", state: .failed, createdDate: Date(timeIntervalSince1970: 1),
                                               sentDate: Date(timeIntervalSince1970: 2),
                                               errorMessage: "Not Found", httpStatusCode: 404)

        XCTAssertEqual(AppStorePushDeliveryStatus(delivery),
                       .failed(Date(timeIntervalSince1970: 2), httpStatusCode: 404, errorMessage: "Not Found"))
    }

    func testFailedDeliveryWithoutStatusCodeKeepsTheMessage() {
        let delivery = AppStoreWebhookDelivery(id: "d", state: .failed, createdDate: Date(timeIntervalSince1970: 1),
                                               errorMessage: "  The request timed out.  ")

        XCTAssertEqual(AppStorePushDeliveryStatus(delivery),
                       .failed(Date(timeIntervalSince1970: 1), httpStatusCode: nil, errorMessage: "The request timed out."))
    }

    func testFailedDeliveryWithBlankMessageHasNoMessage() {
        let delivery = AppStoreWebhookDelivery(id: "d", state: .failed, errorMessage: "   ")

        XCTAssertEqual(AppStorePushDeliveryStatus(delivery), .failed(nil, httpStatusCode: nil, errorMessage: nil))
    }

    func testSucceededAndPendingDeliveriesMap() {
        let date = Date(timeIntervalSince1970: 5)
        XCTAssertEqual(AppStorePushDeliveryStatus(AppStoreWebhookDelivery(id: "s", state: .succeeded, createdDate: date, httpStatusCode: 200)),
                       .succeeded(date))
        XCTAssertEqual(AppStorePushDeliveryStatus(AppStoreWebhookDelivery(id: "p", state: .pending, createdDate: date)),
                       .pending(date))
    }

    // MARK: - Displayed text

    func testFailedWithStatusCodeShowsIt() {
        let status = AppStorePushDeliveryStatus.failed(fiftyTwoMinutesAgo, httpStatusCode: 404, errorMessage: "Not Found")

        XCTAssertEqual(AppStorePushDeliveryLine.title(for: status, now: now, locale: english),
                       "Last delivery failed (HTTP 404) · 52 minutes ago")
    }

    func testFailedWithMessageOnlyShowsAShortMessage() {
        let status = AppStorePushDeliveryStatus.failed(fiftyTwoMinutesAgo, httpStatusCode: nil, errorMessage: "The request timed out.")

        XCTAssertEqual(AppStorePushDeliveryLine.title(for: status, now: now, locale: english),
                       "Last delivery failed (The request timed out) · 52 minutes ago")
    }

    func testFailedWithNeitherKeepsThePlainText() {
        let status = AppStorePushDeliveryStatus.failed(fiftyTwoMinutesAgo, httpStatusCode: nil, errorMessage: nil)

        XCTAssertEqual(AppStorePushDeliveryLine.title(for: status, now: now, locale: english),
                       "Last delivery failed · 52 minutes ago")
    }

    func testFailedMessageNeverShowsTheEndpointURL() {
        let status = AppStorePushDeliveryStatus.failed(
            fiftyTwoMinutesAgo, httpStatusCode: nil,
            errorMessage: "Could not connect to https://relay.example.com/v1/hooks/abc?token=x (connection refused)")

        let title = AppStorePushDeliveryLine.title(for: status, now: now, locale: english)

        XCTAssertEqual(title, "Last delivery failed (Could not connect to (connection refused)) · 52 minutes ago")
        XCTAssertFalse(title?.contains("relay.example.com") ?? true)
        XCTAssertFalse(title?.contains("https") ?? true)
    }

    func testBareHostIsStrippedToo() {
        let reason = AppStorePushDeliveryLine.shortReason("Host relay.example.com unreachable")

        XCTAssertEqual(reason, "Host unreachable")
    }

    func testMessageThatIsOnlyAURLFallsBackToThePlainText() {
        XCTAssertNil(AppStorePushDeliveryLine.shortReason("https://relay.example.com/hook"))
        XCTAssertEqual(AppStorePushDeliveryLine.failedTitle(httpStatusCode: nil, errorMessage: "https://relay.example.com/hook"),
                       "Last delivery failed")
    }

    func testLongMessageIsCapped() {
        let reason = AppStorePushDeliveryLine.shortReason(String(repeating: "word ", count: 40))

        XCTAssertLessThanOrEqual(reason?.count ?? .max, AppStorePushDeliveryLine.maxReasonLength)
        XCTAssertTrue(reason?.hasSuffix("…") ?? false)
    }

    func testStatusCodeWinsOverTheMessage() {
        XCTAssertEqual(AppStorePushDeliveryLine.failedTitle(httpStatusCode: 500, errorMessage: "Internal Server Error"),
                       "Last delivery failed (HTTP 500)")
    }

    func testUnavailableShowsNothing() {
        XCTAssertNil(AppStorePushDeliveryLine.title(for: .unavailable, now: now, locale: english))
    }

    /// Regression: a webhook deleted in App Store Connect showed no line.
    func testRemovedSaysItWasDeletedInAppStoreConnect() {
        XCTAssertEqual(AppStorePushDeliveryLine.title(for: .removed, now: now, locale: english),
                       "Deleted in App Store Connect")
    }

    func testMissingDateShowsTheTitleOnly() {
        XCTAssertEqual(AppStorePushDeliveryLine.title(for: .succeeded(nil), now: now, locale: english),
                       "Last delivery succeeded")
    }

    // MARK: - Locale (regression: the date was in the device language, "il y a 52 minutes")

    func testRelativeDateFollowsTheGivenLocaleNotTheDevice() {
        let title = AppStorePushDeliveryLine.line("Última entrega falhou", fiftyTwoMinutesAgo,
                                                  now: now, locale: Locale(identifier: "pt_BR"))

        XCTAssertEqual(title, "Última entrega falhou · há 52 minutos")
        XCTAssertFalse(title.contains("il y a"))
        XCTAssertFalse(title.contains("ago"))
    }

    func testRelativeDateUsesTheAppLocaleByDefault() {
        let title = AppStorePushDeliveryLine.line("t", fiftyTwoMinutesAgo, now: now)
        let expected = RelativeDateTimeFormatter().with {
            $0.locale = .app
            $0.dateTimeStyle = .named
            $0.unitsStyle = .full
        }.localizedString(for: fiftyTwoMinutesAgo, relativeTo: now)

        XCTAssertEqual(title, "t · \(expected)")
    }
}

private extension RelativeDateTimeFormatter {
    func with(_ configure: (RelativeDateTimeFormatter) -> Void) -> RelativeDateTimeFormatter {
        configure(self)
        return self
    }
}
