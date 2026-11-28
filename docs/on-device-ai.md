# On-device AI

SWAP's AI lives in [`ios/Swap/Intelligence`](../ios/Swap/Intelligence). Its rule is simple: **it suggests, the user decides.**

## Features

| Feature | Where | What it does |
|---|---|---|
| **Wants → suggestions** | Wants tab | Maps a request such as "anything for my desk setup, compact" to **real listings**. Each suggestion comes with a short reason, and the user taps to add it to their picks. |
| **Listing draft** | My item → photo | Uses Vision to suggest a title and category from a photo, plus a neutral question about condition. It never states the condition or defects itself. |
| **Unblockers** | No-match screen | "Add this to open a loop": extra listings that would close a cycle given everyone's current picks. Shortest loops come first. |
| **Proposal explainer** | Proposal card | One plain sentence such as "You give your Sony headphones to Maria and get Velin's Keychron keyboard. 3 people, nobody pays." |

Wants is the item discovery destination. A request or tappable example search returns matching
published items. **Search more items** loads another page and ranks the expanded set on-device.
Adding a suggestion drafts a pick for the selected offer. **Save wants** sends the trader’s
confirmed picks and request to the marketplace server.

**Mystery gift** randomly reveals an unpicked item from another trader whose estimated range
contains the midpoint of the selected published offer’s range, in the same currency. The trader
reviews the revealed item and estimate before explicitly adding and saving it. In an item’s details,
**Report estimate** collects a reason and optional suggested value for review.

## Guardrails

- **On the device only.** It uses Apple Foundation Models when they're available and Vision for photos. It makes no network calls and has no paid API.
- **Never writes to the store.** Suggestions become preferences only when the user confirms them.
- **Grounded.** It only suggests items from the current available listings. Unavailable items and items that match a deal-breaker are filtered out.
- **Reasons grounded in listings.** The model ranks listing IDs. SWAP writes each reason from actual listing evidence or shows its category.
- **Injection-resistant.** Listing text is treated as data, and known prompt-injection patterns are filtered out.
- **Deadline.** Every call finishes within **8 s**. On timeout, cancellation or a busy model, it falls back to the deterministic basic path.
- **Kill switch.** The offline demo's Profile toggle can force keyword matching. Its Wants screen marks keyword results.
- **Deterministic explainer.** The proposal sentence is a template, because the model garbled facts in evals and this sentence sits on the accept/decline card.
- **Private logs.** Nothing user-written is logged publicly.

## Fallbacks

| Situation | Behaviour |
|---|---|
| Apple Intelligence unavailable or off | Basic keyword and category matching |
| First ~1 minute after a simulator boot | Model calls time out and fall back to basic, flagged "timed out" |
| Vision can't classify (e.g. in the simulator) | The draft comes back empty and the user types the details |
| Model already busy | The new call goes straight to basic |

## Quality

Every feature has fixtures in `IntelligenceEvals.swift` (DEBUG builds only). **52 of 52 pass.** Full tables and latencies are in [ai-evals.md](ai-evals.md).
