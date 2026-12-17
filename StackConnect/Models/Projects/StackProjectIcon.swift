import Foundation

// MARK: - Icon

/// What a project's tile shows, as the user picked it in the editor's
/// "Project Icon" sheet. `nil` on a project (every project saved before icons
/// existed) is the default look: the Projects glyph on the project's color.
///
/// Stored as a flat JSON object with a stable `type` discriminator, e.g.
/// `{"type":"symbol","name":"bolt.fill"}`. A type this version can't read
/// decodes as no icon (the default look) instead of failing the project.
enum StackProjectIcon: Hashable, Sendable {
    /// The project's initials on its color.
    case initials
    /// One of `StackProjectIcon.symbols` on the project's color.
    case symbol(String)
    /// A square photo kept on this device (`StackProjectIconFileStoring`):
    /// only its file name is stored, never the image.
    case photo(fileName: String)
    /// The store icon of one of the project's apps: a reference to the item,
    /// so the project follows when the app changes its icon. Falls back to
    /// the default look once the item is no longer linked.
    case app(StackProjectItem)

    /// The sheet's tab that edits this icon.
    var kind: Kind {
        switch self {
        case .initials, .symbol: return .symbol
        case .photo:             return .photo
        case .app:               return .app
        }
    }

    /// The tabs of the "Project Icon" sheet (and the `kind` analytics value).
    enum Kind: String, CaseIterable, Hashable, Sendable, Identifiable {
        case symbol
        case photo
        case app

        var id: String { rawValue }
    }

    /// The analytics value of the chosen source (never a name or a file).
    var analyticsValue: String {
        switch self {
        case .initials: return "initials"
        case .symbol:   return "symbol"
        case .photo:    return "photo"
        case .app:      return "app"
        }
    }

    // MARK: Symbols

    /// The glyph of the default look (and of the Projects card).
    static let defaultSymbol = "square.stack.3d.up.fill"

    /// The symbols the sheet offers, the default look's first: every
    /// section's symbols, in order. Persisted as SF Symbol names: never
    /// rename one (only add). All exist on iOS 17.
    static let symbols: [String] = SymbolSection.allCases.flatMap(\.symbols)

    /// The labeled groups of the sheet's Symbol tab. Each symbol is in
    /// exactly one section; the first holds the initials and the default.
    enum SymbolSection: String, CaseIterable, Hashable, Sendable, Identifiable {
        case general
        case workAndMoney
        case technology
        case mediaAndCommunication
        case healthAndLeisure
        case natureAndPlaces

        var id: String { rawValue }

        var symbols: [String] {
            switch self {
            case .general:
                return [
                    StackProjectIcon.defaultSymbol,
                    "bolt.fill",
                    "star.fill",
                    "heart.fill",
                    "folder.fill",
                    "sparkles",
                    "flag.fill",
                    "trophy.fill",
                    "puzzlepiece.fill"
                ]
            case .workAndMoney:
                return [
                    "briefcase.fill",
                    "chart.bar.fill",
                    "cart.fill",
                    "creditcard.fill",
                    "dollarsign.circle.fill",
                    "gift.fill",
                    "calendar",
                    "clock.fill",
                    "book.fill",
                    "graduationcap.fill"
                ]
            case .technology:
                return [
                    "globe",
                    "chevron.left.forwardslash.chevron.right",
                    "terminal.fill",
                    "cpu.fill",
                    "server.rack",
                    "ant.fill",
                    "hammer.fill",
                    "wrench.and.screwdriver.fill",
                    "shield.fill",
                    "atom",
                    "gamecontroller.fill"
                ]
            case .mediaAndCommunication:
                return [
                    "music.note",
                    "headphones",
                    "camera.fill",
                    "photo.fill",
                    "film.fill",
                    "paintbrush.fill",
                    "bubble.left.and.bubble.right.fill",
                    "envelope.fill",
                    "bell.fill",
                    "paperplane.fill"
                ]
            case .healthAndLeisure:
                return [
                    "cross.case.fill",
                    "figure.run",
                    "dumbbell.fill",
                    "fork.knife",
                    "cup.and.saucer.fill",
                    "airplane",
                    "car.fill"
                ]
            case .natureAndPlaces:
                return [
                    "leaf.fill",
                    "pawprint.fill",
                    "sun.max.fill",
                    "flame.fill",
                    "cloud.fill",
                    "house.fill",
                    "building.2.fill",
                    "map.fill"
                ]
            }
        }
    }

    /// Whether `item` can lend its icon: App Store and Google Play apps
    /// (Firebase projects and repositories have no store icon).
    static func canLendIcon(_ item: StackProjectItem) -> Bool {
        switch item {
        case .appStoreApp, .googlePlayApp: return true
        case .firebaseProject, .repository, .unknown: return false
        }
    }

    // MARK: Initials

    /// "Contoso Mobile" → "VM", "Contoso" → "V": the first letter of the first
    /// two words, uppercased. `nil` when the name has no letter or digit.
    static func initials(of name: String) -> String? {
        let words = name
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        let letters = words.prefix(2).compactMap(\.first).map { String($0).uppercased() }
        let joined = letters.joined()
        return joined.isEmpty ? nil : joined
    }
}

// MARK: - Codable

extension StackProjectIcon: Codable {

    /// The persisted `type` values. Must never change.
    private enum KindKey: String {
        case initials, symbol, photo, app
    }

    private enum CodingKeys: String, CodingKey {
        case type, name, fileName, item
    }

    /// Unknown types and malformed values throw: `StackProject` decodes the
    /// icon with `try?`, so they read as the default look.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawType = try container.decode(String.self, forKey: .type)
        switch KindKey(rawValue: rawType) {
        case .initials:
            self = .initials
        case .symbol:
            self = .symbol(try container.decode(String.self, forKey: .name))
        case .photo:
            let fileName = try container.decode(String.self, forKey: .fileName)
            guard StackProjectIconFileName.isValid(fileName) else {
                throw DecodingError.dataCorruptedError(forKey: .fileName, in: container, debugDescription: "Invalid photo file name")
            }
            self = .photo(fileName: fileName)
        case .app:
            let item = try container.decode(StackProjectItem.self, forKey: .item)
            guard Self.canLendIcon(item) else {
                throw DecodingError.dataCorruptedError(forKey: .item, in: container, debugDescription: "Item without a store icon")
            }
            self = .app(item)
        case nil:
            throw DecodingError.dataCorruptedError(forKey: .type, in: container, debugDescription: "Unknown icon type \(rawType)")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .initials:
            try container.encode(KindKey.initials.rawValue, forKey: .type)
        case .symbol(let name):
            try container.encode(KindKey.symbol.rawValue, forKey: .type)
            try container.encode(name, forKey: .name)
        case .photo(let fileName):
            try container.encode(KindKey.photo.rawValue, forKey: .type)
            try container.encode(fileName, forKey: .fileName)
        case .app(let item):
            try container.encode(KindKey.app.rawValue, forKey: .type)
            try container.encode(item, forKey: .item)
        }
    }
}

// MARK: - File name

/// A photo's file name as the file store writes it: a bare name (no folder,
/// no `..`), so a stored value can never point outside the store's folder.
enum StackProjectIconFileName {
    static func isValid(_ fileName: String) -> Bool {
        !fileName.isEmpty
            && fileName.count <= 128
            && !fileName.contains("/")
            && !fileName.contains("\\")
            && !fileName.hasPrefix(".")
    }
}

// MARK: - Appearance

/// A project's color and icon, written together by the editor.
struct StackProjectAppearance: Hashable, Sendable {
    var color: StackProjectColor?
    var icon: StackProjectIcon?

    init(color: StackProjectColor? = nil, icon: StackProjectIcon? = nil) {
        self.color = color
        self.icon = icon
    }
}

// MARK: - Tile

/// A project's tile, resolved for drawing (`StackProjectIconView`): the
/// icon's look, with every fallback applied.
struct StackProjectTile: Hashable, Sendable {

    enum Content: Hashable, Sendable {
        /// An SF Symbol on the project's color (the default look included).
        case symbol(String)
        /// The project's initials on its color.
        case initials(String)
        /// A square photo file (a saved one, or one staged by the editor).
        case photo(URL)
        /// An app's store icon; `title` is the app's name (VoiceOver).
        case app(iconURL: URL, title: String)
    }

    var content: Content
    /// `nil`: the default Projects tint.
    var color: StackProjectColor?

    /// The default look: the Projects glyph on the default tint.
    static let `default` = StackProjectTile(content: .symbol(StackProjectIcon.defaultSymbol), color: nil)

    init(content: Content, color: StackProjectColor?) {
        self.content = content
        self.color = color
    }

    /// The tile of `icon`, falling back to the default glyph on `color`:
    /// initials of a name without letters, an app no longer in `items` or
    /// without a known icon, a symbol this version doesn't offer.
    /// `stagedPhoto` (a photo picked in the editor, not saved yet) wins.
    init(
        name: String,
        appearance: StackProjectAppearance,
        items: [StackProjectItem],
        stagedPhoto: URL? = nil,
        photoURL: (String) -> URL,
        app: (StackProjectItem) -> (iconURL: URL, title: String)?
    ) {
        let fallback = Content.symbol(StackProjectIcon.defaultSymbol)
        let content: Content
        if let stagedPhoto {
            content = .photo(stagedPhoto)
        } else {
            switch appearance.icon {
            case nil:
                content = fallback
            case .initials:
                content = StackProjectIcon.initials(of: name).map(Content.initials) ?? fallback
            case .symbol(let name):
                content = StackProjectIcon.symbols.contains(name) ? .symbol(name) : fallback
            case .photo(let fileName):
                content = .photo(photoURL(fileName))
            case .app(let item):
                if items.contains(item), let app = app(item) {
                    content = .app(iconURL: app.iconURL, title: app.title)
                } else {
                    content = fallback
                }
            }
        }
        self.init(content: content, color: appearance.color)
    }
}

extension StackProject {
    var appearance: StackProjectAppearance {
        StackProjectAppearance(color: color, icon: icon)
    }

    /// The icon as drawn now: `nil` (the default look) when it is an app
    /// that is no longer linked to the project.
    var effectiveIcon: StackProjectIcon? {
        if case .app(let item) = icon, !items.contains(item) { return nil }
        return icon
    }
}
