import SwiftUI

/// A ranked list: one row per item with its name, its formatted value and a
/// bar proportional to the largest value ("Events by count", "Users by
/// country", …). Items are shown in the order given.
struct StackRankedBarList: View {

    struct Item: Identifiable, Equatable {
        let id: String
        let name: String
        let value: Double
        let formattedValue: String

        init(id: String? = nil, name: String, value: Double, formattedValue: String) {
            self.id = id ?? name
            self.name = name
            self.value = value
            self.formattedValue = formattedValue
        }
    }

    let items: [Item]
    var tint: Color = .accentColor

    private var maxValue: Double {
        items.map(\.value).max() ?? 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(items) { item in
                buildRow(item)
            }
        }
    }

    private func buildRow(_ item: Item) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.name)
                    .font(.subheadline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                Text(item.formattedValue)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
            }
            buildBar(fraction: maxValue > 0 ? item.value / maxValue : 0)
        }
        .accessibilityElement(children: .combine)
    }

    private func buildBar(fraction: Double) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(tint.opacity(0.12))
                Capsule()
                    .fill(tint)
                    .frame(width: max(proxy.size.width * fraction, fraction > 0 ? 4 : 0))
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

#Preview {
    StackRankedBarList(items: [
        .init(name: "screen_view", value: 120_400, formattedValue: "120,400"),
        .init(name: "user_engagement", value: 80_210, formattedValue: "80,210"),
        .init(name: "session_start", value: 30_002, formattedValue: "30,002")
    ], tint: .blue)
    .padding()
}
