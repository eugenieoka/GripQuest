import Foundation

private final class BackgroundCompletionBox: @unchecked Sendable {
    let handler: () -> Void

    init(_ handler: @escaping () -> Void) {
        self.handler = handler
    }
}

private struct UploadTaskToken: Hashable, Sendable {
    let jobID: UUID
    let attempt: Int

    init(jobID: UUID, attempt: Int) {
        self.jobID = jobID
        self.attempt = attempt
    }

    init?(description: String?) {
        guard let description else { return nil }
        let parts = description.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, let jobID = UUID(uuidString: parts[0]), let attempt = Int(parts[1]) else {
            return nil
        }
        self.jobID = jobID
        self.attempt = attempt
    }

    var description: String {
        "\(jobID.uuidString):\(attempt)"
    }
}

private struct UploadTransportFailure: Sendable {
    let urlErrorCode: Int?
    let message: String

    init(_ error: Error) {
        let nsError = error as NSError
        if let urlError = error as? URLError {
            urlErrorCode = urlError.code.rawValue
            message = "Network error \(urlError.code.rawValue): \(urlError.localizedDescription)"
        } else {
            urlErrorCode = nil
            message = "Upload error \(nsError.domain) \(nsError.code)"
        }
    }
}

private struct PresignedTarget: Sendable {
    let url: URL
    let urlString: String
    let key: String
}

private struct ActiveUploadTasks: Sendable {
    let tokens: Set<UploadTaskToken>
    let keys: Set<String>
}

/// Background URLSession uploader with persisted jobs, bounded automatic retries,
/// and a file event log. Single PUT per attempt; retries reuse the same object key.
final class BackgroundUploader: NSObject, @unchecked Sendable {
    static let shared = BackgroundUploader()
    static let sessionIdentifier = "com.eugenieoka.gripquest.upload"

    private static let bucketName = "gripquest-quarantine"
    private static let automaticRetryDelays: [TimeInterval] = [2, 5, 15, 45]
    private static let retryableURLErrorCodes: Set<Int> = [
        URLError.timedOut.rawValue,
        URLError.cannotFindHost.rawValue,
        URLError.cannotConnectToHost.rawValue,
        URLError.networkConnectionLost.rawValue,
        URLError.dnsLookupFailed.rawValue,
        URLError.notConnectedToInternet.rawValue,
        URLError.internationalRoamingOff.rawValue,
        URLError.callIsActive.rawValue,
        URLError.dataNotAllowed.rawValue,
        URLError.secureConnectionFailed.rawValue,
        URLError.resourceUnavailable.rawValue,
    ]

    private let stateQueue = DispatchQueue(label: "com.eugenieoka.gripquest.upload.state")
    private let delegateQueue: OperationQueue
    private let stateFileURL: URL
    private var session: URLSession!
    private var jobs: [UploadJob] = []
    private var updateHandler: (@Sendable (UploadSnapshot) -> Void)?
    private var backgroundCompletionBox: BackgroundCompletionBox?
    private var lastReportedPercent: [UUID: Int] = [:]
    private var didLoad = false
    private var hasStarted = false

    private override init() {
        let applicationSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        )[0]
        stateFileURL = applicationSupport
            .appendingPathComponent("GripQuest", isDirectory: true)
            .appendingPathComponent("upload-state.json")

        let queue = OperationQueue()
        queue.name = "com.eugenieoka.gripquest.upload.delegate"
        queue.maxConcurrentOperationCount = 1
        delegateQueue = queue

        super.init()

        let configuration = URLSessionConfiguration.background(
            withIdentifier: Self.sessionIdentifier
        )
        configuration.sessionSendsLaunchEvents = true
        configuration.isDiscretionary = false
        configuration.waitsForConnectivity = false
        // The spike uploads on Wi-Fi only so "Wi-Fi off" deterministically fails.
        configuration.allowsCellularAccess = false
        configuration.httpMaximumConnectionsPerHost = 1
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: delegateQueue)

        UploadEventLog.shared.log("uploader.init session=\(Self.sessionIdentifier)")
        let stateQueue = stateQueue
        stateQueue.async { [weak self] in
            self?.loadPersistedJobsLocked()
        }
    }

    // MARK: - Public API

    /// Called from the app delegate at launch and for background session events.
    func start() {
        UploadEventLog.shared.log("uploader.start")
        stateQueue.async { [weak self] in
            guard let self, !self.hasStarted else { return }
            self.hasStarted = true
            if !self.didLoad {
                self.loadPersistedJobsLocked()
            }
            self.resumePendingRetriesLocked()
            self.scheduleReconciliationLocked()
            self.emitSnapshotLocked()
        }
    }

    func setUpdateHandler(_ handler: (@Sendable (UploadSnapshot) -> Void)?) {
        stateQueue.async { [weak self] in
            guard let self else { return }
            self.updateHandler = handler
            self.emitSnapshotLocked()
        }
    }

    func handleEventsForBackgroundURLSession(
        identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        guard identifier == Self.sessionIdentifier else {
            completionHandler()
            return
        }
        UploadEventLog.shared.log("uploader.handleEventsForBackgroundURLSession identifier=\(identifier)")
        let box = BackgroundCompletionBox(completionHandler)
        stateQueue.async { [weak self] in
            self?.backgroundCompletionBox = box
        }
        start()
    }

    /// Starts a PUT for a new recording, or retries a failed job with a fresh presigned URL
    /// for the same object key. The final slash and object remain untouched on the server.
    func startOrRetryUpload(
        fileURL: URL,
        presignedURLString: String,
        expectedSha256: String,
        expectedFileSize: Int64
    ) async throws -> UploadJob {
        let target = try Self.parseQuarantineTarget(from: presignedURLString)
        let normalizedFileURL = fileURL.standardizedFileURL
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UploadJob, any Error>) in
            stateQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(throwing: UploadError.uploaderUnavailable)
                    return
                }
                do {
                    let job = try self.startOrRetryLocked(
                        fileURL: normalizedFileURL,
                        target: target,
                        expectedSha256: expectedSha256,
                        expectedFileSize: expectedFileSize
                    )
                    continuation.resume(returning: job)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    // MARK: - Validation

    private static func parseQuarantineTarget(from presignedURLString: String) throws -> PresignedTarget {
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
        guard key.hasPrefix("quarantine/") else {
            throw UploadError.keyOutsideQuarantine
        }
        guard key.range(of: #"^quarantine/[A-Za-z0-9][A-Za-z0-9._/-]*$"#, options: .regularExpression) != nil else {
            throw UploadError.keyOutsideQuarantine
        }
        let segments = key.split(separator: "/", omittingEmptySubsequences: false)
        guard segments.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw UploadError.keyOutsideQuarantine
        }
        guard let url = URL(string: trimmed) else {
            throw UploadError.invalidPresignedURL
        }
        return PresignedTarget(url: url, urlString: trimmed, key: key)
    }

    /// Fallback identity for delegate callbacks after relaunch in case taskDescription
    /// is unavailable. The query string (signature) is intentionally ignored.
    private static func objectKey(from url: URL?) -> String? {
        guard let url,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = components.host?.lowercased(),
              host.hasSuffix(".r2.cloudflarestorage.com"),
              components.path.hasPrefix("/\(bucketName)/")
        else {
            return nil
        }
        let key = String(components.path.dropFirst("/\(bucketName)/".count))
        return key.hasPrefix("quarantine/") ? key : nil
    }

    // MARK: - State queue

    private func startOrRetryLocked(
        fileURL: URL,
        target: PresignedTarget,
        expectedSha256: String,
        expectedFileSize: Int64
    ) throws -> UploadJob {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: fileURL.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            throw UploadError.fileMissing
        }
        let attributes = try fileManager.attributesOfItem(atPath: fileURL.path)
        guard let actualSize = (attributes[.size] as? NSNumber)?.int64Value else {
            throw UploadError.fileMissing
        }
        guard actualSize == expectedFileSize else {
            throw UploadError.fileSizeMismatch(expected: expectedFileSize, actual: actualSize)
        }

        let path = fileURL.path
        let now = Date()

        if let index = jobs.firstIndex(where: { $0.filePath == path }) {
            switch jobs[index].state {
            case .uploading, .retrying:
                throw UploadError.uploadInProgress
            case .completed:
                throw UploadError.alreadyCompleted(jobs[index].key)
            case .failed:
                break
            }
            guard jobs[index].key == target.key else {
                throw UploadError.keyMismatch(existing: jobs[index].key, requested: target.key)
            }
            jobs[index].presignedURL = target.urlString
            jobs[index].retryCount = 0
            jobs[index].nextRetryAt = nil
            jobs[index].lastError = nil
            jobs[index].httpStatus = nil
            jobs[index].bytesSent = 0
            jobs[index].updatedAt = now
            let jobID = jobs[index].id
            UploadEventLog.shared.log("upload.manual_retry job=\(jobID.uuidString) key=\(target.key)")
            startTaskLocked(index: index, url: target.url)
            return jobs[index]
        }

        guard !jobs.contains(where: { $0.key == target.key }) else {
            throw UploadError.keyInUseByAnotherFile(target.key)
        }

        let job = UploadJob(
            id: UUID(),
            filePath: path,
            fileName: fileURL.lastPathComponent,
            key: target.key,
            fileSize: actualSize,
            sha256: expectedSha256,
            state: .uploading,
            attempts: 0,
            retryCount: 0,
            nextRetryAt: nil,
            lastError: nil,
            httpStatus: nil,
            bytesSent: 0,
            updatedAt: now,
            completedAt: nil,
            taskIdentifier: nil,
            presignedURL: target.urlString
        )
        jobs.append(job)
        startTaskLocked(index: jobs.count - 1, url: target.url)
        return jobs[jobs.count - 1]
    }

    private func startTaskLocked(index: Int, url: URL) {
        jobs[index].attempts += 1
        jobs[index].state = .uploading
        jobs[index].nextRetryAt = nil
        jobs[index].lastError = nil
        jobs[index].httpStatus = nil
        jobs[index].bytesSent = 0
        jobs[index].updatedAt = Date()
        lastReportedPercent[jobs[index].id] = 0

        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let fileURL = URL(fileURLWithPath: jobs[index].filePath)
        let task = session.uploadTask(with: request, fromFile: fileURL)
        let token = UploadTaskToken(jobID: jobs[index].id, attempt: jobs[index].attempts)
        task.taskDescription = token.description
        jobs[index].taskIdentifier = task.taskIdentifier
        task.resume()

        persistLocked()
        emitSnapshotLocked()
        UploadEventLog.shared.log(
            "upload.start job=\(token.jobID.uuidString) key=\(jobs[index].key) "
                + "attempt=\(jobs[index].attempts) task=\(task.taskIdentifier) size=\(jobs[index].fileSize)"
        )
    }

    private func handleCompletionLocked(
        token: UploadTaskToken?,
        fallbackKey: String?,
        taskIdentifier: Int,
        httpStatus: Int?,
        failure: UploadTransportFailure?
    ) {
        let resolvedToken: UploadTaskToken
        let index: Int
        if let token {
            guard let foundIndex = jobs.firstIndex(where: { $0.id == token.jobID }) else {
                UploadEventLog.shared.log(
                    "upload.complete.unknown_job job=\(token.jobID.uuidString) task=\(taskIdentifier)"
                )
                return
            }
            resolvedToken = token
            index = foundIndex
        } else if let fallbackKey,
                  let foundIndex = jobs.lastIndex(where: { $0.key == fallbackKey && $0.state == .uploading }) {
            resolvedToken = UploadTaskToken(jobID: jobs[foundIndex].id, attempt: jobs[foundIndex].attempts)
            index = foundIndex
            UploadEventLog.shared.log(
                "upload.identity_mapped_by_key job=\(jobs[foundIndex].id.uuidString) key=\(fallbackKey) "
                    + "task=\(taskIdentifier)"
            )
        } else {
            UploadEventLog.shared.log("upload.complete_without_identity task=\(taskIdentifier)")
            return
        }
        let key = jobs[index].key
        guard resolvedToken.attempt == jobs[index].attempts else {
            UploadEventLog.shared.log(
                "upload.complete.stale job=\(resolvedToken.jobID.uuidString) key=\(key) "
                    + "task_attempt=\(resolvedToken.attempt) current_attempt=\(jobs[index].attempts)"
            )
            return
        }

        if jobs[index].state == .completed {
            return
        }
        if jobs[index].state == .failed {
            if failure == nil, let httpStatus, (200..<300).contains(httpStatus) {
                markCompletedLocked(index: index, httpStatus: httpStatus)
            } else {
                UploadEventLog.shared.log(
                    "upload.complete.ignored_after_failure job=\(resolvedToken.jobID.uuidString) key=\(key)"
                )
            }
            return
        }
        guard jobs[index].state == .uploading else { return }

        if let failure {
            UploadEventLog.shared.log(
                "upload.error job=\(resolvedToken.jobID.uuidString) key=\(key) attempt=\(jobs[index].attempts) "
                    + "task=\(taskIdentifier) code=\(failure.urlErrorCode.map(String.init) ?? "none") "
                    + "message=\(failure.message)"
            )
            if let code = failure.urlErrorCode, Self.retryableURLErrorCodes.contains(code) {
                scheduleAutomaticRetryLocked(index: index, reason: failure.message)
            } else if failure.urlErrorCode == URLError.cancelled.rawValue {
                failLocked(index: index, message: "Upload cancelled.", httpStatus: nil)
            } else {
                failLocked(index: index, message: failure.message, httpStatus: nil)
            }
            return
        }

        guard let httpStatus else {
            failLocked(index: index, message: "Upload finished without an HTTP response.", httpStatus: nil)
            return
        }
        if (200..<300).contains(httpStatus) {
            markCompletedLocked(index: index, httpStatus: httpStatus)
        } else if (500..<600).contains(httpStatus) {
            let reason = "HTTP \(httpStatus) from R2"
            UploadEventLog.shared.log(
                "upload.http_error job=\(resolvedToken.jobID.uuidString) key=\(key) attempt=\(jobs[index].attempts) "
                    + "task=\(taskIdentifier) status=\(httpStatus)"
            )
            scheduleAutomaticRetryLocked(index: index, reason: reason)
        } else {
            let detail = httpStatus == 403
                ? "HTTP 403: presigned URL expired or rejected"
                : "HTTP \(httpStatus) from R2"
            UploadEventLog.shared.log(
                "upload.http_error job=\(resolvedToken.jobID.uuidString) key=\(key) attempt=\(jobs[index].attempts) "
                    + "task=\(taskIdentifier) status=\(httpStatus)"
            )
            failLocked(
                index: index,
                message: "\(detail). Generate a new presigned URL for the same key and retry.",
                httpStatus: httpStatus
            )
        }
    }

    private func markCompletedLocked(index: Int, httpStatus: Int) {
        let jobID = jobs[index].id
        let key = jobs[index].key
        jobs[index].state = .completed
        jobs[index].httpStatus = httpStatus
        jobs[index].lastError = nil
        jobs[index].nextRetryAt = nil
        jobs[index].completedAt = Date()
        jobs[index].updatedAt = Date()
        jobs[index].bytesSent = jobs[index].fileSize
        jobs[index].presignedURL = nil
        lastReportedPercent[jobID] = 100
        persistLocked()
        emitSnapshotLocked()
        UploadEventLog.shared.log(
            "upload.completed job=\(jobID.uuidString) key=\(key) attempts=\(jobs[index].attempts) "
                + "retries=\(jobs[index].retryCount) http=\(httpStatus)"
        )
    }

    private func failLocked(index: Int, message: String, httpStatus: Int?) {
        let jobID = jobs[index].id
        let key = jobs[index].key
        if let httpStatus {
            jobs[index].httpStatus = httpStatus
        }
        jobs[index].state = .failed
        jobs[index].lastError = message
        jobs[index].nextRetryAt = nil
        jobs[index].updatedAt = Date()
        jobs[index].presignedURL = nil
        persistLocked()
        emitSnapshotLocked()
        UploadEventLog.shared.log(
            "upload.failed job=\(jobID.uuidString) key=\(key) attempts=\(jobs[index].attempts) "
                + "retries=\(jobs[index].retryCount) message=\(message)"
        )
    }

    private func scheduleAutomaticRetryLocked(index: Int, reason: String) {
        let nextRetryNumber = jobs[index].retryCount + 1
        guard nextRetryNumber <= Self.automaticRetryDelays.count else {
            failLocked(
                index: index,
                message: "\(reason). Automatic retries exhausted; generate a new presigned URL for the same key and retry.",
                httpStatus: jobs[index].httpStatus
            )
            return
        }
        let delay = Self.automaticRetryDelays[nextRetryNumber - 1]
        let jobID = jobs[index].id
        let key = jobs[index].key
        let expectedAttempt = jobs[index].attempts
        jobs[index].retryCount = nextRetryNumber
        jobs[index].state = .retrying
        jobs[index].nextRetryAt = Date().addingTimeInterval(delay)
        jobs[index].lastError = reason
        jobs[index].updatedAt = Date()
        jobs[index].bytesSent = 0
        lastReportedPercent[jobID] = 0
        persistLocked()
        emitSnapshotLocked()
        UploadEventLog.shared.log(
            "upload.retry_scheduled job=\(jobID.uuidString) key=\(key) retry=\(nextRetryNumber)/"
                + "\(Self.automaticRetryDelays.count) delay_s=\(delay) reason=\(reason)"
        )
        stateQueue.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.performScheduledRetryLocked(jobID: jobID, expectedAttempt: expectedAttempt)
        }
    }

    private func performScheduledRetryLocked(jobID: UUID, expectedAttempt: Int) {
        guard let index = jobs.firstIndex(where: { $0.id == jobID }),
              jobs[index].state == .retrying,
              jobs[index].attempts == expectedAttempt
        else {
            return
        }
        guard let urlString = jobs[index].presignedURL, let url = URL(string: urlString) else {
            failLocked(
                index: index,
                message: "Presigned URL is no longer available. Generate a new presigned URL for the same key and retry.",
                httpStatus: nil
            )
            return
        }
        guard FileManager.default.fileExists(atPath: jobs[index].filePath) else {
            failLocked(index: index, message: UploadError.fileMissing.localizedDescription, httpStatus: nil)
            return
        }
        UploadEventLog.shared.log(
            "upload.retry_fire job=\(jobID.uuidString) key=\(jobs[index].key) attempt=\(jobs[index].attempts + 1)"
        )
        startTaskLocked(index: index, url: url)
    }

    private func resumePendingRetriesLocked() {
        let now = Date()
        for index in jobs.indices where jobs[index].state == .retrying {
            let jobID = jobs[index].id
            let expectedAttempt = jobs[index].attempts
            let delay = max(0, jobs[index].nextRetryAt?.timeIntervalSince(now) ?? 0)
            guard jobs[index].presignedURL != nil,
                  FileManager.default.fileExists(atPath: jobs[index].filePath)
            else {
                failLocked(
                    index: index,
                    message: "Pending retry cannot continue: presigned URL or local file is missing. Generate a new presigned URL for the same key and retry.",
                    httpStatus: nil
                )
                continue
            }
            UploadEventLog.shared.log(
                "upload.retry_resumed job=\(jobID.uuidString) key=\(jobs[index].key) delay_s=\(String(format: "%.1f", delay))"
            )
            stateQueue.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.performScheduledRetryLocked(jobID: jobID, expectedAttempt: expectedAttempt)
            }
        }
    }

    private func scheduleReconciliationLocked() {
        stateQueue.asyncAfter(deadline: .now() + 3) { [weak self] in
            self?.reconcileWithSessionLocked()
        }
    }

    private func reconcileWithSessionLocked() {
        let uploadedJobs = jobs.filter { $0.state == .uploading }
        guard !uploadedJobs.isEmpty else { return }
        session.getAllTasks { [weak self] tasks in
            let active = ActiveUploadTasks(
                tokens: Set(tasks.compactMap { UploadTaskToken(description: $0.taskDescription) }),
                keys: Set(tasks.compactMap { Self.objectKey(from: $0.originalRequest?.url) })
            )
            guard let self else { return }
            self.stateQueue.async {
                self.applyReconciliationLocked(active: active)
            }
        }
    }

    private func applyReconciliationLocked(active: ActiveUploadTasks) {
        var changed = false
        let now = Date()
        for index in jobs.indices where jobs[index].state == .uploading {
            let token = UploadTaskToken(jobID: jobs[index].id, attempt: jobs[index].attempts)
            let hasActiveTask = active.tokens.contains(token) || active.keys.contains(jobs[index].key)
            guard !hasActiveTask else { continue }
            jobs[index].state = .failed
            jobs[index].lastError = "No active background upload task was found after relaunch. Generate a new presigned URL for the same key and retry."
            jobs[index].nextRetryAt = nil
            jobs[index].updatedAt = now
            jobs[index].presignedURL = nil
            changed = true
            UploadEventLog.shared.log(
                "upload.reconcile_failed job=\(jobs[index].id.uuidString) key=\(jobs[index].key) "
                    + "attempt=\(jobs[index].attempts)"
            )
        }
        if changed {
            persistLocked()
            emitSnapshotLocked()
        }
    }

    private func updateProgressLocked(
        token: UploadTaskToken?,
        fallbackKey: String?,
        bytesSent: Int64,
        totalBytesExpected: Int64
    ) {
        let index: Int
        if let token {
            guard let foundIndex = jobs.firstIndex(where: { $0.id == token.jobID }),
                  token.attempt == jobs[foundIndex].attempts
            else {
                return
            }
            index = foundIndex
        } else if let fallbackKey,
                  let foundIndex = jobs.lastIndex(where: { $0.key == fallbackKey && $0.state == .uploading }) {
            index = foundIndex
        } else {
            return
        }
        guard jobs[index].state == .uploading else { return }

        let expected = totalBytesExpected > 0 ? totalBytesExpected : jobs[index].fileSize
        let clampedSent = min(max(0, bytesSent), max(0, expected))
        jobs[index].bytesSent = clampedSent
        let percent = expected > 0 ? Int((Double(clampedSent) / Double(expected)) * 100) : 100
        let jobID = jobs[index].id
        if lastReportedPercent[jobID] != percent {
            lastReportedPercent[jobID] = percent
            emitSnapshotLocked()
        }
    }

    // MARK: - Persistence and updates

    private func loadPersistedJobsLocked() {
        guard !didLoad else { return }
        didLoad = true
        guard FileManager.default.fileExists(atPath: stateFileURL.path) else { return }
        do {
            let data = try Data(contentsOf: stateFileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let persisted = try decoder.decode(PersistedUploads.self, from: data)
            jobs = persisted.jobs
            UploadEventLog.shared.log("uploader.state_loaded jobs=\(jobs.count)")
        } catch {
            UploadEventLog.shared.log("uploader.state_load_failed error=\(error.localizedDescription)")
        }
    }

    private func persistLocked() {
        do {
            let directory = stateFileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(PersistedUploads(schemaVersion: 1, jobs: jobs))
            try data.write(to: stateFileURL, options: .atomic)
            try? FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: stateFileURL.path
            )
        } catch {
            UploadEventLog.shared.log("uploader.state_persist_failed error=\(error.localizedDescription)")
        }
    }

    private func emitSnapshotLocked() {
        let sorted = jobs.sorted { lhs, rhs in
            if lhs.updatedAt != rhs.updatedAt {
                return lhs.updatedAt > rhs.updatedAt
            }
            return lhs.id.uuidString < rhs.id.uuidString
        }
        let snapshot = UploadSnapshot(jobs: sorted)
        var handler: (@Sendable (UploadSnapshot) -> Void)?
        dispatchPrecondition(condition: .onQueue(stateQueue))
        handler = updateHandler
        handler?(snapshot)
    }
}

private struct PersistedUploads: Codable {
    let schemaVersion: Int
    let jobs: [UploadJob]
}

extension BackgroundUploader: URLSessionDelegate, URLSessionTaskDelegate {
    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        UploadEventLog.shared.log("uploader.urlSessionDidFinishEvents")
        stateQueue.async { [weak self] in
            guard let self else { return }
            let box = self.backgroundCompletionBox
            self.backgroundCompletionBox = nil
            guard let box else { return }
            DispatchQueue.main.async {
                UploadEventLog.shared.log("uploader.background_completion_called")
                box.handler()
            }
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didSendBodyData bytesSent: Int64,
        totalBytesSent: Int64,
        totalBytesExpectedToSend: Int64
    ) {
        let token = UploadTaskToken(description: task.taskDescription)
        let fallbackKey = Self.objectKey(from: task.originalRequest?.url)
        stateQueue.async { [weak self] in
            self?.updateProgressLocked(
                token: token,
                fallbackKey: fallbackKey,
                bytesSent: totalBytesSent,
                totalBytesExpected: totalBytesExpectedToSend
            )
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        let token = UploadTaskToken(description: task.taskDescription)
        let fallbackKey = Self.objectKey(from: task.originalRequest?.url)
        let httpStatus = (task.response as? HTTPURLResponse)?.statusCode
        let failure = error.map(UploadTransportFailure.init)
        let taskIdentifier = task.taskIdentifier
        stateQueue.async { [weak self] in
            self?.handleCompletionLocked(
                token: token,
                fallbackKey: fallbackKey,
                taskIdentifier: taskIdentifier,
                httpStatus: httpStatus,
                failure: failure
            )
        }
    }
}
