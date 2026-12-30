# Architecture Baseline (MVP)

Status: Draft v0.1, as of 2026-12-30. Subject to change.
Companion to [product-spec.md](product-spec.md). Delivery plan is a separate document.

## 1. Decisions

- **Client:** native iOS, Swift 6, SwiftUI, iOS 17+. Android later as a separate native client (Kotlin/Compose) on the same API.
- **Backend:** Python 3.12, FastAPI, Pydantic v2, SQLAlchemy 2, Alembic. Postgres 16. Redis + ARQ queue. A Python worker with `ffmpeg` and `tesseract`.
- **Hosting:** Fly.io, region Frankfurt (`fra`): API machine (`shared-cpu-1x`, 512 MB), worker machine (`shared-cpu-1x`, 1 GB, auto-stop), Fly Managed Postgres Developer plan. Upstash Redis Free (Fly extension). No own server / Android phone as server (rejected: savings at pilot are small, reliability risk high).
- **Video storage:** Cloudflare R2, private buckets. Presigned PUT directly from the app; the worker downloads from R2. 720p previews for the top-10 are stored separately; originals are never public.
- **Auth:** Sign in with Apple only in the MVP. JWT access (15 min) + rotating refresh token (hash stored in DB); tokens in Keychain.
- **Push:** APNs (token-based). **Crash/errors:** Sentry (free tier). **CI:** GitHub Actions (self-hosted macOS runner for iOS builds is an option).
- **Admin:** internal web console in `admin/` on the same API for manual review (queue, player, checks, decision with reason).
- **Monorepo layout:** `ios/`, `backend/`, `admin/`, `docs/`.

## 2. iOS client notes

- **Recording:** `AVCaptureSession` + `AVCaptureVideoDataOutput` + `AVAssetWriter`; the overlay (code + timer) is drawn into pixel buffers during recording. 720p, 30 fps, H.264 + AAC; max 5 min; ~20 MB per 30 s.
- **Upload:** presigned PUT to R2 via a background `URLSession` upload task; then `submit` with sha256, duration, device metadata.
- **First spike:** record with burned-in overlay, then background upload — the two main client risks.

## 3. Video pipeline (MVP, no AI triage)

| Step | Where | What |
|---|---|---|
| 0. Create attempt | API | `draft`; 4-char single-use code, TTL 30 min |
| 1. Record | client | marked overlay burned into frames, metadata captured |
| 2. Upload | client → R2 | presigned PUT to `quarantine/`, limit 500 MB |
| 3. Submit | API | sha256, duration, device metadata; code burned |
| 4. Hard checks | worker | ffprobe: ≤ 5 min, video + audio; code valid and unused; sha256 and pHash near-duplicate; continuity (PTS, frame jumps, audio); overlay OCR matches code; declared hold ≤ video duration |
| 5. Soft signals | worker | missing camera metadata, unreadable marking, quiet audio, duration near limit → `under_review` instead of auto-accept |
| 6. Verdict | API | hard violation → `rejected`; otherwise `accepted`; top-10 → manual review queue |

Phase 2: a separate AI triage worker (PyTorch/ONNX) trained on labels from manual reviews; added as an extra check without changing the rest of the pipeline.

## 4. API surface (main)

`POST /auth/apple`, `POST /auth/refresh` · `GET/PATCH /me` · `POST/GET /training-logs` · `POST /attempts` (returns code) · `POST /attempts/{id}/upload-url` · `POST /attempts/{id}/submit` · `GET /attempts/{id}` · `GET /ladder` · `GET /skills`, `POST /skills/allocate`, `POST /skills/respec` · `GET /quests`, `POST /quests/{id}/progress` · `GET /achievements` · `GET /leaderboards/{board}` (filters, level) · `GET /hall-of-fame`, `POST /attempts/{id}/challenges` · `POST /devices` · `/admin/review-queue`, `/admin/attempts/{id}/decision`.

## 5. Retention and storage

- Retention rules live in the product spec (Video retention).
- R2 prefixes: `quarantine/`, `originals/`, `previews/`. A scheduled worker job deletes expired originals and previews.
- Estimated R2 volume after retention, 720p, and the 2-attempts/month free quota: pilot ~0 (within the 10 GB free tier); ~1,000 MAU ≈ $3/month; ~10,000 MAU ≈ $33/month.

## 6. Cost baseline (prices checked 2026-12-30)

Pilot: ~100 users, ~200 attempts/month, free-tier quota, 720p, retention on.

| Item | Monthly |
|---|---|
| Apple Developer Program ($99/year) | $8.25 |
| Domain (~$10/year) | $0.80 |
| Fly.io API (`shared-cpu-1x`, 512 MB, Frankfurt) | ~$4.20 |
| Fly.io worker (`shared-cpu-1x`, 1 GB, auto-stop) | ~$0–2 |
| Fly Managed Postgres Developer (5 GB, 20 connections) | $4.00 |
| Upstash Redis Free | $0 |
| Cloudflare R2 (within 10 GB free) | $0 |
| Fly Free plan credit ($5/month usage) | −$5.00 |
| **Total** | **~$12–14/month (~$145–170/year)** |

- Without the Fly credit: ~$17–19/month.
- ~1,000 MAU: ~$35–90/month. ~10,000 MAU: ~$140–260/month (compute-dominated; storage is kept small by retention).
- Price references: R2 $0.0185/GB-month from 2027-01-01 (10 GB free, no egress fees); Fly `shared-cpu-1x` 512 MB $3.69 / 1 GB $6.70 (iad/ewr; Frankfurt ~+15%); Fly Managed Postgres Developer $4/month; Upstash Free 250 MB / 500K commands per month; Neon Launch is the fallback if the database outgrows the Developer plan (typical MVP ~$16/month).
- Cost levers already applied: 2 video attempts per month (free tier), retention, 720p, auto-stop.

## 7. Open items

- Phase 2 AI triage: model, hosting, labeling process.
- Legal: parental consent for minors, GDPR, video retention compliance, injury disclaimer.
- Soft-signal thresholds and other tunable constants (see product spec).
- Subscription design (quota size after upgrade, other paid features).
- Device catalog contents.
- Declared loads above 200 kg.
