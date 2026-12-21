import SwiftUI

// MARK: - Welcome

/// One of the three welcome pages: what StackConnect is, security, who it is for.
struct OnboardingWelcomePageView: View {

    let page: Int
    /// The store and analytics services new accounts may be added to.
    let serviceNames: [String]
    /// The code hosts new accounts may be added to.
    let codeHostNames: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            StackIconTile(systemName: systemImage, color: tint, size: 88, font: .system(size: 44, weight: .medium))
                .accessibilityHidden(true)
            StackStepHeader(eyebrow: OnboardingFlowCopy.welcomeEyebrow(page: page), eyebrowColor: tint,
                            title: title, message: message, isProminent: true)
            if !bullets.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(bullets, id: \.self) { bullet in
                        StackBulletRow(text: bullet, color: tint)
                    }
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 16)
    }

    private var systemImage: String {
        switch page {
        case 1:  return "square.stack.3d.up.fill"
        case 2:  return "checkmark.shield.fill"
        default: return "person.2.fill"
        }
    }

    private var tint: Color {
        switch page {
        case 1:  return .blue
        case 2:  return .green
        default: return .purple
        }
    }

    private var title: String {
        switch page {
        case 1:  return OnboardingFlowCopy.welcomeTitle
        case 2:  return OnboardingFlowCopy.securityTitle
        default: return OnboardingFlowCopy.audienceTitle
        }
    }

    private var message: String {
        switch page {
        case 1:  return OnboardingFlowCopy.welcomeMessage(hasCodeHosts: !codeHostNames.isEmpty)
        case 2:  return OnboardingFlowCopy.securityMessage
        default: return OnboardingFlowCopy.audienceMessage
        }
    }

    private var bullets: [String] {
        switch page {
        case 1:
            var bullets = [serviceNames.formatted(.list(type: .and))]
            if !codeHostNames.isEmpty { bullets.append(codeHostNames.formatted(.list(type: .and))) }
            bullets.append(OnboardingFlowCopy.welcomeHomeBullet)
            return bullets
        case 2:
            return [OnboardingFlowCopy.securityAuditBullet, OnboardingFlowCopy.securityOpenSourceBullet, OnboardingFlowCopy.securityAnalyticsBullet]
        default:
            return []
        }
    }
}

// MARK: - Profile

/// "What do you do?": a two-column grid of profiles.
struct OnboardingProfileStepView: View {

    let selection: OnboardingProfile?
    let onSelect: (OnboardingProfile) -> Void

    private let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            StackStepHeader(title: OnboardingFlowCopy.profileTitle, message: OnboardingFlowCopy.profileMessage)
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(OnboardingProfile.allCases) { profile in
                    StackSelectableTile(title: profile.title, subtitle: profile.blurb, systemImage: profile.systemImage,
                                        isSelected: selection == profile) {
                        onSelect(profile)
                    }
                    .accessibilityIdentifier("onboarding.profile.\(profile.rawValue)")
                }
            }
        }
    }
}

// MARK: - Connect

/// A connect loop: the accounts restored from a backup ("From backup · N")
/// and those connected so far (Syncing → Synced), then the providers, each
/// opening the account wizard preset to it.
struct OnboardingConnectStepView: View {

    let category: AccountCategory
    let eyebrow: String
    /// Restored from a backup during the onboarding.
    var importedAccounts: [OnboardingAccountRow] = []
    /// Connected here.
    let accounts: [OnboardingAccountRow]
    let providers: [ProviderType]
    let onConnect: (ProviderType) -> Void
    /// Runs a failed first sync again (account id).
    let onRetry: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            StackStepHeader(eyebrow: eyebrow, title: title, message: message)

            if !importedAccounts.isEmpty {
                StackCardSection(title: OnboardingFlowCopy.fromBackup(count: importedAccounts.count)) {
                    ForEach(Array(importedAccounts.enumerated()), id: \.element.id) { index, account in
                        if index > 0 { StackCardDivider() }
                        buildAccountRow(account)
                    }
                }
                .accessibilityIdentifier("onboarding.connect.fromBackup")
            }

            if !accounts.isEmpty {
                StackCardSection {
                    ForEach(Array(accounts.enumerated()), id: \.element.id) { index, account in
                        if index > 0 { StackCardDivider() }
                        buildAccountRow(account)
                    }
                }
            }

            StackCardSection(title: hasAccounts ? OnboardingFlowCopy.addAnother : OnboardingFlowCopy.chooseProvider) {
                ForEach(Array(providers.enumerated()), id: \.element) { index, provider in
                    if index > 0 { StackCardDivider() }
                    buildProviderRow(provider)
                }
            }
        }
    }

    private var hasAccounts: Bool { !accounts.isEmpty || !importedAccounts.isEmpty }

    private var title: String {
        // With restored accounts the loop keeps its title (prototype `OnbConnect`).
        if !importedAccounts.isEmpty || accounts.isEmpty { return OnboardingFlowCopy.connectTitle(category) }
        return OnboardingFlowCopy.addAnotherTitle
    }

    private var message: String {
        if !importedAccounts.isEmpty { return OnboardingFlowCopy.connectFromBackupMessage }
        return accounts.isEmpty ? OnboardingFlowCopy.connectMessage(category) : OnboardingFlowCopy.addAnotherMessage(count: accounts.count)
    }

    private func buildAccountRow(_ account: OnboardingAccountRow) -> some View {
        HStack(spacing: 12) {
            StackIconTile(systemName: account.provider.iconName, color: account.provider.color, size: 34)
                .accessibilityHidden(true)
            Text(account.name)
                .font(.body)
                .lineLimit(1)
            Spacer(minLength: 8)
            StackSyncStatusLabel(status: account.syncStatus, syncingTitle: OnboardingFlowCopy.syncing,
                                 syncedTitle: OnboardingFlowCopy.synced, failedTitle: OnboardingFlowCopy.syncFailed,
                                 retryTitle: OnboardingFlowCopy.retrySync, onRetry: { onRetry(account.id) })
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func buildProviderRow(_ provider: ProviderType) -> some View {
        Button {
            onConnect(provider)
        } label: {
            HStack(spacing: 12) {
                StackIconTile(systemName: provider.iconName, color: provider.color, size: 34)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(provider.displayName)
                        .font(.body)
                        .foregroundStyle(.primary)
                    Text(provider.onboardingHint)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("onboarding.connect.\(provider.rawValue)")
    }
}

// MARK: - Projects intro

/// What a project is, with an example.
struct OnboardingProjectsIntroView: View {

    let hasAccounts: Bool
    let hasGooglePlay: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            StackIconTile(systemName: "folder.fill", color: .orange, size: 72, font: .system(size: 36, weight: .medium))
                .accessibilityHidden(true)
            StackStepHeader(title: OnboardingFlowCopy.projectsTitle,
                            message: OnboardingFlowCopy.projectsMessage(hasGooglePlay: hasGooglePlay))
            StackCardSection {
                VStack(alignment: .leading, spacing: 10) {
                    Text(OnboardingFlowCopy.projectsExampleTitle)
                        .font(.headline)
                    StackFlowLayout(spacing: 6, lineSpacing: 6) {
                        StackTagChip(title: OnboardingFlowCopy.exampleIOSApp)
                        if hasGooglePlay {
                            StackTagChip(title: OnboardingFlowCopy.exampleAndroidApp)
                        }
                        StackTagChip(title: OnboardingFlowCopy.exampleFirebaseProject)
                        StackTagChip(title: OnboardingFlowCopy.exampleRepositories)
                    }
                }
                .padding(14)
            }
            if !hasAccounts {
                Text(OnboardingFlowCopy.projectsNeedAccount)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.top, 8)
    }
}

// MARK: - Restored projects

/// Projects after a backup restore: "Your projects are back", with them.
struct OnboardingRestoredProjectsView: View {

    let projects: [OnboardingCreatedProject]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            StackIconTile(systemName: "folder.fill", color: .orange, size: 72, font: .system(size: 36, weight: .medium))
                .accessibilityHidden(true)
            StackStepHeader(title: OnboardingFlowCopy.projectsBackTitle, message: OnboardingFlowCopy.projectsBackMessage)
            StackCardSection(title: OnboardingFlowCopy.fromBackup(count: projects.count)) {
                ForEach(Array(projects.enumerated()), id: \.element.id) { index, project in
                    if index > 0 { StackCardDivider() }
                    HStack(spacing: 12) {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(project.color.color)
                            .frame(width: 30, height: 30)
                            .accessibilityHidden(true)
                        Text(project.name)
                            .font(.body)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text(StackProjectCopy.itemCount(project.itemCount))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .accessibilityElement(children: .combine)
                }
            }
            .accessibilityIdentifier("onboarding.projects.restored")
        }
        .padding(.top, 8)
    }
}

// MARK: - App lock

/// The last step: lock StackConnect behind Face ID (Touch ID, Optic ID or
/// the passcode, as the device offers). The buttons are the action bar's.
struct OnboardingAppLockStepView: View {

    let biometry: AppLockBiometry
    let eyebrow: String
    /// Turned on: the confirmation shows until the Home opens.
    let isEnabled: Bool
    /// The last prompt was cancelled or failed.
    let message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            StackIconTile(systemName: biometry.symbolName, color: .green, size: 88, font: .system(size: 44, weight: .medium))
                .accessibilityHidden(true)
            StackStepHeader(eyebrow: eyebrow, eyebrowColor: .green, title: OnboardingFlowCopy.appLockTitle(biometry),
                            message: OnboardingFlowCopy.appLockMessage(biometry), isProminent: true)
            if isEnabled {
                Label(OnboardingFlowCopy.appLockEnabled, systemImage: "checkmark.circle.fill")
                    .font(.headline)
                    .foregroundStyle(.green)
                    .transition(.opacity)
                    .accessibilityIdentifier("onboarding.appLock.enabled")
            } else if let message {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .accessibilityIdentifier("onboarding.appLock.message")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 16)
        .animation(.default, value: isEnabled)
    }
}
