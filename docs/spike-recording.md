# Recording Spike — Stage 1 Protocol and Evidence

Status: In progress. Implementation, unit tests, and simulator QA are done; real-device recording, R2 upload, and OCR evidence are still pending. Draft v0.1, as of 2026-12-31.

Companion docs: [delivery-plan.md](delivery-plan.md), [architecture.md](architecture.md).

## Goal

De-risk in-app recording with a burned-in overlay and background upload to R2 before building product features. Acceptance criteria from the delivery plan:

- A 1-minute video (~40 MB) with the burned-in overlay is recorded on a physical device and uploaded to R2 in the background.
- OCR reads the overlay code on at least 9 of 10 sampled frames.
- Recording parameters are fixed in code.
- File size, thermal state, and frame/audio measurements are recorded in the sidecar metadata.
- Background upload, interrupted-network retries, expired-URL handling, and relaunch behaviour are exercised.

No measurements in this document may be invented. Real-device fields stay `TBD` until captured from a physical device.

## Fixed parameters

Defined in `ios/GripQuest/Recording/RecordingConfig.swift`; the app does not expose settings for them.

| Parameter | Value |
|---|---|
| Video | 720 × 1280 portrait, 30 fps, H.264, ~5.3 Mbps, keyframe every 30 frames |
| Audio | AAC, 44.1 kHz, mono, 128 kbps |
| Camera | Back camera |
| Container | `.mp4` (H.264 + AAC) |
| Maximum duration | 300 s (5 minutes), then automatic stop with `stopReason = max_duration` |
| Overlay code | 4 characters from `ABCDEFGHJKLMNPQRSTUVWXYZ23456789` |
| Overlay | Dark bar (top 208 px) with code on the left and elapsed timer on the right, composited into every frame |
| OCR crop | `x=16, y=16, width=352, height=176` in 720×1280 top-left pixels |

The OCR crop in `infra/scripts/ocr_check.sh` must stay in sync with `RecordingConfig.Overlay.codeCropRect`.

## What the spike app does

The app has a single screen, `Recording Spike`:

1. **Capture** — live preview, generated code, timer, Start / Stop. Starting requires camera and microphone permission. Recording stops on Stop, the 5-minute limit, app inactivity, or a writer failure; the stop reason is saved in metadata.
2. **Recorded File** — latest recording from `Documents/Recordings/`: file name, duration, size, stop reason, appended/received/dropped frames, thermal state before → after, and SHA-256.
3. **Upload to R2** — shows the current job state, attempts, automatic retries, HTTP status, error, and the object key (`quarantine/<file>.mp4`). Paste a presigned PUT URL into the secure field and tap Upload. After a failed job, tap Retry Upload with a fresh URL generated for the same key.
4. **Upload Event Log** — tail of `Documents/upload-events.log`.

### Local files

| Path (inside the app container) | Purpose |
|---|---|
| `Documents/Recordings/<file>.mp4` | Recorded video |
| `Documents/Recordings/<file>.json` | Sidecar metadata (schema below) |
| `Documents/upload-events.log` | Append-only upload/relaunch event log; safe to share, contains no URLs |
| `Library/Application Support/GripQuest/upload-state.json` | Persisted upload jobs; contains the presigned URL while a retry may still use it — **not safe to share** |

Sidecar JSON fields (`RecordingMetadata` in `ios/GripQuest/Recording/RecordingMetadata.swift`): schema version, code, created/finished timestamps, duration, width, height, fps, video/audio codecs and bitrates, average bitrate, file size, SHA-256, camera position, device model identifier, iOS version, thermal state before/during/after, frame and audio buffer counts, auto-stop flag, and stop reason.

### Upload behaviour

- Background `URLSession` (`com.eugenieoka.gripquest.upload`) with `uploadTask(with:fromFile:)`, one single PUT per attempt, no multipart.
- Wi-Fi only; cellular is disabled, and `waitsForConnectivity = false` so turning Wi-Fi off fails deterministically.
- Presigned URL validity is 15 minutes (`backend/scripts/presign_put.py`). The URL is validated before any job is created: HTTPS host under `.r2.cloudflarestorage.com`, bucket `gripquest-quarantine`, key under `quarantine/`, and an `X-Amz-Signature` query item.
- Automatic retries use delays `2, 5, 15, 45` seconds for retryable `URLError`s (offline, timeout, connection lost, DNS, etc.) and HTTP 5xx. Retries reuse the same key and the same presigned URL while it is stored.
- HTTP 4xx (including 403 when the URL expired or was rejected) fails immediately. Generate a new presigned URL for the **same** key and use Retry Upload.
- A failed job keeps its key and refuses a URL for a different key. Completed jobs are not re-uploaded.
- Jobs persist across launches. On launch, scheduled retries resume with the remaining delay; an `uploading` job with no matching task in the background session is marked failed after a 3-second reconciliation so it can be retried with a fresh URL.
- The presigned URL is cleared when a job completes or fails, and is never written to the event log or shown in the UI.
- Event log lines include process id and a per-launch id, which distinguishes a system background relaunch from a manual foreground launch.

## Local configuration

Nothing secret is committed.

1. R2: create the `gripquest-quarantine` bucket and an R2 API token with Object Read & Write access. Copy `backend/.env.example` to `backend/.env` (ignored by Git) and fill in `R2_ACCOUNT_ID`, `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY`.
2. Xcode signing: copy `ios/Configs/Secrets.xcconfig.example` to `ios/Configs/Secrets.xcconfig` (ignored by Git) and set `DEVELOPMENT_TEAM` to your Apple Developer team ID (a Personal Team works). `API_BASE_URL` is not used by the spike.
3. OCR tooling: `brew install tesseract` (plus `ffmpeg`/`ffprobe`, already required by the script).

## Build, test, and run

### Simulator

Simulator builds do not need `Secrets.xcconfig`, an Apple Developer team, or R2 credentials.

```bash
cd ios
xcodegen generate   # only after editing project.yml
open GripQuest.xcodeproj
```

Select an iPhone simulator and Run, or build/test from the command line:

```bash
cd ios
xcodebuild -project GripQuest.xcodeproj -scheme GripQuest \
  -configuration Debug -destination 'generic/platform=iOS Simulator' build

xcodebuild test -project GripQuest.xcodeproj -scheme GripQuest \
  -configuration Debug \
  -destination 'platform=iOS Simulator,name=iPhone 16e'

xcodebuild analyze -project GripQuest.xcodeproj -scheme GripQuest \
  -configuration Debug -destination 'generic/platform=iOS Simulator'
```

Simulator limits: there is no real camera, and background URLSession delivery/relaunch cannot be validated meaningfully. Use the simulator for layout, state rendering, validation errors, and unit tests only.

### Physical device

1. Put `DEVELOPMENT_TEAM` in `ios/Configs/Secrets.xcconfig`.
2. Connect and trust the iPhone, enable Developer Mode, and run the `GripQuest` scheme on the device from Xcode (or build with `xcodebuild -destination 'generic/platform=iOS' -allowProvisioningUpdates` and install with `xcrun devicectl device install app --device <device> <path>/GripQuest.app`).
3. Grant camera and microphone access on first launch. Keep the app in the foreground during recording; backgrounding or locking the screen interrupts recording (`stopReason = app_inactive`).
4. List the device identifier with `xcrun devicectl list devices`.

Pull files from the device (replace `<device>` with the name or UDID):

```bash
DEVICE='<device>'

xcrun devicectl device info files --device "$DEVICE" \
  --domain-type appDataContainer --domain-identifier com.eugenieoka.gripquest \
  --subdirectory Documents --recurse

mkdir -p artifacts/device-recordings
xcrun devicectl device copy from --device "$DEVICE" \
  --domain-type appDataContainer --domain-identifier com.eugenieoka.gripquest \
  --source Documents/Recordings --destination artifacts/device-recordings

xcrun devicectl device copy from --device "$DEVICE" \
  --domain-type appDataContainer --domain-identifier com.eugenieoka.gripquest \
  --source Documents/upload-events.log --destination artifacts/device-upload-events.log
```

`artifacts/` is ignored by Git. Do not commit recordings, sidecars, `upload-state.json`, or presigned URLs. If `--source` does not accept a path, use the paths printed by `info files`.

## Evidence protocol

Run each check on a physical device and record the actual output. Fill the tables below; leave a row `TBD` rather than estimating.

### 1. One-minute recording (happy path)

1. Launch the app, note the generated code (or tap New Code), tap Start, record for about 60 seconds with the phone held as for an exercise video, then tap Stop.
2. Read duration, size, frame counts, thermal states, and SHA-256 from the Recorded File card.
3. Pull `Documents/Recordings` and fill the table. Target: ~40 MB for 1 minute.

| Metric | Value |
|---|---|
| Code | TBD |
| Device / iOS version | TBD |
| Duration (s) | TBD |
| File size (bytes / MB) | TBD |
| SHA-256 | TBD |
| Frames appended / received / dropped | TBD |
| Audio buffers appended / count | TBD |
| Thermal before / during / after | TBD |
| Stop reason | TBD |

Verify the container matches the fixed parameters:

```bash
ffprobe -v error \
  -show_entries format=duration,size,bit_rate:stream=codec_type,codec_name,width,height,r_frame_rate,sample_rate,channels \
  -of json <recording>.mp4
```

Expected: H.264 720×1280 at 30/1 fps, AAC 44100 Hz mono, duration about 60 s, average bitrate around 5.3 Mbps. Capture the actual `ffprobe` JSON summary in the evidence notes.

### 2. Five-minute limit

Record until the app stops by itself. Expected: duration about 300 s, `autoStopped = true`, `stopReason = max_duration`. Record the same metrics as above, plus whether the screen stayed on and the thermal state during the recording. This is the upper-bound size/thermal data point.

| Metric | Value |
|---|---|
| Duration (s) | TBD |
| File size (bytes / MB) | TBD |
| Thermal before / during / after | TBD |
| Frames appended / received / dropped | TBD |
| Auto-stopped / stop reason | TBD |

### 3. OCR readability

On the Mac, with the pulled `.mp4` and its `.json` sidecar in the same directory:

```bash
infra/scripts/ocr_check.sh artifacts/device-recordings/<file>.mp4
# or pass the code explicitly:
infra/scripts/ocr_check.sh artifacts/device-recordings/<file>.mp4 ABCD
```

The script samples 10 evenly spaced frames from the middle of the video, crops the overlay code area, runs tesseract, and exits 0 only if at least 9 of 10 frames match. Paste the actual `N/10 matched` table into the evidence notes. Acceptance: ≥ 9/10.

| Sample | Expected | Read | Result |
|---|---|---|---|
| TBD | TBD | TBD | TBD |

### 4. Presigned PUT and background upload

1. In the app after recording, tap Copy next to the object key (`quarantine/<file>.mp4`).
2. Generate a fresh presigned URL for that key without echoing it into logs or chat:

```bash
cd backend
uv run --with boto3 python scripts/presign_put.py --key 'quarantine/<file>.mp4' | pbcopy
```

   The URL is a temporary credential (15 minutes). Paste it into the app's secure field and tap Upload. Do not save it to a file, shell history, or the repository.
3. Immediately background the app and lock the screen. Wait for the upload to finish; observe the system relaunch/event log evidence.
4. Verify the object on R2 against the local file (after pulling it from the device):

```bash
cd backend
uv run --with boto3 python scripts/verify_r2_object.py \
  --key 'quarantine/<file>.mp4' \
  --file ../artifacts/device-recordings/<file>.mp4
```

   Expected: `size_match: yes`, `sha256_match: yes`, `result: MATCH`.
5. Pull `Documents/upload-events.log` and confirm the sequence: `upload.start`, `upload.completed` (with the same key), and, for a background completion, a separate launch id with `uploader.handleEventsForBackgroundURLSession` / `uploader.urlSessionDidFinishEvents` / `uploader.background_completion_called`.

| Check | Result |
|---|---|
| Recording started upload in foreground, finished in background | TBD |
| `verify_r2_object.py` output | TBD |
| Event log timestamps / launch ids showing background relaunch | TBD |
| Wall-clock upload time and network | TBD |

### 5. Failure scenarios

Exercise each scenario on the device and keep the event log (plus `upload-state.json` only locally if needed):

| Scenario | Steps | Expected | Observed |
|---|---|---|---|
| Wi-Fi off during upload | Start upload on Wi-Fi, turn Wi-Fi off (cellular stays off for the app). Re-enable Wi-Fi within the retry window. | `upload.error` with an offline-class `URLError`, `upload.retry_scheduled` delays 2/5/15/45 s, `upload.retry_fire`, then `upload.completed` with the same key and URL. | TBD |
| Retries exhausted | Keep Wi-Fi off through all automatic retries. | Job becomes failed after the fourth retry; message asks for a fresh presigned URL for the same key. | TBD |
| Expired URL / HTTP 403 | Generate a URL, wait past 15 minutes (or use a URL for an invalid signature), then upload. | Immediate failure with HTTP 403; no automatic retries. Generate a new URL for the same key, tap Retry Upload, upload completes. | TBD |
| Invalid URL rejected | Paste a non-R2 or wrong-bucket URL. | Error is shown before a job is created; no upload starts; existing job state is unchanged. | TBD |
| Relaunch while retry is pending | Schedule a retry (Wi-Fi off), force-quit and relaunch the app while waiting. | Event log shows `uploader.state_loaded`, `upload.retry_resumed` with the remaining delay, then `upload.retry_fire` and completion. | TBD |
| Kill/relaunch during upload | Start an upload, force-quit the app, relaunch. | If the system background task survives, the job continues and completes. If no active task exists, reconciliation marks it failed after ~3 s so a fresh URL can retry the same key. | TBD |
| Background recording interruption | Tap Start, then background or lock the screen. | Recording stops with `stopReason = app_inactive` and a valid finalized file/sidecar remains. | TBD |
| 5-minute auto-stop | Record for 5 minutes. | See scenario 2 above. | TBD |

## Verification completed so far

All of the following ran locally; these are not substitutes for the device evidence above.

- Unit tests: `xcodebuild test` on the iPhone 16e simulator — 16 tests, 0 failures (`RecordingConfigTests` 4, `RecordingMetadataTests` 2, `UploadJobTests` 2, `UploadRetryPolicyTests` 3, `UploadTargetTests` 5). These cover fixed capture parameters, metadata encoding, job persistence round-trip, retry policy, and presigned URL/key validation without network or camera dependencies.
- Static analysis: `xcodebuild analyze` — succeeded.
- Simulator QA on iPhone 16e (iOS 18.6) and iPhone 17 Pro Max (iOS 26.3), light and dark appearance, standard and accessibility text sizes: empty state, loaded recording (fake 40 MB file + sidecar injected in the simulator container), upload form, failed/retrying/completed upload states (injected `upload-state.json`), invalid URL error, and the accessibility text-size layout. Simulator camera access was denied, which exercised the camera-denied/preview-error path.
- Simulator QA found and fixed an accessibility Dynamic Type layout bug: the Capture card now stacks the preview above the controls, `InfoRow` stacks label over value, and the key/Copy row stacks vertically at accessibility sizes.
- Not yet verified on a physical device: camera capture, real file size/thermal/frame measurements, OCR, R2 PUT, verify script, background relaunch, and all failure scenarios in the table above.

## Open questions and risks

- Real 1-minute size must land near the 40 MB estimate; adjust the video bitrate only if the measured size and OCR results justify it.
- Background relaunch behaviour depends on iOS scheduling; the event log with per-launch ids is the source of truth.
- Sidecar JSON is local-only in the spike; uploading metadata to the backend is Stage 2 work.
- If OCR reads the code on fewer than 9/10 frames, revisit code font size/crop geometry before Stage 2 (keep `ocr_check.sh` crop in sync).
