import SwiftUI
import UIKit

/// One tile riding `StackSyncBeltAnimation`'s belt: an app icon the caller
/// already has in memory, or an SF Symbol on a colored tile. Both are clipped
/// to the same rounded square.
enum StackSyncBeltItem: Equatable {
    /// A decoded image (ideally already downsized to the tile): drawn as is,
    /// scaled to fill.
    case image(UIImage)
    /// A white SF Symbol on `color`.
    case symbol(String, color: Color)

    /// The look when the caller passes nothing: generic app glyphs on the
    /// belt's former palette.
    static let generic: [StackSyncBeltItem] = [Color.blue, .green, .yellow, .gray]
        .map { .symbol("app.fill", color: $0) }

    static func == (lhs: StackSyncBeltItem, rhs: StackSyncBeltItem) -> Bool {
        switch (lhs, rhs) {
        case let (.image(left), .image(right)):
            return left === right
        case let (.symbol(leftName, leftColor), .symbol(rightName, rightColor)):
            return leftName == rightName && leftColor == rightColor
        default:
            return false
        }
    }
}

/// Design System decoration for "things being gathered": a conveyor belt
/// running to a box at the trailing edge, with small tiles (`items`: app
/// icons or symbols, cycled in order) riding it one after another and dropping
/// into the box, which gulps each time. Used by the Home sync card
/// (`HomeSyncBanner`), which picks the tiles.
///
/// Purely decorative: hidden from accessibility. With Reduce Motion, or
/// while the scene isn't active, the timeline is paused on a still frame
/// (tiles on the belt, the box), so it costs nothing when nobody sees it.
/// The belt, dashes and tiles are one `Canvas` per frame; the tiles are the
/// Canvas' symbols, rendered once and reused by every frame.
struct StackSyncBeltAnimation: View {

    /// The tiles, cycled along the belt. Empty draws `StackSyncBeltItem.generic`.
    var items: [StackSyncBeltItem] = StackSyncBeltItem.generic
    /// The box's color (the Projects orange by default).
    var tint: Color = .orange
    /// SF Symbol drawn on the box.
    var boxSystemImage: String = "square.stack.3d.up"

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    private var isPaused: Bool { reduceMotion || scenePhase != .active }

    private var tiles: [StackSyncBeltItem] { items.isEmpty ? StackSyncBeltItem.generic : items }

    var body: some View {
        TimelineView(.animation(paused: isPaused)) { timeline in
            let time = isPaused ? BeltMotion.stillTime : timeline.date.timeIntervalSinceReferenceDate
            GeometryReader { proxy in
                buildFrame(time: time, size: proxy.size)
            }
        }
        .frame(height: BeltMetrics.stripHeight)
        .accessibilityHidden(true)
    }

    // MARK: - Frame

    private func buildFrame(time: TimeInterval, size: CGSize) -> some View {
        let layout = BeltLayout(width: size.width)
        let motion = BeltMotion(time: time, travelDistance: layout.travelDistance)
        let tiles = tiles
        return ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                drawBelt(in: &context, layout: layout, motion: motion)
                drawItems(in: &context, layout: layout, motion: motion, tileCount: tiles.count)
            } symbols: {
                ForEach(tiles.indices, id: \.self) { index in
                    BeltTile(item: tiles[index]).tag(index)
                }
            }
            buildBox()
                .scaleEffect(motion.gulpScale, anchor: .bottom)
                .position(x: layout.boxMidX, y: BeltMetrics.boxMidY)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    private func drawBelt(in context: inout GraphicsContext, layout: BeltLayout, motion: BeltMotion) {
        let track = CGRect(x: 0, y: BeltMetrics.beltY, width: layout.beltWidth, height: BeltMetrics.beltHeight)
        let trackPath = Path(roundedRect: track, cornerRadius: BeltMetrics.beltHeight / 2)
        context.fill(trackPath, with: .color(Color(.systemGray4)))

        // Dashes moving with the tiles, clipped to the track.
        var dashes = context
        dashes.clip(to: trackPath)
        let spacing = BeltMetrics.dashSpacing
        var x = motion.dashOffset(spacing: spacing) - spacing
        while x < track.maxX {
            let dash = CGRect(x: x, y: track.minY + 1.5, width: BeltMetrics.dashWidth, height: BeltMetrics.beltHeight - 3)
            dashes.fill(Path(roundedRect: dash, cornerRadius: 1), with: .color(Color(.systemGray2)))
            x += spacing
        }
    }

    private func drawItems(in context: inout GraphicsContext, layout: BeltLayout, motion: BeltMotion, tileCount: Int) {
        guard tileCount > 0 else { return }
        for item in motion.items {
            let tileIndex = ((item.sequence % tileCount) + tileCount) % tileCount
            guard let tile = context.resolveSymbol(id: tileIndex) else { continue }
            let side = BeltMetrics.itemSide * item.scale
            let centerX = layout.itemStartX + layout.travelDistance * item.progress
            // The tile rests on the belt: its center is half a (scaled) side up.
            let centerY = BeltMetrics.beltY - 1 - side / 2
            var itemContext = context
            itemContext.opacity = item.opacity
            itemContext.translateBy(x: centerX, y: centerY)
            itemContext.scaleBy(x: item.scale, y: item.scale)
            itemContext.draw(tile, at: .zero, anchor: .center)
        }
    }

    private func buildBox() -> some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(tint)
                .overlay(Color.black.opacity(0.22))
                .frame(height: BeltMetrics.lidHeight)
            ZStack {
                tint
                Image(systemName: boxSystemImage)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(tint)
                    .brightness(-0.32)
            }
        }
        .frame(width: BeltMetrics.boxWidth, height: BeltMetrics.boxHeight)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

// MARK: - Metrics

private enum BeltMetrics {
    static let stripHeight: CGFloat = 64
    static let beltHeight: CGFloat = 8
    /// Top of the belt track.
    static let beltY: CGFloat = 52
    static let dashWidth: CGFloat = 6
    static let dashSpacing: CGFloat = 14
    static let itemSide: CGFloat = 26
    static let itemCornerRadius: CGFloat = 8
    static let boxWidth: CGFloat = 58
    static let boxHeight: CGFloat = 50
    static let lidHeight: CGFloat = 8
    /// The box stands on the strip's bottom, over the belt's end.
    static let boxMidY: CGFloat = stripHeight - boxHeight / 2 - 2
}

/// One belt tile at full size, rendered once as a Canvas symbol.
private struct BeltTile: View {

    let item: StackSyncBeltItem

    var body: some View {
        buildContent()
            .frame(width: BeltMetrics.itemSide, height: BeltMetrics.itemSide)
            .clipShape(RoundedRectangle(cornerRadius: BeltMetrics.itemCornerRadius, style: .continuous))
    }

    @ViewBuilder
    private func buildContent() -> some View {
        switch item {
        case .image(let image):
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        case .symbol(let name, let color):
            ZStack {
                color
                Image(systemName: name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
            }
        }
    }
}

/// Horizontal positions for a strip `width` wide.
private struct BeltLayout {
    let width: CGFloat

    /// Room on the trailing side for the gulp's scale (the strip clips).
    var boxMidX: CGFloat { width - BeltMetrics.boxWidth / 2 - 3 }
    /// The belt runs under the box's leading half.
    var beltWidth: CGFloat { boxMidX }
    /// Squares start just outside the leading edge…
    var itemStartX: CGFloat { -BeltMetrics.itemSide / 2 }
    /// …and vanish at the box's middle.
    var travelDistance: CGFloat { max(1, boxMidX - itemStartX) }
}

/// Where everything is at `time` (seconds): tiles leave every `interval`
/// and take `travelTime` to reach the box; they shrink and fade on their last
/// stretch, and the box gulps as each one goes in.
private struct BeltMotion {

    struct Item {
        let progress: CGFloat
        let scale: CGFloat
        let opacity: Double
        /// How many tiles left before this one: picks the tile, cycling.
        let sequence: Int
    }

    static let interval: TimeInterval = 0.9
    static let travelTime: TimeInterval = interval * 3.6
    /// Reduce Motion's frame: tiles spread on the belt, box at rest.
    static let stillTime: TimeInterval = interval * 100 + interval * 0.55

    let time: TimeInterval
    let travelDistance: CGFloat

    var items: [Item] {
        let newest = Int(floor(time / Self.interval))
        let onBelt = Int(ceil(Self.travelTime / Self.interval))
        return (0...onBelt).compactMap { back in
            let index = newest - back
            let progress = (time - Double(index) * Self.interval) / Self.travelTime
            guard progress >= 0, progress <= 1 else { return nil }
            // Last 18% of the trip: into the box.
            let entering = max(0, (progress - 0.82) / 0.18)
            return Item(
                progress: CGFloat(progress),
                scale: CGFloat(1 - 0.65 * entering),
                opacity: 1 - entering,
                sequence: index
            )
        }
    }

    /// 1 at rest, up to 1.08 right after a tile went in.
    var gulpScale: CGFloat {
        let sinceEntry = (time - Self.travelTime).truncatingRemainder(dividingBy: Self.interval)
        let phase = (sinceEntry < 0 ? sinceEntry + Self.interval : sinceEntry) / Self.interval
        guard phase < 0.3 else { return 1 }
        return 1 + 0.08 * CGFloat(sin(phase / 0.3 * .pi))
    }

    /// The dashes move at the tiles' speed.
    func dashOffset(spacing: CGFloat) -> CGFloat {
        let speed = travelDistance / CGFloat(Self.travelTime)
        let distance = CGFloat(time) * speed
        return distance.truncatingRemainder(dividingBy: spacing)
    }
}

#Preview {
    VStack(spacing: 24) {
        StackSyncBeltAnimation()
        StackSyncBeltAnimation(items: [
            .symbol("bolt.fill", color: .purple),
            .symbol("cart.fill", color: .green),
            .symbol("gamecontroller.fill", color: .blue)
        ])
        StackSyncBeltAnimation()
            .environment(\.colorScheme, .dark)
            .background(Color.black)
    }
    .padding()
}
