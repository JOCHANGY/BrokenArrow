local _, RA = ...

RA.MinimapButton = {}
local MB = RA.MinimapButton

local button

local function UpdatePosition()
    if not (button and Minimap) then return end
    local angle = math.rad(RA.db.profile.minimapButton.angle or 215)
    local radius = ((RA:SafeNum(Minimap:GetWidth()) or 140) * 0.5) + 8
    local x = math.cos(angle) * radius
    local y = math.sin(angle) * radius
    button:ClearAllPoints()
    button:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

function MB:Initialize()
    if button or not Minimap then return end

    button = CreateFrame("Button", "RestedArrowMinimapButton", Minimap)
    button:SetSize(30, 30)
    button:SetFrameStrata("MEDIUM")
    button:SetFrameLevel(8)
    button:SetMovable(true)
    button:RegisterForClicks("LeftButtonUp", "RightButtonUp", "MiddleButtonUp")
    button:RegisterForDrag("LeftButton")

    local bg = button:CreateTexture(nil, "BACKGROUND")
    bg:SetSize(26, 26)
    bg:SetPoint("CENTER")
    bg:SetTexture(RA.MEDIA_PATH .. "CircleFill.tga")
    bg:SetVertexColor(0.06, 0.09, 0.14, 0.96)

    local ring = button:CreateTexture(nil, "BORDER")
    ring:SetSize(28, 28)
    ring:SetPoint("CENTER")
    ring:SetTexture(RA.MEDIA_PATH .. "CircleRing.tga")
    ring:SetVertexColor(0.31, 0.82, 0.77, 0.95)

    local icon = button:CreateTexture(nil, "ARTWORK")
    icon:SetSize(18, 18)
    icon:SetPoint("CENTER", 0, 1)
    icon:SetTexture(RA.MEDIA_PATH .. "Arrow3D.tga")
    icon:SetVertexColor(0.31, 0.92, 0.72, 1)

    local hl = button:CreateTexture(nil, "HIGHLIGHT")
    hl:SetSize(28, 28)
    hl:SetPoint("CENTER")
    hl:SetTexture(RA.MEDIA_PATH .. "BadgeGlow.tga")
    hl:SetVertexColor(0.31, 0.82, 0.77, 0.35)

    button:SetScript("OnDragStart", function(self)
        self:SetScript("OnUpdate", function()
            local mx, my = Minimap:GetCenter()
            local scale = Minimap:GetEffectiveScale()
            local cx, cy = GetCursorPosition()
            if mx and my and scale and scale > 0 then
                local deg = math.deg(math.atan2(cy / scale - my, cx / scale - mx))
                RA.db.profile.minimapButton.angle = deg
                UpdatePosition()
            end
        end)
    end)

    button:SetScript("OnDragStop", function(self)
        self:SetScript("OnUpdate", nil)
    end)

    button:SetScript("OnClick", function(_, btn)
        if btn == "LeftButton" and IsShiftKeyDown() then
            RA.SyncEngine:SmartSyncCurrentGuide(true)
            RA:RequestRefresh("MM_SYNC", true)
        elseif btn == "LeftButton" then
            if RA.MainWindow then RA.MainWindow:Toggle() end
        elseif btn == "RightButton" then
            if RA.GuidePicker then RA.GuidePicker:Toggle() end
        elseif btn == "MiddleButton" then
            if RA.Settings then RA.Settings:Toggle() end
        end
    end)

    button:SetScript("OnEnter", function(self)
        if GameTooltip:IsForbidden() then return end
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:ClearLines()
        GameTooltip:AddLine("|cff4fd1c5Rested|r|cfff6e05eArrow|r |cff64748bv" .. RA.VERSION .. "|r")
        local g = RA.SyncEngine:GetActiveGuide()
        if g then
            local _, total, pct = RA.SyncEngine:GetGuideProgressStats()
            GameTooltip:AddLine(("%s (Step %d/%d • %d%%)"):format(g.name, RA.SyncEngine:GetCurrentStepIndex(), total, pct), 0.85, 0.90, 0.96)
        else
            GameTooltip:AddLine("No guide selected", 0.65, 0.72, 0.80)
        end
        GameTooltip:AddLine(" ")
        GameTooltip:AddDoubleLine("Left-Click", "Toggle Guide Window", 0.31, 0.82, 0.77, 0.88, 0.92, 0.96)
        GameTooltip:AddDoubleLine("Right-Click", "Smart Guide Picker", 0.31, 0.82, 0.77, 0.88, 0.92, 0.96)
        GameTooltip:AddDoubleLine("Shift + Left", "Run Smart Sync", 0.31, 0.82, 0.77, 0.88, 0.92, 0.96)
        GameTooltip:AddDoubleLine("Middle-Click", "Settings", 0.31, 0.82, 0.77, 0.88, 0.92, 0.96)
        GameTooltip:AddLine("Drag to reposition", 0.50, 0.56, 0.65)
        GameTooltip:Show()
    end)

    button:SetScript("OnLeave", function()
        if not GameTooltip:IsForbidden() then GameTooltip:Hide() end
    end)

    UpdatePosition()
    self:Refresh()
end

function MB:Refresh()
    if not button then return end
    button:SetShown(RA.db.profile.minimapButton.shown ~= false)
end
