import Foundation

/// Append-only file log in Documents/upload-events.log used to inspect background
/// relaunch behaviour. Every process launch gets its own short id.
final class UploadEventLog: @unchecked Sendable {
    static let shared = UploadEventLog()

    private let queue = DispatchQueue(label: "com.eugenieoka.gripquest.upload.log")
    private let fileURL: URL
    private let launchID = String(UUID().uuidString.prefix(8))
    private let processID = ProcessInfo.processInfo.processIdentifier

    private init() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = documents.appendingPathComponent("upload-events.log")
    }

    func log(_ message: String) {
        let fileURL = fileURL
        let launchID = launchID
        let processID = processID
        queue.async {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let line = "\(formatter.string(from: Date())) [pid \(processID), launch \(launchID)] \(message)\n"
            let fileManager = FileManager.default
            do {
                if !fileManager.fileExists(atPath: fileURL.path) {
                    fileManager.createFile(atPath: fileURL.path, contents: nil)
                    try? fileManager.setAttributes(
                        [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                        ofItemAtPath: fileURL.path
                    )
                }
                let handle = try FileHandle(forWritingTo: fileURL)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: Data(line.utf8))
            } catch {
                NSLog("UploadEventLog write failed: %@", error.localizedDescription)
            }
        }
    }
}
