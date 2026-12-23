# Chess Ascendra — UI Design System

Source of truth: [`app/lib/core/theme/design_tokens.dart`](app/lib/core/theme/design_tokens.dart) and [`app/lib/core/theme/app_theme.dart`](app/lib/core/theme/app_theme.dart).

## Brand Identity
- **Mark:** Stylized chess King + royal crown + ascending geometric chevron (`AscendraLogoMark` temporary vector placeholder).
- **Android Adaptive Icons:** `ic_launcher_foreground.xml`, `ic_launcher_background.xml`, `ic_launcher_monochrome.xml`, `mipmap-anydpi-v26/ic_launcher.xml`, `drawable/ic_notification.xml`.
- **Manifest:** [`config/branding_manifest.v1.json`](config/branding_manifest.v1.json).

## Palette Tokens
- **Dark Theme (Default):** Background `#0B0D11`, Surface `#13171F`, Card `#191E28`, Elevated `#212734`, Border `#2C3444`, Royal Gold `#C9A646`, Champagne Soft `#E5CC7A`, Ivory Text `#F2EFE9`.
- **Light Theme:** Background `#F5F2EC`, Surface `#FFFFFF`, Card `#FAF8F4`, Border `#D9D2C4`, Bronze Accent `#7F5F10`, Charcoal Text `#15181E`.
- **High-Contrast Mode:** True black/white surfaces, 1.5dp high-visibility borders, `#FFD84D` accent, pure `#FFFFFF` / `#2D4739` board squares.

## Spacing, Radii & Durations
- **Spacing:** `4 / 8 / 12 / 16 / 20 / 28 dp`
- **Radii:** `8 / 10 / 12 / 16 / pill` (restrained — avoids overly bubbly corners)
- **Routine Animation Durations:** `fast 150ms`, `normal 220ms`, `slow 300ms`, `splash 550ms` (honors `Reduced Motion` and `Animation Speed 0.5x–2.0x`)
- **Touch Targets:** Minimum `48 × 46 dp` on buttons; adequate padding on list/nav rows.

## Theme Interpolation Parity Guarantee
Both `dark()` and `light()` (and their `highContrast` variants) derive every `TextStyle` from `base.textTheme.*?.copyWith(...)` inside a single `_buildTheme()` helper, preventing `Failed to interpolate TextStyles with different inherit values` exceptions during live theme switches.
