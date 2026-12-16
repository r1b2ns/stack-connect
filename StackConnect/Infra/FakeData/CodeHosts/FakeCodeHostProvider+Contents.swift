#if DEBUG
import Foundation

/// The fake data mode's code browser: one small Swift package layout for
/// every catalog repository (folders, a README, sources, a workflow, an
/// image that reads as binary).
extension FakeCodeHostProvider: CodeRepositoryContentReading {

    func directory(at path: String, ref: CodeRef, in repository: CodeRepository) async throws -> [CodeTreeEntry] {
        let repository = try entry(repository).repository
        let folder = CodeTreeEntry.normalized(path)
        let files = FakeCodeContentCatalog.files(for: repository)
        guard folder.isEmpty || files.keys.contains(where: { $0.hasPrefix(folder + "/") }) else { throw CodeHostError.notFound }
        let prefix = folder.isEmpty ? "" : folder + "/"
        var entries: [String: CodeTreeEntry] = [:]
        for (filePath, data) in files where filePath.hasPrefix(prefix) {
            let rest = filePath.dropFirst(prefix.count)
            let components = rest.split(separator: "/")
            guard let first = components.first else { continue }
            let entryPath = prefix + first
            if components.count > 1 {
                entries[entryPath] = CodeTreeEntry(name: String(first), path: entryPath, kind: .directory)
            } else {
                entries[entryPath] = CodeTreeEntry(name: String(first), path: entryPath, kind: .file, size: data.count)
            }
        }
        return CodeTreeEntry.sorted(Array(entries.values))
    }

    func file(at path: String, ref: CodeRef, in repository: CodeRepository) async throws -> CodeFileContent {
        let normalized = CodeTreeEntry.normalized(path)
        let data = try await fileData(at: normalized, ref: ref, in: repository)
        let repository = try entry(repository).repository
        return CodeFileContent(path: normalized, body: CodeFileContent.body(of: data),
                               webURL: CodeHostWebURL.sanitized(repository.webURL))
    }
}

extension FakeCodeHostProvider {
    func fileData(at path: String, ref: CodeRef, in repository: CodeRepository) async throws -> Data {
        let repository = try entry(repository).repository
        guard let data = FakeCodeContentCatalog.files(for: repository)[CodeTreeEntry.normalized(path)] else { throw CodeHostError.notFound }
        return data
    }
}

/// The files of the fake code browser, by path.
enum FakeCodeContentCatalog {

    static func files(for repository: CodeRepository) -> [String: Data] {
        let name = repository.name
        let texts: [String: String] = [
            "README.md": FakeCodeDiscoveryCatalog.readme(for: repository).text,
            "LICENSE": "MIT License\n\nCopyright (c) 2026 Northwind Labs\n",
            ".gitignore": ".build/\nDerivedData/\n*.xcuserstate\n",
            "Package.swift": """
            // swift-tools-version: 5.10
            import PackageDescription

            let package = Package(
                name: "\(name)",
                platforms: [.iOS(.v17)],
                products: [.library(name: "\(name)", targets: ["\(name)"])],
                targets: [
                    .target(name: "\(name)"),
                    .testTarget(name: "\(name)Tests", dependencies: ["\(name)"])
                ]
            )

            """,
            "Sources/\(name)/\(name).swift": """
            import Foundation

            /// The entry point of \(name).
            public struct \(name) {
                public init() {}

                /// Starts the app and loads the trails near the user, sorted by distance from the current location.
                public func start() {
                    print("Starting \(name)")
                }
            }

            """,
            "Sources/\(name)/Models/Trail.swift": """
            import Foundation

            public struct Trail: Identifiable, Hashable {
                public let id: UUID
                public var name: String
                public var lengthKilometers: Double
            }

            """,
            "Tests/\(name)Tests/\(name)Tests.swift": """
            import XCTest
            @testable import \(name)

            final class \(name)Tests: XCTestCase {
                func testStart() {
                    \(name)().start()
                }
            }

            """,
            ".github/workflows/ci.yml": """
            name: Build & Test
            on: [push, pull_request]
            jobs:
              test:
                runs-on: macos-15
                steps:
                  - uses: actions/checkout@v4
                  - run: swift test

            """
        ]
        var files = texts.mapValues { Data($0.utf8) }
        // A rendered screenshot: the README shows it (`docs/screenshot.png`).
        if let url = URL(string: FakeMedia.screenshotURL(appName: name, symbol: "map.fill", color: "2E7D32", caption: "Offline maps",
                                                         width: 1170, height: 2532)),
           let png = FakeMedia.pngData(for: url) {
            files["docs/screenshot.png"] = png
        }
        // A PNG header: shows as "can't preview".
        files["Assets/logo.png"] = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D])
        return files
    }
}
#endif
