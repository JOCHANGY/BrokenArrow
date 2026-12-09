local _, RA = ...

RA.QuestDBBridge = {}
local QDB = RA.QuestDBBridge

local libQDB
local questEntity
local npcEntity
local objectEntity
local itemEntity
local areaToUiMap
local dungeonZones
local available = false

-- Soft per-quest memo so hot loops stay O(1)
local infoCache = {}
local starterCache = {}
local objectiveCache = {}

local REPEATABLE_FLAG = 1 -- specialFlags bit 0 = repeatable in Questie/CMaNGOS schema

function QDB:Initialize()
    libQDB = _G.LibQuestieDB
    if type(libQDB) == "table" and libQDB.Quest and type(libQDB.Quest.Get) == "function" then
        questEntity = libQDB.Quest
        npcEntity = libQDB.Npc
        objectEntity = libQDB.Object
        itemEntity = libQDB.Item
        available = true

        if libQDB.Support and type(libQDB.Support.Get) == "function" then
            local ok, zoneDB = pcall(libQDB.Support.Get, "ZoneDB")
            if ok and type(zoneDB) == "table" then
                if zoneDB.private and type(zoneDB.private.areaIdToUiMapId) == "table" then
                    areaToUiMap = zoneDB.private.areaIdToUiMapId
                elseif type(zoneDB.areaIdToUiMapId) == "table" then
                    areaToUiMap = zoneDB.areaIdToUiMapId
                end
                if zoneDB.private and type(zoneDB.private.dungeons) == "table" then
                    dungeonZones = zoneDB.private.dungeons
                elseif type(zoneDB.dungeons) == "table" then
                    dungeonZones = zoneDB.dungeons
                end
            end
        end
        RA:Debug("QuestDBBridge connected to LibQuestieDB (%s)", tostring(libQDB.readMode or "unknown"))
    elseif type(_G.QuestDB) == "table" and type(_G.QuestDB.Get) == "function" then
        questEntity = _G.QuestDB
        npcEntity = _G.NpcDB
        objectEntity = _G.ObjectDB
        itemEntity = _G.ItemDB
        available = true
        RA:Debug("QuestDBBridge connected to global QuestDB")
    else
        available = false
        RA:Debug("QuestDBBridge: QuestieDB not loaded; using RXP route graph & live API fallback")
    end
end

function QDB:IsAvailable()
    if not available and (_G.LibQuestieDB or _G.QuestDB) then
        self:Initialize()
    end
    return available
end

local function SafeGet(entity, id, key)
    if not entity or not id then return nil end
    local ok, val = pcall(entity.Get, id, key)
    if ok then return val end
    return nil
end

function QDB:AreaToUiMapID(areaId)
    areaId = tonumber(areaId)
    if not areaId or areaId <= 0 then return nil end
    if areaToUiMap and areaToUiMap[areaId] then
        return areaToUiMap[areaId]
    end
    -- Try Questie ZoneDB module if Questie is loaded
    if _G.QuestieLoader and _G.QuestieLoader.ImportModule then
        local ok, zdb = pcall(_G.QuestieLoader.ImportModule, _G.QuestieLoader, "ZoneDB")
        if ok and zdb and type(zdb.GetUiMapIdByAreaId) == "function" then
            local ok2, mapId = pcall(zdb.GetUiMapIdByAreaId, areaId)
            if ok2 and type(mapId) == "number" and mapId > 0 then
                return mapId
            end
        end
    end
    return nil
end

function QDB:GetQuestInfo(questId)
    questId = tonumber(questId)
    if not questId or questId <= 0 then return nil end

    local cached = infoCache[questId]
    if cached ~= nil then
        return cached ~= false and cached or nil
    end

    if not self:IsAvailable() then
        return nil
    end

    local exists = questEntity.Exists and questEntity.Exists(questId)
    if exists == false then
        infoCache[questId] = false
        return nil
    end

    local name = SafeGet(questEntity, questId, "name")
    local questLevel = SafeGet(questEntity, questId, "questLevel")
    local requiredLevel = SafeGet(questEntity, questId, "requiredLevel")
    if not name and not questLevel and not requiredLevel then
        infoCache[questId] = false
        return nil
    end

    local info = {
        id = questId,
        name = type(name) == "string" and name or nil,
        questLevel = (type(questLevel) == "number" and questLevel > 0) and questLevel or nil,
        requiredLevel = (type(requiredLevel) == "number" and requiredLevel > 0) and requiredLevel or nil,
        requiredMaxLevel = SafeGet(questEntity, questId, "requiredMaxLevel"),
        requiredClasses = SafeGet(questEntity, questId, "requiredClasses") or 0,
        requiredRaces = SafeGet(questEntity, questId, "requiredRaces") or 0,
        preQuestSingle = SafeGet(questEntity, questId, "preQuestSingle"),
        preQuestGroup = SafeGet(questEntity, questId, "preQuestGroup"),
        exclusiveTo = SafeGet(questEntity, questId, "exclusiveTo"),
        nextQuestInChain = SafeGet(questEntity, questId, "nextQuestInChain"),
        breadcrumbForQuestId = SafeGet(questEntity, questId, "breadcrumbForQuestId"),
        breadcrumbs = SafeGet(questEntity, questId, "breadcrumbs"),
        parentQuest = SafeGet(questEntity, questId, "parentQuest"),
        availableUntilCompleted = SafeGet(questEntity, questId, "availableUntilCompleted"),
        availableStartingWith = SafeGet(questEntity, questId, "availableStartingWith"),
        zoneOrSort = SafeGet(questEntity, questId, "zoneOrSort") or 0,
        questFlags = SafeGet(questEntity, questId, "questFlags") or 0,
        specialFlags = SafeGet(questEntity, questId, "specialFlags") or 0,
        sourceItemId = SafeGet(questEntity, questId, "sourceItemId"),
    }

    infoCache[questId] = info
    return info
end

function QDB:GetQuestName(questId)
    local info = self:GetQuestInfo(questId)
    return info and info.name or nil
end

function QDB:GetQuestLevel(questId)
    local info = self:GetQuestInfo(questId)
    if info and info.questLevel then
        return info.questLevel
    end
    return nil
end

function QDB:GetRequiredLevel(questId)
    local info = self:GetQuestInfo(questId)
    if info and info.requiredLevel then
        return info.requiredLevel
    end
    return nil
end

function QDB:IsClassQuest(questId)
    local info = self:GetQuestInfo(questId)
    if not info then return false end
    if type(info.requiredClasses) == "number" and info.requiredClasses > 0 then
        return true
    end
    -- Classic QuestSort negative class IDs (-61 Warlock, -81 Warrior, -82 Shaman, -141 Paladin, -161 Mage, -162 Rogue, -261 Hunter, -262 Priest, -263 Druid)
    local z = info.zoneOrSort
    if z == -61 or z == -81 or z == -82 or z == -141 or z == -161 or z == -162 or z == -261 or z == -262 or z == -263 then
        return true
    end
    return false
end

function QDB:IsDungeonQuest(questId)
    local info = self:GetQuestInfo(questId)
    if not info then return false end
    if dungeonZones and info.zoneOrSort and info.zoneOrSort > 0 and dungeonZones[info.zoneOrSort] then
        return true
    end
    -- Classic QuestSort -22 seasonal ignored; check known Classic/Forever dungeon areaIds & questFlags (party/raid)
    local z = info.zoneOrSort
    if z == -264 or z == -181 then return false end
    -- Standard CMaNGOS dungeon map sort/area heuristics if dungeonZones table unavailable
    if type(info.questFlags) == "number" and bit and bit.band(info.questFlags, 0x0400) ~= 0 then
        return true -- RAID flag
    end
    return false
end

function QDB:IsRepeatable(questId)
    local info = self:GetQuestInfo(questId)
    if not info then return false end
    return type(info.specialFlags) == "number" and bit and bit.band(info.specialFlags, REPEATABLE_FLAG) ~= 0
end

function QDB:IsBreadcrumb(questId)
    local info = self:GetQuestInfo(questId)
    if not info then return false end
    return type(info.breadcrumbForQuestId) == "number" and info.breadcrumbForQuestId > 0
end

function QDB:GetPreReqs(questId)
    local info = self:GetQuestInfo(questId)
    if not info then return nil, nil end
    local single = type(info.preQuestSingle) == "table" and #info.preQuestSingle > 0 and info.preQuestSingle or nil
    local group = type(info.preQuestGroup) == "table" and #info.preQuestGroup > 0 and info.preQuestGroup or nil
    return single, group
end

function QDB:GetExclusiveTo(questId)
    local info = self:GetQuestInfo(questId)
    if not info then return nil end
    if type(info.exclusiveTo) == "table" and #info.exclusiveTo > 0 then
        return info.exclusiveTo
    end
    return nil
end

function QDB:GetNextQuestInChain(questId)
    local info = self:GetQuestInfo(questId)
    if info and type(info.nextQuestInChain) == "number" and info.nextQuestInChain > 0 then
        return info.nextQuestInChain
    end
    return nil
end

function QDB:GetStarterLocation(questId)
    questId = tonumber(questId)
    if not questId or questId <= 0 or not self:IsAvailable() then return nil end

    local cached = starterCache[questId]
    if cached ~= nil then
        return cached ~= false and cached or nil
    end

    local startedBy = SafeGet(questEntity, questId, "startedBy")
    local result
    if type(startedBy) == "table" then
        -- startedBy = { npcIds?, objectIds?, itemIds? }
        local npcs = startedBy[1]
        if type(npcs) == "table" and #npcs > 0 and npcEntity then
            local factionChar = UnitFactionGroup("player") == "Horde" and "H" or "A"
            for _, npcId in ipairs(npcs) do
                local friendly = SafeGet(npcEntity, npcId, "friendlyToFaction")
                if not friendly or friendly == "" or friendly:find(factionChar, 1, true) then
                    local spawns = SafeGet(npcEntity, npcId, "spawns")
                    local npcName = SafeGet(npcEntity, npcId, "name")
                    if type(spawns) == "table" then
                        for areaId, coords in pairs(spawns) do
                            local mapId = self:AreaToUiMapID(areaId)
                            if mapId and type(coords) == "table" and coords[1] then
                                local c = coords[1]
                                local x, y = tonumber(c[1]), tonumber(c[2])
                                if x and y and x >= 0 and y >= 0 then
                                    result = {
                                        kind = "npc",
                                        id = npcId,
                                        name = npcName or ("NPC #" .. npcId),
                                        mapID = mapId,
                                        x = x,
                                        y = y,
                                    }
                                    break
                                end
                            end
                        end
                    end
                    if result then break end
                end
            end
        end

        if not result then
            local objs = startedBy[2]
            if type(objs) == "table" and #objs > 0 and objectEntity then
                for _, objId in ipairs(objs) do
                    local spawns = SafeGet(objectEntity, objId, "spawns")
                    local objName = SafeGet(objectEntity, objId, "name")
                    if type(spawns) == "table" then
                        for areaId, coords in pairs(spawns) do
                            local mapId = self:AreaToUiMapID(areaId)
                            if mapId and type(coords) == "table" and coords[1] then
                                local c = coords[1]
                                local x, y = tonumber(c[1]), tonumber(c[2])
                                if x and y and x >= 0 and y >= 0 then
                                    result = {
                                        kind = "object",
                                        id = objId,
                                        name = objName or ("Object #" .. objId),
                                        mapID = mapId,
                                        x = x,
                                        y = y,
                                    }
                                    break
                                end
                            end
                        end
                    end
                    if result then break end
                end
            end
        end

        if not result then
            local items = startedBy[3]
            if type(items) == "table" and #items > 0 and itemEntity then
                local itemId = items[1]
                local itemName = SafeGet(itemEntity, itemId, "name") or RA:GetItemName(itemId)
                result = {
                    kind = "item",
                    id = itemId,
                    name = itemName or ("Item #" .. itemId),
                }
            end
        end
    end

    starterCache[questId] = result or false
    return result
end

-- Pick the best (areaId -> uiMapID, x, y) coordinate from a QuestieDB spawns table,
-- preferring preferMapID and the spawn closest to (refX, refY) when given (0-100 coords).
local function PickBestSpawn(self, spawns, preferMapID, refX, refY)
    if type(spawns) ~= "table" then return nil, nil, nil end
    local bestMap, bestX, bestY, bestScore = nil, nil, nil, nil
    for areaId, coords in pairs(spawns) do
        local mapId = self:AreaToUiMapID(areaId)
        if mapId and type(coords) == "table" and #coords > 0 then
            local isPref = preferMapID and (mapId == preferMapID)
            for i = 1, math.min(#coords, 40) do
                local c = coords[i]
                if type(c) == "table" then
                    local x, y = tonumber(c[1]), tonumber(c[2])
                    if x and y and x >= 0 and y >= 0 and x <= 100 and y <= 100 then
                        local score = isPref and 0 or 1000000
                        if isPref and refX and refY then
                            local dx = x - refX
                            local dy = y - refY
                            score = dx * dx + dy * dy
                        else
                            score = score + i
                        end
                        if not bestScore or score < bestScore then
                            bestScore = score
                            bestMap, bestX, bestY = mapId, x, y
                        end
                    end
                end
            end
        end
    end
    return bestMap, bestX, bestY
end

function QDB:GetFinisherLocation(questId, preferMapID, refX, refY)
    questId = tonumber(questId)
    if not questId or questId <= 0 or not self:IsAvailable() then return nil end

    local finishedBy = SafeGet(questEntity, questId, "finishedBy")
    if type(finishedBy) ~= "table" then return nil end

    local factionChar = (UnitFactionGroup and UnitFactionGroup("player") == "Horde") and "H" or "A"
    local fallback = nil

    local npcs = finishedBy[1]
    if type(npcs) == "table" and npcEntity then
        for _, npcId in ipairs(npcs) do
            local friendly = SafeGet(npcEntity, npcId, "friendlyToFaction")
            if not friendly or friendly == "" or friendly:find(factionChar, 1, true) then
                local spawns = SafeGet(npcEntity, npcId, "spawns")
                local mapId, x, y = PickBestSpawn(self, spawns, preferMapID, refX, refY)
                if mapId and x and y then
                    local npcName = SafeGet(npcEntity, npcId, "name")
                    local entry = {
                        kind = "npc",
                        id = npcId,
                        name = npcName or ("NPC #" .. npcId),
                        mapID = mapId,
                        x = x,
                        y = y,
                    }
                    if not preferMapID or mapId == preferMapID then
                        return entry
                    elseif not fallback then
                        fallback = entry
                    end
                end
            end
        end
    end

    local objs = finishedBy[2]
    if type(objs) == "table" and objectEntity then
        for _, objId in ipairs(objs) do
            local spawns = SafeGet(objectEntity, objId, "spawns")
            local mapId, x, y = PickBestSpawn(self, spawns, preferMapID, refX, refY)
            if mapId and x and y then
                local objName = SafeGet(objectEntity, objId, "name")
                local entry = {
                    kind = "object",
                    id = objId,
                    name = objName or ("Object #" .. objId),
                    mapID = mapId,
                    x = x,
                    y = y,
                }
                if not preferMapID or mapId == preferMapID then
                    return entry
                elseif not fallback then
                    fallback = entry
                end
            end
        end
    end

    return fallback
end

-- Resolve raw QuestieDB objective entries (spawns tables) for extra quest-log / coord-less routing.
local function ResolveObjectiveRaw(self, questId)
    local cached = objectiveCache[questId]
    if cached ~= nil then
        return cached ~= false and cached or nil
    end
    local entries = {}
    local objs = SafeGet(questEntity, questId, "objectives")
    if type(objs) == "table" then
        -- [1] Creature objectives: { { npcId, text }, ... }
        if type(objs[1]) == "table" and npcEntity then
            for _, row in ipairs(objs[1]) do
                if type(row) == "table" and row[1] then
                    local npcId = row[1]
                    local spawns = SafeGet(npcEntity, npcId, "spawns")
                    if type(spawns) == "table" then
                        local nm = SafeGet(npcEntity, npcId, "name")
                        entries[#entries + 1] = {
                            kind = "npc",
                            id = npcId,
                            targetName = nm,
                            text = type(row[2]) == "string" and row[2] or nm,
                            spawnSets = { spawns },
                        }
                    end
                end
            end
        end
        -- [2] Object objectives: { { objId, text }, ... }
        if type(objs[2]) == "table" and objectEntity then
            for _, row in ipairs(objs[2]) do
                if type(row) == "table" and row[1] then
                    local objId = row[1]
                    local spawns = SafeGet(objectEntity, objId, "spawns")
                    if type(spawns) == "table" then
                        local nm = SafeGet(objectEntity, objId, "name")
                        entries[#entries + 1] = {
                            kind = "object",
                            id = objId,
                            targetName = nm,
                            text = type(row[2]) == "string" and row[2] or nm,
                            spawnSets = { spawns },
                        }
                    end
                end
            end
        end
        -- [3] Item objectives: { { itemId, text }, ... }
        if type(objs[3]) == "table" and itemEntity then
            for _, row in ipairs(objs[3]) do
                if type(row) == "table" and row[1] then
                    local itemId = row[1]
                    local spawnSets = {}
                    local targetName = nil
                    local npcDrops = SafeGet(itemEntity, itemId, "npcDrops")
                    if type(npcDrops) == "table" and npcEntity then
                        for i = 1, math.min(4, #npcDrops) do
                            local sp = SafeGet(npcEntity, npcDrops[i], "spawns")
                            if type(sp) == "table" then
                                spawnSets[#spawnSets + 1] = sp
                                if not targetName then
                                    targetName = SafeGet(npcEntity, npcDrops[i], "name")
                                end
                            end
                        end
                    end
                    local objDrops = SafeGet(itemEntity, itemId, "objectDrops")
                    if type(objDrops) == "table" and objectEntity and #spawnSets < 4 then
                        for i = 1, math.min(3, #objDrops) do
                            local sp = SafeGet(objectEntity, objDrops[i], "spawns")
                            if type(sp) == "table" then
                                spawnSets[#spawnSets + 1] = sp
                                if not targetName then
                                    targetName = SafeGet(objectEntity, objDrops[i], "name")
                                end
                            end
                        end
                    end
                    local vendors = SafeGet(itemEntity, itemId, "vendors")
                    if type(vendors) == "table" and npcEntity and #spawnSets == 0 then
                        for i = 1, math.min(2, #vendors) do
                            local sp = SafeGet(npcEntity, vendors[i], "spawns")
                            if type(sp) == "table" then
                                spawnSets[#spawnSets + 1] = sp
                                if not targetName then
                                    targetName = SafeGet(npcEntity, vendors[i], "name")
                                end
                            end
                        end
                    end
                    if #spawnSets > 0 then
                        local itemName = SafeGet(itemEntity, itemId, "name") or RA:GetItemName(itemId)
                        entries[#entries + 1] = {
                            kind = "item",
                            id = itemId,
                            targetName = targetName,
                            text = type(row[2]) == "string" and row[2] or itemName,
                            spawnSets = spawnSets,
                        }
                    end
                end
            end
        end
        -- [5] Kill credit objectives: { { { npcId1, ... }, rootNpcId, text }, ... }
        if type(objs[5]) == "table" and npcEntity then
            for _, row in ipairs(objs[5]) do
                if type(row) == "table" and type(row[1]) == "table" then
                    local spawnSets = {}
                    local targetName = nil
                    for i = 1, math.min(4, #row[1]) do
                        local sp = SafeGet(npcEntity, row[1][i], "spawns")
                        if type(sp) == "table" then
                            spawnSets[#spawnSets + 1] = sp
                            if not targetName then
                                targetName = SafeGet(npcEntity, row[1][i], "name")
                            end
                        end
                    end
                    if #spawnSets > 0 then
                        entries[#entries + 1] = {
                            kind = "npc",
                            id = row[2] or row[1][1],
                            targetName = targetName,
                            text = type(row[3]) == "string" and row[3] or targetName,
                            spawnSets = spawnSets,
                        }
                    end
                end
            end
        end
    end

    -- Exploration / triggerEnd fallback: { text, { [areaId] = { {x, y}, ... } } }
    local trig = SafeGet(questEntity, questId, "triggerEnd")
    if type(trig) == "table" and type(trig[2]) == "table" then
        entries[#entries + 1] = {
            kind = "trigger",
            text = type(trig[1]) == "string" and trig[1] or nil,
            spawnSets = { trig[2] },
        }
    end

    objectiveCache[questId] = (#entries > 0) and entries or false
    return #entries > 0 and entries or nil
end

function QDB:GetObjectiveLocations(questId, preferMapID, refX, refY)
    questId = tonumber(questId)
    if not questId or questId <= 0 or not self:IsAvailable() then return nil end

    local raw = ResolveObjectiveRaw(self, questId)
    if not raw then return nil end

    local out = {}
    for i = 1, #raw do
        local r = raw[i]
        local bestMap, bestX, bestY, bestDistSq = nil, nil, nil, nil
        for s = 1, #r.spawnSets do
            local m, x, y = PickBestSpawn(self, r.spawnSets[s], preferMapID, refX, refY)
            if m and x and y then
                local isPref = preferMapID and (m == preferMapID)
                local dSq = isPref and 0 or 1000000
                if isPref and refX and refY then
                    local dx, dy = x - refX, y - refY
                    dSq = dx * dx + dy * dy
                end
                if not bestDistSq or dSq < bestDistSq then
                    bestDistSq = dSq
                    bestMap, bestX, bestY = m, x, y
                end
            end
        end
        if bestMap and bestX and bestY then
            out[#out + 1] = {
                kind = r.kind,
                id = r.id,
                targetName = r.targetName,
                text = r.text,
                mapID = bestMap,
                x = bestX,
                y = bestY,
            }
        end
    end
    return #out > 0 and out or nil
end

function QDB:ClearCache()
    wipe(infoCache)
    wipe(starterCache)
    wipe(objectiveCache)
end
