# SWAP iOS — build spec (source of truth for all agents)

SWAP is a cashless exchange app for LiberHack 2026 (Burgas). A person offers one item they no longer need, marks which listed items they would genuinely accept instead, and SWAP finds circular trades across 2+ people (A→B→C→A) so nobody needs a direct match. Nothing moves until everyone in a cycle accepts. Read [the product brief](product-brief.md) sections 6, 6A-A, 6A-D, 7, 8 for the product rules — they are binding (no fake matches, match ≠ accepted ≠ completed, decline/expiry/withdrawal invalidates proposals, never allocate an item twice, AI never fabricates inventory or consent).

## Brand (locked — do not redesign)
- Name: **swap** (wordmark lowercase, SF Pro Display Bold, tracking −4%). Logo: two chunky rounded arrows forming a circle, clockwise. Geometry in `docs/assets/brand/logo-mark.svg` (viewBox 100): top arc `M23.69 40.42 A28 28 0 0 1 71.45 32`, stroke 12.5 round cap + filled head triangle `79.81,41.96 80.64,24.28 62.26,39.72` (round join, stroke 4); bottom arc is the same rotated 180° about (50,50). Top arrow = deep colour, bottom arrow = light colour. App icon: `docs/assets/brand/AppIcon-1024.png` (Emerald gradient tile, white + Mint arrows).
- Feel: **quiet luxury, very clean, native iOS 26+ Liquid Glass**. Think Apple Wallet × Aesop. Lots of air, few colours, perfect alignment, soft depth. No yellow anywhere.

### Colour tokens (light / dark)
| Token | Light | Dark | Use |
|---|---|---|---|
| evergreen | #0B3D2E | #0B3D2E | deep brand, top arrow, primary buttons bg in light |
| emerald | #157A5C | #2FB383 | brand accent, links, selected |
| jade | #2FB383 | #3FCF9A | success, accepted, bottom arrow |
| mint | #9EE8C8 | #9EE8C8 | soft highlights, glass tints |
| pearl (bg) | #F4F6F3 | #06110D | app background |
| paper (surface) | #FFFFFF | #0E1C17 | cards |
| ink (text) | #0B1A15 | #EEF3F0 | primary text |
| stone (secondary text) | #5E6B65 | #9AA8A1 | secondary text |
| hairline | #E1E7E2 | #1F2E28 | separators |
| clay | #B5483A | #E0705F | decline / destructive ONLY |
Backgrounds get a subtle emerald→mint radial glow (low opacity) behind glass so the glass reads. Never pure flat white screens.

### Type
- Large titles and hero numbers: **New York** (`.font(.system(.largeTitle, design: .serif))`, weight semibold) — the luxury note.
- Everything else: SF Pro (`.default`), Dynamic Type everywhere. Codes, counts, timers: `.monospacedDigit()` / SF Mono.

### Glass + motion
- Use native Liquid Glass: `glassEffect(.regular.tint(...).interactive())`, `GlassEffectContainer`, `.buttonStyle(.glass)` / `.glassProminent` tinted evergreen, native `TabView` (gets glass tab bar automatically), `.searchable`, sheets with glass. Fall back gracefully only if an API is missing.
- Springs only (`.smooth`, `.snappy`, `.bouncy(extraBounce: 0.1)`), `matchedGeometryEffect`, `.contentTransition(.numericText())`, `symbolEffect`, `.sensoryFeedback` haptics (selection on chips, success on accept/confirm, warning on decline).
- Icons: SF Symbols, hierarchical rendering, tinted emerald.

## App map (tabs)
1. **Discover** — community feed of available items (grid of glass-edged cards, photo or symbol art), search, category chips, item detail sheet with condition/defects/handover area and an "I'd take this" toggle (adds to acceptable set). Unavailable items never shown as eligible.
2. **Swaps** — the heart. "Find my swap" runs the engine on current inventory + confirmed wants. Shows: proposal card with animated **cycle ring** (participants around a circle, item hops along arrows), "You give / You get" with exact items + condition, people count, expiry countdown, Accept / Decline (whole offer). Live per-person decision status. States: awaiting → confirmed → handover → completed, or declined/expired/canceled/disputed. Honest **no-match** state with concrete suggestions ("Add one more item you'd take — 3 items would open a loop"). Handover screen after confirmation: who you give to, who you get from, meet-up spot, a 4-digit **handover code** each receiver reads from the giver to confirm receipt, "Report a problem".
3. **My item** — "Offer" flow: PhotosPicker or camera, AI suggests title/category/description (user edits and confirms), condition + defects, handover area, publish. One active offered item per participant. Edit/withdraw while uncommitted. Shows item availability separately from trade status.
4. **Wants** — natural-language box ("anything for my desk setup, compact"), AI maps it to real listings as *suggestions* the user must confirm, explicit picks list, deal-breakers, ranking by drag.
5. **Activity** — timeline of proposals and outcomes, plus an honest impact line ("4 items recirculated in your community" — never claims CO₂ or money saved).
Plus: **Onboarding** (3 glass pages explaining the loop with the animated logo, choose community: "Burgas Free University", "Prof. Asen Zlatarov University", "Burgas — Lazur & Center"; choose a display name; no account) and **Profile/Settings** (name, community, "Test community" switch, reset demo data).

## Data & honesty rules
- No server this weekend. Everything runs on-device via `SwapCore`. The community is seeded with ~14 **test participants**, each visibly labelled "Test participant" wherever they appear. Their accept/decline responses come from a deterministic-but-varied responder (e.g. most accept after 2–6 s, one profile always declines) — labelled as simulated. Real-device-to-device sync is future work; do not pretend otherwise.
- The matching itself is real: it runs on whatever the user actually offered and picked.

## Architecture
```
ios/
  Swap.xcodeproj            (pixel owns) iOS 26.0+, SwiftUI, Swift 6, uses objectVersion 77 file-system-synchronized groups so new files are picked up automatically
  Swap/                     (pixel owns) App, DesignSystem/, Features/<Tab>/, Resources/Assets.xcassets
  Swap/Intelligence/        (cortex owns) on-device AI
  Packages/SwapCore/        (forge owns) Swift package: models, matching engine, store, seed, responder, tests
```

### SwapCore public API (contract — forge implements exactly; pixel codes against it)
```swift
public enum ItemCategory: String, CaseIterable, Codable, Sendable, Identifiable { case tech, books, fashion, home, games, sport, music, collectibles, beauty, other
  public var id: String; public var title: String; public var symbol: String /* SF Symbol */ }
public enum ItemCondition: String, CaseIterable, Codable, Sendable { case new, likeNew, good, fair; public var title: String }
public enum Availability: String, Codable, Sendable { case available, reserved, swapped, withdrawn }
public struct Participant: Identifiable, Hashable, Codable, Sendable { public let id: UUID; public var name: String; public var community: String; public var isTestParticipant: Bool; public var avatarSymbol: String }
public struct Item: Identifiable, Hashable, Codable, Sendable { public let id: UUID; public var ownerID: UUID; public var title: String; public var details: String; public var category: ItemCategory; public var condition: ItemCondition; public var defects: String; public var handoverArea: String; public var photo: Data?; public var symbol: String; public var availability: Availability; public var createdAt: Date }
public struct Wants: Codable, Sendable, Hashable { public var acceptable: [UUID] /* ordered = ranking */; public var request: String; public var dealBreakers: [String] }
public struct Leg: Hashable, Codable, Sendable { public let giver: UUID; public let receiver: UUID; public let item: UUID }
public enum Decision: String, Codable, Sendable { case pending, accepted, declined }
public enum ProposalStatus: Codable, Sendable, Hashable { case awaiting, confirmed, handover, completed, declined(by: UUID), expired, canceled(reason: String), disputed(reason: String) }
public struct Proposal: Identifiable, Codable, Sendable, Hashable { public let id: UUID; public let legs: [Leg]; public var decisions: [UUID: Decision]; public var status: ProposalStatus; public let createdAt: Date; public let expiresAt: Date; public var meetingSpot: String; public var handoverCodes: [UUID: String] /* by receiver */; public var received: [UUID: Bool] /* by receiver */
  public var size: Int; public func leg(givenBy: UUID) -> Leg?; public func leg(receivedBy: UUID) -> Leg? }
public struct MatchReport: Sendable { public let proposals: [Proposal]; public let matched: Set<UUID>; public let unmatched: Set<UUID>; public let directOnlyMatched: Int /* best 2-cycles-only baseline */; public let maxCycleLength: Int }
public enum MatchingEngine { public static func solve(offers: [UUID: UUID] /* participant → their item */, acceptable: [UUID: [UUID]] /* participant → ranked acceptable item ids */, maxCycleLength: Int = 5) -> [[Leg]] }
@MainActor @Observable public final class SwapStore {
  public init(persistence: URL? = nil, clock: @escaping () -> Date = Date.init)
  public private(set) var me: Participant?; public private(set) var participants: [Participant]; public private(set) var items: [Item]; public private(set) var wants: [UUID: Wants]; public private(set) var proposals: [Proposal]
  public var community: String; public var simulateTestParticipants: Bool
  public func onboard(name: String, community: String)
  public var myItem: Item? { get }; public var myWants: Wants { get }; public var availableItems: [Item] { get } /* excludes mine, only .available */
  public func publish(_ item: Item) throws; public func update(_ item: Item) throws; public func withdrawMyItem() throws
  public func setAcceptable(_ itemID: UUID, _ on: Bool); public func reorderAcceptable(_ ids: [UUID]); public func setRequest(_ text: String); public func setDealBreakers(_ list: [String])
  public func findSwaps() -> MatchReport   /* creates awaiting proposals for cycles that include me (and other cycles among test participants) */
  public var myActiveProposal: Proposal? { get }
  public func accept(_ id: UUID); public func decline(_ id: UUID)
  public func confirmReceived(_ id: UUID, code: String) -> Bool; public func reportProblem(_ id: UUID, reason: String)
  public func participant(_ id: UUID) -> Participant?; public func item(_ id: UUID) -> Item?
  public func tick() /* expiry + simulated responses; app calls every second */
  public func resetDemo()
  public static func preview() -> SwapStore /* seeded, onboarded as "Velin", with an awaiting 3-person proposal — for SwiftUI previews */
}
```
Rules the engine/store must enforce: one item per participant; cycles only along explicit acceptable edges; no item/participant in two live proposals; maximise matched participants, then ranking satisfaction, then shorter cycles; max cycle length 5 (disclosed in UI); decline/expiry/withdrawal cancels the proposal and releases items; items become `.reserved` on confirm, `.swapped` on completion; preference changes never alter a confirmed proposal; deterministic results for tests.
