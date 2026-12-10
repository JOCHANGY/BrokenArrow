local _, RA = ...

RA.RXPAdapter = {}
local Adapter = RA.RXPAdapter

local HBD = (LibStub and LibStub("HereBeDragons-2.0", true)) or RA.WorldMapMath
RA.HBD = HBD

local catalog = {}        -- array of metadata summaries
local catalogByKey = {}   -- [guideKey] = meta
local normalizedCache = {}-- [guideKey] = normalizedGuide
local hiddenHooks = {}    -- [frame] = true
local savedRXPPinsFlag = nil
local savedRXPArrowFlag = nil
local warmUpActive = false

local SKIP_TAGS = {
    isQuestTurnedIn = true,
    isQuestAvailable = true,
    isOnQuest = true,
    isNotOnQuest = true,
    isQuestComplete = true,
    isQuestNotComplete = true,
    maxlevel = true,
    zoneskip = true,
    subzoneskip = true,
    spellmissing = true,
    hideifcomplete = true,
    bindlocation = true,
}

local function GetRXP()
    return _G.RXP
end

function Adapter:IsRXPLoaded()
    local rxp = GetRXP()
    return type(rxp) == "table" and type(rxp.guides) == "table"
end

function Adapter:GetGuideCount()
    return #catalog
end

function Adapter:GetCatalog()
    return catalog
end

function Adapter:GetMeta(guideKey)
    return catalogByKey[guideKey]
end

local function CategorizeGuide(g)
    local grp = tostring(g.group or "")
    local sub = tostring(g.subgroup or "")
    local name = tostring(g.name or "")
    local combined = (grp .. " " .. sub .. " " .. name):lower()

    if g.farm or grp:sub(1, 1) == "+" then
        return "Farming"
    elseif combined:find("survival") or combined:find("hardcore") or g.hardcore then
        return "Survival / HC"
    elseif combined:find("dungeon") or g.enabledungeons then
        return "Dungeons"
    elseif combined:find("aoe") or combined:find("mage") then
        return "Class / AoE"
    elseif combined:find("skyborne") then
        return "Skyborne"
    elseif combined:find("attunement") or combined:find("0%.5") then
        return "Endgame / Chain"
    else
        return "Speedrun"
    end
end

local function MatchesPlayerFaction(g)
    local faction = UnitFactionGroup and UnitFactionGroup("player")
    if not faction or faction == "Neutral" then return true end
    local enabled = g.enabledFor
    if type(enabled) == "string" and enabled ~= "" then
        local hasA = enabled:find("Alliance", 1, true) ~= nil
        local hasH = enabled:find("Horde", 1, true) ~= nil
        if hasA and not hasH and faction ~= "Alliance" then return false end
        if hasH and not hasA and faction ~= "Horde" then return false end
    end
    local grp = tostring(g.group or "")
    if grp:find("(A)", 1, true) and faction ~= "Alliance" then return false end
    if grp:find("(H)", 1, true) and faction ~= "Horde" then return false end
    return true
end

function Adapter:RefreshIndex()
    local rxp = GetRXP()
    if not self:IsRXPLoaded() then return 0 end

    wipe(catalog)
    wipe(catalogByKey)

    local seen = {}
    local idxCount = 0

    for rawIndex, g in pairs(rxp.guides) do
        if type(g) == "table" and not g.empty and not g.internal and not g.disabled and g.name and g.group then
            local cleanGroup = tostring(g.group):gsub("^%*", "")
            local key = g.key or (cleanGroup .. "||" .. tostring(g.name))
            if not seen[key] and MatchesPlayerFaction(g) then
                seen[key] = true
                local minLvl, maxLvl = RA.TextFormatter:ParseLevelRange(g.name)
                if not minLvl and g.subgroup then
                    minLvl, maxLvl = RA.TextFormatter:ParseLevelRange(g.subgroup)
                end
                local meta = {
                    key = key,
                    rawIndex = rawIndex,
                    name = tostring(g.name),
                    group = cleanGroup,
                    rawGroup = tostring(g.group),
                    subgroup = g.subgroup and tostring(g.subgroup) or nil,
                    category = CategorizeGuide(g),
                    nextName = g.next and tostring(g.next) or nil,
                    defaultFor = g.defaultFor and tostring(g.defaultFor) or nil,
                    lowPrio = g.lowPrio ~= nil and g.lowPrio ~= false,
                    farm = g.farm == true or cleanGroup:sub(1, 1) == "+",
                    hardcore = g.hardcore == true or cleanGroup:lower():find("survival") ~= nil,
                    softcore = g.softcore == true,
                    imported = g.imported == true,
                    forever = g.forever ~= nil,
                    version = tonumber(g.version) or 0,
                    minLevel = minLvl,
                    maxLevel = maxLvl,
                    ref = g,
                    parsed = type(g.steps) == "table" and #g.steps > 0,
                }
                idxCount = idxCount + 1
                catalog[idxCount] = meta
                catalogByKey[key] = meta
            end
        end
    end

    table.sort(catalog, function(a, b)
        if (a.minLevel or 99) ~= (b.minLevel or 99) then
            return (a.minLevel or 99) < (b.minLevel or 99)
        end
        if (a.maxLevel or 99) ~= (b.maxLevel or 99) then
            return (a.maxLevel or 99) < (b.maxLevel or 99)
        end
        if a.group ~= b.group then
            return a.group < b.group
        end
        return a.name < b.name
    end)

    RA:Debug("RXPAdapter indexed %d guides", idxCount)
    return idxCount
end

function Adapter:FindNextGuideKey(normGuide)
    if not normGuide or not normGuide.nextName then return nil end
    local nextStr = normGuide.nextName
    -- RXP #next can be "Group\\GuideName" or just "GuideName" or semicolon-delimited alternatives
    for candidate in nextStr:gmatch("[^;]+") do
        candidate = candidate:gsub("^%s+", ""):gsub("%s+$", "")
        local grp, nm = candidate:match("^(.-)\\(.+)$")
        if not nm then
            grp = normGuide.group
            nm = candidate
        end
        -- Direct match
        for i = 1, #catalog do
            local m = catalog[i]
            if m.group == grp and m.name == nm then
                return m.key
            end
        end
        -- Match ignoring leading zero difference (e.g. 6-11 vs 06-11)
        local normNm = nm:gsub("^0+(%d)", "%1")
        for i = 1, #catalog do
            local m = catalog[i]
            if m.group == grp and m.name:gsub("^0+(%d)", "%1") == normNm then
                return m.key
            end
        end
        -- Any-group fallback with exact name
        for i = 1, #catalog do
            local m = catalog[i]
            if m.name == nm or m.name:gsub("^0+(%d)", "%1") == normNm then
                return m.key
            end
        end
    end
    return nil
end

local function ResolveCoords(el)
    local mapID = RA:SafeNum(el.zone)
    local x = RA:SafeNum(el.x)
    local y = RA:SafeNum(el.y)
    local wx = RA:SafeNum(el.wx)
    local wy = RA:SafeNum(el.wy)
    local instance = RA:SafeNum(el.instance)

    if HBD and (not wx or not wy) and mapID and x and y then
        local cwx, cwy, cinst = HBD:GetWorldCoordinatesFromZone(x / 100, y / 100, mapID)
        wx = wx or RA:SafeNum(cwx)
        wy = wy or RA:SafeNum(cwy)
        instance = instance or RA:SafeNum(cinst)
    elseif HBD and (not x or not y) and mapID and wx and wy then
        local zx, zy = HBD:GetZoneCoordinatesFromWorld(wx, wy, mapID)
        if zx and zy then
            x = zx * 100
            y = zy * 100
        end
    end

    if mapID and x and y then
        return {
            mapID = mapID,
            x = x,
            y = y,
            wx = wx,
            wy = wy,
            instance = instance,
            radius = RA:SafeNum(el.radius),
            lowPrio = el.lowPrio and true or false,
            hidePin = el.hidePin and true or false,
            persistent = el.persistent and true or false,
            title = RA:SafeStr(el.title) or RA:SafeStr(el.text),
        }
    end
    return nil
end

local function DeriveStepTitle(stepObj)
    if stepObj.rawTitle and stepObj.rawTitle ~= "" then
        return RA.TextFormatter:Truncate(RA.TextFormatter:StripMarkup(stepObj.rawTitle), 44)
    end
    for _, seg in ipairs(stepObj.segments) do
        if seg.questId and (seg.kind == "ACCEPT" or seg.kind == "TURNIN" or seg.kind == "OBJECTIVE") then
            local qName = RA.QuestState:GetQuestName(seg.questId)
            if qName then
                return RA.TextFormatter:Truncate(qName, 44)
            end
        end
    end
    for _, seg in ipairs(stepObj.segments) do
        if seg.kind ~= "NOTE" and seg.text and seg.text ~= "" then
            local clean = RA.TextFormatter:StripMarkup(seg.text)
            if clean ~= "" then
                return RA.TextFormatter:Truncate(clean, 44)
            end
        end
    end
    return "Step " .. tostring(stepObj.index)
end

local function NormalizeGuide(meta, rawGuide)
    local norm = {
        key = meta.key,
        name = meta.name,
        group = meta.group,
        subgroup = meta.subgroup,
        category = meta.category,
        nextName = rawGuide.next or meta.nextName,
        minLevel = meta.minLevel,
        maxLevel = meta.maxLevel,
        defaultFor = meta.defaultFor,
        lowPrio = meta.lowPrio,
        farm = meta.farm,
        hardcore = meta.hardcore,
        imported = meta.imported,
        steps = {},
        labels = {},
        questIds = {},         -- ordered unique questIds touched
        questSet = {},         -- [questId] = true
        acceptStepByQuest = {},-- [questId] = stepIndex
        turninStepByQuest = {},-- [questId] = stepIndex
        completeStepsByQuest = {},
        requiredItems = {},    -- [itemId] = lastStepIndex
        raw = rawGuide,
    }

    local rxp = GetRXP()
    local questCompleteItems = rxp and rxp.questCompleteItems or {}

    local rawSteps = rawGuide.steps or {}
    for sIdx = 1, #rawSteps do
        local rs = rawSteps[sIdx]
        if type(rs) == "table" then
            local stepObj = {
                index = sIdx,
                stepId = rs.stepId or sIdx,
                label = type(rs.label) == "string" and rs.label ~= "" and rs.label or nil,
                sticky = rs.sticky ~= nil,
                optional = rs.optional ~= nil,
                isLoop = rs.loop ~= nil,
                completewith = type(rs.completewith) == "string" and rs.completewith ~= "" and rs.completewith or nil,
                hidewindow = rs.hidewindow == true,
                requires = type(rs.requires) == "string" and rs.requires ~= "" and rs.requires or nil,
                rawTitle = type(rs.title) == "string" and rs.title or (type(rs.arrowtext) == "string" and rs.arrowtext or nil),
                segments = {},
                waypoints = {},
                conditions = {},
                questIds = {},
                questSet = {},
                targets = {},
                targetSet = {},
                activeItems = {},
                activeSpells = {},
                hasActionable = false,
                hasQuestAction = false,
                hasGrindXP = false,
                isTravelOnly = false,
            }

            if stepObj.label then
                norm.labels[stepObj.label] = sIdx
            end

            local function AddQuestRef(qid)
                qid = tonumber(qid)
                if not qid or qid <= 0 then return end
                if not stepObj.questSet[qid] then
                    stepObj.questSet[qid] = true
                    stepObj.questIds[#stepObj.questIds + 1] = qid
                end
                if not norm.questSet[qid] then
                    norm.questSet[qid] = true
                    norm.questIds[#norm.questIds + 1] = qid
                end
            end

            local function AddTarget(name)
                if type(name) ~= "string" then return end
                name = name:gsub("^%+", ""):gsub("^%s+", ""):gsub("%s+$", "")
                if name == "" or tonumber(name) then return end
                if not stepObj.targetSet[name] then
                    stepObj.targetSet[name] = true
                    stepObj.targets[#stepObj.targets + 1] = name
                end
            end

            local lastWaypoint = nil
            local rawElements = rs.elements or {}
            local segCount = 0

            for eIdx = 1, #rawElements do
                local el = rawElements[eIdx]
                if type(el) == "table" then
                    local tag = el.tag

                    if tag == "goto" or tag == "groundgoto" or tag == "flygoto" or tag == "waypoint" or tag == "pin" then
                        local wp = ResolveCoords(el)
                        if wp then
                            wp.isPinOnly = (tag == "pin")
                            wp.isGoto = (tag == "goto" or tag == "groundgoto" or tag == "flygoto")
                            wp.isWaypoint = (tag == "waypoint")
                            stepObj.waypoints[#stepObj.waypoints + 1] = wp
                            if not wp.isPinOnly then
                                lastWaypoint = wp
                            end
                            -- If goto has explicit text (rare), add as TRAVEL segment
                            if wp.isGoto and not el.textOnly and el.text and el.text ~= "" then
                                segCount = segCount + 1
                                stepObj.segments[segCount] = {
                                    key = stepObj.stepId .. ":" .. eIdx,
                                    kind = "TRAVEL",
                                    tag = tag,
                                    text = el.text,
                                    mapID = wp.mapID,
                                    x = wp.x,
                                    y = wp.y,
                                    wx = wp.wx,
                                    wy = wp.wy,
                                    instance = wp.instance,
                                    radius = wp.radius or 14,
                                    actionable = true,
                                }
                                stepObj.hasActionable = true
                            end
                        end

                    elseif tag == "target" or tag == "mob" or tag == "unitscan" then
                        local list = el.unitlist or el.targets or el.mobs
                        if type(list) == "table" then
                            for _, tName in ipairs(list) do
                                AddTarget(tName)
                            end
                        end
                        if el.text and el.text ~= "" then
                            segCount = segCount + 1
                            stepObj.segments[segCount] = {
                                key = stepObj.stepId .. ":" .. eIdx,
                                kind = "NOTE",
                                tag = tag,
                                text = el.text,
                                actionable = false,
                                waypoint = lastWaypoint,
                            }
                        end

                    elseif tag == "use" or tag == "usespell" then
                        if type(el.activeItems) == "table" then
                            for id, _ in pairs(el.activeItems) do
                                if tag == "usespell" then
                                    stepObj.activeSpells[id] = true
                                else
                                    stepObj.activeItems[id] = true
                                    norm.requiredItems[id] = sIdx
                                end
                            end
                        end
                        if el.text and el.text ~= "" then
                            segCount = segCount + 1
                            stepObj.segments[segCount] = {
                                key = stepObj.stepId .. ":" .. eIdx,
                                kind = "NOTE",
                                tag = tag,
                                text = el.text,
                                actionable = false,
                                waypoint = lastWaypoint,
                            }
                        end

                    elseif SKIP_TAGS[tag] then
                        stepObj.conditions[#stepObj.conditions + 1] = {
                            tag = tag,
                            questId = el.questId,
                            questIds = el.questIds,
                            reverse = el.reverse == true,
                            level = el.level,
                            xp = el.xp,
                            ref = el.ref,
                            zone = el.zone,
                            id = el.id,
                            location = el.location,
                            flags = el.flags,
                        }

                    elseif tag == "accept" or tag == "daily" then
                        local qid = tonumber(el.questId)
                        AddQuestRef(qid)
                        if qid and not norm.acceptStepByQuest[qid] then
                            norm.acceptStepByQuest[qid] = sIdx
                        end
                        segCount = segCount + 1
                        stepObj.segments[segCount] = {
                            key = stepObj.stepId .. ":" .. eIdx,
                            kind = "ACCEPT",
                            tag = tag,
                            questId = qid,
                            text = el.text or "",
                            optional = stepObj.optional or el.optional == true,
                            textOnly = el.textOnly == true,
                            actionable = not el.textOnly,
                            waypoint = lastWaypoint,
                        }
                        if not el.textOnly then
                            stepObj.hasActionable = true
                            stepObj.hasQuestAction = true
                        end

                    elseif tag == "turnin" or tag == "dailyturnin" then
                        local qid = tonumber(el.questId)
                        AddQuestRef(qid)
                        if qid then
                            norm.turninStepByQuest[qid] = sIdx
                        end
                        segCount = segCount + 1
                        stepObj.segments[segCount] = {
                            key = stepObj.stepId .. ":" .. eIdx,
                            kind = "TURNIN",
                            tag = tag,
                            questId = qid,
                            reward = tonumber(el.reward),
                            skipIfMissing = el.skipIfMissing == true,
                            text = el.text or "",
                            optional = stepObj.optional or el.optional == true,
                            textOnly = el.textOnly == true,
                            actionable = not el.textOnly,
                            waypoint = lastWaypoint,
                        }
                        if not el.textOnly then
                            stepObj.hasActionable = true
                            stepObj.hasQuestAction = true
                        end

                    elseif tag == "complete" then
                        local qid = tonumber(el.questId)
                        AddQuestRef(qid)
                        if qid then
                            norm.completeStepsByQuest[qid] = norm.completeStepsByQuest[qid] or {}
                            norm.completeStepsByQuest[qid][#norm.completeStepsByQuest[qid] + 1] = sIdx
                            local qItem = questCompleteItems[qid]
                            if type(qItem) == "table" then
                                for _, iid in pairs(qItem) do
                                    stepObj.activeItems[iid] = true
                                    norm.requiredItems[iid] = sIdx
                                end
                            elseif type(qItem) == "number" then
                                stepObj.activeItems[qItem] = true
                                norm.requiredItems[qItem] = sIdx
                            end
                        end
                        segCount = segCount + 1
                        stepObj.segments[segCount] = {
                            key = stepObj.stepId .. ":" .. eIdx,
                            kind = "OBJECTIVE",
                            tag = tag,
                            questId = qid,
                            objIndex = tonumber(el.obj),
                            objMax = tonumber(el.objMax),
                            skipIfMissing = el.skipIfMissing == true,
                            text = (el.rawtext and el.rawtext ~= "" and el.rawtext) or el.text or "",
                            optional = stepObj.optional or el.optional == true,
                            textOnly = el.textOnly == true,
                            actionable = not el.textOnly,
                            waypoint = lastWaypoint,
                        }
                        if not el.textOnly then
                            stepObj.hasActionable = true
                            stepObj.hasQuestAction = true
                        end

                    elseif tag == "collect" or tag == "buy" then
                        local itemId = tonumber(el.id)
                        local qid = tonumber(el.questId)
                        if qid and qid > 0 then AddQuestRef(qid) end
                        if itemId and itemId > 0 then
                            norm.requiredItems[itemId] = sIdx
                        end
                        segCount = segCount + 1
                        stepObj.segments[segCount] = {
                            key = stepObj.stepId .. ":" .. eIdx,
                            kind = tag == "buy" and "VENDOR" or "COLLECT",
                            tag = tag,
                            itemId = itemId,
                            itemName = el.itemName,
                            qty = tonumber(el.qty) or 1,
                            questId = qid,
                            includeBank = el.includeBank == true,
                            ignoreTurnIn = el.ignoreTurnIn == true,
                            text = el.text or "",
                            textOnly = el.textOnly == true,
                            actionable = not el.textOnly,
                            waypoint = lastWaypoint,
                        }
                        if not el.textOnly then
                            stepObj.hasActionable = true
                            if qid and qid > 0 then stepObj.hasQuestAction = true end
                        end

                    elseif tag == "destroy" or tag == "abandon" then
                        local qid = tonumber(el.questId)
                        segCount = segCount + 1
                        stepObj.segments[segCount] = {
                            key = stepObj.stepId .. ":" .. eIdx,
                            kind = tag == "abandon" and "ABANDON" or "ITEM",
                            tag = tag,
                            questId = qid,
                            itemId = tonumber(el.id),
                            text = el.text or (tag == "abandon" and "Abandon quest" or "Destroy item"),
                            actionable = not el.textOnly,
                            waypoint = lastWaypoint,
                        }
                        if not el.textOnly then stepObj.hasActionable = true end

                    elseif tag == "xp" or tag == "xpto60" then
                        if el.skipstep then
                            stepObj.conditions[#stepObj.conditions + 1] = {
                                tag = "xp",
                                level = el.level,
                                xp = el.xp or 0,
                                reverse = el.reverseLogic == true,
                                ref = el.ref,
                            }
                        else
                            segCount = segCount + 1
                            stepObj.segments[segCount] = {
                                key = stepObj.stepId .. ":" .. eIdx,
                                kind = "GRIND",
                                tag = tag,
                                level = tonumber(el.level),
                                xp = tonumber(el.xp) or 0,
                                reverse = el.reverseLogic == true,
                                text = el.text or el.rawtext or ("Grind to level " .. tostring(el.level or "")),
                                actionable = not el.textOnly,
                                waypoint = lastWaypoint,
                            }
                            if not el.textOnly then
                                stepObj.hasActionable = true
                                stepObj.hasGrindXP = true
                            end
                        end

                    elseif tag == "fly" then
                        segCount = segCount + 1
                        stepObj.segments[segCount] = {
                            key = stepObj.stepId .. ":" .. eIdx,
                            kind = "FLY",
                            tag = tag,
                            location = el.location,
                            text = el.text or "",
                            actionable = not el.textOnly,
                            waypoint = lastWaypoint,
                        }
                        if not el.textOnly then stepObj.hasActionable = true end

                    elseif tag == "fp" then
                        segCount = segCount + 1
                        stepObj.segments[segCount] = {
                            key = stepObj.stepId .. ":" .. eIdx,
                            kind = "FP",
                            tag = tag,
                            fpId = el.fpId,
                            location = el.text,
                            text = el.text or "",
                            actionable = not el.textOnly,
                            waypoint = lastWaypoint,
                        }
                        if not el.textOnly then stepObj.hasActionable = true end

                    elseif tag == "home" then
                        segCount = segCount + 1
                        stepObj.segments[segCount] = {
                            key = stepObj.stepId .. ":" .. eIdx,
                            kind = "HOME",
                            tag = tag,
                            location = el.location,
                            text = el.text or "",
                            actionable = not el.textOnly,
                            waypoint = lastWaypoint,
                        }
                        if not el.textOnly then stepObj.hasActionable = true end

                    elseif tag == "hs" or tag == "hsbatching" then
                        stepObj.activeItems[6948] = true -- Hearthstone
                        local _, classToken = UnitClass("player")
                        if classToken == "SHAMAN" then
                            stepObj.activeSpells[556] = true -- Astral Recall
                        end
                        segCount = segCount + 1
                        stepObj.segments[segCount] = {
                            key = stepObj.stepId .. ":" .. eIdx,
                            kind = "HEARTH",
                            tag = tag,
                            text = el.text or "Use Hearthstone",
                            actionable = true,
                            waypoint = lastWaypoint,
                        }
                        stepObj.hasActionable = true

                    elseif tag == "vendor" then
                        segCount = segCount + 1
                        stepObj.segments[segCount] = {
                            key = stepObj.stepId .. ":" .. eIdx,
                            kind = "VENDOR",
                            tag = tag,
                            text = el.text or "Vendor trash",
                            actionable = not el.textOnly,
                            waypoint = lastWaypoint,
                        }
                        if not el.textOnly then stepObj.hasActionable = true end

                    elseif tag == "train" or tag == "trainer" then
                        segCount = segCount + 1
                        stepObj.segments[segCount] = {
                            key = stepObj.stepId .. ":" .. eIdx,
                            kind = "TRAIN",
                            tag = tag,
                            spellId = tonumber(el.id),
                            text = el.text or "",
                            actionable = not el.textOnly,
                            waypoint = lastWaypoint,
                        }
                        if not el.textOnly then stepObj.hasActionable = true end

                    elseif tag == "deathskip" then
                        segCount = segCount + 1
                        stepObj.segments[segCount] = {
                            key = stepObj.stepId .. ":" .. eIdx,
                            kind = "TRAVEL",
                            tag = tag,
                            text = el.text or "Die and spirit rez at Spirit Healer (death skip)",
                            actionable = true,
                            waypoint = lastWaypoint,
                        }
                        stepObj.hasActionable = true

                    elseif tag == "zone" or tag == "subzone" then
                        segCount = segCount + 1
                        stepObj.segments[segCount] = {
                            key = stepObj.stepId .. ":" .. eIdx,
                            kind = "TRAVEL",
                            tag = tag,
                            zone = el.zone,
                            text = el.text or "Travel to zone",
                            actionable = not el.textOnly,
                            waypoint = lastWaypoint,
                        }
                        if not el.textOnly then stepObj.hasActionable = true end

                    elseif el.text and el.text ~= "" then
                        -- Pure descriptive text / instruction line (`>> ...` or `+...`)
                        segCount = segCount + 1
                        stepObj.segments[segCount] = {
                            key = stepObj.stepId .. ":" .. eIdx,
                            kind = (el.textOnly == false) and "ACTION" or "NOTE",
                            tag = tag or "text",
                            text = el.text,
                            actionable = (el.textOnly == false),
                            waypoint = lastWaypoint,
                        }
                        if el.textOnly == false then
                            stepObj.hasActionable = true
                        end
                    end
                end
            end

            -- If step has waypoints but zero actionable segments (e.g. pure travel step), synthesize one clean TRAVEL segment
            if not stepObj.hasActionable and #stepObj.waypoints > 0 and not stepObj.hidewindow then
                local wp = stepObj.waypoints[1]
                local travelText = ""
                if #stepObj.segments > 0 and stepObj.segments[1].kind == "NOTE" then
                    travelText = stepObj.segments[1].text
                    table.remove(stepObj.segments, 1)
                end
                table.insert(stepObj.segments, 1, {
                    key = stepObj.stepId .. ":travel",
                    kind = "TRAVEL",
                    tag = "goto",
                    text = travelText,
                    mapID = wp.mapID,
                    x = wp.x,
                    y = wp.y,
                    wx = wp.wx,
                    wy = wp.wy,
                    instance = wp.instance,
                    radius = wp.radius or 18,
                    actionable = true,
                    waypoint = wp,
                })
                stepObj.hasActionable = true
                stepObj.isTravelOnly = true
            end

            -- Mark primary waypoint for step
            for i = 1, #stepObj.waypoints do
                local wp = stepObj.waypoints[i]
                if not wp.isPinOnly and not wp.lowPrio then
                    stepObj.primaryWaypoint = wp
                    break
                end
            end
            stepObj.primaryWaypoint = stepObj.primaryWaypoint or stepObj.waypoints[1]
            stepObj.title = DeriveStepTitle(stepObj)

            norm.steps[sIdx] = stepObj
        end
    end

    -- Resolve #completewith references to step indices
    for sIdx = 1, #norm.steps do
        local st = norm.steps[sIdx]
        if st.completewith then
            if st.completewith == "next" then
                st.completeWithStep = math.min(#norm.steps, sIdx + 1)
            elseif norm.labels[st.completewith] then
                st.completeWithStep = norm.labels[st.completewith]
            end
        end
    end

    -- Build map of held turn-ins (quests completed much earlier than turned in)
    norm.heldTurnInStep = norm.turninStepByQuest

    return norm
end

function Adapter:GetGuide(guideKey)
    if not guideKey then return nil end
    if normalizedCache[guideKey] then
        return normalizedCache[guideKey]
    end

    local meta = catalogByKey[guideKey]
    if not meta then
        self:RefreshIndex()
        meta = catalogByKey[guideKey]
    end
    if not meta then return nil end

    local rxp = GetRXP()
    if not rxp then return nil end

    local rawGuide = meta.ref
    if (not rawGuide or not rawGuide.steps) and type(rxp.FetchGuide) == "function" then
        local ok, fetched = pcall(rxp.FetchGuide, rxp, rawGuide)
        if ok and type(fetched) == "table" and type(fetched.steps) == "table" then
            rawGuide = fetched
            meta.ref = fetched
            meta.parsed = true
        end
    end

    if not rawGuide or type(rawGuide.steps) ~= "table" or #rawGuide.steps == 0 then
        return nil
    end

    local norm = NormalizeGuide(meta, rawGuide)
    normalizedCache[guideKey] = norm
    return norm
end

function Adapter:InvalidateGuideCache(guideKey)
    if guideKey then
        normalizedCache[guideKey] = nil
    else
        wipe(normalizedCache)
    end
end

-- Spread lazy parsing of all guides across frames so opening Smart Guide Picker never freezes UI
function Adapter:WarmUpGuidesAsync(filterFn, onProgress, onDone)
    if warmUpActive then return end
    warmUpActive = true

    local queue = {}
    for i = 1, #catalog do
        local m = catalog[i]
        if not filterFn or filterFn(m) then
            queue[#queue + 1] = m
        end
    end

    local total = #queue
    local cursor = 0
    local BATCH = 2

    local function StepBatch()
        local processed = 0
        while cursor < total and processed < BATCH do
            cursor = cursor + 1
            local m = queue[cursor]
            if not normalizedCache[m.key] then
                self:GetGuide(m.key)
            end
            processed = processed + 1
        end
        if onProgress then
            pcall(onProgress, cursor, total)
        end
        if cursor < total then
            C_Timer.After(0.02, StepBatch)
        else
            warmUpActive = false
            if onDone then
                pcall(onDone)
            end
        end
    end

    C_Timer.After(0, StepBatch)
end

-- Optionally sync RXP's active guide if the user enables RXP automation interoperability
function Adapter:SyncToRXP(normGuide, stepIndex)
    if not (RA.db and RA.db.profile and RA.db.profile.rxp and RA.db.profile.rxp.syncRXPGuide) then
        return
    end
    local rxp = GetRXP()
    if not (rxp and normGuide and normGuide.raw) then return end
    if (not rxp.currentGuide or rxp.currentGuide.key ~= normGuide.key) and type(rxp.LoadGuide) == "function" then
        pcall(rxp.LoadGuide, rxp, normGuide.raw)
    end
    if stepIndex and type(rxp.SetStep) == "function" and rxp.currentGuide and rxp.currentGuide.key == normGuide.key then
        pcall(rxp.SetStep, rxp, stepIndex)
    end
    self:ApplyNativeUIVisibility()
end

--------------------------------------------------------------------------------
-- Non-destructive hiding/restoring of native RXPGuides UI, Arrow, and Map Pins
--------------------------------------------------------------------------------

local function SuppressFrame(frame, shouldHide)
    if not frame or type(frame) ~= "table" or not frame.Hide then return end
    if frame.IsForbidden and frame:IsForbidden() then return end

    if not hiddenHooks[frame] then
        hiddenHooks[frame] = true
        pcall(hooksecurefunc, frame, "Show", function(f)
            if f._raSuppressed and not (InCombatLockdown and InCombatLockdown() and f:IsProtected()) then
                f:Hide()
            end
        end)
    end

    frame._raSuppressed = shouldHide and true or false
    if shouldHide then
        if not (InCombatLockdown and InCombatLockdown() and frame:IsProtected()) then
            frame:Hide()
        end
    else
        if not (InCombatLockdown and InCombatLockdown() and frame:IsProtected()) then
            if frame.IsFeatureEnabled then
                local ok, enabled = pcall(frame.IsFeatureEnabled)
                if ok and enabled then frame:Show() end
            else
                frame:Show()
            end
        end
    end
end

function Adapter:ApplyNativeUIVisibility()
    local rxp = GetRXP()
    if not rxp or not (RA.db and RA.db.profile and RA.db.profile.rxp) then return end
    local cfg = RA.db.profile.rxp

    if rxp.RXPFrame then
        SuppressFrame(rxp.RXPFrame, cfg.hideNativeUI)
    end
    if rxp.activeItemFrame then
        SuppressFrame(rxp.activeItemFrame, cfg.hideNativeUI)
    end
    if rxp.v2 and type(rxp.v2.GetGuideWindow) == "function" then
        local ok, v2Win = pcall(rxp.v2.GetGuideWindow, rxp.v2)
        if ok and v2Win then
            local rawFrame = v2Win.frame or v2Win
            SuppressFrame(rawFrame, cfg.hideNativeUI)
        end
    end
    if rxp.v2 and rxp.v2.activeStepsFrame then
        SuppressFrame(rxp.v2.activeStepsFrame.frame or rxp.v2.activeStepsFrame, cfg.hideNativeUI)
    end
    if type(rxp.enabledFrames) == "table" then
        for name, frame in pairs(rxp.enabledFrames) do
            if name == "arrowFrame" then
                SuppressFrame(frame, cfg.hideNativeArrow)
            elseif name ~= "levelingTracker" then
                SuppressFrame(frame, cfg.hideNativeUI)
            end
        end
    end
    if rxp.arrowFrame then
        SuppressFrame(rxp.arrowFrame, cfg.hideNativeArrow)
    end

    -- Softly manage RXP arrow / map pin flags while keeping original value restorable in session
    if rxp.settings and rxp.settings.profile then
        if cfg.hideNativePins then
            if savedRXPPinsFlag == nil then
                savedRXPPinsFlag = rxp.settings.profile.disableMapPins and true or false
            end
            rxp.settings.profile.disableMapPins = true
            if type(rxp.HideMapPins) == "function" then
                pcall(rxp.HideMapPins)
            end
        elseif savedRXPPinsFlag ~= nil then
            rxp.settings.profile.disableMapPins = savedRXPPinsFlag
            savedRXPPinsFlag = nil
            if type(rxp.UpdateMap) == "function" then
                pcall(rxp.UpdateMap, true)
            end
        end

        if cfg.hideNativeArrow then
            if savedRXPArrowFlag == nil then
                savedRXPArrowFlag = rxp.settings.profile.disableArrow and true or false
            end
            rxp.settings.profile.disableArrow = true
        elseif savedRXPArrowFlag ~= nil then
            rxp.settings.profile.disableArrow = savedRXPArrowFlag
            savedRXPArrowFlag = nil
        end
    end
end

function Adapter:ToggleNativeRXP()
    local cfg = RA.db.profile.rxp
    local newHide = not cfg.hideNativeUI
    cfg.hideNativeUI = newHide
    cfg.hideNativeArrow = newHide
    cfg.hideNativePins = newHide
    self:ApplyNativeUIVisibility()
    RA:Print(newHide and "RestedXP native UI hidden." or "RestedXP native UI shown.")
end

function Adapter:IsFlightPathKnown(fpId, locationText)
    if fpId and _G.RXPCData and _G.RXPCData.flightPaths and _G.RXPCData.flightPaths[fpId] then
        return true
    end
    if type(locationText) == "string" and locationText ~= "" then
        local up = locationText:upper()
        if RA.charDB and RA.charDB.knownFlightPoints then
            for knownName in pairs(RA.charDB.knownFlightPoints) do
                if up:find(knownName, 1, true) or knownName:find(up, 1, true) then
                    return true
                end
            end
        end
        if _G.RXPCData and type(_G.RXPCData.flightPaths) == "table" then
            for _, fpName in pairs(_G.RXPCData.flightPaths) do
                if type(fpName) == "string" and fpName ~= "" then
                    local fup = fpName:upper()
                    if up:find(fup, 1, true) then
                        return true
                    end
                end
            end
        end
    end
    return false
end

function Adapter:GetRXPQuestDB()
    local rxp = GetRXP()
    return rxp and rxp.QuestDB or nil
end

function Adapter:IsSkipPreReq(questId)
    local rxp = GetRXP()
    return rxp and rxp.skipPreReq and rxp.skipPreReq[questId] ~= nil
end
