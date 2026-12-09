local _, RA = ...

RA.Theme = {}
local T = RA.Theme

T.WHITE = "Interface\\Buttons\\WHITE8X8"
T.FONT = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"

T.Colors = {
    bg           = { 0.055, 0.068, 0.095, 0.94 },
    bgHeader     = { 0.085, 0.110, 0.155, 0.98 },
    bgCard       = { 0.082, 0.105, 0.148, 0.95 },
    bgCardActive = { 0.098, 0.130, 0.185, 0.98 },
    bgSubtle     = { 0.068, 0.086, 0.122, 0.90 },
    bgHover      = { 0.130, 0.172, 0.245, 0.98 },
    bgButton     = { 0.125, 0.162, 0.228, 1.00 },
    bgButtonDown = { 0.170, 0.220, 0.305, 1.00 },
    bgPopup      = { 0.062, 0.078, 0.110, 0.98 },

    border       = { 0.19, 0.25, 0.35, 0.92 },
    borderSoft   = { 0.15, 0.20, 0.28, 0.72 },
    borderAccent = { 0.31, 0.82, 0.77, 0.90 },

    accent       = { 0.31, 0.82, 0.77, 1.00 }, -- Teal #4FD1C5
    gold         = { 0.96, 0.88, 0.37, 1.00 }, -- Gold #F6E05E
    green        = { 0.29, 0.87, 0.50, 1.00 }, -- Emerald #4ADE80
    amber        = { 0.98, 0.75, 0.15, 1.00 }, -- Amber #FACC15
    orange       = { 0.98, 0.57, 0.24, 1.00 }, -- Orange #FB923C
    red          = { 0.97, 0.44, 0.44, 1.00 }, -- Coral Red #F87171
    violet       = { 0.66, 0.33, 0.97, 1.00 }, -- Violet #A855F7
    cyan         = { 0.22, 0.74, 0.97, 1.00 }, -- Sky #38BDF8
    blue         = { 0.38, 0.65, 0.98, 1.00 }, -- Blue #60A5FA

    text         = { 0.91, 0.94, 0.97, 1.00 },
    textMuted    = { 0.60, 0.67, 0.76, 1.00 },
    textDim      = { 0.42, 0.48, 0.57, 1.00 },
    textDone     = { 0.42, 0.50, 0.58, 0.85 },
}

T.Badges = {
    ACCEPT    = { label = "ACCEPT",   r = 0.98, g = 0.80, b = 0.18 },
    TURNIN    = { label = "TURN IN",  r = 0.98, g = 0.60, b = 0.22 },
    TURNIN_OK = { label = "TURN IN",  r = 0.29, g = 0.87, b = 0.50 },
    OBJECTIVE = { label = "OBJ",      r = 0.68, g = 0.42, b = 0.98 },
    COLLECT   = { label = "LOOT",     r = 0.22, g = 0.74, b = 0.97 },
    TRAVEL    = { label = "GO",       r = 0.18, g = 0.82, b = 0.90 },
    FLY       = { label = "FLY",      r = 0.18, g = 0.82, b = 0.90 },
    FP        = { label = "FP",       r = 0.31, g = 0.82, b = 0.77 },
    HOME      = { label = "BIND",     r = 0.20, g = 0.83, b = 0.68 },
    HEARTH    = { label = "HEARTH",   r = 0.20, g = 0.83, b = 0.68 },
    VENDOR    = { label = "VENDOR",   r = 0.38, g = 0.65, b = 0.98 },
    TRAIN     = { label = "TRAIN",    r = 0.45, g = 0.68, b = 1.00 },
    GRIND     = { label = "XP",       r = 0.96, g = 0.65, b = 0.14 },
    ABANDON   = { label = "DROP",     r = 0.97, g = 0.44, b = 0.44 },
    ITEM      = { label = "ITEM",     r = 0.97, g = 0.44, b = 0.44 },
    ACTION    = { label = "DO",       r = 0.31, g = 0.82, b = 0.77 },
    CATCHUP   = { label = "CATCH-UP", r = 0.10, g = 0.82, b = 0.56 },
    NOTE      = { label = "NOTE",     r = 0.48, g = 0.55, b = 0.65 },
}

local FLAT_BACKDROP = {
    bgFile = T.WHITE,
    edgeFile = T.WHITE,
    tile = false,
    edgeSize = 1,
    insets = { left = 1, right = 1, top = 1, bottom = 1 },
}

function T:GetFontScale()
    local s = RA.db and RA.db.profile and RA.db.profile.general and RA.db.profile.general.fontScale or 1.0
    return RA:Clamp(tonumber(s) or 1.0, 0.75, 1.50)
end

function T:SetFont(fs, baseSize, flags)
    local sz = math.max(8, math.floor((baseSize or 11) * self:GetFontScale() + 0.5))
    fs:SetFont(self.FONT, sz, flags or "")
    fs._raBaseSize = baseSize or 11
    fs._raFlags = flags or ""
end

function T:ApplyBackdrop(frame, bgColor, borderColor, edgeSize)
    if not frame.SetBackdrop then return end
    if edgeSize and edgeSize ~= 1 then
        frame:SetBackdrop({
            bgFile = self.WHITE,
            edgeFile = self.WHITE,
            tile = false,
            edgeSize = edgeSize,
            insets = { left = edgeSize, right = edgeSize, top = edgeSize, bottom = edgeSize },
        })
    else
        frame:SetBackdrop(FLAT_BACKDROP)
    end
    local bg = bgColor or self.Colors.bg
    local bd = borderColor or self.Colors.border
    frame:SetBackdropColor(bg[1], bg[2], bg[3], bg[4] or 1)
    frame:SetBackdropBorderColor(bd[1], bd[2], bd[3], bd[4] or 1)
end

function T:CreatePanel(name, parent, bgColor, borderColor)
    local f = CreateFrame("Frame", name, parent, RA:GetBackdropTemplate())
    self:ApplyBackdrop(f, bgColor, borderColor)
    return f
end

function T:CreateButton(parent, label, width, height, opts)
    opts = opts or {}
    local btn = CreateFrame("Button", nil, parent, RA:GetBackdropTemplate())
    btn:SetSize(width or 80, height or 22)

    local bg = opts.primary and { 0.14, 0.44, 0.42, 1.0 }
        or opts.danger and { 0.46, 0.16, 0.18, 1.0 }
        or opts.bg
        or self.Colors.bgButton
    local bd = opts.primary and self.Colors.accent
        or opts.danger and self.Colors.red
        or opts.border
        or self.Colors.border

    self:ApplyBackdrop(btn, bg, bd)
    btn._bg = bg
    btn._bd = bd
    btn._hoverBg = opts.primary and { 0.18, 0.54, 0.51, 1.0 }
        or opts.danger and { 0.58, 0.21, 0.23, 1.0 }
        or self.Colors.bgHover

    local fs = btn:CreateFontString(nil, "OVERLAY")
    self:SetFont(fs, opts.fontSize or 11, opts.fontFlags or "")
    fs:SetPoint("CENTER", 0, 0)
    fs:SetText(label or "")
    local tc = opts.textColor or self.Colors.text
    fs:SetTextColor(tc[1], tc[2], tc[3], tc[4] or 1)
    btn.label = fs

    btn:SetScript("OnEnter", function(self)
        if not self:IsEnabled() then return end
        local h = self._hoverBg
        self:SetBackdropColor(h[1], h[2], h[3], h[4] or 1)
        if self._tooltip and not GameTooltip:IsForbidden() then
            GameTooltip:SetOwner(self, self._tooltipAnchor or "ANCHOR_TOP")
            GameTooltip:ClearLines()
            if type(self._tooltip) == "function" then
                self._tooltip(GameTooltip)
            else
                GameTooltip:AddLine(self._tooltip, 0.91, 0.94, 0.97, true)
            end
            GameTooltip:Show()
        end
    end)

    btn:SetScript("OnLeave", function(self)
        local b = self._bg
        self:SetBackdropColor(b[1], b[2], b[3], b[4] or 1)
        if not GameTooltip:IsForbidden() then GameTooltip:Hide() end
    end)

    btn:SetScript("OnDisable", function(self)
        self:SetAlpha(0.45)
    end)

    btn:SetScript("OnEnable", function(self)
        self:SetAlpha(1.0)
    end)

    if opts.tooltip then
        btn._tooltip = opts.tooltip
    end
    if opts.tooltipAnchor then
        btn._tooltipAnchor = opts.tooltipAnchor
    end
    if opts.onClick then
        btn:SetScript("OnClick", opts.onClick)
    end

    function btn:SetLabel(text)
        self.label:SetText(text or "")
    end

    function btn:SetColors(newBg, newBorder, newHover)
        self._bg = newBg or self._bg
        self._bd = newBorder or self._bd
        self._hoverBg = newHover or self._hoverBg
        self:SetBackdropColor(self._bg[1], self._bg[2], self._bg[3], self._bg[4] or 1)
        self:SetBackdropBorderColor(self._bd[1], self._bd[2], self._bd[3], self._bd[4] or 1)
    end

    return btn
end

function T:CreateCheckbox(parent, text, initialValue, onChanged)
    local row = CreateFrame("Button", nil, parent)
    row:SetHeight(22)

    local box = CreateFrame("Frame", nil, row, RA:GetBackdropTemplate())
    box:SetSize(14, 14)
    box:SetPoint("LEFT", 0, 0)
    self:ApplyBackdrop(box, { 0.08, 0.11, 0.16, 1 }, self.Colors.border)

    local check = box:CreateTexture(nil, "OVERLAY")
    check:SetPoint("TOPLEFT", 3, -3)
    check:SetPoint("BOTTOMRIGHT", -3, 3)
    check:SetColorTexture(self.Colors.accent[1], self.Colors.accent[2], self.Colors.accent[3], 1)

    local lbl = row:CreateFontString(nil, "OVERLAY")
    self:SetFont(lbl, 11)
    lbl:SetPoint("LEFT", box, "RIGHT", 7, 0)
    lbl:SetJustifyH("LEFT")
    lbl:SetTextColor(self.Colors.text[1], self.Colors.text[2], self.Colors.text[3], 1)
    lbl:SetText(text or "")

    row:SetWidth(math.max(120, (lbl:GetStringWidth() or 80) + 28))
    row.box = box
    row.check = check
    row.label = lbl
    row._checked = initialValue == true

    function row:SetChecked(val)
        self._checked = val == true
        self.check:SetShown(self._checked)
        if self._checked then
            self.box:SetBackdropBorderColor(T.Colors.accent[1], T.Colors.accent[2], T.Colors.accent[3], 1)
        else
            self.box:SetBackdropBorderColor(T.Colors.border[1], T.Colors.border[2], T.Colors.border[3], 1)
        end
    end

    function row:GetChecked()
        return self._checked
    end

    row:SetChecked(initialValue == true)
    row:SetScript("OnClick", function(self)
        self:SetChecked(not self._checked)
        if onChanged then onChanged(self._checked) end
    end)

    return row
end

function T:CreateSlider(parent, label, minVal, maxVal, step, initialVal, fmtFn, onChanged)
    local holder = CreateFrame("Frame", nil, parent)
    holder:SetSize(220, 38)

    local title = holder:CreateFontString(nil, "OVERLAY")
    self:SetFont(title, 10)
    title:SetPoint("TOPLEFT", 0, 0)
    title:SetTextColor(self.Colors.textMuted[1], self.Colors.textMuted[2], self.Colors.textMuted[3], 1)
    title:SetText(label or "")

    local valText = holder:CreateFontString(nil, "OVERLAY")
    self:SetFont(valText, 10)
    valText:SetPoint("TOPRIGHT", 0, 0)
    valText:SetTextColor(self.Colors.accent[1], self.Colors.accent[2], self.Colors.accent[3], 1)

    local slider = CreateFrame("Slider", nil, holder, RA:GetBackdropTemplate())
    slider:SetPoint("TOPLEFT", 0, -16)
    slider:SetPoint("TOPRIGHT", 0, -16)
    slider:SetHeight(14)
    slider:SetOrientation("HORIZONTAL")
    slider:SetMinMaxValues(minVal, maxVal)
    slider:SetValueStep(step or 0.05)
    slider:SetObeyStepOnDrag(true)
    self:ApplyBackdrop(slider, { 0.08, 0.11, 0.16, 1 }, self.Colors.borderSoft)

    local thumb = slider:CreateTexture(nil, "OVERLAY")
    thumb:SetSize(12, 16)
    thumb:SetColorTexture(self.Colors.accent[1], self.Colors.accent[2], self.Colors.accent[3], 1)
    slider:SetThumbTexture(thumb)

    local fill = slider:CreateTexture(nil, "ARTWORK")
    fill:SetPoint("TOPLEFT", 1, -1)
    fill:SetPoint("BOTTOMLEFT", 1, 1)
    fill:SetColorTexture(self.Colors.accent[1], self.Colors.accent[2], self.Colors.accent[3], 0.35)

    local function UpdateVisual(v)
        local text = fmtFn and fmtFn(v) or string.format("%.2f", v)
        valText:SetText(text)
        local ratio = (maxVal > minVal) and RA:Clamp((v - minVal) / (maxVal - minVal), 0, 1) or 0
        local w = math.max(1, (slider:GetWidth() or 200) - 2)
        fill:SetWidth(math.max(1, w * ratio))
    end

    holder._silent = true
    slider:SetValue(RA:Clamp(initialVal or minVal, minVal, maxVal))
    holder._silent = false
    UpdateVisual(slider:GetValue())

    slider:SetScript("OnSizeChanged", function(self)
        UpdateVisual(self:GetValue())
    end)

    slider:SetScript("OnValueChanged", function(_, v)
        local snapped = step and (math.floor(v / step + 0.5) * step) or v
        snapped = RA:Clamp(snapped, minVal, maxVal)
        UpdateVisual(snapped)
        if not holder._silent and onChanged then
            onChanged(snapped)
        end
    end)

    function holder:SetValue(v)
        self._silent = true
        slider:SetValue(RA:Clamp(v, minVal, maxVal))
        UpdateVisual(slider:GetValue())
        self._silent = false
    end

    holder.slider = slider
    return holder
end

-- Lightweight taint-free context menu shared across StepList & GuideArrow
local ctxMenu
local ctxButtons = {}

function T:HideContextMenu()
    if ctxMenu then ctxMenu:Hide() end
end

function T:ShowContextMenu(items)
    if not items or #items == 0 then return end
    if not ctxMenu then
        ctxMenu = self:CreatePanel("RestedArrowContextMenu", UIParent, self.Colors.bgPopup, self.Colors.borderAccent)
        ctxMenu:SetFrameStrata("TOOLTIP")
        ctxMenu:SetClampedToScreen(true)
        ctxMenu:EnableMouse(true)
        ctxMenu:Hide()

        -- Close menu when clicking outside
        local closer = CreateFrame("Frame", nil, ctxMenu)
        closer:RegisterEvent("GLOBAL_MOUSE_DOWN")
        closer:SetScript("OnEvent", function()
            if ctxMenu:IsShown() and not ctxMenu:IsMouseOver() then
                ctxMenu:Hide()
            end
        end)
    end

    local maxW = 160
    local y = -6
    for i = 1, #items do
        local item = items[i]
        local b = ctxButtons[i]
        if not b then
            b = CreateFrame("Button", nil, ctxMenu)
            b:SetHeight(22)
            local hl = b:CreateTexture(nil, "BACKGROUND")
            hl:SetAllPoints()
            hl:SetColorTexture(self.Colors.bgHover[1], self.Colors.bgHover[2], self.Colors.bgHover[3], 1)
            hl:Hide()
            b.hl = hl
            local fs = b:CreateFontString(nil, "OVERLAY")
            self:SetFont(fs, 11)
            fs:SetPoint("LEFT", 10, 0)
            fs:SetJustifyH("LEFT")
            b.fs = fs
            b:SetScript("OnEnter", function(s) if not s._header then s.hl:Show() end end)
            b:SetScript("OnLeave", function(s) s.hl:Hide() end)
            ctxButtons[i] = b
        end
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", 4, y)
        b:SetPoint("TOPRIGHT", -4, y)
        b._header = item.isHeader == true
        if item.isHeader then
            self:SetFont(b.fs, 10)
            b.fs:SetTextColor(self.Colors.accent[1], self.Colors.accent[2], self.Colors.accent[3], 1)
            b:SetHeight(18)
            b:SetScript("OnClick", nil)
        else
            self:SetFont(b.fs, 11)
            local c = item.color or self.Colors.text
            b.fs:SetTextColor(c[1], c[2], c[3], 1)
            b:SetHeight(22)
            b:SetScript("OnClick", function()
                ctxMenu:Hide()
                if item.onClick then item.onClick() end
            end)
        end
        b.fs:SetText(item.text or "")
        maxW = math.max(maxW, (b.fs:GetStringWidth() or 100) + 28)
        b.hl:Hide()
        b:Show()
        y = y - b:GetHeight()
    end

    for i = #items + 1, #ctxButtons do
        ctxButtons[i]:Hide()
    end

    ctxMenu:SetSize(maxW, -y + 6)
    local scale = UIParent:GetEffectiveScale()
    local cx, cy = GetCursorPosition()
    ctxMenu:ClearAllPoints()
    ctxMenu:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", cx / scale + 2, cy / scale - 2)
    ctxMenu:Show()
end
