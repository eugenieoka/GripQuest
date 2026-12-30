# Armlifting RPG — Product Specification (MVP)

Status: Draft v0.3, frozen decisions as of 2026-12-30. Subject to change.
Scope: product spec for the MVP. Technical baseline: [architecture.md](architecture.md); delivery plan is a separate document.
Platform: iOS first; Android planned after the MVP.

## 1. Concept

RPG app for grip training with spring and ring grippers. Core loop: real exercise → video proof → XP → character progression → verified leaderboards. Guiding principle: **load progression → RPG mechanics → verified competition**.

## 2. Two layers

- **Physical layer** — facts of an attempt: expander type, declared load (kg), reps, hold seconds, video. Only physical values feed leaderboards and mastery criteria.
- **Game layer** — XP, character level, rank, skill points, skills, quests, achievements, streak, Power rating. It never changes physical values and never affects leaderboard numbers.

## 3. Load and level ladder

- **Expander types:** `spring`, `ring`.
- **Declared load:** entered in kg. For labels in pounds: `lb × 0.4536`. Optional model (mini-catalog or free text).
- **Ladder:** 5–200 kg with a 5 kg step — 40 levels: 5, 10, 15, …, 200.
- **Level of a record** = largest ladder value ≤ declared load. Values below 5 map to level 5; values above 200 map to level 200 (see Open items).
- Strength leaderboard uses raw kg. Reps and hold leaderboards are keyed by level.

## 4. Progression map

One node per ladder level `L`. `P(L)` = previous level (`L − 5`; for 5 kg, `P = 5`).

**"Not below" (≥) rule.** Every level requirement is formulated as "on an expander with declared load ≥ X". A heavier expander always counts instead of a lighter one — there is no need to buy an expander for every level. Monotonicity works within a discipline: a single close satisfies route B only; a reps set satisfies route A and rep stars only; a hold satisfies hold milestones only.

| Requirement | Criterion (accepted or verified attempt) |
|---|---|
| Node `L`, route B (Strength) | single close at load ≥ `L`, hold ≥ 1 s |
| Node `L`, route A (Endurance) | one set at load ≥ `P(L)` with reps ≥ `t(P)` |
| Rep star `k` at level `L` (`k` = 10, 20, …, 100) | ≥ `k` reps at load ≥ `L` |
| Hold milestone at level `L` (5 / 10 / 20 / 30 s) | hold ≥ N s at load ≥ `L` |

Rep target `t(P)` (initial values, tunable): **20** for P ≤ 50, **15** for P 55–80, **10** for P 85–115, **6** for P ≥ 120.

**Node mark and points.**
- Each mastered node gets a mark: the route that first satisfied its criterion.
- If both criteria are met later, the mark can be flipped freely at any time.
- Node with mark A → 1 A-point; mark B → 1 B-point. Flipping a mark is blocked if already-spent points would become invalid — respec first.
- XP: +100 for first mastery of a node.
- Rep stars: +20 XP each. Hold milestones: +20 / +40 / +60 / +80 XP.
- 40 nodes → 40 points total. Full tree costs 30 (15 A + 15 B); 10 points stay in reserve for future tiers/branches.

**Example.** User owns 40 kg and 60 kg expanders.
- 60 kg × 1 (hold ≥ 1 s) masters nodes 5–60 via route B.
- 60 kg × 20 reps gives 10- and 20-rep stars on all levels ≤ 60 and satisfies route A for nodes 10–65.
- Ceiling with a single 60 kg expander is node 65: the route A for node 70 requires load ≥ 65.

**Leaderboards do not use the ≥ rule:** a record is placed only in the table of its own level (60 kg × 5 competes in the 60 kg table, not in 40 kg).

**Negatives** are not a metric, not a node, and not a leaderboard category: only a verified weekly quest (requires skill B3 rank I).

## 5. Skill tree — 8 skills, 3 ranks

Rank cost: 1 point (hybrid: 1 A + 1 B). All effects apply to the game layer only.

**Branch A — Endurance (A-points)**

| Skill | I | II | III |
|---|---|---|---|
| A1 Muscle Memory | +15% XP for rep stars | +30% | +45% |
| A2 Rhythm | +1 to daily XP-counted training-log cap | +2 | +3 |
| A3 Grip Endurance | 1 streak freeze per week | 2 | 3 |

**Branch B — Strength (B-points)**

| Skill | I | II | III |
|---|---|---|---|
| B1 Explosive Strength | +15% XP for node mastery and hold milestones | +30% | +45% |
| B2 Maximal Effort | +5% to Power rating | +10% | +15% |
| B3 Steel Grip | unlocks negative quests | +25% XP for negative and hold quests | +1 weekly quest slot |

**Branch H — Hybrid (1 A + 1 B per rank; unlocks at character level 5)**

| Skill | I | II | III |
|---|---|---|---|
| H1 Tempering | +15% XP for strength, −10% XP for rep stars | +30% / −20% | +45% / −30% |
| H2 Balance | +1 daily quest slot | +2 | +3 |

- **Power rating** (profile only, never in leaderboards): max single load (kg) + best reps at the ladder level ≤ 50% of that max + best hold (s). Formula is a tunable placeholder.
- **Respec:** free and unlimited in the MVP.

## 6. Experience, levels, ranks

| Source | XP | Limit |
|---|---|---|
| Training log entry (no video) | 10 | 3/day (A2 raises) |
| Accepted attempt | 20 | 3/day |
| Node mastery | 100 | once per node |
| Rep star | 20 | once per level per milestone |
| Hold milestone 5 / 10 / 20 / 30 s | 20 / 40 / 60 / 80 | once per level per milestone |
| Daily quest | 30–50 | 3/day (H2 raises) |
| Weekly quest | 100–150 | 1/week (B3-III → 2) |
| Achievement | 100 | once |

- **Level curve:** `n → n+1` costs `100 × n` XP; total to reach level `n` is `50·n·(n−1)`. Level 5 = 1000 XP, level 10 = 4500 XP.
- **Ranks (3):** I Apprentice (levels 1–4), II Journeyman (levels 5–9, hybrid branch unlocks), III Master (level 10+). Levels keep growing past 10.
- **Streak:** a day counts with at least one training log entry or accepted attempt. Streak freezes come from A3.
- All numbers in this section are initial and tunable after playtest.

## 7. Quests, achievements, narrative

- **Daily quests** (3 slots, self-reported via training log entries, no video): "Close 3 sets today" (30 XP), "2 sets at ≥ 80% of your personal max" (40 XP), "Hold a close for ≥ 5 s" (40 XP).
- **Weekly quests** (1 slot, verified attempt only): "Master 2 new nodes" (150 XP), "Beat your reps record" (100 XP), "Hold 30 s in total at one level" (100 XP), "Do 5 negatives at 30 kg" (150 XP, requires B3-I).
- **Achievements:** "First closed expander", "1000 reps", "Grip strength 50 kg", "Marathoner" (100+ reps in one set), "Blacksmith" (10 nodes), "Iron endurance" (30 s hold).
- **Narrative:** light wrapper only — rank titles, themed quest/season/achievement texts. No story campaign or dialogue in the MVP.

## 8. Records

**Training log** (no video): type, load, reps or seconds. Feeds daily quests and stats; no nodes, stars, or leaderboards.

**Attempt** (video): discipline `strength`, `reps`, `hold`, or `negative_quest`.
1. Parameters: expander type, load (catalog or free input), declared value (reps / seconds / number of negatives).
2. The app issues a 4-character code (unambiguous alphabet, ~1M combinations), valid for 30 minutes, single use.
3. Recording inside the app: 3–5 s close-up of the expander marking, then the set. Code and timer are burned into the video as an overlay. One attempt = one set, up to 5 min.
4. Publication consent: the video may be published if the attempt reaches a top-10; without consent the attempt does not participate in leaderboards.
5. Processing → status → push notification.

**Video quality:** 720p, 30 fps, H.264 + AAC. A 30-second attempt is ~20 MB.

**Monthly quota (free tier):** 2 video attempts per calendar month.
- Counted: accepted, under review, and rejected by a moderator for a rule violation.
- Not counted: training logs, attempts auto-rejected for technical reasons, extra video added to an attempt under review, manual review requests.
- Resets on the 1st of the calendar month (user's local time); unused attempts do not roll over.
- A subscription will raise the quota; tiers and amounts are TBD (see Monetization).

No spoken code and no external file upload in the MVP.

## 9. Verification and statuses

| Status | Condition | Leaderboards | Profile |
|---|---|---|---|
| Verified | automated checks + manual review | shown | shown |
| Accepted | automated checks passed, no manual review | shown | shown |
| Under review (suspicious) | soft signals from automated checks or a report | not shown | shown with reason |
| Rejected | hard rule violation or reviewer decision | not shown | own history only, with reason |

**Auto-reject (hard rules only):** invalid, reused, or expired code; file duplicate (sha256) or near-duplicate (perceptual hash); splice / missing audio / missing overlay; video not from an app session; declared hold longer than the video; duration over 5 minutes.

**Automated checks (MVP).**
- Hard checks: the rules above; video and audio streams present; overlay code readable (OCR) and matches the issued code.
- Soft signals → Under review instead of auto-accept: missing camera metadata, unreadable expander marking, quiet audio, duration near the limit, other borderline anomalies.
- Semantic video analysis is not part of the MVP (see Phase 2).

**Phase 2 — AI triage.** A separate worker checks expander presence and type, closure events vs declared reps / hold time; it is trained on labels collected from manual reviews. It adds another automated check: an "uncertain" verdict leads to Under review, never to an auto-reject.

**Manual review.**
- Every attempt that lands in a top-10 is queued automatically (SLA 48 h). Until a decision it is displayed as Accepted; approval → Verified; rejection → Rejected.
- Reviewers: moderators or trusted users (character level ≥ 10, no rejected attempts in 90 days, completed briefing). Decisions are logged.
- Under review: the user gets the reason and may add a video or request manual review. Reminders on day 3 and day 6; no reaction within 7 days → auto-reject. Approval → Verified.

**Challenges.** Attempts that have been in a top-10 are published in the Hall of Fame feed. 3 distinct challenges → manual review within 72 h; the record stays in the leaderboard marked "Challenged". Upheld → Rejected; dismissed → stays Verified. Limits: 3 active challenges per user; if < 30% of a user's resolved challenges are upheld, challenging is blocked for 30 days.

**Video retention.**

| Category | Original kept | What remains after deletion |
|---|---|---|
| Rejected (auto or moderator) | 30 days after the decision (appeal window) | metadata, reason |
| Under review | until the decision | — |
| Accepted (not top-10) | 90 days after acceptance | metric, status, thumbnail |
| Verified | indefinitely while the record is on leaderboards / in the profile | everything |
| Top-10 previews | while the record is verified | — |
| Account deleted | everything within 30 days | — |

- A record whose original has been archived stays on the leaderboard as Accepted, cannot become Verified, and cannot be challenged.
- A few days before deletion, a job checks whether the record is in a top-10; if so, the record is queued for manual review and kept.
- Top-10 previews are a separate 720p transcode (~5–10 MB), never the original.

**Hardware verification** (dynamometer / smart expander) — post-MVP, separate Verified source.

## 10. Leaderboards and seasons

| Board | Metric | Scope | Tie-break |
|---|---|---|---|
| ① Strength | max kg in a single close (hold ≥ 1 s) | one global board + type filter | longer hold → earlier date |
| ② Reps | max reps in one set | one board per level (40) | higher declared kg → earlier date |
| ③ Hold | max hold seconds | one board per level (40) | higher declared kg → earlier date |

- Top-100 per board/filter; top-10 with video previews. Only Accepted and Verified attempts; best entry per user. Empty level boards are hidden.
- **Filters:** world / country (region post-MVP), sex, age group (≤17, 18–29, 30–39, 40–49, 50–59, 60+), expander type. Defaults: world, all types, own sex and age group; toggle "all categories".
- **Seasons:** calendar quarters (3 months). The season board counts attempts accepted within the current season; all-time never resets. Season top-10 get cosmetic titles. Profile keeps the full history.
- **"Sum" board** — post-MVP (needs normalization of kg / reps / seconds). Until then only the non-competitive Power rating exists.

## 11. Screens (MVP)

Onboarding (sex, birth year, country, expanders, daily goal) · Home "Forge" (rank, streak, quests, buttons "Training" / "Attempt") · Level map (nodes, both routes, marks, stars) · Skill tree · Attempt flow (parameters → code → recording → processing → result) · Leaderboards (3 tabs, filters, level picker, "my place") · Profile (records, history with statuses, "under review" with actions, achievements) · Hall of Fame feed (top-10 + challenge) · Notifications.

## 12. Monetization — partially deferred

- **MVP:** the app is free. The free tier includes a monthly allowance of 2 video attempts (see Records). No payments in the MVP.
- **Subscription (planned, design TBD):** raises the monthly video-attempt quota and adds other features (to be designed later).
- **Fixed principles:** paid features never change physical metrics or grant the "Verified" status; training logs, quests, the skill tree, and reading all leaderboards remain free.

## 13. Platforms

- **MVP:** iOS.
- **Next:** Android. The tech stack is chosen later and must not require a rewrite for Android.

## 14. Data model (entities)

`User` (profile, sex, birth year, country, XP, level, rank, streak, role) · `Attempt` (discipline, type, kg, level, declared value, status, reason, season, 7-day deadline, quota_consumed) · `Video` (storage key, sha256, perceptual hash, metadata, overlay, delete_after) · `VerificationCode` · `AutomatedCheck` (stage, verdict, confidence, features) · `ManualReview` · `Challenge` · `TrainingLog` · `NodeMastery` (level, mark, when each route was met; cache derived from accepted attempts) · `UserSkill` · `Quest` / `UserQuest` · `Achievement` / `UserAchievement` · `LeaderboardEntry` (materialized view: board, level, value, tie-break, season) · `Season`.

## 15. MVP scope

**In:** 40-node ladder, two routes, marks, stars, 8 skills × 3 ranks, hybrid at level 5, XP / levels / ranks, daily and weekly quests, achievements, streak, training log, in-app 720p recording with overlay, free quota of 2 video attempts per month, hard automated checks + soft signals, manual review of top-10, video retention policy, 3 leaderboards with filters, seasons, Hall of Fame with challenges, profile, notifications, iOS app.

**Out:** AI triage (phase 2), negatives as a category, "sum" board, guilds, hardware verification, spoken code, external file uploads, Android, subscriptions / in-app purchases and quota upgrades, full device catalog, story campaign, monetization.

## 16. Open items and tunable constants

- Technical baseline: [architecture.md](architecture.md); delivery plan is a separate document.
- Legal: parental consent for minors, GDPR / video storage, injury disclaimer.
- Declared loads above 200 kg (currently clamped to level 200).
- Calibration of constants: `t(P)`, XP values, skill percentages, quest XP, Power formula, season length, soft-signal thresholds.
- Device catalog contents.
- Subscription design: quota size after upgrade, other paid features (deferred).
- Phase 2: AI triage worker (trained on labels from manual reviews).
- Post-MVP: sum board, guilds, hardware verification, spoken code, external uploads, extended skill tiers (10 reserve points).

## 17. Decision log (deviations from the original summary)

1. Two layers: skills affect only the game layer and never verified metrics.
2. In-app recording only; one-time code is burned into the video overlay; no spoken code.
3. Node mark = route that first met the criterion; free flip between met routes; hybrid at character level 5.
4. Uniform ladder 5–200 kg with a 5 kg step (40 levels).
5. "Not below" (≥) rule for all level requirements; leaderboards still keyed by exact level.
6. Subscription does not grant "Verified"; it raises the monthly video-attempt quota; subscription design deferred.
7. "Sum" board and negatives as a category postponed; negatives are quests only.
8. iOS first, Android later.
9. Free tier: 2 video attempts per calendar month; training logs are not limited.
10. Video recorded in the app at 720p by default.
11. Video retention: rejected 30 days, accepted 90 days, verified indefinitely; archived records stay Accepted.
12. AI triage moved to phase 2; the MVP uses hard checks, soft signals, and manual review of top-10.
13. Hosting baseline: Fly.io (API, worker, Managed Postgres), Upstash Redis, Cloudflare R2 for video — see [architecture.md](architecture.md).
