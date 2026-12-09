local _, RA = ...

RA.Automation = {}
local Auto = RA.Automation

local autoFrame

local function ShouldRun()
    local cfg = RA.db and RA.db.profile and RA.db.profile.automation
    if not (cfg and cfg.enabled) then return false end
    if cfg.holdShiftToPause and IsShiftKeyDown and IsShiftKeyDown() then return false end
    return true
end

-- Check if a questId is wanted for ACCEPT or TURNIN on the active step (or catch-up step)
local function GetStepQuestSet(wantKind)
    local step = RA.SyncEngine and RA.SyncEngine:GetCurrentStep()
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

local function SellJunkItems()
    local cfg = RA.db.profile.automation
    if not cfg.autoSellJunk then return end
    local numSlotsFn = (C_Container and C_Container.GetContainerNumSlots) or _G.GetContainerNumSlots
    local itemInfoFn = (C_Container and C_Container.GetContainerItemInfo) or _G.GetContainerItemInfo
    local useItemFn = (C_Container and C_Container.UseContainerItem) or _G.UseContainerItem
    if not (numSlotsFn and itemInfoFn and useItemFn) then return end

    local soldCount = 0
    for bag = 0, 4 do
        local slots = numSlotsFn(bag) or 0
        for slot = 1, slots do
            local info = itemInfoFn(bag, slot)
            local itemId, quality, hasNoValue
            if type(info) == "table" then
                itemId = info.itemID
                quality = info.quality
                hasNoValue = info.hasNoValue
            end
            if itemId and quality == 0 and not hasNoValue then
                local protected = cfg.protectUpcomingItems and RA.SyncEngine:IsItemNeededAhead(itemId)
                if not protected then
                    useItemFn(bag, slot)
                    soldCount = soldCount + 1
                end
            end
        end
    end
    if soldCount > 0 then
        RA:Print(("Sold %d gray junk %s."):format(soldCount, RA.TextFormatter:Plural(soldCount, "item", "items")))
    end
end

local function OnGossipShow()
    if not ShouldRun() then return end
    local cfg = RA.db.profile.automation

    local turnInSet = cfg.autoTurnIn and GetStepQuestSet("TURNIN")
    local acceptSet = cfg.autoAccept and GetStepQuestSet("ACCEPT")

    if C_GossipInfo then
        -- Active (turn-in) quests first
        if turnInSet and C_GossipInfo.GetActiveQuests and C_GossipInfo.SelectActiveQuest then
            for _, q in ipairs(C_GossipInfo.GetActiveQuests() or {}) do
                if q.questID and turnInSet[q.questID] and q.isComplete then
                    C_GossipInfo.SelectActiveQuest(q.questID)
                    return
                end
            end
        end
        -- Available (accept) quests next
        if acceptSet and C_GossipInfo.GetAvailableQuests and C_GossipInfo.SelectAvailableQuest then
            for _, q in ipairs(C_GossipInfo.GetAvailableQuests() or {}) do
                if q.questID and acceptSet[q.questID] then
                    C_GossipInfo.SelectAvailableQuest(q.questID)
                    return
                end
            end
        end

        -- Innkeeper / Taxi gossip for HOME / FLY / FP steps
        local step = RA.SyncEngine:GetCurrentStep()
        if step and C_GossipInfo.GetOptions and C_GossipInfo.SelectOption then
            local wantBinder, wantTaxi = false, false
            for _, seg in ipairs(step.segments) do
                if seg.kind == "HOME" and cfg.autoBindHome then wantBinder = true end
                if (seg.kind == "FLY" or seg.kind == "FP") and cfg.autoTaxiGossip then wantTaxi = true end
            end
            if wantBinder or wantTaxi then
                for _, opt in ipairs(C_GossipInfo.GetOptions() or {}) do
                    if wantBinder and (opt.icon == 132052 or opt.icon == 136458) and opt.gossipOptionID then
                        C_GossipInfo.SelectOption(opt.gossipOptionID)
                        return
                    elseif wantTaxi and opt.icon == 132057 and opt.gossipOptionID then
                        C_GossipInfo.SelectOption(opt.gossipOptionID)
                        return
                    end
                end
            end
        end
    end
end

local function OnQuestGreeting()
    if not ShouldRun() then return end
    local cfg = RA.db.profile.automation
    if cfg.autoTurnIn and _G.GetNumActiveQuests and _G.SelectActiveQuest then
        local turnInSet = GetStepQuestSet("TURNIN")
        if turnInSet then
            for i = 1, _G.GetNumActiveQuests() do
                local qid = _G.GetActiveQuestID and _G.GetActiveQuestID(i)
                local _, isComplete = _G.GetActiveTitle(i)
                if qid and turnInSet[qid] and isComplete then
                    _G.SelectActiveQuest(i)
                    return
                end
            end
        end
    end
    if cfg.autoAccept and _G.GetNumAvailableQuests and _G.SelectAvailableQuest then
        local acceptSet = GetStepQuestSet("ACCEPT")
        if acceptSet then
            for i = 1, _G.GetNumAvailableQuests() do
                local qid = _G.GetAvailableQuestInfo and select(5, _G.GetAvailableQuestInfo(i))
                if qid and acceptSet[qid] then
                    _G.SelectAvailableQuest(i)
                    return
                end
            end
        end
    end
end

local function OnQuestDetail()
    if not ShouldRun() or not RA.db.profile.automation.autoAccept then return end
    local qid = _G.GetQuestID and _G.GetQuestID()
    local acceptSet = GetStepQuestSet("ACCEPT")
    if qid and acceptSet and acceptSet[qid] and _G.AcceptQuest then
        _G.AcceptQuest()
    end
end

local function OnQuestProgress()
    if not ShouldRun() or not RA.db.profile.automation.autoTurnIn then return end
    local qid = _G.GetQuestID and _G.GetQuestID()
    local turnInSet = GetStepQuestSet("TURNIN")
    if qid and turnInSet and turnInSet[qid] and _G.IsQuestCompletable and _G.IsQuestCompletable() then
        _G.CompleteQuest()
    end
end

local function OnQuestComplete()
    if not ShouldRun() or not RA.db.profile.automation.autoTurnIn then return end
    local qid = _G.GetQuestID and _G.GetQuestID()
    local turnInSet = GetStepQuestSet("TURNIN")
    if not (qid and turnInSet and turnInSet[qid]) then return end

    local numChoices = (_G.GetNumQuestChoices and _G.GetNumQuestChoices()) or 0
    if numChoices <= 1 and _G.GetQuestReward then
        _G.GetQuestReward(numChoices == 1 and 1 or 0)
    elseif numChoices > 1 then
        local seg = turnInSet[qid]
        if seg and seg.reward and seg.reward >= 1 and seg.reward <= numChoices and _G.GetQuestReward then
            _G.GetQuestReward(seg.reward)
        end
    end
end

local function OnConfirmBinder()
    if not ShouldRun() or not RA.db.profile.automation.autoBindHome then return end
    local step = RA.SyncEngine:GetCurrentStep()
    if not step then return end
    for _, seg in ipairs(step.segments) do
        if seg.kind == "HOME" then
            if C_PlayerInteractionManager and C_PlayerInteractionManager.ConfirmationInteraction and Enum and Enum.PlayerInteractionType then
                C_PlayerInteractionManager.ConfirmationInteraction(Enum.PlayerInteractionType.Binder)
                C_PlayerInteractionManager.ClearInteraction(Enum.PlayerInteractionType.Binder)
            elseif _G.ConfirmBinder then
                _G.ConfirmBinder()
            end
            if _G.StaticPopup1 and _G.StaticPopup1:IsShown() then
                _G.StaticPopup1:Hide()
            end
            return
        end
    end
end

function Auto:Initialize()
    if autoFrame then return end
    autoFrame = CreateFrame("Frame")
    local evs = {
        "GOSSIP_SHOW",
        "QUEST_GREETING",
        "QUEST_DETAIL",
        "QUEST_PROGRESS",
        "QUEST_COMPLETE",
        "CONFIRM_BINDER",
        "MERCHANT_SHOW",
    }
    for i = 1, #evs do
        pcall(autoFrame.RegisterEvent, autoFrame, evs[i])
    end

    autoFrame:SetScript("OnEvent", function(_, event)
        if event == "GOSSIP_SHOW" then OnGossipShow()
        elseif event == "QUEST_GREETING" then OnQuestGreeting()
        elseif event == "QUEST_DETAIL" then OnQuestDetail()
        elseif event == "QUEST_PROGRESS" then OnQuestProgress()
        elseif event == "QUEST_COMPLETE" then OnQuestComplete()
        elseif event == "CONFIRM_BINDER" then OnConfirmBinder()
        elseif event == "MERCHANT_SHOW" then
            if ShouldRun() then SellJunkItems() end
        end
    end)
end
