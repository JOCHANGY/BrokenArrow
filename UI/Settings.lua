local _, RA = ...

RA.Settings = {}
local S = RA.Settings

local frame
local frameSeq = 0
local activeTab = "general"
local tabBtns = {}
local tabPanes = {}

local TABS = {
    { id = "general",    label = "General" },
    { id = "routing",    label = "Smart Route" },
    { id = "sync",       label = "Smart Sync" },
    { id = "arrow",      label = "3D Arrow" },
    { id = "map",        label = "Map Overlay" },
    { id = "automation", label = "Automation" },
    { id = "rxp",        label = "RestedXP" },
}

local function RegisterEscape(name)
    if type(_G.UISpecialFrames) == "table" then
        for i = 1, #_G.UISpecialFrames do
            if _G.UISpecialFrames[i] == name then return end
        end
        _G.UISpecialFrames[#_G.UISpecialFrames + 1] = name
    end
end

local function SectionHeader(parent, text, y)
    local T = RA.Theme
    local fs = parent:CreateFontString(nil, "OVERLAY")
    T:SetFont(fs, 10)
    fs:SetPoint("TOPLEFT", 4, y)
    fs:SetTextColor(T.Colors.accent[1], T.Colors.accent[2], T.Colors.accent[3], 1)
    fs:SetText(text:upper())
    local line = parent:CreateTexture(nil, "ARTWORK")
    line:SetHeight(1)
    line:SetPoint("TOPLEFT", 4, y - 14)
    line:SetPoint("TOPRIGHT", -4, y - 14)
    line:SetColorTexture(T.Colors.border[1], T.Colors.border[2], T.Colors.border[3], 0.55)
    return y - 22
end

local function BuildGeneralPane(pane)
    local T = RA.Theme
    local g = RA.db.profile.general
    local y = SectionHeader(pane, "Window & Display", -4)

    local function AddCB(text, key, cb)
        local c = T:CreateCheckbox(pane, text, g[key], function(v)
            g[key] = v
            if cb then cb(v) end
            RA:RequestRefresh("SETTINGS", true)
        end)
        c:SetPoint("TOPLEFT", 4, y)
        y = y - 24
        return c
    end

    AddCB("Lock main window position & size", "locked")
    AddCB("Show descriptive step notes", "showNotes")
    AddCB("Show completed lines inside active step", "showCompletedSegments")
    AddCB("Show skipped/synced steps in upcoming list", "showSkippedSteps")
    AddCB("Pin ongoing (#sticky) quests above active step", "showStickySteps")
    AddCB("Show docked quest-item & target action bar", "showActionBar")
    AddCB("Show 'Held Turn-Ins' explanation badge", "showHeldTurnInBadge")

    local mmCB = T:CreateCheckbox(pane, "Show minimap button", RA.db.profile.minimapButton.shown, function(v)
        RA.db.profile.minimapButton.shown = v
        if RA.MinimapButton then RA.MinimapButton:Refresh() end
    end)
    mmCB:SetPoint("TOPLEFT", 4, y)
    y = y - 32

    local slOpacity = T:CreateSlider(pane, "Window Opacity", 0.40, 1.00, 0.02, g.opacity,
        function(v) return string.format("%d%%", math.floor(v * 100 + 0.5)) end,
        function(v) g.opacity = v; RA:RequestRefresh("SETTINGS", true) end)
    slOpacity:SetPoint("TOPLEFT", 4, y)
    slOpacity:SetWidth(195)

    local slFont = T:CreateSlider(pane, "Font Scale", 0.80, 1.40, 0.05, g.fontScale,
        function(v) return string.format("%d%%", math.floor(v * 100 + 0.5)) end,
        function(v) g.fontScale = v; RA:RequestRefresh("SETTINGS", true) end)
    slFont:SetPoint("LEFT", slOpacity, "RIGHT", 20, 0)
    slFont:SetWidth(195)
    y = y - 48

    local slUp = T:CreateSlider(pane, "Upcoming Steps Preview", 0, 15, 1, g.showUpcomingCount,
        function(v) return tostring(math.floor(v + 0.5)) end,
        function(v) g.showUpcomingCount = math.floor(v + 0.5); RA:RequestRefresh("SETTINGS", true) end)
    slUp:SetPoint("TOPLEFT", 4, y)
    slUp:SetWidth(195)
end

local function BuildRoutingPane(pane)
    local T = RA.Theme
    local r = RA.db.profile.routing
    local y = SectionHeader(pane, "Guide Source (RXPGuides Optional)", -4)

    local sources = {
        { id = "auto",     label = "Auto",      tip = "Use RestedXP guides when installed; otherwise auto-start Dynamic Zone (QuestieDB) or Quest Log router." },
        { id = "rxp",      label = "RestedXP",  tip = "Use installed RestedXP guide chapters (requires optional RXPGuides)." },
        { id = "zone",     label = "Zone Auto", tip = "Standalone: scan all unlocked quests in your current zone via QuestieDB + active Quest Log." },
        { id = "questlog", label = "Quest Log", tip = "Standalone: optimize only the quests currently in your Quest Log (zero guide dependency)." },
    }
    local sBtns = {}
    local function UpdateSources()
        local cur = RA.SyncEngine:GetGuideSource()
        for _, s in ipairs(sources) do
            local b = sBtns[s.id]
            if cur == s.id then
                b:SetColors({ 0.14, 0.44, 0.42, 1 }, T.Colors.accent, { 0.18, 0.54, 0.51, 1 })
            else
                b:SetColors(T.Colors.bgButton, T.Colors.borderSoft, T.Colors.bgHover)
            end
        end
    end
    local sx = 4
    for _, s in ipairs(sources) do
        local b = T:CreateButton(pane, s.label, 98, 22, {
            fontSize = 10,
            tooltip = s.tip,
            onClick = function()
                RA.SyncEngine:SetGuideSource(s.id, true)
                UpdateSources()
            end,
        })
        b:SetPoint("TOPLEFT", sx, y)
        sBtns[s.id] = b
        sx = sx + 104
    end
    UpdateSources()

    y = SectionHeader(pane, "Multi-Quest Batching & Route Order", y - 32)

    local modes = {
        { id = "smart",      label = "Smart Batch (Rec.)", tip = "Sweep nearby hub pickups & ready turn-ins first, cluster overlapping objectives, and route in the shortest 2-opt loop." },
        { id = "sequential", label = "Sequential (RXP)",   tip = "Follow RestedXP chapters strictly step-by-step in linear order (applies to RXP guides only)." },
    }
    local mBtns = {}
    local function UpdateModes()
        UpdateSources()
        for _, m in ipairs(modes) do
            local b = mBtns[m.id]
            if r.mode == m.id then
                b:SetColors({ 0.14, 0.44, 0.42, 1 }, T.Colors.accent, { 0.18, 0.54, 0.51, 1 })
            else
                b:SetColors(T.Colors.bgButton, T.Colors.borderSoft, T.Colors.bgHover)
            end
        end
    end

    local bx = 4
    for _, m in ipairs(modes) do
        local b = T:CreateButton(pane, m.label, 200, 22, {
            fontSize = 10,
            tooltip = m.tip,
            onClick = function()
                RA.SyncEngine:SetRouteMode(m.id)
                UpdateModes()
            end,
        })
        b:SetPoint("TOPLEFT", bx, y)
        mBtns[m.id] = b
        bx = bx + 208
    end
    UpdateModes()
    pane._updateModes = UpdateModes

    y = y - 30
    local function AddCB(text, key, xOff, rowStep)
        local c = T:CreateCheckbox(pane, text, r[key], function(v)
            r[key] = v
            RA:RequestRefresh("SETTINGS", true)
        end)
        c:SetPoint("TOPLEFT", xOff or 4, y)
        if rowStep ~= 0 then
            y = y - (rowStep or 21)
        end
    end

    AddCB("Fold extra quests in my Quest Log into RXP batch routes", "includeExtraLogQuests")
    AddCB("Include nearby Flight Path & Hearthstone bind in hub sweeps", "includeHubUtilities")
    AddCB("Show dimmed preview stops unlocked after current batch", "showQueuedPreview")

    y = SectionHeader(pane, "Dynamic Zone Auto-Router Filters", y - 4)
    AddCB("Include gray quests", "zoneIncludeGray", 4, 0)
    AddCB("Include profession quests", "zoneIncludeProfessions", 214, 21)
    AddCB("Include dungeon quests", "zoneIncludeDungeonQuests", 4, 0)
    AddCB("Include seasonal/event quests", "zoneIncludeEvents", 214, 21)

    y = y - 6
    local slLook = T:CreateSlider(pane, "RXP Lookahead Window", 6, 60, 2, r.lookaheadSteps,
        function(v) return string.format("%d steps", math.floor(v + 0.5)) end,
        function(v) r.lookaheadSteps = math.floor(v + 0.5); RA:RequestRefresh("SETTINGS", true) end)
    slLook:SetPoint("TOPLEFT", 4, y)
    slLook:SetWidth(195)

    local slHub = T:CreateSlider(pane, "Hub Pickup Sweep Radius", 80, 400, 20, r.hubSweepRadius,
        function(v) return string.format("%d yd", math.floor(v + 0.5)) end,
        function(v) r.hubSweepRadius = math.floor(v + 0.5); RA:RequestRefresh("SETTINGS", true) end)
    slHub:SetPoint("LEFT", slLook, "RIGHT", 20, 0)
    slHub:SetWidth(195)
    y = y - 44

    local slMaxR = T:CreateSlider(pane, "Max Zone Batch Radius", 600, 4500, 100, r.maxBatchRadius,
        function(v) return string.format("%d yd", math.floor(v + 0.5)) end,
        function(v) r.maxBatchRadius = math.floor(v + 0.5); RA:RequestRefresh("SETTINGS", true) end)
    slMaxR:SetPoint("TOPLEFT", 4, y)
    slMaxR:SetWidth(195)

    local slObjC = T:CreateSlider(pane, "Objective Cluster Radius", 40, 200, 10, r.objectiveClusterRadius,
        function(v) return string.format("%d yd", math.floor(v + 0.5)) end,
        function(v) r.objectiveClusterRadius = math.floor(v + 0.5); RA:RequestRefresh("SETTINGS", true) end)
    slObjC:SetPoint("LEFT", slMaxR, "RIGHT", 20, 0)
    slObjC:SetWidth(195)
    y = y - 44

    local slHyst = T:CreateSlider(pane, "Arrow Switch Hysteresis", 0, 150, 5, r.hysteresisYards,
        function(v) return v <= 0 and "Off" or string.format("%d yd", math.floor(v + 0.5)) end,
        function(v) r.hysteresisYards = math.floor(v + 0.5) end)
    slHyst:SetPoint("TOPLEFT", 4, y)
    slHyst:SetWidth(195)

    local slMaxLvl = T:CreateSlider(pane, "Zone Max Levels Above You", 0, 10, 1, r.zoneMaxLevelAbove or 3,
        function(v) return string.format("+%d lv", math.floor(v + 0.5)) end,
        function(v) r.zoneMaxLevelAbove = math.floor(v + 0.5); RA:RequestRefresh("SETTINGS", true) end)
    slMaxLvl:SetPoint("LEFT", slHyst, "RIGHT", 20, 0)
    slMaxLvl:SetWidth(195)

    y = SectionHeader(pane, "Advanced TSP Optimizer", y - 38)
    AddCB("Hearthstone-aware outward loop", "hearthAwareRouting", 4, 0)
    AddCB("Multi-spawn overlap (GTSP)", "multiSpawnGTSP", 214, 21)
    AddCB("Exact optimal solver (<= 10 stops)", "useExactSmallDP", 4, 0)

    local xpOrder = { "tag", "filter", "off" }
    local xpLabels = {
        tag = "Zone XP/min: Tag",
        filter = "Zone XP/min: Filter",
        off = "Zone XP/min: Off",
    }
    local xpBtn = T:CreateButton(pane, xpLabels[r.xpEfficiencyMode or "tag"] or xpLabels.tag, 196, 20, {
        fontSize = 9,
        tooltip = "In Dynamic Zone mode, compare far pickups (420+ yd detour) against the median quest XP/min (including 2-step chain value).",
        onClick = function(self)
            local cur = r.xpEfficiencyMode or "tag"
            local nextMode = "tag"
            for i = 1, #xpOrder do
                if xpOrder[i] == cur then
                    nextMode = xpOrder[(i % #xpOrder) + 1]
                    break
                end
            end
            r.xpEfficiencyMode = nextMode
            self:SetLabel(xpLabels[nextMode])
            RA:RequestRefresh("SETTINGS", true)
        end,
    })
    xpBtn:SetPoint("TOPLEFT", 214, y + 1)
end

local function BuildSyncPane(pane)
    local T = RA.Theme
    local s = RA.db.profile.sync
    local y = SectionHeader(pane, "Sync Aggressiveness Mode", -4)

    local modes = {
        { id = "prompt",     label = "Prompted (Rec.)", desc = "Auto-skip completed, satisfied grinds & orphan travel; prompt for gray/green quests and missing prereqs." },
        { id = "aggressive", label = "Aggressive",      desc = "Silently auto-skip completed, gray, satisfied grinds, orphan travel & unreachable missing-prereq steps." },
        { id = "advisory",   label = "Advisory",        desc = "Auto-skip completed/obsolete quests only; highlight gray & missing-prereq steps with badges." },
    }
    local modeDesc = pane:CreateFontString(nil, "OVERLAY")
    T:SetFont(modeDesc, 9)
    modeDesc:SetPoint("TOPLEFT", 4, y - 28)
    modeDesc:SetPoint("TOPRIGHT", -4, y - 28)
    modeDesc:SetJustifyH("LEFT")
    modeDesc:SetWordWrap(true)
    modeDesc:SetTextColor(T.Colors.textMuted[1], T.Colors.textMuted[2], T.Colors.textMuted[3], 1)

    local mBtns = {}
    local function UpdateModes()
        for _, m in ipairs(modes) do
            local b = mBtns[m.id]
            if s.mode == m.id then
                b:SetColors({ 0.14, 0.44, 0.42, 1 }, T.Colors.accent, { 0.18, 0.54, 0.51, 1 })
                modeDesc:SetText(m.desc)
            else
                b:SetColors(T.Colors.bgButton, T.Colors.borderSoft, T.Colors.bgHover)
            end
        end
    end

    local bx = 4
    for _, m in ipairs(modes) do
        local b = T:CreateButton(pane, m.label, 130, 23, {
            fontSize = 10,
            onClick = function()
                s.mode = m.id
                UpdateModes()
                RA:RequestRefresh("SYNC_MODE", true)
            end,
        })
        b:SetPoint("TOPLEFT", bx, y)
        mBtns[m.id] = b
        bx = bx + 136
    end
    UpdateModes()

    y = SectionHeader(pane, "Automatic Rules", y - 58)
    local function AddCB(text, key)
        local c = T:CreateCheckbox(pane, text, s[key], function(v)
            s[key] = v
            RA:RequestRefresh("SETTINGS", true)
        end)
        c:SetPoint("TOPLEFT", 4, y)
        y = y - 23
    end

    AddCB("Auto-skip orphan travel/vendor/hearth steps behind done quests", "autoSkipOrphanTravel")
    AddCB("Auto-skip satisfied .xp grind steps when ahead on level", "autoSkipSatisfiedGrind")
    AddCB("Auto-skip steps past #maxlevel", "autoSkipOverMaxLevel")
    local fpHomeCB = T:CreateCheckbox(pane, "Auto-skip already known flight paths & bound hearthstones", s.autoSkipKnownFP, function(v)
        s.autoSkipKnownFP = v
        s.autoSkipBoundHome = v
        RA:RequestRefresh("SETTINGS", true)
    end)
    fpHomeCB:SetPoint("TOPLEFT", 4, y)
    y = y - 23
    AddCB("Auto-skip obsolete breadcrumbs & mutually exclusive quests", "autoSkipExclusiveDone")
    AddCB("Auto-load #next RestedXP chapter when guide finishes", "autoAdvanceNextGuide")
    AddCB("Prompt to skip gray/green quests on guide load & level-up", "promptLowQuests")
    AddCB("Always protect chain prerequisites when skipping low quests", "lowQuestKeepChains")
    AddCB("Prompt to skip or Catch-Up missing prerequisite quests", "promptMissingPrereqs")

    y = y - 6
    local slArr = T:CreateSlider(pane, "Default Waypoint Arrival Radius", 6, 35, 1, s.arrivalRadiusDefault,
        function(v) return string.format("%d yd", math.floor(v + 0.5)) end,
        function(v) s.arrivalRadiusDefault = math.floor(v + 0.5) end)
    slArr:SetPoint("TOPLEFT", 4, y)
    slArr:SetWidth(220)
end

local function BuildArrowPane(pane)
    local T = RA.Theme
    local a = RA.db.profile.arrow
    local y = SectionHeader(pane, "3D Directional Arrow", -4)

    local function AddCB(text, key)
        local c = T:CreateCheckbox(pane, text, a[key], function(v)
            a[key] = v
            if RA.GuideArrow then RA.GuideArrow:Refresh() end
        end)
        c:SetPoint("TOPLEFT", 4, y)
        y = y - 24
    end

    AddCB("Enable 3D navigation arrow", "enabled")
    AddCB("Lock arrow position", "locked")
    AddCB("Show yardage distance", "showDistance")
    AddCB("Show speed-based ETA", "showETA")
    AddCB("Show short objective title under arrow", "showTitle")
    AddCB("Auto-hide arrow inside dungeons / raids", "hideInInstance")

    y = y - 10
    local slScale = T:CreateSlider(pane, "Arrow Scale", 0.55, 1.80, 0.05, a.scale,
        function(v) return string.format("%d%%", math.floor(v * 100 + 0.5)) end,
        function(v)
            a.scale = v
            if RA.GuideArrow then RA.GuideArrow:ApplyScale() end
        end)
    slScale:SetPoint("TOPLEFT", 4, y)
    slScale:SetWidth(220)

    local resetPosBtn = T:CreateButton(pane, "Center Arrow Position", 160, 24, {
        onClick = function()
            RA.db.profile.arrowPos = { point = "TOP", relPoint = "TOP", x = 0, y = -110 }
            if RA.GuideArrow and RA.GuideArrow.frame then
                RA.GuideArrow.frame:ClearAllPoints()
                RA.GuideArrow.frame:SetPoint("TOP", UIParent, "TOP", 0, -110)
            end
        end,
    })
    resetPosBtn:SetPoint("TOPLEFT", 4, y - 54)
end

local function BuildMapPane(pane)
    local T = RA.Theme
    local m = RA.db.profile.mapOverlay
    local y = SectionHeader(pane, "World Map & Minimap Route Overlay", -4)

    local function AddCB(text, key)
        local c = T:CreateCheckbox(pane, text, m[key], function(v)
            m[key] = v
            if RA.MapOverlay then RA.MapOverlay:MarkDirty() end
        end)
        c:SetPoint("TOPLEFT", 4, y)
        y = y - 24
    end

    AddCB("Show numbered pins & overlay on World Map", "worldMap")
    AddCB("Show dashed route lines & arrowheads on World Map", "showRoute")
    AddCB("Show objective/grind area radius circles", "showAreaCircles")
    AddCB("Show dashed lead line from player to active step", "showLeadLine")
    AddCB("Show numbered pins on Minimap", "minimap")
    AddCB("Show circular-clipped dashed route on Minimap", "showMinimapRoute")

    y = y - 10
    local slPins = T:CreateSlider(pane, "Max Upcoming Pins", 3, 20, 1, m.maxUpcomingPins,
        function(v) return tostring(math.floor(v + 0.5)) end,
        function(v) m.maxUpcomingPins = math.floor(v + 0.5); RA.MapOverlay:MarkDirty() end)
    slPins:SetPoint("TOPLEFT", 4, y)
    slPins:SetWidth(195)

    local slPinSz = T:CreateSlider(pane, "Pin Size Scale", 0.60, 1.60, 0.05, m.pinScale,
        function(v) return string.format("%d%%", math.floor(v * 100 + 0.5)) end,
        function(v) m.pinScale = v; RA.MapOverlay:MarkDirty() end)
    slPinSz:SetPoint("LEFT", slPins, "RIGHT", 20, 0)
    slPinSz:SetWidth(195)
    y = y - 48

    local slRoute = T:CreateSlider(pane, "Route Line Thickness", 0.60, 1.60, 0.05, m.routeScale,
        function(v) return string.format("%d%%", math.floor(v * 100 + 0.5)) end,
        function(v) m.routeScale = v; RA.MapOverlay:MarkDirty() end)
    slRoute:SetPoint("TOPLEFT", 4, y)
    slRoute:SetWidth(195)
end

local function BuildAutomationPane(pane)
    local T = RA.Theme
    local a = RA.db.profile.automation
    local checkboxes = {}

    local function AddCB(text, key, yPos, xOff, tip)
        local c = T:CreateCheckbox(pane, text, a[key], function(v) a[key] = v end)
        c:SetPoint("TOPLEFT", xOff or 4, yPos)
        if tip then
            c:HookScript("OnEnter", function(self)
                if GameTooltip:IsForbidden() then return end
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:ClearLines()
                GameTooltip:AddLine(tip, 0.88, 0.92, 0.96, true)
                GameTooltip:Show()
            end)
            c:HookScript("OnLeave", function()
                if not GameTooltip:IsForbidden() then GameTooltip:Hide() end
            end)
        end
        checkboxes[key] = c
        return c
    end

    local y = SectionHeader(pane, "QoL Automation (Off by Default)", -4)
    AddCB("Enable RestedArrow QoL automation (/ra auto)", "enabled", y, 4,
        "Master switch. Off by default so it won't conflict with RestedXP or Leatrix Plus quest automation.")
    y = y - 20
    AddCB("Hold SHIFT while talking to an NPC to pause", "holdShiftToPause", y, 4)
    y = y - 26

    y = SectionHeader(pane, "Quest Accept & Turn-In Scope", y)
    local scopes = {
        { id = "guide", label = "Guide / Batch Only", tip = "Only automate quests in your active RestedArrow step or Smart Batch / Dynamic Zone pool." },
        { id = "all",   label = "All NPC Quests",     tip = "Auto-accept and turn in any eligible quest offered by an NPC you click (skips skipped quests)." },
    }
    local scopeBtns = {}
    local function UpdateScopes()
        local cur = a.questScope == "all" and "all" or "guide"
        for _, sc in ipairs(scopes) do
            local b = scopeBtns[sc.id]
            if cur == sc.id then
                b:SetColors({ 0.14, 0.44, 0.42, 1 }, T.Colors.accent, { 0.18, 0.54, 0.51, 1 })
            else
                b:SetColors(T.Colors.bgButton, T.Colors.borderSoft, T.Colors.bgHover)
            end
        end
    end
    local sx = 4
    for _, sc in ipairs(scopes) do
        local b = T:CreateButton(pane, sc.label, 200, 22, {
            fontSize = 10,
            tooltip = sc.tip,
            onClick = function()
                a.questScope = sc.id
                UpdateScopes()
            end,
        })
        b:SetPoint("TOPLEFT", sx, y)
        scopeBtns[sc.id] = b
        sx = sx + 208
    end
    y = y - 28

    AddCB("Auto-accept quests", "autoAccept", y, 4)
    AddCB("Auto-accept escort / shared prompts", "autoAcceptEscort", y, 180)
    y = y - 20
    AddCB("Auto-turn in completed quests", "autoTurnIn", y, 4)
    y = y - 20
    AddCB("Skip repeatable quests in All NPC mode (cloth / token safety)", "skipRepeatables", y, 4)
    y = y - 26

    y = SectionHeader(pane, "Quest Reward Auto-Selection (Worn + Bag Gear)", y)
    local rewardModes = {
        { id = "upgrade_then_vendor", label = "Upgrade -> Sell", tip = "Pick the biggest class/spec stat upgrade compared against both worn and in-bag gear; otherwise pick highest total vendor sell value." },
        { id = "upgrade_only",        label = "Upgrade Only",    tip = "Auto-pick when a reward is an upgrade over worn/bag gear; pause so you can choose manually if none is an upgrade." },
        { id = "vendor",              label = "Sell Value",      tip = "Always auto-pick the reward stack with the highest total vendor sell price." },
        { id = "manual",              label = "Manual",          tip = "Never auto-pick multi-choice rewards (still tags UPG / $$$ badges when highlight is enabled)." },
    }
    local rwBtns = {}
    local function UpdateRewardModes()
        local cur = a.rewardMode or "upgrade_then_vendor"
        for _, rm in ipairs(rewardModes) do
            local b = rwBtns[rm.id]
            if cur == rm.id then
                b:SetColors({ 0.14, 0.44, 0.42, 1 }, T.Colors.accent, { 0.18, 0.54, 0.51, 1 })
            else
                b:SetColors(T.Colors.bgButton, T.Colors.borderSoft, T.Colors.bgHover)
            end
        end
    end
    local rx = 4
    for _, rm in ipairs(rewardModes) do
        local b = T:CreateButton(pane, rm.label, 98, 22, {
            fontSize = 9,
            tooltip = rm.tip,
            onClick = function()
                a.rewardMode = rm.id
                UpdateRewardModes()
            end,
        })
        b:SetPoint("TOPLEFT", rx, y)
        rwBtns[rm.id] = b
        rx = rx + 104
    end
    y = y - 28

    AddCB("Compare rewards against both equipped gear & items in bags", "compareBags", y, 4,
        "Checks all equipped slots (including dual rings/trinkets & 1H/2H weapon combos) plus usable items in your bags.")
    y = y - 20
    AddCB("Prefer RestedXP guide reward pick when specified", "preferGuideReward", y, 4)
    y = y - 20
    AddCB("Strict primary armor tier", "strictArmorType", y, 4,
        "Only treat your highest armor class as an upgrade (e.g. skip Leather upgrades on Warriors/Paladins).")
    AddCB("Show UPG / $$$ tags on rewards", "highlightRewards", y, 210,
        "Highlights the best upgrade and highest sell-value choice on the quest complete window, even when automation is paused.")
    y = y - 26

    y = SectionHeader(pane, "Flight Paths, Hearthstone & Vendor", y)
    AddCB("Auto-open Flight Master gossip (discovers flight paths)", "autoTaxiGossip", y, 4)
    y = y - 20
    AddCB("Auto-take flight path on FLY guide steps", "autoTakeFlight", y, 4,
        "Automatically boards the matching reachable flight node when you open a Flight Master.")
    y = y - 20
    AddCB("Auto-fly to waypoint's zone if it has a single flight point", "autoFlyCrossZone", y, 4,
        "Useful in standalone Zone / Quest Log mode. Skips right after learning a new FP or if the target zone has multiple hubs.")
    y = y - 20
    AddCB("Auto-bind Hearthstone", "autoBindHome", y, 4)
    AddCB("Auto-sell gray junk items", "autoSellJunk", y, 210)
    y = y - 20
    AddCB("Protect upcoming guide items", "protectUpcomingItems", y, 4)
    AddCB("Print picks & flights in chat", "announceActions", y, 210)

    local function SyncAll()
        UpdateScopes()
        UpdateRewardModes()
        for key, cb in pairs(checkboxes) do
            cb:SetChecked(a[key] == true)
        end
    end
    SyncAll()
    pane._refresh = SyncAll
end

local function BuildRXPPane(pane)
    local T = RA.Theme
    local r = RA.db.profile.rxp
    local y = SectionHeader(pane, "RestedXP Integration (Live Runtime)", -4)

    local function AddCB(text, key, cb)
        local c = T:CreateCheckbox(pane, text, r[key], function(v)
            r[key] = v
            if cb then cb(v) end
        end)
        c:SetPoint("TOPLEFT", 4, y)
        y = y - 24
    end

    AddCB("Hide native RestedXP guide windows (non-destructive)", "hideNativeUI", function()
        RA.RXPAdapter:ApplyNativeUIVisibility()
    end)
    AddCB("Hide native RestedXP navigation arrow", "hideNativeArrow", function()
        RA.RXPAdapter:ApplyNativeUIVisibility()
    end)
    AddCB("Hide native RestedXP map pins", "hideNativePins", function()
        RA.RXPAdapter:ApplyNativeUIVisibility()
    end)
    AddCB("Mirror active guide & step back into RestedXP engine", "syncRXPGuide")
    AddCB("Show other starter-race guides in picker", "includeLowPrioGuides")
    AddCB("Show Survival / Hardcore guides in default tab", "includeHardcoreGuides")
    AddCB("Include farming (+) guides in picker", "includeFarmGuides")

    y = y - 10
    local infoFS = pane:CreateFontString(nil, "OVERLAY")
    T:SetFont(infoFS, 10)
    infoFS:SetPoint("TOPLEFT", 4, y)
    infoFS:SetPoint("TOPRIGHT", -4, y)
    infoFS:SetJustifyH("LEFT")
    infoFS:SetWordWrap(true)
    infoFS:SetTextColor(T.Colors.textMuted[1], T.Colors.textMuted[2], T.Colors.textMuted[3], 1)
    pane.infoFS = infoFS

    local rescanBtn = T:CreateButton(pane, "Rescan RXP Guides", 150, 24, {
        primary = true,
        onClick = function()
            RA.RXPAdapter:InvalidateGuideCache()
            local n = RA.RXPAdapter:RefreshIndex()
            RA:Print(("Rescanned %d RestedXP guides."):format(n))
            S:UpdateDiagnostics()
        end,
    })
    rescanBtn:SetPoint("TOPLEFT", 4, y - 56)

    local resetBtn = T:CreateButton(pane, "Reset All Settings", 150, 24, {
        danger = true,
        onClick = function()
            RA.SavedVars:ResetProfile()
            RA.RXPAdapter:ApplyNativeUIVisibility()
            if RA.MinimapButton then RA.MinimapButton:Refresh() end
            RA:RequestRefresh("RESET_PROFILE", true)
            RA:Print("Settings reset to defaults.")
            frame:Hide()
            frame = nil
            wipe(tabBtns)
            wipe(tabPanes)
        end,
    })
    resetBtn:SetPoint("LEFT", rescanBtn, "RIGHT", 12, 0)
end

function S:UpdateDiagnostics()
    local pane = tabPanes["rxp"]
    if not (pane and pane.infoFS) then return end
    local rxpLine
    if RA.RXPAdapter:IsRXPLoaded() then
        local rxpVer = _G.RXP and _G.RXP.release or "Loaded"
        rxpLine = string.format("|cff4ade80%d indexed|r (%s)", RA.RXPAdapter:GetGuideCount(), tostring(rxpVer))
    else
        rxpLine = "|cff38bdf8Not installed|r (optional — running standalone)"
    end
    local qdb = RA.QuestDBBridge:IsAvailable()
        and ("|cff4ade80Connected|r (" .. tostring(RA.QuestDBBridge:GetBackendLabel()) .. ")")
        or "|cfffacc15Not installed|r (enable QuestieDB for zone auto-routing & prereq audits)"
    local hbd = RA.HBD
        and (RA.HBD.isBuiltin and "|cff4fd1c5Built-in|r (C_Map / UnitPosition cross-zone)" or "|cff4ade80Loaded|r")
        or "|cff94a3b8C_Map same-zone fallback|r"
    pane.infoFS:SetText(string.format(
        "RestedXP Guides (Optional): %s\nQuestieDB Enrichment: %s\nHereBeDragons-2.0: %s",
        rxpLine, qdb, hbd
    ))
end

local function SelectTab(tabId)
    local T = RA.Theme
    activeTab = tabId
    for id, btn in pairs(tabBtns) do
        if id == tabId then
            btn:SetColors({ 0.14, 0.44, 0.42, 1.0 }, T.Colors.accent, { 0.18, 0.54, 0.51, 1.0 })
        else
            btn:SetColors(T.Colors.bgButton, T.Colors.borderSoft, T.Colors.bgHover)
        end
    end
    for id, pane in pairs(tabPanes) do
        pane:SetShown(id == tabId)
    end
    if tabId == "rxp" then S:UpdateDiagnostics() end
    if tabId == "routing" and tabPanes["routing"] and tabPanes["routing"]._updateModes then
        tabPanes["routing"]._updateModes()
    end
    if tabId == "automation" and tabPanes["automation"] and tabPanes["automation"]._refresh then
        tabPanes["automation"]._refresh()
    end
end

local function EnsureFrame()
    if frame then return frame end
    local T = RA.Theme
    frameSeq = frameSeq + 1
    local fName = frameSeq == 1 and "RestedArrowSettingsFrame" or ("RestedArrowSettingsFrame" .. frameSeq)
    frame = T:CreatePanel(fName, UIParent, T.Colors.bgPopup, T.Colors.borderAccent)
    frame:SetSize(560, 528)
    frame:SetPoint("CENTER", UIParent, "CENTER", 0, 20)
    frame:SetFrameStrata("DIALOG")
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    RA:MakeDraggable(frame, {})
    RegisterEscape(fName)

    local hdr = CreateFrame("Frame", nil, frame, RA:GetBackdropTemplate())
    hdr:SetHeight(32)
    hdr:SetPoint("TOPLEFT", 0, 0)
    hdr:SetPoint("TOPRIGHT", 0, 0)
    T:ApplyBackdrop(hdr, T.Colors.bgHeader, T.Colors.border)
    RA:AddDragHandle(hdr, frame)

    local bar = hdr:CreateTexture(nil, "OVERLAY")
    bar:SetSize(3, 30)
    bar:SetPoint("LEFT", 1, 0)
    bar:SetColorTexture(T.Colors.accent[1], T.Colors.accent[2], T.Colors.accent[3], 1)

    local title = hdr:CreateFontString(nil, "OVERLAY")
    T:SetFont(title, 12)
    title:SetPoint("LEFT", 12, 0)
    title:SetText("|cff4fd1c5Rested|r|cfff6e05eArrow|r  Settings  |cff64748bv" .. RA.VERSION .. "|r")

    local close = T:CreateButton(hdr, "×", 22, 20, {
        fontSize = 14,
        bg = { 0, 0, 0, 0 },
        border = { 0, 0, 0, 0 },
        onClick = function() frame:Hide() end,
    })
    close:SetPoint("RIGHT", -5, 0)

    -- Left Sidebar Tabs
    local side = T:CreatePanel(nil, frame, T.Colors.bgSubtle, T.Colors.borderSoft)
    side:SetPoint("TOPLEFT", 10, -42)
    side:SetPoint("BOTTOMLEFT", 10, 10)
    side:SetWidth(108)

    local ty = -8
    for _, tab in ipairs(TABS) do
        local b = T:CreateButton(side, tab.label, 94, 26, {
            fontSize = 10,
            onClick = function() SelectTab(tab.id) end,
        })
        b:SetPoint("TOP", 0, ty)
        tabBtns[tab.id] = b
        ty = ty - 31
    end

    -- Content Area
    local content = T:CreatePanel(nil, frame, T.Colors.bgCard, T.Colors.borderSoft)
    content:SetPoint("TOPLEFT", side, "TOPRIGHT", 8, 0)
    content:SetPoint("BOTTOMRIGHT", -10, 10)

    local builders = {
        general = BuildGeneralPane,
        routing = BuildRoutingPane,
        sync = BuildSyncPane,
        arrow = BuildArrowPane,
        map = BuildMapPane,
        automation = BuildAutomationPane,
        rxp = BuildRXPPane,
    }

    for _, tab in ipairs(TABS) do
        local p = CreateFrame("Frame", nil, content)
        p:SetPoint("TOPLEFT", 10, -10)
        p:SetPoint("BOTTOMRIGHT", -10, 10)
        builders[tab.id](p)
        p:Hide()
        tabPanes[tab.id] = p
    end

    SelectTab(activeTab)
    frame:Hide()
    return frame
end

function S:Show()
    local f = EnsureFrame()
    self:UpdateDiagnostics()
    if tabPanes["automation"] and tabPanes["automation"]._refresh then
        tabPanes["automation"]._refresh()
    end
    f:Show()
end

function S:Hide()
    if frame then frame:Hide() end
end

function S:Toggle()
    if frame and frame:IsShown() then
        self:Hide()
    else
        self:Show()
    end
end
