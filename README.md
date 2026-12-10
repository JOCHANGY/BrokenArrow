<div align="center">

# RestedArrow (`BrokenArrow`)

**Standalone multi-quest batch router, smart-syncing minimalist leveling UI, 3D navigation arrow, and dashed World Map & Minimap overlays for World of Warcraft: Forever — works standalone with QuestieDB / Quest Log or with installed RestedXP guides.**

![WoW Interface](https://img.shields.io/badge/WoW_Forever-16001_%7C_11509-4fd1c5?style=flat-square)
![Version](https://img.shields.io/badge/version-1.2.0-f6e05e?style=flat-square)
![Dependencies](https://img.shields.io/badge/dependencies-none_(self--contained)-4ade80?style=flat-square)
![Optional](https://img.shields.io/badge/optional-QuestieDB_%7C_RXPGuides-60a5fa?style=flat-square)
![License](https://img.shields.io/badge/license-GPLv3-38bdf8?style=flat-square)
![Language](https://img.shields.io/badge/Lua-5.1-a855f7?style=flat-square)

[Dependencies & Optimal Setup](#dependencies--optimal-setup) • [Features](#features) • [Guide Sources & Modes](#guide-sources--modes) • [Installation](#installation) • [Commands & Controls](#commands--controls) • [Architecture](#architecture) • [Troubleshooting](#troubleshooting)

</div>

---

> [!IMPORTANT]
> **Self-contained out of the box — zero other addons required on WoW Forever (and no proprietary guide data included).**  
> Starting in **v1.2.0**, RestedArrow bundles a private, stripped baked quest coordinate database snapshot (derived from **QuestieDB v1.1.12** for WoW Forever, under GPLv3) plus a built-in cross-zone coordinate bridge (`Core/WorldMapMath.lua`). Install **only RestedArrow** and you get full **Dynamic Zone Auto-Routing (`ZONE`)**, **Quest Log routing (`LOG`)**, cross-zone **3D navigation arrows**, and **World Map / Minimap overlays** immediately. If you already have standalone **`QuestieDB`**, **`Questie`**, or **`HereBeDragons-2.0`** installed, RestedArrow skips initializing its embedded copy and uses the external addon automatically. When optional **`RXPGuides`** is installed, RestedArrow reads only the free and imported guides already loaded in Lua memory (`_G.RXP`), and hides RestedXP's native UI non-destructively (toggleable anytime via `/ra rxp`).

> [!NOTE]
> This repository is named **BrokenArrow**, while the addon manifest and namespace are **RestedArrow** (`RestedArrow.toc`). When installing into WoW, the folder inside `Interface/AddOns/` **must be named `RestedArrow`**.

---

## Why RestedArrow?

Linear leveling routes often force one quest at a time or stall when you enter mid-guide, run dungeons, outlevel a zone, grab side quests, or miss a prerequisite chain — and not everyone wants to require `RXPGuides`. RestedArrow brings modern batch routing whether you run standalone or on top of RestedXP:

- **Runs Completely Standalone** — auto-boots with zero polling delay into **Dynamic Zone Auto-Router** (`QuestieDB` / legacy `Questie`) or **Quest Log Only Router** when `RXPGuides` is not installed.
- **Smart Batch Multi-Quest Routing (`Core/RouteOptimizer.lua`)** — sweeps nearby hub pickups and ready turn-ins first, clusters overlapping objectives, optionally folds in extra quests from your quest log, and orders stops with a 3-stage open TSP solver (`2-Opt` + `Or-Opt`) anchored back toward your turn-in hub.
- **1:1 World Map & Minimap Route Overlays (`UI/MapOverlay.lua`)** — dynamically layered above Blizzard `MapCanvas` exploration tiles and addon pins (`FrameLevel >= 2800`), showing numbered stops (`1, 2, 3...`), dimmed queued preview stops (`~N`), outlined dashed legs with endpoint + mid-leg directional chevrons, and a live player lead arrow.
- **Live Quest-State & Level Sync** *(with optional `RXPGuides`)* — skips completed quests, satisfied `.xp` / `#maxlevel` requirements, known flight paths, bound hearthstones, obsolete breadcrumbs/exclusive quests, and orphaned travel steps, plus recursive prerequisite auditing and Catch-Up mini-routes.
- **Compact Dark UI Inspired by Follow The Arrow** — slate-glass window, color-coded pill badges, inline progress bars, docked combat-safe quest-item/target action bar, and animated 3D directional arrow.

---

## Features

### Standalone Modes (No `RXPGuides` Required)
- **Dynamic Zone Auto-Router (`/ra zone`):**
  - Lazily indexes all quests in `LibQuestieDB` (`QuestieDB` v12+), global `QuestDB`, or legacy `Questie` (`QuestieLoader:ImportModule("QuestieDB")`) across frames (`350` quests/tick, non-blocking) by starter `uiMapID`.
  - Automatically switches routes as you travel into a new zone (`Auto: <Zone Name>`), filtering by your **faction, race, class, player level**, live **prerequisites** (`preQuestSingle`, `preQuestGroup`, `parentQuest`, `availableStartingWith`), **obsolete breadcrumbs/exclusives**, **repeatables**, **item-started drops** (only shown if you hold the starter item), and configurable toggles for **gray quests**, **profession quests**, **dungeon quests**, **seasonal/event quests**, and **max levels above player** (default `+3`).
  - Merges available zone pickups seamlessly with your active **Quest Log** objectives and ready turn-ins, tracks zone completion `%` in the progress bar, and gracefully falls back to Quest Log routing if `QuestieDB` is not installed.
- **Quest Log Only Router (`/ra questlog`):**
  - Routes **only** the quests currently in your quest log in shortest-path order using the built-in Forever database (or your external `QuestieDB` / `Questie` install when present, with `C_QuestLog.GetNextWaypoint` fallback).
  - Any quest without database coordinates (such as brand-new custom quests not yet in the bundled snapshot) still displays with live progress bars (`MANUAL STEP` on the arrow).
- **Instant Standalone Boot:** Skips the RestedXP load-polling timer when `RXPGuides` is absent so the window, arrow, and map overlays initialize immediately on login.

### Smart Batch Multi-Quest Routing
- **Three-Stage Optimal Ordering:**
  1. **Hub Sweep:** When standing in or near a town/camp (`<= 120 yd`), sweeps all nearby ready turn-ins, available pickups, and optional Flight Path / Hearthstone bind steps (default `220 yd`, transitively chained across adjacent NPCs up to `320 yd`), prioritizing `TURN IN` before `ACCEPT` at the same NPC so follow-ups unlock on the spot.
  2. **Open-Loop Field TSP (`SolveOpenTSP`):** Clusters overlapping objective camps (default `100 yd`) and hub NPCs (default `55 yd`), then orders up to `24` waypoint stops with multi-start Nearest Neighbor (`5` seeds), **2-Opt** edge reversal (up to `20` passes), and **1-node Or-Opt** relocation anchored back toward your return turn-in hub centroid (`0.70` weight). Any ready turn-in lying along a leg (`<= 90 yd` detour) is spliced in automatically.
  3. **Batched Turn-Ins & Queued Previews:** Appends remaining distant turn-ins in shortest order, followed by optional dimmed `~N` preview stops (`AFTER PICKUP`, `AFTER OBJ`, `FOLLOW-UP`) unlocked by your current batch.
- **Live Prerequisite Safety:** With `QuestieDB`, checks exact live completion of prerequisites before batching a pickup. Without `QuestieDB`, guards against same-step and same-NPC (`<= 25 yd`) unfinished turn-in chains.
- **Extra Quest Log Folding (in RXP Mode):** Optionally pulls active unguided quests from your quest log (tagged `LOG`, skipping dungeon quests) right into your RestedXP batch loop.
- **Anti-Jitter Stability & Controls:** Checks movement every `1s` (via an always-on ticker so it stays active even if the 3D arrow is hidden), reroutes after moving `60 yd`, applies arrow-switch hysteresis (default `65 yd`), auto-clears a manually focused pin once its quest finishes, and supports right-clicking any task or stop to defer it for the session.
- **One-Click Toggles:** Click the subtitle pill button (`BATCH`/`LINEAR` in RXP mode, `ZONE`/`LOG` in standalone mode), use the 3D arrow's right-click menu, switch in **`/ra settings` → Smart Route**, or use `/ra route` and `/ra source`.

### Smart Sync & Guide Selection *(Optional `RXPGuides`)*
- **Smart Guide Picker (`/ra pick`):** Pins quick-launch **Dynamic Zone Auto-Router** and **Quest Log Only Router** cards at the top (always available), plus ranked RestedXP chapters below when `RXPGuides` is installed (scored by level, `%` quests completed, active/ready log quests, missing prereqs, and current zone proximity) with category tabs (`All`, `Speedrun`, `Dungeons`, `Skyborne`, `Class / AoE`, `Hardcore`, `Endgame`), search, `Hide completed`, `Other starter races`, and async lazy parsing.
- **Orphan Travel Auto-Pruner:** Skips obsolete non-quest prep/travel steps behind already-completed quests and `#completewith` companion steps whose target step is already done/skipped.
- **Obsolete Chain Auto-Skip & Live `.xp` / `#maxlevel` Checks:** Skips satisfied grinds, breadcrumbs, mutually exclusive quests, and already-passed chains.
- **Held Turn-In Alert Pill:** Highlights completed log quests deferred for a later batched turn-in step.
- **Prompted Sync Dialogs:** Chain-safe **Low-Level Quest Skipper** (`/ra low` — also scans active quest log in standalone mode) and **Missing Prerequisite Auditor + Catch-Up Route Builder** (`/ra prereqs`, requires `QuestieDB` in RXP mode).

### UI, 3D Arrow & World Map / Minimap Overlays
- **Minimalist Guide Window:** Draggable, resizable dark slate-glass frame with clickable title bar, `Sync` button, `‹` / `›` buttons (browse RXP steps, or cycle focused route stops in standalone mode), minimize toggle, thin progress bar, collapsible alert pills, mousewheel scroll with slim thumb, and taint-free right-click context menus.
- **Action Pill Badges:** `ACCEPT`, `TURN IN`, `OBJ`, `LOOT`, `GO`, `FLY`, `FP`, `BIND`, `HEARTH`, `VENDOR`, `TRAIN`, `XP`, `DROP`, `ITEM`, `DO`, `CATCH-UP`, and `NOTE`, with difficulty-colored quest levels and inline progress bars.
- **Docked Quick Action Bar:** Combat-safe (`SecureActionButtonTemplate`) bar with up to two item/spell slots (`RestedArrowItemButton`, `RestedArrowItemButton2` — cooldown sweep, stack counts, `HS` badge) and a `/targetexact` macro button (`RestedArrowTargetButton`, green highlight on match).
- **3D Directional Arrow:** Smoothly rotated procedural bevelled chevron (`Media/Arrow3D.tga`) using `HereBeDragons-2.0` (with same-zone `C_Map` fallback), facing-angle color interpolation (red → amber → green), on-course pulse, yardage + speed-based ETA, bouncing arrival indicator (`Media/ArrowDown.tga`), `#loop` waypoint cycling, per-stop task subtitle, and status pills (`GUIDE COMPLETE`, `ZONE CLEAR`, `NO QUESTS`, `INDEXING...`, `MANUAL STEP`, `CATCH-UP STEP`, `OTHER CONTINENT`, `OTHER ZONE`, `IN INSTANCE`, `LOCATING...`, `NO COMPASS`).
- **World Map & Minimap Route Overlays:**
  - **1:1 Stop Pin Numbering:** Plots exact Smart Batch / Standalone route stops (`1, 2, 3...`) with dimmed `~N` queued preview stops, phase-colored discs (gold pickup, emerald ready turn-in, teal mixed hub, violet objective/loot, cyan travel, blue town/utility, mint catch-up, slate queued preview), active radial glow, translucent radius circles (`>= 20 yd`), and active `#loop` perimeters.
  - **Dynamic World Map Layering:** Automatically raises its frame level above Blizzard's `MapCanvasPinFrameLevelsManager` range (where `PIN_FRAME_LEVEL_MAP_EXPLORATION` starts at `2001`) and visible canvas addon pins while staying cleanly below `WorldMapFrame.BorderFrame`, separated into ordered `areaFrame < routeFrame < pinFrame` sub-frames, with lazy `Blizzard_WorldMap` hooking.
  - **Directional Chevrons & Live Lead Line:** Outlined dashed route legs with endpoint arrowheads, extra mid-leg directional chevrons on long World Map legs, cross-continent projection filtering, click-to-focus/toggle World Map pins with multi-quest tooltips, live movement redraws while the World Map is open, rotating-minimap support (`rotateMinimap`), and analytical circular clipping on the minimap.
- **Optional QoL Automation (Off by Default):** Step- and batch-scoped auto-accept, auto-turn-in (respecting RXP reward picks), Hearthstone bind confirmation, Flight Master gossip selection, gray junk auto-sell (protecting upcoming guide items), and `Shift`-to-pause.
- **7-Tab Settings Window (`/ra settings`):** `General`, `Smart Route`, `Smart Sync`, `3D Arrow`, `Map Overlay`, `Automation`, and `RestedXP`.

---

## Guide Sources & Modes

### Guide Sources (`/ra source` or `/ra settings` → Smart Route)
| Source | Behavior | Requirements |
| :--- | :--- | :--- |
| **Auto** *(Default)* | Uses your installed `RXPGuides` chapters when present; automatically boots into **Zone Auto** (if `QuestieDB`/`Questie` is loaded) or **Quest Log** (otherwise). | None |
| **RestedXP (`rxp`)** | Uses authorized guides loaded by `RXPGuides` (supports both **Smart Batch** and **Sequential** routing). | `RXPGuides` |
| **Zone Auto (`zone`)** | Standalone dynamic router scanning unlocked quests in your current zone plus active Quest Log quests in shortest loop order. | `QuestieDB` or `Questie` *(falls back to Quest Log if absent)* |
| **Quest Log (`questlog`)** | Standalone router optimizing only the active quests currently in your Quest Log. | None *(enriched by `QuestieDB` when installed)* |

### Routing Modes *(for `RXPGuides` chapters)*
| Mode | Behavior |
| :--- | :--- |
| **Smart Batch** *(Default)* | Batches ready pickups, objectives, turn-ins, hub utilities, and optional extra quest-log quests across the lookahead window and solves the shortest open loop. |
| **Sequential (RXP)** | Follows the active RestedXP chapter strictly in linear step order (with Smart Sync skipping still applied). |

### Sync Modes (`/ra settings` → Smart Sync)
Automatic rules (**orphan travel**, **satisfied `.xp` grinds**, **`#maxlevel`**, **known flight paths & bound hearthstones**, and **obsolete breadcrumbs / exclusive quests**) are toggleable independently.

| Mode | Gray / Green Quests | Missing Prerequisites |
| :--- | :--- | :--- |
| **Prompted** *(Default)* | Prompts on guide load, level-up, and `/ra sync` + alert pill *(chains & ready turn-ins protected)* | Prompts on guide load and `/ra sync` + alert pill *(Skip or Catch-Up)* |
| **Aggressive** | Silently skips unprotected gray quests | Silently skips unreachable `.accept` / `.complete` / `.turnin` segments |
| **Advisory** | Highlighted with badges only *(alert pill & `/ra low` remain available)* | Flagged with `PREREQ!` badge only *(alert pill & `/ra prereqs` remain available)* |

---

## Dependencies & Optimal Setup

RestedArrow is **self-contained on WoW Forever (`16001`)**—it has **no required dependencies** and ships both a private trimmed baked snapshot of `QuestieDB` v1.1.12 (`Libs/QuestieDB/`, loaded lazily via TOC metadata only when standalone `QuestieDB` is absent) and a built-in cross-zone coordinate bridge (`Core/WorldMapMath.lua`).

### Setup Tiers at a Glance

| Setup | Recommended For | Zone Pickup Discovery | 3D Arrow & Map Pins | Cross-Zone Arrows | Curated Leveling Guides |
| :--- | :--- | :---: | :---: | :---: | :---: |
| **RestedArrow alone** *(zero other addons)* | **Ready out of the box (Standalone)** — full `ZONE` / `LOG` routing with a single folder | Yes *(built-in Forever v1.1.12 DB)* | Yes | Yes *(built-in `WorldMapMath`)* | No *(dynamic zone loops)* |
| **RestedArrow + `QuestieDB`** *(optional)* | **Always-fresh database** — skips the bundled copy so you inherit live `QuestieDB` patch updates automatically | Yes *(live external `QuestieDB`)* | Yes | Yes *(built-in `WorldMapMath`)* | No *(dynamic zone loops)* |
| **RestedArrow + `RXPGuides`** | **Curated RestedXP guides** — `BATCH` / `LINEAR` + side-quest coords & prereq auditing via the built-in DB *(or external `QuestieDB` if also installed)* | Via RXP *(+ `/ra zone` anytime)* | Yes | Yes *(via `HereBeDragons-2.0`)* | Yes |

> [!TIP]
> You only need **RestedArrow** to get a working cross-zone 3D arrow and dynamic zone router on WoW Forever. Add standalone **`QuestieDB`** if you want the newest quest/spawn fixes between RestedArrow releases, and add **`RXPGuides`** if you want authored RestedXP chapters (`BATCH` / `LINEAR`).

### Optional Companion Addons (`## OptionalDeps`)

| Addon | Status | Role |
| :--- | :---: | :--- |
| **`QuestieDB`** | Optional | When installed, RestedArrow skips initializing its private embedded snapshot (`Libs/QuestieDB/`) and reads your external `QuestieDB` instead—ideal for getting fresh WoW Forever quest hotfixes automatically and avoiding duplicate data if you already use `Questie`. |
| **`Questie`** | Optional | Supported alongside `QuestieDB` (v12+) or directly on legacy Questie (`< v12`, useful on Classic Era realms). Not required for arrows or map pins. |
| **`RXPGuides`** | Optional | Supplies authored RestedXP leveling routes (`_G.RXP`) enabling `BATCH` / `LINEAR` modes, plus `HereBeDragons-2.0`. Not required if you prefer standalone `ZONE` / `LOG` routing. |
| **`TomTom`** *(or any `HereBeDragons-2.0` provider)* | Optional | When present in `LibStub`, RestedArrow upgrades from its built-in `Core/WorldMapMath.lua` cross-zone bridge to `HereBeDragons-2.0` automatically. |
| **`InFlight` / `FollowTheArrow`** | Optional (load order) | Listed in `OptionalDeps` only for clean load-order compatibility. |

---

## Installation

Install directly from the `main` branch using either method below.

### Option 1 — Download ZIP from GitHub
1. Open https://github.com/JOCHANGY/BrokenArrow.
2. Click **`<> Code`** → **Download ZIP**.
3. Extract into your WoW Forever `AddOns` folder and **rename the extracted folder** from `BrokenArrow-main` to `RestedArrow`:
   ```text
   <WoW Directory>/_forever_/Interface/AddOns/RestedArrow/RestedArrow.toc
   ```
4. Launch **World of Warcraft: Forever** (fully restart the game if WoW was already open so new `.tga` arrow textures load) and enable **RestedArrow**. No other addons are required (optional `QuestieDB` and `RXPGuides` are picked up automatically if enabled).

### Option 2 — Clone with Git
> **SHA-256 repository note:** `JOCHANGY/BrokenArrow` uses Git's `sha256` object format. Use **Git 2.29+** (Git for Windows `2.56+` works out of the box).

```bash
git clone https://github.com/JOCHANGY/BrokenArrow.git "<WoW Directory>/_forever_/Interface/AddOns/RestedArrow"
```

### Verify Your Setup
Run `/ra status` in-game. Example zero-dependency standalone output:
```text
RestedArrow: v1.2.0 | RXPGuides: Not installed (standalone) | QuestieDB: Built-in Forever DB (zones OK) | Source: auto | Route: smart
Active: Auto: Elwynn Forest (5 stops, 8 quests, 24% progress) | HBD: Built-in
Arrow: enabled=ON | shown | state=ARROW | wp=map 1429 (48.2, 42.9) | pos=TOP(0,-110)
```
If standalone `QuestieDB` is also enabled, it shows `LibQuestieDB (baked, zones OK)` instead of `Built-in Forever DB (zones OK)`.

---

## Commands & Controls

### Slash Commands
Aliases: **`/ra`** or **`/restedarrow`**

| Command | Description |
| :--- | :--- |
| `/ra` *(or `/ra toggle`)* | Toggle main guide window |
| `/ra show` / `/ra hide` | Show or hide main guide window |
| `/ra sync` | Run Smart Sync / refresh and recalculate active route |
| `/ra source <mode>` *(alias: `mode`)* | Switch guide source: `auto`, `rxp`, `zone`, or `questlog` (`log`) |
| `/ra zone` *(alias: `autozone`)* | Switch directly to standalone **Dynamic Zone Auto-Router** |
| `/ra questlog` *(alias: `log`)* | Switch directly to standalone **Quest Log Only Router** |
| `/ra route [opt]` *(alias: `batch`)* | Toggle Smart Batch vs Sequential routing (`smart`/`batch`/`on`, `sequential`/`linear`/`off`, or `refresh`/`recalc`) |
| `/ra pick` *(aliases: `picker`, `guides`)* | Open the Smart Guide Picker (includes standalone mode cards) |
| `/ra next` / `/ra prev` *(alias: `back`)* | Step forward / backward in RXP browse mode, or cycle focused route stop in standalone mode |
| `/ra step <N>` | Jump to RXP guide step `N` in browse mode |
| `/ra low` *(alias: `gray`)* | Open the Low-Level Quest Skipper |
| `/ra prereqs` *(aliases: `prereq`, `audit`)* | Open the Missing Prerequisite Auditor & Catch-Up builder *(RXP mode + QuestieDB)* |
| `/ra clearcatchup` | Clear the temporary Catch-Up route |
| `/ra arrow` | Toggle the 3D navigation arrow |
| `/ra lock` | Lock or unlock both the main window and 3D arrow |
| `/ra rxp` | Toggle native RestedXP UI, arrow, and map pin visibility *(when `RXPGuides` is installed)* |
| `/ra settings` *(aliases: `config`, `options`)* | Open the 7-tab Settings panel |
| `/ra reset` | Reset progress for the active guide (`/ra reset all` clears all guide progress, skips, keeps, and Catch-Up steps) |
| `/ra status` | Print version, RXP/QuestieDB backend, active source/route, and progress stats |
| `/ra mapdebug` | Print World Map overlay diagnostics (visibility, mapID, canvas size/scale/level, layer level, border level, pin counts) |
| `/ra debug` | Toggle verbose debug chat output |
| `/ra help` | Print command list in chat |

### Minimap Button
- **Left-Click:** Toggle main guide window
- **Right-Click:** Open Smart Guide Picker
- **Shift + Left-Click:** Run Smart Sync / refresh route
- **Middle-Click:** Open Settings
- **Left-Drag:** Reposition around the minimap edge

### Keybindings
Available under **Options → Keybindings → AddOns → RestedArrow** (see [Bindings.xml](Bindings.xml)):
- `Toggle Guide Window`
- `Run Smart Sync`
- `Next Step` / `Previous Step`
- `Toggle Complete Manual Step`
- `Use Step Quest Item` (`RestedArrowItemButton`)
- `Target Step NPC / Mob` (`RestedArrowTargetButton`)

---

## Architecture

```mermaid
flowchart LR
    RXP["RXPGuides (Optional _G.RXP)"] --> Adapter["Core/RXPAdapter.lua"]
    QDB["QuestieDB / Questie (Optional)"] --> Bridge["Core/QuestDBBridge.lua"]
    WOW["WoW C_QuestLog / C_Map"] --> State["Core/QuestState.lua"]

    Adapter --> Sync["Core/SyncEngine.lua"]
    Bridge --> Auditor["Core/PrereqAuditor.lua"]
    Bridge --> Router["Core/RouteOptimizer.lua"]
    State --> Auditor
    State --> Router
    State --> Sync
    Auditor --> Sync
    Router --> Sync

    Sync --> Win["UI/MainWindow + StepList"]
    Sync --> Bar["UI/ActionBar (Secure)"]
    Sync --> Arrow["UI/GuideArrow (3D)"]
    Sync --> Map["UI/MapOverlay (World + Mini)"]
    Sync --> Picker["UI/GuidePicker"]
    Sync --> Prompts["UI/Prompts (Low + Prereqs)"]
    Sync --> Auto["Core/Automation (Optional)"]
```

### Project Layout

```text
RestedArrow/
├── RestedArrow.toc          # Addon manifest (Interface 16001, 11509; zero required deps)
├── Bindings.xml             # Custom keybindings
├── README.md
├── Core/
│   ├── Init.lua             # Bootstrap (instant standalone boot), callback bus, safe wrappers
│   ├── SavedVariables.lua   # RestedArrowDB & RestedArrowCharDB defaults and reset helpers
│   ├── QuestState.lua       # Per-frame cached C_QuestLog queries, recent grace & difficulty
│   ├── QuestDBBridge.lua    # LibQuestieDB / QuestDB / legacy Questie bridge + async zone index
│   ├── TextFormatter.lua    # Color tag mapping, icon clamping, markup stripping, distance/ETA
│   ├── RXPAdapter.lua       # Optional live _G.RXP reader, async lazy parser, UI suppression
│   ├── PrereqAuditor.lua    # Recursive chain auditor, prereq protection, Catch-Up builder
│   ├── RouteOptimizer.lua   # Standalone zone/log & RXP hub batching + 3-stage open TSP solver
│   ├── SyncEngine.lua       # Virtual standalone guides, guide scorer, sync & batch coordinator
│   ├── Automation.lua       # Optional step/batch-scoped quest, gossip, bind & junk automation
│   └── SlashCommands.lua    # /ra and /restedarrow command dispatcher
├── UI/
│   ├── Theme.lua            # Dark slate-glass palette, reusable widgets & context menu
│   ├── StepList.lua         # Recycled card/segment renderer (batch stops, previews, status cards)
│   ├── ActionBar.lua        # Combat-safe quest item/spell slots & /targetexact button
│   ├── MainWindow.lua       # Main panel, progress bar, BATCH/ZONE/LOG pill, alert pills & scroll
│   ├── GuideArrow.lua       # Rotated 3D arrow, arrival down-arrow, ETA & status pills
│   ├── MapOverlay.lua       # Dynamic-level World Map & Minimap dashed routes, chevrons & pins
│   ├── Prompts.lua          # Low-Level Quest Skipper & Missing Prerequisite Auditor dialogs
│   ├── GuidePicker.lua      # Standalone mode cards, ranked Smart Guide Picker & Welcome popup
│   ├── MinimapButton.lua    # Draggable circular minimap button
│   └── Settings.lua         # 7-tab in-game settings window
└── Media/                   # Original procedural 32-bit BGRA TGA assets
    ├── Arrow3D.tga
    ├── ArrowDown.tga
    ├── BadgeGlow.tga
    ├── CircleFill.tga
    └── CircleRing.tga
```

### SavedVariables
- **`RestedArrowDB`** *(Account-wide)* — `general`, `rxp`, `sync`, `routing` (including `guideSource` and dynamic zone filters), `arrow`, `mapOverlay`, `automation`, `minimapButton`, `window`, and `arrowPos`.
- **`RestedArrowCharDB`** *(Per-character)* — `activeGuideKey` (including `"__AUTO_ZONE__"` / `"__QUEST_LOG__"`), `stepIndexByGuide`, `browsingByGuide`, `manualSteps`, `manualSegments`, `skippedQuests`, `keptQuests`, `promptedLowByGuide`, `promptedPrereqByGuide`, `questCredits`, `knownFlightPoints`, `catchUpSteps`, and `welcomeShown`.

---

## Troubleshooting

- **Addon does not show up in WoW's AddOns list:** Confirm the folder is named `RestedArrow` (not `BrokenArrow` or `BrokenArrow-main`) and directly contains `RestedArrow.toc`.
- **Arrow only shows `MANUAL STEP` (`wp=none`):** Run `/ra status` and confirm `QuestieDB` shows **`Built-in Forever DB (zones OK)`** or **`LibQuestieDB (baked, zones OK)`** (or `Questie (legacy)`). If it says `Not loaded`, make sure the full `Libs/QuestieDB/` folder and updated `RestedArrow.toc` were extracted cleanly and restart WoW (or run `/ra sync`). Individual brand-new custom quests not yet present in the bundled v1.1.12 snapshot may also display `MANUAL STEP` until you update `QuestieDB` / `RestedArrow`.
- **Subtitle toggle button shows `ZONE` / `LOG` instead of `BATCH` / `LINEAR`:** This is expected when `RXPGuides` isn't installed (or when you've switched `/ra source` to `zone` or `questlog`). `BATCH` / `LINEAR` only applies to RestedXP chapters; standalone mode always uses Smart Batch ordering and switches the pill to toggle between Zone Auto and Quest Log routing.
- **Arrow frame is completely invisible or blank:** Run `/ra arrow` to verify it is enabled, click **Center Arrow Position** in **`/ra settings` → 3D Arrow**, and fully restart WoW if you extracted the addon while the game was already open (new `.tga` textures do not load on `/reload`).
- **Dynamic Zone Auto-Router isn't listing unaccepted pickups:** Verify **QuestieDB** or **Questie** is enabled in AddOns, then check `/ra status` for a connected `QuestieDB` backend (`zones OK`). Without `QuestieDB`, it automatically falls back to your active Quest Log.
- **Arrow says `OTHER ZONE` instead of pointing cross-zone:** Install any addon providing `HereBeDragons-2.0` (`Questie`, `RXPGuides`, or `TomTom`). Same-zone arrows and map overlays always work via `C_Map`.
- **World Map pins/arrows obscured by another map addon:** Open your World Map, run `/ra mapdebug`, and include that line in a bug report.
- **Paid / imported RestedXP guides don't appear in `/ra pick`:** Import them inside `RXPGuides` first (`/ra rxp` temporarily reveals its UI), then click **Rescan RXP Guides** in **`/ra settings` → RestedXP**.
- **Duplicate auto-accept or auto-turn-in:** Built-in automation is disabled by default. If you enable it in **`/ra settings` → Automation**, disable duplicate quest automation in `RXPGuides` or `Leatrix Plus` (or hold `Shift` while talking to NPCs).

---

## Reporting Issues

Open an issue at https://github.com/JOCHANGY/BrokenArrow/issues and include:
1. Full chat output from **`/ra status`** (and **`/ra mapdebug`** for World Map issues)
2. The exact Lua stack trace (via `/console scriptErrors 1` or BugSack/BugGrabber)
3. Active mode/guide (`zone`, `questlog`, or RXP guide name + step), player level, and installed optional addons (`QuestieDB` / `Questie` / `RXPGuides`)

---

## Credits & Disclaimer

- Optional authored route integration reads your installed copy of **RestedXP Guides** (`RXPGuides`) at runtime.
- Optional quest database enrichment and standalone zone indexing read **QuestieDB** (`LibQuestieDB`) / **Questie**.
- UI/UX styling is inspired by **Follow The Arrow** (by Harldan); prerequisite chain auditing and catch-up routing are inspired by **Questweaver**.
- All `.tga` textures in `Media/` are original procedural assets.
- World of Warcraft is a registered trademark of Blizzard Entertainment, Inc. This is an independent, unofficial fan project not affiliated with Blizzard Entertainment or RestedXP.

## License

This project is licensed under the **GNU General Public License v3.0** — see [LICENSE](LICENSE).

RestedArrow embeds a trimmed, private data snapshot and baked reader from **QuestieDB v1.1.12** inside `Libs/QuestieDB/` (excluding Questie's name branding and icon/logo assets, which are not covered by the license). See [Libs/QuestieDB/LICENSE.md](Libs/QuestieDB/LICENSE.md) for upstream QuestieDB / Questie contributor attributions, GPLv3 consent list, and historical contributor licensing notice.
