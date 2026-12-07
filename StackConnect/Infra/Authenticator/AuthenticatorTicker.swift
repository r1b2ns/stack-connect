import Combine
import Foundation

/// One clock for every visible code: a single timer ticking on whole seconds,
/// observed only by the code cells, so a tick redraws the digits and rings and
/// nothing else (never one timer per row).
@MainActor
final class AuthenticatorTicker: ObservableObject {

    @Published private(set) var now: Date

    private var timer: AnyCancellable?
    private let clock: () -> Date

    init(clock: @escaping () -> Date = Date.init) {
        self.clock = clock
        self.now = clock()
    }

    /// Starts ticking (on appear). Idempotent.
    func start() {
        guard timer == nil else { return }
        now = clock()
        timer = Timer.publish(every: 1, tolerance: 0.1, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                guard let self else { return }
                self.now = self.clock()
            }
    }

    /// Stops ticking (on disappear).
    func stop() {
        timer = nil
    }
}
