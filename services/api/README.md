# @swap/api

Backend for SWAP: listings with AI valuation, explicit wants, matching v2 (ranked options), offers with
first-to-confirm-wins, handover codes, notifications outbox. Fastify + Kysely + SQLite (better-sqlite3), Zod on every input.

## Run

```bash
pnpm -C services install        # pnpm 12 on this machine needs: --pm-on-fail=ignore (workspace pins pnpm@10.23.0)
cp services/api/.env.example services/api/.env   # optional; defaults work
pnpm -C services --filter @swap/api start        # http://127.0.0.1:8787, SQLite in ./data, uploads in ./uploads
pnpm -C services --filter @swap/api test
pnpm -C services --filter @swap/api typecheck
```

Env vars: see `.env.example` (all optional). The valuation provider is chosen in one place,
`src/valuation/index.ts` (`createValuationProvider`). Only `mock` exists; `verifier` throws until wired.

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
  draft --> submitted: submit (needs >=1 media)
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
- Option = simple cycle, length 2..5, each person once. Per trader: all 2-cycles through their listings; only if none (or `MATCH_ALWAYS_INCLUDE_LONGER=true`), cycles of length 3..5.
- Ranking: shorter loop; then fully-estimated before partly-unestimated, then smaller max gap across legs (rounded to 1e-6); then better rank of the item the trader receives; then listing-id order. Capped at `MATCH_MAX_OPTIONS` (20).
- Deterministic (no clock/random); a deterministic search budget bounds work. Global pass = deduplicated union over all traders; it runs on publish, on wants change, on `POST /me/offers/refresh` and every `MATCH_INTERVAL_MS`.
- Offers: an item may be in several open offers but only one confirmed one. Confirm path: first statement is a conditional UPDATE (takes the SQLite write lock), items are reserved with compare-and-set, losers are canceled in the same transaction.

## Decisions to know

- Wants are per listing (a trader may own several items). A person can only be in one confirmed offer at a time (others touching them are canceled).
- Valuation job: in-process, retried with backoff, timeout, result validated with Zod; permanent failure returns the listing to `draft` + `valuation_failed` notification.
- Estimates are always `isEstimate: true` with confidence; no guarantee or "money saved" fields exist. Purchase price, valuation reasoning and sources are owner-only. Seeded/test traders would carry `isTest` (flag exists, surfaced on offers).
- Postgres: only the SQLite dialect exists (`migrations/sqlite/`, `createDb`). The swap is a Kysely dialect plus a `migrations/postgres/` folder, not zero work (notifications id, async transactions are already used).

## TODO (not built)

SSE stream for notifications (the outbox table and `GET /me/notifications` exist), rate limiting of uploads/verification, seed script for the 14-person community,
`openapi.yaml`, handover "report a problem"/dispute, APNs sender (`PushSink` seam in `context.ts`, `dispatchPush` in `services/notifications.ts`), real `verifier` provider.
