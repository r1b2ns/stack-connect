import XCTest
import SwiftUI
@testable import StackConnect

/// `ProviderType`'s properties forward to `ServiceRegistry` with the answers
/// they gave before the registry existed.
final class ServiceRegistryTests: XCTestCase {

    func testDisplayNamesAreUnchanged() {
        XCTAssertEqual(ProviderType.apple.displayName, String(localized: "App Store Connect"))
        XCTAssertEqual(ProviderType.firebase.displayName, String(localized: "Firebase"))
        XCTAssertEqual(ProviderType.googlePlay.displayName, String(localized: "Google Play"))
    }

    func testIconsAndColorsAreUnchanged() {
        XCTAssertEqual(ProviderType.apple.iconName, "apple.logo")
        XCTAssertEqual(ProviderType.firebase.iconName, "flame.fill")
        XCTAssertEqual(ProviderType.googlePlay.iconName, "play.fill")
        XCTAssertEqual(ProviderType.apple.color, .blue)
        XCTAssertEqual(ProviderType.firebase.color, .orange)
        XCTAssertEqual(ProviderType.googlePlay.color, .green)
    }

    func testExportImportAndRoleSupportAreUnchanged() {
        XCTAssertEqual(ProviderType.allCases.filter(\.supportsExport), [.apple, .googlePlay])
        XCTAssertEqual(ProviderType.allCases.filter(\.supportsImport), [.apple, .googlePlay])
        XCTAssertEqual(ProviderType.allCases.filter(\.supportsAccountRole), [.apple, .firebase])
    }

    func testRawValuesAreUnchanged() {
        XCTAssertEqual(ProviderType.allCases.map(\.rawValue), ["apple", "firebase", "googlePlay", "github", "gitlab", "azureDevOps"])
    }

    func testCategories() {
        XCTAssertEqual(ProviderType.apple.category, .stores)
        XCTAssertEqual(ProviderType.googlePlay.category, .stores)
        XCTAssertEqual(ProviderType.firebase.category, .growth)
        XCTAssertEqual(ServiceRegistry.services(in: .stores).map(\.provider), [.apple, .googlePlay])
        XCTAssertEqual(ServiceRegistry.services(in: .growth).map(\.provider), [.firebase])
        XCTAssertEqual(ServiceRegistry.services(in: .code).map(\.provider), [.github, .gitlab, .azureDevOps])
        for provider in [ProviderType.github, .gitlab, .azureDevOps] {
            XCTAssertEqual(provider.category, .code)
            XCTAssertNotNil(provider.codeHost)
        }
    }

    func testEveryDescriptorMatchesItsProviderAndCategory() {
        for provider in ProviderType.allCases {
            let descriptor = ServiceRegistry.descriptor(for: provider)
            XCTAssertEqual(descriptor.provider, provider)
            XCTAssertEqual(descriptor.capabilities.category, descriptor.category, "\(provider)")
        }
    }

    func testStoreCapabilityMatrix() {
        let apple = ServiceRegistry.descriptor(for: .apple)
        let play = ServiceRegistry.descriptor(for: .googlePlay)
        XCTAssertEqual(apple.capabilities, .stores(Set(StoreCapability.allCases)))
        XCTAssertEqual(play.capabilities, .stores([.apps, .releases, .builds, .testers, .listings, .reviews, .team]))
        XCTAssertTrue(apple.supports(StoreCapability.signing))
        XCTAssertFalse(play.supports(StoreCapability.signing))
        XCTAssertFalse(play.supports(StoreCapability.analytics))
        XCTAssertFalse(apple.supports(GrowthCapability.flags), "A store has no Growth capability")
    }

    func testGrowthCapabilityMatrix() {
        let firebase = ServiceRegistry.descriptor(for: .firebase)
        XCTAssertEqual(firebase.capabilities, .growth(Set(GrowthCapability.allCases)))
        XCTAssertTrue(firebase.supports(GrowthCapability.messaging))
        XCTAssertFalse(firebase.supports(StoreCapability.apps), "Firebase has no Stores capability")
    }

    // MARK: - Feature flag

    func testAccountCategoriesFlagIsRemoteAndOffByDefault() {
        XCTAssertEqual(FeatureFlag.accountCategories.rawValue, "featureFlag.accountCategories")
        XCTAssertEqual(FeatureFlag.accountCategories.remoteConfigKey, "account_categories_enabled")
        XCTAssertFalse(FeatureFlag.accountCategories.defaultValue)

        let suite = "ServiceRegistryTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        XCTAssertFalse(FeatureFlags(defaults: defaults, remoteValues: StubRemoteFeatureValues()).isEnabled(.accountCategories))
        XCTAssertTrue(
            FeatureFlags(defaults: defaults, remoteValues: StubRemoteFeatureValues(values: ["account_categories_enabled": true]))
                .isEnabled(.accountCategories)
        )
        defaults.set(false, forKey: FeatureFlag.accountCategories.rawValue)
        XCTAssertFalse(
            FeatureFlags(defaults: defaults, remoteValues: StubRemoteFeatureValues(values: ["account_categories_enabled": true]))
                .isEnabled(.accountCategories),
            "The launch argument / stored value wins over Remote Config"
        )
    }
}
