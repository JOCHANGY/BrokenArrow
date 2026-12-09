local _, RA = ...

RA.SavedVars = {}
local SavedVars = RA.SavedVars

local PROFILE_DEFAULTS = {
    general = {
        shown = true,
        locked = false,
        fontScale = 1.0,
        opacity = 0.94,
        showUpcomingCount = 4,
        showNotes = true,
        showCompletedSegments = false,
        showSkippedSteps = false,
        showStickySteps = true,
        showActionBar = true,
        showHeldTurnInBadge = true,
        debug = false,
    },
    rxp = {
        hideNativeUI = true,
        hideNativeArrow = true,
        hideNativePins = true,
        syncRXPGuide = false,
        includeFarmGuides = false,
        includeLowPrioGuides = false,
        includeHardcoreGuides = false,
    },
    sync = {
        mode = "prompt", -- "prompt" | "aggressive" | "advisory"
        autoSkipCompleted = true,
        autoSkipOrphanTravel = true,
        autoSkipSatisfiedGrind = true,
        autoSkipOverMaxLevel = true,
        autoSkipKnownFP = true,
        autoSkipBoundHome = true,
        autoSkipExclusiveDone = true,
        autoAdvanceNextGuide = true,
        promptLowQuests = true,
        promptLowQuestsOnLevelUp = true,
        lowQuestKeepClass = true,
        lowQuestKeepDungeon = true,
        lowQuestKeepChains = true,
        promptMissingPrereqs = true,
        arrivalRadiusDefault = 14,
    },
    routing = {
        mode = "smart",               -- "smart" | "sequential"
        guideSource = "auto",         -- "auto" | "rxp" | "zone" | "questlog"
        lookaheadSteps = 28,
        hubSweepRadius = 220,
        maxBatchRadius = 2200,
        clusterRadius = 55,
        objectiveClusterRadius = 100,
        includeExtraLogQuests = true,
        includeHubUtilities = true,
        showQueuedPreview = true,
        hysteresisYards = 65,
        rerouteMoveDistance = 60,
        zoneIncludeGray = false,
        zoneMaxLevelAbove = 3,
        zoneIncludeProfessions = false,
        zoneIncludeDungeonQuests = false,
        zoneIncludeEvents = false,
        hearthAwareRouting = true,
        multiSpawnGTSP = true,
        useExactSmallDP = true,
        xpEfficiencyMode = "tag",     -- "off" | "tag" | "filter"
        xpMinRatio = 0.40,
        questLogReserveSlots = 4,
    },
    arrow = {
        enabled = true,
        locked = false,
        scale = 1.0,
        showDistance = true,
        showETA = true,
        showTitle = true,
        hideInInstance = false,
        colors = {
            facing = { r = 0.22, g = 0.90, b = 0.52 },
            mid    = { r = 0.98, g = 0.80, b = 0.22 },
            away   = { r = 0.96, g = 0.34, b = 0.34 },
            arrive = { r = 0.31, g = 0.82, b = 0.77 },
        },
    },
    mapOverlay = {
        worldMap = true,
        minimap = true,
        showRoute = true,
        showMinimapRoute = true,
        showLeadLine = true,
        showAreaCircles = true,
        maxUpcomingPins = 10,
        pinScale = 1.0,
        routeScale = 1.0,
    },
    automation = {
        enabled = false, -- Off by default so it never fights RXPGuides' or Leatrix Plus's automation unless turned on
        questScope = "guide", -- "guide" (active step / Smart Batch pool) | "all" (any eligible NPC quest)
        autoAccept = true,
        autoAcceptEscort = true,
        autoTurnIn = true,
        skipRepeatables = true,
        rewardMode = "upgrade_then_vendor", -- "upgrade_then_vendor" | "upgrade_only" | "vendor" | "manual"
        compareBags = true,                 -- Compare quest rewards against both equipped gear and items in bags
        preferGuideReward = false,          -- Honor explicit RestedXP reward pick before upgrade/vendor scoring
        strictArmorType = false,            -- Require the character's primary armor tier (e.g. skip leather on warriors)
        highlightRewards = true,            -- Show UPG / $$$ tag on quest reward choice icons
        announceActions = true,             -- Print selected reward / flight path / sold junk totals in chat
        autoBindHome = true,
        autoTaxiGossip = true,
        autoTakeFlight = true,              -- Auto-board matching flight path on FLY guide steps
        autoFlyCrossZone = false,           -- Also auto-fly when the active waypoint unambiguously targets another zone
        autoSellJunk = false,
        protectUpcomingItems = true,
        holdShiftToPause = true,
    },
    minimapButton = {
        shown = true,
        angle = 215,
    },
    window = {
        point = "RIGHT",
        relPoint = "RIGHT",
        x = -36,
        y = 40,
        w = 348,
        h = 440,
        minimized = false,
        restoreH = 440,
    },
    arrowPos = {
        point = "TOP",
        relPoint = "TOP",
        x = 0,
        y = -110,
    },
}

local CHAR_DEFAULTS = {
    activeGuideKey = nil,
    stepIndexByGuide = {},
    browsingByGuide = {},
    manualSteps = {},       -- [guideKey] = { [stepId] = true }
    manualSegments = {},    -- [guideKey] = { [segKey] = true }
    skippedQuests = {},     -- [questId] = "low" | "prereq" | "manual"
    keptQuests = {},        -- [questId] = true (explicitly kept from prompts)
    promptedLowByGuide = {},-- [guideKey] = lastPlayerLevel
    promptedPrereqByGuide = {}, -- [guideKey] = hash
    questCredits = {},      -- [questId] = true (session-persistent completed fallback)
    knownFlightPoints = {}, -- [nameUpper] = true
    catchUpSteps = {},      -- temporary dynamically built catch-up steps
    welcomeShown = false,
}

local function MergeDefaults(dst, src)
    if type(dst) ~= "table" then dst = {} end
    for k, v in pairs(src) do
        if type(v) == "table" then
            dst[k] = MergeDefaults(dst[k], v)
        elseif dst[k] == nil then
            dst[k] = v
        end
    end
    return dst
end

local function DeepCopy(src)
    if type(src) ~= "table" then return src end
    local out = {}
    for k, v in pairs(src) do
        out[k] = DeepCopy(v)
    end
    return out
end

function SavedVars:Initialize()
    _G.RestedArrowDB = _G.RestedArrowDB or {}
    _G.RestedArrowDB.profile = MergeDefaults(_G.RestedArrowDB.profile, PROFILE_DEFAULTS)

    _G.RestedArrowCharDB = MergeDefaults(_G.RestedArrowCharDB, CHAR_DEFAULTS)

    RA.db = _G.RestedArrowDB
    RA.charDB = _G.RestedArrowCharDB
end

function SavedVars:ResetProfile()
    _G.RestedArrowDB.profile = DeepCopy(PROFILE_DEFAULTS)
    RA.db = _G.RestedArrowDB
    RA:Fire("PROFILE_RESET")
end

function SavedVars:ResetCharacterProgress(guideKey)
    if guideKey then
        RA.charDB.stepIndexByGuide[guideKey] = 1
        RA.charDB.browsingByGuide[guideKey] = false
        RA.charDB.manualSteps[guideKey] = nil
        RA.charDB.manualSegments[guideKey] = nil
        RA.charDB.promptedLowByGuide[guideKey] = nil
        RA.charDB.promptedPrereqByGuide[guideKey] = nil
    else
        wipe(RA.charDB.stepIndexByGuide)
        wipe(RA.charDB.browsingByGuide)
        wipe(RA.charDB.manualSteps)
        wipe(RA.charDB.manualSegments)
        wipe(RA.charDB.skippedQuests)
        wipe(RA.charDB.keptQuests)
        wipe(RA.charDB.promptedLowByGuide)
        wipe(RA.charDB.promptedPrereqByGuide)
        wipe(RA.charDB.catchUpSteps)
    end
end

function SavedVars:GetDefaults()
    return PROFILE_DEFAULTS
end
