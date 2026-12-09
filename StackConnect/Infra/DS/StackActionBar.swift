import SwiftUI

/// The bottom action bar of a detail screen (App Store version detail, Google
/// Play release detail): buttons on the system `.bar` material, disabled with a
/// spinner while an action runs. Attach with `.safeAreaInset(edge: .bottom)`.
struct StackActionBar<Content: View>: View {

    let isBusy: Bool
    let content: Content

    init(isBusy: Bool = false, @ViewBuilder content: () -> Content) {
        self.isBusy = isBusy
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            content
                .padding(.horizontal)
                .padding(.vertical, 8)
        }
        .background(.bar)
        .disabled(isBusy)
        .overlay {
            if isBusy {
                ProgressView()
            }
        }
    }
}

/// Label of an action bar button: icon + title, full width, 12 pt corners.
/// `.filled` is white on `color`; `.outlined` is `color` on a 2 pt border;
/// `.disabled` is a dark grey title on a light grey fill (readable, 4.5:1
/// or more in light and dark, unlike a faded `.filled`), for a button that
/// stays visible while it can't be used.
struct StackActionButtonLabel: View {

    enum Style {
        case filled
        case outlined
        case disabled
    }

    /// `.disabled`'s fill and title: #E5E5EA / #545458 in light (5.9:1),
    /// #3A3A3C / #C7C7CC in dark (6.8:1).
    static let disabledFill = dynamic(light: 0xE5E5EA, dark: 0x3A3A3C)
    static let disabledTitle = dynamic(light: 0x545458, dark: 0xC7C7CC)

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
                           blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
        })
    }

    let title: String
    var icon: String? = nil
    let color: Color
    var style: Style = .filled

    var body: some View {
        HStack(spacing: 8) {
            if let icon {
                Image(systemName: icon)
            }
            Text(title)
                .fontWeight(.semibold)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .foregroundStyle(titleColor)
        .background(fillColor)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay {
            if style == .outlined {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(color, lineWidth: 2)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 12))
    }

    private var titleColor: Color {
        switch style {
        case .filled:   return .white
        case .outlined: return color
        case .disabled: return Self.disabledTitle
        }
    }

    private var fillColor: Color {
        switch style {
        case .filled:   return color
        case .outlined: return .clear
        case .disabled: return Self.disabledFill
        }
    }
}

/// Button style for a `StackActionButtonLabel`: dims only while pressed.
/// `.plain` also fades a disabled button (about half opacity), which turns the
/// `.disabled` label's 5.9:1 grey into about 2.3:1; a custom style is not
/// faded, so the label alone shows the off state.
struct StackActionButtonStyle: ButtonStyle {

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

/// A detail row with an icon tile, a title, an optional caption and progress
/// bar, and an optional chevron: `{tile} {title / caption / progress} {›}`.
/// Render it as a `Button`'s label when it navigates.
struct StackSubtitleRow: View {

    let icon: String
    let iconColor: Color
    let title: String
    var subtitle: String? = nil
    /// `0...1`; draws a thin progress bar under the caption.
    var progress: Double? = nil
    var progressTint: Color = .teal
    var showsChevron: Bool = true

    var body: some View {
        HStack(spacing: 12) {
            StackIconTile(systemName: icon, color: iconColor)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                    .foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let progress {
                    ProgressView(value: min(max(progress, 0), 1))
                        .tint(progressTint)
                        .padding(.top, 4)
                }
            }

            Spacer(minLength: 0)

            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
