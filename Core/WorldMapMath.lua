local _, RA = ...

-- Lightweight native C_Map / UnitPosition world-coordinate bridge matching the
-- HereBeDragons-2.0 subset used by RestedArrow, so cross-zone arrow vectors,
-- yardage distances, and map/minimap projection work with zero external libs.
RA.WorldMapMath = {
    isBuiltin = true,
}
local WMM = RA.WorldMapMath

local TWO_PI = math.pi * 2
local mapCache = {} -- [uiMapID] = { w, h, left, top, instance } or false

local function MakeVec(x, y)
    if _G.CreateVector2D then
        return _G.CreateVector2D(x, y)
    end
    return { x = x, y = y }
end

local function GetMapBounds(mapID)
    if not mapID then return nil end
    local cached = mapCache[mapID]
    if cached ~= nil then
        return cached ~= false and cached or nil
    end
    if not (C_Map and C_Map.GetWorldPosFromMapPos) then
        return nil
    end

    local okC, inst, center = pcall(C_Map.GetWorldPosFromMapPos, mapID, MakeVec(0.5, 0.5))
    inst = okC and RA:SafeNum(inst) or nil
    if not (inst and center and center.GetXY) then
        mapCache[mapID] = false
        return nil
    end
    local cTop, cLeft = center:GetXY()
    cTop, cLeft = RA:SafeNum(cTop), RA:SafeNum(cLeft)
    if not (cTop and cLeft) then
        mapCache[mapID] = false
        return nil
    end

    local w, h
    if C_Map.GetMapWorldSize then
        local okS, sw, sh = pcall(C_Map.GetMapWorldSize, mapID)
        sw = okS and RA:SafeNum(sw) or nil
        sh = okS and RA:SafeNum(sh) or nil
        if sw and sh and sw > 0 and sh > 0 then
            w, h = sw, sh
        end
    end
    if not (w and h) then
        local okTL, _, tl = pcall(C_Map.GetWorldPosFromMapPos, mapID, MakeVec(0, 0))
        if okTL and tl and tl.GetXY then
            local tlTop, tlLeft = tl:GetXY()
            tlTop, tlLeft = RA:SafeNum(tlTop), RA:SafeNum(tlLeft)
            if tlTop and tlLeft then
                local cw = (tlLeft - cLeft) * 2
                local ch = (tlTop - cTop) * 2
                if cw > 0 and ch > 0 then
                    w, h = cw, ch
                end
            end
        end
    end

    if not (w and h and w > 0 and h > 0) then
        mapCache[mapID] = false
        return nil
    end

    local entry = {
        w = w,
        h = h,
        left = cLeft + (w * 0.5),
        top = cTop + (h * 0.5),
        instance = inst,
    }
    mapCache[mapID] = entry
    return entry
end

function WMM:GetZoneSize(mapID)
    local b = GetMapBounds(mapID)
    if not b then return nil, nil end
    return b.w, b.h
end

function WMM:GetWorldCoordinatesFromZone(x, y, mapID)
    local b = GetMapBounds(mapID)
    if not b or not x or not y then return nil, nil, nil end
    return b.left - b.w * x, b.top - b.h * y, b.instance
end

function WMM:GetZoneCoordinatesFromWorld(wx, wy, mapID, allowOutside)
    local b = GetMapBounds(mapID)
    if not b or not wx or not wy then return nil, nil end
    local x = (b.left - wx) / b.w
    local y = (b.top - wy) / b.h
    if not allowOutside and (x < 0 or x > 1 or y < 0 or y > 1) then
        return nil, nil
    end
    return x, y
end

function WMM:GetPlayerWorldPosition()
    if _G.UnitPosition then
        local ok, posY, posX, _, inst = pcall(_G.UnitPosition, "player")
        if ok then
            local x, y = RA:SafeNum(posX), RA:SafeNum(posY)
            inst = RA:SafeNum(inst)
            if x and y and inst then
                return x, y, inst
            end
        end
    end
    if C_Map and C_Map.GetBestMapForUnit and C_Map.GetPlayerMapPosition then
        local curMap = RA:SafeNum(C_Map.GetBestMapForUnit("player"))
        if curMap then
            local okP, pos = pcall(C_Map.GetPlayerMapPosition, curMap, "player")
            if okP and pos and pos.GetXY then
                local px, py = pos:GetXY()
                px, py = RA:SafeNum(px), RA:SafeNum(py)
                if px and py then
                    return self:GetWorldCoordinatesFromZone(px, py, curMap)
                end
            end
        end
    end
    return nil, nil, nil
end

function WMM:GetWorldDistance(instance, oX, oY, dX, dY)
    if not (oX and oY and dX and dY) then return nil, nil, nil end
    local dx = dX - oX
    local dy = dY - oY
    return math.sqrt(dx * dx + dy * dy), dx, dy
end

function WMM:GetWorldVector(instance, oX, oY, dX, dY)
    local dist, dx, dy = self:GetWorldDistance(instance, oX, oY, dX, dY)
    if not dist then return nil, nil end
    local angle = math.atan2(-dx, dy)
    if angle > 0 then
        angle = TWO_PI - angle
    else
        angle = -angle
    end
    return angle, dist
end
