import SwiftUI

// MARK: - Row state of network-fed widgets

/// Why a network-fed project widget row has nothing to show.
enum ProjectWidgetRowFailure: Hashable {
    case noCredentials
    case needsGoogleAccess
    case failed
    /// The item is gone from its account (or the account was removed).
    case unavailable

    init(_ error: Error) {
        switch error as? ProjectWidgetServiceError {
        case .noCredentials:     self = .noCredentials
        case .needsGoogleAccess: self = .needsGoogleAccess
        case nil:                self = .failed
        }
    }

    var message: String {
        switch self {
        case .noCredentials:
            return String(localized: "No credentials for this account", comment: "Project widgets: a row whose account has no stored credentials.")
        case .needsGoogleAccess:
            return String(localized: "Open it to grant Google access", comment: "Project widgets: a Firebase row whose Google sign-in must grant access first.")
        case .failed:
            return String(localized: "Couldn't load, tap to open", comment: "Project widgets: a row whose data couldn't be loaded.")
        case .unavailable:
            return String(localized: "No longer in the account", comment: "Projects: why a linked item is unavailable.")
        }
    }
}

/// One row of a network-fed project widget (an app, a Firebase project).
enum ProjectWidgetRowState<Value: Hashable>: Hashable {
    case loading
    case loaded(Value, fetchedAt: Date)
    case failed(ProjectWidgetRowFailure)

    var value: Value? {
        if case .loaded(let value, _) = self { return value }
        return nil
    }
}

/// Cache first, then the service when the cache is missing or older than
/// `maxAge`. A failed fetch keeps the cached value.
@MainActor
enum ProjectWidgetCachedFetch {

    static func load<Value: Codable & Hashable>(
        cache: ProjectWidgetCache<Value>,
        key: String,
        accountId: String,
        maxAge: TimeInterval,
        now: Date = Date(),
        update: (ProjectWidgetRowState<Value>) -> Void,
        fetch: () async throws -> Value
    ) async {
        let cached = await cache.load(key: key)
        if let cached {
            update(.loaded(cached.value, fetchedAt: cached.fetchedAt))
            if now.timeIntervalSince(cached.fetchedAt) < maxAge { return }
        } else {
            update(.loading)
        }
        do {
            let value = try await fetch()
            await cache.save(value, key: key, accountId: accountId, at: now)
            update(.loaded(value, fetchedAt: now))
        } catch {
            // The key can name a private repository: hashed in the log.
            Log.print.error("[Widget][Project] \(key, privacy: .private(mask: .hash)) failed: \(error.localizedDescription)")
            if cached == nil { update(.failed(ProjectWidgetRowFailure(error))) }
        }
    }
}

// MARK: - Header

/// A project widget's header: its kind's icon, name and tint.
struct ProjectWidgetHeader: View {
    let kind: HomeWidgetKind
    var count: Int = 0

    var body: some View {
        HomeWidgetSectionHeader(icon: kind.systemImage, title: kind.displayName, count: count, tint: kind.tintColor)
    }
}

// MARK: - Loading row

struct ProjectWidgetLoadingRow: View {
    var body: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text(String(localized: "Loading…", comment: "Project widgets and releases: a row still loading."))
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Release status row

/// One store release of a project widget: icon, app name and platform glyph,
/// then `● status (version)` and, for a staged rollout, its bar.
struct ProjectReleaseStatusRowView: View {
    let row: ProjectReleaseStatusRow
    var showsVersion: Bool = true

    var body: some View {
        HStack(spacing: 10) {
            HomeAppIconView(url: row.iconURL, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(row.appName)
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    if let platform = row.platform {
                        StackPlatformGlyphView(platform: platform)
                    }
                }
                StackStatusLine(
                    color: row.statusColor.color,
                    text: [row.trackName, row.statusText].compactMap { $0 }.joined(separator: " · "),
                    detail: showsVersion ? row.version : nil,
                    wraps: true
                )
                if let rollout = row.rollout {
                    ProgressView(value: rollout)
                        .tint(row.isHalted ? .orange : .blue)
                        .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A compact line per platform: glyph, `● status`, and the version when it
/// differs from the headline one.
struct ProjectReleaseStatusCompactLine: View {
    let row: ProjectReleaseStatusRow
    let showsVersion: Bool

    var body: some View {
        HStack(spacing: 6) {
            if let platform = row.platform {
                StackPlatformGlyphView(platform: platform)
            }
            StackStatusLine(color: row.statusColor.color, text: row.statusText, detail: showsVersion ? row.version : nil)
        }
    }
}

// MARK: - Tracked row button

/// A widget row that opens a screen, tracked like the other widget rows.
struct ProjectWidgetRowButton<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        StackTrackedButton(.widgetApp, onCurrentScreenOr: .projectHome) {
            action()
        } label: {
            label()
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.primary)
    }
}

// MARK: - Build state

extension BuildModel {
    /// "Ready", "Processing", "Failed", "Invalid", or "Expired".
    var processingStateLabel: String {
        if isExpired { return String(localized: "Expired") }
        switch processingState {
        case "VALID":      return String(localized: "Ready")
        case "PROCESSING": return String(localized: "Processing")
        case "FAILED":     return String(localized: "Failed")
        case "INVALID":    return String(localized: "Invalid")
        default:           return "–"
        }
    }

    var processingStateColor: DashboardStatusColor {
        if isExpired { return .gray }
        switch processingState {
        case "VALID":             return .green
        case "PROCESSING":        return .orange
        case "FAILED", "INVALID": return .red
        default:                  return .gray
        }
    }
}
