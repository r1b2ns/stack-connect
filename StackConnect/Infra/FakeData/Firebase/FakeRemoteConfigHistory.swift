#if DEBUG
import Foundation

/// The published Remote Config versions of the fake Firebase projects, each
/// with its whole template, as the REST API returns them. Between them they
/// cover what the version history shows:
///
/// - **Trailhead**: #47 (values, long JSON, a new and a removed parameter, a
///   group move, a condition reorder), #46 (in-app default, a condition's
///   expression), #45 (rollback to #43), #44 (forced), #43 (formatting only,
///   an experiment), #42 (published with no changes), #41 (the oldest one
///   kept: #40 is gone).
/// - **Mosaic Notes**: #112 (a new condition), #111 (a field the app doesn't
///   know), #110 (its base, #109, is listed but its content is gone: 404).
enum FakeRemoteConfigHistory {

    struct Version {
        let number: Int
        /// The API's `Version` object.
        var metadata: [String: Any]
        /// `nil`: listed, but reading it answers 404.
        var template: [String: Any]?
    }

    /// Newest first; the first one is the active template.
    static func versions(for projectId: String, clock: FakeClock) -> [Version] {
        projectId == FakeFirebaseCatalog.trailhead.projectId ? trailhead(clock) : mosaic(clock)
    }

    // MARK: - People

    private static let mateus = ["email": "mateus.rocha@northwind.example", "name": "Mateus Rocha"]
    private static let priya = ["email": "priya.raman@northwind.example", "name": "Priya Raman"]
    private static let releaseBot = ["email": "release-bot@trailhead-prod-4f2a1.iam.gserviceaccount.com"]

    // MARK: - Trailhead

    private static func trailhead(_ clock: FakeClock) -> [Version] {
        var template = Template(
            conditions: [
                condition("iOS users", "device.os == 'ios'", "BLUE"),
                condition("Brazil", "device.country in ['BR']", "GREEN"),
                condition("Beta testers", "app.userProperty['beta_tester'].exactlyMatches(['true'])", "PURPLE"),
                condition("Premium", "app.userProperty['plan'].exactlyMatches(['premium'])", "DEEP_ORANGE")
            ],
            parameters: [
                "welcome_message": parameter("Find your next trail", "STRING", "Headline on the Explore tab",
                                             ["Brazil": "Encontre sua próxima trilha", "Beta testers": "Try the new trails first"]),
                "shade_forecast_enabled": parameter("false", "BOOLEAN", "Shows the shade forecast layer on routes", ["Beta testers": "true"]),
                "min_supported_version": parameter("4.0.0", "STRING", "Older versions are asked to update"),
                "paywall_variant": parameter("annual_first", "STRING", "Order of plans on the paywall (A/B test)", ["Brazil": "monthly_first"]),
                "gps_interval_seconds": parameter("5", "NUMBER", "Sampling interval while tracking", ["Beta testers": "10"]),
                "legacy_banner_text": parameter("Winter sale", "STRING", "")
            ],
            groups: [
                "Maps": group("Offline maps and rendering", [
                    "max_offline_regions": parameter("5", "NUMBER", "Regions a user can keep offline", ["Premium": "50"]),
                    "map_style_config": parameter(#"{"darkMode":"auto","contourInterval":20,"hillshade":true,"layers":["trails","water"],"maxZoom":16}"#,
                                                  "JSON", "Default map style")
                ]),
                "Tracking": group("Live GPS tracking", [
                    "low_power_mode_enabled": parameter("false", "BOOLEAN", "Battery-saving tracking (beta)", ["Beta testers": "true"])
                ])
            ]
        )
        var versions: [Version] = []
        func publish(_ number: Int, at time: String, _ origin: String, _ user: [String: String], _ note: String = "",
                     type: String = "INCREMENTAL_UPDATE", rollbackSource: Int? = nil) {
            versions.append(version(number, at: time, origin: origin, user: user, note: note, type: type,
                                    rollbackSource: rollbackSource, template: template))
        }

        publish(41, at: clock.iso(daysAgo: 88), "ADMIN_SDK_NODE", releaseBot)
        publish(42, at: clock.iso(daysAgo: 12), "CONSOLE", priya, "Republish")

        template.set("map_style_config", in: "Maps",
                     defaultValue: ["value": "{\n  \"contourInterval\": 20,\n  \"darkMode\": \"auto\",\n  \"hillshade\": true,\n  \"layers\": [\"trails\", \"water\"],\n  \"maxZoom\": 16\n}"])
        template.set("max_offline_regions", in: "Maps", conditionalValues: ["Premium": ["experimentValue": [
            "experimentId": "offline-limit", "exposurePercent": 20,
            "variantValue": [["variantId": "baseline", "noChange": true], ["variantId": "fifty", "value": "50"]]
        ] as [String: Any]]])
        publish(43, at: clock.iso(daysAgo: 7), "CONSOLE", mateus, "Map style and limits")

        let beforePaywall = template
        template.set("paywall_variant", defaultValue: ["value": "monthly_first"])
        publish(44, at: clock.iso(daysAgo: 2, hoursAgo: 1), "CONSOLE", priya, "Monthly paywall first", type: "FORCED_UPDATE")
        template = beforePaywall
        publish(45, at: clock.iso(daysAgo: 2), "CONSOLE", priya, "Back to the previous paywall", type: "ROLLBACK", rollbackSource: 43)

        template.set("max_offline_regions", in: "Maps", defaultValue: ["value": "8"], conditionalValues: ["Premium": ["value": "50"]])
        template.set("low_power_mode_enabled", in: "Tracking", defaultValue: ["useInAppDefault": true])
        template.conditions[3]["expression"] = "app.userProperty['plan'].exactlyMatches(['premium', 'family'])"
        publish(46, at: clock.iso(hoursAgo: 3), "REST_API", releaseBot)

        template.conditions.swapAt(1, 2)
        template.set("shade_forecast_enabled", conditionalValues: ["Beta testers": ["value": "true"], "iOS users": ["value": "true"]])
        template.set("min_supported_version", defaultValue: ["value": "4.2.0"], description: "Older versions must update")
        template.set("map_style_config", in: "Maps", defaultValue: [
            "value": #"{"contourInterval":10,"darkMode":"auto","hillshade":true,"layers":["trails","water","shade"],"maxZoom":18,"shadeOpacity":0.6}"#
        ])
        template.move("gps_interval_seconds", to: "Tracking")
        template.parameters["legacy_banner_text"] = nil
        template.groups["Maps"]?.parameters["offline_maps_v2_enabled"] = parameter("false", "BOOLEAN", "New offline maps engine")
        publish(47, at: clock.iso(hoursAgo: 2), "CONSOLE", mateus, "Enable the shade forecast for iOS")

        return versions.reversed()
    }

    // MARK: - Mosaic Notes

    private static func mosaic(_ clock: FakeClock) -> [Version] {
        var template = Template(
            conditions: [
                condition("Android", "device.os == 'android'", "GREEN"),
                condition("Vision Pro", "app.id == '1:719305846211:ios:6d2b8e4a1c9f7e33'", "INDIGO")
            ],
            parameters: [
                "templates_catalog_version": parameter("2026.11", "STRING", "Board templates catalog to download"),
                "tags_enabled": parameter("false", "BOOLEAN", "Tags across boards"),
                "max_board_collaborators": parameter("10", "NUMBER", "Live collaborators per board", ["Vision Pro": "6"]),
                "onboarding_steps": parameter(#"["canvas","pencil","outline","share"]"#, "JSON", "Order of onboarding cards",
                                              ["Android": #"["canvas","stylus","outline","share"]"#])
            ],
            groups: [:]
        )
        let expired = version(109, at: clock.iso(daysAgo: 89), origin: "CONSOLE", user: priya, note: "Catalog 2026.09", template: nil)
        let catalog = version(110, at: clock.iso(daysAgo: 30), origin: "CONSOLE", user: priya, note: "Catalog 2026.11", template: template)

        // A field added to the API after this version of the app.
        template.parameters["tags_enabled"]?["releaseStage"] = "PREVIEW"
        let unknown = version(111, at: clock.iso(daysAgo: 9), origin: "TERRAFORM", user: ["email": priya["email"] ?? ""], note: "", template: template)

        template.parameters["tags_enabled"]?["releaseStage"] = nil
        template.conditions.append(condition("10% rollout", "percent <= 10", "ORANGE"))
        template.set("tags_enabled", conditionalValues: ["10% rollout": ["value": "true"]])
        let current = version(112, at: clock.iso(daysAgo: 2, hoursAgo: 5), origin: "REST_API", user: priya, note: "Roll out tags to 10%", template: template)

        return [current, unknown, catalog, expired]
    }

    // MARK: - Building

    /// A template being edited from one version to the next.
    private struct Template {
        var conditions: [[String: Any]]
        var parameters: [String: [String: Any]]
        var groups: [String: (description: String, parameters: [String: [String: Any]])]

        mutating func set(_ name: String, in group: String? = nil, defaultValue: [String: Any]? = nil,
                          conditionalValues: [String: [String: Any]]? = nil, description: String? = nil) {
            var parameter = (group.map { groups[$0]?.parameters[name] } ?? parameters[name]) ?? [:]
            if let defaultValue { parameter["defaultValue"] = defaultValue }
            if let conditionalValues { parameter["conditionalValues"] = conditionalValues }
            if let description { parameter["description"] = description }
            if let group {
                groups[group]?.parameters[name] = parameter
            } else {
                parameters[name] = parameter
            }
        }

        mutating func move(_ name: String, to group: String) {
            groups[group]?.parameters[name] = parameters.removeValue(forKey: name)
        }

        func json(version: [String: Any]) -> [String: Any] {
            var json: [String: Any] = ["conditions": conditions, "parameters": parameters, "version": version]
            if !groups.isEmpty {
                json["parameterGroups"] = groups.mapValues { ["description": $0.description, "parameters": $0.parameters] as [String: Any] }
            }
            return json
        }
    }

    private static func version(_ number: Int, at time: String, origin: String, user: [String: String], note: String,
                                type: String = "INCREMENTAL_UPDATE", rollbackSource: Int? = nil, template: Template?) -> Version {
        var metadata: [String: Any] = ["versionNumber": String(number), "updateTime": time, "updateOrigin": origin,
                                       "updateType": type, "updateUser": user]
        if !note.isEmpty { metadata["description"] = note }
        if let rollbackSource { metadata["rollbackSource"] = String(rollbackSource) }
        return Version(number: number, metadata: metadata, template: template?.json(version: metadata))
    }

    private static func condition(_ name: String, _ expression: String, _ color: String) -> [String: Any] {
        ["name": name, "expression": expression, "tagColor": color]
    }

    private static func parameter(_ value: String, _ type: String, _ description: String,
                                  _ conditionalValues: [String: String] = [:]) -> [String: Any] {
        var parameter: [String: Any] = ["defaultValue": ["value": value], "valueType": type]
        if !description.isEmpty { parameter["description"] = description }
        if !conditionalValues.isEmpty { parameter["conditionalValues"] = conditionalValues.mapValues { ["value": $0] } }
        return parameter
    }

    private static func group(_ description: String, _ parameters: [String: [String: Any]]) -> (description: String, parameters: [String: [String: Any]]) {
        (description, parameters)
    }
}
#endif
