import CoreGraphics
import CoreMedia
import Foundation

/// Fixed recording and overlay parameters for the recording spike.
enum RecordingConfig {
    static let videoWidth = 720
    static let videoHeight = 1280
    static let framesPerSecond: Int32 = 30
    static let frameDuration = CMTime(value: 1, timescale: framesPerSecond)
    static let maxDurationSeconds: TimeInterval = 300
    static let maxDuration = CMTime(seconds: maxDurationSeconds, preferredTimescale: 600)

    static let videoBitRate = 5_300_000
    static let audioBitRate = 128_000
    static let audioSampleRate: Double = 44_100
    static let audioChannels = 1
    static let keyFrameInterval = Int(framesPerSecond)

    static let videoCodecName = "h264"
    static let audioCodecName = "aac"
    static let cameraPositionName = "back"
    static let recordingsDirectoryName = "Recordings"

    static let codeLength = 4
    static let codeAlphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"

    /// Overlay geometry in top-left pixels of the 720x1280 portrait frame.
    /// `codeCropRect` must stay in sync with `infra/scripts/ocr_check.sh`.
    enum Overlay {
        static let barHeight: CGFloat = 208
        static let codeCropRect = CGRect(x: 16, y: 16, width: 352, height: 176)
        static let codeRect = CGRect(x: 32, y: 24, width: 336, height: 160)
        static let codeMaxWidth: CGFloat = 320
        static let codeFontSize: CGFloat = 112
        static let timerRect = CGRect(x: 392, y: 56, width: 296, height: 104)
        static let timerFontSize: CGFloat = 72
        static let barAlpha: CGFloat = 0.88
        static let barGray: CGFloat = 0.04
    }

    static func generateCode() -> String {
        let characters = Array(codeAlphabet)
        return String((0..<codeLength).map { _ in characters[Int.random(in: 0..<characters.count)] })
    }

    static func isValidCode(_ code: String) -> Bool {
        code.count == codeLength && code.allSatisfy { codeAlphabet.contains($0) }
    }
}
