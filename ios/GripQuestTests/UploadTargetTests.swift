import Foundation
import XCTest
@testable import GripQuest

final class UploadTargetTests: XCTestCase {
    private let validURL = "https://abc123.r2.cloudflarestorage.com/gripquest-quarantine/quarantine/2026/gq_ABCD.mp4"
        + "?X-Amz-Algorithm=AWS4-HMAC-SHA256&X-Amz-Signature=0123456789abcdef"

    func testParsesValidPresignedURLAndTrimsWhitespace() throws {
        let target = try UploadTargetValidator.parsePresignedURL("  \(validURL)\n")
        XCTAssertEqual(target.key, "quarantine/2026/gq_ABCD.mp4")
        XCTAssertEqual(target.urlString, validURL)
        XCTAssertEqual(target.url.absoluteString, validURL)
    }

    func testBucketNameMatchesR2Scripts() {
        XCTAssertEqual(UploadTargetValidator.bucketName, "gripquest-quarantine")
    }

    func testRejectsMalformedOrUntrustedPresignedURLs() {
        assertInvalid("http://abc123.r2.cloudflarestorage.com/gripquest-quarantine/quarantine/a.mp4?X-Amz-Signature=x", .invalidPresignedURL)
        assertInvalid("https://example.com/gripquest-quarantine/quarantine/a.mp4?X-Amz-Signature=x", .invalidPresignedURL)
        assertInvalid("https://abc.r2.cloudflarestorage.com.example.com/gripquest-quarantine/quarantine/a.mp4?X-Amz-Signature=x", .invalidPresignedURL)
        assertInvalid("https://abc123.r2.cloudflarestorage.com/gripquest-quarantine/quarantine/a.mp4", .invalidPresignedURL)
        assertInvalid("https://abc123.r2.cloudflarestorage.com/other-bucket/quarantine/a.mp4?X-Amz-Signature=x", .invalidPresignedURL)
        assertInvalid("https://abc123.r2.cloudflarestorage.com/gripquest-quarantine", .invalidPresignedURL)
        assertInvalid("not a url", .invalidPresignedURL)
    }

    func testRejectsKeysOutsideQuarantinePrefix() {
        for key in [
            "originals/a.mp4",
            "quarantine/",
            "quarantine//a.mp4",
            "quarantine/-bad.mp4",
            "quarantine/./a.mp4",
            "quarantine/a/../b.mp4",
            "quarantine/a b.mp4",
            "quarantine/a?b.mp4",
        ] {
            let encodedKey = key.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? key
            let url = "https://abc123.r2.cloudflarestorage.com/gripquest-quarantine/\(encodedKey)?X-Amz-Signature=x"
            assertInvalid(url, .keyOutsideQuarantine)
        }
    }

    func testObjectKeyFallbackUsesPathAndIgnoresQuery() throws {
        let target = try UploadTargetValidator.parsePresignedURL(validURL)
        XCTAssertEqual(UploadTargetValidator.objectKey(from: target.url), "quarantine/2026/gq_ABCD.mp4")
        XCTAssertEqual(
            UploadTargetValidator.objectKey(
                from: URL(string: "https://abc123.r2.cloudflarestorage.com/gripquest-quarantine/quarantine/only-key.mp4")
            ),
            "quarantine/only-key.mp4"
        )
        XCTAssertNil(UploadTargetValidator.objectKey(from: nil))
        XCTAssertNil(UploadTargetValidator.objectKey(from: URL(string: "https://example.com/gripquest-quarantine/quarantine/a.mp4")))
        XCTAssertNil(UploadTargetValidator.objectKey(from: URL(string: "https://abc123.r2.cloudflarestorage.com/gripquest-quarantine/originals/a.mp4")))
        XCTAssertNil(UploadTargetValidator.objectKey(from: URL(string: "https://abc123.r2.cloudflarestorage.com/gripquest-quarantine/quarantine/a/../b.mp4")))
    }

    private func assertInvalid(
        _ url: String,
        _ expected: UploadError,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertThrowsError(try UploadTargetValidator.parsePresignedURL(url), file: file, line: line) { error in
            XCTAssertEqual(error as? UploadError, expected, file: file, line: line)
        }
    }
}
