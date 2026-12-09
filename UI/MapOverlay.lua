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
    QUEST     = { 0.98, 0.80, 0.18 }, -- gold
    READY     = { 0.29, 0.87, 0.50 }, -- emerald
    OBJECTIVE = { 0.66, 0.36, 0.98 }, -- violet
    TRAVEL    = { 0.20, 0.80, 0.94 }, -- cyan
    TOWN      = { 0.38, 0.65, 0.98 }, -- blue
    CATCHUP   = { 0.10, 0.85, 0.58 }, -- bright mint
}

local worldLayer, minimapLayer
local worldHooked = false
local worldDirty = true
local minimapDirty = true
local routeData = { pins = {}, loops = {} }
local mapSizeCache = {}
local minimapElapsed = 0
local lastMMState = {}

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

local function ProjectToMap(wp, targetMapID, allowOutside)
    if not (wp and targetMapID) then return nil, nil end
    if wp.mapID == targetMapID and wp.x and wp.y then
        return wp.x / 100, wp.y / 100
    end
    if RA.HBD and wp.wx and wp.wy then
        local zx, zy = RA.HBD:GetZoneCoordinatesFromWorld(wp.wx, wp.wy, targetMapID, allowOutside)
        zx, zy = RA:SafeNum(zx), RA:SafeNum(zy)
        if zx and zy and (allowOutside or (zx >= 0 and zx <= 1 and zy >= 0 and zy <= 1)) then
            return zx, zy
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
-- Reusable primitive pool per layer (lines, pins, area circles)
--------------------------------------------------------------------------------

local function CreateLayerPool(parent)
    local layer = CreateFrame("Frame", nil, parent)
    layer:SetAllPoints(parent)
    layer.lines = {}
    layer.usedLines = 0
    layer.pins = {}
    layer.usedPins = 0
    layer.areas = {}
    layer.usedAreas = 0
    return layer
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
        line = layer:CreateLine(nil, "ARTWORK")
        layer.lines[layer.usedLines] = line
    end
    line:SetDrawLayer("ARTWORK", sublayer or 1)
    line:Show()
    return line
end

local function DrawSegment(layer, anchor, point, x1, y1, x2, y2, thickness, r, g, b, a, sublayer)
    local line = AcquireLine(layer, sublayer)
    line:SetThickness(thickness)
    line:SetColorTexture(r, g, b, a)
    line:SetStartPoint(point, anchor, x1, y1)
    line:SetEndPoint(point, anchor, x2, y2)
end

local function DrawDashedRoute(layer, anchor, point, x1, y1, x2, y2, style, scale, color, drawHead)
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

    if drawHead and len >= style.head * scale * 1.4 then
        local hLen = style.head * scale
        local tipX, tipY = x2 - ux * (style.tipInset * scale), y2 - uy * (style.tipInset * scale)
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
end

local function AcquireArea(layer)
    layer.usedAreas = layer.usedAreas + 1
    local area = layer.areas[layer.usedAreas]
    if not area then
        area = CreateFrame("Frame", nil, layer)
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
        pin = CreateFrame(interactive and "Button" or "Frame", nil, layer)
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
        num:SetTextColor(0.04, 0.06, 0.09, 1)
        pin.num = num

        if interactive then
            pin:EnableMouse(true)
            pin:SetScript("OnEnter", function(self)
                if not self._pinData or GameTooltip:IsForbidden() then return end
                local d = self._pinData
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:ClearLines()
                local prefix = d.isCatchUp and "Catch-Up" or ("Step #" .. tostring(d.stepIndex))
                GameTooltip:AddDoubleLine(prefix, string.format("(%.1f, %.1f)", d.wp.x, d.wp.y), 0.31, 0.82, 0.77, 0.65, 0.72, 0.80)
                GameTooltip:AddLine(d.title or "", 0.95, 0.97, 1.0, true)
                for i = 1, math.min(4, #d.lines) do
                    GameTooltip:AddLine("  • " .. d.lines[i], 0.82, 0.87, 0.93, true)
                end
                GameTooltip:AddLine("Click to focus 3D arrow here", 0.50, 0.58, 0.68)
                GameTooltip:Show()
            end)
            pin:SetScript("OnLeave", function()
                if not GameTooltip:IsForbidden() then GameTooltip:Hide() end
            end)
            pin:SetScript("OnClick", function(self)
                if self._pinData and self._pinData.wp then
                    RA.SyncEngine:SetFocusWaypoint(self._pinData.wp)
                end
            end)
        end

        layer.pins[layer.usedPins] = pin
    end
    pin:Show()
    return pin
end

--------------------------------------------------------------------------------
-- Build active route data from SyncEngine
--------------------------------------------------------------------------------

local function StepCategory(stepObj, stepState)
    if stepObj.isCatchUp then return "CATCHUP" end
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
                out[#out + 1] = RA.TextFormatter:Truncate(t, 52)
            end
        end
    end
    return out
end

local function RebuildRouteData()
    wipe(routeData.pins)
    wipe(routeData.loops)

    local guide = RA.SyncEngine:GetActiveGuide()
    if not guide then return end

    local maxPins = (RA.db.profile.mapOverlay and RA.db.profile.mapOverlay.maxUpcomingPins) or 10
    local pinOrder = 0

    local function PushStepPin(stepObj, stepState, isPrimary)
        local wp = isPrimary and RA.SyncEngine:GetActiveWaypointForStep(stepObj, stepState) or stepObj.primaryWaypoint
        if not wp or wp.hidePin then
            -- Try any visible waypoint on the step
            for i = 1, #(stepObj.waypoints or {}) do
                if not stepObj.waypoints[i].hidePin then
                    wp = stepObj.waypoints[i]
                    break
                end
            end
        end
        if not wp then return end

        pinOrder = pinOrder + 1
        local cat = StepCategory(stepObj, stepState)
        local col = CAT_COLORS[cat] or CAT_COLORS.QUEST
        routeData.pins[pinOrder] = {
            order = pinOrder,
            isActive = isPrimary,
            isCatchUp = stepObj.isCatchUp == true,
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

    -- Include active catch-up steps first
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

    -- Include active guide steps from currentStepIndex onward (skipping completed/skipped!)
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
-- World Map rendering
--------------------------------------------------------------------------------

local WORLD_STYLE = { thick = 2.8, outline = 4.8, dash = 9, gap = 6, maxDashes = 64, head = 10, tipInset = 11 }
local ROUTE_COLOR = { 0.31, 0.92, 0.64, 0.92 }
local LEAD_COLOR  = { 0.31, 0.82, 0.77, 0.72 }
local LOOP_COLOR  = { 0.72, 0.45, 1.00, 0.75 }

function MO:RenderWorldMap()
    if not worldLayer then return end
    local cfg = RA.db.profile.mapOverlay
    if not (cfg and cfg.worldMap and WorldMapFrame and WorldMapFrame:IsShown()) then
        worldLayer:Hide()
        return
    end

    local mapID = RA:SafeNum(WorldMapFrame:GetMapID())
    if not mapID then
        worldLayer:Hide()
        return
    end

    local canvas = WorldMapFrame:GetCanvas()
    if not canvas then return end
    local cw = RA:SafeNum(canvas:GetWidth())
    local ch = RA:SafeNum(canvas:GetHeight())
    if not (cw and ch and cw > 10 and ch > 10) then return end

    local invScale = 1 / math.max(0.25, RA:SafeNum(WorldMapFrame:GetCanvasScale()) or 1)
    local pinScale = (cfg.pinScale or 1.0) * invScale
    local routeScale = (cfg.routeScale or 1.0) * invScale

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

    -- 1. Area radius circles
    if cfg.showAreaCircles and mapW and mapH and mapW > 0 then
        local pxPerYard = cw / mapW
        for i = 1, #projected do
            local entry = projected[i]
            if entry.pin.radius then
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
                DrawDashedRoute(worldLayer, canvas, "TOPLEFT", a[1], a[2], b[1], b[2], WORLD_STYLE, routeScale * 0.8, LOOP_COLOR, false)
            end
        end
    end

    -- 3. Player -> Pin #1 lead line
    if cfg.showRoute and cfg.showLeadLine and projected[1] and projected[1].pin.isActive then
        local pPos = C_Map and C_Map.GetPlayerMapPosition and C_Map.GetPlayerMapPosition(mapID, "player")
        if pPos then
            local px, py = pPos:GetXY()
            px, py = RA:SafeNum(px), RA:SafeNum(py)
            if px and py and px >= 0 and px <= 1 and py >= 0 and py <= 1 then
                DrawDashedRoute(worldLayer, canvas, "TOPLEFT", px * cw, -py * ch, projected[1].px, projected[1].py,
                    WORLD_STYLE, routeScale * 0.85, LEAD_COLOR, true)
            end
        end
    end

    -- 4. Dashed route legs connecting consecutive projected pins
    if cfg.showRoute and #projected >= 2 then
        for i = 1, #projected - 1 do
            local a = projected[i]
            local b = projected[i + 1]
            local fade = RA:Clamp(1.0 - (i - 1) * 0.08, 0.38, 0.95)
            DrawDashedRoute(worldLayer, canvas, "TOPLEFT", a.px, a.py, b.px, b.py,
                WORLD_STYLE, routeScale, { ROUTE_COLOR[1], ROUTE_COLOR[2], ROUTE_COLOR[3], fade }, true)
        end
    end

    -- 5. Spread overlapping pins slightly and render back-to-front so Pin #1 sits on top
    local baseSize = 21 * pinScale
    for i = #projected, 1, -1 do
        local entry = projected[i]
        local p = entry.pin
        local ox, oy = 0, 0
        for j = 1, i - 1 do
            local other = projected[j]
            local ddx = entry.px - other.px
            local ddy = entry.py - other.py
            if ddx * ddx + ddy * ddy < (baseSize * 0.55) ^ 2 then
                local ang = (i * 1.15)
                ox = ox + math.cos(ang) * baseSize * 0.55
                oy = oy + math.sin(ang) * baseSize * 0.55
            end
        end

        local pin = AcquirePin(worldLayer, true)
        local sz = p.isActive and (25 * pinScale) or (19 * pinScale)
        pin:SetSize(sz, sz)
        pin:ClearAllPoints()
        pin:SetPoint("CENTER", canvas, "TOPLEFT", entry.px + ox, entry.py + oy)
        pin:SetFrameLevel(worldLayer:GetFrameLevel() + (#projected - i) + 5)

        local c = p.color
        pin.disc:SetVertexColor(c[1], c[2], c[3], p.isActive and 1.0 or 0.88)
        pin.num:SetFont(RA.Theme.FONT, math.max(7, math.floor(sz * 0.46 + 0.5)), "OUTLINE")
        pin.num:SetTextColor(1, 1, 1, 1)
        pin.num:SetText(tostring(p.order))

        if p.isActive then
            pin.glow:SetSize(sz * 1.9, sz * 1.9)
            pin.glow:SetVertexColor(c[1], c[2], c[3], 0.45)
            pin.glow:Show()
        else
            pin.glow:Hide()
        end

        pin._pinData = p
    end

    HideUnused(worldLayer)
    worldDirty = false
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
    for i = 1, math.min(6, #routeData.pins) do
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
        if cfg.showLeadLine and mmPts[1] and mmPts[1].pin.isActive then
            local x1, y1, x2, y2 = ClipSegmentToCircle(0, 0, mmPts[1].x, mmPts[1].y, clipR)
            if x1 then
                local insideEnd = (mmPts[1].x ^ 2 + mmPts[1].y ^ 2) <= (clipR ^ 2)
                DrawDashedRoute(minimapLayer, Minimap, "CENTER", x1, y1, x2, y2, MM_STYLE, routeScale * 0.85, LEAD_COLOR, insideEnd)
            end
        end
        for i = 1, #mmPts - 1 do
            local a, b = mmPts[i], mmPts[i + 1]
            local x1, y1, x2, y2 = ClipSegmentToCircle(a.x, a.y, b.x, b.y, clipR)
            if x1 then
                local insideEnd = (b.x ^ 2 + b.y ^ 2) <= (clipR ^ 2)
                DrawDashedRoute(minimapLayer, Minimap, "CENTER", x1, y1, x2, y2, MM_STYLE, routeScale, ROUTE_COLOR, insideEnd)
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

        if not show and m.pin.isActive then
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
            local sz = (m.pin.isActive and 16 or 13) * pinScale
            pin:SetSize(sz, sz)
            pin:ClearAllPoints()
            pin:SetPoint("CENTER", Minimap, "CENTER", drawX, drawY)
            local c = m.pin.color
            pin.disc:SetVertexColor(c[1], c[2], c[3], clamped and 0.75 or 0.96)
            pin.num:SetFont(RA.Theme.FONT, math.max(7, math.floor(sz * 0.52 + 0.5)), "OUTLINE")
            pin.num:SetTextColor(1, 1, 1, 1)
            pin.num:SetText(tostring(m.pin.order))
            if m.pin.isActive and not clamped then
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
-- Initialization & hooks
--------------------------------------------------------------------------------

function MO:Initialize()
    if WorldMapFrame and not worldHooked then
        worldHooked = true
        local canvas = WorldMapFrame:GetCanvas()
        if canvas then
            worldLayer = CreateLayerPool(canvas)
            worldLayer:SetFrameLevel(canvas:GetFrameLevel() + 1800)
        end

        WorldMapFrame:HookScript("OnShow", function()
            worldDirty = true
            C_Timer.After(0, function() MO:RenderWorldMap() end)
        end)
        if WorldMapFrame.OnMapChanged then
            hooksecurefunc(WorldMapFrame, "OnMapChanged", function()
                worldDirty = true
                MO:RenderWorldMap()
            end)
        end
        if WorldMapFrame.OnCanvasScaleChanged then
            hooksecurefunc(WorldMapFrame, "OnCanvasScaleChanged", function()
                worldDirty = true
                MO:RenderWorldMap()
            end)
        end
    end

    if Minimap and not minimapLayer then
        minimapLayer = CreateLayerPool(Minimap)
        minimapLayer:SetFrameLevel(Minimap:GetFrameLevel() + 6)

        local ticker = CreateFrame("Frame")
        ticker:SetScript("OnUpdate", function(_, dt)
            minimapElapsed = minimapElapsed + dt
            if minimapElapsed < MINIMAP_INTERVAL then return end
            minimapElapsed = 0
            MO:RenderMinimap()
            if worldDirty and WorldMapFrame and WorldMapFrame:IsShown() then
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
