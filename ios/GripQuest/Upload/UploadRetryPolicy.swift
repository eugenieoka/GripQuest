import Foundation

/// Bounded automatic retries for transient network failures and R2 5xx responses.
enum UploadRetryPolicy {
    static let delays: [TimeInterval] = [2, 5, 15, 45]

    private static let retryableURLErrorCodes: Set<Int> = [
        URLError.timedOut.rawValue,
        URLError.cannotFindHost.rawValue,
        URLError.cannotConnectToHost.rawValue,
        URLError.networkConnectionLost.rawValue,
        URLError.dnsLookupFailed.rawValue,
        URLError.notConnectedToInternet.rawValue,
        URLError.internationalRoamingOff.rawValue,
        URLError.callIsActive.rawValue,
        URLError.dataNotAllowed.rawValue,
        URLError.secureConnectionFailed.rawValue,
        URLError.resourceUnavailable.rawValue,
    ]

    static var maxAutomaticRetries: Int {
        delays.count
    }

    /// Retry numbers are one-based: 1 -> 2 s, 2 -> 5 s, 3 -> 15 s, 4 -> 45 s.
    static func delay(forRetryNumber retryNumber: Int) -> TimeInterval? {
        guard retryNumber >= 1, retryNumber <= delays.count else { return nil }
        return delays[retryNumber - 1]
    }

    static func isRetryable(urlErrorCode: Int?) -> Bool {
        guard let urlErrorCode else { return false }
        return retryableURLErrorCodes.contains(urlErrorCode)
    }

    static func isRetryable(httpStatus: Int) -> Bool {
        (500..<600).contains(httpStatus)
    }
}
