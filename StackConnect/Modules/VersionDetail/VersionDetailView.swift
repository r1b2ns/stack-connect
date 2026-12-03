import SwiftUI

// MARK: - Factory

@MainActor
struct VersionDetailViewFactory {
    static func build(version: AppStoreVersionModel, account: AccountModel) -> some View {
        VersionDetailEntry(version: version, account: account)
    }
}

// MARK: - Entry

private struct VersionDetailEntry: View {
    let version: AppStoreVersionModel
    let account: AccountModel

    @StateObject private var coordinator = VersionDetailCoordinator()
    @StateObject private var viewModel: VersionDetailViewModel

    init(version: AppStoreVersionModel, account: AccountModel) {
        self.version = version
        self.account = account
        _viewModel = StateObject(wrappedValue: VersionDetailViewModel(version: version, account: account))
    }

    var body: some View {
        VersionDetailView(viewModel: viewModel)
            .environmentObject(coordinator)
    }
}

// MARK: - View

struct VersionDetailView<ViewModel: VersionDetailViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var homeCoordinator: HomeCoordinator
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var showBuildBlockedAlert = false
    @State private var showPermissionDenied = false
    @State private var permissionDeniedMessage = ""

    private var account: AccountModel { viewModel.uiState.account }

    private var isMetadataEditable: Bool {
        guard let state = viewModel.uiState.version.appStoreState else { return false }
        return [.prepareForSubmission, .rejected, .developerRejected, .waitingForReview, .readyForReview, .invalidBinary].contains(state)
    }

    /// Metadata editable by state AND user has version.edit permission
    private var canEditMetadata: Bool {
        isMetadataEditable && account.canEdit(.version)
    }

    /// Regular width (iPad detail column, Mac window) lays the screen out as a
    /// card grid with the actions in the toolbar; compact keeps the iPhone List
    /// and bottom action bar.
    private var isRegular: Bool {
        horizontalSizeClass == .regular
    }

    var body: some View {
        Group {
            if viewModel.uiState.isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if isRegular {
                VersionDetailRegularContent(
                    viewModel: viewModel,
                    canEditMetadata: canEditMetadata,
                    onBuild: handleBuildTap,
                    onScreenshots: handlePreviewTap,
                    onAppReviewInfo: handleAppReviewInfoTap,
                    onReleaseOptions: handleReleaseOptionsTap,
                    onPhasedRelease: handlePhasedReleaseTap
                )
            } else {
                List {
                    buildHeaderSection()
                    buildBuildAndMediaSection()
                    buildTextContentSection()
                    buildMetadataSection()
                    buildActionsSection()
                }
                .foregroundStyle(.primary)
            }
        }
        .navigationTitle(viewModel.uiState.version.versionString ?? "Version")
        .trackScreen(.versionDetail)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await viewModel.pullToRefresh() }
        .task { await viewModel.refresh() }
        .sheet(isPresented: $viewModel.uiState.showPromotionalText) {
            StackTextView(
                title: String(localized: "Promotional Text"),
                text: $viewModel.uiState.editPromotionalText,
                readOnly: !canEditMetadata,
                onSave: { try await viewModel.updatePromotionalText() }
            )
            .trackScreen(.versionPromotionalText)
            .stackFormSheet()
        }
        .sheet(isPresented: $viewModel.uiState.showDescription) {
            StackTextView(
                title: String(localized: "Description"),
                text: $viewModel.uiState.editDescription,
                readOnly: !canEditMetadata,
                onSave: { try await viewModel.updateDescription() }
            )
            .trackScreen(.versionDescription)
            .stackFormSheet()
        }
        .sheet(isPresented: $viewModel.uiState.showWhatsNew) {
            StackTextView(
                title: String(localized: "What's New"),
                text: $viewModel.uiState.editWhatsNew,
                readOnly: !canEditMetadata,
                onSave: { try await viewModel.updateWhatsNew() }
            )
            .trackScreen(.versionWhatsNew)
            .stackFormSheet()
        }
        .sheet(isPresented: localizationPickerBinding) {
            if let field = viewModel.uiState.localizationPickerField {
                LocalizationPickerSheet(
                    field: field,
                    localizations: viewModel.uiState.localizations
                ) { localization in
                    handleLocalizationPick(localization, for: field)
                } onCancel: {
                    viewModel.uiState.localizationPickerField = nil
                }
                .stackFormSheet()
            }
        }
        .sheet(isPresented: $viewModel.uiState.showReleaseSheet) {
            VersionReleaseSheet(viewModel: viewModel)
                .stackFormSheet()
        }
        .sheet(isPresented: $viewModel.uiState.showBuildPicker) {
            BuildPickerSheet(
                title: String(localized: "Select Build"),
                appId: viewModel.uiState.version.appId,
                account: viewModel.uiState.account,
                platform: viewModel.uiState.version.platform,
                assignedBuildIds: Set([viewModel.uiState.currentBuild?.id].compactMap { $0 }),
                builds: viewModel.uiState.availableBuilds,
                isLoading: viewModel.uiState.isLoadingBuilds,
                isBusy: viewModel.uiState.isAttachingBuild
            ) { build in
                Task { await viewModel.attachBuild(build) }
            } onCancel: {
                viewModel.uiState.showBuildPicker = false
            }
            .task { await viewModel.loadAvailableBuilds() }
            .stackFormSheet()
        }
        .sheet(isPresented: $viewModel.uiState.showPhasedReleaseSheet) {
            PhasedReleaseSheet(viewModel: viewModel)
                .stackFormSheet()
        }
        .sheet(isPresented: $viewModel.uiState.showPreSubmitSheet) {
            if let checklist = viewModel.uiState.preSubmitChecklist {
                PreSubmitChecklistSheet(
                    checklist: checklist,
                    isSubmitting: viewModel.uiState.isPerformingAction,
                    onSubmit: { Task { await viewModel.confirmPreSubmit() } },
                    onCancel: { viewModel.uiState.showPreSubmitSheet = false }
                )
                .stackFormSheet()
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !isRegular {
                buildBottomBar()
            }
        }
        .toolbar {
            if isRegular && !viewModel.uiState.isLoading {
                buildRegularToolbar()
            }
        }
        .overlay {
            if viewModel.uiState.isValidatingSubmit {
                buildValidatingOverlay()
            }
        }
        .alert(
            String(localized: "Build Selection"),
            isPresented: $showBuildBlockedAlert
        ) {
            StackTrackedButton(String(localized: "OK"), button: .ok, on: .versionDetail, role: .cancel) {}
        } message: {
            Text(String(localized: "The current version status does not allow changing the build."))
        }
        .alert(
            String(localized: "Permission Denied"),
            isPresented: $showPermissionDenied
        ) {
            StackTrackedButton(String(localized: "OK"), button: .ok, on: .versionDetail, role: .cancel) {}
        } message: {
            Text(permissionDeniedMessage)
        }
        .alert(
            viewModel.uiState.confirmAction?.title ?? "",
            isPresented: Binding(
                get: { viewModel.uiState.confirmAction != nil },
                set: { if !$0 { viewModel.uiState.confirmAction = nil } }
            )
        ) {
            if let action = viewModel.uiState.confirmAction {
                StackTrackedButton(action.confirmLabel, button: action.analyticsConfirmButton, on: .versionDetail, role: action.isDestructive ? .destructive : nil) {
                    Task { await performConfirmedAction(action) }
                }
                StackTrackedButton(String(localized: "Cancel"), button: .cancel, on: .versionDetail, role: .cancel) {
                    viewModel.uiState.confirmAction = nil
                }
            }
        } message: {
            if let action = viewModel.uiState.confirmAction {
                Text(action.message(version: viewModel.uiState.version.versionString))
            }
        }
        .alert(
            String(localized: "Error"),
            isPresented: Binding(
                get: { viewModel.uiState.actionError != nil },
                set: { if !$0 { viewModel.uiState.actionError = nil } }
            )
        ) {
            StackTrackedButton(String(localized: "OK"), button: .ok, on: .versionDetail, role: .cancel) {
                viewModel.uiState.actionError = nil
            }
        } message: {
            if let error = viewModel.uiState.actionError {
                Text(error)
            }
        }
        .alert(
            String(localized: "Submission limit reached"),
            isPresented: Binding(
                get: { viewModel.uiState.submissionLimitReached },
                set: { if !$0 { viewModel.uiState.submissionLimitReached = false } }
            )
        ) {
            StackTrackedButton(String(localized: "Manage submissions"), button: .manageSubmissions, on: .versionDetail) {
                viewModel.uiState.submissionLimitReached = false
                homeCoordinator.navigateToSubmissions(
                    appId: viewModel.uiState.version.appId,
                    appName: viewModel.uiState.appName,
                    account: viewModel.uiState.account
                )
            }
            StackTrackedButton(String(localized: "Cancel"), button: .cancel, on: .versionDetail, role: .cancel) {
                viewModel.uiState.submissionLimitReached = false
            }
        } message: {
            Text(AppleAPIErrorTranslator.concurrentSubmissionLimitMessage)
        }
        .toast(message: $viewModel.uiState.toastMessage)
    }

    // MARK: - Header

    private func buildHeaderSection() -> some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    if let platform = viewModel.uiState.version.platform {
                        Label(platform.displayName, systemImage: platform.icon)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let state = viewModel.uiState.version.appStoreState {
                        buildStatusBadge(state: state)
                    }
                }

                Text(viewModel.uiState.version.versionString ?? "–")
                    .font(.largeTitle)
                    .fontWeight(.bold)
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: - Build & Media

    private func buildBuildAndMediaSection() -> some View {
        Section {
            // Build row
            StackTrackedButton(.build, on: .versionDetail) {
                handleBuildTap()
            } label: {
                HStack(spacing: 12) {
                    buildIconSquare(icon: "hammer.fill", color: .gray)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Build")
                            .font(.body)
                            .foregroundStyle(.primary)

                        if let build = viewModel.uiState.currentBuild {
                            Text(build.version ?? "–")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("No build selected")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                    }

                    Spacer()

                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }

            // Preview and Screenshots
            StackTrackedButton(.screenshots, on: .versionDetail) {
                handlePreviewTap()
            } label: {
                StackListRow(icon: "photo.on.rectangle.angled", iconColor: .blue, title: String(localized: "Preview and Screenshots"))
            }
        }
    }

    private func handleBuildTap() {
        if canEditMetadata {
            viewModel.uiState.showBuildPicker = true
        } else {
            showBuildBlockedAlert = true
        }
    }

    private func handlePreviewTap() {
        if viewModel.uiState.localizations.count > 1 {
            viewModel.uiState.localizationPickerField = .previewAndScreenshots
        } else {
            let localizationId = viewModel.uiState.localizations.first?.id
                ?? viewModel.uiState.localization?.id
            homeCoordinator.navigateToScreenshotPreview(
                versionId: viewModel.uiState.version.id,
                account: viewModel.uiState.account,
                localizationId: localizationId,
                platform: viewModel.uiState.version.platform,
                appStoreState: viewModel.uiState.version.appStoreState
            )
        }
    }

    private var localizationPickerBinding: Binding<Bool> {
        Binding(
            get: { viewModel.uiState.localizationPickerField != nil },
            set: { if !$0 { viewModel.uiState.localizationPickerField = nil } }
        )
    }

    private func handleLocalizationPick(_ localization: AppStoreLocalizationModel, for field: VersionDetailLocalizableField) {
        viewModel.uiState.localizationPickerField = nil
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            if field == .previewAndScreenshots {
                homeCoordinator.navigateToScreenshotPreview(
                    versionId: viewModel.uiState.version.id,
                    account: viewModel.uiState.account,
                    localizationId: localization.id,
                    platform: viewModel.uiState.version.platform,
                    appStoreState: viewModel.uiState.version.appStoreState
                )
            } else {
                viewModel.selectLocalization(localization, for: field)
            }
        }
    }

    // MARK: - Text Content

    private func buildTextContentSection() -> some View {
        Section {
            StackTrackedButton(.promotionalText, on: .versionDetail) { viewModel.requestField(.promotionalText) } label: {
                StackListRow(icon: "text.badge.star", iconColor: .purple, title: String(localized: "Promotional Text"))
            }

            StackTrackedButton(.appDescription, on: .versionDetail) { viewModel.requestField(.description) } label: {
                StackListRow(icon: "doc.text.fill", iconColor: .indigo, title: String(localized: "Description"))
            }

            StackTrackedButton(.whatsNew, on: .versionDetail) { viewModel.requestField(.whatsNew) } label: {
                StackListRow(icon: "sparkles", iconColor: .orange, title: String(localized: "What's New"))
            }
        }
    }

    // MARK: - Metadata (grouped fields + save)

    private func buildMetadataSection() -> some View {
        Section {
            VersionMetadataFields(viewModel: viewModel, canEdit: canEditMetadata)
        } header: {
            Text("Metadata")
        }
    }

    // MARK: - Actions

    private var canCompletePhasedRelease: Bool {
        guard viewModel.uiState.version.appStoreState == .readyForSale else { return false }
        guard let state = viewModel.uiState.phasedRelease?.state else { return false }
        return state == .active || state == .paused
    }

    private var canPausePhasedRelease: Bool {
        viewModel.uiState.version.appStoreState == .readyForSale
            && viewModel.uiState.phasedRelease?.state == .active
    }

    private func buildActionsSection() -> some View {
        Section {
            StackTrackedButton(.appReviewInfo, on: .versionDetail) {
                handleAppReviewInfoTap()
            } label: {
                StackListRow(icon: "checkmark.shield.fill", iconColor: .green, title: String(localized: "App Review Information"))
            }

            StackTrackedButton(.releaseOptions, on: .versionDetail) {
                handleReleaseOptionsTap()
            } label: {
                buildMenuRowWithSubtitle(
                    icon: "arrow.up.circle.fill",
                    color: .cyan,
                    title: String(localized: "App Store Version Release"),
                    subtitle: viewModel.uiState.releaseTypeSubtitle
                )
            }

            StackTrackedButton(.phasedRelease, on: .versionDetail) {
                handlePhasedReleaseTap()
            } label: {
                buildMenuRowWithSubtitle(
                    icon: "chart.bar.doc.horizontal.fill",
                    color: .teal,
                    title: String(localized: "Phased Release"),
                    subtitle: viewModel.uiState.phasedReleaseSubtitle
                )
            }
        }
    }

    private func handleAppReviewInfoTap() {
        guard account.canEdit(.version) else {
            permissionDeniedMessage = String(localized: "You don't have permission to edit App Review Information.")
            showPermissionDenied = true
            return
        }
        homeCoordinator.navigateToAppReviewInfo(
            versionId: viewModel.uiState.version.id,
            account: viewModel.uiState.account
        )
    }

    private func handleReleaseOptionsTap() {
        guard account.canEdit(.version) else {
            permissionDeniedMessage = String(localized: "You don't have permission to edit App Store Version Release.")
            showPermissionDenied = true
            return
        }
        viewModel.uiState.showReleaseSheet = true
    }

    private func handlePhasedReleaseTap() {
        guard account.canEdit(.version) else {
            permissionDeniedMessage = String(localized: "You don't have permission to edit Phased Release.")
            showPermissionDenied = true
            return
        }
        viewModel.uiState.showPhasedReleaseSheet = true
    }

    // MARK: - Regular Toolbar

    /// The bottom bar's actions as toolbar buttons (regular width).
    @ToolbarContentBuilder
    private func buildRegularToolbar() -> some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if viewModel.uiState.isPerformingAction {
                ProgressView()
            }
            ForEach(regularActions) { action in
                buildToolbarButton(action)
            }
        }
    }

    private var regularActions: [VersionDetailPrimaryAction] {
        VersionDetailPrimaryAction.actions(
            state: viewModel.uiState.version.appStoreState,
            phasedState: viewModel.uiState.phasedRelease?.state,
            canEdit: account.canEdit(.version),
            canDelete: account.canDelete(.version)
        )
    }

    @ViewBuilder
    private func buildToolbarButton(_ action: VersionDetailPrimaryAction) -> some View {
        if action.isProminent {
            buildToolbarButtonBase(action)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
        } else {
            buildToolbarButtonBase(action)
                .buttonStyle(.bordered)
        }
    }

    private func buildToolbarButtonBase(_ action: VersionDetailPrimaryAction) -> some View {
        Button(role: action.isDestructive ? .destructive : nil) {
            perform(action)
        } label: {
            // Prominent toolbar buttons collapse a Label to its icon: keep the
            // title, which says what will happen.
            if action.isProminent {
                Text(action.title)
            } else {
                Label(action.title, systemImage: action.systemImage)
                    .labelStyle(.titleAndIcon)
            }
        }
        .disabled(viewModel.uiState.isPerformingAction)
    }

    private func perform(_ action: VersionDetailPrimaryAction) {
        switch action {
        case .submitForReview:
            Task { await viewModel.startSubmitForReview() }
        case .reject:
            viewModel.uiState.confirmAction = .reject
        case .release:
            viewModel.uiState.confirmAction = .release
        case .cancelReview:
            viewModel.uiState.confirmAction = .cancelReview
        case .cancelSubmission:
            viewModel.uiState.confirmAction = .cancelSubmission
        case .pausePhasedRelease:
            Task { await viewModel.setPhasedReleasePaused(true) }
        case .resumePhasedRelease:
            Task { await viewModel.setPhasedReleasePaused(false) }
        case .completePhasedRelease:
            viewModel.uiState.confirmAction = .completePhasedRelease
        }
    }

    // MARK: - Bottom Bar

    @ViewBuilder
    private func buildBottomBar() -> some View {
        if viewModel.uiState.isLoading {
            EmptyView()
        } else {
            buildBottomBarContent()
        }
    }

    private func buildValidatingOverlay() -> some View {
        ZStack {
            Color.black.opacity(0.15).ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView()
                Text(String(localized: "Checking submission…"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(24)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        }
    }

    @ViewBuilder
    private func buildBottomBarContent() -> some View {
        let state = viewModel.uiState.version.appStoreState

        switch state {
        case .prepareForSubmission, .developerRejected:
            if account.canEdit(.version) {
                buildActionBar {
                    buildActionButton(
                        .submitForReview,
                        title: String(localized: "Submit for Review"),
                        icon: "paperplane.fill",
                        color: .blue
                    ) {
                        Task { await viewModel.startSubmitForReview() }
                    }
                }
            }

        case .pendingDeveloperRelease:
            buildActionBar {
                HStack(spacing: 12) {
                    if account.canDelete(.version) {
                        buildActionButton(
                            .reject,
                            title: String(localized: "Reject"),
                            icon: "xmark.circle.fill",
                            color: .red
                        ) {
                            viewModel.uiState.confirmAction = .reject
                        }
                    }

                    if account.canEdit(.version) {
                        buildActionButton(
                            .release,
                            title: String(localized: "Release"),
                            icon: "arrow.up.circle.fill",
                            color: .green
                        ) {
                            viewModel.uiState.confirmAction = .release
                        }
                    }
                }
            }

        case .inReview, .waitingForReview:
            if account.canEdit(.version) {
                buildActionBar {
                    buildActionButton(
                        .cancelReview,
                        title: String(localized: "Cancel Review"),
                        icon: "xmark.circle.fill",
                        color: .red
                    ) {
                        viewModel.uiState.confirmAction = .cancelReview
                    }
                }
            }

        case .readyForReview:
            if account.canEdit(.version) {
                buildActionBar {
                    buildActionButton(
                        .cancelSubmission,
                        title: String(localized: "Cancel Submission"),
                        icon: "xmark.circle.fill",
                        color: .red
                    ) {
                        viewModel.uiState.confirmAction = .cancelSubmission
                    }
                }
            }

        case .readyForSale:
            if canCompletePhasedRelease && account.canEdit(.version) {
                buildActionBar {
                    VStack(spacing: 12) {
                        if canPausePhasedRelease {
                            buildOutlinedActionButton(
                                title: String(localized: "Pause"),
                                icon: "pause.circle.fill",
                                color: .orange
                            ) {
                                Task { await viewModel.setPhasedReleasePaused(true) }
                            }
                        }

                        buildActionButton(
                            .completePhasedRelease,
                            title: String(localized: "Release to All Users"),
                            icon: "person.3.fill",
                            color: .green
                        ) {
                            viewModel.uiState.confirmAction = .completePhasedRelease
                        }
                    }
                }
            }

        default:
            EmptyView()
        }
    }

    private func buildActionBar<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        StackActionBar(isBusy: viewModel.uiState.isPerformingAction, content: content)
    }

    private func buildActionButton(_ button: AnalyticsButton, title: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        StackTrackedButton(button, on: .versionDetail, action: action) {
            StackActionButtonLabel(title: title, icon: icon, color: color)
        }
        .buttonStyle(.plain)
    }

    private func buildOutlinedActionButton(title: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            StackActionButtonLabel(title: title, icon: icon, color: color, style: .outlined)
        }
        .buttonStyle(.plain)
    }

    private func performConfirmedAction(_ action: VersionDetailAction) async {
        switch action {
        case .submitForReview:       await viewModel.submitForReview()
        case .cancelReview:          await viewModel.cancelReview()
        case .cancelSubmission:      await viewModel.cancelSubmission()
        case .release:               await viewModel.releaseVersion()
        case .reject:                await viewModel.rejectVersion()
        case .completePhasedRelease: await viewModel.completePhasedRelease()
        }
    }

    // MARK: - Reusable Components

    private func buildMenuRowWithSubtitle(icon: String, color: Color, title: String, subtitle: String) -> some View {
        HStack(spacing: 12) {
            buildIconSquare(icon: icon, color: color)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                    .foregroundStyle(.primary)

                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }

    private func buildIconSquare(icon: String, color: Color) -> some View {
        Image(systemName: icon)
            .font(.body)
            .foregroundStyle(.white)
            .frame(width: 32, height: 32)
            .background(color)
            .clipShape(RoundedRectangle(cornerRadius: 7))
    }

    private func buildStatusBadge(state: AppStoreState) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(statusColor(state.color))
                .frame(width: 8, height: 8)
            Text(state.displayName)
                .font(.subheadline)
                .fontWeight(.medium)
        }
    }

    private func statusColor(_ color: AppStoreStateColor) -> Color {
        switch color {
        case .green:  return .green
        case .orange: return .orange
        case .red:    return .red
        case .gray:   return .gray
        case .blue:   return .blue
        case .yellow: return .yellow
        }
    }
}

// MARK: - Version Release Sheet

struct VersionReleaseSheet<ViewModel: VersionDetailViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(VersionReleaseType.allCases) { type in
                        StackTrackedButton(.releaseType, on: .versionRelease) {
                            viewModel.uiState.selectedReleaseType = type
                        } label: {
                            HStack {
                                Image(systemName: type.icon)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 24)

                                Text(type.title)
                                    .font(.body)
                                    .foregroundStyle(.primary)

                                Spacer()

                                if viewModel.uiState.selectedReleaseType == type {
                                    Image(systemName: "checkmark")
                                        .fontWeight(.semibold)
                                        .foregroundStyle(.accent)
                                }
                            }
                        }
                        .stackDataRow(isSelected: viewModel.uiState.selectedReleaseType == type)
                    }
                }

                if viewModel.uiState.selectedReleaseType == .scheduled {
                    Section {
                        DatePicker(
                            String(localized: "Release Date"),
                            selection: $viewModel.uiState.scheduledDate,
                            in: Date()...,
                            displayedComponents: [.date, .hourAndMinute]
                        )
                    }
                }

                if let error = viewModel.uiState.releaseError {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                            .font(.subheadline)
                    }
                }
            }
            .navigationTitle(String(localized: "App Store Version Release"))
            .trackScreen(.versionRelease)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    StackTrackedButton(String(localized: "Cancel"), button: .cancel, on: .versionRelease) {
                        viewModel.uiState.showReleaseSheet = false
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if viewModel.uiState.isSavingRelease {
                        ProgressView()
                    } else {
                        Button(String(localized: "Save")) {
                            Task { await viewModel.saveReleaseType() }
                        }
                    }
                }
            }
            .disabled(viewModel.uiState.isSavingRelease)
        }
    }
}

// MARK: - Phased Release Sheet

struct PhasedReleaseSheet<ViewModel: VersionDetailViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel

    private var isPhasedActive: Bool {
        viewModel.uiState.phasedRelease != nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    StackChoiceRow(
                        title: String(localized: "Release update to all users immediately"),
                        icon: "arrow.up.forward.circle",
                        isSelected: !isPhasedActive
                    ) {
                        Task { await viewModel.savePhasedRelease(usePhased: false) }
                    }
                    .disabled(isPhasedActive)

                    StackChoiceRow(
                        title: String(localized: "Release update over 7-day period using phased release"),
                        icon: "chart.bar.doc.horizontal.fill",
                        isSelected: isPhasedActive
                    ) {
                        Task { await viewModel.savePhasedRelease(usePhased: true) }
                    }
                }

                if isPhasedActive, let phased = viewModel.uiState.phasedRelease {
                    Section {
                        if let state = phased.state {
                            HStack {
                                Text("Status")
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text(state.displayName)
                            }
                            .font(.subheadline)
                        }

                        if let day = phased.currentDayNumber {
                            HStack {
                                Text("Current Day")
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("\(day) of 7")
                            }
                            .font(.subheadline)

                            let percentage = PhasedReleaseSchedule.percentage(forDay: day)
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("Users receiving update")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Text("\(percentage)%")
                                        .font(.subheadline)
                                        .fontWeight(.medium)
                                }
                                ProgressView(value: Double(percentage), total: 100)
                                    .tint(.teal)
                            }
                            .padding(.vertical, 4)
                        }
                    } header: {
                        Text("Phased Release Status")
                    }

                    if phased.state == .active || phased.state == .paused {
                        Section {
                            Button {
                                Task { await viewModel.setPhasedReleasePaused(phased.state != .paused) }
                            } label: {
                                HStack {
                                    Image(systemName: phased.state == .paused ? "play.circle.fill" : "pause.circle.fill")
                                        .foregroundStyle(phased.state == .paused ? .green : .orange)
                                        .frame(width: 24)

                                    Text(phased.state == .paused
                                         ? String(localized: "Resume Phased Release")
                                         : String(localized: "Pause Phased Release"))
                                        .font(.body)
                                        .foregroundStyle(.primary)

                                    Spacer()
                                }
                            }
                        }
                    }
                }

                if let error = viewModel.uiState.phasedReleaseError {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                            .font(.subheadline)
                    }
                }
            }
            .navigationTitle(String(localized: "Phased Release"))
            .trackScreen(.phasedRelease)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    StackTrackedButton(String(localized: "Done"), button: .done, on: .phasedRelease) {
                        viewModel.uiState.showPhasedReleaseSheet = false
                    }
                }
            }
            .disabled(viewModel.uiState.isSavingPhasedRelease)
            .overlay {
                if viewModel.uiState.isSavingPhasedRelease {
                    ProgressView()
                }
            }
        }
    }
}

// MARK: - Localization Picker Sheet

struct LocalizationPickerSheet: View {

    let field: VersionDetailLocalizableField
    let localizations: [AppStoreLocalizationModel]
    let onSelect: (AppStoreLocalizationModel) -> Void
    let onCancel: () -> Void

    @State private var searchQuery = ""

    /// `localizations` matching `query` on language name or code.
    static func filter(_ localizations: [AppStoreLocalizationModel], query: String) -> [AppStoreLocalizationModel] {
        StackSearch.filter(localizations, query: query) { [localeName($0.locale), $0.locale] }
    }

    private var filteredLocalizations: [AppStoreLocalizationModel] {
        Self.filter(localizations, query: searchQuery)
    }

    var body: some View {
        NavigationStack {
            List {
                if filteredLocalizations.isEmpty && StackSearch.isActive(searchQuery) {
                    ContentUnavailableView.search(text: searchQuery)
                        .listRowBackground(Color.clear)
                }
                ForEach(filteredLocalizations) { localization in
                    StackTrackedButton(.localization, on: .localizationPicker) {
                        onSelect(localization)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(Self.localeName(localization.locale))
                                    .font(.body)
                                    .foregroundStyle(.primary)

                                if let code = localization.locale {
                                    Text(code)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }

                            Spacer()

                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .foregroundStyle(.primary)
                }
            }
            .navigationTitle(field.title)
            .trackScreen(.localizationPicker)
            .navigationBarTitleDisplayMode(.inline)
            .stackSearchable(
                text: $searchQuery,
                prompt: String(localized: "Search languages"),
                resultCount: filteredLocalizations.count,
                on: .localizationPicker
            )
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    StackTrackedButton(String(localized: "Cancel"), button: .cancel, on: .localizationPicker) { onCancel() }
                }
            }
        }
    }

    private static func localeName(_ code: String?) -> String {
        guard let code else { return "–" }
        return Locale.current.localizedString(forIdentifier: code) ?? code
    }
}

// MARK: - Analytics

private extension VersionDetailAction {
    /// The confirm button of this action's alert.
    var analyticsConfirmButton: AnalyticsButton {
        switch self {
        case .submitForReview: return .confirmSubmit
        case .cancelReview: return .confirmCancelReview
        case .cancelSubmission: return .confirmCancelSubmission
        case .release: return .confirmRelease
        case .reject: return .confirmReject
        case .completePhasedRelease: return .confirmCompletePhasedRelease
        }
    }
}
