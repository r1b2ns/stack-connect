import XCTest
@testable import StackConnect

/// Pins the code host token pages (pre-filled, read-only) and the "How to
/// create the token" steps per host.
@MainActor
final class CodeHostTokenStepsTests: XCTestCase {

    private func query(_ url: URL?) -> [String: String] {
        let items = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
        return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    }

    // MARK: - Token pages

    func testGitHubPrefillsAReadOnlyFineGrainedToken() {
        let url = CodeHostKind.github.tokenPageURL()

        XCTAssertEqual(url?.host(), "github.com")
        XCTAssertEqual(url?.path(), "/settings/personal-access-tokens/new")
        XCTAssertEqual(query(url), [
            "name": "StackConnect",
            "description": "Access for the StackConnect app",
            "metadata": "read",
            "contents": "read",
            "pull_requests": "read",
            "actions": "read",
            "issues": "read"
        ])
        XCTAssertFalse(url?.absoluteString.contains("expires_in") == true, "GitHub's default expiry is kept")
        XCTAssertFalse(url?.absoluteString.contains("write") == true, "Read-only")
    }

    /// The Issues tab and pull request conversations read `/issues`: the
    /// pre-filled token asks Issues read.
    func testGitHubPrefillAsksIssuesRead() {
        let url = CodeHostKind.github.tokenPageURL()

        XCTAssertEqual(query(url)["issues"], "read")
        XCTAssertTrue(url?.absoluteString.contains("issues=read") == true)
    }

    func testGitLabPrefillsTheReadAPIScopeOnGitLabDotCom() {
        let url = CodeHostKind.gitlab.tokenPageURL()

        XCTAssertEqual(url?.absoluteString.components(separatedBy: "?").first,
                       "https://gitlab.com/-/user_settings/personal_access_tokens")
        XCTAssertEqual(query(url), [
            "name": "StackConnect",
            "description": "Access for the StackConnect app",
            "scopes": "read_api"
        ])
    }

    func testGitLabKeepsASelfManagedInstance() {
        let url = CodeHostKind.gitlab.tokenPageURL(instanceURL: URL(string: "https://code.example.org/gitlab"))

        XCTAssertEqual(url?.absoluteString,
                       "https://code.example.org/gitlab/-/user_settings/personal_access_tokens?name=StackConnect&description=Access%20for%20the%20StackConnect%20app&scopes=read_api")
    }

    func testAzureDevOpsIsUnchanged() {
        XCTAssertEqual(CodeHostKind.azureDevOps.tokenPageURL(organization: "northwind")?.absoluteString,
                       "https://dev.azure.com/northwind/_usersSettings/tokens")
        XCTAssertEqual(CodeHostKind.azureDevOps.tokenPageURL()?.absoluteString, "https://dev.azure.com")
    }

    // MARK: - Steps

    func testGitHubSteps() {
        let url = CodeHostKind.github.tokenPageURL()
        let steps = AccountWizardCodeHostHelp.tokenSteps(for: .github, tokenPageURL: url)

        XCTAssertEqual(steps.map(\.text), ["Create the token", "Choose the repositories", "Generate and copy", "Paste it above"])
        XCTAssertEqual(steps[0].detail, "Tap the button below. The name and read-only permissions are already filled in.")
        XCTAssertEqual(steps[1].detail, "Under Repository access, pick the repositories you want to see in StackConnect.")
        XCTAssertEqual(steps[2].detail, "Tap Generate token and copy it. GitHub shows it only once.")
        XCTAssertEqual(steps[3].detail, "Come back here and paste the token in the field above.")
        XCTAssertEqual(steps.map { $0.action?.analyticsButton }, [.tokenPage, nil, nil, .tutorialPasteToken])
        XCTAssertEqual(steps[0].action?.url, url)
    }

    func testGitLabSteps() {
        let steps = AccountWizardCodeHostHelp.tokenSteps(for: .gitlab, tokenPageURL: CodeHostKind.gitlab.tokenPageURL())

        XCTAssertEqual(steps.map(\.text), ["Create the token", "Create and copy", "Paste it above"])
        XCTAssertTrue(steps[0].detail?.contains("read_api") == true, steps[0].detail ?? "")
        XCTAssertEqual(steps[1].detail, "Tap Create token and copy it. GitLab shows it only once.")
        XCTAssertEqual(steps.map { $0.action?.analyticsButton }, [.tokenPage, nil, .tutorialPasteToken])
    }

    func testAzureDevOpsSteps() {
        let steps = AccountWizardCodeHostHelp.tokenSteps(for: .azureDevOps, tokenPageURL: CodeHostKind.azureDevOps.tokenPageURL(organization: "northwind"))

        XCTAssertEqual(steps.map(\.text), ["Create the token", "Create and copy", "Paste it above"])
        XCTAssertTrue(steps[0].detail?.contains("Code, Build, Work Items, and Project and Team") == true, steps[0].detail ?? "")
        XCTAssertTrue(steps[0].detail?.contains("organization") == true, steps[0].detail ?? "")
        XCTAssertEqual(steps[0].action?.url?.absoluteString, "https://dev.azure.com/northwind/_usersSettings/tokens")
    }

    func testTheCreateLinkKeepsTheTokenPageTitleAndAnalytics() {
        for host in CodeHostKind.allCases {
            let steps = AccountWizardCodeHostHelp.tokenSteps(for: host, tokenPageURL: host.tokenPageURL())
            guard case .link(let link) = steps.first?.action else { return XCTFail("\(host): expected a link") }

            XCTAssertEqual(link.item.title, AccountWizardCodeHostHelp.tokenPageTitle(for: host))
            XCTAssertEqual(link.item.button, .tokenPage)
            XCTAssertEqual(link.copyButton, .copyTokenPage)
        }
    }

    func testThePasteStepHasItsOwnButton() {
        let paste = AccountWizardCodeHostHelp.tokenSteps(for: .github, tokenPageURL: nil).last?.action

        XCTAssertEqual(paste, .paste(title: "Paste the token", button: .tutorialPasteToken))
        XCTAssertEqual(AnalyticsButton.tutorialPasteToken.rawValue, "tutorial_paste_token")
        XCTAssertNotEqual(AnalyticsButton.tutorialPasteToken, .paste)
    }

    func testNoTokenPageMeansNoLink() {
        let steps = AccountWizardCodeHostHelp.tokenSteps(for: .github, tokenPageURL: nil)

        XCTAssertNil(steps[0].action)
    }
}
