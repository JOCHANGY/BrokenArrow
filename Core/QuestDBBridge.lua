local _, RA = ...

RA.QuestDBBridge = {}
local QDB = RA.QuestDBBridge

local libQDB
local questEntity
local npcEntity
local objectEntity
local itemEntity
local areaToUiMap
local subZoneToParent
local legacyZoneDB
local legacyZoneDBChecked = false
local legacyZoneDBUsesSelf = nil
local dungeonZones
local questXPDB
local available = false
local usingEmbedded = false

-- Soft per-quest memo so hot loops stay O(1)
local infoCache = {}
local starterCache = {}
local objectiveCache = {}
local objectiveClustersCache = {}
local zoneIndex = {}        -- [uiMapID] = { qid1, qid2, ... }
local zoneIndexReady = false
local zoneIndexBuilding = false
local zoneIndexDone = 0
local zoneIndexTotal = 0
local zoneIndexCallbacks = {}
local zoneIndexRetries = 0
local MAX_ZONE_INDEX_RETRIES = 12
local legacyQuestieDB = nil

local function IsLegacyDBReady()
    if not legacyQuestieDB then return true end
    local src = legacyQuestieDB.QuestPointers or legacyQuestieDB.questData
    return type(src) == "table" and next(src) ~= nil
end

local REPEATABLE_FLAG = 1 -- specialFlags bit 0 = repeatable in Questie/CMaNGOS schema

local TRADESKILL_SORTS = {
    [-24]  = true, -- Herbalism
    [-101] = true, -- Fishing
    [-121] = true, -- Blacksmithing
    [-181] = true, -- Alchemy
    [-182] = true, -- Leatherworking
    [-201] = true, -- Engineering
    [-264] = true, -- Tailoring
    [-304] = true, -- Cooking
    [-324] = true, -- First Aid
    [-371] = true, -- Inscription
    [-373] = true, -- Jewelcrafting
}

local EVENT_SORTS = {
    [-22]  = true, -- Seasonal
    [-366] = true, -- Lunar Festival
    [-369] = true, -- Midsummer
    [-370] = true, -- Brewfest
    [-374] = true, -- Noblegarden
    [-375] = true, -- Pilgrim's Bounty
    [-376] = true, -- Love is in the Air
    [-404] = true, -- Children's Week
    [-41]  = true, -- Day of the Dead
}

local RACE_ID_BY_FILE = {
    Human = 1, Orc = 2, Dwarf = 3, NightElf = 4, Scourge = 5,
    Tauren = 6, Gnome = 7, Troll = 8, Goblin = 9, BloodElf = 10, Draenei = 11,
}

local CLASS_ID_BY_FILE = {
    WARRIOR = 1, PALADIN = 2, HUNTER = 3, ROGUE = 4, PRIEST = 5,
    DEATHKNIGHT = 6, SHAMAN = 7, MAGE = 8, WARLOCK = 9, MONK = 10, DRUID = 11,
}

local function DecodeIntMapInto(raw, dst)
    if type(raw) == "table" then
        local any = false
        for k, v in pairs(raw) do
            local nk, nv = tonumber(k), tonumber(v)
            if nk and nv then
                dst[nk] = nv
                any = true
            end
        end
        return any
    elseif type(raw) == "string" then
        local any = false
        for line in raw:gmatch("[^\r\n]+") do
            local k, v = line:match("^%s*%[(%-?%d+)%]%s*=%s*(%-?%d+)")
            if k and v then
                dst[tonumber(k)] = tonumber(v)
                any = true
            end
        end
        if not any then
            local stripped = raw:gsub("%-%-[^\r\n]*", "")
            for k, v in stripped:gmatch("%[(%-?%d+)%]%s*=%s*(%-?%d+)") do
                dst[tonumber(k)] = tonumber(v)
                any = true
            end
        end
        return any
    end
    return false
end

local function LoadZoneIntMap(zoneDB, baseKey, overrideKey)
    local zp = type(zoneDB.private) == "table" and zoneDB.private or nil
    local baseRaw = (zp and zp[baseKey]) or zoneDB[baseKey]
    local overRaw = (zp and zp[overrideKey]) or zoneDB[overrideKey]
    if baseRaw == nil and overRaw == nil then return nil end
    local out = {}
    local okBase = DecodeIntMapInto(baseRaw, out)
    local okOver = DecodeIntMapInto(overRaw, out)
    return (okBase or okOver) and out or nil
end

local function AttachLibQuestieDB(lib, isEmbedded)
    libQDB = lib
    usingEmbedded = isEmbedded == true
    questEntity = libQDB.Quest
    npcEntity = libQDB.Npc
    objectEntity = libQDB.Object
    itemEntity = libQDB.Item
    available = true

    if libQDB.Support and type(libQDB.Support.Get) == "function" then
        local ok, zoneDB = pcall(libQDB.Support.Get, "ZoneDB")
        if ok and type(zoneDB) == "table" then
            -- QuestieDB v1.1+ stores ZoneDB lookup maps as serialized "return { ... }" strings
            areaToUiMap = LoadZoneIntMap(zoneDB, "areaIdToUiMapId", "areaIdToUiMapIdOverride")
            subZoneToParent = LoadZoneIntMap(zoneDB, "subZoneToParentZone", "subZoneToParentZoneOverride")
            if not areaToUiMap and type(zoneDB.GetUiMapIdByAreaId) == "function" then
                legacyZoneDB = zoneDB
                legacyZoneDBChecked = true
                legacyZoneDBUsesSelf = nil
            end
            if zoneDB.private and type(zoneDB.private.dungeons) == "table" then
                dungeonZones = zoneDB.private.dungeons
            elseif type(zoneDB.dungeons) == "table" then
                dungeonZones = zoneDB.dungeons
            end
        end
        local okXP, qxp = pcall(libQDB.Support.Get, "QuestXP")
        if okXP and type(qxp) == "table" and type(qxp.db) == "table" then
            questXPDB = qxp.db
        end
    end
    RA:Debug("QuestDBBridge connected to %s (%s)",
        usingEmbedded and "embedded Forever DB" or "external LibQuestieDB",
        tostring(libQDB.readMode or "unknown"))
end

function QDB:Initialize()
    local extLib = nil
    usingEmbedded = false
    if type(_G.GetLibQuestieDB) == "function" then
        local okLib, lib = pcall(_G.GetLibQuestieDB, 6, RA.ADDON_NAME)
        if not (okLib and type(lib) == "table") then
            okLib, lib = pcall(_G.GetLibQuestieDB, 5, RA.ADDON_NAME)
        end
        if okLib and type(lib) == "table" then
            extLib = lib
        end
    end
    if not extLib then
        extLib = _G.LibQuestieDB
    end
    if type(extLib) == "table" and extLib.Quest and type(extLib.Quest.Get) == "function" then
        AttachLibQuestieDB(extLib, false)
    elseif type(_G.QuestDB) == "table" and type(_G.QuestDB.Get) == "function" then
        questEntity = _G.QuestDB
        npcEntity = _G.NpcDB
        objectEntity = _G.ObjectDB
        itemEntity = _G.ItemDB
        available = true
        RA:Debug("QuestDBBridge connected to global QuestDB")
    elseif _G.QuestieLoader and type(_G.QuestieLoader.ImportModule) == "function" then
        -- Legacy Questie (< v12) fallback adapter wrapping QueryQuestSingle / QueryNPCSingle
        local ok, qdbMod = pcall(_G.QuestieLoader.ImportModule, _G.QuestieLoader, "QuestieDB")
        if ok and type(qdbMod) == "table" and type(qdbMod.QueryQuestSingle) == "function" then
            legacyQuestieDB = qdbMod
            questEntity = {
                Get = function(id, key) return qdbMod.QueryQuestSingle(id, key) end,
                Exists = function(id) return qdbMod.QueryQuestSingle(id, "name") ~= nil end,
                GetAllIds = function()
                    local ids = {}
                    local src = qdbMod.QuestPointers or qdbMod.questData
                    if type(src) == "table" then
                        for qid in pairs(src) do
                            if type(qid) == "number" and qid > 0 then
                                ids[#ids + 1] = qid
                            end
                        end
                    end
                    return ids
                end,
            }
            if type(qdbMod.QueryNPCSingle) == "function" then
                npcEntity = { Get = function(id, key) return qdbMod.QueryNPCSingle(id, key) end }
            end
            if type(qdbMod.QueryObjectSingle) == "function" then
                objectEntity = { Get = function(id, key) return qdbMod.QueryObjectSingle(id, key) end }
            end
            if type(qdbMod.QueryItemSingle) == "function" then
                itemEntity = { Get = function(id, key) return qdbMod.QueryItemSingle(id, key) end }
            end
            available = true
            RA:Debug("QuestDBBridge connected to legacy QuestieDB module")
        end
    elseif type(RA.EmbeddedQuestieDB) == "table" and RA.EmbeddedQuestieDB.Quest and type(RA.EmbeddedQuestieDB.Quest.Get) == "function" then
        AttachLibQuestieDB(RA.EmbeddedQuestieDB, true)
    else
        available = false
        RA:Debug("QuestDBBridge: QuestieDB not loaded; using route graph & live API fallback")
    end
end

function QDB:IsAvailable()
    if not available and (_G.GetLibQuestieDB or _G.LibQuestieDB or _G.QuestDB or _G.QuestieLoader or RA.EmbeddedQuestieDB) then
        self:Initialize()
    end
    return available
end

function QDB:GetBackendLabel()
    if not self:IsAvailable() then return "Not loaded" end
    if libQDB then
        local zTag = areaToUiMap and "zones OK" or "no zone map"
        if usingEmbedded then
            return "Built-in Forever DB (" .. zTag .. ")"
        end
        return "LibQuestieDB (" .. tostring(libQDB.readMode or "loaded") .. ", " .. zTag .. ")"
    elseif legacyQuestieDB then
        return "Questie (legacy)"
    end
    return "QuestDB"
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
    if areaToUiMap then
        local direct = areaToUiMap[areaId]
        if direct ~= nil then
            return direct > 0 and direct or nil
        end
        if subZoneToParent then
            local cur = areaId
            for _ = 1, 4 do
                local parent = subZoneToParent[cur]
                if not parent or parent == cur then break end
                local mapped = areaToUiMap[parent]
                if mapped ~= nil then
                    areaToUiMap[areaId] = mapped
                    return mapped > 0 and mapped or nil
                end
                cur = parent
            end
        end
    end
    -- Try Questie ZoneDB module if Questie is loaded (memoized so bulk indexing stays fast)
    if not legacyZoneDBChecked then
        legacyZoneDBChecked = true
        if _G.QuestieLoader and _G.QuestieLoader.ImportModule then
            local ok, zdb = pcall(_G.QuestieLoader.ImportModule, _G.QuestieLoader, "ZoneDB")
            if ok and type(zdb) == "table" and type(zdb.GetUiMapIdByAreaId) == "function" then
                legacyZoneDB = zdb
            end
        end
    end
    if legacyZoneDB then
        local ok2, mapId
        if legacyZoneDBUsesSelf ~= false then
            ok2, mapId = pcall(legacyZoneDB.GetUiMapIdByAreaId, legacyZoneDB, areaId)
            if ok2 and type(mapId) == "number" and mapId > 0 then
                legacyZoneDBUsesSelf = true
            end
        end
        if legacyZoneDBUsesSelf ~= true and not (ok2 and type(mapId) == "number" and mapId > 0) then
            ok2, mapId = pcall(legacyZoneDB.GetUiMapIdByAreaId, areaId)
            if ok2 and type(mapId) == "number" and mapId > 0 then
                legacyZoneDBUsesSelf = false
            end
        end
        if ok2 and type(mapId) == "number" and mapId > 0 then
            areaToUiMap = areaToUiMap or {}
            areaToUiMap[areaId] = mapId
            return mapId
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

    if not self:IsAvailable() or not IsLegacyDBReady() then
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

function QDB:IsTradeSkillQuest(questId)
    local info = self:GetQuestInfo(questId)
    if not info then return false end
    return TRADESKILL_SORTS[info.zoneOrSort] == true
end

function QDB:IsEventQuest(questId)
    local info = self:GetQuestInfo(questId)
    if not info then return false end
    return EVENT_SORTS[info.zoneOrSort] == true
end

function QDB:MatchesPlayerRaceAndClass(questId)
    local info = self:GetQuestInfo(questId)
    if not info then return true end

    local reqRaces = tonumber(info.requiredRaces) or 0
    if reqRaces > 0 and bit and bit.band and bit.lshift and UnitRace then
        local _, raceFile, raceID = UnitRace("player")
        raceID = RA:SafeNum(raceID) or (raceFile and RACE_ID_BY_FILE[raceFile])
        if raceID and raceID >= 1 and raceID <= 30 then
            local mask = bit.lshift(1, raceID - 1)
            if bit.band(reqRaces, mask) == 0 then
                return false
            end
        end
    end

    local reqClasses = tonumber(info.requiredClasses) or 0
    if reqClasses > 0 and bit and bit.band and bit.lshift and UnitClass then
        local _, classFile, classID = UnitClass("player")
        classID = RA:SafeNum(classID) or (classFile and CLASS_ID_BY_FILE[classFile])
        if classID and classID >= 1 and classID <= 30 then
            local mask = bit.lshift(1, classID - 1)
            if bit.band(reqClasses, mask) == 0 then
                return false
            end
        end
    end

    return true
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

function QDB:GetStarterLocation(questId, preferMapID, refX, refY)
    questId = tonumber(questId)
    if not questId or questId <= 0 or not self:IsAvailable() or not IsLegacyDBReady() then return nil end

    if not preferMapID then
        local cached = starterCache[questId]
        if cached ~= nil then
            return cached ~= false and cached or nil
        end
    end

    local startedBy = SafeGet(questEntity, questId, "startedBy")
    local result, fallback = nil, nil
    if type(startedBy) == "table" then
        -- startedBy = { npcIds?, objectIds?, itemIds? }
        local npcs = startedBy[1]
        if type(npcs) == "table" and #npcs > 0 and npcEntity then
            local factionChar = (UnitFactionGroup and UnitFactionGroup("player") == "Horde") and "H" or "A"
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
                            result = entry
                            break
                        elseif not fallback then
                            fallback = entry
                        end
                    end
                end
            end
        end

        if not result then
            local objs = startedBy[2]
            if type(objs) == "table" and #objs > 0 and objectEntity then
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
                            result = entry
                            break
                        elseif not fallback then
                            fallback = entry
                        end
                    end
                end
            end
        end

        if not result and not fallback then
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

    result = result or fallback
    if not preferMapID then
        starterCache[questId] = result or false
    end
    return result
end

function QDB:GetFinisherLocation(questId, preferMapID, refX, refY)
    questId = tonumber(questId)
    if not questId or questId <= 0 or not self:IsAvailable() or not IsLegacyDBReady() then return nil end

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
                            npcIds = { [npcId] = true },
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
                    local npcIds = {}
                    if type(npcDrops) == "table" and npcEntity then
                        for i = 1, math.min(4, #npcDrops) do
                            local nid = npcDrops[i]
                            local sp = SafeGet(npcEntity, nid, "spawns")
                            if type(sp) == "table" then
                                spawnSets[#spawnSets + 1] = sp
                                npcIds[nid] = true
                                if not targetName then
                                    targetName = SafeGet(npcEntity, nid, "name")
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
                            npcIds = npcIds,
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
                    local npcIds = {}
                    local targetName = nil
                    for i = 1, math.min(4, #row[1]) do
                        local nid = row[1][i]
                        local sp = SafeGet(npcEntity, nid, "spawns")
                        if type(sp) == "table" then
                            spawnSets[#spawnSets + 1] = sp
                            npcIds[nid] = true
                            if not targetName then
                                targetName = SafeGet(npcEntity, nid, "name")
                            end
                        end
                    end
                    if #spawnSets > 0 then
                        entries[#entries + 1] = {
                            kind = "npc",
                            id = row[2] or row[1][1],
                            npcIds = npcIds,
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
    if not questId or questId <= 0 or not self:IsAvailable() or not IsLegacyDBReady() then return nil end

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

--------------------------------------------------------------------------------
-- Multi-spawn density clusters per objective (for Generalized TSP camp selection)
--------------------------------------------------------------------------------

local function ClusterMapPoints(points, radiusPct, maxClusters)
    local rSq = radiusPct * radiusPct
    local clusters = {}
    for i = 1, #points do
        local pt = points[i]
        local px, py = pt[1], pt[2]
        local best, bestDSq = nil, nil
        for c = 1, #clusters do
            local cl = clusters[c]
            local dx = cl.x - px
            local dy = cl.y - py
            local dSq = dx * dx + dy * dy
            if dSq <= rSq and (not bestDSq or dSq < bestDSq) then
                bestDSq = dSq
                best = cl
            end
        end
        if best then
            local n = best.count + 1
            best.x = (best.x * best.count + px) / n
            best.y = (best.y * best.count + py) / n
            best.count = n
        else
            clusters[#clusters + 1] = { x = px, y = py, count = 1 }
        end
    end
    table.sort(clusters, function(a, b)
        if a.count ~= b.count then return a.count > b.count end
        if a.x ~= b.x then return a.x < b.x end
        return a.y < b.y
    end)
    if #clusters > maxClusters then
        for i = maxClusters + 1, #clusters do
            clusters[i] = nil
        end
    end
    return clusters
end

function QDB:GetObjectiveCandidateClusters(questId, preferMapID, maxClusters, clusterRadiusPct)
    questId = tonumber(questId)
    if not questId or questId <= 0 or not self:IsAvailable() or not IsLegacyDBReady() then return nil end
    maxClusters = maxClusters or 5
    clusterRadiusPct = clusterRadiusPct or 6.5

    local cacheKey = tostring(questId) .. ":" .. tostring(preferMapID or 0) .. ":" .. tostring(maxClusters)
    local cached = objectiveClustersCache[cacheKey]
    if cached ~= nil then
        return cached ~= false and cached or nil
    end

    local raw = ResolveObjectiveRaw(self, questId)
    if not raw then
        objectiveClustersCache[cacheKey] = false
        return nil
    end

    local out = {}
    for i = 1, #raw do
        local r = raw[i]
        local ptsByMap = {}
        local countByMap = {}
        for s = 1, #r.spawnSets do
            local sp = r.spawnSets[s]
            if type(sp) == "table" then
                for areaId, coords in pairs(sp) do
                    local mapId = self:AreaToUiMapID(areaId)
                    if mapId and type(coords) == "table" then
                        local bucket = ptsByMap[mapId]
                        if not bucket then
                            bucket = {}
                            ptsByMap[mapId] = bucket
                            countByMap[mapId] = 0
                        end
                        for ci = 1, math.min(60, #coords) do
                            local c = coords[ci]
                            local cx = type(c) == "table" and tonumber(c[1]) or nil
                            local cy = type(c) == "table" and tonumber(c[2]) or nil
                            if cx and cy and cx >= 0 and cx <= 100 and cy >= 0 and cy <= 100 then
                                local n = countByMap[mapId] + 1
                                bucket[n] = { cx, cy }
                                countByMap[mapId] = n
                            end
                        end
                    end
                end
            end
        end

        local chosenMap = (preferMapID and countByMap[preferMapID] and countByMap[preferMapID] > 0) and preferMapID or nil
        if not chosenMap then
            local bestCnt = 0
            for mapId, cnt in pairs(countByMap) do
                if cnt > bestCnt then
                    bestCnt = cnt
                    chosenMap = mapId
                end
            end
        end

        if chosenMap and ptsByMap[chosenMap] then
            local cls = ClusterMapPoints(ptsByMap[chosenMap], clusterRadiusPct, maxClusters)
            local list = {}
            for ci = 1, #cls do
                list[ci] = {
                    mapID = chosenMap,
                    x = cls[ci].x,
                    y = cls[ci].y,
                    count = cls[ci].count,
                }
            end
            if #list > 0 then
                out[#out + 1] = {
                    kind = r.kind,
                    id = r.id,
                    npcIds = r.npcIds,
                    targetName = r.targetName,
                    text = r.text,
                    mapID = chosenMap,
                    clusters = list,
                }
            end
        end
    end

    objectiveClustersCache[cacheKey] = (#out > 0) and out or false
    return #out > 0 and out or nil
end

--------------------------------------------------------------------------------
-- Quest XP lookup & level-scaled chain value (for Orienteering XP/min scoring)
--------------------------------------------------------------------------------

local function EnsureQuestXPDB()
    if questXPDB then return questXPDB end
    if libQDB and libQDB.Support and type(libQDB.Support.Get) == "function" then
        local ok, qxp = pcall(libQDB.Support.Get, "QuestXP")
        if ok and type(qxp) == "table" and type(qxp.db) == "table" then
            questXPDB = qxp.db
            return questXPDB
        end
    end
    if _G.QuestieLoader and type(_G.QuestieLoader.ImportModule) == "function" then
        local ok, qxp = pcall(_G.QuestieLoader.ImportModule, _G.QuestieLoader, "QuestXP")
        if ok and type(qxp) == "table" and type(qxp.db) == "table" then
            questXPDB = qxp.db
            return questXPDB
        end
    end
    return nil
end

function QDB:GetQuestXP(questId)
    questId = tonumber(questId)
    if not questId or questId <= 0 then return nil, nil end
    local db = EnsureQuestXPDB()
    if not db then return nil, nil end
    local entry = db[questId]
    if type(entry) == "table" then
        local qLvl = tonumber(entry[1])
        local xp = tonumber(entry[2])
        if xp and xp > 0 then
            return xp, (qLvl and qLvl > 0) and qLvl or nil
        end
    elseif type(entry) == "number" and entry > 0 then
        return entry, self:GetQuestLevel(questId)
    end
    return nil, nil
end

function QDB:GetScaledQuestXP(questId, playerLevel)
    local baseXP, xpLevel = self:GetQuestXP(questId)
    if not baseXP then return nil end
    playerLevel = playerLevel or (UnitLevel and UnitLevel("player")) or 1
    local qLevel = xpLevel or self:GetQuestLevel(questId) or playerLevel
    local over = playerLevel - qLevel
    local mult = 1.0
    if over >= 10 then
        mult = 0.10
    elseif over == 9 then
        mult = 0.20
    elseif over == 8 then
        mult = 0.40
    elseif over == 7 then
        mult = 0.60
    elseif over == 6 then
        mult = 0.80
    end
    return math.floor(baseXP * mult + 0.5)
end

function QDB:GetChainXPValue(questId, playerLevel, maxDepth, decay)
    local rootXP = self:GetScaledQuestXP(questId, playerLevel)
    if not rootXP then return nil end
    maxDepth = maxDepth or 2
    decay = decay or 0.45

    local total = rootXP
    local visited = { [questId] = true }
    local curId = questId
    local factor = decay
    local QS = RA.QuestState

    for _ = 1, maxDepth do
        local nextId = self:GetNextQuestInChain(curId)
        if not nextId or visited[nextId] or (QS and QS:IsCompleted(nextId)) then
            break
        end
        visited[nextId] = true
        local nXP = self:GetScaledQuestXP(nextId, playerLevel)
        if nXP and nXP > 0 then
            total = total + nXP * factor
        end
        curId = nextId
        factor = factor * decay
    end

    return math.floor(total + 0.5), rootXP
end

--------------------------------------------------------------------------------
-- Asynchronous per-uiMapID quest starter index (for standalone Dynamic Zone mode)
--------------------------------------------------------------------------------

function QDB:IsZoneIndexReady()
    return zoneIndexReady
end

function QDB:IsZoneIndexBuilding()
    return zoneIndexBuilding
end

function QDB:GetZoneIndexProgress()
    return zoneIndexDone, zoneIndexTotal
end

function QDB:GetZoneQuestIds(uiMapID)
    if not (zoneIndexReady and uiMapID) then return nil end
    return zoneIndex[uiMapID]
end

local function CollectAllQuestIds()
    if not questEntity then return nil end
    if type(questEntity.GetAllIds) == "function" then
        local ok, raw = pcall(questEntity.GetAllIds, false)
        if ok and type(raw) == "table" then
            if #raw > 0 then
                -- Copy read-only shared list so we never mutate LibQuestieDB internals
                local out = {}
                for i = 1, #raw do
                    local id = tonumber(raw[i])
                    if id and id > 0 then out[#out + 1] = id end
                end
                return out
            else
                -- Some builds return a hashmap when argument is ignored
                local out = {}
                for k, v in pairs(raw) do
                    local id = (type(k) == "number" and v) and k or tonumber(v)
                    if id and id > 0 then out[#out + 1] = id end
                end
                if #out > 0 then return out end
            end
        end
    end
    if type(questEntity.GetAllIds) == "function" then
        local ok, hmap = pcall(questEntity.GetAllIds, true)
        if ok and type(hmap) == "table" then
            local out = {}
            for qid in pairs(hmap) do
                if type(qid) == "number" and qid > 0 then
                    out[#out + 1] = qid
                end
            end
            if #out > 0 then return out end
        end
    end
    return nil
end

function QDB:EnsureZoneIndexAsync(onDone)
    if zoneIndexReady then
        if onDone then pcall(onDone) end
        return true
    end
    if not self:IsAvailable() then
        return false
    end
    if onDone then
        zoneIndexCallbacks[#zoneIndexCallbacks + 1] = onDone
    end
    if zoneIndexBuilding then
        return true
    end

    local allIds = CollectAllQuestIds()
    if not allIds or #allIds == 0 then
        if zoneIndexRetries < MAX_ZONE_INDEX_RETRIES then
            zoneIndexRetries = zoneIndexRetries + 1
            zoneIndexBuilding = true
            C_Timer.After(1.0, function()
                if not zoneIndexBuilding or zoneIndexReady then return end
                zoneIndexBuilding = false
                self:EnsureZoneIndexAsync(nil)
            end)
            return true
        end
        zoneIndexBuilding = false
        zoneIndexReady = true
        zoneIndexDone = 0
        zoneIndexTotal = 0
        local cbs = zoneIndexCallbacks
        zoneIndexCallbacks = {}
        for i = 1, #cbs do pcall(cbs[i]) end
        return false
    end

    if zoneIndexRetries > 0 then
        -- Discard any negative lookup entries cached while QuestieDB was still compiling
        wipe(infoCache)
        wipe(starterCache)
        wipe(objectiveCache)
        wipe(objectiveClustersCache)
        zoneIndexRetries = 0
    end

    wipe(zoneIndex)
    zoneIndexBuilding = true
    zoneIndexDone = 0
    zoneIndexTotal = #allIds

    local factionChar = (UnitFactionGroup and UnitFactionGroup("player") == "Horde") and "H" or "A"
    local cursor = 0
    local BATCH = 350

    local function AddToMap(mapId, qid, seenMaps)
        if not mapId or seenMaps[mapId] then return end
        seenMaps[mapId] = true
        local bucket = zoneIndex[mapId]
        if not bucket then
            bucket = {}
            zoneIndex[mapId] = bucket
        end
        bucket[#bucket + 1] = qid
    end

    local function ProcessBatch()
        local processed = 0
        while cursor < zoneIndexTotal and processed < BATCH do
            cursor = cursor + 1
            processed = processed + 1
            local qid = allIds[cursor]
            local startedBy = SafeGet(questEntity, qid, "startedBy")
            if type(startedBy) == "table" then
                local seenMaps = {}
                local addedAny = false
                local npcs = startedBy[1]
                if type(npcs) == "table" and #npcs > 0 and npcEntity then
                    for i = 1, #npcs do
                        local npcId = npcs[i]
                        local friendly = SafeGet(npcEntity, npcId, "friendlyToFaction")
                        if not friendly or friendly == "" or friendly:find(factionChar, 1, true) then
                            local spawns = SafeGet(npcEntity, npcId, "spawns")
                            if type(spawns) == "table" then
                                for areaId in pairs(spawns) do
                                    local mapId = self:AreaToUiMapID(areaId)
                                    if mapId then
                                        AddToMap(mapId, qid, seenMaps)
                                        addedAny = true
                                    end
                                end
                            end
                        end
                    end
                end
                local objs = startedBy[2]
                if type(objs) == "table" and #objs > 0 and objectEntity then
                    for i = 1, #objs do
                        local spawns = SafeGet(objectEntity, objs[i], "spawns")
                        if type(spawns) == "table" then
                            for areaId in pairs(spawns) do
                                local mapId = self:AreaToUiMapID(areaId)
                                if mapId then
                                    AddToMap(mapId, qid, seenMaps)
                                    addedAny = true
                                end
                            end
                        end
                    end
                end
                if not addedAny then
                    local zos = SafeGet(questEntity, qid, "zoneOrSort")
                    if type(zos) == "number" and zos > 0 then
                        local items = startedBy[3]
                        if type(items) == "table" and #items > 0 then
                            local mapId = self:AreaToUiMapID(zos)
                            if mapId then AddToMap(mapId, qid, seenMaps) end
                        end
                    end
                end
            end
        end

        zoneIndexDone = cursor
        if cursor < zoneIndexTotal then
            C_Timer.After(0, ProcessBatch)
        else
            zoneIndexBuilding = false
            zoneIndexReady = true
            RA:Debug("QuestDBBridge indexed %d quests across zones", zoneIndexTotal)
            local cbs = zoneIndexCallbacks
            zoneIndexCallbacks = {}
            for i = 1, #cbs do pcall(cbs[i]) end
        end
    end

    C_Timer.After(0, ProcessBatch)
    return true
end

function QDB:ClearCache()
    wipe(infoCache)
    wipe(starterCache)
    wipe(objectiveCache)
    wipe(objectiveClustersCache)
    wipe(zoneIndex)
    zoneIndexReady = false
    zoneIndexBuilding = false
    zoneIndexDone = 0
    zoneIndexTotal = 0
    zoneIndexRetries = 0
end
