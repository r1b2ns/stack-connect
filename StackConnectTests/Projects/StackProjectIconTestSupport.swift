import Foundation
@testable import StackConnect

/// An in-memory project photo store: records what was staged, committed,
/// deleted and discarded.
final class MockStackProjectIconFileStore: StackProjectIconFileStoring, @unchecked Sendable {

    struct Failure: Error {}

    private let lock = NSLock()
    private var _staged: [URL] = []
    private var _committed: [String] = []
    private var _deleted: [String] = []
    private var _discarded: [URL] = []
    private var counter = 0
    /// `commit` throws.
    var failsCommit = false

    var staged: [URL] { lock.withLock { _staged } }
    var committed: [String] { lock.withLock { _committed } }
    var deleted: [String] { lock.withLock { _deleted } }
    var discarded: [URL] { lock.withLock { _discarded } }

    func stage(_ data: Data) throws -> URL {
        lock.withLock {
            counter += 1
            let url = URL(fileURLWithPath: "/staging/staged-\(counter).jpg")
            _staged.append(url)
            return url
        }
    }

    func commit(staged: URL) throws -> String {
        try lock.withLock {
            if failsCommit { throw Failure() }
            counter += 1
            let name = "photo-\(counter).jpg"
            _committed.append(name)
            return name
        }
    }

    func url(for fileName: String) -> URL {
        URL(fileURLWithPath: "/store/\(fileName)")
    }

    func delete(fileName: String) {
        lock.withLock { _deleted.append(fileName) }
    }

    func discard(staged: URL) {
        lock.withLock { _discarded.append(staged) }
    }
}

/// A photo processor that returns fixed bytes, or fails.
struct StubStackProjectPhotoProcessor: StackProjectPhotoProcessing {
    var fails = false

    func squareJPEG(from data: Data) throws -> Data {
        if fails || data.isEmpty { throw StackProjectPhotoError.unreadable }
        return Data([0xFF, 0xD8, 0xFF])
    }
}
