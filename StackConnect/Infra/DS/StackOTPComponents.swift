import SwiftUI

// MARK: - Countdown ring

/// A circular countdown: a ring that empties as `progress` goes from 1 to 0,
/// with the seconds left in the middle. Red while `isWarning`.
struct StackCountdownRing: View {

    /// Fraction left (1 → full ring, 0 → empty).
    let progress: Double
    let secondsRemaining: Int
    var isWarning = false
    var size: CGFloat = 28

    private var tint: Color { isWarning ? .red : .accentColor }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.secondary.opacity(0.2), lineWidth: 3)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 1), value: progress)
            Text("\(secondsRemaining)")
                .font(.system(size: size * 0.38, weight: .semibold).monospacedDigit())
                .foregroundStyle(isWarning ? .red : .secondary)
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "\(secondsRemaining) seconds left", comment: "Accessibility: seconds before a two-factor code changes."))
    }
}

// MARK: - Code text

/// A one-time code in large monospaced digits ("123 456"), red while
/// `isWarning`, or dots while `isMasked`.
struct StackOTPCodeText: View {

    /// The formatted code ("123 456").
    let code: String
    var isWarning = false
    var isMasked = false
    var font: Font = .system(.title, design: .rounded, weight: .semibold)

    var body: some View {
        Text(isMasked ? Self.mask(for: code) : code)
            .font(font.monospacedDigit())
            .foregroundStyle(isWarning && !isMasked ? Color.red : Color.primary)
            .contentTransition(.numericText())
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .accessibilityLabel(isMasked
                ? String(localized: "Code hidden", comment: "Accessibility: a two-factor code masked until tapped.")
                : code)
    }

    /// "••• •••" with the same shape as the code.
    static func mask(for code: String) -> String {
        String(code.map { $0 == " " ? " " : "•" })
    }
}

// MARK: - Issuer color

/// The background color of an issuer icon, as a 0xRRGGBB value.
///
/// Well-known services get their recognisable brand color, matched
/// case-insensitively on any word of the name ("Apple ID" → Apple, "Google
/// Cloud" → Google) or on the name without spaces ("Digital Ocean"). Any
/// other name is hashed (FNV-1a over its lowercased UTF-8, so the same name
/// gets the same color on every launch and device, unlike `hashValue`) into
/// a palette of well-separated colors.
///
/// Every color keeps the white initial readable: the palette and the brand
/// colors are ≥ 4.5:1 against white, except Firebase orange (3.1:1) and
/// GitLab (4.1:1), still above the 3:1 needed by the large bold initial.
enum StackIssuerColor {

    /// Brand colors, first match wins (Firebase before Google).
    static let known: [(names: [String], hex: UInt32)] = [
        (["firebase"], 0xE8710A),
        (["apple", "icloud"], 0x1C1C1E),
        (["google", "gmail", "youtube"], 0x1A73E8),
        (["github"], 0x24292F),
        (["gitlab"], 0xE24329),
        (["expo"], 0x4630EB),
        (["aws", "amazon"], 0xB35A00),
        (["microsoft", "azure", "outlook", "xbox"], 0x0078D4),
        (["atlassian", "jira", "bitbucket", "confluence"], 0x0052CC),
        (["slack"], 0x4A154B),
        (["heroku"], 0x430098),
        (["vercel"], 0x000000),
        (["npm"], 0xCB3837),
        (["docker"], 0x1D63ED),
        (["stripe"], 0x635BFF),
        (["discord"], 0x5865F2),
        (["dropbox"], 0x0061FF),
        (["meta", "facebook", "instagram"], 0x0866FF),
        (["cloudflare"], 0xC2410C),
        (["digitalocean"], 0x0069FF),
        (["sentry"], 0x362D59),
        (["linear"], 0x5E6AD2),
        (["bitwarden"], 0x175DDC),
        (["okta"], 0x00297A)
    ]

    /// Unknown issuers: ten hues, each ≥ 5:1 against white.
    static let palette: [UInt32] = [
        0x0B63CE, // blue
        0x00796B, // teal
        0x2E7D32, // green
        0x3949AB, // indigo
        0x7B1FA2, // purple
        0xC2185B, // pink
        0xC62828, // red
        0xA64B00, // burnt orange
        0x455A64, // slate
        0x6D4C41  // brown
    ]

    static func hex(for name: String) -> UInt32 {
        let lowercased = name.lowercased()
        let words = lowercased.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let joined = words.joined()
        for entry in known where entry.names.contains(where: { words.contains($0) || joined == $0 }) {
            return entry.hex
        }
        let trimmed = lowercased.trimmingCharacters(in: .whitespacesAndNewlines)
        return palette[Int(stableHash(trimmed) % UInt32(palette.count))]
    }

    /// 32-bit FNV-1a: deterministic across launches, processes and devices.
    static func stableHash(_ string: String) -> UInt32 {
        var hash: UInt32 = 0x811C9DC5
        for byte in string.utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 0x0100_0193
        }
        return hash
    }

    static func color(hex: UInt32) -> Color {
        Color(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

// MARK: - Issuer icon

/// The initial of a service on a colored rounded square. The color comes
/// from `StackIssuerColor`: the brand color of a well-known service, or a
/// stable one picked from the name.
struct StackIssuerIcon: View {

    let name: String
    var size: CGFloat = 36

    static func color(for name: String) -> Color {
        StackIssuerColor.color(hex: StackIssuerColor.hex(for: name))
    }

    private var initial: String {
        name.trimmingCharacters(in: .whitespaces).first.map { String($0).uppercased() } ?? "?"
    }

    var body: some View {
        Text(initial)
            .font(.system(size: size * 0.5, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Self.color(for: name))
            .clipShape(RoundedRectangle(cornerRadius: size * 0.225))
            .accessibilityHidden(true)
    }
}

#Preview {
    VStack(spacing: 16) {
        HStack {
            StackIssuerIcon(name: "GitHub")
            StackOTPCodeText(code: "123 456")
            StackCountdownRing(progress: 0.6, secondsRemaining: 18)
        }
        HStack {
            StackIssuerIcon(name: "AWS")
            StackOTPCodeText(code: "987 654", isWarning: true)
            StackCountdownRing(progress: 0.1, secondsRemaining: 3, isWarning: true)
        }
        StackOTPCodeText(code: "987 654", isMasked: true)
    }
    .padding()
}
