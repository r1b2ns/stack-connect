import SwiftUI

// MARK: - Factory

@MainActor
struct CodeFilesViewFactory {
    static func build(repository: CodeRepository, account: AccountModel, ref: CodeRef, path: String) -> some View {
        CodeFilesEntry(repository: repository, account: account, ref: ref, path: path)
    }
}

// MARK: - Entry

private struct CodeFilesEntry: View {
    @StateObject private var viewModel: CodeFilesViewModel

    init(repository: CodeRepository, account: AccountModel, ref: CodeRef, path: String) {
        _viewModel = StateObject(wrappedValue: CodeFilesViewModel(repository: repository, account: account, ref: ref, path: path))
    }

    var body: some View {
        CodeFilesView(viewModel: viewModel)
    }
}

// MARK: - View

/// One directory of the code browser, pushed from the repository home's
/// Code row (the root) or a folder row: folders, then files; a folder opens
/// the next directory, a file the file viewer.
struct CodeFilesView<ViewModel: CodeFilesViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: HomeCoordinator

    private var state: CodeFilesUiState { viewModel.uiState }

    private var errorReportContext: ErrorReportContext {
        ErrorReportContext(screen: CodeFilesCopy.code, account: state.account, appName: state.repository.fullPath)
    }

    var body: some View {
        StackLoadableContent(
            isLoading: state.isLoading,
            hasContent: !state.entries.isEmpty,
            error: state.error,
            errorReportContext: errorReportContext,
            onRetry: { Task { await viewModel.refresh() } }
        ) {
            buildList()
        }
        .navigationTitle(state.title)
        .navigationBarTitleDisplayMode(.inline)
        .trackScreen(.codeFiles)
        .task { await viewModel.load() }
    }

    private func buildList() -> some View {
        List {
            if let error = state.error {
                StackInlineErrorSection(message: error, reportContext: errorReportContext)
            }
            buildEntriesSection()
        }
        .listStyle(.insetGrouped)
        .refreshable { await viewModel.refresh() }
        .accessibilityIdentifier("codeFiles.list")
    }

    /// "main · Sources/App": where this listing is, above the entries.
    private func buildLocationHeader() -> some View {
        Label {
            Text(verbatim: state.path.isEmpty ? state.ref.name : "\(state.ref.name) · \(state.path)")
                .font(.footnote.monospaced())
                .lineLimit(2)
                .truncationMode(.head)
        } icon: {
            Image(systemName: state.ref.isTag ? "tag" : "arrow.triangle.branch")
                .accessibilityHidden(true)
        }
        .foregroundStyle(.secondary)
        .textCase(nil)
        .accessibilityIdentifier("codeFiles.location")
    }

    @ViewBuilder
    private func buildEntriesSection() -> some View {
        if state.isEmpty {
            Section {
                Text(CodeFilesCopy.emptyFolder)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("codeFiles.empty")
            } header: {
                buildLocationHeader()
            }
        } else if !state.entries.isEmpty {
            Section {
                ForEach(state.entries) { entry in
                    buildEntryRow(entry)
                }
            } header: {
                buildLocationHeader()
            }
        }
    }

    @ViewBuilder
    private func buildEntryRow(_ entry: CodeTreeEntry) -> some View {
        if entry.kind == .submodule {
            CodeTreeEntryRow(entry: entry, trailing: CodeFilesCopy.submodule)
                .accessibilityIdentifier("codeFiles.entry.\(entry.path)")
        } else {
            StackTrackedButton(.codeFileEntry, on: .codeFiles) {
                if entry.isDirectory {
                    coordinator.navigateToCodeFiles(repository: state.repository, account: state.account, ref: state.ref, path: entry.path)
                } else {
                    coordinator.navigateToCodeFile(repository: state.repository, account: state.account, ref: state.ref, path: entry.path)
                }
            } label: {
                CodeTreeEntryRow(entry: entry, trailing: nil)
                    .contentShape(Rectangle())
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("codeFiles.entry.\(entry.path)")
        }
    }
}

// MARK: - Row

/// `{icon} name ——— [size] ›`: a folder (tinted folder), a file (by kind),
/// a link or a submodule.
struct CodeTreeEntryRow: View {

    let entry: CodeTreeEntry
    /// Trailing text instead of the size and chevron (a submodule).
    let trailing: String?

    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 24

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: entry.systemImage)
                .foregroundStyle(entry.isDirectory ? Color.accentColor : .secondary)
                .frame(width: iconWidth)
                .accessibilityHidden(true)
            Text(verbatim: entry.name)
                .font(entry.isDirectory ? .body.weight(.medium) : .body)
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                if let size = entry.size {
                    Text(size.formatted(.byteCount(style: .file).locale(.app)))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(entry.kind == .submodule ? [] : .isButton)
    }
}

extension CodeTreeEntry {
    /// The row's symbol: a folder, a link, a submodule, else by the file's
    /// extension (Swift, Markdown, an image, data, a plain document).
    var systemImage: String {
        switch kind {
        case .directory: return "folder.fill"
        case .symlink:   return "link"
        case .submodule: return "shippingbox"
        case .file:      return Self.fileSystemImage(name)
        }
    }

    static func fileSystemImage(_ name: String) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "swift":                                         return "swift"
        case "md", "markdown":                                return "doc.richtext"
        case "png", "jpg", "jpeg", "gif", "heic", "webp", "svg", "pdf": return "photo"
        case "json", "yml", "yaml", "toml", "plist", "xml", "xcstrings": return "curlybraces"
        case "zip", "gz", "tar", "xcframework", "a":          return "doc.zipper"
        case "sh", "rb", "py", "js", "ts", "kt", "java", "rs", "go", "c", "h", "m", "cpp", "dart": return "chevron.left.forwardslash.chevron.right"
        default:                                              return "doc.text"
        }
    }
}
