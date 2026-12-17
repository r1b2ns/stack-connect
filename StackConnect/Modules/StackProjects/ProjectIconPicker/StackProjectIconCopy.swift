import Foundation

/// The texts of a project's icon: the editor's header and the "Project
/// Icon" sheet. Public copy never names a store (App Review).
enum StackProjectIconCopy {

    static var sheetTitle: String {
        String(localized: "projects.icon.title", defaultValue: "Project Icon",
               comment: "Projects: title of the sheet that picks a project's icon; also the VoiceOver label of the icon preview.")
    }

    static var change: String {
        String(localized: "projects.icon.change", defaultValue: "Change Icon",
               comment: "Projects: button under the icon preview of the project editor; opens the Project Icon sheet.")
    }

    static var editorCaption: String {
        String(localized: "projects.icon.caption", defaultValue: "A symbol, a photo or the icon of one of the project's apps.",
               comment: "Projects: caption under the Change Icon button of the project editor.")
    }

    // MARK: Tabs

    static var symbolTab: String {
        String(localized: "projects.icon.tab.symbol", defaultValue: "Symbol",
               comment: "Projects: Project Icon sheet, segment (and section) of the color with initials or a symbol.")
    }

    static var photoTab: String {
        String(localized: "projects.icon.tab.photo", defaultValue: "Photo",
               comment: "Projects: Project Icon sheet, segment of a photo from the library or the camera; also VoiceOver name of a photo icon.")
    }

    static var appsTab: String {
        String(localized: "projects.icon.tab.apps", defaultValue: "Apps",
               comment: "Projects: Project Icon sheet, segment listing the icons of the project's apps.")
    }

    static func title(of kind: StackProjectIcon.Kind) -> String {
        switch kind {
        case .symbol: return symbolTab
        case .photo:  return photoTab
        case .app:    return appsTab
        }
    }

    // MARK: Symbol tab

    static var color: String {
        String(localized: "Color", comment: "Projects: title of the project color picker.")
    }

    static var initials: String {
        String(localized: "projects.icon.initials", defaultValue: "Initials",
               comment: "Projects: Project Icon sheet, the option that shows the project's initials instead of a symbol (VoiceOver name).")
    }

    static var selected: String {
        String(localized: "projects.icon.selected", defaultValue: "Selected",
               comment: "Projects: Project Icon sheet, VoiceOver value of the chosen symbol, initials or app.")
    }

    /// Title of a labeled group of the Symbol tab.
    static func title(of section: StackProjectIcon.SymbolSection) -> String {
        switch section {
        case .general:
            return String(localized: "projects.icon.section.general", defaultValue: "General", comment: "Projects: Project Icon sheet, Symbol tab: title of the group of general symbols.")
        case .workAndMoney:
            return String(localized: "projects.icon.section.work", defaultValue: "Work & Money", comment: "Projects: Project Icon sheet, Symbol tab: title of the group of work and money symbols.")
        case .technology:
            return String(localized: "projects.icon.section.technology", defaultValue: "Technology", comment: "Projects: Project Icon sheet, Symbol tab: title of the group of technology symbols.")
        case .mediaAndCommunication:
            return String(localized: "projects.icon.section.media", defaultValue: "Media & Communication", comment: "Projects: Project Icon sheet, Symbol tab: title of the group of media and communication symbols.")
        case .healthAndLeisure:
            return String(localized: "projects.icon.section.leisure", defaultValue: "Health & Leisure", comment: "Projects: Project Icon sheet, Symbol tab: title of the group of health and leisure symbols.")
        case .natureAndPlaces:
            return String(localized: "projects.icon.section.nature", defaultValue: "Nature & Places", comment: "Projects: Project Icon sheet, Symbol tab: title of the group of nature and places symbols.")
        }
    }

    /// VoiceOver name of a symbol of `StackProjectIcon.symbols`.
    static func symbolName(_ name: String) -> String {
        switch name {
        case "square.stack.3d.up.fill":
            return String(localized: "projects.icon.symbol.stack", defaultValue: "Stack", comment: "Projects: VoiceOver name of the stacked squares symbol (the default project icon).")
        case "bolt.fill":
            return String(localized: "projects.icon.symbol.bolt", defaultValue: "Bolt", comment: "Projects: VoiceOver name of the lightning bolt symbol of a project icon.")
        case "folder.fill":
            return String(localized: "projects.icon.symbol.folder", defaultValue: "Folder", comment: "Projects: VoiceOver name of the folder symbol of a project icon.")
        case "star.fill":
            return String(localized: "projects.icon.symbol.star", defaultValue: "Star", comment: "Projects: VoiceOver name of the star symbol of a project icon.")
        case "heart.fill":
            return String(localized: "projects.icon.symbol.heart", defaultValue: "Heart", comment: "Projects: VoiceOver name of the heart symbol of a project icon.")
        case "cart.fill":
            return String(localized: "projects.icon.symbol.cart", defaultValue: "Cart", comment: "Projects: VoiceOver name of the shopping cart symbol of a project icon.")
        case "globe":
            return String(localized: "projects.icon.symbol.globe", defaultValue: "Globe", comment: "Projects: VoiceOver name of the globe symbol of a project icon.")
        case "gamecontroller.fill":
            return String(localized: "projects.icon.symbol.game", defaultValue: "Game Controller", comment: "Projects: VoiceOver name of the game controller symbol of a project icon.")
        case "leaf.fill":
            return String(localized: "projects.icon.symbol.leaf", defaultValue: "Leaf", comment: "Projects: VoiceOver name of the leaf symbol of a project icon.")
        case "briefcase.fill":
            return String(localized: "projects.icon.symbol.briefcase", defaultValue: "Briefcase", comment: "Projects: VoiceOver name of the briefcase symbol of a project icon.")
        case "book.fill":
            return String(localized: "projects.icon.symbol.book", defaultValue: "Book", comment: "Projects: VoiceOver name of the book symbol of a project icon.")
        case "music.note":
            return String(localized: "projects.icon.symbol.music", defaultValue: "Music", comment: "Projects: VoiceOver name of the music note symbol of a project icon.")
        case "car.fill":
            return String(localized: "projects.icon.symbol.car", defaultValue: "Car", comment: "Projects: VoiceOver name of the car symbol of a project icon.")
        case "cross.case.fill":
            return String(localized: "projects.icon.symbol.health", defaultValue: "First Aid Kit", comment: "Projects: VoiceOver name of the first aid kit symbol of a project icon.")
        case "chart.bar.fill":
            return String(localized: "projects.icon.symbol.chart", defaultValue: "Chart", comment: "Projects: VoiceOver name of the bar chart symbol of a project icon.")
        case "sparkles":
            return String(localized: "projects.icon.symbol.sparkles", defaultValue: "Sparkles", comment: "Projects: VoiceOver name of the sparkles symbol of a project icon.")
        case "flag.fill":
            return String(localized: "projects.icon.symbol.flag", defaultValue: "Flag", comment: "Projects: VoiceOver name of the flag symbol of a project icon.")
        case "trophy.fill":
            return String(localized: "projects.icon.symbol.trophy", defaultValue: "Trophy", comment: "Projects: VoiceOver name of the trophy symbol of a project icon.")
        case "puzzlepiece.fill":
            return String(localized: "projects.icon.symbol.puzzle", defaultValue: "Puzzle Piece", comment: "Projects: VoiceOver name of the puzzle piece symbol of a project icon.")
        case "creditcard.fill":
            return String(localized: "projects.icon.symbol.creditcard", defaultValue: "Credit Card", comment: "Projects: VoiceOver name of the credit card symbol of a project icon.")
        case "dollarsign.circle.fill":
            return String(localized: "projects.icon.symbol.money", defaultValue: "Money", comment: "Projects: VoiceOver name of the dollar sign in a circle symbol of a project icon.")
        case "gift.fill":
            return String(localized: "projects.icon.symbol.gift", defaultValue: "Gift", comment: "Projects: VoiceOver name of the gift box symbol of a project icon.")
        case "calendar":
            return String(localized: "projects.icon.symbol.calendar", defaultValue: "Calendar", comment: "Projects: VoiceOver name of the calendar symbol of a project icon.")
        case "clock.fill":
            return String(localized: "projects.icon.symbol.clock", defaultValue: "Clock", comment: "Projects: VoiceOver name of the clock symbol of a project icon.")
        case "graduationcap.fill":
            return String(localized: "projects.icon.symbol.education", defaultValue: "Graduation Cap", comment: "Projects: VoiceOver name of the graduation cap symbol of a project icon.")
        case "chevron.left.forwardslash.chevron.right":
            return String(localized: "projects.icon.symbol.code", defaultValue: "Code", comment: "Projects: VoiceOver name of the code brackets symbol of a project icon.")
        case "terminal.fill":
            return String(localized: "projects.icon.symbol.terminal", defaultValue: "Terminal", comment: "Projects: VoiceOver name of the terminal window symbol of a project icon.")
        case "cpu.fill":
            return String(localized: "projects.icon.symbol.cpu", defaultValue: "Processor", comment: "Projects: VoiceOver name of the processor chip symbol of a project icon.")
        case "server.rack":
            return String(localized: "projects.icon.symbol.server", defaultValue: "Server", comment: "Projects: VoiceOver name of the server rack symbol of a project icon.")
        case "ant.fill":
            return String(localized: "projects.icon.symbol.bug", defaultValue: "Bug", comment: "Projects: VoiceOver name of the ant (software bug) symbol of a project icon.")
        case "hammer.fill":
            return String(localized: "projects.icon.symbol.hammer", defaultValue: "Hammer", comment: "Projects: VoiceOver name of the hammer symbol of a project icon.")
        case "wrench.and.screwdriver.fill":
            return String(localized: "projects.icon.symbol.tools", defaultValue: "Tools", comment: "Projects: VoiceOver name of the wrench and screwdriver symbol of a project icon.")
        case "shield.fill":
            return String(localized: "projects.icon.symbol.shield", defaultValue: "Shield", comment: "Projects: VoiceOver name of the shield symbol of a project icon.")
        case "atom":
            return String(localized: "projects.icon.symbol.atom", defaultValue: "Atom", comment: "Projects: VoiceOver name of the atom symbol of a project icon.")
        case "headphones":
            return String(localized: "projects.icon.symbol.headphones", defaultValue: "Headphones", comment: "Projects: VoiceOver name of the headphones symbol of a project icon.")
        case "camera.fill":
            return String(localized: "projects.icon.symbol.camera", defaultValue: "Camera", comment: "Projects: VoiceOver name of the camera symbol of a project icon.")
        case "photo.fill":
            return String(localized: "projects.icon.symbol.photo", defaultValue: "Picture", comment: "Projects: VoiceOver name of the picture (landscape photo) symbol of a project icon.")
        case "film.fill":
            return String(localized: "projects.icon.symbol.film", defaultValue: "Film", comment: "Projects: VoiceOver name of the film strip symbol of a project icon.")
        case "paintbrush.fill":
            return String(localized: "projects.icon.symbol.paintbrush", defaultValue: "Paintbrush", comment: "Projects: VoiceOver name of the paintbrush symbol of a project icon.")
        case "bubble.left.and.bubble.right.fill":
            return String(localized: "projects.icon.symbol.chat", defaultValue: "Chat", comment: "Projects: VoiceOver name of the two speech bubbles symbol of a project icon.")
        case "envelope.fill":
            return String(localized: "projects.icon.symbol.mail", defaultValue: "Envelope", comment: "Projects: VoiceOver name of the envelope symbol of a project icon.")
        case "bell.fill":
            return String(localized: "projects.icon.symbol.bell", defaultValue: "Bell", comment: "Projects: VoiceOver name of the bell symbol of a project icon.")
        case "paperplane.fill":
            return String(localized: "projects.icon.symbol.paperplane", defaultValue: "Paper Plane", comment: "Projects: VoiceOver name of the paper plane symbol of a project icon.")
        case "figure.run":
            return String(localized: "projects.icon.symbol.run", defaultValue: "Running", comment: "Projects: VoiceOver name of the running figure symbol of a project icon.")
        case "dumbbell.fill":
            return String(localized: "projects.icon.symbol.dumbbell", defaultValue: "Dumbbell", comment: "Projects: VoiceOver name of the dumbbell symbol of a project icon.")
        case "fork.knife":
            return String(localized: "projects.icon.symbol.food", defaultValue: "Fork and Knife", comment: "Projects: VoiceOver name of the fork and knife symbol of a project icon.")
        case "cup.and.saucer.fill":
            return String(localized: "projects.icon.symbol.coffee", defaultValue: "Coffee Cup", comment: "Projects: VoiceOver name of the cup and saucer symbol of a project icon.")
        case "airplane":
            return String(localized: "projects.icon.symbol.airplane", defaultValue: "Airplane", comment: "Projects: VoiceOver name of the airplane symbol of a project icon.")
        case "pawprint.fill":
            return String(localized: "projects.icon.symbol.paw", defaultValue: "Paw Print", comment: "Projects: VoiceOver name of the paw print symbol of a project icon.")
        case "sun.max.fill":
            return String(localized: "projects.icon.symbol.sun", defaultValue: "Sun", comment: "Projects: VoiceOver name of the sun symbol of a project icon.")
        case "flame.fill":
            return String(localized: "projects.icon.symbol.flame", defaultValue: "Flame", comment: "Projects: VoiceOver name of the flame symbol of a project icon.")
        case "cloud.fill":
            return String(localized: "projects.icon.symbol.cloud", defaultValue: "Cloud", comment: "Projects: VoiceOver name of the cloud symbol of a project icon.")
        case "house.fill":
            return String(localized: "projects.icon.symbol.house", defaultValue: "House", comment: "Projects: VoiceOver name of the house symbol of a project icon.")
        case "building.2.fill":
            return String(localized: "projects.icon.symbol.buildings", defaultValue: "Buildings", comment: "Projects: VoiceOver name of the office buildings symbol of a project icon.")
        case "map.fill":
            return String(localized: "projects.icon.symbol.map", defaultValue: "Map", comment: "Projects: VoiceOver name of the map symbol of a project icon.")
        default:
            return symbolTab
        }
    }

    // MARK: Photo tab

    static var chooseFromLibrary: String {
        String(localized: "projects.icon.photo.library", defaultValue: "Choose from Library",
               comment: "Projects: Project Icon sheet, Photo tab: picks a photo from the photo library.")
    }

    static var takePhoto: String {
        String(localized: "projects.icon.photo.camera", defaultValue: "Take Photo",
               comment: "Projects: Project Icon sheet, Photo tab: opens the camera.")
    }

    static var photoFooter: String {
        String(localized: "projects.icon.photo.footer", defaultValue: "The photo is cropped to a square and stays on this device only.",
               comment: "Projects: Project Icon sheet, footer of the Photo tab.")
    }

    static var photoError: String {
        String(localized: "projects.icon.photo.error", defaultValue: "This photo couldn't be used. Try another one.",
               comment: "Projects: Project Icon sheet, Photo tab: the picked photo couldn't be read or saved.")
    }

    // MARK: Apps tab

    /// Never names a store (App Review).
    static var appsFooter: String {
        String(localized: "projects.icon.apps.footer", defaultValue: "Only mobile apps with an icon show up. When the app changes its icon in the store, the project follows.",
               comment: "Projects: Project Icon sheet, footer of the Apps tab. Do not name any store.")
    }

    static var noAppsTitle: String {
        String(localized: "projects.icon.apps.empty.title", defaultValue: "No Apps with an Icon",
               comment: "Projects: Project Icon sheet, Apps tab: the project has no mobile app with an icon.")
    }

    static var noAppsMessage: String {
        String(localized: "projects.icon.apps.empty.message", defaultValue: "Link an app to this project to use its icon.",
               comment: "Projects: Project Icon sheet, Apps tab: message under the empty state.")
    }
}
