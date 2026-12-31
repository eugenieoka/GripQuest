import CryptoKit
import Darwin
import Foundation

struct ThermalSample: Codable, Sendable {
    let elapsedSeconds: Double
    let state: String
}

/// Sidecar JSON written next to every recording.
struct RecordingMetadata: Codable, Sendable {
    let schemaVersion: Int
    let code: String
    let createdAt: Date
    let finishedAt: Date
    let durationSeconds: Double
    let width: Int
    let height: Int
    let fps: Int
    let videoCodec: String
    let audioCodec: String
    let videoBitrate: Int
    let audioBitrate: Int
    let averageBitrate: Int
    let fileSizeBytes: Int64
    let sha256: String
    let cameraPosition: String
    let deviceModel: String
    let iosVersion: String
    let thermalBefore: String
    let thermalDuring: [ThermalSample]
    let thermalAfter: String
    let frameCountReceived: Int
    let frameCountAppended: Int
    let frameCountDropped: Int
    let audioBufferCount: Int
    let audioBufferAppended: Int
    let autoStopped: Bool
    let stopReason: String
}

struct RecordingResult: Sendable {
    let videoURL: URL
    let metadataURL: URL
    let metadata: RecordingMetadata
}

enum RecordingOutcome: Sendable {
    case finished(RecordingResult)
    case failed(String)
}

enum RecordingMetadataSupport {
    static func thermalStateLabel() -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal:
            return "nominal"
        case .fair:
            return "fair"
        case .serious:
            return "serious"
        case .critical:
            return "critical"
        @unknown default:
            return "unknown"
        }
    }

    static func deviceModel() -> String {
        var systemInfo = utsname()
        let result = uname(&systemInfo)
        guard result == 0 else { return "unknown" }
        return withUnsafeBytes(of: &systemInfo.machine) { bytes in
            let end = bytes.firstIndex(of: 0) ?? bytes.endIndex
            return String(decoding: bytes[..<end], as: UTF8.self)
        }
    }

    static func iosVersion() -> String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }

    static func write(_ metadata: RecordingMetadata, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(metadata)
        try data.write(to: url, options: .atomic)
        protectForBackgroundAccess(url)
    }

    static func protectForBackgroundAccess(_ url: URL) {
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path
        )
    }

    static func sha256Hex(of url: URL) throws -> String {
        var hasher = SHA256()
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
