import Observation

@MainActor
@Observable
final class TransientNotice {
    private(set) var value = false
    private(set) var trigger = 0

    private let timeout: Duration
    @ObservationIgnored private var clearTask: Task<Void, Never>?

    init(timeout: Duration) {
        self.timeout = timeout
    }

    func present() {
        value = true
        trigger += 1
        clearTask?.cancel()
        let timeout = self.timeout
        clearTask = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            guard let self, !Task.isCancelled else { return }
            value = false
        }
    }

    func clear() {
        value = false
        clearTask?.cancel()
        clearTask = nil
    }
}
