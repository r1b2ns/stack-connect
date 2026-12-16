import SwiftUI

/// The projects list's first visit: four pages on how projects work, each
/// an animation (`ProjectsIntro*Stage`), a title and a message.
///
/// A dumb view: the state comes from `ProjectsListViewModel` (`intro`,
/// `introPrimaryButton`) and every tap goes through the closures. Paging is
/// a swipe, a page dot or "Continue"; "Skip" and the last page's button
/// close it. The sheet (`.sheet`, detent, drag indicator) is applied here,
/// its presentation by `ProjectsListView`.
///
/// Identifiers: `projectsIntro.sheet`, `projectsIntro.counter`,
/// `projectsIntro.skip`, `projectsIntro.page.<n>`, `projectsIntro.dot.<n>`
/// (1-based) and `projectsIntro.next` (the prominent button on every page).
struct ProjectsIntroSheet: View {

    let intro: ProjectsIntroState
    let primaryButton: ProjectsIntroPrimaryButton
    let onSelectPage: (Int) -> Void
    let onPrimary: () -> Void
    let onSkip: () -> Void

    private var pageSelection: Binding<Int> {
        Binding(get: { intro.page }, set: { onSelectPage($0) })
    }

    var body: some View {
        VStack(spacing: 0) {
            buildTopRow()

            TabView(selection: pageSelection) {
                ForEach(0..<ProjectsIntroState.pageCount, id: \.self) { index in
                    buildPage(index)
                        .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            buildFooter()
        }
        .trackScreen(.projectsIntro)
        .presentationDetents([.height(600)])
        .presentationDragIndicator(.visible)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("projectsIntro.sheet")
    }

    // MARK: - Top row

    private func buildTopRow() -> some View {
        HStack {
            Text(ProjectsIntroCopy.counter(page: intro.page + 1, of: ProjectsIntroState.pageCount))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .contentTransition(.numericText())
                .animation(.default, value: intro.page)
                .accessibilityIdentifier("projectsIntro.counter")

            Spacer()

            StackTrackedButton(.skip, on: .projectsIntro, action: onSkip) {
                Text(ProjectsIntroCopy.skip)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("projectsIntro.skip")
        }
        .padding(.horizontal, 24)
        .padding(.top, 16)
    }

    // MARK: - Pages

    private func buildPage(_ index: Int) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                buildStage(index)

                VStack(alignment: .leading, spacing: 8) {
                    Text(ProjectsIntroCopy.title(page: index))
                        .font(.title2)
                        .fontWeight(.bold)
                        .accessibilityAddTraits(.isHeader)
                    Text(ProjectsIntroCopy.message(page: index))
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
        .accessibilityIdentifier("projectsIntro.page.\(index + 1)")
    }

    @ViewBuilder
    private func buildStage(_ index: Int) -> some View {
        let isActive = index == intro.page
        switch index {
        case 0: ProjectsIntroGroupStage(isActive: isActive)
        case 1: ProjectsIntroDashboardStage(isActive: isActive)
        case 2: ProjectsIntroLinksStage(isActive: isActive)
        default: ProjectsIntroProjectGroupsStage(isActive: isActive)
        }
    }

    // MARK: - Footer

    private func buildFooter() -> some View {
        VStack(spacing: 8) {
            StackPageDotsControl(
                pageCount: ProjectsIntroState.pageCount,
                currentPage: intro.page,
                identifierPrefix: "projectsIntro.dot",
                onSelect: onSelectPage
            )

            StackTrackedButton(primaryButton.analyticsButton, on: .projectsIntro, action: onPrimary) {
                Text(primaryButton.title)
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .accessibilityIdentifier("projectsIntro.next")
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Primary button

extension ProjectsIntroPrimaryButton {

    var title: String {
        switch self {
        case .continue:           return ProjectsIntroCopy.continueTitle
        case .createFirstProject: return ProjectsIntroCopy.createFirstProject
        case .getStarted:         return ProjectsIntroCopy.getStarted
        }
    }

    /// "Create First Project" is the empty state's `create_project`; "Get
    /// Started" closes, like `done`.
    var analyticsButton: AnalyticsButton {
        switch self {
        case .continue:           return .continue
        case .createFirstProject: return .createProject
        case .getStarted:         return .done
        }
    }
}

// MARK: - Copy

enum ProjectsIntroCopy {

    static func counter(page: Int, of count: Int) -> String {
        String(localized: "\(page) of \(count)", comment: "Projects intro sheet: page counter at the top left, e.g. \"1 of 3\". Arguments: the current page, the page count.")
    }

    static var skip: String {
        String(localized: "Skip", comment: "Onboarding: top-right button that skips the current step.")
    }

    static var continueTitle: String {
        String(localized: "Continue", comment: "A button label that says \"Continue\".")
    }

    static var createFirstProject: String {
        String(localized: "Create First Project", comment: "Projects intro sheet: last page's button when there is no project yet. Closes the intro and opens the new project editor.")
    }

    static var getStarted: String {
        String(localized: "Get Started", comment: "Projects intro sheet: last page's button when projects already exist. Closes the intro.")
    }

    static func title(page: Int) -> String {
        switch page {
        case 0:
            return String(localized: "Group what belongs to the same product", comment: "Projects intro sheet, page 1 title: a project groups the pieces of one product.")
        case 1:
            return String(localized: "One dashboard per project", comment: "Projects intro sheet, page 2 title: each project has its own dashboard.")
        case 2:
            return String(localized: "It links, it doesn't copy", comment: "Projects intro sheet, page 3 title: a project only links items, nothing is copied or moved.")
        default:
            return String(localized: "Organize projects into groups", comment: "Projects intro sheet, page 4 title: projects can be sorted into groups (user-made sections of the projects list).")
        }
    }

    static func message(page: Int) -> String {
        switch page {
        case 0:
            return String(localized: "Mobile apps, Firebase projects and repositories, even when they live in different accounts.", comment: "Projects intro sheet, page 1 message: what a project can group.")
        case 1:
            return String(localized: "Each project has its own screen with widgets from the services you linked. Pick and arrange the widgets the way you like.", comment: "Projects intro sheet, page 2 message: the project dashboard and its widgets.")
        case 2:
            return String(localized: "An item can be in more than one project. Removing an item from a project deletes nothing in the service.", comment: "Projects intro sheet, page 3 message: items can be shared by projects; removing one deletes nothing remotely.")
        default:
            return String(localized: "Put projects in groups, like a client or a team. Create a group from the + menu, then swipe a project to move it.", comment: "Projects intro sheet, page 4 message: what a group is for and how to use it. \"+ menu\" is the projects list's Add button (it has \"New Group\"); a swipe on a project shows \"Move\".")
        }
    }

    // MARK: Stages (decorative)

    static var iOSApp: String {
        String(localized: "iOS app", comment: "Onboarding Projects step: example item chip.")
    }

    static var firebase: String {
        String(localized: "Firebase", comment: "Name of the Firebase provider type.")
    }

    static var repository: String {
        String(localized: "Repository", comment: "Projects intro sheet, page 1 animation: example item chip (a code repository).")
    }

    static var downloads: String {
        String(localized: "Downloads", comment: "Widget name (project dashboard): App Store first-time downloads of the project's apps.")
    }

    static var crashes: String {
        String(localized: "Crashes", comment: "Projects intro sheet, page 2 animation: title of an example widget (app crashes).")
    }

    static var ratings: String {
        String(localized: "Ratings", comment: "Projects intro sheet, page 2 animation: title of an example widget (average App Store rating).")
    }

    static var pipeline: String {
        String(localized: "Pipeline", comment: "Projects intro sheet, page 2 animation: title of an example widget (the latest CI pipeline run).")
    }

    static var passed: String {
        String(localized: "Passed", comment: "CI run status: succeeded.")
    }

    static var clientX: String {
        String(localized: "Client X", comment: "Projects intro sheet, pages 3 and 4 animations: example name of a project (page 3) and of a group (page 4) for one client.")
    }

    static var teamIOS: String {
        String(localized: "Team iOS", comment: "Projects intro sheet, page 4 animation: example group name (the projects of the iOS team), shown as an uppercase section header.")
    }

    static var allIOSApps: String {
        String(localized: "All iOS apps", comment: "Projects intro sheet, page 3 animation: example project name (a project with every iOS app).")
    }

    static var keysStayOnDevice: String {
        String(localized: "Keys stay on this device", comment: "Projects intro sheet, page 3 animation: caption next to a lock; projects never copy the account keys.")
    }
}

#Preview("Intro") {
    @Previewable @State var intro = ProjectsIntroState(isPresented: true)
    Color.clear.sheet(isPresented: .constant(true)) {
        ProjectsIntroSheet(
            intro: intro,
            primaryButton: intro.isLastPage ? .createFirstProject : .continue,
            onSelectPage: { page in withAnimation { intro.page = page } },
            onPrimary: { withAnimation { intro.page = min(intro.page + 1, ProjectsIntroState.lastPage) } },
            onSkip: {}
        )
    }
}
