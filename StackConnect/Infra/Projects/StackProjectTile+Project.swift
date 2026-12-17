import Foundation

extension StackProjectTile {
    /// A saved project's tile. An app icon needs `inventory` (the app's
    /// cached icon URL): without it, or once the app is unlinked or its icon
    /// unknown, the tile falls back to the default look on the project's color.
    init(
        project: StackProject,
        inventory: StackProjectInventory?,
        files: StackProjectIconFileStoring = StackProjectIconFileStore.shared
    ) {
        self.init(
            name: project.name,
            appearance: project.appearance,
            items: project.items,
            photoURL: files.url(for:),
            app: { item in
                inventory?.resolve(item).flatMap { resolved in resolved.iconURL.map { ($0, resolved.title) } }
            }
        )
    }
}
