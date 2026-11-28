# Design system

Loop Line uses matte surfaces, bold rounded headings, and a green route that traces the movement of items. The iOS tab bar uses native Liquid Glass.

## Logo

<p>
  <img src="assets/brand/banner-light.png" width="440" alt="SWAP Chain Link and lowercase wordmark">
  <img src="assets/brand/AppIcon-1024.png" width="96" alt="SWAP app icon">
</p>

- **07B Chain Link:** two rounded links weave through each other. Use the [ink and green mark](assets/brand/logo-mark.svg) on light surfaces and the [cream and green mark](assets/brand/logo-mark-light.svg) on dark surfaces.
- **Wordmark:** lowercase **swap** in the system rounded black weight. Keep the gap between the mark and wordmark tight, and center the mark against the body of the letters.
- **App icon:** near-black and green links on an opaque white tile. Use the [1024 px artwork](assets/brand/AppIcon-1024.png).
- **First launch:** show the official SWAP logo before revealing the intro label.
- **SwiftUI:** the shared logo lives in [LogoMark.swift](../ios/Swap/DesignSystem/LogoMark.swift).

## Colour

[Tokens.swift](../ios/Swap/DesignSystem/Tokens.swift) defines the adaptive colours used by the app.

| Token | Light | Dark | Use |
|---|---|---|---|
| `bone` | `#F2EFE6` | `#0D1712` | Page background |
| `boneDeep` | `#E3DECF` | `#24342B` | Sticker tiles and muted fills |
| `card` | `#FFFFFF` | `#16231C` | Cards |
| `ink` | `#0D1712` | `#F2EFE6` | Primary text and neutral logo link |
| `stone` | `#6B6F68` | `#9AA39C` | Secondary text |
| `swapGreen` | `#00A862` | `#1ED67F` | Primary actions, trade routes and green logo link |
| `lilac` | `#B9B2FF` | `#9F97FF` | Incoming items and other traders |
| `clay` | `#C8553D` | `#C8553D` | Declines and destructive actions |

## Typography and motion

- Use heavy system rounded type for headings and Dynamic Type for interface copy.
- Set codes, counts and timers with monospaced digits.
- Use spring motion and respect Reduce Motion. Give haptic feedback when a trader selects, accepts, confirms or declines.
- Use station dots and item stickers to identify each part of a trade route.

See the [app screenshots](assets/screenshots) for examples.
