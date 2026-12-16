import SwiftUI

/// The last screen: what was added (or reconnected), "View in List" and,
/// after adding, "Add Another Account". Opened from the onboarding, only
/// "OK", back to the onboarding.
struct AccountWizardDoneView: View {

    let result: AccountWizardResult
    let origin: AccountWizardOrigin
    let closeAction: AccountWizardDoneCloseAction
    let offersAddAnother: Bool
    let onClose: () -> Void
    let onAddAnother: () -> Void

    private var tint: Color { result.provider?.color ?? .accentColor }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)

                Text(AccountWizardCopy.doneTitle(for: result))
                    .font(.title)
                    .fontWeight(.bold)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)

                if !result.names.isEmpty {
                    buildNames()
                }

                Text(AccountWizardCopy.doneMessage(for: result, origin: origin))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                buildButtons()
                    .padding(.top, 8)
            }
            .padding(24)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .background(Color(.systemGroupedBackground))
        .trackScreen(.accountWizardDone)
    }

    private func buildButtons() -> some View {
        VStack(spacing: 12) {
            StackTrackedButton(closeAction == .ok ? .ok : .viewInList, on: .accountWizardDone) {
                onClose()
            } label: {
                Text(AccountWizardCopy.doneCloseTitle(for: closeAction))
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(tint)

            if offersAddAnother {
                Button {
                    onAddAnother()
                } label: {
                    Text("Add Another Account", comment: "Account wizard done screen: starts the wizard again at the account type.")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func buildNames() -> some View {
        VStack(spacing: 6) {
            ForEach(result.names, id: \.self) { name in
                Text(name)
                    .font(.body)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color(.secondarySystemGroupedBackground), in: Capsule())
            }
        }
    }
}
