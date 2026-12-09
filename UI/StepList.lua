local _, RA = ...

RA.StepList = {}
local SL = RA.StepList

local cardPool = {}
local segRowPool = {}
local usedCards = 0
local usedSegRows = 0

local function AcquireCard(parent)
    usedCards = usedCards + 1
    local card = cardPool[usedCards]
    if not card then
        local T = RA.Theme
        card = CreateFrame("Button", nil, parent, RA:GetBackdropTemplate())
        card:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        T:ApplyBackdrop(card, T.Colors.bgCard, T.Colors.borderSoft)

        local stripe = card:CreateTexture(nil, "ARTWORK")
        stripe:SetWidth(3)
        stripe:SetPoint("TOPLEFT", 1, -1)
        stripe:SetPoint("BOTTOMLEFT", 1, 1)
        card.stripe = stripe

        local stepNum = card:CreateFontString(nil, "OVERLAY")
        T:SetFont(stepNum, 10, "OUTLINE")
        stepNum:SetPoint("TOPLEFT", 10, -7)
        card.stepNum = stepNum

        local title = card:CreateFontString(nil, "OVERLAY")
        T:SetFont(title, 11)
        title:SetPoint("TOPLEFT", stepNum, "TOPRIGHT", 6, 0)
        title:SetPoint("TOPRIGHT", card, "TOPRIGHT", -56, -7)
        title:SetJustifyH("LEFT")
        title:SetWordWrap(false)
        card.title = title

        local tag = card:CreateFontString(nil, "OVERLAY")
        T:SetFont(tag, 9)
        tag:SetPoint("TOPRIGHT", -8, -8)
        tag:SetJustifyH("RIGHT")
        card.tag = tag

        local divider = card:CreateTexture(nil, "ARTWORK")
        divider:SetHeight(1)
        divider:SetPoint("TOPLEFT", 8, -23)
        divider:SetPoint("TOPRIGHT", -8, -23)
        divider:SetColorTexture(1, 1, 1, 0.06)
        card.divider = divider

        card:SetScript("OnEnter", function(s)
            if s._tooltipFn and not GameTooltip:IsForbidden() then
                GameTooltip:SetOwner(s, "ANCHOR_LEFT")
                GameTooltip:ClearLines()
                s._tooltipFn(GameTooltip)
                GameTooltip:Show()
            end
        end)
        card:SetScript("OnLeave", function()
            if not GameTooltip:IsForbidden() then GameTooltip:Hide() end
        end)

        cardPool[usedCards] = card
    end
    card._tooltipFn = nil
    card:SetParent(parent)
    card:Show()
    return card
end

local function AcquireSegRow(parent)
    usedSegRows = usedSegRows + 1
    local row = segRowPool[usedSegRows]
    if not row then
        local T = RA.Theme
        row = CreateFrame("Button", nil, parent)
        row:RegisterForClicks("LeftButtonUp", "RightButtonUp")

        local hover = row:CreateTexture(nil, "BACKGROUND")
        hover:SetAllPoints()
        hover:SetColorTexture(1, 1, 1, 0.05)
        hover:Hide()
        row.hover = hover

        local checkBox = CreateFrame("Frame", nil, row, RA:GetBackdropTemplate())
        checkBox:SetSize(12, 12)
        checkBox:SetPoint("TOPLEFT", 6, -4)
        T:ApplyBackdrop(checkBox, { 0.06, 0.08, 0.12, 1 }, T.Colors.border)
        local checkFill = checkBox:CreateTexture(nil, "OVERLAY")
        checkFill:SetPoint("TOPLEFT", 2, -2)
        checkFill:SetPoint("BOTTOMRIGHT", -2, 2)
        checkFill:SetColorTexture(T.Colors.green[1], T.Colors.green[2], T.Colors.green[3], 1)
        checkBox.fill = checkFill
        row.checkBox = checkBox

        local pill = CreateFrame("Frame", nil, row, RA:GetBackdropTemplate())
        pill:SetSize(52, 14)
        pill:SetPoint("TOPLEFT", checkBox, "TOPRIGHT", 5, 1)
        T:ApplyBackdrop(pill, { 0.2, 0.2, 0.2, 0.35 }, { 0.5, 0.5, 0.5, 0.8 })
        local pillText = pill:CreateFontString(nil, "OVERLAY")
        T:SetFont(pillText, 8)
        pillText:SetPoint("CENTER", 0, 0)
        pill.text = pillText
        row.pill = pill

        local text = row:CreateFontString(nil, "OVERLAY")
        T:SetFont(text, 11)
        text:SetJustifyH("LEFT")
        text:SetJustifyV("TOP")
        text:SetWordWrap(true)
        row.text = text

        local meta = row:CreateFontString(nil, "OVERLAY")
        T:SetFont(meta, 9)
        meta:SetPoint("TOPRIGHT", -6, -4)
        meta:SetJustifyH("RIGHT")
        row.meta = meta

        local progBg = row:CreateTexture(nil, "BACKGROUND")
        progBg:SetHeight(3)
        progBg:SetColorTexture(0.12, 0.16, 0.23, 1)
        progBg:Hide()
        row.progBg = progBg

        local progFill = row:CreateTexture(nil, "ARTWORK")
        progFill:SetHeight(3)
        progFill:SetPoint("LEFT", progBg, "LEFT", 0, 0)
        progFill:SetColorTexture(T.Colors.accent[1], T.Colors.accent[2], T.Colors.accent[3], 0.9)
        progFill:Hide()
        row.progFill = progFill

        row:SetScript("OnEnter", function(s)
            s.hover:Show()
            if s._tooltipFn and not GameTooltip:IsForbidden() then
                GameTooltip:SetOwner(s, "ANCHOR_LEFT")
                GameTooltip:ClearLines()
                s._tooltipFn(GameTooltip)
                GameTooltip:Show()
            end
        end)
        row:SetScript("OnLeave", function(s)
            s.hover:Hide()
            if not GameTooltip:IsForbidden() then GameTooltip:Hide() end
        end)

        segRowPool[usedSegRows] = row
    end
    row:SetParent(parent)
    row.hover:Hide()
    row.progBg:Hide()
    row.progFill:Hide()
    row:Show()
    return row
end

local function OpenSegmentMenu(stepObj, seg, segState, taskMeta)
    local T = RA.Theme
    local isRouteStop = stepObj.isRouteStop == true
    local isPreview = stepObj.isPreview == true
    local isExtraLog = taskMeta and taskMeta.isExtraLog == true
    local isDynamicZone = taskMeta and taskMeta.isDynamicZone == true
    local isSynthetic = isExtraLog or isDynamicZone
    local srcStepIdx = (taskMeta and taskMeta.stepIndex) or (not isSynthetic and stepObj.index > 0 and stepObj.index) or nil

    local items = {
        { text = stepObj.title or ("Step " .. tostring(stepObj.index)), isHeader = true },
    }
    if seg.actionable and not stepObj.isCatchUp and not isPreview and not isSynthetic then
        items[#items + 1] = {
            text = (segState and segState.manual) and "Unmark Manual Complete" or "Mark Line Complete",
            onClick = function()
                RA.SyncEngine:ToggleManualSegment(seg.key)
            end,
        }
    end
    local wp = (taskMeta and taskMeta.waypoint) or seg.waypoint or stepObj.primaryWaypoint
    if wp then
        items[#items + 1] = {
            text = "Focus 3D Arrow Here",
            color = T.Colors.accent,
            onClick = function()
                RA.SyncEngine:SetFocusWaypoint(wp)
            end,
        }
    end
    if isRouteStop and not isPreview and taskMeta and taskMeta.taskKey then
        items[#items + 1] = {
            text = "Defer Task (Do Later)",
            color = T.Colors.textMuted,
            onClick = function()
                RA.SyncEngine:DeferRouteTask(taskMeta.taskKey)
            end,
        }
    end
    if isRouteStop and srcStepIdx and srcStepIdx > 0 then
        items[#items + 1] = {
            text = "View RXP Step #" .. tostring(srcStepIdx),
            color = T.Colors.cyan,
            onClick = function()
                RA.SyncEngine:GoToStep(srcStepIdx, true)
                RA:RequestRefresh("SEG_JUMP", true)
            end,
        }
    end
    if seg.questId and not stepObj.isCatchUp then
        local qName = RA.QuestState:GetQuestName(seg.questId) or ("Quest #" .. seg.questId)
        if RA.SyncEngine:IsQuestSkipped(seg.questId) then
            items[#items + 1] = {
                text = "Unskip Quest: " .. RA.TextFormatter:Truncate(qName, 26),
                color = T.Colors.green,
                onClick = function()
                    RA.SyncEngine:UnskipQuest(seg.questId)
                    RA:RequestRefresh("UNSKIP_QUEST", true)
                end,
            }
        else
            items[#items + 1] = {
                text = (isExtraLog and "Hide Log Quest: " or "Skip Quest: ") .. RA.TextFormatter:Truncate(qName, 26),
                color = T.Colors.amber,
                onClick = function()
                    RA.SyncEngine:SkipQuest(seg.questId, "manual")
                    RA:RequestRefresh("SKIP_QUEST", true)
                end,
            }
        end
        if segState and segState.missingPrereq and RA.Prompts then
            items[#items + 1] = {
                text = "Inspect / Catch-Up Missing Prereq...",
                color = T.Colors.cyan,
                onClick = function()
                    RA.Prompts:ShowPrereqAuditor(true)
                end,
            }
        end
        if RA.QuestState:IsOnQuest(seg.questId) and segState and segState.difficulty == "gray" then
            items[#items + 1] = {
                text = "Abandon Gray Quest",
                color = T.Colors.red,
                onClick = function()
                    RA.QuestState:AbandonQuest(seg.questId)
                    RA.SyncEngine:SkipQuest(seg.questId, "low")
                    RA:RequestRefresh("ABANDON_GRAY", true)
                end,
            }
        end
    end
    if not stepObj.isCatchUp and not isRouteStop then
        items[#items + 1] = {
            text = "Skip Entire Step #" .. tostring(stepObj.index),
            color = T.Colors.textMuted,
            onClick = function()
                RA.SyncEngine:ToggleManualStepComplete(stepObj.index)
                RA:RequestRefresh("MANUAL_STEP", true)
            end,
        }
    elseif isRouteStop and not isPreview then
        items[#items + 1] = {
            text = "Defer Entire Stop",
            color = T.Colors.textMuted,
            onClick = function()
                RA.SyncEngine:DeferRouteStop(stepObj)
            end,
        }
    elseif stepObj.isCatchUp then
        items[#items + 1] = {
            text = "Dismiss Catch-Up Step",
            color = T.Colors.amber,
            onClick = function()
                RA.SyncEngine:ToggleManualStepComplete(nil)
                RA:RequestRefresh("DISMISS_CATCHUP", true)
            end,
        }
    end
    T:ShowContextMenu(items)
end

local function RenderSegment(parent, width, yOffset, stepObj, seg, segState, isActiveCard, taskMeta)
    local T = RA.Theme
    local TF = RA.TextFormatter
    local row = AcquireSegRow(parent)
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", parent, "TOPLEFT", 4, yOffset)
    row:SetWidth(width - 8)

    local isNote = (seg.kind == "NOTE")
    local isPreview = stepObj.isPreview == true
    local isExtraLog = taskMeta and taskMeta.isExtraLog == true
    local isDynamicZone = taskMeta and taskMeta.isDynamicZone == true
    local isSynthetic = isExtraLog or isDynamicZone
    local isStandalone = RA.SyncEngine and RA.SyncEngine:IsStandaloneMode()
    local showLogChip = isExtraLog and not isStandalone
    local isDone = segState and segState.done
    local isSkipped = segState and segState.skipped

    local badgeKey = seg.kind
    if seg.kind == "TURNIN" and segState and segState.badge == "READY" then
        badgeKey = "TURNIN_OK"
    end
    local bInfo = T.Badges[badgeKey] or T.Badges.NOTE

    -- Checkbox visibility
    if seg.actionable and not isPreview then
        row.checkBox:Show()
        row.checkBox.fill:SetShown(isDone == true)
        if isDone then
            row.checkBox:SetBackdropBorderColor(T.Colors.green[1], T.Colors.green[2], T.Colors.green[3], 0.9)
        elseif isSkipped then
            row.checkBox:SetBackdropBorderColor(T.Colors.textDim[1], T.Colors.textDim[2], T.Colors.textDim[3], 0.6)
        else
            row.checkBox:SetBackdropBorderColor(bInfo.r, bInfo.g, bInfo.b, 0.85)
        end
        row.pill:ClearAllPoints()
        row.pill:SetPoint("TOPLEFT", row.checkBox, "TOPRIGHT", 5, 1)
    else
        row.checkBox:Hide()
        row.pill:ClearAllPoints()
        row.pill:SetPoint("TOPLEFT", row, "TOPLEFT", 6, -3)
    end

    -- Pill badge
    T:SetFont(row.pill.text, 8)
    row.pill.text:SetText(bInfo.label)
    if isDone or isSkipped or isPreview then
        row.pill:SetBackdropColor(0.14, 0.17, 0.22, 0.55)
        row.pill:SetBackdropBorderColor(0.28, 0.33, 0.40, 0.65)
        row.pill.text:SetTextColor(0.54, 0.60, 0.68, 0.9)
    else
        row.pill:SetBackdropColor(bInfo.r * 0.28, bInfo.g * 0.28, bInfo.b * 0.28, 0.85)
        row.pill:SetBackdropBorderColor(bInfo.r, bInfo.g, bInfo.b, 0.78)
        row.pill.text:SetTextColor(math.min(1, bInfo.r + 0.12), math.min(1, bInfo.g + 0.12), math.min(1, bInfo.b + 0.12), 1)
    end
    local pillW = math.max(36, math.min(54, (row.pill.text:GetStringWidth() or 28) + 10))
    row.pill:SetWidth(pillW)

    -- Right-side status / progress chip
    local metaStr = ""
    if isDone then
        metaStr = segState.manual and "|cff64748bMANUAL|r" or "|cff4ade80DONE|r"
    elseif isSkipped then
        metaStr = "|cff64748bSKIP|r"
    elseif isPreview then
        metaStr = "|cff64748b" .. (taskMeta and taskMeta.queueReason or "NEXT") .. "|r"
    elseif segState and segState.missingPrereq then
        metaStr = "|cfffacc15PREREQ!|r"
    elseif segState and segState.lockedLevel then
        metaStr = ("|cfff87171LV %d|r"):format(segState.lockedLevel)
    elseif segState and segState.missingFromLog then
        metaStr = "|cff94a3b8NO QUEST|r"
    elseif segState and segState.badge == "READY" then
        metaStr = showLogChip and "|cff38bdf8LOG|r |cff4ade80READY|r" or "|cff4ade80READY|r"
    elseif segState and segState.progressText then
        metaStr = (showLogChip and "|cff64748bLOG|r " or "") .. "|cff38bdf8" .. segState.progressText .. "|r"
    elseif showLogChip then
        metaStr = "|cff38bdf8LOG|r"
    elseif segState and segState.questLevel and (seg.kind == "ACCEPT" or seg.kind == "TURNIN") then
        local hex = TF:FormatDifficultyHex(segState.difficulty)
        local lowTag = segState.lowEfficiency and "|cfff59e0bLOW XP|r " or ""
        metaStr = lowTag .. ("|c%s[%d]|r"):format(hex, segState.questLevel)
    elseif segState and segState.lowEfficiency then
        metaStr = "|cfff59e0bLOW XP|r"
    end
    T:SetFont(row.meta, 9)
    row.meta:SetText(metaStr)
    local metaW = metaStr ~= "" and ((row.meta:GetStringWidth() or 32) + 10) or 6

    -- Main line text
    local formatted = TF:FormatSegmentText(seg, segState)
    if isDone or isSkipped or isPreview then
        formatted = TF:StripMarkup(formatted)
    end

    local hasCheck = seg.actionable and not isPreview
    local leftOffset = (hasCheck and (6 + 12 + 5) or 6) + pillW + 6
    local textWidth = math.max(80, (width - 8) - leftOffset - metaW - 4)

    row.text:ClearAllPoints()
    row.text:SetPoint("TOPLEFT", row, "TOPLEFT", leftOffset, -3)
    row.text:SetWidth(textWidth)
    T:SetFont(row.text, isNote and 10 or (isActiveCard and 11 or 10))

    if isDone or isSkipped or isPreview then
        row.text:SetTextColor(T.Colors.textDone[1], T.Colors.textDone[2], T.Colors.textDone[3], T.Colors.textDone[4])
    elseif isNote then
        row.text:SetTextColor(T.Colors.textMuted[1], T.Colors.textMuted[2], T.Colors.textMuted[3], 1)
    else
        row.text:SetTextColor(T.Colors.text[1], T.Colors.text[2], T.Colors.text[3], 1)
    end
    row.text:SetText(formatted)

    local textH = math.max(14, math.ceil(row.text:GetStringHeight() or 14))
    local rowH = textH + 7

    -- Optional slim progress bar for multi-count objectives / collect / grind XP
    if not isDone and not isSkipped and not isPreview and segState and segState.req and segState.req > 1 and segState.cur then
        local ratio = RA:Clamp(segState.cur / segState.req, 0, 1)
        row.progBg:ClearAllPoints()
        row.progBg:SetPoint("TOPLEFT", row, "TOPLEFT", leftOffset, -(textH + 5))
        row.progBg:SetWidth(textWidth)
        row.progBg:Show()
        row.progFill:SetWidth(math.max(1, textWidth * ratio))
        row.progFill:SetColorTexture(bInfo.r, bInfo.g, bInfo.b, 0.92)
        row.progFill:Show()
        rowH = rowH + 6
    end

    row:SetHeight(rowH)

    -- Tooltip
    row._tooltipFn = function(tip)
        tip:AddLine(TF:StripMarkup(formatted), 0.93, 0.95, 0.98, true)
        if seg.questId then
            local qName = RA.QuestState:GetQuestName(seg.questId)
            local qLvl = segState and segState.questLevel
            local diff = segState and segState.difficulty or "unknown"
            tip:AddDoubleLine(
                qName or ("Quest #" .. seg.questId),
                qLvl and ("Lv " .. qLvl .. " (" .. diff .. ")") or ("ID " .. seg.questId),
                0.7, 0.85, 0.95, 0.65, 0.72, 0.80
            )
        end
        if isDynamicZone then
            tip:AddLine("Source: Dynamic Zone Auto-Router (QuestieDB)", 0.29, 0.87, 0.50)
        elseif isExtraLog then
            tip:AddLine(isStandalone and "Source: Active Quest Log" or "Source: Active Quest Log (outside current guide window)", 0.22, 0.74, 0.97)
        elseif stepObj.isRouteStop and taskMeta and taskMeta.stepIndex then
            tip:AddLine("Source: RestedXP Step #" .. tostring(taskMeta.stepIndex), 0.58, 0.65, 0.75)
        end
        if isPreview then
            tip:AddLine("Queued preview — unlocks automatically once earlier batch step completes.", 0.65, 0.72, 0.80, true)
        elseif segState and segState.missingPrereq then
            tip:AddLine("Missing prerequisite quest! Right-click to inspect or build a Catch-Up route.", 0.98, 0.80, 0.22, true)
        elseif segState and segState.missingFromLog then
            tip:AddLine("This quest is not currently in your quest log.", 0.65, 0.72, 0.80, true)
        elseif segState and segState.lockedLevel then
            tip:AddLine(("Requires player level %d."):format(segState.lockedLevel), 0.97, 0.44, 0.44, true)
        end
        if segState and segState.xpValue and segState.xpPerMin then
            local xpLine = string.format("Est. value: ~%d XP (~%d XP/min, +%d yd detour)",
                segState.xpValue, segState.xpPerMin, segState.detourYards or 0)
            if segState.lowEfficiency then
                tip:AddLine(xpLine .. " — Low XP outlier", 0.96, 0.62, 0.04, true)
            else
                tip:AddLine(xpLine, 0.65, 0.72, 0.80, true)
            end
        end
        if taskMeta and taskMeta.gtspRelocated then
            tip:AddLine("Camp optimized to overlap route (GTSP)", 0.31, 0.82, 0.77, true)
        end
        local wp = (taskMeta and taskMeta.waypoint) or seg.waypoint or stepObj.primaryWaypoint
        if wp and wp.x and wp.y then
            local zoneName = ""
            if C_Map and C_Map.GetMapInfo then
                local mi = C_Map.GetMapInfo(wp.mapID)
                if mi and mi.name then zoneName = mi.name .. " " end
            end
            tip:AddLine(string.format("%s(%.1f, %.1f)", zoneName, wp.x, wp.y), 0.31, 0.82, 0.77)
        end
        if seg.actionable then
            if isPreview or isSynthetic then
                tip:AddLine("Left-click: focus 3D arrow  •  Right-click: options", 0.48, 0.55, 0.64)
            else
                tip:AddLine("Left-click: toggle check  •  Right-click: options", 0.48, 0.55, 0.64)
            end
        end
    end

    row:SetScript("OnClick", function(_, button)
        if button == "RightButton" then
            OpenSegmentMenu(stepObj, seg, segState, taskMeta)
        elseif button == "LeftButton" and seg.actionable then
            if isPreview or isSynthetic then
                local wp = (taskMeta and taskMeta.waypoint) or seg.waypoint or stepObj.primaryWaypoint
                if wp then RA.SyncEngine:SetFocusWaypoint(wp) end
            elseif not stepObj.isCatchUp then
                RA.SyncEngine:ToggleManualSegment(seg.key)
            end
        end
    end)

    return rowH
end

local function GetRoutePhaseColor(T, phase)
    if phase == "TURNIN" then return T.Colors.green end
    if phase == "ACCEPT" then return T.Colors.gold end
    if phase == "HUB" then return T.Colors.accent end
    if phase == "OBJECTIVE" then return T.Colors.violet end
    if phase == "HUB_UTIL" or phase == "TOWN" then return T.Colors.blue end
    if phase == "QUEUED" then return T.Colors.textDim end
    return T.Colors.cyan
end

local function RenderStepCard(parent, width, yOffset, stepObj, stepState, opts)
    local T = RA.Theme
    local cfg = RA.db.profile.general
    local isActive = opts.isActive == true
    local isSticky = opts.isSticky == true
    local isCatchUp = stepObj.isCatchUp == true
    local isRouteStop = stepObj.isRouteStop == true
    local isPreview = stepObj.isPreview == true

    local card = AcquireCard(parent)
    card:ClearAllPoints()
    card:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, yOffset)
    card:SetWidth(width)

    local phaseCol = isRouteStop and GetRoutePhaseColor(T, stepObj.stopPhase) or nil

    if isCatchUp then
        T:ApplyBackdrop(card, { 0.06, 0.16, 0.13, 0.98 }, T.Colors.green)
        card.stripe:SetColorTexture(T.Colors.green[1], T.Colors.green[2], T.Colors.green[3], 1)
    elseif isSticky then
        T:ApplyBackdrop(card, { 0.11, 0.09, 0.17, 0.92 }, { 0.58, 0.36, 0.88, 0.78 })
        card.stripe:SetColorTexture(T.Colors.violet[1], T.Colors.violet[2], T.Colors.violet[3], 1)
    elseif isPreview then
        T:ApplyBackdrop(card, { 0.055, 0.070, 0.100, 0.72 }, { 0.18, 0.22, 0.30, 0.55 })
        card.stripe:SetColorTexture(T.Colors.textDim[1], T.Colors.textDim[2], T.Colors.textDim[3], 0.55)
    elseif isActive and isRouteStop and phaseCol then
        T:ApplyBackdrop(card, T.Colors.bgCardActive, { phaseCol[1], phaseCol[2], phaseCol[3], 0.88 })
        card.stripe:SetColorTexture(phaseCol[1], phaseCol[2], phaseCol[3], 1)
    elseif isActive then
        T:ApplyBackdrop(card, T.Colors.bgCardActive, T.Colors.borderAccent)
        card.stripe:SetColorTexture(T.Colors.accent[1], T.Colors.accent[2], T.Colors.accent[3], 1)
    elseif isRouteStop and phaseCol then
        T:ApplyBackdrop(card, T.Colors.bgSubtle, T.Colors.borderSoft)
        card.stripe:SetColorTexture(phaseCol[1], phaseCol[2], phaseCol[3], 0.72)
    else
        T:ApplyBackdrop(card, T.Colors.bgSubtle, T.Colors.borderSoft)
        local sc = (stepState and stepState.status == "SKIPPED") and T.Colors.textDim or T.Colors.border
        card.stripe:SetColorTexture(sc[1], sc[2], sc[3], 0.9)
    end

    -- Header line
    T:SetFont(card.stepNum, 10)
    if isCatchUp then
        card.stepNum:SetText("CATCH-UP")
        card.stepNum:SetTextColor(T.Colors.green[1], T.Colors.green[2], T.Colors.green[3], 1)
    elseif isSticky then
        card.stepNum:SetText("ONGOING")
        card.stepNum:SetTextColor(T.Colors.violet[1], T.Colors.violet[2], T.Colors.violet[3], 1)
    elseif isPreview then
        card.stepNum:SetText("~" .. tostring(stepObj.stopOrder))
        card.stepNum:SetTextColor(T.Colors.textDim[1], T.Colors.textDim[2], T.Colors.textDim[3], 0.9)
    elseif isRouteStop then
        card.stepNum:SetText("#" .. tostring(stepObj.stopOrder))
        card.stepNum:SetTextColor(phaseCol[1], phaseCol[2], phaseCol[3], isActive and 1 or 0.88)
    else
        card.stepNum:SetText("#" .. tostring(stepObj.index))
        if isActive then
            card.stepNum:SetTextColor(T.Colors.accent[1], T.Colors.accent[2], T.Colors.accent[3], 1)
        else
            card.stepNum:SetTextColor(T.Colors.textMuted[1], T.Colors.textMuted[2], T.Colors.textMuted[3], 1)
        end
    end

    T:SetFont(card.title, isActive and 11 or 10)
    card.title:SetText(stepObj.title or ("Step " .. tostring(stepObj.index)))
    if isPreview then
        card.title:SetTextColor(T.Colors.textDim[1], T.Colors.textDim[2], T.Colors.textDim[3], 0.95)
    elseif isActive or isCatchUp or isSticky then
        card.title:SetTextColor(T.Colors.text[1], T.Colors.text[2], T.Colors.text[3], 1)
    else
        card.title:SetTextColor(T.Colors.textMuted[1], T.Colors.textMuted[2], T.Colors.textMuted[3], 1)
    end

    -- Right status tag
    T:SetFont(card.tag, 9)
    if isCatchUp then
        card.tag:SetText("PREREQ")
        card.tag:SetTextColor(T.Colors.green[1], T.Colors.green[2], T.Colors.green[3], 1)
    elseif isPreview then
        card.tag:SetText(stepObj.stopLabel or "QUEUED")
        card.tag:SetTextColor(T.Colors.textDim[1], T.Colors.textDim[2], T.Colors.textDim[3], 0.9)
    elseif stepObj.isLoop and isActive then
        card.tag:SetText("LOOP")
        card.tag:SetTextColor(T.Colors.violet[1], T.Colors.violet[2], T.Colors.violet[3], 1)
    elseif isRouteStop then
        if stepObj.distYards then
            card.tag:SetText(RA.TextFormatter:FormatDistance(stepObj.distYards))
            card.tag:SetTextColor(phaseCol[1], phaseCol[2], phaseCol[3], isActive and 0.98 or 0.78)
        else
            card.tag:SetText(stepObj.stopLabel or "")
            card.tag:SetTextColor(phaseCol[1], phaseCol[2], phaseCol[3], 0.85)
        end
    elseif stepState and stepState.status == "DONE" then
        card.tag:SetText("DONE")
        card.tag:SetTextColor(T.Colors.green[1], T.Colors.green[2], T.Colors.green[3], 1)
    elseif stepState and stepState.status == "SKIPPED" then
        card.tag:SetText(stepState.reason == "ORPHAN_TRAVEL" and "SYNCED" or "SKIPPED")
        card.tag:SetTextColor(T.Colors.textDim[1], T.Colors.textDim[2], T.Colors.textDim[3], 1)
    elseif stepState and stepState.totalActionable > 1 then
        card.tag:SetText(string.format("%d/%d", stepState.completedCount, stepState.totalActionable))
        card.tag:SetTextColor(T.Colors.textMuted[1], T.Colors.textMuted[2], T.Colors.textMuted[3], 1)
    else
        card.tag:SetText("")
    end

    if isRouteStop then
        card._tooltipFn = function(tip)
            tip:AddDoubleLine(
                (isPreview and "Queued Stop ~" or "Route Stop #") .. tostring(stepObj.stopOrder),
                stepObj.stopLabel or "",
                phaseCol[1], phaseCol[2], phaseCol[3], 0.65, 0.72, 0.80
            )
            tip:AddLine(stepObj.title or "", 0.94, 0.96, 1.0, true)
            if stepObj.sourceStepIndices and #stepObj.sourceStepIndices > 0 then
                local nums = {}
                for k = 1, math.min(6, #stepObj.sourceStepIndices) do
                    nums[k] = "#" .. tostring(stepObj.sourceStepIndices[k])
                end
                tip:AddLine("From RXP steps: " .. table.concat(nums, ", "), 0.60, 0.68, 0.78)
            end
            if stepObj.hasExtraLog then
                tip:AddLine("Includes quest(s) from your active Quest Log.", 0.22, 0.74, 0.97)
            end
            if stepObj.distYards then
                tip:AddLine("Distance from you: " .. RA.TextFormatter:FormatDistance(stepObj.distYards), 0.31, 0.82, 0.77)
            end
            tip:AddLine("Left-click: focus 3D arrow  •  Right-click: options", 0.48, 0.55, 0.64)
        end
    end

    -- Click card header
    card:SetScript("OnClick", function(_, button)
        if isRouteStop then
            if button == "LeftButton" and stepObj.primaryWaypoint then
                RA.SyncEngine:SetFocusWaypoint(stepObj.primaryWaypoint)
            elseif button == "RightButton" then
                local items = {
                    { text = (isPreview and "Queued Stop ~" or "Stop #") .. tostring(stepObj.stopOrder) .. " — " .. (stepObj.stopLabel or ""), isHeader = true },
                }
                if stepObj.primaryWaypoint then
                    items[#items + 1] = {
                        text = "Focus 3D Arrow Here",
                        color = T.Colors.accent,
                        onClick = function() RA.SyncEngine:SetFocusWaypoint(stepObj.primaryWaypoint) end,
                    }
                end
                if not isPreview then
                    items[#items + 1] = {
                        text = "Defer Stop (Do Later)",
                        color = T.Colors.amber,
                        onClick = function() RA.SyncEngine:DeferRouteStop(stepObj) end,
                    }
                end
                if stepObj.sourceStepIndices and stepObj.sourceStepIndices[1] and stepObj.sourceStepIndices[1] > 0 then
                    local firstIdx = stepObj.sourceStepIndices[1]
                    items[#items + 1] = {
                        text = "Browse RXP Step #" .. tostring(firstIdx),
                        color = T.Colors.cyan,
                        onClick = function()
                            RA.SyncEngine:GoToStep(firstIdx, true)
                            RA:RequestRefresh("CARD_JUMP", true)
                        end,
                    }
                end
                if RA.SyncEngine:IsStandaloneMode() then
                    local alt = RA.SyncEngine:GetStandaloneMode() == "zone" and "questlog" or "zone"
                    items[#items + 1] = {
                        text = alt == "questlog" and "Switch to Quest Log Only" or "Switch to Zone Auto-Router",
                        color = T.Colors.textMuted,
                        onClick = function() RA.SyncEngine:SetGuideSource(alt, true) end,
                    }
                else
                    items[#items + 1] = {
                        text = "Switch to Sequential Order",
                        color = T.Colors.textMuted,
                        onClick = function() RA.SyncEngine:SetRouteMode("sequential") end,
                    }
                end
                T:ShowContextMenu(items)
            end
            return
        end

        if not isActive and not isCatchUp and not isSticky and button == "LeftButton" then
            RA.SyncEngine:GoToStep(stepObj.index, true)
            RA:RequestRefresh("CARD_CLICK", true)
        elseif button == "RightButton" and not isCatchUp then
            RA.Theme:ShowContextMenu({
                { text = "Step #" .. tostring(stepObj.index), isHeader = true },
                {
                    text = "Jump to Step",
                    onClick = function()
                        RA.SyncEngine:GoToStep(stepObj.index, true)
                        RA:RequestRefresh("CARD_JUMP", true)
                    end,
                },
                {
                    text = "Toggle Step Complete",
                    onClick = function()
                        RA.SyncEngine:ToggleManualStepComplete(stepObj.index)
                        RA:RequestRefresh("MANUAL_STEP", true)
                    end,
                },
            })
        end
    end)

    -- Active card shows all lines; batched upcoming route stops show up to 4 lines so multi-quest hubs stay readable
    local innerY = -27
    local shownRows = 0
    local maxRows = isActive and 40 or (isPreview and 2 or (isRouteStop and 4 or (isSticky and 3 or 2)))

    if isCatchUp and stepObj.catchUpForName then
        card.divider:Show()
        local hintSeg = {
            key = stepObj.stepId .. ":hint",
            kind = "NOTE",
            text = "Unlocks |cfffacc15" .. stepObj.catchUpForName .. "|r in your main guide.",
            actionable = false,
        }
        innerY = innerY - RenderSegment(card, width, innerY, stepObj, hintSeg, nil, false, nil)
    end

    for i = 1, #stepObj.segments do
        if shownRows >= maxRows then break end
        local seg = stepObj.segments[i]
        local ss = stepState and stepState.segStates and stepState.segStates[i]
        local tMeta = stepObj.taskMeta and stepObj.taskMeta[i] or nil
        local isDoneOrSkip = ss and (ss.done or ss.skipped)

        local visible = true
        if seg.kind == "NOTE" then
            if not isActive or not cfg.showNotes then visible = false end
        elseif isDoneOrSkip then
            if not isActive or not cfg.showCompletedSegments then visible = false end
        end

        -- Always show at least the segments of a completed/skipped active card when browsing
        if not visible and isActive and stepState and (stepState.status == "DONE" or stepState.status == "SKIPPED") and seg.actionable then
            visible = true
        end

        if visible then
            local h = RenderSegment(card, width, innerY, stepObj, seg, ss, isActive, tMeta)
            innerY = innerY - h - 1
            shownRows = shownRows + 1
        end
    end

    if isRouteStop and not isActive and #stepObj.segments > shownRows then
        local rem = #stepObj.segments - shownRows
        local moreSeg = {
            key = (stepObj.stopKey or "stop") .. ":more",
            kind = "NOTE",
            text = string.format("+%d more %s at this stop", rem, RA.TextFormatter:Plural(rem, "task", "tasks")),
            actionable = false,
        }
        innerY = innerY - RenderSegment(card, width, innerY, stepObj, moreSeg, nil, false, nil)
    end

    if shownRows == 0 then
        card.divider:Hide()
        card:SetHeight(25)
        return 25
    end

    card.divider:Show()
    local totalH = (-innerY) + 5
    card:SetHeight(totalH)
    return totalH
end

function SL:Render(scrollChild, width, minimized)
    usedCards = 0
    usedSegRows = 0

    local guide = RA.SyncEngine:GetActiveGuide()
    local curStep, curState, isCatchUp = RA.SyncEngine:GetCurrentStep()
    local cfg = RA.db.profile.general
    local y = -2
    local gap = 6

    if not guide then
        for i = 1, #cardPool do cardPool[i]:Hide() end
        for i = 1, #segRowPool do segRowPool[i]:Hide() end
        return 40
    end

    if not curStep then
        if guide.isStandalone then
            local sum = RA.SyncEngine:GetRouteSummary()
            local title, body, tagTxt
            if sum and sum.indexing then
                title = "Indexing QuestieDB..."
                body = "Building fast per-zone quest index across frames. Your Quest Log & nearby pickups will appear automatically in a moment."
                tagTxt = "WAIT"
            elseif guide.standaloneMode == "zone" and sum and sum.noQuestDB then
                title = "Quest Log Empty"
                body = "Pick up quests to auto-route them here — or install & enable |cff4ade80QuestieDB|r / |cff4ade80Questie|r to automatically discover and batch all available pickups in every zone."
                tagTxt = "TIP"
            elseif guide.standaloneMode == "zone" then
                title = (sum and sum.zoneName or "Zone") .. " Clear!"
                body = "No remaining eligible quests in this zone. Travel to another zone, adjust level/gray filters in |cff4fd1c5/ra settings → Smart Route|r, or pick a guide via |cff4fd1c5/ra pick|r."
                tagTxt = "CLEAR"
            else
                title = "Quest Log Empty"
                body = "Accept quests in the world and RestedArrow will automatically optimize your arrow & map route across them. Or switch to |cff4ade80Dynamic Zone Auto-Router|r via |cff4fd1c5/ra zone|r."
                tagTxt = "IDLE"
            end
            local infoStep = {
                index = 0,
                stepId = "standalone:status",
                title = title,
                segments = {
                    { key = "sa:info", kind = "NOTE", text = body, actionable = false },
                },
            }
            local card = AcquireCard(scrollChild)
            local T = RA.Theme
            card:ClearAllPoints()
            card:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 0, y)
            card:SetWidth(width)
            T:ApplyBackdrop(card, T.Colors.bgCard, T.Colors.borderAccent)
            card.stripe:SetColorTexture(T.Colors.accent[1], T.Colors.accent[2], T.Colors.accent[3], 1)
            T:SetFont(card.stepNum, 9)
            card.stepNum:SetText(guide.standaloneMode == "zone" and "ZONE" or "LOG")
            card.stepNum:SetTextColor(T.Colors.accent[1], T.Colors.accent[2], T.Colors.accent[3], 1)
            T:SetFont(card.title, 11)
            card.title:SetText(title)
            card.title:SetTextColor(T.Colors.text[1], T.Colors.text[2], T.Colors.text[3], 1)
            T:SetFont(card.tag, 9)
            card.tag:SetText(tagTxt)
            card.tag:SetTextColor(T.Colors.green[1], T.Colors.green[2], T.Colors.green[3], 1)
            card.divider:Show()
            card:SetScript("OnClick", nil)
            local h = RenderSegment(card, width, -27, infoStep, infoStep.segments[1], nil, true, nil)
            local totalH = 27 + h + 8
            card:SetHeight(totalH)
            for i = usedCards + 1, #cardPool do cardPool[i]:Hide() end
            for i = usedSegRows + 1, #segRowPool do segRowPool[i]:Hide() end
            return totalH + 6
        end
        for i = 1, #cardPool do cardPool[i]:Hide() end
        for i = 1, #segRowPool do segRowPool[i]:Hide() end
        return 40
    end

    local smartActive = RA.SyncEngine:IsSmartRouteActive()
    local routedKeys = nil
    if smartActive then
        routedKeys = {}
        local stops = RA.SyncEngine:GetRouteStops()
        for i = 1, #stops do
            for j = 1, #stops[i].segments do
                local sk = stops[i].segments[j].key
                if sk then routedKeys[sk] = true end
            end
        end
    end

    -- 1. Sticky / Ongoing steps strip (skip those already folded into the active Smart Batch route)
    if not minimized then
        local stickies = RA.SyncEngine:GetStickySteps()
        for i = 1, #stickies do
            local stObj = stickies[i].step
            local stState = stickies[i].state
            local alreadyRouted = false
            if routedKeys then
                alreadyRouted = true
                for j = 1, #stObj.segments do
                    local seg = stObj.segments[j]
                    local ss = stState and stState.segStates and stState.segStates[j]
                    if seg.actionable and (not ss or (not ss.done and not ss.skipped)) and not routedKeys[seg.key] then
                        alreadyRouted = false
                        break
                    end
                end
            end
            if not alreadyRouted then
                local h = RenderStepCard(scrollChild, width, y, stObj, stState, { isSticky = true })
                y = y - h - gap
            end
        end
    end

    -- 2. Primary active step (or Stop #1 in Smart Batch mode, or active catch-up step)
    local activeH = RenderStepCard(scrollChild, width, y, curStep, curState, { isActive = true })
    y = y - activeH - gap

    -- 3. Upcoming peek cards (when not minimized)
    if not minimized then
        local maxUpcoming = cfg.showUpcomingCount or 4
        if smartActive then
            local stops = RA.SyncEngine:GetRouteStops()
            local shown = 0
            for i = 2, #stops do
                if shown >= maxUpcoming then break end
                local h = RenderStepCard(scrollChild, width, y, stops[i], stops[i]._state, { isActive = false })
                y = y - h - 5
                shown = shown + 1
            end
            local queued = RA.SyncEngine:GetQueuedStops()
            for i = 1, #queued do
                if shown >= maxUpcoming then break end
                local h = RenderStepCard(scrollChild, width, y, queued[i], queued[i]._state, { isActive = false })
                y = y - h - 5
                shown = shown + 1
            end
        else
            local curIdx = RA.SyncEngine:GetCurrentStepIndex()
            local startIdx = isCatchUp and curIdx or (curIdx + 1)
            local shown = 0
            for sIdx = startIdx, #guide.steps do
                if shown >= maxUpcoming then break end
                local st = guide.steps[sIdx]
                local ss = RA.SyncEngine:GetStepState(sIdx)
                local isSkipped = ss and (ss.status == "SKIPPED" or ss.status == "DONE")
                if not isSkipped or cfg.showSkippedSteps then
                    if not st.hidewindow then
                        local h = RenderStepCard(scrollChild, width, y, st, ss, { isActive = false })
                        y = y - h - 5
                        shown = shown + 1
                    end
                end
            end
        end
    end

    -- Hide unused pooled frames
    for i = usedCards + 1, #cardPool do cardPool[i]:Hide() end
    for i = usedSegRows + 1, #segRowPool do segRowPool[i]:Hide() end

    return math.max(40, -y + 4)
end
