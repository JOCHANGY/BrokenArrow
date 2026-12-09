local _, RA = ...

RA.MainWindow = {}
local MW = RA.MainWindow

local MIN_W = 290
local MIN_H = 210
local MIN_H_COLLAPSED = 132
local HEADER_H = 30
local SUBBAR_H = 22

local function SaveWindowPosition(frame)
    if not (RA.db and RA.db.profile and RA.db.profile.window) then return end
    local w = RA.db.profile.window
    local point, _, relPoint, x, y = frame:GetPoint(1)
    if point and relPoint and x and y then
        w.point = point
        w.relPoint = relPoint
        w.x = math.floor(x + 0.5)
        w.y = math.floor(y + 0.5)
    end
    w.w = math.floor(frame:GetWidth() + 0.5)
    if not w.minimized then
        w.h = math.floor(frame:GetHeight() + 0.5)
        w.restoreH = w.h
    end
end

local function CreateAlertPill(parent, bg, border, textColor, onClick)
    local T = RA.Theme
    local btn = CreateFrame("Button", nil, parent, RA:GetBackdropTemplate())
    btn:SetHeight(19)
    T:ApplyBackdrop(btn, bg, border)

    local fs = btn:CreateFontString(nil, "OVERLAY")
    T:SetFont(fs, 9)
    fs:SetPoint("LEFT", 7, 0)
    fs:SetPoint("RIGHT", -7, 0)
    fs:SetJustifyH("LEFT")
    fs:SetWordWrap(false)
    fs:SetTextColor(textColor[1], textColor[2], textColor[3], 1)
    btn.fs = fs

    btn:SetScript("OnClick", onClick)
    btn:SetScript("OnEnter", function(self)
        self:SetAlpha(0.90)
        if self._tipFn and not GameTooltip:IsForbidden() then
            GameTooltip:SetOwner(self, "ANCHOR_LEFT")
            GameTooltip:ClearLines()
            self._tipFn(GameTooltip)
            GameTooltip:Show()
        end
    end)
    btn:SetScript("OnLeave", function(self)
        self:SetAlpha(1.0)
        if not GameTooltip:IsForbidden() then GameTooltip:Hide() end
    end)
    btn:Hide()
    return btn
end

function MW:Initialize()
    if self.frame then return end
    local T = RA.Theme
    local wCfg = RA.db.profile.window

    local f = T:CreatePanel("RestedArrowMainWindow", UIParent, T.Colors.bg, T.Colors.border)
    f:SetFrameStrata("MEDIUM")
    f:SetClampedToScreen(true)
    f:SetResizable(true)
    if f.SetResizeBounds then
        f:SetResizeBounds(MIN_W, MIN_H, 580, 780)
    elseif f.SetMinResize then
        f:SetMinResize(MIN_W, MIN_H)
        f:SetMaxResize(580, 780)
    end
    f:SetSize(wCfg.w or 348, wCfg.minimized and MIN_H_COLLAPSED or (wCfg.h or 440))
    f:ClearAllPoints()
    f:SetPoint(wCfg.point or "RIGHT", UIParent, wCfg.relPoint or "RIGHT", wCfg.x or -36, wCfg.y or 40)

    RA:MakeDraggable(f, {
        canDrag = function() return not RA.db.profile.general.locked end,
        onStop = function(frame)
            SaveWindowPosition(frame)
            if RA.ActionBar then RA.ActionBar:Refresh() end
        end,
    })

    ----------------------------------------------------------------------------
    -- Header Bar
    ----------------------------------------------------------------------------
    local header = CreateFrame("Frame", nil, f, RA:GetBackdropTemplate())
    header:SetHeight(HEADER_H)
    header:SetPoint("TOPLEFT", 0, 0)
    header:SetPoint("TOPRIGHT", 0, 0)
    T:ApplyBackdrop(header, T.Colors.bgHeader, T.Colors.border)
    RA:AddDragHandle(header, f)
    f.header = header

    -- Left brand accent bar
    local brandBar = header:CreateTexture(nil, "OVERLAY")
    brandBar:SetSize(3, HEADER_H - 2)
    brandBar:SetPoint("LEFT", 1, 0)
    brandBar:SetColorTexture(T.Colors.accent[1], T.Colors.accent[2], T.Colors.accent[3], 1)

    -- Header right icon buttons (right to left)
    local closeBtn = T:CreateButton(header, "×", 20, 20, {
        fontSize = 13,
        bg = { 0, 0, 0, 0 },
        border = { 0, 0, 0, 0 },
        tooltip = "Hide window (/ra to reopen)",
        onClick = function() MW:SetVisible(false) end,
    })
    closeBtn:SetPoint("RIGHT", -4, 0)

    local settingsBtn = T:CreateButton(header, "⚙", 20, 20, {
        fontSize = 12,
        bg = { 0, 0, 0, 0 },
        border = { 0, 0, 0, 0 },
        tooltip = "Settings",
        onClick = function() if RA.Settings then RA.Settings:Toggle() end end,
    })
    settingsBtn:SetPoint("RIGHT", closeBtn, "LEFT", -2, 0)

    local minBtn = T:CreateButton(header, wCfg.minimized and "+" or "–", 20, 20, {
        fontSize = 12,
        bg = { 0, 0, 0, 0 },
        border = { 0, 0, 0, 0 },
        tooltip = "Minimize / Expand",
        onClick = function() MW:ToggleMinimized() end,
    })
    minBtn:SetPoint("RIGHT", settingsBtn, "LEFT", -2, 0)
    f.minBtn = minBtn

    local nextBtn = T:CreateButton(header, "›", 18, 20, {
        fontSize = 13,
        bg = { 0.11, 0.15, 0.21, 0.85 },
        border = T.Colors.borderSoft,
        tooltip = "Next step (or focus next route stop)",
        onClick = function()
            RA.SyncEngine:StepNext()
            RA:RequestRefresh("BTN_NEXT", true)
        end,
    })
    nextBtn:SetPoint("RIGHT", minBtn, "LEFT", -4, 0)

    local prevBtn = T:CreateButton(header, "‹", 18, 20, {
        fontSize = 13,
        bg = { 0.11, 0.15, 0.21, 0.85 },
        border = T.Colors.borderSoft,
        tooltip = "Previous step (or focus previous route stop)",
        onClick = function()
            RA.SyncEngine:StepPrev()
            RA:RequestRefresh("BTN_PREV", true)
        end,
    })
    prevBtn:SetPoint("RIGHT", nextBtn, "LEFT", -2, 0)

    local syncBtn = T:CreateButton(header, "Sync", 36, 20, {
        fontSize = 9,
        primary = true,
        tooltip = "Smart Sync: jump past completed quests, satisfied grinds & obsolete travel",
        onClick = function()
            RA.SyncEngine:SmartSyncCurrentGuide(true)
            RA:RequestRefresh("BTN_SYNC", true)
        end,
    })
    syncBtn:SetPoint("RIGHT", prevBtn, "LEFT", -4, 0)

    -- Clickable guide title button -> Smart Guide Picker
    local titleBtn = CreateFrame("Button", nil, header)
    titleBtn:SetPoint("LEFT", 10, 0)
    titleBtn:SetPoint("RIGHT", syncBtn, "LEFT", -6, 0)
    titleBtn:SetHeight(HEADER_H - 4)
    titleBtn:RegisterForDrag("LeftButton")
    titleBtn:SetScript("OnDragStart", function() RA:StartDrag(f) end)
    titleBtn:SetScript("OnDragStop", function() RA:StopDrag(f) end)

    local titleFS = titleBtn:CreateFontString(nil, "OVERLAY")
    T:SetFont(titleFS, 11)
    titleFS:SetPoint("LEFT", 0, 0)
    titleFS:SetPoint("RIGHT", -12, 0)
    titleFS:SetJustifyH("LEFT")
    titleFS:SetWordWrap(false)
    titleFS:SetTextColor(T.Colors.text[1], T.Colors.text[2], T.Colors.text[3], 1)
    titleFS:SetText("Select a Guide...")
    f.titleFS = titleFS

    local caret = titleBtn:CreateFontString(nil, "OVERLAY")
    T:SetFont(caret, 9)
    caret:SetPoint("RIGHT", 0, 0)
    caret:SetText("▼")
    caret:SetTextColor(T.Colors.accent[1], T.Colors.accent[2], T.Colors.accent[3], 0.9)

    titleBtn:SetScript("OnEnter", function()
        titleFS:SetTextColor(T.Colors.accent[1], T.Colors.accent[2], T.Colors.accent[3], 1)
        if not GameTooltip:IsForbidden() then
            GameTooltip:SetOwner(titleBtn, "ANCHOR_TOPLEFT")
            GameTooltip:ClearLines()
            local g = RA.SyncEngine:GetActiveGuide()
            if g then
                GameTooltip:AddLine(g.name, 0.31, 0.82, 0.77)
                GameTooltip:AddLine(g.group .. (g.subgroup and (" — " .. g.subgroup) or ""), 0.65, 0.72, 0.80)
                if g.imported then
                    GameTooltip:AddLine("Source: Imported RestedXP Guide", 0.29, 0.87, 0.50)
                end
            end
            GameTooltip:AddLine("Click to open Smart Guide Picker", 0.91, 0.94, 0.97)
            GameTooltip:Show()
        end
    end)
    titleBtn:SetScript("OnLeave", function()
        titleFS:SetTextColor(T.Colors.text[1], T.Colors.text[2], T.Colors.text[3], 1)
        if not GameTooltip:IsForbidden() then GameTooltip:Hide() end
    end)
    titleBtn:SetScript("OnClick", function()
        if RA.GuidePicker then RA.GuidePicker:Toggle() end
    end)

    ----------------------------------------------------------------------------
    -- Thin Progress Strip + Subtitle Row
    ----------------------------------------------------------------------------
    local progTrack = f:CreateTexture(nil, "BACKGROUND")
    progTrack:SetHeight(3)
    progTrack:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 1, 0)
    progTrack:SetPoint("TOPRIGHT", header, "BOTTOMRIGHT", -1, 0)
    progTrack:SetColorTexture(0.11, 0.14, 0.20, 1)

    local progFill = f:CreateTexture(nil, "ARTWORK")
    progFill:SetHeight(3)
    progFill:SetPoint("TOPLEFT", progTrack, "TOPLEFT", 0, 0)
    progFill:SetWidth(1)
    progFill:SetColorTexture(T.Colors.accent[1], T.Colors.accent[2], T.Colors.accent[3], 1)
    f.progTrack = progTrack
    f.progFill = progFill

    local subBar = CreateFrame("Frame", nil, f)
    subBar:SetHeight(SUBBAR_H)
    subBar:SetPoint("TOPLEFT", progTrack, "BOTTOMLEFT", 8, 0)
    subBar:SetPoint("TOPRIGHT", progTrack, "BOTTOMRIGHT", -8, 0)
    f.subBar = subBar

    local subLeft = subBar:CreateFontString(nil, "OVERLAY")
    T:SetFont(subLeft, 9)
    subLeft:SetPoint("LEFT", 0, 0)
    subLeft:SetTextColor(T.Colors.textMuted[1], T.Colors.textMuted[2], T.Colors.textMuted[3], 1)
    f.subLeft = subLeft

    local resumeBtn = CreateFrame("Button", nil, subBar)
    resumeBtn:SetHeight(16)
    resumeBtn:SetPoint("RIGHT", 0, 0)
    local resumeFS = resumeBtn:CreateFontString(nil, "OVERLAY")
    T:SetFont(resumeFS, 9)
    resumeFS:SetPoint("RIGHT", 0, 0)
    resumeFS:SetText("|cfffacc15BROWSING|r  |cff4fd1c5[Resume]|r")
    resumeBtn:SetWidth(116)
    resumeBtn:SetScript("OnClick", function()
        RA.SyncEngine:ResumeAutoSync()
    end)
    resumeBtn:Hide()
    f.resumeBtn = resumeBtn

    local routeBtn = T:CreateButton(subBar, "BATCH", 52, 16, {
        fontSize = 8,
        bg = { 0.09, 0.28, 0.27, 0.95 },
        border = T.Colors.borderAccent,
        textColor = T.Colors.accent,
        tooltipAnchor = "ANCHOR_TOPLEFT",
        tooltip = function(tip)
            if RA.SyncEngine:IsStandaloneMode() then
                local sm = RA.SyncEngine:GetStandaloneMode()
                local sum = RA.SyncEngine:GetRouteSummary()
                if sm == "zone" then
                    tip:AddLine("Dynamic Zone Auto-Router (Standalone)", 0.29, 0.87, 0.50)
                    tip:AddLine("Automatically scans unlocked quests in your current zone via QuestieDB plus your active Quest Log, and solves the shortest loop.", 0.82, 0.87, 0.93, true)
                    if sum and sum.noQuestDB then
                        tip:AddLine("QuestieDB not loaded — routing Quest Log only until QuestieDB is enabled.", 0.98, 0.80, 0.22, true)
                    elseif sum and (sum.zoneTotal or 0) > 0 then
                        tip:AddLine(string.format("Zone progress: %d/%d eligible quests completed", sum.zoneCompleted or 0, sum.zoneTotal or 0), 0.65, 0.72, 0.80)
                    end
                else
                    tip:AddLine("Quest Log Router (Standalone)", 0.22, 0.74, 0.97)
                    tip:AddLine("Optimizes only the active quests currently in your Quest Log with zero guide dependency.", 0.82, 0.87, 0.93, true)
                end
                if sum and sum.stops and #sum.stops > 0 then
                    tip:AddLine(string.format("Active: %d stops  •  %d pickup / %d obj / %d turn-in",
                        #sum.stops, sum.readyAccepts or 0, sum.activeObjectives or 0, sum.readyTurnIns or 0), 0.65, 0.72, 0.80)
                    if sum.totalDistance and sum.totalDistance > 0 then
                        tip:AddLine("Loop distance: ~" .. RA.TextFormatter:FormatDistance(sum.totalDistance), 0.29, 0.87, 0.50)
                    end
                    if sum.hearthReturnReady then
                        tip:AddLine("Hearthstone ready — sweeping outward", 0.31, 0.82, 0.77)
                    end
                    if sum.questLogTight then
                        tip:AddLine(string.format("Quest log nearly full (%d free) — prioritizing turn-ins", sum.freeLogSlots or 0), 0.98, 0.80, 0.22)
                    end
                    if (sum.gtspRelocatedCount or 0) > 0 then
                        tip:AddLine(string.format("GTSP shifted %d objective camp(s) to overlap route", sum.gtspRelocatedCount), 0.58, 0.65, 0.75)
                    end
                end
                tip:AddLine("Click to toggle Zone Auto / Quest Log (/ra source)", 0.96, 0.88, 0.37)
                return
            end
            local mode = RA.SyncEngine:GetRouteMode()
            if mode == "smart" then
                tip:AddLine("Smart Batch Routing (Active)", 0.31, 0.82, 0.77)
                tip:AddLine("Batches nearby hub quest pickups and routes active quests & turn-ins in the shortest loop.", 0.82, 0.87, 0.93, true)
                local sum = RA.SyncEngine:GetRouteSummary()
                if sum and #sum.stops > 0 then
                    tip:AddLine(string.format("Active: %d stops  •  %d pickup / %d obj / %d turn-in",
                        #sum.stops, sum.readyAccepts or 0, sum.activeObjectives or 0, sum.readyTurnIns or 0), 0.65, 0.72, 0.80)
                    if sum.extraLogCount and sum.extraLogCount > 0 then
                        tip:AddLine(string.format("Includes %d extra quest(s) from your Quest Log.", sum.extraLogCount), 0.22, 0.74, 0.97)
                    end
                    if sum.totalDistance and sum.totalDistance > 0 then
                        tip:AddLine("Loop distance: ~" .. RA.TextFormatter:FormatDistance(sum.totalDistance), 0.29, 0.87, 0.50)
                    end
                    if sum.hearthReturnReady then
                        tip:AddLine("Hearthstone ready — sweeping outward", 0.31, 0.82, 0.77)
                    end
                    if sum.questLogTight then
                        tip:AddLine(string.format("Quest log nearly full (%d free) — prioritizing turn-ins", sum.freeLogSlots or 0), 0.98, 0.80, 0.22)
                    end
                    if (sum.gtspRelocatedCount or 0) > 0 then
                        tip:AddLine(string.format("GTSP shifted %d objective camp(s) to overlap route", sum.gtspRelocatedCount), 0.58, 0.65, 0.75)
                    end
                end
                tip:AddLine("Guide frontier: RXP Step #" .. tostring(RA.SyncEngine:GetCurrentStepIndex()), 0.52, 0.60, 0.70)
                tip:AddLine("Click to switch to Sequential RXP order (/ra route)", 0.96, 0.88, 0.37)
            else
                tip:AddLine("Sequential Guide Order", 0.96, 0.88, 0.37)
                tip:AddLine("Follows RestedXP guide steps strictly one by one.", 0.82, 0.87, 0.93, true)
                tip:AddLine("Click to enable Smart Batch multi-quest routing (/ra route)", 0.31, 0.82, 0.77)
            end
        end,
        onClick = function()
            if RA.SyncEngine:IsStandaloneMode() then
                local nextMode = RA.SyncEngine:GetStandaloneMode() == "zone" and "questlog" or "zone"
                RA.SyncEngine:SetGuideSource(nextMode, true)
            else
                RA.SyncEngine:ToggleRouteMode()
            end
        end,
    })
    routeBtn:SetPoint("RIGHT", 0, 0)
    routeBtn:Hide()
    f.routeBtn = routeBtn

    local subRight = subBar:CreateFontString(nil, "OVERLAY")
    T:SetFont(subRight, 9)
    subRight:SetPoint("RIGHT", 0, 0)
    subRight:SetTextColor(T.Colors.textDim[1], T.Colors.textDim[2], T.Colors.textDim[3], 1)
    f.subRight = subRight

    ----------------------------------------------------------------------------
    -- Smart Alert Pill Strip (auto-collapses when empty)
    ----------------------------------------------------------------------------
    local alertStrip = CreateFrame("Frame", nil, f)
    alertStrip:SetPoint("TOPLEFT", subBar, "BOTTOMLEFT", 0, -2)
    alertStrip:SetPoint("TOPRIGHT", subBar, "BOTTOMRIGHT", 0, -2)
    alertStrip:SetHeight(1)
    f.alertStrip = alertStrip

    f.pillCatchUp = CreateAlertPill(alertStrip, { 0.07, 0.25, 0.18, 0.95 }, T.Colors.green, T.Colors.green, function()
        RA.SyncEngine:ClearCatchUpSteps()
        RA:Print("Cleared Catch-Up route; returned to main guide.")
    end)
    f.pillPrereq = CreateAlertPill(alertStrip, { 0.25, 0.19, 0.06, 0.95 }, T.Colors.amber, T.Colors.amber, function()
        if RA.Prompts then RA.Prompts:ShowPrereqAuditor(true) end
    end)
    f.pillLow = CreateAlertPill(alertStrip, { 0.14, 0.18, 0.25, 0.95 }, T.Colors.borderAccent, T.Colors.text, function()
        if RA.Prompts then RA.Prompts:CheckLowQuests(true, true) end
    end)
    f.pillHeld = CreateAlertPill(alertStrip, { 0.08, 0.19, 0.25, 0.92 }, T.Colors.cyan, T.Colors.cyan, function()
        local held = RA.SyncEngine:GetHeldTurnIns()
        if held and held[1] then
            RA.SyncEngine:GoToStep(held[1].stepIndex, true)
            RA:RequestRefresh("PEEK_HELD", true)
        end
    end)

    ----------------------------------------------------------------------------
    -- Scrollable Step Container (clean mousewheel + slim scrollbar)
    ----------------------------------------------------------------------------
    local scrollFrame = CreateFrame("ScrollFrame", "RestedArrowScrollFrame", f)
    scrollFrame:SetPoint("TOPLEFT", alertStrip, "BOTTOMLEFT", 0, -4)
    scrollFrame:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -10, 8)
    scrollFrame:EnableMouseWheel(true)
    f.scrollFrame = scrollFrame

    local scrollChild = CreateFrame("Frame", nil, scrollFrame)
    scrollChild:SetWidth(320)
    scrollChild:SetHeight(100)
    scrollFrame:SetScrollChild(scrollChild)
    f.scrollChild = scrollChild

    -- Slim vertical scroll indicator thumb
    local thumbTrack = f:CreateTexture(nil, "BACKGROUND")
    thumbTrack:SetWidth(3)
    thumbTrack:SetPoint("TOPRIGHT", f, "TOPRIGHT", -4, -(HEADER_H + SUBBAR_H + 8))
    thumbTrack:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -4, 14)
    thumbTrack:SetColorTexture(1, 1, 1, 0.05)

    local thumb = f:CreateTexture(nil, "OVERLAY")
    thumb:SetWidth(3)
    thumb:SetPoint("TOP", thumbTrack, "TOP", 0, 0)
    thumb:SetHeight(30)
    thumb:SetColorTexture(T.Colors.accent[1], T.Colors.accent[2], T.Colors.accent[3], 0.55)
    thumb:Hide()
    f.thumbTrack = thumbTrack
    f.thumb = thumb

    local function UpdateScrollThumb()
        local viewH = scrollFrame:GetHeight() or 1
        local totalH = scrollChild:GetHeight() or 1
        local maxScroll = math.max(0, totalH - viewH)
        if maxScroll <= 2 then
            thumb:Hide()
            scrollFrame:SetVerticalScroll(0)
            return
        end
        local cur = RA:Clamp(scrollFrame:GetVerticalScroll() or 0, 0, maxScroll)
        scrollFrame:SetVerticalScroll(cur)
        local trackH = thumbTrack:GetHeight() or viewH
        local thumbH = math.max(18, trackH * (viewH / totalH))
        local offset = (trackH - thumbH) * (cur / maxScroll)
        thumb:SetHeight(thumbH)
        thumb:ClearAllPoints()
        thumb:SetPoint("TOP", thumbTrack, "TOP", 0, -offset)
        thumb:Show()
    end
    f.UpdateScrollThumb = UpdateScrollThumb

    scrollFrame:SetScript("OnMouseWheel", function(self, delta)
        local maxScroll = math.max(0, (scrollChild:GetHeight() or 0) - (self:GetHeight() or 0))
        if maxScroll <= 0 then return end
        local cur = self:GetVerticalScroll() or 0
        self:SetVerticalScroll(RA:Clamp(cur - delta * 28, 0, maxScroll))
        UpdateScrollThumb()
    end)

    -- Empty state CTA (when no guide selected)
    local emptyBox = CreateFrame("Frame", nil, f)
    emptyBox:SetPoint("CENTER", scrollFrame, "CENTER", 0, 6)
    emptyBox:SetSize(250, 122)
    local emptyText = emptyBox:CreateFontString(nil, "OVERLAY")
    T:SetFont(emptyText, 11)
    emptyText:SetPoint("TOP", 0, 0)
    emptyText:SetWidth(240)
    emptyText:SetTextColor(T.Colors.textMuted[1], T.Colors.textMuted[2], T.Colors.textMuted[3], 1)
    emptyText:SetText("No guide active yet.\nAuto-route your current zone or choose a guide.")
    local pickBtn = T:CreateButton(emptyBox, "Open Guide Picker", 186, 26, {
        primary = true,
        onClick = function() if RA.GuidePicker then RA.GuidePicker:Show() end end,
    })
    pickBtn:SetPoint("BOTTOM", 0, 32)
    local autoZoneBtn = T:CreateButton(emptyBox, "Start Auto Zone Router", 186, 24, {
        onClick = function()
            local m = RA.QuestDBBridge:IsAvailable() and "zone" or "questlog"
            RA.SyncEngine:SetGuideSource(m, true)
        end,
    })
    autoZoneBtn:SetPoint("BOTTOM", 0, 0)
    emptyBox:Hide()
    f.emptyBox = emptyBox

    -- Subtle resize handle (bottom-right corner)
    local resizer = CreateFrame("Button", nil, f)
    resizer:SetSize(14, 14)
    resizer:SetPoint("BOTTOMRIGHT", -1, 1)
    local rTex = resizer:CreateFontString(nil, "OVERLAY")
    T:SetFont(rTex, 10)
    rTex:SetPoint("CENTER", 1, -1)
    rTex:SetText("◢")
    rTex:SetTextColor(T.Colors.textDim[1], T.Colors.textDim[2], T.Colors.textDim[3], 0.7)
    resizer:SetScript("OnMouseDown", function()
        if RA.db.profile.general.locked then return end
        if RA.db.profile.window.minimized then return end
        f:StartSizing("BOTTOMRIGHT")
    end)
    resizer:SetScript("OnMouseUp", function()
        f:StopMovingOrSizing()
        SaveWindowPosition(f)
        MW:Refresh()
        if RA.ActionBar then RA.ActionBar:Refresh() end
    end)
    f.resizer = resizer

    f:SetScript("OnSizeChanged", function()
        if MW._layoutTick then return end
        MW._layoutTick = true
        C_Timer.After(0.03, function()
            MW._layoutTick = false
            MW:RefreshLayoutOnly()
        end)
    end)

    self.frame = f
    self:SetVisible(RA.db.profile.general.shown ~= false)
end

function MW:SetVisible(shown)
    if not self.frame then return end
    RA.db.profile.general.shown = shown and true or false
    self.frame:SetShown(shown)
    if RA.ActionBar then RA.ActionBar:Refresh() end
end

function MW:Toggle()
    if not self.frame then self:Initialize() end
    self:SetVisible(not self.frame:IsShown())
end

function MW:ToggleMinimized()
    if not self.frame then return end
    local wCfg = RA.db.profile.window
    if not wCfg.minimized then
        wCfg.restoreH = math.max(MIN_H, math.floor(self.frame:GetHeight() + 0.5))
        wCfg.minimized = true
        self.frame.minBtn:SetLabel("+")
    else
        wCfg.minimized = false
        self.frame.minBtn:SetLabel("–")
        self.frame:SetHeight(math.max(MIN_H, wCfg.restoreH or 440))
    end
    self:Refresh()
    if RA.ActionBar then RA.ActionBar:Refresh() end
end

function MW:RefreshAlertStrip()
    local f = self.frame
    local y = 0
    local gap = 3
    local minimized = RA.db.profile.window.minimized

    f.pillCatchUp:Hide()
    f.pillPrereq:Hide()
    f.pillLow:Hide()
    f.pillHeld:Hide()

    if not minimized then
        local cuSteps = RA.SyncEngine:GetCatchUpSteps()
        if cuSteps and #cuSteps > 0 then
            f.pillCatchUp:ClearAllPoints()
            f.pillCatchUp:SetPoint("TOPLEFT", f.alertStrip, "TOPLEFT", 0, y)
            f.pillCatchUp:SetPoint("TOPRIGHT", f.alertStrip, "TOPRIGHT", 0, y)
            f.pillCatchUp.fs:SetText(("Catch-Up route active (%d %s)  —  click to clear"):format(
                #cuSteps, RA.TextFormatter:Plural(#cuSteps, "quest", "quests")))
            f.pillCatchUp._tipFn = function(tip)
                tip:AddLine("Temporary Prerequisite Catch-Up", 0.29, 0.87, 0.50)
                for i = 1, #cuSteps do
                    tip:AddLine("  " .. i .. ". " .. (cuSteps[i].title or ""), 0.91, 0.94, 0.97)
                end
                tip:AddLine("Click to clear and return to main guide.", 0.65, 0.72, 0.80)
            end
            f.pillCatchUp:Show()
            y = y - 19 - gap
        end

        local audit = RA.SyncEngine:GetActiveAudit()
        if audit and #audit.missing > 0 then
            f.pillPrereq:ClearAllPoints()
            f.pillPrereq:SetPoint("TOPLEFT", f.alertStrip, "TOPLEFT", 0, y)
            f.pillPrereq:SetPoint("TOPRIGHT", f.alertStrip, "TOPRIGHT", 0, y)
            f.pillPrereq.fs:SetText(("! %d %s missing prerequisite  —  Click to Skip / Catch-Up"):format(
                #audit.missing, RA.TextFormatter:Plural(#audit.missing, "quest", "quests")))
            f.pillPrereq._tipFn = function(tip)
                tip:AddLine("Missing Prerequisites Detected", 0.98, 0.80, 0.22)
                for i = 1, math.min(6, #audit.missing) do
                    local m = audit.missing[i]
                    tip:AddLine(("  Step #%d: %s"):format(m.stepIndex, m.questName), 0.91, 0.94, 0.97)
                end
                if #audit.missing > 6 then
                    tip:AddLine(("  ...and %d more"):format(#audit.missing - 6), 0.65, 0.72, 0.80)
                end
                tip:AddLine("Click to skip unreachable chains or build a Catch-Up route.", 0.31, 0.82, 0.77)
            end
            f.pillPrereq:Show()
            y = y - 19 - gap
        end

        local low = RA.SyncEngine:GetLowQuestSummary()
        local gCount = #(low and low.gray or {})
        local grCount = #(low and low.green or {})
        if gCount > 0 then
            f.pillLow:ClearAllPoints()
            f.pillLow:SetPoint("TOPLEFT", f.alertStrip, "TOPLEFT", 0, y)
            f.pillLow:SetPoint("TOPRIGHT", f.alertStrip, "TOPRIGHT", 0, y)
            local desc = grCount > 0
                and ("%d gray, %d green quests ahead  —  Click to skip"):format(gCount, grCount)
                or ("%d gray %s ahead  —  Click to skip"):format(gCount, RA.TextFormatter:Plural(gCount, "quest", "quests"))
            f.pillLow.fs:SetText(desc)
            f.pillLow._tipFn = function(tip)
                tip:AddLine("Quests Below Your Level", 0.31, 0.82, 0.77)
                tip:AddLine("Chain prerequisites and ready turn-ins are automatically protected.", 0.65, 0.72, 0.80, true)
                tip:AddLine("Click to open the Low-Level Quest Skipper.", 0.91, 0.94, 0.97)
            end
            f.pillLow:Show()
            y = y - 19 - gap
        end

        if RA.db.profile.general.showHeldTurnInBadge then
            local held = RA.SyncEngine:GetHeldTurnIns()
            if held and #held > 0 then
                f.pillHeld:ClearAllPoints()
                f.pillHeld:SetPoint("TOPLEFT", f.alertStrip, "TOPLEFT", 0, y)
                f.pillHeld:SetPoint("TOPRIGHT", f.alertStrip, "TOPRIGHT", 0, y)
                f.pillHeld.fs:SetText(("%d completed %s held for batched turn-in (Step #%d)"):format(
                    #held, RA.TextFormatter:Plural(#held, "quest", "quests"), held[1].stepIndex))
                f.pillHeld._tipFn = function(tip)
                    tip:AddLine("Held Turn-Ins (Why RestedXP waits)", 0.22, 0.74, 0.97)
                    tip:AddLine("RestedXP batches these turn-ins later to avoid extra backtracking:", 0.65, 0.72, 0.80, true)
                    for i = 1, math.min(6, #held) do
                        local h = held[i]
                        tip:AddDoubleLine("  • " .. h.title, "Step #" .. h.stepIndex, 0.91, 0.94, 0.97, 0.29, 0.87, 0.50)
                    end
                    tip:AddLine("Click to peek at the next turn-in step.", 0.31, 0.82, 0.77)
                end
                f.pillHeld:Show()
                y = y - 19 - gap
            end
        end
    end

    local stripH = math.max(1, -y)
    f.alertStrip:SetHeight(stripH)
    f.scrollFrame:ClearAllPoints()
    f.scrollFrame:SetPoint("TOPLEFT", f.alertStrip, "BOTTOMLEFT", 0, y == 0 and -2 or -4)
    f.scrollFrame:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -10, 8)
end

function MW:RefreshLayoutOnly()
    if not self.frame then return end
    local f = self.frame
    local width = math.max(200, (f:GetWidth() or 348) - 18)
    f.scrollChild:SetWidth(width)
    local minimized = RA.db.profile.window.minimized == true
    local contentH = RA.StepList:Render(f.scrollChild, width, minimized)
    f.scrollChild:SetHeight(contentH)

    if minimized then
        local targetH = RA:Clamp(HEADER_H + 3 + SUBBAR_H + contentH + 16, 108, 280)
        f:SetHeight(targetH)
    end

    f.UpdateScrollThumb()
    if RA.ActionBar then RA.ActionBar:Refresh() end
end

function MW:Refresh()
    if not self.frame then return end
    local f = self.frame
    local T = RA.Theme
    local guide = RA.SyncEngine:GetActiveGuide()
    local alpha = RA:Clamp(RA.db.profile.general.opacity or 0.94, 0.35, 1.0)
    f:SetBackdropColor(T.Colors.bg[1], T.Colors.bg[2], T.Colors.bg[3], alpha)
    f.resizer:SetShown(not RA.db.profile.window.minimized and not RA.db.profile.general.locked)

    if not guide then
        f.titleFS:SetText("RestedArrow — Pick a Guide")
        f.subLeft:SetText(("%d RXP guides indexed"):format(RA.RXPAdapter:GetGuideCount()))
        f.subRight:SetText(RA.QuestDBBridge:IsAvailable() and "QuestieDB OK" or "")
        f.subRight:Show()
        f.routeBtn:Hide()
        f.resumeBtn:Hide()
        f.progFill:SetWidth(1)
        f.emptyBox:Show()
        self:RefreshAlertStrip()
        RA.StepList:Render(f.scrollChild, 240, false)
        f.UpdateScrollThumb()
        return
    end

    f.emptyBox:Hide()
    T:SetFont(f.titleFS, 11)
    f.titleFS:SetText(guide.name)

    local done, total, pct = RA.SyncEngine:GetGuideProgressStats()
    local curIdx = RA.SyncEngine:GetCurrentStepIndex()
    local lvlStr = (guide.minLevel and guide.maxLevel) and ("  •  Lv " .. guide.minLevel .. "-" .. guide.maxLevel) or ""
    T:SetFont(f.subLeft, 9)
    if guide.isStandalone then
        local sum = RA.SyncEngine:GetRouteSummary()
        local nStops = sum and sum.stops and #sum.stops or 0
        local nQ = sum and sum.totalQuests or 0
        if sum and sum.indexing then
            f.subLeft:SetText("Indexing QuestieDB quests...")
        elseif guide.standaloneMode == "zone" then
            if nStops > 0 and (sum.zoneTotal or 0) > 0 then
                f.subLeft:SetText(string.format("%d %s (%d %s)  •  %d%% zone",
                    nStops, RA.TextFormatter:Plural(nStops, "stop", "stops"),
                    nQ, RA.TextFormatter:Plural(nQ, "quest", "quests"), pct))
            elseif nStops > 0 then
                f.subLeft:SetText(string.format("%d %s (%d %s)",
                    nStops, RA.TextFormatter:Plural(nStops, "stop", "stops"),
                    nQ, RA.TextFormatter:Plural(nQ, "quest", "quests")))
            elseif sum and sum.noQuestDB then
                f.subLeft:SetText("No QuestieDB  •  Quest Log empty")
            else
                f.subLeft:SetText(string.format("Zone clear  •  %d%% (%d/%d)", pct, done, total))
            end
        else
            local lt = sum and sum.logTotal or 0
            f.subLeft:SetText(string.format("%d %s  •  %d/%d ready",
                nStops, RA.TextFormatter:Plural(nStops, "stop", "stops"), done, lt))
        end
    elseif RA.SyncEngine:IsSmartRouteActive() then
        local sum = RA.SyncEngine:GetRouteSummary()
        local nStops = sum and #sum.stops or 0
        local nQ = sum and sum.totalQuests or 0
        if nQ > 0 then
            f.subLeft:SetText(string.format("%d %s (%d %s)  •  %d%%%s",
                nStops, RA.TextFormatter:Plural(nStops, "stop", "stops"),
                nQ, RA.TextFormatter:Plural(nQ, "quest", "quests"),
                pct, lvlStr))
        else
            f.subLeft:SetText(string.format("Step %d/%d  •  %d%%%s", curIdx, total, pct, lvlStr))
        end
    else
        f.subLeft:SetText(string.format("Step %d/%d  •  %d%%%s", curIdx, total, pct, lvlStr))
    end

    local trackW = math.max(1, (f:GetWidth() or 348) - 2)
    f.progFill:SetWidth(math.max(1, trackW * (pct / 100)))

    if RA.SyncEngine:IsBrowsing() then
        f.resumeBtn:Show()
        f.routeBtn:Hide()
        f.subRight:Hide()
    elseif guide.isStandalone then
        f.resumeBtn:Hide()
        f.subRight:Hide()
        if guide.standaloneMode == "zone" then
            f.routeBtn:SetLabel("ZONE")
            f.routeBtn:SetWidth(46)
            f.routeBtn.label:SetTextColor(T.Colors.green[1], T.Colors.green[2], T.Colors.green[3], 1)
            f.routeBtn:SetColors({ 0.08, 0.25, 0.16, 0.95 }, T.Colors.green, { 0.12, 0.34, 0.22, 1.0 })
        else
            f.routeBtn:SetLabel("LOG")
            f.routeBtn:SetWidth(42)
            f.routeBtn.label:SetTextColor(T.Colors.cyan[1], T.Colors.cyan[2], T.Colors.cyan[3], 1)
            f.routeBtn:SetColors({ 0.08, 0.22, 0.30, 0.95 }, T.Colors.cyan, { 0.12, 0.31, 0.42, 1.0 })
        end
        f.routeBtn:Show()
    else
        f.resumeBtn:Hide()
        f.subRight:Hide()
        if RA.SyncEngine:GetRouteMode() == "smart" then
            f.routeBtn:SetLabel("BATCH")
            f.routeBtn:SetWidth(48)
            f.routeBtn.label:SetTextColor(T.Colors.accent[1], T.Colors.accent[2], T.Colors.accent[3], 1)
            f.routeBtn:SetColors({ 0.09, 0.28, 0.27, 0.95 }, T.Colors.borderAccent, { 0.14, 0.39, 0.37, 1.0 })
        else
            f.routeBtn:SetLabel("LINEAR")
            f.routeBtn:SetWidth(52)
            f.routeBtn.label:SetTextColor(T.Colors.textMuted[1], T.Colors.textMuted[2], T.Colors.textMuted[3], 1)
            f.routeBtn:SetColors(T.Colors.bgButton, T.Colors.borderSoft, T.Colors.bgHover)
        end
        f.routeBtn:Show()
    end

    self:RefreshAlertStrip()
    self:RefreshLayoutOnly()
end
