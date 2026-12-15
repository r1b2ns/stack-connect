import SwiftUI

// MARK: - Page

/// Page 1 of 3: the profile's example on a drawn lock screen (Live Activity,
/// then the notification sliding in and opening), looping while shown.
struct PushOnboardingLivePageView: View {

    let example: PushIntroExample

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            StackStepHeader(eyebrow: PushOnboardingCopy.introEyebrow(page: 1), eyebrowColor: .pushOnboardingPurple,
                            title: example.title, message: example.body)
            PushOnboardingLockScreenView(example: example)
            Text(example.foot)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("pushOnboarding.live.foot")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Lock screen

/// The drawn lock screen (prototype wallpaper: radial gradients over a dark
/// linear one, no Apple artwork), 356 pt tall. An image to VoiceOver,
/// described by the example. With Reduce Motion the loop still plays, as
/// cross-fades only.
struct PushOnboardingLockScreenView: View {

    let example: PushIntroExample

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tick = 0

    private var timeline: PushIntroTimeline { PushIntroTimeline(live: example.live) }

    var body: some View {
        ZStack(alignment: .top) {
            PushOnboardingWallpaper()

            VStack(spacing: 14) {
                Text(Date.now, format: .dateTime.hour(.defaultDigits(amPM: .omitted)).minute())
                    .font(.system(size: 56, weight: .semibold))
                    .foregroundStyle(.white)
                    .monospacedDigit()
                if let live = example.live {
                    buildLiveActivity(PushOnboardingCatalog.liveFrame(live, tick: tick))
                        .opacity(timeline.isLiveVisible(at: tick) ? 1 : 0)
                        .offset(y: reduceMotion || timeline.isLiveVisible(at: tick) ? 0 : 12)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.top, 22)
            .padding(.bottom, 16)

            buildNotification()

            buildRichOverlay()
        }
        .frame(height: 356)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .dynamicTypeSize(...DynamicTypeSize.large)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel(example.accessibilityLabel)
        .accessibilityIdentifier("pushOnboarding.live.lockScreen")
        .task(id: example) { await loop() }
    }

    private func loop() async {
        tick = 0
        while !Task.isCancelled {
            try? await Task.sleep(for: PushIntroTimeline.tickInterval)
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.45, dampingFraction: 0.85)) {
                tick = timeline.next(after: tick)
            }
        }
    }

    // MARK: Notification

    /// With a Live Activity the notification slides down over it from the
    /// top; without one it rises in under the clock.
    @ViewBuilder
    private func buildNotification() -> some View {
        let isVisible = timeline.isNotificationVisible(at: tick)
        let notification = example.notification
        StackNotificationBannerRow(monogram: notification.monogram, color: notification.color, title: notification.title,
                                   message: notification.body, when: PushOnboardingCopy.now, style: .lockScreen)
            .padding(.horizontal, 10)
            .padding(.top, example.live == nil ? 96 : 10)
            .offset(y: offset(isVisible: isVisible))
            .opacity(isVisible ? 1 : 0)
    }

    private func offset(isVisible: Bool) -> CGFloat {
        guard !reduceMotion, !isVisible else { return 0 }
        return example.live == nil ? 28 : -120
    }

    // MARK: Rich

    private func buildRichOverlay() -> some View {
        let isVisible = timeline.isRichVisible(at: tick)
        return ZStack {
            Rectangle().fill(.ultraThinMaterial)
            Color(red: 10 / 255, green: 10 / 255, blue: 14 / 255).opacity(0.55)
            StackRichNotificationCard(content: PushOnboardingCatalog.rich(example.rich), when: PushOnboardingCopy.now)
                .padding(10)
                .scaleEffect(isVisible || reduceMotion ? 1 : 0.92)
        }
        .environment(\.colorScheme, .dark)
        .opacity(isVisible ? 1 : 0)
        .allowsHitTesting(false)
    }

    // MARK: Live Activity

    private func buildLiveActivity(_ frame: PushLiveActivityFrame) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text(verbatim: frame.monogram)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(frame.iconForeground)
                    .frame(width: 30, height: 30)
                    .background(frame.iconBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 0) {
                    Text(frame.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(frame.subtitle)
                        .font(.caption)
                        .foregroundStyle(Color(white: 0.68))
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                PushOnboardingPulsingText(text: frame.status, color: frame.statusColor, isPulsing: frame.isPulsing && !reduceMotion)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.18))
                    Capsule().fill(frame.statusColor).frame(width: proxy.size.width * frame.progress)
                }
            }
            .frame(height: 6)
            HStack {
                Text(frame.step)
                Spacer(minLength: 8)
                Text(frame.elapsed)
                    .monospacedDigit()
            }
            .font(.caption)
            .foregroundStyle(Color(white: 0.82))
            .lineLimit(1)
        }
        .foregroundStyle(.white)
        .padding(14)
        .background(Color(red: 40 / 255, green: 40 / 255, blue: 48 / 255).opacity(0.92),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// A status that fades in and out while it is running.
private struct PushOnboardingPulsingText: View {
    let text: String
    let color: Color
    let isPulsing: Bool

    @State private var isDim = false

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .lineLimit(1)
            .opacity(isPulsing && isDim ? 0.45 : 1)
            .animation(isPulsing ? .easeInOut(duration: 0.7).repeatForever(autoreverses: true) : .default, value: isDim)
            .onAppear { isDim = isPulsing }
            .onChange(of: isPulsing) { _, pulsing in isDim = pulsing }
    }
}

// MARK: - Wallpaper

/// The prototype's own wallpaper: four radial glows over #1B1446 → #0B0B24.
struct PushOnboardingWallpaper: View {
    var body: some View {
        GeometryReader { proxy in
            let size = max(proxy.size.width, proxy.size.height)
            ZStack {
                LinearGradient(colors: [.pushHex(0x1B1446), .pushHex(0x0B0B24)], startPoint: .top, endPoint: .bottom)
                glow(Color(red: 1, green: 140 / 255, blue: 90 / 255).opacity(0.85), at: UnitPoint(x: 0.15, y: 1.05), radius: size * 0.6)
                glow(Color(red: 236 / 255, green: 72 / 255, blue: 153 / 255).opacity(0.7), at: UnitPoint(x: 0.95, y: 0.8), radius: size * 0.5)
                glow(Color(red: 56 / 255, green: 120 / 255, blue: 1).opacity(0.9), at: UnitPoint(x: 0.8, y: -0.1), radius: size * 0.6)
                glow(Color(red: 124 / 255, green: 58 / 255, blue: 237 / 255).opacity(0.85), at: UnitPoint(x: 0, y: 0.2), radius: size * 0.5)
            }
        }
        .accessibilityHidden(true)
    }

    private func glow(_ color: Color, at center: UnitPoint, radius: CGFloat) -> some View {
        RadialGradient(colors: [color, color.opacity(0)], center: center, startRadius: 0, endRadius: radius)
    }
}
