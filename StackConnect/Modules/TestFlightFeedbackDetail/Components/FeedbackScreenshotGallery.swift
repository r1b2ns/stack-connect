import SwiftUI

// MARK: - Gallery

/// The screenshots of a screenshot feedback in a paged gallery. Tapping one
/// opens it full screen (`FeedbackScreenshotViewer`), zoomable.
struct FeedbackScreenshotGallery: View {

    let screenshots: [BetaFeedbackScreenshotModel]
    let screen: AnalyticsScreen

    @State private var selection = 0
    @State private var viewerIndex: Int?

    var body: some View {
        TabView(selection: $selection) {
            ForEach(Array(screenshots.enumerated()), id: \.element.id) { index, screenshot in
                StackTrackedButton(.screenshot, on: screen) {
                    viewerIndex = index
                } label: {
                    StackFeedbackScreenshotImage(screenshot: screenshot)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .padding(.horizontal, 8)
                        .padding(.bottom, screenshots.count > 1 ? 36 : 8)
                }
                .buttonStyle(.plain)
                .tag(index)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: screenshots.count > 1 ? .always : .never))
        .indexViewStyle(.page(backgroundDisplayMode: .always))
        .frame(height: 460)
        .fullScreenCover(isPresented: Binding(
            get: { viewerIndex != nil },
            set: { if !$0 { viewerIndex = nil } }
        )) {
            FeedbackScreenshotViewer(screenshots: screenshots, initialIndex: viewerIndex ?? 0)
        }
    }
}

// MARK: - Full-screen viewer

/// The screenshots full screen on black, paged, with pinch and double-tap
/// zoom on each.
struct FeedbackScreenshotViewer: View {

    let screenshots: [BetaFeedbackScreenshotModel]

    @State private var selection: Int
    @Environment(\.dismiss) private var dismiss

    init(screenshots: [BetaFeedbackScreenshotModel], initialIndex: Int) {
        self.screenshots = screenshots
        _selection = State(initialValue: initialIndex)
    }

    var body: some View {
        NavigationStack {
            TabView(selection: $selection) {
                ForEach(Array(screenshots.enumerated()), id: \.element.id) { index, screenshot in
                    ZoomableFeedbackScreenshot(screenshot: screenshot)
                        .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: screenshots.count > 1 ? .always : .never))
            .background(Color.black.ignoresSafeArea())
            .navigationTitle(screenshots.count > 1 ? "\(selection + 1) / \(screenshots.count)" : "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.black, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Done")) { dismiss() }
                }
            }
        }
    }
}

/// One screenshot that zooms with a pinch (1×–5×) or a double tap and pans
/// while zoomed.
private struct ZoomableFeedbackScreenshot: View {

    let screenshot: BetaFeedbackScreenshotModel

    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        StackFeedbackScreenshotImage(screenshot: screenshot)
            .scaleEffect(scale)
            .offset(offset)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(buildMagnifyGesture())
            .simultaneousGesture(scale > 1 ? buildDragGesture() : nil)
            .onTapGesture(count: 2) {
                withAnimation(.spring) {
                    if scale > 1 {
                        reset()
                    } else {
                        scale = 2.5
                        lastScale = 2.5
                    }
                }
            }
            .accessibilityAddTraits(.isImage)
    }

    private func buildMagnifyGesture() -> some Gesture {
        MagnifyGesture()
            .onChanged { value in
                scale = min(max(lastScale * value.magnification, 1), 5)
            }
            .onEnded { _ in
                lastScale = scale
                if scale <= 1 {
                    withAnimation(.spring) { reset() }
                }
            }
    }

    private func buildDragGesture() -> some Gesture {
        DragGesture()
            .onChanged { value in
                offset = CGSize(
                    width: lastOffset.width + value.translation.width,
                    height: lastOffset.height + value.translation.height
                )
            }
            .onEnded { _ in
                lastOffset = offset
            }
    }

    private func reset() {
        scale = 1
        lastScale = 1
        offset = .zero
        lastOffset = .zero
    }
}
