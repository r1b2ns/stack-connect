import Combine
import Foundation
import APIProviderFirebase
import StackProtocols

// MARK: - Protocol

@MainActor
protocol FirebaseAppListViewModelProtocol: ObservableObject {
    var uiState: FirebaseAppListUiState { get set }
    func load() async
    func refresh() async
    func updateNickname(_ app: FirebaseAppModel, newName: String) async
    func fetchConfig(_ app: FirebaseAppModel) async
    func removeApp(_ app: FirebaseAppModel) async
    func createApp(platform: FirebaseAppPlatform, identifier: String, nickname: String, appStoreId: String) async
    /// "Sign in again" of `uiState.googleAccessPrompt`, then a reload.
    func resolveGoogleAccess() async
    /// The reconnect wizard closed: re-reads the account and its status.
    func reconnectDidFinish() async
}

// MARK: - App Model

enum FirebaseAppPlatform: String, Hashable {
    case ios
    case android
    case web
    case unknown

    var displayName: String {
        switch self {
        case .ios:      return "iOS"
        case .android:  return "Android"
        case .web:      return "Web"
        case .unknown:  return "–"
        }
    }

    /// SF Symbols has no Android glyph: Android uses the shared `AndroidGlyph`
    /// asset, like the rest of the app.
    var glyph: StackPlatformGlyph {
        switch self {
        case .ios:      return .system("apple.logo")
        case .android:  return .android
        case .web:      return .system("globe")
        case .unknown:  return .system("questionmark.circle")
        }
    }

    var sortOrder: Int {
        switch self {
        case .ios:      return 0
        case .android:  return 1
        case .web:      return 2
        case .unknown:  return 3
        }
    }
}

struct FirebaseAppModel: Identifiable, Hashable {
    let id: String
    var displayName: String
    var appId: String
    var platform: FirebaseAppPlatform
    var bundleId: String?
    var packageName: String?
    var appUrls: [String]?
    var state: String?

    var platformIdentifier: String? {
        bundleId ?? packageName ?? appUrls?.first
    }
}

// MARK: - UiState

struct FirebaseAppListUiState {
    var account: AccountModel
    var project: FirebaseProjectModel
    var apps: [FirebaseAppModel] = []
    var isLoading = false
    var error: String?
    var searchQuery = ""
    var toastMessage: ToastMessage?
    var selectedApp: FirebaseAppModel?
    var showCreateApp = false
    var confirmDeleteApp: FirebaseAppModel?
    var configContent: String?
    var configFilename: String?
    /// Set when the config file could not be fetched: the detail sheet shows
    /// it with a retry instead of the loading row.
    var configError: String?
    /// Set when the account's Google sign-in expired or was revoked
    /// (`GoogleAccessRecovery`).
    var googleAccessPrompt: GoogleAccessPrompt?
    /// The account's problem (`AccountStatusResolving`), shown as a notice
    /// above the list; `nil` when it has none.
    var accountStatus: AccountStatus?
    /// How the banner reconnects a disconnected account ("Sign In Again",
    /// "Re-import File"); `nil` when it can't be fixed here, so the banner
    /// isn't tappable.
    var reconnectMethod: AccountWizardMethod?

    var filteredApps: [FirebaseAppModel] {
        let query = searchQuery.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return apps }
        return apps.filter {
            $0.displayName.lowercased().contains(query) ||
            $0.appId.lowercased().contains(query) ||
            ($0.platformIdentifier?.lowercased().contains(query) ?? false)
        }
    }

    var iosApps: [FirebaseAppModel] { filteredApps.filter { $0.platform == .ios } }
    var androidApps: [FirebaseAppModel] { filteredApps.filter { $0.platform == .android } }
    var webApps: [FirebaseAppModel] { filteredApps.filter { $0.platform == .web } }
}

// MARK: - Implementation

@MainActor
final class FirebaseAppListViewModel: FirebaseAppListViewModelProtocol {

    @Published var uiState: FirebaseAppListUiState

    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let firstAppsLoaded: FirstAppsLoadedTracker
    private let googleAuth: any GoogleAuthServicing
    private let googleAccess: GoogleAccessRecovery
    private let statusProvider: AccountStatusProviding
    /// Where `reconnectDidFinish` re-reads the account; `nil` ⇒
    /// `SwiftDataStorable.shared`, resolved on first use.
    private let storageOverride: PersistentStorable?
    private var cancellables = Set<AnyCancellable>()

    init(
        account: AccountModel,
        project: FirebaseProjectModel,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        firstAppsLoaded: FirstAppsLoadedTracker = .shared,
        googleAuth: (any GoogleAuthServicing)? = nil,
        statusProvider: AccountStatusProviding? = nil,
        storage: PersistentStorable? = nil,
        notificationCenter: NotificationCenter = .default
    ) {
        self.storageOverride = storage
        self.uiState = FirebaseAppListUiState(account: account, project: project)
        self.keychain = keychain
        self.analytics = analytics
        self.firstAppsLoaded = firstAppsLoaded
        let googleAuth = googleAuth ?? GoogleAuthService.shared
        self.googleAuth = googleAuth
        self.googleAccess = GoogleAccessRecovery(account: account, keychain: keychain, auth: googleAuth, analytics: analytics, screen: .firebaseAppList)
        self.statusProvider = statusProvider ?? AccountStatusService(keychain: keychain)

        self.statusProvider.changes
            .sink { [weak self] in self?.reloadAccountStatus() }
            .store(in: &cancellables)
        // A re-import in place posts `accountsDidChange` (new expiry).
        notificationCenter.publisher(for: .accountsDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { await self?.reloadAccount() }
            }
            .store(in: &cancellables)
    }

    func load() async {
        reloadAccountStatus()
        await performLoad()
        reloadAccountStatus()
    }

    /// Resolves the account's status (sign-in, credentials, expiry).
    func reloadAccountStatus() {
        let status = statusProvider.statuses(for: [uiState.account])[uiState.account.id]
        uiState.accountStatus = status
        uiState.reconnectMethod = AccountReconnect.method(for: uiState.account, status: status, keychain: keychain)
    }

    func reconnectDidFinish() async {
        await reloadAccount()
        Log.print.info("[FirebaseAppList] Reconnect closed; account status: \(String(describing: self.uiState.accountStatus?.level))")
    }

    /// Re-reads the stored account (a re-import in place changes its expiry)
    /// and resolves its status.
    private func reloadAccount() async {
        let storage: PersistentStorable = storageOverride ?? SwiftDataStorable.shared
        if var stored: AccountModel = try? await storage.fetch(AccountModel.self, id: uiState.account.id) {
            stored.fillMissingRules()
            uiState.account = stored
        }
        reloadAccountStatus()
    }

    /// Pull-to-refresh: same load, tracked as a `refresh` action with its outcome.
    func refresh() async {
        await performLoad()
        reloadAccountStatus()
        let failed = uiState.error != nil || uiState.googleAccessPrompt != nil
        analytics.track(.action(.refresh, on: .firebaseAppList, result: failed ? .failure : .success))
    }

    func resolveGoogleAccess() async {
        guard let prompt = uiState.googleAccessPrompt, !prompt.isWorking else { return }
        guard await googleAccess.resolve(prompt, update: { uiState.googleAccessPrompt = $0 }) else { return }
        uiState.googleAccessPrompt = nil
        await performLoad()
    }

    /// A write failed because the Google sign-in expired: offer "Sign in again".
    private func promptIfSignInRequired(_ error: Error) {
        if let prompt = googleAccess.prompt(for: error) {
            uiState.selectedApp = nil
            uiState.showCreateApp = false
            uiState.googleAccessPrompt = prompt
        }
    }

    /// Only the platform (an enum) is sent — never app IDs, names or identifiers.
    private func platformParameters(_ platform: FirebaseAppPlatform) -> [String: AnalyticsValue] {
        [AnalyticsParameterKey.kind: .string(platform.rawValue)]
    }

    private func performLoad() async {
        uiState.isLoading = true
        uiState.error = nil
        uiState.googleAccessPrompt = nil

        do {
            guard let provider = createProvider() else {
                uiState.error = String(localized: "No credentials found for this account.")
                uiState.isLoading = false
                return
            }

            // Load all three platforms in parallel
            async let androidResult = fetchAndroidApps(provider: provider)
            async let iosResult = fetchIosApps(provider: provider)
            async let webResult = fetchWebApps(provider: provider)

            let android = try await androidResult
            let ios = try await iosResult
            let web = try await webResult

            var allApps: [FirebaseAppModel] = []
            allApps.append(contentsOf: android)
            allApps.append(contentsOf: ios)
            allApps.append(contentsOf: web)

            uiState.apps = allApps.sorted { a, b in
                if a.platform.sortOrder != b.platform.sortOrder {
                    return a.platform.sortOrder < b.platform.sortOrder
                }
                return a.displayName.localizedCaseInsensitiveCompare(b.displayName) == .orderedAscending
            }

            Log.print.info("[Firebase] Loaded \(allApps.count) apps for project \(self.uiState.project.projectId)")
            await firstAppsLoaded.recordAppsLoaded(count: allApps.count, provider: .firebase, on: .firebaseAppList)
        } catch {
            if let prompt = googleAccess.prompt(for: error) {
                uiState.googleAccessPrompt = prompt
                Log.print.error("[Firebase] Load apps failed: \(error.localizedDescription)")
            } else if let message = googleAccess.unavailableMessage(for: error) {
                uiState.error = message
            } else {
                uiState.error = error.userFacingMessage
                Log.print.error("[Firebase] Load apps failed: \(error.localizedDescription)")
            }
        }

        uiState.isLoading = false
    }

    func updateNickname(_ app: FirebaseAppModel, newName: String) async {
        analytics.track(.buttonTap(.save, on: .firebaseAppDetail))
        let parameters = platformParameters(app.platform)
        guard let provider = createProvider() else {
            analytics.track(.action(.updateNickname, on: .firebaseAppDetail, result: .failure, parameters: parameters))
            return
        }
        let projectId = uiState.project.projectId
        let body = PatchDisplayNameRequest(displayName: newName)

        do {
            switch app.platform {
            case .ios:
                _ = try await provider.request(
                    FirebaseAPI.v1beta1.projects.id(projectId).iosApps.id(app.appId).patch(body, updateMask: "displayName")
                )
            case .android:
                _ = try await provider.request(
                    FirebaseAPI.v1beta1.projects.id(projectId).androidApps.id(app.appId).patch(body, updateMask: "displayName")
                )
            case .web:
                _ = try await provider.request(
                    FirebaseAPI.v1beta1.projects.id(projectId).webApps.id(app.appId).patch(body, updateMask: "displayName")
                )
            case .unknown:
                return
            }

            if let idx = uiState.apps.firstIndex(where: { $0.id == app.id }) {
                uiState.apps[idx].displayName = newName
            }
            uiState.selectedApp = nil
            uiState.toastMessage = ToastMessage(String(localized: "Nickname updated"), icon: "pencil")
            Log.print.info("[Firebase] Updated nickname for \(app.appId)")
            analytics.track(.action(.updateNickname, on: .firebaseAppDetail, result: .success, parameters: parameters))
        } catch {
            analytics.track(.action(.updateNickname, on: .firebaseAppDetail, result: .failure, parameters: parameters))
            uiState.toastMessage = ToastMessage(String(localized: "Failed to update nickname"), icon: "exclamationmark.triangle.fill")
            promptIfSignInRequired(error)
            Log.print.error("[Firebase] Update nickname failed: \(error.localizedDescription)")
        }
    }

    func fetchConfig(_ app: FirebaseAppModel) async {
        uiState.configError = nil
        guard let provider = createProvider() else {
            uiState.configError = String(localized: "No credentials found for this account.")
            return
        }
        let projectId = uiState.project.projectId

        do {
            let endpoint: Request<AppConfigResponse>
            switch app.platform {
            case .ios:
                endpoint = FirebaseAPI.v1beta1.projects.id(projectId).iosApps.id(app.appId).config()
            case .android:
                endpoint = FirebaseAPI.v1beta1.projects.id(projectId).androidApps.id(app.appId).config()
            case .web:
                endpoint = FirebaseAPI.v1beta1.projects.id(projectId).webApps.id(app.appId).config()
            case .unknown:
                uiState.configError = String(localized: "Couldn't load the configuration file.")
                return
            }

            let response = try await provider.request(endpoint)

            if let base64 = response.configFileContents,
               let data = Data(base64Encoded: base64),
               let content = String(data: data, encoding: .utf8) {
                uiState.configContent = content
                uiState.configFilename = response.configFilename ?? (app.platform == .ios ? "GoogleService-Info.plist" : "google-services.json")
            } else if app.platform == .web {
                // Web returns structured fields
                var lines: [String] = ["{"]
                if let v = response.apiKey { lines.append("  \"apiKey\": \"\(v)\",") }
                if let v = response.authDomain { lines.append("  \"authDomain\": \"\(v)\",") }
                if let v = response.projectId { lines.append("  \"projectId\": \"\(v)\",") }
                if let v = response.storageBucket { lines.append("  \"storageBucket\": \"\(v)\",") }
                if let v = response.messagingSenderId { lines.append("  \"messagingSenderId\": \"\(v)\",") }
                if let v = response.appId { lines.append("  \"appId\": \"\(v)\",") }
                if let v = response.measurementId { lines.append("  \"measurementId\": \"\(v)\"") }
                lines.append("}")
                uiState.configContent = lines.joined(separator: "\n")
                uiState.configFilename = "firebase-config.json"
            } else {
                // A response without file contents would otherwise leave the row loading forever.
                uiState.configError = String(localized: "Couldn't load the configuration file.")
                Log.print.error("[Firebase] Fetch config returned no file contents for \(app.appId)")
                return
            }

            Log.print.info("[Firebase] Fetched config for \(app.appId)")
        } catch {
            uiState.configError = String(localized: "Couldn't load the configuration file.")
            promptIfSignInRequired(error)
            Log.print.error("[Firebase] Fetch config failed: \(error.localizedDescription)")
        }
    }

    func removeApp(_ app: FirebaseAppModel) async {
        analytics.track(.buttonTap(.confirmDelete, on: .firebaseAppList))
        let parameters = platformParameters(app.platform)
        guard let provider = createProvider() else {
            analytics.track(.action(.deleteFirebaseApp, on: .firebaseAppList, result: .failure, parameters: parameters))
            return
        }
        let projectId = uiState.project.projectId

        do {
            switch app.platform {
            case .ios:
                _ = try await provider.request(
                    FirebaseAPI.v1beta1.projects.id(projectId).iosApps.id(app.appId).remove()
                )
            case .android:
                _ = try await provider.request(
                    FirebaseAPI.v1beta1.projects.id(projectId).androidApps.id(app.appId).remove()
                )
            case .web:
                _ = try await provider.request(
                    FirebaseAPI.v1beta1.projects.id(projectId).webApps.id(app.appId).remove()
                )
            case .unknown:
                return
            }

            uiState.apps.removeAll { $0.id == app.id }
            uiState.toastMessage = ToastMessage(String(localized: "App removed"), icon: "trash")
            Log.print.info("[Firebase] Removed app \(app.appId)")
            analytics.track(.action(.deleteFirebaseApp, on: .firebaseAppList, result: .success, parameters: parameters))
        } catch {
            analytics.track(.action(.deleteFirebaseApp, on: .firebaseAppList, result: .failure, parameters: parameters))
            uiState.toastMessage = ToastMessage(String(localized: "Failed to remove app"), icon: "exclamationmark.triangle.fill")
            promptIfSignInRequired(error)
            Log.print.error("[Firebase] Remove app failed: \(error.localizedDescription)")
        }
    }

    func createApp(platform: FirebaseAppPlatform, identifier: String, nickname: String, appStoreId: String) async {
        analytics.track(.buttonTap(.create, on: .createFirebaseApp))
        let parameters = platformParameters(platform)
        guard let provider = createProvider() else {
            analytics.track(.action(.createFirebaseApp, on: .createFirebaseApp, result: .failure, parameters: parameters))
            return
        }
        let projectId = uiState.project.projectId
        let displayName = nickname.isEmpty ? nil : nickname

        do {
            switch platform {
            case .ios:
                let body = CreateIosAppRequest(
                    bundleId: identifier,
                    displayName: displayName,
                    appStoreId: appStoreId.isEmpty ? nil : appStoreId
                )
                _ = try await provider.request(
                    FirebaseAPI.v1beta1.projects.id(projectId).iosApps.post(body)
                )
            case .android:
                let body = CreateAndroidAppRequest(
                    packageName: identifier,
                    displayName: displayName
                )
                _ = try await provider.request(
                    FirebaseAPI.v1beta1.projects.id(projectId).androidApps.post(body)
                )
            case .web:
                let body = CreateWebAppRequest(displayName: displayName)
                _ = try await provider.request(
                    FirebaseAPI.v1beta1.projects.id(projectId).webApps.post(body)
                )
            case .unknown:
                return
            }

            uiState.showCreateApp = false
            uiState.toastMessage = ToastMessage(String(localized: "App created"), icon: "plus.circle.fill")
            await load()
            Log.print.info("[Firebase] Created \(platform.displayName) app")
            analytics.track(.action(.createFirebaseApp, on: .createFirebaseApp, result: .success, parameters: parameters))
        } catch {
            analytics.track(.action(.createFirebaseApp, on: .createFirebaseApp, result: .failure, parameters: parameters))
            uiState.toastMessage = ToastMessage(String(localized: "Failed to create app"), icon: "exclamationmark.triangle.fill")
            promptIfSignInRequired(error)
            Log.print.error("[Firebase] Create app failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Private

    private func fetchAndroidApps(provider: APIProviderFirebase) async throws -> [FirebaseAppModel] {
        do {
            let response = try await provider.request(
                FirebaseAPI.v1beta1.projects.id(uiState.project.projectId).androidApps.get(pageSize: 100)
            )
            return (response.apps ?? []).map { app in
                FirebaseAppModel(
                    id: app.appId ?? app.id,
                    displayName: app.displayName ?? app.packageName ?? "–",
                    appId: app.appId ?? "–",
                    platform: .android,
                    packageName: app.packageName,
                    state: app.state?.rawValue
                )
            }
        } catch {
            Log.print.error("[Firebase] Fetch Android apps failed: \(error.localizedDescription)")
            // One platform failing still shows the others, except when the
            // Google sign-in expired or the API is disabled on StackConnect's
            // side (sign-in accounts): every request fails then.
            if googleAccess.requiresSignIn(error) || GoogleAccessRecovery.isServiceDisabled(error) && googleAccess.loginId != nil { throw error }
            return []
        }
    }

    private func fetchIosApps(provider: APIProviderFirebase) async throws -> [FirebaseAppModel] {
        do {
            let response = try await provider.request(
                FirebaseAPI.v1beta1.projects.id(uiState.project.projectId).iosApps.get(pageSize: 100)
            )
            return (response.apps ?? []).map { app in
                FirebaseAppModel(
                    id: app.appId ?? app.id,
                    displayName: app.displayName ?? app.bundleId ?? "–",
                    appId: app.appId ?? "–",
                    platform: .ios,
                    bundleId: app.bundleId,
                    state: app.state?.rawValue
                )
            }
        } catch {
            Log.print.error("[Firebase] Fetch iOS apps failed: \(error.localizedDescription)")
            // One platform failing still shows the others, except when the
            // Google sign-in expired or the API is disabled on StackConnect's
            // side (sign-in accounts): every request fails then.
            if googleAccess.requiresSignIn(error) || GoogleAccessRecovery.isServiceDisabled(error) && googleAccess.loginId != nil { throw error }
            return []
        }
    }

    private func fetchWebApps(provider: APIProviderFirebase) async throws -> [FirebaseAppModel] {
        do {
            let response = try await provider.request(
                FirebaseAPI.v1beta1.projects.id(uiState.project.projectId).webApps.get(pageSize: 100)
            )
            return (response.apps ?? []).map { app in
                FirebaseAppModel(
                    id: app.appId ?? app.id,
                    displayName: app.displayName ?? "–",
                    appId: app.appId ?? "–",
                    platform: .web,
                    appUrls: app.appUrls,
                    state: app.state?.rawValue
                )
            }
        } catch {
            Log.print.error("[Firebase] Fetch Web apps failed: \(error.localizedDescription)")
            // One platform failing still shows the others, except when the
            // Google sign-in expired or the API is disabled on StackConnect's
            // side (sign-in accounts): every request fails then.
            if googleAccess.requiresSignIn(error) || GoogleAccessRecovery.isServiceDisabled(error) && googleAccess.loginId != nil { throw error }
            return []
        }
    }

    private func createProvider() -> APIProviderFirebase? {
        guard let credentials: FirebaseCredentials = keychain.object(forKey: "credentials.\(uiState.account.id)") else { return nil }
        return BackendEnvironment.firebaseProviders.makeProvider(credentials: credentials, tokens: googleAuth)
    }
}
