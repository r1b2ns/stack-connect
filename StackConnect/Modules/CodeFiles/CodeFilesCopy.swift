import Foundation

/// The user-facing strings of the code browser (repository home's Code row,
/// a directory, a file). Keyed `code.files.*`.
enum CodeFilesCopy {

    static let code = String(localized: "code.files.code", defaultValue: "Code",
                             comment: "Repository home: row of the branch card that opens the repository's files at the selected branch (code browser), and the browser's title at the root.")
    static let emptyFolder = String(localized: "code.files.emptyFolder", defaultValue: "This folder is empty.",
                                    comment: "Code browser: a folder with no files.")
    static let binaryTitle = String(localized: "code.files.binary.title", defaultValue: "Can’t Preview This File",
                                    comment: "Code browser, file viewer: title when the file is binary (an image, an archive) and can't be shown as text.")
    static let tooLargeTitle = String(localized: "code.files.tooLarge.title", defaultValue: "File Too Large to Preview",
                                      comment: "Code browser, file viewer: title when the file is too large to show in the app.")
    static let submodule = String(localized: "code.files.submodule", defaultValue: "Submodule",
                                  comment: "Code browser: trailing text of a row that is a git submodule (another repository, not browsable here).")

    /// "Open it on GitHub to see it.".
    static func previewMessage(_ host: CodeHostKind) -> String {
        String(localized: "code.files.preview.message", defaultValue: "Open it on \(host.displayName) to see it.",
               comment: "Code browser, file viewer: under the binary / too large title. The placeholder is GitHub, GitLab or Azure DevOps.")
    }
}
