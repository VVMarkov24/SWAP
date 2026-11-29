# Courier trade path (C4)

All routes retain device-token authentication (`Authorization: Bearer ...`). Existing submit/approve,
listing wants, listing response fields, and offer endpoints retain their shapes. New fields/routes are additive.

## Account picks before listing

`GET /me/wants` → `{ "likes": ["listing UUID"], "request": "optional search text" }`.
`PUT /me/wants` accepts that same object; `request` defaults to `""`, maximum 50 distinct likes.
New picks must be another trader’s published item. Previously saved unavailable picks may be retained.
Picks persist for the account/trader without an offered listing and apply to all of its published items.
Explicit account picks override per-listing picks for future matching. Existing `/listings/:id/wants` clients
still work for accounts that have not adopted account picks. Account picks never fabricate reciprocal interest.
Repeating/reordering existing picks preserves an otherwise valid accepted invitation; removing its received
item cancels only that open invitation. Confirmed custody remains protected.

## Publish from photos

`POST /listings/:id/publish`, body `{}` (or empty body), returns HTTP 200 with the existing owner listing.
At least one photo is required; video, written description and owner estimate approval are optional.
Create still requires `title` (3–120 chars); category defaults to `other` and description defaults to empty.
Publication queues asynchronous automatic checking/valuation; the new `estimateStatus` field is
`pending`, `ready`, or `unavailable` on owner/public listing views. Existing `estimatedValue` stays nullable.
A pending listing is published and browsable, but queued/running checks for its current version temporarily
exclude it from matching and reservation. Safe terminal refusal/needs-more-info/provider failure makes the
estimate unavailable and removes this temporary gate; it does not demand owner approval. Deterministic
prohibited-item text is blocked synchronously; an asynchronous explicit safety rejection hides the listing
and cancels its open offers. Existing legacy submit/approve flows remain available.

## Home interest and actual proposals

`GET /me/interests` → `{ "items": [{ "listing": <existing ListingSummary>, "count": 2, "offerIds": ["UUID"] }] }`.
The listing belongs to the caller. Count is distinct other traders whose explicit picks include this item;
it does not reveal their identity/contact information and does not itself promise a feasible swap.
`offerIds` references actual unexpired open offers. Use existing `GET /me/offers?status=open` to render
ready, actionable proposals, including all other received items and courier eligibility.

## Private saved courier profile

`GET /me/courier-profile` → `{ "profile": null | { "contactName": "...", "phone": "...",
"pickupOffice": { "carrier": "...", "officeId": "...", "officeName": "..." } },
"pickupOffices": [<configured canonical office>] }`.
`PUT /me/courier-profile` accepts the profile object directly (no wrapper) and returns the same GET shape.
All three office fields must match a configured office; arbitrary/spoofed offices return
`pickup_office_unavailable` (409). Empty office list means custody is not configured.
Profiles are per-account private data. They are never included in peer listing/offer/interest responses.

Existing `PUT /offers/:id/delivery/consent` accepts its original full body, or just
`{ "termsVersion": "current version" }` to reuse the account profile. A full consent saves that profile
for later offers. Each offer still requires explicit consent to its current terms; saving a profile alone
never consents/accepts. Accepted offer contacts are frozen; editing a profile affects future consents only.
A missing saved profile returns `courier_profile_required` (409); unavailable offices/changed terms must
be corrected before consent. Operators retain existing private custody access.

## Matching, decisions and safety

Current delivery supports only configured 3–5 person custody loops. Two-person proposals and new meetups
remain off. A genuine staffed pilot still requires real operator IDs, hub/address/contact/hours, finite
canonical offices, fee cap/tariff and return procedure. Its `traderIds: []` permits all eligible traders;
a nonempty list remains an allowlist. Without a configured pilot no new offers are generated.
Explicit chosen edges bypass value-band exclusion; estimates only rank those choices. This does not add
or loosen Mystery candidate rules.

Global matching chooses a disjoint assignment by represented traders, then prefers 3-person loops at equal
coverage, then existing deterministic value/rank/ID order. Any accepted open invitation stays stable.
Unaccepted invitations may be replaced when a better feasible assignment appears. Search has a work budget;
a deterministic greedy disjoint slate is the fallback after budget exhaustion or more than 200 candidate
cycles. Both creation and reservation recheck availability under SQLite’s write lock. Existing overlapping
open rows are reconciled; active custody is not canceled by matching. One current open offer per item and
trader is enforced even across processes. Marketplace mutations coalesce for 25 ms, including writes during
an in-flight run; the configured 60-second periodic sweep remains the recovery backstop.

`POST /offers/:id/cancel` now permits an active custody offer only before any inbound label/parcel movement.
Only the canceling account receives a 24-hour matching cooldown. `delivery.canCancel` reflects this safe
pre-label state. Once labels exist, cancellation cannot release reservations; use existing operator return/
recovery events, preserving partial-return protection and the all-parcel inspection/release barrier.

## Explicit offline simulation

`SWAP_DEMO_COURIER=true` is accepted only with explicit `NODE_ENV=development` or `test`; it is rejected for
production, staging or an unset environment and cannot override `SWAP_CUSTODY_PILOT`. Its hub/offices,
fees, tracking and operator evidence are clearly synthetic; admin authorization is still required.
Run `cd services/api && npx tsx src/demo.ts` for an isolated scratch database that goes from pre-listing
picks/photo publication through actual consent/fee/intake/inspection/release/dispatch/delivery/acknowledgement
state transitions to a completed three-person offer. It calls no external carrier or paid provider.
