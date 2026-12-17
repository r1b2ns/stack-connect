import XCTest
import SwiftUI
import UIKit
@testable import StackConnect

/// Regression guard for the key editor of `StackKeyFileInput`: after pasting a
/// long service account JSON the `TextEditor` grew with its content, so the
/// `Form` row (and the whole Add Account page) became taller than the screen.
///
/// The input is hosted the way the wizard uses it, in a `Section` of a `Form`
/// in a window, and the editor's backing `UITextView` is measured: it must stay
/// between the min and max heights and scroll its content internally.
@MainActor
final class StackKeyFileInputHeightTests: XCTestCase {

    /// iPhone 16 Pro size.
    private let windowSize = CGSize(width: 402, height: 874)

    func testLongKeyIsCappedAtMaxEditorHeightAndScrollsInside() throws {
        let textView = try hostedEditor(text: Self.longDummyJSON)

        XCTAssertEqual(textView.frame.height, 280, accuracy: 1,
                       "The editor is \(textView.frame.height) pt tall; long content must be capped at 280 pt.")
        XCTAssertGreaterThan(textView.contentSize.height, textView.frame.height,
                             "The content should overflow the capped editor.")
        XCTAssertTrue(textView.isScrollEnabled, "The capped editor must scroll its content.")
        XCTAssertTrue(textView.isEditable)
        XCTAssertTrue(textView.isSelectable)
    }

    func testCustomMaxEditorHeightIsHonoured() throws {
        let textView = try hostedEditor(text: Self.longDummyJSON, minEditorHeight: 120, maxEditorHeight: 220)

        XCTAssertEqual(textView.frame.height, 220, accuracy: 1)
    }

    func testShortKeyKeepsMinEditorHeight() throws {
        let textView = try hostedEditor(text: "{}")

        // The backing UITextView measures a little over the SwiftUI frame's
        // minimum; what matters is that a short key doesn't hit the cap.
        XCTAssertGreaterThanOrEqual(textView.frame.height, 200)
        XCTAssertLessThan(textView.frame.height, 280)
    }

    // MARK: - Helpers

    /// Hosts the input in a `Form` section, like the Account Wizard, lays it
    /// out empty, then sets `text` the way a paste does, and returns the
    /// `UITextView` behind its `TextEditor` once laid out again.
    private func hostedEditor(
        text: String,
        minEditorHeight: CGFloat = 200,
        maxEditorHeight: CGFloat = 280,
        file: StaticString = #filePath, line: UInt = #line
    ) throws -> UITextView {
        let model = TextModel()
        let host = UIHostingController(rootView: HostedInput(
            model: model, minEditorHeight: minEditorHeight, maxEditorHeight: maxEditorHeight
        ))
        let window = UIWindow(frame: CGRect(origin: .zero, size: windowSize))
        window.rootViewController = host
        window.makeKeyAndVisible()
        addTeardownBlock { window.isHidden = true }

        settle(host)
        model.text = text
        settle(host)

        let textView = try XCTUnwrap(views(of: UITextView.self, in: host.view).first,
                                     "No UITextView found behind the TextEditor.", file: file, line: line)
        XCTAssertEqual(textView.text, text, "The text did not reach the editor.", file: file, line: line)
        return textView
    }

    private func settle(_ host: UIViewController) {
        for _ in 0..<10 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            host.view.layoutIfNeeded()
        }
    }

    private final class TextModel: ObservableObject {
        @Published var text = ""
    }

    private struct HostedInput: View {
        @ObservedObject var model: TextModel
        let minEditorHeight: CGFloat
        let maxEditorHeight: CGFloat

        var body: some View {
            Form {
                Section {
                    StackKeyFileInput(
                        title: "Service Account Key (JSON)",
                        text: $model.text,
                        importTitle: "Import .json file",
                        allowedContentTypes: [.json],
                        minEditorHeight: minEditorHeight,
                        maxEditorHeight: maxEditorHeight
                    )
                }
            }
        }
    }

    private func views<T: UIView>(of type: T.Type, in root: UIView) -> [T] {
        var found: [T] = []
        if let match = root as? T { found.append(match) }
        for subview in root.subviews { found += views(of: type, in: subview) }
        return found
    }

    /// A dummy service-account-shaped JSON (no real key), ~2,000 characters
    /// over ~60 lines, the size of a real one.
    private static let longDummyJSON: String = {
        let keyLines = (1...26).map { "DUMMYKEYLINE\($0)ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123" }
        return """
        {
          "type": "service_account",
          "project_id": "dummy-project-12345",
          "private_key_id": "0000000000000000000000000000000000000000",
          "private_key": "-----BEGIN PRIVATE KEY-----\\n\(keyLines.joined(separator: "\\n"))\\n-----END PRIVATE KEY-----\\n",
          "client_email": "dummy@dummy-project-12345.iam.gserviceaccount.com",
          "client_id": "000000000000000000000",
          "auth_uri": "https://accounts.google.com/o/oauth2/auth",
          "token_uri": "https://oauth2.googleapis.com/token"
        }
        """
    }()
}
