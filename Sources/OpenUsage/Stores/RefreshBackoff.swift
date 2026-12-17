import Foundation

struct RefreshBackoff: Equatable {
    var failures: Int
    var retryAt: Date
    var kind: RefreshFailure.Kind
    var message: String

    var providerAsked: Bool {
        if case .rateLimited = kind { return true }
        return false
    }

    func holds(at now: Date, forced: Bool) -> Bool {
        now < retryAt && (providerAsked || !forced)
    }

    static func after(_ failure: RefreshFailure, previous: RefreshBackoff?, now: Date) -> RefreshBackoff {
        let failures = previous?.failures ?? 0
        switch failure.kind {
        case .unreachable, .offline:
            return RefreshBackoff(failures: failures, retryAt: now + RefreshSetting.failureBackoffBase, kind: failure.kind, message: failure.message)
        case .refused:
            return RefreshBackoff(failures: failures + 1, retryAt: now + delay(failures: failures + 1), kind: failure.kind, message: failure.message)
        case .rateLimited(let retryAfter):
            let wait = retryAfter ?? delay(failures: failures + 1)
            return RefreshBackoff(failures: failures + 1, retryAt: now + wait, kind: failure.kind, message: failure.message)
        }
    }

    static func delay(failures: Int) -> TimeInterval {
        let doublings = Double(min(max(failures - 1, 0), 16))
        return min(RefreshSetting.failureBackoffBase * pow(2, doublings), RefreshSetting.failureBackoffCap)
    }
}
