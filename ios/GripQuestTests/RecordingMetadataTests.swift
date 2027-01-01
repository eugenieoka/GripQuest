import CryptoKit
import Foundation
import XCTest
@testable import GripQuest

final class RecordingMetadataTests: XCTestCase {
    func testSHA256ReadsFullFileAcrossChunks() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let data = Data(repeating: 0xAB, count: 2 * 1024 * 1024 + 17)
        let fileURL = directory.appendingPathComponent("sample.mp4")
        try data.write(to: fileURL)

        let expected = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(try RecordingMetadataSupport.sha256Hex(of: fileURL), expected)
    }

    func testMetadataRoundTripsThroughSidecarJSON() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let videoData = Data("GripQuest spike test video".utf8)
        let videoURL = directory.appendingPathComponent("gq_ABCD_20261231-120000_abc123.mp4")
        try videoData.write(to: videoURL)
        let sha256 = try RecordingMetadataSupport.sha256Hex(of: videoURL)

        let metadata = RecordingMetadata(
            schemaVersion: 1,
            code: "ABCD",
            createdAt: Date(timeIntervalSince1970: 1_800_000_000),
            finishedAt: Date(timeIntervalSince1970: 1_800_000_060),
            durationSeconds: 60.1,
            width: 720,
            height: 1280,
            fps: 30,
            videoCodec: "h264",
            audioCodec: "aac",
            videoBitrate: 5_300_000,
            audioBitrate: 128_000,
            averageBitrate: 5_200_000,
            fileSizeBytes: Int64(videoData.count),
            sha256: sha256,
            cameraPosition: "back",
            deviceModel: "iPhone17,1",
            iosVersion: "18.6",
            thermalBefore: "nominal",
            thermalDuring: [
                ThermalSample(elapsedSeconds: 0, state: "nominal"),
                ThermalSample(elapsedSeconds: 30, state: "fair"),
            ],
            thermalAfter: "fair",
            frameCountReceived: 1803,
            frameCountAppended: 1799,
            frameCountDropped: 4,
            audioBufferCount: 920,
            audioBufferAppended: 918,
            autoStopped: false,
            stopReason: "user"
        )

        let sidecarURL = videoURL.deletingPathExtension().appendingPathExtension("json")
        try RecordingMetadataSupport.write(metadata, to: sidecarURL)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(RecordingMetadata.self, from: Data(contentsOf: sidecarURL))

        XCTAssertEqual(decoded.schemaVersion, metadata.schemaVersion)
        XCTAssertEqual(decoded.code, metadata.code)
        XCTAssertEqual(decoded.createdAt, metadata.createdAt)
        XCTAssertEqual(decoded.finishedAt, metadata.finishedAt)
        XCTAssertEqual(decoded.durationSeconds, metadata.durationSeconds, accuracy: 0.001)
        XCTAssertEqual(decoded.width, metadata.width)
        XCTAssertEqual(decoded.height, metadata.height)
        XCTAssertEqual(decoded.fps, metadata.fps)
        XCTAssertEqual(decoded.videoCodec, metadata.videoCodec)
        XCTAssertEqual(decoded.audioCodec, metadata.audioCodec)
        XCTAssertEqual(decoded.videoBitrate, metadata.videoBitrate)
        XCTAssertEqual(decoded.audioBitrate, metadata.audioBitrate)
        XCTAssertEqual(decoded.averageBitrate, metadata.averageBitrate)
        XCTAssertEqual(decoded.fileSizeBytes, metadata.fileSizeBytes)
        XCTAssertEqual(decoded.sha256, metadata.sha256)
        XCTAssertEqual(decoded.cameraPosition, metadata.cameraPosition)
        XCTAssertEqual(decoded.deviceModel, metadata.deviceModel)
        XCTAssertEqual(decoded.iosVersion, metadata.iosVersion)
        XCTAssertEqual(decoded.thermalBefore, metadata.thermalBefore)
        XCTAssertEqual(decoded.thermalDuring.count, metadata.thermalDuring.count)
        XCTAssertEqual(decoded.thermalDuring[1].elapsedSeconds, 30, accuracy: 0.001)
        XCTAssertEqual(decoded.thermalDuring[1].state, "fair")
        XCTAssertEqual(decoded.thermalAfter, metadata.thermalAfter)
        XCTAssertEqual(decoded.frameCountReceived, metadata.frameCountReceived)
        XCTAssertEqual(decoded.frameCountAppended, metadata.frameCountAppended)
        XCTAssertEqual(decoded.frameCountDropped, metadata.frameCountDropped)
        XCTAssertEqual(decoded.audioBufferCount, metadata.audioBufferCount)
        XCTAssertEqual(decoded.audioBufferAppended, metadata.audioBufferAppended)
        XCTAssertEqual(decoded.autoStopped, metadata.autoStopped)
        XCTAssertEqual(decoded.stopReason, metadata.stopReason)
    }

    private func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("GripQuestTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
