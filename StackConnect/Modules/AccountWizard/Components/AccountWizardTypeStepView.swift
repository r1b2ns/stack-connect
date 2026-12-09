import SwiftUI

// MARK: - Type step

/// Step 1: the stores new accounts may be added to (Google Play only while
/// `googlePlayAccounts` is ON), the code hosts in a "Code" section (each only
/// while its own flag is ON), then "Other ways" with the import.
struct AccountWizardTypeStepView: View {

    let config: AccountWizardConfig
    let onChoose: (AccountWizardKind) -> Void

    var body: some View {
        Section {
            ForEach(config.serviceKinds) { kind in
                buildRow(kind)
            }
        }

        if !config.codeKinds.isEmpty {
            Section {
                ForEach(config.codeKinds) { kind in
                    buildRow(kind)
                }
            } header: {
                Text(AccountCategory.code.groupTitle ?? "")
            }
        }

        if let importKind = config.importKind {
            Section {
                buildRow(importKind, showsMethods: false)
            } header: {
                Text("Other Ways", comment: "Account wizard, Type step: section with the import of a .scexport file.")
            }
        }
    }

    private func buildRow(_ kind: AccountWizardKindConfig, showsMethods: Bool = true) -> some View {
        Button {
            onChoose(kind.kind)
        } label: {
            HStack(spacing: 12) {
                StackIconTile(
                    systemName: AccountWizardCopy.systemImage(of: kind.kind),
                    color: kind.kind.provider?.color ?? .gray,
                    size: 36
                )
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(AccountWizardCopy.title(of: kind.kind))
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(AccountWizardCopy.subtitle(of: kind.kind))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if showsMethods {
                        Text(AccountWizardCopy.methodsLabel(of: kind))
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.footnote)
                    .fontWeight(.semibold)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // UI tests: `accountWizard.kind.apple`, `….firebase`, `….importFile`.
        .accessibilityIdentifier("accountWizard.kind.\(kind.kind.id)")
    }
}

// MARK: - Method step

/// Step 2 (only with more than one method). Neutral glyphs: the email and
/// password method never shows the Apple logo, and no card gets a
/// "Recommended" badge.
///
/// - Flag `appleIdSignIn` OFF: every method is an equal card in its own
///   section (App Store Connect: Team API Key, Individual API Key).
/// - Flag ON, App Store Connect: email and password first, in its own
///   section, as the same card as the key rows (same white background, tile
///   and title font) plus a plain "About 1 minute" fact; then one "API Key"
///   section with both key kinds as rows and a footer saying what keys offer
///   (plan `account-connection-conversion.md` §2.1). Emphasis comes from
///   position only.
struct AccountWizardMethodStepView: View {

    let kind: AccountWizardKindConfig
    let selected: AccountWizardMethod?
    let onChoose: (AccountWizardMethod) -> Void

    var body: some View {
        if let provider = kind.kind.provider {
            if let featured = kind.featuredMethod {
                buildFirst(featured, provider: provider)
                buildApiKeyGroup(provider: provider)
                // Any other method (none today) keeps its equal card.
                ForEach(kind.methods.filter { $0 != featured && $0.appleKeyType == nil }) { method in
                    buildEqualCard(method, provider: provider)
                }
            } else {
                ForEach(kind.methods) { method in
                    buildEqualCard(method, provider: provider)
                }
            }
        }
    }

    // MARK: Equal cards (flag OFF, and every other store)

    @ViewBuilder
    private func buildEqualCard(_ method: AccountWizardMethod, provider: ProviderType) -> some View {
        if let card = AccountWizardCopy.methodCard(of: method, provider: provider) {
            Section {
                buildButton(method) {
                    StackOptionCard(
                        systemImage: card.systemImage,
                        tint: provider.color,
                        title: card.title,
                        message: card.message
                    )
                }
            }
        }
    }

    // MARK: First method + API Key group (flag ON)

    /// The method on top (email and password): its own section, the regular
    /// card, plus its fact line.
    @ViewBuilder
    private func buildFirst(_ method: AccountWizardMethod, provider: ProviderType) -> some View {
        if let card = AccountWizardCopy.methodCard(of: method, provider: provider) {
            Section {
                buildButton(method) {
                    StackOptionCard(
                        systemImage: card.systemImage,
                        tint: provider.color,
                        title: card.title,
                        message: card.message,
                        fact: AccountWizardCopy.methodFact(of: method)
                    )
                }
            }
        }
    }

    @ViewBuilder
    private func buildApiKeyGroup(provider: ProviderType) -> some View {
        let keys = kind.apiKeyMethods
        if !keys.isEmpty {
            Section {
                ForEach(keys) { method in
                    if let card = AccountWizardCopy.methodCard(of: method, provider: provider) {
                        buildButton(method) {
                            StackOptionCard(
                                systemImage: card.systemImage,
                                tint: provider.color,
                                title: card.title,
                                message: card.message
                            )
                        }
                    }
                }
            } header: {
                Text(AccountWizardCopy.apiKeyGroupHeader)
            } footer: {
                Text(AccountWizardCopy.apiKeyGroupFooter)
            }
        }
    }

    // MARK: Button

    private func buildButton<Label: View>(_ method: AccountWizardMethod, @ViewBuilder label: () -> Label) -> some View {
        Button {
            onChoose(method)
        } label: {
            label()
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected == method ? .isSelected : [])
        // UI tests: `accountWizard.method.teamApiKey`, ….
        .accessibilityIdentifier("accountWizard.method.\(method.rawValue)")
    }
}

// MARK: - How It Works

/// The credentials explainer (PR #109, flag `accountConnectionGuide`): how
/// StackConnect handles the credentials, and the guide again.
struct AccountWizardHowItWorksSection: View {

    let onOpen: () -> Void

    var body: some View {
        Section {
            Button(action: onOpen) {
                StackListRow(
                    icon: "lock.shield.fill",
                    iconColor: .blue,
                    title: String(localized: "How It Works"),
                    subtitle: String(localized: "How StackConnect handles your credentials",
                                     comment: "Add Account: subtitle of the entry that opens the connection guide.")
                )
            }
            .foregroundStyle(.primary)
            .accessibilityLabel(Text("How It Works"))
            .accessibilityHint(Text("How StackConnect handles your credentials"))
        }
    }
}
