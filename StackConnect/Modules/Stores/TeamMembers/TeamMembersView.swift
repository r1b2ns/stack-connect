import SwiftUI

// MARK: - Factory

@MainActor
struct TeamMembersViewFactory {
    /// - Parameter app: narrows the team to the members who reach the app.
    static func build(account: AccountModel, app: StoreApp?) -> some View {
        TeamMembersEntry(account: account, app: app)
    }
}

private struct TeamMembersEntry: View {
    @StateObject private var viewModel: StoreSectionViewModel<TeamMember>

    init(account: AccountModel, app: StoreApp?) {
        _viewModel = StateObject(wrappedValue: StoreSectionViewModels.team(account: account, app: app))
    }

    var body: some View {
        TeamMembersView(viewModel: viewModel)
    }
}

// MARK: - View

/// The users of a store account, whatever the store. Invites and edits stay
/// in the store's own users screen ("Manage Users").
struct TeamMembersView<ViewModel: StoreSectionViewModelProtocol>: View where ViewModel.Record == TeamMember {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var homeCoordinator: HomeCoordinator

    private var account: AccountModel { viewModel.uiState.account }

    var body: some View {
        Group {
            if viewModel.uiState.needsDeveloperId {
                buildDeveloperIdPrompt()
                    .navigationTitle(String(localized: "Team", comment: "Stores app menu: the account's users who reach the app."))
                    .trackScreen(.teamMembers)
            } else {
                StoreSectionScreen(
                    viewModel: viewModel,
                    screen: .teamMembers,
                    title: String(localized: "Team", comment: "Stores app menu: the account's users who reach the app."),
                    emptyTitle: String(localized: "No Users"),
                    emptyIcon: "person.3",
                    emptyMessage: String(localized: "No users reach this app.", comment: "Stores team screen empty state.")
                ) {
                    Section {
                        ForEach(visibleMembers) { member in
                            StackTrackedButton(.teamMember, on: .teamMembers) {
                                homeCoordinator.push(.teamMemberDetail(member: member, account: account))
                            } label: {
                                TeamMemberRow(member: member)
                            }
                            .foregroundStyle(.primary)
                        }
                    }
                }
                .searchable(text: $viewModel.uiState.searchQuery, prompt: String(localized: "Search by name or email"))
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                StackTrackedButton(.manageUsers, on: .teamMembers) {
                    homeCoordinator.push(.storeUsers(account))
                } label: {
                    Image(systemName: "person.crop.circle.badge.plus")
                }
                .accessibilityLabel(String(localized: "Manage Users", comment: "Stores team toolbar: opens the store's own users screen (invite, edit)."))
            }
        }
    }

    private var visibleMembers: [TeamMember] {
        let query = viewModel.uiState.searchQuery.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return viewModel.uiState.records }
        return viewModel.uiState.records.filter {
            $0.displayName.lowercased().contains(query) || ($0.email ?? "").lowercased().contains(query)
        }
    }

    /// Google Play needs the developer account ID to list users; it is set
    /// in the store's own users screen, as before.
    private func buildDeveloperIdPrompt() -> some View {
        ContentUnavailableView {
            Label(String(localized: "Developer ID Needed", comment: "Stores team screen on Google Play without a developer ID."), systemImage: "person.badge.key")
        } description: {
            Text("Google Play lists users only with the developer account ID. Add it to see the team.", comment: "Stores team screen on Google Play without a developer ID.")
        } actions: {
            StackTrackedButton(String(localized: "Add Developer ID", comment: "Stores team screen: opens the Google Play users screen to enter the developer ID."), button: .addDeveloperId, on: .teamMembers) {
                homeCoordinator.push(.storeUsers(account))
            }
            .buttonStyle(.borderedProminent)
        }
    }
}

struct TeamMemberRow: View {
    let member: TeamMember

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(member.displayName)
                        .font(.body)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    if member.state != .active {
                        StackCapsuleBadge(title: member.state.displayName, color: member.state.color)
                    }
                }
                if let email = member.email, email != member.displayName {
                    Text(email)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let roles = TeamMemberText.roles(member.roles) {
                    Text(roles)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
    }
}

enum TeamMemberText {
    static func roles(_ roles: [TeamRole]) -> String? {
        let names = roles.filter { $0 != .unknown }.map(\.displayName)
        return names.isEmpty ? nil : names.joined(separator: ", ")
    }

    /// "All Apps" / "3 apps".
    static func access(_ access: AppAccess) -> String {
        switch access {
        case .all: return String(localized: "All Apps")
        case .apps(let ids): return String(localized: "\(ids.count) apps", comment: "Stores team member: how many apps the member reaches.")
        }
    }
}

// MARK: - Detail

@MainActor
struct TeamMemberDetailViewFactory {
    static func build(member: TeamMember, account: AccountModel) -> some View {
        TeamMemberDetailView(member: member, account: account)
    }
}

/// One member, read-only. "Edit Access" opens the store's own user screen.
struct TeamMemberDetailView: View {

    let member: TeamMember
    let account: AccountModel
    @EnvironmentObject private var homeCoordinator: HomeCoordinator

    var body: some View {
        List {
            Section {
                StoreDetailRow(title: String(localized: "Name"), value: member.name)
                StoreDetailRow(title: String(localized: "Email"), value: member.email)
                LabeledContent(String(localized: "Status")) {
                    StackCapsuleBadge(title: member.state.displayName, color: member.state.color)
                }
                StoreDetailRow(title: String(localized: "Access", comment: "Stores team member detail: which apps the member reaches."), value: TeamMemberText.access(member.appAccess))
                StoreDetailRow(title: String(localized: "Expires", comment: "Stores team member detail: when the invitation or access ends."), value: member.expirationDate?.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: .app)))
            }

            if !member.roles.isEmpty {
                Section {
                    ForEach(member.roles.filter { $0 != .unknown }, id: \.self) { role in
                        Text(role.displayName)
                    }
                } header: {
                    Text("Roles")
                }
            }

            buildStoreSection()

            if account.canEdit(.users), let route = editRoute {
                Section {
                    StackTrackedButton(.editMember, on: .teamMemberDetail) {
                        homeCoordinator.push(route)
                    } label: {
                        Label(String(localized: "Edit Access", comment: "Stores team member detail: opens the store's own user screen."), systemImage: "pencil")
                    }
                }
            }
        }
        .navigationTitle(member.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .trackScreen(.teamMemberDetail)
    }

    /// The store's own words: raw roles or permissions.
    @ViewBuilder
    private func buildStoreSection() -> some View {
        switch member.details {
        case .appStore(let details):
            if !details.rawRoles.isEmpty {
                Section {
                    ForEach(details.rawRoles, id: \.self) { role in
                        Text(UserModel.formatRole(role))
                    }
                    StoreDetailRow(title: String(localized: "Access to Certificates, Identifiers & Profiles"), value: details.provisioningAllowed ? String(localized: "Yes") : String(localized: "No"))
                } header: {
                    Text(verbatim: ServiceRegistry.descriptor(for: .apple).displayName)
                }
            }
        case .googlePlay(let details):
            Section {
                ForEach(details.developerAccountPermissions, id: \.self) { permission in
                    Text(permission)
                        .font(.caption)
                }
                ForEach(details.grants, id: \.packageName) { grant in
                    LabeledContent(grant.packageName, value: String(grant.appLevelPermissions.count))
                }
            } header: {
                Text(verbatim: ServiceRegistry.descriptor(for: .googlePlay).displayName)
            }
        case nil:
            EmptyView()
        }
    }

    /// App Store Connect: the user (or invitation) screen. Google Play: the
    /// user's permissions screen.
    private var editRoute: HomeRoute? {
        switch member.origin.provider {
        case .apple: return .userDetail(user: UserModel(store: member), account: account)
        case .googlePlay: return .googlePlayUserDetail(user: GooglePlayUserModel(store: member), account: account)
        case .firebase, .github, .gitlab, .azureDevOps: return nil
        }
    }
}
