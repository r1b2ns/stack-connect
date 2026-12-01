import XCTest
import StackProtocols
@testable import StackConnect

/// Fixed answers for `InstallChannelReporter`, counting the StoreKit reads.
private final class StubInstallEnvironmentReader: InstallEnvironmentReading, @unchecked Sendable {
    let environment: InstallStoreEnvironment?
    let fileName: String?
    private(set) var environmentReads = 0

    init(environment: InstallStoreEnvironment?, fileName: String? = nil) {
        self.environment = environment
        self.fileName = fileName
    }

    func appTransactionEnvironment() async -> InstallStoreEnvironment? {
        environmentReads += 1
        return environment
    }

    func receiptFileName() -> String? { fileName }
}

/// `install_channel`: debug / sandbox (TestFlight, App Review) / app_store.
@MainActor
final class InstallChannelReporterTests: XCTestCase {

    // MARK: - Mapping

    func testRawValuesAreTheGA4Values() {
        XCTAssertEqual(AnalyticsUserProperty.installChannel.rawValue, "install_channel")
        XCTAssertLessThanOrEqual(AnalyticsUserProperty.installChannel.rawValue.count, FirebaseAnalyticsPayload.maxUserPropertyNameLength)
        XCTAssertEqual(AnalyticsInstallChannel.allCases.map(\.rawValue), ["debug", "sandbox", "app_store"])
        XCTAssertFalse(AnalyticsUserProperty.accountDerived.contains(.installChannel))
    }

    func testADebugBuildIsDebugWhateverTheStoreSays() {
        for environment in [InstallStoreEnvironment.production, .sandbox, .xcode, nil] {
            XCTAssertEqual(
                InstallChannelReporter.channel(isDebugBuild: true, environment: environment, receiptFileName: "receipt"),
                .debug
            )
        }
    }

    func testTheAppTransactionEnvironmentWins() {
        XCTAssertEqual(InstallChannelReporter.channel(isDebugBuild: false, environment: .production, receiptFileName: "sandboxReceipt"), .appStore)
        XCTAssertEqual(InstallChannelReporter.channel(isDebugBuild: false, environment: .sandbox, receiptFileName: "receipt"), .sandbox)
        XCTAssertEqual(InstallChannelReporter.channel(isDebugBuild: false, environment: .xcode, receiptFileName: nil), .sandbox)
    }

    func testWithoutAnAppTransactionOnlyASandboxReceiptMarksTheSandbox() {
        XCTAssertEqual(InstallChannelReporter.channel(isDebugBuild: false, environment: nil, receiptFileName: "sandboxReceipt"), .sandbox)
        XCTAssertEqual(InstallChannelReporter.channel(isDebugBuild: false, environment: nil, receiptFileName: "receipt"), .appStore)
        // No receipt URL at all (e.g. a Mac without App Store data): never
        // hidden from the funnel.
        XCTAssertEqual(InstallChannelReporter.channel(isDebugBuild: false, environment: nil, receiptFileName: nil), .appStore)
    }

    // MARK: - Detection

    func testADebugBuildNeverAsksStoreKit() async {
        let reader = StubInstallEnvironmentReader(environment: .production)

        let channel = await InstallChannelReporter.detect(isDebugBuild: true, reader: reader)

        XCTAssertEqual(channel, .debug)
        XCTAssertEqual(reader.environmentReads, 0)
    }

    func testATestFlightOrAppReviewBuildIsSandbox() async {
        let reader = StubInstallEnvironmentReader(environment: .sandbox)

        let channel = await InstallChannelReporter.detect(isDebugBuild: false, reader: reader)

        XCTAssertEqual(channel, .sandbox)
    }

    func testFallsBackToTheReceiptWhenStoreKitCannotTell() async {
        let reader = StubInstallEnvironmentReader(environment: nil, fileName: "sandboxReceipt")

        let channel = await InstallChannelReporter.detect(isDebugBuild: false, reader: reader)

        XCTAssertEqual(channel, .sandbox)
    }

    // MARK: - Reporting

    func testStartSetsTheUserPropertyOnce() async {
        let analytics = MockAnalyticsTracker()
        let sut = InstallChannelReporter(
            reader: StubInstallEnvironmentReader(environment: .production),
            userProperties: analytics,
            isDebugBuild: false
        )

        sut.start()
        sut.start()
        await sut.pendingReport?.value

        XCTAssertEqual(analytics.userPropertyUpdates, [[.installChannel: "app_store"]])
    }

    func testRespectsTheAnalyticsOptOut() async {
        let suiteName = "InstallChannelReporterTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let provider = MockAnalyticsProvider()
        let service = AnalyticsService(providers: [provider], settings: AppSettings(defaults: defaults))
        service.setEnabled(false)
        await service.pendingFlush?.value
        let sut = InstallChannelReporter(
            reader: StubInstallEnvironmentReader(environment: .sandbox),
            userProperties: service,
            isDebugBuild: false
        )

        await sut.report()
        XCTAssertFalse(provider.userPropertyCalls.contains { $0.name == "install_channel" },
                       "Opted out: kept in memory only")

        service.setEnabled(true)
        XCTAssertEqual(provider.userPropertyCalls.last { $0.name == "install_channel" }?.value, "sandbox",
                       "Sent on opt-in")
    }
}
