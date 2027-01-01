import Foundation

enum UploadJobState: String, Codable, Sendable {
    case uploading
    case retrying
    case completed
    case failed
}

/// One local recording mapped to one R2 object key. The presigned URL is kept only
/// for automatic retries and is never written to the event log or UI.
struct UploadJob: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let filePath: String
    let fileName: String
    let key: String
    let fileSize: Int64
    let sha256: String
    var state: UploadJobState
    var attempts: Int
    var retryCount: Int
    var nextRetryAt: Date?
    var lastError: String?
    var httpStatus: Int?
    var bytesSent: Int64
    var updatedAt: Date
    var completedAt: Date?
    var taskIdentifier: Int?
    var presignedURL: String?
}

struct UploadSnapshot: Sendable {
    let jobs: [UploadJob]

    var latest: UploadJob? {
        jobs.first
    }
}

enum UploadError: LocalizedError, Sendable, Equatable {
    case invalidPresignedURL
    case keyOutsideQuarantine
    case fileMissing
    case fileSizeMismatch(expected: Int64, actual: Int64)
    case keyMismatch(existing: String, requested: String)
    case keyInUseByAnotherFile(String)
    case uploadInProgress
    case alreadyCompleted(String)
    case uploaderUnavailable

    var errorDescription: String? {
        switch self {
        case .invalidPresignedURL:
            return "Paste a presigned R2 PUT URL (https://<account>.r2.cloudflarestorage.com/gripquest-quarantine/quarantine/...)."
        case .keyOutsideQuarantine:
            return "The presigned URL must target the gripquest-quarantine bucket and a key under quarantine/."
        case .fileMissing:
            return "The local recording file no longer exists."
        case .fileSizeMismatch(let expected, let actual):
            return "Local file size changed (expected \(expected) bytes, found \(actual))."
        case .keyMismatch(let existing, let requested):
            return "This recording already uses key \(existing). Generate the new presigned URL for the same key, not \(requested)."
        case .keyInUseByAnotherFile(let key):
            return "Key \(key) is already used by another recording. Generate a new key."
        case .uploadInProgress:
            return "An upload for this recording is already in progress."
        case .alreadyCompleted(let key):
            return "This recording was already uploaded to \(key)."
        case .uploaderUnavailable:
            return "Uploader is unavailable."
        }
    }
}
