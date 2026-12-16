import SwiftUI
import UIKit

// MARK: - Stage

/// The animation area of an intro page: a rounded 200pt panel that loops its
/// animation while `isActive` (the page on screen). `content` gets
/// `isShown` (the animated-in state; always `true` with Reduce Motion, which
/// shows the final state and never loops) and `isLooping`.
///
/// Decorative: hidden from VoiceOver, the page's title and message say it.
struct ProjectsIntroStage<Content: View>: View {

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
            .background(ProjectsIntroPalette.stage, in: .rect(cornerRadius: 24, style: .continuous))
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

/// Colors of the stages, adaptive (dark and light).
enum ProjectsIntroPalette {
    /// The stage panel.
    static let stage = Color(uiColor: .systemGray5)
    /// Tiles and chips on the stage: opaque, so the stage's lines never
    /// show through.
    static let tile = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? .systemGray4 : .systemBackground
    })
}

// MARK: - Page 1: group

/// Three items (iOS app, Firebase, repository) slide, one after the other,
/// into a folder.
struct ProjectsIntroGroupStage: View {

    let isActive: Bool

    private struct Pill {
        let title: String
        let systemImage: String
        let background: Color
        let foreground: Color
    }

    private var pills: [Pill] {
        [
            Pill(title: ProjectsIntroCopy.iOSApp, systemImage: "apple.logo", background: .blue, foreground: .white),
            Pill(title: ProjectsIntroCopy.firebase, systemImage: "flame.fill", background: .yellow, foreground: .black),
            Pill(title: ProjectsIntroCopy.repository, systemImage: "chevron.left.forwardslash.chevron.right",
                 background: Color(uiColor: .systemGray), foreground: .white)
        ]
    }

    var body: some View {
        ProjectsIntroStage(isActive: isActive) { isShown, _ in
            HStack(spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(pills.enumerated()), id: \.offset) { index, pill in
                        buildPill(pill)
                            .offset(x: isShown ? 0 : -180)
                            .opacity(isShown ? 1 : 0)
                            .animation(.spring(duration: 0.7, bounce: 0.2).delay(isShown ? Double(index) * 0.25 : 0),
                                       value: isShown)
                    }
                }
                Image(systemName: "folder.fill")
                    .font(.system(size: 64, weight: .regular))
                    .foregroundStyle(.orange)
                    .scaleEffect(isShown ? 1 : 0.88)
                    .animation(.spring(duration: 0.5, bounce: 0.45).delay(isShown ? 0.85 : 0), value: isShown)
            }
        }
    }

    private func buildPill(_ pill: Pill) -> some View {
        HStack(spacing: 6) {
            Image(systemName: pill.systemImage)
                .font(.system(size: 11, weight: .semibold))
            Text(pill.title)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
        }
        .foregroundStyle(pill.foreground)
        .padding(.horizontal, 10)
        .frame(width: 128, height: 30)
        .background(pill.background, in: .rect(cornerRadius: 8, style: .continuous))
    }
}

// MARK: - Page 2: dashboard

/// A 2×2 grid of mini widgets popping in one after the other.
struct ProjectsIntroDashboardStage: View {

    let isActive: Bool

    var body: some View {
        ProjectsIntroStage(isActive: isActive) { isShown, _ in
            Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    buildTile(index: 0, isShown: isShown, title: ProjectsIntroCopy.downloads) {
                        Text(1_284, format: .number)
                            .font(.system(size: 20, weight: .bold))
                    }
                    buildTile(index: 1, isShown: isShown, title: ProjectsIntroCopy.crashes) {
                        Text(3, format: .number)
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(.orange)
                    }
                }
                GridRow {
                    buildTile(index: 2, isShown: isShown, title: ProjectsIntroCopy.ratings) {
                        Text(4.8, format: .number.precision(.fractionLength(1)))
                            .font(.system(size: 20, weight: .bold))
                    }
                    buildTile(index: 3, isShown: isShown, title: ProjectsIntroCopy.pipeline) {
                        Text(ProjectsIntroCopy.passed)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.green)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
            }
            .padding(18)
        }
    }

    private func buildTile<Value: View>(index: Int, isShown: Bool, title: String,
                                        @ViewBuilder value: () -> Value) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            value()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(10)
        .background(ProjectsIntroPalette.tile, in: .rect(cornerRadius: 14, style: .continuous))
        .scaleEffect(isShown ? 1 : 0.4)
        .opacity(isShown ? 1 : 0)
        .animation(.spring(duration: 0.55, bounce: 0.35).delay(isShown ? Double(index) * 0.2 : 0), value: isShown)
    }
}

// MARK: - Page 3: links

/// One item ("iOS app") linked by marching dashed lines to two projects,
/// and a lock: keys stay on this device.
struct ProjectsIntroLinksStage: View {

    let isActive: Bool

    /// One dash and its gap: the dash phase loops over a multiple of it.
    private static let dashPattern: [CGFloat] = [6, 4]
    private static let dashCycle: TimeInterval = 1.2

    var body: some View {
        ProjectsIntroStage(isActive: isActive) { isShown, isLooping in
            GeometryReader { proxy in
                let size = proxy.size
                let chipWidth = min(size.width * 0.36, 124)
                let item = CGPoint(x: size.width / 2, y: 116)
                let left = CGPoint(x: size.width * 0.25, y: 40)
                let right = CGPoint(x: size.width * 0.75, y: 40)
                // The lines run between the chips' edges (top of the item,
                // bottom of each project), never under a chip.
                let chipHalfHeight: CGFloat = 20
                let lineStart = CGPoint(x: item.x, y: item.y - chipHalfHeight)

                ZStack {
                    TimelineView(.animation(paused: !isLooping)) { context in
                        let phase = isLooping ? Self.dashPhase(at: context.date) : 0
                        ZStack {
                            buildLine(from: lineStart, to: CGPoint(x: left.x, y: left.y + chipHalfHeight),
                                      phase: phase, isShown: isShown)
                            buildLine(from: lineStart, to: CGPoint(x: right.x, y: right.y + chipHalfHeight),
                                      phase: phase, isShown: isShown)
                        }
                    }

                    buildChip(ProjectsIntroCopy.clientX, width: chipWidth, isShown: isShown, delay: 0.3)
                        .position(left)
                    buildChip(ProjectsIntroCopy.allIOSApps, width: chipWidth, isShown: isShown, delay: 0.45)
                        .position(right)
                    buildItemChip(width: chipWidth, isShown: isShown)
                        .position(item)

                    Label(ProjectsIntroCopy.keysStayOnDevice, systemImage: "lock.fill")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.horizontal, 16)
                        .opacity(isShown ? 1 : 0)
                        .animation(.easeOut(duration: 0.4).delay(isShown ? 1.1 : 0), value: isShown)
                        .position(x: size.width / 2, y: size.height - 24)
                }
            }
        }
    }

    /// Marches the dashes away from the item, seamlessly (two dash cycles
    /// per `dashCycle`).
    private static func dashPhase(at date: Date) -> CGFloat {
        let progress = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: dashCycle) / dashCycle
        let patternLength = dashPattern.reduce(0, +)
        return -CGFloat(progress) * patternLength * 2
    }

    private func buildLine(from start: CGPoint, to end: CGPoint, phase: CGFloat, isShown: Bool) -> some View {
        Path { path in
            path.move(to: start)
            path.addLine(to: end)
        }
        .trim(from: 0, to: isShown ? 1 : 0)
        .stroke(Color.blue, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: Self.dashPattern, dashPhase: phase))
        .animation(.easeInOut(duration: 0.6).delay(isShown ? 0.55 : 0), value: isShown)
    }

    private func buildChip(_ title: String, width: CGFloat, isShown: Bool, delay: Double) -> some View {
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 8)
            .frame(width: width, height: 40)
            .background(ProjectsIntroPalette.tile, in: .rect(cornerRadius: 12, style: .continuous))
            .scaleEffect(isShown ? 1 : 0.6)
            .opacity(isShown ? 1 : 0)
            .animation(.spring(duration: 0.5, bounce: 0.3).delay(isShown ? delay : 0), value: isShown)
    }

    private func buildItemChip(width: CGFloat, isShown: Bool) -> some View {
        Label(ProjectsIntroCopy.iOSApp, systemImage: "apple.logo")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 8)
            .frame(width: width, height: 40)
            .background(Color.blue, in: .rect(cornerRadius: 12, style: .continuous))
            .scaleEffect(isShown ? 1 : 0.6)
            .opacity(isShown ? 1 : 0)
            .animation(.spring(duration: 0.5, bounce: 0.35), value: isShown)
    }
}

// MARK: - Page 4: project groups

/// Two groups ("Client X", "Team iOS") as uppercase section headers with mini
/// project rows. "Pocket" lifts and slides from the first group into the
/// second, then the loop puts it back.
struct ProjectsIntroProjectGroupsStage: View {

    let isActive: Bool

    var body: some View {
        ProjectsIntroStage(isActive: isActive) { isShown, isLooping in
            ProjectsIntroProjectGroupsScene(isShown: isShown, isLooping: isLooping)
        }
    }
}

/// The scene of `ProjectsIntroProjectGroupsStage`. The move runs in steps
/// (lift, slide, drop; on reset fade out, jump back, fade in), so it keeps
/// its own state, driven by the stage's `isShown`. Without looping (Reduce
/// Motion, or the page off screen) it shows the state of `isShown`, still.
private struct ProjectsIntroProjectGroupsScene: View {

    let isShown: Bool
    let isLooping: Bool

    @State private var isMoved: Bool
    @State private var isLifted = false
    @State private var isHidden = false

    /// Vertical centers on the 200pt stage: header, row, (moving row's
    /// origin), header, row, (moving row's destination).
    private enum Layout {
        static let firstHeader: CGFloat = 22
        static let trailhead: CGFloat = 46
        static let pocketOrigin: CGFloat = 78
        static let secondHeader: CGFloat = 108
        static let atlas: CGFloat = 132
        static let pocketDestination: CGFloat = 164
        static let rowHeight: CGFloat = 26
    }

    init(isShown: Bool, isLooping: Bool) {
        self.isShown = isShown
        self.isLooping = isLooping
        _isMoved = State(initialValue: isShown && !isLooping)
    }

    var body: some View {
        GeometryReader { proxy in
            let width = min(proxy.size.width - 48, 260)
            let centerX = proxy.size.width / 2

            ZStack {
                buildHeader(ProjectsIntroCopy.clientX, width: width)
                    .position(x: centerX, y: Layout.firstHeader)
                buildRow("Trailhead", width: width)
                    .position(x: centerX, y: Layout.trailhead)
                buildHeader(ProjectsIntroCopy.teamIOS, width: width)
                    .position(x: centerX, y: Layout.secondHeader)
                buildRow("Atlas", width: width)
                    .position(x: centerX, y: Layout.atlas)

                buildRow("Pocket", width: width)
                    .scaleEffect(isLifted ? 1.05 : 1)
                    .shadow(color: .black.opacity(isLifted ? 0.18 : 0), radius: isLifted ? 8 : 0, y: isLifted ? 4 : 0)
                    .opacity(isHidden ? 0 : 1)
                    .position(x: centerX, y: isMoved ? Layout.pocketDestination : Layout.pocketOrigin)
                    .zIndex(1)
            }
        }
        .task(id: isShown) { await play() }
    }

    private func play() async {
        guard isLooping else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                isMoved = isShown
                isLifted = false
                isHidden = false
            }
            return
        }
        if isShown {
            isHidden = false
            do { try await Task.sleep(for: .seconds(0.5)) } catch { return }
            withAnimation(.easeOut(duration: 0.2)) { isLifted = true }
            do { try await Task.sleep(for: .seconds(0.2)) } catch { return }
            withAnimation(.spring(duration: 0.8, bounce: 0.15)) { isMoved = true }
            do { try await Task.sleep(for: .seconds(0.75)) } catch { return }
            withAnimation(.spring(duration: 0.35, bounce: 0.3)) { isLifted = false }
        } else {
            isLifted = false
            guard isMoved else { return }
            withAnimation(.easeOut(duration: 0.2)) { isHidden = true }
            do { try await Task.sleep(for: .seconds(0.25)) } catch { return }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { isMoved = false }
            withAnimation(.easeIn(duration: 0.25)) { isHidden = false }
        }
    }

    /// Like the projects list's section headers: caption, uppercase.
    private func buildHeader(_ title: String, width: CGFloat) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .textCase(.uppercase)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 4)
            .frame(width: width, alignment: .leading)
    }

    /// A mini project row: the orange project icon and a name. Product
    /// names are sample data, not translated.
    private func buildRow(_ name: String, width: CGFloat) -> some View {
        HStack(spacing: 8) {
            Image(systemName: StackProjectCopy.systemImage)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(StackProjectCopy.color, in: .rect(cornerRadius: 5, style: .continuous))
            Text(verbatim: name)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .frame(width: width, height: Layout.rowHeight)
        .background(ProjectsIntroPalette.tile, in: .rect(cornerRadius: 8, style: .continuous))
    }
}
