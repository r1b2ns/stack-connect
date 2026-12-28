import SwiftUI
import UIKit

/// A form row for a whole number in a range: `{title} ——— [ 500 ]`, the
/// number in a filled, rounded input box that reads as editable (tinted
/// outline while focused, red while out of range). Tapping anywhere on the
/// row focuses it and selects the whole number, so typing replaces it; the
/// number pad has a "Done" button above it. Out-of-range or empty input is
/// kept as typed, never clamped: `value` is `nil` when the text isn't a
/// number, and the caller disables its confirm button and says the allowed
/// range (`StackNumberFieldRow.rangeMessage(_:)`). At accessibility text
/// sizes the box moves under the title.
struct StackNumberFieldRow: View {

    let title: String
    @Binding var value: Int?
    let range: ClosedRange<Int>
    var accessibilityIdentifier: String?

    @State private var text: String = ""
    @FocusState private var isFocused: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    buildTitle()
                    buildField()
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                HStack(spacing: 12) {
                    buildTitle()
                    Spacer(minLength: 8)
                    buildField()
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { isFocused = true }
        .onAppear { text = value.map(String.init) ?? "" }
        .onChange(of: text) { _, newText in
            let digits = newText.filter(\.isNumber)
            if digits != newText {
                text = digits
                return
            }
            let parsed = Self.parse(digits)
            if parsed != value { value = parsed }
        }
        .onChange(of: value) { _, newValue in
            if Self.parse(text) != newValue {
                text = newValue.map(String.init) ?? ""
            }
        }
        .onChange(of: isFocused) { _, focused in
            guard focused else { return }
            // Select the whole number once the field is first responder, so
            // typing replaces it instead of inserting before it.
            DispatchQueue.main.async {
                UIApplication.shared.sendAction(#selector(UIResponder.selectAll(_:)), to: nil, from: nil, for: nil)
            }
        }
        .toolbar {
            if isFocused {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(String(localized: "Done")) { isFocused = false }
                }
            }
        }
    }

    private func buildTitle() -> some View {
        Text(title)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func buildField() -> some View {
        TextField(title, text: $text, prompt: Text(range.lowerBound.formatted()))
            .keyboardType(.numberPad)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .font(.body.weight(.semibold))
            .foregroundStyle(isValid ? Color.primary : Color.red)
            .focused($isFocused)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minWidth: 96)
            .fixedSize(horizontal: true, vertical: false)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(.tertiarySystemFill))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: isFocused || !isValid ? 2 : 0)
            )
            .accessibilityLabel(title)
            .accessibilityIdentifier(accessibilityIdentifier ?? "")
    }

    private var borderColor: Color {
        isValid ? Color.accentColor : Color.red
    }

    private var isValid: Bool {
        guard let value else { return false }
        return range.contains(value)
    }

    /// The number in `text` (digits only), or `nil` when empty or too large.
    static func parse(_ text: String) -> Int? {
        let digits = text.filter(\.isNumber)
        guard !digits.isEmpty, digits.count <= 9 else { return nil }
        return Int(digits)
    }

    /// "Enter a number from 500 to 25,000."
    static func rangeMessage(_ range: ClosedRange<Int>) -> String {
        String(
            localized: "Enter a number from \(range.lowerBound.formatted()) to \(range.upperBound.formatted()).",
            comment: "Number field: the typed value is empty or outside the allowed range. Arguments: smallest and largest allowed values."
        )
    }
}

#Preview {
    @Previewable @State var value: Int? = 500
    @Previewable @State var other: Int? = 30_010
    Form {
        StackNumberFieldRow(title: "Limite d'utilisations", value: $value, range: 500...25_000)
        StackNumberFieldRow(title: "Number of Codes", value: $other, range: 500...25_000)
    }
}
