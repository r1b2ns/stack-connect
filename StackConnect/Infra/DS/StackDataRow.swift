import SwiftUI

/// Makes a `Button` row of a `List`/`Form` look like an ordinary data row
/// (a tester, an app, a build, a language…) instead of an action.
///
/// Why it is needed: inside a `List`/`Form` the default button style draws its
/// label in the accent tint, and `.foregroundStyle(.primary / .secondary /
/// .tertiary)` are *hierarchical* styles that resolve against that tint. A row
/// written with "primary title, secondary subtitle" therefore shows blue, light
/// blue and faint blue. Setting an explicit base colour on the button (or its
/// label) gives the hierarchy back its normal label colours while keeping the
/// native button: full-row tap, row highlight and the VoiceOver button trait.
/// Explicit colours inside the row (`.tint`, `.accent`, `.green`…) still win, so
/// a checkmark keeps the accent.
///
/// Apply it to the row's `Button` (or `StackTrackedButton`), after any
/// `.disabled` that belongs to the row, or to the button's label. Rows that are
/// meant to look like actions ("Add Tester", "See All") must not use it.
struct StackDataRowModifier: ViewModifier {

    /// `nil`: the row has no selection state. Otherwise VoiceOver reads the
    /// row as selected / not selected.
    let isSelected: Bool?

    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content
            .foregroundStyle(Self.baseColor(isEnabled: isEnabled))
            .accessibilityAddTraits(Self.traits(isSelected: isSelected))
    }

    /// The colour the row's hierarchical styles resolve against. A disabled
    /// row is dimmed like a disabled button would be. Split out so it can be
    /// unit tested.
    static func baseColor(isEnabled: Bool) -> Color {
        isEnabled ? .primary : .secondary
    }

    /// The accessibility traits added to the row. Split out so it can be unit
    /// tested.
    static func traits(isSelected: Bool?) -> AccessibilityTraits {
        isSelected == true ? .isSelected : []
    }
}

extension View {
    /// Draws this `Button` row as a data row (normal text colours) rather than
    /// as a tinted action. See `StackDataRowModifier`.
    /// - Parameter isSelected: the row's selection state for VoiceOver, or
    ///   `nil` when the row cannot be selected.
    func stackDataRow(isSelected: Bool? = nil) -> some View {
        modifier(StackDataRowModifier(isSelected: isSelected))
    }
}

#Preview {
    List {
        Button {} label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("Tinted (default)")
                Text("subtitle").font(.caption).foregroundStyle(.secondary)
            }
        }
        Button {} label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Data row")
                    Text("subtitle").font(.caption).foregroundStyle(.secondary)
                    Text("detail").font(.caption2).foregroundStyle(.tertiary)
                }
                Spacer()
                Image(systemName: "checkmark").foregroundStyle(.tint)
            }
        }
        .stackDataRow(isSelected: true)
    }
}
