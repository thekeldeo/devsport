import os

/// Only complete revisions may be coalesced. The main actor consumes the
/// newest revision and releases the slot before calling the UI.
final class LogDelivery: Sendable {
    private let slot = OSAllocatedUnfairLock(initialState: ProcessLogSessionSnapshot?.none)
    private let receive: @MainActor @Sendable (ProcessLogSessionSnapshot) -> Void

    init(receive: @escaping @MainActor @Sendable (ProcessLogSessionSnapshot) -> Void) {
        self.receive = receive
    }

    @discardableResult
    func submit(_ snapshot: ProcessLogSessionSnapshot) -> Bool {
        let schedule = slot.withLock { pending in
            let empty = pending == nil
            pending = snapshot
            return empty
        }
        guard schedule else { return false }
        Task { @MainActor in
            let latest = slot.withLock { pending in
                defer { pending = nil }
                return pending
            }
            if let latest { receive(latest) }
        }
        return true
    }
}
