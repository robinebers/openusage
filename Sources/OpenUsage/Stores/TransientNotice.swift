import Foundation
import Observation

@MainActor
@Observable
final class TransientNotice {
    /// Set while it shows, and new with every `present()`, so a repeat shows as a new confirmation.
    private(set) var id: UUID?

    private let timeout: Duration
    @ObservationIgnored private var clearTask: Task<Void, Never>?

    init(timeout: Duration) {
        self.timeout = timeout
    }

    func present() {
        id = UUID()
        clearTask?.cancel()
        let timeout = self.timeout
        clearTask = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            guard let self, !Task.isCancelled else { return }
            id = nil
        }
    }

    func clear() {
        id = nil
        clearTask?.cancel()
        clearTask = nil
    }
}
