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

The API defaults to `http://127.0.0.1:8787` with SQLite and local uploads. The demo uses an isolated temporary store and synthetic listings. It completes one three-person courier loop from account picks and photo publication through consent, fee waivers, intake, inspection, release, dispatch, delivery and recipient acknowledgement; every operator event is clearly synthetic. Mock estimates are generated offline. In the iOS simulator, choose **Join a marketplace** and enter `http://localhost:8787`. Use an HTTPS endpoint for a physical device.

### Live verification

1. Copy `services/api/.env.example` to `services/api/.env`.
2. Set `VALUATION_PROVIDER=verifier` and supply `ANTHROPIC_API_KEY` through the server environment or the ignored `.env`.
3. Install FFmpeg and put it on `PATH` or set `VERIFIER_FFMPEG_PATH` in the API environment for server-side frame extraction. Clients can upload still frames linked to the video as a fallback when FFmpeg is unavailable.
4. Start the API and submit a listing with a description and a video. Provide clear photos when useful. Record brand, model, usage time, purchase price and defects when known. The verifier can ask for more detail if the evidence is insufficient.

The verifier combines media and the seller's details, searches for recent product prices, estimates a used-value range, and can suggest revised listing text. An owner notification appears in `GET /me/notifications`. Existing submit/approve clients keep their approval flow. New clients may use `POST /listings/:id/publish` after uploading a photo: publication is immediate and valuation asynchronous, with no owner estimate approval. Current automatic checks temporarily gate matching; terminal unavailable estimates do not require extra owner work. See `docs/api-changes.md` for the additive API contract. Sources and valuation reasoning are visible to the owner.

### Durable account foundation

SQLite migration `0003_accounts` adds an account row for an existing device trader and a unique `(issuer, subject)` identity mapping. Linking is an internal service operation that accepts only server-verified identity claims; there is no public account or password endpoint yet. Existing device tokens, listings, wants, offers, and trader IDs remain unchanged. No identity provider is configured, and no login provider dependency is included.

### Estimate reports and admin review

An authenticated trader can report an inaccurate visible estimate with `POST /listings/:id/valuation-reports` and `{ "reason": "...", "suggestedAmount": 120 }` (`suggestedAmount` is optional and uses the listing's currency). The report is private and idempotent per reporter and approved valuation. The API coalesces reports for the same listing version into one cache-bypassing verifier run on the original listing evidence; report prose is never sent to the verifier. Admin review produces `plausible`, `not_supported`, or `inconclusive` and never edits the listing or estimate. Evidence-backed outcomes require `VALUATION_PROVIDER=verifier`; mock mode is offline and will yield an inconclusive review.

Configure `SWAP_ADMIN_TRADER_IDS` as comma-separated trader IDs (see `.env.example`). Admins can read `GET /admin/valuation-reports`; each assessed report generates a `valuation_report_reviewed` notification. The environment setting is read at API startup. Report submissions are limited by `RATE_LIMIT_VALUATION_REPORTS_PER_MIN` per trader.

## Endpoints (all but the first two need `Authorization: Bearer <token>`)

`GET /health`, `POST /auth/device` (anonymous token, shown once) | `GET/PATCH /me`, `GET /me/notifications?after=&limit=&unread=`,
`POST /me/notifications/read` | `POST /listings`, `GET /listings` (browse published, others'), `GET /me/listings`, `GET/PATCH /listings/:id`,
`POST /listings/:id/media` (multipart: optional fields `kind`, `sourceVideoId`, `atSeconds` BEFORE the file), `DELETE /listings/:id/media/:mediaId`,
`GET /media/:id`, `POST /listings/:id/{publish,submit,approve,reject,withdraw}`, `GET/PUT /listings/:id/wants` |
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


## Staffed courier custody pilot (disabled by default)

Two-person acceptance is blocked: the carrier has not confirmed paired return together with Open/Test. New meetup and placeholder-delivery handovers are blocked too. Already arranged legacy handovers retain their existing receipt-code completion. Unarranged historical confirmed offers may cancel safely. No carrier API is called by this pilot and no API operation buys postage, creates a carrier label, takes payment, or guarantees carrier acceptance.

For an actual staffed three-to-five-person pilot, provision a separate `SWAP_OPERATOR_API_KEY` (32–256 characters), set `SWAP_OPERATOR_TRADER_ID` to its operator account ID, allowlist that ID in `SWAP_ADMIN_TRADER_IDS`, and set `SWAP_CUSTODY_PILOT` to a JSON object validated by `custodyPilotSchema` in `src/config.ts`. Missing configuration leaves the pilot unavailable. Required configuration:

- `staffed: true`, `traderIds`: an allowlist of pilot traders (at least three).
- `version`: immutable consent version; `custodian`: the actual entitled custodian; `hubName`, `hubAddress`, `operatingHours`, and `contact`: real operating details.
- `fees`: a **final fixed per-person tariff**, including inspection, inbound and onward delivery, and worst-case failed-intake returns; `feeCap: {amount,currency}`: the final maximum per person in an uppercase currency. Operator must fund any excess rather than silently increase the agreed price. Do not activate without a genuine contractual tariff/cap and return entitlement. This API does not process money.
- `returnProcedure`: real no-show, loss, damage, inspection-failure, post-dispatch recovery, refund/waiver and return procedure, naming who pays and who investigates. No claim of automatic reversal or guaranteed recovery after dispatch.
- `intakeDeadlineHours` (1–168): deadline from the final acceptance for intake **and new outward dispatch**. A scheduler independent of matching/UI activity freezes unfulfilled intake/dispatch; individual commands enforce the deadline immediately. Parcels already all dispatched can finish delivery/acknowledgement after that deadline.
- `pickupOffices`: a non-empty, unique catalog of real pilot carrier offices, each `{carrier,officeId,officeName}`. Verify carrier service, package restrictions, operating hours and the hub's actual acceptance/return rights before adding an office. No free-text home addresses are collected or shared.

Changing any terms after consent blocks further acceptance of that offer; close/recreate it through the normal decline path and obtain fresh consents. Do not modify existing terms under the same version to resume a stalled offer. Disabling the pilot blocks new acceptance but keeps active deliveries visible and recoverable by configured operators. Maintain operator account access and staffing through every parcel's resolution.

### Participant contract

Every offer includes `delivery.mode` (`unavailable`, `custody_hub`, or `legacy`), `available`, optional plain-language `reason`, `canCancel`, and `consentedCount`. A custody offer also includes snapshotted `terms`, optimistic `version`, `phase`, `intakeDeadlineAt`, optional generic `issueReason`, and `you: {consented,pickupOffice?,giveParcel?,receiveParcel?,receiptAcknowledged,canAcknowledge}`. Fields not applicable to an unavailable/legacy offer are omitted.

`phase` is `awaiting_consent`, `collecting`, `released`, `returning`, `returned`, `exception`, or `completed`. Parcel status is `awaiting_label`, `inbound`, `received`, `passed`, `outbound`, `delivered`, `return_pending`, `returning`, `returned`, or `not_sent`. A participant sees only their own inbound/return instructions and their own incoming outward tracking. Other traders' contacts and inbound/return tracking are private.

- `PUT /offers/:id/delivery/consent`: `{termsVersion,pickupOffice:{carrier,officeId,officeName},contactName,phone}`. Consent must select an exact configured office. Contact details are for operators, never other participants. Consent can be updated before acceptance; acceptance locks it.
- `POST /offers/:id/accept`: existing endpoint. The caller must have consented; final acceptance requires every consent and atomically reserves every listing before custody intake starts.
- `POST /offers/:id/delivery/acknowledge` with `{}`: acknowledge receipt in expected condition, only after the operator records the caller's incoming parcel physically delivered. All operator delivery records **and** recipient acknowledgements are required for completion and `swapped` listings.
- `POST /offers/:id/delivery/problem`: `{message}`. Active-delivery reports atomically freeze release/remaining dispatch and require operator recovery. Post-completion reports remain audited support cases without automatic reversal. Private report text is not exposed to other participants.

A custody reservation cannot be freed through cancel, withdrawal or receipt-code endpoints. Failed intake/no-show holds all listings until every parcel is physically returned with real tracking or an operator explicitly attests it was never sent. Already outbound parcels require physically verified recovery to hub custody first. No-show deadlines never infer receipt, successful inspection, return, or permission to republish an in-flight listing.

### Manual operator contract

Use the separately provisioned `SWAP_OPERATOR_API_KEY` as the bearer credential. Its `SWAP_OPERATOR_TRADER_ID` must be allowlisted in `SWAP_ADMIN_TRADER_IDS`; ordinary device tokens and the moderation credential cannot operate custody. `GET /admin/offers/:id/delivery` returns private consent contacts, listing descriptions/declared defects/media, participant/listing routing, parcel states, optimistic version and append-only evidence. `POST /admin/offers/:id/delivery/events` accepts `{eventId:UUID,expectedVersion:Int,type,note,...}`; `note` must identify the real operator observation/carrier evidence. Save the event ID until success and retry the exact command on a lost response. A reused ID with different content is rejected; a stale version requires reload and review.

Operations are `fees_approved`, `inbound_label`, `received`, `passed`, `issue`, `release`, `outbound`, `delivered`, `recovered`, `return_label`, `returned`, and `not_sent`. Every parcel operation uses `traderId` of its original **giver**; labels/dispatch add real `{carrier,trackingNumber,instructions}`. Operator `fees_approved` additionally requires `payments:[{traderId,basis:"paid"|"waived",reference,amount,currency}]` for every participant, with actual payment evidence or explicit authorized waiver, exact currency, and amount within the consented per-person cap (waivers are zero). The record is an operator attestation, not proof generated by an integration. Do not issue an inbound label until real payment/waiver and carrier acceptance are verified.

Record `received` only after physical hub receipt and `passed` only after actual inspection against listing details/declared defects. `release` is transactional and requires every consent and passed parcel; it does not itself dispatch anything. Attach actual outward tracking with `outbound`; record `delivered` only from verified physical delivery evidence, then await participant acknowledgements. `issue` before any outward shipment starts tracked returns; after outward shipment it enters `exception`, blocks remaining dispatch, and requires actual recovery (`recovered`) of each outbound/delivered parcel before tracked returns can finish. `not_sent` is an accountable operator attestation that the parcel was never dispatched, including checking any already issued carrier label; an ambiguous or lost parcel must stay reserved. No event automatically resolves a lost parcel.

Consent contacts for declined/expired/canceled **open** offers are deleted atomically. At completed exchange or fully resolved returns, contact names/phones are scrubbed from the custody snapshot. The non-contact office/terms/status history, immutable fee/shipment evidence and private support reports remain for operational accountability; operators must avoid unnecessary personal information in immutable notes/reference fields and handle any legally required retention/deletion through an approved data process. Production activation still requires a real staffed custodian, verified carrier agreements, final tariff/return coverage, secure admin identity management, private media access after terminal status, and a documented retention/support policy; this feature flag is not a substitute for those arrangements.

## Trust, account deletion and service roles

- `DELETE /me`: empty body, authenticated. Returns **204** after deleting linked identities, device-token access, reusable profiles/preferences, reports, valuations, media and free-text listing content. Other traders' trade histories keep only referential account/item tombstones. Open proposals are canceled atomically. Confirmed/unshipped custody may cancel only when every parcel is still `awaiting_label` and nobody received anything.
- If any parcel may have moved, deletion is recorded and returns **202** `{status:"pending",statusUrl,message,support,offerIds}`. `GET /me` adds `deletionStatus:"pending"`. The account can only read its offers, request deletion again, or acknowledge/report/cancel an existing delivery. Unrelated profile/listing data is removed immediately; active item inspection evidence and frozen courier contacts remain only until the operator safely resolves delivery/returns. Reservations remain held.
- The deletion scheduler runs independently of matching, at least every `max(1000, JOB_POLL_MS)` milliseconds. Once no active delivery remains it deletes retained PII and revokes the token automatically. No time to finish a physical return is promised. Existing in-flight/unknown legacy handovers require operator resolution, never an automatic unlock.
- Save the returned relative `statusUrl` securely: unauthenticated GET returns only `{status:"pending"|"completed"}` with `Cache-Control: no-store`, allowing completion confirmation after token revocation. The random receipt is stored only as a hash and its route logging is disabled. A repeated authenticated DELETE rotates the receipt if it was lost. No email/push confirmation is claimed. Deletion receipts and referential tombstones contain no contact/name fields; AI budget ownership is replaced by a distinct random tombstone while totals remain intact.
- `POST /listings/:id/reports` and `POST /traders/:id/reports`: `{reason:string}` (trimmed, 1–2000 characters), **202** `{id,status:"received"}`; duplicate reports reuse their ID. Targets must be visible published content or have belonged to the reporter's proposal history, allowing reports after a block. Self-reports and undiscoverable targets return 404. Allegations are private and rate limited.
- `PUT /me/blocks/:traderId` (empty body) and `DELETE /me/blocks/:traderId`: **204**, idempotent. Blocks hide catalogue/detail/media in both directions, cancel affected **open** proposals, and exclude every shared future cycle, including non-adjacent members. Existing physical custody remains readable/resolvable. Unblocking affects only the caller's own block.
- Provision each service key from a cryptographically secure random generator (at least 32 random bytes, encoded), never a chosen password. The existing 32–256-character configuration and bearer contract are unchanged; service authentication uses bounded, constant-time comparison of equal-length credential bytes without applying the device-token hash function. Unequal lengths are rejected before comparison.
- `SWAP_ADMIN_API_KEY` grants only moderation/report routes: `GET /admin/reports?limit=50`, `GET /admin/valuation-reports`, `POST /admin/listings/:id/hide` `{hidden:boolean}`, and `POST /admin/traders/:id/suspend` `{suspended:boolean}`. Mutations return **204** and cancel affected open proposals, never active custody. Responses use IDs/report text rather than joining trader names/phones. Report text is user submitted; handle it as private.
- Custody uses the different `SWAP_OPERATOR_API_KEY` and operator ID described above. `GET /admin/media/:id` serves only active custody inspection media with this credential; operator delivery views use these URLs. A pending operator deletion keeps this narrow service workflow available to finish unresolved evidence/returns, while its ordinary token cannot create new marketplace activity. Replace/revoke the service credential through server configuration when staffing changes. Identical moderation/operator keys are rejected. `SWAP_ADMIN_TRADER_IDS` no longer authorizes any ordinary bearer token to admin HTTP routes: existing operator clients must migrate.
- `SWAP_TRUSTED_PROXIES` is empty by default, so forwarded headers cannot choose a signup-rate-limit key. Set up to 32 explicit proxy IPs or bounded CIDRs (IPv4 /8–32, IPv6 /32–128). Hop counts, aliases and trust-all are rejected. Forwarded chains are honored only from trusted peers; deploy limits remain per API process.
- Independent process-local rate windows limit admin and operator authentication before verification (`RATE_LIMIT_SERVICE_AUTH_PER_MIN`, default 120 per role/IP), public deletion status polling (`RATE_LIMIT_DELETION_RECEIPTS_PER_MIN`, 60/IP), account deletion requests (`RATE_LIMIT_ACCOUNT_DELETIONS_PER_MIN`, 6/trader), and media reads (`RATE_LIMIT_MEDIA_PER_MIN`, 60/trader or operator IP). Failed credentials and missing media consume their respective windows; limits return 429 with `Retry-After`. These windows do not share the signup, upload or report allowance.
- The default verifier provider uses SQLite `ai_spend` through its injectable `DailyLedger` seam. Atomic per-call worst-case reservations enforce owner/global UTC-day caps across processes and restarts, and settle/release exactly once. A crash leaves unknown charged exposure counted at the reserved maximum for its original day; do not reset it during that day. UTC rollover does not transfer late settlement to a new day. SQLite contention fails closed rather than blocking the event loop; configured job retries may retry it. Custom injected providers/ledgers are trusted test/integration seams, never selected by an HTTP request.
- Active custody evidence remains append-only. The migration permits deleting terminal custody evidence only for a persisted pending deletion request involving its participant or author; edits are still forbidden. Uploaded-file erasure uses a durable retry outbox, and revoked media URLs stop serving before physical unlink completes.

The service-auth and media routes declare executable `config.rateLimit` rules (scope, maximum requests per minute, and IP/trader caller key). Their `onRequest` hooks read and enforce those rules through the shared clock-aware counter; the configuration is not an analyzer-only label. Shared scopes retain the same cap across routes and reset at the injected clock's aligned minute. Missing required service policy or inconsistent shared-scope definitions fail closed. This uses Fastify's per-route policy shape recognized by CodeQL without changing dependencies or the existing HTTP/configuration contracts.
