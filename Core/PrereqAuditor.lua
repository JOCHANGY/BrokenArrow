local _, RA = ...

RA.PrereqAuditor = {}
local Auditor = RA.PrereqAuditor

local MAX_CHAIN_DEPTH = 6

local function IsSkipped(questId)
    return RA.charDB and RA.charDB.skippedQuests and RA.charDB.skippedQuests[questId] ~= nil
end

local function IsKept(questId)
    return RA.charDB and RA.charDB.keptQuests and RA.charDB.keptQuests[questId] == true
end

-- Check whether a quest is permanently obsolete because a mutually exclusive quest,
-- a subsequent quest in its chain, or its breadcrumb target is already active/completed.
function Auditor:IsQuestObsoleteByChain(questId)
    local QDB = RA.QuestDBBridge
    local QS = RA.QuestState
    if not (QDB and QDB:IsAvailable() and questId) then return false, nil end

    local info = QDB:GetQuestInfo(questId)
    if not info then return false, nil end

    -- Optional breadcrumb whose target quest is already in log or done
    if type(info.breadcrumbForQuestId) == "number" and info.breadcrumbForQuestId > 0 then
        local targetId = info.breadcrumbForQuestId
        if QS:IsCompleted(targetId) or QS:IsOnQuest(targetId) then
            return true, "BREADCRUMB"
        end
    end

    -- Mutually exclusive quest already done or active
    if type(info.exclusiveTo) == "table" then
        for i = 1, #info.exclusiveTo do
            local exId = info.exclusiveTo[i]
            if exId and exId ~= questId and (QS:IsCompleted(exId) or QS:IsOnQuest(exId)) then
                return true, "EXCLUSIVE"
            end
        end
    end

    -- Later quest in the same chain already completed or active
    if type(info.nextQuestInChain) == "number" and info.nextQuestInChain > 0 then
        local nxt = info.nextQuestInChain
        if nxt ~= questId and (QS:IsCompleted(nxt) or QS:IsOnQuest(nxt)) then
            return true, "CHAIN_PASSED"
        end
    end

    -- availableUntilCompleted gate
    if type(info.availableUntilCompleted) == "number" and info.availableUntilCompleted > 0 then
        if QS:IsCompleted(info.availableUntilCompleted) then
            return true, "EXPIRED"
        end
    end

    return false, nil
end

-- Build a map of quests scheduled to be turned in (or accepted) at or before stepIndex
local function BuildScheduledMap(normGuide, fromStep)
    local scheduledAccept = {}
    local scheduledTurnIn = {}
    local steps = normGuide.steps or {}
    for i = math.max(1, fromStep or 1), #steps do
        local st = steps[i]
        for _, seg in ipairs(st.segments) do
            if seg.questId and not IsSkipped(seg.questId) then
                if seg.kind == "ACCEPT" and not scheduledAccept[seg.questId] then
                    scheduledAccept[seg.questId] = i
                elseif seg.kind == "TURNIN" and not scheduledTurnIn[seg.questId] then
                    scheduledTurnIn[seg.questId] = i
                end
            end
        end
    end
    return scheduledAccept, scheduledTurnIn
end

-- Check if a single prereq questId is satisfied or will be satisfied before targetStep
local function IsPrereqMetOrScheduled(pid, targetStep, scheduledAccept, scheduledTurnIn)
    local QS = RA.QuestState
    if QS:IsCompleted(pid) then return true end
    if QS:IsOnQuest(pid) then return true end
    if scheduledTurnIn and scheduledTurnIn[pid] and scheduledTurnIn[pid] <= targetStep then
        return true
    end
    if scheduledAccept and scheduledAccept[pid] and scheduledAccept[pid] < targetStep then
        return true
    end
    return false
end

-- Recursively collect missing prerequisite chain in root-first topological order
local function CollectMissingChain(questId, targetStep, scheduledAccept, scheduledTurnIn, depth, visited, outChain)
    if depth > MAX_CHAIN_DEPTH or visited[questId] then return end
    visited[questId] = true

    local QDB = RA.QuestDBBridge
    local single, group = QDB:GetPreReqs(questId)

    -- preQuestGroup: ALL are required
    if group then
        for i = 1, #group do
            local pid = group[i]
            if pid and pid > 0 and not RA.RXPAdapter:IsSkipPreReq(pid) then
                if not IsPrereqMetOrScheduled(pid, targetStep, scheduledAccept, scheduledTurnIn) then
                    CollectMissingChain(pid, targetStep, scheduledAccept, scheduledTurnIn, depth + 1, visited, outChain)
                    outChain[#outChain + 1] = pid
                end
            end
        end
    end

    -- preQuestSingle: ANY ONE satisfies it
    if single then
        local anyMet = false
        for i = 1, #single do
            local pid = single[i]
            if pid and pid > 0 and (RA.RXPAdapter:IsSkipPreReq(pid) or IsPrereqMetOrScheduled(pid, targetStep, scheduledAccept, scheduledTurnIn)) then
                anyMet = true
                break
            end
        end
        if not anyMet then
            -- Pick the first valid starter prerequisite for the player's faction
            local chosen = single[1]
            for i = 1, #single do
                local loc = QDB:GetStarterLocation(single[i])
                if loc then
                    chosen = single[i]
                    break
                end
            end
            if chosen and chosen > 0 then
                CollectMissingChain(chosen, targetStep, scheduledAccept, scheduledTurnIn, depth + 1, visited, outChain)
                outChain[#outChain + 1] = chosen
            end
        end
    end
end

-- Audit a single quest's direct & recursive prerequisite availability
function Auditor:AuditQuest(questId, stepIndex, scheduledAccept, scheduledTurnIn)
    local QS = RA.QuestState
    local QDB = RA.QuestDBBridge
    if not questId or questId <= 0 then return "READY", nil end
    if QS:IsCompleted(questId) then return "DONE", nil end
    if QS:IsOnQuest(questId) then return "IN_LOG", nil end
    if RA.RXPAdapter and RA.RXPAdapter:IsSkipPreReq(questId) then return "READY", nil end

    local obsolete, obsReason = self:IsQuestObsoleteByChain(questId)
    if obsolete then
        return "OBSOLETE", { reason = obsReason }
    end

    if not (QDB and QDB:IsAvailable()) then
        return "READY", nil
    end

    local info = QDB:GetQuestInfo(questId)
    if not info then return "READY", nil end

    -- Check required player level
    local playerLevel = (UnitLevel and UnitLevel("player")) or 1
    if info.requiredLevel and info.requiredLevel > playerLevel then
        -- Still check prereqs so we don't hide broken chains behind level
        local visited, chain = {}, {}
        CollectMissingChain(questId, stepIndex or 9999, scheduledAccept, scheduledTurnIn, 1, visited, chain)
        if #chain > 0 then
            return "MISSING_PREREQ", {
                chain = chain,
                requiredLevel = info.requiredLevel,
                questName = info.name or QS:GetQuestName(questId) or ("Quest #" .. questId),
            }
        end
        return "LOCKED_LEVEL", { requiredLevel = info.requiredLevel }
    end

    -- Check parentQuest (must be active)
    if type(info.parentQuest) == "number" and info.parentQuest > 0 then
        if not QS:IsOnQuest(info.parentQuest) and not (scheduledAccept and scheduledAccept[info.parentQuest] and scheduledAccept[info.parentQuest] <= (stepIndex or 9999)) then
            return "MISSING_PREREQ", {
                chain = { info.parentQuest },
                questName = info.name or QS:GetQuestName(questId) or ("Quest #" .. questId),
                reason = "Requires active parent quest",
            }
        end
    end

    -- Check availableStartingWith
    if type(info.availableStartingWith) == "number" and info.availableStartingWith > 0 then
        local sw = info.availableStartingWith
        if not IsPrereqMetOrScheduled(sw, stepIndex or 9999, scheduledAccept, scheduledTurnIn) then
            return "MISSING_PREREQ", {
                chain = { sw },
                questName = info.name or QS:GetQuestName(questId) or ("Quest #" .. questId),
            }
        end
    end

    local visited, chain = {}, {}
    CollectMissingChain(questId, stepIndex or 9999, scheduledAccept, scheduledTurnIn, 1, visited, chain)
    if #chain > 0 then
        -- Deduplicate while preserving topological root-first order
        local dedup, seen = {}, {}
        for i = 1, #chain do
            local cid = chain[i]
            if not seen[cid] then
                seen[cid] = true
                dedup[#dedup + 1] = cid
            end
        end
        return "MISSING_PREREQ", {
            chain = dedup,
            questName = info.name or QS:GetQuestName(questId) or ("Quest #" .. questId),
        }
    end

    return "READY", nil
end

-- Scan all upcoming ACCEPT segments in a normalized guide
function Auditor:AuditGuide(normGuide, fromStep, includeKept)
    local result = {
        missing = {},       -- array of entries with missing prereqs
        missingByQuest = {},-- [questId] = entry
        obsolete = {},      -- [questId] = reason
        lockedLevel = {},   -- [questId] = requiredLevel
        hash = "",
    }
    if not normGuide or not normGuide.steps then return result end

    fromStep = math.max(1, fromStep or 1)
    local scheduledAccept, scheduledTurnIn = BuildScheduledMap(normGuide, fromStep)
    local seen = {}
    local hashParts = {}

    for sIdx = fromStep, #normGuide.steps do
        local st = normGuide.steps[sIdx]
        for _, seg in ipairs(st.segments) do
            if seg.kind == "ACCEPT" and seg.questId and not seen[seg.questId] and not IsSkipped(seg.questId) then
                seen[seg.questId] = true
                local status, detail = self:AuditQuest(seg.questId, sIdx, scheduledAccept, scheduledTurnIn)
                if status == "OBSOLETE" then
                    result.obsolete[seg.questId] = detail and detail.reason or "OBSOLETE"
                elseif status == "LOCKED_LEVEL" then
                    result.lockedLevel[seg.questId] = detail and detail.requiredLevel
                elseif status == "MISSING_PREREQ" and detail then
                    local entry = {
                        questId = seg.questId,
                        questName = detail.questName or RA.QuestState:GetQuestName(seg.questId) or ("Quest #" .. seg.questId),
                        stepIndex = sIdx,
                        chain = detail.chain or {},
                        kept = IsKept(seg.questId),
                        optional = seg.optional == true,
                    }
                    result.missingByQuest[seg.questId] = entry
                    if includeKept or not entry.kept then
                        result.missing[#result.missing + 1] = entry
                        hashParts[#hashParts + 1] = tostring(seg.questId)
                    end
                end
            end
        end
    end

    table.sort(hashParts)
    result.hash = table.concat(hashParts, ",")
    return result
end

-- Return true if questId is required by any non-completed, non-skipped quest later in normGuide
-- (so the Low-Level Quest Skipper never breaks a chain!).
function Auditor:IsPrerequisiteForLaterQuest(normGuide, questId, fromStep)
    if not normGuide or not questId then return false end
    local QDB = RA.QuestDBBridge
    if not (QDB and QDB:IsAvailable()) then return false end

    local QS = RA.QuestState
    local laterQuests = {}
    for sIdx = math.max(1, fromStep or 1), #normGuide.steps do
        local st = normGuide.steps[sIdx]
        for _, seg in ipairs(st.segments) do
            if seg.questId and seg.questId ~= questId and not QS:IsCompleted(seg.questId) and not IsSkipped(seg.questId) then
                laterQuests[seg.questId] = true
            end
        end
    end

    -- Check if any later quest has questId in its transitive prerequisites
    local function DependsOn(targetQid, wantedQid, depth, visited)
        if depth > 4 or visited[targetQid] then return false end
        visited[targetQid] = true
        local single, group = QDB:GetPreReqs(targetQid)
        if group then
            for i = 1, #group do
                local pid = group[i]
                if pid == wantedQid then return true end
                if pid and not QS:IsCompleted(pid) and DependsOn(pid, wantedQid, depth + 1, visited) then
                    return true
                end
            end
        end
        if single then
            for i = 1, #single do
                local pid = single[i]
                if pid == wantedQid then
                    -- Only critical if no alternative single prereq is already done
                    local altDone = false
                    for j = 1, #single do
                        if j ~= i and QS:IsCompleted(single[j]) then
                            altDone = true
                            break
                        end
                    end
                    if not altDone then return true end
                end
                if pid and not QS:IsCompleted(pid) and DependsOn(pid, wantedQid, depth + 1, visited) then
                    return true
                end
            end
        end
        return false
    end

    for laterQid in pairs(laterQuests) do
        if DependsOn(laterQid, questId, 1, {}) then
            return true
        end
    end

    -- Also check direct nextQuestInChain if the follow-up is green/yellow or higher
    local nextQ = QDB:GetNextQuestInChain(questId)
    if nextQ and not QS:IsCompleted(nextQ) and not IsSkipped(nextQ) then
        if laterQuests[nextQ] then
            return true
        end
        local diff = QS:GetQuestDifficulty(nextQ)
        if diff == "yellow" or diff == "orange" or diff == "red" then
            return true
        end
    end

    return false
end

-- Find location of a quest's starter either via QuestieDB or via already-parsed RXP guides
local function FindQuestStarter(questId)
    local QDB = RA.QuestDBBridge
    if QDB and QDB:IsAvailable() then
        local loc = QDB:GetStarterLocation(questId)
        if loc and loc.mapID and loc.x and loc.y then
            return loc
        end
    end
    -- Scan already-loaded RXP guides (non-blocking)
    local catalog = RA.RXPAdapter and RA.RXPAdapter:GetCatalog() or {}
    for i = 1, #catalog do
        local m = catalog[i]
        if m.parsed then
            local g = RA.RXPAdapter:GetGuide(m.key)
            local sIdx = g and g.acceptStepByQuest and g.acceptStepByQuest[questId]
            local st = sIdx and g.steps[sIdx]
            local wp = st and st.primaryWaypoint
            if wp then
                return {
                    kind = "npc",
                    name = st.targets[1] or "Quest Giver",
                    mapID = wp.mapID,
                    x = wp.x,
                    y = wp.y,
                    wx = wp.wx,
                    wy = wp.wy,
                    instance = wp.instance,
                }
            end
        end
    end
    return nil
end

local function MakeWaypoint(loc)
    if not (loc and loc.mapID and loc.x and loc.y) then return nil end
    local wx, wy, inst = loc.wx, loc.wy, loc.instance
    if RA.HBD and (not wx or not wy) then
        wx, wy, inst = RA.HBD:GetWorldCoordinatesFromZone(loc.x / 100, loc.y / 100, loc.mapID)
    end
    return {
        mapID = loc.mapID,
        x = loc.x,
        y = loc.y,
        wx = RA:SafeNum(wx),
        wy = RA:SafeNum(wy),
        instance = RA:SafeNum(inst),
        radius = 16,
        title = loc.name,
    }
end

-- Build temporary synthetic Catch-Up steps for one or more missing-prerequisite entries
function Auditor:BuildCatchUpSteps(entries)
    local steps = {}
    local seen = {}
    local QS = RA.QuestState
    local QDB = RA.QuestDBBridge

    for _, entry in ipairs(entries or {}) do
        local forName = entry.questName or ("Quest #" .. tostring(entry.questId))
        for _, pid in ipairs(entry.chain or {}) do
            if pid and not seen[pid] and not QS:IsCompleted(pid) then
                seen[pid] = true
                local qName = QS:GetQuestName(pid) or ("Quest #" .. pid)
                local startLoc = FindQuestStarter(pid)
                local endLoc = QDB and QDB:GetFinisherLocation(pid)
                local startWP = MakeWaypoint(startLoc)
                local endWP = MakeWaypoint(endLoc) or startWP

                local zoneLabel = ""
                if startWP and C_Map and C_Map.GetMapInfo then
                    local mi = C_Map.GetMapInfo(startWP.mapID)
                    if mi and mi.name then zoneLabel = " in " .. mi.name end
                end

                local segs = {
                    {
                        key = "cu:" .. pid .. ":accept",
                        kind = "ACCEPT",
                        questId = pid,
                        text = string.format("Accept |cFF4ADE80%s|r%s%s",
                            qName,
                            startLoc and startLoc.name and (" from " .. startLoc.name) or "",
                            zoneLabel),
                        actionable = true,
                        waypoint = startWP,
                    },
                    {
                        key = "cu:" .. pid .. ":obj",
                        kind = "OBJECTIVE",
                        questId = pid,
                        objIndex = 0,
                        text = string.format("Complete %s", qName),
                        actionable = true,
                        waypoint = startWP,
                    },
                    {
                        key = "cu:" .. pid .. ":turnin",
                        kind = "TURNIN",
                        questId = pid,
                        text = string.format("Turn in |cFF4ADE80%s|r%s",
                            qName,
                            endLoc and endLoc.name and (" to " .. endLoc.name) or ""),
                        actionable = true,
                        waypoint = endWP,
                    },
                }

                local waypoints = {}
                if startWP then waypoints[#waypoints + 1] = startWP end
                if endWP and endWP ~= startWP then waypoints[#waypoints + 1] = endWP end

                local targets = {}
                if startLoc and startLoc.kind == "npc" and startLoc.name then
                    targets[#targets + 1] = startLoc.name
                end
                if endLoc and endLoc.name and endLoc.name ~= (targets[1] or "") then
                    targets[#targets + 1] = endLoc.name
                end

                steps[#steps + 1] = {
                    isCatchUp = true,
                    catchUpForQuestId = entry.questId,
                    catchUpForName = forName,
                    questId = pid,
                    stepId = -pid,
                    index = #steps + 1,
                    title = "Catch-Up: " .. qName,
                    segments = segs,
                    waypoints = waypoints,
                    primaryWaypoint = startWP or endWP,
                    conditions = {},
                    questIds = { pid },
                    questSet = { [pid] = true },
                    targets = targets,
                    targetSet = {},
                    activeItems = {},
                    activeSpells = {},
                    hasActionable = true,
                    hasQuestAction = true,
                }
            end
        end
    end

    return steps
end

function Auditor:SerializeCatchUpSteps(steps)
    local out = {}
    for i = 1, #(steps or {}) do
        local st = steps[i]
        out[i] = {
            questId = st.questId,
            forQuestId = st.catchUpForQuestId,
            forName = st.catchUpForName,
        }
    end
    return out
end

function Auditor:RestoreCatchUpSteps(saved)
    if type(saved) ~= "table" or #saved == 0 then return {} end
    local entries = {}
    for i = 1, #saved do
        local row = saved[i]
        if row and row.questId then
            entries[#entries + 1] = {
                questId = row.forQuestId or row.questId,
                questName = row.forName or "",
                chain = { row.questId },
            }
        end
    end
    return self:BuildCatchUpSteps(entries)
end
