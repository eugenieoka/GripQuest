import Foundation
import XCTest
@testable import GripQuest

final class UploadRetryPolicyTests: XCTestCase {
    func testAutomaticRetryDelaysAreBoundedAndOneBased() {
        XCTAssertEqual(UploadRetryPolicy.delays, [2, 5, 15, 45])
        XCTAssertEqual(UploadRetryPolicy.maxAutomaticRetries, 4)
        XCTAssertNil(UploadRetryPolicy.delay(forRetryNumber: 0))
        XCTAssertEqual(UploadRetryPolicy.delay(forRetryNumber: 1), 2)
        XCTAssertEqual(UploadRetryPolicy.delay(forRetryNumber: 2), 5)
        XCTAssertEqual(UploadRetryPolicy.delay(forRetryNumber: 3), 15)
        XCTAssertEqual(UploadRetryPolicy.delay(forRetryNumber: 4), 45)
        XCTAssertNil(UploadRetryPolicy.delay(forRetryNumber: 5))
    }

    func testRetryableNetworkErrors() {
        let retryable: [URLError.Code] = [
            .timedOut,
            .cannotFindHost,
            .cannotConnectToHost,
            .networkConnectionLost,
            .dnsLookupFailed,
            .notConnectedToInternet,
            .internationalRoamingOff,
            .callIsActive,
            .dataNotAllowed,
            .secureConnectionFailed,
            .resourceUnavailable,
        ]
        for code in retryable {
            XCTAssertTrue(UploadRetryPolicy.isRetryable(urlErrorCode: code.rawValue), "\(code)")
        }

        let fatal: [URLError.Code] = [.cancelled, .badURL, .unsupportedURL, .userAuthenticationRequired, .fileDoesNotExist]
        for code in fatal {
            XCTAssertFalse(UploadRetryPolicy.isRetryable(urlErrorCode: code.rawValue), "\(code)")
        }
        XCTAssertFalse(UploadRetryPolicy.isRetryable(urlErrorCode: nil))
    }

    func testOnlyServerErrorsAreHTTPRetryable() {
        for status in [500, 502, 503, 504, 599] {
            XCTAssertTrue(UploadRetryPolicy.isRetryable(httpStatus: status), "\(status)")
        }
        for status in [200, 204, 301, 400, 401, 403, 404, 409, 429] {
            XCTAssertFalse(UploadRetryPolicy.isRetryable(httpStatus: status), "\(status)")
        }
    }
}
