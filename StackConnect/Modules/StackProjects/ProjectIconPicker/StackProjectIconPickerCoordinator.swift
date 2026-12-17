import SwiftUI

/// The "Project Icon" sheet's own presentations: the camera.
@MainActor
final class StackProjectIconPickerCoordinator: ObservableObject {
    @Published var isShowingCamera = false

    func showCamera() {
        isShowingCamera = true
    }

    func dismissCamera() {
        isShowingCamera = false
    }
}
