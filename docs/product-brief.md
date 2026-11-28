# SWAP

**Get what you want. Give what you don't. Spend nothing on the exchange.**

Product concept and hackathon project brief  
Team: CLAUDEX (Alexander and Velin)  
Event: LiberHack, Edition 2, Burgas, 27–29 November 2026  
Date: 27 November 2026  
Status: Selected concept; implementation and real-world validation pending

---

## 1. Executive summary

SWAP is a cashless exchange marketplace that lets people trade things they no longer need for things they actually want, without having to find a person who wants their exact item in return.

Traditional bartering requires two people to have mutually compatible interests. SWAP removes that restriction by finding circular exchanges across three or more people. Its intelligent matching capability understands people's items and preferences, identifies compatible trade cycles, and coordinates the participants until the exchange is confirmed.

For example, someone can exchange headphones for a keyboard even if the keyboard's owner wants a camera instead of headphones. A third person who wants headphones and has a camera closes the loop. Each person receives something they want, and no purchase payment is necessary.

The product is specified as two connected experiences:

- **SWAP:** An iOS app for everyday discovery and exchange of physical belongings.
- **SWAP Live:** A browser-accessible experience for organized, time-limited swap sessions, including the hackathon's audience demonstration.

Both experiences use the same exchange principles. SWAP Live is intended as a useful product feature in its own right, not a fake demo made to resemble the main product.

The team's objective is to deliver a working, understandable product with a memorable physical demonstration within LiberHack's five-minute first-round presentation. The audience interaction itself should take no more than one minute.

## 2. The problem

People own useful things they no longer want: clothing, books, games, accessories, electronics and household items. At the same time, other people want those things and may have useful belongings of their own to offer.

There are already ways to address this through resale, donation, conventional marketplaces and direct swapping. SWAP does not assume these alternatives are broken in every situation. It addresses a particular limitation of direct barter: the need for a **double coincidence of wants**.

If A wants something B owns, B must also want something A owns for a direct swap to happen. Otherwise, even though both people might be willing to exchange their things, the proposed trade stops. With a larger group, arranging indirect swaps manually becomes difficult because every additional participant introduces another preference and another commitment.

The consequences SWAP aims to reduce are:

- Useful items remaining unused because exchanging them is too much work.
- People having to pay for things they could acquire through an acceptable exchange.
- Time spent searching, negotiating and coordinating separately with multiple people.
- Missed opportunities for reuse at communities and organized exchange events.

These are product hypotheses, not measured outcomes. The team has not yet established how common failed direct trades are among Bulgarian users or how much additional reuse SWAP would create.

## 3. What makes SWAP different?

SWAP is not just a marketplace with the price field removed. It treats an exchange as a coordination problem across an entire group, not just a conversation between a buyer and seller.

| Conventional direct barter | SWAP |
| --- | --- |
| Find one person who wants your item and has something you want. | Find a compatible exchange involving any suitable group of people. |
| Search listings and negotiate separately. | Express preferences and receive proposed exchanges. |
| Two-way compatibility is mandatory. | Compatibility can form a circular chain across several people. |
| A failed direct swap usually ends the opportunity. | An additional participant may make the exchange possible. |
| Participants organize the transaction themselves. | SWAP coordinates offers, confirmations and handover instructions. |

Existing barter and multi-party exchange products are not a problem for this concept. SWAP is not claiming to invent circular trading or AI matching. Its proposed differentiation is a simpler, more engaging user experience, intelligent preference discovery and the ability to coordinate live group exchanges.

### One-sentence explanation

SWAP finds multi-person trades so that people can exchange what they have for what they want, without needing a direct match or paying each other money.

### Product promise

Help as many participants as possible find mutually acceptable exchanges. Never promise that everybody will match, that an item is objectively worth the same as another, or that a physical handover is guaranteed.

## 4. How multi-person trades work

A trade cycle exists when every participant can give away an item and receive an item they have agreed is acceptable, without any item being promised to two people.

### Example A: Three people, three shapes

| Person | Has | Wants |
| --- | --- | --- |
| 1 | Square | Circle |
| 2 | Circle | Triangle |
| 3 | Triangle | Square |

There is no possible direct two-person swap. Person 1 wants Person 2's circle, but Person 2 does not want Person 1's square.

SWAP discovers the following movement of items:

```text
Person 1 -- Square --> Person 3
Person 3 -- Triangle -> Person 2
Person 2 -- Circle --> Person 1
```

All three people receive exactly what they wanted:

| Person | Gives | Receives |
| --- | --- | --- |
| 1 | Square | Circle |
| 2 | Circle | Triangle |
| 3 | Triangle | Square |

Result: three participants satisfied, three items exchanged, zero purchase payments.

### Example B: Ten people, two independent trade cycles

| Person | Has | Wants |
| --- | --- | --- |
| 1 | Square | Triangle |
| 2 | Circle | Diamond |
| 3 | Triangle | Star |
| 4 | Diamond | Square |
| 5 | Star | Circle |
| 6 | Heart | Hexagon |
| 7 | Crescent | Cross |
| 8 | Hexagon | Oval |
| 9 | Cross | Heart |
| 10 | Oval | Crescent |

SWAP finds two separate five-person cycles. The arrows below show where each person's original item goes:

```text
Cycle A: 1 -> 4 -> 2 -> 5 -> 3 -> 1
Cycle B: 6 -> 9 -> 7 -> 10 -> 8 -> 6
```

The resulting allocations are:

| Person | Receives | From |
| --- | --- | --- |
| 1 | Triangle | 3 |
| 2 | Diamond | 4 |
| 3 | Star | 5 |
| 4 | Square | 1 |
| 5 | Circle | 2 |
| 6 | Hexagon | 8 |
| 7 | Cross | 9 |
| 8 | Oval | 10 |
| 9 | Heart | 6 |
| 10 | Crescent | 7 |

Result: ten participants satisfied, two independent exchanges, ten items exchanged. This example was deliberately constructed to have a perfect outcome; real preferences need not behave this way.

### Example C: Real objects and flexible preferences

Alex offers headphones and would accept either a keyboard or a speaker. Velin offers a keyboard and wants a camera. Maria offers a camera and wants headphones. Peter offers a speaker and also wants a camera.

SWAP can propose Alex receiving Velin's keyboard, Velin receiving Maria's camera and Maria receiving Alex's headphones. Peter remains unmatched because the camera is already allocated and the alternative path does not close into a compatible cycle. Peter keeps his speaker.

This is a successful partial outcome. No one is forced to trade, and the same camera is not offered to multiple people in the selected set of exchanges.

### Example D: No compatible exchange

Person 1 has a square, Person 2 has a circle, and Person 3 has a triangle. Persons 1 and 2 both want the triangle, but Person 3 does not want either of their shapes.

There is no mutually acceptable trade. SWAP reports that no match was found, leaves everyone's property unchanged, and may invite users to broaden their preferences. It does not invent an exchange just to create a successful result.

## 5. Target users and use cases

**Initial target: university students and local exchange communities.** This is a recommended starting point, not a validated customer segment. A concentrated local community makes discovery and physical handover easier and reduces the initial marketplace adoption problem.

Potential use cases include:

- Students exchanging books, dorm items, gaming accessories and clothing.
- Community swap parties, where an organizer wants to coordinate many simultaneous exchanges.
- Friends or interest groups exchanging collectibles, board games or hobby equipment.
- Local residents exchanging useful household belongings rather than buying new ones.
- Event organizers running short, interactive circular-economy activities.

The everyday marketplace and organized events serve different needs. A marketplace allows people to wait for a suitable offer. A live session gathers interested participants and items in one place at the same time, making coordination and handover more practical.

## 6. The everyday product: SWAP

### Step 1 — Offer an item

The user adds something they own and are willing to exchange. A photo and a short description are sufficient to start. They confirm the item's identity, condition, relevant defects and availability. In the first version, each active participant offers one distinct item at a time.

### Step 2 — Express preferences

A user can specify an exact item, a general category, a natural-language request or a set of acceptable listings. For example:

- “I want a mechanical keyboard.”
- “Anything useful for my desk setup, preferably compact.”
- “I would accept this camera, that speaker or those headphones.”

The user may rank options and specify deal-breakers. They can also explore available items and mark which ones they would genuinely accept instead of their own item. Choosing several acceptable options increases possible trade cycles but does not guarantee one.

### Step 3 — Discover a match

SWAP looks across active participants for compatible exchanges. It can suggest an ordinary two-person trade or a circular trade involving several people. The user does not need to negotiate directly with every participant in the chain.

The exchange proposal identifies the exact item being given away and the exact item being received, including its description and known condition. It should also communicate any relevant location or handover constraint and how many people are involved.

### Step 4 — Accept or decline

Each participant makes their own decision. An expression of interest is not final consent. A user may decline a proposed exchange without being compelled to give away anything.

A cycle is confirmed only when every participant in that cycle accepts and all items remain available. Once confirmed, the involved items are reserved from other exchanges. A different cycle can proceed independently.

### Step 5 — Complete the exchange

Participants receive instructions identifying whom to give their item to and whom they receive an item from. These may be different people. They agree on a safe handover arrangement and inspect the items before completing the swap.

Participants mark the handover complete only after it actually occurs. SWAP distinguishes a proposed match, a unanimously confirmed match and a completed physical exchange. The application cannot guarantee that physical delivery occurs simply because people pressed Accept.

### Step 6 — Continue if unmatched

Users can keep their listing active, add acceptable alternatives, adjust preferences or withdraw the item. The product can suggest a wider range of relevant options but must respect the user's boundaries.

## 6A. Product requirements: what exactly needs to be built

This section is the functional specification for the two applications. It defines what users can do, what information each experience must communicate, and how the product behaves. The team will specify visual design, branding, layout, animations and implementation separately. The following screen names identify functional areas, not a prescribed navigation or visual layout.

### A. SWAP — the native iOS flagship app

SWAP must be a functioning native iPhone application, not simply a website displayed on an iPhone. It is the main consumer product and should be usable independently of the hackathon. A user must be able to complete a real marketplace exchange with other participating users. For the weekend, one active offered item per participant is sufficient; a personal collection of multiple simultaneously tradable items is not required.

| Functional area | Required content and actions |
| --- | --- |
| Entry and onboarding | Explain the cashless, multi-person swap concept briefly. Establish a distinct participant identity and local exchange community or area. Let the user begin without unnecessary profile setup. |
| Marketplace / discovery | Browse actual available items from other participants, see item photos, descriptions, condition and broad handover area; open details and mark items acceptable or not acceptable. Do not list unavailable items as eligible for exchange. |
| Item details | Communicate exactly what the item is, its known condition or defects, its availability and relevant handover constraints. Let the user express or revoke interest before committing to a proposal. |
| Create or edit an offer | Add a photo using the camera or photo library, obtain an AI-assisted suggested name/category/description, edit and confirm the facts, indicate condition and defects, and publish the item. Manual entry remains possible. Withdraw or edit an uncommitted item. |
| What I want | Enter natural-language preferences, specify categories or exact items, identify deal-breakers, and select multiple acceptable alternatives from actual listings. Confirm any AI-suggested alternatives before they can qualify for matching. Preferences can be updated while waiting. |
| Match discovery | Request or receive an actual compatible exchange proposal based on current inventory and confirmed preferences. If no trade is possible, show that result and let the user adjust preferences or keep waiting; do not generate fake matches. |
| Exchange offer | Show the exact item given, exact item received, condition and relevant handover information, number of participants in the cycle, and whether an offer is awaiting a decision or has expired. Accept or decline the entire personal offer. |
| Active exchange | Track whether the other participants have accepted, whether the exchange is confirmed, or whether the proposal was canceled. Do not instruct users to hand over belongings before the complete cycle is confirmed. |
| Handover | Once confirmed, identify the person who receives the user's item and the person who supplies the user's new item; communicate the agreed safe exchange arrangement. Let the participant report completion, cancellation or a problem. |
| My activity / item | See the current offered item, pending offers, confirmed exchanges and completed or canceled swaps. Distinguish item availability from trade status. |

A minimal identity mechanism is needed for separate users and consent; the exact account or onboarding method is not specified. A full profile system, social feed, messaging inbox, payments and commercial subscription flow are not required. The iOS app should work on a real iPhone for the showcase. Public App Store release is not a weekend requirement.

### B. SWAP Live — browser-based participant experience

SWAP Live is a second entry point to the same product concept, optimized for groups exchanging items together. It must open on ordinary phone browsers from a QR code or short link, including on Android devices. Installing the iOS app must not be required. The participant experience needs these capabilities:

1. **Join:** Open the correct session, identify oneself using a session participant number or alias and claim or receive an assigned item. An assigned item cannot be offered by two participants. A spectator can view progress without taking a participant slot.
2. **Your item:** Confirm the exact item currently held and see the session rules. For the hackathon this is a preassigned physical shape card; for a real swap event it can be an actual belonging registered before the exchange.
3. **Choose preferences:** See the other available session items and select any number that the participant would genuinely prefer to their own. Allow zero choices and let participants revise choices until submissions close. For the stage demo, avoid typing, account registration and uploading photos.
4. **Submit and wait:** Confirm that preferences have been submitted and communicate whether collection remains open or matching is underway. No transfer or obligation exists at this point.
5. **Receive offer:** If matched, see what to give, what to receive, the number of people involved and an independent accept or decline action. If unmatched, communicate that the person retains their current item.
6. **Confirmation:** Communicate whether the participant is waiting for others, the whole cycle has accepted, someone declined, or the proposal expired. Independent cycles may confirm separately.
7. **Exchange:** Give each confirmed participant explicit handover instructions: the participant number to give the item to and the participant number to receive from. Report completion only when the physical exchange actually happens.

The general-purpose session should support a small real community event beyond the hackathon. The stage-specific configuration uses a fixed set of shape cards, preassigned participants and a short collection deadline. It must not depend on invented participant preferences or predetermined matching results.

### C. SWAP Live — organizer and presenter experience

A separate browser-accessible organizer experience is required to run the session and present it to the room. It must allow the organizer to:

- Create a session, specify the exchange pool, set participant capacity and assign unique items or allow participants to register items before matching.
- Obtain the participant join link and QR code, see which participants have joined and which have submitted preferences, and open or close preference collection.
- Start actual matching using the submitted preferences; see proposed non-overlapping cycles, the number of matched and unmatched participants, and the item movement for each cycle.
- Observe participant decisions as they arrive, distinguish pending, confirmed, declined and canceled cycles, and see handover completion separately from acceptance.
- End or reset a session safely; a reset must not be represented as undoing a physical exchange. The stage demo may use a separate clearly labeled rehearsal session when the live run fails.

A public presenter view must communicate the real session outcome to the audience: current participation, selected exchange chains, confirmation progress and the final counts. It should not expose personal contact details or permit spectators to control the session. Organizer controls and public presentation may be separate functional areas of the browser companion. Their appearance is not specified here.

### D. Shared product behavior across both experiences

The iOS marketplace and the live browser companion must use the same definition of an acceptable trade: each matched participant gives one available item and receives one explicitly acceptable item; no item or participant is committed to two overlapping exchanges. Live sessions may use a separate item pool from the everyday marketplace. They must demonstrate the same real matching and consent behavior, not a separate staged approximation. The iOS app does not have to join a live session natively for the weekend; browser participation is sufficient.

Every exchange must have an understandable lifecycle: available items and confirmed preferences → proposed cycle → waiting for unanimous acceptance → confirmed exchange → physical handover → completed, canceled or disputed outcome. Rejection, expiry and item withdrawal invalidate affected unconfirmed proposals. If no cycle exists, the correct result is no match. A match, an accepted trade and a completed handover are distinct outcomes throughout the product.

AI assistance is required as a meaningful part of the everyday iOS product: it helps identify items and/or understand broad natural-language wants, and proposes relevant alternatives. Users review its suggestions. The shape-card live session can use explicit preferences and does not need AI interpretation for every selection; the same genuine trade discovery capability must still operate. AI must never fabricate inventory, preferences, consent or successful handovers.

### E. What must be demonstrable at LiberHack

The iOS showcase must demonstrate an item being offered, a preference being expressed, an actual compatible multi-person exchange being discovered, and a participant viewing and accepting their personalized offer. Other test participants may supply the remaining consents; any prepared example must be described as such. The public browser demo must separately show real volunteers joining, choosing their own acceptable shapes, receiving the actual matching result and confirming a proposed exchange if one exists. The organizer view must communicate the same outcome. The full sequence must fit the five-minute presentation, with no more than one minute of live public activity.

A working native iOS product and a working browser companion are the chosen scope. If time forces a trade-off, prioritize the complete listing-to-confirmed-exchange journey and the live matching flow over secondary features. Do not claim that incomplete features, simulated data or a recorded fallback are live functioning capabilities. The team can choose the visual treatment, interface organization and technical implementation independently of this specification.

## 7. The role of AI and the matching capability

SWAP uses AI for the parts of exchanging where people express themselves imprecisely. The AI can:

- Interpret a photo and suggest an item name and category, subject to user confirmation.
- Understand natural-language requests and translate them into useful preferences.
- Suggest relevant listings a user may not have searched for explicitly.
- Ask a focused question if a preference is unclear.
- Identify plausible alternatives when a user has no matching options.
- Explain a proposed exchange in terms of what the participant gives and receives.

For example, someone offers a skateboard and says they want something for their gaming setup. SWAP can suggest a gaming mouse, controller or headset as possible alternatives. If the person confirms one of those options, it becomes eligible for matching.

AI does not decide what somebody is willing to accept without their approval, authenticate ownership, certify condition, declare equal monetary value or finalize a trade. A proposed semantic match is not proof of consent.

The trade matching capability has a separate, precise job: find valid circular exchanges from confirmed acceptable choices. Conceptually, a connection exists when one participant would accept another participant's item. A closed loop is feasible because every participant gives one item and receives one item. The product can identify multiple non-overlapping loops so one item is never allocated twice.

The proposed priority for the first version is to maximize the number of people receiving acceptable items. If several solutions match the same number of participants, preference rankings may help select a better outcome; all else equal, shorter cycles are easier to coordinate. This is a proposed policy rather than an agreed production fairness model.

Matching does not require AI to guess mathematically valid exchanges. The intelligence is in understanding what people want and helping them discover acceptable options; the exchange itself must satisfy explicit constraints. Large groups may require practical limits on the maximum cycle length because longer chains are harder to complete. Any such limit must be disclosed when describing the result.

## 8. Trade rules and exceptional situations

| Situation | Intended behavior |
| --- | --- |
| Everyone wants the same unique item | Only one participant can receive it. A trade is possible only if a compatible cycle exists. |
| No one wants anyone else's items | No trade is proposed. All participants retain their items. |
| Several cycles compete for the same item | Select a compatible, non-overlapping set; never commit an item twice. |
| Multiple acceptable items per user | Use those confirmed choices to explore more possible exchanges. |
| Someone declines or times out | Cancel the unconfirmed cycle, release its items and search for another compatible proposal. Unrelated cycles remain valid. |
| An item is removed or becomes unavailable | Invalidate affected proposals and search again using available items. |
| A participant changes preferences | Update future proposals; do not silently change a confirmed exchange. |
| A participant cancels after accepting | Notify all affected people and stop the planned exchange if handover has not started. Do not silently substitute an item. |
| An item is misdescribed or defective | The recipient may refuse the handover. Record the issue and do not claim the exchange was successfully completed. |
| A physical handover partially fails | Notify the affected parties; use a supervised or mutually agreed resolution where possible. SWAP cannot automatically reverse a physical transfer. |
| No AI service is available | Users can still enter item descriptions and select acceptable listings manually. |
| A user offers nothing | They can browse or spectate, but cannot receive an item through a one-for-one exchange cycle. |

### Value, fairness and consent

Different people value the same object differently. A trade may be attractive even when the retail prices are unequal. SWAP does not require equal price tags; it requires informed, voluntary agreement. Users may set their own condition and value expectations. Cash top-ups, credits and fractional exchanges are deliberately excluded from the initial product to keep its promise and mechanics understandable.

A participant can keep their original item. An unmatched person has not lost anything. No participant should be pressured to accept because others are waiting.

### Safety and trust

Users should exchange only items they own and are permitted to transfer. Prohibited, hazardous, stolen and age-restricted goods should not be listed. Encourage accurate condition descriptions, public or supervised meeting locations and inspection before handover. Avoid displaying private contact information or precise home addresses to a public session. Minors should participate only under appropriate permissions and supervision. For the hackathon, use harmless shape cards rather than actual valuable belongings.

The first version does not claim to verify legal ownership, operate an escrow service, guarantee physical delivery or resolve every dispute. More sophisticated trust and moderation measures are future product work.

## 9. SWAP Live: organized exchange sessions

SWAP Live is a real-time variant for a group of people gathered at an event. It also provides the simplest route for the LiberHack audience to participate without downloading an iOS app.

A session organizer defines the available items and invites participants via a QR code or short link. Participants join, select or receive an assigned item, identify which other available items they would accept, and submit their preferences. When the collection period ends, the system proposes compatible trades. Each matched participant confirms their offer. Once a complete cycle accepts, the participants receive their handover instructions.

The organizer sees the number of participants, the status of preference collection, selected trade cycles and confirmation progress. The session can report proposed, confirmed and physically completed exchanges separately. Unmatched participants keep their items.

For everyday events, participants could bring their own belongings and add them to the session before matching begins. At the hackathon, the organizer preloads the shape cards to avoid time spent on photography, typing, registration or setup during the live minute.

Spectators may view the overall session progress without claiming an item. They do not consume limited participant slots or affect the trade unless they actually enter the session with a valid assigned item.

## 10. The LiberHack public demo

### Goal

Demonstrate the actual multi-person exchange mechanic in front of the jury, with real audience input and a physical exchange. Make it understandable without a technical explanation.

### Materials and preparation

- Ten physical cards with distinct shapes: square, circle, triangle, diamond, star, heart, crescent, hexagon, cross and oval. Six to ten participants are recommended; use fewer if rehearsal shows ten is impractical.
- Willing volunteers recruited before the presentation. Each receives one unique card and joins using the session QR before the live minute starts.
- A preloaded session linking every participant number to their current card. Volunteers can keep their card if they do not want any alternative.
- A short explanation of the rules, provided before the clock begins: select the shapes you would genuinely prefer to your own; you may choose multiple options or none.
- A rehearsed three-person example and a recorded successful run as explicit backups, not substitutes presented as live results.

The cards are a controlled teaching aid, not a claim that arbitrary shape preferences demonstrate real market demand. Use real local exchange needs and real user evidence elsewhere in the pitch. If possible, let the volunteers genuinely exchange the cards, rather than only simulate the handover.

### The one-minute sequence

| Time | Action |
| --- | --- |
| 00–20 seconds | Volunteers submit their acceptable shapes. No registrations, listing creation or lengthy onboarding occur here. |
| 20–25 seconds | Close preference collection and find compatible non-overlapping cycles. |
| 25–35 seconds | Reveal the proposed trade cycles and explain one in a single sentence. |
| 35–45 seconds | Matched volunteers accept or decline their own proposed exchanges. |
| 45–60 seconds | Confirm cycles with unanimous consent; volunteers follow handover instructions and exchange their cards if practical within the time. |

The audience's preferences are not scripted. If participants are slow, use the cutoff to match those who have submitted. If physical movement takes longer than expected, state clearly that a cycle is confirmed and the handover is pending, rather than claiming completion prematurely.

### Example of what a participant receives

Using the three-person example in section 4, Person 1 holds the square and wants the circle. Their offer says: give your square to Person 3 and receive the circle from Person 2. Wait until both other participants have accepted before exchanging.

The offer should tell Person 1: what they give, what they receive, whom to hand their card to, whether everyone has accepted and when the swap can proceed.

### Possible endings

1. **Perfect:** All participants find compatible trades. Reveal the actual count and celebrate the exchange.
2. **Partial:** Several participants match; the others retain their cards. Explain that SWAP finds feasible trades rather than forcing people to accept things they don't want.
3. **No match:** Show the real result and explain why it is correct. If time permits, show a previously rehearsed example clearly identified as a separate test.
4. **Connection or device failure:** Stop debugging onstage. Use the rehearsed local example or recording and explain that it is a fallback. Do not report prerecorded outcomes as live audience participation.

The demo cannot guarantee a successful exchange from arbitrary preferences. More options improve the opportunity for matches; they cannot eliminate the possibility of no cycles. The rehearsed fallback is a safeguard for the presentation, not a claim of live success.

## 11. Five-minute first-round presentation

The jury has no questions in the first round, so the presentation must communicate the problem, mechanism, utility, working product and limitations without relying on Q&A. The public interaction occupies at most one minute.

| Time | Segment | Content |
| --- | --- | --- |
| 0:00–0:30 | Hook | Hold three shape cards and explain how three people's wants make direct bartering impossible. |
| 0:30–1:15 | Problem and solution | Introduce multi-person swapping and the documented Bulgarian reuse context. Explain why existing direct swaps can miss opportunities. |
| 1:15–2:30 | Product showcase | Demonstrate the iOS app: offer an item, express preferences, discover an exchange and see the exact give/receive offer. Keep the event join link available for volunteers. |
| 2:30–3:30 | Public demo | Collect preferences, find trade cycles, obtain unanimous consent and carry out the physical card exchange. |
| 3:30–4:30 | Explain the substance | Describe how AI helps with preferences, how compatible cycles are discovered, how no-match outcomes work and what the product can do in real communities. Include actual test results if available. |
| 4:30–5:00 | Close and buffer | Summarize the value, distinguish observed results from future potential, deliver the closing line and allow for small delays. |

Suggested opening: “Three people. Three objects. Everyone wants something someone else has, but nobody can trade directly. Why should any of them have to buy something new?”

Suggested transition into the live demo: “Instead of showing you another example, let's use your actual preferences. Can SWAP turn this room into a marketplace without money?”

Suggested closing: “Get what you want. Give what you don't. Spend nothing on the exchange.”

The first-round presentation should be self-contained. If selected as a finalist, be ready to answer questions about real-world demand, consent, scalability, item quality, cancellations, marketplace adoption and the difference between AI suggestions and valid exchange cycles.

## 12. Hackathon MVP and scope

The goal is not to ship a complete commercial marketplace during the weekend. It is to prove that circular exchanges can be discovered, accepted and coordinated by real users.

### Essential capabilities

- An iOS product experience in which a user can list an item, express preferences, discover a trade and accept or decline it.
- AI-assisted item recognition and/or preference understanding, with user confirmation and manual input available.
- Ordinary two-person swaps and multi-person exchanges.
- Multiple acceptable preferences per participant.
- A selection of compatible exchanges without allocating an item to multiple participants.
- Clear personalized proposals stating which item is given and which is received.
- Unanimous acceptance within a cycle, cancellation on rejection or expiry, and an accurate no-match outcome.
- A browser-accessible SWAP Live session that participants can join using a QR code.
- A presenter view reporting actual session activity, proposed exchanges, confirmations and completion status.
- A repeatable demonstration with the three-person example and a larger live session.

The iOS experience and browser session should demonstrate the same product behavior. If time runs short, the matching and confirmation experience takes priority over optional marketplace capabilities. A functioning end-to-end live flow is more important than a broad collection of incomplete screens.

### Explicitly excluded from the weekend

Payments, virtual currency, cash top-ups, auctions, shipping arrangements, escrow, item bundles, complex multi-item allocations, social feeds, full chat, public ratings, elaborate profiles, automated market-price valuation, commercial subscriptions and extensive moderation systems.

These are not necessary for demonstrating the central idea. Some may become relevant later, but none is a promised feature.

### Definition of done

The MVP is successful if a group of real participants can offer distinct items, select their genuine acceptable alternatives, receive compatible trade proposals, accept or decline independently and complete a coordinated exchange with accurate status reporting. It must also correctly handle a group for which no exchange exists.

## 13. Real-world Bulgarian relevance and LiberHack alignment

LiberHack requires a working product addressing a real Bulgarian problem. The shape-card demo alone is not enough to establish that relevance.

There is documented local interest in extending the life of used goods. In 2026, the Municipality of Stara Zagora and its partners presented textile-reuse and circular-economy activities through the TEXAD project at Bedechka Fest. The municipality also announced a partnership with Remix on 27 November 2026 to encourage reuse of clothing and accessories through Wear&Share. The latter is a resale-related initiative, not an implementation of SWAP or a documented multi-party barter service.

These examples support the broader relevance of reuse in Bulgaria. They do not prove that multi-person barter is needed, that any named organization would adopt SWAP or that SWAP is more effective than existing programs. Do not present them as partnerships or product validation.

The recommended next validation step is to contact a real Bulgarian student community, local swap organizer or reuse initiative. Ask about actual difficulties people face when exchanging belongings, request a concrete example of an unsuccessful trade and check whether participants would accept multi-party swaps. If possible, test the product on a small set of real voluntarily offered belongings and record the results. Confirm with a LiberHack mentor that the combination of documented context, real user evidence and controlled live demonstration meets the competition's real-case requirement.

### Judging criteria

The official LiberHack regulations, last updated 25 November 2026, allocate the following weights:

| Criterion | Weight | SWAP's opportunity |
| --- | ---: | --- |
| Technical craft and security | 30% | Demonstrate a working matching and confirmation flow, valid exchange cycles and protection against incompatible or duplicate allocations. |
| Radical critical thinking | 30% | Challenge the assumption that exchanging goods requires direct reciprocity or a purchase; support this with real Bulgarian evidence rather than a generalized attack on consumerism. |
| Design and accessibility | 20% | Make a complex exchange understandable and usable by ordinary participants, with low-friction audience entry and no requirement to own an iPhone for the live session. |
| Presentation | 20% | Deliver an audience-driven physical demonstration, explain the actual outcome and make the value memorable within five minutes. |

The regulations require work created during the event and an open-source repository link submitted by Sunday, 29 November 2026 at 13:00 local time. The first round is five minutes including the demo, without questions. The five finalists receive a further six minutes, five of which are jury questions. Verify any event updates with organizers.

Sources:

- LiberHack official website: https://liberhack.org/
- LiberHack official regulations: https://liberhack.org/reglament
- Municipality of Stara Zagora, TEXAD and Bedechka Fest reuse initiative: https://www.starazagora.bg/bg/novini/otpadak-ili-resurs-texad-pokaza-kak-tekstilat-mozhe-da-poluchi-nov-zhivot-po-vreme-na-bedechka-fest-na-zeleno
- Invest Stara Zagora, English-language report on the same initiative: https://invest.starazagora.bg/en/news-and-events/waste-or-resource-texad-showcases-how-textiles-can-be-given-a-new-life-at-bedechka-fest-na-zeleno
- Municipality of Stara Zagora, Wear&Share partnership announcement, 27 November 2026: https://www.starazagora.bg/bg/novini/obshtina-stara-zagora-i-remix-obedinyavat-usiliya-v-podkrepa-na-kauzata-da-zasadim-gora

## 14. How to evaluate SWAP

Compare ordinary two-person exchanges with circular exchanges on the same set of items and explicitly confirmed preferences. The comparison should use the best available set of non-overlapping direct swaps, not an intentionally weak baseline.

Record:

- Number of participants and offered items.
- Number of people who could be matched using only direct swaps.
- Number who could be matched using multi-person swaps under the same preferences.
- Proposed exchanges versus unanimously accepted exchanges versus completed physical handovers.
- Number of people who remain unmatched and why.
- Time needed to express preferences, discover a match and confirm the exchange.
- Rejections, cancellations and instances of unsuitable AI suggestions.

The three-person example has zero compatible direct swaps and three people matched through a cycle. The ten-person example has zero compatible direct swaps and ten people matched in two cycles. These are illustrative test cases with deliberately selected preferences, not empirical market outcomes. Record live results separately.

A successful technical test must include a perfect cycle, competing claims on the same item, independent cycles, partial matching, rejection, withdrawal, duplicate allocation prevention and a situation with no possible exchanges. Do not claim a particular accuracy rate, waste reduction, financial saving or environmental impact without supporting measurements. An item exchanged is an item recirculated, not necessarily an item diverted from landfill.

## 15. Potential beyond the hackathon

Start with a small local community or an organizer running recurring swap sessions. This gives SWAP a concentrated group of participants, clear item availability and a practical handover location. The live-session format can help introduce people to the everyday marketplace.

Future directions could include recurring campus exchanges, community swap events, partnerships with reuse initiatives, broader item categories, improved trust and dispute handling, and larger local exchange networks. Longer-distance delivery, multi-item exchanges and advanced preferences are possible later, but each creates additional coordination risks.

A standalone consumer app or an organizer-oriented service are both plausible product directions. A future revenue model might involve optional organizer tools rather than fees on individual exchanges, but monetization is not agreed, tested or part of the weekend MVP. The priority is to establish that participants find the exchange useful enough to return.

## 16. Decisions, assumptions and unresolved questions

| Topic | Current position |
| --- | --- |
| Project selection | Alexander and Velin both like SWAP and have chosen it as the concept to develop. |
| Product promise | Money-free multi-person exchanges based on voluntary, compatible preferences. No guarantee that everyone matches. |
| Platform | Chosen product scope: native iOS flagship plus browser-based SWAP Live companion, including participant and organizer/presenter experiences. |
| Team approach | AI-assisted development under team name CLAUDEX. |
| Presentation | Five minutes total, with at most one minute of live public participation. |
| Demo material | Shape cards are the recommended approach; the final number of volunteers is subject to rehearsal. |
| Matching objective | Proposed: maximize participants matched, then consider preference satisfaction and coordination simplicity. |
| First audience | Proposed: students and local exchange communities; not yet validated. |
| Bulgarian case | Documented reuse context exists; a concrete case of barter friction and direct user validation still need to be obtained. |
| Actual product results | Not yet measured or verified. |
| Commercial plan | Not decided; intentionally outside the MVP. |

Before the presentation, settle the following practical questions:

1. Which actual Bulgarian community or user can provide evidence of the problem?
2. Can the team demonstrate the complete iOS-to-live-session product experience reliably?
3. How many volunteers can join, express preferences, confirm and physically exchange cards within one minute?
4. Does the matching experience behave correctly when there is no compatible trade, or a participant rejects one?
5. What real test outcomes can the team report, and which claims must remain hypotheses?
6. Have the organizers or a mentor confirmed that the real-world case and demonstration format satisfy the competition rules?

These are genuine open validation and implementation questions, not missing definitions of the concept. The brief specifies the required product experiences and functionality in section 6A but does not prescribe visual design, backend architecture or implementation technologies; those belong in separate planning documents if needed.

---

## The idea in one paragraph

SWAP turns bartering into a coordinated group exchange. People offer something they own and tell the product what they would accept instead. AI helps understand items and preferences, while the matching capability identifies compatible cycles involving two, three or more people. Participants approve their exact offers, and only unanimously accepted cycles proceed to physical handover. SWAP Live makes the same mechanism available to groups in real time. At LiberHack, volunteers use physical shape cards and their phones to demonstrate how seemingly incompatible individual desires can become a real exchange, without anyone paying for the items or being forced into an unwanted trade.
