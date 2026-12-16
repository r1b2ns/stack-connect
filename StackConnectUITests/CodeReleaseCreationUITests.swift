import XCTest

/// Tag and release creation on fake data with `codeBrowsing` ON: New Tag on
/// GitHub, GitLab and Azure DevOps (lightweight and annotated, listed after),
/// New Release on GitHub (a draft from "Create Release with This Tag", a
/// published release with a new tag that opens) and GitLab (a scheduled
/// release with a milestone), and Azure DevOps' "no releases" state leading
/// to an annotated tag. The fake repositories' newest version is v2.6.0, so
/// the chips suggest v2.6.1 / v2.7.0 / v3.0.0.
final class CodeReleaseCreationUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    // MARK: - New Tag

    func testGitHubCreatesLightweightAndAnnotatedTags() {
        app = CodeNavigationUITest.launch(codeBrowsing: true)
        app.openCodeRepository(CodeNavigationUITest.githubRepository)
        app.openTags()

        openNewTag()
        XCTAssertTrue(nameField.value as? String == "v2.6.1", "The patch suggestion")
        XCTAssertTrue(app.element("codeNewTag.cannotEdit").exists, "Tags can't be edited")
        attachScreenshot("github-new-tag-form")
        app.buttons["Lightweight"].firstMatch.tap()
        XCTAssertFalse(app.element("codeNewTag.message").exists, "No message for a lightweight tag")
        createTag(expecting: "Tag v2.6.1 Created", message: "Lightweight")
        attachScreenshot("github-new-tag-created")
        app.buttons["codeNewTag.done"].firstMatch.tap()
        XCTAssertTrue(app.tagRow("v2.6.1").waitForExistence(timeout: 10), "The new tag is listed")

        // Annotated, a minor version, from a recent commit.
        openNewTag()
        app.buttons["codeTagName.bump.minor"].firstMatch.tap()
        XCTAssertTrue(nameField.value as? String == "v2.7.0", "The minor suggestion")
        app.buttons["Commit"].firstMatch.tap()
        let commit = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "codeNewTag.commit.")).element(boundBy: 1)
        XCTAssertTrue(app.scrollTo(commit), "A recent commit")
        commit.tap()
        attachScreenshot("github-new-tag-commit")
        createTag(expecting: "Tag v2.7.0 Created", message: "Annotated")
        app.buttons["codeNewTag.done"].firstMatch.tap()
        XCTAssertTrue(app.tagRow("v2.7.0").waitForExistence(timeout: 10), "The annotated tag is listed")
    }

    func testGitHubNewTagRefusesATakenOrInvalidName() {
        app = CodeNavigationUITest.launch(codeBrowsing: true)
        app.openCodeRepository(CodeNavigationUITest.githubRepository)
        app.openTags()
        openNewTag()

        replaceName(with: "v2.6.0")
        XCTAssertTrue(waitForLabel(of: app.element("codeTagName.issue"), containing: "already exists", timeout: 5))
        XCTAssertFalse(app.buttons["codeNewTag.create"].firstMatch.isEnabled)
        replaceName(with: "bad name")
        XCTAssertTrue(waitForLabel(of: app.element("codeTagName.issue"), containing: "Invalid name", timeout: 5))
        attachScreenshot("github-new-tag-invalid")
        XCTAssertFalse(app.buttons["codeNewTag.create"].firstMatch.isEnabled)

        // A ruleset refuses `release/*` in the fake repositories.
        replaceName(with: "release/2.7")
        app.buttons["codeNewTag.create"].firstMatch.tap()
        XCTAssertTrue(app.element("codeTag.blocked").waitForExistence(timeout: 10), "The ruleset warning")
        XCTAssertTrue(app.staticTexts["Blocked by a Ruleset"].exists)
        attachScreenshot("github-new-tag-blocked")
    }

    func testGitLabCreatesLightweightAndAnnotatedTags() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, gitlab: true)
        app.openCodeRepository(CodeNavigationUITest.gitlabRepository)
        app.openTags()

        openNewTag()
        app.buttons["Lightweight"].firstMatch.tap()
        createTag(expecting: "Tag v2.6.1 Created", message: "Lightweight")
        attachScreenshot("gitlab-new-tag-created")
        XCTAssertTrue(app.buttons["codeNewTag.createdButton"].exists, "Create Release with This Tag on GitLab")
        app.buttons["codeNewTag.done"].firstMatch.tap()
        XCTAssertTrue(app.tagRow("v2.6.1").waitForExistence(timeout: 10))

        openNewTag()
        app.buttons["codeTagName.bump.major"].firstMatch.tap()
        attachScreenshot("gitlab-new-tag-form")
        createTag(expecting: "Tag v3.0.0 Created", message: "Annotated")
        app.buttons["codeNewTag.done"].firstMatch.tap()
        XCTAssertTrue(app.tagRow("v3.0.0").waitForExistence(timeout: 10))
    }

    func testAzureCreatesLightweightAndAnnotatedTags() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, azureDevOps: true)
        app.openCodeRepository(CodePullRequestUITest.azureRepository)
        app.openTags()

        openAzureMenu("codeTags.newTag")
        waitForNewTag()
        app.buttons["Lightweight"].firstMatch.tap()
        attachScreenshot("azure-new-tag-form")
        createTag(expecting: "Tag v2.6.1 Created", message: "Lightweight")
        attachScreenshot("azure-new-tag-created")
        XCTAssertFalse(app.buttons["Create Release with This Tag"].exists, "No releases on Azure DevOps")
        app.buttons["codeNewTag.done"].firstMatch.tap()
        XCTAssertTrue(app.tagRow("v2.6.1").waitForExistence(timeout: 10))

        openAzureMenu("codeTags.newTag")
        waitForNewTag()
        app.buttons["codeTagName.bump.minor"].firstMatch.tap()
        createTag(expecting: "Tag v2.7.0 Created", message: "Annotated")
        app.buttons["codeNewTag.done"].firstMatch.tap()
        XCTAssertTrue(app.tagRow("v2.7.0").waitForExistence(timeout: 10))
    }

    // MARK: - New Release

    func testGitHubDraftReleaseFromANewTag() {
        app = CodeNavigationUITest.launch(codeBrowsing: true)
        app.openCodeRepository(CodeNavigationUITest.githubRepository)
        app.openTags()

        openNewTag()
        createTag(expecting: "Tag v2.6.1 Created", message: "Annotated")
        app.buttons["codeNewTag.createdButton"].firstMatch.tap()

        // The wizard opens on the new tag, as an existing tag.
        let existing = app.buttons["codeNewRelease.existing.v2.6.1"].firstMatch
        XCTAssertTrue(existing.waitForExistence(timeout: 15), "The new tag, without a release")
        XCTAssertTrue(existing.isSelected, "Picked")
        attachScreenshot("github-release-step1-existing")
        tapContinue()

        XCTAssertTrue(waitForLabel(of: app.element("codeNewRelease.stepLabel"), containing: "Step 2 of 4", timeout: 5))
        app.buttons["codeNewRelease.generate"].firstMatch.tap()
        XCTAssertTrue(waitForLabel(of: app.buttons["codeNewRelease.generate"].firstMatch, containing: "Generate Again", timeout: 10), "Notes generated")
        attachScreenshot("github-release-step2-notes")
        app.buttons["Preview"].firstMatch.tap()
        XCTAssertTrue(app.element("codeNewRelease.notesPreview").waitForExistence(timeout: 5))
        attachScreenshot("github-release-step2-preview")
        tapContinue()

        let draft = app.switches["codeNewRelease.draft"].firstMatch
        XCTAssertTrue(draft.waitForExistence(timeout: 5), "The options")
        draft.switches.firstMatch.tap()
        let latest = app.switches["codeNewRelease.latest"].firstMatch
        XCTAssertFalse(latest.isEnabled, "A draft is never the latest")
        attachScreenshot("github-release-step3-options")
        tapContinue()

        let publish = app.buttons["codeNewRelease.publish"].firstMatch
        XCTAssertTrue(app.scrollTo(publish), "Save Draft")
        XCTAssertTrue(publish.label.contains("Save Draft"), publish.label)
        XCTAssertTrue(app.element("codeNewRelease.reviewHeader").label.contains("Draft"), "The draft badge")
        attachScreenshot("github-release-step4-review")
        publish.tap()
        XCTAssertTrue(app.staticTexts["Draft v2.6.1 Saved"].waitForExistence(timeout: 10), "Saved")
        attachScreenshot("github-release-draft-saved")
    }

    func testGitHubPublishesAReleaseWithANewTagAndOpensIt() {
        app = CodeNavigationUITest.launch(codeBrowsing: true)
        app.openCodeRepository(CodeNavigationUITest.githubRepository)
        openReleases()

        app.buttons["codeReleases.new"].firstMatch.tap()
        XCTAssertTrue(waitForLabel(of: app.element("codeNewRelease.stepLabel"), containing: "Step 1 of 4", timeout: 10))
        XCTAssertTrue(nameField.waitForExistence(timeout: 10))
        XCTAssertEqual(nameField.value as? String, "v2.6.1")
        attachScreenshot("github-release-step1-new")
        tapContinue()

        app.buttons["codeNewRelease.generate"].firstMatch.tap()
        XCTAssertTrue(waitForLabel(of: app.buttons["codeNewRelease.generate"].firstMatch, containing: "Generate Again", timeout: 10))
        tapContinue()
        tapContinue()

        let publish = app.buttons["codeNewRelease.publish"].firstMatch
        XCTAssertTrue(app.scrollTo(publish))
        XCTAssertTrue(publish.label.contains("Publish Release"), publish.label)
        XCTAssertTrue(waitForLabel(of: app.element("codeNewRelease.review.tag"), containing: "v2.6.1 (new)", timeout: 5))
        XCTAssertTrue(app.element("codeNewRelease.reviewHeader").label.contains("Latest"), "The latest badge")
        publish.tap()
        XCTAssertTrue(app.staticTexts["Release v2.6.1 Published"].waitForExistence(timeout: 10), "Published")
        attachScreenshot("github-release-published")

        app.buttons["codeNewRelease.publishedButton"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["v2.6.1"].firstMatch.waitForExistence(timeout: 10), "The release's detail")
        app.goBack()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "codeRelease.row", "v2.6.1"))
            .firstMatch.waitForExistence(timeout: 10), "Listed first")
    }

    func testGitLabSchedulesARelease() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, gitlab: true)
        app.openCodeRepository(CodeNavigationUITest.gitlabRepository)
        openReleases()

        app.buttons["codeReleases.new"].firstMatch.tap()
        XCTAssertTrue(nameField.waitForExistence(timeout: 10))
        XCTAssertTrue(app.element("codeNewRelease.tagMessage").exists, "GitLab's tag message")
        attachScreenshot("gitlab-release-step1")
        tapContinue()

        app.buttons["codeNewRelease.generate"].firstMatch.tap()
        XCTAssertTrue(waitForLabel(of: app.buttons["codeNewRelease.generate"].firstMatch, containing: "Generate Again", timeout: 10), "Notes built from commits")
        attachScreenshot("gitlab-release-step2")
        tapContinue()

        app.buttons["Schedule"].firstMatch.tap()
        XCTAssertTrue(app.element("codeNewRelease.date").waitForExistence(timeout: 5), "The date")
        let milestone = app.buttons["codeNewRelease.milestone.2.7"].firstMatch
        XCTAssertTrue(app.scrollTo(milestone), "A milestone")
        milestone.tap()
        XCTAssertTrue(app.element("codeNewRelease.gitlabInfo").exists, "No draft / pre-release on GitLab")
        XCTAssertFalse(app.switches["codeNewRelease.draft"].exists)
        attachScreenshot("gitlab-release-step3")
        tapContinue()

        let publish = app.buttons["codeNewRelease.publish"].firstMatch
        XCTAssertTrue(app.scrollTo(publish))
        XCTAssertTrue(app.element("codeNewRelease.reviewHeader").label.contains("Upcoming"), "The upcoming badge")
        XCTAssertTrue(waitForLabel(of: app.element("codeNewRelease.review.milestones"), containing: "2.7", timeout: 5))
        attachScreenshot("gitlab-release-step4")
        publish.tap()
        XCTAssertTrue(app.staticTexts["Release v2.6.1 Published"].waitForExistence(timeout: 10))
        let message = app.element("codeNewRelease.publishedMessage")
        XCTAssertTrue(message.label.contains("Upcoming"), message.label)
        attachScreenshot("gitlab-release-scheduled")
    }

    func testAzureReleaseEmptyStateLeadsToAnAnnotatedTag() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, azureDevOps: true)
        app.openCodeRepository(CodePullRequestUITest.azureRepository)
        XCTAssertFalse(app.element("codeRepositoryHome.releases").exists, "No Releases row on Azure DevOps")
        app.openTags()

        openAzureMenu("codeTags.newRelease")
        XCTAssertTrue(app.staticTexts["Azure Repos Has No Releases"].waitForExistence(timeout: 10), "The empty state")
        attachScreenshot("azure-release-empty")
        app.buttons["codeNewRelease.azure.createTag"].firstMatch.tap()

        waitForNewTag()
        XCTAssertTrue(app.buttons["Annotated"].firstMatch.isSelected, "Annotated preselected")
        XCTAssertTrue(app.element("codeNewTag.message").exists, "The message")
        attachScreenshot("azure-new-tag-annotated")
    }

    // MARK: - Helpers

    private var nameField: XCUIElement { app.textFields["codeTagName.field"].firstMatch }

    private func openNewTag(file: StaticString = #filePath, line: UInt = #line) {
        let plus = app.buttons["codeTags.new"].firstMatch
        XCTAssertTrue(plus.waitForExistence(timeout: 15), "Tags' +", file: file, line: line)
        plus.tap()
        waitForNewTag(file: file, line: line)
    }

    private func waitForNewTag(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.buttons["codeNewTag.create"].firstMatch.waitForExistence(timeout: 10), "New Tag", file: file, line: line)
        XCTAssertTrue(nameField.waitForExistence(timeout: 10), "The name", file: file, line: line)
        // The name is filled once the tags are read.
        let filled = NSPredicate(format: "value BEGINSWITH %@", "v")
        let expectation = XCTNSPredicateExpectation(predicate: filled, object: nameField)
        XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: 10), .completed, "The suggested name", file: file, line: line)
    }

    /// Azure DevOps' "+" is a menu: New Tag, New Release.
    private func openAzureMenu(_ item: String, file: StaticString = #filePath, line: UInt = #line) {
        let plus = app.buttons["codeTags.new"].firstMatch
        XCTAssertTrue(plus.waitForExistence(timeout: 15), "Tags' +", file: file, line: line)
        plus.tap()
        let entry = app.buttons[item].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5), item, file: file, line: line)
        entry.tap()
    }

    private func createTag(expecting title: String, message: String, file: StaticString = #filePath, line: UInt = #line) {
        let create = app.buttons["codeNewTag.create"].firstMatch
        XCTAssertTrue(create.isEnabled, "Create", file: file, line: line)
        create.tap()
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 10), title, file: file, line: line)
        let text = app.element("codeNewTag.createdMessage")
        XCTAssertTrue(text.label.contains(message), text.label, file: file, line: line)
    }

    private func replaceName(with name: String) {
        nameField.tap()
        nameField.press(forDuration: 1.0)
        let selectAll = app.menuItems["Select All"].firstMatch
        if selectAll.waitForExistence(timeout: 2) {
            selectAll.tap()
        }
        nameField.typeText(XCUIKeyboardKey.delete.rawValue)
        nameField.typeText(name)
    }

    private func openReleases(file: StaticString = #filePath, line: UInt = #line) {
        let row = app.element("codeRepositoryHome.releases")
        XCTAssertTrue(app.scrollTo(row), "The Releases row", file: file, line: line)
        row.tap()
        XCTAssertTrue(app.buttons["codeReleases.new"].firstMatch.waitForExistence(timeout: 15), "Releases' +", file: file, line: line)
    }

    /// The step's Continue / Review (at the end of the form).
    private func tapContinue(file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons["codeNewRelease.continue"].firstMatch
        XCTAssertTrue(app.scrollTo(button), "Continue", file: file, line: line)
        XCTAssertTrue(button.isEnabled, "Continue enabled", file: file, line: line)
        button.tap()
    }

    private func attachScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
