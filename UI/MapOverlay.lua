local _, RA = ...

RA.MapOverlay = {}
local MO = RA.MapOverlay

local TEX_FILL = RA.MEDIA_PATH .. "CircleFill.tga"
local TEX_RING = RA.MEDIA_PATH .. "CircleRing.tga"
local TEX_GLOW = RA.MEDIA_PATH .. "BadgeGlow.tga"

local MINIMAP_INTERVAL = 0.08
local ARROW_COS = math.cos(math.rad(28))
local ARROW_SIN = math.sin(math.rad(28))

local MINIMAP_DIAMETER_YARDS = {
    outdoor = { [0] = 466.67, [1] = 400, [2] = 333.33, [3] = 266.67, [4] = 200, [5] = 133.33 },
    indoor  = { [0] = 300,    [1] = 240, [2] = 180,    [3] = 120,    [4] = 80,  [5] = 50     },
}

local CAT_COLORS = {
    QUEST     = { 0.98, 0.80, 0.18 }, -- gold (accept / quest)
    READY     = { 0.29, 0.87, 0.50 }, -- emerald (ready turn-in)
    HUB       = { 0.31, 0.85, 0.78 }, -- teal (mixed turn-in + accept hub)
    OBJECTIVE = { 0.66, 0.36, 0.98 }, -- violet (objectives / loot)
    TRAVEL    = { 0.20, 0.80, 0.94 }, -- cyan (travel / fly / hearth)
    TOWN      = { 0.38, 0.65, 0.98 }, -- blue (vendor / train / hub util)
    CATCHUP   = { 0.10, 0.85, 0.58 }, -- bright mint
    QUEUED    = { 0.56, 0.64, 0.75 }, -- muted slate (queued preview)
}

local PIN_LEVEL_KEYS = {
    "PIN_FRAME_LEVEL_DEFAULT",
    "PIN_FRAME_LEVEL_MAP_EXPLORATION",
    "PIN_FRAME_LEVEL_MAP_HIGHLIGHT",
    "PIN_FRAME_LEVEL_FOG_OF_WAR",
    "PIN_FRAME_LEVEL_QUEST_BLOB",
    "PIN_FRAME_LEVEL_AREA_POI",
    "PIN_FRAME_LEVEL_STORY_LINE",
    "PIN_FRAME_LEVEL_VIGNETTE",
    "PIN_FRAME_LEVEL_QUEST_OFFER",
    "PIN_FRAME_LEVEL_QUEST_PING",
    "PIN_FRAME_LEVEL_ACTIVE_QUEST",
    "PIN_FRAME_LEVEL_SUPER_TRACKED_QUEST",
    "PIN_FRAME_LEVEL_SUPER_TRACKED_MAP_PIN",
    "PIN_FRAME_LEVEL_WAYPOINT_LOCATION",
    "PIN_FRAME_LEVEL_FLIGHT_POINT",
    "PIN_FRAME_LEVEL_GROUP_MEMBER",
    "PIN_FRAME_LEVEL_TOPMOST",
}

local worldLayer, minimapLayer
local worldHooked = false
local worldDirty = true
local minimapDirty = true
local routeData = { pins = {}, loops = {} }
local mapSizeCache = {}
local mapInstanceCache = {}
local minimapElapsed = 0
local lastMMState = {}
local lastWorldState = {}
local lastProjectedCount = 0

--------------------------------------------------------------------------------
-- Geometry & coordinate projection helpers
--------------------------------------------------------------------------------

local function GetMapSizeYards(mapID)
    if not mapID then return nil, nil end
    local c = mapSizeCache[mapID]
    if c then return c[1], c[2] end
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

local function GetMapInstance(mapID)
    if not (mapID and RA.HBD and RA.HBD.GetWorldCoordinatesFromZone) then return nil end
    local cached = mapInstanceCache[mapID]
    if cached ~= nil then
        return cached ~= false and cached or nil
    end
    local mapType = nil
    if C_Map and C_Map.GetMapInfo then
        local mi = C_Map.GetMapInfo(mapID)
        mapType = mi and RA:SafeNum(mi.mapType) or nil
    end
    -- Only enforce instance checks on continent/zone/micro maps (not Cosmic=0 / World=1)
    if mapType and mapType < 2 then
        mapInstanceCache[mapID] = false
        return nil
    end
    local _, _, inst = RA.HBD:GetWorldCoordinatesFromZone(0.5, 0.5, mapID)
    inst = RA:SafeNum(inst)
    mapInstanceCache[mapID] = inst or false
    return inst
end

local function ProjectToMap(wp, targetMapID, allowOutside)
    if not (wp and targetMapID) then return nil, nil end
    if wp.mapID == targetMapID and wp.x and wp.y then
        return wp.x / 100, wp.y / 100
    end

    -- Lazily hydrate world coords if missing
    local wx, wy, wpInst = wp.wx, wp.wy, wp.instance
    if RA.HBD and (not wx or not wy) and wp.mapID and wp.x and wp.y then
        local hwx, hwy, hinst = RA.HBD:GetWorldCoordinatesFromZone(wp.x / 100, wp.y / 100, wp.mapID)
        wx = RA:SafeNum(hwx)
        wy = RA:SafeNum(hwy)
        wpInst = wpInst or RA:SafeNum(hinst)
        if wx and wy then
            wp.wx = wx
            wp.wy = wy
            wp.instance = wpInst
        end
    end

    if RA.HBD and wx and wy then
        local targetInst = GetMapInstance(targetMapID)
        if not (wpInst and targetInst and wpInst ~= targetInst) then
            local zx, zy = RA.HBD:GetZoneCoordinatesFromWorld(wx, wy, targetMapID, allowOutside)
            zx, zy = RA:SafeNum(zx), RA:SafeNum(zy)
            if zx and zy and (allowOutside or (zx >= 0 and zx <= 1 and zy >= 0 and zy <= 1)) then
                return zx, zy
            end
        end
    end

    if C_Map and C_Map.GetWorldPosFromMapPos and C_Map.GetMapPosFromWorldPos and CreateVector2D and wp.mapID and wp.x and wp.y then
        local ok, inst, worldPos = pcall(C_Map.GetWorldPosFromMapPos, wp.mapID, CreateVector2D(wp.x / 100, wp.y / 100))
        if ok and RA:SafeNum(inst) and worldPos then
            local ok2, resMap, mapPos = pcall(C_Map.GetMapPosFromWorldPos, inst, worldPos, targetMapID)
            if ok2 and resMap == targetMapID and mapPos then
                local px, py = mapPos:GetXY()
                px, py = RA:SafeNum(px), RA:SafeNum(py)
                if px and py and (allowOutside or (px >= 0 and px <= 1 and py >= 0 and py <= 1)) then
                    return px, py
                end
            end
        end
    end
    return nil, nil
end

-- Clip line segment (x1,y1)-(x2,y2) to circle centered at (0,0) with radius R
local function ClipSegmentToCircle(x1, y1, x2, y2, R)
    local dx, dy = x2 - x1, y2 - y1
    local a = dx * dx + dy * dy
    if a < 1e-6 then
        if x1 * x1 + y1 * y1 <= R * R then return x1, y1, x2, y2 end
        return nil
    end
    local b = 2 * (x1 * dx + y1 * dy)
    local c = x1 * x1 + y1 * y1 - R * R
    local disc = b * b - 4 * a * c
    if disc < 0 then return nil end
    local s = math.sqrt(disc)
    local t0 = (-b - s) / (2 * a)
    local t1 = (-b + s) / (2 * a)
    if t1 < 0 or t0 > 1 then return nil end
    t0 = math.max(0, t0)
    t1 = math.min(1, t1)
    if t1 - t0 < 1e-4 then return nil end
    return x1 + t0 * dx, y1 + t0 * dy, x1 + t1 * dx, y1 + t1 * dy
end

--------------------------------------------------------------------------------
-- Reusable primitive pool per layer (with ordered sub-frames: areas < lines < pins)
--------------------------------------------------------------------------------

local function CreateLayerPool(parent, lineDrawLayer)
    local layer = CreateFrame("Frame", nil, parent)
    layer:SetAllPoints(parent)
    layer:EnableMouse(false)

    local areaFrame = CreateFrame("Frame", nil, layer)
    areaFrame:SetAllPoints(layer)
    areaFrame:EnableMouse(false)

    local routeFrame = CreateFrame("Frame", nil, layer)
    routeFrame:SetAllPoints(layer)
    routeFrame:EnableMouse(false)

    local pinFrame = CreateFrame("Frame", nil, layer)
    pinFrame:SetAllPoints(layer)
    pinFrame:EnableMouse(false)

    layer.areaFrame = areaFrame
    layer.routeFrame = routeFrame
    layer.pinFrame = pinFrame
    layer.lineDrawLayer = lineDrawLayer or "OVERLAY"
    layer.lines = {}
    layer.usedLines = 0
    layer.pins = {}
    layer.usedPins = 0
    layer.areas = {}
    layer.usedAreas = 0
    return layer
end

local function SyncSubFrameLevels(layer, baseLevel, compact)
    layer:SetFrameLevel(baseLevel)
    layer.areaFrame:SetFrameLevel(baseLevel)
    layer.routeFrame:SetFrameLevel(baseLevel + (compact and 1 or 2))
    layer.pinFrame:SetFrameLevel(baseLevel + (compact and 2 or 5))
end

local function ResetLayer(layer)
    layer.usedLines = 0
    layer.usedPins = 0
    layer.usedAreas = 0
end

local function HideUnused(layer)
    for i = layer.usedLines + 1, #layer.lines do layer.lines[i]:Hide() end
    for i = layer.usedPins + 1, #layer.pins do layer.pins[i]:Hide() end
    for i = layer.usedAreas + 1, #layer.areas do layer.areas[i]:Hide() end
end

local function AcquireLine(layer, sublayer)
    layer.usedLines = layer.usedLines + 1
    local line = layer.lines[layer.usedLines]
    if not line then
        line = layer.routeFrame:CreateLine(nil, layer.lineDrawLayer)
        layer.lines[layer.usedLines] = line
    end
    line:SetDrawLayer(layer.lineDrawLayer, sublayer or 1)
    line:Show()
    return line
end

local function DrawSegment(layer, anchor, point, x1, y1, x2, y2, thickness, r, g, b, a, sublayer)
    local line = AcquireLine(layer, sublayer)
    line:SetThickness(math.max(1.0, thickness))
    line:SetColorTexture(r, g, b, a)
    line:SetStartPoint(point, anchor, x1, y1)
    line:SetEndPoint(point, anchor, x2, y2)
end

local function DrawArrowChevron(layer, anchor, point, tipX, tipY, ux, uy, hLen, thick, outline, color)
    local rx, ry = -ux * hLen, -uy * hLen
    local lx1 = tipX + rx * ARROW_COS - ry * ARROW_SIN
    local ly1 = tipY + rx * ARROW_SIN + ry * ARROW_COS
    local lx2 = tipX + rx * ARROW_COS + ry * ARROW_SIN
    local ly2 = tipY - rx * ARROW_SIN + ry * ARROW_COS
    DrawSegment(layer, anchor, point, tipX, tipY, lx1, ly1, outline, 0, 0, 0, 0.78 * color[4], 0)
    DrawSegment(layer, anchor, point, tipX, tipY, lx2, ly2, outline, 0, 0, 0, 0.78 * color[4], 0)
    DrawSegment(layer, anchor, point, tipX, tipY, lx1, ly1, thick, color[1], color[2], color[3], color[4], 1)
    DrawSegment(layer, anchor, point, tipX, tipY, lx2, ly2, thick, color[1], color[2], color[3], color[4], 1)
end

local function DrawDashedRoute(layer, anchor, point, x1, y1, x2, y2, style, scale, color, drawHead, drawMidHeads)
    local dx, dy = x2 - x1, y2 - y1
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 6 then return end

    local ux, uy = dx / len, dy / len
    local dash = style.dash * scale
    local gap = style.gap * scale
    local stride = dash + gap
    local count = math.min(style.maxDashes, math.ceil(len / stride))
    local stepStride = len / math.max(1, count)
    local effDash = math.min(dash, stepStride * 0.65)
    local thick = style.thick * scale
    local outline = style.outline * scale

    local trimEnd = drawHead and math.min(len * 0.35, style.head * scale * 0.7) or 0
    local maxD = math.max(0, len - trimEnd)

    local d = 0
    local drawn = 0
    while d < maxD and drawn < style.maxDashes do
        local d2 = math.min(d + effDash, maxD)
        if d2 - d >= 1.5 then
            local ax, ay = x1 + ux * d, y1 + uy * d
            local bx, by = x1 + ux * d2, y1 + uy * d2
            DrawSegment(layer, anchor, point, ax, ay, bx, by, outline, 0, 0, 0, 0.75 * color[4], 0)
            DrawSegment(layer, anchor, point, ax, ay, bx, by, thick, color[1], color[2], color[3], color[4], 1)
            drawn = drawn + 1
        end
        d = d + stride
    end

    local hLen = style.head * scale
    if drawHead and len >= hLen * 1.4 then
        local tipX = x2 - ux * (style.tipInset * scale)
        local tipY = y2 - uy * (style.tipInset * scale)
        DrawArrowChevron(layer, anchor, point, tipX, tipY, ux, uy, hLen, thick, outline, color)
    end

    -- Extra mid-leg directional chevrons on long World Map legs so route direction reads at a glance
    if drawMidHeads and len >= 140 * scale then
        local midHLen = hLen * 0.85
        if len >= 310 * scale then
            DrawArrowChevron(layer, anchor, point, x1 + ux * (len * 0.33), y1 + uy * (len * 0.33), ux, uy, midHLen, thick, outline, color)
            DrawArrowChevron(layer, anchor, point, x1 + ux * (len * 0.67), y1 + uy * (len * 0.67), ux, uy, midHLen, thick, outline, color)
        else
            DrawArrowChevron(layer, anchor, point, x1 + ux * (len * 0.50), y1 + uy * (len * 0.50), ux, uy, midHLen, thick, outline, color)
        end
    end
end

local function AcquireArea(layer)
    layer.usedAreas = layer.usedAreas + 1
    local area = layer.areas[layer.usedAreas]
    if not area then
        area = CreateFrame("Frame", nil, layer.areaFrame)
        area:EnableMouse(false)
        local fill = area:CreateTexture(nil, "BACKGROUND", nil, 1)
        fill:SetAllPoints()
        fill:SetTexture(TEX_FILL)
        area.fill = fill
        local ring = area:CreateTexture(nil, "BACKGROUND", nil, 2)
        ring:SetAllPoints()
        ring:SetTexture(TEX_RING)
        area.ring = ring
        layer.areas[layer.usedAreas] = area
    end
    area:Show()
    return area
end

local function AcquirePin(layer, interactive)
    layer.usedPins = layer.usedPins + 1
    local pin = layer.pins[layer.usedPins]
    if not pin then
        pin = CreateFrame(interactive and "Button" or "Frame", nil, layer.pinFrame)
        local glow = pin:CreateTexture(nil, "BACKGROUND")
        glow:SetTexture(TEX_GLOW)
        glow:SetPoint("CENTER")
        glow:Hide()
        pin.glow = glow

        local border = pin:CreateTexture(nil, "BORDER")
        border:SetTexture(TEX_FILL)
        border:SetAllPoints()
        border:SetVertexColor(0.04, 0.06, 0.09, 0.95)
        pin.border = border

        local disc = pin:CreateTexture(nil, "ARTWORK")
        disc:SetTexture(TEX_FILL)
        disc:SetPoint("TOPLEFT", 2, -2)
        disc:SetPoint("BOTTOMRIGHT", -2, 2)
        pin.disc = disc

        local num = pin:CreateFontString(nil, "OVERLAY")
        num:SetFont(RA.Theme.FONT, 10, "OUTLINE")
        num:SetPoint("CENTER", 0, 0)
        num:SetTextColor(1, 1, 1, 1)
        pin.num = num

        if interactive then
            pin:EnableMouse(true)
            pin:RegisterForClicks("LeftButtonUp")
            pin:SetScript("OnEnter", function(self)
                if not self._pinData or GameTooltip:IsForbidden() then return end
                local d = self._pinData
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:ClearLines()
                local prefix
                if d.isCatchUp then
                    prefix = "Catch-Up"
                elseif d.isPreview then
                    prefix = string.format("Queued ~%d (%s)", d.order, d.stopLabel or "NEXT")
                elseif d.isRouteStop then
                    prefix = string.format("Stop #%d — %s", d.order, d.stopLabel or "BATCH")
                else
                    prefix = "Step #" .. tostring(d.stepIndex)
                end
                GameTooltip:AddDoubleLine(prefix, string.format("(%.1f, %.1f)", d.wp.x, d.wp.y), d.color[1], d.color[2], d.color[3], 0.65, 0.72, 0.80)
                GameTooltip:AddLine(d.title or "", 0.95, 0.97, 1.0, true)
                local maxLines = d.isRouteStop and 6 or 4
                for i = 1, math.min(maxLines, #d.lines) do
                    GameTooltip:AddLine("  • " .. d.lines[i], 0.82, 0.87, 0.93, true)
                end
                if #d.lines > maxLines then
                    GameTooltip:AddLine(string.format("  ...and %d more", #d.lines - maxLines), 0.58, 0.65, 0.74)
                end
                if d.sourceStepsText then
                    GameTooltip:AddLine(d.sourceStepsText, 0.54, 0.62, 0.72)
                end
                if d.hasExtraLog then
                    GameTooltip:AddLine("Includes quest(s) from your Quest Log", 0.22, 0.74, 0.97)
                end
                GameTooltip:AddLine(d.isFocused and "Click to clear focused waypoint" or "Click to focus 3D arrow here", 0.50, 0.58, 0.68)
                GameTooltip:Show()
            end)
            pin:SetScript("OnLeave", function()
                if not GameTooltip:IsForbidden() then GameTooltip:Hide() end
            end)
            pin:SetScript("OnClick", function(self)
                if self._pinData and self._pinData.wp then
                    if self._pinData.isFocused then
                        RA.SyncEngine:SetFocusWaypoint(nil)
                    else
                        RA.SyncEngine:SetFocusWaypoint(self._pinData.wp)
                    end
                end
            end)
        end

        layer.pins[layer.usedPins] = pin
    end
    pin:Show()
    return pin
end

--------------------------------------------------------------------------------
-- Build active route data from SyncEngine (Smart Batch OR Sequential)
--------------------------------------------------------------------------------

local function StepCategory(stepObj, stepState)
    if stepObj.isCatchUp then return "CATCHUP" end
    if stepObj.isPreview then return "QUEUED" end
    if stepObj.isRouteStop then
        local ph = stepObj.stopPhase
        if ph == "HUB" then return "HUB" end
        if ph == "TURNIN" then return "READY" end
        if ph == "ACCEPT" then return "QUEST" end
        if ph == "OBJECTIVE" then return "OBJECTIVE" end
        if ph == "HUB_UTIL" or ph == "TOWN" then return "TOWN" end
        return "TRAVEL"
    end
    if stepState and stepState.hasReadyTurnIn then return "READY" end
    for i = 1, #stepObj.segments do
        local seg = stepObj.segments[i]
        local ss = stepState and stepState.segStates and stepState.segStates[i]
        if seg.actionable and (not ss or (not ss.done and not ss.skipped)) then
            if seg.kind == "ACCEPT" or seg.kind == "TURNIN" then return "QUEST" end
            if seg.kind == "OBJECTIVE" or seg.kind == "GRIND" or seg.kind == "COLLECT" then return "OBJECTIVE" end
            if seg.kind == "VENDOR" or seg.kind == "TRAIN" then return "TOWN" end
            if seg.kind == "TRAVEL" or seg.kind == "FLY" or seg.kind == "FP" or seg.kind == "HOME" or seg.kind == "HEARTH" then
                return "TRAVEL"
            end
        end
    end
    return "TRAVEL"
end

local function SummarizeStepLines(stepObj, stepState)
    local out = {}
    for i = 1, #stepObj.segments do
        local seg = stepObj.segments[i]
        local ss = stepState and stepState.segStates and stepState.segStates[i]
        if seg.actionable and (not ss or (not ss.done and not ss.skipped)) then
            local t = RA.TextFormatter:StripMarkup(RA.TextFormatter:FormatSegmentText(seg, ss))
            if t ~= "" then
                local tag = ""
                if stepObj.isRouteStop then
                    local b = RA.Theme.Badges[seg.kind]
                    if b and b.label then tag = "[" .. b.label .. "] " end
                end
                out[#out + 1] = RA.TextFormatter:Truncate(tag .. t, 56)
            end
        end
    end
    return out
end

local function FormatSourceStepsText(stopObj)
    if not (stopObj and stopObj.isRouteStop and stopObj.sourceStepIndices and #stopObj.sourceStepIndices > 0) then
        return nil
    end
    local parts = {}
    for i = 1, math.min(6, #stopObj.sourceStepIndices) do
        parts[i] = "#" .. tostring(stopObj.sourceStepIndices[i])
    end
    return "RXP steps: " .. table.concat(parts, ", ")
end

local function RebuildRouteData()
    wipe(routeData.pins)
    wipe(routeData.loops)

    local guide = RA.SyncEngine:GetActiveGuide()
    if not guide then return end

    local maxPins = (RA.db.profile.mapOverlay and RA.db.profile.mapOverlay.maxUpcomingPins) or 10
    local pinOrder = 0
    local focusWP = RA.SyncEngine:GetFocusWaypoint()

    local function PushStepPin(stepObj, stepState, isPrimary, overrideOrder)
        local wp = isPrimary and not focusWP and RA.SyncEngine:GetActiveWaypointForStep(stepObj, stepState) or stepObj.primaryWaypoint
        if not wp or wp.hidePin then
            for i = 1, #(stepObj.waypoints or {}) do
                if not stepObj.waypoints[i].hidePin then
                    wp = stepObj.waypoints[i]
                    break
                end
            end
        end
        if not wp or not wp.mapID or not wp.x or not wp.y then return end

        pinOrder = pinOrder + 1
        local cat = StepCategory(stepObj, stepState)
        local col = CAT_COLORS[cat] or CAT_COLORS.QUEST
        local isFocused = focusWP ~= nil and (wp == focusWP or (wp.mapID == focusWP.mapID and math.abs((wp.x or 0) - (focusWP.x or 0)) < 0.05 and math.abs((wp.y or 0) - (focusWP.y or 0)) < 0.05))
        routeData.pins[pinOrder] = {
            order = overrideOrder or pinOrder,
            label = stepObj.isPreview and ("~" .. tostring(overrideOrder or pinOrder)) or tostring(overrideOrder or pinOrder),
            isActive = isPrimary,
            isFocused = isFocused,
            isCatchUp = stepObj.isCatchUp == true,
            isRouteStop = stepObj.isRouteStop == true,
            isPreview = stepObj.isPreview == true,
            stopLabel = stepObj.stopLabel,
            hasExtraLog = stepObj.hasExtraLog == true,
            sourceStepsText = FormatSourceStepsText(stepObj),
            stepIndex = stepObj.index,
            title = stepObj.title,
            lines = SummarizeStepLines(stepObj, stepState),
            wp = wp,
            color = col,
            radius = wp.radius and wp.radius >= 20 and wp.radius or nil,
        }

        if isPrimary and stepObj.isLoop and #(stepObj.waypoints or {}) > 2 then
            routeData.loops[#routeData.loops + 1] = {
                waypoints = stepObj.waypoints,
                color = col,
            }
        end
    end

    -- 1. Include active catch-up steps first
    local cuSteps = RA.SyncEngine:GetCatchUpSteps() or {}
    local activeCatchUpCount = 0
    for i = 1, #cuSteps do
        if pinOrder >= maxPins then break end
        local st = cuSteps[i]
        if not RA.QuestState:IsCompleted(st.questId) then
            local ss = RA.SyncEngine:EvaluateSingleStep(st, nil, false)
            activeCatchUpCount = activeCatchUpCount + 1
            PushStepPin(st, ss, activeCatchUpCount == 1 and not RA.SyncEngine:IsBrowsing())
        end
    end

    -- 2. In Smart Batch routing mode, plot exact optimal route stops (1:1 with StepList!) + queued preview stops
    if activeCatchUpCount == 0 and RA.SyncEngine:IsSmartRouteActive() then
        local stops = RA.SyncEngine:GetRouteStops()
        for i = 1, #stops do
            if pinOrder >= maxPins then break end
            PushStepPin(stops[i], stops[i]._state, i == 1, stops[i].stopOrder or i)
        end
        local queued = RA.SyncEngine:GetQueuedStops()
        for i = 1, #queued do
            if pinOrder >= maxPins then break end
            PushStepPin(queued[i], queued[i]._state, false, queued[i].stopOrder)
        end
        return
    end

    -- 3. Sequential guide mode (or while manually browsing)
    local curIdx = RA.SyncEngine:GetCurrentStepIndex()
    for sIdx = curIdx, #guide.steps do
        if pinOrder >= maxPins then break end
        local st = guide.steps[sIdx]
        local ss = RA.SyncEngine:GetStepState(sIdx)
        local isCurrent = (sIdx == curIdx) and (activeCatchUpCount == 0 or RA.SyncEngine:IsBrowsing())
        if isCurrent or (ss and ss.status == "ACTIVE" and not st.hidewindow) then
            PushStepPin(st, ss, isCurrent)
        end
    end
end

--------------------------------------------------------------------------------
-- World Map frame level & canvas discovery
--------------------------------------------------------------------------------

local function GetWorldMapCanvas()
    if not WorldMapFrame then return nil end
    if type(WorldMapFrame.GetCanvas) == "function" then
        local ok, c = pcall(WorldMapFrame.GetCanvas, WorldMapFrame)
        if ok and c then return c end
    end
    if WorldMapFrame.ScrollContainer and WorldMapFrame.ScrollContainer.Child then
        return WorldMapFrame.ScrollContainer.Child
    end
    return nil
end

-- Blizzard's MapCanvasPinFrameLevelsManager starts pin levels at 2000 (exploration map tiles at 2001+!).
-- Dynamically compute a frame level strictly above all map tiles, exploration layers, and POIs,
-- while staying cleanly below WorldMapFrame.BorderFrame when they share the same strata.
local function ComputeWorldLayerFrameLevel(canvas)
    local canvasLevel = RA:SafeNum(canvas:GetFrameLevel()) or 1
    local canvasStrata = canvas.GetFrameStrata and canvas:GetFrameStrata() or nil
    local border = WorldMapFrame and WorldMapFrame.BorderFrame
    local borderLevel = nil
    if border and border.GetFrameLevel and border.GetFrameStrata and border:GetFrameStrata() == canvasStrata then
        borderLevel = RA:SafeNum(border:GetFrameLevel())
    end

    local maxPinLevel = 2000
    local mgr = WorldMapFrame and (
        (type(WorldMapFrame.GetPinFrameLevelsManager) == "function" and WorldMapFrame:GetPinFrameLevelsManager())
        or WorldMapFrame.pinFrameLevelsManager
    )
    if type(mgr) == "table" then
        if type(mgr.GetValidFrameLevel) == "function" then
            for i = 1, #PIN_LEVEL_KEYS do
                local ok, lvl = pcall(mgr.GetValidFrameLevel, mgr, PIN_LEVEL_KEYS[i])
                lvl = ok and RA:SafeNum(lvl) or nil
                if lvl and lvl > maxPinLevel and lvl <= 7500 then
                    maxPinLevel = lvl
                end
            end
        end
        if type(mgr.definitions) == "table" then
            for key, def in pairs(mgr.definitions) do
                if key ~= "PIN_FRAME_LEVEL_DEBUG" and type(def) == "table" then
                    local s = RA:SafeNum(def.start)
                    local r = RA:SafeNum(def.range) or 0
                    local top = s and (s + r) or nil
                    if top and top > maxPinLevel and top <= 7500 then
                        maxPinLevel = top
                    end
                end
            end
        end
    end

    -- Also check active non-forbidden canvas children (catches addons like Questie/Leatrix that set raw frame levels)
    if type(canvas.GetChildren) == "function" then
        local num = math.min(120, canvas:GetNumChildren() or 0)
        if num > 0 then
            local children = { canvas:GetChildren() }
            for i = 1, math.min(num, #children) do
                local ch = children[i]
                if ch and ch ~= worldLayer and (not ch.IsForbidden or not ch:IsForbidden()) and ch:IsShown() then
                    local cLvl = RA:SafeNum(ch:GetFrameLevel())
                    if cLvl and cLvl > maxPinLevel and cLvl <= 7500 then
                        if not borderLevel or cLvl < borderLevel then
                            maxPinLevel = cLvl
                        end
                    end
                end
            end
        end
    end

    local target = math.max(canvasLevel + 2800, maxPinLevel + 35, 2800)
    if borderLevel then
        local minAbovePins = math.max(maxPinLevel + 15, 2150)
        if borderLevel > minAbovePins + 50 and target > borderLevel - 50 then
            target = borderLevel - 50
        end
    end
    return RA:Clamp(math.floor(target), 2200, 9000)
end

function MO:EnsureWorldMap()
    if not WorldMapFrame then return false end

    if not worldHooked then
        worldHooked = true
        WorldMapFrame:HookScript("OnShow", function()
            worldDirty = true
            MO:RenderWorldMap()
            C_Timer.After(0, function()
                worldDirty = true
                MO:RenderWorldMap()
            end)
            C_Timer.After(0.08, function()
                worldDirty = true
                MO:RenderWorldMap()
            end)
        end)
        local hooks = {
            "OnMapChanged",
            "SetMapID",
            "OnCanvasScaleChanged",
            "OnCanvasSizeChanged",
            "SynchronizeDisplayState",
            "RefreshAllData",
        }
        for i = 1, #hooks do
            local fnName = hooks[i]
            if type(WorldMapFrame[fnName]) == "function" then
                hooksecurefunc(WorldMapFrame, fnName, function()
                    worldDirty = true
                    if WorldMapFrame:IsShown() then
                        MO:RenderWorldMap()
                    end
                end)
            end
        end
    end

    local canvas = GetWorldMapCanvas()
    if not canvas then return false end

    if not worldLayer then
        worldLayer = CreateLayerPool(canvas, "OVERLAY")
    elseif worldLayer:GetParent() ~= canvas then
        worldLayer:SetParent(canvas)
        worldLayer:ClearAllPoints()
        worldLayer:SetAllPoints(canvas)
    end

    if canvas.GetFrameStrata and worldLayer.GetFrameStrata then
        local cs = canvas:GetFrameStrata()
        if cs and worldLayer:GetFrameStrata() ~= cs then
            worldLayer:SetFrameStrata(cs)
        end
    end

    SyncSubFrameLevels(worldLayer, ComputeWorldLayerFrameLevel(canvas))
    return true
end

--------------------------------------------------------------------------------
-- World Map rendering
--------------------------------------------------------------------------------

local WORLD_STYLE   = { thick = 2.8, outline = 4.8, dash = 9, gap = 6, maxDashes = 64, head = 11, tipInset = 12 }
local ROUTE_COLOR   = { 0.31, 0.92, 0.64, 0.94 }
local PREVIEW_COLOR = { 0.56, 0.64, 0.78, 0.48 }
local LEAD_COLOR    = { 0.31, 0.85, 0.95, 0.85 }
local LOOP_COLOR    = { 0.72, 0.45, 1.00, 0.78 }

function MO:RenderWorldMap()
    local cfg = RA.db and RA.db.profile and RA.db.profile.mapOverlay
    if not (cfg and cfg.worldMap and WorldMapFrame and WorldMapFrame:IsShown()) then
        if worldLayer then worldLayer:Hide() end
        lastProjectedCount = 0
        return
    end

    if not self:EnsureWorldMap() or not worldLayer then
        return
    end

    local mapID = WorldMapFrame.GetMapID and RA:SafeNum(WorldMapFrame:GetMapID())
    if not mapID then
        worldLayer:Hide()
        lastProjectedCount = 0
        return
    end

    local canvas = GetWorldMapCanvas()
    if not canvas then return end
    local cw = RA:SafeNum(canvas:GetWidth())
    local ch = RA:SafeNum(canvas:GetHeight())
    if not (cw and ch and cw > 10 and ch > 10) then return end

    local rawScale = (type(WorldMapFrame.GetCanvasScale) == "function" and RA:SafeNum(WorldMapFrame:GetCanvasScale()))
        or RA:SafeNum(canvas:GetScale())
        or 1
    local clampedScale = RA:Clamp(rawScale, 0.25, 6.0)
    local invScale = 1 / clampedScale
    local pinScale = (cfg.pinScale or 1.0) * invScale
    local routeScale = (cfg.routeScale or 1.0) * invScale

    -- Player map coordinates on viewed map (if present)
    local pnx, pny = nil, nil
    if C_Map and C_Map.GetPlayerMapPosition then
        local ok, pPos = pcall(C_Map.GetPlayerMapPosition, mapID, "player")
        if ok and pPos then
            local px, py = pPos:GetXY()
            px, py = RA:SafeNum(px), RA:SafeNum(py)
            if px and py and px >= 0 and px <= 1 and py >= 0 and py <= 1 then
                pnx, pny = px, py
            end
        end
    end

    lastWorldState.mapID = mapID
    lastWorldState.cw = cw
    lastWorldState.ch = ch
    lastWorldState.scale = clampedScale
    lastWorldState.pnx = pnx
    lastWorldState.pny = pny

    worldLayer:Show()
    ResetLayer(worldLayer)

    local mapW, mapH = GetMapSizeYards(mapID)
    local projected = {}

    for i = 1, #routeData.pins do
        local p = routeData.pins[i]
        local nx, ny = ProjectToMap(p.wp, mapID, false)
        if nx and ny then
            projected[#projected + 1] = {
                pin = p,
                px = nx * cw,
                py = -ny * ch,
            }
        end
    end

    lastProjectedCount = #projected

    -- 1. Area radius circles
    if cfg.showAreaCircles and mapW and mapH and mapW > 0 then
        local pxPerYard = cw / mapW
        for i = 1, #projected do
            local entry = projected[i]
            if entry.pin.radius and not entry.pin.isPreview then
                local dia = RA:Clamp(entry.pin.radius * 2 * pxPerYard, 24 * invScale, cw * 0.45)
                local area = AcquireArea(worldLayer)
                area:SetSize(dia, dia)
                area:ClearAllPoints()
                area:SetPoint("CENTER", canvas, "TOPLEFT", entry.px, entry.py)
                local c = entry.pin.color
                area.fill:SetVertexColor(c[1], c[2], c[3], entry.pin.isActive and 0.16 or 0.08)
                area.ring:SetVertexColor(c[1], c[2], c[3], entry.pin.isActive and 0.65 or 0.30)
            end
        end
    end

    -- 2. Active #loop perimeter path
    if cfg.showRoute and #routeData.loops > 0 then
        for _, lp in ipairs(routeData.loops) do
            local pts = {}
            for _, wp in ipairs(lp.waypoints) do
                local nx, ny = ProjectToMap(wp, mapID, false)
                if nx and ny then
                    pts[#pts + 1] = { nx * cw, -ny * ch }
                end
            end
            for i = 1, #pts do
                local a = pts[i]
                local b = pts[(i % #pts) + 1]
                DrawDashedRoute(worldLayer, canvas, "TOPLEFT", a[1], a[2], b[1], b[2], WORLD_STYLE, routeScale * 0.8, LOOP_COLOR, false, false)
            end
        end
    end

    -- 3. Player -> Active (or Focused) Pin dashed lead arrow
    if cfg.showRoute and cfg.showLeadLine and pnx and pny then
        local leadTarget = nil
        local focusWP = RA.SyncEngine:GetFocusWaypoint()
        if focusWP then
            local fx, fy = ProjectToMap(focusWP, mapID, false)
            if fx and fy then
                leadTarget = { px = fx * cw, py = -fy * ch }
            end
        end
        if not leadTarget then
            for i = 1, #projected do
                if projected[i].pin.isActive then
                    leadTarget = projected[i]
                    break
                end
            end
        end
        if leadTarget then
            DrawDashedRoute(worldLayer, canvas, "TOPLEFT", pnx * cw, -pny * ch, leadTarget.px, leadTarget.py,
                WORLD_STYLE, routeScale * 0.90, LEAD_COLOR, true, true)
        end
    end

    -- 4. Dashed route legs connecting consecutive projected pins (with directional arrowheads)
    if cfg.showRoute and #projected >= 2 then
        for i = 1, #projected - 1 do
            local a = projected[i]
            local b = projected[i + 1]
            local isPreviewLeg = a.pin.isPreview or b.pin.isPreview
            if isPreviewLeg then
                DrawDashedRoute(worldLayer, canvas, "TOPLEFT", a.px, a.py, b.px, b.py,
                    WORLD_STYLE, routeScale * 0.82, PREVIEW_COLOR, true, false)
            else
                local fade = RA:Clamp(1.0 - (i - 1) * 0.07, 0.44, 0.96)
                DrawDashedRoute(worldLayer, canvas, "TOPLEFT", a.px, a.py, b.px, b.py,
                    WORLD_STYLE, routeScale, { ROUTE_COLOR[1], ROUTE_COLOR[2], ROUTE_COLOR[3], fade }, true, true)
            end
        end
    end

    -- 5. Spread overlapping pins slightly and render back-to-front so Pin #1 sits on top
    local baseSize = 21 * pinScale
    local pinBaseLevel = worldLayer.pinFrame:GetFrameLevel()
    for i = #projected, 1, -1 do
        local entry = projected[i]
        local p = entry.pin
        local ox, oy = 0, 0
        for j = 1, i - 1 do
            local other = projected[j]
            local ddx = entry.px - other.px
            local ddy = entry.py - other.py
            if ddx * ddx + ddy * ddy < (baseSize * 0.58) ^ 2 then
                local ang = (i * 1.25)
                ox = ox + math.cos(ang) * baseSize * 0.58
                oy = oy + math.sin(ang) * baseSize * 0.58
            end
        end

        local pin = AcquirePin(worldLayer, true)
        local sz = (p.isActive or p.isFocused) and (26 * pinScale) or (p.isPreview and (16 * pinScale) or (20 * pinScale))
        pin:SetSize(sz, sz)
        pin:ClearAllPoints()
        pin:SetPoint("CENTER", canvas, "TOPLEFT", entry.px + ox, entry.py + oy)
        pin:SetFrameLevel(pinBaseLevel + (#projected - i) + 1)

        local c = p.color
        pin.border:SetVertexColor(0.04, 0.06, 0.09, p.isPreview and 0.65 or 0.96)
        pin.disc:SetVertexColor(c[1], c[2], c[3], p.isPreview and 0.58 or ((p.isActive or p.isFocused) and 1.0 or 0.92))
        local fontSz = RA:Clamp(math.floor(sz * (p.isPreview and 0.40 or 0.46) + 0.5), 7, 36)
        pin.num:SetFont(RA.Theme.FONT, fontSz, "OUTLINE")
        pin.num:SetTextColor(1, 1, 1, p.isPreview and 0.80 or 1)
        pin.num:SetText(p.label or tostring(p.order))

        if p.isActive or p.isFocused then
            pin.glow:SetSize(sz * 1.95, sz * 1.95)
            pin.glow:SetVertexColor(c[1], c[2], c[3], 0.48)
            pin.glow:Show()
        else
            pin.glow:Hide()
        end

        pin._pinData = p
    end

    HideUnused(worldLayer)
    worldDirty = false
end

local function ShouldRedrawOpenWorldMap()
    if not (WorldMapFrame and WorldMapFrame:IsShown()) then return false end
    if worldDirty or not worldLayer then return true end
    local mapID = WorldMapFrame.GetMapID and RA:SafeNum(WorldMapFrame:GetMapID())
    if mapID ~= lastWorldState.mapID then return true end
    local canvas = GetWorldMapCanvas()
    if not canvas then return false end
    local cw = RA:SafeNum(canvas:GetWidth())
    local ch = RA:SafeNum(canvas:GetHeight())
    if cw ~= lastWorldState.cw or ch ~= lastWorldState.ch then return true end
    local rawScale = (type(WorldMapFrame.GetCanvasScale) == "function" and RA:SafeNum(WorldMapFrame:GetCanvasScale()))
        or RA:SafeNum(canvas:GetScale())
        or 1
    local clampedScale = RA:Clamp(rawScale, 0.25, 6.0)
    if math.abs((lastWorldState.scale or 0) - clampedScale) > 0.005 then return true end
    if mapID and C_Map and C_Map.GetPlayerMapPosition then
        local ok, pPos = pcall(C_Map.GetPlayerMapPosition, mapID, "player")
        if ok and pPos then
            local px, py = pPos:GetXY()
            px, py = RA:SafeNum(px), RA:SafeNum(py)
            if px and py then
                if not lastWorldState.pnx or math.abs(lastWorldState.pnx - px) > 0.0005 or math.abs(lastWorldState.pny - py) > 0.0005 then
                    return true
                end
            end
        end
    end
    return false
end

--------------------------------------------------------------------------------
-- Minimap rendering (circular clipping + rotating minimap support)
--------------------------------------------------------------------------------

local MM_STYLE = { thick = 2.0, outline = 3.6, dash = 6, gap = 4, maxDashes = 32, head = 7, tipInset = 8 }

local function GetMinimapRadiusYards()
    local zoom = (Minimap and Minimap.GetZoom and RA:SafeNum(Minimap:GetZoom())) or 0
    local isIndoor = false
    if GetCVar then
        local cIndoor = tonumber(GetCVar("minimapZoom"))
        local cOutdoor = tonumber(GetCVar("minimapInsideZoom"))
        if cIndoor and cOutdoor and cIndoor ~= cOutdoor then
            isIndoor = (zoom == cOutdoor)
        end
    end
    local tbl = isIndoor and MINIMAP_DIAMETER_YARDS.indoor or MINIMAP_DIAMETER_YARDS.outdoor
    local diameter = tbl[zoom] or 266.67
    return diameter * 0.5
end

local function ToMinimapXY(dxYards, dyYards, rotate, sinF, cosF, pxPerYard)
    local x, y = dxYards, dyYards
    if rotate then
        -- WoW GetPlayerFacing() increases counter-clockwise from North; rotate world clockwise by facing
        local rx = x * cosF + y * sinF
        local ry = -x * sinF + y * cosF
        x, y = rx, ry
    end
    return x * pxPerYard, y * pxPerYard
end

function MO:RenderMinimap()
    if not minimapLayer then return end
    local cfg = RA.db.profile.mapOverlay
    if not (cfg and cfg.minimap and Minimap and Minimap:IsShown()) then
        minimapLayer:Hide()
        return
    end

    local inInst, instType = false, "none"
    if _G.IsInInstance then inInst, instType = _G.IsInInstance() end
    if inInst and instType ~= "scenario" and instType ~= "none" then
        minimapLayer:Hide()
        return
    end

    local mapID = C_Map and C_Map.GetBestMapForUnit and RA:SafeNum(C_Map.GetBestMapForUnit("player"))
    if not mapID then
        minimapLayer:Hide()
        return
    end
    local pos = C_Map.GetPlayerMapPosition(mapID, "player")
    if not pos then
        minimapLayer:Hide()
        return
    end
    local px, py = pos:GetXY()
    px, py = RA:SafeNum(px), RA:SafeNum(py)
    local mapW, mapH = GetMapSizeYards(mapID)
    if not (px and py and mapW and mapH) then
        minimapLayer:Hide()
        return
    end

    local rotate = GetCVar and GetCVar("rotateMinimap") == "1"
    local facing = rotate and (_G.GetPlayerFacing and RA:SafeNum(_G.GetPlayerFacing()) or 0) or 0
    local radiusYards = GetMinimapRadiusYards()
    local radiusPx = math.min(RA:SafeNum(Minimap:GetWidth()) or 140, RA:SafeNum(Minimap:GetHeight()) or 140) * 0.5
    if radiusPx < 20 then return end

    -- Skip redraw if nothing moved meaningfully
    if not minimapDirty
        and lastMMState.mapID == mapID
        and lastMMState.rotate == rotate
        and lastMMState.radiusYards == radiusYards
        and lastMMState.radiusPx == radiusPx
        and math.abs((lastMMState.px or 0) - px) < 0.00015
        and math.abs((lastMMState.py or 0) - py) < 0.00015
        and math.abs((lastMMState.facing or 0) - facing) < 0.01
    then
        return
    end

    minimapDirty = false
    lastMMState.mapID = mapID
    lastMMState.px = px
    lastMMState.py = py
    lastMMState.rotate = rotate
    lastMMState.facing = facing
    lastMMState.radiusYards = radiusYards
    lastMMState.radiusPx = radiusPx

    minimapLayer:Show()
    ResetLayer(minimapLayer)

    local pxPerYard = radiusPx / radiusYards
    local clipR = radiusPx - 5
    local sinF, cosF = math.sin(facing), math.cos(facing)
    local routeScale = cfg.routeScale or 1.0
    local pinScale = cfg.pinScale or 1.0

    local mmPts = {}
    for i = 1, math.min(8, #routeData.pins) do
        local p = routeData.pins[i]
        local nx, ny = ProjectToMap(p.wp, mapID, true)
        if nx and ny then
            local dxY = (nx - px) * mapW
            local dyY = (py - ny) * mapH -- +North = +Y on screen
            local mx, my = ToMinimapXY(dxY, dyY, rotate, sinF, cosF, pxPerYard)
            mmPts[#mmPts + 1] = { pin = p, x = mx, y = my }
        end
    end

    -- Dashed route + lead line clipped cleanly to minimap circle
    if cfg.showMinimapRoute then
        if cfg.showLeadLine then
            local targetPt = nil
            local focusWP = RA.SyncEngine:GetFocusWaypoint()
            if focusWP then
                local fnx, fny = ProjectToMap(focusWP, mapID, true)
                if fnx and fny then
                    local mx, my = ToMinimapXY((fnx - px) * mapW, (py - fny) * mapH, rotate, sinF, cosF, pxPerYard)
                    targetPt = { x = mx, y = my }
                end
            end
            if not targetPt and mmPts[1] and mmPts[1].pin.isActive then
                targetPt = mmPts[1]
            end
            if targetPt then
                local x1, y1, x2, y2 = ClipSegmentToCircle(0, 0, targetPt.x, targetPt.y, clipR)
                if x1 then
                    local insideEnd = (targetPt.x ^ 2 + targetPt.y ^ 2) <= (clipR ^ 2)
                    DrawDashedRoute(minimapLayer, Minimap, "CENTER", x1, y1, x2, y2, MM_STYLE, routeScale * 0.85, LEAD_COLOR, insideEnd, false)
                end
            end
        end
        for i = 1, #mmPts - 1 do
            local a, b = mmPts[i], mmPts[i + 1]
            local x1, y1, x2, y2 = ClipSegmentToCircle(a.x, a.y, b.x, b.y, clipR)
            if x1 then
                local insideEnd = (b.x ^ 2 + b.y ^ 2) <= (clipR ^ 2)
                local col = (a.pin.isPreview or b.pin.isPreview) and PREVIEW_COLOR or ROUTE_COLOR
                DrawDashedRoute(minimapLayer, Minimap, "CENTER", x1, y1, x2, y2, MM_STYLE, routeScale, col, insideEnd, false)
            end
        end
    end

    -- Minimap numbered pins (Pin #1 clamps to rim if off-edge; others show when inside minimap)
    for i = #mmPts, 1, -1 do
        local m = mmPts[i]
        local dSq = m.x * m.x + m.y * m.y
        local show = dSq <= (clipR * clipR)
        local drawX, drawY = m.x, m.y
        local clamped = false

        if not show and (m.pin.isActive or m.pin.isFocused) then
            local d = math.sqrt(dSq)
            if d > 0.01 then
                drawX = (m.x / d) * (clipR - 1)
                drawY = (m.y / d) * (clipR - 1)
                show = true
                clamped = true
            end
        end

        if show then
            local pin = AcquirePin(minimapLayer, false)
            local sz = (m.pin.isActive and 16 or (m.pin.isPreview and 11 or 13)) * pinScale
            pin:SetSize(sz, sz)
            pin:ClearAllPoints()
            pin:SetPoint("CENTER", Minimap, "CENTER", drawX, drawY)
            local c = m.pin.color
            pin.border:SetVertexColor(0.04, 0.06, 0.09, m.pin.isPreview and 0.6 or 0.95)
            pin.disc:SetVertexColor(c[1], c[2], c[3], m.pin.isPreview and 0.55 or (clamped and 0.78 or 0.96))
            local fontSz = RA:Clamp(math.floor(sz * 0.50 + 0.5), 7, 24)
            pin.num:SetFont(RA.Theme.FONT, fontSz, "OUTLINE")
            pin.num:SetTextColor(1, 1, 1, m.pin.isPreview and 0.8 or 1)
            pin.num:SetText(m.pin.label or tostring(m.pin.order))
            if (m.pin.isActive or m.pin.isFocused) and not clamped then
                pin.glow:SetSize(sz * 1.8, sz * 1.8)
                pin.glow:SetVertexColor(c[1], c[2], c[3], 0.35)
                pin.glow:Show()
            else
                pin.glow:Hide()
            end
        end
    end

    HideUnused(minimapLayer)
end

--------------------------------------------------------------------------------
-- Diagnostics (/ra mapdebug)
--------------------------------------------------------------------------------

function MO:PrintDiagnostics()
    local cfg = RA.db and RA.db.profile and RA.db.profile.mapOverlay
    local canvas = GetWorldMapCanvas()
    local wShown = WorldMapFrame and WorldMapFrame:IsShown() and "yes" or "no"
    local mapID = WorldMapFrame and WorldMapFrame.GetMapID and RA:SafeNum(WorldMapFrame:GetMapID()) or "nil"
    local cw = canvas and RA:SafeNum(canvas:GetWidth()) or 0
    local ch = canvas and RA:SafeNum(canvas:GetHeight()) or 0
    local cScale = (WorldMapFrame and WorldMapFrame.GetCanvasScale and RA:SafeNum(WorldMapFrame:GetCanvasScale())) or 0
    local cLvl = canvas and RA:SafeNum(canvas:GetFrameLevel()) or 0
    local cStrata = canvas and canvas:GetFrameStrata() or "nil"
    local lLvl = worldLayer and RA:SafeNum(worldLayer:GetFrameLevel()) or 0
    local lStrata = worldLayer and worldLayer:GetFrameStrata() or "nil"
    local lShown = worldLayer and worldLayer:IsShown() and "yes" or "no"
    local lw = worldLayer and RA:SafeNum(worldLayer:GetWidth()) or 0
    local lh = worldLayer and RA:SafeNum(worldLayer:GetHeight()) or 0
    local border = WorldMapFrame and WorldMapFrame.BorderFrame
    local bLvl = border and RA:SafeNum(border:GetFrameLevel()) or 0
    local bStrata = border and border:GetFrameStrata() or "nil"

    RA:Print(string.format(
        "MapOverlay | enabled=%s | WorldMap=%s | mapID=%s | canvas=%.0fx%.0f scale=%.2f (%s L%d) | layer=%s %.0fx%.0f (%s L%d) | border=(%s L%d) | pins=%d projected=%d",
        tostring(cfg and cfg.worldMap), wShown, tostring(mapID), cw, ch, cScale,
        tostring(cStrata), cLvl, lShown, lw, lh, tostring(lStrata), lLvl,
        tostring(bStrata), bLvl, #routeData.pins, lastProjectedCount
    ))
end

--------------------------------------------------------------------------------
-- Initialization & hooks
--------------------------------------------------------------------------------

local tickerFrame
local rerouteElapsed = 0

function MO:Initialize()
    self:EnsureWorldMap()

    if Minimap and not minimapLayer then
        minimapLayer = CreateLayerPool(Minimap, "ARTWORK")
        SyncSubFrameLevels(minimapLayer, (RA:SafeNum(Minimap:GetFrameLevel()) or 1) + 4, true)
    end

    if not tickerFrame then
        tickerFrame = CreateFrame("Frame")
        tickerFrame:SetScript("OnUpdate", function(_, dt)
            minimapElapsed = minimapElapsed + dt
            rerouteElapsed = rerouteElapsed + dt
            if rerouteElapsed >= 1.0 then
                rerouteElapsed = 0
                if RA.SyncEngine and RA.SyncEngine.CheckPlayerMovedForReroute then
                    RA.SyncEngine:CheckPlayerMovedForReroute()
                end
            end
            if minimapElapsed < MINIMAP_INTERVAL then return end
            minimapElapsed = 0
            if minimapLayer then
                MO:RenderMinimap()
            end
            if ShouldRedrawOpenWorldMap() then
                MO:RenderWorldMap()
            end
        end)
    end

    self:MarkDirty()
end

function MO:MarkDirty()
    RebuildRouteData()
    worldDirty = true
    minimapDirty = true
    if WorldMapFrame and WorldMapFrame:IsShown() then
        self:RenderWorldMap()
    end
    if minimapLayer then
        self:RenderMinimap()
    end
end
