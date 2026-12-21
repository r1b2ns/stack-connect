import XCTest
import StackProtocols
@testable import StackConnect

/// Backup import · preview and selection (plan §6.1, D4).
@MainActor
final class BackupImportPreviewViewModelTests: XCTestCase {

    private var analytics: MockAnalyticsTracker!
    private let date = Date(timeIntervalSince1970: 1_797_000_000)

    override func setUp() async throws {
        try await super.setUp()
        analytics = MockAnalyticsTracker()
    }

    override func tearDown() async throws {
        analytics = nil
        try await super.tearDown()
    }

    private func entry(_ id: String, _ name: String, provider: ProviderType = .apple, needsSignIn: Bool = false) -> BackupAccountDTO {
        BackupAccountDTO(
            account: BackupAccountModelDTO(AccountModel(id: id, name: name, providerType: provider, createdAt: date, role: .developer)),
            credentials: needsSignIn ? nil : ["issuerID": "i", "privateKeyID": "K", "privateKey": "PEM-\(id)"],
            needsSignIn: needsSignIn
        )
    }

    private func makeSUT(withData: Bool = true) -> BackupImportPreviewViewModel {
        let northwind = entry("file-1", "Northwind")
        let contoso = entry("file-2", "Contoso")
        let personal = entry("file-3", "Personal", needsSignIn: true)
        let broken = entry("file-4", "Fabrikam")
        let sections = BackupSections(
            accounts: [northwind, contoso, personal, broken],
            projects: withData ? BackupProjectsDTO(groups: [], projects: [], icons: [:]) : nil,
            home: withData ? BackupHomeDTO(nowLayout: nil, widgetConfigurations: [], collapsedAccountGroupIds: []) : nil,
            authenticator: withData ? [] : nil
        )
        let preview = BackupPreview(
            payload: BackupPayload(createdAt: date, appVersion: "3.1.0", passwordProtected: true, sections: sections),
            accounts: [
                BackupPreviewAccount(entry: northwind, existingAccount: AccountModel(id: "local-1", name: "Northwind", providerType: .apple), isUnusable: false),
                BackupPreviewAccount(entry: contoso, existingAccount: nil, isUnusable: false),
                BackupPreviewAccount(entry: personal, existingAccount: nil, isUnusable: false),
                BackupPreviewAccount(entry: broken, existingAccount: nil, isUnusable: true)
            ],
            hiddenAccountCount: 1
        )
        return BackupImportPreviewViewModel(preview: preview, analytics: analytics)
    }

    func testTheProfileIsShownWhenTheFileHasOne() {
        XCTAssertNil(makeSUT().uiState.profile)

        let payload = BackupPayload(createdAt: date, appVersion: "3.1.0", passwordProtected: false, sections: BackupSections(), profile: "manager")
        let sut = BackupImportPreviewViewModel(preview: BackupPreview(payload: payload, accounts: [], hiddenAccountCount: 0), analytics: analytics)
        XCTAssertEqual(sut.uiState.profile, .manager)
    }

    func testTheHeaderComesFromTheFile() {
        let sut = makeSUT()
        XCTAssertEqual(sut.uiState.createdAt, date)
        XCTAssertEqual(sut.uiState.appVersion, "3.1.0")
        XCTAssertTrue(sut.uiState.isPasswordProtected)
        XCTAssertEqual(sut.uiState.hiddenAccountCount, 1)
    }

    func testUsableAccountsAndEveryDataSectionStartSelected() {
        let sut = makeSUT()

        XCTAssertEqual(sut.uiState.accounts.map(\.isSelected), [true, true, true, false])
        XCTAssertEqual(sut.uiState.dataRows.map(\.item), [.projects, .home, .authenticator])
        XCTAssertTrue(sut.uiState.dataRows.allSatisfy(\.isSelected))
        XCTAssertEqual(sut.uiState.itemCount, 6)
        XCTAssertEqual(sut.uiState.accounts.first?.choice, .replace, "Replace by default (D4)")
    }

    func testAnUnusableAccountCantBeSelected() {
        let sut = makeSUT()
        sut.toggleAccount(id: "file-4")
        sut.selectAllAccounts()
        XCTAssertFalse(sut.uiState.accounts[3].isSelected)
        XCTAssertTrue(sut.uiState.allAccountsSelected)
    }

    func testSelectAllAndDeselectAll() {
        let sut = makeSUT()
        sut.deselectAllAccounts()
        XCTAssertEqual(sut.uiState.selectedAccountCount, 0)
        XCTAssertFalse(sut.uiState.allAccountsSelected)
        sut.selectAllAccounts()
        XCTAssertEqual(sut.uiState.selectedAccountCount, 3)
    }

    func testNothingSelectedDisablesImport() {
        let sut = makeSUT(withData: false)
        sut.deselectAllAccounts()

        XCTAssertFalse(sut.uiState.canImport)
        XCTAssertNil(sut.confirm())
    }

    func testTheChoiceAppliesOnlyToAnAccountAlreadyHere() {
        let sut = makeSUT()
        sut.setChoice(.keepBoth, forAccount: "file-1")
        sut.setChoice(.skip, forAccount: "file-2")

        XCTAssertEqual(sut.uiState.accounts[0].choice, .keepBoth)
        XCTAssertEqual(sut.uiState.accounts[1].choice, .replace, "not already here")
        let tap = analytics.trackedEvents.first { $0.parameters[AnalyticsParameterKey.buttonName] == .string(AnalyticsButton.backupConflictChoice.rawValue) }
        XCTAssertEqual(tap?.parameters[AnalyticsParameterKey.conflictChoice], .string("keep_both"))
    }

    func testConfirmReturnsTheSelection() throws {
        let sut = makeSUT()
        sut.setChoice(.skip, forAccount: "file-1")
        sut.toggleAccount(id: "file-2")
        sut.toggleDataItem(.authenticator)

        let selection = try XCTUnwrap(sut.confirm())

        XCTAssertEqual(selection.accountIds, ["file-1", "file-3"])
        XCTAssertEqual(selection.conflictChoices, ["file-1": .skip])
        XCTAssertEqual(selection.dataItems, [.projects, .home])
        XCTAssertEqual(selection.sections, [.accounts, .projects, .home])
    }

    func testTheSubtitleNamesTheStoreAndRole() {
        XCTAssertEqual(makeSUT().uiState.accounts[0].subtitle, "App Store Connect · Developer")
    }

    func testTheProjectsSummaryMentionsIcons() {
        var counts = BackupPreviewCounts(sections: BackupSections())
        counts.projects = 3
        counts.projectPhotos = 2
        XCTAssertTrue(BackupImportPreviewViewModel.summary(of: .projects, counts: counts).contains("2"))
        counts.projectPhotos = 0
        XCTAssertTrue(BackupImportPreviewViewModel.summary(of: .projects, counts: counts).contains("Icons"))
    }
}
