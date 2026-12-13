# Porthole Brand Guidelines

> **Option 02 — Geometric Craft**

## Identity

- **Product Name:** Porthole
- **Slug / CLI / Cask Name:** `porthole`
- **Tagline:** Mission control for localhost.
- **Short Summary:**
  Porthole is a native macOS menu bar utility and console for local development. Inspect active ports by Git worktree, control Docker Compose and saved stacks, stream live logs, and hand context straight to your AI coding agent.

## Logo & Icon System

### App Icon (`Resources/AppIcon.icns`)
- **Shape:** Standard macOS rounded squircle (1024×1024 master canvas with Apple squircle mask and standard Dock padding).
- **Surface:** Matte slate gradient (`#263040` top → `#151B24` bottom) with subtle studio sheen.
- **Mark:** Centered silver-white circular aperture ring (`#F1F5F9` → `#CBD5E1`) framing two stacked glowing emerald green dots (`#22C55E` / `#30D158`) forming a colon (`:`), symbolizing localhost `:port`.
- **Master Artwork:** `Resources/AppIcon-1024.png` (squircle-masked 1024×1024 PNG) compiled into `Resources/AppIcon.icns`.

### Menu Bar Template Icon (`Resources/MenuBarIconTemplate.pdf` / SwiftUI vector)
- **Style:** Monochrome template mark (`18×18 pt`, crisp vector) so macOS automatically adapts it for light, dark, and translucent menu bars.
- **Mark:** Clean circular ring with centered vertical colon (`:`) / inner port dots, paired with the monospaced active-port count (e.g. `3`).
- **In-App Popover Header:** Uses the same Porthole glyph beside the `Porthole` title.

## Typography

### In-App (Native macOS)
- **Interface & Chrome:** **SF Pro** (SwiftUI `.system`) — native macOS utility hierarchy with zero bundled font overhead.
- **Ports, PIDs, Metrics & Logs:** **SF Mono** with `.monospacedDigit()` (`tabular-nums`) so `:5173`, CPU/RAM counters, timestamps, and menu bar counts never jitter as values update.

### Brand, Wordmark & Marketing (Web / Docs / Releases)
- **Display & Wordmark:** **Satoshi** or **Plus Jakarta Sans** (`Bold`, tight letter-spacing `-0.025em`, Title Case `Porthole`). The circular bowls of the two `o` glyphs echo the porthole aperture mark.
- **Monospace Accent:** **IBM Plex Mono** (`Medium`, `tabular-nums`) for eyebrows (`0.08em` uppercase tracking), port badges (`:5173`), and code snippets.
- **Body Copy:** **Plus Jakarta Sans** or **Inter** (`Regular` / `Medium`).

## Color Palette

| Role | Token / Hex | Usage |
| :--- | :--- | :--- |
| **Canvas** | `#0F141B` | Marketing backgrounds, social previews, hero banners |
| **Surface / Card** | `#171F2A` | Cards, badges, window mockups |
| **Icon Slate Top** | `#263040` | App icon top gradient stop |
| **Icon Slate Bottom** | `#151B24` | App icon bottom gradient stop |
| **Aperture Ring** | `#F1F5F9` → `#CBD5E1` | Primary geometric porthole ring |
| **Primary Text** | `#FFFFFF` | Wordmark and high-emphasis headings |
| **Muted Text** | `#94A3B8` | Taglines, metadata, secondary copy |
| **Live / Running Accent** | `#22C55E` (`#30D158` in-app) | Port colon glow, active server status, healthy badges |
| **Focus / Secondary Accent** | `#38BDF8` | Active selection, starting/updating highlights |
| **Warning / Stopping** | `#F59E0B` | Stopping state, caution notices |

## Voice & Copy Conventions

- Use **Porthole** for user-facing surfaces: app name, Console window title (`Porthole Console`), menu bar popover header, Settings copy, log status hints, AI log export headings (`# Porthole Log Context`, `# Porthole Console Notes`), and `README.md`.
- Keep copy concise, operational, and developer-direct — favor concrete terms (`port`, `worktree`, `stack`, `live logs`) over marketing fluff.
