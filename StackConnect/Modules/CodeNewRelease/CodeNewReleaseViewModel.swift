import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol CodeNewReleaseViewModelProtocol: ObservableObject {
    var uiState: CodeNewReleaseUiState { get }
    /// The tags, branches and (GitLab) milestones; first call only.
    func load() async
    func next()
    func back()
    // Step 1
    func setTagMode(_ mode: CodeReleaseTagMode)
    func setTagName(_ name: String)
    func pick(_ suggestion: CodeVersionSuggestion)
    func selectBranch(_ name: String)
    func setTagMessage(_ message: String)
    func selectExistingTag(_ name: String)
    // Step 2
    func setTitle(_ title: String)
    func setNotes(_ notes: String)
    func setPreview(_ isPreview: Bool)
    func setPreviousTag(_ name: String?)
    func generateNotes() async
    // Step 3
    func setDraft(_ isDraft: Bool)
    func setPrerelease(_ isPrerelease: Bool)
    func setMakeLatest(_ makeLatest: Bool)
    func setScheduled(_ isScheduled: Bool)
    func setReleaseDate(_ date: Date)
    func toggleMilestone(_ name: String)
    /// `false` when `url` isn't an https address.
    func addLink(name: String, url: String, type: CodeReleaseLink.LinkType) -> Bool
    func removeLink(_ id: UUID)
    // Step 4
    func publish() async
    /// "Update Token" on the read-only banner.
    func updateToken()
    func tokenUpdateDidFinish()
    func dismissError()
}

// MARK: - UiState

enum CodeNewReleaseStep: Int, CaseIterable, Hashable {
    case tag = 1
    case notes
    case options
    case review
}

/// A new tag created with the release, or a tag without a release yet.
enum CodeReleaseTagMode: String, CaseIterable, Hashable {
    case new
    case existing
}

struct CodeNewReleaseUiState {
    let repository: CodeRepository
    let account: AccountModel

    var step: CodeNewReleaseStep = .tag

    // Step 1
    var tagMode: CodeReleaseTagMode = .new
    var form = CodeTagNameForm()
    var branches: [CodeBranch] = []
    var branch: String
    /// GitLab: the new tag's message (annotated when set).
    var tagMessage = ""
    /// Every tag, newest first.
    var tags: [CodeTag] = []
    var selectedExistingTag: String?

    // Step 2
    var title = ""
    /// The title follows the tag until it's typed.
    var titleIsAuto = true
    var notes = ""
    var isPreview = false
    var notesGenerated = false
    var isGeneratingNotes = false
    /// The tag the notes compare with; `nil` for all history.
    var previousTag: String?

    // Step 3, GitHub
    var isDraft = false
    var isPrerelease = false
    var makeLatest = true
    // Step 3, GitLab
    var isScheduled = false
    var releaseDate: Date
    var milestoneOptions: [String] = []
    var selectedMilestones: [String] = []
    var links: [CodeReleaseLink] = []

    var hasLoaded = false
    var loadError: String?

    var isPublishing = false
    var published: CodeRelease?
    /// What the done state says: the draft built when published.
    var publishedDraft: CodeReleaseDraft?
    var isBlocked = false
    /// The token only reads: the banner, and Publish stays off.
    var isReadOnly = false
    var tokenFlow = CodeReadOnlyTokenFlow()
    var errorTitle = CodeReleaseCreationCopy.publishFailed
    var errorMessage: String?

    init(repository: CodeRepository, account: AccountModel, now: Date) {
        self.repository = repository
        self.account = account
        self.branch = repository.defaultBranch ?? "main"
        self.releaseDate = Self.defaultReleaseDate(after: now)
    }

    /// Tomorrow, 10:00.
    static func defaultReleaseDate(after now: Date, calendar: Calendar = .current) -> Date {
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now
        return calendar.date(bySettingHour: 10, minute: 0, second: 0, of: tomorrow) ?? tomorrow
    }

    var host: CodeHostKind { repository.host }
    /// Azure DevOps: the "no releases" empty state instead of the wizard.
    var isUnsupportedHost: Bool { !host.supportsReleaseCreation }

    /// Tags without a release (a host that can't tell lists them all).
    var existingTags: [CodeTag] { tags.filter { $0.hasRelease != true } }

    /// The release's tag: the new name or the existing one picked.
    var tagName: String {
        switch tagMode {
        case .new:      return form.name
        case .existing: return selectedExistingTag ?? ""
        }
    }

    var branchSHA: String? { branches.first { $0.name == branch }?.commitSHA }

    var canContinueFromTag: Bool {
        guard hasLoaded else { return false }
        switch tagMode {
        case .new:      return form.issue == nil
        case .existing: return selectedExistingTag.map { name in existingTags.contains { $0.name == name } } ?? false
        }
    }

    /// The tags the notes can compare with: every tag but the release's.
    var comparableTags: [String] { tags.map(\.name).filter { $0 != tagName } }

    /// A draft or a prerelease is never the latest (GitHub).
    var isLatestLocked: Bool { isDraft || isPrerelease }
    var effectiveMakeLatest: Bool { makeLatest && !isLatestLocked }

    /// GitLab: the release date is in the future ("Upcoming").
    var isUpcoming: Bool { host == .gitlab && isScheduled }

    var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    var notesLineCount: Int {
        notes.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
    }

    var canPublish: Bool {
        step == .review && !isReadOnly && !isPublishing && published == nil && !tagName.isEmpty
    }

    /// The analytics `mode` of the release.
    var mode: String {
        switch host {
        case .github:
            if isDraft { return "draft" }
            if isPrerelease { return "prerelease" }
            return "published"
        case .gitlab, .azureDevOps:
            return isScheduled ? "scheduled" : "published"
        }
    }

    var draft: CodeReleaseDraft {
        var draft = CodeReleaseDraft(tagName: tagName, newTagTarget: tagMode == .new ? branch : nil,
                                     tagMessage: nil, name: trimmedTitle.isEmpty ? tagName : trimmedTitle,
                                     notes: notes.trimmingCharacters(in: .whitespacesAndNewlines))
        switch host {
        case .github:
            draft.isDraft = isDraft
            draft.isPrerelease = isPrerelease
            draft.makeLatest = effectiveMakeLatest
        case .gitlab:
            let message = tagMessage.trimmingCharacters(in: .whitespacesAndNewlines)
            draft.tagMessage = tagMode == .new && !message.isEmpty ? message : nil
            draft.milestones = selectedMilestones
            draft.releasedAt = isScheduled ? releaseDate : nil
            draft.links = links
        case .azureDevOps:
            break
        }
        return draft
    }

    /// The tag the notes compare with by default: the highest version below
    /// the release's tag, else the newest other tag.
    static func suggestedPreviousTag(for tagName: String, among tags: [String]) -> String? {
        let others = tags.filter { $0 != tagName }
        if let version = CodeSemanticVersion(tagName) {
            let lower = others.compactMap { name in CodeSemanticVersion(name).map { (name, $0) } }
                .filter { $0.1 < version && $0.1.isStable }
                .max { $0.1 < $1.1 }
            if let lower { return lower.0 }
        }
        return others.first
    }
}

// MARK: - Implementation

/// New Release (Code › Releases "+", GitHub and GitLab), a four-step
/// wizard: Tag (new, with version chips and a branch, or one without a
/// release), Notes (title, Markdown with Write / Preview, generated by
/// GitHub or built from GitLab's commits), Options (GitHub draft,
/// pre-release, latest; GitLab release date, milestones, file links) and
/// Review, then "Release v2.6.1 Published". Azure DevOps has no releases:
/// the empty state offers an annotated tag. A token that only reads shows
/// the banner and Publish stays off.
@MainActor
final class CodeNewReleaseViewModel: CodeNewReleaseViewModelProtocol {

    @Published private(set) var uiState: CodeNewReleaseUiState

    let runner: CodeReleaseWriteRunner
    private let analytics: AnalyticsTracking
    private var hasStartedLoading = false

    init(
        repository: CodeRepository,
        account: AccountModel,
        prefilledTag: String? = nil,
        now: Date = Date(),
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        providers: (any CodeHostProviderMaking)? = nil,
        accessCache: CodeHostWriteAccessCache? = nil,
        notificationCenter: NotificationCenter = .default
    ) {
        self.analytics = analytics
        self.runner = CodeReleaseWriteRunner(account: account, repository: repository, keychain: keychain, analytics: analytics,
                                             providers: providers, accessCache: accessCache, notificationCenter: notificationCenter)
        var state = CodeNewReleaseUiState(repository: repository, account: account, now: now)
        state.isReadOnly = runner.isKnownReadOnly
        if let prefilledTag {
            state.tagMode = .existing
            state.selectedExistingTag = prefilledTag
            state.title = prefilledTag
        }
        self.uiState = state
    }

    func load() async {
        guard !hasStartedLoading, !uiState.isUnsupportedHost else {
            uiState.hasLoaded = true
            return
        }
        hasStartedLoading = true
        guard let browser = runner.browser() else {
            uiState.loadError = CodeBrowsingCopy.noCredentials
            uiState.hasLoaded = true
            return
        }
        let loaded = await CodeTagSources.load(browser: browser, repository: uiState.repository)
        uiState.tags = loaded.tags
        uiState.form.setTags(loaded.tags.map(\.name))
        uiState.branches = loaded.branches
        if !loaded.branches.contains(where: { $0.name == uiState.branch }),
           let first = loaded.branches.first(where: \.isDefault) ?? loaded.branches.first {
            uiState.branch = first.name
        }
        if uiState.tagMode == .existing, uiState.selectedExistingTag == nil {
            uiState.selectedExistingTag = uiState.existingTags.first?.name
        }
        uiState.loadError = loaded.error?.message(host: uiState.host)
        updateAutoTitle()
        uiState.hasLoaded = true
        await loadMilestones()
    }

    // MARK: - Steps

    func next() {
        switch uiState.step {
        case .tag:
            guard uiState.canContinueFromTag else { return }
            if uiState.previousTag == nil || uiState.previousTag == uiState.tagName {
                uiState.previousTag = CodeNewReleaseUiState.suggestedPreviousTag(for: uiState.tagName,
                                                                                among: uiState.tags.map(\.name))
            }
            uiState.step = .notes
        case .notes:
            uiState.step = .options
        case .options:
            uiState.step = .review
        case .review:
            return
        }
        trackStep()
    }

    func back() {
        guard let previous = CodeNewReleaseStep(rawValue: uiState.step.rawValue - 1), uiState.published == nil else { return }
        uiState.step = previous
        uiState.isBlocked = false
    }

    // MARK: - Step 1

    func setTagMode(_ mode: CodeReleaseTagMode) {
        uiState.tagMode = mode
        if mode == .existing, uiState.selectedExistingTag == nil {
            uiState.selectedExistingTag = uiState.existingTags.first?.name
        }
        updateAutoTitle()
    }

    func setTagName(_ name: String) {
        uiState.form.setName(name)
        uiState.isBlocked = false
        updateAutoTitle()
    }

    func pick(_ suggestion: CodeVersionSuggestion) {
        setTagName(suggestion.name)
    }

    func selectBranch(_ name: String) {
        uiState.branch = name
    }

    func setTagMessage(_ message: String) {
        uiState.tagMessage = message
    }

    func selectExistingTag(_ name: String) {
        uiState.selectedExistingTag = name
        updateAutoTitle()
    }

    // MARK: - Step 2

    func setTitle(_ title: String) {
        uiState.title = title
        uiState.titleIsAuto = false
    }

    func setNotes(_ notes: String) {
        uiState.notes = notes
    }

    func setPreview(_ isPreview: Bool) {
        uiState.isPreview = isPreview
    }

    func setPreviousTag(_ name: String?) {
        uiState.previousTag = name
    }

    func generateNotes() async {
        guard !uiState.isGeneratingNotes, !uiState.isUnsupportedHost else { return }
        uiState.isGeneratingNotes = true
        defer { uiState.isGeneratingNotes = false }
        let request = CodeReleaseNotesRequest(tagName: uiState.tagName, target: uiState.tagMode == .new ? uiState.branch : nil,
                                              previousTag: uiState.previousTag)
        let repository = uiState.repository
        let outcome = await runner.perform(.generateNotes, as: (any CodeReleaseCreating).self, screen: .codeNewRelease) { writer in
            try await writer.generateReleaseNotes(request, in: repository)
        }
        switch outcome {
        case .succeeded(let notes):
            uiState.notes = notes
            uiState.notesGenerated = true
            uiState.isPreview = false
        case .needsWriteAccess:
            uiState.isReadOnly = true
        case .failed(let failure):
            uiState.errorTitle = CodeReleaseCreationCopy.notesFailed
            uiState.errorMessage = failure.message(host: repository.host)
        }
    }

    // MARK: - Step 3

    func setDraft(_ isDraft: Bool) {
        uiState.isDraft = isDraft
    }

    func setPrerelease(_ isPrerelease: Bool) {
        uiState.isPrerelease = isPrerelease
    }

    func setMakeLatest(_ makeLatest: Bool) {
        guard !uiState.isLatestLocked else { return }
        uiState.makeLatest = makeLatest
    }

    func setScheduled(_ isScheduled: Bool) {
        uiState.isScheduled = isScheduled
    }

    func setReleaseDate(_ date: Date) {
        uiState.releaseDate = date
    }

    func toggleMilestone(_ name: String) {
        if let index = uiState.selectedMilestones.firstIndex(of: name) {
            uiState.selectedMilestones.remove(at: index)
        } else {
            uiState.selectedMilestones.append(name)
        }
    }

    func addLink(name: String, url: String, type: CodeReleaseLink.LinkType) -> Bool {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = URL(string: trimmed), parsed.scheme?.lowercased() == "https", parsed.host?.isEmpty == false else {
            return false
        }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        uiState.links.append(CodeReleaseLink(name: trimmedName.isEmpty ? parsed.lastPathComponent : trimmedName, url: parsed, type: type))
        analytics.track(.buttonTap(.addReleaseLink, on: .codeNewRelease))
        return true
    }

    func removeLink(_ id: UUID) {
        uiState.links.removeAll { $0.id == id }
    }

    // MARK: - Step 4

    func publish() async {
        guard uiState.canPublish else { return }
        uiState.isPublishing = true
        defer { uiState.isPublishing = false }
        let draft = uiState.draft
        let repository = uiState.repository
        let outcome = await runner.perform(.createRelease(mode: uiState.mode), as: (any CodeReleaseCreating).self,
                                           screen: .codeNewRelease) { writer in
            try await writer.createRelease(draft, in: repository)
        }
        switch outcome {
        case .succeeded(let release):
            uiState.published = release
            uiState.publishedDraft = draft
        case .needsWriteAccess:
            uiState.isReadOnly = true
        case .failed(let failure):
            if failure.isBlocked {
                uiState.isBlocked = true
            } else {
                uiState.errorTitle = CodeReleaseCreationCopy.publishFailed
                uiState.errorMessage = failure.message(host: repository.host)
            }
        }
    }

    func updateToken() {
        uiState.tokenFlow.updateToken()
    }

    /// The wizard closed: try again with the new token.
    func tokenUpdateDidFinish() {
        uiState.tokenFlow.tokenUpdateDidFinish()
        runner.tokenChanged()
        uiState.isReadOnly = false
    }

    func dismissError() {
        uiState.errorMessage = nil
    }

    // MARK: - Private

    private func updateAutoTitle() {
        guard uiState.titleIsAuto else { return }
        uiState.title = uiState.tagName
    }

    private func loadMilestones() async {
        guard uiState.host == .gitlab, let writer = runner.capability((any CodeReleaseCreating).self) else { return }
        do {
            uiState.milestoneOptions = try await writer.releaseMilestones(in: uiState.repository)
        } catch {
            Log.print.notice("[CodeNewRelease] Milestones unread: \(CodeHostError.from(error).category, privacy: .public)")
        }
    }

    /// The wizard's next step, as a screen view with `step` (2–4).
    private func trackStep() {
        analytics.track(.screenView(.codeNewRelease, parameters: [AnalyticsParameterKey.step: .string(String(uiState.step.rawValue))]))
    }
}
