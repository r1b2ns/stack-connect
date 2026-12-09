import Foundation
@testable import StackConnect

extension FeatureFlags {

    /// Flags backed by a fresh, private `UserDefaults` suite (never the shared
    /// store), with `googlePlayAccounts` set as asked and no remote value.
    static func testing(googlePlayAccounts: Bool) -> FeatureFlags {
        let suite = "FeatureFlagsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        defaults.set(googlePlayAccounts, forKey: FeatureFlag.googlePlayAccounts.rawValue)
        return FeatureFlags(defaults: defaults, remoteValues: StubRemoteFeatureValues())
    }

    /// New Google Play accounts allowed (stored ones show either way).
    static var googlePlayOn: FeatureFlags { testing(googlePlayAccounts: true) }
    static var googlePlayOff: FeatureFlags { testing(googlePlayAccounts: false) }

    /// Flags on a fresh, private suite with each flag of `values` set as
    /// asked (the code host flags, for example) and no remote value.
    static func testing(_ values: [FeatureFlag: Bool]) -> FeatureFlags {
        let suite = "FeatureFlagsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        for (flag, value) in values {
            defaults.set(value, forKey: flag.rawValue)
        }
        return FeatureFlags(defaults: defaults, remoteValues: StubRemoteFeatureValues())
    }

    /// Flags on a fresh, private suite with `networkAudit` set as asked.
    static func testing(networkAudit: Bool) -> FeatureFlags {
        let suite = "FeatureFlagsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        defaults.set(networkAudit, forKey: FeatureFlag.networkAudit.rawValue)
        return FeatureFlags(defaults: defaults, remoteValues: StubRemoteFeatureValues())
    }
}

/// Remote Config stand-in: the given values, nothing else.
struct StubRemoteFeatureValues: RemoteFeatureValueProviding {
    var values: [String: Bool] = [:]

    func boolValue(forKey key: String) -> Bool? {
        values[key]
    }
}

extension HomeWidgetDataLoader {

    /// Source compatibility for tests written while `googlePlayAccounts` hid
    /// Google Play rows (e.g. `GooglePlayAppListFavoriteArchiveTests`): the
    /// loader no longer reads the flag, so `featureFlags` is ignored. Remove
    /// once no test passes it.
    static func loadGooglePlaySources(
        storage: PersistentStorable,
        accounts: [String: AccountModel],
        requiring resource: AccountRuleResource,
        includesReleaseCaches: Bool,
        featureFlags: FeatureFlags
    ) async -> [GooglePlayDashboardSource] {
        await loadGooglePlaySources(
            storage: storage, accounts: accounts, requiring: resource, includesReleaseCaches: includesReleaseCaches
        )
    }
}
