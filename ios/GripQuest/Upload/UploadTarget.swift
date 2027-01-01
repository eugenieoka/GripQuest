import Foundation

struct UploadTarget: Equatable, Sendable {
    let url: URL
    let urlString: String
    let key: String
}

/// Validates presigned R2 PUT URLs and extracts the quarantine object key.
enum UploadTargetValidator {
    static let bucketName = "gripquest-quarantine"

    static func parsePresignedURL(_ presignedURLString: String) throws -> UploadTarget {
        let trimmed = presignedURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "https",
              let host = components.host?.lowercased(),
              host.hasSuffix(".r2.cloudflarestorage.com"),
              let queryItems = components.queryItems,
              queryItems.contains(where: { $0.name == "X-Amz-Signature" }),
              components.path.hasPrefix("/\(bucketName)/")
        else {
            throw UploadError.invalidPresignedURL
        }

        let key = String(components.path.dropFirst("/\(bucketName)/".count))
        guard isValidQuarantineKey(key) else {
            throw UploadError.keyOutsideQuarantine
        }
        guard let url = URL(string: trimmed) else {
            throw UploadError.invalidPresignedURL
        }
        return UploadTarget(url: url, urlString: trimmed, key: key)
    }

    /// Fallback identity for delegate callbacks after relaunch in case taskDescription
    /// is unavailable. The query string (signature) is intentionally ignored.
    static func objectKey(from url: URL?) -> String? {
        guard let url,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = components.host?.lowercased(),
              host.hasSuffix(".r2.cloudflarestorage.com"),
              components.path.hasPrefix("/\(bucketName)/")
        else {
            return nil
        }
        let key = String(components.path.dropFirst("/\(bucketName)/".count))
        return isValidQuarantineKey(key) ? key : nil
    }

    private static func isValidQuarantineKey(_ key: String) -> Bool {
        guard key.hasPrefix("quarantine/"),
              key.range(
                  of: #"^quarantine/[A-Za-z0-9][A-Za-z0-9._/-]*$"#,
                  options: .regularExpression
              ) != nil
        else {
            return false
        }
        let segments = key.split(separator: "/", omittingEmptySubsequences: false)
        return segments.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }
}
