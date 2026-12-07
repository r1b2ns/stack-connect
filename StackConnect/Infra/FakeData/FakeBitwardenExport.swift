#if DEBUG
import Foundation

/// DEBUG-only: lets the UI tests reach the Bitwarden import preview without
/// the system file picker. With the fake data mode on and
/// `-StackFakeBitwardenExport YES`, Add › Import from Bitwarden reads this
/// sample export (written to the temporary directory) instead of opening the
/// picker. Invented codes only.
enum FakeBitwardenExport {

    static let argumentKey = "StackFakeBitwardenExport"

    static func fileURLIfRequested(
        mode: FakeDataMode = .current,
        defaults: UserDefaults = .standard
    ) -> URL? {
        guard mode.isEnabled, defaults.bool(forKey: argumentKey) else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fake-bitwarden-export.json")
        do {
            try Data(sample.utf8).write(to: url, options: .atomic)
            return url
        } catch {
            Log.print.error("[FakeData] Writing the sample Bitwarden export failed: \(error.localizedDescription)")
            return nil
        }
    }

    private static let sample = """
    {
      "encrypted": false,
      "items": [
        {
          "id": "0F6B3C1A-7E2D-4D59-9B0E-1A2B3C4D5E60",
          "type": 1,
          "name": "Dropbox",
          "login": {
            "username": "dana@example.com",
            "totp": "otpauth://totp/Dropbox:dana@example.com?secret=JBSWY3DPEHPK3PXP&issuer=Dropbox"
          }
        },
        {
          "id": "6D1E2F3A-4B5C-4D6E-8F70-8192A3B4C5D6",
          "type": 1,
          "name": "Slack",
          "login": {
            "username": "dana",
            "totp": "otpauth://totp/Slack:dana?secret=KRSXG5CTMVRXEZLU&issuer=Slack"
          }
        }
      ]
    }
    """
}
#endif
