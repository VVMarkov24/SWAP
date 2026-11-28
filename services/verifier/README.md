# @swap/verifier

AI verification and valuation for SWAP listings. Implements `ValuationProvider` from `@swap/contracts`.
The result goes to the trader, who must approve before the listing is published (the API owns that step).

```ts
import { createValuationProvider } from "@swap/verifier";
const verifier = createValuationProvider(process.env, { onRunComplete: (m) => saveSpend(m) });
const result = await verifier.valuate(submission, { signal }); // verifier.kind is "claude" or "mock"
```

- `ANTHROPIC_API_KEY` set: real pipeline. Unset: deterministic mock (no network, says "no AI was used", needs a purchase price).
- Resolves with `ok` / `needs_more_info` / `rejected` for content outcomes. Rejects with `VerifierUnavailableError` on transient failures (network, 429/5xx, deadline): retry later. Throws at construction on bad config (e.g. a model with no known price).
- CLI: `pnpm -C services --filter @swap/verifier valuate <submission.json>` (media paths relative to the JSON file).

## Pipeline

```mermaid
flowchart TD
  S[ListingSubmission] --> P{Deterministic pre-checks}
  P -->|hard-blocked text| R[rejected]
  P -->|no media / unreadable video or photos| N[needs_more_info]
  P --> M[Select <=8 photos + <=6 frames, downscale to 1280px JPEG, dedupe] --> C{Cache hit?}
  C -->|yes| OUT[ValuationResult]
  C --> A["(a) Vision: Sonnet 5.5, structured output, Zod, 1 repair"]
  A -->|prohibited/unsafe/non-physical| R
  A -->|refusal, invalid, mismatch, unidentifiable, bad photos| N
  A --> B["(b) Price: Sonnet 5.5 + web_search/web_fetch (max 3+3)"]
  B --> G[Grounding filter: URL returned by tools, quote on page, price in quote, same model, outlier drop]
  G --> V["(c) Deterministic valuation in code"]
  V -->|condition contradiction| N
  V -->|no price reference| N
  V --> D["(d) Polish: Haiku 5.5 + no-new-facts check"] --> OUT
```

(c) is plain code (`src/valuation.ts`): reference = grounded new price (or the seller's purchase price, low confidence) x category depreciation by age x used-market factor x condition (the worse of grade and defects) clamped to the new price; the range widens for low confidence, unknown age, price spread and volatile categories. Category parameters in `src/categories.ts` are heuristics, not market data.

## Models and cost (estimates, not measured live)

| Pass | Model | Typical tokens | Typical cost |
|---|---|---|---|
| (a) vision | `claude-sonnet-5-5`, effort medium | ~15k in (10 images x ~1.5k), ~3k out | ~$0.06 |
| (b) price | `claude-sonnet-5-5`, effort medium | ~40k in, ~1.5k out, 2-3 searches | ~$0.12-$0.13 |
| (d) polish / repair | `claude-haiku-5-5`, effort low | ~1k in, ~0.3k out | ~$0.0003 |

Typical token-based total is about $0.155 per valuation, then $0.01 per web search (2-3 searches brings the estimate to roughly $0.18-$0.19). Latency has not been measured live. The first two stages run sequentially and use the faster Sonnet 5.5 for vision; Haiku 5.5 remains the fast repair/polish model. Hard caps: $1.00/valuation, $3/owner/day, $50/day (in-memory). List prices checked 2026-11-28: [Sonnet 5.5](https://platform.claude.com/docs/en/models/sonnet-5-5/overview), [Haiku 5.5](https://platform.claude.com/docs/en/models/haiku-5-5/overview), and [Anthropic pricing](https://platform.claude.com/docs/en/about-claude/pricing). Estimates use published base input/output rates; first-run cache writes can raise prompt input costs (5-minute writes are 1.25x input), while cache reads lower them. Haiku input is $0.10/MTok through 100k prompt tokens and $0.50/MTok above that. Web search is $10/1k. Derivation: image tokens ~ w*h/784; search input assumes results are re-read across server iterations.

Legacy `claude-opus-*` model values are accepted for compatibility but mapped at config load: vision and search use Sonnet 5.5; light work uses Haiku 5.5. No Opus model id is sent to the provider.

The basic `web_search_20250305` / `web_fetch_20250910` tools are used on purpose: the grounding filter needs the raw page text in the response, which dynamic filtering (`_20260209+`) routes through code execution.

## Guardrails

- Seller text and web pages are untrusted data: seller fields go to the model as escaped JSON in `<seller_submission>` (cannot close the tag); `ownerId`/`listingId` are never sent; injection patterns are flagged and cap confidence at medium. Seller free text cannot reach the valuation arithmetic.
- Never invents a price or source: offers whose URL, quote or number can't be checked against tool results are dropped; no reference price -> `needs_more_info`. Every number in `reasoning` comes from code; it always says the estimate is not a guarantee.
- Seller-declared defects remain in `detectedDefects`. Only a matching normalized full description merges with a visual observation, and the more severe assessment is kept. Similar words alone do not remove a separate disclosure.
- Budgets fail closed (unknown model price -> config error). Worst-case costs are reserved before provider calls, including concurrent requests. Failed attempted calls are recorded as worst-case exposure; the provider client does not hide retries from that budget. Per-call timeouts + overall deadline + caller `AbortSignal`. Kill switch `VERIFIER_DISABLED=1`.
- Media: local paths must resolve inside `VERIFIER_MEDIA_ROOT`; https only from allow-listed hosts, no redirects, 20 MB cap, decompression-bomb pixel limit.
- Cache: identical submission + image hashes for 6 h; the key includes `ownerId`, so nothing crosses tenants. Logs carry hashed ids, counts, cost and timings only (no seller text, URLs or model text).

## Video

Install FFmpeg on the server or set `VERIFIER_FFMPEG_PATH` to its executable. The verifier samples MP4, MOV and WebM files within the configured media root. It extracts up to four frames per video and six across the listing, with a 180-second video limit by default. When FFmpeg is unavailable, linked `video_frame` uploads can supply evidence. The valuation states when it relied on those client-provided frames.

The optional local decoder test uses the same installed binary through `VERIFIER_TEST_FFMPEG_PATH`:

```sh
VERIFIER_TEST_FFMPEG_PATH="$(command -v ffmpeg)" pnpm -C services --filter @swap/verifier test -- test/video.test.ts
```

## Limitations / TODO

- No live run is represented by the offline replay suite. Its model responses are hand-authored in the API response shape. Live API response handling, pricing, and output quality remain unverified.
- Ledger and cache are in-memory; multi-instance needs shared storage.
- No FX feed: only EUR and BGN (fixed 1.95583) convert; other currencies are dropped.
- Templates (reasoning, questions) are English only; model-written questions follow the seller's locale.
- Pending: Swift keyframe helper, refusal fallback configuration (refusals currently fail closed to manual review), streaming, persisted cost records, and broader end-to-end eval coverage. Offline fixtures cover paused search turns, provider tool errors, and grounded EUR/BGN price evidence; they do not establish live-provider behavior.
