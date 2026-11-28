<div align="center">

<img src="docs/assets/banner.jpg" alt="swap — Get what you want. Give what you don't." width="100%">

# swap

**Get what you want. Give what you don't. Spend nothing on the exchange.**

SWAP finds trades between several people, so you can swap what you have for what you want<br>
without a direct match and without paying anyone.

[![CI](https://github.com/VVMarkov24/SWAP/actions/workflows/ci.yml/badge.svg)](https://github.com/VVMarkov24/SWAP/actions/workflows/ci.yml)
![iOS 26+](https://img.shields.io/badge/iOS-26%2B-0B3D2E?logo=apple&logoColor=white)
![Swift 6](https://img.shields.io/badge/Swift-6-157A5C?logo=swift&logoColor=white)
![SwiftUI](https://img.shields.io/badge/UI-SwiftUI%20%C2%B7%20Liquid%20Glass-2FB383)
![On-device AI](https://img.shields.io/badge/AI-on--device-9EE8C8?labelColor=0B3D2E)
[![License: MIT](https://img.shields.io/badge/License-MIT-0B3D2E.svg)](LICENSE)

[**Overview**](docs/overview.md) · [**Demo script**](docs/demo-script.md) · [**Architecture**](docs/architecture.md) · [**Matching engine**](docs/matching-engine.md) · [**Docs**](docs/README.md)

<sub>Built at <b>LiberHack 2026</b> · Burgas · 27–29 November 2026 · Team <b>CLAUDEX</b></sub>

</div>

---

## The problem

Bartering needs a **double coincidence of wants**: I want your item *and* you want mine. Most swaps die at that point. In a bigger group, a chain of swaps often *would* work — A gives to B, B gives to C, C gives back to A — but nobody can coordinate that by hand.

## How SWAP solves it

```mermaid
flowchart LR
    A(["🎧 Alex<br/>has headphones"]) -- headphones --> M(["📷 Maria<br/>has a camera"])
    M -- camera --> V(["⌨️ Velin<br/>has a keyboard"])
    V -- keyboard --> A
```

Nobody here can swap directly. SWAP finds the loop, everyone accepts, and each person walks away with something they wanted.

1. **Offer one item.** Snap a photo; on-device AI drafts the listing, you confirm the facts.
2. **Mark what you'd take.** Tap "I'd take this" on real listings, or describe it in plain words.
3. **Find my swap.** An exact solver finds loops of 2–5 people where everyone gets something they picked.
4. **Everyone decides.** Nothing is reserved until *every* person in the loop accepts.
5. **Hand over.** Each receiver confirms with the giver's 4-digit code. **Swapped.**

## Screenshots

<table>
  <tr>
    <td align="center"><img src="docs/assets/screenshots/01-onboarding.png" width="190"><br><sub>Onboarding</sub></td>
    <td align="center"><img src="docs/assets/screenshots/02-discover.png" width="190"><br><sub>Discover</sub></td>
    <td align="center"><img src="docs/assets/screenshots/05-wants-ai-suggestions.png" width="190"><br><sub>Wants · AI suggestions</sub></td>
    <td align="center"><img src="docs/assets/screenshots/06-swaps-proposal-cycle-ring.png" width="190"><br><sub>5-person loop</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/assets/screenshots/07-swaps-handover-code.png" width="190"><br><sub>Handover code</sub></td>
    <td align="center"><img src="docs/assets/screenshots/08-completed.png" width="190"><br><sub>Swapped</sub></td>
    <td align="center"><img src="docs/assets/screenshots/09-no-match-unblockers.png" width="190"><br><sub>Honest no-match</sub></td>
    <td align="center"><img src="docs/assets/screenshots/dark-06-swaps-proposal.png" width="190"><br><sub>Dark mode</sub></td>
  </tr>
</table>

<sub>All 25 screens: [`docs/assets/screenshots`](docs/assets/screenshots)</sub>

## Features

| | |
|---|---|
| 🔁 **Multi-person matching** | Exact cycle packing for loops of up to 5 people. Maximises people matched, then ranking, then shorter loops. Deterministic. |
| ✅ **Real consent** | Match, accepted and completed are separate states. One decline, expiry or withdrawal cancels the loop and frees every item. |
| 🔐 **Verified handover** | 4-digit code per receiver, locked after 5 wrong tries. "Report a problem" at any point. |
| 🧠 **On-device AI** | Listing drafts from photos, plain-language wants mapped to real listings, "add this to open a loop" hints. No network, grounded, 8 s deadline, kill switch. |
| 🙅 **Honest by design** | No fake matches, no item promised twice, test participants always labelled, no CO₂ or money-saved claims. |
| ✨ **Native & accessible** | SwiftUI with iOS 26 Liquid Glass, dark mode, Dynamic Type, Reduce Motion, VoiceOver labels, haptics. |

## Quick start

**Requirements:** macOS with Xcode 26 or newer for the iOS app. The marketplace API also uses Node and pnpm.

```bash
git clone https://github.com/VVMarkov24/SWAP.git
cd SWAP
make open        # open in Xcode, then Run (⌘R) on an iPhone simulator
```

```bash
make test-core   # 71 engine tests, about a second
make build       # build the app for the simulator
make test-ui     # 6 end-to-end UI flows
```

> [!TIP]
> On a freshly booted simulator the on-device model needs about a minute to warm up — run one Wants search before demoing. Photo drafting needs a real iPhone (Vision is unavailable in the simulator).

Want to see the 5-person loop right away? Follow the **[2-minute demo script](docs/demo-script.md)**.

## Marketplace backend

The iOS app’s **Join a marketplace** flow connects to the shared API. In marketplace mode, **My item** handles media, verification, valuation review and owner approval. **Discover**, **Wants**, **Swaps**, and the Loop Line **Home** screen use server state.

```bash
pnpm -C services install
pnpm -C services demo                       # offline demo with 14 labelled test traders
pnpm -C services --filter @swap/api start   # http://127.0.0.1:8787
```

In the simulator, connect to `http://localhost:8787`. Physical devices need an HTTPS URL with a trusted certificate. Choose **Try the offline demo** for the built-in test community, or switch modes from its Profile screen. The local API defaults to mock valuations. For live vision and web pricing, configure the Anthropic key and FFmpeg in the [backend guide](services/api/README.md).

## Repository layout

```
.
├── ios/
│   ├── Swap.xcodeproj
│   ├── Swap/                    # the app
│   │   ├── App/                 # entry point, tabs, 1 s tick
│   │   ├── DesignSystem/        # Loop Line colors, matte cards, tactile buttons, and item stickers
│   │   ├── Features/            # offline demo screens and shared Loop Line map and ticket
│   │   ├── Intelligence/        # on-device AI for the demo
│   │   ├── Marketplace/         # HTTP client, models, Keychain session and state
│   │   └── MarketplaceUI/       # shared-marketplace views
│   ├── SwapUITests/             # end-to-end flows
│   └── Packages/SwapCore/       # models, matching engine, store, seed data + tests
├── services/
│   ├── api/                     # SQLite marketplace, offers, handover and notifications
│   ├── contracts/               # shared listing and valuation types
│   └── verifier/                # image and video evidence, web price research and valuation
├── docs/                        # product, architecture, design, testing, assets
├── .github/                     # CI, issue forms, PR template, CODEOWNERS, Dependabot
└── Makefile                     # make help
```

## Architecture at a glance

```mermaid
flowchart LR
    UI["SwiftUI features"] --> Store["SwapStore<br/>(@Observable)"]
    UI --> AI["SwapIntelligence"]
    AI -. read-only .-> Store
    Store --> Engine["MatchingEngine<br/>(pure, deterministic)"]
    Store <--> Disk[("versioned JSON")]
    AI --> FM[("Foundation Models · Vision")]
    Marketplace["Marketplace views"] --> HTTP["SWAP API"]
    HTTP --> Verifier["Vision, web prices and valuation"]
    HTTP --> SQL[("SQLite · listings, wants and offers")]
```

`SwapCore` has no UI, no AI and no network. The AI layer only reads; anything it suggests counts only after the user confirms. Details: [docs/architecture.md](docs/architecture.md).

## Quality

| Check | Result |
|---|---|
| Engine & store tests | **71 / 71** — incl. brute-force agreement and "never allocates twice" over 200 random seeds |
| AI evaluation fixtures | **52 / 52** — [results](docs/ai-evals.md) |
| End-to-end UI flows | **6 / 6** light, happy path also in dark |
| Code & security review | All findings fixed across several review rounds |

Not yet verified: a real iPhone, a VoiceOver walkthrough, iPad/landscape. See [docs/testing.md](docs/testing.md).

## Honesty rules

These are enforced in code and tests, and every pull request is checked against them.

- **No fake matches** — proposals come only from real listings and confirmed picks.
- **Match ≠ accepted ≠ completed.**
- **At most one confirmed swap per item or person.** The marketplace may show several competing proposals.
- **AI only suggests** — it never creates inventory or consents for anyone.
- **Test participants are always labelled**, and simulated responses say so.
- **No CO₂ or money-saved claims.**

> [!NOTE]
> The iOS demo runs on one device with a labelled community of 14 simulated test participants, so the full loop can be demoed alone. The matching itself is real: it runs on whatever you actually offer and pick. Sync between real devices is on the [roadmap](docs/roadmap.md).

## Roadmap

- [x] **v0.1** — native iOS app, exact matching, consent + handover lifecycle, on-device AI
- [ ] **v0.2 — SWAP Live**: browser companion for live swap sessions (join by QR, organiser console, presenter view)
- [ ] Device-to-device sync, several items per person, Bulgarian localisation, TestFlight

Full plan: [docs/roadmap.md](docs/roadmap.md) · [milestones](https://github.com/VVMarkov24/SWAP/milestones)

## Contributing

Issues and pull requests are welcome — please read [CONTRIBUTING.md](CONTRIBUTING.md) and the [Code of Conduct](CODE_OF_CONDUCT.md). Found a security problem? See [SECURITY.md](SECURITY.md).

## Team

Built by **Team CLAUDEX** for LiberHack 2026, Burgas.

| | |
|---|---|
| **Velin Markov** | [@VVMarkov24](https://github.com/VVMarkov24) |
| **Alexander** | [@avdyanov24](https://github.com/avdyanov24) |

## License

[MIT](LICENSE) © 2026 Team CLAUDEX
