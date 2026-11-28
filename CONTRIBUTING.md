# Contributing to SWAP

Thanks for helping. SWAP is a small hackathon project, so the process is deliberately light, but a few rules are non-negotiable because they are what makes the product honest.

## Ground rules (product)

Every change must keep these true. A pull request that breaks one will not be merged.

1. **No fake matches.** A proposal only ever comes from real listings and real, confirmed picks.
2. **Match ≠ accepted ≠ completed.** These are separate states in code and in the UI.
3. **No item is allocated twice.** No item or participant may be in two live proposals.
4. **AI only suggests.** It never creates inventory, never consents for anyone, and only references items that exist.
5. **Test participants are always labelled**, and simulated behaviour is labelled as simulated.
6. **No CO₂ or money-saved claims.**

## Getting set up

Requirements: macOS with **Xcode 26 or newer** (iOS 26 SDK). No other dependencies.

```bash
git clone https://github.com/VVMarkov24/SWAP.git
cd SWAP
make help       # list tasks
make test-core  # SwapCore engine tests, ~1 s
make build      # build the app for the simulator
make open       # open in Xcode
```

The simulator defaults to `iPhone 18 Pro`; override with `make build SIMULATOR="iPhone 17"`.

## Where things live

| Path | Owner area |
|---|---|
| `ios/Packages/SwapCore/` | Models, matching engine, store, seed data, tests |
| `ios/Swap/Intelligence/` | On-device AI (Foundation Models + Vision) |
| `ios/Swap/DesignSystem/` | Tokens, glass, cycle ring, logo |
| `ios/Swap/Features/<Tab>/` | One folder per screen area |
| `ios/SwapUITests/` | End-to-end flows |
| `docs/` | Product, architecture and design documentation |

See [docs/architecture.md](docs/architecture.md) before touching more than one layer.

## Workflow

1. Open or pick an issue. For anything non-trivial, say what you plan to do first.
2. Branch from `main`: `feat/…`, `fix/…`, `docs/…` or `chore/…`.
3. Keep commits small. Use [Conventional Commits](https://www.conventionalcommits.org/) style: `feat(engine): prefer shorter cycles on ties`.
4. Run `make test` locally. If you touched UI, also run `make test-ui` and attach before/after screenshots (light **and** dark).
5. Open a pull request using the template. CI must be green.

## Code style

- Swift 6 language mode, strict concurrency. No new warnings.
- SwiftUI only; use the tokens in `DesignSystem/Tokens.swift` — never hard-code colours. No yellow, anywhere.
- Dynamic Type and Reduce Motion must keep working. Every interactive element needs an accessibility label.
- SwapCore stays UI-free and deterministic. New engine behaviour needs a test in `SwapCoreTests`.
- AI changes need a fixture in `IntelligenceEvals.swift` (see [docs/ai-evals.md](docs/ai-evals.md)).

## Reporting bugs and ideas

Use the issue forms. Security problems go through [SECURITY.md](SECURITY.md), not public issues.
