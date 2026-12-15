import XCTest

/// The repository home extras (plan `code-repositories-and-feed.md`,
/// phase 2) on fake data with `codeBrowsing` ON: GitHub's header stats,
/// Releases (list → detail → the tag's commits), Contributors and the README
/// preview → full README; Azure DevOps has no Releases / Contributors rows
/// but keeps the README.
final class CodeRepositoryExtrasUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    func testGitHubHomeShowsStatsReleasesContributorsAndReadme() {
        app = CodeNavigationUITest.launch(codeBrowsing: true)
        app.openCodeRepository(CodeNavigationUITest.githubRepository)

        XCTAssertTrue(app.element("codeRepositoryHome.stars").waitForExistence(timeout: 15), "Stars in the header")
        XCTAssertTrue(app.element("codeRepositoryHome.forks").exists)
        XCTAssertTrue(app.element("codeRepositoryHome.license").exists)
        XCTAssertTrue(app.element("codeRepositoryHome.website").exists)
        attachScreenshot("home-top")

        // Releases › the latest release › its tag's commits.
        let releases = app.element("codeRepositoryHome.releases")
        XCTAssertTrue(app.scrollTo(releases), "The Releases row")
        attachScreenshot("home-menu")
        releases.tap()
        let release = app.buttons["codeRelease.row"].firstMatch
        XCTAssertTrue(release.waitForExistence(timeout: 15), "A release row")
        attachScreenshot("releases")
        app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "codeRelease.row",
                                         CodeNavigationUITest.releaseTag)).firstMatch.tap()
        XCTAssertTrue(app.element("codeReleaseDetail.notes").waitForExistence(timeout: 15), "The release notes")
        XCTAssertTrue(app.element("codeReleaseDetail.header").exists)
        XCTAssertTrue(app.scrollTo(app.element("codeReleaseDetail.asset")), "A release file")
        attachScreenshot("release-detail")
        let tag = app.element("codeReleaseDetail.tag")
        XCTAssertTrue(app.scrollTo(tag), "The tag row")
        tag.tap()
        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 15))
        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()

        // Contributors.
        let contributors = app.element("codeRepositoryHome.contributors")
        XCTAssertTrue(app.scrollTo(contributors), "The Contributors row")
        contributors.tap()
        XCTAssertTrue(app.element("codeContributor.row").waitForExistence(timeout: 15), "A contributor row")
        attachScreenshot("contributors")
        app.navigationBars.buttons.firstMatch.tap()

        // README preview › the whole README.
        let readFull = app.element("codeRepositoryHome.readFullReadme")
        XCTAssertTrue(app.scrollTo(readFull), "Read Full README")
        XCTAssertTrue(app.element("codeRepositoryHome.readme").exists)
        attachScreenshot("home-readme")
        readFull.tap()
        XCTAssertTrue(app.element("codeReadme.content").waitForExistence(timeout: 15), "The README screen")
        attachScreenshot("readme")
    }

    func testAzureDevOpsHasNoReleasesOrContributorsButKeepsTheReadme() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, azureDevOps: true)
        app.openCodeRepository(CodePullRequestUITest.azureRepository)

        let readFull = app.element("codeRepositoryHome.readFullReadme")
        XCTAssertTrue(app.scrollTo(readFull), "The README preview")
        attachScreenshot("azure-home")
        XCTAssertFalse(app.element("codeRepositoryHome.releases").exists, "No Releases on Azure DevOps")
        XCTAssertFalse(app.element("codeRepositoryHome.contributors").exists, "No Contributors on Azure DevOps")
        XCTAssertFalse(app.element("codeRepositoryHome.stars").exists, "No stars on Azure DevOps")
        XCTAssertTrue(app.element("codeRepositoryHome.tags").exists, "The other rows stay")
    }

    private func attachScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
