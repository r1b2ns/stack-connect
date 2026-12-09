import SwiftUI

// MARK: - Screenshot image

/// A TestFlight feedback screenshot loaded from its signed URL with a plain
/// `AsyncImage` (no account credentials or cookies are attached). Shows a
/// placeholder while loading and a symbol when the image can't be loaded.
struct StackFeedbackScreenshotImage: View {

    let screenshot: BetaFeedbackScreenshotModel
    var contentMode: ContentMode = .fit

    var body: some View {
        AsyncImage(url: URL(string: screenshot.url)) { phase in
            switch phase {
            case .success(let image):
                image
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            case .failure:
                buildPlaceholder(symbol: "photo.badge.exclamationmark")
            default:
                buildPlaceholder(symbol: nil)
            }
        }
        .accessibilityLabel(String(localized: "Screenshot", comment: "Accessibility: a screenshot sent with TestFlight feedback."))
    }

    private func buildPlaceholder(symbol: String?) -> some View {
        ZStack {
            Rectangle()
                .fill(Color(.secondarySystemFill))
            if let symbol {
                Image(systemName: symbol)
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
    }
}

// MARK: - Row

/// A TestFlight tester feedback in a list:
/// `[thumbnail] {tester}  {relative date}` / `{comment, 2 lines}` /
/// `{build · device · OS}` ——— `{chevron}`.
/// Screenshot feedback shows its first screenshot as the thumbnail; crash
/// feedback a crash glyph. Render it as the `label` of a button.
struct StackBetaFeedbackRow: View {

    let feedback: BetaFeedbackModel

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            buildLeading()

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(feedback.testerDisplayName)
                        .font(.body)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    if let date = feedback.createdDate {
                        Text(date, format: .relative(presentation: .named, unitsStyle: .abbreviated).locale(.app))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                if let comment = feedback.trimmedComment {
                    Text(comment)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                } else {
                    Text(String(localized: "No comment", comment: "TestFlight feedback: shown in place of the comment when the tester left none."))
                        .font(.subheadline)
                        .italic()
                        .foregroundStyle(.tertiary)
                }

                buildMetadata()
            }

            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .padding(.top, 4)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func buildLeading() -> some View {
        if let screenshot = feedback.firstScreenshot {
            StackFeedbackScreenshotImage(screenshot: screenshot, contentMode: .fill)
                .frame(width: 44, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color(.separator), lineWidth: 0.5)
                )
        } else {
            StackIconTile(systemName: feedback.kind.icon, color: feedback.kind == .crash ? .red : .blue)
        }
    }

    @ViewBuilder
    private func buildMetadata() -> some View {
        let parts = [
            feedback.buildNumber.map { String(localized: "Build \($0)", comment: "TestFlight feedback: the build number a feedback was sent from, e.g. \"Build 1232\".") },
            feedback.deviceSummary
        ].compactMap { $0 }
        if !parts.isEmpty {
            Text(parts.joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

// MARK: - Delete

extension View {

    /// The confirmation and failure alerts of deleting a TestFlight feedback,
    /// plus the dimmed progress overlay while it runs. Shared by the feedback
    /// list (swipe) and the feedback detail (toolbar).
    func stackDeleteFeedbackAlerts(
        confirmFeedback: Binding<BetaFeedbackModel?>,
        deleteError: Binding<String?>,
        isDeleting: Bool,
        on screen: AnalyticsScreen,
        onConfirm: @escaping (BetaFeedbackModel) -> Void
    ) -> some View {
        self
            .alert(
                String(localized: "Delete Feedback", comment: "TestFlight feedback: title of the alert confirming a feedback delete."),
                isPresented: Binding(
                    get: { confirmFeedback.wrappedValue != nil },
                    set: { if !$0 { confirmFeedback.wrappedValue = nil } }
                )
            ) {
                Button(String(localized: "Delete"), role: .destructive) {
                    if let feedback = confirmFeedback.wrappedValue {
                        onConfirm(feedback)
                    }
                }
                StackTrackedButton(String(localized: "Cancel"), button: .cancel, on: screen, role: .cancel) {}
            } message: {
                Text(String(localized: "This feedback will be deleted from App Store Connect for everyone on the team. This cannot be undone.", comment: "TestFlight feedback: message of the alert confirming a feedback delete."))
            }
            .alert(
                String(localized: "Delete Failed"),
                isPresented: Binding(
                    get: { deleteError.wrappedValue != nil },
                    set: { if !$0 { deleteError.wrappedValue = nil } }
                )
            ) {
                StackTrackedButton(String(localized: "OK"), button: .ok, on: screen, role: .cancel) {}
            } message: {
                if let message = deleteError.wrappedValue {
                    Text(message)
                }
            }
            .overlay {
                if isDeleting {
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
