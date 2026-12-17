import XCTest
@testable import StackConnect

/// Pins the console pages the Google Play and App Store Connect key tutorials
/// open, which steps import the key file, and that shared tutorials carry the
/// link addresses.
@MainActor
final class KeyTutorialLinksTests: XCTestCase {

    private func urls(of steps: [TutorialStep]) -> [String?] {
        steps.map { $0.action?.url?.absoluteString }
    }

    private func importIndices(of steps: [TutorialStep]) -> [Int] {
        steps.indices.filter {
            if case .importFile = steps[$0].action { return true }
            return false
        }
    }

    // MARK: - Google Play

    func testGooglePlayStepsAndLinks() {
        let steps = GooglePlayKeyTutorial.steps

        XCTAssertEqual(steps.map(\.text), [
            "Open Google Cloud Console",
            "Enable the Reporting API",
            "Create a service account",
            "Create a JSON key",
            "Invite it in Play Console",
            "Import the .json file"
        ])
        XCTAssertEqual(urls(of: steps), [
            nil,
            "https://console.cloud.google.com/apis/library/playdeveloperreporting.googleapis.com",
            "https://console.cloud.google.com/iam-admin/serviceaccounts",
            nil,
            "https://play.google.com/console/users-and-permissions",
            nil
        ])
    }

    func testGooglePlayLinkTitles() {
        let titles = GooglePlayKeyTutorial.steps.compactMap { step -> String? in
            guard case .link(let link) = step.action else { return nil }
            return link.item.title
        }
        XCTAssertEqual(titles, ["Open the Reporting API", "Open Service Accounts in Google Cloud", "Open Users and permissions"])
    }

    func testGooglePlayImportsTheJsonFileOnTheLastStep() {
        let steps = GooglePlayKeyTutorial.steps

        XCTAssertEqual(importIndices(of: steps), [steps.count - 1])
        XCTAssertEqual(steps.last?.action, .importFile(title: "Import .json file"))
        XCTAssertEqual(steps.last?.detail, FirebaseKeyTutorial.steps.last?.detail, "Both service account guides share the import step")
        XCTAssertFalse(steps.last?.detail?.contains("above") == true, steps.last?.detail ?? "")
    }

    func testGooglePlayCaptionIsKept() {
        XCTAssertTrue(GooglePlayKeyTutorial.caption.contains("Play Console access can take a while"), GooglePlayKeyTutorial.caption)
    }

    // MARK: - App Store Connect

    func testTheTeamKeyTutorialLinksToTheAppStoreConnectAPIPage() {
        let steps = AppStoreConnectKeyTutorial.steps(for: .team)

        XCTAssertEqual(urls(of: steps).compactMap { $0 }, ["https://appstoreconnect.apple.com/access/integrations/api"])
        let linked = steps.first { $0.action?.url != nil }
        XCTAssertEqual(linked?.text, "Integrations > App Store Connect API")
        guard case .link(let link) = linked?.action else { return XCTFail("Expected a link") }
        XCTAssertEqual(link.item.title, "Open App Store Connect API")
    }

    func testTheIndividualKeyTutorialLinksToPeople() {
        let steps = AppStoreConnectKeyTutorial.steps(for: .individual)

        XCTAssertEqual(urls(of: steps).compactMap { $0 }, ["https://appstoreconnect.apple.com/access/users"])
        XCTAssertEqual(steps[1].text, "Users and Access › your user")
        guard case .link(let link) = steps[1].action else { return XCTFail("Expected a link") }
        XCTAssertEqual(link.item.title, "Open People in App Store Connect")
    }

    func testBothKeyKindsImportTheP8FileOnTheLastStep() {
        for keyType in [AppleAPIKeyType.team, .individual] {
            let steps = AppStoreConnectKeyTutorial.steps(for: keyType)

            XCTAssertEqual(importIndices(of: steps), [steps.count - 1], "\(keyType)")
            XCTAssertEqual(steps.last?.text, "Download the .p8 file")
            XCTAssertEqual(steps.last?.action, .importFile(title: "Import .p8 file"))
            XCTAssertTrue(steps.last?.detail?.contains("\"Download API Key\"") == true, steps.last?.detail ?? "")
            XCTAssertTrue(steps.last?.detail?.contains("Files › Downloads") == true, steps.last?.detail ?? "")
            XCTAssertFalse(steps.last?.detail?.contains("above") == true, steps.last?.detail ?? "")
        }
    }

    func testEveryKeyTutorialLinkReportsItsOwnButtons() {
        func buttons(_ steps: [TutorialStep]) -> [AnalyticsButton?] { steps.map { $0.action?.analyticsButton } }
        func copies(_ steps: [TutorialStep]) -> [AnalyticsButton] {
            steps.compactMap { step -> AnalyticsButton? in
                guard case .link(let link) = step.action else { return nil }
                return link.copyButton
            }
        }

        XCTAssertEqual(buttons(FirebaseKeyTutorial.steps), [.tutorialFirebaseServiceAccounts, nil, .tutorialImportFile])
        XCTAssertEqual(copies(FirebaseKeyTutorial.steps), [.copyTutorialFirebaseServiceAccounts])
        XCTAssertEqual(buttons(GooglePlayKeyTutorial.steps),
                       [nil, .tutorialPlayReportingAPI, .tutorialGCPServiceAccounts, nil, .tutorialPlayUsersPermissions, .tutorialImportFile])
        XCTAssertEqual(copies(GooglePlayKeyTutorial.steps),
                       [.copyTutorialPlayReportingAPI, .copyTutorialGCPServiceAccounts, .copyTutorialPlayUsersPermissions])
        XCTAssertEqual(buttons(AppStoreConnectKeyTutorial.steps(for: .team)),
                       [nil, nil, .tutorialASCAPIKeys, nil, nil, nil, .tutorialImportFile])
        XCTAssertEqual(copies(AppStoreConnectKeyTutorial.steps(for: .team)), [.copyTutorialASCAPIKeys])
        XCTAssertEqual(buttons(AppStoreConnectKeyTutorial.steps(for: .individual)),
                       [nil, .tutorialASCPeople, nil, nil, .tutorialImportFile])
        XCTAssertEqual(copies(AppStoreConnectKeyTutorial.steps(for: .individual)), [.copyTutorialASCPeople])
    }

    func testEveryKeyTutorialLinkIsASafariHTTPSLinkWithItsOwnCopyButton() {
        let all = FirebaseKeyTutorial.steps + GooglePlayKeyTutorial.steps
            + AppStoreConnectKeyTutorial.steps(for: .team) + AppStoreConnectKeyTutorial.steps(for: .individual)
        let links = all.compactMap { step -> TutorialLink? in
            guard case .link(let link) = step.action else { return nil }
            return link
        } + [FirebaseKeyTutorial.captionLink]

        XCTAssertEqual(links.count, 7)
        XCTAssertEqual(Set(links.map(\.item.button)).count, 7, "Each link reports its own button")
        XCTAssertEqual(Set(links.compactMap(\.copyButton)).count, 7, "Each Copy Link reports its own button")
        for link in links {
            XCTAssertEqual(link.item.systemImage, "safari", link.item.title)
            XCTAssertEqual(link.url.scheme, "https", link.item.title)
            XCTAssertNotEqual(link.item.button, link.copyButton, link.item.title)
        }
    }

    func testTheTutorialImportIsNotTheFieldsImport() {
        XCTAssertEqual(TutorialStepAction.importFile(title: "x").analyticsButton, .tutorialImportFile)
        XCTAssertNotEqual(AnalyticsButton.tutorialImportFile, .importFile)
    }

    func testTheAnalyticsButtonsAreStable() {
        let expected: [AnalyticsButton: String] = [
            .tutorialFirebaseServiceAccounts: "tutorial_firebase_service_accounts",
            .copyTutorialFirebaseServiceAccounts: "copy_tutorial_firebase_service_accounts",
            .tutorialAnalyticsDataAPI: "tutorial_analytics_data_api",
            .copyTutorialAnalyticsDataAPI: "copy_tutorial_analytics_data_api",
            .tutorialPlayReportingAPI: "tutorial_play_reporting_api",
            .copyTutorialPlayReportingAPI: "copy_tutorial_play_reporting_api",
            .tutorialGCPServiceAccounts: "tutorial_gcp_service_accounts",
            .copyTutorialGCPServiceAccounts: "copy_tutorial_gcp_service_accounts",
            .tutorialPlayUsersPermissions: "tutorial_play_users_permissions",
            .copyTutorialPlayUsersPermissions: "copy_tutorial_play_users_permissions",
            .tutorialASCAPIKeys: "tutorial_asc_api_keys",
            .copyTutorialASCAPIKeys: "copy_tutorial_asc_api_keys",
            .tutorialASCPeople: "tutorial_asc_people",
            .copyTutorialASCPeople: "copy_tutorial_asc_people",
            .tutorialImportFile: "tutorial_import_file"
        ]
        for (button, raw) in expected { XCTAssertEqual(button.rawValue, raw) }
    }

    // MARK: - Share text

    func testTheShareTextIncludesLinkAddressesUnderTheirStep() {
        let block = TutorialBlock(icon: "questionmark.circle", title: "Guide", steps: GooglePlayKeyTutorial.steps)

        let text = TutorialGuideView.makeShareText(for: block)
        let lines = text.components(separatedBy: "\n")

        for url in urls(of: GooglePlayKeyTutorial.steps).compactMap({ $0 }) {
            XCTAssertTrue(text.contains(url), text)
        }
        let reportingLine = lines.firstIndex { $0.hasPrefix("2. Enable the Reporting API") }
        XCTAssertNotNil(reportingLine)
        if let reportingLine {
            XCTAssertEqual(lines[reportingLine + 1].trimmingCharacters(in: .whitespaces),
                           "https://console.cloud.google.com/apis/library/playdeveloperreporting.googleapis.com")
        }
    }

    func testTheShareTextIsUnchangedForStepsWithoutLinks() {
        let block = TutorialBlock(icon: "x", title: "Title", steps: [
            TutorialStep(text: "One", detail: "Detail"),
            TutorialStep(text: "Two", action: .importFile(title: "Import"))
        ])

        XCTAssertEqual(TutorialGuideView.makeShareText(for: block), "Title\n\n1. One — Detail\n2. Two")
    }
}
