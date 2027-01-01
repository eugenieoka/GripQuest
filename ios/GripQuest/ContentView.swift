import SwiftUI
import UIKit

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var viewModel = SpikeViewModel()

    var body: some View {
        @Bindable var viewModel = viewModel
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    CaptureControlsCard(viewModel: viewModel)

                    if let message = viewModel.recordingError {
                        ErrorBanner(message: message)
                    }

                    if let recording = viewModel.selectedRecording {
                        RecordedFileCard(recording: recording)
                    }

                    UploadCard(viewModel: viewModel)
                    EventLogCard(viewModel: viewModel)
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Recording Spike")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                viewModel.onAppear()
                if scenePhase == .active {
                    await viewModel.preparePreview()
                }
            }
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .active:
                    viewModel.sceneBecameActive()
                case .inactive, .background:
                    viewModel.sceneBecameInactive()
                @unknown default:
                    break
                }
            }
        }
    }
}

private struct CaptureControlsCard: View {
    let viewModel: SpikeViewModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        SectionCard(title: "Capture") {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 16) {
                    preview
                    controls
                }
            } else {
                HStack(alignment: .top, spacing: 14) {
                    preview
                    controls
                }
            }

            if let message = viewModel.previewMessage {
                VStack(alignment: .leading, spacing: 6) {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.red)
                    Button("Retry Preview") {
                        Task { await viewModel.preparePreview() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Code")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(viewModel.currentCode)
                .font(.system(size: 36, weight: .bold, design: .monospaced))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Button("New Code") {
                viewModel.generateNewCode()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!viewModel.canChangeCode)

            Divider()

            Text("Timer")
                .font(.caption)
                .foregroundStyle(.secondary)
            RecordingTimerText(state: viewModel.recorderState)
                .font(.system(size: 24, weight: .semibold, design: .monospaced))
                .monospacedDigit()
            Text("Max 05:00")
                .font(.caption2)
                .foregroundStyle(.secondary)

            if viewModel.canStopRecording {
                Button(role: .destructive) {
                    viewModel.stopRecording()
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                }
                .buttonStyle(.borderedProminent)
            } else {
                Button {
                    Task { await viewModel.startRecording() }
                } label: {
                    Label("Start", systemImage: "record.circle")
                }
                .buttonStyle(.borderedProminent)
                .disabled(!viewModel.canStartRecording)
            }

            Text(viewModel.recorderStatusText)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var preview: some View {
        if let session = viewModel.previewSession {
            CameraPreview(session: session, recorderState: viewModel.recorderState)
                .frame(width: 156, height: 277)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(Color.primary.opacity(0.12))
                }
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color.black)
                ProgressView()
                    .tint(.white)
            }
            .frame(width: 156, height: 277)
        }
    }
}

private struct RecordingTimerText: View {
    let state: RecorderState

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { context in
            Text(Self.formatted(elapsed(at: context.date)))
        }
    }

    private func elapsed(at date: Date) -> TimeInterval {
        guard case .recording(_, let startedAt) = state else { return 0 }
        return min(max(0, date.timeIntervalSince(startedAt)), RecordingConfig.maxDurationSeconds)
    }

    private static func formatted(_ elapsed: TimeInterval) -> String {
        let totalSeconds = max(0, Int(elapsed))
        return String(format: "%02d:%02d", totalSeconds / 60, totalSeconds % 60)
    }
}

private struct RecordedFileCard: View {
    let recording: RecordingResult

    var body: some View {
        SectionCard(title: "Recorded File") {
            InfoRow(label: "File", value: recording.videoURL.lastPathComponent)
            InfoRow(label: "Duration", value: SpikeFormat.duration(recording.metadata.durationSeconds))
            InfoRow(label: "Size", value: SpikeFormat.bytes(recording.metadata.fileSizeBytes))
            InfoRow(label: "Stop", value: recording.metadata.stopReason)
            InfoRow(
                label: "Frames",
                value: "\(recording.metadata.frameCountAppended)/\(recording.metadata.frameCountReceived) appended, "
                    + "\(recording.metadata.frameCountDropped) dropped"
            )
            InfoRow(
                label: "Thermal",
                value: "\(recording.metadata.thermalBefore) -> \(recording.metadata.thermalAfter)"
            )
            VStack(alignment: .leading, spacing: 3) {
                Text("SHA-256")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(recording.metadata.sha256)
                    .font(.system(size: 10, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct UploadCard: View {
    @Bindable var viewModel: SpikeViewModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        SectionCard(title: "Upload to R2") {
            if let job = viewModel.selectedRecordingJob {
                UploadStatusView(job: job)
            } else if let latestJob = viewModel.latestJob {
                Text("Latest upload from a previously recorded file")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                UploadStatusView(job: latestJob)
            }

            if let key = viewModel.uploadTargetKey {
                VStack(alignment: .leading, spacing: 4) {
                    Text(viewModel.selectedRecordingJob == nil ? "Object key for presign script" : "Object key for retries")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 8) {
                            keyText(key)
                            copyKeyButton(key)
                        }
                    } else {
                        HStack(alignment: .top, spacing: 8) {
                            keyText(key)
                            Spacer(minLength: 4)
                            copyKeyButton(key)
                        }
                    }
                }
            } else {
                Text("Finish a recording to get an upload key and paste a presigned PUT URL.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if viewModel.shouldShowUploadForm {
                if let job = viewModel.selectedRecordingJob, job.state == .failed {
                    Text("Generate a fresh 15-minute URL for the same key. The URL is kept only in app state for automatic retries and is never written to the event log.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text("Presigned PUT URL (temporary credential)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                SecureField("Paste presigned PUT URL", text: $viewModel.uploadURLText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .privacySensitive()
                    .padding(10)
                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
                Button {
                    Task { await viewModel.startUpload() }
                } label: {
                    HStack(spacing: 6) {
                        if viewModel.isUploadActionInProgress {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.up.circle")
                        }
                        Text(viewModel.uploadButtonTitle)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(
                    viewModel.uploadURLText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || viewModel.isUploadActionInProgress
                )
            } else if viewModel.selectedRecordingJob?.state == .completed {
                Label(
                    "Upload completed on device. Verify the object with verify_r2_object.py.",
                    systemImage: "checkmark.circle.fill"
                )
                .font(.caption)
                .foregroundStyle(.green)
            }

            if let error = viewModel.uploadErrorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Text("Background upload runs from the Documents file over Wi-Fi only. Automatic retries reuse the same key and presigned URL while it is valid; expiry or HTTP 403 requires a new URL.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func keyText(_ key: String) -> some View {
        Text(key)
            .font(.system(size: 12, design: .monospaced))
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func copyKeyButton(_ key: String) -> some View {
        Button("Copy") {
            UIPasteboard.general.string = key
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }
}

private struct UploadStatusView: View {
    let job: UploadJob

    private var fraction: Double {
        guard job.fileSize > 0 else { return 0 }
        return min(max(Double(job.bytesSent) / Double(job.fileSize), 0), 1)
    }

    private var statusTitle: String {
        switch job.state {
        case .uploading:
            return "Uploading"
        case .retrying:
            return "Waiting to retry"
        case .completed:
            return "Uploaded"
        case .failed:
            return "Upload failed"
        }
    }

    private var iconName: String {
        switch job.state {
        case .uploading, .retrying:
            return "arrow.up.circle"
        case .completed:
            return "checkmark.circle.fill"
        case .failed:
            return "exclamationmark.circle.fill"
        }
    }

    private var iconColor: Color {
        switch job.state {
        case .uploading, .retrying:
            return .accentColor
        case .completed:
            return .green
        case .failed:
            return .red
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: iconName)
                    .foregroundStyle(iconColor)
                Text(statusTitle)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if job.state == .uploading {
                    Text("\(Int((fraction * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            if job.state == .uploading || job.state == .completed {
                ProgressView(value: job.state == .completed ? 1 : fraction)
            }

            InfoRow(label: "Key", value: job.key)
            InfoRow(label: "File", value: job.fileName)
            InfoRow(label: "Attempts", value: "\(job.attempts)")
            InfoRow(label: "Auto retries", value: "\(job.retryCount)")

            if let httpStatus = job.httpStatus {
                InfoRow(label: "HTTP", value: "\(httpStatus)")
            }

            if job.state == .retrying, let nextRetryAt = job.nextRetryAt {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let remaining = max(0, Int(nextRetryAt.timeIntervalSince(context.date).rounded(.up)))
                    InfoRow(label: "Next retry", value: "in \(remaining) s")
                }
            }

            if let error = job.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(job.state == .failed ? Color.red : Color.secondary)
            }
        }
    }
}

private struct EventLogCard: View {
    let viewModel: SpikeViewModel

    var body: some View {
        SectionCard(title: "Upload Event Log") {
            Text(viewModel.eventLogText.isEmpty ? "No upload events recorded yet." : viewModel.eventLogText)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(viewModel.eventLogText.isEmpty ? Color.secondary : Color.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack {
                Text("Documents/upload-events.log")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Refresh") {
                    viewModel.refreshEventLog()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Text("Each process launch gets its own launch id. That distinguishes a system background relaunch from a manual foreground open.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

private struct SectionCard<Content: View>: View {
    let title: String
    let content: Content

    init(title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
            content
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}

private struct InfoRow: View {
    let label: String
    let value: String
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 2) {
                    Text(label)
                        .foregroundStyle(.secondary)
                    Text(value)
                        .multilineTextAlignment(.leading)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(label)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Text(value)
                        .multilineTextAlignment(.trailing)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .font(.caption)
    }
}

private struct ErrorBanner: View {
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
            Text(message)
                .font(.caption)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.red)
        .padding(12)
        .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
    }
}

private enum SpikeFormat {
    static func duration(_ seconds: Double) -> String {
        let totalTenths = Int((max(0, seconds) * 10).rounded())
        return String(format: "%d.%01d s", totalTenths / 10, totalTenths % 10)
    }

    static func bytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

#Preview {
    ContentView()
}
