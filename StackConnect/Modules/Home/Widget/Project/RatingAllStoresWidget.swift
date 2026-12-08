import SwiftUI

/// Ratings (project dashboards): the average rating and the unanswered
/// reviews across the project's App Store and Google Play apps, from the
/// reviews the sync caches for the Home (`review.<appId>.<reviewId>`, the
/// latest reviews of each app, both stores). Not the stores' all-time
/// rating, which App Store Connect doesn't serve and Google Play's API
/// doesn't expose. Stored data only.
@MainActor
final class RatingAllStoresWidget: HomeWidget, ObservableObject {

    static let kind: HomeWidgetKind = .ratingAllStores

    let configuration: HomeWidgetConfiguration
    let scope: WidgetScope

    @Published private(set) var summary: RatingAllStoresSummary = .empty
    @Published private(set) var isLoading = false

    private let storage: PersistentStorable

    init(configuration: HomeWidgetConfiguration, storage: PersistentStorable, scope: WidgetScope) {
        self.configuration = configuration
        self.storage = storage
        self.scope = scope
    }

    func load() async {
        isLoading = true
        defer { isLoading = false }
        let data = await ProjectWidgetDataLoader.loadStores(storage: storage, scope: scope, resource: .review)
        do {
            let reviews: [CustomerReviewModel] = try await storage.fetchAll(CustomerReviewModel.self)
            summary = RatingAllStoresSummary.build(reviews: reviews, data: data)
        } catch {
            Log.print.error("[Widget][Ratings] Failed to load reviews: \(error.localizedDescription)")
            summary = .empty
        }
    }

    func makeView() -> AnyView {
        AnyView(RatingAllStoresWidgetView(widget: self))
    }
}

// MARK: - View

private struct RatingAllStoresWidgetView: View {

    @ObservedObject var widget: RatingAllStoresWidget
    @EnvironmentObject private var coordinator: HomeCoordinator

    private var summary: RatingAllStoresSummary { widget.summary }
    private var isCompact: Bool { widget.configuration.size == .compact }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ProjectWidgetHeader(kind: .ratingAllStores)
            if summary.overall.reviewCount == 0 {
                HomeWidgetEmptyRow(
                    icon: "clock.arrow.circlepath",
                    text: String(localized: "Reviews will appear after the next sync")
                )
            } else {
                buildOverall()
                if !isCompact {
                    buildStores()
                    buildApps()
                    HomeWidgetFootnote(text: String(
                        localized: "From the latest reviews synced to this device, not the store's all-time rating.",
                        comment: "Ratings widget footnote: where the average comes from."
                    ))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func buildOverall() -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(Self.formatted(summary.overall.average))
                    .font(isCompact ? .title2.weight(.bold) : .largeTitle.weight(.bold))
                    .monospacedDigit()
                HomeStarsView(rating: Int((summary.overall.average ?? 0).rounded()))
            }
            Text(Self.reviewsCaption(summary.overall))
                .font(.caption)
                .foregroundStyle(.secondary)
            buildUnanswered(summary.overall.unanswered)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func buildUnanswered(_ count: Int) -> some View {
        if count > 0 {
            Label(
                String(localized: "\(count) unanswered", comment: "Ratings widget: how many of the reviews have no reply."),
                systemImage: "bubble.left.and.exclamationmark.bubble.right.fill"
            )
            .font(.caption.weight(.semibold))
            .foregroundStyle(.orange)
        } else {
            Label(String(localized: "All answered", comment: "Ratings widget: every review has a reply."), systemImage: "checkmark.bubble.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.green)
        }
    }

    @ViewBuilder
    private func buildStores() -> some View {
        let stores: [(ProjectLinkService, RatingAggregate)] = [
            summary.appStore.map { (.appStore, $0) },
            summary.googlePlay.map { (.googlePlay, $0) }
        ].compactMap { $0 }
        if stores.count > 1 {
            StackKPIRow {
                ForEach(stores, id: \.0) { service, rating in
                    StackKPITile(
                        title: service.displayName,
                        value: Self.formatted(rating.average),
                        footnote: String(localized: "\(rating.unanswered) unanswered", comment: "Ratings widget: how many of the reviews have no reply."),
                        tint: service.color
                    )
                }
            }
        }
    }

    private func buildApps() -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(summary.apps.prefix(5)) { app in
                ProjectWidgetRowButton {
                    coordinator.open(app.target, accountId: app.accountId, account: app.account)
                } label: {
                    HStack(spacing: 10) {
                        HomeAppIconView(url: app.iconURL, size: 28)
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 6) {
                                Text(app.appName)
                                    .font(.subheadline)
                                    .fontWeight(.medium)
                                    .lineLimit(1)
                                if let platform = app.platform {
                                    StackPlatformGlyphView(platform: platform)
                                }
                            }
                            Text(Self.reviewsCaption(app.rating))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Text(Self.formatted(app.rating.average))
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                        if app.rating.unanswered > 0 {
                            StackCapsuleBadge(title: app.rating.unanswered.formatted(), color: .orange)
                                .accessibilityLabel(String(localized: "\(app.rating.unanswered) unanswered", comment: "Ratings widget: how many of the reviews have no reply."))
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    static func formatted(_ average: Double?) -> String {
        average.map { $0.formatted(.number.precision(.fractionLength(1))) } ?? "–"
    }

    static func reviewsCaption(_ rating: RatingAggregate) -> String {
        String(localized: "\(rating.reviewCount) recent reviews", comment: "Ratings widget: how many synced reviews the average covers.")
    }
}
