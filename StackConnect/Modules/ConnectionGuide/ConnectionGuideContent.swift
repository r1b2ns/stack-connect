import Foundation

/// What a page of the connection guide is about, in the order shown.
enum ConnectionGuidePageKind: String, CaseIterable, Hashable, Sendable {
    /// What the app lets you do with the provider, and that it talks to it
    /// directly (no server of ours).
    case value
    /// Where the credentials are kept and where they go, the open-source
    /// proof and the analytics disclosure.
    case credentials
    /// The ways to connect this provider and what each one takes.
    case methods
}

/// One page of the connection guide.
struct ConnectionGuidePage: Identifiable, Hashable, Sendable {
    let kind: ConnectionGuidePageKind
    let systemImage: String
    let title: String
    let message: String
    /// The page's main card of facts.
    var items: [StackTrustItem] = []
    /// A second card: how the chosen method's credential is handled (every
    /// available method's when none was chosen yet).
    var notes: [StackTrustItem] = []
    var links: [StackExternalLinkItem] = []
    var footnote: String?

    var id: ConnectionGuidePageKind { kind }
}

/// The connection guide's copy, built for one provider and the methods this
/// build offers for it (`AccountConnectionMethod.available(for:…)`, or the
/// wizard kind's methods, in their order).
///
/// Up to three pages: what you get (value), how the credentials are kept
/// (trust, with the source code link and the analytics disclosure), and,
/// only while no method is chosen yet, what each way to connect takes (cost).
/// Once a method is chosen (the guide opens after the Method step, or the
/// wizard started on a preselected method) that last page is redundant and
/// left out.
///
/// App Review rules the copy follows (keep them when editing):
/// - It names only the provider being connected (its `displayName`), lists
///   only features the current build has for that provider, and describes
///   only that provider's available methods: never another provider's name,
///   features or credential types (never Google Play or Android outside
///   Google Play's own path).
/// - Without the email and password method (flag `appleIdSignIn`, passed in
///   through `methods`), nothing mentions passwords to sign in or two-factor
///   codes. With it, the method is called "Email and Password": never "Sign
///   in with Apple", no Apple logo, no "Recommended".
/// - Claims match `PRIVACY.md` and the App Privacy label: credentials stay on
///   this device and go only to the service connected; anonymous analytics
///   and crash reports exist (and never include credentials), and can be
///   turned off. The network audit is mentioned only while its flag
///   (`networkAudit`) is ON.
/// - Says "this device", never "iPhone": the app also runs on iPad.
/// - At most `maximumPageCount` pages; skipping is the guide view's job.
/// - The methods page appears only without a chosen method: with one, the
///   guide is two pages (value, credentials).
enum ConnectionGuideContent {

    static let maximumPageCount = 3

    /// - Parameters:
    ///   - methods: the methods available for `provider`, in display order.
    ///     Methods of another provider are dropped.
    ///   - chosenMethod: the method the user picked (the guide opens after
    ///     the Method step, or on a preselected method). Page 2 then explains
    ///     only its credential and there is no methods page; `nil` (not
    ///     chosen yet) explains every method of `methods` and lists them on
    ///     the methods page. A method not in `methods` counts as not chosen.
    ///   - showsNetworkAudit: flag `networkAudit`: the analytics footnote
    ///     points to Settings › Privacy › Audit.
    static func pages(
        for provider: ProviderType,
        methods: [AccountConnectionMethod],
        chosenMethod: AccountConnectionMethod? = nil,
        showsNetworkAudit: Bool
    ) -> [ConnectionGuidePage] {
        // Defensive: only this provider's methods, once each, whatever the caller passes.
        let ownMethods = AccountConnectionMethod.available(for: provider, appleIdSignIn: true, googleSignIn: true)
        var filtered: [AccountConnectionMethod] = []
        for method in methods where ownMethods.contains(method) && !filtered.contains(method) {
            filtered.append(method)
        }
        let chosen = chosenMethod.flatMap { filtered.contains($0) ? $0 : nil }
        let noteMethods = chosen.map { [$0] } ?? filtered

        var pages = [
            valuePage(provider),
            credentialsPage(provider, noteMethods: noteMethods, showsNetworkAudit: showsNetworkAudit)
        ]
        // The methods page helps only while choosing: once a method is chosen it is redundant.
        if chosen == nil, !filtered.isEmpty {
            pages.append(methodsPage(provider, methods: filtered))
        }
        return pages
    }

    // MARK: - Pages

    private static func valuePage(_ provider: ProviderType) -> ConnectionGuidePage {
        ConnectionGuidePage(
            kind: .value,
            systemImage: "square.grid.2x2.fill",
            title: String(localized: "Manage Your Apps From Anywhere",
                          comment: "Connection guide, page 1 title: what the app lets you do with the service being connected."),
            message: String(localized: "Do your everyday \(provider.displayName) work right from this device.",
                            comment: "Connection guide, page 1. The placeholder is the service being connected, e.g. App Store Connect."),
            items: valueFacts(for: provider) + [
                StackTrustItem(systemImage: "server.rack",
                               text: String(localized: "No StackConnect server in between",
                                            comment: "Connection guide, page 1 fact."))
            ]
        )
    }

    /// What the app does with `provider`: only features the current build
    /// has for it, never another provider's.
    static func valueFacts(for provider: ProviderType) -> [StackTrustItem] {
        switch provider {
        case .apple:
            return [
                StackTrustItem(systemImage: "paperplane.fill",
                               text: String(localized: "Submit versions and reply to reviews",
                                            comment: "Connection guide, page 1 fact: what the app does with App Store Connect.")),
                StackTrustItem(systemImage: "person.2.fill",
                               text: String(localized: "Manage TestFlight and your team",
                                            comment: "Connection guide, page 1 fact: what the app does with App Store Connect."))
            ]
        case .firebase:
            return [
                StackTrustItem(systemImage: "slider.horizontal.3",
                               text: String(localized: "Edit Remote Config",
                                            comment: "Connection guide, page 1 fact: what the app does with Firebase. \"Remote Config\" is the Firebase product name.")),
                StackTrustItem(systemImage: "bell.badge.fill",
                               text: String(localized: "Send Cloud Messaging notifications",
                                            comment: "Connection guide, page 1 fact: what the app does with Firebase. \"Cloud Messaging\" is the Firebase product name."))
            ]
        case .googlePlay:
            return [
                StackTrustItem(systemImage: "shippingbox.fill",
                               text: String(localized: "Follow releases on every track",
                                            comment: "Connection guide, page 1 fact: what the app does with Google Play.")),
                StackTrustItem(systemImage: "person.2.fill",
                               text: String(localized: "Manage users and their permissions",
                                            comment: "Connection guide, page 1 fact: what the app does with Google Play."))
            ]
        case .github, .gitlab, .azureDevOps:
            // Code hosts have no connection guide (the wizard explains the token).
            return []
        }
    }

    private static func credentialsPage(
        _ provider: ProviderType,
        noteMethods: [AccountConnectionMethod],
        showsNetworkAudit: Bool
    ) -> ConnectionGuidePage {
        ConnectionGuidePage(
            kind: .credentials,
            systemImage: "lock.shield.fill",
            title: String(localized: "Your Credentials Stay on This Device",
                          comment: "Connection guide, page 2 title."),
            message: String(localized: "What you use to connect to \(provider.displayName) is kept on this device and used only for that.",
                            comment: "Connection guide, page 2. The placeholder is the service being connected, e.g. Firebase."),
            items: [
                StackTrustItem(systemImage: "lock.fill",
                               text: String(localized: "Stored in the iOS Keychain, on this device only",
                                            comment: "Connection guide, page 2 fact about credentials.")),
                StackTrustItem(systemImage: "hand.raised.fill",
                               text: String(localized: "Never sent to the developer",
                                            comment: "Connection guide, page 2 fact about credentials.")),
                StackTrustItem(systemImage: "eye.slash",
                               text: neverInLogs)
            ],
            notes: noteMethods.map { credentialNote(for: $0, provider: provider) },
            links: [
                .sourceCode,
                .privacyPolicy
            ],
            footnote: analyticsFootnote(showsNetworkAudit: showsNetworkAudit)
        )
    }

    /// The App Privacy label's analytics and crash data, acknowledged. With
    /// the network audit (flag `networkAudit`), also where to check it.
    static func analyticsFootnote(showsNetworkAudit: Bool) -> String {
        showsNetworkAudit
            ? String(localized: "StackConnect sends anonymous usage analytics and crash reports, never with credentials. You can turn them off, and see every request the app makes, in Settings › Privacy › Audit.",
                     comment: "Connection guide, page 2 footnote when the network audit is available. Must stay consistent with the App Privacy label (analytics and crash data are collected). \"Settings › Privacy › Audit\" is the path to the network audit: use the translated names of the Settings tab, its Privacy section and its Audit row.")
            : String(localized: "StackConnect sends anonymous usage analytics and crash reports. They never include credentials, and you can turn them off in Settings.",
                     comment: "Connection guide, page 2 footnote. Must stay consistent with the App Privacy label (analytics and crash data are collected).")
    }

    private static func methodsPage(_ provider: ProviderType, methods: [AccountConnectionMethod]) -> ConnectionGuidePage {
        let hasChoice = methods.count > 1
        return ConnectionGuidePage(
            kind: .methods,
            systemImage: hasChoice ? "arrow.triangle.branch" : methods[0].systemImage,
            title: hasChoice
                ? String(localized: "Choose How to Connect",
                         comment: "Connection guide, last page title when the service can be connected in more than one way.")
                : String(localized: "How You'll Connect",
                         comment: "Connection guide, last page title when the service can be connected in one way only."),
            message: hasChoice
                ? String(localized: "Here's what each way to connect to \(provider.displayName) takes.",
                         comment: "Connection guide, last page, above one row per way to connect and the time it takes. The placeholder is the service being connected, e.g. App Store Connect.")
                : String(localized: "Here's what connecting to \(provider.displayName) takes.",
                         comment: "Connection guide, last page with a single way to connect, above the time it takes. The placeholder is the service being connected."),
            items: methods.map {
                StackTrustItem(systemImage: $0.systemImage, title: methodHeading(for: $0), text: cost(of: $0, provider: provider))
            }
        )
    }

    // MARK: - Per-method copy

    /// The short name of `method` heading its note (page 2) and its row
    /// (page 3). The email and password method is "Email and Password".
    static func methodHeading(for method: AccountConnectionMethod) -> String {
        switch method {
        case .apiKey:
            return String(localized: "API Key")
        case .appleIdSignIn:
            return String(localized: "Email and Password",
                          comment: "Connection guide, page 2: heading of the note about the App Store Connect email and password method.")
        case .googleSignIn:
            return String(localized: "Google Account")
        case .serviceAccount:
            return String(localized: "Service Account Key")
        }
    }

    /// What connecting with `method` takes: about how long, and where.
    /// Only ever built for a method available on `provider`'s own path.
    static func cost(of method: AccountConnectionMethod, provider: ProviderType) -> String {
        switch method {
        case .apiKey:
            return String(localized: "About 5 minutes on the App Store Connect website, usually on a computer.",
                          comment: "Connection guide, last page: what connecting with an App Store Connect API key takes.")
        case .appleIdSignIn:
            return String(localized: "About 1 minute, on this device.",
                          comment: "Connection guide, last page: what connecting with the App Store Connect email and password takes.")
        case .googleSignIn:
            return String(localized: "About 1 minute, signing in on Google's page.",
                          comment: "Connection guide, last page: what connecting with Sign in with Google takes.")
        case .serviceAccount:
            switch provider {
            case .googlePlay:
                return String(localized: "About 10 minutes in Google Cloud and Play Console, usually on a computer.",
                              comment: "Connection guide, last page: what connecting Google Play with a service account key takes (create the key in Google Cloud, invite it in Play Console).")
            case .firebase, .apple, .github, .gitlab, .azureDevOps:
                return String(localized: "About 5 minutes in the Firebase console, usually on a computer.",
                              comment: "Connection guide, last page: what connecting Firebase with a service account key takes.")
            }
        }
    }

    /// Where `method`'s credential is kept and where it goes. Only ever built
    /// for a method available on `provider`'s own path.
    static func credentialNote(for method: AccountConnectionMethod, provider: ProviderType) -> StackTrustItem {
        let title = methodHeading(for: method)
        switch method {
        case .apiKey:
            return StackTrustItem(
                systemImage: method.systemImage,
                title: title,
                text: String(localized: "The .p8 private key only signs short-lived tokens on this device; the key itself is never sent. It leaves this device only if you export the account yourself, in a file encrypted with a password you choose.",
                             comment: "Connection guide, page 2: how an App Store Connect API key is handled.")
            )
        case .appleIdSignIn:
            return StackTrustItem(
                systemImage: method.systemImage,
                title: title,
                text: String(localized: "Your password is sent only to Apple, to sign you in. It's saved on this device only if you turn on \"Save password on this device\". Two-factor codes are never saved.",
                             comment: "Connection guide, page 2: how the email and password method handles the password. \"Save password on this device\" is the toggle of the password screen.")
            )
        case .googleSignIn:
            return StackTrustItem(
                systemImage: method.systemImage,
                title: title,
                text: String(localized: "You type your Google password on Google's own page, never in StackConnect. Only the access Google grants is kept, in this device's Keychain.",
                             comment: "Connection guide, page 2: how Sign in with Google is handled.")
            )
        case .serviceAccount:
            return StackTrustItem(
                systemImage: method.systemImage,
                title: title,
                text: provider.supportsExport
                    ? String(localized: "The service account's private key only signs short-lived tokens on this device; the key itself is never sent. It leaves this device only if you export the account yourself, in a file encrypted with a password you choose.",
                             comment: "Connection guide, page 2: how a service account key is handled, for a service whose accounts can be exported.")
                    : String(localized: "The service account's private key only signs short-lived tokens on this device; the key itself is never sent.",
                             comment: "Connection guide, page 2: how a service account key is handled, for a service whose accounts can't be exported.")
            )
        }
    }

    // MARK: - Shared copy

    /// Same key and comment as step 4 of "How Your Password Is Used".
    private static var neverInLogs: String {
        String(localized: "Never in logs, analytics or crash reports",
               comment: "Credentials (connection guide) or the Apple ID password (How Your Password Is Used) never appear in logs, analytics or crash reports.")
    }
}
