local _, RA = ...

RA.ActionBar = {}
local AB = RA.ActionBar

local barFrame
local itemBtn1
local itemBtn2
local targetBtn
local pendingRefresh = false
local activeTargetNames = {}

local function CreateSecureSlot(name, parent, size)
    local T = RA.Theme
    local btn = CreateFrame("Button", name, parent, "SecureActionButtonTemplate" .. (BackdropTemplateMixin and ",BackdropTemplate" or ""))
    btn:SetSize(size, size)
    btn:RegisterForClicks("AnyUp", "AnyDown")
    T:ApplyBackdrop(btn, T.Colors.bgCard, T.Colors.borderAccent)

    local icon = btn:CreateTexture(nil, "ARTWORK")
    icon:SetPoint("TOPLEFT", 2, -2)
    icon:SetPoint("BOTTOMRIGHT", -2, 2)
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    btn.icon = icon

    local cd = CreateFrame("Cooldown", name and (name .. "CD") or nil, btn, "CooldownFrameTemplate")
    cd:SetAllPoints(icon)
    btn.cd = cd

    local count = btn:CreateFontString(nil, "OVERLAY")
    T:SetFont(count, 9, "OUTLINE")
    count:SetPoint("BOTTOMRIGHT", -2, 2)
    count:SetTextColor(1, 1, 1, 1)
    btn.count = count

    local badge = btn:CreateFontString(nil, "OVERLAY")
    T:SetFont(badge, 8, "OUTLINE")
    badge:SetPoint("TOPLEFT", 2, -2)
    badge:SetTextColor(T.Colors.gold[1], T.Colors.gold[2], T.Colors.gold[3], 1)
    btn.badge = badge

    btn:SetScript("OnEnter", function(self)
        if GameTooltip:IsForbidden() then return end
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:ClearLines()
        if self._itemId then
            GameTooltip:SetItemByID(self._itemId)
        elseif self._spellId then
            GameTooltip:SetSpellByID(self._spellId)
        elseif self._targetLabel then
            GameTooltip:AddLine("Target: " .. self._targetLabel, 0.31, 0.82, 0.77)
            GameTooltip:AddLine("Click to run /targetexact macro", 0.65, 0.72, 0.80)
        end
        GameTooltip:Show()
    end)

    btn:SetScript("OnLeave", function()
        if not GameTooltip:IsForbidden() then GameTooltip:Hide() end
    end)

    btn:Hide()
    return btn
end

function AB:Initialize()
    if barFrame then return end
    local T = RA.Theme
    barFrame = CreateFrame("Frame", "RestedArrowActionBar", UIParent, RA:GetBackdropTemplate())
    barFrame:SetHeight(36)
    barFrame:SetWidth(200)
    barFrame:SetFrameStrata("MEDIUM")
    T:ApplyBackdrop(barFrame, T.Colors.bgHeader, T.Colors.border)

    itemBtn1 = CreateSecureSlot("RestedArrowItemButton", barFrame, 28)
    itemBtn2 = CreateSecureSlot("RestedArrowItemButton2", barFrame, 28)

    targetBtn = CreateFrame("Button", "RestedArrowTargetButton", barFrame, "SecureActionButtonTemplate" .. (BackdropTemplateMixin and ",BackdropTemplate" or ""))
    targetBtn:SetHeight(28)
    targetBtn:RegisterForClicks("AnyUp", "AnyDown")
    T:ApplyBackdrop(targetBtn, T.Colors.bgButton, T.Colors.border)

    local tIcon = targetBtn:CreateTexture(nil, "ARTWORK")
    tIcon:SetSize(16, 16)
    tIcon:SetPoint("LEFT", 6, 0)
    tIcon:SetTexture("Interface\\Icons\\Ability_Hunter_SniperShot")
    tIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    targetBtn.icon = tIcon

    local tLabel = targetBtn:CreateFontString(nil, "OVERLAY")
    T:SetFont(tLabel, 10)
    tLabel:SetPoint("LEFT", tIcon, "RIGHT", 5, 0)
    tLabel:SetPoint("RIGHT", -6, 0)
    tLabel:SetJustifyH("LEFT")
    tLabel:SetWordWrap(false)
    tLabel:SetTextColor(T.Colors.text[1], T.Colors.text[2], T.Colors.text[3], 1)
    targetBtn.label = tLabel

    targetBtn:SetScript("OnEnter", function(self)
        if GameTooltip:IsForbidden() or not self._targetList then return end
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:ClearLines()
        GameTooltip:AddLine("Quick Target", 0.31, 0.82, 0.77)
        for i = 1, #self._targetList do
            GameTooltip:AddLine("  • " .. self._targetList[i], 0.91, 0.94, 0.97)
        end
        GameTooltip:Show()
    end)
    targetBtn:SetScript("OnLeave", function()
        if not GameTooltip:IsForbidden() then GameTooltip:Hide() end
    end)
    targetBtn:Hide()

    barFrame:Hide()

    -- Lightweight cooldown updater
    barFrame:RegisterEvent("SPELL_UPDATE_COOLDOWN")
    barFrame:RegisterEvent("BAG_UPDATE_COOLDOWN")
    barFrame:SetScript("OnEvent", function()
        AB:UpdateCooldowns()
    end)
end

function AB:UpdateCooldowns()
    for _, btn in ipairs({ itemBtn1, itemBtn2 }) do
        if btn and btn:IsShown() then
            if btn._itemId then
                local start, dur = RA:GetItemCooldown(btn._itemId)
                if start > 0 and dur > 0 then
                    btn.cd:SetCooldown(start, dur)
                else
                    btn.cd:Clear()
                end
                local cnt = RA:GetItemCount(btn._itemId, false)
                btn.count:SetText(cnt > 1 and tostring(cnt) or "")
            elseif btn._spellId then
                if C_Spell and C_Spell.GetSpellCooldown then
                    local info = C_Spell.GetSpellCooldown(btn._spellId)
                    if info and RA:SafeNum(info.startTime) and info.startTime > 0 and (RA:SafeNum(info.duration) or 0) > 0 then
                        btn.cd:SetCooldown(info.startTime, info.duration)
                    else
                        btn.cd:Clear()
                    end
                elseif _G.GetSpellCooldown then
                    local start, dur = _G.GetSpellCooldown(btn._spellId)
                    if (RA:SafeNum(start) or 0) > 0 and (RA:SafeNum(dur) or 0) > 0 then
                        btn.cd:SetCooldown(start, dur)
                    else
                        btn.cd:Clear()
                    end
                end
            end
        end
    end
end

function AB:UpdateTargetHighlight()
    if not (targetBtn and targetBtn:IsShown()) then return end
    local T = RA.Theme
    local tName = UnitExists and UnitExists("target") and RA:SafeStr(UnitName("target"))
    local matched = false
    if tName and #activeTargetNames > 0 then
        local low = tName:lower()
        for i = 1, #activeTargetNames do
            if activeTargetNames[i]:lower() == low then
                matched = true
                break
            end
        end
    end
    if matched then
        targetBtn:SetBackdropBorderColor(T.Colors.green[1], T.Colors.green[2], T.Colors.green[3], 1)
        targetBtn:SetBackdropColor(0.10, 0.28, 0.18, 1)
    else
        targetBtn:SetBackdropBorderColor(T.Colors.border[1], T.Colors.border[2], T.Colors.border[3], 1)
        targetBtn:SetBackdropColor(T.Colors.bgButton[1], T.Colors.bgButton[2], T.Colors.bgButton[3], 1)
    end
end

local function ConfigureSlot(btn, entry)
    btn._itemId = nil
    btn._spellId = nil
    if not entry then
        btn:Hide()
        return false
    end
    if entry.kind == "item" then
        btn._itemId = entry.id
        btn:SetAttribute("type", "item")
        btn:SetAttribute("item", "item:" .. tostring(entry.id))
        btn.icon:SetTexture(RA:GetItemIcon(entry.id) or "Interface\\Icons\\INV_Misc_QuestionMark")
        btn.badge:SetText(entry.id == 6948 and "HS" or "")
        local cnt = RA:GetItemCount(entry.id, false)
        btn.count:SetText(cnt > 1 and tostring(cnt) or "")
    else
        btn._spellId = entry.id
        btn:SetAttribute("type", "spell")
        btn:SetAttribute("spell", entry.id)
        btn.icon:SetTexture(RA:GetSpellIcon(entry.id) or "Interface\\Icons\\INV_Misc_QuestionMark")
        btn.badge:SetText("")
        btn.count:SetText("")
    end
    btn:Show()
    return true
end

function AB:Refresh()
    if not barFrame then return end
    if InCombatLockdown and InCombatLockdown() then
        pendingRefresh = true
        return
    end
    pendingRefresh = false

    local main = RA.MainWindow and RA.MainWindow.frame
    if not (main and main:IsShown() and RA.db.profile.general.showActionBar) then
        barFrame:Hide()
        return
    end

    local step = RA.SyncEngine:GetCurrentStep()
    if not step then
        barFrame:Hide()
        return
    end

    -- Collect usable items / spells owned by player
    local entries = {}
    for itemId in pairs(step.activeItems or {}) do
        if RA:GetItemCount(itemId, false) > 0 then
            entries[#entries + 1] = { kind = "item", id = itemId }
        end
    end
    for spellId in pairs(step.activeSpells or {}) do
        if RA:IsSpellKnown(spellId) then
            entries[#entries + 1] = { kind = "spell", id = spellId }
        end
    end
    -- Also scan active sticky steps for quest items
    for _, stPair in ipairs(RA.SyncEngine:GetStickySteps() or {}) do
        for itemId in pairs(stPair.step.activeItems or {}) do
            if RA:GetItemCount(itemId, false) > 0 then
                local dup = false
                for _, e in ipairs(entries) do if e.kind == "item" and e.id == itemId then dup = true break end end
                if not dup then entries[#entries + 1] = { kind = "item", id = itemId } end
            end
        end
    end

    -- Collect step targets
    wipe(activeTargetNames)
    for i = 1, math.min(4, #(step.targets or {})) do
        activeTargetNames[#activeTargetNames + 1] = step.targets[i]
    end

    local hasItem1 = ConfigureSlot(itemBtn1, entries[1])
    local hasItem2 = ConfigureSlot(itemBtn2, entries[2])
    local hasTarget = #activeTargetNames > 0

    if not hasItem1 and not hasItem2 and not hasTarget then
        barFrame:Hide()
        return
    end

    local x = 4
    if hasItem1 then
        itemBtn1:ClearAllPoints()
        itemBtn1:SetPoint("LEFT", barFrame, "LEFT", x, 0)
        x = x + 32
    end
    if hasItem2 then
        itemBtn2:ClearAllPoints()
        itemBtn2:SetPoint("LEFT", barFrame, "LEFT", x, 0)
        x = x + 32
    end

    local mainW = main:GetWidth() or 348
    barFrame:SetWidth(mainW)

    if hasTarget then
        local lines = {}
        for i = 1, #activeTargetNames do
            lines[#lines + 1] = "/targetexact " .. activeTargetNames[i]
        end
        targetBtn:SetAttribute("type", "macro")
        targetBtn:SetAttribute("macrotext", table.concat(lines, "\n"))
        targetBtn._targetList = activeTargetNames
        local label = activeTargetNames[1]
        if #activeTargetNames > 1 then
            label = string.format("%s (+%d)", label, #activeTargetNames - 1)
        end
        targetBtn.label:SetText(label)
        targetBtn:ClearAllPoints()
        targetBtn:SetPoint("LEFT", barFrame, "LEFT", x, 0)
        targetBtn:SetPoint("RIGHT", barFrame, "RIGHT", -4, 0)
        targetBtn:Show()
        self:UpdateTargetHighlight()
    else
        targetBtn:Hide()
    end

    barFrame:ClearAllPoints()
    barFrame:SetPoint("TOPLEFT", main, "BOTTOMLEFT", 0, -3)
    barFrame:SetAlpha(RA.db.profile.general.opacity or 0.94)
    barFrame:Show()
    self:UpdateCooldowns()
end

function AB:FlushPending()
    if pendingRefresh then
        self:Refresh()
    end
end
