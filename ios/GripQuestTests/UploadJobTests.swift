import Foundation
import XCTest
@testable import GripQuest

final class UploadJobTests: XCTestCase {
    func testUploadJobRoundTripsThroughPersistedStateJSON() throws {
        let id = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
        let updatedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let nextRetryAt = Date(timeIntervalSince1970: 1_800_000_015)
        let completedAt = Date(timeIntervalSince1970: 1_800_000_060)
        let job = UploadJob(
            id: id,
            filePath: "/var/mobile/Containers/Data/Application/Test/Documents/Recordings/gq_ABCD.mp4",
            fileName: "gq_ABCD.mp4",
            key: "quarantine/gq_ABCD.mp4",
            fileSize: 40_000_000,
            sha256: String(repeating: "a", count: 64),
            state: .retrying,
            attempts: 3,
            retryCount: 2,
            nextRetryAt: nextRetryAt,
            lastError: "Network error -1009: The Internet connection appears to be offline.",
            httpStatus: nil,
            bytesSent: 1_500_000,
            updatedAt: updatedAt,
            completedAt: completedAt,
            taskIdentifier: 42,
            presignedURL: "https://example.invalid/presigned"
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let encoded = try encoder.encode(PersistedUploadsFixture(schemaVersion: 1, jobs: [job]))

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(PersistedUploadsFixture.self, from: encoded)

        XCTAssertEqual(decoded.schemaVersion, 1)
        XCTAssertEqual(decoded.jobs, [job])
    }

    func testSnapshotLatestReturnsFirstJob() {
        let first = makeJob(key: "quarantine/first.mp4")
        let second = makeJob(key: "quarantine/second.mp4")
        let snapshot = UploadSnapshot(jobs: [first, second])
        XCTAssertEqual(snapshot.latest, first)
        XCTAssertNil(UploadSnapshot(jobs: []).latest)
    }

    private func makeJob(key: String) -> UploadJob {
        UploadJob(
            id: UUID(),
            filePath: "/tmp/\(key)",
            fileName: URL(fileURLWithPath: key).lastPathComponent,
            key: key,
            fileSize: 10,
            sha256: "abc",
            state: .failed,
            attempts: 1,
            retryCount: 0,
            nextRetryAt: nil,
            lastError: "failed",
            httpStatus: 403,
            bytesSent: 0,
            updatedAt: Date(timeIntervalSince1970: 1_800_000_000),
            completedAt: nil,
            taskIdentifier: nil,
            presignedURL: nil
        )
    }
}

private struct PersistedUploadsFixture: Codable {
    let schemaVersion: Int
    let jobs: [UploadJob]
}
