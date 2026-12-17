import SwiftUI

// MARK: - Activity row

/// One Activity event (Feed board): the actor's avatar with the event type's
/// badge, the sentence ("**reez** merged pull request **#953**"), the
/// excerpt, `repo · time`, a chevron (a spinner while its destination is
/// read).
struct CodeFeedEventRow: View {

    let event: CodeFeedEvent
    let host: CodeHostKind
    var isOpening = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            buildAvatar()
            VStack(alignment: .leading, spacing: 3) {
                Text(CodeFeedCopy.sentence(event, host: host))
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                if let excerpt = event.excerpt, !excerpt.isEmpty {
                    Text(verbatim: excerpt)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Text(verbatim: meta)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: 8)
            CodeFeedTrailingIndicator(isOpening: isOpening)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// "mosaic-labs/trailhead-ios · 2 hours ago"; a fork names the fork.
    private var meta: String {
        let repository = event.kind == .fork ? (event.subject ?? event.repositoryPath) : event.repositoryPath
        return [repository, event.date.formatted(.relative(presentation: .named).locale(.app))].joined(separator: " · ")
    }

    private func buildAvatar() -> some View {
        let style = CodeFeedEventStyle(kind: event.kind)
        return StackAvatar(initials: CodeCommitRow.initials(of: event.actor), tint: CodeCommitRow.tint(of: event.actor), size: 32)
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: style.symbol)
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 18, height: 18)
                    .background(Circle().fill(style.color))
                    .overlay(Circle().stroke(Color(.secondarySystemGroupedBackground), lineWidth: 2))
                    .offset(x: 4, y: 4)
            }
            .accessibilityHidden(true)
    }
}

/// The event type's badge on the avatar.
struct CodeFeedEventStyle {
    let symbol: String
    let color: Color

    init(kind: CodeFeedEventKind) {
        switch kind {
        case .pullRequestOpened:  (symbol, color) = ("arrow.triangle.pull", .green)
        case .pullRequestMerged:  (symbol, color) = ("arrow.triangle.merge", .purple)
        case .pullRequestClosed:  (symbol, color) = ("xmark", .red)
        case .pullRequestComment, .issueComment: (symbol, color) = ("text.bubble.fill", .gray)
        case .pullRequestReview:  (symbol, color) = ("checkmark", .green)
        case .issueOpened:        (symbol, color) = ("smallcircle.filled.circle", .green)
        case .issueClosed:        (symbol, color) = ("checkmark.circle", .purple)
        case .releasePublished:   (symbol, color) = ("shippingbox.fill", .orange)
        case .tagCreated:         (symbol, color) = ("tag.fill", .orange)
        case .push:               (symbol, color) = ("arrow.up", .blue)
        case .branchCreated:      (symbol, color) = ("arrow.triangle.branch", .blue)
        case .star:               (symbol, color) = ("star.fill", .yellow)
        case .fork:               (symbol, color) = ("tuningfork", .gray)
        }
    }
}

// MARK: - Inbox row

/// One inbox thread (Feed board): the subject's icon, the repository, the
/// title (semibold while unread), the reason capsule and the time, the
/// unread dot (none on Azure DevOps: no read state).
struct CodeInboxRow: View {

    let item: CodeInboxItem
    let host: CodeHostKind
    var isOpening = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            let style = CodeInboxStyle(item: item)
            Image(systemName: style.symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(style.color)
                .frame(width: 32)
                .padding(.top, 2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: item.repositoryPath)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(verbatim: item.title)
                    .font(.subheadline)
                    .fontWeight(showsUnread ? .semibold : .regular)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    let reason = CodeFeedCopy.reason(item.reason, host: host)
                    StackCapsuleBadge(title: reason.title, color: reason.color)
                    if let updatedAt = item.updatedAt {
                        Text(updatedAt.formatted(.relative(presentation: .named).locale(.app)))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: 8)
            if isOpening {
                ProgressView()
                    .controlSize(.small)
            } else {
                Circle()
                    .fill(showsUnread ? Color.accentColor : .clear)
                    .frame(width: 10, height: 10)
                    .padding(.top, 6)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityValue(showsUnread ? Text(CodeFeedCopy.inboxFilter(.unread, host: .github)) : Text(""))
    }

    private var showsUnread: Bool { item.isUnread && host.inboxHasReadState }
}

/// The inbox row's icon: by the subject, red for a failure.
struct CodeInboxStyle {
    let symbol: String
    let color: Color

    init(item: CodeInboxItem) {
        if item.reason == .ciFailed {
            (symbol, color) = ("xmark.circle.fill", .red)
            return
        }
        if item.reason == .mention || item.reason == .comment {
            (symbol, color) = ("text.bubble.fill", .purple)
            return
        }
        switch item.subjectKind {
        case .pullRequest: (symbol, color) = ("arrow.triangle.pull", .green)
        case .issue:       (symbol, color) = ("smallcircle.filled.circle", .green)
        case .release:     (symbol, color) = ("shippingbox.fill", .orange)
        case .commit:      (symbol, color) = ("smallcircle.filled.circle", .blue)
        case .run:         (symbol, color) = ("bolt.circle.fill", .orange)
        case .discussion:  (symbol, color) = ("bubble.left.and.bubble.right.fill", .blue)
        case .other:       (symbol, color) = ("bell.fill", .gray)
        }
    }
}

/// The trailing chevron of a feed row, a spinner while it opens.
struct CodeFeedTrailingIndicator: View {
    let isOpening: Bool

    var body: some View {
        if isOpening {
            ProgressView()
                .controlSize(.small)
        } else {
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .padding(.top, 10)
                .accessibilityHidden(true)
        }
    }
}
