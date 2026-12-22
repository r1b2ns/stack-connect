import Foundation

// MARK: - Revision

/// The version of a project's flags the service handed out, needed to write
/// them back safely (Remote Config: the template ETag).
struct GrowthFlagsRevision: Hashable, Sendable {
    /// The concurrency token sent back with a publish (Remote Config ETag).
    var token: String
    /// The service's version label (Remote Config version number).
    var version: String?
    /// Who published it (e-mail or name), when the service says.
    var updatedBy: String?
    var updatedAt: Date?
    var details: GrowthFlagsRevisionDetails?
}

/// What only one service keeps about a revision, needed to write it back.
enum GrowthFlagsRevisionDetails: Hashable, Sendable {
    /// Remote Config parameter groups (members are in each flag's details).
    case firebase(parameterGroups: [GrowthParameterGroup])
}

/// A Remote Config parameter group.
struct GrowthParameterGroup: Codable, Hashable, Sendable {
    let name: String
    var description: String?
}

// MARK: - Document

/// Every flag and audience of one project, as read from or published to the
/// service in one go, plus the editing operations the shared screens use.
///
/// Edits keep the document consistent: renaming an audience renames the
/// variants and rules that target it, deleting one drops them, and rules
/// always follow the audiences' evaluation order.
struct GrowthFlagsDocument: Hashable, Sendable {
    let accountId: String
    let provider: ProviderType
    /// `GrowthProject.id`.
    let projectId: String
    /// `GrowthProject.origin.externalId` (Firebase project id).
    let projectExternalId: String
    /// Sorted by key.
    private(set) var flags: [GrowthFlag]
    /// In evaluation order.
    private(set) var audiences: [Audience]
    /// `nil` for a document built from the cache only: it can't be published.
    var revision: GrowthFlagsRevision?

    init(
        project: GrowthProject,
        flags: [GrowthFlag],
        audiences: [Audience],
        revision: GrowthFlagsRevision?
    ) {
        self.accountId = project.origin.accountId
        self.provider = project.origin.provider
        self.projectId = project.id
        self.projectExternalId = project.origin.externalId
        self.flags = flags
        self.audiences = audiences.sorted { ($0.evaluationOrder ?? .max, $0.name) < ($1.evaluationOrder ?? .max, $1.name) }
        self.revision = revision
        normalize()
    }

    // MARK: Records

    /// The origin of the flag keyed `key` in this project.
    func flagOrigin(key: String) -> RecordOrigin {
        RecordOrigin(accountId: accountId, provider: provider, externalId: "\(projectExternalId).\(key)")
    }

    /// The origin of the audience named `name` in this project.
    func audienceOrigin(name: String) -> RecordOrigin {
        RecordOrigin(accountId: accountId, provider: provider, externalId: "\(projectExternalId).\(name)")
    }

    /// The `Audience.id` of the audience named `name` in this project.
    func audienceId(name: String) -> String {
        audienceOrigin(name: name).qualifiedId
    }

    func flag(key: String) -> GrowthFlag? {
        flags.first { $0.key == key }
    }

    func audience(id: String) -> Audience? {
        audiences.first { $0.id == id }
    }

    /// The flags with a variant served to `audience`.
    func flags(targeting audience: Audience) -> [GrowthFlag] {
        flags.filter { flag in flag.rules.contains { $0.audienceId == audience.id } }
    }

    // MARK: Flags

    /// Adds `flag`, or replaces the flag keyed `previousKey` (a rename) or
    /// `flag.key`. The flag is re-keyed into this project.
    mutating func upsertFlag(_ flag: GrowthFlag, replacing previousKey: String? = nil) {
        let stored = rekeyed(flag, key: flag.key)
        flags.removeAll { $0.key == (previousKey ?? flag.key) || $0.key == flag.key }
        flags.append(stored)
        normalize()
    }

    mutating func deleteFlag(key: String) {
        flags.removeAll { $0.key == key }
    }

    // MARK: Audiences

    /// Appends `audience` last in evaluation order. Ignored when an audience
    /// already has its name.
    mutating func addAudience(_ audience: Audience) {
        guard !audiences.contains(where: { $0.name == audience.name }) else { return }
        audiences.append(rekeyed(audience, name: audience.name))
        normalize()
    }

    /// Replaces the audience `id` with `audience`, keeping its place. A new
    /// name renames the variants and rules that target it. Ignored when
    /// another audience already has the new name.
    mutating func updateAudience(id: String, with audience: Audience) {
        guard let index = audiences.firstIndex(where: { $0.id == id }) else { return }
        let previous = audiences[index]
        if audience.name != previous.name, audiences.contains(where: { $0.name == audience.name }) { return }
        audiences[index] = rekeyed(audience, name: audience.name)
        if audience.name != previous.name {
            let newId = audiences[index].id
            flags = flags.map { flag in
                var flag = flag
                flag.variants = flag.variants.map { variant in
                    guard variant.key == previous.name else { return variant }
                    return FlagVariant(key: audience.name, name: variant.name, value: variant.value, managedValue: variant.managedValue)
                }
                flag.rules = flag.rules.map { rule in
                    guard rule.audienceId == previous.id else { return rule }
                    return FlagRule(
                        audienceId: newId,
                        variantKey: rule.variantKey == previous.name ? audience.name : rule.variantKey,
                        rolloutFraction: rule.rolloutFraction
                    )
                }
                return flag
            }
        }
        normalize()
    }

    /// Deletes the audience `id`, and the variants and rules that target it.
    mutating func deleteAudience(id: String) {
        guard let audience = audience(id: id) else { return }
        audiences.removeAll { $0.id == id }
        flags = flags.map { flag in
            var flag = flag
            let removedVariants = Set(flag.rules.filter { $0.audienceId == id }.map(\.variantKey))
            flag.rules.removeAll { $0.audienceId == id }
            let stillUsed = Set(flag.rules.map(\.variantKey))
            flag.variants.removeAll { variant in
                (removedVariants.contains(variant.key) || variant.key == audience.name) && !stillUsed.contains(variant.key)
            }
            return flag
        }
        normalize()
    }

    mutating func moveAudiences(from source: IndexSet, to destination: Int) {
        audiences.move(fromOffsets: source, toOffset: destination)
        normalize()
    }

    /// Appends a copy of the audience `id` named `"<name>_copy"` (then
    /// `_copy2`, … while taken).
    mutating func duplicateAudience(id: String) {
        guard let audience = audience(id: id) else { return }
        var name = audience.name + "_copy"
        var suffix = 2
        while audiences.contains(where: { $0.name == name }) {
            name = audience.name + "_copy\(suffix)"
            suffix += 1
        }
        var copy = audience
        copy.name = name
        addAudience(copy)
    }

    // MARK: Helpers

    private func rekeyed(_ flag: GrowthFlag, key: String) -> GrowthFlag {
        GrowthFlag(
            origin: flagOrigin(key: key),
            projectId: projectId,
            key: key,
            description: flag.description,
            valueType: flag.valueType,
            defaultValue: flag.defaultValue,
            variants: flag.variants,
            rules: flag.rules,
            isEnabled: flag.isEnabled,
            kind: flag.kind,
            updatedAt: flag.updatedAt,
            details: flag.details,
            managedDefaultValue: flag.managedDefaultValue
        )
    }

    private func rekeyed(_ audience: Audience, name: String) -> Audience {
        Audience(
            origin: audienceOrigin(name: name),
            projectId: projectId,
            name: name,
            summary: audience.summary,
            size: audience.size,
            details: audience.details,
            description: audience.description,
            evaluationOrder: audience.evaluationOrder
        )
    }

    /// Numbers the audiences in order, sorts the flags by key and each flag's
    /// rules by its audience's evaluation order.
    private mutating func normalize() {
        for index in audiences.indices {
            audiences[index].evaluationOrder = index
        }
        let order = Dictionary(audiences.map { ($0.id, $0.evaluationOrder ?? .max) }, uniquingKeysWith: { first, _ in first })
        flags.sort { $0.key < $1.key }
        for index in flags.indices {
            flags[index].rules.sort { (order[$0.audienceId] ?? .max) < (order[$1.audienceId] ?? .max) }
        }
    }
}
