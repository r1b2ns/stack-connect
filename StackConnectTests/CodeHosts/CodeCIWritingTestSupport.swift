import Foundation
@testable import StackConnect

// MARK: - CI writer mock

/// `CodeHostCIWriting` with scripted answers and recorded calls. An optional
/// gate holds every write until `release()` (in-flight tests).
final class MockCodeHostCIWriter: CodeHostCIWriting, @unchecked Sendable {

    let host: CodeHostKind
    var access: CodeHostWriteAccess = .unknown
    var restartFailedResult: Result<Void, CodeHostError> = .success(())
    var restartAllResult: Result<CodePipelineRun?, CodeHostError> = .success(nil)
    var cancelResult: Result<Void, CodeHostError> = .success(())
    var workflowsResult: Result<[CodeWorkflow], CodeHostError> = .success([])
    var dispatchResult: Result<CodePipelineRun?, CodeHostError> = .success(nil)
    /// Writes wait for `release()` when `true`.
    var holdsWrites = false

    private let lock = NSLock()
    private var _calls: [String] = []
    private var _accessCalls = 0
    private var _workflowRefs: [String] = []
    private var _dispatches: [(workflow: String, ref: String, inputs: [String: String])] = []
    private var continuations: [CheckedContinuation<Void, Never>] = []

    /// "restartFailed:<run id>", "restartAll:<id>", "cancel:<id>",
    /// "dispatch:<workflow id>", in order.
    var calls: [String] { lock.withLock { _calls } }
    var accessCalls: Int { lock.withLock { _accessCalls } }
    var workflowRefs: [String] { lock.withLock { _workflowRefs } }
    var dispatches: [(workflow: String, ref: String, inputs: [String: String])] { lock.withLock { _dispatches } }
    private var _workflowRefKinds: [CodeRefKind] = []
    private var _dispatchRefKinds: [CodeRefKind] = []
    /// What each `runnableWorkflows(in:ref: CodeRef)` call named, in order.
    var workflowRefKinds: [CodeRefKind] { lock.withLock { _workflowRefKinds } }
    /// What each `dispatch(_:ref: CodeRef, …)` call named, in order.
    var dispatchRefKinds: [CodeRefKind] { lock.withLock { _dispatchRefKinds } }

    init(host: CodeHostKind = .github) {
        self.host = host
    }

    func release() {
        let waiting = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            holdsWrites = false
            defer { continuations = [] }
            return continuations
        }
        waiting.forEach { $0.resume() }
    }

    private func record(_ call: String) async {
        let hold = lock.withLock { () -> Bool in
            _calls.append(call)
            return holdsWrites
        }
        guard hold else { return }
        await withCheckedContinuation { continuation in
            lock.withLock { continuations.append(continuation) }
        }
    }

    func writeAccess(to repository: CodeRepository) async -> CodeHostWriteAccess {
        lock.withLock { _accessCalls += 1 }
        return access
    }

    func restartFailedJobs(of run: CodePipelineRun, in repository: CodeRepository) async throws {
        await record("restartFailed:\(run.id)")
        try restartFailedResult.get()
    }

    func restartAllJobs(of run: CodePipelineRun, in repository: CodeRepository) async throws -> CodePipelineRun? {
        await record("restartAll:\(run.id)")
        return try restartAllResult.get()
    }

    func cancel(_ run: CodePipelineRun, in repository: CodeRepository) async throws {
        await record("cancel:\(run.id)")
        try cancelResult.get()
    }

    func runnableWorkflows(in repository: CodeRepository, ref: CodeRef) async throws -> [CodeWorkflow] {
        lock.withLock { _workflowRefKinds.append(ref.kind) }
        return try await runnableWorkflows(in: repository, ref: ref.name)
    }

    func dispatch(_ workflow: CodeWorkflow, ref: CodeRef, inputs: [String: String], in repository: CodeRepository) async throws -> CodePipelineRun? {
        lock.withLock { _dispatchRefKinds.append(ref.kind) }
        return try await dispatch(workflow, ref: ref.name, inputs: inputs, in: repository)
    }

    func runnableWorkflows(in repository: CodeRepository, ref: String) async throws -> [CodeWorkflow] {
        lock.withLock { _workflowRefs.append(ref) }
        return try workflowsResult.get()
    }

    func dispatch(_ workflow: CodeWorkflow, ref: String, inputs: [String: String], in repository: CodeRepository) async throws -> CodePipelineRun? {
        lock.withLock { _dispatches.append((workflow.id, ref, inputs)) }
        await record("dispatch:\(workflow.id)")
        return try dispatchResult.get()
    }
}

/// Hands out `provider`, `browser` and `writer` for any credentials.
final class MockCIProviderFactory: CodeHostProviderMaking, @unchecked Sendable {
    let provider: MockCodeHostProvider
    let browser: MockCodeHostBrowser
    let writer: MockCodeHostCIWriter

    init(provider: MockCodeHostProvider, browser: MockCodeHostBrowser = MockCodeHostBrowser(), writer: MockCodeHostCIWriter) {
        self.provider = provider
        self.browser = browser
        self.writer = writer
    }

    func makeProvider(credentials: CodeHostCredentials) -> any CodeHostProviding {
        provider
    }

    func makeBrowser(credentials: CodeHostCredentials) -> (any CodeHostBrowsing)? {
        browser
    }

    func makeCIWriter(credentials: CodeHostCredentials) -> (any CodeHostCIWriting)? {
        writer
    }
}

// MARK: - Fixtures

enum CodeCIFixtures {

    static let writesOn = FeatureFlags.testing([.codeBrowsing: true, .codeHostCIWrites: true])
    static let writesOff = FeatureFlags.testing([.codeBrowsing: true, .codeHostCIWrites: false])

    static func run(_ id: String = "run-1", name: String = "UI Tests", number: String? = "811", state: CodePipelineState = .completed,
                    conclusion: CodePipelineConclusion? = .failed, branch: String = "main", workflowId: String? = "wf-ui") -> CodePipelineRun {
        CodePipelineRun(id: id, name: name, branch: branch, commitSHA: "abc1234def", state: state, conclusion: conclusion,
                        rawStatus: conclusion?.rawValue ?? state.rawValue, startedAt: nil, finishedAt: nil,
                        webURL: URL(string: "https://example.com/run/\(id)"), workflowId: workflowId, runNumber: number)
    }

    static func job(_ id: String, stage: String?, _ conclusion: CodePipelineConclusion?, state: CodePipelineState = .completed,
                    runId: String = "run-1") -> CodePipelineJob {
        CodePipelineJob(id: id, runId: runId, name: "Job \(id)", stage: stage, state: state, conclusion: conclusion,
                        rawStatus: conclusion?.rawValue ?? state.rawValue)
    }

    /// Build (passed) / Test (2 failed of 3) / Deploy (not run).
    static let uiTestsJobs: [CodePipelineJob] = [
        job("build", stage: "Build", .succeeded),
        job("unit", stage: "Test", .succeeded),
        job("ui-iphone", stage: "Test", .failed),
        job("ui-ipad", stage: "Test", .failed),
        job("archive", stage: "Deploy", .skipped)
    ]

    static func workflow(_ id: String = "wf-release", name: String = "Release TestFlight", inputs: [CodeWorkflowInput] = [],
                         acceptsVariables: Bool = false) -> CodeWorkflow {
        CodeWorkflow(id: id, name: name, path: ".github/workflows/release.yml", inputs: inputs, webURL: nil, acceptsVariables: acceptsVariables)
    }
}
