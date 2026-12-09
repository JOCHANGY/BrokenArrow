<div align="center">

# RestedArrow

**Smart-syncing, minimalist leveling UI, 3D arrow, and dashed map overlays for World of Warcraft: Forever — powered by your installed RestedXP guides and QuestieDB.**

![WoW Interface](https://img.shields.io/badge/WoW_Forever-16001_%7C_11509-4fd1c5?style=flat-square)
![Version](https://img.shields.io/badge/version-1.0.0-f6e05e?style=flat-square)
![Requires](https://img.shields.io/badge/requires-RXPGuides-60a5fa?style=flat-square)
![Optional](https://img.shields.io/badge/enriched_by-QuestieDB-4ade80?style=flat-square)
![Language](https://img.shields.io/badge/Lua-5.1-a855f7?style=flat-square)

[Features](#features) • [Sync Modes](#sync-modes) • [Installation](#installation) • [Commands & Controls](#slash-commands) • [Architecture](#architecture) • [Troubleshooting](#troubleshooting)

</div>

---

> [!IMPORTANT]
> **No proprietary guide data is included in this repository.**  
> RestedArrow is a standalone runtime companion addon (`## Dependencies: RXPGuides`). It does not bundle, copy, redistribute, or decrypt RestedXP guides. It only reads the free and paid guides **already authorized and loaded** by your own installed copy of `RXPGuides` in Lua memory (`_G.RXP`), and hides RestedXP's native windows non-destructively (toggleable any time via `/ra rxp`).

---

## Why RestedArrow?

**RestedXP** provides some of the fastest questing routes in Classic/Forever, but linear routes frequently stall if you start mid-guide, spam dungeons, outlevel a zone, or skip a prerequisite chain — and its default UI can feel heavy. **RestedArrow** keeps your exact RestedXP routes while replacing the frontend and tracking engine with:

- **Live quest-state & level synchronization** — skips already-completed quests, satisfied `.xp` / `#maxlevel` grinds, obsolete breadcrumbs, and orphaned travel steps behind completed quests.
- **Prerequisite chain auditing & Catch-Up routing** — flags unreachable quests via `QuestieDB` and generates temporary one-click Catch-Up mini-routes back to missing starter NPCs.
- **Clean, compact UX inspired by Follow The Arrow** — dark slate-glass window, color-coded pill badges, inline progress bars, docked combat-safe item/target bar, animated 3D arrow, and dashed World Map & Minimap route overlays.
- **Always up to date** — when you update `RXPGuides` or import new guides, RestedArrow immediately picks them up.

<!--
## Screenshots

Add in-game screenshots to `docs/screenshots/` and uncomment below:

| Main Window & 3D Arrow | Smart Guide Picker | World Map Dashed Overlay |
| :---: | :---: | :---: |
| ![Main Window](docs/screenshots/main-window.png) | ![Guide Picker](docs/screenshots/guide-picker.png) | ![Map Overlay](docs/screenshots/map-overlay.png) |
-->

---

## Features

### Smart Sync & Chapter Scoring
- **Smart Guide Picker (`/ra pick`):** Ranks all loaded Forever RestedXP chapters against your **current level**, **% of quests already completed**, **active & ready-to-turn-in quests in your quest log**, **missing prerequisites**, and **current zone proximity**. Includes category tabs (`All`, `Speedrun`, `Dungeons`, `Skyborne`, `Class / AoE`, `Hardcore`, `Endgame`), search, `Hide completed`, and staggered cross-frame lazy parsing so opening the picker never stutters.
- **First-Run Welcome / Quick Start:** Auto-loads the best starter guide for level 1–2 characters, or shows a Quick Start prompt for characters already partway through leveling.
- **Orphan Travel Auto-Pruner:** Automatically skips obsolete `.goto`, vendor, hearth, and prep steps that sit behind already-completed quests, without skipping active travel leading into your next real objective.
- **Obsolete Chain Auto-Skip:** Automatically skips optional breadcrumbs whose target quest is already active/completed, plus mutually exclusive or superseded quests.
- **Live `.xp` & `#maxlevel` Awareness:** Evaluates RXP grind targets (`level`, `+xp`, `-xp`, fractional %) against your actual XP and automatically advances when you are ahead on level.
- **Held Turn-In Transparency:** Displays a compact alert pill when completed quests in your log are intentionally held by RestedXP for a later batched turn-in (hover for the full breakdown, click to peek at the turn-in step).

### Prompted Sync Choices
- **Chain-Safe Low-Level Quest Skipper (`/ra low`):** Prompts on guide start and level-up when gray or green quests appear ahead. Automatically protects quests that are prerequisites for higher-level quests in the chain and quests ready to turn in, with toggles for `Keep Class Quests`, `Keep Dungeon Quests`, and safe `Abandon Gray in Log`.
- **Missing Prerequisite Auditor & Catch-Up Builder (`/ra prereqs`):** Scans upcoming `.accept` steps from your current step onward via `QuestieDB`, traces recursive root prerequisites, and lets you either **Skip Selected** or **Build Catch-Up Route** — injecting temporary synthetic `ACCEPT → OBJ → TURN IN` steps with starter/finisher NPC waypoints straight onto your 3D arrow and dashed map overlay.

### Modern UI, 3D Arrow & Dashed Map Overlays
- **Minimalist Guide Window:** Dark slate-glass theme with color-coded action pills (`ACCEPT`, `TURN IN`, `OBJ`, `LOOT`, `GO`, `FLY`, `FP`, `BIND`, `HEARTH`, `TRAIN`, `VENDOR`, `XP`, `CATCH-UP`, `NOTE`), quest level difficulty tags, inline progress bars, pinned ongoing (`#sticky`) steps, upcoming peek cards, minimize mode, resize handle, and taint-free right-click context menus.
- **Docked Quick Action Bar:** Combat-safe (`SecureActionButtonTemplate`) bar with up to two active quest-item / Hearthstone / spell slots (with cooldown sweep and stack counts) plus a `/targetexact` NPC/mob button that highlights green when targeted.
- **Original 3D Directional Arrow:** Smoothly rotated bevelled chevron (`Media/Arrow3D.tga`) with facing-angle color interpolation (red → amber → green), subtle on-course pulse, distance + speed-based **ETA**, bouncing arrival down-arrow (`Media/ArrowDown.tga`), `#loop` waypoint cycling, and clean status pills (`OTHER CONTINENT`, `OTHER ZONE`, `IN INSTANCE`, `MANUAL STEP`, `GUIDE COMPLETE`).
- **World Map & Minimap Route Overlay:** Outlined dashed route legs with directional arrowheads connecting upcoming active steps, numbered category-colored pins, pulsing glow halo on the active pin, translucent area radius circles, player lead line, interactive pin hover tooltips, rotating-minimap support, and analytical circular clipping.
- **Optional QoL Automation:** Step-scoped auto-accept, auto-turn-in (respecting RXP reward picks), Hearthstone bind, flight master gossip, and gray junk vendor selling (with upcoming guide item protection and Shift-to-pause). **Disabled by default** so it never fights `RXPGuides` or `Leatrix Plus`.
- **WoW Forever (`16001`) Ready:** Built on modern `C_QuestLog`, `C_Map`, `C_Spell`, `C_Item`, `C_Container`, and `BackdropTemplate`, with `canaccessvalue` secret-value guards throughout coordinate and UI paths.

---

## Sync Modes

Switch modes any time in **`/ra settings` → Smart Sync**:

| Mode | Completed & Obsolete Quests | Orphan Travel & Satisfied Grinds | Gray / Green Quests | Missing Prerequisites |
| :--- | :---: | :---: | :--- | :--- |
| **Prompted** *(Default)* | Auto-skip | Auto-skip | Non-intrusive prompt + alert pill *(chains protected)* | Prompt + alert pill *(Skip or Catch-Up)* |
| **Aggressive** | Auto-skip | Auto-skip | Silently auto-skip gray *(chains protected)* | Silently auto-skip unreachable |
| **Advisory** | Auto-skip | Optional | Tagged with level badges only | Tagged with `PREREQ!` badge only |

---

## Requirements

| Addon | Status | Purpose |
| :--- | :---: | :--- |
| **RestedXP Guides (`RXPGuides`)** | **Required** | Supplies loaded free & imported paid Forever routes + `HereBeDragons-2.0` |
| **QuestieDB** | **Recommended** | Enables quest levels, prerequisite chain auditing, obsolete breadcrumb/exclusive checks, and Catch-Up NPC coordinates |
| **Questie / InFlight** | Optional | Compatible optional integrations |

---

## Installation

### Option 1 — Download Release (Recommended)
1. Download the latest release `.zip` from the [Releases](../../releases) page.
2. Extract the archive into your WoW Forever `AddOns` directory so the `.toc` path is:
   ```text
   <WoW Directory>/_forever_/Interface/AddOns/RestedArrow/RestedArrow.toc
   ```
   *(Make sure the folder is named exactly `RestedArrow` to match `RestedArrow.toc`, not `BrokenArrow-main`.)*
3. Launch World of Warcraft: Forever (or `/reload`) and verify **RestedArrow**, **RXPGuides**, and *(recommended)* **QuestieDB** are enabled.

### Option 2 — Clone with Git
```bash
git clone https://github.com/JOCHANGY/BrokenArrow.git "<WoW Directory>/_forever_/Interface/AddOns/RestedArrow"
```

### Verify Your Setup
Run `/ra status` in-game to confirm `RXPGuides` guide count and `QuestieDB` connection:
```text
RestedArrow: v1.0.0 | RXPGuides: OK (XX guides indexed) | QuestieDB: OK | Sync Mode: prompt
```

---

## Slash Commands

Aliases: **`/ra`** or **`/restedarrow`**

| Command | Description |
| :--- | :--- |
| `/ra` | Toggle main guide window |
| `/ra show` / `/ra hide` | Explicitly show or hide main guide window |
| `/ra sync` | Run Smart Sync on the active guide |
| `/ra pick` | Open the Smart Guide Picker *(aliases: `picker`, `guides`)* |
| `/ra next` / `/ra prev` | Browse to the next / previous step |
| `/ra step <N>` | Jump directly to step `N` |
| `/ra low` | Open the Low-Level (gray/green) Quest Skipper |
| `/ra prereqs` | Open the Missing Prerequisite Auditor & Catch-Up builder |
| `/ra clearcatchup` | Clear the active temporary Catch-Up route |
| `/ra arrow` | Toggle the 3D navigation arrow |
| `/ra lock` | Lock or unlock both the main window and 3D arrow |
| `/ra rxp` | Toggle native RestedXP UI, arrow, and map pin visibility |
| `/ra settings` | Open the Settings panel *(aliases: `config`, `options`)* |
| `/ra reset` | Reset progress for the current guide (`/ra reset all` for all guides & skips) |
| `/ra status` | Print version, guide count, QuestieDB status, and active guide stats |
| `/ra debug` | Toggle verbose debug logging in chat |

### Minimap Button Controls
- **Left-Click:** Toggle main guide window
- **Right-Click:** Open Smart Guide Picker
- **Shift + Left-Click:** Run Smart Sync
- **Middle-Click:** Open Settings
- **Drag:** Reposition around the minimap rim

### Keybindings
Configurable in **Options → Keybindings → AddOns → RestedArrow**:
- Toggle Guide Window
- Run Smart Sync
- Next Step / Previous Step
- Toggle Complete Manual Step
- Use Step Quest Item
- Target Step NPC / Mob

---

## Architecture

```mermaid
flowchart LR
    RXP["RXPGuides (_G.RXP)"] --> Adapter["Core/RXPAdapter.lua"]
    QDB["QuestieDB (Optional)"] --> Bridge["Core/QuestDBBridge.lua"]
    WOW["WoW C_QuestLog / C_Map"] --> State["Core/QuestState.lua"]

    Adapter --> Sync["Core/SyncEngine.lua"]
    Bridge --> Auditor["Core/PrereqAuditor.lua"]
    State --> Auditor
    State --> Sync
    Auditor --> Sync

    Sync --> Win["UI/MainWindow + StepList"]
    Sync --> Bar["UI/ActionBar (Secure)"]
    Sync --> Arrow["UI/GuideArrow (3D)"]
    Sync --> Map["UI/MapOverlay (World + Mini)"]
    Sync --> Picker["UI/GuidePicker"]
    Sync --> Prompts["UI/Prompts (Low + Prereqs)"]
```

### Project Layout

```text
RestedArrow/
├── RestedArrow.toc          # Addon manifest (Interface 16001, 11509)
├── Bindings.xml             # Custom keybindings
├── Core/
│   ├── Init.lua             # Bootstrap, event bus, debounced refresh, safe API wrappers
│   ├── SavedVariables.lua   # RestedArrowDB & RestedArrowCharDB defaults and resets
│   ├── QuestState.lua       # Per-frame cached C_QuestLog queries & difficulty math
│   ├── QuestDBBridge.lua    # Optional LibQuestieDB / QuestDB / NpcDB / ZoneDB bridge
│   ├── TextFormatter.lua    # RXP color tag mapping, markup stripping, ETA/distance format
│   ├── RXPAdapter.lua       # Live _G.RXP reader, lazy parser, native UI suppression
│   ├── PrereqAuditor.lua    # Chain auditor, prereq protection, Catch-Up step builder
│   ├── SyncEngine.lua       # Guide scorer, step/segment evaluator, orphan travel pruner
│   ├── Automation.lua       # Optional step-scoped quest/gossip/vendor automation
│   └── SlashCommands.lua    # /ra and /restedarrow CLI handlers
├── UI/
│   ├── Theme.lua            # Dark slate-glass palette, widgets, taint-free context menu
│   ├── MainWindow.lua       # Main frame, progress bar, alert pills, slim scroll bar
│   ├── StepList.lua         # Recycled card & segment row renderer
│   ├── ActionBar.lua        # Combat-safe quest item / spell & /targetexact buttons
│   ├── GuideArrow.lua       # Smooth rotated 3D arrow, arrival bounce, status pills
│   ├── MapOverlay.lua       # World Map & Minimap dashed routes, pins & area circles
│   ├── GuidePicker.lua      # Visual Smart Guide Picker & Welcome popup
│   ├── Prompts.lua          # Low-Level Quest Skipper & Missing Prereq Auditor dialogs
│   ├── MinimapButton.lua    # Draggable circular minimap button
│   └── Settings.lua         # 6-tab in-game settings panel
└── Media/                   # Original procedural 32-bit BGRA TGA textures
    ├── Arrow3D.tga
    ├── ArrowDown.tga
    ├── BadgeGlow.tga
    ├── CircleFill.tga
    └── CircleRing.tga
```

### SavedVariables
- **`RestedArrowDB`** *(Account-wide)* — UI layout, opacity, font scale, sync mode, arrow settings, map overlay settings, automation toggles, and native RXP visibility preferences.
- **`RestedArrowCharDB`** *(Per-character)* — Active guide key, step positions, browse states, manual overrides, skipped/kept quests, dismissed prompt levels, cached flight paths, and active Catch-Up queue.

---

## Troubleshooting

- **Paid / imported 20–60 guides aren't listed in `/ra pick`:**  
  Import them inside `RXPGuides` first. Run `/ra rxp` to temporarily reveal RestedXP's UI, finish importing, run `/ra rxp` again to hide it, then click **Rescan RXP Guides** in **`/ra settings` → RestedXP**.
- **Duplicate auto-accept or auto-turn-in:**  
  RestedArrow's built-in automation is **off by default**. If you enable it in **`/ra settings` → Automation**, disable duplicate quest automation in `RXPGuides` or `Leatrix Plus` (or hold `Shift` while interacting with NPCs to pause).
- **Prerequisite auditing or Catch-Up coordinates unavailable:**  
  Verify `QuestieDB` is installed and enabled, then check `/ra status` (`QuestieDB: OK`).
- **Want to go back to native RestedXP UI?**  
  Run `/ra rxp` in-game to immediately restore RestedXP's windows, arrow, and map pins, or disable `RestedArrow` on the character select screen.

---

## Contributing & Bug Reports

Issues and pull requests are welcome! When reporting a bug, please include:
1. Output of **`/ra status`**
2. The exact Lua stack trace (e.g., from **BugSack / BugGrabber** or `/console scriptErrors 1`)
3. Active guide name, step number, player level, and whether `QuestieDB` is enabled

---

## Credits & Disclaimer

- Route concept powered at runtime by user-installed **RestedXP Guides** (`RXPGuides`).
- UI/UX philosophy inspired by **Follow The Arrow** (by Harldan) and prerequisite sync concepts inspired by **Questweaver**.
- Optional quest database enrichment powered by **QuestieDB** (`LibQuestieDB`).
- All textures in `Media/` are original procedural assets.
- World of Warcraft is a registered trademark of Blizzard Entertainment, Inc. RestedArrow is an independent, unofficial fan project not affiliated with Blizzard Entertainment or RestedXP.

## License

Add your preferred license file (for example, `MIT` or `GPL-3.0`) to the repository root before publishing and update this section accordingly.
