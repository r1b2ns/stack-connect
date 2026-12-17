import SwiftUI

// Building blocks of step-by-step flows on a grouped background (the
// first-launch onboarding): a header, a progress bar, page dots, selectable
// tiles, bullets, a sync status, a color picker and the bottom buttons.

// MARK: - Header

/// `EYEBROW` / large title / message, left-aligned, at the top of a step.
struct StackStepHeader: View {

    var eyebrow: String?
    var eyebrowColor: Color = .accentColor
    let title: String
    var message: String?
    /// The welcome pages' bigger title.
    var isProminent = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let eyebrow {
                Text(eyebrow)
                    .font(.footnote.weight(.semibold))
                    .textCase(.uppercase)
                    .foregroundStyle(eyebrowColor)
            }
            Text(title)
                .font(isProminent ? .largeTitle.weight(.bold) : .title.weight(.bold))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let message {
                Text(message)
                    .font(isProminent ? .body : .subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Progress

/// A segmented progress bar: `current` of `total` segments filled.
struct StackStepProgressBar: View {

    let current: Int
    let total: Int
    let accessibilityText: String
    var tint: Color = .accentColor
    /// Each segment's width; `nil` shares the whole width (the New Release
    /// wizard's bar).
    var segmentWidth: CGFloat? = 26

    var body: some View {
        HStack(spacing: segmentWidth == nil ? 4 : 5) {
            ForEach(0..<max(total, 0), id: \.self) { index in
                Capsule()
                    .fill(index < current ? tint : Color(.systemGray4))
                    .frame(width: segmentWidth, height: segmentWidth == nil ? 4 : 5)
                    .frame(maxWidth: segmentWidth == nil ? .infinity : nil)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }
}

// MARK: - Top bar

/// The top bar of a step-by-step flow: `leading` (Back) on the left,
/// `trailing` (Skip) on the right and `center` (the progress bar) always on
/// the bar's horizontal center, whichever side buttons are shown and however
/// long their localized titles are. Each side gets at most the room left
/// beside the centered content, so a long title truncates instead of
/// pushing or covering it.
struct StackFlowTopBar<Leading: View, Center: View, Trailing: View>: View {

    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var center: () -> Center
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        StackFlowTopBarLayout {
            leading()
                .lineLimit(1)
                .layoutValue(key: StackFlowTopBarSlot.self, value: .leading)
            center()
                .layoutValue(key: StackFlowTopBarSlot.self, value: .center)
            trailing()
                .lineLimit(1)
                .layoutValue(key: StackFlowTopBarSlot.self, value: .trailing)
        }
        .font(.body)
        .padding(.horizontal, 20)
        .frame(minHeight: 44)
        .padding(.top, 8)
    }
}

private enum StackFlowTopBarSlot: LayoutValueKey {
    case leading, center, trailing
    static let defaultValue = StackFlowTopBarSlot.center
}

/// Centers the `.center` subview on the full width and fits the side ones
/// in the room left on each side (minus `spacing`). Subviews are found by
/// slot, not by index, so an absent side or center is simply skipped.
private struct StackFlowTopBarLayout: Layout {

    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let height = sizes.map(\.height).max() ?? 0
        let naturalWidth = sizes.map(\.width).reduce(0, +) + spacing * 2
        return CGSize(width: proposal.width ?? naturalWidth, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let centerWidth = subviews
            .filter { $0[StackFlowTopBarSlot.self] == .center }
            .map { min($0.sizeThatFits(.unspecified).width, bounds.width) }
            .max() ?? 0
        let sideWidth = max(0, (bounds.width - centerWidth) / 2 - (centerWidth > 0 ? spacing : 0))

        for subview in subviews {
            switch subview[StackFlowTopBarSlot.self] {
            case .center:
                subview.place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center,
                              proposal: ProposedViewSize(width: centerWidth, height: bounds.height))
            case .leading:
                subview.place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading,
                              proposal: ProposedViewSize(width: sideWidth, height: bounds.height))
            case .trailing:
                subview.place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing,
                              proposal: ProposedViewSize(width: sideWidth, height: bounds.height))
            }
        }
    }
}

/// The page indicator of a short walkthrough.
struct StackPageDots: View {

    let current: Int
    let total: Int
    let accessibilityText: String

    var body: some View {
        HStack(spacing: 8) {
            ForEach(1...max(total, 1), id: \.self) { page in
                Circle()
                    .fill(page == current ? Color.accentColor : Color(.systemGray4))
                    .frame(width: 8, height: 8)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }
}

// MARK: - Bullets

/// `• text`, the dot in `color`.
struct StackBulletRow: View {

    let text: String
    var color: Color = .accentColor

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                .accessibilityHidden(true)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Selectable tile

/// A card of a single-choice grid (`{icon} {title} {subtitle}`), outlined
/// in the accent color when selected.
struct StackSelectableTile: View {

    let title: String
    var subtitle: String?
    var systemImage: String?
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.title3)
                        .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle {
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 2)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Sync status

/// "◌ Syncing", "✓ Synced", or an orange "Sync failed" with an optional retry.
struct StackSyncStatusLabel: View {

    enum Status: Hashable {
        case syncing
        case synced
        case failed
    }

    let status: Status
    let syncingTitle: String
    let syncedTitle: String
    let failedTitle: String
    var retryTitle: String?
    var onRetry: (() -> Void)?

    var body: some View {
        HStack(spacing: 6) {
            switch status {
            case .syncing:
                ProgressView()
                    .controlSize(.small)
                Text(syncingTitle)
                    .foregroundStyle(.secondary)
            case .synced:
                Image(systemName: "checkmark")
                    .fontWeight(.semibold)
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)
                Text(syncedTitle)
                    .foregroundStyle(.green)
            case .failed:
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                Text(failedTitle)
                    .foregroundStyle(.orange)
                if let retryTitle, let onRetry {
                    Button(retryTitle, action: onRetry)
                        .font(.footnote.weight(.semibold))
                        .buttonStyle(.borderless)
                }
            }
        }
        .font(.footnote)
    }
}

// MARK: - Color swatches

/// A row of color swatches, the selected one ringed.
struct StackColorSwatchPicker<Item: Hashable>: View {

    let items: [Item]
    @Binding var selection: Item
    let color: (Item) -> Color
    /// VoiceOver name of each color.
    let name: (Item) -> String

    var body: some View {
        HStack(spacing: 12) {
            ForEach(items, id: \.self) { item in
                Button {
                    selection = item
                } label: {
                    Circle()
                        .fill(color(item))
                        .frame(width: 34, height: 34)
                        .overlay(
                            Circle()
                                .strokeBorder(Color(.label), lineWidth: item == selection ? 3 : 0)
                                .padding(-4)
                        )
                        .padding(4)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(name(item))
                .accessibilityAddTraits(item == selection ? [.isButton, .isSelected] : .isButton)
            }
        }
    }
}

// MARK: - Chips

/// A neutral chip, optionally led by a small tile (`StackIconTile`).
struct StackTagChip: View {

    let title: String
    var systemImage: String?
    var tint: Color = .gray

    var body: some View {
        HStack(spacing: 6) {
            if let systemImage {
                StackIconTile(systemName: systemImage, color: tint, size: 20, font: .caption2)
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(.footnote)
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .padding(.leading, systemImage == nil ? 10 : 4)
        .padding(.trailing, 10)
        .padding(.vertical, 4)
        .background(Color(.tertiarySystemFill), in: Capsule())
    }
}

// MARK: - Bottom buttons

/// The bottom of a flow step: an optional accessory (page dots), the
/// primary button and an optional secondary one, on the step's background.
struct StackFlowActionBar<Accessory: View>: View {

    let primaryTitle: String
    var isPrimaryEnabled = true
    var isPrimaryBusy = false
    var primaryIdentifier: String?
    /// The primary button's fill (the accent color by default).
    var primaryTint: Color = .accentColor
    let primary: () -> Void
    var secondaryTitle: String?
    var isSecondaryEnabled = true
    var secondaryIdentifier: String?
    var secondary: () -> Void = {}
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        VStack(spacing: 8) {
            accessory()
            Button(action: primary) {
                ZStack {
                    Text(primaryTitle)
                        .opacity(isPrimaryBusy ? 0 : 1)
                    if isPrimaryBusy {
                        ProgressView()
                            .tint(.white)
                    }
                }
            }
            .buttonStyle(StackBigButtonStyle(tint: primaryTint))
            .disabled(!isPrimaryEnabled || isPrimaryBusy)
            .accessibilityIdentifier(primaryIdentifier ?? "")
            if let secondaryTitle {
                Button(secondaryTitle, action: secondary)
                    .font(.body)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .disabled(isPrimaryBusy || !isSecondaryEnabled)
                    .accessibilityIdentifier(secondaryIdentifier ?? "")
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }
}

extension StackFlowActionBar where Accessory == EmptyView {
    init(
        primaryTitle: String,
        isPrimaryEnabled: Bool = true,
        isPrimaryBusy: Bool = false,
        primaryIdentifier: String? = nil,
        primaryTint: Color = .accentColor,
        primary: @escaping () -> Void,
        secondaryTitle: String? = nil,
        isSecondaryEnabled: Bool = true,
        secondaryIdentifier: String? = nil,
        secondary: @escaping () -> Void = {}
    ) {
        self.init(primaryTitle: primaryTitle, isPrimaryEnabled: isPrimaryEnabled, isPrimaryBusy: isPrimaryBusy,
                  primaryIdentifier: primaryIdentifier, primaryTint: primaryTint, primary: primary, secondaryTitle: secondaryTitle,
                  isSecondaryEnabled: isSecondaryEnabled, secondaryIdentifier: secondaryIdentifier, secondary: secondary,
                  accessory: { EmptyView() })
    }
}

// MARK: - Character counter

/// "32/40" under a capped text field; orange from `warningFrom`.
struct StackCharacterCounter: View {

    let count: Int
    let limit: Int
    var warningFrom: Int? = nil
    /// VoiceOver, e.g. "32 of 40 characters".
    let accessibilityText: String

    private var isWarning: Bool { count >= (warningFrom ?? limit) }

    var body: some View {
        Text(verbatim: "\(count.formatted())/\(limit.formatted())")
            .font(.caption.monospacedDigit())
            .foregroundStyle(isWarning ? Color.orange : Color.secondary)
            .accessibilityLabel(accessibilityText)
    }
}
