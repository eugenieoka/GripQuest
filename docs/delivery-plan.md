# Delivery Plan — MVP to App Store

Status: Draft v0.1, as of 2026-12-30. Subject to change.
Companion docs: [product-spec.md](product-spec.md), [architecture.md](architecture.md).

## Approach

Vertical slices, riskiest work first. The first goal is to de-risk in-app recording with a burned-in overlay and background upload to R2; everything else builds on that.

Team: one developer (solo) with an AI assistant. Working mode (full-time / part-time) to be confirmed. Estimates are in working days; part-time work stretches them roughly ×2.

## Stages

| Stage | Estimate | Deliverable | Done when |
|---|---|---|---|
| 0. Setup | 1–2 d | Monorepo (`backend/`, `ios/`, `admin/`, `infra/`), accounts (Apple Developer, Fly.io, Cloudflare + domain, Upstash, Sentry), backend skeleton (FastAPI + Alembic + `/health`, pytest, GitHub Actions), iOS skeleton (Xcode project, iOS 17+, SPM modules) | `/health` answers on Fly.io staging; empty app runs on a device |
| 1. Recording spike | 3–5 d | `AVCaptureSession` + `AVAssetWriter`, overlay (code + timer) burned into frames, 720p / 30 fps / H.264 + AAC, 5 min limit, metadata; file size and heat measurements; OCR readability check (tesseract) on sampled frames; presigned PUT to R2, background upload and interrupted-network behaviour | 1-minute video (~40 MB) with overlay is recorded and uploaded to R2 in the background; OCR reads the code on ≥ 9 of 10 sampled frames; recording parameters are fixed in code |
| 2. Backend core: accounts, attempts, checks | 5–8 d | Sign in with Apple (identity token verification), JWT + refresh rotation, profile; DB schema and migrations; API: create attempt + code (TTL 30 min, single use), presigned URL, submit, statuses, quota 2 video attempts/month; worker (ARQ + ffmpeg/tesseract): hard checks, soft signals → under review, verdicts, top-10 queue; retention scheduler (`delete_after`) | Integration test covers create → upload → check → status; single-use code, duplicates and retention are covered by tests |
| 3. Progression and game layer | 5–7 d | 40-level nodes, routes A/B, marks, rep stars, hold milestones as pure logic with unit tests; XP, levels, ranks, 8 skills, respec, Power rating; daily/weekly quests, streak and freezes, achievements, negative quests; API for ladder, skills, quests, achievements; XP awards on accepted attempts | Logic reproduces the spec examples (e.g., 60 kg × 1 → nodes 5–60); all rules are covered by tests |
| 4. iOS: core flow | 7–10 d | Onboarding, Sign in with Apple, Home "Forge" (rank, streak, quests); training logs and the full attempt flow (parameters → code → recording → upload → processing → result); profile with records, history and statuses, "under review" actions | TestFlight build; the full attempt flow works on a real device |
| 5. iOS: progression and competition | 7–10 d | Level map, skill tree, quests and achievements; leaderboards (3 tabs, filters, level picker, "my place"); Hall of Fame with challenges; APNs push notifications on status changes | All MVP screens from the product spec are implemented and wired to the API |
| 6. Admin and moderation | 3–5 d | Web console in `admin/`: queues (top-10, under review, challenges), video player, check results, decision with reason; roles (moderator, trusted user); decision log; transactional leaderboard/status recomputation | A moderator completes a full review cycle; leaderboards and profile update correctly |
| 7. Closed beta in TestFlight | 5–10 d | Monitoring (Sentry, healthchecks + alerts), daily DB backups, staging/prod; privacy policy, UGC rules (report video, block user), injury disclaimer; 10–30 testers for 1–2 weeks; calibration of constants (`t(P)`, XP, soft-signal thresholds) | Two weeks of beta without critical bugs; data collected for calibration |
| 8. App Store release | 5–10 d + review | Demo account with ready-made records for reviewers, screenshots, description, age rating; UGC compliance check (reports, moderation, EULA); submission and review follow-up | The app is published |

## Critical path and risks

1. **Recording spike (stage 1)** — if the overlay burn-in or background upload does not work as expected, recording parameters or the burn-in method change. That is why it goes first.
2. **Apple review of UGC** — public top-10 videos require content rules, reporting and blocking; built into stages 5–6.
3. **Moderation capacity** — the founder's time at the start (~1–2 h/week), then trusted users.
4. **AI triage** — not in the MVP; starts after labeled videos are collected from manual reviews.

## Total

- Full-time: **~35–55 working days** (~2–2.5 months) to the App Store.
- Part-time: ~4–5 months.

## Immediate next actions (stage 0)

1. Create accounts: Apple Developer (if not yet), Fly.io, Cloudflare + domain, Upstash, Sentry.
2. Create the monorepo structure and the backend skeleton with deploy to Fly.io.
3. Create the Xcode project and start the recording spike (stage 1).
4. Open item: working mode (full-time / part-time) — convert estimates into a weekly schedule once known.
