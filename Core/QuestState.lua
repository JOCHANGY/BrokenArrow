local _, RA = ...

RA.QuestState = {}
local QS = RA.QuestState

local completedCache = {}
local onQuestCache = {}
local readyCache = {}
local objectivesCache = {}
local questNameCache = {}
local questLogLevelCache = {}
local recentTurnIns = {}
local recentAccepts = {}
local requestedNames = {}
local cacheStamp = -1

local RECENT_GRACE_SECONDS = 8.0

local function EnsureFresh()
    local now = GetTime and GetTime() or 0
    if now ~= cacheStamp then
        wipe(completedCache)
        wipe(onQuestCache)
        wipe(readyCache)
        wipe(objectivesCache)
        wipe(questLogLevelCache)
        cacheStamp = now
    end
end

function QS:InvalidateCache()
    wipe(completedCache)
    wipe(onQuestCache)
    wipe(readyCache)
    wipe(objectivesCache)
    wipe(questLogLevelCache)
    cacheStamp = -1
end

function QS:RecordTurnIn(questId)
    questId = tonumber(questId)
    if not questId or questId <= 0 then return end
    recentTurnIns[questId] = GetTime()
    recentAccepts[questId] = nil
    if RA.charDB and RA.charDB.questCredits then
        RA.charDB.questCredits[questId] = true
    end
    self:InvalidateCache()
end

function QS:RecordAccept(questId)
    questId = tonumber(questId)
    if not questId or questId <= 0 then return end
    recentAccepts[questId] = GetTime()
    self:InvalidateCache()
end

function QS:OnQuestDataLoaded(questId)
    questId = tonumber(questId)
    if not questId then return end
    questNameCache[questId] = nil
    requestedNames[questId] = nil
end

function QS:IsCompleted(questId)
    questId = tonumber(questId)
    if not questId or questId <= 0 then return false end
    EnsureFresh()

    local cached = completedCache[questId]
    if cached ~= nil then return cached end

    local done = false
    if C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted then
        done = C_QuestLog.IsQuestFlaggedCompleted(questId) == true
    elseif _G.IsQuestFlaggedCompleted then
        done = _G.IsQuestFlaggedCompleted(questId) == true
    end

    if not done then
        local t = recentTurnIns[questId]
        if t and (GetTime() - t) <= RECENT_GRACE_SECONDS then
            done = true
        end
    end

    if not done and RA.charDB and RA.charDB.questCredits and RA.charDB.questCredits[questId] then
        -- Only trust cached credit when not currently in log (repeatable quests safety)
        if not self:IsOnQuest(questId) then
            done = true
        else
            RA.charDB.questCredits[questId] = nil
        end
    end

    if done and RA.charDB and RA.charDB.questCredits then
        -- Do not permanently cache known repeatable quests
        local isRepeatable = RA.QuestDBBridge and RA.QuestDBBridge:IsRepeatable(questId)
        if not isRepeatable then
            RA.charDB.questCredits[questId] = true
        end
    end

    completedCache[questId] = done
    return done
end

function QS:IsOnQuest(questId)
    questId = tonumber(questId)
    if not questId or questId <= 0 then return false end
    EnsureFresh()

    local cached = onQuestCache[questId]
    if cached ~= nil then return cached end

    local active = false
    if C_QuestLog and C_QuestLog.IsOnQuest then
        active = C_QuestLog.IsOnQuest(questId) == true
    elseif C_QuestLog and C_QuestLog.GetLogIndexForQuestID then
        local idx = C_QuestLog.GetLogIndexForQuestID(questId)
        active = idx ~= nil and idx > 0
    elseif _G.GetQuestLogIndexByID then
        local idx = _G.GetQuestLogIndexByID(questId)
        active = idx ~= nil and idx > 0
    end

    if not active then
        local t = recentAccepts[questId]
        if t and (GetTime() - t) <= 2.5 and not recentTurnIns[questId] then
            active = true
        end
    end

    onQuestCache[questId] = active
    return active
end

function QS:IsReadyForTurnIn(questId)
    questId = tonumber(questId)
    if not questId or questId <= 0 then return false end
    EnsureFresh()

    local cached = readyCache[questId]
    if cached ~= nil then return cached end

    local ready = false
    if self:IsOnQuest(questId) then
        if C_QuestLog and C_QuestLog.ReadyForTurnIn then
            ready = C_QuestLog.ReadyForTurnIn(questId) == true
        elseif C_QuestLog and C_QuestLog.IsComplete then
            ready = C_QuestLog.IsComplete(questId) == true
        elseif _G.IsQuestComplete then
            ready = _G.IsQuestComplete(questId) == true
        end
    end

    readyCache[questId] = ready
    return ready
end

function QS:GetObjectives(questId)
    questId = tonumber(questId)
    if not questId or questId <= 0 then return nil end
    EnsureFresh()

    local cached = objectivesCache[questId]
    if cached ~= nil then
        return cached ~= false and cached or nil
    end

    local objs
    if C_QuestLog and C_QuestLog.GetQuestObjectives then
        local ok, res = pcall(C_QuestLog.GetQuestObjectives, questId)
        if ok and type(res) == "table" and #res > 0 then
            objs = res
        end
    elseif _G.GetQuestLogLeaderBoard and _G.GetQuestLogIndexByID then
        local logIdx = _G.GetQuestLogIndexByID(questId)
        if logIdx and logIdx > 0 then
            local num = _G.GetNumQuestLeaderBoards(logIdx) or 0
            if num > 0 then
                objs = {}
                for i = 1, num do
                    local desc, objType, finished = _G.GetQuestLogLeaderBoard(i, logIdx)
                    local cur, tot = desc and desc:match("(%d+)%s*/%s*(%d+)")
                    objs[i] = {
                        text = desc or "",
                        type = objType,
                        finished = finished == true,
                        numFulfilled = tonumber(cur) or (finished and 1 or 0),
                        numRequired = tonumber(tot) or 1,
                    }
                end
            end
        end
    end

    objectivesCache[questId] = objs or false
    return objs
end

function QS:GetObjectiveStatus(questId, objIndex, objMax)
    if self:IsCompleted(questId) then
        return true, objMax or 1, objMax or 1, nil
    end
    if not self:IsOnQuest(questId) then
        return false, 0, objMax or 0, nil
    end
    if self:IsReadyForTurnIn(questId) and (not objIndex or objIndex <= 0) then
        return true, 1, 1, nil
    end

    local objs = self:GetObjectives(questId)
    if not objs then
        local ready = self:IsReadyForTurnIn(questId)
        return ready, ready and 1 or 0, 1, nil
    end

    if objIndex and objIndex > 0 then
        local o = objs[objIndex]
        if not o then
            local ready = self:IsReadyForTurnIn(questId)
            return ready, ready and 1 or 0, 1, nil
        end
        local req = RA:SafeNum(o.numRequired) or 1
        local cur = RA:SafeNum(o.numFulfilled) or (o.finished and req or 0)
        if objMax and objMax > 0 and objMax < req then
            req = objMax
        end
        local done = (o.finished == true) or (req > 0 and cur >= req)
        return done, math.min(cur, req), req, RA:SafeStr(o.text)
    end

    local curSum, reqSum, allDone = 0, 0, true
    for i = 1, #objs do
        local o = objs[i]
        local req = RA:SafeNum(o.numRequired) or 1
        local cur = RA:SafeNum(o.numFulfilled) or (o.finished and req or 0)
        reqSum = reqSum + req
        curSum = curSum + math.min(cur, req)
        if not o.finished and cur < req then
            allDone = false
        end
    end
    return allDone, curSum, reqSum, nil
end

function QS:GetQuestName(questId)
    questId = tonumber(questId)
    if not questId or questId <= 0 then return nil end

    local cached = questNameCache[questId]
    if cached then return cached end

    -- 1. Try QuestieDB first (instant, localized, zero server query)
    if RA.QuestDBBridge then
        local dbName = RA.QuestDBBridge:GetQuestName(questId)
        if dbName and dbName ~= "" then
            questNameCache[questId] = dbName
            return dbName
        end
    end

    -- 2. Try C_QuestLog title API
    if C_QuestLog and C_QuestLog.GetTitleForQuestID then
        local title = RA:SafeStr(C_QuestLog.GetTitleForQuestID(questId))
        if title and title ~= "" then
            questNameCache[questId] = title
            return title
        end
    end

    -- 3. Try QuestUtils / RXP fallback
    if _G.QuestUtils_GetQuestName then
        local title = RA:SafeStr(_G.QuestUtils_GetQuestName(questId))
        if title and title ~= "" and title ~= "Retrieving data" then
            questNameCache[questId] = title
            return title
        end
    end

    -- 4. Async server load request
    if C_QuestLog and C_QuestLog.RequestLoadQuestByID and not requestedNames[questId] then
        requestedNames[questId] = true
        pcall(C_QuestLog.RequestLoadQuestByID, questId)
    end

    return nil
end

function QS:GetLogQuestLevel(questId)
    questId = tonumber(questId)
    if not questId or questId <= 0 then return nil end
    EnsureFresh()

    local cached = questLogLevelCache[questId]
    if cached ~= nil then
        return cached ~= false and cached or nil
    end

    local lvl
    if C_QuestLog and C_QuestLog.GetLogIndexForQuestID and C_QuestLog.GetInfo then
        local idx = C_QuestLog.GetLogIndexForQuestID(questId)
        if idx and idx > 0 then
            local info = C_QuestLog.GetInfo(idx)
            if info and RA:SafeNum(info.level) and info.level > 0 then
                lvl = info.level
            end
        end
    elseif _G.GetQuestLogIndexByID and _G.GetQuestLogTitle then
        local idx = _G.GetQuestLogIndexByID(questId)
        if idx and idx > 0 then
            local _, level = _G.GetQuestLogTitle(idx)
            if RA:SafeNum(level) and level > 0 then
                lvl = level
            end
        end
    end

    questLogLevelCache[questId] = lvl or false
    return lvl
end

function QS:GetActiveQuestLogList()
    local list = {}
    if C_QuestLog and C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetInfo then
        local num = C_QuestLog.GetNumQuestLogEntries() or 0
        for i = 1, num do
            local info = C_QuestLog.GetInfo(i)
            if info and not info.isHeader and not info.isHidden and info.questID and info.questID > 0 then
                list[#list + 1] = {
                    questId = info.questID,
                    title = RA:SafeStr(info.title) or ("Quest #" .. info.questID),
                    level = RA:SafeNum(info.level) or 0,
                    ready = self:IsReadyForTurnIn(info.questID),
                    logIndex = i,
                }
            end
        end
    elseif _G.GetNumQuestLogEntries and _G.GetQuestLogTitle then
        local num = _G.GetNumQuestLogEntries() or 0
        for i = 1, num do
            local title, level, _, isHeader, _, isComplete, _, questId = _G.GetQuestLogTitle(i)
            if not isHeader and questId and questId > 0 then
                list[#list + 1] = {
                    questId = questId,
                    title = title or ("Quest #" .. questId),
                    level = level or 0,
                    ready = isComplete == 1 or self:IsReadyForTurnIn(questId),
                    logIndex = i,
                }
            end
        end
    end
    return list
end

-- Returns "gray" | "green" | "yellow" | "orange" | "red" | "unknown"
function QS:GetQuestDifficulty(questId, playerLevel)
    playerLevel = playerLevel or (UnitLevel and UnitLevel("player")) or 1
    local qLevel = self:GetLogQuestLevel(questId)
    if not qLevel and RA.QuestDBBridge then
        qLevel = RA.QuestDBBridge:GetQuestLevel(questId)
    end
    if not qLevel or qLevel <= 0 then return "unknown", nil end

    if _G.GetQuestDifficultyColor and _G.QuestDifficultyColors then
        local color = _G.GetQuestDifficultyColor(qLevel)
        local colors = _G.QuestDifficultyColors
        if color == colors.trivial then return "gray", qLevel end
        if color == colors.standard then return "green", qLevel end
        if color == colors.difficult then return "yellow", qLevel end
        if color == colors.verydifficult then return "orange", qLevel end
        if color == colors.impossible then return "red", qLevel end
    end

    -- Fallback Classic/Forever gray threshold formula
    local grayDelta
    if playerLevel <= 5 then
        grayDelta = 5
    elseif playerLevel <= 39 then
        grayDelta = math.floor(playerLevel / 10) + 5
    else
        grayDelta = math.floor(playerLevel / 5) + 1
    end

    local diff = qLevel - playerLevel
    if diff <= -grayDelta then return "gray", qLevel end
    if diff <= -3 then return "green", qLevel end
    if diff <= 2 then return "yellow", qLevel end
    if diff <= 4 then return "orange", qLevel end
    return "red", qLevel
end

function QS:AbandonQuest(questId)
    questId = tonumber(questId)
    if not questId or not self:IsOnQuest(questId) then return false end
    if C_QuestLog and C_QuestLog.SetSelectedQuest and C_QuestLog.SetAbandonQuest and C_QuestLog.AbandonQuest then
        C_QuestLog.SetSelectedQuest(questId)
        C_QuestLog.SetAbandonQuest()
        C_QuestLog.AbandonQuest()
        self:InvalidateCache()
        return true
    elseif _G.GetQuestLogIndexByID and _G.SelectQuestLogEntry then
        local idx = _G.GetQuestLogIndexByID(questId)
        if idx and idx > 0 then
            _G.SelectQuestLogEntry(idx)
            _G.SetAbandonQuest()
            _G.AbandonQuest()
            self:InvalidateCache()
            return true
        end
    end
    return false
end
