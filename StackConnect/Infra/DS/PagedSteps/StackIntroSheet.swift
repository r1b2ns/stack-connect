import SwiftUI
import UIKit

// MARK: - Sheet

/// The shell of a first-visit intro sheet (the projects list's, the
/// Authenticator tab's): a page counter and "Skip" on top, paged pages (an
/// animated stage, a title and a message) and, below, the page dots and a
/// prominent capsule button.
///
/// A dumb view: the page, the button's title and every tap come from the
/// caller. Paging is a swipe, a page dot or the button; the sheet's detent
/// and drag indicator are applied here, its presentation by the caller.
///
/// Identifiers (`<prefix>` is `identifierPrefix`): `<prefix>.sheet`,
/// `<prefix>.counter`, `<prefix>.skip`, `<prefix>.page.<n>`,
/// `<prefix>.dot.<n>` (1-based) and `<prefix>.next` (the prominent button).
struct StackIntroSheet<Stage: View>: View {

    let pageCount: Int
    /// The page on screen, `0..<pageCount`.
    let page: Int
    let identifierPrefix: String
    let screen: AnalyticsScreen
    let primaryTitle: String
    let primaryAnalyticsButton: AnalyticsButton
    let title: (Int) -> String
    let message: (Int) -> String
    let onSelectPage: (Int) -> Void
    let onPrimary: () -> Void
    let onSkip: () -> Void
    /// The animation of page `index`; `isActive` while it is on screen.
    @ViewBuilder let stage: (_ index: Int, _ isActive: Bool) -> Stage

    private var pageSelection: Binding<Int> {
        Binding(get: { page }, set: { onSelectPage($0) })
    }

    var body: some View {
        VStack(spacing: 0) {
            buildTopRow()

            TabView(selection: pageSelection) {
                ForEach(0..<pageCount, id: \.self) { index in
                    buildPage(index)
                        .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            buildFooter()
        }
        .trackScreen(screen)
        .presentationDetents([.height(600)])
        .presentationDragIndicator(.visible)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(identifierPrefix).sheet")
    }

    // MARK: - Top row

    private func buildTopRow() -> some View {
        HStack {
            Text(StackIntroCopy.counter(page: page + 1, of: pageCount))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .contentTransition(.numericText())
                .animation(.default, value: page)
                .accessibilityIdentifier("\(identifierPrefix).counter")

            Spacer()

            StackTrackedButton(.skip, on: screen, action: onSkip) {
                Text(StackIntroCopy.skip)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("\(identifierPrefix).skip")
        }
        .padding(.horizontal, 24)
        .padding(.top, 16)
    }

    // MARK: - Pages

    private func buildPage(_ index: Int) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                stage(index, index == page)

                VStack(alignment: .leading, spacing: 8) {
                    Text(title(index))
                        .font(.title2)
                        .fontWeight(.bold)
                        .accessibilityAddTraits(.isHeader)
                    Text(message(index))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, 16)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(identifierPrefix).page.\(index + 1)")
    }

    // MARK: - Footer

    private func buildFooter() -> some View {
        VStack(spacing: 8) {
            StackPageDotsControl(
                pageCount: pageCount,
                currentPage: page,
                identifierPrefix: "\(identifierPrefix).dot",
                onSelect: onSelectPage
            )

            StackTrackedButton(primaryAnalyticsButton, on: screen, action: onPrimary) {
                Text(primaryTitle)
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .accessibilityIdentifier("\(identifierPrefix).next")
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Stage

/// The animation area of an intro page: a rounded 200pt panel that loops its
/// animation while `isActive` (the page on screen). `content` gets
/// `isShown` (the animated-in state; always `true` with Reduce Motion, which
/// shows the final state and never loops) and `isLooping`.
///
/// Decorative: hidden from VoiceOver, the page's title and message say it.
struct StackIntroStage<Content: View>: View {

    let isActive: Bool
    @ViewBuilder let content: (_ isShown: Bool, _ isLooping: Bool) -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShown = false

    /// How long the animated-in state holds, then how long it stays out,
    /// before the next run.
    private static var holdDuration: Duration { .seconds(3.4) }
    private static var restDuration: Duration { .seconds(0.9) }

    private var isLooping: Bool { isActive && !reduceMotion }

    var body: some View {
        content(reduceMotion || isShown, isLooping)
            .frame(maxWidth: .infinity)
            .frame(height: 200)
            .background(StackIntroPalette.stage, in: .rect(cornerRadius: 24, style: .continuous))
            .clipShape(.rect(cornerRadius: 24, style: .continuous))
            .accessibilityHidden(true)
            .task(id: isLooping) { await loop() }
    }

    /// In, hold, out, rest, again, until the page leaves the screen (the
    /// task is cancelled) or Reduce Motion turns on.
    private func loop() async {
        guard isLooping else {
            isShown = false
            return
        }
        while !Task.isCancelled {
            isShown = true
            do { try await Task.sleep(for: Self.holdDuration) } catch { return }
            isShown = false
            do { try await Task.sleep(for: Self.restDuration) } catch { return }
        }
    }
}

/// Colors of the intro stages, adaptive (dark and light).
enum StackIntroPalette {
    /// The stage panel.
    static let stage = Color(uiColor: .systemGray5)
    /// Tiles and chips on the stage: opaque, so the stage's lines never
    /// show through.
    static let tile = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? .systemGray4 : .systemBackground
    })
}

// MARK: - Copy

/// The strings every intro sheet shares.
enum StackIntroCopy {

    static func counter(page: Int, of count: Int) -> String {
        String(localized: "\(page) of \(count)", comment: "Projects intro sheet: page counter at the top left, e.g. \"1 of 3\". Arguments: the current page, the page count.")
    }

    static var skip: String {
        String(localized: "Skip", comment: "Onboarding: top-right button that skips the current step.")
    }

    static var continueTitle: String {
        String(localized: "Continue", comment: "A button label that says \"Continue\".")
    }
}

// MARK: - Fake data switch

#if DEBUG
/// The DEBUG fake data mode's switch that forces an intro sheet:
/// `-<key> YES` (also `true` / `1`); the last occurrence wins.
enum StackIntroLaunchArgument {

    static func isOn(_ key: String, in arguments: [String]) -> Bool {
        var result = false
        for (index, argument) in arguments.enumerated() where argument == "-\(key)" {
            let next = arguments.index(after: index)
            guard next < arguments.endIndex else { continue }
            result = ["YES", "TRUE", "1"].contains(arguments[next].uppercased())
        }
        return result
    }
}
#endif
