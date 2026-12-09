local _, RA = ...

RA.Automation = {}
local Auto = RA.Automation

local autoFrame
local lastFlightAt = 0
local lastNewFPAt = 0
local rewardEvalToken = 0

local REPEATABLE_FREQ = (Enum and Enum.QuestFrequency and Enum.QuestFrequency.Repeatable) or nil

local function GetConfig()
    return RA.db and RA.db.profile and RA.db.profile.automation
end

local function IsPausedByShift(cfg)
    return cfg and cfg.holdShiftToPause and IsShiftKeyDown and IsShiftKeyDown()
end

local function ShouldRun()
    local cfg = GetConfig()
    if not (cfg and cfg.enabled) then return false end
    if IsPausedByShift(cfg) then return false end
    return true
end

local function IsAllScope(cfg)
    return cfg and cfg.questScope == "all"
end

local function IsQuestRepeatable(questId, flagRepeatable, frequency)
    if flagRepeatable == true then return true end
    if REPEATABLE_FREQ and frequency == REPEATABLE_FREQ then return true end
    if questId and questId > 0 then
        if C_QuestLog and C_QuestLog.IsRepeatableQuest then
            local ok, rep = pcall(C_QuestLog.IsRepeatableQuest, questId)
            if ok and rep == true then return true end
        end
        if RA.QuestDBBridge and RA.QuestDBBridge:IsRepeatable(questId) then
            return true
        end
    end
    return false
end

-- Returns (segTableOrNil) when a questId is in the active guide step / Smart Batch hub pool
local function GetStepQuestSet(wantKind)
    if not RA.SyncEngine then return nil end
    if RA.SyncEngine.GetActiveBatchQuestSet then
        return RA.SyncEngine:GetActiveBatchQuestSet(wantKind)
    end
    local step = RA.SyncEngine:GetCurrentStep()
    if not step then return nil end
    local set = {}
    local any = false
    for _, seg in ipairs(step.segments) do
        if seg.kind == wantKind and seg.questId and not RA.SyncEngine:IsQuestSkipped(seg.questId) then
            set[seg.questId] = seg
            any = true
        end
    end
    return any and set or nil
end

local function ShouldHandleQuest(wantKind, questId, questSet, cfg, flagRepeatable, frequency)
    if questId and RA.SyncEngine and RA.SyncEngine:IsQuestSkipped(questId) then
        return false, nil
    end
    local seg = (questId and questSet) and questSet[questId] or nil
    if seg then
        return true, seg
    end
    if IsAllScope(cfg) then
        if cfg.skipRepeatables ~= false and IsQuestRepeatable(questId, flagRepeatable, frequency) then
            return false, nil
        end
        return true, nil
    end
    return false, nil
end

--------------------------------------------------------------------------------
-- Visual UPG / $$$ badges stamped onto Blizzard's quest reward choice buttons
--------------------------------------------------------------------------------

local function GetRewardChoiceButton(index)
    return _G["QuestInfoRewardsFrameQuestInfoItem" .. index] or _G["QuestRewardItem" .. index]
end

local function ClearRewardBadges()
    for i = 1, 10 do
        local btn = GetRewardChoiceButton(i)
        if btn and btn._raRewardBadge then
            btn._raRewardBadge:Hide()
        end
    end
end

local function SetRewardBadge(index, label, bgR, bgG, bgB, txtR, txtG, txtB)
    local btn = GetRewardChoiceButton(index)
    if not btn or (btn.IsForbidden and btn:IsForbidden()) then return end
    local badge = btn._raRewardBadge
    if not badge then
        badge = CreateFrame("Frame", nil, btn, RA:GetBackdropTemplate())
        badge:SetHeight(13)
        badge:SetPoint("TOPLEFT", btn, "TOPLEFT", 1, -1)
        badge:SetFrameLevel((btn:GetFrameLevel() or 1) + 6)
        local fs = badge:CreateFontString(nil, "OVERLAY")
        fs:SetFont((RA.Theme and RA.Theme.FONT) or STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", 8, "OUTLINE")
        fs:SetPoint("CENTER", 0, 0)
        badge.fs = fs
        btn._raRewardBadge = badge
    end
    if RA.Theme and RA.Theme.ApplyBackdrop then
        RA.Theme:ApplyBackdrop(badge, { bgR, bgG, bgB, 0.92 }, { txtR, txtG, txtB, 0.95 })
    end
    badge.fs:SetTextColor(txtR, txtG, txtB, 1)
    badge.fs:SetText(label)
    badge:SetWidth(math.max(26, (badge.fs:GetStringWidth() or 20) + 6))
    badge:Show()
end

local function ApplyRewardBadges(eval, cfg)
    ClearRewardBadges()
    if not (cfg and cfg.highlightRewards ~= false and eval and eval.numChoices and eval.numChoices > 1) then
        return
    end
    local upgIdx = eval.bestUpgrade and eval.bestUpgrade.index
    local venIdx = eval.bestVendor and (eval.bestVendor.vendorValue or 0) > 0 and eval.bestVendor.index
    if upgIdx and venIdx and upgIdx == venIdx then
        SetRewardBadge(upgIdx, "UPG $", 0.06, 0.28, 0.16, 0.29, 0.92, 0.54)
    else
        if upgIdx then
            SetRewardBadge(upgIdx, "UPG", 0.06, 0.28, 0.16, 0.29, 0.92, 0.54)
        end
        if venIdx then
            SetRewardBadge(venIdx, "$$$", 0.30, 0.23, 0.05, 0.98, 0.84, 0.26)
        end
    end
end

--------------------------------------------------------------------------------
-- Auto-sell gray junk items
--------------------------------------------------------------------------------

local function SellJunkItems()
    local cfg = GetConfig()
    if not (cfg and cfg.autoSellJunk) then return end
    local numSlotsFn = (C_Container and C_Container.GetContainerNumSlots) or _G.GetContainerNumSlots
    local itemInfoFn = (C_Container and C_Container.GetContainerItemInfo) or _G.GetContainerItemInfo
    local useItemFn = (C_Container and C_Container.UseContainerItem) or _G.UseContainerItem
    local getInfoFn = (C_Item and C_Item.GetItemInfo) or _G.GetItemInfo
    if not (numSlotsFn and itemInfoFn and useItemFn) then return end

    local numBags = _G.NUM_BAG_SLOTS or 4
    local soldCount = 0
    local totalCopper = 0
    for bag = 0, numBags do
        local slots = RA:SafeNum(numSlotsFn(bag)) or 0
        for slot = 1, slots do
            local info = itemInfoFn(bag, slot)
            local itemId, quality, hasNoValue, stackCount
            if type(info) == "table" then
                itemId = info.itemID
                quality = info.quality
                hasNoValue = info.hasNoValue
                stackCount = RA:SafeNum(info.stackCount) or 1
            end
            if itemId and quality == 0 and not hasNoValue then
                local protected = cfg.protectUpcomingItems and RA.SyncEngine and RA.SyncEngine:IsItemNeededAhead(itemId)
                if not protected then
                    if getInfoFn then
                        local sellPrice = select(11, getInfoFn(itemId))
                        sellPrice = RA:SafeNum(sellPrice) or 0
                        totalCopper = totalCopper + sellPrice * stackCount
                    end
                    useItemFn(bag, slot)
                    soldCount = soldCount + 1
                end
            end
        end
    end
    if soldCount > 0 and cfg.announceActions ~= false then
        local earned = (totalCopper > 0 and RA.RewardAdvisor)
            and (" for " .. RA.RewardAdvisor:FormatCopper(totalCopper))
            or ""
        RA:Print(("Sold %d gray junk %s%s."):format(soldCount, RA.TextFormatter:Plural(soldCount, "item", "items"), earned))
    end
end

--------------------------------------------------------------------------------
-- Auto flight path boarding (TAXIMAP_OPENED)
--------------------------------------------------------------------------------

local function CollectWantedFlightLocations()
    local targets = {}
    local seen = {}
    local function Push(loc)
        if type(loc) == "string" and loc ~= "" then
            local up = loc:gsub("^%s+", ""):gsub("%s+$", ""):upper()
            if up ~= "" and not seen[up] then
                seen[up] = true
                targets[#targets + 1] = up
            end
        end
    end
    if not RA.SyncEngine then return targets end
    local step = RA.SyncEngine:GetCurrentStep()
    if step and step.segments then
        for i = 1, #step.segments do
            local seg = step.segments[i]
            if seg.kind == "FLY" then
                Push(seg.location)
            end
        end
    end
    if RA.SyncEngine:IsSmartRouteActive() then
        local summary = RA.SyncEngine:GetRouteSummary()
        local readyTasks = summary and summary.readyTasks
        if readyTasks then
            for i = 1, #readyTasks do
                local t = readyTasks[i]
                if t.kind == "FLY" and t.seg then
                    Push(t.seg.location)
                end
            end
        end
    end
    return targets
end

local function FindFlightNodeByLocations(targets, numNodes)
    local bestSlot, bestScore, bestName = nil, 0, nil
    for i = 1, numNodes do
        local nodeType = _G.TaxiNodeGetType(i)
        if nodeType == "REACHABLE" then
            local rawName = RA:SafeStr(_G.TaxiNodeName(i))
            if rawName and rawName ~= "" then
                local fullUp = rawName:upper()
                local shortUp = (rawName:match("^([^,]+)") or rawName):gsub("^%s+", ""):gsub("%s+$", ""):upper()
                for tIdx = 1, #targets do
                    local want = targets[tIdx]
                    local score = 0
                    if shortUp == want or fullUp == want then
                        score = 4
                    elseif shortUp:find(want, 1, true) then
                        score = 3
                    elseif want:find(shortUp, 1, true) and #shortUp >= 4 then
                        score = 2
                    elseif fullUp:find(want, 1, true) then
                        score = 1
                    end
                    if score > bestScore then
                        bestScore = score
                        bestSlot = i
                        bestName = rawName
                    end
                end
            end
        end
    end
    return bestSlot, bestName
end

local function FindUnambiguousCrossZoneNode(numNodes)
    if not (RA.SyncEngine and C_Map and C_Map.GetBestMapForUnit and C_Map.GetMapInfo) then
        return nil, nil, 0, nil
    end
    -- Avoid flying away right after discovering a flight point
    if (GetTime() - lastNewFPAt) <= 3.0 or RA.SyncEngine:HasActiveBatchKind("FP") then
        return nil, nil, 0, nil
    end
    local step, state = RA.SyncEngine:GetCurrentStep()
    local wp = step and RA.SyncEngine:GetActiveWaypointForStep(step, state)
    if not (wp and wp.mapID) then
        return nil, nil, 0, nil
    end
    local curMap = RA:SafeNum(C_Map.GetBestMapForUnit("player"))
    if not curMap or curMap == wp.mapID then
        return nil, nil, 0, nil
    end
    if RA.RouteOptimizer then
        local pPos = RA.RouteOptimizer:GetPlayerPosition()
        if pPos then
            if pPos.instance and wp.instance and pPos.instance ~= wp.instance then
                return nil, nil, 0, nil
            end
            local d = RA.RouteOptimizer:DistanceYards(pPos, wp)
            if d and d < 600 then
                return nil, nil, 0, nil
            end
        end
    end
    local mi = C_Map.GetMapInfo(wp.mapID)
    local zoneName = mi and RA:SafeStr(mi.name)
    if not (zoneName and zoneName ~= "") then
        return nil, nil, 0, nil
    end
    local zoneUp = zoneName:upper()

    local matches = {}
    for i = 1, numNodes do
        if _G.TaxiNodeGetType(i) == "REACHABLE" then
            local rawName = RA:SafeStr(_G.TaxiNodeName(i))
            if rawName and rawName ~= "" then
                local suffix = rawName:match(",%s*(.+)$")
                local sufUp = suffix and suffix:gsub("^%s+", ""):gsub("%s+$", ""):upper()
                if sufUp == zoneUp then
                    matches[#matches + 1] = { slot = i, name = rawName }
                end
            end
        end
    end
    if #matches == 1 then
        return matches[1].slot, matches[1].name, 1, zoneName
    end
    return nil, nil, #matches, zoneName
end

local function TryTakeFlight()
    if not ShouldRun() then return end
    local cfg = GetConfig()
    if not (cfg and cfg.autoTakeFlight) then return end
    if _G.TaxiFrame and not _G.TaxiFrame:IsShown() then return end
    if _G.UnitOnTaxi and _G.UnitOnTaxi("player") then return end
    if (GetTime() - lastFlightAt) < 2.0 then return end
    if not (_G.NumTaxiNodes and _G.TaxiNodeName and _G.TaxiNodeGetType and _G.TakeTaxiNode) then return end

    local numNodes = RA:SafeNum(_G.NumTaxiNodes()) or 0
    if numNodes <= 0 then return end

    local slot, nodeName = nil, nil
    local targets = CollectWantedFlightLocations()
    if #targets > 0 then
        slot, nodeName = FindFlightNodeByLocations(targets, numNodes)
    end
    if not slot and cfg.autoFlyCrossZone then
        local matchCount, zoneName
        slot, nodeName, matchCount, zoneName = FindUnambiguousCrossZoneNode(numNodes)
        if not slot and matchCount and matchCount > 1 and cfg.announceActions ~= false then
            RA:Print(("%s has %d reachable flight points — pick your preferred hub manually."):format(zoneName, matchCount))
            return
        end
    end
    if not slot then return end

    local cost = (_G.TaxiNodeCost and RA:SafeNum(_G.TaxiNodeCost(slot))) or 0
    local money = _G.GetMoney and RA:SafeNum(_G.GetMoney()) or nil
    if cost > 0 and money and money < cost then
        if cfg.announceActions ~= false and RA.RewardAdvisor then
            RA:Print(("Cannot auto-fly to %s (need %s)."):format(tostring(nodeName), RA.RewardAdvisor:FormatCopper(cost)))
        end
        return
    end

    lastFlightAt = GetTime()
    if cfg.announceActions ~= false then
        RA:Print(("Flying to |cff4fd1c5%s|r..."):format(tostring(nodeName)))
    end
    _G.TakeTaxiNode(slot)
end

local function OnTaxiMapOpened()
    if not ShouldRun() then return end
    local cfg = GetConfig()
    if not (cfg and cfg.autoTakeFlight) then return end
    if C_Timer and C_Timer.After then
        C_Timer.After(0.15, TryTakeFlight)
    else
        TryTakeFlight()
    end
end

--------------------------------------------------------------------------------
-- Quest gossip, greeting, accept, progress, complete & innkeeper automation
--------------------------------------------------------------------------------

local function OnGossipShow()
    if not ShouldRun() then return end
    local cfg = GetConfig()
    local allMode = IsAllScope(cfg)

    local turnInSet = cfg.autoTurnIn and GetStepQuestSet("TURNIN")
    local acceptSet = cfg.autoAccept and GetStepQuestSet("ACCEPT")

    if C_GossipInfo then
        -- Active (turn-in) quests first
        if cfg.autoTurnIn and (turnInSet or allMode) and C_GossipInfo.GetActiveQuests and C_GossipInfo.SelectActiveQuest then
            for _, q in ipairs(C_GossipInfo.GetActiveQuests() or {}) do
                if q.questID and q.isComplete then
                    local ok = ShouldHandleQuest("TURNIN", q.questID, turnInSet, cfg, q.isRepeatable, q.frequency)
                    if ok then
                        C_GossipInfo.SelectActiveQuest(q.questID)
                        return
                    end
                end
            end
        end
        -- Available (accept) quests next
        if cfg.autoAccept and (acceptSet or allMode) and C_GossipInfo.GetAvailableQuests and C_GossipInfo.SelectAvailableQuest then
            for _, q in ipairs(C_GossipInfo.GetAvailableQuests() or {}) do
                if q.questID then
                    local ok = ShouldHandleQuest("ACCEPT", q.questID, acceptSet, cfg, q.isRepeatable, q.frequency)
                    if ok then
                        C_GossipInfo.SelectAvailableQuest(q.questID)
                        return
                    end
                end
            end
        end

        -- Innkeeper / Taxi gossip options
        if C_GossipInfo.GetOptions and C_GossipInfo.SelectOption then
            local hasHome = RA.SyncEngine and RA.SyncEngine:HasActiveBatchKind("HOME")
            local hasTaxi = RA.SyncEngine and RA.SyncEngine:HasActiveBatchKind("FLY", "FP")
            local wantBinder = cfg.autoBindHome and hasHome
            local wantTaxi = cfg.autoTaxiGossip and (hasTaxi or allMode or cfg.autoFlyCrossZone)
            if wantBinder or wantTaxi then
                for _, opt in ipairs(C_GossipInfo.GetOptions() or {}) do
                    if opt.gossipOptionID then
                        local isBinder = (opt.icon == 132052 or opt.icon == 136458 or opt.type == "binder")
                        local isTaxi = (opt.icon == 132057 or opt.type == "taxi")
                        if wantBinder and isBinder then
                            C_GossipInfo.SelectOption(opt.gossipOptionID)
                            return
                        elseif wantTaxi and isTaxi then
                            C_GossipInfo.SelectOption(opt.gossipOptionID)
                            return
                        end
                    end
                end
            end
        end
    end
end

local function OnQuestGreeting()
    if not ShouldRun() then return end
    local cfg = GetConfig()
    local allMode = IsAllScope(cfg)

    if cfg.autoTurnIn and _G.GetNumActiveQuests and _G.SelectActiveQuest then
        local turnInSet = GetStepQuestSet("TURNIN")
        if turnInSet or allMode then
            for i = 1, _G.GetNumActiveQuests() do
                local qid = _G.GetActiveQuestID and _G.GetActiveQuestID(i)
                local _, isComplete = _G.GetActiveTitle(i)
                if isComplete then
                    local ok = ShouldHandleQuest("TURNIN", qid, turnInSet, cfg, nil, nil)
                    if ok then
                        _G.SelectActiveQuest(i)
                        return
                    end
                end
            end
        end
    end

    if cfg.autoAccept and _G.GetNumAvailableQuests and _G.SelectAvailableQuest then
        local acceptSet = GetStepQuestSet("ACCEPT")
        if acceptSet or allMode then
            for i = 1, _G.GetNumAvailableQuests() do
                local freq, isRep, qid
                if _G.GetAvailableQuestInfo then
                    local _, f, r, _, id = _G.GetAvailableQuestInfo(i)
                    freq, isRep, qid = f, r, id
                end
                local ok = ShouldHandleQuest("ACCEPT", qid, acceptSet, cfg, isRep, freq)
                if ok then
                    _G.SelectAvailableQuest(i)
                    return
                end
            end
        end
    end
end

local function OnQuestDetail()
    if not ShouldRun() then return end
    local cfg = GetConfig()
    if not (cfg and cfg.autoAccept) then return end
    local qid = _G.GetQuestID and _G.GetQuestID()
    local acceptSet = GetStepQuestSet("ACCEPT")
    local ok = ShouldHandleQuest("ACCEPT", qid, acceptSet, cfg, nil, nil)
    if not ok then return end

    if _G.QuestGetAutoAccept and _G.QuestGetAutoAccept() then
        if _G.AcknowledgeAutoAcceptQuest then
            _G.AcknowledgeAutoAcceptQuest()
        end
        if _G.CloseQuest then
            _G.CloseQuest()
        end
    elseif _G.AcceptQuest then
        _G.AcceptQuest()
    end
end

local function OnQuestAcceptConfirm()
    if not ShouldRun() then return end
    local cfg = GetConfig()
    if not (cfg and cfg.autoAccept and cfg.autoAcceptEscort) then return end
    if _G.ConfirmAcceptQuest then
        _G.ConfirmAcceptQuest()
    end
    if _G.StaticPopup_Hide then
        pcall(_G.StaticPopup_Hide, "QUEST_ACCEPT_CONFIRM")
    end
end

local function OnQuestProgress()
    if not ShouldRun() then return end
    local cfg = GetConfig()
    if not (cfg and cfg.autoTurnIn) then return end
    if not (_G.IsQuestCompletable and _G.IsQuestCompletable()) then return end
    local qid = _G.GetQuestID and _G.GetQuestID()
    local turnInSet = GetStepQuestSet("TURNIN")
    local ok = ShouldHandleQuest("TURNIN", qid, turnInSet, cfg, nil, nil)
    if ok and _G.CompleteQuest then
        _G.CompleteQuest()
    end
end

local function ProcessQuestComplete(expectedQid, token, attempt)
    if token ~= rewardEvalToken then return end
    local qid = _G.GetQuestID and _G.GetQuestID()
    if expectedQid and qid and qid ~= expectedQid then return end
    if attempt > 0 and _G.QuestFrame and not _G.QuestFrame:IsShown() then return end

    local cfg = GetConfig()
    if not cfg then return end

    local numChoices = (_G.GetNumQuestChoices and _G.GetNumQuestChoices()) or 0
    local turnInSet = GetStepQuestSet("TURNIN")
    local shouldTurnIn, seg = false, nil
    if ShouldRun() and cfg.autoTurnIn then
        shouldTurnIn, seg = ShouldHandleQuest("TURNIN", qid, turnInSet, cfg, nil, nil)
    end

    if numChoices <= 1 then
        ClearRewardBadges()
        if shouldTurnIn and _G.GetQuestReward then
            _G.GetQuestReward(numChoices == 1 and 1 or 0)
        end
        return
    end

    local wantHighlight = cfg.highlightRewards ~= false
    local rewardMode = cfg.rewardMode or "upgrade_then_vendor"
    if not wantHighlight and not shouldTurnIn then
        return
    end

    if not RA.RewardAdvisor then
        if shouldTurnIn and seg and seg.reward and seg.reward >= 1 and seg.reward <= numChoices and _G.GetQuestReward then
            _G.GetQuestReward(seg.reward)
        end
        return
    end

    local eval = RA.RewardAdvisor:EvaluateQuestChoices({
        rewardMode = rewardMode,
        compareBags = cfg.compareBags ~= false,
        preferGuideReward = cfg.preferGuideReward == true,
        strictArmorType = cfg.strictArmorType == true,
        guideRewardIndex = seg and seg.reward or nil,
        alwaysFindUpgrade = wantHighlight,
    })

    if eval.uncached and attempt < 6 and C_Timer and C_Timer.After then
        C_Timer.After(0.12, function()
            ProcessQuestComplete(expectedQid, token, attempt + 1)
        end)
        return
    end

    ApplyRewardBadges(eval, cfg)

    if shouldTurnIn and eval.pickIndex and _G.GetQuestReward then
        if cfg.announceActions ~= false and eval.pickEntry then
            local itemLabel = eval.pickEntry.link or eval.pickEntry.name or ("choice #" .. tostring(eval.pickIndex))
            if eval.pickReason == "UPGRADE" then
                local scopeTxt = eval.comparedBags and "worn & bag" or "worn"
                local slotTxt = eval.pickEntry.slotLabel or "slot"
                RA:Print(("Picked upgrade %s |cff4ade80(+%.1f vs %s %s)|r."):format(
                    itemLabel, eval.pickEntry.delta or 0, scopeTxt, slotTxt))
            elseif eval.pickReason == "VENDOR" then
                RA:Print(("Picked highest vendor %s (%s)."):format(
                    itemLabel, RA.RewardAdvisor:FormatCopper(eval.pickEntry.vendorValue or 0)))
            elseif eval.pickReason == "GUIDE" then
                RA:Print(("Picked guide reward %s."):format(itemLabel))
            end
        end
        _G.GetQuestReward(eval.pickIndex)
    end
end

local function OnQuestComplete()
    rewardEvalToken = rewardEvalToken + 1
    local qid = _G.GetQuestID and _G.GetQuestID()
    ProcessQuestComplete(qid, rewardEvalToken, 0)
end

local function OnConfirmBinder()
    if not ShouldRun() then return end
    local cfg = GetConfig()
    if not (cfg and cfg.autoBindHome) then return end
    if not IsAllScope(cfg) and not (RA.SyncEngine and RA.SyncEngine:HasActiveBatchKind("HOME")) then return end
    if C_PlayerInteractionManager and C_PlayerInteractionManager.ConfirmationInteraction and Enum and Enum.PlayerInteractionType then
        C_PlayerInteractionManager.ConfirmationInteraction(Enum.PlayerInteractionType.Binder)
        C_PlayerInteractionManager.ClearInteraction(Enum.PlayerInteractionType.Binder)
    elseif _G.ConfirmBinder then
        _G.ConfirmBinder()
    end
    if _G.StaticPopup1 and _G.StaticPopup1:IsShown() then
        _G.StaticPopup1:Hide()
    end
end

function Auto:Initialize()
    if autoFrame then return end
    autoFrame = CreateFrame("Frame")
    local evs = {
        "GOSSIP_SHOW",
        "QUEST_GREETING",
        "QUEST_DETAIL",
        "QUEST_ACCEPT_CONFIRM",
        "QUEST_PROGRESS",
        "QUEST_COMPLETE",
        "QUEST_FINISHED",
        "TAXIMAP_OPENED",
        "CONFIRM_BINDER",
        "MERCHANT_SHOW",
        "UI_INFO_MESSAGE",
    }
    for i = 1, #evs do
        pcall(autoFrame.RegisterEvent, autoFrame, evs[i])
    end

    autoFrame:SetScript("OnEvent", function(_, event, _, arg2)
        if event == "GOSSIP_SHOW" then OnGossipShow()
        elseif event == "QUEST_GREETING" then OnQuestGreeting()
        elseif event == "QUEST_DETAIL" then OnQuestDetail()
        elseif event == "QUEST_ACCEPT_CONFIRM" then OnQuestAcceptConfirm()
        elseif event == "QUEST_PROGRESS" then OnQuestProgress()
        elseif event == "QUEST_COMPLETE" then OnQuestComplete()
        elseif event == "QUEST_FINISHED" then
            rewardEvalToken = rewardEvalToken + 1
            ClearRewardBadges()
        elseif event == "TAXIMAP_OPENED" then OnTaxiMapOpened()
        elseif event == "CONFIRM_BINDER" then OnConfirmBinder()
        elseif event == "MERCHANT_SHOW" then
            if ShouldRun() then SellJunkItems() end
        elseif event == "UI_INFO_MESSAGE" then
            local msg = RA:SafeStr(arg2)
            if msg and _G.ERR_NEWTAXIPATH == msg then
                lastNewFPAt = GetTime()
            end
        end
    end)
end
