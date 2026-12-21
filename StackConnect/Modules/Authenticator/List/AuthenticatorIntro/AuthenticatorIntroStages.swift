import SwiftUI

// Example names on the stages are sample data (fictional accounts, service
// names as labels), not translated. Icons are the app's issuer initials
// (`StackIssuerIcon`), never logos.

// MARK: - Page 1: codes

/// Three code rows stacked: the middle one is live (App Store Connect, a
/// 6-digit code and a countdown ring that empties, then a new code); the
/// others show dots.
struct AuthenticatorIntroCodesStage: View {

    let isActive: Bool

    /// A short demo period, so the ring visibly runs out on the page.
    private static let period: TimeInterval = 6
    private static let codes = ["482 913", "118 406", "905 271", "730 552"]

    var body: some View {
        StackIntroStage(isActive: isActive) { isShown, isLooping in
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !isLooping)) { context in
                let live = Self.liveState(at: context.date, isLooping: isLooping)
                ZStack {
                    buildMaskedRow(issuer: "GitHub", account: "octo-dev")
                        .scaleEffect(0.94)
                        .opacity(isShown ? 0.55 : 0)
                        .offset(y: isShown ? -62 : 0)
                    buildMaskedRow(issuer: "Firebase", account: "Northwind")
                        .scaleEffect(0.94)
                        .opacity(isShown ? 0.55 : 0)
                        .offset(y: isShown ? 62 : 0)
                    AuthenticatorIntroCodeRow(issuer: "App Store Connect", account: "Contoso Apps") {
                        HStack(spacing: 6) {
                            Text(verbatim: live.code)
                                .font(.system(size: 18, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.blue)
                                .lineLimit(1)
                                .fixedSize()
                                .contentTransition(.numericText())
                                .animation(.snappy, value: live.code)
                            AuthenticatorIntroRing(progress: live.progress)
                        }
                    }
                    .scaleEffect(isShown ? 1 : 0.9)
                    .opacity(isShown ? 1 : 0)
                }
                .animation(.spring(duration: 0.6, bounce: 0.2), value: isShown)
            }
        }
    }

    private func buildMaskedRow(issuer: String, account: String) -> some View {
        AuthenticatorIntroCodeRow(issuer: issuer, account: account) {
            AuthenticatorIntroMaskedCode()
        }
    }

    /// The live code and the ring's fraction left. Still (the first code,
    /// two thirds left) without looping.
    private static func liveState(at date: Date, isLooping: Bool) -> (code: String, progress: Double) {
        guard isLooping else { return (codes[0], 0.65) }
        let elapsed = date.timeIntervalSinceReferenceDate
        let cycle = Int(elapsed / period)
        let progress = 1 - elapsed.truncatingRemainder(dividingBy: period) / period
        return (codes[cycle % codes.count], progress)
    }
}

// MARK: - Page 2: add

/// A QR code with a scan beam and green corners, and the three ways to add a
/// code (Scan QR Code, Choose Photo, Enter Setup Key) highlighted in turn.
struct AuthenticatorIntroAddStage: View {

    let isActive: Bool

    private static let beamCycle: TimeInterval = 1.6
    private static let optionHold: TimeInterval = 1.8
    private static let qrSide: CGFloat = 92

    private var options: [(title: String, systemImage: String)] {
        [
            (AuthenticatorIntroCopy.scanQRCode, "qrcode.viewfinder"),
            (AuthenticatorIntroCopy.choosePhoto, "photo"),
            (AuthenticatorIntroCopy.enterSetupKey, "keyboard")
        ]
    }

    var body: some View {
        StackIntroStage(isActive: isActive) { isShown, isLooping in
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !isLooping)) { context in
                let time = context.date.timeIntervalSinceReferenceDate
                let highlighted = isLooping ? Int(time / Self.optionHold) % options.count : 0
                HStack(spacing: 22) {
                    buildQR(beam: isLooping ? Self.beamPosition(at: time) : 0.5)
                        .scaleEffect(isShown ? 1 : 0.8)
                        .opacity(isShown ? 1 : 0)
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                            buildOption(option.title, systemImage: option.systemImage, isOn: index == highlighted)
                                .offset(x: isShown ? 0 : 30)
                                .opacity(isShown ? 1 : 0)
                                .animation(.spring(duration: 0.5, bounce: 0.2).delay(isShown ? 0.15 + Double(index) * 0.12 : 0),
                                           value: isShown)
                        }
                    }
                    .frame(maxWidth: 150)
                    .animation(.easeInOut(duration: 0.3), value: highlighted)
                }
                .animation(.spring(duration: 0.5, bounce: 0.25), value: isShown)
                .padding(.horizontal, 20)
            }
        }
    }

    /// 0 (top) → 1 (bottom) → 0, eased.
    private static func beamPosition(at time: TimeInterval) -> Double {
        let phase = time.truncatingRemainder(dividingBy: beamCycle * 2) / beamCycle
        let linear = phase <= 1 ? phase : 2 - phase
        return (1 - cos(linear * .pi)) / 2
    }

    private func buildQR(beam: Double) -> some View {
        let side = Self.qrSide
        return AuthenticatorIntroQRCode()
            .padding(8)
            .frame(width: side, height: side)
            .background(Color.white, in: .rect(cornerRadius: 10, style: .continuous))
            .overlay(alignment: .top) {
                Capsule()
                    .fill(Color.green)
                    .frame(height: 3)
                    .shadow(color: .green, radius: 6)
                    .padding(.horizontal, 4)
                    .offset(y: 6 + (side - 15) * beam)
            }
            .padding(8)
            .overlay {
                AuthenticatorIntroScanCorners()
                    .stroke(Color.green, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            }
    }

    private func buildOption(_ title: String, systemImage: String, isOn: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.blue)
                .frame(width: 18)
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(StackIntroPalette.tile, in: .rect(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.blue, lineWidth: 2)
                .opacity(isOn ? 1 : 0)
        }
        .opacity(isOn ? 1 : 0.45)
    }
}

/// A sample QR code (finder squares and a fixed pattern): decoration only,
/// it encodes nothing.
private struct AuthenticatorIntroQRCode: View {

    private static let size = 21
    private static let finders: [(Int, Int)] = [(0, 0), (14, 0), (0, 14)]
    /// x, y, width, height in modules.
    private static let modules: [(Int, Int, Int, Int)] = [
        (8, 1, 2, 2), (11, 0, 2, 3), (9, 4, 3, 2), (8, 8, 3, 2), (12, 8, 2, 3), (15, 8, 3, 2),
        (19, 9, 2, 3), (8, 12, 2, 2), (11, 12, 3, 2), (15, 12, 2, 3), (18, 13, 3, 2), (8, 16, 3, 2),
        (12, 15, 2, 3), (15, 17, 3, 2), (19, 17, 2, 4), (9, 19, 3, 2), (14, 19, 2, 2), (1, 8, 3, 2),
        (4, 10, 2, 3), (0, 11, 2, 2)
    ]

    var body: some View {
        Canvas { context, size in
            let unit = min(size.width, size.height) / CGFloat(Self.size)
            func rect(_ x: Int, _ y: Int, _ width: Int, _ height: Int) -> Path {
                Path(CGRect(x: CGFloat(x) * unit, y: CGFloat(y) * unit,
                            width: CGFloat(width) * unit, height: CGFloat(height) * unit))
            }
            let ink = GraphicsContext.Shading.color(.black)
            for (x, y) in Self.finders {
                context.fill(rect(x, y, 7, 7), with: ink)
                context.fill(rect(x + 1, y + 1, 5, 5), with: .color(.white))
                context.fill(rect(x + 2, y + 2, 3, 3), with: ink)
            }
            for (x, y, width, height) in Self.modules {
                context.fill(rect(x, y, width, height), with: ink)
            }
        }
    }
}

/// The scanner's four corner brackets.
private struct AuthenticatorIntroScanCorners: Shape {

    func path(in rect: CGRect) -> Path {
        let arm = rect.width * 0.24
        var path = Path()
        // Top left, top right, bottom right, bottom left.
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + arm))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + arm, y: rect.minY))
        path.move(to: CGPoint(x: rect.maxX - arm, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + arm))
        path.move(to: CGPoint(x: rect.maxX, y: rect.maxY - arm))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - arm, y: rect.maxY))
        path.move(to: CGPoint(x: rect.minX + arm, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - arm))
        return path
    }
}

// MARK: - Page 3: import

/// Google Authenticator and Bitwarden, an arrow, and a list where example
/// services slide in one by one.
struct AuthenticatorIntroImportStage: View {

    let isActive: Bool

    private static let sources = ["Google Authenticator", "Bitwarden"]
    private static let services = ["Google", "AWS", "Slack", "GitHub", "Dropbox"]

    var body: some View {
        StackIntroStage(isActive: isActive) { isShown, _ in
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Self.sources, id: \.self) { source in
                        buildSource(source)
                    }
                }
                .frame(maxWidth: 136)

                Image(systemName: "arrow.right")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .opacity(isShown ? 1 : 0.3)
                    .animation(.easeOut(duration: 0.3), value: isShown)

                buildList(isShown: isShown)
            }
            .padding(.horizontal, 16)
        }
    }

    private func buildSource(_ name: String) -> some View {
        HStack(spacing: 8) {
            StackIssuerIcon(name: name, size: 22)
            Text(verbatim: name)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(StackIntroPalette.tile, in: .rect(cornerRadius: 12, style: .continuous))
    }

    private func buildList(isShown: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(Self.services.enumerated()), id: \.offset) { index, service in
                HStack(spacing: 6) {
                    StackIssuerIcon(name: service, size: 20)
                    Text(verbatim: service)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                }
                .offset(x: isShown ? 0 : -14)
                .opacity(isShown ? 1 : 0)
                .animation(.easeOut(duration: 0.35).delay(isShown ? 0.2 + Double(index) * 0.35 : 0), value: isShown)
            }
        }
        .padding(8)
        .frame(width: 108, height: 160, alignment: .topLeading)
        .background(StackIntroPalette.tile, in: .rect(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - Page 4: tap to copy

/// A code row showing dots: a tap reveals the code and a "Code copied" toast
/// appears. Below, the Keychain and app lock line.
struct AuthenticatorIntroCopyStage: View {

    let isActive: Bool

    var body: some View {
        StackIntroStage(isActive: isActive) { isShown, isLooping in
            AuthenticatorIntroCopyScene(isShown: isShown, isLooping: isLooping)
        }
    }
}

/// The scene of `AuthenticatorIntroCopyStage`. The tap runs in steps (press,
/// release, reveal and toast), so it keeps its own state, driven by the
/// stage's `isShown`. Without looping (Reduce Motion, or the page off
/// screen) it shows the state of `isShown`, still.
private struct AuthenticatorIntroCopyScene: View {

    let isShown: Bool
    let isLooping: Bool

    @State private var isRevealed: Bool
    @State private var isPressed = false

    init(isShown: Bool, isLooping: Bool) {
        self.isShown = isShown
        self.isLooping = isLooping
        _isRevealed = State(initialValue: isShown && !isLooping)
    }

    var body: some View {
        VStack(spacing: 14) {
            AuthenticatorIntroCodeRow(issuer: "App Store Connect", account: "Contoso Apps") {
                ZStack {
                    if isRevealed {
                        Text(verbatim: "482 913")
                            .font(.system(size: 18, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.blue)
                            .lineLimit(1)
                            .fixedSize()
                    } else {
                        AuthenticatorIntroMaskedCode()
                    }
                }
                .frame(minWidth: 90, alignment: .trailing)
                .overlay {
                    Circle()
                        .fill(Color.blue.opacity(0.2))
                        .stroke(Color.blue, lineWidth: 2)
                        .frame(width: 36, height: 36)
                        .scaleEffect(isPressed ? 0.8 : 1.15)
                        .opacity(isPressed ? 1 : 0)
                }
            }

            Label(AuthenticatorIntroCopy.codeCopied, systemImage: "doc.on.doc.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color(uiColor: .systemBackground))
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Color.primary, in: Capsule())
                .opacity(isRevealed ? 1 : 0)
                .offset(y: isRevealed ? 0 : 8)

            Label(AuthenticatorIntroCopy.storedInKeychain, systemImage: "lock.fill")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 16)
        }
        .task(id: isShown) { await play() }
    }

    private func play() async {
        guard isLooping else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                isRevealed = isShown
                isPressed = false
            }
            return
        }
        if isShown {
            do { try await Task.sleep(for: .seconds(0.5)) } catch { return }
            withAnimation(.easeOut(duration: 0.2)) { isPressed = true }
            do { try await Task.sleep(for: .seconds(0.35)) } catch { return }
            withAnimation(.spring(duration: 0.4, bounce: 0.2)) {
                isPressed = false
                isRevealed = true
            }
        } else {
            withAnimation(.easeInOut(duration: 0.3)) {
                isPressed = false
                isRevealed = false
            }
        }
    }
}

// MARK: - Shared pieces

/// A mini code row on a tile: the issuer's initial icon, the service and
/// account (sample data, already resolved) and a trailing code.
private struct AuthenticatorIntroCodeRow<Trailing: View>: View {

    let issuer: String
    let account: String
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 10) {
            StackIssuerIcon(name: issuer, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: issuer)
                    .font(.system(size: 13, weight: .semibold))
                Text(verbatim: account)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            trailing()
        }
        .padding(.horizontal, 12)
        .frame(height: 52)
        .frame(maxWidth: 310)
        .background(StackIntroPalette.tile, in: .rect(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.08), radius: 6, y: 3)
        .padding(.horizontal, 14)
    }
}

/// A code hidden as dots, like "Hide codes until tapped".
private struct AuthenticatorIntroMaskedCode: View {

    var body: some View {
        Text(verbatim: StackOTPCodeText.mask(for: "000 000"))
            .font(.system(size: 18, weight: .semibold, design: .monospaced))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize()
    }
}

/// The live row's countdown: a ring that empties.
private struct AuthenticatorIntroRing: View {

    /// Fraction left (1 → full ring, 0 → empty).
    let progress: Double

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.secondary.opacity(0.25), lineWidth: 3)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(Color.blue, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 20, height: 20)
    }
}
