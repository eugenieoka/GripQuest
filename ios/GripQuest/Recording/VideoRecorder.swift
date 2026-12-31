import AVFoundation
import CoreMedia
import CoreVideo
import Foundation

enum RecordingError: LocalizedError, Sendable {
    case permissionDenied(String)
    case cameraUnavailable
    case microphoneUnavailable
    case invalidCode
    case notReady
    case sessionConfiguration(String)
    case sessionNotRunning
    case writerSetup(String)
    case finalization(String)

    var errorDescription: String? {
        switch self {
        case .permissionDenied(let kind):
            return "\(kind) access denied. Enable it in Settings."
        case .cameraUnavailable:
            return "Back camera is unavailable."
        case .microphoneUnavailable:
            return "Microphone is unavailable."
        case .invalidCode:
            return "Recording code is invalid."
        case .notReady:
            return "Recorder is not ready."
        case .sessionConfiguration(let message):
            return "Capture session configuration failed: \(message)"
        case .sessionNotRunning:
            return "Capture session is not running."
        case .writerSetup(let message):
            return "Could not start recording: \(message)"
        case .finalization(let message):
            return "Could not finalize recording: \(message)"
        }
    }
}

enum RecordingStopReason: String, Sendable {
    case user
    case maxDuration = "max_duration"
    case interrupted
    case appInactive = "app_inactive"
    case writerFailure = "writer_failure"

    var pausesSession: Bool {
        self == .interrupted || self == .appInactive
    }
}

enum RecorderState: Sendable, Equatable {
    case idle
    case preparing
    case ready
    case starting
    case recording(code: String, startedAt: Date)
    case finalizing
}

/// Captures 720p30 video and AAC audio, burns in the code/timer overlay, and writes
/// an mp4 plus JSON sidecar. All capture/writer state is confined to `queue`.
final class VideoRecorder: NSObject, @unchecked Sendable {
    let session = AVCaptureSession()

    private let queue = DispatchQueue(label: "com.eugenieoka.gripquest.recorder", qos: .userInitiated)
    private let overlayRenderer = OverlayRenderer()
    private let stateHandler: @Sendable (RecorderState) -> Void
    private let finishHandler: @Sendable (RecordingOutcome) -> Void

    private var state: RecorderState = .idle
    private var isConfigured = false
    private var videoOutput: AVCaptureVideoDataOutput?
    private var audioOutput: AVCaptureAudioDataOutput?

    private var assetWriter: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor?

    private var currentCode: String?
    private var videoURL: URL?
    private var metadataURL: URL?
    private var createdAt: Date?
    private var firstFramePTS: CMTime?
    private var lastVideoPTS: CMTime?
    private var sessionEndPTS: CMTime?

    private var thermalBefore = ""
    private var thermalSamples: [ThermalSample] = []
    private var lastThermalSecond = -1

    private var frameCountReceived = 0
    private var frameCountAppended = 0
    private var frameCountDropped = 0
    private var audioBufferCount = 0
    private var audioBufferAppended = 0

    init(
        stateHandler: @escaping @Sendable (RecorderState) -> Void,
        finishHandler: @escaping @Sendable (RecordingOutcome) -> Void
    ) {
        self.stateHandler = stateHandler
        self.finishHandler = finishHandler
        super.init()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(captureSessionWasInterrupted(_:)),
            name: AVCaptureSession.wasInterruptedNotification,
            object: session
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(captureSessionRuntimeError(_:)),
            name: AVCaptureSession.runtimeErrorNotification,
            object: session
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Public API

    /// Requests permissions, configures the capture session once, and starts it.
    /// Safe to call again after returning from the background.
    func prepare() async throws {
        let videoGranted = await Self.requestAccess(for: .video)
        guard videoGranted else { throw RecordingError.permissionDenied("Camera") }
        let audioGranted = await Self.requestAccess(for: .audio)
        guard audioGranted else { throw RecordingError.permissionDenied("Microphone") }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            queue.async { [self] in
                do {
                    try prepareLocked()
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func startRecording(code: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            queue.async { [self] in
                do {
                    try startRecordingLocked(code: code)
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func stopRecording(reason: RecordingStopReason = .user) {
        queue.async { [weak self] in
            self?.finishRecordingLocked(reason: reason)
        }
    }

    /// Stops capture when the app leaves the foreground without an active recording.
    func pauseSession() {
        queue.async { [weak self] in
            guard let self, self.state == .ready || self.state == .idle else { return }
            self.pauseCaptureSessionLocked()
        }
    }

    // MARK: - Session configuration

    private static func requestAccess(for mediaType: AVMediaType) async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: mediaType) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: mediaType)
        default:
            return false
        }
    }

    private func prepareLocked() throws {
        if state == .idle || state == .ready {
            emitState(.preparing)
            do {
                if !isConfigured {
                    try configureSessionLocked()
                }
                try startCaptureSessionLocked()
                emitState(.ready)
            } catch {
                pauseCaptureSessionLocked()
                emitState(.idle)
                throw error
            }
        }
    }

    private func configureSessionLocked() throws {
        guard !isConfigured else { return }
        guard let camera = AVCaptureDevice.default(
            .builtInWideAngleCamera,
            for: .video,
            position: .back
        ) else {
            throw RecordingError.cameraUnavailable
        }
        guard let microphone = AVCaptureDevice.default(for: .audio) else {
            throw RecordingError.microphoneUnavailable
        }

        let videoDeviceInput: AVCaptureDeviceInput
        let audioDeviceInput: AVCaptureDeviceInput
        do {
            videoDeviceInput = try AVCaptureDeviceInput(device: camera)
            audioDeviceInput = try AVCaptureDeviceInput(device: microphone)
        } catch {
            throw RecordingError.sessionConfiguration(error.localizedDescription)
        }

        let videoOutput = AVCaptureVideoDataOutput()
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        videoOutput.setSampleBufferDelegate(self, queue: queue)

        let audioOutput = AVCaptureAudioDataOutput()
        audioOutput.setSampleBufferDelegate(self, queue: queue)

        session.beginConfiguration()
        guard session.canSetSessionPreset(.hd1280x720) else {
            session.commitConfiguration()
            throw RecordingError.sessionConfiguration("720p preset is not supported")
        }
        session.sessionPreset = .hd1280x720

        guard session.canAddInput(videoDeviceInput),
              session.canAddInput(audioDeviceInput),
              session.canAddOutput(videoOutput),
              session.canAddOutput(audioOutput)
        else {
            session.commitConfiguration()
            throw RecordingError.sessionConfiguration("capture inputs or outputs cannot be added")
        }

        session.addInput(videoDeviceInput)
        session.addInput(audioDeviceInput)
        session.addOutput(videoOutput)
        session.addOutput(audioOutput)

        if let connection = videoOutput.connection(with: .video) {
            if connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = false
            }
        }
        session.commitConfiguration()

        self.videoOutput = videoOutput
        self.audioOutput = audioOutput
        isConfigured = true
    }

    private func startCaptureSessionLocked() throws {
        guard isConfigured else {
            throw RecordingError.sessionConfiguration("capture session is not configured")
        }
        do {
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.playAndRecord, mode: .videoRecording, options: [])
            try audioSession.setActive(true)
        } catch {
            throw RecordingError.sessionConfiguration(error.localizedDescription)
        }
        if !session.isRunning {
            session.startRunning()
        }
        guard session.isRunning else {
            throw RecordingError.sessionNotRunning
        }
    }

    private func pauseCaptureSessionLocked() {
        if session.isRunning {
            session.stopRunning()
        }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: - Recording lifecycle

    private func startRecordingLocked(code: String) throws {
        guard RecordingConfig.isValidCode(code) else { throw RecordingError.invalidCode }
        guard state == .ready else { throw RecordingError.notReady }
        guard isConfigured, session.isRunning else { throw RecordingError.sessionNotRunning }

        let urls: (video: URL, metadata: URL)
        do {
            urls = try makeRecordingURLs(code: code)
        } catch {
            throw RecordingError.writerSetup(error.localizedDescription)
        }

        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: urls.video, fileType: .mp4)
        } catch {
            throw RecordingError.writerSetup(error.localizedDescription)
        }

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: RecordingConfig.videoWidth,
            AVVideoHeightKey: RecordingConfig.videoHeight,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: RecordingConfig.videoBitRate,
                AVVideoExpectedSourceFrameRateKey: Int(RecordingConfig.framesPerSecond),
                AVVideoMaxKeyFrameIntervalKey: RecordingConfig.keyFrameInterval,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
        ]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = true
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: RecordingConfig.videoWidth,
                kCVPixelBufferHeightKey as String: RecordingConfig.videoHeight,
            ]
        )

        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: RecordingConfig.audioSampleRate,
            AVNumberOfChannelsKey: RecordingConfig.audioChannels,
            AVEncoderBitRateKey: RecordingConfig.audioBitRate,
        ]
        let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
        audioInput.expectsMediaDataInRealTime = true

        guard writer.canAdd(videoInput), writer.canAdd(audioInput) else {
            try? FileManager.default.removeItem(at: urls.video)
            throw RecordingError.writerSetup("video or audio input cannot be added to the writer")
        }
        writer.add(videoInput)
        writer.add(audioInput)

        guard writer.startWriting() else {
            try? FileManager.default.removeItem(at: urls.video)
            throw RecordingError.writerSetup(writer.error?.localizedDescription ?? "startWriting failed")
        }

        assetWriter = writer
        self.videoInput = videoInput
        self.audioInput = audioInput
        pixelBufferAdaptor = adaptor
        currentCode = code
        videoURL = urls.video
        metadataURL = urls.metadata
        createdAt = Date()
        firstFramePTS = nil
        lastVideoPTS = nil
        sessionEndPTS = nil
        thermalBefore = RecordingMetadataSupport.thermalStateLabel()
        thermalSamples = []
        lastThermalSecond = -1
        frameCountReceived = 0
        frameCountAppended = 0
        frameCountDropped = 0
        audioBufferCount = 0
        audioBufferAppended = 0

        emitState(.starting)
    }

    /// Ends the active recording. Safe to call from capture callbacks and delegate observers.
    private func finishRecordingLocked(reason: RecordingStopReason) {
        guard state == .starting || isRecordingState else { return }

        guard firstFramePTS != nil, lastVideoPTS != nil, frameCountAppended > 0 else {
            if let writer = assetWriter, writer.status == .writing {
                writer.cancelWriting()
            }
            let videoURL = self.videoURL
            resetWriterLocked()
            if let videoURL {
                try? FileManager.default.removeItem(at: videoURL)
            }
            emitState(.ready)
            if reason.pausesSession {
                pauseCaptureSessionLocked()
            }
            finishHandler(.failed(RecordingError.finalization("recording stopped before any video frame was written").localizedDescription))
            return
        }

        emitState(.finalizing)
        guard let writer = assetWriter, let videoInput, let audioInput else {
            return
        }

        if reason == .maxDuration, let start = firstFramePTS {
            let end = CMTimeAdd(start, RecordingConfig.maxDuration)
            sessionEndPTS = end
            writer.endSession(atSourceTime: end)
        }
        videoInput.markAsFinished()
        audioInput.markAsFinished()

        if writer.status == .writing {
            writer.finishWriting { [weak self] in
                guard let self else { return }
                self.queue.async {
                    self.completeFinishLocked(reason: reason)
                }
            }
        } else {
            completeFinishLocked(reason: reason)
        }
    }

    private func abortRecordingLocked(message: String) {
        guard state == .starting || isRecordingState else { return }
        if let writer = assetWriter, writer.status == .writing {
            writer.cancelWriting()
        }
        let videoURL = self.videoURL
        resetWriterLocked()
        if let videoURL {
            try? FileManager.default.removeItem(at: videoURL)
        }
        emitState(.ready)
        finishHandler(.failed(message))
    }

    private func completeFinishLocked(reason: RecordingStopReason) {
        let writer = assetWriter
        let writerError = writer?.error
        let writerCompleted = writer?.status == .completed
        let outputURL = videoURL
        let sidecarURL = metadataURL
        let code = currentCode
        let startPTS = firstFramePTS
        let endPTS = sessionEndPTS
            ?? lastVideoPTS.map { CMTimeAdd($0, RecordingConfig.frameDuration) }
        let created = createdAt
        let completedThermalBefore = thermalBefore
        let completedThermalSamples = thermalSamples
        let counts = (
            received: frameCountReceived,
            appended: frameCountAppended,
            dropped: frameCountDropped,
            audioCount: audioBufferCount,
            audioAppended: audioBufferAppended
        )

        resetWriterLocked()

        guard writerCompleted,
              let outputURL,
              let sidecarURL,
              let code,
              let startPTS,
              let endPTS,
              let created
        else {
            if let outputURL {
                try? FileManager.default.removeItem(at: outputURL)
            }
            emitState(.ready)
            if reason.pausesSession {
                pauseCaptureSessionLocked()
            }
            let detail = writerError?.localizedDescription ?? "AVAssetWriter did not complete"
            finishHandler(.failed(RecordingError.finalization(detail).localizedDescription))
            return
        }

        do {
            RecordingMetadataSupport.protectForBackgroundAccess(outputURL)
            let attributes = try FileManager.default.attributesOfItem(atPath: outputURL.path)
            guard let fileSize = (attributes[.size] as? NSNumber)?.int64Value else {
                throw RecordingError.finalization("file size is unavailable")
            }
            let duration = max(0, CMTimeGetSeconds(CMTimeSubtract(endPTS, startPTS)))
            let finishedAt = Date()
            let averageBitrate = duration > 0
                ? Int((Double(fileSize) * 8 / duration).rounded())
                : 0
            let metadata = RecordingMetadata(
                schemaVersion: 1,
                code: code,
                createdAt: created,
                finishedAt: finishedAt,
                durationSeconds: duration,
                width: RecordingConfig.videoWidth,
                height: RecordingConfig.videoHeight,
                fps: Int(RecordingConfig.framesPerSecond),
                videoCodec: RecordingConfig.videoCodecName,
                audioCodec: RecordingConfig.audioCodecName,
                videoBitrate: RecordingConfig.videoBitRate,
                audioBitrate: RecordingConfig.audioBitRate,
                averageBitrate: averageBitrate,
                fileSizeBytes: fileSize,
                sha256: try RecordingMetadataSupport.sha256Hex(of: outputURL),
                cameraPosition: RecordingConfig.cameraPositionName,
                deviceModel: RecordingMetadataSupport.deviceModel(),
                iosVersion: RecordingMetadataSupport.iosVersion(),
                thermalBefore: completedThermalBefore,
                thermalDuring: completedThermalSamples,
                thermalAfter: RecordingMetadataSupport.thermalStateLabel(),
                frameCountReceived: counts.received,
                frameCountAppended: counts.appended,
                frameCountDropped: counts.dropped,
                audioBufferCount: counts.audioCount,
                audioBufferAppended: counts.audioAppended,
                autoStopped: reason == .maxDuration,
                stopReason: reason.rawValue
            )
            try RecordingMetadataSupport.write(metadata, to: sidecarURL)

            emitState(.ready)
            if reason.pausesSession {
                pauseCaptureSessionLocked()
            }
            finishHandler(.finished(
                RecordingResult(videoURL: outputURL, metadataURL: sidecarURL, metadata: metadata)
            ))
        } catch {
            emitState(.ready)
            if reason.pausesSession {
                pauseCaptureSessionLocked()
            }
            finishHandler(.failed(
                "Finalization failed: \(error.localizedDescription) (video kept at \(outputURL.lastPathComponent))"
            ))
        }
    }

    private func resetWriterLocked() {
        assetWriter = nil
        videoInput = nil
        audioInput = nil
        pixelBufferAdaptor = nil
        currentCode = nil
        videoURL = nil
        metadataURL = nil
        createdAt = nil
        firstFramePTS = nil
        lastVideoPTS = nil
        sessionEndPTS = nil
        thermalBefore = ""
        thermalSamples = []
        lastThermalSecond = -1
        frameCountReceived = 0
        frameCountAppended = 0
        frameCountDropped = 0
        audioBufferCount = 0
        audioBufferAppended = 0
    }

    private func makeRecordingURLs(code: String) throws -> (video: URL, metadata: URL) {
        let fileManager = FileManager.default
        guard let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first else {
            throw RecordingError.finalization("Documents directory is unavailable")
        }
        let directory = documents.appendingPathComponent(
            RecordingConfig.recordingsDirectoryName,
            isDirectory: true
        )
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let uniqueSuffix = UUID().uuidString.prefix(6)
        let baseName = "gq_\(code)_\(formatter.string(from: Date()))_\(uniqueSuffix)"
        let video = directory.appendingPathComponent(baseName).appendingPathExtension("mp4")
        let metadata = directory.appendingPathComponent(baseName).appendingPathExtension("json")
        return (video, metadata)
    }

    private func recordThermalSampleLocked(elapsedSeconds: TimeInterval) {
        thermalSamples.append(
            ThermalSample(
                elapsedSeconds: elapsedSeconds,
                state: RecordingMetadataSupport.thermalStateLabel()
            )
        )
    }

    private func emitState(_ newState: RecorderState) {
        state = newState
        let handler = stateHandler
        DispatchQueue.main.async {
            handler(newState)
        }
    }

    private var isRecordingState: Bool {
        if case .recording = state { return true }
        return false
    }

    // MARK: - Interruptions

    @objc private func captureSessionWasInterrupted(_ notification: Notification) {
        queue.async { [weak self] in
            self?.finishRecordingLocked(reason: .interrupted)
        }
    }

    @objc private func captureSessionRuntimeError(_ notification: Notification) {
        queue.async { [weak self] in
            self?.finishRecordingLocked(reason: .interrupted)
        }
    }
}

extension VideoRecorder: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        if output === videoOutput {
            handleVideoSampleLocked(sampleBuffer)
        } else if output === audioOutput {
            handleAudioSampleLocked(sampleBuffer)
        }
    }

    private func handleVideoSampleLocked(_ sampleBuffer: CMSampleBuffer) {
        guard state == .starting || isRecordingState,
              let writer = assetWriter,
              let videoInput,
              let adaptor = pixelBufferAdaptor
        else {
            return
        }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard pts.isValid, pts.isNumeric else { return }

        guard CVPixelBufferGetWidth(pixelBuffer) == RecordingConfig.videoWidth,
              CVPixelBufferGetHeight(pixelBuffer) == RecordingConfig.videoHeight,
              CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA
        else {
            let detail = "unexpected camera buffer \(CVPixelBufferGetWidth(pixelBuffer))x"
                + "\(CVPixelBufferGetHeight(pixelBuffer)) format \(CVPixelBufferGetPixelFormatType(pixelBuffer))"
            abortRecordingLocked(message: RecordingError.finalization(detail).localizedDescription)
            return
        }
        guard RecordingConfig.isValidCode(currentCode ?? "") else { return }

        let startPTS: CMTime
        if let existingStart = firstFramePTS {
            startPTS = existingStart
        } else {
            startPTS = pts
            firstFramePTS = pts
            writer.startSession(atSourceTime: pts)
            let now = Date()
            recordThermalSampleLocked(elapsedSeconds: 0)
            lastThermalSecond = 0
            emitState(.recording(code: currentCode ?? "", startedAt: now))
        }

        let maxEnd = CMTimeAdd(startPTS, RecordingConfig.maxDuration)
        if CMTimeCompare(pts, maxEnd) >= 0 {
            sessionEndPTS = maxEnd
            finishRecordingLocked(reason: .maxDuration)
            return
        }

        frameCountReceived += 1
        guard videoInput.isReadyForMoreMediaData else {
            frameCountDropped += 1
            return
        }

        let elapsed = CMTimeGetSeconds(CMTimeSubtract(pts, startPTS))
        guard elapsed.isFinite, elapsed >= 0 else {
            frameCountDropped += 1
            return
        }
        guard overlayRenderer.render(
            code: currentCode ?? "",
            elapsedSeconds: elapsed,
            into: pixelBuffer
        ) else {
            abortRecordingLocked(message: "Could not draw the overlay into the video frame.")
            return
        }
        guard adaptor.append(pixelBuffer, withPresentationTime: pts) else {
            let detail = writer.error?.localizedDescription ?? "pixel buffer append failed"
            abortRecordingLocked(message: RecordingError.finalization(detail).localizedDescription)
            return
        }

        frameCountAppended += 1
        lastVideoPTS = pts
        let elapsedSecond = Int(elapsed)
        if elapsedSecond > lastThermalSecond {
            recordThermalSampleLocked(elapsedSeconds: elapsed)
            lastThermalSecond = elapsedSecond
        }
        if writer.status == .failed {
            let detail = writer.error?.localizedDescription ?? "writer failed"
            abortRecordingLocked(message: RecordingError.finalization(detail).localizedDescription)
        }
    }

    private func handleAudioSampleLocked(_ sampleBuffer: CMSampleBuffer) {
        guard isRecordingState,
              let writer = assetWriter,
              let audioInput,
              let startPTS = firstFramePTS
        else {
            return
        }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard pts.isValid, pts.isNumeric else { return }
        guard CMTimeCompare(pts, startPTS) >= 0,
              CMTimeCompare(pts, CMTimeAdd(startPTS, RecordingConfig.maxDuration)) < 0
        else {
            return
        }

        audioBufferCount += 1
        guard audioInput.isReadyForMoreMediaData else { return }
        guard audioInput.append(sampleBuffer) else {
            if writer.status == .failed {
                let detail = writer.error?.localizedDescription ?? "audio append failed"
                abortRecordingLocked(message: RecordingError.finalization(detail).localizedDescription)
            }
            return
        }
        audioBufferAppended += 1
    }
}
