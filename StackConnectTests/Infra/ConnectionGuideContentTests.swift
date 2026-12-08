import XCTest
@testable import StackConnect

/// The connection guide's copy and the method chooser's model, against the
/// App Review rules they follow: at most three pages (value, credentials,
/// and methods only while no method is chosen), only the provider being connected, its features and its
/// available methods, no password or code talk without the email and password
/// method, no "Sign in with Apple" look, no private endpoint, claims
/// consistent with the privacy policy, and the network audit mentioned only
/// while its flag is ON.
///
/// The test host runs in the simulator's language (not always English):
/// expected copy is built with `String(localized:)`, like production, and the
/// wording checks that must hold in every language read the compiled tables.
final class ConnectionGuideContentTests: XCTestCase {

    /// Every provider with every combination of its optional method. Code
    /// hosts have no connection guide (a token only), so they are left out.
    private var combinations: [(provider: ProviderType, methods: [AccountConnectionMethod])] {
        ProviderType.allCases.filter { $0.category != .code }.flatMap { provider in
            [true, false].map { optional in
                (provider: provider,
                 methods: AccountConnectionMethod.available(for: provider, appleIdSignIn: optional, googleSignIn: optional))
            }
        }
    }

    /// Every guide the app can build: each combination, with no method chosen
    /// or each of its methods chosen, with the network audit ON and OFF.
    private var allGuides: [(provider: ProviderType, methods: [AccountConnectionMethod], chosen: AccountConnectionMethod?, pages: [ConnectionGuidePage])] {
        combinations.flatMap { provider, methods in
            ([nil] + methods.map(Optional.some)).flatMap { chosen in
                [true, false].map { audit in
                    (provider: provider,
                     methods: methods,
                     chosen: chosen,
                     pages: ConnectionGuideContent.pages(for: provider, methods: methods, chosenMethod: chosen, showsNetworkAudit: audit))
                }
            }
        }
    }

    private func guide(
        _ provider: ProviderType,
        _ methods: [AccountConnectionMethod],
        chosen: AccountConnectionMethod? = nil,
        networkAudit: Bool = true
    ) -> [ConnectionGuidePage] {
        ConnectionGuideContent.pages(for: provider, methods: methods, chosenMethod: chosen, showsNetworkAudit: networkAudit)
    }

    /// Every user-visible string of `pages`.
    private func texts(_ pages: [ConnectionGuidePage]) -> [String] {
        var texts: [String] = []
        for page in pages {
            texts.append(page.title)
            texts.append(page.message)
            for item in page.items + page.notes {
                if let title = item.title { texts.append(title) }
                texts.append(item.text)
            }
            texts.append(contentsOf: page.links.map(\.title))
            if let footnote = page.footnote { texts.append(footnote) }
        }
        return texts
    }

    private func glyphs(_ pages: [ConnectionGuidePage]) -> [String] {
        var glyphs: [String] = []
        for page in pages {
            glyphs.append(page.systemImage)
            glyphs.append(contentsOf: (page.items + page.notes).map(\.systemImage))
            glyphs.append(contentsOf: page.links.map(\.systemImage))
        }
        return glyphs
    }

    // MARK: - Pages

    func testAtMostThreePagesInAFixedOrder() {
        XCTAssertEqual(ConnectionGuideContent.maximumPageCount, 3)
        for (provider, methods, chosen, pages) in allGuides {
            XCTAssertLessThanOrEqual(pages.count, ConnectionGuideContent.maximumPageCount, "\(provider)")
            let expected: [ConnectionGuidePageKind] = chosen == nil ? [.value, .credentials, .methods] : [.value, .credentials]
            XCTAssertEqual(pages.map(\.kind), expected, "\(provider) \(methods) chosen: \(String(describing: chosen))")
        }
        XCTAssertEqual(guide(.apple, []).map(\.kind), [.value, .credentials], "no methods page without a method")
    }

    func testValuePageListsTheProvidersOwnFeaturesAndTheDirectConnection() {
        let directConnection = String(localized: "No StackConnect server in between")

        let apple = guide(.apple, [.apiKey])[0]
        XCTAssertEqual(apple.title, String(localized: "Manage Your Apps From Anywhere"))
        XCTAssertEqual(apple.items.map(\.text), [
            String(localized: "Submit versions and reply to reviews"),
            String(localized: "Manage TestFlight and your team"),
            directConnection
        ])

        let firebase = guide(.firebase, [.serviceAccount])[0]
        XCTAssertEqual(firebase.items.map(\.text), [
            String(localized: "Edit Remote Config"),
            String(localized: "Send Cloud Messaging notifications"),
            directConnection
        ])

        let googlePlay = guide(.googlePlay, [.serviceAccount])[0]
        XCTAssertEqual(googlePlay.items.map(\.text), [
            String(localized: "Follow releases on every track"),
            String(localized: "Manage users and their permissions"),
            directConnection
        ])

        for (provider, _, _, pages) in allGuides {
            XCTAssertEqual(pages[0].items.count, 3, "\(provider): three short facts")
            XCTAssertEqual(pages[0].items, ConnectionGuideContent.valueFacts(for: provider) + [pages[0].items[2]])
            XCTAssertTrue(pages[0].links.isEmpty && pages[0].notes.isEmpty && pages[0].footnote == nil, "\(provider)")
        }
    }

    func testCredentialsPageHasThreeFactsAndNoICloudFact() {
        for (provider, _, _, pages) in allGuides {
            XCTAssertEqual(pages[1].items.map(\.text), [
                String(localized: "Stored in the iOS Keychain, on this device only"),
                String(localized: "Never sent to the developer"),
                String(localized: "Never in logs, analytics or crash reports")
            ], "\(provider)")
        }
        let english = texts(allGuides.flatMap(\.pages)).joined(separator: "\n").lowercased()
        XCTAssertFalse(english.contains("icloud"), "\"Not synced through iCloud\" was dropped")
    }

    func testCredentialsPageLinksOnlyTheRepositoryAndThePrivacyPolicy() throws {
        for (provider, _, _, pages) in allGuides {
            XCTAssertEqual(pages[1].links.map(\.button), [.sourceCode, .privacyPolicy], "\(provider)")
            XCTAssertTrue(pages[0].links.isEmpty && pages.dropFirst(2).allSatisfy(\.links.isEmpty), "\(provider): one place for the links")
        }
        let page = guide(.apple, [.apiKey])[1]
        XCTAssertEqual(page.links, [.sourceCode, .privacyPolicy])
        XCTAssertEqual(page.links.map(\.url), [ProjectLinks.repository, ProjectLinks.privacyPolicy])
        XCTAssertEqual(ProjectLinks.repository.absoluteString, "https://github.com/r1b2ns/stack-connect")
        XCTAssertEqual(ProjectLinks.privacyPolicy.absoluteString,
                       "https://github.com/r1b2ns/stack-connect/blob/master/PRIVACY.md",
                       "the App Store privacy policy URL")
    }

    // MARK: - Credential notes: the chosen method only

    func testChosenMethodShowsOnlyItsOwnNote() {
        let apiKey = guide(.apple, [.appleIdSignIn, .apiKey], chosen: .apiKey)
        XCTAssertEqual(apiKey[1].notes, [ConnectionGuideContent.credentialNote(for: .apiKey, provider: .apple)])

        let emailAndPassword = guide(.apple, [.appleIdSignIn, .apiKey], chosen: .appleIdSignIn)
        XCTAssertEqual(emailAndPassword[1].notes, [ConnectionGuideContent.credentialNote(for: .appleIdSignIn, provider: .apple)])

        let serviceAccount = guide(.firebase, [.googleSignIn, .serviceAccount], chosen: .serviceAccount)
        XCTAssertEqual(serviceAccount[1].notes, [ConnectionGuideContent.credentialNote(for: .serviceAccount, provider: .firebase)])

        // No methods page once a method is chosen: it would only repeat the choice.
        for pages in [apiKey, emailAndPassword, serviceAccount] {
            XCTAssertEqual(pages.map(\.kind), [.value, .credentials])
        }
    }

    func testMethodsPageAppearsOnlyWhileNoMethodIsChosen() throws {
        // Nothing chosen yet (Type or Method step): every method, with its cost.
        let choosing = guide(.apple, [.appleIdSignIn, .apiKey])
        XCTAssertEqual(choosing.map(\.kind), [.value, .credentials, .methods])
        XCTAssertEqual(try XCTUnwrap(choosing.last).title, String(localized: "Choose How to Connect"))

        // Chosen on the Method step, or preselected from Home: no "Choose How to Connect".
        for chosen in [AccountConnectionMethod.appleIdSignIn, .apiKey] {
            let pages = guide(.apple, [.appleIdSignIn, .apiKey], chosen: chosen)
            XCTAssertEqual(pages.map(\.kind), [.value, .credentials], "\(chosen)")
            XCTAssertFalse(pages.contains { $0.title == String(localized: "Choose How to Connect") }, "\(chosen)")
        }

        // A single method (flag `appleIdSignIn` OFF): "How You'll Connect" only while not chosen.
        XCTAssertEqual(guide(.apple, [.apiKey]).last?.title, String(localized: "How You'll Connect"))
        let keyChosen = guide(.apple, [.apiKey], chosen: .apiKey)
        XCTAssertEqual(keyChosen.map(\.kind), [.value, .credentials])
        XCTAssertFalse(keyChosen.contains { $0.title == String(localized: "How You'll Connect") })
    }

    func testWithoutAChosenMethodEveryAvailableMethodsNoteIsShown() {
        XCTAssertEqual(guide(.apple, [.appleIdSignIn, .apiKey])[1].notes, [
            ConnectionGuideContent.credentialNote(for: .appleIdSignIn, provider: .apple),
            ConnectionGuideContent.credentialNote(for: .apiKey, provider: .apple)
        ])
        XCTAssertEqual(guide(.firebase, [.googleSignIn, .serviceAccount])[1].notes, [
            ConnectionGuideContent.credentialNote(for: .googleSignIn, provider: .firebase),
            ConnectionGuideContent.credentialNote(for: .serviceAccount, provider: .firebase)
        ])
    }

    func testAChosenMethodThatIsNotAvailableFallsBackToEveryNote() {
        // Email and password chosen while the flag is OFF (not in `methods`): never its note.
        let pages = guide(.apple, [.apiKey], chosen: .appleIdSignIn)
        XCTAssertEqual(pages[1].notes, [ConnectionGuideContent.credentialNote(for: .apiKey, provider: .apple)])
        XCTAssertEqual(pages.map(\.kind), [.value, .credentials, .methods], "counts as not chosen: the methods page stays")
        XCTAssertEqual(pages.last?.items.map(\.title), [String(localized: "API Key")])
    }

    // MARK: - Analytics footnote and the network audit

    func testFootnotePointsToTheAuditOnlyWhileTheFlagIsOn() throws {
        let on = try XCTUnwrap(guide(.apple, [.apiKey], networkAudit: true)[1].footnote)
        XCTAssertEqual(on, String(localized: "StackConnect sends anonymous usage analytics and crash reports, never with credentials. You can turn them off, and see every request the app makes, in Settings › Privacy › Audit."))

        let off = try XCTUnwrap(guide(.apple, [.apiKey], networkAudit: false)[1].footnote)
        XCTAssertEqual(off, String(localized: "StackConnect sends anonymous usage analytics and crash reports. They never include credentials, and you can turn them off in Settings."))

        let audit = String(localized: "Audit", comment: "Settings › Privacy: row that opens the network audit.")
        for provider in ProviderType.allCases {
            let methods = AccountConnectionMethod.available(for: provider, appleIdSignIn: true, googleSignIn: true)
            let text = texts(guide(provider, methods, networkAudit: false)).joined(separator: "\n")
            XCTAssertFalse(text.contains("›"), "\(provider): no Settings path to the audit while it is OFF")
            XCTAssertFalse(text.contains(audit), "\(provider): no audit while it is OFF")
            XCTAssertFalse(text.lowercased().contains("audit"), "\(provider)")
            XCTAssertTrue(texts(guide(provider, methods, networkAudit: true)).joined().contains(audit), "\(provider)")
        }
    }

    // MARK: - Methods page: what each way takes

    func testLastPageListsTheMethodsOnTheProvidersPathWithTheirCost() throws {
        let choice = try XCTUnwrap(guide(.apple, [.appleIdSignIn, .apiKey]).last)
        XCTAssertEqual(choice.title, String(localized: "Choose How to Connect"))
        XCTAssertEqual(choice.items.map(\.title), [String(localized: "Email and Password"), String(localized: "API Key")],
                       "the kind's order: email and password first")
        XCTAssertEqual(choice.items.map(\.text), [
            String(localized: "About 1 minute, on this device."),
            String(localized: "About 5 minutes on the App Store Connect website, usually on a computer.")
        ])

        let keyOnly = try XCTUnwrap(guide(.apple, [.apiKey]).last)
        XCTAssertEqual(keyOnly.title, String(localized: "How You'll Connect"))
        XCTAssertEqual(keyOnly.items.map(\.text), [String(localized: "About 5 minutes on the App Store Connect website, usually on a computer.")])

        let firebase = try XCTUnwrap(guide(.firebase, [.serviceAccount]).last)
        XCTAssertEqual(firebase.title, String(localized: "How You'll Connect"))
        XCTAssertEqual(firebase.items.map(\.title), [String(localized: "Service Account Key")])
        XCTAssertEqual(firebase.items.map(\.text), [String(localized: "About 5 minutes in the Firebase console, usually on a computer.")])

        XCTAssertEqual(ConnectionGuideContent.cost(of: .serviceAccount, provider: .googlePlay),
                       String(localized: "About 10 minutes in Google Cloud and Play Console, usually on a computer."))
    }

    func testTeamAndIndividualKeysPassedTwiceAreListedOnce() {
        let pages = guide(.apple, [.apiKey, .apiKey])
        XCTAssertEqual(pages.last?.items.count, 1)
        XCTAssertEqual(pages[1].notes.count, 1)
    }

    // MARK: - Only the provider being connected (guideline 2.3.10)

    func testCopyNamesTheProviderBeingConnected() {
        for (provider, _, _, pages) in allGuides {
            XCTAssertTrue(pages[0].message.contains(provider.displayName), "\(provider)")
            XCTAssertTrue(pages[1].message.contains(provider.displayName), "\(provider)")
            if pages.count > 2 {
                XCTAssertTrue(pages[2].message.contains(provider.displayName), "\(provider)")
            }
        }
    }

    func testAppStoreConnectAndFirebaseCopyNeverMentionsGooglePlayOrAndroid() {
        for (provider, _, _, pages) in allGuides where provider != .googlePlay {
            let text = texts(pages).joined(separator: "\n")

            for banned in ["Google Play", "Play Console", "Android"] {
                XCTAssertFalse(text.contains(banned), "\(provider) mentions \(banned)")
            }
        }
    }

    func testCopyNeverDescribesAnotherProvidersCredentials() {
        let applePages = guide(.apple, [.appleIdSignIn, .apiKey])
        let apple = texts(applePages).joined(separator: "\n")
        XCTAssertFalse(apple.contains("Google"), "no Google sign-in nor service account on App Store Connect's path")
        XCTAssertFalse(apple.contains("Firebase"))
        for method in [AccountConnectionMethod.googleSignIn, .serviceAccount] {
            XCTAssertFalse(apple.contains(method.title))
            XCTAssertFalse(applePages[1].notes.contains(ConnectionGuideContent.credentialNote(for: method, provider: .apple)))
        }

        let firebasePages = guide(.firebase, [.googleSignIn, .serviceAccount])
        let firebase = texts(firebasePages).joined(separator: "\n")
        XCTAssertFalse(firebase.contains("Apple"), "no API key or Apple password on Firebase's path")
        XCTAssertFalse(firebase.contains("App Store Connect"))
        XCTAssertFalse(firebase.contains(".p8"))
        XCTAssertFalse(firebase.contains("TestFlight"), "no App Store Connect feature on Firebase's path")
        for method in [AccountConnectionMethod.apiKey, .appleIdSignIn] {
            XCTAssertFalse(firebase.contains(method.title))
            XCTAssertFalse(firebase.contains(ConnectionGuideContent.methodHeading(for: method)))
        }
        XCTAssertFalse(apple.contains("Remote Config"), "no Firebase feature on App Store Connect's path")
        XCTAssertFalse(apple.contains("Cloud Messaging"))
    }

    func testMethodsOfAnotherProviderPassedByMistakeAreDropped() {
        let pages = guide(.firebase, [.apiKey, .appleIdSignIn, .serviceAccount], chosen: .apiKey)

        XCTAssertEqual(pages[1].notes, [ConnectionGuideContent.credentialNote(for: .serviceAccount, provider: .firebase)])
        XCTAssertEqual(pages.last?.items.count, 1)
    }

    // MARK: - No password or code talk without the email and password method

    func testWithoutEmailAndPasswordTheGuideNeverMentionsAppleIdPasswordsOrCodes() {
        let emailAndPassword = ConnectionGuideContent.credentialNote(for: .appleIdSignIn, provider: .apple)
        // Every guide App Store Connect can show with the flag OFF: chosen or
        // not, audit ON or OFF.
        for chosen in [nil, AccountConnectionMethod.apiKey] {
            for audit in [true, false] {
                let pages = guide(.apple, [.apiKey], chosen: chosen, networkAudit: audit)
                let texts = texts(pages)
                let text = texts.joined(separator: "\n")

                XCTAssertEqual(pages[1].notes, [ConnectionGuideContent.credentialNote(for: .apiKey, provider: .apple)])
                if chosen == nil {
                    XCTAssertEqual(pages.last?.items.map(\.title), [String(localized: "API Key")])
                } else {
                    XCTAssertEqual(pages.map(\.kind), [.value, .credentials])
                }
                // In the language the test runs in: nothing of the email and password method.
                for banned in [String(localized: "Save password on this device"),
                               String(localized: "Two-Factor Code"),
                               AccountConnectionMethod.appleIdSignIn.title,
                               AccountConnectionMethod.appleIdSignIn.summary(for: .apple),
                               ConnectionGuideContent.cost(of: .appleIdSignIn, provider: .apple),
                               emailAndPassword.text] {
                    XCTAssertFalse(text.localizedCaseInsensitiveContains(banned), "mentions \"\(banned)\" while the method is off")
                }
                XCTAssertFalse(texts.contains(emailAndPassword.title ?? ""))
                XCTAssertFalse(glyphs(pages).contains(AccountConnectionMethod.appleIdSignIn.systemImage))
                // And the English source, whatever the language.
                let english = text.lowercased()
                for phrase in ["two-factor", "save password", "email and password", "apple id", "your password", "sign you in"] {
                    XCTAssertFalse(english.contains(phrase), "mentions \"\(phrase)\" while the email and password method is off")
                }
            }
        }
    }

    func testWithEmailAndPasswordTheGuideExplainsThePassword() {
        let pages = guide(.apple, [.appleIdSignIn, .apiKey], chosen: .appleIdSignIn)

        XCTAssertEqual(pages[1].notes, [ConnectionGuideContent.credentialNote(for: .appleIdSignIn, provider: .apple)])
        XCTAssertEqual(pages[1].notes[0].title, String(localized: "Email and Password"))
        // Names the password screen's toggle exactly as it is translated.
        XCTAssertTrue(pages[1].notes[0].text.contains(String(localized: "Save password on this device")))
        XCTAssertEqual(pages.map(\.kind), [.value, .credentials], "chosen: no methods page")
        // Before the choice, the methods page lists it first.
        XCTAssertEqual(guide(.apple, [.appleIdSignIn, .apiKey]).last?.items.first?.title, String(localized: "Email and Password"))
    }

    // MARK: - Accurate claims

    func testExportIsMentionedOnlyWhereAccountsCanBeExported() {
        XCTAssertEqual(
            ConnectionGuideContent.credentialNote(for: .apiKey, provider: .apple).text,
            String(localized: "The .p8 private key only signs short-lived tokens on this device; the key itself is never sent. It leaves this device only if you export the account yourself, in a file encrypted with a password you choose.")
        )
        XCTAssertEqual(
            ConnectionGuideContent.credentialNote(for: .serviceAccount, provider: .googlePlay).text,
            String(localized: "The service account's private key only signs short-lived tokens on this device; the key itself is never sent. It leaves this device only if you export the account yourself, in a file encrypted with a password you choose.")
        )
        XCTAssertEqual(
            ConnectionGuideContent.credentialNote(for: .serviceAccount, provider: .firebase).text,
            String(localized: "The service account's private key only signs short-lived tokens on this device; the key itself is never sent."),
            "Firebase accounts can't be exported"
        )
        XCTAssertFalse(ProviderType.firebase.supportsExport)
        XCTAssertTrue(ProviderType.apple.supportsExport)
        XCTAssertTrue(ProviderType.googlePlay.supportsExport)
    }

    func testClaimsStayConsistentWithThePrivacyLabel() {
        for (provider, _, _, pages) in allGuides {
            let text = texts(pages).joined(separator: "\n").lowercased()

            for overclaim in ["collects no data", "no data", "100%", "fully secure", "endorsed", "approved by apple"] {
                XCTAssertFalse(text.contains(overclaim), "\(provider): \(overclaim)")
            }
            XCTAssertFalse(text.contains("iphone"), "\(provider): say \"this device\"")
            XCTAssertFalse(text.contains("recommended"), "\(provider): no \"Recommended\" badge")
            XCTAssertNotNil(pages[1].footnote, "the analytics and crash reports the label declares are acknowledged")
        }
    }

    func testNoPrivateEndpointIsNamed() {
        for (provider, _, _, pages) in allGuides {
            let text = texts(pages).joined(separator: "\n")
            XCTAssertFalse(text.contains("idmsa"), "\(provider)")
            XCTAssertFalse(text.contains("iris"), "\(provider)")
        }
    }

    // MARK: - Never like "Sign in with Apple"

    func testNothingLooksLikeSignInWithApple() {
        for (provider, _, _, pages) in allGuides {
            XCTAssertFalse(texts(pages).contains { $0.contains("Sign in with Apple") }, "\(provider)")
            XCTAssertFalse(glyphs(pages).contains("apple.logo"), "\(provider)")
        }
        for method in AccountConnectionMethod.allCases {
            XCTAssertNotEqual(method.systemImage, "apple.logo")
            XCTAssertFalse(method.title.contains("Sign in with Apple"))
        }
        XCTAssertEqual(AccountConnectionMethod.appleIdSignIn.title, String(localized: "Sign in with email and password"))
    }

    /// Every language the app ships: the email and password wording never
    /// names Apple in a sign-in phrase, and none of the old "Sign in with
    /// Apple ID" translations is left in the renamed copy.
    func testNoLanguageReadsAsSignInWithApple() throws {
        let oldWording = [
            "Sign in with Apple", "Mit Apple-ID anmelden", "Iniciar sesión con el Apple ID",
            "Se connecter avec l'Identifiant Apple", "Accedi con Apple ID", "Apple ID でサインイン",
            "Apple ID로 로그인", "Inloggen met Apple ID", "Fazer login com o Apple ID",
            "Iniciar sessão com o ID Apple", "Войти с Apple ID", "Logga in med Apple-ID", "使用 Apple ID 登入"
        ]
        let renamed = [
            "Sign in with email and password",
            "Sign in to App Store Connect",
            "Accounts added with email and password can't be exported: the session is your personal Apple ID login. Share an App Store Connect API key instead.",
            "Renaming or deleting an identifier needs an App Store Connect API key. Accounts added with email and password can't do it: use developer.apple.com instead.",
            "Use the email and password of your Apple ID, plus its two-factor code, then pick the teams to add. If you choose to, your password is saved only in this device's Keychain. Analytics Reports need an API key."
        ]
        var checkedLanguages = 0
        for language in Bundle.main.localizations where language != "Base" {
            guard let path = Bundle.main.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: language),
                  let table = NSDictionary(contentsOfFile: path) as? [String: String] else { continue }
            checkedLanguages += 1
            for key in renamed {
                let value = try XCTUnwrap(table[key], "\(language) has no translation of \(key)")
                for old in oldWording {
                    XCTAssertFalse(value.contains(old), "\(language): \(value)")
                }
            }
            let methodTitle = try XCTUnwrap(table["Sign in with email and password"])
            XCTAssertFalse(methodTitle.contains("Apple"), "\(language): \(methodTitle)")
            XCTAssertFalse(try XCTUnwrap(table["Sign in to App Store Connect"]).contains("Apple"), language)
            XCTAssertNil(table["Sign in with Apple ID"], "\(language): the old key is gone")
        }
        XCTAssertEqual(checkedLanguages, 14, "every language of the catalog, English included")
    }

    // MARK: - Methods

    func testAvailableMethodsPerProvider() {
        XCTAssertEqual(AccountConnectionMethod.available(for: .apple, appleIdSignIn: true, googleSignIn: true), [.apiKey, .appleIdSignIn])
        XCTAssertEqual(AccountConnectionMethod.available(for: .apple, appleIdSignIn: false, googleSignIn: true), [.apiKey])
        XCTAssertEqual(AccountConnectionMethod.available(for: .firebase, appleIdSignIn: true, googleSignIn: true), [.googleSignIn, .serviceAccount])
        XCTAssertEqual(AccountConnectionMethod.available(for: .googlePlay, appleIdSignIn: true, googleSignIn: false), [.serviceAccount])
    }

    func testEveryChooserCardHasItsOwnAnalyticsButton() {
        let buttons = AccountConnectionMethod.allCases.map(AnalyticsButton.connectionMethodButton(for:))

        XCTAssertEqual(buttons, [.useApiKey, .useAppleIdSignIn, .useGoogleSignIn, .useServiceAccount])
        XCTAssertEqual(Set(buttons.map(\.rawValue)).count, buttons.count)
    }

    func testSourceFileLinksPointAtMaster() {
        XCTAssertEqual(
            ProjectLinks.applePasswordKeychainStore.absoluteString,
            "https://github.com/r1b2ns/stack-connect/blob/master/StackConnect/Infra/AppleSession/ApplePasswordKeychainStore.swift"
        )
    }
}
