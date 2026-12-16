import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol CodeFileViewModelProtocol: ObservableObject {
    var uiState: CodeFileUiState { get }
    /// First appearance only.
    func load() async
    /// Pull to refresh and Retry, tracked.
    func refresh() async
}

// MARK: - UiState

struct CodeFileUiState {
    let repository: CodeRepository
    let account: AccountModel
    let ref: CodeRef
    let path: String
    var content: CodeFileContent?
    var isLoading = false
    var hasLoaded = false
    var error: String?

    init(repository: CodeRepository, account: AccountModel, ref: CodeRef, path: String) {
        self.repository = repository
        self.account = account
        self.ref = ref
        self.path = CodeTreeEntry.normalized(path)
    }

    var title: String { CodeTreeEntry.name(of: path) }

    /// A Markdown file: rendered rather than shown as source.
    var isMarkdown: Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        return ext == "md" || ext == "markdown"
    }

    /// The text split in lines (a trailing newline adds no empty line);
    /// empty for a binary or too large file.
    var lines: [String] {
        guard let text = content?.text else { return [] }
        return Self.lines(of: text)
    }

    /// Where "Open on GitHub" goes: the file when the host said, else the
    /// repository.
    var webURL: URL? {
        CodeHostWebURL.sanitized(content?.webURL) ?? CodeHostWebURL.sanitized(repository.webURL)
    }

    static func lines(of text: String) -> [String] {
        // "\r\n" is one Character: split on any newline, CRLF included.
        var lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        if lines.count > 1, lines.last == "" { lines.removeLast() }
        return lines
    }
}

// MARK: - Implementation

/// One file of a repository at a branch or tag (code browser): its text,
/// monospaced, or why it can't be shown. Loaded on demand, in memory only.
@MainActor
final class CodeFileViewModel: CodeFileViewModelProtocol {

    @Published private(set) var uiState: CodeFileUiState

    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let providers: any CodeHostProviderMaking

    init(
        repository: CodeRepository,
        account: AccountModel,
        ref: CodeRef,
        path: String,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        providers: (any CodeHostProviderMaking)? = nil
    ) {
        self.keychain = keychain
        self.analytics = analytics
        self.providers = providers ?? BackendEnvironment.codeHostProviders
        self.uiState = CodeFileUiState(repository: repository, account: account, ref: ref, path: path)
    }

    func load() async {
        guard !uiState.hasLoaded, !uiState.isLoading else { return }
        await performLoad()
    }

    func refresh() async {
        await performLoad()
        analytics.track(.action(.refresh, on: .codeFile, result: uiState.error == nil ? .success : .failure))
    }

    private func performLoad() async {
        guard let reader = providers.makeCapability((any CodeRepositoryContentReading).self, for: uiState.account, keychain: keychain) else {
            uiState.error = CodeBrowsingCopy.noCredentials
            uiState.hasLoaded = true
            return
        }
        uiState.isLoading = true
        defer {
            uiState.isLoading = false
            uiState.hasLoaded = true
        }
        do {
            uiState.content = try await reader.file(at: uiState.path, ref: uiState.ref, in: uiState.repository)
            uiState.error = nil
        } catch {
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[CodeFile] File failed: \(codeHostError.category, privacy: .public)")
            uiState.error = codeHostError.message(host: uiState.repository.host)
        }
    }
}
