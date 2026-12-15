import SwiftUI

/// Where one step of a long operation is.
enum StackStepState: String, Equatable, Sendable {
    case pending
    case active
    case done
    /// Finished, but partly failed (best effort).
    case warning
    /// Stopped the operation.
    case failed
}

/// The state of one step of a long operation, as a 22 pt mark: a green
/// check (done), a spinner (running), a gray ring (pending), an orange
/// triangle (finished with a warning) or a red cross (failed). Each state
/// has its own shape, so colour is never the only cue; the row says the
/// state in words to VoiceOver. With Reduce Motion the spinner is a still
/// quarter ring.
struct StackStepStateIcon: View {

    let state: StackStepState
    var size: CGFloat = 22

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isSpinning = false

    var body: some View {
        Group {
            switch state {
            case .done:
                buildSymbol("checkmark.circle.fill", color: .green)
            case .warning:
                buildSymbol("exclamationmark.triangle.fill", color: .orange)
            case .failed:
                buildSymbol("xmark.circle.fill", color: .red)
            case .pending:
                Circle()
                    .strokeBorder(Color(.systemGray3), lineWidth: 1.5)
            case .active:
                buildSpinner()
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func buildSymbol(_ name: String, color: Color) -> some View {
        Image(systemName: name)
            .resizable()
            .scaledToFit()
            .foregroundStyle(color)
    }

    private func buildSpinner() -> some View {
        ZStack {
            Circle()
                .stroke(Color(.systemGray5), lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: 0.25)
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(isSpinning ? 360 : 0))
        }
        .padding(1.5)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) {
                isSpinning = true
            }
        }
    }
}

/// One step of a long operation: its state mark, title and optional detail
/// (orange while it needs attention). Read by VoiceOver as one element:
/// "title, detail, state".
struct StackProgressStepRow: View {

    let title: String
    var detail: String?
    let state: StackStepState
    let stateDescription: String
    /// Shows the detail of pending steps too (one account); otherwise only
    /// the running step's and a warning's.
    var showsPendingDetail = true

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            StackStepStateIcon(state: state)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                    .fontWeight(state == .active ? .semibold : .regular)
                    .foregroundStyle(state == .pending ? .secondary : .primary)
                if let detail, showsDetail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(state == .warning ? Color.orange : .secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([title, showsDetail ? detail : nil].compactMap { $0 }.joined(separator: ", "))
        .accessibilityValue(stateDescription)
    }

    private var showsDetail: Bool {
        showsPendingDetail || state == .active || state == .warning
    }
}
