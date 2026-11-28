# Design system

**Feel:** quiet luxury in native iOS 26 Liquid Glass, somewhere between Apple Wallet and Aesop. Lots of space, few colours, perfect alignment and soft depth. **No yellow, anywhere.**

## Logo

<p>
  <img src="assets/brand/logo-mark.svg" width="96" alt="SWAP logo mark">
  &nbsp;&nbsp;
  <img src="assets/brand/AppIcon-1024.png" width="96" alt="SWAP app icon">
</p>

- **Mark:** two chunky rounded arrows forming a clockwise circle. The top arrow is the deep colour and the bottom arrow the light colour. Geometry is in [`logo-mark.svg`](assets/brand/logo-mark.svg) (viewBox 100, stroke 12.5, round caps).
- **Wordmark:** lowercase **swap** in SF Pro Display Bold with −4% tracking.
- **App icon:** an Emerald gradient tile with white and Mint arrows.
- **In code:** `LogoMark` in `DesignSystem/LogoMark.swift`, which animates on onboarding.

## Colour tokens

Defined in `DesignSystem/Tokens.swift`. Never hard-code colours.

| Token | Light | Dark | Use |
|---|---|---|---|
| evergreen | `#0B3D2E` | `#0B3D2E` | Brand colour, top arrow, primary buttons |
| emerald | `#157A5C` | `#2FB383` | Accent, links, selected |
| jade | `#2FB383` | `#3FCF9A` | Success, accepted, bottom arrow |
| mint | `#9EE8C8` | `#9EE8C8` | Soft highlights, glass tints |
| pearl | `#F4F6F3` | `#06110D` | App background |
| paper | `#FFFFFF` | `#0E1C17` | Cards |
| ink | `#0B1A15` | `#EEF3F0` | Primary text |
| stone | `#5E6B65` | `#9AA8A1` | Secondary text |
| hairline | `#E1E7E2` | `#1F2E28` | Separators |
| clay | `#B5483A` | `#E0705F` | Decline and destructive actions **only** |

Backgrounds get a subtle emerald-to-mint radial glow (`GlowBackground`) so the glass has something to read against. A screen is never flat white.

## Type

- **New York** (serif, semibold) for large titles and hero numbers. This is the luxury note.
- **SF Pro** for everything else, with Dynamic Type throughout.
- **Monospaced digits** for codes, counts and timers.

## Glass and motion

- Native Liquid Glass: `glassEffect(.regular.tint(…).interactive())`, `GlassEffectContainer`, `.glass` and `.glassProminent` buttons, the system glass tab bar, and `.searchable`.
- **Springs only:** `.smooth`, `.snappy` and `.bouncy(extraBounce: 0.1)`. Also `matchedGeometryEffect`, `.contentTransition(.numericText())` and `symbolEffect`.
- **Haptics:** selection on chips, success on accept and confirm, warning on decline.
- **Cycle ring** (`CycleRing.swift`): participants sit around a circle and the item hops along the arrows. Labels hide at accessibility text sizes.
- **Accessibility:** Reduce Motion swaps hops for fades, and every control has a label.

## Screens

See [`assets/screenshots/`](assets/screenshots): 21 light-mode screens and 4 dark-mode screens.
