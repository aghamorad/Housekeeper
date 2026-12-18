# Housekeeper — design truth

Surface mode: **Operate**. Scanability, speed and native clarity outrank
decoration. This is a utility used in a hurry, often while something is broken.

## Identity
- Signature colour: refined oxblood/burgundy (`HousekeepingPalette`), luminous warm
  alabaster in Light Mode, deep obsidian-merlot in Dark Mode.
- Native macOS 26/27 Liquid Glass ("Golden Gate") chrome: translucent `.sidebar`
  vibrancy behind a full-size transparent titlebar, floating `GlassEffectContainer`
  toolbar capsules, interactive `.glassEffect` navigation/action/hero surfaces, and
  crisp low-noise translucent content surfaces (never heavy blur on 100 scrolling
  list rows — `0.0%` idle CPU and lean RAM).
- One mascot: the red octopus housekeeper, drawn from the single supplied icon.
- Type: `Avenir Next` (clean geometric humanist sans) with tight tracking in
  Liquid Glass mode, paired with tabular figures (`monospacedDigit`) and
  `.numericText()` transitions for metrics; a restrained classic face in
  Classic 9 mode.

## Rules
- One primary action per screen. Secondary controls are frosted glass capsules;
  navigation lives in the sidebar, not in a 3-row action bar.
- Destructive actions are **filled crimson glass** (`ThemeButton(isDestructive: true)`),
  never the accent colour and never a grey button with red text.
- Simple by default: cleaning and uninstalling go straight to macOS Trash unless
  the user opts into Quarantine Safety Net (offered once on first launch, toggleable
  in Settings).
- Cards group a thing; never nest a card in a card.
- Numbers use tabular figures. Counts never jitter.
- No emoji icons. SF Symbols only.
- Motion is event-driven, 150–300 ms, GPU properties only, and stops at idle (`0.0%` CPU).

## Learned taste rules
- **2026-11-24 — never reframe supplied artwork.** The supplied `AppIcon.icns`
  already contains its own liquid-glass squircle. Resampling it into a generated
  icon frame makes the art smaller inside a second box. Copy the file unchanged
  and verify the checksum.
- **2026-11-24 — button overload reads as distrust.** On Clean Up and Quarantine,
  reduce to the acts that matter: restore (accent) and delete (red). Move rare,
  irreversible bulk actions to a quiet text link, not a third filled button.
- **2026-11-24 — never touch a developer's signature.** Clearing a download flag
  is not "repairing" an app. A screen named Repair invited the app to rewrite
  signatures and broke Chrome. Favour the narrowest true operation, and say what
  it does not do.
- **2026-11-28 — true floating rounded Liquid Glass, never flat muddy brown boxes.**
  Morad explicitly asked for sleeker, more modern macOS 26/27 ("Golden Gate") aesthetics
  with generous rounded edges while preserving `0.0%` idle CPU and lean RAM. Use a
  floating inset `22pt` Liquid Glass sidebar (no harsh full-height edge divider),
  translucent obsidian/alabaster window grounds, generous `18–22pt` continuous squircle
  cards with concentric inner radii, full `Capsule` buttons/pills/search bars, and
  vibrant ruby-oxblood jewel accents instead of painting every surface flat brown.
- **2026-12-06 — menu bar footer stays a single 4-button row.** Keep the menu-bar
  popover sleek and uncluttered: the bottom launcher holds exactly one row of four
  buttons — **Open App**, **Free RAM**, **Route Sweep**, and **Speed Test** — with
  no multi-row grid or "More Tools" expansion drawer. Everything else lives inside
  the main Housekeeper window.
- **2026-12-17 — sleek Avenir Next typography, specular hover sheen, and 0.0% idle motion.**
  Use `Avenir Next` across `UIStyle.liquidGlass` headers, buttons, and sidebar rows,
  event-driven specular glass sheen sweeps + `.symbolEffect(.bounce.up)` on press,
  and never compromise `0.0%` idle CPU when parked in the menu bar.
- **2026-12-18 — Route Sweep never squeezes; Advanced opens on individual datacenters.**
  Below 860pt content width, switch to a Setup / Results single pane with the run
  bar always visible; secondary toolbar actions become 44pt icon-only glass capsules
  with help labels (never clip the words). Advanced mode must show datacenters
  individually and keep the picked representative per city. A list is never a
  nested scroll view inside a fixed-height column — it lives in the column's one
  scroll view.

- **2026-12-19 — menu-bar-only means invisible everywhere.** A menu-bar-only app
  must not appear in the Dock, Dock Recents, or Command-Tab. Launch it as
  `LSUIElement` and only switch to `.regular` when the user turns Show in Dock on;
  remove the app's own Dock `recent-apps` tile when it is off.

- **2026-12-19 — calm by default, zoom everywhere.** The sidebar is hideable
  (top-bar button + ⌥⌘S) and its secondary groups default collapsed; the
  reader's saved open/closed choice survives updates because the sidebar keeps
  the original `housekeeper.networkExpanded` / `housekeeper.sidebarMoreTools`
  keys (never a renamed reset key), and the workspace never auto-expands
  sidebar groups. The dashboard's long utility
  grid starts collapsed and does not repeat the window title. Every explicit
  point-size font must use `zoomSystemFont` / `zoomCustomFont` so ⌘+ / ⌘-
  visibly resizes the whole interface.
