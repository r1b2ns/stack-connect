import SwiftUI

// MARK: - Configure

/// "Choose what sends alerts": the project's repositories (with My runs /
/// All runs), its App Store Connect apps, revenue alerts and a Google Play
/// note. The profile only picked what starts on.
struct PushOnboardingConfigureView: View {

    let items: PushSetupItems?
    let selection: PushSetupSelection
    let notificationsOff: Bool
    let isEnabled: Bool
    let onToggleRepository: (String) -> Void
    let onToggleApp: (String) -> Void
    let onToggleRevenue: (PushRevenueAlertKind) -> Void
    let onRunsScope: (CIPushScope) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            StackStepHeader(eyebrow: PushOnboardingCopy.configureEyebrow, eyebrowColor: .pushOnboardingPurple,
                            title: PushOnboardingCopy.configureTitle,
                            message: PushOnboardingCopy.configureMessage(projectName: items?.projectName))
            if notificationsOff {
                StackNoteBox(text: PushOnboardingCopy.notificationsOff, systemImage: "bell.slash.fill")
                    .accessibilityIdentifier("pushOnboarding.configure.notificationsOff")
            }
            if let items {
                if items.isEmpty {
                    StackNoteBox(text: PushOnboardingCopy.nothingToSetUp, systemImage: "info.circle.fill", tint: .blue)
                        .accessibilityIdentifier("pushOnboarding.configure.empty")
                }
                if !items.repositories.isEmpty { buildRepositories(items.repositories) }
                if !items.apps.isEmpty { buildApps(items.apps) }
                if let app = items.revenueApp { buildRevenue(app) }
                if let play = items.googlePlayApps.first {
                    StackCardSection(title: PushOnboardingCopy.googlePlayHeader(app: play)) {
                        Text(PushOnboardingCopy.googlePlayNote)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(14)
                    }
                    .accessibilityIdentifier("pushOnboarding.configure.googlePlay")
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 120)
                    .accessibilityIdentifier("pushOnboarding.configure.loading")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .disabled(!isEnabled)
    }

    private func buildRepositories(_ repositories: [PushSetupRepository]) -> some View {
        let hosts = Array(Set(repositories.map(\.host))).sorted { $0.rawValue < $1.rawValue }.map(\.displayName)
        let accounts = Set(repositories.map(\.accountName))
        return StackCardSection(title: PushOnboardingCopy.repositoriesHeader(hosts: hosts, account: accounts.count == 1 ? accounts.first : nil)) {
            Picker(PushOnboardingCopy.myRuns, selection: Binding(get: { selection.runsScope }, set: { onRunsScope($0) })) {
                Text(PushOnboardingCopy.myRuns).tag(CIPushScope.mine)
                Text(PushOnboardingCopy.allRuns).tag(CIPushScope.all)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 4)
            .accessibilityIdentifier("pushOnboarding.configure.runsMode")
            ForEach(Array(repositories.enumerated()), id: \.element.id) { index, repository in
                if index > 0 { StackCardDivider() }
                PushOnboardingToggleRow(title: repository.fullPath, detail: PushOnboardingCopy.repositoryDetail,
                                        isOn: selection.repositoryIds.contains(repository.id),
                                        identifier: "pushOnboarding.configure.repo.\(repository.fullPath)") {
                    onToggleRepository(repository.id)
                }
            }
        }
    }

    private func buildApps(_ apps: [PushSetupApp]) -> some View {
        let accounts = Set(apps.map(\.accountName))
        return StackCardSection(title: PushOnboardingCopy.appsHeader(account: accounts.count == 1 ? accounts.first : nil)) {
            ForEach(Array(apps.enumerated()), id: \.element.id) { index, app in
                if index > 0 { StackCardDivider() }
                PushOnboardingToggleRow(title: app.name, detail: PushOnboardingCopy.appDetail,
                                        isOn: selection.appIds.contains(app.id),
                                        identifier: "pushOnboarding.configure.app.\(app.name)") {
                    onToggleApp(app.id)
                }
            }
        }
    }

    private func buildRevenue(_ app: PushSetupApp) -> some View {
        StackCardSection(title: PushOnboardingCopy.revenueHeader(app: app.name)) {
            ForEach(Array(PushRevenueAlertKind.allCases.enumerated()), id: \.element) { index, kind in
                if index > 0 { StackCardDivider() }
                PushOnboardingToggleRow(title: kind.title, detail: nil, isOn: selection.revenueKinds.contains(kind),
                                        identifier: "pushOnboarding.configure.revenue.\(kind.rawValue)") {
                    onToggleRevenue(kind)
                }
            }
        }
    }
}

/// `title / detail ——— [toggle]`, the toggle reported to the caller.
struct PushOnboardingToggleRow: View {

    let title: String
    let detail: String?
    let isOn: Bool
    let identifier: String
    let onToggle: () -> Void

    var body: some View {
        Toggle(isOn: Binding(get: { isOn }, set: { _ in onToggle() })) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.body)
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .tint(.green)
        .padding(.horizontal, 14)
        .frame(minHeight: 52)
        .accessibilityIdentifier(identifier)
    }
}

// MARK: - Applying

/// "Setting up your alerts": each task with its state; a failed one says why.
struct PushOnboardingApplyingView: View {

    let rows: [PushSetupTaskRow]
    let failedCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            StackStepHeader(title: PushOnboardingCopy.applyingTitle, message: PushOnboardingCopy.applyingMessage)
            StackCardSection {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    if index > 0 { StackCardDivider() }
                    StackProgressStepRow(title: row.task.title, detail: row.message, state: row.state,
                                         stateDescription: PushOnboardingCopy.taskState(row.state))
                        .padding(.horizontal, 14)
                        .accessibilityIdentifier("pushOnboarding.task.\(row.task.kind).\(index)")
                }
            }
            if failedCount > 0 {
                StackNoteBox(text: PushOnboardingCopy.failedCount(failedCount))
                    .accessibilityIdentifier("pushOnboarding.applying.failed")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 24)
    }
}

// MARK: - Done

/// "Your alerts are on", with what sends them.
struct PushOnboardingDoneView: View {

    /// `nil`: still loading what is set up.
    let summary: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 64))
                .foregroundStyle(.green)
                .accessibilityHidden(true)
            if let summary {
                StackStepHeader(title: PushOnboardingCopy.doneTitle, message: PushOnboardingCopy.doneMessage(summary: summary))
                    .accessibilityIdentifier("pushOnboarding.done.summary")
            } else {
                StackStepHeader(title: PushOnboardingCopy.doneTitle)
                ProgressView()
                    .accessibilityIdentifier("pushOnboarding.done.loading")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 64)
    }
}
