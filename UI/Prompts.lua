local _, RA = ...

RA.Prompts = {}
local P = RA.Prompts

local lowFrame
local prereqFrame
local prereqRows = {}
local prereqSelected = {}

local function RegisterEscape(frameName)
    if type(_G.UISpecialFrames) == "table" then
        for i = 1, #_G.UISpecialFrames do
            if _G.UISpecialFrames[i] == frameName then return end
        end
        _G.UISpecialFrames[#_G.UISpecialFrames + 1] = frameName
    end
end

local function CreateDialogBase(name, titleText, width, height)
    local T = RA.Theme
    local f = T:CreatePanel(name, UIParent, T.Colors.bgPopup, T.Colors.borderAccent)
    f:SetSize(width, height)
    f:SetPoint("CENTER", UIParent, "CENTER", 0, 50)
    f:SetFrameStrata("DIALOG")
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    RA:MakeDraggable(f, {})
    RegisterEscape(name)

    local hdr = CreateFrame("Frame", nil, f, RA:GetBackdropTemplate())
    hdr:SetHeight(30)
    hdr:SetPoint("TOPLEFT", 0, 0)
    hdr:SetPoint("TOPRIGHT", 0, 0)
    T:ApplyBackdrop(hdr, T.Colors.bgHeader, T.Colors.border)
    RA:AddDragHandle(hdr, f)

    local bar = hdr:CreateTexture(nil, "OVERLAY")
    bar:SetSize(3, 28)
    bar:SetPoint("LEFT", 1, 0)
    bar:SetColorTexture(T.Colors.accent[1], T.Colors.accent[2], T.Colors.accent[3], 1)

    local title = hdr:CreateFontString(nil, "OVERLAY")
    T:SetFont(title, 12)
    title:SetPoint("LEFT", 12, 0)
    title:SetTextColor(T.Colors.text[1], T.Colors.text[2], T.Colors.text[3], 1)
    title:SetText(titleText)
    f.titleFS = title

    local close = T:CreateButton(hdr, "×", 22, 20, {
        fontSize = 14,
        bg = { 0, 0, 0, 0 },
        border = { 0, 0, 0, 0 },
        onClick = function() f:Hide() end,
    })
    close:SetPoint("RIGHT", -5, 0)

    f:Hide()
    return f
end

--------------------------------------------------------------------------------
-- 1. Chain-Safe Low-Level (Gray / Green) Quest Skipper
--------------------------------------------------------------------------------

local function EnsureLowFrame()
    if lowFrame then return lowFrame end
    local T = RA.Theme
    local f = CreateDialogBase("RestedArrowLowQuestsDialog", "Quests Below Your Level", 420, 290)

    local msg = f:CreateFontString(nil, "OVERLAY")
    T:SetFont(msg, 11)
    msg:SetPoint("TOPLEFT", 14, -42)
    msg:SetPoint("TOPRIGHT", -14, -42)
    msg:SetJustifyH("LEFT")
    msg:SetWordWrap(true)
    msg:SetTextColor(T.Colors.text[1], T.Colors.text[2], T.Colors.text[3], 1)
    f.msg = msg

    local counts = f:CreateFontString(nil, "OVERLAY")
    T:SetFont(counts, 11)
    counts:SetPoint("TOPLEFT", msg, "BOTTOMLEFT", 0, -8)
    counts:SetPoint("TOPRIGHT", msg, "BOTTOMRIGHT", 0, -8)
    counts:SetJustifyH("LEFT")
    counts:SetTextColor(T.Colors.accent[1], T.Colors.accent[2], T.Colors.accent[3], 1)
    f.counts = counts

    local keptNote = f:CreateFontString(nil, "OVERLAY")
    T:SetFont(keptNote, 9)
    keptNote:SetPoint("TOPLEFT", counts, "BOTTOMLEFT", 0, -4)
    keptNote:SetPoint("TOPRIGHT", counts, "BOTTOMRIGHT", 0, -4)
    keptNote:SetJustifyH("LEFT")
    keptNote:SetWordWrap(true)
    keptNote:SetTextColor(T.Colors.textMuted[1], T.Colors.textMuted[2], T.Colors.textMuted[3], 1)
    keptNote:SetText("Chain prerequisites for higher-level quests and ready-to-turn-in quests are always protected.")
    f.keptNote = keptNote

    local previewBox = T:CreatePanel(nil, f, T.Colors.bgSubtle, T.Colors.borderSoft)
    previewBox:SetPoint("TOPLEFT", keptNote, "BOTTOMLEFT", 0, -8)
    previewBox:SetPoint("TOPRIGHT", keptNote, "BOTTOMRIGHT", 0, -8)
    previewBox:SetHeight(76)
    local previewFS = previewBox:CreateFontString(nil, "OVERLAY")
    T:SetFont(previewFS, 10)
    previewFS:SetPoint("TOPLEFT", 8, -6)
    previewFS:SetPoint("BOTTOMRIGHT", -8, 6)
    previewFS:SetJustifyH("LEFT")
    previewFS:SetJustifyV("TOP")
    previewFS:SetWordWrap(true)
    f.previewFS = previewFS

    local cbClass = T:CreateCheckbox(f, "Keep Class Quests", true, function(val)
        RA.db.profile.sync.lowQuestKeepClass = val
        P:UpdateLowFrame()
    end)
    cbClass:SetPoint("TOPLEFT", previewBox, "BOTTOMLEFT", 0, -8)
    f.cbClass = cbClass

    local cbDungeon = T:CreateCheckbox(f, "Keep Dungeon Quests", true, function(val)
        RA.db.profile.sync.lowQuestKeepDungeon = val
        P:UpdateLowFrame()
    end)
    cbDungeon:SetPoint("LEFT", cbClass, "LEFT", 195, 0)
    f.cbDungeon = cbDungeon

    local btnSkipGray = T:CreateButton(f, "Skip Gray", 188, 25, {
        primary = true,
        onClick = function()
            local gray = f._gray or {}
            for i = 1, #gray do
                RA.SyncEngine:SkipQuest(gray[i].questId, "low")
            end
            RA:Print(("Skipped %d gray %s."):format(#gray, RA.TextFormatter:Plural(#gray, "quest", "quests")))
            f:Hide()
            RA:RequestRefresh("SKIP_GRAY", true)
        end,
    })
    btnSkipGray:SetPoint("TOPLEFT", cbClass, "BOTTOMLEFT", 0, -10)
    f.btnSkipGray = btnSkipGray

    local btnSkipBoth = T:CreateButton(f, "Skip Gray & Green", 188, 25, {
        onClick = function()
            local total = 0
            for _, q in ipairs(f._gray or {}) do
                RA.SyncEngine:SkipQuest(q.questId, "low")
                total = total + 1
            end
            for _, q in ipairs(f._green or {}) do
                RA.SyncEngine:SkipQuest(q.questId, "low")
                total = total + 1
            end
            RA:Print(("Skipped %d low-level %s."):format(total, RA.TextFormatter:Plural(total, "quest", "quests")))
            f:Hide()
            RA:RequestRefresh("SKIP_LOW", true)
        end,
    })
    btnSkipBoth:SetPoint("LEFT", btnSkipGray, "RIGHT", 16, 0)
    f.btnSkipBoth = btnSkipBoth

    local btnKeep = T:CreateButton(f, "Keep All", 188, 23, {
        onClick = function()
            local g = RA.SyncEngine:GetActiveGuide()
            if g then
                RA.charDB.promptedLowByGuide[g.key] = (UnitLevel and UnitLevel("player")) or 1
            end
            f:Hide()
        end,
    })
    btnKeep:SetPoint("TOPLEFT", btnSkipGray, "BOTTOMLEFT", 0, -7)

    local btnAbandon = T:CreateButton(f, "Abandon Gray in Log", 188, 23, {
        danger = true,
        tooltip = "Safely abandons incomplete gray quests in your log that are NOT needed as prerequisites.",
        onClick = function()
            local count = 0
            for _, q in ipairs(f._gray or {}) do
                if RA.QuestState:IsOnQuest(q.questId) and not RA.QuestState:IsReadyForTurnIn(q.questId) then
                    if RA.QuestState:AbandonQuest(q.questId) then
                        RA.SyncEngine:SkipQuest(q.questId, "low")
                        count = count + 1
                    end
                end
            end
            if count > 0 then
                RA:Print(("Abandoned %d gray %s."):format(count, RA.TextFormatter:Plural(count, "quest", "quests")))
            else
                RA:Print("No safe-to-abandon gray quests found in your log.")
            end
            P:UpdateLowFrame()
            RA:RequestRefresh("ABANDON_GRAY", true)
        end,
    })
    btnAbandon:SetPoint("LEFT", btnKeep, "RIGHT", 16, 0)
    f.btnAbandon = btnAbandon

    lowFrame = f
    return f
end

function P:UpdateLowFrame()
    local f = lowFrame
    if not f then return end
    local guide = RA.SyncEngine:GetActiveGuide()
    if not guide then f:Hide() return end

    local cfg = RA.db.profile.sync
    f.cbClass:SetChecked(cfg.lowQuestKeepClass)
    f.cbDungeon:SetChecked(cfg.lowQuestKeepDungeon)

    local gray, green = RA.SyncEngine:CollectLowQuests(guide, RA.SyncEngine:GetCurrentStepIndex())
    f._gray = gray
    f._green = green

    local inLogGray = 0
    for i = 1, #gray do
        if RA.QuestState:IsOnQuest(gray[i].questId) and not RA.QuestState:IsReadyForTurnIn(gray[i].questId) then
            inLogGray = inLogGray + 1
        end
    end

    local TF = RA.TextFormatter
    local parts = {}
    if #gray > 0 then parts[#parts + 1] = ("|cff94a3b8%d gray|r"):format(#gray) end
    if #green > 0 then parts[#parts + 1] = ("|cff4ade80%d green|r"):format(#green) end
    if #parts == 0 then
        f.counts:SetText("All remaining quests match your level!")
        f.previewFS:SetText("|cff64748bNo skippable gray or green quests detected ahead.|r")
    else
        f.counts:SetText(table.concat(parts, "  and  ") .. "  " .. TF:Plural(#gray + #green, "quest", "quests") .. " can be safely skipped.")
        local lines = {}
        for i = 1, math.min(4, #gray) do
            local q = gray[i]
            local where = (q.stepIndex and q.stepIndex > 0) and ("Step #" .. q.stepIndex) or "Quest Log"
            lines[#lines + 1] = ("|cff94a3b8[Lv %d] %s|r (%s)"):format(q.level or 0, q.name, where)
        end
        local slotsLeft = 5 - #lines
        for i = 1, math.min(slotsLeft, #green) do
            local q = green[i]
            local where = (q.stepIndex and q.stepIndex > 0) and ("Step #" .. q.stepIndex) or "Quest Log"
            lines[#lines + 1] = ("|cff4ade80[Lv %d] %s|r (%s)"):format(q.level or 0, q.name, where)
        end
        local extra = (#gray + #green) - #lines
        if extra > 0 then
            lines[#lines + 1] = ("|cff64748b...and %d more|r"):format(extra)
        end
        f.previewFS:SetText(table.concat(lines, "\n"))
    end

    f.btnSkipGray:SetEnabled(#gray > 0)
    f.btnSkipBoth:SetEnabled((#gray + #green) > 0)
    f.btnAbandon:SetEnabled(inLogGray > 0)
    f.btnAbandon:SetLabel(inLogGray > 0 and ("Abandon %d Gray in Log"):format(inLogGray) or "No Gray in Log")
end

function P:CheckLowQuests(force, includeGreen)
    local guide = RA.SyncEngine:GetActiveGuide()
    if not guide then return end
    local cfg = RA.db.profile.sync
    if not force and not cfg.promptLowQuests then return end

    local level = (UnitLevel and UnitLevel("player")) or 1
    if not force and RA.charDB.promptedLowByGuide[guide.key] == level then
        return
    end

    local gray, green = RA.SyncEngine:CollectLowQuests(guide, RA.SyncEngine:GetCurrentStepIndex())
    if not force and #gray == 0 and (not includeGreen or #green == 0) then
        return
    end
    if force and #gray == 0 and #green == 0 then
        RA:Print("No skippable gray or green quests ahead in this guide.")
        return
    end

    RA.charDB.promptedLowByGuide[guide.key] = level
    local f = EnsureLowFrame()
    f.msg:SetText("Some upcoming quests in |cff4fd1c5" .. guide.name .. "|r are below your current level (" .. level .. "). Gray quests award minimal XP.")
    self:UpdateLowFrame()
    f:Show()
end

--------------------------------------------------------------------------------
-- 2. Missing Prerequisite Auditor + One-Click Catch-Up Route Builder
--------------------------------------------------------------------------------

local function EnsurePrereqFrame()
    if prereqFrame then return prereqFrame end
    local T = RA.Theme
    local f = CreateDialogBase("RestedArrowPrereqDialog", "Missing Prerequisite Auditor", 460, 360)

    local sub = f:CreateFontString(nil, "OVERLAY")
    T:SetFont(sub, 10)
    sub:SetPoint("TOPLEFT", 14, -40)
    sub:SetPoint("TOPRIGHT", -14, -40)
    sub:SetJustifyH("LEFT")
    sub:SetWordWrap(true)
    sub:SetTextColor(T.Colors.textMuted[1], T.Colors.textMuted[2], T.Colors.textMuted[3], 1)
    sub:SetText("These upcoming RestedXP quests require prerequisite quests you haven't completed yet. Choose whether to build a temporary Catch-Up route (shown on your 3D arrow & map) or skip them.")
    f.sub = sub

    local listBox = T:CreatePanel(nil, f, T.Colors.bgSubtle, T.Colors.borderSoft)
    listBox:SetPoint("TOPLEFT", sub, "BOTTOMLEFT", 0, -10)
    listBox:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -14, 52)

    local sf = CreateFrame("ScrollFrame", nil, listBox)
    sf:SetPoint("TOPLEFT", 6, -6)
    sf:SetPoint("BOTTOMRIGHT", -6, 6)
    sf:EnableMouseWheel(true)
    local sc = CreateFrame("Frame", nil, sf)
    sc:SetWidth(416)
    sc:SetHeight(100)
    sf:SetScrollChild(sc)
    sf:SetScript("OnMouseWheel", function(self, delta)
        local maxS = math.max(0, (sc:GetHeight() or 0) - (self:GetHeight() or 0))
        self:SetVerticalScroll(RA:Clamp((self:GetVerticalScroll() or 0) - delta * 26, 0, maxS))
    end)
    f.scrollChild = sc
    f.scrollFrame = sf

    local emptyLbl = listBox:CreateFontString(nil, "OVERLAY")
    T:SetFont(emptyLbl, 11)
    emptyLbl:SetPoint("CENTER", 0, 0)
    emptyLbl:SetTextColor(T.Colors.green[1], T.Colors.green[2], T.Colors.green[3], 1)
    emptyLbl:SetText("All upcoming quest prerequisites look clean!")
    emptyLbl:Hide()
    f.emptyLbl = emptyLbl

    local btnCatchUp = T:CreateButton(f, "Build Catch-Up Route", 160, 26, {
        primary = true,
        tooltip = "Creates temporary prerequisite steps in front of your guide pointing to starter NPCs.",
        onClick = function()
            local chosen = {}
            for _, entry in ipairs(f._entries or {}) do
                if prereqSelected[entry.questId] then
                    chosen[#chosen + 1] = entry
                end
            end
            if #chosen == 0 then return end
            local cuSteps = RA.PrereqAuditor:BuildCatchUpSteps(chosen)
            if #cuSteps > 0 then
                RA.SyncEngine:SetCatchUpSteps(cuSteps)
                RA:Print(("Built Catch-Up route with %d prerequisite %s!"):format(
                    #cuSteps, RA.TextFormatter:Plural(#cuSteps, "quest", "quests")))
            else
                RA:Print("Could not resolve catch-up quests (they may already be completed).")
            end
            f:Hide()
        end,
    })
    btnCatchUp:SetPoint("BOTTOMLEFT", 14, 14)
    f.btnCatchUp = btnCatchUp

    local btnSkip = T:CreateButton(f, "Skip Selected", 128, 26, {
        danger = true,
        tooltip = "Skips the selected quests and all their downstream objective/turn-in steps.",
        onClick = function()
            local count = 0
            for _, entry in ipairs(f._entries or {}) do
                if prereqSelected[entry.questId] then
                    RA.SyncEngine:SkipQuest(entry.questId, "prereq")
                    count = count + 1
                end
            end
            if count > 0 then
                RA:Print(("Skipped %d unreachable %s."):format(count, RA.TextFormatter:Plural(count, "quest", "quests")))
            end
            f:Hide()
            RA:RequestRefresh("SKIP_PREREQS", true)
        end,
    })
    btnSkip:SetPoint("LEFT", btnCatchUp, "RIGHT", 10, 0)
    f.btnSkip = btnSkip

    local btnKeep = T:CreateButton(f, "Keep / Dismiss", 124, 26, {
        onClick = function()
            for _, entry in ipairs(f._entries or {}) do
                RA.SyncEngine:KeepQuest(entry.questId)
            end
            f:Hide()
            RA:RequestRefresh("KEEP_PREREQS", true)
        end,
    })
    btnKeep:SetPoint("BOTTOMRIGHT", -14, 14)

    prereqFrame = f
    return f
end

function P:ShowPrereqAuditor(force)
    local guide = RA.SyncEngine:GetActiveGuide()
    if not guide then return end

    if guide.isStandalone then
        if force then
            RA:Print("Standalone mode automatically filters out quests with unmet prerequisites.")
        end
        return
    end

    if not RA.QuestDBBridge:IsAvailable() then
        if force then
            RA:Print("QuestieDB is not loaded — install/enable QuestieDB for full prerequisite chain auditing.")
        end
        return
    end

    local audit = RA.PrereqAuditor:AuditGuide(guide, RA.SyncEngine:GetCurrentStepIndex(), force)
    if not force then
        if not RA.db.profile.sync.promptMissingPrereqs then return end
        if #audit.missing == 0 then return end
        if RA.charDB.promptedPrereqByGuide[guide.key] == audit.hash then return end
        RA.charDB.promptedPrereqByGuide[guide.key] = audit.hash
    end

    local f = EnsurePrereqFrame()
    local T = RA.Theme
    f._entries = audit.missing
    wipe(prereqSelected)

    if #audit.missing == 0 then
        f.emptyLbl:Show()
        for i = 1, #prereqRows do prereqRows[i]:Hide() end
        f.btnCatchUp:SetEnabled(false)
        f.btnSkip:SetEnabled(false)
        f:Show()
        return
    end

    f.emptyLbl:Hide()
    f.btnCatchUp:SetEnabled(true)
    f.btnSkip:SetEnabled(true)

    local y = -2
    for i = 1, #audit.missing do
        local entry = audit.missing[i]
        prereqSelected[entry.questId] = true

        local row = prereqRows[i]
        if not row then
            row = CreateFrame("Button", nil, f.scrollChild, RA:GetBackdropTemplate())
            T:ApplyBackdrop(row, T.Colors.bgCard, T.Colors.borderSoft)
            local box = CreateFrame("Frame", nil, row, RA:GetBackdropTemplate())
            box:SetSize(13, 13)
            box:SetPoint("TOPLEFT", 8, -9)
            T:ApplyBackdrop(box, { 0.06, 0.08, 0.12, 1 }, T.Colors.accent)
            local fill = box:CreateTexture(nil, "OVERLAY")
            fill:SetPoint("TOPLEFT", 2, -2)
            fill:SetPoint("BOTTOMRIGHT", -2, 2)
            fill:SetColorTexture(T.Colors.accent[1], T.Colors.accent[2], T.Colors.accent[3], 1)
            box.fill = fill
            row.box = box

            local qLbl = row:CreateFontString(nil, "OVERLAY")
            T:SetFont(qLbl, 11)
            qLbl:SetPoint("TOPLEFT", box, "TOPRIGHT", 8, 2)
            qLbl:SetPoint("TOPRIGHT", -8, -7)
            qLbl:SetJustifyH("LEFT")
            qLbl:SetWordWrap(false)
            row.qLbl = qLbl

            local chainLbl = row:CreateFontString(nil, "OVERLAY")
            T:SetFont(chainLbl, 9)
            chainLbl:SetPoint("TOPLEFT", qLbl, "BOTTOMLEFT", 0, -3)
            chainLbl:SetPoint("TOPRIGHT", -8, -22)
            chainLbl:SetJustifyH("LEFT")
            chainLbl:SetWordWrap(true)
            chainLbl:SetTextColor(T.Colors.textMuted[1], T.Colors.textMuted[2], T.Colors.textMuted[3], 1)
            row.chainLbl = chainLbl

            prereqRows[i] = row
        end

        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", 0, y)
        row:SetWidth(414)
        row.qLbl:SetText(("|cfffacc15Step #%d|r  %s"):format(entry.stepIndex, entry.questName))

        local chainNames = {}
        for _, pid in ipairs(entry.chain) do
            local pName = RA.QuestState:GetQuestName(pid) or ("Quest #" .. pid)
            chainNames[#chainNames + 1] = pName
        end
        row.chainLbl:SetText("Needs: |cff4fd1c5" .. table.concat(chainNames, " -> ") .. "|r")

        local h = math.max(38, 25 + math.ceil(row.chainLbl:GetStringHeight() or 12) + 6)
        row:SetHeight(h)
        row.box.fill:Show()

        row:SetScript("OnClick", function(self)
            local sel = not prereqSelected[entry.questId]
            prereqSelected[entry.questId] = sel
            self.box.fill:SetShown(sel)
        end)
        row:Show()
        y = y - h - 5
    end

    for i = #audit.missing + 1, #prereqRows do
        prereqRows[i]:Hide()
    end

    f.scrollChild:SetHeight(math.max(100, -y + 6))
    f.scrollFrame:SetVerticalScroll(0)
    f:Show()
end

function P:CheckAllForActiveGuide(force)
    local guide = RA.SyncEngine:GetActiveGuide()
    if not guide then return end
    if (prereqFrame and prereqFrame:IsShown()) or (lowFrame and lowFrame:IsShown()) then
        return
    end
    local cfg = RA.db.profile.sync

    local audit = RA.PrereqAuditor:AuditGuide(guide, RA.SyncEngine:GetCurrentStepIndex(), false)
    if cfg.promptMissingPrereqs and #audit.missing > 0 and (force or RA.charDB.promptedPrereqByGuide[guide.key] ~= audit.hash) then
        self:ShowPrereqAuditor(false)
        return
    end
    self:CheckLowQuests(false, true)
end
