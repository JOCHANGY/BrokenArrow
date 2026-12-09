local _, RA = ...

RA.RouteOptimizer = {}
local RO = RA.RouteOptimizer

local mapSizeCache = {}
local deferredTasks = {} -- [taskKey] = true (session-only user defers)
local lastPrimaryStopKey = nil
local lastCalcPos = nil
local lastBindName = nil
local lastBindPos = nil
local zoneBarriers = {} -- [mapID] = { { ax, ay, bx, by, gates = { wp, ... } }, ... }

local bitlib = _G.bit or _G.bit32
local band = bitlib and bitlib.band or nil
local bor = bitlib and bitlib.bor or nil
local dpState = {
    cost = {},
    prev = {},
    stamp = {},
    runId = 0,
    bit = {},
    tmp = {},
    blk = {},
}
for i = 1, 24 do
    dpState.bit[i] = 2 ^ (i - 1)
end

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

local function RawDistanceYards(a, b)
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

local function SegmentsIntersect(ax, ay, bx, by, cx, cy, dx, dy)
    local function Orient(px, py, qx, qy, rx, ry)
        return (qx - px) * (ry - py) - (qy - py) * (rx - px)
    end
    local eps = 1e-6
    local o1 = Orient(ax, ay, bx, by, cx, cy)
    local o2 = Orient(ax, ay, bx, by, dx, dy)
    local o3 = Orient(cx, cy, dx, dy, ax, ay)
    local o4 = Orient(cx, cy, dx, dy, bx, by)
    return ((o1 > eps and o2 < -eps) or (o1 < -eps and o2 > eps))
        and ((o3 > eps and o4 < -eps) or (o3 < -eps and o4 > eps))
end

local function ApplyBarrierDetour(a, b, baseDist)
    local barriers = a.mapID and b.mapID and a.mapID == b.mapID and zoneBarriers[a.mapID]
    if not barriers or not (a.x and a.y and b.x and b.y) then
        return baseDist
    end
    local effective = baseDist
    for i = 1, #barriers do
        local bar = barriers[i]
        if #bar.gates > 0 and SegmentsIntersect(a.x, a.y, b.x, b.y, bar.ax, bar.ay, bar.bx, bar.by) then
            local bestGateDist = nil
            for g = 1, #bar.gates do
                local gate = bar.gates[g]
                local d1 = RawDistanceYards(a, gate)
                local d2 = RawDistanceYards(gate, b)
                if d1 and d2 then
                    local total = d1 + d2
                    if not bestGateDist or total < bestGateDist then
                        bestGateDist = total
                    end
                end
            end
            if bestGateDist and bestGateDist > effective then
                effective = bestGateDist
            end
        end
    end
    return effective
end

-- Public hook to register impassable 2D terrain walls (rivers, canyons, cliffs) in 0-100 zone coords.
-- Intentionally populated via API rather than hardcoded assumptions for custom WoW Forever maps.
function RO:RegisterZoneBarrier(mapID, ax, ay, bx, by, gates)
    mapID = tonumber(mapID)
    if not mapID or not (ax and ay and bx and by) or type(gates) ~= "table" or #gates == 0 then
        return false
    end
    local normGates = {}
    for i = 1, #gates do
        local g = gates[i]
        local gx = type(g) == "table" and tonumber(g.x or g[1]) or nil
        local gy = type(g) == "table" and tonumber(g.y or g[2]) or nil
        if gx and gy then
            normGates[#normGates + 1] = self:EnsureWorldCoords({ mapID = mapID, x = gx, y = gy })
        end
    end
    if #normGates == 0 then return false end
    local list = zoneBarriers[mapID]
    if not list then
        list = {}
        zoneBarriers[mapID] = list
    end
    list[#list + 1] = {
        ax = tonumber(ax),
        ay = tonumber(ay),
        bx = tonumber(bx),
        by = tonumber(by),
        gates = normGates,
    }
    return true
end

function RO:DistanceYards(a, b)
    local d = RawDistanceYards(a, b)
    if not d then return nil end
    return ApplyBarrierDetour(a, b, d)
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
-- Open-Path TSP / SOP Solver:
--   - Exact Bellman-Held-Karp bitmask DP for m <= 10 (generation-stamped flat 1D tables)
--   - Multi-start Nearest Neighbor + Farthest Insertion + Cheapest Insertion seeds
--   - Asymmetric-safe 2-Opt, O(1)-delta Or-Opt (k = 1..3), and SOP adjacent block swap
--   - Supports fixed startPos, signed soft endPos weight (+ loop return, - hearth sweep),
--     and optional cycle-free precedence bitmasks (predMask[i] = bits required before i)
--------------------------------------------------------------------------------

local function MakeDistFunc(stops)
    local n = #stops
    local cache = {}
    local symmetric = true
    for i = 1, n do
        cache[i] = {}
        for j = 1, n do
            if i == j then
                cache[i][j] = 0
            else
                local d = RO:DistanceYards(stops[i].primaryWaypoint, stops[j].primaryWaypoint)
                local val = d or 99999
                cache[i][j] = val
                if j < i and math.abs(val - cache[j][i]) > 0.01 then
                    symmetric = false
                end
            end
        end
    end
    return cache, symmetric
end

local function ComputePathCost(order, startD, endD, endWeight, mat)
    local n = #order
    if n == 0 then return 0 end
    local cost = startD[order[1]] or 0
    for i = 1, n - 1 do
        cost = cost + mat[order[i]][order[i + 1]]
    end
    if endWeight and endWeight ~= 0 and endD then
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

local function NormalizePrecedence(rawPred, origIndices, m)
    if not rawPred or not band or not bor then
        return nil, nil, false
    end
    local bits = dpState.bit
    local origToNew = {}
    for newIdx = 1, m do
        origToNew[origIndices[newIdx]] = newIdx
    end
    local pred = {}
    local hasPred = false
    for newIdx = 1, m do
        local oldMask = rawPred[origIndices[newIdx]] or 0
        local mapped = 0
        if oldMask ~= 0 then
            for oldP, newP in pairs(origToNew) do
                if oldP >= 1 and oldP <= 24 and newP ~= newIdx and band(oldMask, bits[oldP]) ~= 0 then
                    mapped = bor(mapped, bits[newP])
                end
            end
        end
        pred[newIdx] = mapped
        if mapped ~= 0 then hasPred = true end
    end
    if not hasPred then
        return nil, nil, false
    end
    -- Transitive closure (Floyd-Warshall over bitmasks)
    for k = 1, m do
        local bk = bits[k]
        local pk = pred[k]
        if pk ~= 0 then
            for i = 1, m do
                if band(pred[i], bk) ~= 0 then
                    pred[i] = bor(pred[i], pk)
                end
            end
        end
    end
    -- Safety guard: drop precedence entirely if caller somehow supplied a cycle
    for i = 1, m do
        if band(pred[i], bits[i]) ~= 0 then
            return nil, nil, false
        end
    end
    local succ = {}
    for i = 1, m do succ[i] = 0 end
    for i = 1, m do
        local pi = pred[i]
        if pi ~= 0 then
            local bi = bits[i]
            for j = 1, m do
                if band(pi, bits[j]) ~= 0 then
                    succ[j] = bor(succ[j], bi)
                end
            end
        end
    end
    return pred, succ, true
end

local function SolveExactOpenSOP(m, mat, startD, endD, endWeight, pred)
    if not band or m < 2 or m > 10 then return nil end
    local bits = dpState.bit
    local dpCost = dpState.cost
    local dpPrev = dpState.prev
    local dpStamp = dpState.stamp
    local runId = dpState.runId + 1
    if runId > 1000000000 then
        wipe(dpStamp)
        runId = 1
    end
    dpState.runId = runId

    for i = 1, m do
        if not pred or pred[i] == 0 then
            local idx = bits[i] * m + i
            dpCost[idx] = startD[i]
            dpPrev[idx] = 0
            dpStamp[idx] = runId
        end
    end

    local fullMask = (2 ^ m) - 1
    for mask = 1, fullMask - 1 do
        local base = mask * m
        local anyValid = false
        for last = 1, m do
            if dpStamp[base + last] == runId then
                anyValid = true
                break
            end
        end
        if anyValid then
            for nxt = 1, m do
                local bn = bits[nxt]
                if band(mask, bn) == 0 and (not pred or band(mask, pred[nxt]) == pred[nxt]) then
                    local bestC, bestLast = nil, nil
                    for last = 1, m do
                        local lIdx = base + last
                        if dpStamp[lIdx] == runId then
                            local c = dpCost[lIdx] + mat[last][nxt]
                            if not bestC or c < bestC then
                                bestC = c
                                bestLast = last
                            end
                        end
                    end
                    if bestLast then
                        local nIdx = (mask + bn) * m + nxt
                        dpCost[nIdx] = bestC
                        dpPrev[nIdx] = bestLast
                        dpStamp[nIdx] = runId
                    end
                end
            end
        end
    end

    local fullBase = fullMask * m
    local bestTotal, bestEnd = nil, nil
    local hasEnd = endD and endWeight ~= 0
    for last = 1, m do
        local idx = fullBase + last
        if dpStamp[idx] == runId then
            local c = dpCost[idx] + (hasEnd and endD[last] * endWeight or 0)
            if not bestTotal or c < bestTotal then
                bestTotal = c
                bestEnd = last
            end
        end
    end
    if not bestEnd then return nil end

    local order = {}
    local curMask = fullMask
    local cur = bestEnd
    for pos = m, 1, -1 do
        order[pos] = cur
        local prev = dpPrev[curMask * m + cur]
        curMask = curMask - bits[cur]
        cur = prev
    end
    return order
end

local function FeasibleInsertRange(order, len, predNode, succNode, hasPred)
    local lo, hi = 1, len + 1
    if not hasPred then return lo, hi end
    local bits = dpState.bit
    if predNode ~= 0 then
        for p = 1, len do
            if band(predNode, bits[order[p]]) ~= 0 then
                lo = p + 1
            end
        end
    end
    if succNode ~= 0 then
        for p = 1, len do
            if band(succNode, bits[order[p]]) ~= 0 then
                hi = p
                break
            end
        end
    end
    return lo, hi
end

local function InsertDelta(order, len, node, pos, mat, startD, endD, endWeight)
    local hasEnd = endD and endWeight ~= 0
    if len == 0 then
        return startD[node] + (hasEnd and endD[node] * endWeight or 0)
    end
    local prevC
    if pos == 1 then
        prevC = startD[order[1]]
    elseif pos <= len then
        prevC = mat[order[pos - 1]][order[pos]]
    else
        prevC = hasEnd and endD[order[len]] * endWeight or 0
    end
    local addL = (pos == 1) and startD[node] or mat[order[pos - 1]][node]
    local addR = (pos <= len) and mat[node][order[pos]] or (hasEnd and endD[node] * endWeight or 0)
    return addL + addR - prevC
end

local function BuildInsertionSeed(mode, m, mat, startD, endD, endWeight, pred, succ, hasPred)
    local order = {}
    local used = {}
    local len = 0

    for _ = 1, m do
        local pickNode, pickPos, pickMetric = nil, nil, nil
        if mode == "farthest" then
            local farNode, farDist = nil, nil
            for j = 1, m do
                if not used[j] then
                    local lo, hi = FeasibleInsertRange(order, len, hasPred and pred[j] or 0, hasPred and succ[j] or 0, hasPred)
                    if lo <= hi then
                        local dMin = startD[j]
                        for p = 1, len do
                            local d = math.min(mat[order[p]][j], mat[j][order[p]])
                            if d < dMin then dMin = d end
                        end
                        if not farDist or dMin > farDist then
                            farDist = dMin
                            farNode = j
                        end
                    end
                end
            end
            if not farNode then return nil end
            local lo, hi = FeasibleInsertRange(order, len, hasPred and pred[farNode] or 0, hasPred and succ[farNode] or 0, hasPred)
            local bestP, bestD = lo, nil
            for pos = lo, hi do
                local delta = InsertDelta(order, len, farNode, pos, mat, startD, endD, endWeight)
                if not bestD or delta < bestD then
                    bestD = delta
                    bestP = pos
                end
            end
            pickNode, pickPos = farNode, bestP
        else
            for j = 1, m do
                if not used[j] then
                    local lo, hi = FeasibleInsertRange(order, len, hasPred and pred[j] or 0, hasPred and succ[j] or 0, hasPred)
                    if lo <= hi then
                        for pos = lo, hi do
                            local delta = InsertDelta(order, len, j, pos, mat, startD, endD, endWeight)
                            if not pickMetric or delta < pickMetric then
                                pickMetric = delta
                                pickNode = j
                                pickPos = pos
                            end
                        end
                    end
                end
            end
        end
        if not pickNode then return nil end
        table.insert(order, pickPos, pickNode)
        used[pickNode] = true
        len = len + 1
    end
    return order
end

local function ApplyOrOptMove(order, m, i, k, gap, reverseBlock)
    local blk = dpState.blk
    local tmp = dpState.tmp
    if reverseBlock then
        for t = 1, k do
            blk[t] = order[i + k - t]
        end
    else
        for t = 1, k do
            blk[t] = order[i + t - 1]
        end
    end
    local w = 0
    local r = 0
    for idx = 1, m do
        if idx < i or idx >= i + k then
            r = r + 1
            if r == gap then
                for t = 1, k do
                    w = w + 1
                    tmp[w] = blk[t]
                end
            end
            w = w + 1
            tmp[w] = order[idx]
        end
    end
    if gap > r then
        for t = 1, k do
            w = w + 1
            tmp[w] = blk[t]
        end
    end
    for idx = 1, m do
        order[idx] = tmp[idx]
    end
end

local function RunOrOpt(order, m, mat, startD, endD, endWeight, pred, succ, hasPred, symmetric)
    local bits = dpState.bit
    local hasEnd = endD and endWeight ~= 0
    local improved = true
    local iter = 0
    while improved and iter < 12 do
        improved = false
        iter = iter + 1
        local maxK = math.min(3, m - 1)
        for k = 1, maxK do
            local remLen = m - k
            for i = 1, remLen + 1 do
                local first = order[i]
                local last = order[i + k - 1]
                local a = (i > 1) and order[i - 1] or nil
                local b = (i + k <= m) and order[i + k] or nil
                local oldOut = (a and mat[a][first] or startD[first])
                    + (b and mat[last][b] or (hasEnd and endD[last] * endWeight or 0))
                local newBridge = (a and b and mat[a][b])
                    or (not a and b and startD[b])
                    or (a and not b and (hasEnd and endD[a] * endWeight or 0))
                    or 0
                local remDelta = newBridge - oldOut

                local lo, hi = 1, remLen + 1
                if hasPred then
                    local bPred, bSucc = 0, 0
                    for t = i, i + k - 1 do
                        local nd = order[t]
                        bPred = bor(bPred, pred[nd])
                        bSucc = bor(bSucc, succ[nd])
                    end
                    if bPred ~= 0 then
                        for r = 1, remLen do
                            local origR = (r < i) and r or (r + k)
                            if band(bPred, bits[order[origR]]) ~= 0 then
                                lo = r + 1
                            end
                        end
                    end
                    if bSucc ~= 0 then
                        for r = 1, remLen do
                            local origR = (r < i) and r or (r + k)
                            if band(bSucc, bits[order[origR]]) ~= 0 then
                                hi = r
                                break
                            end
                        end
                    end
                end

                local bestDelta, bestG, bestRev = -0.5, nil, false
                local canRev = (k >= 2 and not hasPred and symmetric)
                for g = lo, hi do
                    local leftIdx = (g > 1) and (((g - 1) < i) and (g - 1) or (g - 1 + k)) or nil
                    local rightIdx = (g <= remLen) and ((g < i) and g or (g + k)) or nil
                    local leftN = leftIdx and order[leftIdx] or nil
                    local rightN = rightIdx and order[rightIdx] or nil
                    local cutCost = (leftN and rightN and mat[leftN][rightN])
                        or (not leftN and rightN and startD[rightN])
                        or (leftN and not rightN and (hasEnd and endD[leftN] * endWeight or 0))
                        or 0
                    if g ~= i then
                        local dFwd = remDelta
                            + (leftN and mat[leftN][first] or startD[first])
                            + (rightN and mat[last][rightN] or (hasEnd and endD[last] * endWeight or 0))
                            - cutCost
                        if dFwd < bestDelta then
                            bestDelta = dFwd
                            bestG = g
                            bestRev = false
                        end
                    end
                    if canRev then
                        local dRev = remDelta
                            + (leftN and mat[leftN][last] or startD[last])
                            + (rightN and mat[first][rightN] or (hasEnd and endD[first] * endWeight or 0))
                            - cutCost
                        if dRev < bestDelta then
                            bestDelta = dRev
                            bestG = g
                            bestRev = true
                        end
                    end
                end
                if bestG then
                    ApplyOrOptMove(order, m, i, k, bestG, bestRev)
                    improved = true
                    break
                end
            end
            if improved then break end
        end
    end
end

local function RunSOPBlockSwap(order, m, mat, startD, endD, endWeight, pred, hasPred)
    local bits = dpState.bit
    local tmp = dpState.tmp
    local hasEnd = endD and endWeight ~= 0
    local improved = true
    local iter = 0
    while improved and iter < 12 do
        improved = false
        iter = iter + 1
        for i = 1, m - 1 do
            local prevN = (i > 1) and order[i - 1] or nil
            local a1 = order[i]
            local maskA = 0
            for j = i, m - 1 do
                local a2 = order[j]
                if hasPred then maskA = bor(maskA, bits[a2]) end
                local b1 = order[j + 1]
                for k = j + 1, m do
                    local b2 = order[k]
                    if hasPred and band(pred[b2], maskA) ~= 0 then
                        break
                    end
                    local nextN = (k < m) and order[k + 1] or nil
                    local before = (prevN and mat[prevN][a1] or startD[a1])
                        + mat[a2][b1]
                        + (nextN and mat[b2][nextN] or (hasEnd and endD[b2] * endWeight or 0))
                    local after = (prevN and mat[prevN][b1] or startD[b1])
                        + mat[b2][a1]
                        + (nextN and mat[a2][nextN] or (hasEnd and endD[a2] * endWeight or 0))
                    if after + 0.5 < before then
                        local w = 0
                        for t = j + 1, k do w = w + 1; tmp[w] = order[t] end
                        for t = i, j do w = w + 1; tmp[w] = order[t] end
                        for t = 1, w do order[i + t - 1] = tmp[t] end
                        improved = true
                        break
                    end
                end
                if improved then break end
            end
            if improved then break end
        end
    end
end

function RO:SolveOpenTSP(stops, startPos, endPos, endWeight, preferTurnInTie, predMask)
    local n = #stops
    if n <= 1 then return stops end

    -- Separate stops without waypoints (append at end in deterministic step order)
    local withWP, origIndices, withoutWP = {}, {}, {}
    for i = 1, n do
        if stops[i].primaryWaypoint then
            local idx = #withWP + 1
            withWP[idx] = stops[i]
            origIndices[idx] = i
        else
            withoutWP[#withoutWP + 1] = stops[i]
        end
    end

    local m = #withWP
    if m <= 1 then
        for i = 1, #withoutWP do withWP[#withWP + 1] = withoutWP[i] end
        return withWP
    end

    -- Bound solver size for guaranteed sub-millisecond performance, keeping closest stops first
    local SOLVER_LIMIT = 24
    local tail = {}
    if m > SOLVER_LIMIT then
        local entries = {}
        for i = 1, m do
            local d0 = startPos and (self:DistanceYards(startPos, withWP[i].primaryWaypoint) or 99999) or i
            entries[i] = { stop = withWP[i], orig = origIndices[i], dist = d0 }
        end
        table.sort(entries, function(a, b)
            if a.dist ~= b.dist then return a.dist < b.dist end
            return a.orig < b.orig
        end)
        withWP, origIndices = {}, {}
        for i = 1, SOLVER_LIMIT do
            withWP[i] = entries[i].stop
            origIndices[i] = entries[i].orig
        end
        for i = SOLVER_LIMIT + 1, m do
            tail[#tail + 1] = entries[i].stop
        end
        m = SOLVER_LIMIT
    end

    local mat, symmetric = MakeDistFunc(withWP)
    local startD = {}
    local endD = endPos and {} or nil
    endWeight = (endPos and endWeight and endWeight ~= 0) and endWeight or 0
    local hasEnd = endD and endWeight ~= 0

    for i = 1, m do
        local wp = withWP[i].primaryWaypoint
        startD[i] = startPos and (self:DistanceYards(startPos, wp) or 99999) or 0
        if endD then
            endD[i] = self:DistanceYards(wp, endPos) or 0
        end
    end

    local pred, succ, hasPred = NormalizePrecedence(predMask, origIndices, m)
    local routingCfg = RA.db and RA.db.profile and RA.db.profile.routing
    local useExact = (not routingCfg) or (routingCfg.useExactSmallDP ~= false)

    local bestOrder = nil
    if useExact and m <= 10 then
        bestOrder = SolveExactOpenSOP(m, mat, startD, endD, endWeight, pred)
    end

    if not bestOrder then
        local bits = dpState.bit
        local startCandidates = {}
        for i = 1, m do
            if not hasPred or pred[i] == 0 then
                startCandidates[#startCandidates + 1] = i
            end
        end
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

        local seeds = {}
        local numStarts = math.min(#startCandidates, 5)
        for s = 1, numStarts do
            local first = startCandidates[s]
            local used = { [first] = true }
            local visitedMask = hasPred and bits[first] or 0
            local order = { first }
            local cur = first
            local valid = true

            for _ = 2, m do
                local bestNext, bestScore = nil, nil
                for j = 1, m do
                    if not used[j] and (not hasPred or band(visitedMask, pred[j]) == pred[j]) then
                        local score = mat[cur][j]
                        -- Positive endWeight saves end-adjacent stops for last; negative pulls them earlier (outward hearth sweep)
                        if hasEnd and #order < m - 1 then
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
                if not bestNext then valid = false; break end
                used[bestNext] = true
                if hasPred then visitedMask = bor(visitedMask, bits[bestNext]) end
                order[#order + 1] = bestNext
                cur = bestNext
            end
            if valid then seeds[#seeds + 1] = order end
        end

        local farSeed = BuildInsertionSeed("farthest", m, mat, startD, endD, endWeight, pred, succ, hasPred)
        if farSeed then seeds[#seeds + 1] = farSeed end
        local cheapSeed = BuildInsertionSeed("cheapest", m, mat, startD, endD, endWeight, pred, succ, hasPred)
        if cheapSeed then seeds[#seeds + 1] = cheapSeed end

        local bestCost = nil
        for s = 1, #seeds do
            local order = seeds[s]

            -- Asymmetric-safe 2-Opt local refinement (only when unconstrained by precedence)
            if not hasPred then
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
                                + (nextNode and mat[order[k]][nextNode] or (hasEnd and endD[order[k]] * endWeight or 0))
                            local dAfter = (prevNode and mat[prevNode][order[k]] or startD[order[k]])
                                + (nextNode and mat[order[i]][nextNode] or (hasEnd and endD[order[i]] * endWeight or 0))
                            if not symmetric then
                                for t = i, k - 1 do
                                    dBefore = dBefore + mat[order[t]][order[t + 1]]
                                    dAfter = dAfter + mat[order[t + 1]][order[t]]
                                end
                            end
                            if dAfter + 0.5 < dBefore then
                                ReverseRange(order, i, k)
                                improved = true
                            end
                        end
                    end
                end
            end

            -- O(1)-delta Or-Opt (block lengths 1, 2, 3), precedence-safe
            RunOrOpt(order, m, mat, startD, endD, endWeight, pred, succ, hasPred, symmetric)

            -- Adjacent contiguous block exchange (SOP-3-exchange without reversing interiors)
            RunSOPBlockSwap(order, m, mat, startD, endD, endWeight, pred, hasPred)

            local cost = ComputePathCost(order, startD, endD, endWeight, mat)
            if not bestCost or cost + 0.5 < bestCost then
                bestCost = cost
                bestOrder = order
            end
        end
    end

    if not bestOrder then
        bestOrder = {}
        for i = 1, m do bestOrder[i] = i end
    end

    -- Tie-break adjacent co-located hub stops: TURNIN before ACCEPT within 15 yd (respecting precedence)
    if preferTurnInTie then
        local bits = dpState.bit
        for i = 1, m - 1 do
            local ia, ib = bestOrder[i], bestOrder[i + 1]
            local a, b = withWP[ia], withWP[ib]
            local blocked = hasPred and band(pred[ib], bits[ia]) ~= 0
            if not blocked and a.stopPhase == "ACCEPT" and b.stopPhase == "TURNIN" and mat[ia][ib] <= 15 then
                bestOrder[i], bestOrder[i + 1] = ib, ia
            end
        end
    end

    local result = {}
    for i = 1, m do
        result[i] = withWP[bestOrder[i]]
    end
    -- Chain overflow tail beyond SOLVER_LIMIT greedily via nearest neighbor from the last solved stop
    if #tail > 1 then
        local curWP = result[m] and result[m].primaryWaypoint or startPos
        local usedTail = {}
        for _ = 1, #tail do
            local pickIdx, pickDist = nil, nil
            for ti = 1, #tail do
                if not usedTail[ti] then
                    local d = (curWP and self:DistanceYards(curWP, tail[ti].primaryWaypoint)) or 99999
                    if not pickDist or d < pickDist then
                        pickDist = d
                        pickIdx = ti
                    end
                end
            end
            usedTail[pickIdx] = true
            result[#result + 1] = tail[pickIdx]
            curWP = tail[pickIdx].primaryWaypoint or curWP
        end
    elseif #tail == 1 then
        result[#result + 1] = tail[1]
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
            gtspRelocated = t.gtspRelocated == true,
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

    stopObj._tasks = tasks
    stopObj._state = stopState
    return stopObj
end

local function RecomputeClusterCentroid(tasks)
    local pts = {}
    for i = 1, #tasks do
        if tasks[i].wp then pts[#pts + 1] = tasks[i].wp end
    end
    return #pts > 0 and ComputeCentroid(pts) or nil
end

local function ClusterTasks(tasks, cfg, isPreview, playerPos)
    local hubRadius = cfg.clusterRadius or 55
    local fieldRadius = cfg.objectiveClusterRadius or 100
    local clusters = {}

    for i = 1, #tasks do
        local t = tasks[i]
        clusters[i] = {
            bucket = ClusterBucket(t),
            centroid = t.wp,
            sortKey = t.taskKey or tostring(i),
            tasks = { t },
        }
    end

    -- Deterministic agglomerative closest-pair merging with running centroids & diameter guard
    while #clusters > 1 do
        local bestA, bestB, bestDist, bestKeyA, bestKeyB = nil, nil, nil, nil, nil
        for i = 1, #clusters - 1 do
            local ca = clusters[i]
            if ca.centroid and (ca.bucket == "HUB" or ca.bucket == "FIELD") then
                local radius = (ca.bucket == "FIELD") and fieldRadius or hubRadius
                local maxDiam = radius * 1.45
                for j = i + 1, #clusters do
                    local cb = clusters[j]
                    if cb.bucket == ca.bucket and cb.centroid then
                        local sameMap = (ca.centroid.mapID == cb.centroid.mapID)
                        local d = RO:DistanceYards(ca.centroid, cb.centroid)
                        if d and d <= radius and (sameMap or d <= radius * 0.75) then
                            local fits = true
                            for mi = 1, #ca.tasks do
                                local wpa = ca.tasks[mi].wp
                                for mj = 1, #cb.tasks do
                                    local md = RO:DistanceYards(wpa, cb.tasks[mj].wp)
                                    if not md or md > maxDiam then
                                        fits = false
                                        break
                                    end
                                end
                                if not fits then break end
                            end
                            if fits then
                                local ka = (ca.sortKey <= cb.sortKey) and ca.sortKey or cb.sortKey
                                local kb = (ca.sortKey <= cb.sortKey) and cb.sortKey or ca.sortKey
                                local better = (not bestDist)
                                    or (d + 0.01 < bestDist)
                                    or (math.abs(d - bestDist) <= 0.01 and (ka < bestKeyA or (ka == bestKeyA and kb < bestKeyB)))
                                if better then
                                    bestA, bestB = i, j
                                    bestDist = d
                                    bestKeyA, bestKeyB = ka, kb
                                end
                            end
                        end
                    end
                end
            end
        end
        if not bestA then break end
        local ca = clusters[bestA]
        local cb = clusters[bestB]
        for k = 1, #cb.tasks do
            ca.tasks[#ca.tasks + 1] = cb.tasks[k]
        end
        ca.centroid = RecomputeClusterCentroid(ca.tasks)
        if cb.sortKey < ca.sortKey then
            ca.sortKey = cb.sortKey
        end
        table.remove(clusters, bestB)
    end

    local stops = {}
    for i = 1, #clusters do
        stops[i] = CreateStopObject(clusters[i].tasks, isPreview, playerPos)
    end
    return stops
end

--------------------------------------------------------------------------------
-- GTSP multi-spawn selection, SOP precedence, Hearthstone & quest-log pressure
--------------------------------------------------------------------------------

local function AttachObjectiveCandidates(task, preferMapID, objIndex)
    local cfg = RA.db and RA.db.profile and RA.db.profile.routing
    if cfg and cfg.multiSpawnGTSP == false then return task end
    if not task or task.phase ~= "OBJECTIVE" or not task.questId then return task end
    if task.sourceStep and task.sourceStep.isLoop then return task end
    local QDB = RA.QuestDBBridge
    if not QDB or not QDB:IsAvailable() or not QDB.GetObjectiveCandidateClusters then return task end

    local mapPref = (task.wp and task.wp.mapID) or preferMapID
    local entries = QDB:GetObjectiveCandidateClusters(task.questId, mapPref, 5)
    if not entries or #entries == 0 then return task end

    local chosen = nil
    if objIndex and objIndex > 0 and entries[objIndex] then
        chosen = entries[objIndex]
    elseif #entries == 1 then
        chosen = entries[1]
    else
        local needle = ((task.seg and task.seg.text) or (task.targetNames and task.targetNames[1]) or ""):lower()
        if needle ~= "" then
            for i = 1, #entries do
                local et = (entries[i].text or entries[i].targetName or ""):lower()
                if et ~= "" and (needle:find(et, 1, true) or et:find(needle, 1, true)) then
                    chosen = entries[i]
                    break
                end
            end
        end
    end
    if not chosen then return task end

    if type(chosen.npcIds) == "table" and next(chosen.npcIds) ~= nil then
        task.mobIds = chosen.npcIds
    end
    local candidates = {}
    if task.wp then
        task.origWP = task.wp
        candidates[1] = { wp = task.wp, count = 1, isOriginal = true }
    end
    local titleHint = (task.seg and task.seg.text) or nil
    for i = 1, #(chosen.clusters or {}) do
        local cl = chosen.clusters[i]
        local cwp = MakeWaypointFromLoc(cl, titleHint)
        if cwp and (not task.wp or SameContinent(task.wp, cwp)) then
            local merged = false
            for j = 1, #candidates do
                local d = RO:DistanceYards(candidates[j].wp, cwp)
                if d and d <= 25 then
                    candidates[j].count = math.max(candidates[j].count or 1, cl.count or 1)
                    merged = true
                    break
                end
            end
            if not merged then
                candidates[#candidates + 1] = { wp = cwp, count = cl.count or 1, isOriginal = false }
            end
        end
    end
    if #candidates >= 2 then
        task.candidateWPs = candidates
    end
    return task
end

local function SharesMobIds(a, b)
    if not (a.mobIds and b.mobIds) then return false end
    for id in pairs(a.mobIds) do
        if b.mobIds[id] then return true end
    end
    return false
end

local function SetTaskWaypoint(task, cand)
    task.wp = cand.wp
    if (task.isExtraLog or task.isDynamicZone) and task.seg then
        task.seg.waypoint = cand.wp
    end
    local moved = task.origWP and (RO:DistanceYards(task.origWP, cand.wp) or 0) or 999
    task.gtspRelocated = (not cand.isOriginal) and (moved >= 45)
end

local function SnapOverlappingObjectives(tasks, fieldRadius)
    local multi = {}
    for i = 1, #tasks do
        local t = tasks[i]
        if t.phase == "OBJECTIVE" and t.candidateWPs and #t.candidateWPs >= 2 then
            multi[#multi + 1] = t
        end
    end
    if #multi < 2 then return end

    local pairsList = {}
    for i = 1, #multi - 1 do
        local ti = multi[i]
        for j = i + 1, #multi do
            local tj = multi[j]
            if ti.questId ~= tj.questId then
                local shared = SharesMobIds(ti, tj)
                local bestScore, bestCI, bestCJ = nil, nil, nil
                for ciIdx = 1, #ti.candidateWPs do
                    local ci = ti.candidateWPs[ciIdx]
                    local bi = math.min(20, ((ci.count or 1) - 1) * 3) + (ci.isOriginal and 18 or 0)
                    for cjIdx = 1, #tj.candidateWPs do
                        local cj = tj.candidateWPs[cjIdx]
                        local d = RO:DistanceYards(ci.wp, cj.wp)
                        if d and d <= fieldRadius then
                            local bj = math.min(20, ((cj.count or 1) - 1) * 3) + (cj.isOriginal and 18 or 0)
                            local score = d - (shared and 60 or 0) - bi - bj
                            if not bestScore or score < bestScore then
                                bestScore = score
                                bestCI = ci
                                bestCJ = cj
                            end
                        end
                    end
                end
                if bestCI and bestCJ then
                    pairsList[#pairsList + 1] = {
                        ti = ti,
                        tj = tj,
                        ci = bestCI,
                        cj = bestCJ,
                        score = bestScore,
                        key = (ti.taskKey or "") .. "|" .. (tj.taskKey or ""),
                    }
                end
            end
        end
    end
    table.sort(pairsList, function(a, b)
        if a.score ~= b.score then return a.score < b.score end
        return a.key < b.key
    end)
    local snapped = {}
    for i = 1, #pairsList do
        local p = pairsList[i]
        if not snapped[p.ti] and not snapped[p.tj] then
            SetTaskWaypoint(p.ti, p.ci)
            SetTaskWaypoint(p.tj, p.cj)
            snapped[p.ti] = true
            snapped[p.tj] = true
        end
    end
end

local function BuildFieldPrecedenceMasks(self, fieldStops, queuedCandidates, stage1End)
    local m = #fieldStops
    if m < 2 or m > 24 or not band or not bor then return nil end
    local bits = dpState.bit
    local pred, anc = {}, {}
    for i = 1, m do
        pred[i] = 0
        anc[i] = 0
    end
    local anyEdge = false
    local function AddEdge(u, v)
        if u == v or band(anc[v], bits[u]) ~= 0 then return end
        if band(anc[u], bits[v]) ~= 0 then return end -- preserve acyclicity
        pred[v] = bor(pred[v], bits[u])
        local addBits = bor(anc[u], bits[u])
        for w = 1, m do
            if w == v or band(anc[w], bits[v]) ~= 0 then
                anc[w] = bor(anc[w], addBits)
            end
        end
        anyEdge = true
    end

    local byQuest = {}
    for i = 1, m do
        local tasks = fieldStops[i]._tasks
        if tasks then
            for t = 1, #tasks do
                local task = tasks[t]
                local qid = task.questId
                if qid and (task.phase == "ACCEPT" or task.phase == "OBJECTIVE" or task.phase == "TURNIN") then
                    local rec = byQuest[qid]
                    if not rec then
                        rec = { ACCEPT = {}, OBJECTIVE = {}, TURNIN = {} }
                        byQuest[qid] = rec
                    end
                    rec[task.phase][#rec[task.phase] + 1] = i
                end
            end
        end
    end

    local QDB = RA.QuestDBBridge
    local hasQDB = QDB and QDB:IsAvailable()
    for qid, rec in pairs(byQuest) do
        for _, a in ipairs(rec.ACCEPT) do
            for _, o in ipairs(rec.OBJECTIVE) do AddEdge(a, o) end
            for _, ti in ipairs(rec.TURNIN) do AddEdge(a, ti) end
        end
        for _, o in ipairs(rec.OBJECTIVE) do
            for _, ti in ipairs(rec.TURNIN) do AddEdge(o, ti) end
        end
        if hasQDB and #rec.ACCEPT > 0 then
            local single, group = QDB:GetPreReqs(qid)
            if group then
                for _, pid in ipairs(group) do
                    local prec = byQuest[pid]
                    if prec then
                        for _, u in ipairs(prec.TURNIN) do
                            for _, v in ipairs(rec.ACCEPT) do AddEdge(u, v) end
                        end
                    end
                end
            end
            if single then
                for _, pid in ipairs(single) do
                    local prec = byQuest[pid]
                    if prec then
                        for _, u in ipairs(prec.TURNIN) do
                            for _, v in ipairs(rec.ACCEPT) do AddEdge(u, v) end
                        end
                    end
                end
            end
        end
    end

    -- 1-hop remote pickup foresight: grab an isolated pickup before visiting objectives within 320 yd of its target
    if queuedCandidates and #queuedCandidates > 0 then
        local postObjWPs = {}
        for i = 1, #queuedCandidates do
            local qc = queuedCandidates[i]
            if qc.phase == "OBJECTIVE" and qc.questId and qc.wp and not postObjWPs[qc.questId] then
                postObjWPs[qc.questId] = qc.wp
            end
        end
        for u = 1, m do
            local su = fieldStops[u]
            if su.stopPhase == "ACCEPT" and su.primaryWaypoint and su.questIds then
                local acceptDist = stage1End and self:DistanceYards(stage1End, su.primaryWaypoint) or nil
                for _, qid in ipairs(su.questIds) do
                    local owp = postObjWPs[qid]
                    if owp then
                        for v = 1, m do
                            if u ~= v and fieldStops[v].stopPhase == "OBJECTIVE" and fieldStops[v].primaryWaypoint then
                                local dObj = self:DistanceYards(owp, fieldStops[v].primaryWaypoint)
                                if dObj and dObj <= 320 then
                                    local objDist = stage1End and self:DistanceYards(stage1End, fieldStops[v].primaryWaypoint) or nil
                                    if not (acceptDist and objDist and acceptDist > objDist + 700) then
                                        AddEdge(u, v)
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    return anyEdge and pred or nil
end

local function RefineMultiSpawnStops(self, fieldStops, stage1End, returnAnchor, fieldEndWeight, queuedCandidates, playerPos, cfg)
    if #fieldStops < 1 then return fieldStops end
    local fieldTasks = {}
    local hasMulti = false
    for i = 1, #fieldStops do
        local ts = fieldStops[i]._tasks
        if ts then
            for j = 1, #ts do
                local t = ts[j]
                fieldTasks[#fieldTasks + 1] = t
                if t.candidateWPs and #t.candidateWPs >= 2 then
                    hasMulti = true
                end
            end
        end
    end
    if not hasMulti or #fieldTasks < 2 then return fieldStops end

    local fieldRadius = cfg.objectiveClusterRadius or 100
    for _ = 1, 2 do
        local taskStopPos = {}
        for sIdx = 1, #fieldStops do
            local ts = fieldStops[sIdx]._tasks
            if ts then
                for j = 1, #ts do taskStopPos[ts[j]] = sIdx end
            end
        end
        local anyChanged = false
        for ti = 1, #fieldTasks do
            local t = fieldTasks[ti]
            local cands = t.candidateWPs
            if cands and #cands >= 2 then
                local sIdx = taskStopPos[t]
                local prevWP = (sIdx and sIdx > 1 and fieldStops[sIdx - 1].primaryWaypoint) or stage1End
                local nextWP = (sIdx and sIdx < #fieldStops and fieldStops[sIdx + 1].primaryWaypoint) or nil
                local bestCand, bestScore, curScore = nil, nil, nil
                for ci = 1, #cands do
                    local c = cands[ci]
                    local dPrev = prevWP and (self:DistanceYards(prevWP, c.wp) or 0) or 0
                    local dNext = 0
                    if nextWP then
                        dNext = self:DistanceYards(c.wp, nextWP) or 0
                    elseif returnAnchor and fieldEndWeight ~= 0 then
                        dNext = (self:DistanceYards(c.wp, returnAnchor) or 0) * fieldEndWeight
                    end
                    local overlapBonus = 0
                    for oj = 1, #fieldTasks do
                        local ot = fieldTasks[oj]
                        if ot ~= t and ot.questId ~= t.questId and ot.wp then
                            local od = self:DistanceYards(c.wp, ot.wp)
                            if od and od <= fieldRadius then
                                overlapBonus = overlapBonus + (SharesMobIds(t, ot) and 85 or 55)
                                if overlapBonus >= 160 then
                                    overlapBonus = 160
                                    break
                                end
                            end
                        end
                    end
                    local densityBonus = math.min(25, ((c.count or 1) - 1) * 4)
                    local origBias = c.isOriginal and 18 or 0
                    local score = dPrev + dNext - overlapBonus - densityBonus - origBias
                    if c.wp == t.wp then
                        curScore = score
                    end
                    if not bestScore or score < bestScore then
                        bestScore = score
                        bestCand = c
                    end
                end
                if bestCand and bestCand.wp ~= t.wp and curScore and (curScore - bestScore) >= 45 then
                    SetTaskWaypoint(t, bestCand)
                    anyChanged = true
                end
            end
        end
        if not anyChanged then break end
        fieldStops = ClusterTasks(fieldTasks, cfg, false, playerPos)
        local predMask = BuildFieldPrecedenceMasks(self, fieldStops, queuedCandidates, stage1End)
        fieldStops = self:SolveOpenTSP(fieldStops, stage1End, returnAnchor, fieldEndWeight, false, predMask)
    end
    return fieldStops
end

local function GetSoonestHearthRemaining()
    local now = (GetTime and GetTime()) or 0
    local best = nil
    local itemIds = { 6948, 184871 }
    for i = 1, #itemIds do
        local id = itemIds[i]
        if RA:GetItemCount(id, false) > 0 then
            local start, dur, enable
            if C_Container and C_Container.GetItemCooldown then
                start, dur, enable = C_Container.GetItemCooldown(id)
            elseif _G.GetItemCooldown then
                start, dur, enable = _G.GetItemCooldown(id)
            end
            start = RA:SafeNum(start) or 0
            dur = RA:SafeNum(dur) or 0
            enable = RA:SafeNum(enable)
            local rem = (start > 0 and dur > 1.5 and enable ~= 0) and math.max(0, (start + dur) - now) or 0
            if not best or rem < best then best = rem end
        end
    end
    -- Shaman Astral Recall
    local knowsAstral = (C_SpellBook and C_SpellBook.IsSpellKnown and C_SpellBook.IsSpellKnown(556))
        or (_G.IsSpellKnown and _G.IsSpellKnown(556))
    if knowsAstral then
        local start, dur, enabled = 0, 0, true
        if C_Spell and C_Spell.GetSpellCooldown then
            local info = C_Spell.GetSpellCooldown(556)
            if type(info) == "table" then
                start = RA:SafeNum(info.startTime) or 0
                dur = RA:SafeNum(info.duration) or 0
                enabled = info.isEnabled ~= false
            end
        elseif _G.GetSpellCooldown then
            local s, d, e = _G.GetSpellCooldown(556)
            start = RA:SafeNum(s) or 0
            dur = RA:SafeNum(d) or 0
            enabled = RA:SafeNum(e) ~= 0
        end
        local rem = (start > 0 and dur > 1.5 and enabled) and math.max(0, (start + dur) - now) or 0
        if not best or rem < best then best = rem end
    end
    return best
end

local function IsHearthReadyForReturn(self, returnAnchor, returnTurnIns, playerPos, estFieldYards, cfg)
    if cfg.hearthAwareRouting == false or not returnAnchor then return false end
    local bind = GetBindLocation and RA:SafeStr(GetBindLocation()) or nil
    if not bind or bind == "" then return false end
    local bindLow = bind:lower()

    if playerPos then
        local sub = GetSubZoneText and RA:SafeStr(GetSubZoneText()) or ""
        local mini = GetMinimapZoneText and RA:SafeStr(GetMinimapZoneText()) or ""
        if sub:lower() == bindLow or mini:lower() == bindLow then
            lastBindName = bindLow
            lastBindPos = {
                mapID = playerPos.mapID,
                x = playerPos.x,
                y = playerPos.y,
                wx = playerPos.wx,
                wy = playerPos.wy,
                instance = playerPos.instance,
            }
        end
    end

    local matches = false
    if lastBindName == bindLow and lastBindPos then
        local db = self:DistanceYards(lastBindPos, returnAnchor)
        if db and db <= 280 then matches = true end
    end
    if not matches and returnAnchor.mapID and C_Map and C_Map.GetMapInfo then
        local mi = C_Map.GetMapInfo(returnAnchor.mapID)
        local mName = mi and RA:SafeStr(mi.name) or nil
        if mName and mName:lower() == bindLow then
            matches = true
        end
    end
    if not matches and returnTurnIns then
        for i = 1, #returnTurnIns do
            local st = returnTurnIns[i]
            if st.title and st.title:lower():find(bindLow, 1, true) then
                matches = true
                break
            end
            if st.primaryWaypoint and st.primaryWaypoint.title and st.primaryWaypoint.title:lower():find(bindLow, 1, true) then
                matches = true
                break
            end
        end
    end
    if not matches then return false end

    local rem = GetSoonestHearthRemaining()
    if not rem then return false end
    local speed = (GetUnitSpeed and RA:SafeNum(GetUnitSpeed("player"))) or 0
    if speed < 7 then speed = 7 end
    local estSec = (estFieldYards or 0) / speed + 45
    return rem <= estSec
end

local function GetFreeQuestLogSlots()
    local numQuests = nil
    if C_QuestLog and C_QuestLog.GetNumQuestLogEntries then
        local _, nq = C_QuestLog.GetNumQuestLogEntries()
        numQuests = RA:SafeNum(nq)
    end
    if not numQuests and RA.QuestState and RA.QuestState.GetActiveQuestLogList then
        numQuests = #(RA.QuestState:GetActiveQuestLogList() or {})
    end
    numQuests = numQuests or 0
    local apiMax = C_QuestLog and C_QuestLog.GetMaxNumQuestsCanAccept and RA:SafeNum(C_QuestLog.GetMaxNumQuestsCanAccept())
    local isForever = WOW_PROJECT_ID and WOW_PROJECT_CAMELOT and (WOW_PROJECT_ID == WOW_PROJECT_CAMELOT)
    local maxQ = (apiMax and apiMax > 0) and apiMax or (isForever and 40 or 20)
    return math.max(0, maxQ - numQuests), numQuests, maxQ
end

local function EstimateSpreadYards(self, startWP, stops)
    if not startWP or #stops == 0 then return 0 end
    local sum, cur = 0, startWP
    for i = 1, #stops do
        local wp = stops[i].primaryWaypoint
        if wp then
            local d = self:DistanceYards(cur, wp)
            if d and d < 15000 then
                sum = sum + d
                cur = wp
            end
        end
    end
    return sum
end

local function ComputeStopTourCost(self, startWP, list, endWP, endWeight)
    local cost = 0
    local cur = startWP
    for i = 1, #list do
        local wp = list[i].primaryWaypoint
        if wp then
            if cur then
                cost = cost + (self:DistanceYards(cur, wp) or 99999)
            end
            cur = wp
        end
    end
    if cur and endWP and endWeight and endWeight ~= 0 then
        cost = cost + (self:DistanceYards(cur, endWP) or 0) * endWeight
    end
    return cost
end

local function ScoreAndFilterZoneEfficiency(self, availableNear, availableFar, anchorPos, curMap, playerLevel, cfg)
    local mode = cfg.xpEfficiencyMode or "tag"
    if mode ~= "tag" and mode ~= "filter" then return end
    if #availableNear < 5 then return end
    local QDB = RA.QuestDBBridge
    if not QDB or not QDB:IsAvailable() or not QDB.GetChainXPValue then return end

    local tourPts = {}
    if anchorPos then tourPts[1] = anchorPos end
    local logList = (RA.QuestState and RA.QuestState:GetActiveQuestLogList()) or {}
    for i = 1, #logList do
        if #tourPts >= 13 then break end
        local q = logList[i]
        if q.questId and not q.ready then
            local oLocs = QDB:GetObjectiveLocations(q.questId, curMap, anchorPos and anchorPos.x, anchorPos and anchorPos.y)
            local firstLoc = oLocs and oLocs[1]
            if firstLoc and firstLoc.mapID == curMap then
                local wp = MakeWaypointFromLoc(firstLoc)
                if wp then tourPts[#tourPts + 1] = wp end
            end
        end
    end
    if #tourPts == 0 then return end

    local rates = {}
    for i = 1, #availableNear do
        local r = availableNear[i]
        r.isClassQuest = QDB:IsClassQuest(r.qid)
        local xpVal = QDB:GetChainXPValue(r.qid, playerLevel, 2, 0.45)
        if xpVal and xpVal > 0 and r.wp then
            local detour = nil
            if #tourPts == 1 then
                local d = self:DistanceYards(tourPts[1], r.wp)
                detour = d and (d * 2) or 0
            else
                for p = 1, #tourPts - 1 do
                    local direct = self:DistanceYards(tourPts[p], tourPts[p + 1])
                    local viaA = self:DistanceYards(tourPts[p], r.wp)
                    local viaB = self:DistanceYards(r.wp, tourPts[p + 1])
                    if direct and viaA and viaB then
                        local delta = math.max(0, (viaA + viaB) - direct)
                        if not detour or delta < detour then detour = delta end
                    end
                end
                local tailD = self:DistanceYards(tourPts[#tourPts], r.wp)
                if tailD and (not detour or tailD < detour) then detour = tailD end
                detour = detour or 0
            end
            local travelMin = (detour / 7.5) / 60
            local estMin = math.max(0.5, travelMin + 2.8)
            local xpm = math.floor(xpVal / estMin + 0.5)
            r.xpValue = xpVal
            r.xpPerMin = xpm
            r.detourYards = math.floor(detour + 0.5)
            if not r.isClassQuest and r.starter.kind ~= "item" then
                rates[#rates + 1] = xpm
            end
        end
    end
    if #rates < 5 then return end

    table.sort(rates)
    local median = rates[math.floor((#rates + 1) / 2)]
    local ratio = RA:Clamp(tonumber(cfg.xpMinRatio) or 0.40, 0.10, 0.90)
    local cutoff = median * ratio
    local writeIdx = 0
    for i = 1, #availableNear do
        local r = availableNear[i]
        local isLow = (not r.isClassQuest)
            and r.starter.kind ~= "item"
            and r.detourYards and r.detourYards >= 420
            and r.xpPerMin and r.xpPerMin < cutoff
        if isLow then
            r.lowEfficiency = true
            if mode == "filter" then
                availableFar[#availableFar + 1] = r
            else
                writeIdx = writeIdx + 1
                availableNear[writeIdx] = r
            end
        else
            writeIdx = writeIdx + 1
            availableNear[writeIdx] = r
        end
    end
    for i = writeIdx + 1, #availableNear do
        availableNear[i] = nil
    end
end

--------------------------------------------------------------------------------
-- Shared 3-stage stop ordering, hysteresis, preview clustering & stats
--------------------------------------------------------------------------------

local function OrderAndFinalizeStops(self, readyTasks, queuedCandidates, pendingTurnInAnchors, playerPos, fallbackStart, cfg, reason, extraLogCount, frontierIdx, extraFields)
    local hubSweepRadius = RA:Clamp(tonumber(cfg.hubSweepRadius) or 220, 40, 500)
    local showPreview = cfg.showQueuedPreview ~= false
    local hysteresisYards = RA:Clamp(tonumber(cfg.hysteresisYards) or 65, 0, 250)
    local fieldRadius = cfg.objectiveClusterRadius or 100

    if cfg.multiSpawnGTSP ~= false then
        SnapOverlappingObjectives(readyTasks, fieldRadius)
    end

    local allStops = ClusterTasks(readyTasks, cfg, false, playerPos)
    local routeStart = playerPos or fallbackStart or (allStops[1] and allStops[1].primaryWaypoint)
    local freeLogSlots = GetFreeQuestLogSlots()
    local reserveSlots = RA:Clamp(tonumber(cfg.questLogReserveSlots) or 4, 0, 15)
    local questLogTight = reserveSlots > 0 and freeLogSlots <= reserveSlots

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
        if questLogTight then
            local turnInPromoteRadius = math.max(hubSweepRadius * 2, 500)
            for i = 1, #allStops do
                local s = allStops[i]
                if not stage1Set[s] and s.stopPhase == "TURNIN" and s.primaryWaypoint then
                    local d = self:DistanceYards(routeStart, s.primaryWaypoint)
                    if d and d <= turnInPromoteRadius then
                        stage1Stops[#stage1Stops + 1] = s
                        stage1Set[s] = true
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
    local estFieldYards = EstimateSpreadYards(self, stage1End, fieldStops)
    local hearthReturnReady = IsHearthReadyForReturn(self, returnAnchor, returnTurnIns, playerPos, estFieldYards, cfg)
    local fieldEndWeight = 0
    if returnAnchor then
        if hearthReturnReady then
            fieldEndWeight = -0.22
        elseif questLogTight then
            fieldEndWeight = 0.95
        else
            fieldEndWeight = 0.70
        end
    end

    local fieldPred = BuildFieldPrecedenceMasks(self, fieldStops, queuedCandidates, stage1End)
    fieldStops = self:SolveOpenTSP(fieldStops, stage1End, returnAnchor, fieldEndWeight, false, fieldPred)

    if cfg.multiSpawnGTSP ~= false then
        fieldStops = RefineMultiSpawnStops(self, fieldStops, stage1End, returnAnchor, fieldEndWeight, queuedCandidates, playerPos, cfg)
    end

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
            if prevIdx and hysteresisYards > 0 then
                local prevStop = ordered[prevIdx]
                local mainCount = #stage1Stops + #fieldStops
                if prevIdx <= mainCount and mainCount >= 2 and prevStop.primaryWaypoint then
                    local unpinnedMain, restMain = {}, {}
                    for i = 1, mainCount do
                        unpinnedMain[i] = ordered[i]
                        if i ~= prevIdx then
                            restMain[#restMain + 1] = ordered[i]
                        end
                    end
                    local fullPred = BuildFieldPrecedenceMasks(self, unpinnedMain, queuedCandidates, playerPos)
                    local canPinFirst = not (fullPred and fullPred[prevIdx] and fullPred[prevIdx] ~= 0)
                    if canPinFirst then
                        local restPred = BuildFieldPrecedenceMasks(self, restMain, queuedCandidates, prevStop.primaryWaypoint)
                        local solvedRest = self:SolveOpenTSP(restMain, prevStop.primaryWaypoint, returnAnchor, fieldEndWeight, false, restPred)
                        local pinnedMain = { prevStop }
                        for i = 1, #solvedRest do pinnedMain[#pinnedMain + 1] = solvedRest[i] end
                        local unpinnedCost = ComputeStopTourCost(self, playerPos, unpinnedMain, returnAnchor, fieldEndWeight)
                        local pinnedCost = ComputeStopTourCost(self, playerPos, pinnedMain, returnAnchor, fieldEndWeight)
                        if (pinnedCost - unpinnedCost) < hysteresisYards then
                            local rebuilt = {}
                            for i = 1, #pinnedMain do rebuilt[#rebuilt + 1] = pinnedMain[i] end
                            for i = mainCount + 1, #ordered do rebuilt[#rebuilt + 1] = ordered[i] end
                            ordered = rebuilt
                        end
                    end
                else
                    local prevDist = prevStop.primaryWaypoint and self:DistanceYards(playerPos, prevStop.primaryWaypoint) or 99999
                    if (prevDist - newFirstDist) < hysteresisYards then
                        table.remove(ordered, prevIdx)
                        table.insert(ordered, 1, prevStop)
                    end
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
    local totalQ, nAcc, nTurn, nObj, gtspRelocatedCount = 0, 0, 0, 0, 0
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
        if t.gtspRelocated then gtspRelocatedCount = gtspRelocatedCount + 1 end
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
        hearthReturnReady = hearthReturnReady == true,
        questLogTight = questLogTight == true,
        freeLogSlots = freeLogSlots,
        gtspRelocatedCount = gtspRelocatedCount,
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
                    tasks[#tasks + 1] = AttachObjectiveCandidates({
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
                    }, pMap, oIdx)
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
                            lowEfficiency = r.lowEfficiency == true,
                            xpValue = r.xpValue,
                            xpPerMin = r.xpPerMin,
                            detourYards = r.detourYards,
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

            ScoreAndFilterZoneEfficiency(self, availableNear, availableFar, playerPos, curMap, playerLevel, cfg)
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
                            PushReadyTask(AttachObjectiveCandidates({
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
                            }, anchorPos and anchorPos.mapID, seg.objIndex))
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
                            PushReadyTask(AttachObjectiveCandidates({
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
                            }, anchorPos and anchorPos.mapID, seg.objIndex))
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
                                            PushReadyTask(AttachObjectiveCandidates({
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
                                            }, anchorPos and anchorPos.mapID, oIdx))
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
