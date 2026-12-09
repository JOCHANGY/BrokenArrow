local _, RA = ...

RA.SyncEngine = {}
local Engine = RA.SyncEngine

Engine.AUTO_ZONE_KEY = "__AUTO_ZONE__"
Engine.QUEST_LOG_KEY = "__QUEST_LOG__"

local activeGuide = nil
local currentStepIndex = 1
local stepStates = {}       -- [stepIndex] = { status, reason, segStates, completedCount, totalActionable, ... }
local stickyActive = {}     -- array of { step, state }
local catchUpSteps = {}     -- array of synthetic catch-up step tables
local activeAudit = nil
local heldTurnIns = {}      -- array of { questId, title, stepIndex }
local lowQuestSummary = { gray = {}, green = {} }
local arrivedWaypoints = {} -- [stepKey] = true (session proximity arrivals)
local merchantVisitedAt = {}-- [stepId] = true
local trainerVisitedAt = {} -- [stepId] = true
local hearthCastAt = {}     -- [stepId] = true
local fpLearnedAt = {}      -- [stepId] = true
local ready = false
local focusWaypointOverride = nil
local loopWaypointIndex = {}-- [stepId] = wpIndex
local activeRoute = nil       -- output of RA.RouteOptimizer:BuildOptimalRoute()

local HEARTH_SPELLS = {
    [8690] = true,   -- Hearthstone
    [556] = true,    -- Astral Recall
    [348699] = true, -- Dark Portal / alt hearth
    [184871] = true, -- Garrison/variant hearth
}

function Engine:Initialize()
    if RA.charDB and RA.charDB.catchUpSteps and #RA.charDB.catchUpSteps > 0 then
        catchUpSteps = RA.PrereqAuditor:RestoreCatchUpSteps(RA.charDB.catchUpSteps)
    end
    ready = true
end

function Engine:IsReady()
    return ready
end

function Engine:GetActiveGuide()
    return activeGuide
end

function Engine:GetActiveGuideKey()
    return activeGuide and activeGuide.key or (RA.charDB and RA.charDB.activeGuideKey)
end

function Engine:GetCurrentStepIndex()
    return currentStepIndex
end

function Engine:GetStepState(stepIndex)
    return stepStates[stepIndex]
end

function Engine:GetStickySteps()
    return stickyActive
end

function Engine:GetActiveAudit()
    return activeAudit
end

function Engine:GetHeldTurnIns()
    return heldTurnIns
end

function Engine:GetLowQuestSummary()
    return lowQuestSummary
end

function Engine:GetCatchUpSteps()
    return catchUpSteps
end

function Engine:GetActiveCatchUpStep()
    for i = 1, #catchUpSteps do
        local st = catchUpSteps[i]
        if not RA.QuestState:IsCompleted(st.questId) then
            return st, i
        end
    end
    return nil, nil
end

function Engine:SetCatchUpSteps(steps)
    catchUpSteps = steps or {}
    if RA.charDB then
        RA.charDB.catchUpSteps = RA.PrereqAuditor:SerializeCatchUpSteps(catchUpSteps)
    end
    focusWaypointOverride = nil
    RA:RequestRefresh("CATCHUP_UPDATED", true)
end

function Engine:ClearCatchUpSteps()
    wipe(catchUpSteps)
    if RA.charDB then
        RA.charDB.catchUpSteps = {}
    end
    focusWaypointOverride = nil
    RA:RequestRefresh("CATCHUP_CLEARED", true)
end

function Engine:IsBrowsing()
    if not activeGuide or not RA.charDB then return false end
    return RA.charDB.browsingByGuide[activeGuide.key] == true
end

function Engine:SetBrowsing(flag)
    if not activeGuide or not RA.charDB then return end
    RA.charDB.browsingByGuide[activeGuide.key] = flag and true or false
end

local function SameWaypointPos(a, b)
    if not a or not b then return false end
    if a == b then return true end
    return a.mapID == b.mapID
        and math.abs((a.x or 0) - (b.x or 0)) < 0.05
        and math.abs((a.y or 0) - (b.y or 0)) < 0.05
end

local function PruneStaleFocusWaypoint(route, reason)
    if not (focusWaypointOverride and route) then return end
    if reason ~= "QUEST_ACCEPTED" and reason ~= "QUEST_TURNED_IN" and reason ~= "QUEST_LOG_UPDATE" and reason ~= "BAG_UPDATE_DELAYED" and reason ~= "ZONE_CHANGED_NEW_AREA" then
        return
    end
    local lists = { route.stops or {}, route.queued or {} }
    for li = 1, 2 do
        for si = 1, #lists[li] do
            local st = lists[li][si]
            if SameWaypointPos(st.primaryWaypoint, focusWaypointOverride) then
                return
            end
            for ti = 1, #(st.taskMeta or {}) do
                local tw = st.taskMeta[ti] and st.taskMeta[ti].waypoint
                if SameWaypointPos(tw, focusWaypointOverride) then
                    return
                end
            end
        end
    end
    focusWaypointOverride = nil
end

local function MakeStandaloneGuide(mode)
    local isZone = (mode == "zone")
    local name = isZone and "Auto Zone Router" or "Quest Log Router"
    if isZone and C_Map and C_Map.GetBestMapForUnit and C_Map.GetMapInfo then
        local mapID = RA:SafeNum(C_Map.GetBestMapForUnit("player"))
        local mi = mapID and C_Map.GetMapInfo(mapID)
        if mi and mi.name and mi.name ~= "" then
            name = "Auto: " .. mi.name
        end
    end
    return {
        key = isZone and Engine.AUTO_ZONE_KEY or Engine.QUEST_LOG_KEY,
        isStandalone = true,
        standaloneMode = isZone and "zone" or "questlog",
        name = name,
        group = isZone and "Standalone (QuestieDB)" or "Standalone (Quest Log)",
        category = "Dynamic",
        steps = {},
        labels = {},
        questIds = {},
        questSet = {},
        acceptStepByQuest = {},
        turninStepByQuest = {},
        completeStepsByQuest = {},
        requiredItems = {},
    }
end

function Engine:IsStandaloneMode()
    return activeGuide ~= nil and activeGuide.isStandalone == true
end

function Engine:GetStandaloneMode()
    return self:IsStandaloneMode() and activeGuide.standaloneMode or nil
end

function Engine:GetGuideSource()
    local src = RA.db and RA.db.profile and RA.db.profile.routing and RA.db.profile.routing.guideSource
    if src == "rxp" or src == "zone" or src == "questlog" then
        return src
    end
    return "auto"
end

function Engine:LoadStandaloneMode(mode, opts)
    opts = opts or {}
    local normMode = (mode == "questlog" or mode == "log") and "questlog" or "zone"
    activeGuide = MakeStandaloneGuide(normMode)
    currentStepIndex = 1
    if RA.charDB then
        RA.charDB.activeGuideKey = activeGuide.key
        RA.charDB.browsingByGuide[activeGuide.key] = false
    end
    focusWaypointOverride = nil
    activeRoute = nil
    wipe(loopWaypointIndex)
    if RA.RouteOptimizer then RA.RouteOptimizer:ResetSession() end
    self:EvaluateActiveGuide("LOAD_STANDALONE")
    RA:RequestRefresh("LOAD_STANDALONE", true)
    if opts.announce then
        if normMode == "zone" then
            local suffix = RA.QuestDBBridge:IsAvailable() and " (QuestieDB + Quest Log)" or " (Quest Log fallback — enable QuestieDB for zone pickups)"
            RA:Print("Loaded |cff4fd1c5Dynamic Zone Auto-Router|r" .. suffix .. ".")
        else
            RA:Print("Loaded |cff4fd1c5Quest Log Router|r (optimizing active quests only).")
        end
    end
    return true
end

function Engine:SetGuideSource(src, announce)
    if not (RA.db and RA.db.profile and RA.db.profile.routing) then return end
    src = (src == "rxp" or src == "zone" or src == "questlog") and src or "auto"
    RA.db.profile.routing.guideSource = src

    if src == "zone" then
        self:LoadStandaloneMode("zone", { announce = announce })
    elseif src == "questlog" then
        self:LoadStandaloneMode("questlog", { announce = announce })
    elseif src == "rxp" then
        local count = RA.RXPAdapter and RA.RXPAdapter:GetGuideCount() or 0
        if count > 0 then
            if self:IsStandaloneMode() or not activeGuide then
                local best = self:FindBestRecommendedGuide()
                if best then
                    self:LoadGuide(best.meta.key, { smartSync = true, announce = announce, showPrompts = false })
                end
            elseif announce then
                RA:Print("Guide source set to |cff4fd1c5RestedXP|r.")
            end
        elseif announce then
            RA:Print("No RestedXP guides loaded — keeping standalone routing active until RXPGuides is enabled.")
            if not activeGuide then
                self:LoadStandaloneMode(RA.QuestDBBridge:IsAvailable() and "zone" or "questlog", { announce = false })
            end
        end
    else -- "auto"
        local count = RA.RXPAdapter and RA.RXPAdapter:GetGuideCount() or 0
        if count > 0 then
            if not activeGuide or self:IsStandaloneMode() then
                local best = self:FindBestRecommendedGuide()
                if best then
                    self:LoadGuide(best.meta.key, { smartSync = true, announce = announce, showPrompts = false })
                    return
                end
            end
            if announce then RA:Print("Guide source: |cff4fd1c5Auto|r (using RestedXP).") end
        else
            local mode = RA.QuestDBBridge:IsAvailable() and "zone" or "questlog"
            self:LoadStandaloneMode(mode, { announce = announce })
        end
    end
end

function Engine:CycleRouteFocus(delta)
    local stops = self:GetRouteStops()
    local wpStops = {}
    for i = 1, #stops do
        if stops[i].primaryWaypoint then
            wpStops[#wpStops + 1] = stops[i]
        end
    end
    if #wpStops == 0 then return end
    local curPos = 1
    if focusWaypointOverride then
        for i = 1, #wpStops do
            if SameWaypointPos(wpStops[i].primaryWaypoint, focusWaypointOverride) then
                curPos = i
                break
            end
        end
    end
    local nextPos = ((curPos - 1 + delta) % #wpStops) + 1
    if nextPos == 1 then
        self:SetFocusWaypoint(nil)
    else
        self:SetFocusWaypoint(wpStops[nextPos].primaryWaypoint)
    end
end

function Engine:GetRouteMode()
    if self:IsStandaloneMode() then return "smart" end
    local mode = RA.db and RA.db.profile and RA.db.profile.routing and RA.db.profile.routing.mode
    return (mode == "sequential") and "sequential" or "smart"
end

function Engine:IsSmartRouteActive()
    if self:IsStandaloneMode() then
        return activeRoute ~= nil and activeRoute.stops ~= nil and #activeRoute.stops > 0
    end
    if self:GetRouteMode() ~= "smart" then return false end
    if self:IsBrowsing() then return false end
    if self:GetActiveCatchUpStep() then return false end
    return activeRoute ~= nil and activeRoute.stops ~= nil and #activeRoute.stops > 0
end

function Engine:SetRouteMode(mode)
    if not (RA.db and RA.db.profile and RA.db.profile.routing) then return end
    local normMode = (mode == "sequential" or mode == "linear") and "sequential" or "smart"
    RA.db.profile.routing.mode = normMode
    focusWaypointOverride = nil
    if normMode == "smart" then
        self:SetBrowsing(false)
        if RA.RouteOptimizer then RA.RouteOptimizer:ResetSession() end
    end
    RA:RequestRefresh("ROUTE_MODE", true)
end

function Engine:ToggleRouteMode()
    if self:IsStandaloneMode() then
        RA:Print("Standalone mode always uses |cff4fd1c5Smart Batch|r routing. Use |cfff6e05e/ra source zone|r or |cfff6e05e/ra source questlog|r to switch.")
        return
    end
    local nextMode = self:GetRouteMode() == "smart" and "sequential" or "smart"
    self:SetRouteMode(nextMode)
    if nextMode == "smart" then
        RA:Print("Routing mode: |cff4fd1c5Smart Batch|r (multi-quest pickup & optimal order).")
    else
        RA:Print("Routing mode: |cfff6e05eSequential|r (original RestedXP step order).")
    end
end

function Engine:GetRouteStops()
    return (activeRoute and activeRoute.stops) or {}
end

function Engine:GetQueuedStops()
    return (activeRoute and activeRoute.queued) or {}
end

function Engine:GetRouteSummary()
    return activeRoute
end

function Engine:GetActiveBatchQuestSet(wantKind)
    local set = {}
    local any = false
    if self:IsSmartRouteActive() and activeRoute.readyTasks then
        for i = 1, #activeRoute.readyTasks do
            local seg = activeRoute.readyTasks[i].seg
            if seg and seg.kind == wantKind and seg.questId and not self:IsQuestSkipped(seg.questId) then
                set[seg.questId] = seg
                any = true
            end
        end
        return any and set or nil
    end
    local step = self:GetCurrentStep()
    if not step then return nil end
    for _, seg in ipairs(step.segments) do
        if seg.kind == wantKind and seg.questId and not self:IsQuestSkipped(seg.questId) then
            set[seg.questId] = seg
            any = true
        end
    end
    return any and set or nil
end

function Engine:HasActiveBatchKind(kindA, kindB)
    if self:IsSmartRouteActive() and activeRoute.readyTasks then
        for i = 1, #activeRoute.readyTasks do
            local k = activeRoute.readyTasks[i].kind
            if k == kindA or (kindB and k == kindB) then
                return true
            end
        end
        return false
    end
    local step = self:GetCurrentStep()
    if not step then return false end
    for _, seg in ipairs(step.segments) do
        if seg.kind == kindA or (kindB and seg.kind == kindB) then
            return true
        end
    end
    return false
end

function Engine:DeferRouteTask(taskKey)
    if not (taskKey and RA.RouteOptimizer) then return end
    RA.RouteOptimizer:DeferTask(taskKey)
    focusWaypointOverride = nil
    RA:RequestRefresh("DEFER_TASK", true)
end

function Engine:DeferRouteStop(stopObj)
    if not (stopObj and stopObj.taskMeta and RA.RouteOptimizer) then return end
    for i = 1, #stopObj.taskMeta do
        local m = stopObj.taskMeta[i]
        if m and m.taskKey then
            RA.RouteOptimizer:DeferTask(m.taskKey)
        end
    end
    focusWaypointOverride = nil
    RA:RequestRefresh("DEFER_STOP", true)
end

function Engine:CheckPlayerMovedForReroute()
    if not (activeGuide and RA.RouteOptimizer) then return end
    if not self:IsStandaloneMode() and (not activeGuide.steps or self:GetRouteMode() ~= "smart" or self:IsBrowsing() or self:GetActiveCatchUpStep()) then
        return
    end
    local threshold = (RA.db and RA.db.profile and RA.db.profile.routing and RA.db.profile.routing.rerouteMoveDistance) or 60
    if not RA.RouteOptimizer:HasPlayerMovedEnough(threshold) then return end

    local prevKey = activeRoute and activeRoute.stops and activeRoute.stops[1] and activeRoute.stops[1].stopKey
    local prevSig = ""
    if activeRoute and activeRoute.stops then
        local p = {}
        for i = 1, #activeRoute.stops do p[i] = activeRoute.stops[i].stopKey end
        prevSig = table.concat(p, ">>")
    end

    local newRoute
    if self:IsStandaloneMode() then
        newRoute = RA.RouteOptimizer:BuildStandaloneRoute(activeGuide.standaloneMode, "MOVED")
    else
        newRoute = RA.RouteOptimizer:BuildOptimalRoute(activeGuide, stepStates, currentStepIndex, "MOVED")
    end
    activeRoute = newRoute

    local newKey = newRoute and newRoute.stops and newRoute.stops[1] and newRoute.stops[1].stopKey
    local newSig = ""
    if newRoute and newRoute.stops then
        local p = {}
        for i = 1, #newRoute.stops do p[i] = newRoute.stops[i].stopKey end
        newSig = table.concat(p, ">>")
    end

    if newKey ~= prevKey then
        if RA.ActionBar then RA.ActionBar:Refresh() end
        if RA.GuideArrow then RA.GuideArrow:Refresh() end
    end
    if newSig ~= prevSig then
        if RA.MapOverlay then RA.MapOverlay:MarkDirty() end
    end
    if RA.MainWindow then
        RA.MainWindow:Refresh()
    end
end

function Engine:GetCurrentStep()
    local cuStep = self:GetActiveCatchUpStep()
    if cuStep and not self:IsBrowsing() then
        local stState = self:EvaluateSingleStep(cuStep, nil, false)
        return cuStep, stState, true
    end
    if self:IsSmartRouteActive() then
        local stop = activeRoute.stops[1]
        return stop, stop._state, false
    end
    if not activeGuide or not activeGuide.steps then return nil, nil, false end
    local st = activeGuide.steps[currentStepIndex]
    return st, stepStates[currentStepIndex], false
end

function Engine:SetFocusWaypoint(wp)
    focusWaypointOverride = wp
    if RA.GuideArrow then RA.GuideArrow:Refresh() end
    if RA.MapOverlay then RA.MapOverlay:MarkDirty() end
end

function Engine:GetFocusWaypoint()
    return focusWaypointOverride
end

--------------------------------------------------------------------------------
-- Manual override & quest skip helpers
--------------------------------------------------------------------------------

function Engine:IsQuestSkipped(questId)
    return questId and RA.charDB and RA.charDB.skippedQuests and RA.charDB.skippedQuests[questId] ~= nil
end

function Engine:SkipQuest(questId, reason)
    questId = tonumber(questId)
    if not questId or questId <= 0 or not RA.charDB then return end
    RA.charDB.skippedQuests[questId] = reason or "manual"
    RA.charDB.keptQuests[questId] = nil
end

function Engine:UnskipQuest(questId)
    questId = tonumber(questId)
    if not questId or questId <= 0 or not RA.charDB then return end
    RA.charDB.skippedQuests[questId] = nil
end

function Engine:KeepQuest(questId)
    questId = tonumber(questId)
    if not questId or questId <= 0 or not RA.charDB then return end
    RA.charDB.keptQuests[questId] = true
    RA.charDB.skippedQuests[questId] = nil
end

function Engine:IsSegmentManuallyDone(guideKey, segKey)
    local tbl = guideKey and RA.charDB and RA.charDB.manualSegments and RA.charDB.manualSegments[guideKey]
    return tbl and tbl[segKey] == true or false
end

function Engine:ToggleManualSegment(segKey)
    if not activeGuide or not segKey then return end
    local gk = activeGuide.key
    RA.charDB.manualSegments[gk] = RA.charDB.manualSegments[gk] or {}
    local cur = RA.charDB.manualSegments[gk][segKey] == true
    RA.charDB.manualSegments[gk][segKey] = not cur or nil
    focusWaypointOverride = nil
    self:SetBrowsing(false)
    RA:RequestRefresh("MANUAL_SEG", true)
end

function Engine:IsStepManuallyDone(guideKey, stepId)
    local tbl = guideKey and RA.charDB and RA.charDB.manualSteps and RA.charDB.manualSteps[guideKey]
    return tbl and tbl[stepId] == true or false
end

function Engine:ToggleManualStepComplete(stepIndex)
    local cuStep = self:GetActiveCatchUpStep()
    if cuStep and not stepIndex and not self:IsBrowsing() then
        -- Remove this single catch-up step
        for i = #catchUpSteps, 1, -1 do
            if catchUpSteps[i] == cuStep then
                table.remove(catchUpSteps, i)
                break
            end
        end
        RA.charDB.catchUpSteps = RA.PrereqAuditor:SerializeCatchUpSteps(catchUpSteps)
        return
    end
    if not activeGuide then return end
    if not stepIndex and self:IsSmartRouteActive() then
        local stop = activeRoute.stops[1]
        local gk = activeGuide.key
        RA.charDB.manualSegments[gk] = RA.charDB.manualSegments[gk] or {}
        for i = 1, #stop.segments do
            local seg = stop.segments[i]
            local meta = stop.taskMeta and stop.taskMeta[i]
            if meta and (meta.isExtraLog or meta.isDynamicZone) then
                if RA.RouteOptimizer and meta.taskKey then
                    RA.RouteOptimizer:DeferTask(meta.taskKey)
                end
            elseif seg and seg.key then
                RA.charDB.manualSegments[gk][seg.key] = true
            end
        end
        focusWaypointOverride = nil
        return
    end
    local idx = stepIndex or currentStepIndex
    local st = activeGuide.steps[idx]
    if not st then return end
    local gk = activeGuide.key
    RA.charDB.manualSteps[gk] = RA.charDB.manualSteps[gk] or {}
    local cur = RA.charDB.manualSteps[gk][st.stepId] == true
    RA.charDB.manualSteps[gk][st.stepId] = not cur or nil
    if not cur then
        self:SetBrowsing(false)
    end
    focusWaypointOverride = nil
end

--------------------------------------------------------------------------------
-- XP / Level evaluator (matches RXP .xp & .maxlevel rules exactly)
--------------------------------------------------------------------------------

local function EvaluateXPRequirement(targetLevel, targetXP, reverseLogic)
    if not targetLevel then return false, nil end
    local level = (UnitLevel and UnitLevel("player")) or 1
    local curXP = (UnitXP and UnitXP("player")) or 0
    local maxXP = (UnitXPMax and UnitXPMax("player")) or 1
    if maxXP <= 0 then maxXP = 1 end

    targetXP = tonumber(targetXP) or 0
    local reqLevel = targetLevel
    local reqXP = 0

    if targetXP < 0 then
        reqLevel = targetLevel - 1
        reqXP = math.max(0, maxXP + targetXP)
    elseif targetXP > 0 and targetXP < 1 then
        reqXP = math.floor(maxXP * targetXP + 0.5)
    elseif targetXP >= 1 then
        reqXP = math.floor(targetXP + 0.5)
    end

    local reached
    if level > reqLevel then
        reached = true
    elseif level < reqLevel then
        reached = false
    else
        reached = curXP >= reqXP
    end

    if reverseLogic then
        reached = not reached
    end

    local progressText = nil
    if not reached and not reverseLogic then
        if level == reqLevel and reqXP > 0 then
            progressText = string.format("%d / %d XP (Lv %d)", curXP, reqXP, reqLevel)
        elseif level < reqLevel then
            local pct = math.floor((curXP / maxXP) * 100)
            progressText = string.format("Lv %d (%d%%) -> Lv %d", level, pct, targetLevel)
        end
    end

    return reached, progressText, curXP, reqXP
end

--------------------------------------------------------------------------------
-- Live event trackers (merchant, trainer, hearth, flight point, taxi)
--------------------------------------------------------------------------------

local function MarkActiveStepFlag(tbl, matchKind)
    if not activeGuide then return end
    local st = activeGuide.steps[currentStepIndex]
    if st then tbl[st.stepId] = true end
    if Engine:IsSmartRouteActive() then
        local stop = activeRoute.stops[1]
        if stop and stop.sourceStepIndices then
            for i = 1, #stop.sourceStepIndices do
                local src = activeGuide.steps[stop.sourceStepIndices[i]]
                if src then tbl[src.stepId] = true end
            end
        end
        if matchKind and activeRoute.readyTasks then
            for i = 1, #activeRoute.readyTasks do
                local t = activeRoute.readyTasks[i]
                if t.kind == matchKind and t.sourceStep then
                    tbl[t.sourceStep.stepId] = true
                end
            end
        end
    end
end

function Engine:OnPlayerSpellCast(spellId)
    if HEARTH_SPELLS[spellId] then
        MarkActiveStepFlag(hearthCastAt, "HEARTH")
    end
end

function Engine:OnMerchantEvent(event)
    if event == "MERCHANT_SHOW" then
        MarkActiveStepFlag(merchantVisitedAt, "VENDOR")
    end
end

function Engine:OnTrainerEvent(event)
    if event == "TRAINER_SHOW" then
        MarkActiveStepFlag(trainerVisitedAt, "TRAIN")
    end
end

function Engine:OnFlightPointLearned()
    MarkActiveStepFlag(fpLearnedAt, "FP")
end

function Engine:OnTaxiMapOpened()
    if not (_G.NumTaxiNodes and _G.TaxiNodeName and _G.TaxiNodeGetType) then return end
    local num = _G.NumTaxiNodes() or 0
    RA.charDB.knownFlightPoints = RA.charDB.knownFlightPoints or {}
    for i = 1, num do
        local nodeType = _G.TaxiNodeGetType(i)
        if nodeType == "CURRENT" or nodeType == "REACHABLE" then
            local rawName = RA:SafeStr(_G.TaxiNodeName(i))
            if rawName and rawName ~= "" then
                local short = rawName:match("^([^,]+)") or rawName
                RA.charDB.knownFlightPoints[short:upper()] = true
            end
        end
    end
end

function Engine:MarkWaypointArrived(stepObj)
    if not stepObj or not activeGuide then return end
    local target = (stepObj.isRouteStop and stepObj.primarySourceStep) or stepObj
    local key = activeGuide.key .. ":" .. tostring(target.stepId)
    if not arrivedWaypoints[key] then
        arrivedWaypoints[key] = true
        if target.isTravelOnly then
            RA:RequestRefresh("WAYPOINT_ARRIVED", true)
        end
    end
end

function Engine:AdvanceLoopWaypoint(stepObj)
    if not stepObj or not stepObj.isLoop or #stepObj.waypoints <= 1 then return end
    local cur = loopWaypointIndex[stepObj.stepId] or 1
    loopWaypointIndex[stepObj.stepId] = (cur % #stepObj.waypoints) + 1
end

function Engine:GetActiveWaypointForStep(stepObj, stepState)
    if focusWaypointOverride then
        return focusWaypointOverride
    end
    if not stepObj then return nil end

    -- For clustered Smart Batch stops, guide to the closest incomplete task inside the stop
    if stepObj.isRouteStop and not stepObj.isLoop and RA.RouteOptimizer then
        local pPos = RA.RouteOptimizer:GetPlayerPosition()
        if pPos then
            local bestWP, bestD = nil, nil
            for i = 1, #stepObj.segments do
                local seg = stepObj.segments[i]
                local ss = stepState and stepState.segStates and stepState.segStates[i]
                local meta = stepObj.taskMeta and stepObj.taskMeta[i]
                local wp = (meta and meta.waypoint) or seg.waypoint
                if seg.actionable and (not ss or (not ss.done and not ss.skipped)) and wp then
                    local d = RA.RouteOptimizer:DistanceYards(pPos, wp)
                    -- Small tie preference so TURNIN executes before ACCEPT at the exact same NPC
                    if d and seg.kind == "TURNIN" then d = d - 4 end
                    if d and (not bestD or d < bestD) then
                        bestD = d
                        bestWP = wp
                    end
                end
            end
            if bestWP then return bestWP end
        end
    end

    -- First try the waypoint linked to the first incomplete actionable segment
    if stepState and stepState.segStates then
        for i = 1, #stepObj.segments do
            local seg = stepObj.segments[i]
            local ss = stepState.segStates[i]
            if seg.actionable and ss and not ss.done and not ss.skipped and seg.waypoint then
                return seg.waypoint
            end
        end
    end

    -- For #loop steps, return the current loop waypoint
    if stepObj.isLoop and #stepObj.waypoints > 1 then
        local idx = loopWaypointIndex[stepObj.stepId] or 1
        return stepObj.waypoints[idx] or stepObj.primaryWaypoint
    end

    return stepObj.primaryWaypoint
end

--------------------------------------------------------------------------------
-- Segment & Step evaluation
--------------------------------------------------------------------------------

local function EvaluateConditions(stepObj, cfg, normGuide)
    local QS = RA.QuestState
    local playerLevel = (UnitLevel and UnitLevel("player")) or 1
    local curMap = C_Map and C_Map.GetBestMapForUnit and RA:SafeNum(C_Map.GetBestMapForUnit("player"))

    for i = 1, #stepObj.conditions do
        local c = stepObj.conditions[i]
        local tag = c.tag

        if tag == "maxlevel" and cfg.autoSkipOverMaxLevel and c.level then
            if playerLevel > c.level then
                return true, "OVER_LEVEL", ("Level %d > max %d"):format(playerLevel, c.level)
            end

        elseif tag == "xp" and cfg.autoSkipSatisfiedGrind and c.level then
            local reached = EvaluateXPRequirement(c.level, c.xp, c.reverse)
            if reached then
                return true, "XP_MET", ("Already past Lv %d XP target"):format(c.level)
            end

        elseif tag == "isOnQuest" or tag == "isNotOnQuest" then
            local onAny = false
            for _, qid in ipairs(c.questIds or {}) do
                if QS:IsOnQuest(qid) then onAny = true break end
            end
            local rev = c.reverse or (tag == "isNotOnQuest")
            if (not onAny) == (not rev) then
                return true, "COND_QUEST", rev and "Already on quest" or "Not on required quest"
            end

        elseif tag == "isQuestTurnedIn" or tag == "isQuestAvailable" then
            local anyDone = false
            local rev = c.reverse or (tag == "isQuestAvailable")
            for _, qid in ipairs(c.questIds or {}) do
                if rev then
                    if not QS:IsCompleted(qid) then anyDone = true break end
                else
                    if QS:IsCompleted(qid) then anyDone = true break end
                end
            end
            if not anyDone then
                return true, "COND_QUEST", rev and "Quest already completed" or "Prerequisite not turned in"
            end

        elseif tag == "isQuestComplete" or tag == "isQuestNotComplete" then
            local rev = c.reverse or (tag == "isQuestNotComplete")
            local completeNow = c.questId and QS:IsOnQuest(c.questId) and QS:IsReadyForTurnIn(c.questId)
            if (not completeNow) == (not rev) then
                return true, "COND_QUEST", "Quest completion condition not met"
            end

        elseif tag == "zoneskip" and curMap and c.zone then
            local targetMap = tonumber(c.zone)
            if targetMap and curMap == targetMap then
                return true, "ZONE_SKIP", "Already in target zone"
            end

        elseif tag == "spellmissing" and c.id then
            if not RA:IsSpellKnown(c.id) then
                return true, "SPELL_MISSING", "Missing required spell"
            end

        elseif tag == "bindlocation" and c.location then
            local bind = RA:SafeStr(GetBindLocation and GetBindLocation())
            local rev = c.flags and (c.flags % 2 == 1)
            if bind and (bind == c.location) == (not rev) then
                return true, "HOME_BOUND", "Hearthstone already bound"
            end
        end
    end

    return false, nil, nil
end

function Engine:EvaluateSegment(seg, stepObj, guideKey, audit)
    local QS = RA.QuestState
    local cfg = RA.db.profile.sync
    local kind = seg.kind
    local qid = seg.questId

    local state = {
        done = false,
        skipped = false,
        skipReason = nil,
        badge = nil,
        cur = nil,
        req = nil,
        progressText = nil,
        objText = nil,
        difficulty = nil,
        questLevel = nil,
        missingPrereq = false,
        missingFromLog = false,
        lockedLevel = nil,
        manual = false,
    }

    if guideKey and self:IsSegmentManuallyDone(guideKey, seg.key) then
        state.done = true
        state.manual = true
        return state
    end

    if qid and qid > 0 then
        local diff, qLvl = QS:GetQuestDifficulty(qid)
        state.difficulty = diff
        state.questLevel = qLvl

        if self:IsQuestSkipped(qid) then
            state.skipped = true
            state.skipReason = RA.charDB.skippedQuests[qid] or "skipped"
            return state
        end
    end

    if kind == "ACCEPT" and qid then
        if QS:IsCompleted(qid) or QS:IsOnQuest(qid) then
            state.done = true
        elseif cfg.autoSkipExclusiveDone and audit and audit.obsolete and audit.obsolete[qid] then
            state.skipped = true
            state.skipReason = audit.obsolete[qid]
        elseif audit and audit.missingByQuest and audit.missingByQuest[qid] then
            state.missingPrereq = true
            if cfg.mode == "aggressive" then
                state.skipped = true
                state.skipReason = "prereq"
            end
        elseif audit and audit.lockedLevel and audit.lockedLevel[qid] then
            state.lockedLevel = audit.lockedLevel[qid]
        end

    elseif kind == "OBJECTIVE" and qid then
        if QS:IsCompleted(qid) then
            state.done = true
        elseif not QS:IsOnQuest(qid) then
            if seg.skipIfMissing then
                state.skipped = true
                state.skipReason = "missing"
            elseif cfg.autoSkipExclusiveDone and audit and audit.obsolete and audit.obsolete[qid] then
                state.skipped = true
                state.skipReason = audit.obsolete[qid]
            elseif audit and audit.missingByQuest and audit.missingByQuest[qid] and cfg.mode == "aggressive" then
                state.skipped = true
                state.skipReason = "prereq"
            else
                state.missingFromLog = true
                -- If its ACCEPT was in an earlier step and marked skipped, skip this too
                if self:IsQuestSkipped(qid) then
                    state.skipped = true
                    state.skipReason = "skipped"
                end
            end
        else
            local done, cur, req, objText = QS:GetObjectiveStatus(qid, seg.objIndex, seg.objMax)
            state.done = done
            state.cur = cur
            state.req = req
            state.objText = objText
            if req and req > 1 then
                state.progressText = string.format("%d/%d", cur or 0, req)
            elseif req == 1 then
                state.progressText = done and "1/1" or "0/1"
            end
        end

    elseif kind == "TURNIN" and qid then
        if QS:IsCompleted(qid) then
            state.done = true
        elseif not QS:IsOnQuest(qid) then
            if seg.skipIfMissing then
                state.skipped = true
                state.skipReason = "missing"
            elseif cfg.autoSkipExclusiveDone and audit and audit.obsolete and audit.obsolete[qid] then
                state.skipped = true
                state.skipReason = audit.obsolete[qid]
            elseif audit and audit.missingByQuest and audit.missingByQuest[qid] and cfg.mode == "aggressive" then
                state.skipped = true
                state.skipReason = "prereq"
            else
                state.missingFromLog = true
            end
        else
            if QS:IsReadyForTurnIn(qid) then
                state.badge = "READY"
            else
                state.badge = "INCOMPLETE"
            end
        end

    elseif kind == "COLLECT" and seg.itemId then
        local count = RA:GetItemCount(seg.itemId, seg.includeBank)
        local qty = seg.qty or 1
        state.cur = math.min(count, qty)
        state.req = qty
        state.progressText = string.format("%d/%d", state.cur, qty)
        if count >= qty then
            state.done = true
        elseif qid and not seg.ignoreTurnIn and (QS:IsCompleted(qid) or QS:IsReadyForTurnIn(qid)) then
            state.done = true
        end

    elseif kind == "VENDOR" then
        if seg.itemId then
            local count = RA:GetItemCount(seg.itemId, false)
            local qty = seg.qty or 1
            state.cur = math.min(count, qty)
            state.req = qty
            state.progressText = string.format("%d/%d", state.cur, qty)
            if count >= qty then
                state.done = true
            end
        elseif merchantVisitedAt[stepObj.stepId] then
            state.done = true
        end

    elseif kind == "TRAIN" then
        if seg.spellId then
            if RA:IsSpellKnown(seg.spellId) then
                state.done = true
            end
        elseif trainerVisitedAt[stepObj.stepId] then
            state.done = true
        end

    elseif kind == "FP" then
        if (cfg.autoSkipKnownFP and RA.RXPAdapter:IsFlightPathKnown(seg.fpId, seg.location))
            or fpLearnedAt[stepObj.stepId] then
            state.done = true
        end

    elseif kind == "FLY" then
        if UnitOnTaxi and UnitOnTaxi("player") and stepObj.index == currentStepIndex then
            state.done = true
        end

    elseif kind == "HOME" then
        if cfg.autoSkipBoundHome and seg.location then
            local bind = RA:SafeStr(GetBindLocation and GetBindLocation())
            if bind and bind == seg.location then
                state.done = true
            end
        end

    elseif kind == "HEARTH" then
        if hearthCastAt[stepObj.stepId] then
            state.done = true
        end

    elseif kind == "GRIND" and seg.level then
        local reached, pText, curXP, reqXP = EvaluateXPRequirement(seg.level, seg.xp, seg.reverse)
        state.progressText = pText
        state.cur = curXP
        state.req = reqXP
        if reached and cfg.autoSkipSatisfiedGrind then
            state.done = true
        end

    elseif kind == "ABANDON" and qid then
        if not QS:IsOnQuest(qid) then
            state.done = true
        end

    elseif kind == "ITEM" and seg.itemId then
        if RA:GetItemCount(seg.itemId, false) == 0 then
            state.done = true
        end

    elseif kind == "TRAVEL" then
        local arriveKey = (guideKey or "") .. ":" .. tostring(stepObj.stepId)
        if arrivedWaypoints[arriveKey] then
            state.done = true
        elseif seg.zone and C_Map and C_Map.GetBestMapForUnit then
            local curMap = RA:SafeNum(C_Map.GetBestMapForUnit("player"))
            local zNum = tonumber(seg.zone)
            if curMap and zNum and curMap == zNum then
                state.done = true
            end
        end
    end

    return state
end

function Engine:EvaluateSingleStep(stepObj, audit, allowCondSkip)
    local cfg = RA.db.profile.sync
    local gk = stepObj.isCatchUp and "__catchup__" or (activeGuide and activeGuide.key)

    local res = {
        status = "ACTIVE", -- "ACTIVE" | "DONE" | "SKIPPED"
        reason = nil,
        reasonText = nil,
        segStates = {},
        completedCount = 0,
        skippedCount = 0,
        totalActionable = 0,
        hasMissingPrereq = false,
        hasLockedLevel = false,
        hasMissingFromLog = false,
        hasReadyTurnIn = false,
        hasGrayQuest = false,
        hasInLogQuest = false,
    }

    if stepObj.hidewindow then
        res.status = "SKIPPED"
        res.reason = "HIDDEN"
        return res
    end

    if not stepObj.isCatchUp and gk and self:IsStepManuallyDone(gk, stepObj.stepId) then
        res.status = "DONE"
        res.reason = "MANUAL"
        return res
    end

    if allowCondSkip ~= false and #stepObj.conditions > 0 then
        local condSkip, condReason, condText = EvaluateConditions(stepObj, cfg, activeGuide)
        if condSkip then
            res.status = "SKIPPED"
            res.reason = condReason
            res.reasonText = condText
            return res
        end
    end

    local QS = RA.QuestState
    for i = 1, #stepObj.segments do
        local seg = stepObj.segments[i]
        local ss = self:EvaluateSegment(seg, stepObj, gk, audit)
        res.segStates[i] = ss
        if seg.actionable then
            res.totalActionable = res.totalActionable + 1
            if ss.done then
                res.completedCount = res.completedCount + 1
            elseif ss.skipped then
                res.skippedCount = res.skippedCount + 1
            else
                if ss.missingPrereq then res.hasMissingPrereq = true end
                if ss.lockedLevel then res.hasLockedLevel = true end
                if ss.missingFromLog then res.hasMissingFromLog = true end
                if ss.badge == "READY" then res.hasReadyTurnIn = true end
                if ss.difficulty == "gray" then res.hasGrayQuest = true end
                if seg.questId and QS:IsOnQuest(seg.questId) then
                    res.hasInLogQuest = true
                end
            end
        end
    end

    if res.totalActionable > 0 then
        if res.completedCount + res.skippedCount >= res.totalActionable then
            if res.completedCount > 0 then
                res.status = "DONE"
                res.reason = "COMPLETED"
            else
                res.status = "SKIPPED"
                res.reason = "QUEST_SKIPPED"
            end
        end
    else
        -- Note-only step: if #completewith next, treat as informational companion
        if stepObj.completewith or stepObj.optional then
            res.status = "SKIPPED"
            res.reason = "NOTE_ONLY"
        end
    end

    return res
end

-- Identify low-level (gray and green) skippable quests ahead, respecting chain prerequisites!
function Engine:CollectLowQuests(normGuide, fromStep)
    local gray, green = {}, {}
    if not normGuide then return gray, green end

    local cfg = RA.db.profile.sync
    local QS = RA.QuestState
    local QDB = RA.QuestDBBridge
    local seen = {}

    -- In standalone mode, scan active incomplete quests in the player's quest log
    if normGuide.isStandalone then
        local logList = QS:GetActiveQuestLogList() or {}
        for i = 1, #logList do
            local q = logList[i]
            local qid = q.questId
            if qid and not q.ready and not self:IsQuestSkipped(qid) and not (RA.charDB.keptQuests and RA.charDB.keptQuests[qid]) then
                local keep = false
                if cfg.lowQuestKeepClass and QDB:IsClassQuest(qid) then keep = true end
                if not keep and cfg.lowQuestKeepDungeon and QDB:IsDungeonQuest(qid) then keep = true end
                if not keep then
                    local diff, qLvl = QS:GetQuestDifficulty(qid)
                    if diff == "gray" then
                        gray[#gray + 1] = { questId = qid, name = q.title, level = qLvl or q.level, stepIndex = 0 }
                    elseif diff == "green" then
                        green[#green + 1] = { questId = qid, name = q.title, level = qLvl or q.level, stepIndex = 0 }
                    end
                end
            end
        end
        return gray, green
    end

    if not normGuide.steps then return gray, green end

    for sIdx = math.max(1, fromStep or 1), #normGuide.steps do
        local st = normGuide.steps[sIdx]
        for _, seg in ipairs(st.segments) do
            local qid = seg.questId
            if qid and (seg.kind == "ACCEPT" or seg.kind == "OBJECTIVE") and not seen[qid] then
                seen[qid] = true
                if not QS:IsCompleted(qid)
                    and not QS:IsReadyForTurnIn(qid)
                    and not self:IsQuestSkipped(qid)
                    and not (RA.charDB.keptQuests and RA.charDB.keptQuests[qid])
                then
                    local keep = false
                    if cfg.lowQuestKeepClass and QDB:IsClassQuest(qid) then keep = true end
                    if not keep and cfg.lowQuestKeepDungeon and QDB:IsDungeonQuest(qid) then keep = true end
                    if not keep and cfg.lowQuestKeepChains and RA.PrereqAuditor:IsPrerequisiteForLaterQuest(normGuide, qid, sIdx) then
                        keep = true
                    end
                    if not keep then
                        local diff, qLvl = QS:GetQuestDifficulty(qid)
                        if diff == "gray" then
                            gray[#gray + 1] = {
                                questId = qid,
                                name = QS:GetQuestName(qid) or ("Quest #" .. qid),
                                level = qLvl,
                                stepIndex = sIdx,
                            }
                        elseif diff == "green" then
                            green[#green + 1] = {
                                questId = qid,
                                name = QS:GetQuestName(qid) or ("Quest #" .. qid),
                                level = qLvl,
                                stepIndex = sIdx,
                            }
                        end
                    end
                end
            end
        end
    end

    return gray, green
end

-- Compute completed quests in the player's log that RXP intentionally holds for a later step
local function CollectHeldTurnIns(normGuide, curIdx)
    local out = {}
    if not normGuide or not normGuide.turninStepByQuest then return out end
    local QS = RA.QuestState
    for qid, turnInStep in pairs(normGuide.turninStepByQuest) do
        if turnInStep > curIdx + 1 and QS:IsOnQuest(qid) and QS:IsReadyForTurnIn(qid) then
            out[#out + 1] = {
                questId = qid,
                title = QS:GetQuestName(qid) or ("Quest #" .. qid),
                stepIndex = turnInStep,
                stepsAway = turnInStep - curIdx,
            }
        end
    end
    table.sort(out, function(a, b) return a.stepIndex < b.stepIndex end)
    return out
end

-- Check whether a non-quest step (travel/vendor/hearth/note/fly/fp) is orphaned behind already-done quests
local function PruneOrphanSteps(normGuide, states)
    local steps = normGuide.steps
    local n = #steps
    if n == 0 then return end

    -- Track the last step index that has real quest completion progress (already DONE/in-log)
    local furthestDoneQuest = 0
    for i = 1, n do
        local st = steps[i]
        local ss = states[i]
        if st.hasQuestAction and ss and (ss.status == "DONE" or ss.hasInLogQuest or ss.hasReadyTurnIn) then
            furthestDoneQuest = i
        end
    end

    if furthestDoneQuest <= 1 then return end

    for i = 1, furthestDoneQuest - 1 do
        local st = steps[i]
        local ss = states[i]
        if ss and ss.status == "ACTIVE" and not st.hasQuestAction and not st.sticky then
            -- Never prune if the very next step is an ACTIVE quest step the player hasn't done yet
            local nextSt = steps[i + 1]
            local nextSs = states[i + 1]
            local leadsIntoActiveQuest = nextSt and nextSs and nextSt.hasQuestAction and nextSs.status == "ACTIVE" and not nextSs.hasInLogQuest
            if not leadsIntoActiveQuest then
                ss.status = "SKIPPED"
                ss.reason = "ORPHAN_TRAVEL"
                ss.reasonText = "Skipped obsolete travel/prep step (later quests already done)"
            end
        end
    end

    -- Also prune steps with #completewith whose target step is already DONE/SKIPPED
    for i = 1, n do
        local st = steps[i]
        local ss = states[i]
        if ss and ss.status == "ACTIVE" and st.completeWithStep and st.completeWithStep > i then
            local targetSs = states[st.completeWithStep]
            if targetSs and (targetSs.status == "DONE" or targetSs.status == "SKIPPED") then
                ss.status = "SKIPPED"
                ss.reason = "COMPLETE_WITH"
                ss.reasonText = "Completed alongside target step #" .. tostring(st.completeWithStep)
            end
        end
    end
end

function Engine:EvaluateActiveGuide(reason)
    if not activeGuide then
        wipe(stepStates)
        wipe(stickyActive)
        wipe(heldTurnIns)
        activeAudit = nil
        activeRoute = nil
        lowQuestSummary = { gray = {}, green = {} }
        return
    end

    -- Standalone Dynamic Zone / Quest Log routing (no RestedXP guide required)
    if activeGuide.isStandalone then
        wipe(stepStates)
        wipe(stickyActive)
        wipe(heldTurnIns)
        activeAudit = nil
        if RA.RouteOptimizer then
            activeRoute = RA.RouteOptimizer:BuildStandaloneRoute(activeGuide.standaloneMode, reason)
            if activeGuide.standaloneMode == "zone" and activeRoute.zoneName then
                activeGuide.name = "Auto: " .. activeRoute.zoneName
            end
            PruneStaleFocusWaypoint(activeRoute, reason)
        else
            activeRoute = nil
        end
        local gray, green = self:CollectLowQuests(activeGuide, 1)
        lowQuestSummary = { gray = gray, green = green }
        return
    end

    if not activeGuide.steps then
        wipe(stepStates)
        wipe(stickyActive)
        wipe(heldTurnIns)
        activeAudit = nil
        activeRoute = nil
        lowQuestSummary = { gray = {}, green = {} }
        return
    end

    local cfg = RA.db.profile.sync

    -- Run prerequisite audit from current step onward so skipped earlier prereqs are properly flagged
    activeAudit = RA.PrereqAuditor:AuditGuide(activeGuide, currentStepIndex, true)

    -- In aggressive mode, silently skip low gray quests (preserving chain prereqs)
    if cfg.mode == "aggressive" then
        local gList = self:CollectLowQuests(activeGuide, currentStepIndex)
        for i = 1, #gList do
            self:SkipQuest(gList[i].questId, "low")
        end
    end

    wipe(stepStates)
    local steps = activeGuide.steps
    for i = 1, #steps do
        stepStates[i] = self:EvaluateSingleStep(steps[i], activeAudit, true)
    end

    if cfg.autoSkipOrphanTravel then
        PruneOrphanSteps(activeGuide, stepStates)
    end

    -- Auto-prune finished catch-up steps
    for i = #catchUpSteps, 1, -1 do
        if RA.QuestState:IsCompleted(catchUpSteps[i].questId) then
            table.remove(catchUpSteps, i)
            RA.charDB.catchUpSteps = RA.PrereqAuditor:SerializeCatchUpSteps(catchUpSteps)
        end
    end

    -- Auto-advance currentStepIndex if not manually browsing
    if not self:IsBrowsing() then
        local idx = RA:Clamp(currentStepIndex, 1, math.max(1, #steps))
        local advanced = false
        while idx <= #steps do
            local st = steps[idx]
            local ss = stepStates[idx]
            local isStickyOnly = st.sticky and st.completeWithStep and st.completeWithStep > idx
            if ss and (ss.status == "DONE" or ss.status == "SKIPPED" or isStickyOnly) then
                if idx == #steps then
                    break
                end
                idx = idx + 1
                advanced = true
            else
                break
            end
        end
        if idx ~= currentStepIndex then
            currentStepIndex = idx
            focusWaypointOverride = nil
            RA.charDB.stepIndexByGuide[activeGuide.key] = currentStepIndex
            RA.RXPAdapter:SyncToRXP(activeGuide, currentStepIndex)
        end

        -- Check guide completion -> auto-advance to #next guide if configured
        local lastSs = stepStates[#steps]
        if advanced and currentStepIndex == #steps and lastSs and (lastSs.status == "DONE" or lastSs.status == "SKIPPED") then
            if cfg.autoAdvanceNextGuide and reason ~= "LOAD_GUIDE" then
                local nextKey = RA.RXPAdapter:FindNextGuideKey(activeGuide)
                if nextKey and nextKey ~= activeGuide.key then
                    RA:Print(("Finished |cff4fd1c5%s|r -> loading next guide..."):format(activeGuide.name))
                    C_Timer.After(0.5, function()
                        self:LoadGuide(nextKey, { smartSync = true, showPrompts = true })
                    end)
                end
            end
        end
    end

    -- Collect active #sticky steps that started at or before currentStepIndex
    wipe(stickyActive)
    if RA.db.profile.general.showStickySteps then
        for i = 1, math.min(currentStepIndex, #steps) do
            local st = steps[i]
            local ss = stepStates[i]
            if st.sticky and i ~= currentStepIndex and ss and ss.status == "ACTIVE" then
                local endIdx = st.completeWithStep or #steps
                if currentStepIndex <= endIdx then
                    stickyActive[#stickyActive + 1] = { step = st, state = ss }
                end
            end
        end
    end

    -- Refresh low-quest summary and held turn-ins
    local gray, green = self:CollectLowQuests(activeGuide, currentStepIndex)
    lowQuestSummary = { gray = gray, green = green }
    heldTurnIns = CollectHeldTurnIns(activeGuide, currentStepIndex)

    -- Compute filtered audit from current step onward for UI alert pills
    activeAudit = RA.PrereqAuditor:AuditGuide(activeGuide, currentStepIndex, false)

    -- Compute multi-quest batched optimal route when Smart Route mode is enabled
    if self:GetRouteMode() == "smart" and not self:IsBrowsing() and RA.RouteOptimizer then
        local lastSs = stepStates[#steps]
        local guideDone = (#steps > 0 and currentStepIndex == #steps and lastSs and (lastSs.status == "DONE" or lastSs.status == "SKIPPED"))
        if guideDone then
            activeRoute = nil
        else
            activeRoute = RA.RouteOptimizer:BuildOptimalRoute(activeGuide, stepStates, currentStepIndex, reason)
            PruneStaleFocusWaypoint(activeRoute, reason)
        end
    else
        activeRoute = nil
    end
end

-- Jump directly to the smartest frontier step in the active guide
function Engine:SmartSyncCurrentGuide(announce, skipPrompts)
    if self:IsStandaloneMode() then
        focusWaypointOverride = nil
        if RA.RouteOptimizer then RA.RouteOptimizer:ResetSession() end
        self:EvaluateActiveGuide("SMART_SYNC")
        if announce then
            local nStops = activeRoute and activeRoute.stops and #activeRoute.stops or 0
            local nQ = activeRoute and activeRoute.totalQuests or 0
            RA:Print(("Refreshed |cff4fd1c5%s|r (%d %s, %d %s)."):format(
                activeGuide.name,
                nStops, RA.TextFormatter:Plural(nStops, "stop", "stops"),
                nQ, RA.TextFormatter:Plural(nQ, "quest", "quests")))
        end
        return 1
    end
    if not activeGuide or not activeGuide.steps or #activeGuide.steps == 0 then return 1 end
    self:SetBrowsing(false)
    focusWaypointOverride = nil
    if RA.RouteOptimizer then RA.RouteOptimizer:ClearDeferred() end

    -- Temporarily evaluate from step 1
    currentStepIndex = 1
    self:EvaluateActiveGuide("SMART_SYNC")

    local steps = activeGuide.steps
    local target = 1
    local skippedCount = 0

    for i = 1, #steps do
        local st = steps[i]
        local ss = stepStates[i]
        local isStickyPass = st.sticky and st.completeWithStep and st.completeWithStep > i
        if ss and ss.status == "ACTIVE" and not isStickyPass then
            -- If step is exclusively TURNIN/OBJECTIVE for a quest the player does NOT have in log
            -- (e.g. skipped accepting it earlier), check if a later step has real progress
            if ss.hasMissingFromLog and not ss.hasInLogQuest and not ss.hasReadyTurnIn then
                local hasOnlyMissing = true
                for j = 1, #st.segments do
                    local seg = st.segments[j]
                    local sgs = ss.segStates[j]
                    if seg.actionable and sgs and not sgs.done and not sgs.skipped and not sgs.missingFromLog then
                        hasOnlyMissing = false
                        break
                    end
                end
                if hasOnlyMissing then
                    skippedCount = skippedCount + 1
                    -- Only jump over if there's an actual active step later
                    local laterFound = false
                    for k = i + 1, #steps do
                        if stepStates[k] and stepStates[k].status == "ACTIVE" and not stepStates[k].hasMissingFromLog then
                            laterFound = true
                            break
                        end
                    end
                    if not laterFound then
                        target = i
                        break
                    end
                else
                    target = i
                    break
                end
            else
                target = i
                break
            end
        else
            skippedCount = skippedCount + 1
            target = i
        end
    end

    currentStepIndex = RA:Clamp(target, 1, #steps)
    RA.charDB.stepIndexByGuide[activeGuide.key] = currentStepIndex
    self:EvaluateActiveGuide("SMART_SYNC_FINAL")
    RA.RXPAdapter:SyncToRXP(activeGuide, currentStepIndex)

    if announce then
        RA:Print(("Synced |cff4fd1c5%s|r to Step %d/%d (%d completed/skipped)."):format(
            activeGuide.name, currentStepIndex, #steps, skippedCount))
        if not skipPrompts and RA.Prompts and RA.db.profile.sync.mode == "prompt" then
            RA.Prompts:CheckAllForActiveGuide(true)
        end
    end

    return currentStepIndex
end

function Engine:GetGuideProgressStats()
    if not activeGuide then
        return 0, 0, 0
    end
    if activeGuide.isStandalone then
        if activeRoute and activeGuide.standaloneMode == "zone" and (activeRoute.zoneTotal or 0) > 0 then
            local done = activeRoute.zoneCompleted or 0
            local total = activeRoute.zoneTotal or 0
            return done, total, math.floor((done / total) * 100 + 0.5)
        end
        local logTotal = activeRoute and activeRoute.logTotal or 0
        local logReady = activeRoute and activeRoute.logReady or 0
        local pct = logTotal > 0 and math.floor((logReady / logTotal) * 100 + 0.5) or 0
        return logReady, logTotal, pct
    end
    if not activeGuide.steps then
        return 0, 0, 0
    end
    local total = #activeGuide.steps
    local done = 0
    for i = 1, total do
        local ss = stepStates[i]
        if ss and (ss.status == "DONE" or ss.status == "SKIPPED") then
            done = done + 1
        end
    end
    local pct = total > 0 and math.floor((done / total) * 100 + 0.5) or 0
    return done, total, pct
end

--------------------------------------------------------------------------------
-- Navigation
--------------------------------------------------------------------------------

function Engine:GoToStep(stepIndex, isManualBrowse)
    if not activeGuide or not activeGuide.steps then return end
    local n = #activeGuide.steps
    if n == 0 then return end
    currentStepIndex = RA:Clamp(math.floor(stepIndex), 1, n)
    focusWaypointOverride = nil
    RA.charDB.stepIndexByGuide[activeGuide.key] = currentStepIndex
    if isManualBrowse ~= nil then
        self:SetBrowsing(isManualBrowse)
    end
    self:EvaluateActiveGuide("GOTO_STEP")
    RA.RXPAdapter:SyncToRXP(activeGuide, currentStepIndex)
end

function Engine:StepNext()
    if self:IsStandaloneMode() then
        self:CycleRouteFocus(1)
        return
    end
    if not activeGuide or not activeGuide.steps then return end
    local n = #activeGuide.steps
    if currentStepIndex < n then
        self:GoToStep(currentStepIndex + 1, true)
    end
end

function Engine:StepPrev()
    if self:IsStandaloneMode() then
        self:CycleRouteFocus(-1)
        return
    end
    if not activeGuide or not activeGuide.steps then return end
    if currentStepIndex > 1 then
        self:GoToStep(currentStepIndex - 1, true)
    end
end

function Engine:ResumeAutoSync()
    self:SetBrowsing(false)
    self:SmartSyncCurrentGuide(false)
    RA:RequestRefresh("RESUME_SYNC", true)
end

--------------------------------------------------------------------------------
-- Guide loading & boot selection
--------------------------------------------------------------------------------

function Engine:LoadGuide(guideKey, opts)
    opts = opts or {}
    if guideKey == self.AUTO_ZONE_KEY then
        return self:LoadStandaloneMode("zone", opts)
    elseif guideKey == self.QUEST_LOG_KEY then
        return self:LoadStandaloneMode("questlog", opts)
    end
    local norm = RA.RXPAdapter:GetGuide(guideKey)
    if not norm then
        RA:Print("Could not load guide: " .. tostring(guideKey))
        return false
    end

    activeGuide = norm
    RA.charDB.activeGuideKey = norm.key
    focusWaypointOverride = nil
    activeRoute = nil
    wipe(loopWaypointIndex)
    if RA.RouteOptimizer then RA.RouteOptimizer:ResetSession() end

    local savedIdx = RA.charDB.stepIndexByGuide[norm.key]
    if opts.smartSync or not savedIdx then
        -- Defer prompts to the single LoadGuide block below so dialogs never double-trigger
        self:SmartSyncCurrentGuide(opts.announce, true)
    else
        currentStepIndex = RA:Clamp(savedIdx, 1, math.max(1, #norm.steps))
        self:SetBrowsing(RA.charDB.browsingByGuide[norm.key] == true)
        self:EvaluateActiveGuide("LOAD_GUIDE")
        RA.RXPAdapter:SyncToRXP(activeGuide, currentStepIndex)
    end

    RA:RequestRefresh("LOAD_GUIDE", true)

    if opts.showPrompts and RA.Prompts and RA.db.profile.sync.mode == "prompt" then
        C_Timer.After(0.25, function()
            if activeGuide and activeGuide.key == norm.key then
                RA.Prompts:CheckAllForActiveGuide(false)
            end
        end)
    end

    return true
end

function Engine:OnGuidesAvailable()
    local prefSource = self:GetGuideSource()
    local hasRXPGuides = RA.RXPAdapter and RA.RXPAdapter:GetGuideCount() > 0
    local hasQDB = RA.QuestDBBridge and RA.QuestDBBridge:IsAvailable()

    if prefSource == "zone" then
        self:LoadStandaloneMode("zone", { announce = false })
        return
    elseif prefSource == "questlog" then
        self:LoadStandaloneMode("questlog", { announce = false })
        return
    end

    local savedKey = RA.charDB and RA.charDB.activeGuideKey
    if savedKey == self.AUTO_ZONE_KEY then
        self:LoadStandaloneMode("zone", { announce = false })
        return
    elseif savedKey == self.QUEST_LOG_KEY then
        self:LoadStandaloneMode("questlog", { announce = false })
        return
    elseif savedKey and hasRXPGuides and RA.RXPAdapter:GetMeta(savedKey) then
        self:LoadGuide(savedKey, { smartSync = false, showPrompts = false })
        return
    end

    -- No RestedXP guides installed/loaded -> seamlessly boot into standalone mode!
    if not hasRXPGuides then
        local mode = hasQDB and "zone" or "questlog"
        self:LoadStandaloneMode(mode, { announce = true })
        RA.charDB.welcomeShown = true
        return
    end

    -- Check if player is level 1 -> auto-load best matching starter guide seamlessly
    local level = (UnitLevel and UnitLevel("player")) or 1
    local best = self:FindBestRecommendedGuide()
    if level <= 2 and best then
        self:LoadGuide(best.meta.key, { smartSync = true, showPrompts = false })
        RA.charDB.welcomeShown = true
        RA:Print(("Auto-loaded starter guide: |cff4fd1c5%s|r"):format(best.meta.name))
        return
    end

    -- If already leveled past starter and no saved guide, load RXP's current guide (if any) + show Smart Guide Picker Welcome
    local rxp = _G.RXP
    if rxp and rxp.currentGuide and rxp.currentGuide.key and RA.RXPAdapter:GetMeta(rxp.currentGuide.key) then
        self:LoadGuide(rxp.currentGuide.key, { smartSync = true, showPrompts = false })
    elseif best then
        self:LoadGuide(best.meta.key, { smartSync = true, showPrompts = false })
    end

    if RA.GuidePicker and not RA.charDB.welcomeShown then
        RA.charDB.welcomeShown = true
        C_Timer.After(0.8, function()
            RA.GuidePicker:ShowWelcome()
        end)
    end
end

--------------------------------------------------------------------------------
-- Smart Guide Scorer (level + completed quests + quest log + prereqs + zone)
--------------------------------------------------------------------------------

function Engine:ScoreGuide(meta, allowLazyParse)
    local playerLevel = (UnitLevel and UnitLevel("player")) or 1
    local curMap = C_Map and C_Map.GetBestMapForUnit and RA:SafeNum(C_Map.GetBestMapForUnit("player"))
    local _, playerRace = UnitRace("player")
    local _, playerClass = UnitClass("player")

    local minL = meta.minLevel
    local maxL = meta.maxLevel

    local info = {
        meta = meta,
        score = 0,
        minLevel = minL,
        maxLevel = maxL,
        parsed = false,
        totalQuests = 0,
        completedQuests = 0,
        remainingQuests = 0,
        inLogActive = 0,
        inLogReady = 0,
        missingPrereqs = 0,
        pctDone = 0,
        inCurrentZone = false,
        relation = "AVAILABLE",
        relationColor = { 0.72, 0.78, 0.86 },
        summary = "",
    }

    -- 1. Level match scoring
    if minL and maxL then
        local mid = (minL + maxL) * 0.5
        if playerLevel >= minL and playerLevel <= maxL then
            -- Sweet spot: slightly preferring guides where player is in lower-to-mid half
            local ideal = minL + (maxL - minL) * 0.35
            info.score = info.score + 60 - math.abs(playerLevel - ideal) * 4
            if playerLevel > mid + 1 then
                info.relation = "A BIT LOW"
                info.relationColor = { 0.98, 0.80, 0.22 }
            else
                info.relation = "IDEAL"
                info.relationColor = { 0.22, 0.90, 0.52 }
            end
        elseif playerLevel < minL then
            local gap = minL - playerLevel
            info.score = info.score + math.max(-60, 42 - gap * 14)
            info.relation = gap <= 2 and "SLIGHTLY HIGH" or "TOO HIGH"
            info.relationColor = gap <= 2 and { 0.98, 0.57, 0.24 } or { 0.96, 0.34, 0.34 }
        else
            local gap = playerLevel - maxL
            info.score = info.score + math.max(-70, 36 - gap * 13)
            info.relation = gap <= 2 and "A BIT LOW" or "LOW LEVEL"
            info.relationColor = gap <= 2 and { 0.98, 0.80, 0.22 } or { 0.58, 0.64, 0.72 }
        end
    else
        info.score = info.score - 5
    end

    -- 2. Race / class preference & Forever bonus
    if meta.forever then
        info.score = info.score + 8
    end
    if meta.imported then
        info.score = info.score + 4
    end
    if meta.lowPrio then
        info.score = info.score - 18
    end
    if meta.defaultFor and playerRace and meta.defaultFor:find(playerRace, 1, true) then
        info.score = info.score + 18
    end
    if meta.defaultFor and playerClass and meta.defaultFor:upper():find(playerClass:upper(), 1, true) then
        info.score = info.score + 10
    end
    if meta.category == "Speedrun" then
        info.score = info.score + 6
    end

    -- 3. Deep quest-history scoring (when guide is parsed or allowLazyParse is true)
    local norm = meta.parsed and RA.RXPAdapter:GetGuide(meta.key) or (allowLazyParse and RA.RXPAdapter:GetGuide(meta.key) or nil)
    if norm and norm.questIds then
        info.parsed = true
        local QS = RA.QuestState
        local total = #norm.questIds
        local done, active, readyCount = 0, 0, 0

        for i = 1, total do
            local qid = norm.questIds[i]
            if QS:IsCompleted(qid) then
                done = done + 1
            elseif QS:IsOnQuest(qid) then
                if QS:IsReadyForTurnIn(qid) then
                    readyCount = readyCount + 1
                else
                    active = active + 1
                end
            end
        end

        info.totalQuests = total
        info.completedQuests = done
        info.inLogActive = active
        info.inLogReady = readyCount
        info.remainingQuests = math.max(0, total - done)
        info.pctDone = total > 0 and math.floor((done / total) * 100 + 0.5) or 0

        -- Penalize mostly-finished guides; reward fresh or actively-in-progress ones
        if total > 0 then
            if info.pctDone >= 92 then
                info.score = info.score - 85
                info.relation = "COMPLETED"
                info.relationColor = { 0.45, 0.52, 0.62 }
            elseif info.pctDone >= 75 then
                info.score = info.score - 35
                if info.relation == "IDEAL" then
                    info.relation = "MOSTLY DONE"
                    info.relationColor = { 0.58, 0.64, 0.72 }
                end
            elseif (active + readyCount) >= 2 and info.pctDone < 85 then
                info.relation = "IN PROGRESS"
                info.relationColor = { 0.31, 0.82, 0.77 }
            end
            info.score = info.score + math.min(20, info.remainingQuests * 0.6)
        end

        -- Boost for quests already in your quest log!
        info.score = info.score + math.min(32, active * 6 + readyCount * 11)

        -- Proximity check: does any remaining step sit in the player's current map?
        if curMap then
            for i = 1, #norm.steps do
                local st = norm.steps[i]
                local wp = st.primaryWaypoint
                if wp and wp.mapID == curMap then
                    local qUnfinished = false
                    for _, qid in ipairs(st.questIds) do
                        if not QS:IsCompleted(qid) then
                            qUnfinished = true
                            break
                        end
                    end
                    if qUnfinished then
                        info.inCurrentZone = true
                        info.score = info.score + 14
                        break
                    end
                end
            end
        end

        -- Fast missing-prereq count
        if RA.QuestDBBridge:IsAvailable() then
            local audit = RA.PrereqAuditor:AuditGuide(norm, 1, false)
            info.missingPrereqs = #audit.missing
            info.score = info.score - math.min(24, info.missingPrereqs * 3)
        end
    end

    -- Build crisp 1-line summary
    local parts = {}
    if info.parsed and info.totalQuests > 0 then
        parts[#parts + 1] = ("%d%% left (%d/%d quests)"):format(100 - info.pctDone, info.remainingQuests, info.totalQuests)
        if info.inLogReady > 0 then
            parts[#parts + 1] = ("|cff4ade80%d ready|r"):format(info.inLogReady)
        end
        if info.inLogActive > 0 then
            parts[#parts + 1] = ("|cff38bdf8%d in log|r"):format(info.inLogActive)
        end
        if info.missingPrereqs > 0 then
            parts[#parts + 1] = ("|cfffacc15%d prereq|r"):format(info.missingPrereqs)
        end
    else
        parts[#parts + 1] = meta.group
        if meta.imported then parts[#parts + 1] = "Imported" end
    end
    info.summary = table.concat(parts, "  •  ")

    return info
end

function Engine:GetScoredGuides(opts)
    opts = opts or {}
    local cfg = RA.db.profile.rxp
    local catalog = RA.RXPAdapter:GetCatalog()
    local scored = {}

    for i = 1, #catalog do
        local m = catalog[i]
        local include = true
        if m.farm and not (opts.includeFarm or cfg.includeFarmGuides) then include = false end
        if m.lowPrio and not (opts.includeLowPrio or cfg.includeLowPrioGuides) then include = false end
        if m.hardcore and not (opts.includeHardcore or cfg.includeHardcoreGuides) then include = false end
        if include and opts.category and opts.category ~= "ALL" and m.category ~= opts.category then
            include = false
        end
        if include and opts.search and opts.search ~= "" then
            local q = opts.search:lower()
            local hay = (m.name .. " " .. m.group .. " " .. (m.subgroup or "") .. " " .. m.category):lower()
            if not hay:find(q, 1, true) then
                include = false
            end
        end
        if include then
            local s = self:ScoreGuide(m, opts.parseAll)
            if not (opts.hideCompleted and s.parsed and s.totalQuests > 0 and s.pctDone >= 92) then
                scored[#scored + 1] = s
            end
        end
    end

    table.sort(scored, function(a, b)
        if a.score ~= b.score then return a.score > b.score end
        if (a.minLevel or 99) ~= (b.minLevel or 99) then
            return (a.minLevel or 99) < (b.minLevel or 99)
        end
        return a.meta.name < b.meta.name
    end)

    return scored
end

function Engine:FindBestRecommendedGuide()
    local playerLevel = (UnitLevel and UnitLevel("player")) or 1
    local catalog = RA.RXPAdapter:GetCatalog()
    local candidates = {}

    for i = 1, #catalog do
        local m = catalog[i]
        if not m.farm and not m.hardcore then
            local near = not m.minLevel or (playerLevel >= (m.minLevel - 3) and playerLevel <= ((m.maxLevel or m.minLevel + 5) + 4))
            if near then
                candidates[#candidates + 1] = m
            end
        end
    end

    if #candidates == 0 then candidates = catalog end

    -- Parse up to 8 closest candidates synchronously only on initial Quick Start
    local best = nil
    for i = 1, math.min(#candidates, 12) do
        local s = self:ScoreGuide(candidates[i], i <= 8)
        if not best or s.score > best.score then
            best = s
        end
    end
    return best
end

-- Check whether an itemId is required by any remaining step of the active guide
function Engine:IsItemNeededAhead(itemId)
    itemId = tonumber(itemId)
    if not (itemId and activeGuide and activeGuide.requiredItems) then return false, nil end
    local lastStep = activeGuide.requiredItems[itemId]
    if lastStep and lastStep >= currentStepIndex then
        return true, lastStep
    end
    return false, nil
end
