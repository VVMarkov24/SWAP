# Testing

| Layer | What | Count | Command |
|---|---|---|---|
| Engine and store | `SwapCoreTests` (Swift Testing) | **71** | `make test-core` |
| On-device AI | `IntelligenceEvals.swift` fixtures (DEBUG) | **52** | Small macOS runner, see [ai-evals.md › How to run](ai-evals.md#how-to-run) |
| UI, end to end | `SwapUITests/SwapFlowTests.swift` | **6** | `make test-ui` |
| Build | Unsigned simulator build | — | `make build` |

GitHub Actions runs the service typechecks plus API and verifier tests on Ubuntu, and `make test-core` plus `make eval-ai` on GitHub's standard `xcode-27` runner for every pull request and push to `main`; the AI fixture compiler needs an SDK API not present in Xcode 26. Contracts currently has no test script, so CI typechecks it. CI does not build the iOS app or run UI tests because hosted simulator availability is not guaranteed. Locally, `make build` defaults to the installed **iPhone 17 Pro** simulator; override it with `make build SIMULATOR="Device Name"`. `make test-ui` remains a local simulator check.

## UI flows

| Test | Covers |
|---|---|
| `testHappyPath` | Onboard → pick the skateboard → offer a mouse → 5-person loop → accept → handover code → "Swapped." → Activity |
| `testDeclinePath` | A test participant (Viktor) declines and the proposal is cancelled honestly |
| `testUserDeclines` | The user declines and the items are released |
| `testNoMatchThenUnblock` | No-match state → "Add & search again" opens a loop |
| `testPhotoDraft` | The photo-draft path degrades to manual entry when Vision returns nothing |
| `testRingFrames` | Cycle-ring animation frames render |

The happy path also passes in dark mode.

## What the engine tests guarantee

- Every example in the product brief (A–D) gives the expected result, including **no match** when none exists.
- No item or participant appears in two live proposals.
- Decline, expiry, withdrawal and un-picking cancel the proposal and release its items.
- Accepting twice is harmless.
- Expiry can't be bypassed and is saved even when a call throws.
- Handover codes lock after 5 wrong attempts.
- A corrupt save file is backed up, never wiped.
- Results are deterministic.

## Manual checks still open

- [ ] Run on a real iPhone, including Vision photo drafting and the on-device model
- [ ] VoiceOver traversal of every screen
- [ ] Fresh screenshots at accessibility text sizes and with Reduce Motion on
- [ ] iPad and landscape layouts
