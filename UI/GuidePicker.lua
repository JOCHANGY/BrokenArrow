local _, RA = ...

RA.GuidePicker = {}
local GP = RA.GuidePicker

local pickerFrame
local welcomeFrame
local cardPool = {}
local tabButtons = {}
local selectedCategory = "ALL"
local searchQuery = ""
local hideCompleted = true

local CATEGORIES = {
    { id = "ALL",             label = "All" },
    { id = "Speedrun",        label = "Speedrun" },
    { id = "Dungeons",        label = "Dungeons" },
    { id = "Skyborne",        label = "Skyborne" },
    { id = "Class / AoE",     label = "Class / AoE" },
    { id = "Survival / HC",   label = "Hardcore" },
    { id = "Endgame / Chain", label = "Endgame" },
}

local function RegisterEscape(name)
    if type(_G.UISpecialFrames) == "table" then
        for i = 1, #_G.UISpecialFrames do
            if _G.UISpecialFrames[i] == name then return end
        end
        _G.UISpecialFrames[#_G.UISpecialFrames + 1] = name
    end
end

local function AcquireCard(parent, idx)
    local c = cardPool[idx]
    if c then
        c:Show()
        return c
    end
    local T = RA.Theme
    c = CreateFrame("Button", nil, parent, RA:GetBackdropTemplate())
    c:SetSize(306, 86)
    T:ApplyBackdrop(c, T.Colors.bgCard, T.Colors.borderSoft)

    local stripe = c:CreateTexture(nil, "ARTWORK")
    stripe:SetWidth(3)
    stripe:SetPoint("TOPLEFT", 1, -1)
    stripe:SetPoint("BOTTOMLEFT", 1, 1)
    c.stripe = stripe

    local nameFS = c:CreateFontString(nil, "OVERLAY")
    T:SetFont(nameFS, 11)
    nameFS:SetPoint("TOPLEFT", 11, -9)
    nameFS:SetPoint("TOPRIGHT", -76, -9)
    nameFS:SetJustifyH("LEFT")
    nameFS:SetWordWrap(false)
    c.nameFS = nameFS

    local relPill = CreateFrame("Frame", nil, c, RA:GetBackdropTemplate())
    relPill:SetSize(70, 16)
    relPill:SetPoint("TOPRIGHT", -8, -8)
    T:ApplyBackdrop(relPill, { 0.1, 0.25, 0.2, 0.9 }, T.Colors.accent)
    local relFS = relPill:CreateFontString(nil, "OVERLAY")
    T:SetFont(relFS, 8)
    relFS:SetPoint("CENTER", 0, 0)
    relPill.fs = relFS
    c.relPill = relPill

    local subFS = c:CreateFontString(nil, "OVERLAY")
    T:SetFont(subFS, 9)
    subFS:SetPoint("TOPLEFT", 11, -27)
    subFS:SetPoint("TOPRIGHT", -10, -27)
    subFS:SetJustifyH("LEFT")
    subFS:SetWordWrap(false)
    subFS:SetTextColor(T.Colors.textMuted[1], T.Colors.textMuted[2], T.Colors.textMuted[3], 1)
    c.subFS = subFS

    local statsFS = c:CreateFontString(nil, "OVERLAY")
    T:SetFont(statsFS, 9)
    statsFS:SetPoint("TOPLEFT", 11, -45)
    statsFS:SetPoint("TOPRIGHT", -10, -45)
    statsFS:SetJustifyH("LEFT")
    statsFS:SetWordWrap(false)
    statsFS:SetTextColor(T.Colors.text[1], T.Colors.text[2], T.Colors.text[3], 1)
    c.statsFS = statsFS

    local track = c:CreateTexture(nil, "BACKGROUND")
    track:SetHeight(4)
    track:SetPoint("BOTTOMLEFT", 11, 11)
    track:SetPoint("BOTTOMRIGHT", -11, 11)
    track:SetColorTexture(0.11, 0.15, 0.22, 1)
    c.track = track

    local fill = c:CreateTexture(nil, "ARTWORK")
    fill:SetHeight(4)
    fill:SetPoint("LEFT", track, "LEFT", 0, 0)
    fill:SetColorTexture(T.Colors.accent[1], T.Colors.accent[2], T.Colors.accent[3], 0.95)
    c.fill = fill

    local chipsFS = c:CreateFontString(nil, "OVERLAY")
    T:SetFont(chipsFS, 8)
    chipsFS:SetPoint("BOTTOMRIGHT", -11, 19)
    chipsFS:SetJustifyH("RIGHT")
    c.chipsFS = chipsFS

    c:SetScript("OnEnter", function(self)
        self:SetBackdropColor(T.Colors.bgHover[1], T.Colors.bgHover[2], T.Colors.bgHover[3], 1)
        self:SetBackdropBorderColor(T.Colors.accent[1], T.Colors.accent[2], T.Colors.accent[3], 1)
    end)
    c:SetScript("OnLeave", function(self)
        local bg = self._isActive and T.Colors.bgCardActive or T.Colors.bgCard
        local bd = self._isActive and T.Colors.borderAccent or T.Colors.borderSoft
        self:SetBackdropColor(bg[1], bg[2], bg[3], bg[4])
        self:SetBackdropBorderColor(bd[1], bd[2], bd[3], bd[4])
    end)

    cardPool[idx] = c
    return c
end

local function EnsurePickerFrame()
    if pickerFrame then return pickerFrame end
    local T = RA.Theme
    local f = T:CreatePanel("RestedArrowGuidePicker", UIParent, T.Colors.bgPopup, T.Colors.borderAccent)
    f:SetSize(668, 540)
    f:SetPoint("CENTER", UIParent, "CENTER", 0, 12)
    f:SetFrameStrata("DIALOG")
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    RA:MakeDraggable(f, {})
    RegisterEscape("RestedArrowGuidePicker")

    -- Header
    local hdr = CreateFrame("Frame", nil, f, RA:GetBackdropTemplate())
    hdr:SetHeight(34)
    hdr:SetPoint("TOPLEFT", 0, 0)
    hdr:SetPoint("TOPRIGHT", 0, 0)
    T:ApplyBackdrop(hdr, T.Colors.bgHeader, T.Colors.border)
    RA:AddDragHandle(hdr, f)

    local bar = hdr:CreateTexture(nil, "OVERLAY")
    bar:SetSize(3, 32)
    bar:SetPoint("LEFT", 1, 0)
    bar:SetColorTexture(T.Colors.accent[1], T.Colors.accent[2], T.Colors.accent[3], 1)

    local title = hdr:CreateFontString(nil, "OVERLAY")
    T:SetFont(title, 13)
    title:SetPoint("LEFT", 12, 0)
    title:SetText("|cff4fd1c5Smart|r Guide Picker")
    title:SetTextColor(T.Colors.text[1], T.Colors.text[2], T.Colors.text[3], 1)

    local subtitle = hdr:CreateFontString(nil, "OVERLAY")
    T:SetFont(subtitle, 10)
    subtitle:SetPoint("LEFT", title, "RIGHT", 10, -1)
    subtitle:SetTextColor(T.Colors.textMuted[1], T.Colors.textMuted[2], T.Colors.textMuted[3], 1)
    f.subtitle = subtitle

    local close = T:CreateButton(hdr, "×", 24, 22, {
        fontSize = 14,
        bg = { 0, 0, 0, 0 },
        border = { 0, 0, 0, 0 },
        onClick = function() f:Hide() end,
    })
    close:SetPoint("RIGHT", -6, 0)

    local quickBtn = T:CreateButton(hdr, "Quick Start Best Match", 148, 22, {
        primary = true,
        fontSize = 10,
        tooltip = "Loads the top-ranked RestedXP chapter (or Dynamic Zone / Quest Log standalone router if RXPGuides is not installed).",
        onClick = function()
            if RA.RXPAdapter:GetGuideCount() > 0 then
                local best = RA.SyncEngine:FindBestRecommendedGuide()
                if best then
                    RA.SyncEngine:LoadGuide(best.meta.key, { smartSync = true, announce = true, showPrompts = true })
                    f:Hide()
                    return
                end
            end
            local m = RA.QuestDBBridge:IsAvailable() and "zone" or "questlog"
            RA.SyncEngine:SetGuideSource(m, true)
            f:Hide()
        end,
    })
    quickBtn:SetPoint("RIGHT", close, "LEFT", -8, 0)

    -- Standalone Modes Strip (always available — zero RestedXP dependency!)
    local function MakeStandaloneCard(parent, titleTxt, pillTxt, descTxt, accentCol, onClick)
        local card = CreateFrame("Button", nil, parent, RA:GetBackdropTemplate())
        card:SetSize(315, 44)
        T:ApplyBackdrop(card, T.Colors.bgCard, T.Colors.borderSoft)

        local st = card:CreateTexture(nil, "ARTWORK")
        st:SetWidth(3)
        st:SetPoint("TOPLEFT", 1, -1)
        st:SetPoint("BOTTOMLEFT", 1, 1)
        st:SetColorTexture(accentCol[1], accentCol[2], accentCol[3], 1)

        local nm = card:CreateFontString(nil, "OVERLAY")
        T:SetFont(nm, 11)
        nm:SetPoint("TOPLEFT", 10, -7)
        nm:SetTextColor(T.Colors.text[1], T.Colors.text[2], T.Colors.text[3], 1)
        nm:SetText(titleTxt)

        local pill = card:CreateFontString(nil, "OVERLAY")
        T:SetFont(pill, 8)
        pill:SetPoint("TOPRIGHT", -8, -9)
        pill:SetTextColor(accentCol[1], accentCol[2], accentCol[3], 1)
        pill:SetText(pillTxt)
        card.pill = pill

        local ds = card:CreateFontString(nil, "OVERLAY")
        T:SetFont(ds, 9)
        ds:SetPoint("TOPLEFT", 10, -24)
        ds:SetPoint("TOPRIGHT", -8, -24)
        ds:SetJustifyH("LEFT")
        ds:SetWordWrap(false)
        ds:SetTextColor(T.Colors.textMuted[1], T.Colors.textMuted[2], T.Colors.textMuted[3], 1)
        ds:SetText(descTxt)
        card.desc = ds
        card._accent = accentCol

        card:SetScript("OnEnter", function(s)
            s:SetBackdropColor(T.Colors.bgHover[1], T.Colors.bgHover[2], T.Colors.bgHover[3], 1)
            s:SetBackdropBorderColor(accentCol[1], accentCol[2], accentCol[3], 1)
        end)
        card:SetScript("OnLeave", function(s)
            local bg = s._isActive and T.Colors.bgCardActive or T.Colors.bgCard
            local bd = s._isActive and accentCol or T.Colors.borderSoft
            s:SetBackdropColor(bg[1], bg[2], bg[3], bg[4] or 1)
            s:SetBackdropBorderColor(bd[1], bd[2], bd[3], bd[4] or 1)
        end)
        card:SetScript("OnClick", onClick)
        return card
    end

    local zoneCard = MakeStandaloneCard(f, "Dynamic Zone Auto-Router", "NO RXP NEEDED",
        "Auto-batches unlocked zone pickups (QuestieDB) + Quest Log", T.Colors.green, function()
            RA.SyncEngine:SetGuideSource("zone", true)
            f:Hide()
        end)
    zoneCard:SetPoint("TOPLEFT", 14, -44)
    f.zoneCard = zoneCard

    local logCard = MakeStandaloneCard(f, "Quest Log Only Router", "ZERO DEPS",
        "Shortest-path arrow & map loop across your active Quest Log", T.Colors.cyan, function()
            RA.SyncEngine:SetGuideSource("questlog", true)
            f:Hide()
        end)
    logCard:SetPoint("LEFT", zoneCard, "RIGHT", 10, 0)
    f.logCard = logCard

    -- Category Tab Row (Optional RestedXP Guides)
    local tx = 14
    for i, cat in ipairs(CATEGORIES) do
        local tb = T:CreateButton(f, cat.label, 78, 22, {
            fontSize = 10,
            onClick = function()
                selectedCategory = cat.id
                GP:RefreshList()
            end,
        })
        local w = math.max(52, (tb.label:GetStringWidth() or 40) + 18)
        tb:SetWidth(w)
        tb:SetPoint("TOPLEFT", tx, -98)
        tb._catId = cat.id
        tabButtons[i] = tb
        tx = tx + w + 5
    end

    -- Search box + toggles row
    local searchBg = T:CreatePanel(nil, f, { 0.04, 0.06, 0.09, 1 }, T.Colors.borderSoft)
    searchBg:SetSize(250, 24)
    searchBg:SetPoint("TOPLEFT", 14, -128)

    local eb = CreateFrame("EditBox", nil, searchBg)
    eb:SetPoint("TOPLEFT", 8, -2)
    eb:SetPoint("BOTTOMRIGHT", -8, 2)
    eb:SetAutoFocus(false)
    T:SetFont(eb, 11)
    eb:SetTextColor(T.Colors.text[1], T.Colors.text[2], T.Colors.text[3], 1)

    local ph = eb:CreateFontString(nil, "OVERLAY")
    T:SetFont(ph, 10)
    ph:SetPoint("LEFT", 1, 0)
    ph:SetText("Search zones, levels, groups...")
    ph:SetTextColor(T.Colors.textDim[1], T.Colors.textDim[2], T.Colors.textDim[3], 1)

    eb:SetScript("OnTextChanged", function(self)
        searchQuery = self:GetText() or ""
        ph:SetShown(searchQuery == "")
        GP:RefreshList()
    end)
    eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    eb:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    f.searchBox = eb

    local cbHideDone = T:CreateCheckbox(f, "Hide completed", hideCompleted, function(v)
        hideCompleted = v
        GP:RefreshList()
    end)
    cbHideDone:SetPoint("LEFT", searchBg, "RIGHT", 14, 0)

    local cbLowPrio = T:CreateCheckbox(f, "Other starter races", RA.db.profile.rxp.includeLowPrioGuides, function(v)
        RA.db.profile.rxp.includeLowPrioGuides = v
        GP:RefreshList()
    end)
    cbLowPrio:SetPoint("LEFT", cbHideDone, "RIGHT", 12, 0)
    f.cbLowPrio = cbLowPrio

    local scanFS = f:CreateFontString(nil, "OVERLAY")
    T:SetFont(scanFS, 9)
    scanFS:SetPoint("TOPRIGHT", -16, -134)
    scanFS:SetTextColor(T.Colors.accent[1], T.Colors.accent[2], T.Colors.accent[3], 1)
    f.scanFS = scanFS

    -- Card Scroll Grid
    local listPanel = T:CreatePanel(nil, f, T.Colors.bgSubtle, T.Colors.borderSoft)
    listPanel:SetPoint("TOPLEFT", 14, -160)
    listPanel:SetPoint("BOTTOMRIGHT", -14, 14)

    local sf = CreateFrame("ScrollFrame", nil, listPanel)
    sf:SetPoint("TOPLEFT", 8, -8)
    sf:SetPoint("BOTTOMRIGHT", -8, 8)
    sf:EnableMouseWheel(true)
    local sc = CreateFrame("Frame", nil, sf)
    sc:SetWidth(624)
    sc:SetHeight(200)
    sf:SetScrollChild(sc)
    sf:SetScript("OnMouseWheel", function(self, delta)
        local maxS = math.max(0, (sc:GetHeight() or 0) - (self:GetHeight() or 0))
        self:SetVerticalScroll(RA:Clamp((self:GetVerticalScroll() or 0) - delta * 42, 0, maxS))
    end)
    f.scrollFrame = sf
    f.scrollChild = sc

    local emptyLbl = listPanel:CreateFontString(nil, "OVERLAY")
    T:SetFont(emptyLbl, 11)
    emptyLbl:SetPoint("CENTER", 0, 0)
    emptyLbl:SetTextColor(T.Colors.textMuted[1], T.Colors.textMuted[2], T.Colors.textMuted[3], 1)
    emptyLbl:SetText("No guides match your filters.")
    emptyLbl:Hide()
    f.emptyLbl = emptyLbl

    pickerFrame = f
    return f
end

function GP:RefreshList()
    if not pickerFrame then return end
    local T = RA.Theme
    local level = (UnitLevel and UnitLevel("player")) or 1
    local activeKey = RA.SyncEngine:GetActiveGuideKey()

    local guideCount = RA.RXPAdapter:GetGuideCount()
    if guideCount > 0 then
        pickerFrame.subtitle:SetText(("Ranked for Level %d  •  %d RXP loaded"):format(level, guideCount))
    else
        pickerFrame.subtitle:SetText(("Level %d  •  Standalone Mode"):format(level))
    end
    pickerFrame.cbLowPrio:SetChecked(RA.db.profile.rxp.includeLowPrioGuides)

    -- Update standalone card active highlights & QuestieDB hint
    local isZoneAct = (activeKey == RA.SyncEngine.AUTO_ZONE_KEY)
    local isLogAct = (activeKey == RA.SyncEngine.QUEST_LOG_KEY)
    local hasQDB = RA.QuestDBBridge:IsAvailable()
    if pickerFrame.zoneCard then
        local zc = pickerFrame.zoneCard
        zc._isActive = isZoneAct
        T:ApplyBackdrop(zc, isZoneAct and T.Colors.bgCardActive or T.Colors.bgCard, isZoneAct and T.Colors.green or T.Colors.borderSoft)
        zc.pill:SetText(isZoneAct and "ACTIVE" or (hasQDB and "QUESTIEDB OK" or "LOG FALLBACK"))
        zc.desc:SetText(hasQDB
            and "Auto-batches unlocked zone pickups (QuestieDB) + Quest Log"
            or "Enable QuestieDB for zone pickups (currently Quest Log fallback)")
    end
    if pickerFrame.logCard then
        local lc = pickerFrame.logCard
        lc._isActive = isLogAct
        T:ApplyBackdrop(lc, isLogAct and T.Colors.bgCardActive or T.Colors.bgCard, isLogAct and T.Colors.cyan or T.Colors.borderSoft)
        lc.pill:SetText(isLogAct and "ACTIVE" or "ZERO DEPS")
    end

    for _, tb in ipairs(tabButtons) do
        if tb._catId == selectedCategory then
            tb:SetColors({ 0.14, 0.44, 0.42, 1.0 }, T.Colors.accent, { 0.18, 0.54, 0.51, 1.0 })
        else
            tb:SetColors(T.Colors.bgButton, T.Colors.borderSoft, T.Colors.bgHover)
        end
    end

    local includeHC = (selectedCategory == "Survival / HC") or RA.db.profile.rxp.includeHardcoreGuides
    local scored = RA.SyncEngine:GetScoredGuides({
        category = selectedCategory,
        search = searchQuery,
        hideCompleted = hideCompleted,
        includeHardcore = includeHC,
        parseAll = false,
    })

    if #scored == 0 then
        if guideCount == 0 then
            pickerFrame.emptyLbl:SetText("RXPGuides is optional and not installed.\nPick Dynamic Zone Auto-Router or Quest Log Only Router above!")
        else
            pickerFrame.emptyLbl:SetText("No guides match your filters.")
        end
        pickerFrame.emptyLbl:Show()
    else
        pickerFrame.emptyLbl:Hide()
    end

    local cols = 2
    local cardW = 304
    local cardH = 84
    local gapX = 10
    local gapY = 9

    for i = 1, #scored do
        local info = scored[i]
        local meta = info.meta
        local card = AcquireCard(pickerFrame.scrollChild, i)
        local col = (i - 1) % cols
        local row = math.floor((i - 1) / cols)
        card:ClearAllPoints()
        card:SetPoint("TOPLEFT", col * (cardW + gapX), -row * (cardH + gapY))
        card:SetSize(cardW, cardH)

        local isAct = (meta.key == activeKey)
        card._isActive = isAct
        local rc = info.relationColor or T.Colors.accent

        if isAct then
            T:ApplyBackdrop(card, T.Colors.bgCardActive, T.Colors.borderAccent)
            card.stripe:SetColorTexture(T.Colors.accent[1], T.Colors.accent[2], T.Colors.accent[3], 1)
        else
            T:ApplyBackdrop(card, T.Colors.bgCard, T.Colors.borderSoft)
            card.stripe:SetColorTexture(rc[1], rc[2], rc[3], 0.9)
        end

        card.nameFS:SetText(meta.name)
        card.nameFS:SetTextColor(T.Colors.text[1], T.Colors.text[2], T.Colors.text[3], 1)

        card.relPill.fs:SetText(info.relation)
        card.relPill:SetBackdropColor(rc[1] * 0.25, rc[2] * 0.25, rc[3] * 0.25, 0.95)
        card.relPill:SetBackdropBorderColor(rc[1], rc[2], rc[3], 0.85)
        card.relPill.fs:SetTextColor(math.min(1, rc[1] + 0.1), math.min(1, rc[2] + 0.1), math.min(1, rc[3] + 0.1), 1)
        card.relPill:SetWidth(math.max(48, (card.relPill.fs:GetStringWidth() or 36) + 12))

        local lvlTxt = (info.minLevel and info.maxLevel)
            and ("Lv " .. info.minLevel .. "-" .. info.maxLevel .. "  •  ") or ""
        card.subFS:SetText(lvlTxt .. meta.category .. (meta.subgroup and (" — " .. meta.subgroup) or ""))

        card.statsFS:SetText(info.summary)

        local chips = {}
        if isAct then chips[#chips + 1] = "|cff4fd1c5ACTIVE|r" end
        if info.inCurrentZone then chips[#chips + 1] = "|cff4ade80YOUR ZONE|r" end
        if meta.imported then chips[#chips + 1] = "|cfff6e05ePAID/IMP|r" end
        card.chipsFS:SetText(table.concat(chips, "  "))

        local trackW = cardW - 22
        if info.parsed and info.totalQuests > 0 then
            card.fill:SetWidth(math.max(1, trackW * (info.pctDone / 100)))
            card.fill:SetColorTexture(rc[1], rc[2], rc[3], 0.9)
            card.track:Show()
            card.fill:Show()
        else
            card.track:Show()
            card.fill:SetWidth(1)
            card.fill:Hide()
        end

        card:SetScript("OnClick", function()
            RA.SyncEngine:LoadGuide(meta.key, { smartSync = true, announce = true, showPrompts = true })
            pickerFrame:Hide()
        end)
    end

    for i = #scored + 1, #cardPool do
        cardPool[i]:Hide()
    end

    local totalRows = math.ceil(#scored / cols)
    pickerFrame.scrollChild:SetHeight(math.max(100, totalRows * (cardH + gapY) + 8))
end

function GP:Show()
    RA.RXPAdapter:RefreshIndex()
    local f = EnsurePickerFrame()
    self:RefreshList()
    f:Show()

    -- Warm up unparsed RXP guides asynchronously only when RXPGuides is loaded
    if RA.RXPAdapter:GetGuideCount() == 0 then
        f.scanFS:SetText(RA.QuestDBBridge:IsAvailable() and "QuestieDB ready" or "Quest Log ready")
        return
    end

    local playerLevel = (UnitLevel and UnitLevel("player")) or 1
    f.scanFS:SetText("Scanning quest history...")
    RA.RXPAdapter:WarmUpGuidesAsync(
        function(m)
            if m.farm then return false end
            if not m.minLevel then return true end
            return playerLevel >= (m.minLevel - 10) and playerLevel <= ((m.maxLevel or m.minLevel + 8) + 12)
        end,
        function(done, total)
            if pickerFrame and pickerFrame:IsShown() then
                pickerFrame.scanFS:SetText(("Scanning %d/%d..."):format(done, total))
                if done % 4 == 0 or done == total then
                    GP:RefreshList()
                end
            end
        end,
        function()
            if pickerFrame and pickerFrame:IsShown() then
                pickerFrame.scanFS:SetText("History synced")
                GP:RefreshList()
            end
        end
    )
end

function GP:Hide()
    if pickerFrame then pickerFrame:Hide() end
end

function GP:Toggle()
    if pickerFrame and pickerFrame:IsShown() then
        self:Hide()
    else
        self:Show()
    end
end

function GP:ShowWelcome()
    if welcomeFrame then
        welcomeFrame:Show()
        return
    end
    local T = RA.Theme
    local level = (UnitLevel and UnitLevel("player")) or 1
    local best = RA.SyncEngine:FindBestRecommendedGuide()

    local f = T:CreatePanel("RestedArrowWelcomeDialog", UIParent, T.Colors.bgPopup, T.Colors.borderAccent)
    f:SetSize(410, 196)
    f:SetPoint("CENTER", UIParent, "CENTER", 0, 70)
    f:SetFrameStrata("DIALOG")
    f:EnableMouse(true)
    RA:MakeDraggable(f, {})
    RegisterEscape("RestedArrowWelcomeDialog")

    local hdr = CreateFrame("Frame", nil, f, RA:GetBackdropTemplate())
    hdr:SetHeight(32)
    hdr:SetPoint("TOPLEFT", 0, 0)
    hdr:SetPoint("TOPRIGHT", 0, 0)
    T:ApplyBackdrop(hdr, T.Colors.bgHeader, T.Colors.border)

    local t = hdr:CreateFontString(nil, "OVERLAY")
    T:SetFont(t, 12)
    t:SetPoint("LEFT", 12, 0)
    t:SetText("Welcome to |cff4fd1c5Rested|r|cfff6e05eArrow|r")

    local body = f:CreateFontString(nil, "OVERLAY")
    T:SetFont(body, 11)
    body:SetPoint("TOPLEFT", 16, -46)
    body:SetPoint("TOPRIGHT", -16, -46)
    body:SetJustifyH("LEFT")
    body:SetWordWrap(true)
    body:SetTextColor(T.Colors.text[1], T.Colors.text[2], T.Colors.text[3], 1)

    local bestLine = best and ("\n\nRecommended for Lv %d: |cff4fd1c5%s|r"):format(level, best.meta.name) or ""
    body:SetText("RestedArrow reads all your installed RestedXP guides and syncs them against your level, completed quests, quest log, and prerequisites." .. bestLine)

    local btnQuick = T:CreateButton(f, "Quick Start & Sync", 180, 28, {
        primary = true,
        onClick = function()
            if best then
                RA.SyncEngine:LoadGuide(best.meta.key, { smartSync = true, announce = true, showPrompts = true })
            end
            f:Hide()
        end,
    })
    btnQuick:SetPoint("BOTTOMLEFT", 16, 16)

    local btnBrowse = T:CreateButton(f, "Browse Guides...", 180, 28, {
        onClick = function()
            f:Hide()
            GP:Show()
        end,
    })
    btnBrowse:SetPoint("BOTTOMRIGHT", -16, 16)

    welcomeFrame = f
    f:Show()
end
