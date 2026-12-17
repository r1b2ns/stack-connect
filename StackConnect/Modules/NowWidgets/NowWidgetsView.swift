import SwiftUI

// MARK: - Factory

@MainActor
struct NowWidgetsViewFactory {
    /// The Widgets gallery of Now, editing `editor`'s layout. `onConnect`:
    /// a "Connect …" entry was tapped (the gallery closes, then the account
    /// wizard opens at `entry`). `onEditWidgets`: "Edit Widgets" (the gallery
    /// closes and Now enters edit mode); nil hides it.
    static func build(request: NowWidgetsRequest, editor: NowWidgetLayoutEditing, onClose: @escaping () -> Void,
                      onConnect: @escaping (AccountWizardEntry) -> Void,
                      onEditWidgets: (() -> Void)? = nil) -> some View {
        NowWidgetsEntry(request: request, editor: editor, onClose: onClose, onConnect: onConnect, onEditWidgets: onEditWidgets)
    }
}

// MARK: - Entry

private struct NowWidgetsEntry: View {
    @StateObject private var viewModel: NowWidgetsViewModel
    let onClose: () -> Void
    let onConnect: (AccountWizardEntry) -> Void
    let onEditWidgets: (() -> Void)?

    init(request: NowWidgetsRequest, editor: NowWidgetLayoutEditing, onClose: @escaping () -> Void,
         onConnect: @escaping (AccountWizardEntry) -> Void, onEditWidgets: (() -> Void)?) {
        _viewModel = StateObject(wrappedValue: NowWidgetsViewModel(source: request.source, editor: editor))
        self.onClose = onClose
        self.onConnect = onConnect
        self.onEditWidgets = onEditWidgets
    }

    var body: some View {
        NowWidgetsView(viewModel: viewModel, onClose: onClose, onConnect: onConnect, onEditWidgets: onEditWidgets)
    }
}

// MARK: - View

/// The Widgets gallery (plan `now-tab.md` §4): a sheet with the widgets
/// grouped by section, each with a live preview of the user's own data, its
/// name and description, and Add (not on Now) or Remove (on Now, after the
/// same confirmation as edit mode's "−"). The sheet stays open after both.
struct NowWidgetsView<ViewModel: NowWidgetsViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    let onClose: () -> Void
    var onConnect: (AccountWizardEntry) -> Void = { _ in }
    /// "Edit Widgets" (edit mode on Now); nil hides it.
    var onEditWidgets: (() -> Void)?
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 28) {
                    Text(NowWidgetsCopy.intro)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                    ForEach(viewModel.uiState.sections) { section in
                        buildSection(section)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: horizontalSizeClass == .regular ? 640 : .infinity)
                .frame(maxWidth: .infinity)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(NowWidgetsCopy.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let onEditWidgets {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(NowEditCopy.editWidgets, action: onEditWidgets)
                            .accessibilityIdentifier("now.widgets.edit")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(NowEditCopy.done, action: onClose)
                        .accessibilityIdentifier("now.widgets.done")
                }
            }
        }
        .trackScreen(.nowWidgets)
        .onAppear { viewModel.appeared() }
        .task { await viewModel.loadPreviews() }
        .onDisappear { viewModel.disappeared() }
        .sheet(item: Binding(get: { viewModel.uiState.targetRequest }, set: { if $0 == nil { viewModel.cancelTargetPicker() } }),
               onDismiss: { viewModel.targetPickerDismissed() }) { request in
            NowWidgetTargetPicker(request: request) { choice in
                withAnimation(.snappy) { viewModel.pick(choice, in: request) }
            } onCancel: {
                viewModel.cancelTargetPicker()
            }
        }
        .nowWidgetRemovalAlert(viewModel.uiState.pendingRemoval) { removal in
            withAnimation(.snappy) { viewModel.confirmRemoval(removal) }
        } onCancel: { removal in
            viewModel.cancelRemoval(removal)
        } onClose: {
            viewModel.clearPendingRemoval()
        }
    }

    private func buildSection(_ section: NowWidgetGallerySection) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(NowWidgetsCopy.groupTitle(section.group))
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .padding(.horizontal, 4)
                .accessibilityAddTraits(.isHeader)
            ForEach(section.entries) { entry in
                // Hairline between consecutive entries (never before the
                // first), so each preview reads as one unit with its name and
                // button. Inset to the content margins, like a list separator.
                if entry.id != section.entries.first?.id {
                    Divider()
                        .padding(.horizontal, 4)
                        .padding(.vertical, 6)
                        .accessibilityHidden(true)
                }
                NowWidgetGalleryEntryView(entry: entry) {
                    withAnimation(.snappy) { viewModel.add(entry.kind) }
                } onRemove: {
                    viewModel.askToRemove(entry.kind)
                } onConnect: {
                    if let connect = entry.connect { onConnect(connect.wizardEntry) }
                }
            }
        }
        .accessibilityIdentifier("now.widgets.section.\(section.group.rawValue)")
    }
}

// MARK: - Entry

/// One widget of the gallery: the preview, the name and description, Add or
/// Remove.
private struct NowWidgetGalleryEntryView: View {

    let entry: NowWidgetGalleryEntry
    let onAdd: () -> Void
    let onRemove: () -> Void
    let onConnect: () -> Void

    private var title: String { NowWidgetCopy.title(entry.kind) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            buildPreview()
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                    Text(NowWidgetsCopy.description(entry.kind))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                buildButton()
            }
            .padding(.horizontal, 4)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("now.widgets.entry.\(entry.kind.analyticsValue)")
    }

    /// The real widget view, as a preview: 2 items and "See all", no
    /// interaction, scaled to about 86% and clipped.
    private func buildPreview() -> some View {
        NowScaledLayout(scale: NowWidgetsCopy.previewScale) {
            Group {
                if entry.connect == nil, let preview = entry.preview {
                    NowBoardWidgetView(kind: entry.kind, content: preview, isPreview: true, isSwipeEnabled: false)
                } else {
                    NowWidgetView(kind: entry.kind) {
                        Text(entry.connect.map { NowWidgetsCopy.connectPreview($0.kind) } ?? NowWidgetsCopy.emptyPreview)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 60)
                            .stackSurface(padding: 12)
                    }
                }
            }
            .scaleEffect(NowWidgetsCopy.previewScale)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 22))
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func buildButton() -> some View {
        switch entry.action {
        case .connect:
            Button(action: onConnect) {
                Label(NowWidgetsCopy.connect, systemImage: "plus.circle")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .accessibilityLabel(NowWidgetsCopy.connectLabel(title))
            .accessibilityIdentifier("now.widgets.entry.\(entry.kind.analyticsValue).connect")
        case .remove:
            Button(action: onRemove) {
                Label(NowEditCopy.remove, systemImage: "minus")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .tint(.red)
            .accessibilityLabel(NowEditCopy.removeLabel(title))
            .accessibilityIdentifier("now.widgets.entry.\(entry.kind.analyticsValue).remove")
        case .add:
            Button(action: onAdd) {
                Label(NowWidgetsCopy.add, systemImage: "plus")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .accessibilityLabel(NowWidgetsCopy.addLabel(title))
            .accessibilityIdentifier("now.widgets.entry.\(entry.kind.analyticsValue).add")
        }
    }
}

// MARK: - Scaled layout

/// Lays its one subview out at `1 / scale` of the offered width and takes
/// `scale` of its size, so a `.scaleEffect(scale)` child fills it exactly
/// (a plain scale effect keeps the unscaled layout size).
struct NowScaledLayout: Layout {

    let scale: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let size = child.sizeThatFits(ProposedViewSize(width: proposal.width.map { $0 / scale }, height: nil))
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center,
                              proposal: ProposedViewSize(width: bounds.width / scale, height: bounds.height / scale))
    }
}

// MARK: - Copy

enum NowWidgetsCopy {

    /// The previews' scale.
    static let previewScale: CGFloat = 0.86

    static var title: String {
        String(localized: "now.widgets.title", defaultValue: "Widgets",
               comment: "Now: title of the gallery of widgets that can be added to or removed from Now.")
    }

    static var intro: String {
        String(localized: "now.widgets.intro",
               defaultValue: "Each preview uses your own data. Tap Add to put a widget on Now or Remove to take it off; touch and hold Now to reorder.",
               comment: "Now: help at the top of the Widgets gallery. \"Now\" is the product name of the tab, never translated; Add and Remove are the entries' buttons.")
    }

    static var add: String {
        String(localized: "now.widgets.add", defaultValue: "Add",
               comment: "Now: button of a Widgets gallery entry that adds the widget to Now.")
    }

    static func addLabel(_ widget: String) -> String {
        String(localized: "now.widgets.add.label", defaultValue: "Add \(widget)",
               comment: "Now: VoiceOver label of the Add button of a Widgets gallery entry. The argument is the widget's name.")
    }

    static var emptyPreview: String {
        String(localized: "now.widgets.emptyPreview", defaultValue: "Nothing to show yet",
               comment: "Now: preview of a widget in the Widgets gallery when the user's accounts have nothing for it yet.")
    }

    static var connect: String {
        String(localized: "now.widgets.connect", defaultValue: "Connect",
               comment: "Now: button of a Widgets gallery entry whose account type is not connected yet; it opens the Add account flow.")
    }

    static func connectLabel(_ widget: String) -> String {
        String(localized: "now.widgets.connect.label", defaultValue: "Connect an account for \(widget)",
               comment: "Now: VoiceOver label of the Connect button of a Widgets gallery entry. The argument is the widget's name.")
    }

    /// The preview of a widget whose account type is not connected (Q5).
    /// Never names App Store and Google Play together.
    static func connectPreview(_ kind: NowWidgetKind) -> String {
        switch kind {
        case .betaFeedback, .expirations:
            return String(localized: "now.widgets.connect.appStoreConnect", defaultValue: "Connect App Store Connect to see this widget.",
                          comment: "Now: preview of a Widgets gallery entry that needs an App Store Connect account, when none is connected.")
        case .pipelinesHealth, .pullRequests:
            return String(localized: "now.widgets.connect.codeHost", defaultValue: "Connect GitHub, GitLab or Azure DevOps to see this widget.",
                          comment: "Now: preview of a Widgets gallery entry that needs a code host account, when none is connected. GitHub, GitLab and Azure DevOps are product names.")
        case .realtime, .stability, .remoteConfig:
            return String(localized: "now.widgets.connect.firebase", defaultValue: "Connect Firebase to see this widget.",
                          comment: "Now: preview of a Widgets gallery entry that needs a Firebase account, when none is connected.")
        default:
            return String(localized: "now.widgets.connect.store", defaultValue: "Connect a mobile store account to see this widget.",
                          comment: "Now: preview of a Widgets gallery entry that needs an app store account (either store), when none is connected. Never name both stores.")
        }
    }

    static func groupTitle(_ group: NowWidgetGalleryGroup) -> String {
        switch group {
        case .essentials:
            return String(localized: "now.widgets.group.essentials", defaultValue: "Essentials",
                          comment: "Now: Widgets gallery section with the main widgets (Live, Needs Attention, Numbers, Activity, New Reviews).")
        case .stores:
            return String(localized: "now.widgets.group.stores", defaultValue: "Stores",
                          comment: "Now: Widgets gallery section with the widgets about the app stores.")
        case .code:
            return String(localized: "now.widgets.group.code", defaultValue: "Code & CI/CD",
                          comment: "Now: Widgets gallery section with the widgets about code hosts and CI/CD.")
        case .growth:
            return String(localized: "now.widgets.group.growth", defaultValue: "Growth",
                          comment: "Now: Widgets gallery section with the widgets about Firebase (analytics, stability, Remote Config).")
        case .projects:
            return String(localized: "now.widgets.group.projects", defaultValue: "Projects",
                          comment: "Now: Widgets gallery section with the widgets about the user's projects.")
        }
    }

    /// One line about what the widget shows. The kinds not offered yet get
    /// theirs with their own task (Phase D).
    static func description(_ kind: NowWidgetKind) -> String {
        switch kind {
        case .live:
            return String(localized: "now.widgets.description.live",
                          defaultValue: "The latest events: CI/CD runs, builds, reviews in progress and releases.",
                          comment: "Now: Widgets gallery description of the Live widget.")
        case .attention:
            return String(localized: "now.widgets.description.attention",
                          defaultValue: "Rejections, low reviews without a reply, failed runs and expiring certificates.",
                          comment: "Now: Widgets gallery description of the Needs Attention widget.")
        case .numbers:
            return String(localized: "now.widgets.description.numbers",
                          defaultValue: "Downloads, rating, crash-free users and active users.",
                          comment: "Now: Widgets gallery description of the Numbers widget.")
        case .activity:
            return String(localized: "now.widgets.description.activity",
                          defaultValue: "What happened in the last hours: builds ready, tags, comments and publishes.",
                          comment: "Now: Widgets gallery description of the Activity widget.")
        case .reviews:
            return String(localized: "now.widgets.description.reviews",
                          defaultValue: "Reviews without a reply yet, with a shortcut to reply.",
                          comment: "Now: Widgets gallery description of the New Reviews widget.")
        case .releaseRadar:
            return String(localized: "now.widgets.description.releaseRadar",
                          defaultValue: "Where each version stands, per app and platform: in review, rejected, rolling out or live.",
                          comment: "Now: Widgets gallery description of the Release Radar widget.")
        case .betaFeedback:
            return String(localized: "now.widgets.description.betaFeedback",
                          defaultValue: "Feedback and crashes sent by your TestFlight testers.",
                          comment: "Now: Widgets gallery description of the Beta Feedback widget.")
        case .realtime:
            return String(localized: "now.widgets.description.realtime",
                          defaultValue: "Users of the last 30 minutes in one Firebase project.",
                          comment: "Now: Widgets gallery description of the Realtime widget.")
        case .stability:
            return String(localized: "now.widgets.description.stability",
                          defaultValue: "Crash-free users of one Firebase project, and its versions that crash the most.",
                          comment: "Now: Widgets gallery description of the Stability widget.")
        case .remoteConfig:
            return String(localized: "now.widgets.description.remoteConfig",
                          defaultValue: "The active Remote Config template of one Firebase project and when it was published.",
                          comment: "Now: Widgets gallery description of the Remote Config widget.")
        case .projectSpotlight:
            return String(localized: "now.widgets.description.projectSpotlight",
                          defaultValue: "The version, CI/CD and reviews of one project you choose.",
                          comment: "Now: Widgets gallery description of the Project Spotlight widget.")
        case .pipelinesHealth:
            return String(localized: "now.widgets.description.pipelinesHealth",
                          defaultValue: "The latest runs of each watched repository and how many passed.",
                          comment: "Now: Widgets gallery description of the CI/CD Health widget.")
        case .pullRequests:
            return String(localized: "now.widgets.description.pullRequests",
                          defaultValue: "Open pull and merge requests, those waiting for your review first.",
                          comment: "Now: Widgets gallery description of the Pull Requests widget.")
        case .expirations:
            return String(localized: "now.widgets.description.expirations",
                          defaultValue: "Certificates and provisioning profiles that expire within 30 days.",
                          comment: "Now: Widgets gallery description of the Expirations widget.")
        case .ratings:
            return String(localized: "now.widgets.description.ratings",
                          defaultValue: "The average rating of your apps' reviews and how they spread over the stars.",
                          comment: "Now: Widgets gallery description of the Ratings widget.")
        }
    }
}
