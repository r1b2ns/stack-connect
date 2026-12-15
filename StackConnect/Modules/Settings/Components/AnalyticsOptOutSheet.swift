import SwiftUI

/// Settings › "Share usage analytics" switched OFF: three pages that explain
/// what is (and isn't) collected before asking to confirm.
///
/// 1. It doesn't identify you. 2. No tracking, no ads. 3. Check it in the
/// Audit (only when the Audit is reachable), then the question: "Turn Off"
/// or "Keep On". A dumb view: every decision goes through the closures
/// (`SettingsViewModel`); only the current page is local state. Dismissing
/// it any other way keeps analytics ON (the presenter's `onDismiss`).
struct AnalyticsOptOutSheet: View {

    /// The Audit is reachable (flag `networkAudit`): the last page points to
    /// it, with a button. Otherwise the Audit is never mentioned.
    let showsNetworkAudit: Bool
    let onOpenAudit: () -> Void
    let onKeepOn: () -> Void
    let onTurnOff: () -> Void

    @State private var currentPage = 0

    private static let pageCount = 3
    private static let lastPage = pageCount - 1

    /// Height: `StackPagedSheet` fits the sheet to its tallest page and the
    /// question's controls (one detent, no jump while paging).
    var body: some View {
        StackPagedSheet(pageCount: Self.pageCount, currentPage: $currentPage) { index in
            buildPage(index)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("analyticsOptOut.page.\(index)")
        } controls: { index in
            if index >= Self.lastPage {
                buildQuestion()
            } else {
                buildNextButton()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("analyticsOptOut.sheet")
        .presentationDragIndicator(.visible)
    }

    // MARK: - Pages

    @ViewBuilder
    private func buildPage(_ index: Int) -> some View {
        switch index {
        case 0:
            StackStepPage(
                systemImage: "eye.slash.fill",
                tint: .blue,
                title: String(localized: "It doesn't identify you", comment: "Usage analytics opt-out sheet, page 1 title: the analytics data can't identify the user."),
                message: String(localized: "Analytics never include your name, email, account names, keys, bundle IDs or any of your app data.", comment: "Usage analytics opt-out sheet, page 1 message: what the analytics data never contains.")
            ) { EmptyView() }
        case 1:
            StackStepPage(
                systemImage: "hand.raised.fill",
                tint: .orange,
                title: String(localized: "No tracking, no ads", comment: "Usage analytics opt-out sheet, page 2 title: no tracking across apps or websites, no advertising."),
                message: String(localized: "Nothing follows you across other apps or websites, and nothing is used for ads. Only the screens you visit and the buttons you tap are collected, to make the app easier to use.", comment: "Usage analytics opt-out sheet, page 2 message: no tracking, no ads, what is collected and why.")
            ) { EmptyView() }
        default:
            buildLastPage()
        }
    }

    /// With the Audit: where to check what is sent, and a way there.
    /// Without it: why analytics help, and no mention of the Audit.
    @ViewBuilder
    private func buildLastPage() -> some View {
        if showsNetworkAudit {
            StackStepPage(
                systemImage: "checklist.checked",
                tint: .green,
                title: String(localized: "See it for yourself", comment: "Usage analytics opt-out sheet, page 3 title (the network Audit is available): the user can check what is sent."),
                message: String(localized: "The Audit shows everything the app sends and receives, so you can check it anytime.", comment: "Usage analytics opt-out sheet, page 3 message (the network Audit is available).")
            ) {
                Button(action: onOpenAudit) {
                    Label(String(localized: "Open Audit", comment: "Usage analytics opt-out sheet: button that closes the sheet (analytics stay on) and opens the network Audit."),
                          systemImage: "checklist.checked")
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("analyticsOptOut.openAudit")
            }
        } else {
            StackStepPage(
                systemImage: "sparkles",
                tint: .purple,
                title: String(localized: "It helps us improve", comment: "Usage analytics opt-out sheet, page 3 title (no network Audit): analytics help improve the app."),
                message: String(localized: "Knowing which screens get used shows us what to make better next. You can change this anytime in Settings.", comment: "Usage analytics opt-out sheet, page 3 message (no network Audit): why analytics help.")
            ) { EmptyView() }
        }
    }

    // MARK: - Controls

    private func buildNextButton() -> some View {
        StackTrackedButton(.next, on: .analyticsOptOut) {
            withAnimation { currentPage = min(currentPage + 1, Self.lastPage) }
        } label: {
            Text("Next")
                .fontWeight(.semibold)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .accessibilityIdentifier("analyticsOptOut.next")
    }

    /// The last page's question: "Keep On" (prominent) or "Turn Off"
    /// (destructive).
    private func buildQuestion() -> some View {
        VStack(spacing: 12) {
            Text(String(localized: "Turn off usage analytics?", comment: "Usage analytics opt-out sheet: the final question, above the Keep On and Turn Off buttons."))
                .font(.headline)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)

            VStack(spacing: 8) {
                Button(action: onKeepOn) {
                    Text(String(localized: "Keep On", comment: "Usage analytics opt-out sheet: closes the sheet, usage analytics stay on."))
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("analyticsOptOut.keepOn")

                Button(role: .destructive, action: onTurnOff) {
                    Text(String(localized: "Turn Off", comment: "Usage analytics opt-out sheet: turns usage analytics off and closes the sheet."))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("analyticsOptOut.turnOff")
            }
        }
    }
}

#Preview("With Audit") {
    Color.clear.sheet(isPresented: .constant(true)) {
        AnalyticsOptOutSheet(showsNetworkAudit: true, onOpenAudit: {}, onKeepOn: {}, onTurnOff: {})
    }
}

#Preview("Without Audit") {
    Color.clear.sheet(isPresented: .constant(true)) {
        AnalyticsOptOutSheet(showsNetworkAudit: false, onOpenAudit: {}, onKeepOn: {}, onTurnOff: {})
    }
}
