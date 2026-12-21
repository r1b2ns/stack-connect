import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol BackupRestoring {
    /// Writes the selected items of `preview` (plan `full-backup.md` §6):
    /// accounts → code repositories → projects → annotations → home → push
    /// → authenticator → preferences. Never deletes what the file doesn't
    /// hold (D6); never throws: every item gets its outcome in the report.
    func restore(_ preview: BackupPreview, selection: BackupImportSelection,
                 progress: BackupRestoreProgressHandler?) async -> BackupImportReport
}

extension BackupRestoring {
    func restore(_ preview: BackupPreview, selection: BackupImportSelection) async -> BackupImportReport {
        await restore(preview, selection: selection, progress: nil)
    }
}

// MARK: - Implementation

/// `BackupPreview` + `BackupImportSelection` → `BackupImportReport` (plan
/// `full-backup.md` §5.1, §6.2–6.5).
///
/// - Accounts: Replace writes under the local account's id (offline data
///   stays linked), Keep both under a new id named "<name> (2)", Skip
///   writes nothing. A new account keeps the file's id unless this device
///   already uses it. Credentials go through `AccountCredentialValidator`
///   (the per-account import's rules) and are written before the account;
///   a failed account save puts the keychain back as it was.
/// - The file's account ids are remapped (`[fileId: localId]`) in every
///   other section. A skipped or unselected account already here maps to
///   the local one (same credentials).
/// - Dependent items (§6.4): project items of a missing account are kept
///   (shown as unavailable), Home / Now widgets of a missing account are
///   dropped, followed repositories of a missing account are dropped.
/// - Project photos (§3.2) are staged and committed under a new file name;
///   a replaced project's old photo is deleted only after its save.
/// - The Home is replaced (D5). The Authenticator only when selected. The
///   app lock only when this device can evaluate the policy.
/// - App marks taken from caches wait for the first sync (§6.5); push
///   settings wait for `BackupPushReconnector`.
@MainActor
struct BackupRestorer: BackupRestoring {

    private let storage: PersistentStorable
    private let keychain: KeyStorable
    private let preferences: KeyStorable
    private let collapseStore: AccountGroupCollapseStoring
    private let iconStore: StackProjectIconFileStoring
    private let authenticatorStore: AuthenticatorStoring
    private let deviceAuthentication: DeviceOwnerAuthenticating
    private let analytics: AnalyticsTracking
    private let pendingAppFlags: BackupPendingAppFlagsStoring
    private let pushReconnector: BackupPushReconnecting
    private let restoredAccounts: BackupRestoredAccountsStoring
    /// Gets the restored profile, like the onboarding's choice does.
    private let userProperties: AnalyticsUserPropertySetting?
    private let postAccountsChange: () -> Void

    init(
        storage: PersistentStorable,
        keychain: KeyStorable,
        preferences: KeyStorable,
        collapseStore: AccountGroupCollapseStoring,
        iconStore: StackProjectIconFileStoring,
        authenticatorStore: AuthenticatorStoring,
        deviceAuthentication: DeviceOwnerAuthenticating,
        analytics: AnalyticsTracking,
        pendingAppFlags: BackupPendingAppFlagsStoring,
        pushReconnector: BackupPushReconnecting,
        restoredAccounts: BackupRestoredAccountsStoring,
        userProperties: AnalyticsUserPropertySetting? = nil,
        postAccountsChange: @escaping () -> Void = { AccountsChange.post() }
    ) {
        self.storage = storage
        self.keychain = keychain
        self.preferences = preferences
        self.collapseStore = collapseStore
        self.iconStore = iconStore
        self.authenticatorStore = authenticatorStore
        self.deviceAuthentication = deviceAuthentication
        self.analytics = analytics
        self.pendingAppFlags = pendingAppFlags
        self.pushReconnector = pushReconnector
        self.restoredAccounts = restoredAccounts
        self.userProperties = userProperties
        self.postAccountsChange = postAccountsChange
    }

    func restore(_ preview: BackupPreview, selection: BackupImportSelection,
                 progress: BackupRestoreProgressHandler?) async -> BackupImportReport {
        var run = Run()
        let sections = preview.payload.sections

        await restoreAccounts(preview, selection: selection, run: &run, progress: progress)
        let wants = selection.dataItems
        let present = Set(preview.dataItems)

        // Storage refused every account and nothing was written: stop here,
        // so the device is left exactly as it was ("Import stopped").
        if run.storageFailures > 0, run.writes == 0 {
            for item in BackupExportDataItem.allCases where wants.contains(item) && present.contains(item) {
                run.report.sections.append(BackupImportedSection(item: item, outcome: .failed(.storage)))
            }
            run.report.stoppedWithoutChanges = true
            Log.print.error("[Backup] Restore stopped: storage refused the first writes, nothing was changed")
            return run.report
        }

        // The profile travels with every backup that has one, whatever the
        // selection: the new device starts like the old one.
        restoreProfile(preview.payload.onboardingProfile, run: &run)

        if wants.contains(.favorites), present.contains(.favorites) {
            progress?(.started(.favorites))
            // Code repositories first (they are account data), then the rest
            // of the marks with the annotations below.
            let repositories = await restoreCodeRepositories(sections.codeRepositories ?? [], run: &run)
            let annotations = await restoreAnnotations(sections.annotations, run: &run)
            run.section(.favorites, repositories && annotations)
            progress?(.finished(.favorites, succeeded: repositories && annotations))
        }
        if wants.contains(.projects), present.contains(.projects), let projects = sections.projects {
            progress?(.started(.projects))
            let succeeded = await restoreProjects(projects, run: &run)
            run.section(.projects, succeeded)
            progress?(.finished(.projects, succeeded: succeeded))
        }
        if wants.contains(.home), present.contains(.home), let home = sections.home {
            progress?(.started(.home))
            let succeeded = await restoreHome(home, run: &run)
            run.section(.home, succeeded)
            progress?(.finished(.home, succeeded: succeeded))
        }
        if wants.contains(.push), present.contains(.push), let push = sections.push {
            progress?(.started(.push))
            let succeeded = await restorePush(push, run: &run)
            run.section(.push, succeeded)
            progress?(.finished(.push, succeeded: succeeded))
        }
        if wants.contains(.authenticator), present.contains(.authenticator), let codes = sections.authenticator {
            progress?(.started(.authenticator))
            let succeeded = restoreAuthenticator(codes, run: &run)
            run.section(.authenticator, succeeded)
            progress?(.finished(.authenticator, succeeded: succeeded))
        }
        if wants.contains(.preferences), present.contains(.preferences), let preferences = sections.preferences {
            progress?(.started(.preferences))
            let succeeded = await restorePreferences(preferences, run: &run)
            run.section(.preferences, succeeded)
            progress?(.finished(.preferences, succeeded: succeeded))
        }

        // Display order of the rows, whatever the write order.
        run.report.sections.sort { lhs, rhs in
            (BackupExportDataItem.allCases.firstIndex(of: lhs.item) ?? 0) < (BackupExportDataItem.allCases.firstIndex(of: rhs.item) ?? 0)
        }
        run.report.stoppedWithoutChanges = run.writes == 0 && run.report.failedCount > 0 && run.storageFailures > 0
        if run.accountsWritten { postAccountsChange() }
        // The pending push settings are sent by the result screen
        // (`BackupImportResultViewModel`), which shows what happened.
        let report = run.report
        Log.print.info("[Backup] Restore finished: \(report.importedCount, privacy: .public) of \(report.totalCount, privacy: .public) imported, \(report.failedCount, privacy: .public) failed")
        return report
    }

    // MARK: - Run state

    /// What the run has done so far.
    private struct Run {
        var report = BackupImportReport()
        /// The file's account ids → this device's.
        var idMap: [String: String] = [:]
        /// Successful writes (any kind): none ⇒ "nothing was changed".
        var writes = 0
        var storageFailures = 0
        var accountsWritten = false
        /// Accounts on this device once the accounts are written.
        var localAccountIds: Set<String> = []

        mutating func section(_ item: BackupExportDataItem, _ succeeded: Bool) {
            report.sections.append(BackupImportedSection(item: item, outcome: succeeded ? .imported : .failed(.storage)))
        }

        func map(_ fileAccountId: String) -> String? {
            idMap[fileAccountId]
        }
    }

    // MARK: - Accounts

    private func restoreAccounts(_ preview: BackupPreview, selection: BackupImportSelection, run: inout Run,
                                 progress: BackupRestoreProgressHandler?) async {
        // What is on this iPhone already.
        progress?(.started(.preparing))
        var stored = (try? await storage.fetchAll(AccountModel.self)) ?? []
        progress?(.finished(.preparing, succeeded: true))
        let selected = preview.accounts.filter { selection.accountIds.contains($0.id) }
        if !selected.isEmpty { progress?(.started(.accounts)) }

        // An account already here that is skipped or left unselected: the
        // file's data that points at it goes to the local one.
        for account in preview.accounts {
            if let existing = account.existingAccount { run.idMap[account.id] = existing.id }
        }

        for account in selected {
            progress?(.accountStarted(fileId: account.id))
            let choice: BackupConflictChoice? = account.existingAccount != nil ? selection.choice(for: account.id) : nil
            let result = await restoreAccount(account, choice: choice, stored: stored, run: &run)
            if let saved = result.account, result.outcome == .imported {
                stored.removeAll { $0.id == saved.id }
                stored.append(saved)
            }
            let imported = BackupImportedAccount(
                fileId: account.id,
                name: result.account?.name ?? account.account.name,
                provider: account.account.providerType,
                outcome: result.outcome,
                account: result.account,
                needsSignIn: account.needsSignIn,
                choice: choice
            )
            run.report.accounts.append(imported)
            progress?(.accountFinished(imported))
        }
        run.localAccountIds = Set(stored.map(\.id))
        if !selected.isEmpty {
            // A failing account never stops the import: the step ends with a
            // warning.
            let failed = run.report.accounts.contains { if case .failed = $0.outcome { return true } else { return false } }
            progress?(.finished(.accounts, succeeded: !failed))
        }
    }

    private func restoreAccount(
        _ entry: BackupPreviewAccount,
        choice: BackupConflictChoice?,
        stored: [AccountModel],
        run: inout Run
    ) async -> (outcome: BackupImportOutcome, account: AccountModel?) {
        guard !entry.isUnusable else { return (.failed(.invalidCredentials), nil) }
        let file = entry.account

        let accountId: String
        let name: String
        var createdAt = file.createdAt
        var hasPendingAgreements = false
        var pendingAgreementsDetectedAt: Date?
        switch choice {
        case .skip:
            return (.skipped, entry.existingAccount)
        case .replace:
            guard let existing = entry.existingAccount else { return (.failed(.storage), nil) }
            accountId = existing.id
            name = file.name
            createdAt = existing.createdAt
            hasPendingAgreements = existing.hasPendingAgreements
            pendingAgreementsDetectedAt = existing.pendingAgreementsDetectedAt
        case .keepBoth:
            accountId = UUID().uuidString
            name = Self.copyName(file.name, taken: Set(stored.filter { $0.providerType == file.providerType }.map(\.name)))
        case nil:
            accountId = stored.contains(where: { $0.id == file.id }) ? UUID().uuidString : file.id
            name = file.name
        }

        // Credentials first (offline shape check, the per-account import's).
        let credentialsKey = "credentials.\(accountId)"
        let previousCredentials = keychain.data(forKey: credentialsKey)
        var wroteCredentials = false
        if !entry.needsSignIn {
            guard let credentials = entry.entry.credentials else { return (.failed(.invalidCredentials), nil) }
            // Replace / Keep both already know the duplicate: shape only.
            let candidates = choice == nil ? stored.filter { $0.providerType == file.providerType } : []
            switch AccountCredentialValidator(keychain: keychain).validate(
                credentials, providerType: file.providerType, accountName: name,
                existingAccounts: candidates, allowsCodeHosts: true
            ) {
            case .success(let validated):
                validated.store(accountId: accountId, keychain: keychain)
                wroteCredentials = true
            case .failure:
                return (.failed(.invalidCredentials), nil)
            }
        }

        let account = AccountModel(
            id: accountId,
            name: name,
            providerType: file.providerType,
            createdAt: createdAt,
            rules: file.rules,
            origin: file.origin,
            role: file.providerType.supportsAccountRole ? file.role : .unspecified,
            expirationDate: file.expirationDate,
            hasPendingAgreements: hasPendingAgreements,
            pendingAgreementsDetectedAt: pendingAgreementsDetectedAt,
            appsBundles: file.appsBundles,
            googlePlayDeveloperId: file.googlePlayDeveloperId,
            authMethod: file.authMethod
        )
        do {
            try await storage.save(account, id: account.id)
        } catch {
            // Never a half-written account: the keychain goes back.
            if wroteCredentials {
                if let previousCredentials {
                    keychain.set(previousCredentials, forKey: credentialsKey)
                } else {
                    keychain.removeObject(forKey: credentialsKey)
                }
            }
            Log.print.error("[Backup] An account was not saved: \(error.localizedDescription, privacy: .public)")
            run.storageFailures += 1
            return (.failed(.storage), nil)
        }
        run.idMap[entry.id] = account.id
        run.writes += 1
        run.accountsWritten = true
        restoredAccounts.record(accountId: account.id)
        return (.imported, account)
    }

    /// "Northwind (2)", or the next free number.
    static func copyName(_ name: String, taken: Set<String>) -> String {
        var number = 2
        while taken.contains("\(name) (\(number))") { number += 1 }
        return "\(name) (\(number))"
    }

    // MARK: - Code repositories

    private func restoreCodeRepositories(_ repositories: [BackupCodeRepositoryDTO], run: inout Run) async -> Bool {
        let annotations = repositories.compactMap { repository -> RecordAnnotation? in
            guard let accountId = run.map(repository.accountId) else { return nil }
            return RecordAnnotation(
                storageKey: CodeRepository.storageKey,
                recordId: "\(accountId).\(repository.repositoryId)",
                accountId: accountId,
                isFavorite: repository.isFavorite,
                isArchived: repository.isArchived,
                sortIndex: repository.sortIndex
            )
        }
        return await saveAnnotations(annotations, run: &run)
    }

    // MARK: - Annotations

    private func restoreAnnotations(_ section: BackupAnnotationsDTO?, run: inout Run) async -> Bool {
        guard let section else { return true }
        var succeeded = true

        let records = section.records.compactMap { record -> RecordAnnotation? in
            guard let accountId = run.map(record.accountId) else { return nil }
            return RecordAnnotation(
                storageKey: record.storageKey,
                recordId: Self.remapRecordId(record.recordId, from: record.accountId, to: accountId),
                accountId: accountId,
                isFavorite: record.isFavorite,
                isArchived: record.isArchived,
                sortIndex: record.sortIndex,
                menuOrder: record.menuOrder
            )
        }
        succeeded = await saveAnnotations(records, run: &run) && succeeded

        // Marks of cache rows: applied once the account's first sync wrote
        // them (now, for an account already synced here).
        let appFlags = section.appFlags.compactMap { flags -> BackupAppFlagsDTO? in
            guard let accountId = run.map(flags.accountId) else { return nil }
            var mapped = flags
            mapped.accountId = accountId
            return mapped
        }
        if !appFlags.isEmpty {
            do {
                try await pendingAppFlags.add(appFlags)
                run.writes += 1
                let applied = await pendingAppFlags.applyPending()
                run.report.pendingAppFlags = max(appFlags.count - applied, 0)
            } catch {
                run.storageFailures += 1
                succeeded = false
            }
        }

        for order in section.firebaseMenuOrders {
            do {
                try await storage.save(FirebaseProjectMenuOrder(projectId: order.projectId, orderedItems: order.orderedItems),
                                       id: "firebase-menu-order.\(order.projectId)")
                run.writes += 1
            } catch {
                run.storageFailures += 1
                succeeded = false
            }
        }

        for reports in section.analyticsReports {
            preferences.setObject(reports.favorites, forKey: "analytics.favorites.\(reports.appId)")
            preferences.setObject(reports.hidden, forKey: "analytics.hidden.\(reports.appId)")
            run.writes += 1
        }
        return succeeded
    }

    private func saveAnnotations(_ annotations: [RecordAnnotation], run: inout Run) async -> Bool {
        guard !annotations.isEmpty else { return true }
        do {
            try await AnnotationStore(storage: storage).save(annotations)
            run.writes += 1
            return true
        } catch {
            Log.print.error("[Backup] Marks not saved: \(error.localizedDescription, privacy: .public)")
            run.storageFailures += 1
            return false
        }
    }

    /// Record ids that start with their account's id ("<accountId>.<id>")
    /// follow the remap; the others are kept.
    static func remapRecordId(_ recordId: String, from fileAccountId: String, to localAccountId: String) -> String {
        let prefix = "\(fileAccountId)."
        guard fileAccountId != localAccountId, recordId.hasPrefix(prefix) else { return recordId }
        return "\(localAccountId).\(recordId.dropFirst(prefix.count))"
    }

    // MARK: - Projects

    private func restoreProjects(_ section: BackupProjectsDTO, run: inout Run) async -> Bool {
        var succeeded = true
        for group in section.groups {
            do {
                let model = StackProjectGroup(id: group.id, name: group.name, createdAt: group.createdAt, sortIndex: group.sortIndex)
                try await storage.save(model, id: model.storageId)
                run.writes += 1
            } catch {
                run.storageFailures += 1
                succeeded = false
            }
        }

        for project in section.projects {
            let items = project.items.map { remap($0, run: run) }
            run.report.unavailableProjectItems += items.filter { item in
                guard let accountId = item.accountId, !item.isUnknown else { return false }
                return !run.localAccountIds.contains(accountId)
            }.count

            // The photo is committed under a new file name before the save.
            var committedPhoto: String?
            let icon: StackProjectIcon?
            switch project.icon?.type {
            case .photo:
                if let photo = section.icons[project.id.uuidString], let fileName = commitPhoto(photo.data) {
                    committedPhoto = fileName
                    icon = .photo(fileName: fileName)
                } else {
                    icon = .initials
                }
            case .app:
                if let item = project.icon?.item.map({ remap($0, run: run) }),
                   let accountId = item.accountId, run.localAccountIds.contains(accountId),
                   StackProjectIcon.canLendIcon(item) {
                    icon = .app(item)
                } else {
                    // The app's account isn't here: initials until it is.
                    icon = .initials
                }
            case .initials, .symbol, nil:
                icon = project.icon?.nonPhotoIcon
            }

            let model = StackProject(
                id: project.id,
                name: project.name,
                items: items,
                createdAt: project.createdAt,
                sortIndex: project.sortIndex,
                favoriteItems: project.favoriteItems.map { remap($0, run: run) }.filter(items.contains),
                color: project.color.flatMap(StackProjectColor.init(rawValue:)),
                description: project.description,
                groupId: project.groupId,
                icon: icon
            )
            let previous = (try? await storage.fetch(StackProject.self, id: model.storageId)) ?? nil
            do {
                try await storage.save(model, id: model.storageId)
                run.writes += 1
                run.report.importedProjectIds.append(model.id)
                // Replace: the old photo goes only once the new project is saved.
                if case .photo(let oldFile)? = previous?.icon, oldFile != committedPhoto {
                    iconStore.delete(fileName: oldFile)
                }
            } catch {
                if let committedPhoto { iconStore.delete(fileName: committedPhoto) }
                Log.print.error("[Backup] A project was not saved: \(error.localizedDescription, privacy: .public)")
                run.storageFailures += 1
                succeeded = false
            }
        }
        return succeeded
    }

    private func commitPhoto(_ data: Data) -> String? {
        do {
            let staged = try iconStore.stage(data)
            defer { iconStore.discard(staged: staged) }
            return try iconStore.commit(staged: staged)
        } catch {
            Log.print.error("[Backup] A project photo was not written: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// The item with its account remapped; unchanged when its account is
    /// not in the map (kept, shown as unavailable).
    private func remap(_ item: StackProjectItem, run: Run) -> StackProjectItem {
        switch item {
        case .appStoreApp(let accountId, let appId):
            return .appStoreApp(accountId: run.map(accountId) ?? accountId, appId: appId)
        case .googlePlayApp(let accountId, let packageName):
            return .googlePlayApp(accountId: run.map(accountId) ?? accountId, packageName: packageName)
        case .firebaseProject(let accountId, let projectId):
            return .firebaseProject(accountId: run.map(accountId) ?? accountId, projectId: projectId)
        case .repository(let accountId, let host, let path):
            return .repository(accountId: run.map(accountId) ?? accountId, host: host, path: path)
        case .unknown:
            return item
        }
    }

    // MARK: - Home

    /// Replaces the Home and the Now board (D5).
    private func restoreHome(_ home: BackupHomeDTO, run: inout Run) async -> Bool {
        var succeeded = true

        if let layout = home.nowLayout {
            var dropped = 0
            let widgets = layout.widgets.compactMap { widget -> NowWidgetConfiguration? in
                guard case .firebaseProject(let accountId, let projectId)? = widget.target else { return widget }
                guard let local = run.map(accountId), run.localAccountIds.contains(local) else {
                    dropped += 1
                    return nil
                }
                return NowWidgetConfiguration(id: widget.id, kind: widget.kind, target: .firebaseProject(accountId: local, projectId: projectId))
            }
            run.report.droppedWidgets += dropped
            do {
                try await storage.save(NowWidgetLayout(version: layout.version, widgets: widgets), id: NowWidgetLayoutStore.storageId)
                run.writes += 1
            } catch {
                run.storageFailures += 1
                succeeded = false
            }
        } else {
            // The old device used the default board: so does this one.
            try? await storage.delete(NowWidgetLayout.self, id: NowWidgetLayoutStore.storageId)
        }

        if let configurations = home.widgetConfigurations {
            var dropped = 0
            let widgets = configurations.compactMap { widget -> HomeWidgetConfiguration? in
                guard let target = widget.firebaseProject else { return widget }
                guard let local = run.map(target.accountId), run.localAccountIds.contains(local) else {
                    dropped += 1
                    return nil
                }
                var mapped = widget
                mapped.firebaseProject = HomeWidgetFirebaseTarget(accountId: local, projectId: target.projectId,
                                                                  displayName: target.displayName, accountName: target.accountName)
                return mapped
            }
            run.report.droppedWidgets += dropped
            preferences.setObject(widgets, forKey: HomeViewModel.widgetsStorageKey)
        } else {
            preferences.removeObject(forKey: HomeViewModel.widgetsStorageKey)
        }
        collapseStore.saveCollapsedGroupIds(Set(home.collapsedAccountGroupIds))
        run.writes += 1
        return succeeded
    }

    // MARK: - Push

    private func restorePush(_ push: BackupPushDTO, run: inout Run) async -> Bool {
        var succeeded = true
        if let categories = push.alertCategories {
            do {
                try await storage.save(PushAlertPreferencesRecord(categories: categories), id: PushAlertPreferencesStore.storageId)
                run.writes += 1
            } catch {
                run.storageFailures += 1
                succeeded = false
            }
        }
        for alerts in push.googlePlayReleaseAlerts {
            guard let accountId = run.map(alerts.accountId), run.localAccountIds.contains(accountId) else { continue }
            do {
                try await storage.save(GooglePlayReleaseAlertsSetting(accountId: accountId, isOn: alerts.isOn),
                                       id: GooglePlayReleaseAlertsSetting.storageId(accountId: accountId))
                run.writes += 1
            } catch {
                run.storageFailures += 1
                succeeded = false
            }
        }

        // The hooks are created again under this device's push identity.
        var watched: [BackupWatchedRepositoryDTO] = []
        for repository in push.watchedRepositories {
            guard let accountId = run.map(repository.accountId), run.localAccountIds.contains(accountId) else {
                run.report.droppedWatchedRepositories += 1
                continue
            }
            var mapped = repository
            mapped.accountId = accountId
            watched.append(mapped)
        }
        // Store hooks (App Store Connect alerts and revenue, Google Play
        // revenue): their account must be on this device; the reconnector
        // keeps only accounts created with their own key.
        let appStoreApps = remapApps(push.appStoreApps, run: run)
        let revenueApps = remapApps(push.appStoreRevenueApps, run: run)
        let playRevenue = push.googlePlayRevenue.compactMap { revenue -> BackupGooglePlayRevenueDTO? in
            guard let accountId = run.map(revenue.accountId), run.localAccountIds.contains(accountId) else { return nil }
            var mapped = revenue
            mapped.accountId = accountId
            return mapped
        }
        let pending = BackupPendingPush(
            alertCategories: push.alertCategories,
            watchedRepositories: watched,
            appStoreApps: appStoreApps,
            appStoreRevenueApps: revenueApps,
            googlePlayRevenue: playRevenue
        )
        if !pending.isEmpty {
            await pushReconnector.save(pending)
            run.report.hasPendingPush = true
            run.writes += 1
        }
        return succeeded
    }

    private func remapApps(_ apps: [BackupPushAppDTO], run: Run) -> [BackupPushAppDTO] {
        apps.compactMap { app in
            guard let accountId = run.map(app.accountId), run.localAccountIds.contains(accountId) else { return nil }
            return BackupPushAppDTO(accountId: accountId, appId: app.appId)
        }
    }

    // MARK: - Authenticator

    private func restoreAuthenticator(_ codes: [BackupAuthenticatorAccountDTO], run: inout Run) -> Bool {
        guard !codes.isEmpty else { return true }
        let accounts = codes.map { code in
            AuthenticatorAccount(
                id: code.id,
                issuer: code.issuer,
                accountName: code.accountName,
                secret: code.secret,
                algorithm: code.algorithm,
                digits: code.digits,
                period: code.period,
                sortOrder: code.sortOrder,
                linkedAccountId: code.linkedAccountId.flatMap { run.map($0) },
                createdAt: code.createdAt
            )
        }
        do {
            try authenticatorStore.save(accounts)
            run.writes += 1
            return true
        } catch {
            Log.print.error("[Backup] Authenticator codes not saved: \(error.localizedDescription, privacy: .public)")
            run.storageFailures += 1
            return false
        }
    }

    // MARK: - Profile

    /// Writes the profile and its analytics user property. Not an item of
    /// the report (never counted, never "failed").
    private func restoreProfile(_ profile: OnboardingProfile?, run: inout Run) {
        guard let profile else { return }
        preferences.set(profile.rawValue, forKey: OnboardingProfile.storageKey)
        userProperties?.setUserProperties([.userProfile: profile.rawValue])
        run.report.restoredProfile = profile.rawValue
    }

    // MARK: - Preferences

    private func restorePreferences(_ section: BackupPreferencesDTO, run: inout Run) async -> Bool {
        if let value = section.preReviewChecklistEnabled { preferences.set(value, forKey: AppSetting.preReviewChecklistEnabled.rawValue) }
        // Owned by the analytics service (the opt-out event is never skipped).
        if let value = section.analyticsEnabled { analytics.setEnabled(value) }
        if let value = section.appLockEnabled {
            if value, !deviceAuthentication.canAuthenticate {
                run.report.appLockNotApplied = true
            } else {
                preferences.set(value, forKey: AppLockPreferences.Key.isEnabled)
                run.report.turnedOnAppLock = value
            }
        }
        if let value = section.appLockInterval { preferences.set(value, forKey: AppLockPreferences.Key.interval) }
        if let value = section.authenticatorHideCodes { preferences.set(value, forKey: AuthenticatorPreferences.Key.hideCodes) }
        if let value = section.authenticatorGroupByLinkedAccount { preferences.set(value, forKey: AuthenticatorPreferences.Key.groupByLinkedAccount) }
        if let value = section.networkAuditRetentionDays { preferences.set(value, forKey: NetworkAuditSettings.Key.retention) }
        if let value = section.networkAuditFullBodies { preferences.set(value, forKey: NetworkAuditSettings.Key.fullBodies) }
        run.writes += 1

        var succeeded = true
        for template in section.replyTemplates {
            guard let accountId = run.map(template.accountId), run.localAccountIds.contains(accountId) else { continue }
            let model = ReplyTemplateModel(id: template.id, accountId: accountId, title: template.title, body: template.body,
                                           createdAt: template.createdAt, updatedAt: template.updatedAt)
            do {
                try await storage.save(model, id: model.id)
                run.writes += 1
            } catch {
                run.storageFailures += 1
                succeeded = false
            }
        }
        return succeeded
    }
}

// MARK: - Restored accounts

/// When each account came from a backup (`backup.restoredAccounts`), for the
/// "From backup" badge of the account detail (plan §7, 7 days). Not a model
/// field: a new `AccountOrigin` would change what the account can do.
@MainActor
protocol BackupRestoredAccountsStoring {
    func record(accountId: String)
    func restoredAt(accountId: String) -> Date?
}

@MainActor
struct BackupRestoredAccountsStore: BackupRestoredAccountsStoring {
    static let key = "backup.restoredAccounts"

    private let preferences: KeyStorable
    private let now: () -> Date

    init(preferences: KeyStorable = UserDefaultsStorable(), now: @escaping () -> Date = Date.init) {
        self.preferences = preferences
        self.now = now
    }

    func record(accountId: String) {
        var dates: [String: Date] = preferences.object(forKey: Self.key) ?? [:]
        dates[accountId] = now()
        preferences.setObject(dates, forKey: Self.key)
    }

    func restoredAt(accountId: String) -> Date? {
        let dates: [String: Date]? = preferences.object(forKey: Self.key)
        return dates?[accountId]
    }
}

extension BackupRestoredAccountsStoring {
    /// How long the account detail shows "From backup".
    static var badgeLifetime: TimeInterval { 7 * 24 * 3600 }

    /// The account came from a backup less than 7 days before `now`.
    func isRecentlyRestored(accountId: String, now: Date) -> Bool {
        guard let date = restoredAt(accountId: accountId) else { return false }
        let age = now.timeIntervalSince(date)
        return age >= 0 && age < Self.badgeLifetime
    }
}

// MARK: - Live

extension BackupRestorer {

    /// The restorer over the app's real stores.
    static func live(
        storage: PersistentStorable = SwiftDataStorable.shared,
        keychain: KeyStorable = KeychainStorable.shared
    ) -> any BackupRestoring {
        var storage = storage
        #if DEBUG
        if FakeBackupScenario.current == .itemFailure {
            storage = FakeFailingAccountStorage(base: storage)
        }
        #endif
        let restorer = BackupRestorer(
            storage: storage,
            keychain: keychain,
            preferences: UserDefaultsStorable(),
            collapseStore: AccountGroupCollapseStore(defaults: UserDefaultsStorable.sharedDefaults),
            iconStore: StackProjectIconFileStore.shared,
            authenticatorStore: AuthenticatorStore.shared,
            deviceAuthentication: AppLockController.shared.authenticator,
            analytics: AnalyticsService.shared,
            pendingAppFlags: BackupPendingAppFlagsStore(storage: storage),
            pushReconnector: BackupPushReconnector.live,
            restoredAccounts: BackupRestoredAccountsStore(),
            userProperties: AnalyticsService.shared
        )
        #if DEBUG
        if FakeBackupScenario.current == .restoreFailure {
            return FakeBackupRestorer(base: restorer)
        }
        if FakeBackupPushState.current != nil {
            return FakeBackupPushRestorer(base: restorer)
        }
        #endif
        return restorer
    }
}
