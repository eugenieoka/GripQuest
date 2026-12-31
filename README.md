# GripQuest

RPG app for grip and gripper training: real exercises with video proof, XP and character progression, and verified leaderboards.

Status: Stage 0 — project skeleton. Product features are not implemented yet.

## Docs

- [Product specification (MVP)](docs/product-spec.md) — draft v0.3, subject to change.
- [Architecture baseline (MVP)](docs/architecture.md) — draft v0.1, subject to change.
- [Delivery plan — MVP to App Store](docs/delivery-plan.md) — draft v0.1, subject to change.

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

For local environment variables, copy `backend/.env.example` to `backend/.env` (ignored by Git) and export it into your shell before running tools that read it. The template currently contains only `DATABASE_URL` for Alembic.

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

The `GripQuest` target uses SwiftUI, Swift 6, deployment target iOS 17.0, and bundle ID `com.eugenieoka.gripquest`. No Apple Developer team is configured; simulator builds do not require one. Select a team in Xcode later for device builds.

`ios/Configs/Secrets.xcconfig.example` is a template for local Xcode settings. Copy it to `ios/Configs/Secrets.xcconfig` (ignored by Git) and replace the `API_BASE_URL` placeholder when the staging hostname is chosen. Stage 0 does not read this setting, and simulator builds do not need the file.

## Staging and CI

Staging runs on Fly.io in the `fra` region:

- App: `gripquest-api-staging`
- Base URL: `https://gripquest-api-staging.fly.dev`
- Health check: `https://gripquest-api-staging.fly.dev/health`

`.github/workflows/backend.yml` runs lint and tests on pull requests and pushes. On a push to `main`, it deploys staging after the checks pass, using the GitHub Environment `staging` and its secret `FLY_API_TOKEN`.

Deployment, configuration, and secret handling are described in [infra/README.md](infra/README.md). No secret values are stored in the repository.

## Scope

Stage 0 covers the monorepo skeleton, backend and iOS skeletons, and staging deployment. Video recording, authentication, data models, R2/Redis/Sentry integration, product screens, admin console, retention, and AI are later stages; see the [delivery plan](docs/delivery-plan.md).
