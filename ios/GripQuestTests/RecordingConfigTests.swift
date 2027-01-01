import CoreGraphics
import CoreMedia
import XCTest
@testable import GripQuest

final class RecordingConfigTests: XCTestCase {
    func testFixedRecordingParameters() {
        XCTAssertEqual(RecordingConfig.videoWidth, 720)
        XCTAssertEqual(RecordingConfig.videoHeight, 1280)
        XCTAssertEqual(RecordingConfig.framesPerSecond, 30)
        XCTAssertEqual(CMTimeGetSeconds(RecordingConfig.frameDuration), 1.0 / 30.0, accuracy: 0.000_001)
        XCTAssertEqual(RecordingConfig.maxDurationSeconds, 300)
        XCTAssertEqual(CMTimeGetSeconds(RecordingConfig.maxDuration), 300, accuracy: 0.000_001)
        XCTAssertEqual(RecordingConfig.videoBitRate, 5_300_000)
        XCTAssertEqual(RecordingConfig.audioBitRate, 128_000)
        XCTAssertEqual(RecordingConfig.audioSampleRate, 44_100)
        XCTAssertEqual(RecordingConfig.audioChannels, 1)
        XCTAssertEqual(RecordingConfig.keyFrameInterval, 30)
        XCTAssertEqual(RecordingConfig.videoCodecName, "h264")
        XCTAssertEqual(RecordingConfig.audioCodecName, "aac")
        XCTAssertEqual(RecordingConfig.cameraPositionName, "back")
        XCTAssertEqual(RecordingConfig.recordingsDirectoryName, "Recordings")
    }

    func testOverlayCropGeometryStaysInSyncWithOCRScript() {
        let crop = RecordingConfig.Overlay.codeCropRect
        XCTAssertEqual(crop, CGRect(x: 16, y: 16, width: 352, height: 176))
        XCTAssertTrue(crop.contains(RecordingConfig.Overlay.codeRect))
        XCTAssertFalse(crop.intersects(RecordingConfig.Overlay.timerRect))
        XCTAssertEqual(RecordingConfig.Overlay.barHeight, 208)
    }

    func testGeneratedCodesAreFourCharactersFromTheAlphabet() {
        for _ in 0..<500 {
            let code = RecordingConfig.generateCode()
            XCTAssertEqual(code.count, 4)
            XCTAssertTrue(RecordingConfig.isValidCode(code))
            XCTAssertTrue(code.allSatisfy { RecordingConfig.codeAlphabet.contains($0) })
        }
    }

    func testCodeValidationAcceptsOnlyTheOverlayAlphabet() {
        XCTAssertTrue(RecordingConfig.isValidCode("ABCD"))
        XCTAssertTrue(RecordingConfig.isValidCode("WXYZ"))
        XCTAssertTrue(RecordingConfig.isValidCode("2345"))
        XCTAssertTrue(RecordingConfig.isValidCode("A2B3"))

        for invalid in ["", "ABC", "ABCDE", "abcD", "AB0D", "AB1D", "ABID", "ABOD", "AB D", "AB-D"] {
            XCTAssertFalse(RecordingConfig.isValidCode(invalid), "\(invalid) should be rejected")
        }
    }
}
