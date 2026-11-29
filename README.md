<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/brand/banner-dark.png">
  <img src="docs/assets/brand/banner-light.png" alt="SWAP Chain Link logo and wordmark" width="100%">
</picture>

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
2. **Mark what you'd take.** Add real listings to your picks, or describe it in plain words.
3. **Find my swap.** An exact solver finds loops of 2–5 people where everyone gets something they picked.
4. **Everyone decides.** Nothing is reserved until *every* person in the loop accepts.
5. **Hand over.** Each receiver confirms with the giver's 4-digit code. **Swapped.**

## Screenshots

### Shared marketplace

Captured in the iOS 26 simulator against a local API. The other traders are seeded **test participants**, labelled as such in the app, and the local API uses mock valuations, so estimates read “Demo estimate”.

<table>
  <tr>
    <td align="center" valign="top"><img src="docs/assets/screenshots/marketplace-home.png" width="190" alt="Home: your loop is ready, and it is your turn"><br><sub>Home: your loop is ready, and it is your turn</sub></td>
    <td align="center" valign="top"><img src="docs/assets/screenshots/marketplace-wants.png" width="190" alt="Wants: search, then add items to your picks"><br><sub>Wants: search, then add items to your picks</sub></td>
    <td align="center" valign="top"><img src="docs/assets/screenshots/marketplace-item-estimate.png" width="190" alt="Item details with the estimate and its source"><br><sub>Item details with the estimate and its source</sub></td>
    <td align="center" valign="top"><img src="docs/assets/screenshots/marketplace-report-block.png" width="190" alt="Report a listing or trader, or block one"><br><sub>Report a listing or trader, or block one</sub></td>
  </tr>
  <tr>
    <td align="center" valign="top"><img src="docs/assets/screenshots/marketplace-delivery.png" width="190" alt="Review delivery terms before accepting"><br><sub>Review delivery terms before accepting</sub></td>
    <td align="center" valign="top"><img src="docs/assets/screenshots/marketplace-activity.png" width="190" alt="Activity: notifications for your swaps and estimates"><br><sub>Activity: notifications for your swaps and estimates</sub></td>
    <td align="center" valign="top"><img src="docs/assets/screenshots/marketplace-home-dark.png" width="190" alt="Home in dark mode"><br><sub>Home in dark mode</sub></td>
  </tr>
</table>

### Practice mode

No server, no account: a built-in community of labelled test participants, so you can walk through a whole swap. The banner at the top of each screen says so.

<table>
  <tr>
    <td align="center" valign="top"><img src="docs/assets/screenshots/practice-onboarding.png" width="190" alt="Try a practice swap with no account"><br><sub>Try a practice swap with no account</sub></td>
    <td align="center" valign="top"><img src="docs/assets/screenshots/practice-home.png" width="190" alt="Home once your item and picks are ready"><br><sub>Home once your item and picks are ready</sub></td>
    <td align="center" valign="top"><img src="docs/assets/screenshots/practice-wants.png" width="190" alt="Wants: suggestions from the practice community"><br><sub>Wants: suggestions from the practice community</sub></td>
  </tr>
  <tr>
    <td align="center" valign="top"><img src="docs/assets/screenshots/practice-proposal.png" width="190" alt="A five-person loop proposal"><br><sub>A five-person loop proposal</sub></td>
    <td align="center" valign="top"><img src="docs/assets/screenshots/practice-handover.png" width="190" alt="Handover: give with your code, get with theirs"><br><sub>Handover: give with your code, get with theirs</sub></td>
    <td align="center" valign="top"><img src="docs/assets/screenshots/practice-completed.png" width="190" alt="Swapped"><br><sub>Swapped</sub></td>
  </tr>
</table>

Photo drafting needs a real iPhone, because Vision is unavailable in the simulator, so it is not shown here.

[Design system and logo assets](docs/design-system.md)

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

**Requirements:** macOS with Xcode 26 or newer for the iOS app. The marketplace API uses Node.js 22 or newer and pnpm 12.23.0 (the version pinned in `services/package.json`). `make build` targets the installed **iPhone 17 Pro** simulator by default; override it with `make build SIMULATOR="Device Name"`.

```bash
git clone https://github.com/VVMarkov24/SWAP.git
cd SWAP
make open        # open in Xcode, then Run (⌘R) on an iPhone simulator
```

```bash
make test-core   # 71 engine tests, about a second
make eval-ai     # on-device intelligence fixtures without model calls
make build       # build the app for the simulator
make test-ui     # end-to-end UI tests
```

> [!TIP]
> On a freshly booted simulator the on-device model needs about a minute to warm up — run one Wants search before demoing. Photo drafting needs a real iPhone (Vision is unavailable in the simulator).

Want to see the 5-person loop right away? Follow the **[2-minute demo script](docs/demo-script.md)**.

## Marketplace backend

The iOS app’s **Join a marketplace** flow connects to the shared API. In marketplace mode, **My item** handles media, verification, valuation review and owner approval. **Wants**, **Swaps**, and the Loop Line **Home** screen use server state. Wants is the place to find items.

In **Wants**, describe what you’d take or tap an example search, then choose **Suggest items**. Only matching published items appear. Open an item to see its estimate and where it comes from, then choose **Add to picks**. Picks save to your account as you go, before you have listed anything. **Search more items** loads another page and repeats the search.

**Home** leads with Wants until you have a loop. When one forms it shows what you give and get, the people in it, and whose turn it is. Review delivery terms before accepting. Item details also have a menu to report a listing or trader, or block one.

**Mystery gift** reveals an eligible item at a similar estimated value to your published offer. Review it before adding and saving it. Open any item’s details to see its estimate or use **Report estimate** to send a reason and optional suggested value for review.

```bash
pnpm -C services install --frozen-lockfile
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
│   │   ├── Intelligence/        # shared on-device AI and intelligence fixtures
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
> The iOS demo runs on one device with a labelled community of 14 simulated test participants, so the full loop can be demoed alone. The matching itself is real: it runs on whatever you actually offer and pick. The shared marketplace uses the server mode described above.

## Roadmap

- [x] **v0.1** — native iOS app, exact matching, consent + handover lifecycle, on-device AI
- [ ] **v0.2 — SWAP Live**: browser companion for live swap sessions (join by QR, organiser console, presenter view)
- [ ] Hosted marketplace, Bulgarian localisation, TestFlight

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
