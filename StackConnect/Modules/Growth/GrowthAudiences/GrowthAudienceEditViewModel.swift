import Foundation
import APIProviderFirebase

// MARK: - Protocol

/// The "New Audience" / "Edit Audience" form.
@MainActor
protocol GrowthAudienceEditViewModelProtocol: ObservableObject {
    var uiState: GrowthAudienceEditUiState { get set }
    /// The audience the form describes, or `nil` while it isn't valid.
    func makeAudience() -> Audience?
}

// MARK: - UiState

struct GrowthAudienceEditUiState {
    let isNew: Bool
    let original: Audience
    /// Names taken by the project's other audiences.
    let takenNames: Set<String>
    /// Flags with a value for this audience (they follow a rename).
    let targetingFlagCount: Int

    var name: String
    /// The definition (Remote Config condition expression).
    var summary: String
    var description: String
    /// Firebase: the condition's tag color (raw API value); `nil` for another
    /// service.
    var firebaseTagColor: String?

    init(audience: Audience, isNew: Bool, takenNames: Set<String>, targetingFlagCount: Int) {
        self.isNew = isNew
        self.original = audience
        self.takenNames = takenNames.subtracting(isNew ? [] : [audience.name])
        self.targetingFlagCount = targetingFlagCount
        self.name = audience.name
        self.summary = audience.summary
        self.description = audience.description ?? ""
        if case .firebase(_, let color)? = audience.details {
            self.firebaseTagColor = color ?? RemoteConfigCondition.TagColor.blue.rawValue
        } else {
            self.firebaseTagColor = nil
        }
    }

    var trimmedName: String { name.trimmingCharacters(in: .whitespaces) }

    var isNameTaken: Bool { takenNames.contains(trimmedName) }

    var isValid: Bool { !trimmedName.isEmpty && !isNameTaken }

    /// The Firebase section (tag color) is shown.
    var showsFirebaseSection: Bool { firebaseTagColor != nil }
}

// MARK: - Implementation

@MainActor
final class GrowthAudienceEditViewModel: GrowthAudienceEditViewModelProtocol {

    @Published var uiState: GrowthAudienceEditUiState

    init(audience: Audience, isNew: Bool, takenNames: Set<String>, targetingFlagCount: Int) {
        self.uiState = GrowthAudienceEditUiState(audience: audience, isNew: isNew, takenNames: takenNames, targetingFlagCount: targetingFlagCount)
    }

    func makeAudience() -> Audience? {
        let state = uiState
        guard state.isValid else { return nil }
        var audience = state.original
        audience.name = state.trimmedName
        audience.summary = state.summary
        audience.description = state.description.isEmpty ? nil : state.description
        if let color = state.firebaseTagColor {
            audience.details = .firebase(expression: state.summary, tagColor: color)
        }
        return audience
    }
}
