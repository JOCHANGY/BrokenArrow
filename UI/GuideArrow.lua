local _, RA = ...

RA.GuideArrow = {}
local GA = RA.GuideArrow

local UPDATE_RATE = 0.04
local TWO_PI = math.pi * 2

local TEX_ARROW = RA.MEDIA_PATH .. "Arrow3D.tga"
local TEX_DOWN  = RA.MEDIA_PATH .. "ArrowDown.tga"

local frame
local elapsedAcc = 0
local mapSizeCache = {}
local lastPlayerX, lastPlayerY, lastSpeedSampleTime = nil, nil, nil
local smoothedSpeed = 7.0 -- baseline WoW run speed in yd/s
local lastArrowState = "INIT"

local function NormalizeAngle(rad)
    return ((rad + math.pi) % TWO_PI) - math.pi
end

local function SaveArrowPosition(f)
    if not (RA.db and RA.db.profile and RA.db.profile.arrowPos) then return end
    local p = RA.db.profile.arrowPos
    local point, _, relPoint, x, y = f:GetPoint(1)
    if point and relPoint and x and y then
        p.point = point
        p.relPoint = relPoint
        p.x = math.floor(x + 0.5)
        p.y = math.floor(y + 0.5)
    end
end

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
    if C_Map and C_Map.GetWorldPosFromMapPos then
        local mk = _G.CreateVector2D
        local ok0, c0, p00 = pcall(C_Map.GetWorldPosFromMapPos, mapID, mk and mk(0, 0) or { x = 0, y = 0 })
        local ok1, c1, p10 = pcall(C_Map.GetWorldPosFromMapPos, mapID, mk and mk(1, 0) or { x = 1, y = 0 })
        local ok2, c2, p01 = pcall(C_Map.GetWorldPosFromMapPos, mapID, mk and mk(0, 1) or { x = 0, y = 1 })
        if ok0 and ok1 and ok2 and p00 and p10 and p01 and c0 == c1 and c0 == c2 then
            local x0, y0 = p00:GetXY()
            local x1, y1 = p10:GetXY()
            local x2, y2 = p01:GetXY()
            x0, y0 = RA:SafeNum(x0), RA:SafeNum(y0)
            x1, y1 = RA:SafeNum(x1), RA:SafeNum(y1)
            x2, y2 = RA:SafeNum(x2), RA:SafeNum(y2)
            if x0 and y0 and x1 and y1 and x2 and y2 then
                local w = math.sqrt((x1 - x0) ^ 2 + (y1 - y0) ^ 2)
                local h = math.sqrt((x2 - x0) ^ 2 + (y2 - y0) ^ 2)
                if w > 0 and h > 0 then
                    mapSizeCache[mapID] = { w, h }
                    return w, h
                end
            end
        end
    end
    return nil, nil
end

local function GetFacingColor(deltaRad)
    local cfg = RA.db.profile.arrow.colors
    local fC = cfg.facing or { r = 0.22, g = 0.90, b = 0.52 }
    local mC = cfg.mid    or { r = 0.98, g = 0.80, b = 0.22 }
    local aC = cfg.away   or { r = 0.96, g = 0.34, b = 0.34 }

    -- perc: 1.0 = facing straight at target, 0.0 = facing directly away
    local perc = RA:Clamp(1.0 - (math.abs(deltaRad) / math.pi), 0, 1)
    if perc >= 0.5 then
        local t = (perc - 0.5) * 2
        return mC.r + (fC.r - mC.r) * t, mC.g + (fC.g - mC.g) * t, mC.b + (fC.b - mC.b) * t
    else
        local t = perc * 2
        return aC.r + (mC.r - aC.r) * t, aC.g + (mC.g - aC.g) * t, aC.b + (mC.b - aC.b) * t
    end
end

local function ComputeVectorToWaypoint(wp)
    if not wp then return nil, nil, "NO_WAYPOINT" end

    local inInst, instType = false, "none"
    if _G.IsInInstance then
        inInst, instType = _G.IsInInstance()
    end
    if inInst and instType ~= "scenario" and instType ~= "none" then
        return nil, nil, "INSTANCE"
    end

    -- 1. Preferred: HereBeDragons world-space vector (works seamlessly across zones on same continent!)
    if RA.HBD and wp.wx and wp.wy then
        local px, py, pInst = RA.HBD:GetPlayerWorldPosition()
        px, py, pInst = RA:SafeNum(px), RA:SafeNum(py), RA:SafeNum(pInst)
        if px and py and pInst then
            if wp.instance and wp.instance ~= pInst then
                return nil, nil, "DIFF_CONTINENT"
            end
            local angle, dist = RA.HBD:GetWorldVector(pInst, px, py, wp.wx, wp.wy)
            angle, dist = RA:SafeNum(angle), RA:SafeNum(dist)
            if angle and dist then
                return angle, dist, "OK", px, py
            end
        end
    end

    -- 2. Fallback: C_Map projection
    if C_Map and C_Map.GetBestMapForUnit and C_Map.GetPlayerMapPosition and wp.mapID and wp.x and wp.y then
        local curMap = RA:SafeNum(C_Map.GetBestMapForUnit("player"))
        if not curMap then return nil, nil, "UNAVAILABLE" end

        local okPos, pos = pcall(C_Map.GetPlayerMapPosition, wp.mapID, "player")
        if okPos and pos then
            local px, py = pos:GetXY()
            px, py = RA:SafeNum(px), RA:SafeNum(py)
            if px and py then
                local w, h = GetMapSizeYards(wp.mapID)
                if (not w or not h) and wp.mapID == curMap then
                    w, h = 3000, 2000
                end
                if w and h then
                    local dx = (wp.x / 100 - px) * w
                    local dy = (py - wp.y / 100) * h
                    local dist = math.sqrt(dx * dx + dy * dy)
                    local angle = math.atan2(-dx, dy)
                    return angle, dist, "OK", px * w, py * h
                end
            end
        end
        return nil, nil, "WRONG_MAP"
    end

    return nil, nil, "UNAVAILABLE"
end

local function SetStatusBadge(text, color)
    lastArrowState = "BADGE:" .. tostring(text)
    frame.arrowTex:Hide()
    frame.downTex:Hide()
    frame.statusPill:Show()
    frame.statusPill:SetBackdropBorderColor(color[1], color[2], color[3], 0.9)
    frame.statusPill:SetBackdropColor(color[1] * 0.18, color[2] * 0.18, color[3] * 0.18, 0.92)
    frame.statusText:SetTextColor(color[1], color[2], color[3], 1)
    frame.statusText:SetText(text)
    local w = math.max(96, (frame.statusText:GetStringWidth() or 70) + 22)
    frame.statusPill:SetWidth(w)
end

local function GetShortActionText(step, state, wp)
    if step and step.isRouteStop and state and state.segStates then
        -- Match the exact incomplete segment whose waypoint the arrow is currently targeting
        if wp then
            for i = 1, #step.segments do
                local seg = step.segments[i]
                local ss = state.segStates[i]
                local meta = step.taskMeta and step.taskMeta[i]
                local swp = (meta and meta.waypoint) or seg.waypoint
                if seg.actionable and ss and not ss.done and not ss.skipped and swp == wp then
                    local txt = RA.TextFormatter:FormatSegmentText(seg, ss)
                    return RA.TextFormatter:Truncate(RA.TextFormatter:StripMarkup(txt), 48)
                end
            end
        end
    end
    if wp and wp.title and wp.title ~= "" then
        return RA.TextFormatter:Truncate(RA.TextFormatter:StripMarkup(wp.title), 48)
    end
    if step and state and state.segStates then
        for i = 1, #step.segments do
            local seg = step.segments[i]
            local ss = state.segStates[i]
            if seg.actionable and ss and not ss.done and not ss.skipped then
                local txt = RA.TextFormatter:FormatSegmentText(seg, ss)
                return RA.TextFormatter:Truncate(RA.TextFormatter:StripMarkup(txt), 48)
            end
        end
    end
    return step and step.title or ""
end

local function UpdateArrowTick(dt)
    local cfg = RA.db and RA.db.profile and RA.db.profile.arrow
    if not (cfg and cfg.enabled) then
        lastArrowState = "DISABLED"
        frame:Hide()
        return
    end

    local guide = RA.SyncEngine:GetActiveGuide()
    local step, state, isCatchUp = RA.SyncEngine:GetCurrentStep()
    if not guide then
        lastArrowState = "NO_GUIDE"
        frame:Hide()
        return
    end

    local inInst, instType = false, "none"
    if _G.IsInInstance then inInst, instType = _G.IsInInstance() end
    if cfg.hideInInstance and inInst and instType ~= "scenario" and instType ~= "none" then
        lastArrowState = "HIDDEN_INSTANCE"
        frame:Hide()
        return
    end

    local T = RA.Theme
    if not step then
        if guide.isStandalone then
            frame:Show()
            local sum = RA.SyncEngine:GetRouteSummary()
            if sum and sum.indexing then
                SetStatusBadge("INDEXING...", T.Colors.accent)
                frame.zoneText:SetText("Scanning QuestieDB")
            elseif guide.standaloneMode == "zone" and not (sum and sum.noQuestDB) then
                SetStatusBadge("ZONE CLEAR", T.Colors.green)
                frame.zoneText:SetText("Travel to a new zone")
            else
                SetStatusBadge("NO QUESTS", T.Colors.textMuted)
                frame.zoneText:SetText("Accept quests or /ra zone")
            end
            frame.distText:SetText("")
            frame.titleText:SetText(cfg.showTitle and guide.name or "")
            return
        end
        lastArrowState = "NO_STEP"
        frame:Hide()
        return
    end

    frame:Show()

    local wp = RA.SyncEngine:GetActiveWaypointForStep(step, state)
    local actionLabel = GetShortActionText(step, state, wp)

    -- Check guide completion
    local curIdx = RA.SyncEngine:GetCurrentStepIndex()
    if not guide.isStandalone and not isCatchUp and curIdx == #guide.steps and state and (state.status == "DONE" or state.status == "SKIPPED") then
        SetStatusBadge("GUIDE COMPLETE", T.Colors.green)
        frame.distText:SetText("")
        frame.titleText:SetText(guide.name)
        frame.zoneText:SetText("Open Picker (/ra pick) for next zone")
        return
    end

    if not wp then
        SetStatusBadge(isCatchUp and "CATCH-UP STEP" or "MANUAL STEP", T.Colors.accent)
        frame.distText:SetText("")
        frame.titleText:SetText(cfg.showTitle and actionLabel or "")
        frame.zoneText:SetText("")
        return
    end

    local angle, dist, status, sx, sy = ComputeVectorToWaypoint(wp)

    -- Format zone subtitle when destination is in a different map
    local curMap = C_Map and C_Map.GetBestMapForUnit and RA:SafeNum(C_Map.GetBestMapForUnit("player"))
    local zoneHint = ""
    if wp.mapID and wp.x and wp.y and (status ~= "OK" or (curMap and curMap ~= wp.mapID)) then
        local mi = C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(wp.mapID)
        local zName = mi and mi.name or ("Map " .. wp.mapID)
        zoneHint = string.format("%s (%.1f, %.1f)", zName, wp.x, wp.y)
    elseif RA.SyncEngine:GetFocusWaypoint() then
        zoneHint = "Focused waypoint (right-click to clear)"
    elseif isCatchUp then
        zoneHint = "Catch-Up prerequisite"
    elseif step.isRouteStop then
        local stops = RA.SyncEngine:GetRouteStops()
        local nStops = #stops
        local nSegs = #step.segments
        if nSegs > 1 then
            zoneHint = string.format("%s  •  Stop 1/%d (%d tasks)", step.stopLabel or "BATCH", nStops, nSegs)
        elseif nStops > 1 then
            zoneHint = string.format("%s  •  Stop 1/%d", step.stopLabel or "BATCH", nStops)
        end
    end
    frame.zoneText:SetText(zoneHint)
    frame.titleText:SetText(cfg.showTitle and actionLabel or "")

    if status == "DIFF_CONTINENT" then
        SetStatusBadge("OTHER CONTINENT", T.Colors.amber)
        frame.distText:SetText("Take boat / zeppelin / hearth")
        return
    elseif status == "WRONG_MAP" then
        SetStatusBadge("OTHER ZONE", T.Colors.amber)
        frame.distText:SetText("")
        return
    elseif status == "INSTANCE" then
        SetStatusBadge("IN INSTANCE", T.Colors.violet)
        frame.distText:SetText("")
        return
    elseif status ~= "OK" or not angle or not dist then
        SetStatusBadge("LOCATING...", T.Colors.textMuted)
        frame.distText:SetText("")
        return
    end

    -- Speed tracking for ETA
    local now = GetTime()
    local unitSpeed = _G.GetUnitSpeed and RA:SafeNum(_G.GetUnitSpeed("player"))
    if unitSpeed and unitSpeed > 0.5 then
        smoothedSpeed = smoothedSpeed * 0.75 + unitSpeed * 0.25
    elseif sx and sy and lastPlayerX and lastPlayerY and lastSpeedSampleTime then
        local sdt = now - lastSpeedSampleTime
        if sdt >= 0.25 then
            local moved = math.sqrt((sx - lastPlayerX) ^ 2 + (sy - lastPlayerY) ^ 2)
            local measured = moved / sdt
            if measured > 0.5 and measured < 120 then
                smoothedSpeed = smoothedSpeed * 0.7 + measured * 0.3
            end
            lastPlayerX, lastPlayerY, lastSpeedSampleTime = sx, sy, now
        end
    elseif sx and sy then
        lastPlayerX, lastPlayerY, lastSpeedSampleTime = sx, sy, now
    end

    local arriveRadius = wp.radius or (RA.db.profile.sync.arrivalRadiusDefault or 14)
    arriveRadius = RA:Clamp(arriveRadius, 6, 45)

    -- Arrival check
    if dist <= arriveRadius then
        if step.isLoop and #step.waypoints > 1 then
            RA.SyncEngine:AdvanceLoopWaypoint(step)
        elseif step.isTravelOnly and not RA.SyncEngine:IsBrowsing() then
            RA.SyncEngine:MarkWaypointArrived(step)
        end

        lastArrowState = "ARRIVED"
        frame.statusPill:Hide()
        frame.arrowTex:Hide()
        frame.downTex:Show()
        local ac = cfg.colors.arrive or { r = 0.31, g = 0.82, b = 0.77 }
        frame.downTex:SetVertexColor(ac.r, ac.g, ac.b, 1)
        local bob = math.sin(now * 4.2) * 5.0
        frame.downTex:ClearAllPoints()
        frame.downTex:SetPoint("CENTER", frame.iconAnchor, "CENTER", 0, bob)

        if cfg.showDistance then
            frame.distText:SetText(string.format("|cff4fd1c5ARRIVED|r  (%s)", RA.TextFormatter:FormatDistance(dist)))
        else
            frame.distText:SetText("|cff4fd1c5ARRIVED|r")
        end
        return
    end

    -- Directional 3D arrow rotation
    local facing = _G.GetPlayerFacing and RA:SafeNum(_G.GetPlayerFacing())
    if not facing then
        SetStatusBadge("NO COMPASS", T.Colors.textMuted)
        frame.distText:SetText(cfg.showDistance and RA.TextFormatter:FormatDistance(dist) or "")
        return
    end

    lastArrowState = "ARROW"
    local delta = NormalizeAngle(angle - facing)
    frame.statusPill:Hide()
    frame.downTex:Hide()
    frame.arrowTex:Show()
    frame.arrowTex:SetRotation(delta)

    local r, g, b = GetFacingColor(delta)
    frame.arrowTex:SetVertexColor(r, g, b, 1)

    -- Subtle zoom pulse when pointing nearly dead-on target
    local onCourse = math.abs(delta) < 0.22
    local baseSz = 60
    local sz = onCourse and (baseSz + math.sin(now * 5.0) * 1.8) or baseSz
    frame.arrowTex:SetSize(sz, sz)

    if cfg.showDistance then
        local dStr = RA.TextFormatter:FormatDistance(dist)
        local eta = cfg.showETA and RA.TextFormatter:FormatETA(dist, smoothedSpeed) or nil
        if eta then
            frame.distText:SetText(string.format("%s  |cff64748b•|r  %s", dStr, eta))
        else
            frame.distText:SetText(dStr)
        end
    else
        frame.distText:SetText("")
    end
end

function GA:Initialize()
    if frame then return end
    local T = RA.Theme
    local pos = RA.db.profile.arrowPos

    frame = CreateFrame("Button", "RestedArrowNavArrow", UIParent)
    frame:SetSize(210, 108)
    frame:SetFrameStrata("MEDIUM")
    frame:SetClampedToScreen(true)
    frame:RegisterForClicks("RightButtonUp")
    frame:ClearAllPoints()
    frame:SetPoint(pos.point or "TOP", UIParent, pos.relPoint or "TOP", pos.x or 0, pos.y or -110)

    RA:MakeDraggable(frame, {
        canDrag = function() return not RA.db.profile.arrow.locked end,
        onStop = SaveArrowPosition,
    })

    local iconAnchor = CreateFrame("Frame", nil, frame)
    iconAnchor:SetSize(64, 64)
    iconAnchor:SetPoint("TOP", frame, "TOP", 0, 0)
    frame.iconAnchor = iconAnchor

    local arrowTex = iconAnchor:CreateTexture(nil, "ARTWORK")
    arrowTex:SetSize(60, 60)
    arrowTex:SetPoint("CENTER", iconAnchor, "CENTER", 0, 0)
    arrowTex:SetTexture(TEX_ARROW)
    frame.arrowTex = arrowTex

    local downTex = iconAnchor:CreateTexture(nil, "ARTWORK")
    downTex:SetSize(56, 56)
    downTex:SetPoint("CENTER", iconAnchor, "CENTER", 0, 0)
    downTex:SetTexture(TEX_DOWN)
    downTex:Hide()
    frame.downTex = downTex

    local statusPill = CreateFrame("Frame", nil, iconAnchor, RA:GetBackdropTemplate())
    statusPill:SetSize(118, 24)
    statusPill:SetPoint("CENTER", iconAnchor, "CENTER", 0, -4)
    T:ApplyBackdrop(statusPill, T.Colors.bgHeader, T.Colors.borderAccent)
    local statusText = statusPill:CreateFontString(nil, "OVERLAY")
    T:SetFont(statusText, 9, "OUTLINE")
    statusText:SetPoint("CENTER", 0, 0)
    statusPill:Hide()
    frame.statusPill = statusPill
    frame.statusText = statusText

    local distText = frame:CreateFontString(nil, "OVERLAY")
    T:SetFont(distText, 11, "OUTLINE")
    distText:SetPoint("TOP", iconAnchor, "BOTTOM", 0, 0)
    distText:SetJustifyH("CENTER")
    distText:SetTextColor(0.95, 0.97, 1.0, 1)
    frame.distText = distText

    local titleText = frame:CreateFontString(nil, "OVERLAY")
    T:SetFont(titleText, 10, "OUTLINE")
    titleText:SetPoint("TOP", distText, "BOTTOM", 0, -2)
    titleText:SetWidth(220)
    titleText:SetJustifyH("CENTER")
    titleText:SetWordWrap(true)
    titleText:SetTextColor(0.88, 0.92, 0.96, 1)
    frame.titleText = titleText

    local zoneText = frame:CreateFontString(nil, "OVERLAY")
    T:SetFont(zoneText, 9, "OUTLINE")
    zoneText:SetPoint("TOP", titleText, "BOTTOM", 0, -1)
    zoneText:SetJustifyH("CENTER")
    zoneText:SetTextColor(T.Colors.accent[1], T.Colors.accent[2], T.Colors.accent[3], 0.92)
    frame.zoneText = zoneText

    frame:SetScript("OnClick", function(_, button)
        if button ~= "RightButton" then return end
        local items = {
            { text = "RestedArrow Navigation", isHeader = true },
        }
        if RA.SyncEngine:GetFocusWaypoint() then
            items[#items + 1] = {
                text = "Clear Focused Waypoint",
                color = T.Colors.amber,
                onClick = function() RA.SyncEngine:SetFocusWaypoint(nil) end,
            }
        end
        items[#items + 1] = {
            text = RA.db.profile.arrow.locked and "Unlock Arrow" or "Lock Arrow",
            onClick = function()
                RA.db.profile.arrow.locked = not RA.db.profile.arrow.locked
                RA:Print(RA.db.profile.arrow.locked and "Arrow locked." or "Arrow unlocked.")
            end,
        }
        if RA.SyncEngine:IsStandaloneMode() then
            local alt = RA.SyncEngine:GetStandaloneMode() == "zone" and "questlog" or "zone"
            items[#items + 1] = {
                text = alt == "questlog" and "Switch to Quest Log Only" or "Switch to Zone Auto-Router",
                color = T.Colors.gold,
                onClick = function()
                    RA.SyncEngine:SetGuideSource(alt, true)
                end,
            }
            if RA.RXPAdapter:GetGuideCount() > 0 then
                items[#items + 1] = {
                    text = "Open Guide Picker (/ra pick)",
                    color = T.Colors.cyan,
                    onClick = function()
                        if RA.GuidePicker then RA.GuidePicker:Show() end
                    end,
                }
            end
        else
            items[#items + 1] = {
                text = RA.SyncEngine:GetRouteMode() == "smart"
                    and "Switch to Sequential Order"
                    or "Switch to Smart Batch Route",
                color = T.Colors.gold,
                onClick = function()
                    RA.SyncEngine:ToggleRouteMode()
                end,
            }
        end
        items[#items + 1] = {
            text = "Run Smart Sync",
            color = T.Colors.accent,
            onClick = function()
                RA.SyncEngine:SmartSyncCurrentGuide(true)
                RA:RequestRefresh("ARROW_SYNC", true)
            end,
        }
        items[#items + 1] = {
            text = "Skip to Next Step",
            onClick = function()
                RA.SyncEngine:StepNext()
                RA:RequestRefresh("ARROW_NEXT", true)
            end,
        }
        items[#items + 1] = {
            text = "Hide Arrow (/ra arrow to restore)",
            color = T.Colors.textMuted,
            onClick = function()
                RA.db.profile.arrow.enabled = false
                GA:Refresh()
            end,
        }
        T:ShowContextMenu(items)
    end)

    frame:SetScript("OnUpdate", function(_, dt)
        elapsedAcc = elapsedAcc + dt
        if elapsedAcc < UPDATE_RATE then return end
        elapsedAcc = 0
        UpdateArrowTick(dt)
    end)

    self.frame = frame
    self:ApplyScale()
    self:Refresh()
end

function GA:ApplyScale()
    if not frame then return end
    local s = RA:Clamp(tonumber(RA.db.profile.arrow.scale) or 1.0, 0.5, 2.0)
    frame:SetScale(s)
end

function GA:GetStatusSummary()
    local enabled = RA.db and RA.db.profile and RA.db.profile.arrow and RA.db.profile.arrow.enabled and "ON" or "OFF"
    if not frame then
        return "enabled=" .. enabled .. " | frame=nil"
    end
    local shown = frame:IsShown() and "shown" or "hidden"
    local pt, _, _, x, y = frame:GetPoint(1)
    local posStr = pt and string.format("%s(%d,%d)", pt, math.floor((x or 0) + 0.5), math.floor((y or 0) + 0.5)) or "unanchored"
    local step, state = RA.SyncEngine and RA.SyncEngine:GetCurrentStep()
    local wp = step and RA.SyncEngine:GetActiveWaypointForStep(step, state) or nil
    local wpStr = (wp and wp.mapID and wp.x and wp.y)
        and string.format("map %d (%.1f, %.1f)", wp.mapID, wp.x, wp.y)
        or "none"
    return string.format("enabled=%s | %s | state=%s | wp=%s | pos=%s", enabled, shown, lastArrowState, wpStr, posStr)
end

function GA:Refresh()
    if not frame then return end
    self:ApplyScale()
    elapsedAcc = UPDATE_RATE
    UpdateArrowTick(UPDATE_RATE)
end
