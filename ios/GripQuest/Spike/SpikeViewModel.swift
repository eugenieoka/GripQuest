import AVFoundation
import Foundation
import Observation

@MainActor
@Observable
final class SpikeViewModel {
    var currentCode: String
    var uploadURLText = ""

    private(set) var recorderState: RecorderState = .idle
    private(set) var previewSession: AVCaptureSession?
    private(set) var previewMessage: String?
    private(set) var selectedRecording: RecordingResult?
    private(set) var recordingError: String?
    private(set) var uploadSnapshot = UploadSnapshot(jobs: [])
    private(set) var uploadErrorMessage: String?
    private(set) var isUploadActionInProgress = false
    private(set) var eventLogText = ""

    @ObservationIgnored private var recorder: VideoRecorder?
    @ObservationIgnored private var isStartingRecording = false
    @ObservationIgnored private var isAppActive = true
    @ObservationIgnored private var previewPausedByLifecycle = false
    @ObservationIgnored private var logRefreshTask: Task<Void, Never>?

    init() {
        currentCode = RecordingConfig.generateCode()
        BackgroundUploader.shared.setUpdateHandler { [weak self] snapshot in
            Task { @MainActor in
                self?.handleUploadSnapshot(snapshot)
            }
        }
    }

    // MARK: - Recorder state

    var canStopRecording: Bool {
        switch recorderState {
        case .starting, .recording:
            return true
        default:
            return false
        }
    }

    var canStartRecording: Bool {
        recorderState == .ready && !isStartingRecording && RecordingConfig.isValidCode(currentCode)
    }

    var canChangeCode: Bool {
        recorderState == .idle || recorderState == .ready
    }

    var recorderStatusText: String {
        switch recorderState {
        case .idle:
            return "Preview idle"
        case .preparing:
            return "Preparing camera..."
        case .ready:
            return "Ready"
        case .starting:
            return "Starting..."
        case .recording:
            return "Recording"
        case .finalizing:
            return "Finalizing..."
        }
    }

    // MARK: - Lifecycle

    func onAppear() {
        makeRecorderIfNeeded()
        if selectedRecording == nil {
            selectedRecording = Self.loadLatestRecording()
        }
        refreshEventLog()
    }

    func preparePreview() async {
        makeRecorderIfNeeded()
        guard let recorder else { return }
        guard recorderState == .idle || recorderState == .ready else { return }
        previewMessage = nil
        previewPausedByLifecycle = false
        do {
            try await recorder.prepare()
        } catch {
            previewMessage = error.localizedDescription
        }
    }

    func sceneBecameActive() {
        isAppActive = true
        Task { await preparePreview() }
    }

    func sceneBecameInactive() {
        isAppActive = false
        previewPausedByLifecycle = true
        recorder?.stopRecording(reason: .appInactive)
        recorder?.pauseSession()
    }

    // MARK: - Recording actions

    func generateNewCode() {
        guard canChangeCode else { return }
        currentCode = RecordingConfig.generateCode()
        recordingError = nil
    }

    func startRecording() async {
        guard !isStartingRecording, RecordingConfig.isValidCode(currentCode) else { return }
        makeRecorderIfNeeded()
        guard let recorder else { return }
        isStartingRecording = true
        recordingError = nil
        defer { isStartingRecording = false }

        do {
            if recorderState == .idle || recorderState == .ready {
                previewMessage = nil
                previewPausedByLifecycle = false
                try await recorder.prepare()
            }
            try await recorder.startRecording(code: currentCode)
        } catch {
            recordingError = error.localizedDescription
        }
    }

    func stopRecording() {
        recorder?.stopRecording(reason: .user)
    }

    // MARK: - Upload state

    var selectedRecordingJob: UploadJob? {
        guard let recording = selectedRecording else { return nil }
        let path = recording.videoURL.standardizedFileURL.path
        return uploadSnapshot.jobs.first { $0.filePath == path }
    }

    var latestJob: UploadJob? {
        uploadSnapshot.latest
    }

    var uploadTargetKey: String? {
        if let job = selectedRecordingJob {
            return job.key
        }
        guard let recording = selectedRecording else { return nil }
        return "quarantine/\(recording.videoURL.lastPathComponent)"
    }

    var shouldShowUploadForm: Bool {
        guard selectedRecording != nil else { return false }
        guard let job = selectedRecordingJob else { return true }
        return job.state == .failed
    }

    var uploadButtonTitle: String {
        selectedRecordingJob?.state == .failed ? "Retry Upload" : "Upload"
    }

    func startUpload() async {
        guard !isUploadActionInProgress, let recording = selectedRecording else { return }
        let urlString = uploadURLText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !urlString.isEmpty else { return }

        isUploadActionInProgress = true
        uploadErrorMessage = nil
        defer { isUploadActionInProgress = false }

        do {
            _ = try await BackgroundUploader.shared.startOrRetryUpload(
                fileURL: recording.videoURL,
                presignedURLString: urlString,
                expectedSha256: recording.metadata.sha256,
                expectedFileSize: recording.metadata.fileSizeBytes
            )
            uploadURLText = ""
            refreshEventLog()
        } catch {
            uploadErrorMessage = error.localizedDescription
        }
    }

    func refreshEventLog() {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("upload-events.log")
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8)
        else {
            eventLogText = ""
            return
        }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true)
        eventLogText = lines.suffix(12).joined(separator: "\n")
    }

    // MARK: - Recorder callbacks

    private func makeRecorderIfNeeded() {
        guard recorder == nil else { return }
        let recorder = VideoRecorder(
            stateHandler: { [weak self] state in
                Task { @MainActor in
                    self?.handleRecorderState(state)
                }
            },
            finishHandler: { [weak self] outcome in
                Task { @MainActor in
                    self?.handleRecordingOutcome(outcome)
                }
            }
        )
        self.recorder = recorder
        previewSession = recorder.session
    }

    private func handleRecorderState(_ state: RecorderState) {
        recorderState = state
        if state == .ready, isAppActive, previewPausedByLifecycle {
            Task { await preparePreview() }
        }
    }

    private func handleRecordingOutcome(_ outcome: RecordingOutcome) {
        switch outcome {
        case .finished(let result):
            selectedRecording = result
            recordingError = nil
            uploadErrorMessage = nil
            uploadURLText = ""
            if isAppActive, result.metadata.stopReason == RecordingStopReason.interrupted.rawValue {
                Task { await preparePreview() }
            }
        case .failed(let message):
            recordingError = message
        }
    }

    private func handleUploadSnapshot(_ snapshot: UploadSnapshot) {
        uploadSnapshot = snapshot
        logRefreshTask?.cancel()
        logRefreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            self?.refreshEventLog()
        }
    }

    // MARK: - Local files

    private static func loadLatestRecording() -> RecordingResult? {
        let fileManager = FileManager.default
        guard let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return nil
        }
        let directory = documents.appendingPathComponent(
            RecordingConfig.recordingsDirectoryName,
            isDirectory: true
        )
        guard let contents = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        let videos = contents
            .filter { $0.pathExtension.lowercased() == "mp4" }
            .sorted { lhs, rhs in
                let left = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate ?? .distantPast
                let right = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate ?? .distantPast
                return left > right
            }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        for videoURL in videos {
            let metadataURL = videoURL.deletingPathExtension().appendingPathExtension("json")
            guard let data = try? Data(contentsOf: metadataURL),
                  let metadata = try? decoder.decode(RecordingMetadata.self, from: data)
            else {
                continue
            }
            return RecordingResult(
                videoURL: videoURL,
                metadataURL: metadataURL,
                metadata: metadata
            )
        }
        return nil
    }
}
