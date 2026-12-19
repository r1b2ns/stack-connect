import SwiftUI

/// What a support sheet shows under its text: checkmark lines, the GitHub
/// repository card, five stars, the Push plans or the tips.
struct SupportSheetVisual: View {

    let uiState: SupportSheetUiState

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !uiState.content.features.isEmpty {
                buildFeatures()
            }
            if uiState.isLastStep {
                buildStepTwoVisual()
            }
        }
    }

    private func buildFeatures() -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(uiState.content.features, id: \.self) { feature in
                StackFeatureCheckRow(title: feature)
            }
        }
    }

    @ViewBuilder
    private func buildStepTwoVisual() -> some View {
        switch uiState.kind {
        case .gitHubStar:
            SupportSheetRepositoryCard()
        case .appStoreRating:
            SupportSheetStars()
        case .pushPlan:
            buildPlans()
        case .tipJar:
            buildTips()
        case .openSource:
            EmptyView()
        }
    }

    private func buildPlans() -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { buildPlanTiles() }
            VStack(spacing: 10) { buildPlanTiles() }
        }
        .accessibilityIdentifier("supportSheet.plans")
    }

    @ViewBuilder
    private func buildPlanTiles() -> some View {
        ForEach(PushSubscriptionPlan.allCases, id: \.self) { plan in
            StackPriceTile(title: SupportSheetCopy.planName(plan), price: uiState.pushPlanPrices[plan])
        }
    }

    private func buildTips() -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { buildTipTiles() }
            VStack(spacing: 10) { buildTipTiles() }
        }
        .accessibilityIdentifier("supportSheet.tips")
    }

    @ViewBuilder
    private func buildTipTiles() -> some View {
        ForEach(TipJarCatalog.Tip.allCases, id: \.self) { tip in
            StackPriceTile(title: SupportSheetCopy.tipName(tip), leading: tip.emoji, price: uiState.tipPrices[tip])
        }
    }
}

// MARK: - Repository card

/// The repository as GitHub lists it: name, license and language, and a
/// look-alike "Star" pill (not a button: the sheet's primary opens GitHub).
private struct SupportSheetRepositoryCard: View {

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "book.closed")
                .font(.title3)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 2) {
                // The repository's name on GitHub: never translated.
                Text(verbatim: "stack-connect")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(.tint)
                Text(SupportSheetCopy.repositorySubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Label(SupportSheetCopy.star, systemImage: "star")
                .font(.caption)
                .fontWeight(.semibold)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color(.systemBackground), in: Capsule())
                .overlay(Capsule().stroke(Color(.separator), lineWidth: 1))
        }
        .padding(14)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(SupportSheetCopy.repositoryAccessibility)
        .accessibilityIdentifier("supportSheet.repositoryCard")
    }
}

// MARK: - Stars

/// Five filled stars (decorative).
private struct SupportSheetStars: View {

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<5, id: \.self) { _ in
                Image(systemName: "star.fill")
                    .font(.title)
                    .foregroundStyle(.yellow)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityHidden(true)
    }
}
