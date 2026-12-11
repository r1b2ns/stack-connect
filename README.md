<h1 align="center">StackConnect</h1>

<p align="center">
  A free, open-source iPhone and iPad app for <b>App Store Connect</b>, <b>Firebase</b> and your code on <b>GitHub</b>, <b>GitLab</b> and <b>Azure DevOps</b>.<br />
  Ship releases, review pull requests, follow pipelines and get your 2FA codes, all in one app.<br />
  Your keys stay in the Keychain, there is no server in between, and you can inspect every request the app makes.
</p>

<p align="center">
  <a href="https://github.com/r1b2ns/stack-connect/actions/workflows/ci.yml"><img src="https://github.com/r1b2ns/stack-connect/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
  <a href="https://github.com/r1b2ns/stack-connect/releases/latest"><img src="https://img.shields.io/github/v/release/r1b2ns/stack-connect" alt="Latest release" /></a>
  <img src="https://img.shields.io/badge/iOS%20%7C%20iPadOS-17%2B-blue" alt="iOS and iPadOS 17+" />
  <img src="https://img.shields.io/badge/SwiftUI-orange" alt="SwiftUI" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green" alt="MIT license" /></a>
</p>

<p align="center">
  <a href="https://apps.apple.com/app/apple-store/id6761390987?pt=128637380&ct=github-readme&mt=8"><img src="https://developer.apple.com/assets/elements/badges/download-on-the-app-store.svg" alt="Download on the App Store" height="44" /></a><br />
  <a href="https://r1b2ns.github.io/stack-connect/">Website</a> · <a href="https://r1b2ns.github.io/stack-connect/pt/">Site em português</a>
</p>

<p align="center">
  <img src=".github/assets/social-preview.png" alt="StackConnect: open-source App Store Connect and Firebase app for iPhone and iPad, with a built-in authenticator and live CI/CD pipelines" />
</p>

<p align="center">
  <img src=".github/assets/demo.gif" width="300" alt="StackConnect demo: from the Home dashboard to the Authenticator tab, where two-factor codes refresh and copy with one tap" />
</p>

## Why StackConnect

The official App Store Connect app is a good monitor, but most of the work still sends you to the website: editing metadata, creating a version and submitting it, certificates and profiles, team roles. StackConnect does that work from your phone, and puts the rest of your release work next to it: Firebase, your repositories, pull requests and CI/CD pipelines on GitHub, GitLab and Azure DevOps, and the two-factor codes you need to sign in.

Because it holds keys that can ship your builds, it is built to be verifiable:

- **No StackConnect server.** The app talks directly to the official APIs of Apple (App Store Connect), Google (Firebase), GitHub, GitLab and Azure DevOps.
- **Credentials stay in the iOS Keychain.** Sharing an account with a teammate uses an encrypted file (AES-256-GCM), scoped to the apps you choose.
- **Network Audit.** *Settings › Privacy › Network Audit* lists every request the app sends and receives, with secrets masked. Open any request to inspect it, or export the log to review it yourself.
- **Open source, MIT-licensed.** Read the code, build it yourself, or send a fix.

## Features

**Home**
- Apps in review, awaiting release and recent reviews at a glance
- Home Screen widgets for In Review, Awaiting Release, Recent Reviews and Running Pipelines
- Realtime users, active users and stability from Firebase Analytics
- A reminder when the Account Holder needs to accept new agreements

**App Store Connect**
- Browse apps with search, sort, favorites and archived apps
- Edit version metadata, manage localizations and preview screenshots
- Versions on iOS, macOS, tvOS and visionOS, including phased release
- Submit for review with a pre-submission checklist; cancel, release or resubmit
- App Information, category, age rating, privacy and accessibility declarations
- Read and reply to customer reviews, with reusable reply templates
- Analytics dashboard and analytics reports with daily, weekly and monthly charts
- TestFlight: beta groups, testers, builds and beta review information
- Certificates, provisioning profiles, identifiers and devices
- Team: invite members, edit roles, resources and visible apps

**Firebase**
- Browse projects and apps
- Remote Config parameters and conditions
- Cloud Messaging notifications with audience targeting

**Code: GitHub, GitLab and Azure DevOps**
- Connect GitHub, GitLab and Azure DevOps accounts next to App Store Connect and Firebase
- Browse repositories, branches, tags and commits, with the changed files and their diffs
- Pull requests: read the description, files and comments, approve, request changes, comment and merge (merge commit, squash or rebase)

**CI/CD pipelines**
- Follow GitHub Actions, GitLab CI/CD and Azure Pipelines runs live, with stages, jobs, elapsed time and branch
- Filter runs by failed, running or yours, per repository, branch or commit
- Restart failed jobs, restart a whole run, cancel it or start a workflow from your phone
- Running pipelines on the Home dashboard and in a Home Screen widget

**Authenticator**
- A built-in authenticator: two-factor codes for App Store Connect, your code hosts and every other account
- Add a code by scanning its QR code or typing the setup key, or import from Google Authenticator and Bitwarden
- Codes linked to your StackConnect accounts are grouped with them; search and copy with one tap
- Secrets stay in the iOS Keychain

**Accounts and teams**
- Several accounts per provider, with granular permissions per account and per app
- Encrypted account export and import to share access with your team
- Offline-first: cached data loads instantly and syncs in the background

## Build from source

**Requirements:** Xcode 16.3 or later, iOS 17 or later, and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

1. Clone the repository:
   ```bash
   git clone https://github.com/r1b2ns/stack-connect.git
   cd stack-connect
   ```
2. Generate the Xcode project (the `.xcodeproj` is not checked in):
   ```bash
   xcodegen generate --spec project.yml
   ```
3. Open `StackConnect.xcodeproj`, pick the **StackConnect** scheme and run it on a simulator.
4. To run on your own device, copy `Configs/Local.xcconfig.example` to `Configs/Local.xcconfig` (git-ignored), set your team, bundle identifier and App Group as explained in the file, and generate the project again.

Re-run `xcodegen generate --spec project.yml` whenever files, packages or build settings change.

The Rust core (`StackCoreRust`) is a prebuilt binary that Xcode/SwiftPM downloads automatically from the [stack-connect-core releases](https://github.com/r1b2ns/stack-connect-core/releases) on first package resolution (~65 MB), so no Rust toolchain is needed.

### Try it without an account

Pick the **StackConnect Fake Data** scheme. It runs the app on invented, realistic demo accounts with no network, no Keychain and no API keys, which is the quickest way to explore the app or work on a screen.

### Firebase (optional)

Analytics and crash reporting are enabled only when `StackConnect/Resources/GoogleService-Info.plist` exists. The file is git-ignored and never committed. Without it, the app builds and runs normally and events only go to the unified log (visible in Console in DEBUG builds). To use your own Firebase project, drop your `GoogleService-Info.plist` into `StackConnect/Resources/` and generate the project again.

DEBUG builds never send analytics or crash reports to Firebase, even with the plist: Firebase is configured only for Remote Config. To check events in Firebase DebugView, launch a DEBUG build with `-StackAnalyticsSendToFirebase YES -FIRDebugEnabled`.

## Architecture

- **SwiftUI, MVVM + Coordinator.** Each module has a Factory, an Entry that owns the state objects, a View generic over its ViewModel protocol, and a Coordinator with a route enum. See [CONTRIBUTING.md](CONTRIBUTING.md) for the template.
- **Local Swift packages** under `Packages/` for shared protocols, storage, crypto and the API providers.
- **Offline-first storage:** app data in SwiftData, secrets in the Keychain, small preferences in UserDefaults.
- **Rust core** ([stack-connect-core](https://github.com/r1b2ns/stack-connect-core)) for networking and authentication, bridged to Swift with UniFFI.
- **XcodeGen** generates the project from `project.yml`.

## Privacy

StackConnect sends anonymous usage analytics (screens and buttons used, action outcomes, error categories) through Google Analytics for Firebase, and crash reports through Firebase Crashlytics. It never collects account names, keys, bundle IDs, app data or advertising identifiers, and it does not track you across apps. Both can be turned off in *Settings › Privacy › Share usage analytics*; when that setting is off, Firebase collection stays disabled from launch. You can verify all of this in Network Audit. Details are in [PRIVACY.md](PRIVACY.md).

## Roadmap

- **Google Play Console**: in development, not part of the App Store build yet.
- Ideas and planned work live in [issues](https://github.com/r1b2ns/stack-connect/issues) and [Discussions](https://github.com/r1b2ns/stack-connect/discussions).

## Contributing

Contributions are welcome, from fixing a typo in a translation to adding a new provider. Start with [CONTRIBUTING.md](CONTRIBUTING.md) and the issues labeled [good first issue](https://github.com/r1b2ns/stack-connect/labels/good%20first%20issue). Please follow the [Code of Conduct](CODE_OF_CONDUCT.md), and report security issues privately as described in [SECURITY.md](SECURITY.md).

If StackConnect saves you time, you can support it with an optional tip inside the app.

## License

StackConnect is released under the MIT License. See [LICENSE](LICENSE).

StackConnect is an independent project and is not affiliated with, endorsed by or sponsored by Apple Inc., Google LLC, GitHub, Inc., GitLab Inc. or Microsoft Corporation. App Store Connect, TestFlight, iOS, iPadOS, macOS, tvOS and visionOS are trademarks of Apple Inc. Firebase and Google Play are trademarks of Google LLC. GitHub is a trademark of GitHub, Inc., GitLab is a trademark of GitLab Inc., and Azure DevOps is a trademark of Microsoft Corporation.
