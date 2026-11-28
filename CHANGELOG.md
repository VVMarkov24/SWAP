# Changelog

All notable changes to this project are documented here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added
- On-device Wants suggestions for connected marketplaces. Traders choose which suggestions to save for each offer.
- `make eval-ai` for replaying intelligence fixtures locally.

### Changed
- Adopted the 07B Chain Link logo across the iOS app and repository, with an updated app icon and light and dark wordmarks.
- Wants suggestions use deterministic explanations grounded in the listing.

### Planned
- SWAP Live: browser companion with participant, organiser and presenter views.

## [0.1.0] — 2026-11-28

First public build, made for LiberHack 2026 (Burgas).

### Added
- Native iOS 26 app in SwiftUI with Liquid Glass: Onboarding, Discover, Swaps, My item, Wants, Activity and Profile.
- **SwapCore** Swift package: exact cycle packing for loops of 2–5 people (most people matched → best ranking → more cycles), deterministic, with a flagged greedy fallback for very large inputs.
- Full proposal lifecycle: awaiting → confirmed → handover → completed, plus declined, expired, canceled and disputed.
- Handover confirmation with 4-digit codes and a 5-attempt lockout.
- On-device AI (Foundation Models + Vision): listing drafts from photos, natural-language wants mapped to real listings, "add this to open a loop" suggestions, proposal explanations. Grounded, allow-listed, 8 s deadline, kill switch.
- Labelled test community of 14 simulated participants for demos.
- Versioned local persistence with corrupt-file backup.
- 71 engine tests, 52 AI evaluation fixtures and 6 end-to-end UI flows.

[Unreleased]: https://github.com/VVMarkov24/SWAP/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/VVMarkov24/SWAP/releases/tag/v0.1.0
