# Architecture

SWAP's iOS app is three layers with one-way dependencies. Everything runs on the device; there is no server.

```mermaid
flowchart TB
    subgraph UI["Swap app — SwiftUI (ios/Swap)"]
        F["Features/<br/>Onboarding · Discover · Swaps · My item · Wants · Activity · Profile"]
        DS["DesignSystem/<br/>Tokens · Glass · CycleRing · LogoMark · Haptics"]
    end
    subgraph AI["Intelligence (ios/Swap/Intelligence)"]
        SI["SwapIntelligence<br/>WantsMatcher · ListingDrafter · Unblockers · ProposalExplainer"]
        FM[("Apple Foundation Models")]
        VI[("Vision")]
    end
    subgraph CORE["SwapCore Swift package (ios/Packages/SwapCore)"]
        ST["SwapStore — @Observable, @MainActor"]
        ME["MatchingEngine — pure, deterministic"]
        SD["SeedData — 14 labelled test participants"]
        DISK[("JSON file, versioned")]
    end
    F --> DS
    F --> ST
    F --> SI
    SI -. reads only .-> ST
    SI --> FM
    SI --> VI
    ST --> ME
    ST --> SD
    ST <--> DISK
```

**Rules of the dependency graph**

- `SwapCore` imports nothing from the app. It has no UI, no AI and no network, and is fully unit-tested.
- `Intelligence` only **reads** store state. It never writes; anything it suggests becomes a preference only when the user taps to confirm it in the UI.
- Features talk to the store through its public API (see the contract in [spec.md](spec.md)).

## Folder map

```
ios/
├── Swap.xcodeproj               objectVersion 77, file-system-synchronised groups
├── Swap/
│   ├── App/                     SwapApp (entry, 1 s tick), RootView (tabs), Appearance
│   ├── DesignSystem/            Tokens, Glass, GlowBackground, CycleRing, LogoMark, Chip, Haptics
│   ├── Features/
│   │   ├── Onboarding/          3 glass pages, community + name
│   │   ├── Discover/            feed, search, category chips, item detail sheet
│   │   ├── Swaps/               SwapsView, ProposalView, HandoverView, OutcomeView, NoMatchView
│   │   ├── MyItem/              MyItemView, OfferEditor (photo draft, manual entry)
│   │   ├── Wants/               natural-language request, picks, ranking, deal-breakers
│   │   ├── Activity/            timeline + impact line
│   │   ├── Profile/             settings, test community, AI switch, demo controls
│   │   └── Shared/              ItemArt, Components
│   ├── Intelligence/            on-device AI (see on-device-ai.md)
│   └── Resources/Assets.xcassets
├── SwapUITests/                 end-to-end flows
└── Packages/SwapCore/
    ├── Sources/SwapCore/        Models, MatchingEngine, SwapStore(+Engine), SeedData
    └── Tests/SwapCoreTests/     MatchingEngineTests, SwapStoreTests
```

## Proposal lifecycle

A match, an acceptance and a completed swap are three different states.

```mermaid
stateDiagram-v2
    [*] --> awaiting: Find my swap (engine proposes a cycle)
    awaiting --> confirmed: everyone accepts
    awaiting --> declined: anyone declines
    awaiting --> expired: countdown runs out
    awaiting --> canceled: item withdrawn / un-picked
    confirmed --> handover: items reserved, meet-up shown
    handover --> completed: every receiver enters the giver's code
    handover --> disputed: "Report a problem"
    completed --> [*]
    declined --> [*]
    expired --> [*]
    canceled --> [*]
    disputed --> [*]
```

| Item availability | When |
|---|---|
| `available` | Listed and free to be matched |
| `reserved` | Its proposal is confirmed (everyone accepted) |
| `swapped` | Its proposal completed |
| `withdrawn` | The owner took it down |

Declines, expiry and cancellation release every item in the proposal. A declined cycle is never re-proposed.

## Runtime

- **Tick.** `SwapApp` runs one task that calls `store.tick()` every second. The tick handles expiry and the simulated test-participant responses (most accept after a few seconds; Viktor always declines).
- **Handover codes.** Each receiver gets a 4-digit code from their giver. Five wrong attempts lock that receiver's confirmation.
- **Persistence.** The store saves a versioned JSON file. Decoding is tolerant; a file that can't be read is moved aside to `.bak-<unix>-<id>` instead of being overwritten, and the UI shows a banner when saving is unavailable. Clock skew from "skip ahead" is persisted.
- **Concurrency.** Swift 6 strict concurrency. The store is `@MainActor`; AI work runs off the main actor with an 8 s deadline and cancellation handling.
