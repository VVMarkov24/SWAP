# @swap/api

Backend for SWAP: listings with AI valuation, explicit wants, matching v2 (ranked options), offers with
first-to-confirm-wins, handover codes, notifications outbox. Fastify + Kysely + SQLite (better-sqlite3), Zod on every input.

## Run locally

Use Node 22 or newer and the pnpm version pinned in `services/package.json`.

```bash
pnpm -C services install
pnpm -C services demo
pnpm -C services --filter @swap/api start
pnpm -C services test
pnpm -C services typecheck
```

The API defaults to `http://127.0.0.1:8787` with SQLite and local uploads. The demo uses an isolated temporary store and synthetic listings. It exercises 14 traders, approval notifications, multiple pair offers, longer loops, a losing competing offer and code-confirmed meetup. Mock estimates are generated offline. In the iOS simulator, choose **Join a marketplace** and enter `http://localhost:8787`. Use an HTTPS endpoint for a physical device.

### Live verification

1. Copy `services/api/.env.example` to `services/api/.env`.
2. Set `VALUATION_PROVIDER=verifier` and supply `ANTHROPIC_API_KEY` through the server environment or the ignored `.env`.
3. Install FFmpeg and put it on `PATH` or set `VERIFIER_FFMPEG_PATH` in the API environment for server-side frame extraction. Clients can upload still frames linked to the video as a fallback when FFmpeg is unavailable.
4. Start the API and submit a listing with a description and a video. Provide clear photos when useful. Record brand, model, usage time, purchase price and defects when known. The verifier can ask for more detail if the evidence is insufficient.

The verifier combines media and the seller's details, searches for recent product prices, estimates a used-value range, and can suggest revised listing text. An owner notification appears in `GET /me/notifications`. The listing is visible and eligible for matching only after the owner approves the estimate. Sources and valuation reasoning are visible to the owner.

### Durable account foundation

SQLite migration `0003_accounts` adds an account row for an existing device trader and a unique `(issuer, subject)` identity mapping. Linking is an internal service operation that accepts only server-verified identity claims; there is no public account or password endpoint yet. Existing device tokens, listings, wants, offers, and trader IDs remain unchanged. No identity provider is configured, and no login provider dependency is included.

### Estimate reports and admin review

An authenticated trader can report an inaccurate visible estimate with `POST /listings/:id/valuation-reports` and `{ "reason": "...", "suggestedAmount": 120 }` (`suggestedAmount` is optional and uses the listing's currency). The report is private and idempotent per reporter and approved valuation. The API coalesces reports for the same listing version into one cache-bypassing verifier run on the original listing evidence; report prose is never sent to the verifier. Admin review produces `plausible`, `not_supported`, or `inconclusive` and never edits the listing or estimate. Evidence-backed outcomes require `VALUATION_PROVIDER=verifier`; mock mode is offline and will yield an inconclusive review.

Configure `SWAP_ADMIN_TRADER_IDS` as comma-separated trader IDs (see `.env.example`). Admins can read `GET /admin/valuation-reports`; each assessed report generates a `valuation_report_reviewed` notification. The environment setting is read at API startup. Report submissions are limited by `RATE_LIMIT_VALUATION_REPORTS_PER_MIN` per trader.

## Endpoints (all but the first two need `Authorization: Bearer <token>`)

`GET /health`, `POST /auth/device` (anonymous token, shown once) | `GET/PATCH /me`, `GET /me/notifications?after=&limit=&unread=`,
`POST /me/notifications/read` | `POST /listings`, `GET /listings` (browse published, others'), `GET /me/listings`, `GET/PATCH /listings/:id`,
`POST /listings/:id/media` (multipart: optional fields `kind`, `sourceVideoId`, `atSeconds` BEFORE the file), `DELETE /listings/:id/media/:mediaId`,
`GET /media/:id`, `POST /listings/:id/{submit,approve,reject,withdraw}`, `GET/PUT /listings/:id/wants` |
`GET /me/offers?status=`, `POST /me/offers/refresh`, `GET /offers/:id`, `POST /offers/:id/{accept,decline,cancel}`,
`PUT /offers/:id/handover`, `POST /offers/:id/handover/receive`.
Errors: `{ "error": { "code", "message", "details?" }, "requestId" }`.

## State machines

```mermaid
stateDiagram-v2
  [*] --> draft
  draft --> submitted: submit with description and video in verifier mode
  submitted --> valuating: job picked up
  valuating --> awaiting_owner_approval: ok
  valuating --> needs_more_info
  valuating --> rejected
  valuating --> draft: provider failed after retries
  awaiting_owner_approval --> published: owner approves
  awaiting_owner_approval --> draft: owner rejects
  draft --> draft: edit/upload
  needs_more_info --> draft: edit/upload
  awaiting_owner_approval --> draft: edit/upload
  rejected --> draft: edit/upload
  published --> reserved: offer confirmed
  reserved --> published: offer canceled
  reserved --> swapped: handover complete
  published --> withdrawn
```

```mermaid
stateDiagram-v2
  [*] --> open
  open --> confirmed: all accepted (one transaction: reserve items, cancel every other open offer touching them or the people)
  open --> declined: any participant declines (only this offer)
  open --> expired
  open --> canceled: item withdrawn / like removed / another swap confirmed
  confirmed --> handover: meetup or delivery chosen
  confirmed --> canceled: participant cancels (nobody received yet)
  handover --> completed: every receiver entered their code
  handover --> canceled: participant cancels (nobody received yet)
```

## Matching v2 (exact rules, `src/matching/`)

- Nodes are published listings. Wants belong to the offered listing: edge A->B means "for A's item, its owner would take B's item" (explicit likes only).
- Edge allowed only if owners differ and the value ranges are compatible: `either` (default) = ranges overlap OR midpoint gap |a-b|/max(a,b) <= 0.35
  (`VALUE_BAND_MODE` off|overlap|midpoint|either, `VALUE_BAND_TOLERANCE`). A listing with no estimate (or a different currency) skips the filter and ranks lower.
- Option = simple cycle, length 2..5, each person once. Per trader: all 2-cycles through their listings; only if there are no eligible pairs (or `MATCH_ALWAYS_INCLUDE_LONGER=true`), cycles of length 3..5. Previously declined cycles are ineligible.
- Ranking: shorter loop; then fully-estimated before partly-unestimated, then smaller max gap across legs (rounded to 1e-6); then better rank of the item the trader receives; then listing-id order. Capped at `MATCH_MAX_OPTIONS` (20).
- Deterministic (no clock/random); a deterministic search budget bounds work. A global pass combines options across traders on publish, wants updates, decline through the API and every `MATCH_INTERVAL_MS`. `POST /me/offers/refresh` searches from the caller’s listings. A longer loop found through one trader can be offered to every participant.
- Offers: an item may be in several open offers but only one confirmed one. Confirm path: first statement is a conditional UPDATE (takes the SQLite write lock), items are reserved with compare-and-set, losers are canceled in the same transaction.

## Decisions to know

- Wants are per listing (a trader may own several items). A person can only be in one confirmed offer at a time (others touching them are canceled).
- Valuation job: in-process, retried with backoff, timeout, result validated with Zod; permanent failure returns the listing to `draft` + `valuation_failed` notification.
- Estimates are always `isEstimate: true` with confidence; no guarantee or "money saved" fields exist. Purchase price, valuation reasoning and sources are owner-only. The demo marks each test trader with `isTest`, which is also surfaced on offers.
- Postgres: only the SQLite dialect exists (`migrations/sqlite/`, `createDb`). The swap is a Kysely dialect plus a `migrations/postgres/` folder, not zero work (notifications id, async transactions are already used).

## Integration status

The server uses device tokens and a pollable notification outbox. Signups, uploads and valuation submissions have per-process limits configured in `.env.example`. The iOS marketplace uses the same device tokens, notifications, and offers API. Push delivery, public deployment, and carrier booking are pending. The delivery method records a handover preference. Use meetup codes for the full handover demo.
