import SwiftUI

/// A version in short, shared by the list, the version picker and the detail
/// header: `#47 [Current]`, its note and `author · time · origin`.
struct RemoteConfigVersionLabel: View {

    let version: RemoteConfigVersionInfo
    let isCurrent: Bool
    /// The line under the note (each screen writes its date its own way).
    let detail: String
    var numberFont: Font = .headline

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { buildNumber(); buildBadges() }
                VStack(alignment: .leading, spacing: 2) { buildNumber(); buildBadges() }
            }
            Text(version.note ?? RemoteConfigHistoryCopy.noNote)
                .font(.subheadline)
                .foregroundStyle(version.note == nil ? .secondary : .primary)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func buildNumber() -> some View {
        Text(verbatim: RemoteConfigHistoryCopy.number(version.number))
            .font(numberFont)
            .monospacedDigit()
    }

    @ViewBuilder
    private func buildBadges() -> some View {
        if isCurrent { StackToneBadge(title: RemoteConfigHistoryCopy.current, tone: .positive) }
        if version.isRollback { StackToneBadge(title: RemoteConfigHistoryCopy.rollback(to: version.rollbackSource), tone: .info) }
        if version.isForced { StackToneBadge(title: RemoteConfigHistoryCopy.forced, tone: .attention) }
    }
}
