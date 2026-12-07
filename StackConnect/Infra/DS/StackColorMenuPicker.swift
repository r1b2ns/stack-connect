import SwiftUI
import UIKit

/// A form row that picks one color from a dropdown, like the Firebase
/// console's color field: the row shows the title, then the selected swatch
/// and its name; the menu lists every color with its swatch, the selected one
/// checked.
///
/// Menu items render images as UIKit images, so each swatch is drawn as an
/// original-color `UIImage` (a tinted SF Symbol would come out monochrome).
struct StackColorMenuPicker<Item: Hashable>: View {

    let title: String
    let items: [Item]
    @Binding var selection: Item
    let color: (Item) -> Color
    /// The localized name of each color.
    let name: (Item) -> String

    var body: some View {
        Menu {
            Picker(title, selection: $selection) {
                ForEach(items, id: \.self) { item in
                    Label {
                        Text(name(item))
                    } icon: {
                        Image(uiImage: Self.swatch(color(item)))
                    }
                    .tag(item)
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 8) {
                // Explicit label colors: a menu label otherwise takes the tint.
                Text(title)
                    .foregroundStyle(Color(uiColor: .label))
                Spacer()
                Circle()
                    .fill(color(selection))
                    .frame(width: 14, height: 14)
                Text(name(selection))
                    .foregroundStyle(Color(uiColor: .secondaryLabel))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption)
                    .foregroundStyle(Color(uiColor: .secondaryLabel))
            }
            .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
        .accessibilityValue(name(selection))
    }

    /// A filled circle in `color`, drawn in its own colors.
    static func swatch(_ color: Color, diameter: CGFloat = 18) -> UIImage {
        let size = CGSize(width: diameter, height: diameter)
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            UIColor(color).setFill()
            UIBezierPath(ovalIn: CGRect(origin: .zero, size: size)).fill()
        }
        return image.withRenderingMode(.alwaysOriginal)
    }
}

#Preview {
    struct Demo: View {
        @State private var selection = Color.purple
        var body: some View {
            List {
                StackColorMenuPicker(
                    title: "Color",
                    items: [Color.blue, .green, .orange, .purple],
                    selection: $selection,
                    color: { $0 },
                    name: { $0.description }
                )
            }
        }
    }
    return Demo()
}
