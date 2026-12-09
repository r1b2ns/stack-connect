import Foundation

/// When each versionCode of one Google Play app first appeared on each track
/// (`googleplay-versioncodes-seen.{accountId}.{packageName}`). Google Play's
/// tracks carry no timestamps (plan `today.md` §14 item 8), so Today's
/// deliveries date a Play build by the syncs around it: the versionCode was
/// absent at `notSeenAt` (the app's previous check) and present at
/// `firstSeenAt`. Updated by `GooglePlayAccountSync` from every release
/// summaries refresh; removed by `AccountCascadeDeleter`.
struct GooglePlayVersionCodesSeenCache: GooglePlayAppScopedCache, Equatable {
    static let keyPrefix = "googleplay-versioncodes-seen"
    /// Sightings kept per track (the newest).
    static let limitPerTrack = 20

    let accountId: String
    let packageName: String
    /// The latest refresh that read this app's tracks.
    var lastCheckedAt: Date
    /// Track → its sightings, newest first.
    var tracks: [String: [GooglePlayVersionCodeSighting]]

    /// `previous` updated with `summaries`, read at `checkedAt`: a versionCode
    /// new on a track is first seen now and was absent at the previous
    /// check. Every versionCode of the first record is a baseline (already
    /// there, not news). Tracks the refresh did not read keep their
    /// sightings.
    static func updated(
        _ previous: GooglePlayVersionCodesSeenCache?,
        summaries: [GooglePlayReleaseSummaryModel],
        accountId: String,
        packageName: String,
        checkedAt: Date
    ) -> GooglePlayVersionCodesSeenCache {
        var tracks = previous?.tracks ?? [:]
        let byTrack = Dictionary(grouping: summaries, by: \.track)
        for (track, releases) in byTrack {
            var sightings = tracks[track] ?? []
            let known = Set(sightings.map(\.versionCode))
            for release in releases.sorted(by: { $0.highestVersionCode > $1.highestVersionCode }) {
                for code in release.versionCodes where !known.contains(code) && !sightings.contains(where: { $0.versionCode == code }) {
                    sightings.append(GooglePlayVersionCodeSighting(
                        versionCode: code,
                        releaseName: release.name,
                        firstSeenAt: checkedAt,
                        notSeenAt: previous?.lastCheckedAt,
                        isBaseline: previous == nil
                    ))
                }
            }
            tracks[track] = Array(sightings.sorted { lhs, rhs in
                if lhs.firstSeenAt != rhs.firstSeenAt { return lhs.firstSeenAt > rhs.firstSeenAt }
                return (Int64(lhs.versionCode) ?? 0) > (Int64(rhs.versionCode) ?? 0)
            }.prefix(limitPerTrack))
        }
        return GooglePlayVersionCodesSeenCache(
            accountId: accountId,
            packageName: packageName,
            lastCheckedAt: max(checkedAt, previous?.lastCheckedAt ?? .distantPast),
            tracks: tracks
        )
    }

    /// The versionCodes that appeared since the first record, each once (the
    /// track it appeared on first: a later promotion to another track is the
    /// same build).
    var newSightings: [(track: String, sighting: GooglePlayVersionCodeSighting)] {
        var earliest: [String: (track: String, sighting: GooglePlayVersionCodeSighting)] = [:]
        for (track, sightings) in tracks.sorted(by: { $0.key < $1.key }) {
            for sighting in sightings where !sighting.isBaseline {
                if let current = earliest[sighting.versionCode], current.sighting.firstSeenAt <= sighting.firstSeenAt { continue }
                earliest[sighting.versionCode] = (track, sighting)
            }
        }
        return earliest.values.sorted { $0.sighting.firstSeenAt > $1.sighting.firstSeenAt }
    }
}

/// One versionCode on one track.
struct GooglePlayVersionCodeSighting: Codable, Hashable, Sendable {
    let versionCode: String
    /// The release's name when first seen ("3.6.0 (2041)").
    var releaseName: String?
    /// The refresh that first read it on the track.
    let firstSeenAt: Date
    /// The app's previous refresh, when it was not there; `nil` for a
    /// baseline.
    let notSeenAt: Date?
    /// Already there at the first record: not a new build.
    let isBaseline: Bool

    /// "3.6.0" from "3.6.0 (2041)".
    var versionName: String? {
        guard let releaseName, !releaseName.isEmpty else { return nil }
        let short = GooglePlayReleaseNaming.shortName(name: releaseName, versionCodes: [versionCode])
        return short == versionCode ? nil : short
    }
}
