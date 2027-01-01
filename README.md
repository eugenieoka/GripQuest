# GripQuest

RPG app for grip and gripper training: real exercises with video proof, XP and character progression, and verified leaderboards.

Status: Stage 1 — recording spike in progress. The recording overlay, metadata, and background R2 upload are implemented; real-device evidence is pending. Product features are not implemented yet.

## Docs

- [Product specification (MVP)](docs/product-spec.md) — draft v0.3, subject to change.
- [Architecture baseline (MVP)](docs/architecture.md) — draft v0.1, subject to change.
- [Delivery plan — MVP to App Store](docs/delivery-plan.md) — draft v0.1, subject to change.
- [Recording spike — protocol and evidence](docs/spike-recording.md) — draft v0.1, subject to change.

## Repository layout

```text
backend/   FastAPI API skeleton, Alembic scaffold, tests
ios/       SwiftUI app skeleton (Xcode 26.2, Swift 6, iOS 17+)
admin/     Placeholder for the internal moderation console (stage 6)
infra/     Fly.io staging configuration and operations notes
docs/      Product, architecture, and delivery documents
.github/   GitHub Actions workflows
```

## Backend

Requires [uv](https://docs.astral.sh/uv/). Python 3.12 is provisioned by `uv` from `backend/.python-version`.

```bash
cd backend
uv sync
uv run uvicorn app.main:app --reload
```

Health check:

```bash
curl http://127.0.0.1:8000/health
# {"status":"ok"}
```

Checks:

```bash
cd backend
uv run ruff check .
uv run ruff format --check .
uv run pytest
```

Alembic is scaffolded in `backend/migrations/`. There are no models or revisions yet. `alembic.ini` uses a local placeholder URL; `migrations/env.py` overrides it with `DATABASE_URL` when set. No database is required for stage 0.

For local environment variables, copy `backend/.env.example` to `backend/.env` (ignored by Git) and export it into your shell before running tools that read `DATABASE_URL` (Alembic). The same file holds the R2 credentials used by the local spike scripts.

Stage 1 spike helpers (need R2 credentials in `backend/.env`; see [docs/spike-recording.md](docs/spike-recording.md)):

```bash
cd backend
uv run --with boto3 python scripts/presign_put.py --key 'quarantine/<file>.mp4'
uv run --with boto3 python scripts/verify_r2_object.py --key 'quarantine/<file>.mp4' --file <local-file>
```

`presign_put.py` prints a temporary presigned PUT URL (valid 15 minutes) to stdout — never commit, log, or share it. `verify_r2_object.py` compares an uploaded object with a local file by size and SHA-256. OCR check: `infra/scripts/ocr_check.sh <video>` (requires ffmpeg, ffprobe, tesseract).

## iOS

Requirements: Xcode 26.2 and an iOS 17+ simulator. XcodeGen is only needed to regenerate the project after changing `ios/project.yml`; the generated `GripQuest.xcodeproj` is committed.

```bash
cd ios
xcodegen generate   # optional, only after editing project.yml
open GripQuest.xcodeproj
```

Command-line build:

```bash
cd ios
xcodebuild -project GripQuest.xcodeproj -scheme GripQuest \
  -configuration Debug -destination 'generic/platform=iOS Simulator' build
```

The `GripQuest` target uses SwiftUI, Swift 6, deployment target iOS 17.0, and bundle ID `com.eugenieoka.gripquest`. Simulator builds do not require an Apple Developer team. Select a team in Xcode for device builds.

Unit tests and static analysis:

```bash
cd ios
xcodebuild test -project GripQuest.xcodeproj -scheme GripQuest \
  -configuration Debug -destination 'platform=iOS Simulator,name=iPhone 16e'
xcodebuild analyze -project GripQuest.xcodeproj -scheme GripQuest \
  -configuration Debug -destination 'generic/platform=iOS Simulator'
```

The app currently opens the Stage 1 `Recording Spike` screen: 720p/30fps H.264 + AAC recording with the code and timer burned into the frames, a sidecar JSON metadata file, and a background R2 upload form with persisted jobs and bounded retries. The simulator can exercise layout, upload validation, and unit tests, but not real camera recording or background URLSession delivery. See [docs/spike-recording.md](docs/spike-recording.md) for the device protocol, evidence tables, and failure-scenario checklist.

`ios/Configs/Secrets.xcconfig.example` is a template for local Xcode settings. Copy it to `ios/Configs/Secrets.xcconfig` (ignored by Git) and set `DEVELOPMENT_TEAM` for device builds. `API_BASE_URL` is not read by the recording spike; simulator builds do not need this file.

## Staging and CI

Staging runs on Fly.io in the `fra` region:

- App: `gripquest-api-staging`
- Base URL: `https://gripquest-api-staging.fly.dev`
- Health check: `https://gripquest-api-staging.fly.dev/health`

`.github/workflows/backend.yml` runs lint and tests on pull requests and pushes. On a push to `main`, it deploys staging after the checks pass, using the GitHub Environment `staging` and its secret `FLY_API_TOKEN`.

Deployment, configuration, and secret handling are described in [infra/README.md](infra/README.md). No secret values are stored in the repository.

## Scope

Stage 0 covered the monorepo skeleton, backend and iOS skeletons, and staging deployment. Stage 1 is the recording spike: fixed-parameter recording with burned-in overlay, metadata/thermal measurements, OCR check, and background presigned upload to R2. Authentication, data models, backend R2/Redis/Sentry integration, product screens, admin console, retention, and AI are later stages; see the [delivery plan](docs/delivery-plan.md).
