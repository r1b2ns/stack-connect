import SwiftUI
import UIKit

/// A project's tile (`StackProjectTile`), wherever a project shows: the
/// projects list, the move-into-group and repository "Add to Project"
/// sheets, the editor's preview and the icon sheet. A rounded square of
/// `size` points (grows with Dynamic Type like `StackIconTile`).
///
/// A photo that can't be read (deleted, not restored) and an app icon that
/// fails to load draw the default look on the project's color.
struct StackProjectIconView: View {

    let tile: StackProjectTile
    var size: CGFloat = 32

    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    private var scaledSize: CGFloat { size * scale }
    private var cornerRadius: CGFloat { scaledSize * 0.225 }

    var body: some View {
        switch tile.content {
        case .symbol(let name):
            buildSymbol(name)
        case .initials(let initials):
            Text(verbatim: initials)
                .font(.system(size: scaledSize * (initials.count > 1 ? 0.4 : 0.48), weight: .semibold, design: .rounded))
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .foregroundStyle(.white)
                .frame(width: scaledSize, height: scaledSize)
                .background(tint)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        case .photo(let url):
            StackProjectPhotoImage(url: url, size: scaledSize, cornerRadius: cornerRadius) {
                buildSymbol(StackProjectIcon.defaultSymbol)
            }
        case .app(let iconURL, _):
            StackAppIcon(url: iconURL, size: scaledSize, cornerRadius: cornerRadius) {
                buildSymbol(StackProjectIcon.defaultSymbol)
            }
        }
    }

    private var tint: Color {
        tile.color?.color ?? StackProjectCopy.color
    }

    private func buildSymbol(_ name: String) -> some View {
        // `StackIconTile` scales itself: pass the unscaled size. Row-sized
        // tiles keep the list's `.body` glyph (the look before icons).
        StackIconTile(systemName: name, color: tint, size: size,
                      font: size <= 36 ? .body : .system(size: size * 0.42 * scale, weight: .semibold))
    }
}

// MARK: - Photo

/// A project photo file, read off the main thread and kept in memory.
private struct StackProjectPhotoImage<Fallback: View>: View {

    let url: URL
    let size: CGFloat
    let cornerRadius: CGFloat
    @ViewBuilder let fallback: () -> Fallback

    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            } else if failed {
                fallback()
            } else {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color(.tertiarySystemFill))
                    .frame(width: size, height: size)
            }
        }
        .task(id: url) {
            if let cached = StackProjectPhotoCache.shared.image(for: url) {
                image = cached
                failed = false
                return
            }
            let loaded = await StackProjectPhotoCache.shared.load(url)
            image = loaded
            failed = loaded == nil
        }
    }
}

/// The decoded project photos. File names are unique per photo, so an entry
/// never goes stale.
final class StackProjectPhotoCache: @unchecked Sendable {

    static let shared = StackProjectPhotoCache()

    private let cache = NSCache<NSURL, UIImage>()

    init() {
        cache.countLimit = 64
    }

    func image(for url: URL) -> UIImage? {
        cache.object(forKey: url as NSURL)
    }

    func load(_ url: URL) async -> UIImage? {
        let image = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return UIImage(data: data)?.preparingForDisplay()
        }.value
        if let image {
            cache.setObject(image, forKey: url as NSURL)
        }
        return image
    }
}

// MARK: - Accessibility

extension StackProjectTile {
    /// What VoiceOver reads for the tile: "Bolt, Purple", "Initials, Blue",
    /// "Photo", or the app's name.
    var accessibilityDescription: String {
        let colorName = (color ?? .orange).name
        switch content {
        case .symbol(let name):
            return [StackProjectIconCopy.symbolName(name), colorName].joined(separator: ", ")
        case .initials:
            return [StackProjectIconCopy.initials, colorName].joined(separator: ", ")
        case .photo:
            return StackProjectIconCopy.photoTab
        case .app(_, let title):
            return title
        }
    }
}
