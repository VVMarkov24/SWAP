# swap

**Get what you want. Give what you don't. Spend nothing on the exchange.**

Team CLAUDEX (Alexander and Velin) · LiberHack 2026, Edition 2, Burgas · 27–29 November 2026

---

## 1. The idea in one sentence

SWAP finds trades between several people, so you can swap what you have for what you want without a direct match and without paying anyone.

## 2. The problem

Direct bartering needs a **double coincidence of wants**: I want your item, *and* you want mine. Most trades fail at that point, even when both people would happily swap something.

In a bigger group, a chain of swaps would often work (A gives to B, B gives to C, C gives back to A), but nobody can coordinate that by hand. So useful things sit unused, people buy things they could have swapped for, and the time spent searching and negotiating is wasted.

> These are product hypotheses. We have not measured how often direct trades fail in Bulgaria or how much extra reuse SWAP creates.

## 3. How it works

1. **Offer one item.** Add a photo or type the details. The AI suggests a title, category and description, and you edit and confirm them. Then add the condition, any defects and where you can hand it over.
2. **Say what you'd take.** Tap "I'd take this" on real listings, or describe what you want in plain words ("anything for my desk setup, compact"). AI suggestions only count once you confirm them. You can rank your picks and set deal-breakers.
3. **Find my swap.** The engine looks for loops of 2 to 5 people where everyone gives their own item and gets one they marked as acceptable.
4. **Everyone decides.** Each person accepts or declines the whole offer. Nothing is reserved until **everyone** in the loop accepts. A decline, a withdrawal or an expired offer cancels it and frees the items.
5. **Hand over.** Once the loop is confirmed, you see who gets your item, who gives you yours, and where to meet. Each receiver confirms with the giver's 4-digit handover code.
6. **Swapped.** The loop is complete once every receiver has confirmed. People who weren't matched keep their item and can widen their picks.

### Example: three people, no direct swap possible

| Person | Has | Wants |
|---|---|---|
| 1 | Square | Circle |
| 2 | Circle | Triangle |
| 3 | Triangle | Square |

No two of them can swap directly. SWAP finds the loop: 1 → 3 (square), 3 → 2 (triangle), 2 → 1 (circle). All three get exactly what they wanted, and no money changes hands.

If **no** loop exists, SWAP says so and suggests which items to add to open one. It never invents a match.

## 4. Rules we never break

- **No fake matches.** Every proposal comes from real listings and real, confirmed picks.
- **A match, an acceptance and a completed swap are three separate states.** Pressing Accept is not a handover.
- **No item is promised twice.** No item or person is in two live proposals at once.
- **Decline, expiry and withdrawal cancel the proposal** and release every item in it.
- **AI only suggests.** It never adds listings, never accepts for you, and only points to items that actually exist.
- **Test participants are always labelled**, and their responses are labelled as simulated.
- **No CO₂ or money-saved claims.** The impact line only counts items that changed hands.

## 5. Two experiences, one set of rules

| | **SWAP (iOS)** — built | **SWAP Live (web)** — next |
|---|---|---|
| For | Everyday swapping in a local community | Organised, time-limited swap sessions (and our stage demo) |
| Access | Native iPhone app | Any phone browser via QR code, no install |
| Items | One offered item per person | Session items (shape cards on stage) |
| Matching | Same engine, same rules | Same engine, same rules |
| Extras | AI listing drafts and wants matching | Organiser console and a public presenter view |

## 6. What's in the iOS app

| Area | What it does |
|---|---|
| **Onboarding** | Three Liquid Glass pages with the animated logo. Pick a community (Burgas Free University, Prof. Asen Zlatarov University, Burgas — Lazur & Center) and a display name. No account needed. |
| **Discover** | Feed of available items, with search and category chips. The detail sheet shows condition, defects and handover area, plus an "I'd take this" toggle. |
| **Swaps** | "Find my swap" and the animated cycle ring. Shows what you give and what you get, the people count, an expiry countdown, Accept/Decline, and each person's decision as it comes in. Then the handover screen with the 4-digit code (locks after 5 wrong tries), "Report a problem" and "Swapped." |
| **No match** | Says plainly that there's no match, and suggests items to add that would open a loop ("Add & search again"). |
| **My item** | Offer, edit or withdraw your item. Photo drafting (Vision on the phone) or manual entry. Availability and trade status are shown separately. |
| **Wants** | Ask in plain words; on-device AI suggests real listings and you add them yourself. Picks you can rank, plus deal-breakers. |
| **Activity** | Timeline of proposals and outcomes, plus an honest line counting items recirculated. |
| **Profile** | Name and community, test-community switch, AI switch, "skip ahead 10 minutes" and reset demo data. |

## 7. Design

- **Feel:** quiet luxury in native iOS 26 Liquid Glass, somewhere between Apple Wallet and Aesop. Lots of space, few colours, soft depth.
- **Logo:** two chunky rounded arrows forming a clockwise circle, in deep green on top and light green below. The wordmark is a lowercase **swap**. No yellow anywhere.
- **Colours:**

  | Token | Light | Dark | Use |
  |---|---|---|---|
  | Evergreen | `#0B3D2E` | `#0B3D2E` | Brand colour, primary buttons |
  | Emerald | `#157A5C` | `#2FB383` | Accent, links, selected |
  | Jade | `#2FB383` | `#3FCF9A` | Success, accepted |
  | Mint | `#9EE8C8` | `#9EE8C8` | Highlights, glass tints |
  | Pearl | `#F4F6F3` | `#06110D` | Background |
  | Clay | `#B5483A` | `#E0705F` | Decline and destructive actions only |

- **Type:** New York serif for large titles and big numbers, SF Pro for everything else, and monospaced digits for codes and timers. Dynamic Type throughout.
- **Motion:** spring animations only, haptics on chips, accept, confirm and decline. Reduce Motion is respected.
- **Assets:** [`assets/brand/logo-mark.svg`](assets/brand/logo-mark.svg), [`assets/brand/AppIcon-1024.png`](assets/brand/AppIcon-1024.png).

## 8. How it's built

```
ios/
  Swap.xcodeproj         iOS 26+, SwiftUI, Swift 6
  Swap/                  App, DesignSystem, Features/<tab>
  Swap/Intelligence/     on-device AI (Foundation Models + Vision)
  Packages/SwapCore/     models, matching engine, store, seed data, tests
  SwapUITests/           end-to-end UI flows
docs/                    this documentation, brand assets, screenshots
```

- **Matching engine (SwapCore):**
  - Searches exactly for loops of up to 5 people.
  - Picks the best result in this order: most people matched, then best match with everyone's ranking, then more loops.
  - Results are deterministic.
  - On very large inputs (over 1M states) it falls back to a fast greedy method and flags that it did.
- **Store:**
  - Runs entirely on the phone, with no server.
  - Saves to a versioned file. A corrupt file is backed up, never silently wiped.
  - A once-a-second tick handles expiry and the simulated responders.
- **On-device AI:**
  - Never sends data off the phone.
  - Only uses reasons from an approved list and only suggests items that exist.
  - Gives up after 8 seconds, and has a kill switch.
  - If the model isn't available, it falls back to basic suggestions.
- **Test community:**
  - 14 seeded participants, all labelled "Test participant".
  - Most accept after a few seconds. Viktor always declines, so a decline can be demoed.

## 9. Status (28 Nov 2026)

| Check | Result |
|---|---|
| SwapCore engine tests | 71 / 71 pass |
| AI evaluation cases | 52 / 52 pass |
| UI flows (light mode) | 6 / 6 pass, and the dark-mode happy path also passes |
| Code and security review | Every reported issue fixed, across several review rounds |
| Screenshots | [`assets/screenshots/`](assets/screenshots) (light and dark) |

**Not verified yet:**
- Running on a real iPhone, which includes Vision photo drafting and the on-device model.
- VoiceOver walkthrough.
- Fresh screenshots at accessibility text sizes.
- iPad and landscape layouts.

**Demo caveats:**
- In the simulator, the AI needs about a minute after boot to warm up, so run one Wants search before presenting.
- Photo drafting doesn't work in the simulator; use "Enter details without a photo" there.

**Simulated handover:** test participants don't have real phones, so the handover screen has a labelled "Open Martin's screen (simulated)" button that shows the code Martin would read out. It only appears for test participants.

## 10. Demo script (about 2 minutes)

1. Onboard with a name and a community.
2. **Discover:** search "skate" and tap **I'd take this** on the skateboard.
3. **My item:** tap "Enter details without a photo", enter a Logitech mouse in the **Tech** category, and publish.
4. **Swaps:** tap **Find my swap**. A **5-person loop** appears; tap **Accept** and watch the others accept.
5. **Handover:** open Martin's simulated screen, type his code, and tap **Confirm received**.
6. **"Swapped."** Then open Activity to see the updated count.
7. *(Optional)* Pick the Pink Floyd vinyl instead to show an honest decline from Viktor.

## 11. What's next

- **SWAP Live:** the web companion. Join by QR code, pick preferences, receive an offer, accept and hand over. Also an organiser console (create a session, open and close collection, run the real matching, watch decisions come in) and a public presenter view. This is the stage demo: under a minute with the audience, inside a 5-minute pitch.
- **Real-device testing** and a rehearsal run before the pitch.
- **Update the brand book** to the green brand. The old file still shows the earlier logo.
- **Later:** sync between real devices (today the community runs on one phone with test participants), several items per person, trust and reputation.

## 12. What we deliberately don't claim

- That everyone will get a match.
- That swapped items are worth the same.
- That a handover is guaranteed just because people pressed Accept.
- That we invented circular trading. What's different is a simpler, nicer experience, AI help with listings and preferences, and live group sessions.
- Any CO₂, money-saved or market-size numbers.
