import Foundation
import APIProviderFirebase

/// The Remote Config template logic shared by the Remote Config screen
/// (`RemoteConfigViewModel`) and the Growth Firebase adapter
/// (`FirebaseGrowthAdapter`): reading and publishing the template with its
/// ETag, flattening its parameters and building it back.
enum RemoteConfigTemplateService {

    /// One parameter of a template, with the group that owns it.
    struct Entry: Hashable {
        let name: String
        var parameter: RemoteConfigParameter
        /// The parameter group that owns it; `nil` for a top-level parameter.
        var group: String?
    }

    // MARK: - Network

    /// `GET` the template and its ETag.
    static func fetch(provider: APIProviderFirebase, projectId: String) async throws -> (template: RemoteConfigTemplate, etag: String) {
        let endpoint = FirebaseAPI.v1.remoteConfig(projectId: projectId).get()
        let (template, headers) = try await provider.requestWithHeaders(endpoint)
        return (template, Self.etag(from: headers))
    }

    /// `GET` the template and its ETag, `nil` when the response has none.
    /// The Growth path: without an ETag it must not publish (`If-Match: *`
    /// would overwrite whatever changed meanwhile).
    static func fetchRevision(provider: APIProviderFirebase, projectId: String) async throws -> (template: RemoteConfigTemplate, etag: String?) {
        let endpoint = FirebaseAPI.v1.remoteConfig(projectId: projectId).get()
        let (template, headers) = try await provider.requestWithHeaders(endpoint)
        return (template, Self.revisionETag(from: headers))
    }

    /// `PUT` `template` on top of `etag`, returning the new ETag or `nil`
    /// when the response has none (the Growth path).
    static func publishRevision(
        _ template: RemoteConfigTemplate,
        etag: String,
        provider: APIProviderFirebase,
        projectId: String
    ) async throws -> (template: RemoteConfigTemplate, etag: String?) {
        let endpoint = FirebaseAPI.v1.remoteConfig(projectId: projectId).put(template, etag: etag)
        let (saved, headers) = try await provider.requestWithHeaders(endpoint)
        return (saved, Self.revisionETag(from: headers))
    }

    /// `PUT` `template` on top of `etag`: Remote Config refuses it (412) when
    /// the template changed since.
    /// - Returns: the template as stored, and its new ETag.
    static func publish(
        _ template: RemoteConfigTemplate,
        etag: String,
        provider: APIProviderFirebase,
        projectId: String
    ) async throws -> (template: RemoteConfigTemplate, etag: String) {
        let endpoint = FirebaseAPI.v1.remoteConfig(projectId: projectId).put(template, etag: etag)
        let (saved, headers) = try await provider.requestWithHeaders(endpoint)
        return (saved, Self.etag(from: headers))
    }

    /// The `ETag` response header, `"*"` when absent (the Remote Config
    /// screen's historic behaviour, kept as is).
    static func etag(from headers: [AnyHashable: Any]) -> String {
        revisionETag(from: headers) ?? "*"
    }

    /// The `ETag` response header (any case), `nil` when absent or empty.
    static func revisionETag(from headers: [AnyHashable: Any]) -> String? {
        for (key, value) in headers {
            guard let name = key as? String, name.caseInsensitiveCompare("ETag") == .orderedSame,
                  let etag = value as? String, !etag.isEmpty else { continue }
            return etag
        }
        return nil
    }

    /// Remote Config refused a publish because the template changed since it
    /// was read (412 Precondition Failed; 409 on a version conflict).
    static func isConflict(_ error: Error) -> Bool {
        if case .requestFailure(let status, _, _)? = error as? APIProviderFirebase.Error {
            return status == 412 || status == 409
        }
        return false
    }

    // MARK: - Template ⇄ parameters

    /// Every parameter of `template`, top-level ones and those inside groups,
    /// sorted by name. A name found both at the top level and in a group is
    /// listed once, as top-level.
    static func entries(of template: RemoteConfigTemplate) -> [Entry] {
        var entries: [Entry] = []
        var names = Set<String>()

        for (name, parameter) in template.parameters ?? [:] {
            entries.append(Entry(name: name, parameter: parameter, group: nil))
            names.insert(name)
        }

        for (groupName, group) in (template.parameterGroups ?? [:]).sorted(by: { $0.key < $1.key }) {
            for (name, parameter) in group.parameters ?? [:] where !names.contains(name) {
                entries.append(Entry(name: name, parameter: parameter, group: groupName))
                names.insert(name)
            }
        }

        return entries.sorted { $0.name < $1.name }
    }

    /// The template of the Remote Config screen: `parameters` and
    /// `conditions` on top of `baseGroups` (the groups of the template last
    /// read). A parameter owned by a base group stays in it, with its edits;
    /// the others are top-level.
    ///
    /// Kept exactly as the screen always built it: a group parameter missing
    /// from `parameters` keeps its base value.
    static func template(
        parameters: [(name: String, parameter: RemoteConfigParameter)],
        conditions: [RemoteConfigCondition],
        baseGroups: [String: RemoteConfigParameterGroup]?
    ) -> RemoteConfigTemplate {
        // Collect all parameter keys that live inside groups so we can
        // avoid duplicating them at the top level (Firebase rejects duplicates).
        var groupParamKeys = Set<String>()
        for (_, group) in baseGroups ?? [:] {
            for key in group.parameters?.keys ?? [:].keys {
                groupParamKeys.insert(key)
            }
        }

        // Top-level parameters: only those NOT owned by any group.
        var params: [String: RemoteConfigParameter] = [:]
        for item in parameters where !groupParamKeys.contains(item.name) {
            params[item.name] = item.parameter
        }

        // Rebuild groups, applying any edits the user made to group-owned parameters.
        var updatedGroups = baseGroups
        if var groups = updatedGroups {
            for (groupName, group) in groups {
                var groupParams = group.parameters ?? [:]
                for key in groupParams.keys {
                    if let item = parameters.first(where: { $0.name == key }) {
                        groupParams[key] = item.parameter
                    }
                }
                groups[groupName] = RemoteConfigParameterGroup(
                    description: group.description,
                    parameters: groupParams
                )
            }
            updatedGroups = groups
        }

        return RemoteConfigTemplate(
            conditions: conditions,
            parameters: params,
            parameterGroups: updatedGroups
        )
    }

    /// A template from `entries`, each placed by its own `group`: in that
    /// group when it has one, top-level otherwise. Every group of `groups`
    /// is kept (with its description), even when it has no parameter left;
    /// a group only named by an entry is created without description.
    static func template(
        entries: [Entry],
        conditions: [RemoteConfigCondition],
        groups: [GrowthParameterGroup]
    ) -> RemoteConfigTemplate {
        var topLevel: [String: RemoteConfigParameter] = [:]
        var grouped: [String: RemoteConfigParameterGroup] = [:]
        for group in groups {
            grouped[group.name] = RemoteConfigParameterGroup(description: group.description, parameters: [:])
        }
        for entry in entries {
            if let groupName = entry.group {
                var group = grouped[groupName] ?? RemoteConfigParameterGroup(parameters: [:])
                var parameters = group.parameters ?? [:]
                parameters[entry.name] = entry.parameter
                group.parameters = parameters
                grouped[groupName] = group
            } else {
                topLevel[entry.name] = entry.parameter
            }
        }
        return RemoteConfigTemplate(
            conditions: conditions,
            parameters: topLevel,
            parameterGroups: grouped.isEmpty ? nil : grouped
        )
    }
}
