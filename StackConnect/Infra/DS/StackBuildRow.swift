import SwiftUI

// MARK: - Status

/// How a build's state reads in a list: the processing state (Ready,
/// Processing, Failed, Invalid) or Expired, with its symbol and tint. Shared by
/// every build list (TestFlight, a platform's builds, All Builds).
struct StackBuildStatus: Equatable {
    let icon: String
    let label: String
    let color: Color

    init(build: BuildModel) {
        if build.isExpired {
            icon = "clock.badge.xmark"
            label = String(localized: "Expired")
            color = .gray
            return
        }
        switch build.processingState {
        case "VALID":
            icon = "checkmark.circle.fill"
            label = String(localized: "Ready")
            color = .green
        case "PROCESSING":
            icon = "arrow.triangle.2.circlepath"
            label = String(localized: "Processing")
            color = .orange
        case "FAILED":
            icon = "xmark.circle.fill"
            label = String(localized: "Failed")
            color = .red
        case "INVALID":
            icon = "exclamationmark.circle.fill"
            label = String(localized: "Invalid")
            color = .red
        default:
            icon = "circle"
            label = "–"
            color = .gray
        }
    }
}

// MARK: - Row

/// A build in a list: `{status icon} {version / build} {upload date} ——— [status] {chevron}`.
/// Render it as the `label` of a button; the tap belongs to the caller.
///
/// `title` defaults to the build's "3.0.0(1232)"; a list already grouped by
/// version (All Builds) passes the build number alone. `showsPlatform` adds
/// the platform glyph and name to the date line, for lists that mix platforms.
struct StackBuildRow: View {

    let build: BuildModel
    var title: String? = nil
    var showsPlatform = false

    var body: some View {
        let status = StackBuildStatus(build: build)

        HStack(spacing: 12) {
            Image(systemName: status.icon)
                .font(.body)
                .foregroundStyle(status.color)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title ?? build.displayVersion)
                    .font(.body)
                    .fontWeight(.medium)
                    .truncationMode(.middle)
                    .lineLimit(1)

                buildSubtitle()
            }

            Spacer()

            Text(status.label)
                .font(.caption)
                .fontWeight(.medium)
                .foregroundStyle(status.color)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(status.color.opacity(0.12))
                .clipShape(Capsule())

            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func buildSubtitle() -> some View {
        let date = build.uploadedDate.map(Self.formatDate)
        if showsPlatform || date != nil {
            HStack(spacing: 6) {
                if showsPlatform {
                    HStack(spacing: 3) {
                        Image(systemName: BuildPlatform.icon(for: build.platform))
                            .accessibilityHidden(true)
                        Text(BuildPlatform.label(for: build.platform))
                    }
                }
                if showsPlatform && date != nil {
                    Text(verbatim: "·")
                        .accessibilityHidden(true)
                }
                if let date {
                    Text(date)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
    }

    static func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = .app
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}

// MARK: - Expire

extension BuildModel {
    /// Whether `account` may expire this build from a list's swipe action:
    /// not expired yet and the account can delete in TestFlight.
    func canBeExpired(by account: AccountModel) -> Bool {
        !isExpired && account.canDelete(.testFlight)
    }
}

extension View {

    /// The trailing "Expire" swipe action of a build row, shown only when
    /// `build.canBeExpired(by: account)`. `onExpire` asks for confirmation
    /// (`stackExpireBuildAlerts`).
    func stackExpireBuildSwipeAction(
        build: BuildModel,
        account: AccountModel,
        on screen: AnalyticsScreen,
        onExpire: @escaping () -> Void
    ) -> some View {
        swipeActions(edge: .trailing) {
            if build.canBeExpired(by: account) {
                StackTrackedButton(.expire, on: screen) {
                    onExpire()
                } label: {
                    Label(String(localized: "Expire"), systemImage: "clock.badge.xmark")
                }
                .tint(.orange)
            }
        }
    }

    /// The confirmation and failure alerts of expiring a build, plus the
    /// dimmed progress overlay while it runs. Shared by every build list.
    func stackExpireBuildAlerts(
        confirmBuild: Binding<BuildModel?>,
        expireError: Binding<String?>,
        isExpiring: Bool,
        on screen: AnalyticsScreen,
        onConfirm: @escaping (BuildModel) -> Void
    ) -> some View {
        self
            .alert(
                String(localized: "Expire Build"),
                isPresented: Binding(
                    get: { confirmBuild.wrappedValue != nil },
                    set: { if !$0 { confirmBuild.wrappedValue = nil } }
                )
            ) {
                Button(String(localized: "Expire"), role: .destructive) {
                    if let build = confirmBuild.wrappedValue {
                        onConfirm(build)
                    }
                }
                StackTrackedButton(String(localized: "Cancel"), button: .cancel, on: screen, role: .cancel) {}
            } message: {
                if let build = confirmBuild.wrappedValue {
                    Text("Expire build \(build.displayVersion)? Testers will no longer be able to install it. This cannot be undone via the API.")
                }
            }
            .alert(
                String(localized: "Expire Failed"),
                isPresented: Binding(
                    get: { expireError.wrappedValue != nil },
                    set: { if !$0 { expireError.wrappedValue = nil } }
                )
            ) {
                StackTrackedButton(String(localized: "OK"), button: .ok, on: screen, role: .cancel) {}
            } message: {
                if let message = expireError.wrappedValue {
                    Text(message)
                }
            }
            .overlay {
                if isExpiring {
                    ZStack {
                        Color.black.opacity(0.1)
                        ProgressView()
                            .scaleEffect(1.2)
                    }
                    .ignoresSafeArea()
                }
            }
    }
}
