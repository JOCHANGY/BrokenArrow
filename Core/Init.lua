local ADDON_NAME, RA = ...

_G.RestedArrow = RA
RA.ADDON_NAME = ADDON_NAME
RA.MEDIA_PATH = "Interface\\AddOns\\" .. ADDON_NAME .. "\\Media\\"

local GetAddOnMetadata = (C_AddOns and C_AddOns.GetAddOnMetadata) or _G.GetAddOnMetadata
RA.VERSION = (GetAddOnMetadata and GetAddOnMetadata(ADDON_NAME, "Version")) or "1.0.0"

-- Keybinding localization strings
BINDING_HEADER_RESTEDARROW = "RestedArrow"
BINDING_NAME_RESTEDARROW_TOGGLE = "Toggle Guide Window"
BINDING_NAME_RESTEDARROW_SMART_SYNC = "Run Smart Sync"
BINDING_NAME_RESTEDARROW_NEXT_STEP = "Next Step"
BINDING_NAME_RESTEDARROW_PREV_STEP = "Previous Step"
BINDING_NAME_RESTEDARROW_COMPLETE_STEP = "Toggle Complete Manual Step"
_G["BINDING_NAME_CLICK RestedArrowItemButton:LeftButton"] = "Use Step Quest Item"
_G["BINDING_NAME_CLICK RestedArrowTargetButton:LeftButton"] = "Target Step NPC / Mob"

--------------------------------------------------------------------------------
-- Logging & WoW Forever (16001) secret-value safe utilities
--------------------------------------------------------------------------------

function RA:Print(msg)
    if DEFAULT_CHAT_FRAME then
        DEFAULT_CHAT_FRAME:AddMessage(("|cff4fd1c5Rested|r|cfff6e05eArrow|r: %s"):format(tostring(msg)))
    end
end

function RA:Debug(fmtStr, ...)
    if self.db and self.db.profile and self.db.profile.general and self.db.profile.general.debug then
        local text = select("#", ...) > 0 and string.format(fmtStr, ...) or tostring(fmtStr)
        if DEFAULT_CHAT_FRAME then
            DEFAULT_CHAT_FRAME:AddMessage(("|cff718096[RA Debug]|r %s"):format(text))
        end
    end
end

local canaccessvalue = _G.canaccessvalue

function RA:SafeNum(v)
    if type(v) ~= "number" then return nil end
    if canaccessvalue and not canaccessvalue(v) then return nil end
    if v ~= v then return nil end -- NaN guard
    return v
end

function RA:SafeStr(v)
    if type(v) ~= "string" then return nil end
    if canaccessvalue and not canaccessvalue(v) then return nil end
    return v
end

function RA:Clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

function RA:SafeCall(fn, ...)
    if type(fn) ~= "function" then return false end
    return pcall(fn, ...)
end

-- Cross-version API helpers (WoW Forever 16001 uses modern namespaces)
function RA:GetItemCount(itemId, includeBank)
    if not itemId then return 0 end
    local fn = (C_Item and C_Item.GetItemCount) or _G.GetItemCount
    if not fn then return 0 end
    local count = fn(itemId, includeBank and true or false)
    return self:SafeNum(count) or 0
end

function RA:GetItemName(itemId)
    if not itemId then return nil end
    if C_Item and C_Item.GetItemNameByID then
        local name = C_Item.GetItemNameByID(itemId)
        if name then return name end
    end
    local fn = (C_Item and C_Item.GetItemInfo) or _G.GetItemInfo
    if fn then
        local name = fn(itemId)
        if name then return name end
    end
    return nil
end

function RA:GetItemIcon(itemId)
    if not itemId then return nil end
    if C_Item and C_Item.GetItemIconByID then
        local icon = C_Item.GetItemIconByID(itemId)
        if icon then return icon end
    end
    if _G.GetItemIcon then
        return _G.GetItemIcon(itemId)
    end
    return nil
end

function RA:GetItemCooldown(itemId)
    if not itemId then return 0, 0, 1 end
    local fn = (C_Item and C_Item.GetItemCooldown)
        or (C_Container and C_Container.GetItemCooldown)
        or _G.GetItemCooldown
    if not fn then return 0, 0, 1 end
    local start, duration, enable = fn(itemId)
    return self:SafeNum(start) or 0, self:SafeNum(duration) or 0, self:SafeNum(enable) or 1
end

function RA:IsSpellKnown(spellId)
    if not spellId then return false end
    if C_SpellBook and C_SpellBook.IsSpellKnown then
        local ok, known = pcall(C_SpellBook.IsSpellKnown, spellId)
        if ok and known then return true end
    end
    if _G.IsPlayerSpell and _G.IsPlayerSpell(spellId) then return true end
    if _G.IsSpellKnown and _G.IsSpellKnown(spellId) then return true end
    return false
end

function RA:GetSpellName(spellId)
    if not spellId then return nil end
    if C_Spell and C_Spell.GetSpellInfo then
        local info = C_Spell.GetSpellInfo(spellId)
        if info and info.name then return info.name end
    elseif _G.GetSpellInfo then
        return (_G.GetSpellInfo(spellId))
    end
    return nil
end

function RA:GetSpellIcon(spellId)
    if not spellId then return nil end
    if C_Spell and C_Spell.GetSpellTexture then
        return C_Spell.GetSpellTexture(spellId)
    elseif _G.GetSpellTexture then
        return _G.GetSpellTexture(spellId)
    end
    return nil
end

function RA:GetBackdropTemplate()
    return BackdropTemplateMixin and "BackdropTemplate" or nil
end

--------------------------------------------------------------------------------
-- Combat-safe frame dragging helper
--------------------------------------------------------------------------------

local dragConfigs = {}
local activeDrags = {}

function RA:MakeDraggable(frame, opts)
    dragConfigs[frame] = opts or {}
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:SetClampedToScreen(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", function(f)
        self:StartDrag(f)
    end)
    frame:SetScript("OnDragStop", function(f)
        self:StopDrag(f)
    end)
    frame:HookScript("OnHide", function(f)
        self:StopDrag(f)
    end)
end

function RA:AddDragHandle(handle, targetFrame)
    handle:EnableMouse(true)
    handle:RegisterForDrag("LeftButton")
    handle:SetScript("OnDragStart", function()
        self:StartDrag(targetFrame)
    end)
    handle:SetScript("OnDragStop", function()
        self:StopDrag(targetFrame)
    end)
end

function RA:StartDrag(frame)
    local cfg = dragConfigs[frame]
    if not cfg or activeDrags[frame] then return end
    if InCombatLockdown and InCombatLockdown() and frame:IsProtected() then return end
    if cfg.canDrag and not cfg.canDrag() then return end
    if cfg.requireShift and not IsShiftKeyDown() then return end
    frame:StartMoving()
    activeDrags[frame] = true
end

function RA:StopDrag(frame)
    if not activeDrags[frame] then return end
    activeDrags[frame] = nil
    frame:StopMovingOrSizing()
    local cfg = dragConfigs[frame]
    if cfg and cfg.onStop then
        cfg.onStop(frame)
    end
end

--------------------------------------------------------------------------------
-- Lightweight internal callback bus
--------------------------------------------------------------------------------

RA._callbacks = {}

function RA:On(eventName, fn)
    local list = self._callbacks[eventName]
    if not list then
        list = {}
        self._callbacks[eventName] = list
    end
    list[#list + 1] = fn
end

function RA:Fire(eventName, ...)
    local list = self._callbacks[eventName]
    if not list then return end
    for i = 1, #list do
        local ok, err = pcall(list[i], ...)
        if not ok then
            self:Debug("Callback error [%s]: %s", eventName, tostring(err))
        end
    end
end

--------------------------------------------------------------------------------
-- Debounced refresh scheduler
--------------------------------------------------------------------------------

local DEFER_DELAY = 0.10
local DEFER_MAX_WAIT = 0.35
local refreshQueued = false
local deferFirstAt, deferLastAt
local deferTimerRunning = false
local pendingLevelUpCheck = false
local pendingSyncReason = nil

local DEFERRED_EVENTS = {
    QUEST_LOG_UPDATE = true,
    QUEST_WATCH_UPDATE = true,
    QUEST_ACCEPTED = true,
    QUEST_REMOVED = true,
    QUEST_TURNED_IN = true,
    BAG_UPDATE_DELAYED = true,
    PLAYER_XP_UPDATE = true,
    ZONE_CHANGED = true,
    ZONE_CHANGED_INDOORS = true,
    ZONE_CHANGED_NEW_AREA = true,
    AREA_POIS_UPDATED = true,
    SKILL_LINES_CHANGED = true,
    TAXIMAP_OPENED = true,
    HEARTHSTONE_BOUND = true,
    UNIT_SPELLCAST_SUCCEEDED = true,
}

local function SafeRefreshCall(fn)
    local handler = _G.geterrorhandler and _G.geterrorhandler() or nil
    if handler then
        xpcall(fn, handler)
    else
        fn()
    end
end

local function ExecuteRefresh(reason)
    refreshQueued = false
    deferFirstAt, deferLastAt = nil, nil

    if RA.QuestState then
        RA.QuestState:InvalidateCache()
    end

    if RA.SyncEngine and RA.SyncEngine:IsReady() then
        RA.SyncEngine:EvaluateActiveGuide(reason or "REFRESH")
    end

    if RA.MainWindow then
        SafeRefreshCall(function() RA.MainWindow:Refresh() end)
    end

    if RA.ActionBar then
        SafeRefreshCall(function() RA.ActionBar:Refresh() end)
    end

    if RA.GuideArrow then
        SafeRefreshCall(function() RA.GuideArrow:Refresh() end)
    end

    if RA.MapOverlay then
        SafeRefreshCall(function() RA.MapOverlay:MarkDirty() end)
    end

    if pendingLevelUpCheck then
        pendingLevelUpCheck = false
        if RA.Prompts and RA.SyncEngine and RA.SyncEngine:GetActiveGuide() then
            RA.Prompts:CheckLowQuests(false, true)
        end
    end
end

local function CheckDeferredTimer()
    deferTimerRunning = false
    if not deferFirstAt then return end
    local now = GetTime()
    local due = math.min(deferLastAt + DEFER_DELAY, deferFirstAt + DEFER_MAX_WAIT)
    local wait = due - now
    if wait > 0 then
        deferTimerRunning = true
        C_Timer.After(wait, CheckDeferredTimer)
        return
    end
    local reason = pendingSyncReason
    pendingSyncReason = nil
    ExecuteRefresh(reason or "DEFERRED")
end

function RA:RequestRefresh(reason, immediate)
    if not immediate and DEFERRED_EVENTS[reason] then
        local now = GetTime()
        deferFirstAt = deferFirstAt or now
        deferLastAt = now
        pendingSyncReason = reason
        if not deferTimerRunning then
            deferTimerRunning = true
            C_Timer.After(DEFER_DELAY, CheckDeferredTimer)
        end
        return
    end
    if immediate then
        deferFirstAt, deferLastAt = nil, nil
        pendingSyncReason = nil
        ExecuteRefresh(reason or "IMMEDIATE")
        return
    end
    if refreshQueued then return end
    refreshQueued = true
    pendingSyncReason = reason or pendingSyncReason
    C_Timer.After(0, function()
        local r = pendingSyncReason
        pendingSyncReason = nil
        ExecuteRefresh(r or "QUEUED")
    end)
end

--------------------------------------------------------------------------------
-- Global keybinding entry points
--------------------------------------------------------------------------------

function _G.RestedArrow_ToggleWindow()
    if RA.MainWindow then RA.MainWindow:Toggle() end
end

function _G.RestedArrow_SmartSync()
    if RA.SyncEngine then
        RA.SyncEngine:SmartSyncCurrentGuide(true)
        RA:RequestRefresh("MANUAL_SYNC", true)
    end
end

function _G.RestedArrow_NextStep()
    if RA.SyncEngine then
        RA.SyncEngine:StepNext()
        RA:RequestRefresh("STEP_NAV", true)
    end
end

function _G.RestedArrow_PrevStep()
    if RA.SyncEngine then
        RA.SyncEngine:StepPrev()
        RA:RequestRefresh("STEP_NAV", true)
    end
end

function _G.RestedArrow_CompleteCurrentStep()
    if RA.SyncEngine then
        RA.SyncEngine:ToggleManualStepComplete()
        RA:RequestRefresh("MANUAL_STEP", true)
    end
end

--------------------------------------------------------------------------------
-- Main WoW Event Frame & Bootstrap
--------------------------------------------------------------------------------

local eventFrame = CreateFrame("Frame")
RA.eventFrame = eventFrame

local function RegisterSafeEvent(frame, eventName)
    if C_EventUtils and C_EventUtils.IsEventValid then
        if not C_EventUtils.IsEventValid(eventName) then return end
    end
    pcall(frame.RegisterEvent, frame, eventName)
end

local initialized = false
local bootAttempts = 0

local function FinishBootstrap()
    if RA.RXPAdapter then
        RA.RXPAdapter:RefreshIndex()
        RA.RXPAdapter:ApplyNativeUIVisibility()
    end

    if RA.SyncEngine then
        RA.SyncEngine:Initialize()
    end

    if RA.MainWindow then
        RA.MainWindow:Initialize()
    end

    if RA.ActionBar then
        RA.ActionBar:Initialize()
    end

    if RA.GuideArrow then
        RA.GuideArrow:Initialize()
    end

    if RA.MapOverlay then
        RA.MapOverlay:Initialize()
    end

    if RA.MinimapButton then
        RA.MinimapButton:Initialize()
    end

    if RA.Automation then
        RA.Automation:Initialize()
    end

    if RA.SlashCommands then
        RA.SlashCommands:Initialize()
    end

    -- Wait briefly for RXPGuides only when it is actually installed/loaded;
    -- standalone QuestieDB / Quest Log mode boots immediately with zero polling delay.
    local hasRXP = (_G.RXP ~= nil)
        or (C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded("RXPGuides"))
        or (_G.IsAddOnLoaded and _G.IsAddOnLoaded("RXPGuides"))

    if not hasRXP then
        local function IsAddonPresent(name)
            return (C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded(name))
                or (_G.IsAddOnLoaded and _G.IsAddOnLoaded(name))
                or false
        end
        local function RefreshHBD()
            if (not RA.HBD or RA.HBD.isBuiltin) and LibStub then
                local ext = LibStub("HereBeDragons-2.0", true)
                if ext then
                    RA.HBD = ext
                    return true
                end
            end
            if not RA.HBD and RA.WorldMapMath then
                RA.HBD = RA.WorldMapMath
            end
            return false
        end
        local wantQDB = IsAddonPresent("Questie") or IsAddonPresent("QuestieDB")
        local wantHBD = wantQDB or IsAddonPresent("TomTom")
        local standaloneAttempts = 0
        local prevHadQDB = false
        local function CheckLateStandaloneDeps()
            standaloneAttempts = standaloneAttempts + 1
            local gotHBD = RefreshHBD()
            local hasQDB = (RA.QuestDBBridge and RA.QuestDBBridge:IsAvailable()) == true
            local gotQDB = hasQDB and not prevHadQDB
            prevHadQDB = hasQDB
            if gotQDB and RA.SyncEngine and RA.SyncEngine:GetGuideSource() == "auto"
                and RA.SyncEngine:GetStandaloneMode() == "questlog" then
                RA.SyncEngine:LoadStandaloneMode("zone", { announce = false })
            elseif gotHBD or gotQDB then
                RA:RequestRefresh("LATE_STANDALONE_DEPS", true)
            end
            local hasExtHBD = RA.HBD ~= nil and not RA.HBD.isBuiltin
            local stillWaiting = (wantHBD and not hasExtHBD) or (wantQDB and not hasQDB)
            if stillWaiting and standaloneAttempts < 10 then
                C_Timer.After(0.5, CheckLateStandaloneDeps)
            end
        end
        C_Timer.After(0.10, function()
            RefreshHBD()
            prevHadQDB = (RA.QuestDBBridge and RA.QuestDBBridge:IsAvailable()) == true
            if RA.SyncEngine then
                RA.SyncEngine:OnGuidesAvailable()
            end
            RA:RequestRefresh("BOOT_STANDALONE", true)
            local hasExtHBD = RA.HBD ~= nil and not RA.HBD.isBuiltin
            local stillWaiting = (wantHBD and not hasExtHBD) or (wantQDB and not prevHadQDB)
            if stillWaiting then
                C_Timer.After(0.5, CheckLateStandaloneDeps)
            end
        end)
        return
    end

    local function WaitForRXPGuides()
        bootAttempts = bootAttempts + 1
        local count = RA.RXPAdapter and RA.RXPAdapter:RefreshIndex() or 0
        local rxpReady = _G.RXP and _G.RXP.addonLoaded and count > 0
        if rxpReady or bootAttempts >= 25 then
            if RA.RXPAdapter then
                RA.RXPAdapter:ApplyNativeUIVisibility()
            end
            if RA.SyncEngine then
                RA.SyncEngine:OnGuidesAvailable()
            end
            RA:RequestRefresh("BOOT_READY", true)
            -- Gentle second sweep for lazily imported guides
            if bootAttempts < 25 then
                C_Timer.After(2.0, function()
                    if RA.RXPAdapter then
                        local before = RA.RXPAdapter:GetGuideCount()
                        local after = RA.RXPAdapter:RefreshIndex()
                        RA.RXPAdapter:ApplyNativeUIVisibility()
                        if after ~= before then
                            RA:RequestRefresh("LATE_GUIDES")
                        end
                    end
                end)
            end
        else
            C_Timer.After(0.4, WaitForRXPGuides)
        end
    end

    C_Timer.After(0.25, WaitForRXPGuides)
end

local GAME_EVENTS = {
    "QUEST_LOG_UPDATE",
    "QUEST_WATCH_UPDATE",
    "QUEST_ACCEPTED",
    "QUEST_REMOVED",
    "QUEST_TURNED_IN",
    "QUEST_DATA_LOAD_RESULT",
    "BAG_UPDATE_DELAYED",
    "PLAYER_XP_UPDATE",
    "PLAYER_LEVEL_UP",
    "ZONE_CHANGED",
    "ZONE_CHANGED_INDOORS",
    "ZONE_CHANGED_NEW_AREA",
    "AREA_POIS_UPDATED",
    "TAXIMAP_OPENED",
    "HEARTHSTONE_BOUND",
    "MERCHANT_SHOW",
    "MERCHANT_CLOSED",
    "TRAINER_SHOW",
    "TRAINER_CLOSED",
    "TRAINER_UPDATE",
    "SKILL_LINES_CHANGED",
    "LEARNED_SPELL_IN_TAB",
    "SPELLS_CHANGED",
    "PLAYER_TARGET_CHANGED",
    "PLAYER_REGEN_DISABLED",
    "PLAYER_REGEN_ENABLED",
    "PLAYER_CONTROL_LOST",
    "PLAYER_CONTROL_GAINED",
    "UI_INFO_MESSAGE",
    "UNIT_SPELLCAST_SUCCEEDED",
    "PLAYER_DEAD",
    "PLAYER_ALIVE",
    "PLAYER_UNGHOST",
}

RegisterSafeEvent(eventFrame, "ADDON_LOADED")
RegisterSafeEvent(eventFrame, "PLAYER_LOGIN")
RegisterSafeEvent(eventFrame, "PLAYER_ENTERING_WORLD")

eventFrame:SetScript("OnEvent", function(_, event, arg1, arg2, arg3)
    if event == "ADDON_LOADED" then
        if arg1 == ADDON_NAME and RA.SavedVars then
            RA.SavedVars:Initialize()
        elseif arg1 == "Blizzard_WorldMap" and RA.MapOverlay and RA.MapOverlay.EnsureWorldMap then
            RA.MapOverlay:EnsureWorldMap()
            RA.MapOverlay:MarkDirty()
        end
        return
    end

    if event == "PLAYER_LOGIN" then
        if initialized then return end
        initialized = true
        if (not RA.HBD or RA.HBD.isBuiltin) and LibStub then
            local extHBD = LibStub("HereBeDragons-2.0", true)
            if extHBD then RA.HBD = extHBD end
        end
        if not RA.HBD and RA.WorldMapMath then
            RA.HBD = RA.WorldMapMath
        end
        if RA.SavedVars then
            RA.SavedVars:Initialize()
        end
        if RA.QuestDBBridge then
            RA.QuestDBBridge:Initialize()
        end
        for i = 1, #GAME_EVENTS do
            RegisterSafeEvent(eventFrame, GAME_EVENTS[i])
        end
        FinishBootstrap()
        return
    end

    if event == "PLAYER_REGEN_DISABLED" then
        for frame in pairs(activeDrags) do
            RA:StopDrag(frame)
        end
        return
    end

    if event == "PLAYER_REGEN_ENABLED" then
        if RA.ActionBar then
            RA.ActionBar:FlushPending()
        end
        return
    end

    if event == "QUEST_TURNED_IN" and type(arg1) == "number" then
        if RA.QuestState then
            RA.QuestState:RecordTurnIn(arg1)
        end
        RA:RequestRefresh(event)
        return
    end

    if event == "QUEST_ACCEPTED" then
        local qid = type(arg2) == "number" and arg2 or (type(arg1) == "number" and arg1 or nil)
        if qid and RA.QuestState then
            RA.QuestState:RecordAccept(qid)
        end
        RA:RequestRefresh(event)
        return
    end

    if event == "QUEST_DATA_LOAD_RESULT" then
        if arg2 and RA.QuestState then
            RA.QuestState:OnQuestDataLoaded(arg1)
            RA:RequestRefresh("QUEST_LOG_UPDATE")
        end
        return
    end

    if event == "PLAYER_LEVEL_UP" then
        pendingLevelUpCheck = true
        C_Timer.After(0.5, function()
            RA:RequestRefresh("PLAYER_LEVEL_UP", true)
        end)
        return
    end

    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        if arg1 ~= "player" then return end
        local spellId = RA:SafeNum(arg3)
        if spellId and RA.SyncEngine then
            RA.SyncEngine:OnPlayerSpellCast(spellId)
        end
        RA:RequestRefresh(event)
        return
    end

    if event == "MERCHANT_SHOW" or event == "MERCHANT_CLOSED" then
        if RA.SyncEngine then
            RA.SyncEngine:OnMerchantEvent(event)
        end
        RA:RequestRefresh("MERCHANT")
        return
    end

    if event == "TRAINER_SHOW" or event == "TRAINER_CLOSED" then
        if RA.SyncEngine then
            RA.SyncEngine:OnTrainerEvent(event)
        end
        RA:RequestRefresh("TRAINER")
        return
    end

    if event == "TAXIMAP_OPENED" then
        if RA.SyncEngine then
            RA.SyncEngine:OnTaxiMapOpened()
        end
        RA:RequestRefresh(event)
        return
    end

    if event == "PLAYER_TARGET_CHANGED" then
        if RA.ActionBar then
            RA.ActionBar:UpdateTargetHighlight()
        end
        return
    end

    if event == "UI_INFO_MESSAGE" then
        local msg = RA:SafeStr(arg2)
        if msg and (_G.ERR_NEWTAXIPATH == msg or _G.ERR_TAXINOPATHS == msg) then
            if RA.SyncEngine then
                RA.SyncEngine:OnFlightPointLearned()
            end
            RA:RequestRefresh("FP_LEARNED", true)
        end
        return
    end

    if event == "PLAYER_ENTERING_WORLD" then
        if RA.RXPAdapter then
            C_Timer.After(0.2, function()
                RA.RXPAdapter:ApplyNativeUIVisibility()
            end)
        end
        RA:RequestRefresh(event)
        return
    end

    RA:RequestRefresh(event)
end)
