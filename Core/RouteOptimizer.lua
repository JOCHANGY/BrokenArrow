local _, RA = ...

RA.RouteOptimizer = {}
local RO = RA.RouteOptimizer

local mapSizeCache = {}
local deferredTasks = {} -- [taskKey] = true (session-only user defers)
local lastPrimaryStopKey = nil
local lastCalcPos = nil

local BARRIER_KINDS = {
    FLY = true,
    HEARTH = true,
}

local BARRIER_TAGS = {
    deathskip = true,
    fly = true,
    hs = true,
    hsbatching = true,
}

--------------------------------------------------------------------------------
-- Geometry & coordinate helpers
--------------------------------------------------------------------------------

local function GetMapSizeYards(mapID)
    if not mapID then return nil, nil end
    local cached = mapSizeCache[mapID]
    if cached then return cached[1], cached[2] end
    if RA.HBD and RA.HBD.GetZoneSize then
        local w, h = RA.HBD:GetZoneSize(mapID)
        w, h = RA:SafeNum(w), RA:SafeNum(h)
        if w and h and w > 0 and h > 0 then
            mapSizeCache[mapID] = { w, h }
            return w, h
        end
    end
    if C_Map and C_Map.GetMapWorldSize then
        local ok, w, h = pcall(C_Map.GetMapWorldSize, mapID)
        w, h = ok and RA:SafeNum(w) or nil, ok and RA:SafeNum(h) or nil
        if w and h and w > 0 and h > 0 then
            mapSizeCache[mapID] = { w, h }
            return w, h
        end
    end
    return nil, nil
end

function RO:EnsureWorldCoords(wp)
    if not wp then return nil end
    if (not wp.wx or not wp.wy) and RA.HBD and wp.mapID and wp.x and wp.y then
        local wx, wy, inst = RA.HBD:GetWorldCoordinatesFromZone(wp.x / 100, wp.y / 100, wp.mapID)
        wx, wy, inst = RA:SafeNum(wx), RA:SafeNum(wy), RA:SafeNum(inst)
        if wx and wy then
            wp.wx = wx
            wp.wy = wy
            wp.instance = wp.instance or inst
        end
    end
    return wp
end

function RO:GetPlayerPosition()
    local curMap = C_Map and C_Map.GetBestMapForUnit and RA:SafeNum(C_Map.GetBestMapForUnit("player"))
    local px, py, wx, wy, inst

    if curMap and C_Map.GetPlayerMapPosition then
        local pos = C_Map.GetPlayerMapPosition(curMap, "player")
        if pos then
            local x, y = pos:GetXY()
            x, y = RA:SafeNum(x), RA:SafeNum(y)
            if x and y then
                px = x * 100
                py = y * 100
            end
        end
    end

    if RA.HBD and RA.HBD.GetPlayerWorldPosition then
        local hwx, hwy, hinst = RA.HBD:GetPlayerWorldPosition()
        wx = RA:SafeNum(hwx)
        wy = RA:SafeNum(hwy)
        inst = RA:SafeNum(hinst)
    end

    if (not wx or not wy) and RA.HBD and curMap and px and py then
        local hwx, hwy, hinst = RA.HBD:GetWorldCoordinatesFromZone(px / 100, py / 100, curMap)
        wx = RA:SafeNum(hwx)
        wy = RA:SafeNum(hwy)
        inst = RA:SafeNum(hinst)
    end

    if not (wx and wy) and not (curMap and px and py) then
        return nil
    end

    return {
        mapID = curMap,
        x = px,
        y = py,
        wx = wx,
        wy = wy,
        instance = inst,
    }
end

function RO:DistanceYards(a, b)
    if not a or not b then return nil end
    if a.wx and a.wy and b.wx and b.wy then
        if a.instance and b.instance and a.instance ~= b.instance then
            return nil
        end
        if RA.HBD and RA.HBD.GetWorldDistance and (a.instance or b.instance) then
            local d = RA:SafeNum(RA.HBD:GetWorldDistance(a.instance or b.instance, a.wx, a.wy, b.wx, b.wy))
            if d then return d end
        end
        local dx = a.wx - b.wx
        local dy = a.wy - b.wy
        return math.sqrt(dx * dx + dy * dy)
    end
    if a.mapID and b.mapID and a.mapID == b.mapID and a.x and a.y and b.x and b.y then
        local w, h = GetMapSizeYards(a.mapID)
        w = w or 3000
        h = h or 2000
        local dx = ((a.x - b.x) / 100) * w
        local dy = ((a.y - b.y) / 100) * h
        return math.sqrt(dx * dx + dy * dy)
    end
    return nil
end

local function SameContinent(a, b)
    if not a or not b then return true end
    if a.instance and b.instance then
        return a.instance == b.instance
    end
    if a.mapID and b.mapID and a.mapID == b.mapID then
        return true
    end
    return true
end

local function MakeWaypointFromLoc(loc, titleFallback)
    if not (loc and loc.mapID and loc.x and loc.y) then return nil end
    local wp = {
        mapID = loc.mapID,
        x = loc.x,
        y = loc.y,
        wx = loc.wx,
        wy = loc.wy,
        instance = loc.instance,
        radius = loc.radius or 16,
        title = loc.name or titleFallback,
    }
    return RO:EnsureWorldCoords(wp)
end

local function GetCMapNextWaypoint(questId)
    if not (questId and C_QuestLog and C_QuestLog.GetNextWaypoint) then return nil end
    local ok, mapID, x, y = pcall(C_QuestLog.GetNextWaypoint, questId)
    mapID = ok and RA:SafeNum(mapID) or nil
    x = ok and RA:SafeNum(x) or nil
    y = ok and RA:SafeNum(y) or nil
    if mapID and mapID > 0 and x and y and x >= 0 and y >= 0 and x <= 1 and y <= 1 then
        return RO:EnsureWorldCoords({
            mapID = mapID,
            x = x * 100,
            y = y * 100,
            radius = 20,
        })
    end
    return nil
end

local function ComputeCentroid(points)
    local sumWX, sumWY, countW, inst = 0, 0, 0, nil
    local sumX, sumY, countM, mapID = 0, 0, 0, nil
    for i = 1, #points do
        local p = points[i]
        if p then
            if p.wx and p.wy and (not inst or not p.instance or p.instance == inst) then
                inst = inst or p.instance
                sumWX = sumWX + p.wx
                sumWY = sumWY + p.wy
                countW = countW + 1
            elseif p.mapID and p.x and p.y and (not mapID or p.mapID == mapID) then
                mapID = mapID or p.mapID
                sumX = sumX + p.x
                sumY = sumY + p.y
                countM = countM + 1
            end
        end
    end
    if countW > 0 then
        return { wx = sumWX / countW, wy = sumWY / countW, instance = inst, mapID = points[1] and points[1].mapID }
    elseif countM > 0 then
        return { mapID = mapID, x = sumX / countM, y = sumY / countM }
    end
    return nil
end

--------------------------------------------------------------------------------
-- User session defer helpers & move-based reroute tracking
--------------------------------------------------------------------------------

function RO:DeferTask(taskKey)
    if taskKey then
        deferredTasks[taskKey] = true
    end
end

function RO:ClearDeferred()
    wipe(deferredTasks)
end

function RO:ResetSession()
    wipe(deferredTasks)
    lastPrimaryStopKey = nil
    lastCalcPos = nil
end

function RO:HasPlayerMovedEnough(thresholdYards)
    local pos = self:GetPlayerPosition()
    if not pos then return false end
    if not lastCalcPos then return true end
    local d = self:DistanceYards(pos, lastCalcPos)
    if not d then
        return pos.mapID ~= lastCalcPos.mapID
    end
    return d >= (thresholdYards or 60)
end

--------------------------------------------------------------------------------
-- Strict "unlocked RIGHT NOW" prerequisite evaluator
--------------------------------------------------------------------------------

local function IsAcceptUnlockedNow(qid, seg, stepObj, segIdx, stepState, wp, unfinishedTurnInWPs, syncCfg)
    local QS = RA.QuestState
    local QDB = RA.QuestDBBridge
    local Engine = RA.SyncEngine

    if not qid or qid <= 0 then return true, nil, nil end
    if QS:IsCompleted(qid) or QS:IsOnQuest(qid) then return false, "DONE", nil end
    if Engine and Engine:IsQuestSkipped(qid) then return false, "SKIPPED", nil end

    -- Obsolete breadcrumb / exclusive / later chain already passed
    if syncCfg.autoSkipExclusiveDone and RA.PrereqAuditor then
        local obs = RA.PrereqAuditor:IsQuestObsoleteByChain(qid)
        if obs then return false, "OBSOLETE", nil end
    end

    local skipPreReq = RA.RXPAdapter and RA.RXPAdapter:IsSkipPreReq(qid)
    local playerLevel = (UnitLevel and UnitLevel("player")) or 1

    if QDB and QDB:IsAvailable() then
        local info = QDB:GetQuestInfo(qid)
        if info then
            if info.requiredLevel and info.requiredLevel > playerLevel then
                return false, "LEVEL", nil
            end
            if type(info.requiredMaxLevel) == "number" and info.requiredMaxLevel > 0 and playerLevel > info.requiredMaxLevel then
                return false, "MAX_LEVEL", nil
            end
            if type(info.availableUntilCompleted) == "number" and info.availableUntilCompleted > 0 and QS:IsCompleted(info.availableUntilCompleted) then
                return false, "EXPIRED", nil
            end
            if not skipPreReq then
                if type(info.parentQuest) == "number" and info.parentQuest > 0 and not QS:IsOnQuest(info.parentQuest) then
                    return false, "PARENT", { info.parentQuest }
                end
                if type(info.availableStartingWith) == "number" and info.availableStartingWith > 0 then
                    local sw = info.availableStartingWith
                    if not QS:IsCompleted(sw) and not QS:IsOnQuest(sw) then
                        return false, "PREREQ", { sw }
                    end
                end
                local single, group = QDB:GetPreReqs(qid)
                if group then
                    local missing = {}
                    for i = 1, #group do
                        local pid = group[i]
                        if pid and pid > 0 and not (RA.RXPAdapter and RA.RXPAdapter:IsSkipPreReq(pid)) and not QS:IsCompleted(pid) then
                            missing[#missing + 1] = pid
                        end
                    end
                    if #missing > 0 then
                        return false, "PREREQ", missing, "ALL"
                    end
                end
                if single then
                    local anyDone = false
                    for i = 1, #single do
                        local pid = single[i]
                        if pid and pid > 0 and ((RA.RXPAdapter and RA.RXPAdapter:IsSkipPreReq(pid)) or QS:IsCompleted(pid)) then
                            anyDone = true
                            break
                        end
                    end
                    if not anyDone then
                        return false, "PREREQ", single, "ANY"
                    end
                end
            end
        end

        -- Item-started quests cannot be accepted until the player actually holds the drop item
        local starter = QDB:GetStarterLocation(qid)
        if starter and starter.kind == "item" and starter.id then
            if RA:GetItemCount(starter.id, false) <= 0 then
                return false, "NEED_ITEM", nil
            end
        end
        return true, nil, nil
    end

    -- Fallback when QuestieDB is NOT loaded:
    -- Guard against same-step turn-in -> follow-up accept and same-NPC (< 25 yd) chains.
    if not skipPreReq then
        if stepObj and stepObj.segments then
            for prevIdx = 1, (segIdx or 1) - 1 do
                local pSeg = stepObj.segments[prevIdx]
                local pState = stepState and stepState.segStates and stepState.segStates[prevIdx]
                if pSeg and pSeg.kind == "TURNIN" and pSeg.questId and pState and not pState.done and not pState.skipped then
                    local pWp = pSeg.waypoint or stepObj.primaryWaypoint
                    local d = (wp and pWp) and RO:DistanceYards(wp, pWp) or 0
                    if d and d <= 25 then
                        return false, "SAME_STEP_CHAIN", { pSeg.questId }
                    end
                end
            end
        end
        if wp and unfinishedTurnInWPs then
            for i = 1, #unfinishedTurnInWPs do
                local tw = unfinishedTurnInWPs[i]
                local d = RO:DistanceYards(wp, tw.wp)
                if d and d <= 25 then
                    return false, "SAME_NPC_CHAIN", { tw.questId }
                end
            end
        end
    end

    return true, nil, nil
end

--------------------------------------------------------------------------------
-- Lookup helpers for extra quest-log quests (other parsed guides / QuestieDB)
--------------------------------------------------------------------------------

local function FindLocationInOtherGuides(questId, wantTurnIn)
    local catalog = RA.RXPAdapter and RA.RXPAdapter:GetCatalog()
    if not catalog then return nil end
    for i = 1, #catalog do
        local m = catalog[i]
        if m.parsed then
            local g = RA.RXPAdapter:GetGuide(m.key)
            if g then
                local sIdx
                if wantTurnIn then
                    sIdx = g.turninStepByQuest and g.turninStepByQuest[questId]
                else
                    local list = g.completeStepsByQuest and g.completeStepsByQuest[questId]
                    sIdx = list and list[1]
                end
                local st = sIdx and g.steps and g.steps[sIdx]
                if st then
                    for _, seg in ipairs(st.segments) do
                        if seg.questId == questId and seg.waypoint and ((wantTurnIn and seg.kind == "TURNIN") or (not wantTurnIn and seg.kind == "OBJECTIVE")) then
                            return RO:EnsureWorldCoords({
                                mapID = seg.waypoint.mapID,
                                x = seg.waypoint.x,
                                y = seg.waypoint.y,
                                wx = seg.waypoint.wx,
                                wy = seg.waypoint.wy,
                                instance = seg.waypoint.instance,
                                radius = seg.waypoint.radius or 18,
                                title = seg.waypoint.title,
                            }), st.targets
                        end
                    end
                    if st.primaryWaypoint then
                        local pw = st.primaryWaypoint
                        return RO:EnsureWorldCoords({
                            mapID = pw.mapID,
                            x = pw.x,
                            y = pw.y,
                            wx = pw.wx,
                            wy = pw.wy,
                            instance = pw.instance,
                            radius = pw.radius or 18,
                            title = pw.title,
                        }), st.targets
                    end
                end
            end
        end
    end
    return nil, nil
end

local function IsBarrierStep(stepObj, stepState)
    if not stepObj or not stepObj.segments then return false end
    for i = 1, #stepObj.segments do
        local seg = stepObj.segments[i]
        local ss = stepState and stepState.segStates and stepState.segStates[i]
        if seg.actionable and (not ss or (not ss.done and not ss.skipped)) then
            if BARRIER_KINDS[seg.kind] or BARRIER_TAGS[seg.tag] then
                return true
            end
        end
    end
    return false
end

--------------------------------------------------------------------------------
-- Open-Path TSP Solver: Nearest Neighbor + 2-Opt + 1-Node Or-Opt Relocate
-- Supports fixed startPos and optional soft endPos (return hub anchor)
--------------------------------------------------------------------------------

local function MakeDistFunc(stops)
    local n = #stops
    local cache = {}
    for i = 1, n do
        cache[i] = {}
        for j = 1, n do
            if i == j then
                cache[i][j] = 0
            elseif j < i then
                cache[i][j] = cache[j][i]
            else
                local d = RO:DistanceYards(stops[i].primaryWaypoint, stops[j].primaryWaypoint)
                cache[i][j] = d or 99999
            end
        end
    end
    return cache
end

local function ComputePathCost(order, startD, endD, endWeight, mat)
    local n = #order
    if n == 0 then return 0 end
    local cost = startD[order[1]] or 0
    for i = 1, n - 1 do
        cost = cost + mat[order[i]][order[i + 1]]
    end
    if endWeight and endWeight > 0 and endD then
        cost = cost + (endD[order[n]] or 0) * endWeight
    end
    return cost
end

local function ReverseRange(arr, i, k)
    while i < k do
        arr[i], arr[k] = arr[k], arr[i]
        i = i + 1
        k = k - 1
    end
end

function RO:SolveOpenTSP(stops, startPos, endPos, endWeight, preferTurnInTie)
    local n = #stops
    if n <= 1 then return stops end

    -- Separate stops without waypoints (append at end in deterministic step order)
    local withWP, withoutWP = {}, {}
    for i = 1, n do
        if stops[i].primaryWaypoint then
            withWP[#withWP + 1] = stops[i]
        else
            withoutWP[#withoutWP + 1] = stops[i]
        end
    end

    local m = #withWP
    if m <= 1 then
        for i = 1, #withoutWP do withWP[#withWP + 1] = withoutWP[i] end
        return withWP
    end

    -- Bound solver size for guaranteed sub-millisecond performance
    local SOLVER_LIMIT = 24
    local tail = {}
    if m > SOLVER_LIMIT then
        for i = SOLVER_LIMIT + 1, m do
            tail[#tail + 1] = withWP[i]
            withWP[i] = nil
        end
        m = SOLVER_LIMIT
    end

    local mat = MakeDistFunc(withWP)
    local startD = {}
    local endD = endPos and {} or nil
    endWeight = (endPos and endWeight and endWeight > 0) and endWeight or 0

    for i = 1, m do
        local wp = withWP[i].primaryWaypoint
        startD[i] = startPos and (self:DistanceYards(startPos, wp) or 99999) or 0
        if endD then
            endD[i] = self:DistanceYards(wp, endPos) or 0
        end
    end

    -- Multi-start Nearest Neighbor (try starting from closest 4 nodes, keep best overall route)
    local startCandidates = {}
    for i = 1, m do startCandidates[i] = i end
    table.sort(startCandidates, function(a, b)
        local da, db = startD[a], startD[b]
        if preferTurnInTie and math.abs(da - db) <= 15 then
            local ta = withWP[a].stopPhase == "TURNIN" and 0 or 1
            local tb = withWP[b].stopPhase == "TURNIN" and 0 or 1
            if ta ~= tb then return ta < tb end
        end
        if da ~= db then return da < db end
        return (withWP[a].index or 0) < (withWP[b].index or 0)
    end)

    local bestOrder, bestCost = nil, nil
    local numStarts = math.min(m, 5)

    for s = 1, numStarts do
        local first = startCandidates[s]
        local used = { [first] = true }
        local order = { first }
        local cur = first

        for _ = 2, m do
            local bestNext, bestScore = nil, nil
            for j = 1, m do
                if not used[j] then
                    local d = mat[cur][j]
                    -- Slight penalty for pulling a stop right next to the end anchor too early
                    local score = d
                    if endWeight > 0 and endD and #order < m - 1 then
                        score = score - endD[j] * (endWeight * 0.15)
                    end
                    if preferTurnInTie and withWP[j].stopPhase == "TURNIN" then
                        score = score - 12
                    end
                    if not bestScore or score < bestScore then
                        bestScore = score
                        bestNext = j
                    end
                end
            end
            used[bestNext] = true
            order[#order + 1] = bestNext
            cur = bestNext
        end

        -- 2-Opt local refinement (fixes all path crossings cleanly!)
        local improved = true
        local iter = 0
        while improved and iter < 20 do
            improved = false
            iter = iter + 1
            for i = 1, m - 1 do
                local prevNode = i > 1 and order[i - 1] or nil
                for k = i + 1, m do
                    local nextNode = k < m and order[k + 1] or nil
                    local dBefore = (prevNode and mat[prevNode][order[i]] or startD[order[i]])
                        + (nextNode and mat[order[k]][nextNode] or (endD and endD[order[k]] * endWeight or 0))
                    local dAfter = (prevNode and mat[prevNode][order[k]] or startD[order[k]])
                        + (nextNode and mat[order[i]][nextNode] or (endD and endD[order[i]] * endWeight or 0))
                    if dAfter + 0.5 < dBefore then
                        ReverseRange(order, i, k)
                        improved = true
                    end
                end
            end
        end

        -- 1-Node Or-Opt relocate refinement (removes awkward single-stop spikes)
        local relocImproved = true
        local rIter = 0
        while relocImproved and rIter < 8 do
            relocImproved = false
            rIter = rIter + 1
            local curCost = ComputePathCost(order, startD, endD, endWeight, mat)
            for i = 1, m do
                local node = table.remove(order, i)
                local bestPos, bestPosCost = i, curCost
                for pos = 1, m do
                    if pos ~= i then
                        table.insert(order, pos, node)
                        local c = ComputePathCost(order, startD, endD, endWeight, mat)
                        if c + 0.5 < bestPosCost then
                            bestPosCost = c
                            bestPos = pos
                        end
                        table.remove(order, pos)
                    end
                end
                table.insert(order, bestPos, node)
                if bestPos ~= i then
                    curCost = bestPosCost
                    relocImproved = true
                    break
                end
            end
        end

        local cost = ComputePathCost(order, startD, endD, endWeight, mat)
        if not bestCost or cost + 0.5 < bestCost then
            bestCost = cost
            bestOrder = order
        end
    end

    -- Tie-break adjacent co-located hub stops: TURNIN before ACCEPT within 15 yd
    if preferTurnInTie and bestOrder then
        for i = 1, m - 1 do
            local a, b = withWP[bestOrder[i]], withWP[bestOrder[i + 1]]
            if a.stopPhase == "ACCEPT" and b.stopPhase == "TURNIN" and mat[bestOrder[i]][bestOrder[i + 1]] <= 15 then
                bestOrder[i], bestOrder[i + 1] = bestOrder[i + 1], bestOrder[i]
            end
        end
    end

    local result = {}
    for i = 1, m do
        result[i] = withWP[bestOrder[i]]
    end
    for i = 1, #tail do
        result[#result + 1] = tail[i]
    end
    for i = 1, #withoutWP do
        result[#result + 1] = withoutWP[i]
    end
    return result
end

--------------------------------------------------------------------------------
-- Clustering atomic tasks into clean Stop Cards (synthetic Step objects)
--------------------------------------------------------------------------------

local TASK_SORT_PRIO = {
    TURNIN = 1,
    ACCEPT = 2,
    HUB_UTIL = 3,
    TOWN = 4,
    OBJECTIVE = 5,
    TRAVEL = 6,
    BARRIER = 7,
}

local function ClusterBucket(task)
    if task.phase == "TURNIN" or task.phase == "ACCEPT" or task.phase == "HUB_UTIL" or task.phase == "TOWN" then
        return "HUB"
    elseif task.phase == "OBJECTIVE" then
        return "FIELD"
    end
    return "SOLO:" .. task.taskKey
end

local function BuildStopTitle(tasks, stopPhase, isPreview)
    local uniqueQ = {}
    local uniqueCount = 0
    local firstQName = nil
    local nTurnIn, nAccept, nObj, nUtil = 0, 0, 0, 0

    for i = 1, #tasks do
        local t = tasks[i]
        if t.phase == "TURNIN" then nTurnIn = nTurnIn + 1
        elseif t.phase == "ACCEPT" then nAccept = nAccept + 1
        elseif t.phase == "OBJECTIVE" then nObj = nObj + 1
        else nUtil = nUtil + 1
        end
        if t.questId and not uniqueQ[t.questId] then
            uniqueQ[t.questId] = true
            uniqueCount = uniqueCount + 1
            if not firstQName then
                firstQName = RA.QuestState:GetQuestName(t.questId)
            end
        end
    end

    if #tasks == 1 then
        local t = tasks[1]
        if t.questId and firstQName then
            return RA.TextFormatter:Truncate(firstQName, 40)
        end
        if t.sourceStep and t.sourceStep.title and t.sourceStep.title ~= "" then
            return RA.TextFormatter:Truncate(t.sourceStep.title, 40)
        end
        local txt = RA.TextFormatter:StripMarkup(RA.TextFormatter:FormatSegmentText(t.seg, t.segState))
        return RA.TextFormatter:Truncate(txt ~= "" and txt or "Route Stop", 40)
    end

    if uniqueCount == 1 and firstQName then
        return RA.TextFormatter:Truncate(firstQName, 40)
    end

    local parts = {}
    if nTurnIn > 0 then
        parts[#parts + 1] = string.format("Turn In %d", nTurnIn)
    end
    if nAccept > 0 then
        parts[#parts + 1] = string.format("Accept %d", nAccept)
    end
    if nObj > 0 then
        if uniqueCount > 1 then
            parts[#parts + 1] = string.format("%d Quest Objectives", uniqueCount)
        else
            parts[#parts + 1] = string.format("%d Objectives", nObj)
        end
    end
    if #parts == 0 and nUtil > 0 then
        parts[#parts + 1] = string.format("Hub Prep (%d)", nUtil)
    end

    local base = table.concat(parts, " & ")
    if isPreview then
        return RA.TextFormatter:Truncate(base, 40)
    end
    return RA.TextFormatter:Truncate(base, 40)
end

local function ClassifyStop(tasks, isPreview)
    if isPreview then
        local reason = tasks[1] and tasks[1].queueReason or "NEXT"
        return "QUEUED", reason
    end
    local hasT, hasA, hasO, hasUtil, hasTown, hasBarrier = false, false, false, false, false, false
    local tCount, aCount, oCount = 0, 0, 0
    for i = 1, #tasks do
        local p = tasks[i].phase
        if p == "TURNIN" then hasT = true; tCount = tCount + 1
        elseif p == "ACCEPT" then hasA = true; aCount = aCount + 1
        elseif p == "OBJECTIVE" then hasO = true; oCount = oCount + 1
        elseif p == "HUB_UTIL" then hasUtil = true
        elseif p == "TOWN" then hasTown = true
        elseif p == "BARRIER" then hasBarrier = true
        end
    end
    if hasBarrier then return "TRAVEL", "TRAVEL" end
    if hasT and hasA then return "HUB", "HUB" end
    if hasT then return "TURNIN", tCount > 1 and "TURN-IN HUB" or "TURN IN" end
    if hasA then return "ACCEPT", aCount > 1 and "PICKUP HUB" or "PICKUP" end
    if hasO then return "OBJECTIVE", oCount > 1 and "BATCH OBJ" or "OBJECTIVE" end
    if hasUtil then return "HUB_UTIL", "HUB" end
    if hasTown then return "TOWN", "TOWN" end
    return "TRAVEL", "TRAVEL"
end

local function CreateStopObject(tasks, isPreview, playerPos)
    table.sort(tasks, function(a, b)
        local pa = TASK_SORT_PRIO[a.phase] or 9
        local pb = TASK_SORT_PRIO[b.phase] or 9
        if pa ~= pb then return pa < pb end
        if (a.stepIndex or 99999) ~= (b.stepIndex or 99999) then
            return (a.stepIndex or 99999) < (b.stepIndex or 99999)
        end
        return (a.segIndex or 0) < (b.segIndex or 0)
    end)

    local stopPhase, stopLabel = ClassifyStop(tasks, isPreview)
    local segments = {}
    local segStates = {}
    local taskMeta = {}
    local waypoints = {}
    local wpSeen = {}
    local questIds, questSet = {}, {}
    local activeItems, activeSpells = {}, {}
    local targets, targetSet = {}, {}
    local sourceStepSet, sourceStepIndices = {}, {}
    local keyParts = {}
    local maxRadius = nil
    local hasReadyTurnIn, hasInLogQuest, hasMissingPrereq, hasGrayQuest, hasExtraLog = false, false, false, false, false

    for i = 1, #tasks do
        local t = tasks[i]
        segments[i] = t.seg
        segStates[i] = t.segState
        taskMeta[i] = {
            taskKey = t.taskKey,
            stepIndex = t.stepIndex,
            isExtraLog = t.isExtraLog == true,
            isDynamicZone = t.isDynamicZone == true,
            queueReason = t.queueReason,
            waypoint = t.wp,
            sourceStep = t.sourceStep,
        }
        keyParts[#keyParts + 1] = t.taskKey

        if t.isExtraLog then hasExtraLog = true end
        if t.stepIndex and not sourceStepSet[t.stepIndex] then
            sourceStepSet[t.stepIndex] = true
            sourceStepIndices[#sourceStepIndices + 1] = t.stepIndex
        end
        if t.questId and not questSet[t.questId] then
            questSet[t.questId] = true
            questIds[#questIds + 1] = t.questId
        end
        if t.wp then
            local wk = string.format("%s:%.1f:%.1f", tostring(t.wp.mapID), t.wp.x or 0, t.wp.y or 0)
            if not wpSeen[wk] then
                wpSeen[wk] = true
                waypoints[#waypoints + 1] = t.wp
            end
            if t.wp.radius and (not maxRadius or t.wp.radius > maxRadius) then
                maxRadius = t.wp.radius
            end
        end
        if t.segState then
            if t.segState.badge == "READY" then hasReadyTurnIn = true end
            if t.segState.missingPrereq then hasMissingPrereq = true end
            if t.segState.difficulty == "gray" then hasGrayQuest = true end
        end
        if t.questId and RA.QuestState:IsOnQuest(t.questId) then
            hasInLogQuest = true
        end

        if t.sourceStep then
            for itemId in pairs(t.sourceStep.activeItems or {}) do
                activeItems[itemId] = true
            end
            for spellId in pairs(t.sourceStep.activeSpells or {}) do
                activeSpells[spellId] = true
            end
            for _, tName in ipairs(t.sourceStep.targets or {}) do
                if not targetSet[tName] and #targets < 6 then
                    targetSet[tName] = true
                    targets[#targets + 1] = tName
                end
            end
        elseif t.targetNames then
            for _, tName in ipairs(t.targetNames) do
                if type(tName) == "string" and tName ~= "" and not targetSet[tName] and #targets < 6 then
                    targetSet[tName] = true
                    targets[#targets + 1] = tName
                end
            end
        end
    end

    table.sort(sourceStepIndices)
    table.sort(keyParts)

    -- Pick primary waypoint closest to cluster centroid (with valid mapID/x/y)
    local primaryWP = nil
    if #waypoints == 1 then
        primaryWP = waypoints[1]
    elseif #waypoints > 1 then
        local c = ComputeCentroid(waypoints)
        local bestD = nil
        for i = 1, #waypoints do
            local d = c and RO:DistanceYards(c, waypoints[i]) or i
            if not bestD or (d and d < bestD) then
                bestD = d
                primaryWP = waypoints[i]
            end
        end
        primaryWP = primaryWP or waypoints[1]
    end

    -- Preserve #loop waypoints when a stop wraps a single loop step
    local firstSource = tasks[1] and tasks[1].sourceStep
    local isLoop = (#sourceStepIndices == 1 and firstSource and firstSource.isLoop and #(firstSource.waypoints or {}) > 1) and true or false
    if isLoop then
        waypoints = firstSource.waypoints
        primaryWP = firstSource.primaryWaypoint or primaryWP
    end

    local isTravelOnly = (#tasks == 1 and firstSource and firstSource.isTravelOnly == true) and true or false

    local effectivePrimary = primaryWP
    if primaryWP and maxRadius and maxRadius >= 20 and (primaryWP.radius or 0) < maxRadius then
        effectivePrimary = {
            mapID = primaryWP.mapID,
            x = primaryWP.x,
            y = primaryWP.y,
            wx = primaryWP.wx,
            wy = primaryWP.wy,
            instance = primaryWP.instance,
            radius = maxRadius,
            title = primaryWP.title,
            hidePin = primaryWP.hidePin,
        }
    end

    local stopObj = {
        isRouteStop = true,
        isPreview = isPreview == true,
        stopKey = table.concat(keyParts, "|"),
        stopOrder = 0,
        stopPhase = stopPhase,
        stopLabel = stopLabel,
        index = sourceStepIndices[1] or (firstSource and firstSource.index) or 0,
        stepId = (firstSource and firstSource.stepId) or ("stop:" .. (keyParts[1] or "0")),
        sourceStepIndices = sourceStepIndices,
        primarySourceStep = firstSource,
        isTravelOnly = isTravelOnly,
        isLoop = isLoop,
        title = BuildStopTitle(tasks, stopPhase, isPreview),
        segments = segments,
        taskMeta = taskMeta,
        waypoints = waypoints,
        primaryWaypoint = effectivePrimary,
        conditions = {},
        questIds = questIds,
        questSet = questSet,
        uniqueQuestCount = #questIds,
        targets = targets,
        targetSet = targetSet,
        activeItems = activeItems,
        activeSpells = activeSpells,
        hasActionable = true,
        hasQuestAction = #questIds > 0,
        hasExtraLog = hasExtraLog,
        distYards = (playerPos and effectivePrimary) and RO:DistanceYards(playerPos, effectivePrimary) or nil,
        legYards = nil,
    }

    local stopState = {
        status = "ACTIVE",
        reason = nil,
        segStates = segStates,
        completedCount = 0,
        skippedCount = 0,
        totalActionable = #segments,
        hasMissingPrereq = hasMissingPrereq,
        hasLockedLevel = false,
        hasMissingFromLog = false,
        hasReadyTurnIn = hasReadyTurnIn,
        hasGrayQuest = hasGrayQuest,
        hasInLogQuest = hasInLogQuest,
    }

    stopObj._state = stopState
    return stopObj
end

local function ClusterTasks(tasks, cfg, isPreview, playerPos)
    local hubRadius = cfg.clusterRadius or 55
    local fieldRadius = cfg.objectiveClusterRadius or 100
    local clusters = {}

    for i = 1, #tasks do
        local t = tasks[i]
        local bucket = ClusterBucket(t)
        local radius = (bucket == "FIELD") and fieldRadius or hubRadius
        local placed = false

        if t.wp and (bucket == "HUB" or bucket == "FIELD") then
            local bestCluster, bestDist = nil, nil
            for cIdx = 1, #clusters do
                local cl = clusters[cIdx]
                if cl.bucket == bucket and cl.anchorWP then
                    local sameMap = (cl.anchorWP.mapID == t.wp.mapID)
                    local d = RO:DistanceYards(cl.anchorWP, t.wp)
                    if d and d <= radius and (sameMap or d <= radius * 0.75) then
                        -- Also guard diameter relative to every member already in cluster
                        local fits = true
                        for m = 1, #cl.tasks do
                            local md = RO:DistanceYards(cl.tasks[m].wp, t.wp)
                            if not md or md > radius * 1.45 then
                                fits = false
                                break
                            end
                        end
                        if fits and (not bestDist or d < bestDist) then
                            bestDist = d
                            bestCluster = cl
                        end
                    end
                end
            end
            if bestCluster then
                bestCluster.tasks[#bestCluster.tasks + 1] = t
                placed = true
            end
        end

        if not placed then
            clusters[#clusters + 1] = {
                bucket = bucket,
                anchorWP = t.wp,
                tasks = { t },
            }
        end
    end

    local stops = {}
    for i = 1, #clusters do
        stops[i] = CreateStopObject(clusters[i].tasks, isPreview, playerPos)
    end
    return stops
end

--------------------------------------------------------------------------------
-- Shared 3-stage stop ordering, hysteresis, preview clustering & stats
--------------------------------------------------------------------------------

local function OrderAndFinalizeStops(self, readyTasks, queuedCandidates, pendingTurnInAnchors, playerPos, fallbackStart, cfg, reason, extraLogCount, frontierIdx, extraFields)
    local hubSweepRadius = RA:Clamp(tonumber(cfg.hubSweepRadius) or 220, 40, 500)
    local showPreview = cfg.showQueuedPreview ~= false
    local hysteresisYards = RA:Clamp(tonumber(cfg.hysteresisYards) or 65, 0, 250)

    local allStops = ClusterTasks(readyTasks, cfg, false, playerPos)
    local routeStart = playerPos or fallbackStart or (allStops[1] and allStops[1].primaryWaypoint)

    local isHubPhase = { HUB = true, ACCEPT = true, TURNIN = true, HUB_UTIL = true, TOWN = true }

    local nearHubCount = 0
    local hasFieldObj = false
    for i = 1, #allStops do
        local s = allStops[i]
        if s.stopPhase == "OBJECTIVE" then hasFieldObj = true end
        if isHubPhase[s.stopPhase] and routeStart and s.primaryWaypoint then
            local d = self:DistanceYards(routeStart, s.primaryWaypoint)
            if d and d <= 120 then
                nearHubCount = nearHubCount + 1
            end
        end
    end

    local stage1Stops, stage1Set = {}, {}
    local sweepLimit = (nearHubCount > 0 or not hasFieldObj) and hubSweepRadius or 100
    local chainLimit = math.max(sweepLimit, 320)

    if routeStart then
        for i = 1, #allStops do
            local s = allStops[i]
            if isHubPhase[s.stopPhase] and s.primaryWaypoint then
                local d = self:DistanceYards(routeStart, s.primaryWaypoint)
                if d and d <= sweepLimit then
                    stage1Stops[#stage1Stops + 1] = s
                    stage1Set[s] = true
                end
            end
        end
        if nearHubCount > 0 and #stage1Stops > 0 then
            local expanded = true
            while expanded do
                expanded = false
                for i = 1, #allStops do
                    local s = allStops[i]
                    if not stage1Set[s] and isHubPhase[s.stopPhase] and s.primaryWaypoint then
                        local dStart = self:DistanceYards(routeStart, s.primaryWaypoint)
                        if dStart and dStart <= chainLimit then
                            for j = 1, #stage1Stops do
                                local hop = self:DistanceYards(stage1Stops[j].primaryWaypoint, s.primaryWaypoint)
                                if hop and hop <= 140 then
                                    stage1Stops[#stage1Stops + 1] = s
                                    stage1Set[s] = true
                                    expanded = true
                                    break
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    local fieldStops, returnTurnIns = {}, {}
    for i = 1, #allStops do
        local s = allStops[i]
        if not stage1Set[s] then
            if s.stopPhase == "TURNIN" then
                returnTurnIns[#returnTurnIns + 1] = s
            else
                fieldStops[#fieldStops + 1] = s
            end
        end
    end

    if #fieldStops == 0 and #returnTurnIns > 0 then
        fieldStops = returnTurnIns
        returnTurnIns = {}
    end

    local fieldPts = {}
    for i = 1, #fieldStops do
        if fieldStops[i].primaryWaypoint then fieldPts[#fieldPts + 1] = fieldStops[i].primaryWaypoint end
    end
    local fieldCentroid = #fieldPts > 0 and ComputeCentroid(fieldPts) or nil
    stage1Stops = self:SolveOpenTSP(stage1Stops, routeStart, fieldCentroid, fieldCentroid and 0.25 or 0, true)

    local stage1End = (#stage1Stops > 0 and stage1Stops[#stage1Stops].primaryWaypoint) or routeStart

    local returnPts = {}
    for i = 1, #returnTurnIns do
        if returnTurnIns[i].primaryWaypoint then returnPts[#returnPts + 1] = returnTurnIns[i].primaryWaypoint end
    end
    for i = 1, #pendingTurnInAnchors do
        returnPts[#returnPts + 1] = pendingTurnInAnchors[i]
    end
    local returnAnchor = #returnPts > 0 and ComputeCentroid(returnPts) or nil

    fieldStops = self:SolveOpenTSP(fieldStops, stage1End, returnAnchor, returnAnchor and 0.70 or 0, false)

    -- Splice any pure TURNIN stop lying directly along a field leg (detour <= 90 yd)
    local remainingTurnIns = {}
    for i = 1, #returnTurnIns do
        local tStop = returnTurnIns[i]
        local tWP = tStop.primaryWaypoint
        local bestIdx, bestDetour = nil, nil
        if tWP and #fieldStops >= 1 then
            for pos = 1, #fieldStops do
                local prevWP = (pos == 1) and stage1End or fieldStops[pos - 1].primaryWaypoint
                local nextWP = fieldStops[pos].primaryWaypoint
                if prevWP and nextWP then
                    local direct = self:DistanceYards(prevWP, nextWP)
                    local viaA = self:DistanceYards(prevWP, tWP)
                    local viaB = self:DistanceYards(tWP, nextWP)
                    if direct and viaA and viaB then
                        local detour = (viaA + viaB) - direct
                        if detour <= 90 and (not bestDetour or detour < bestDetour) then
                            bestDetour = detour
                            bestIdx = pos
                        end
                    end
                end
            end
        end
        if bestIdx then
            table.insert(fieldStops, bestIdx, tStop)
        else
            remainingTurnIns[#remainingTurnIns + 1] = tStop
        end
    end

    local stage2End = (#fieldStops > 0 and fieldStops[#fieldStops].primaryWaypoint) or stage1End
    remainingTurnIns = self:SolveOpenTSP(remainingTurnIns, stage2End, nil, 0, true)

    local ordered = {}
    for i = 1, #stage1Stops do ordered[#ordered + 1] = stage1Stops[i] end
    for i = 1, #fieldStops do ordered[#ordered + 1] = fieldStops[i] end
    for i = 1, #remainingTurnIns do ordered[#ordered + 1] = remainingTurnIns[i] end

    if reason == "MOVED" and lastPrimaryStopKey and #ordered >= 2 and ordered[1].stopKey ~= lastPrimaryStopKey and playerPos then
        local newFirst = ordered[1]
        local newFirstDist = newFirst.primaryWaypoint and self:DistanceYards(playerPos, newFirst.primaryWaypoint) or 99999
        local enteredNewHub = isHubPhase[newFirst.stopPhase] and newFirstDist <= 110
        if not enteredNewHub then
            local prevIdx = nil
            for i = 2, #ordered do
                if ordered[i].stopKey == lastPrimaryStopKey then
                    prevIdx = i
                    break
                end
            end
            if prevIdx then
                local prevStop = ordered[prevIdx]
                local prevDist = prevStop.primaryWaypoint and self:DistanceYards(playerPos, prevStop.primaryWaypoint) or 99999
                local directGain = prevDist - newFirstDist
                if hysteresisYards > 0 and directGain < hysteresisYards then
                    table.remove(ordered, prevIdx)
                    table.insert(ordered, 1, prevStop)
                end
            end
        end
    end

    local totalDist = 0
    local prevWP = playerPos
    for i = 1, #ordered do
        local s = ordered[i]
        s.stopOrder = i
        if playerPos and s.primaryWaypoint then
            s.distYards = self:DistanceYards(playerPos, s.primaryWaypoint)
        end
        if prevWP and s.primaryWaypoint then
            local leg = self:DistanceYards(prevWP, s.primaryWaypoint)
            s.legYards = leg
            if leg then totalDist = totalDist + leg end
            prevWP = s.primaryWaypoint
        elseif s.primaryWaypoint then
            prevWP = s.primaryWaypoint
        end
    end

    lastPrimaryStopKey = ordered[1] and ordered[1].stopKey or nil

    local queuedStops = {}
    if showPreview and #queuedCandidates > 0 then
        local rawQueued = ClusterTasks(queuedCandidates, cfg, true, playerPos)
        local qStart = prevWP or routeStart
        local qField, qTurn = {}, {}
        for i = 1, #rawQueued do
            local s = rawQueued[i]
            local isTurnOnly = true
            for j = 1, #s.segments do
                if s.segments[j].kind ~= "TURNIN" then isTurnOnly = false break end
            end
            if isTurnOnly then qTurn[#qTurn + 1] = s else qField[#qField + 1] = s end
        end
        local qTurnCentroidPts = {}
        for i = 1, #qTurn do
            if qTurn[i].primaryWaypoint then qTurnCentroidPts[#qTurnCentroidPts + 1] = qTurn[i].primaryWaypoint end
        end
        local qAnchor = #qTurnCentroidPts > 0 and ComputeCentroid(qTurnCentroidPts) or nil
        qField = self:SolveOpenTSP(qField, qStart, qAnchor, qAnchor and 0.65 or 0, false)
        local qMid = (#qField > 0 and qField[#qField].primaryWaypoint) or qStart
        qTurn = self:SolveOpenTSP(qTurn, qMid, nil, 0, true)

        local MAX_PREVIEW = 6
        for i = 1, #qField do
            if #queuedStops >= MAX_PREVIEW then break end
            queuedStops[#queuedStops + 1] = qField[i]
        end
        for i = 1, #qTurn do
            if #queuedStops >= MAX_PREVIEW then break end
            queuedStops[#queuedStops + 1] = qTurn[i]
        end
        for i = 1, #queuedStops do
            queuedStops[i].stopOrder = #ordered + i
        end
    end

    local qSet = {}
    local totalQ, nAcc, nTurn, nObj = 0, 0, 0, 0
    for i = 1, #readyTasks do
        local t = readyTasks[i]
        if t.questId and not qSet[t.questId] then
            qSet[t.questId] = true
            totalQ = totalQ + 1
        end
        if t.phase == "ACCEPT" then nAcc = nAcc + 1
        elseif t.phase == "TURNIN" then nTurn = nTurn + 1
        elseif t.phase == "OBJECTIVE" then nObj = nObj + 1
        end
    end

    local out = {
        stops = ordered,
        queued = queuedStops,
        readyTasks = readyTasks,
        totalQuests = totalQ,
        readyAccepts = nAcc,
        readyTurnIns = nTurn,
        activeObjectives = nObj,
        extraLogCount = extraLogCount or 0,
        totalDistance = totalDist,
        frontierIdx = frontierIdx or 1,
    }
    if extraFields then
        for k, v in pairs(extraFields) do
            out[k] = v
        end
    end
    return out
end

-- Resolve standalone tasks for a single active quest in the player's quest log
local function BuildStandaloneLogTasksForQuest(self, q, anchorPos, allowNoWaypoint, showPreview, queuedCandidates, pendingTurnInAnchors)
    local QS = RA.QuestState
    local QDB = RA.QuestDBBridge
    local qid = q.questId
    local diff, qLvl = QS:GetQuestDifficulty(qid)
    local pMap = anchorPos and anchorPos.mapID
    local pX = anchorPos and anchorPos.x
    local pY = anchorPos and anchorPos.y
    local tasks = {}

    if q.ready then
        local wp, tNames = FindLocationInOtherGuides(qid, true)
        local finName = nil
        if not wp and QDB and QDB:IsAvailable() then
            local loc = QDB:GetFinisherLocation(qid, pMap, pX, pY)
            if loc then
                wp = MakeWaypointFromLoc(loc, q.title)
                finName = loc.name
                if loc.kind == "npc" and loc.name then tNames = { loc.name } end
            end
        end
        if not wp then
            wp = GetCMapNextWaypoint(qid)
        end
        if wp or allowNoWaypoint then
            local synthSeg = {
                key = "sa:turnin:" .. qid,
                kind = "TURNIN",
                tag = "turnin",
                questId = qid,
                text = finName and ("Turn in " .. q.title .. " to " .. finName) or ("Turn in " .. q.title),
                actionable = true,
                waypoint = wp,
            }
            tasks[#tasks + 1] = {
                taskKey = synthSeg.key,
                phase = "TURNIN",
                kind = "TURNIN",
                questId = qid,
                seg = synthSeg,
                segState = {
                    done = false,
                    skipped = false,
                    badge = "READY",
                    difficulty = diff,
                    questLevel = qLvl or q.level,
                },
                wp = wp,
                targetNames = tNames,
                isExtraLog = true,
            }
        end
        return tasks
    end

    local logObjs = QS:GetObjectives(qid)
    local dbLocs = (QDB and QDB:IsAvailable()) and QDB:GetObjectiveLocations(qid, pMap, pX, pY) or nil
    if dbLocs and #dbLocs > 0 then
        for oIdx = 1, #dbLocs do
            local loc = dbLocs[oIdx]
            local matchedLog, matchedIndex = nil, 0
            if logObjs then
                local needle = (loc.text or loc.targetName or ""):lower()
                if needle ~= "" then
                    for li = 1, #logObjs do
                        local lt = (RA:SafeStr(logObjs[li].text) or ""):lower()
                        if lt ~= "" and (lt:find(needle, 1, true) or needle:find(lt:gsub(":?%s*%d+/%d+.*$", ""), 1, true)) then
                            matchedLog = logObjs[li]
                            matchedIndex = li
                            break
                        end
                    end
                end
                if not matchedLog and logObjs[oIdx] then
                    matchedLog = logObjs[oIdx]
                    matchedIndex = oIdx
                end
            end
            if not (matchedLog and matchedLog.finished == true) then
                local wp = MakeWaypointFromLoc(loc, q.title)
                if wp or allowNoWaypoint then
                    local _, cur, req, objText = QS:GetObjectiveStatus(qid, matchedIndex, nil)
                    local pText = (req and req > 1) and string.format("%d/%d", cur or 0, req) or (req == 1 and "0/1" or nil)
                    local synthSeg = {
                        key = "sa:obj:" .. qid .. ":" .. oIdx,
                        kind = "OBJECTIVE",
                        tag = "complete",
                        questId = qid,
                        objIndex = matchedIndex,
                        text = objText or loc.text or q.title,
                        actionable = true,
                        waypoint = wp,
                    }
                    tasks[#tasks + 1] = {
                        taskKey = synthSeg.key,
                        phase = "OBJECTIVE",
                        kind = "OBJECTIVE",
                        questId = qid,
                        seg = synthSeg,
                        segState = {
                            done = false,
                            skipped = false,
                            cur = cur,
                            req = req,
                            progressText = pText,
                            objText = objText,
                            difficulty = diff,
                            questLevel = qLvl or q.level,
                        },
                        wp = wp,
                        targetNames = loc.targetName and { loc.targetName } or nil,
                        isExtraLog = true,
                    }
                end
            end
        end
    end

    if #tasks == 0 then
        local wp, tNames = FindLocationInOtherGuides(qid, false)
        if not wp then wp = GetCMapNextWaypoint(qid) end
        if wp or allowNoWaypoint then
            local _, cur, req, objText = QS:GetObjectiveStatus(qid, 0, nil)
            local pText = (req and req > 1) and string.format("%d/%d", cur or 0, req) or nil
            local synthSeg = {
                key = "sa:obj:" .. qid .. ":0",
                kind = "OBJECTIVE",
                tag = "complete",
                questId = qid,
                objIndex = 0,
                text = objText or ("Complete " .. q.title),
                actionable = true,
                waypoint = wp,
            }
            tasks[#tasks + 1] = {
                taskKey = synthSeg.key,
                phase = "OBJECTIVE",
                kind = "OBJECTIVE",
                questId = qid,
                seg = synthSeg,
                segState = {
                    done = false,
                    skipped = false,
                    cur = cur,
                    req = req,
                    progressText = pText,
                    difficulty = diff,
                    questLevel = qLvl or q.level,
                },
                wp = wp,
                targetNames = tNames,
                isExtraLog = true,
            }
        end
    end

    -- Record finisher anchor & queued turn-in preview for incomplete quests
    if #tasks > 0 and QDB and QDB:IsAvailable() then
        local floc = QDB:GetFinisherLocation(qid, pMap, pX, pY)
        local fwp = floc and MakeWaypointFromLoc(floc, q.title)
        if fwp and (not anchorPos or SameContinent(anchorPos, fwp)) then
            pendingTurnInAnchors[#pendingTurnInAnchors + 1] = fwp
            if showPreview and (not pMap or fwp.mapID == pMap) then
                queuedCandidates[#queuedCandidates + 1] = {
                    taskKey = "q:sa:turnin:" .. qid,
                    phase = "TURNIN",
                    kind = "TURNIN",
                    questId = qid,
                    seg = {
                        key = "q:sa:turnin:" .. qid,
                        kind = "TURNIN",
                        tag = "turnin",
                        questId = qid,
                        text = floc.name and ("Turn in " .. q.title .. " to " .. floc.name) or ("Turn in " .. q.title),
                        actionable = true,
                        waypoint = fwp,
                    },
                    segState = { done = false, skipped = false, difficulty = diff, questLevel = qLvl or q.level },
                    wp = fwp,
                    queueReason = "AFTER OBJ",
                    isExtraLog = true,
                }
            end
        end
    end

    return tasks
end

--------------------------------------------------------------------------------
-- Standalone entry point: Dynamic Zone Auto-Router ("zone") & Quest Log ("questlog")
-- Requires ZERO RestedXP dependency!
--------------------------------------------------------------------------------

function RO:BuildStandaloneRoute(standaloneMode, reason)
    local cfg = (RA.db and RA.db.profile and RA.db.profile.routing) or {}
    local syncCfg = (RA.db and RA.db.profile and RA.db.profile.sync) or {}
    local QS = RA.QuestState
    local QDB = RA.QuestDBBridge
    local Engine = RA.SyncEngine

    local isZoneMode = (standaloneMode == "zone")
    local maxBatchRadius = RA:Clamp(tonumber(cfg.maxBatchRadius) or 2200, 300, 8000)
    local showPreview = cfg.showQueuedPreview ~= false
    local includeGray = cfg.zoneIncludeGray == true
    local maxLevelAbove = RA:Clamp(tonumber(cfg.zoneMaxLevelAbove) or 3, 0, 15)
    local includeProf = cfg.zoneIncludeProfessions == true
    local includeDungeon = cfg.zoneIncludeDungeonQuests == true
    local includeEvents = cfg.zoneIncludeEvents == true
    local playerLevel = (UnitLevel and UnitLevel("player")) or 1

    local playerPos = self:GetPlayerPosition()
    lastCalcPos = playerPos
    local curMap = (playerPos and playerPos.mapID)
        or (C_Map and C_Map.GetBestMapForUnit and RA:SafeNum(C_Map.GetBestMapForUnit("player")))
    local zoneName = "Current Zone"
    if curMap and C_Map and C_Map.GetMapInfo then
        local mi = C_Map.GetMapInfo(curMap)
        if mi and mi.name and mi.name ~= "" then
            zoneName = mi.name
        end
    end

    local readyTasks = {}
    local deferredFallback = {}
    local distantFallback = {}
    local queuedCandidates = {}
    local pendingTurnInAnchors = {}
    local seenTaskKeys = {}

    local function PushTask(task, bucket)
        if seenTaskKeys[task.taskKey] then return end
        seenTaskKeys[task.taskKey] = true
        if deferredTasks[task.taskKey] then
            deferredFallback[#deferredFallback + 1] = task
            return
        end
        bucket[#bucket + 1] = task
    end

    local hasQDB = QDB and QDB:IsAvailable()
    local indexing = false
    local indexDone, indexTotal = 0, 0
    local zoneCompleted, zoneTotal = 0, 0

    -- 1. Dynamic Zone pickup scan via QuestieDB (with non-blocking async zone index)
    if isZoneMode and hasQDB and curMap then
        if not QDB:IsZoneIndexReady() then
            indexing = true
            QDB:EnsureZoneIndexAsync(function()
                RA:RequestRefresh("ZONE_INDEX_READY", true)
            end)
            indexDone, indexTotal = QDB:GetZoneIndexProgress()
        else
            local candIds = QDB:GetZoneQuestIds(curMap) or {}
            local availableNear, availableFar = {}, {}
            for i = 1, #candIds do
                local qid = candIds[i]
                local eligible = QDB:MatchesPlayerRaceAndClass(qid)
                    and not QDB:IsRepeatable(qid)
                    and (includeDungeon or not QDB:IsDungeonQuest(qid))
                    and (includeProf or not QDB:IsTradeSkillQuest(qid))
                    and (includeEvents or not QDB:IsEventQuest(qid))
                if eligible then
                    if QS:IsCompleted(qid) then
                        zoneTotal = zoneTotal + 1
                        zoneCompleted = zoneCompleted + 1
                    elseif not (Engine and Engine:IsQuestSkipped(qid)) then
                        local diff, qLvl = QS:GetQuestDifficulty(qid, playerLevel)
                        local levelOk = (includeGray or diff ~= "gray")
                            and (not qLvl or (qLvl - playerLevel) <= maxLevelAbove)
                        if levelOk then
                            zoneTotal = zoneTotal + 1
                            if not QS:IsOnQuest(qid) then
                                local unlocked = IsAcceptUnlockedNow(qid, nil, nil, nil, nil, nil, nil, syncCfg)
                                if unlocked then
                                    local starter = QDB:GetStarterLocation(qid, curMap, playerPos and playerPos.x, playerPos and playerPos.y)
                                    if starter and starter.kind == "item" and starter.id and RA:GetItemCount(starter.id, false) > 0 then
                                        local qName = QS:GetQuestName(qid) or ("Quest #" .. qid)
                                        local wp = playerPos and { mapID = playerPos.mapID, x = playerPos.x, y = playerPos.y, wx = playerPos.wx, wy = playerPos.wy, instance = playerPos.instance } or nil
                                        availableNear[#availableNear + 1] = {
                                            dist = 0,
                                            qid = qid,
                                            qName = qName,
                                            diff = diff,
                                            qLvl = qLvl,
                                            starter = starter,
                                            wp = wp,
                                        }
                                    elseif starter and starter.mapID == curMap and starter.x and starter.y then
                                        local qName = QS:GetQuestName(qid) or ("Quest #" .. qid)
                                        local wp = MakeWaypointFromLoc(starter, qName)
                                        local d = (playerPos and wp) and (self:DistanceYards(playerPos, wp) or 0) or 0
                                        local row = {
                                            dist = d,
                                            qid = qid,
                                            qName = qName,
                                            diff = diff,
                                            qLvl = qLvl,
                                            starter = starter,
                                            wp = wp,
                                        }
                                        if d <= maxBatchRadius then
                                            availableNear[#availableNear + 1] = row
                                        else
                                            availableFar[#availableFar + 1] = row
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end

            local function AddPickupList(list, targetBucket, limit)
                table.sort(list, function(a, b)
                    if a.dist ~= b.dist then return a.dist < b.dist end
                    return a.qid < b.qid
                end)
                for i = 1, math.min(#list, limit) do
                    local r = list[i]
                    local label
                    if r.starter.kind == "item" then
                        label = string.format("Start |cFF4ADE80%s|r from %s", r.qName, r.starter.name or "bag item")
                    elseif r.starter.name and r.starter.name ~= "" then
                        label = string.format("Accept |cFF4ADE80%s|r from %s", r.qName, r.starter.name)
                    else
                        label = "Accept |cFF4ADE80" .. r.qName .. "|r"
                    end
                    local synthSeg = {
                        key = "zone:accept:" .. r.qid,
                        kind = "ACCEPT",
                        tag = "accept",
                        questId = r.qid,
                        text = label,
                        actionable = true,
                        waypoint = r.wp,
                    }
                    PushTask({
                        taskKey = synthSeg.key,
                        phase = "ACCEPT",
                        kind = "ACCEPT",
                        questId = r.qid,
                        seg = synthSeg,
                        segState = {
                            done = false,
                            skipped = false,
                            difficulty = r.diff,
                            questLevel = r.qLvl,
                        },
                        wp = r.wp,
                        targetNames = (r.starter.kind == "npc" and r.starter.name) and { r.starter.name } or nil,
                        isDynamicZone = true,
                    }, targetBucket)

                    if showPreview and targetBucket == readyTasks then
                        local oLocs = QDB:GetObjectiveLocations(r.qid, curMap, r.wp and r.wp.x, r.wp and r.wp.y)
                        local firstLoc = oLocs and oLocs[1]
                        local owp = firstLoc and firstLoc.mapID == curMap and MakeWaypointFromLoc(firstLoc, r.qName)
                        if owp then
                            queuedCandidates[#queuedCandidates + 1] = {
                                taskKey = "q:zone:obj:" .. r.qid,
                                phase = "OBJECTIVE",
                                kind = "OBJECTIVE",
                                questId = r.qid,
                                seg = {
                                    key = "q:zone:obj:" .. r.qid,
                                    kind = "OBJECTIVE",
                                    tag = "complete",
                                    questId = r.qid,
                                    text = firstLoc.text or ("Complete " .. r.qName),
                                    actionable = true,
                                    waypoint = owp,
                                },
                                segState = { done = false, skipped = false, difficulty = r.diff, questLevel = r.qLvl },
                                wp = owp,
                                queueReason = "AFTER PICKUP",
                                isDynamicZone = true,
                            }
                        end
                    end
                end
            end

            AddPickupList(availableNear, readyTasks, 35)
            AddPickupList(availableFar, distantFallback, 15)
        end
    end

    -- 2. Always include active & ready-to-turn-in quests from the player's Quest Log
    local logList = QS:GetActiveQuestLogList() or {}
    local logReadyCount = 0
    for i = 1, #logList do
        local q = logList[i]
        if q.ready then logReadyCount = logReadyCount + 1 end
        local qid = q.questId
        local skipDungeon = isZoneMode and not includeDungeon and hasQDB and QDB:IsDungeonQuest(qid)
        if qid and qid > 0 and not skipDungeon and not (Engine and Engine:IsQuestSkipped(qid)) then
            local allowNoWP = (not isZoneMode) or (not hasQDB)
            local qTasks = BuildStandaloneLogTasksForQuest(self, q, playerPos, allowNoWP, showPreview, queuedCandidates, pendingTurnInAnchors)
            for ti = 1, #qTasks do
                local t = qTasks[ti]
                local isLocal = false
                if not t.wp then
                    isLocal = (not isZoneMode) or (not hasQDB)
                elseif not playerPos then
                    isLocal = true
                elseif SameContinent(playerPos, t.wp) then
                    local d = self:DistanceYards(playerPos, t.wp)
                    if (curMap and t.wp.mapID == curMap and (not d or d <= maxBatchRadius))
                        or (d and d <= math.min(isZoneMode and 1000 or maxBatchRadius, maxBatchRadius)) then
                        isLocal = true
                    end
                end
                if isLocal then
                    PushTask(t, readyTasks)
                else
                    PushTask(t, distantFallback)
                end
            end
        end
    end

    local showingDistant = false
    if #readyTasks == 0 then
        if #distantFallback > 0 then
            readyTasks = distantFallback
            showingDistant = true
        elseif #deferredFallback > 0 then
            readyTasks = deferredFallback
        end
    end

    local meta = {
        isStandalone = true,
        standaloneMode = standaloneMode,
        indexing = indexing,
        indexDone = indexDone,
        indexTotal = indexTotal,
        noQuestDB = isZoneMode and not hasQDB,
        zoneName = zoneName,
        zoneMapID = curMap,
        zoneCompleted = zoneCompleted,
        zoneTotal = zoneTotal,
        logTotal = #logList,
        logReady = logReadyCount,
        showingDistant = showingDistant,
    }

    if #readyTasks == 0 then
        meta.stops = {}
        meta.queued = {}
        meta.readyTasks = {}
        meta.totalQuests = 0
        meta.readyAccepts = 0
        meta.readyTurnIns = 0
        meta.activeObjectives = 0
        meta.extraLogCount = 0
        meta.totalDistance = 0
        meta.frontierIdx = 1
        return meta
    end

    return OrderAndFinalizeStops(self, readyTasks, queuedCandidates, pendingTurnInAnchors, playerPos, nil, cfg, reason, #logList, 1, meta)
end

--------------------------------------------------------------------------------
-- Main entry point: BuildOptimalRoute (for active RestedXP guide chapters)
--------------------------------------------------------------------------------

function RO:BuildOptimalRoute(normGuide, stepStates, frontierIdx, reason)
    local empty = {
        stops = {},
        queued = {},
        readyTasks = {},
        totalQuests = 0,
        readyAccepts = 0,
        readyTurnIns = 0,
        activeObjectives = 0,
        extraLogCount = 0,
        totalDistance = 0,
        frontierIdx = frontierIdx or 1,
    }
    if not normGuide or not normGuide.steps or #normGuide.steps == 0 then
        return empty
    end

    local cfg = (RA.db and RA.db.profile and RA.db.profile.routing) or {}
    local syncCfg = (RA.db and RA.db.profile and RA.db.profile.sync) or {}
    local QS = RA.QuestState
    local QDB = RA.QuestDBBridge
    local Engine = RA.SyncEngine

    local lookahead = RA:Clamp(tonumber(cfg.lookaheadSteps) or 28, 4, 80)
    local maxBatchRadius = RA:Clamp(tonumber(cfg.maxBatchRadius) or 2200, 300, 8000)
    local includeExtraLog = cfg.includeExtraLogQuests ~= false
    local includeHubUtils = cfg.includeHubUtilities ~= false
    local showPreview = cfg.showQueuedPreview ~= false

    local steps = normGuide.steps
    local fIdx = RA:Clamp(frontierIdx or 1, 1, #steps)
    local fStep = steps[fIdx]

    local playerPos = self:GetPlayerPosition()
    lastCalcPos = playerPos

    local frontierWP = fStep and self:EnsureWorldCoords(fStep.primaryWaypoint) or nil
    local anchorPos = playerPos or frontierWP
    if playerPos and frontierWP then
        local dPF = self:DistanceYards(playerPos, frontierWP)
        -- If the player hasn't traveled to the guide's zone/hub yet, anchor the lookahead window at frontierWP
        if not dPF or dPF > maxBatchRadius then
            anchorPos = frontierWP
        end
    end

    local readyTasks = {}
    local deferredFallback = {}
    local frontierFallback = {}
    local frontierBarrierTasks = {}
    local queuedCandidates = {}
    local pendingTurnInAnchors = {}
    local unfinishedTurnInWPs = {}

    local seenTaskKeys = {}
    local seenAcceptQuest = {}
    local seenTurnInQuest = {}
    local seenObjQuest = {}
    local seenObjKey = {}
    local readyAcceptSet = {}
    local readyTurnInSet = {}
    local readyObjSet = {}

    local function PushReadyTask(task)
        if seenTaskKeys[task.taskKey] then return end
        seenTaskKeys[task.taskKey] = true
        if deferredTasks[task.taskKey] then
            deferredFallback[#deferredFallback + 1] = task
            return
        end
        readyTasks[#readyTasks + 1] = task
    end

    local function ResolveSegmentWP(seg, stepObj)
        local wp = seg.waypoint or stepObj.primaryWaypoint
        if wp and wp.mapID and wp.x and wp.y then
            return self:EnsureWorldCoords(wp)
        end
        if seg.questId and QDB and QDB:IsAvailable() then
            local pMap = anchorPos and anchorPos.mapID
            local pX = anchorPos and anchorPos.x
            local pY = anchorPos and anchorPos.y
            if seg.kind == "ACCEPT" then
                local loc = QDB:GetStarterLocation(seg.questId, pMap, pX, pY)
                if loc and loc.mapID then return MakeWaypointFromLoc(loc) end
            elseif seg.kind == "TURNIN" then
                local loc = QDB:GetFinisherLocation(seg.questId, pMap, pX, pY)
                if loc and loc.mapID then return MakeWaypointFromLoc(loc) end
            elseif seg.kind == "OBJECTIVE" then
                local locs = QDB:GetObjectiveLocations(seg.questId, pMap, pX, pY)
                if locs then
                    local pick = (seg.objIndex and seg.objIndex > 0 and locs[seg.objIndex]) or locs[1]
                    if pick then return MakeWaypointFromLoc(pick) end
                end
            end
        end
        if seg.questId and (seg.kind == "OBJECTIVE" or seg.kind == "TURNIN") then
            return GetCMapNextWaypoint(seg.questId)
        end
        return nil
    end

    local function ScanStep(sIdx, isStickySource)
        local st = steps[sIdx]
        local ss = stepStates[sIdx]
        if not st or not ss or st.hidewindow or ss.status ~= "ACTIVE" then
            return "SKIP"
        end

        local isFrontier = (sIdx == fIdx) and not isStickySource
        local stWP = self:EnsureWorldCoords(st.primaryWaypoint)

        -- Cross-continent / far-zone guard (never break on frontier itself)
        if not isFrontier and not isStickySource and anchorPos and stWP then
            if not SameContinent(anchorPos, stWP) then
                return "BREAK"
            end
            local d = self:DistanceYards(anchorPos, stWP)
            if not d and anchorPos.mapID and stWP.mapID and anchorPos.mapID ~= stWP.mapID then
                return "BREAK"
            elseif d and d > maxBatchRadius then
                if anchorPos.mapID and stWP.mapID and anchorPos.mapID ~= stWP.mapID then
                    return "BREAK"
                end
                -- Same massive zone (e.g. Barrens): skip far sub-hub once we already have local work
                if #readyTasks > 0 then
                    return "SKIP_FAR"
                end
            end
        end

        -- Hard barrier check (FLY, HEARTH, deathskip)
        if not isStickySource and IsBarrierStep(st, ss) then
            if isFrontier then
                for eIdx = 1, #st.segments do
                    local seg = st.segments[eIdx]
                    local segState = ss.segStates and ss.segStates[eIdx]
                    if seg.actionable and segState and not segState.done and not segState.skipped then
                        frontierBarrierTasks[#frontierBarrierTasks + 1] = {
                            taskKey = seg.key,
                            phase = "BARRIER",
                            kind = seg.kind,
                            questId = seg.questId,
                            seg = seg,
                            segState = segState,
                            sourceStep = st,
                            stepIndex = sIdx,
                            segIndex = eIdx,
                            wp = ResolveSegmentWP(seg, st),
                        }
                    end
                end
            end
            return "BREAK"
        end

        for eIdx = 1, #st.segments do
            local seg = st.segments[eIdx]
            local segState = ss.segStates and ss.segStates[eIdx]
            if seg.actionable and segState and not segState.done and not segState.skipped then
                local kind = seg.kind
                local qid = seg.questId
                local wp = ResolveSegmentWP(seg, st)

                local inRange = true
                if not isFrontier and anchorPos and wp then
                    if not SameContinent(anchorPos, wp) then
                        inRange = false
                    else
                        local d = self:DistanceYards(anchorPos, wp)
                        if (not d and anchorPos.mapID and wp.mapID and anchorPos.mapID ~= wp.mapID) or (d and d > maxBatchRadius) then
                            inRange = false
                        end
                    end
                end

                if kind == "TURNIN" and qid then
                    if inRange and QS:IsOnQuest(qid) and QS:IsReadyForTurnIn(qid) then
                        if not seenTurnInQuest[qid] then
                            seenTurnInQuest[qid] = true
                            readyTurnInSet[qid] = true
                            PushReadyTask({
                                taskKey = seg.key,
                                phase = "TURNIN",
                                kind = kind,
                                questId = qid,
                                seg = seg,
                                segState = segState,
                                sourceStep = st,
                                stepIndex = sIdx,
                                segIndex = eIdx,
                                wp = wp,
                            })
                        end
                    else
                        if wp then
                            unfinishedTurnInWPs[#unfinishedTurnInWPs + 1] = { questId = qid, wp = wp }
                        end
                        if inRange and wp and (QS:IsOnQuest(qid) or readyAcceptSet[qid]) then
                            pendingTurnInAnchors[#pendingTurnInAnchors + 1] = wp
                        end
                        if showPreview and inRange and not seenTurnInQuest[qid] and (readyObjSet[qid] or (QS:IsOnQuest(qid) and not QS:IsReadyForTurnIn(qid))) then
                            queuedCandidates[#queuedCandidates + 1] = {
                                taskKey = "q:" .. seg.key,
                                phase = "TURNIN",
                                kind = kind,
                                questId = qid,
                                seg = seg,
                                segState = segState,
                                sourceStep = st,
                                stepIndex = sIdx,
                                segIndex = eIdx,
                                wp = wp,
                                queueReason = "AFTER OBJ",
                            }
                        end
                    end

                elseif kind == "ACCEPT" and qid then
                    if inRange and not seenAcceptQuest[qid] then
                        local unlocked, blockReason, blockers, blockMode = IsAcceptUnlockedNow(qid, seg, st, eIdx, ss, wp, unfinishedTurnInWPs, syncCfg)
                        if unlocked then
                            seenAcceptQuest[qid] = true
                            readyAcceptSet[qid] = true
                            PushReadyTask({
                                taskKey = seg.key,
                                phase = "ACCEPT",
                                kind = kind,
                                questId = qid,
                                seg = seg,
                                segState = segState,
                                sourceStep = st,
                                stepIndex = sIdx,
                                segIndex = eIdx,
                                wp = wp,
                            })
                        elseif showPreview and blockers and (blockReason == "PREREQ" or blockReason == "SAME_STEP_CHAIN" or blockReason == "SAME_NPC_CHAIN") then
                            local unlockedByReadyTurnIn
                            if blockMode == "ANY" then
                                unlockedByReadyTurnIn = false
                                for b = 1, #blockers do
                                    local bid = blockers[b]
                                    if QS:IsCompleted(bid) or readyTurnInSet[bid] then
                                        unlockedByReadyTurnIn = true
                                        break
                                    end
                                end
                            else
                                unlockedByReadyTurnIn = true
                                for b = 1, #blockers do
                                    local bid = blockers[b]
                                    if not QS:IsCompleted(bid) and not readyTurnInSet[bid] then
                                        unlockedByReadyTurnIn = false
                                        break
                                    end
                                end
                            end
                            if unlockedByReadyTurnIn then
                                seenAcceptQuest[qid] = true
                                queuedCandidates[#queuedCandidates + 1] = {
                                    taskKey = "q:" .. seg.key,
                                    phase = "ACCEPT",
                                    kind = kind,
                                    questId = qid,
                                    seg = seg,
                                    segState = segState,
                                    sourceStep = st,
                                    stepIndex = sIdx,
                                    segIndex = eIdx,
                                    wp = wp,
                                    queueReason = "FOLLOW-UP",
                                }
                            end
                        end
                    end

                elseif kind == "OBJECTIVE" and qid then
                    if inRange then
                        if QS:IsOnQuest(qid) then
                            seenObjQuest[qid] = true
                            seenObjKey[qid .. ":" .. tostring(seg.objIndex or 0)] = true
                            readyObjSet[qid] = true
                            PushReadyTask({
                                taskKey = seg.key,
                                phase = "OBJECTIVE",
                                kind = kind,
                                questId = qid,
                                seg = seg,
                                segState = segState,
                                sourceStep = st,
                                stepIndex = sIdx,
                                segIndex = eIdx,
                                wp = wp,
                            })
                        elseif showPreview and readyAcceptSet[qid] then
                            queuedCandidates[#queuedCandidates + 1] = {
                                taskKey = "q:" .. seg.key,
                                phase = "OBJECTIVE",
                                kind = kind,
                                questId = qid,
                                seg = seg,
                                segState = segState,
                                sourceStep = st,
                                stepIndex = sIdx,
                                segIndex = eIdx,
                                wp = wp,
                                queueReason = "AFTER PICKUP",
                            }
                        end
                    end

                elseif kind == "COLLECT" then
                    if inRange then
                        local acceptStep = qid and normGuide.acceptStepByQuest and normGuide.acceptStepByQuest[qid]
                        local preFarm = acceptStep and acceptStep > sIdx
                        local unlocked = (not qid) or (qid <= 0) or QS:IsOnQuest(qid) or preFarm or (not acceptStep)
                        if unlocked then
                            if qid and qid > 0 then
                                seenObjQuest[qid] = true
                                readyObjSet[qid] = true
                            end
                            PushReadyTask({
                                taskKey = seg.key,
                                phase = "OBJECTIVE",
                                kind = kind,
                                questId = qid,
                                seg = seg,
                                segState = segState,
                                sourceStep = st,
                                stepIndex = sIdx,
                                segIndex = eIdx,
                                wp = wp,
                            })
                        elseif showPreview and qid and readyAcceptSet[qid] then
                            queuedCandidates[#queuedCandidates + 1] = {
                                taskKey = "q:" .. seg.key,
                                phase = "OBJECTIVE",
                                kind = kind,
                                questId = qid,
                                seg = seg,
                                segState = segState,
                                sourceStep = st,
                                stepIndex = sIdx,
                                segIndex = eIdx,
                                wp = wp,
                                queueReason = "AFTER PICKUP",
                            }
                        end
                    end

                elseif (kind == "FP" or kind == "HOME") then
                    if inRange and includeHubUtils then
                        PushReadyTask({
                            taskKey = seg.key,
                            phase = "HUB_UTIL",
                            kind = kind,
                            seg = seg,
                            segState = segState,
                            sourceStep = st,
                            stepIndex = sIdx,
                            segIndex = eIdx,
                            wp = wp,
                        })
                    elseif isFrontier then
                        frontierFallback[#frontierFallback + 1] = {
                            taskKey = seg.key,
                            phase = "HUB_UTIL",
                            kind = kind,
                            seg = seg,
                            segState = segState,
                            sourceStep = st,
                            stepIndex = sIdx,
                            segIndex = eIdx,
                            wp = wp,
                        }
                    end

                elseif isFrontier then
                    -- Include immediate town vendor/train right next to the player at frontier;
                    -- otherwise keep pure travel/grind/manual steps as fallback once quest tasks clear.
                    local isLocalTown = (kind == "VENDOR" or kind == "TRAIN")
                        and playerPos and wp and (self:DistanceYards(playerPos, wp) or 9999) <= 120
                    local task = {
                        taskKey = seg.key,
                        phase = (kind == "VENDOR" or kind == "TRAIN") and "TOWN" or "TRAVEL",
                        kind = kind,
                        questId = qid,
                        seg = seg,
                        segState = segState,
                        sourceStep = st,
                        stepIndex = sIdx,
                        segIndex = eIdx,
                        wp = wp,
                    }
                    if isLocalTown then
                        PushReadyTask(task)
                    else
                        frontierFallback[#frontierFallback + 1] = task
                    end
                end
            end
        end

        return "OK"
    end

    -- 1. Include active #sticky steps from earlier in the guide so their overlapping objectives batch cleanly
    for i = 1, math.min(fIdx - 1, #steps) do
        local st = steps[i]
        local ss = stepStates[i]
        if st and st.sticky and ss and ss.status == "ACTIVE" then
            local endIdx = st.completeWithStep or #steps
            if fIdx <= endIdx then
                ScanStep(i, true)
            end
        end
    end

    -- 2. Scan forward from frontierIdx through the lookahead window
    local scannedActive = 0
    for sIdx = fIdx, #steps do
        if scannedActive >= lookahead then break end
        local res = ScanStep(sIdx, false)
        if res == "BREAK" then
            break
        elseif res == "OK" then
            scannedActive = scannedActive + 1
        end
    end

    -- 3. Fold in active Quest Log quests (either later steps of the same guide, or extra side quests!)
    local extraLogCount = 0
    if includeExtraLog and anchorPos then
        local logList = QS:GetActiveQuestLogList() or {}
        for i = 1, #logList do
            local q = logList[i]
            local qid = q.questId
            if qid and qid > 0 and not (Engine and Engine:IsQuestSkipped(qid)) then
                if q.ready then
                    if not seenTurnInQuest[qid] then
                        local handled = false
                        -- 3a. Check later step of active guide first (curated RXP waypoint + reward pick!)
                        local laterIdx = normGuide.turninStepByQuest and normGuide.turninStepByQuest[qid]
                        if laterIdx and steps[laterIdx] and stepStates[laterIdx] and stepStates[laterIdx].status == "ACTIVE" then
                            local st = steps[laterIdx]
                            local ss = stepStates[laterIdx]
                            for eIdx = 1, #st.segments do
                                local seg = st.segments[eIdx]
                                local segState = ss.segStates and ss.segStates[eIdx]
                                if seg.kind == "TURNIN" and seg.questId == qid and segState and not segState.done and not segState.skipped then
                                    local wp = ResolveSegmentWP(seg, st)
                                    local d = wp and SameContinent(anchorPos, wp) and self:DistanceYards(anchorPos, wp)
                                    if d and d <= maxBatchRadius and (not anchorPos.mapID or wp.mapID == anchorPos.mapID or d <= math.min(1000, maxBatchRadius)) then
                                        seenTurnInQuest[qid] = true
                                        readyTurnInSet[qid] = true
                                        PushReadyTask({
                                            taskKey = seg.key,
                                            phase = "TURNIN",
                                            kind = "TURNIN",
                                            questId = qid,
                                            seg = seg,
                                            segState = segState,
                                            sourceStep = st,
                                            stepIndex = laterIdx,
                                            segIndex = eIdx,
                                            wp = wp,
                                        })
                                        handled = true
                                    end
                                    break
                                end
                            end
                        end

                        -- 3b. Extra quest outside current guide (skip dungeon quests so overland route stays clean)
                        if not handled and not (QDB and QDB:IsDungeonQuest(qid)) then
                            local wp, tNames = FindLocationInOtherGuides(qid, true)
                            local finName = nil
                            if not wp and QDB and QDB:IsAvailable() then
                                local loc = QDB:GetFinisherLocation(qid, anchorPos.mapID, anchorPos.x, anchorPos.y)
                                if loc then
                                    wp = MakeWaypointFromLoc(loc, q.title)
                                    finName = loc.name
                                    if loc.kind == "npc" and loc.name then tNames = { loc.name } end
                                end
                            end
                            if not wp then
                                wp = GetCMapNextWaypoint(qid)
                            end
                            local d = wp and SameContinent(anchorPos, wp) and self:DistanceYards(anchorPos, wp)
                            if d and d <= maxBatchRadius and (not anchorPos.mapID or wp.mapID == anchorPos.mapID or d <= math.min(900, maxBatchRadius)) then
                                seenTurnInQuest[qid] = true
                                readyTurnInSet[qid] = true
                                extraLogCount = extraLogCount + 1
                                local diff, qLvl = QS:GetQuestDifficulty(qid)
                                local synthSeg = {
                                    key = "log:turnin:" .. qid,
                                    kind = "TURNIN",
                                    tag = "turnin",
                                    questId = qid,
                                    text = finName and ("Turn in " .. q.title .. " to " .. finName) or ("Turn in " .. q.title),
                                    actionable = true,
                                    waypoint = wp,
                                }
                                PushReadyTask({
                                    taskKey = synthSeg.key,
                                    phase = "TURNIN",
                                    kind = "TURNIN",
                                    questId = qid,
                                    seg = synthSeg,
                                    segState = {
                                        done = false,
                                        skipped = false,
                                        badge = "READY",
                                        difficulty = diff,
                                        questLevel = qLvl or q.level,
                                    },
                                    wp = wp,
                                    targetNames = tNames,
                                    isExtraLog = true,
                                })
                            end
                        end
                    end
                else
                    local alreadyWhole = seenObjKey[qid .. ":0"]
                    local handled = seenObjQuest[qid] == true
                    -- 3c. Also check later complete steps of active guide for unrouted sub-objectives!
                    local laterList = not alreadyWhole and normGuide.completeStepsByQuest and normGuide.completeStepsByQuest[qid]
                    if laterList then
                        for li = 1, #laterList do
                            local laterIdx = laterList[li]
                            local st = steps[laterIdx]
                            local ss = stepStates[laterIdx]
                            if st and ss and ss.status == "ACTIVE" then
                                for eIdx = 1, #st.segments do
                                    local seg = st.segments[eIdx]
                                    local segState = ss.segStates and ss.segStates[eIdx]
                                    if seg.kind == "OBJECTIVE" and seg.questId == qid and segState and not segState.done and not segState.skipped then
                                        local oKey = qid .. ":" .. tostring(seg.objIndex or 0)
                                        local wantSub = ((seg.objIndex or 0) == 0 and not seenObjQuest[qid])
                                            or ((seg.objIndex or 0) > 0 and not seenObjKey[oKey])
                                        if wantSub then
                                            local wp = ResolveSegmentWP(seg, st)
                                            local d = wp and SameContinent(anchorPos, wp) and self:DistanceYards(anchorPos, wp)
                                            if d and d <= maxBatchRadius and (not anchorPos.mapID or wp.mapID == anchorPos.mapID or d <= math.min(1000, maxBatchRadius)) then
                                                seenObjQuest[qid] = true
                                                seenObjKey[oKey] = true
                                                readyObjSet[qid] = true
                                                PushReadyTask({
                                                    taskKey = seg.key,
                                                    phase = "OBJECTIVE",
                                                    kind = "OBJECTIVE",
                                                    questId = qid,
                                                    seg = seg,
                                                    segState = segState,
                                                    sourceStep = st,
                                                    stepIndex = laterIdx,
                                                    segIndex = eIdx,
                                                    wp = wp,
                                                })
                                                handled = true
                                            end
                                        end
                                    end
                                end
                            end
                        end
                    end

                    if not seenObjQuest[qid] and not handled and not (QDB and QDB:IsDungeonQuest(qid)) then
                            local logObjs = QS:GetObjectives(qid)
                            local dbLocs = (QDB and QDB:IsAvailable()) and QDB:GetObjectiveLocations(qid, anchorPos.mapID, anchorPos.x, anchorPos.y) or nil
                            local addedForQuest = false
                            local diff, qLvl = QS:GetQuestDifficulty(qid)

                            if dbLocs and #dbLocs > 0 then
                                for oIdx = 1, #dbLocs do
                                    local loc = dbLocs[oIdx]
                                    -- Match to WoW log objective to skip already-finished sub-objectives
                                    local matchedLog = nil
                                    local matchedIndex = 0
                                    if logObjs then
                                        local needle = (loc.text or loc.targetName or ""):lower()
                                        if needle ~= "" then
                                            for li = 1, #logObjs do
                                                local lt = (RA:SafeStr(logObjs[li].text) or ""):lower()
                                                if lt ~= "" and (lt:find(needle, 1, true) or needle:find(lt:gsub(":?%s*%d+/%d+.*$", ""), 1, true)) then
                                                    matchedLog = logObjs[li]
                                                    matchedIndex = li
                                                    break
                                                end
                                            end
                                        end
                                        if not matchedLog and logObjs[oIdx] then
                                            matchedLog = logObjs[oIdx]
                                            matchedIndex = oIdx
                                        end
                                    end

                                    local finished = matchedLog and (matchedLog.finished == true)
                                    if not finished then
                                        local wp = MakeWaypointFromLoc(loc, q.title)
                                        local d = wp and SameContinent(anchorPos, wp) and self:DistanceYards(anchorPos, wp)
                                        if d and d <= maxBatchRadius and (not anchorPos.mapID or wp.mapID == anchorPos.mapID or d <= math.min(900, maxBatchRadius)) then
                                            local _, cur, req, objText = QS:GetObjectiveStatus(qid, matchedIndex, nil)
                                            local pText = (req and req > 1) and string.format("%d/%d", cur or 0, req) or (req == 1 and "0/1" or nil)
                                            local desc = objText or loc.text or q.title
                                            local synthSeg = {
                                                key = "log:obj:" .. qid .. ":" .. oIdx,
                                                kind = "OBJECTIVE",
                                                tag = "complete",
                                                questId = qid,
                                                objIndex = matchedIndex,
                                                text = desc,
                                                actionable = true,
                                                waypoint = wp,
                                            }
                                            PushReadyTask({
                                                taskKey = synthSeg.key,
                                                phase = "OBJECTIVE",
                                                kind = "OBJECTIVE",
                                                questId = qid,
                                                seg = synthSeg,
                                                segState = {
                                                    done = false,
                                                    skipped = false,
                                                    cur = cur,
                                                    req = req,
                                                    progressText = pText,
                                                    objText = objText,
                                                    difficulty = diff,
                                                    questLevel = qLvl or q.level,
                                                },
                                                wp = wp,
                                                targetNames = loc.targetName and { loc.targetName } or nil,
                                                isExtraLog = true,
                                            })
                                            addedForQuest = true
                                        end
                                    end
                                end
                            end

                            if not addedForQuest then
                                local wp, tNames = FindLocationInOtherGuides(qid, false)
                                if not wp then wp = GetCMapNextWaypoint(qid) end
                                local d = wp and SameContinent(anchorPos, wp) and self:DistanceYards(anchorPos, wp)
                                if d and d <= maxBatchRadius and (not anchorPos.mapID or wp.mapID == anchorPos.mapID or d <= math.min(900, maxBatchRadius)) then
                                    local _, cur, req = QS:GetObjectiveStatus(qid, 0, nil)
                                    local pText = (req and req > 1) and string.format("%d/%d", cur or 0, req) or nil
                                    local synthSeg = {
                                        key = "log:obj:" .. qid .. ":0",
                                        kind = "OBJECTIVE",
                                        tag = "complete",
                                        questId = qid,
                                        objIndex = 0,
                                        text = "Complete " .. q.title,
                                        actionable = true,
                                        waypoint = wp,
                                    }
                                    PushReadyTask({
                                        taskKey = synthSeg.key,
                                        phase = "OBJECTIVE",
                                        kind = "OBJECTIVE",
                                        questId = qid,
                                        seg = synthSeg,
                                        segState = {
                                            done = false,
                                            skipped = false,
                                            cur = cur,
                                            req = req,
                                            progressText = pText,
                                            difficulty = diff,
                                            questLevel = qLvl or q.level,
                                        },
                                        wp = wp,
                                        targetNames = tNames,
                                        isExtraLog = true,
                                    })
                                    addedForQuest = true
                                end
                            end

                            if addedForQuest then
                                seenObjQuest[qid] = true
                                readyObjSet[qid] = true
                                extraLogCount = extraLogCount + 1
                                -- Record return hub anchor hint if in zone
                                if QDB and QDB:IsAvailable() then
                                    local floc = QDB:GetFinisherLocation(qid, anchorPos.mapID, anchorPos.x, anchorPos.y)
                                    local fwp = floc and MakeWaypointFromLoc(floc)
                                    local fd = fwp and self:DistanceYards(anchorPos, fwp)
                                    if fd and fd <= maxBatchRadius then
                                        pendingTurnInAnchors[#pendingTurnInAnchors + 1] = fwp
                                    end
                                end
                            end
                    end
                end
            end
        end
    end

    -- 4. Apply clean fallback when no local quest tasks are ready
    if #readyTasks == 0 then
        if #frontierBarrierTasks > 0 then
            readyTasks = frontierBarrierTasks
        elseif #deferredFallback > 0 then
            readyTasks = deferredFallback
        elseif #frontierFallback > 0 then
            readyTasks = frontierFallback
        else
            return empty
        end
    end

    -- 5-9. Cluster into stops, run 3-stage TSP ordering, apply hysteresis & build previews
    return OrderAndFinalizeStops(self, readyTasks, queuedCandidates, pendingTurnInAnchors, playerPos, frontierWP, cfg, reason, extraLogCount, fIdx, nil)
end
