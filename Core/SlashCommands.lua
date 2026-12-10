local _, RA = ...

RA.SlashCommands = {}
local SC = RA.SlashCommands

local function PrintHelp()
    RA:Print("Commands (|cff4fd1c5/ra|r or |cff4fd1c5/restedarrow|r):")
    DEFAULT_CHAT_FRAME:AddMessage("  |cfff6e05e/ra|r — Toggle main guide window")
    DEFAULT_CHAT_FRAME:AddMessage("  |cfff6e05e/ra sync|r — Run Smart Sync / refresh active route")
    DEFAULT_CHAT_FRAME:AddMessage("  |cfff6e05e/ra source|r — Switch guide source (|cff94a3b8auto|rxp|zone|questlog|r)")
    DEFAULT_CHAT_FRAME:AddMessage("  |cfff6e05e/ra zone|r / |cfff6e05e/ra questlog|r — Start Dynamic Zone or Quest Log standalone router")
    DEFAULT_CHAT_FRAME:AddMessage("  |cfff6e05e/ra route|r — Toggle Smart Batch vs Sequential routing (|cff94a3b8smart|linear|refresh|r)")
    DEFAULT_CHAT_FRAME:AddMessage("  |cfff6e05e/ra pick|r — Open Smart Guide Picker")
    DEFAULT_CHAT_FRAME:AddMessage("  |cfff6e05e/ra next|r / |cfff6e05e/ra prev|r — Step forward / backward")
    DEFAULT_CHAT_FRAME:AddMessage("  |cfff6e05e/ra low|r — Open Low-Level (gray/green) Quest Skipper")
    DEFAULT_CHAT_FRAME:AddMessage("  |cfff6e05e/ra prereqs|r — Open Missing Prerequisite Auditor")
    DEFAULT_CHAT_FRAME:AddMessage("  |cfff6e05e/ra clearcatchup|r — Clear temporary Catch-Up route")
    DEFAULT_CHAT_FRAME:AddMessage("  |cfff6e05e/ra arrow|r — Toggle directional 3D arrow")
    DEFAULT_CHAT_FRAME:AddMessage("  |cfff6e05e/ra auto|r — Toggle QoL automation (|cff94a3b8on|off|guide|all|upgrade|vendor|manual|flight|r)")
    DEFAULT_CHAT_FRAME:AddMessage("  |cfff6e05e/ra rxp|r — Toggle native RestedXP UI visibility")
    DEFAULT_CHAT_FRAME:AddMessage("  |cfff6e05e/ra settings|r — Open Settings window")
    DEFAULT_CHAT_FRAME:AddMessage("  |cfff6e05e/ra reset|r — Reset progress & skipped quests for current guide")
    DEFAULT_CHAT_FRAME:AddMessage("  |cfff6e05e/ra status|r — Print loaded guide & DB diagnostics")
    DEFAULT_CHAT_FRAME:AddMessage("  |cfff6e05e/ra mapdebug|r — Print World Map overlay layer diagnostics")
end

local function HandleCommand(msg)
    local cmd, arg = tostring(msg or ""):match("^%s*(%S*)%s*(.-)%s*$")
    cmd = cmd:lower()

    if cmd == "" or cmd == "toggle" then
        if RA.MainWindow then RA.MainWindow:Toggle() end
    elseif cmd == "show" then
        if RA.MainWindow then RA.MainWindow:SetVisible(true) end
    elseif cmd == "hide" then
        if RA.MainWindow then RA.MainWindow:SetVisible(false) end
    elseif cmd == "sync" then
        if RA.QuestDBBridge and RA.QuestDBBridge:IsZoneIndexReady() then
            local _, idxTotal = RA.QuestDBBridge:GetZoneIndexProgress()
            if (idxTotal or 0) == 0 then
                RA.QuestDBBridge:ClearCache()
            end
        end
        RA.SyncEngine:SmartSyncCurrentGuide(true)
        RA:RequestRefresh("SLASH_SYNC", true)
    elseif cmd == "source" or cmd == "mode" then
        local sub = arg:lower()
        if sub == "auto" or sub == "rxp" or sub == "zone" or sub == "questlog" then
            RA.SyncEngine:SetGuideSource(sub, true)
        elseif sub == "log" then
            RA.SyncEngine:SetGuideSource("questlog", true)
        else
            RA:Print(("Guide source: |cff4fd1c5%s|r (options: auto, rxp, zone, questlog)"):format(RA.SyncEngine:GetGuideSource()))
        end
    elseif cmd == "zone" or cmd == "autozone" then
        RA.SyncEngine:SetGuideSource("zone", true)
    elseif cmd == "questlog" or cmd == "log" then
        RA.SyncEngine:SetGuideSource("questlog", true)
    elseif cmd == "route" or cmd == "batch" then
        local sub = arg:lower()
        if sub == "smart" or sub == "batch" or sub == "on" then
            RA.SyncEngine:SetRouteMode("smart")
            RA:Print("Routing mode: |cff4fd1c5Smart Batch|r (multi-quest pickup & optimal order).")
        elseif sub == "sequential" or sub == "linear" or sub == "off" then
            RA.SyncEngine:SetRouteMode("sequential")
            RA:Print("Routing mode: |cfff6e05eSequential|r (original RestedXP step order).")
        elseif sub == "refresh" or sub == "recalc" then
            if RA.RouteOptimizer then RA.RouteOptimizer:ResetSession() end
            RA:RequestRefresh("SLASH_ROUTE_REFRESH", true)
            RA:Print("Recalculated optimal multi-quest route.")
        else
            RA.SyncEngine:ToggleRouteMode()
        end
    elseif cmd == "mapdebug" then
        if RA.MapOverlay and RA.MapOverlay.PrintDiagnostics then
            RA.MapOverlay:PrintDiagnostics()
        else
            RA:Print("MapOverlay not initialized.")
        end
    elseif cmd == "pick" or cmd == "picker" or cmd == "guides" then
        if RA.GuidePicker then RA.GuidePicker:Toggle() end
    elseif cmd == "next" then
        RA.SyncEngine:StepNext()
        RA:RequestRefresh("SLASH_NEXT", true)
    elseif cmd == "prev" or cmd == "back" then
        RA.SyncEngine:StepPrev()
        RA:RequestRefresh("SLASH_PREV", true)
    elseif cmd == "step" and tonumber(arg) then
        RA.SyncEngine:GoToStep(tonumber(arg), true)
        RA:RequestRefresh("SLASH_STEP", true)
    elseif cmd == "low" or cmd == "gray" then
        if RA.Prompts then RA.Prompts:CheckLowQuests(true, true) end
    elseif cmd == "prereq" or cmd == "prereqs" or cmd == "audit" then
        if RA.Prompts then RA.Prompts:ShowPrereqAuditor(true) end
    elseif cmd == "clearcatchup" then
        RA.SyncEngine:ClearCatchUpSteps()
        RA:Print("Cleared temporary Catch-Up route.")
    elseif cmd == "arrow" then
        RA.db.profile.arrow.enabled = not RA.db.profile.arrow.enabled
        if RA.GuideArrow then RA.GuideArrow:Refresh() end
        RA:Print("3D Arrow " .. (RA.db.profile.arrow.enabled and "enabled." or "disabled."))
    elseif cmd == "auto" or cmd == "automation" then
        local a = RA.db.profile.automation
        local sub = arg:lower()
        if sub == "" or sub == "toggle" then
            a.enabled = not a.enabled
            RA:Print("QoL Automation " .. (a.enabled and "|cff4ade80enabled|r." or "|cfff87171disabled|r."))
        elseif sub == "on" or sub == "enable" then
            a.enabled = true
            RA:Print("QoL Automation |cff4ade80enabled|r.")
        elseif sub == "off" or sub == "disable" then
            a.enabled = false
            RA:Print("QoL Automation |cfff87171disabled|r.")
        elseif sub == "all" or sub == "guide" then
            a.questScope = sub
            RA:Print("Automation quest scope: |cff4fd1c5" .. (sub == "all" and "All NPC Quests" or "Guide / Batch Only") .. "|r.")
        elseif sub == "upgrade" or sub == "auto" then
            a.rewardMode = "upgrade_then_vendor"
            RA:Print("Reward auto-pick: |cff4ade80Best Upgrade -> Highest Sell Value|r.")
        elseif sub == "upgradeonly" then
            a.rewardMode = "upgrade_only"
            RA:Print("Reward auto-pick: |cff4ade80Upgrade Only (pause if none)|r.")
        elseif sub == "vendor" or sub == "sell" or sub == "gold" then
            a.rewardMode = "vendor"
            RA:Print("Reward auto-pick: |cfff6e05eHighest Vendor Sell Value|r.")
        elseif sub == "manual" then
            a.rewardMode = "manual"
            RA:Print("Reward auto-pick: |cff94a3b8Manual (highlight only)|r.")
        elseif sub == "flight" or sub == "fly" then
            a.autoTakeFlight = not a.autoTakeFlight
            RA:Print("Auto flight path " .. (a.autoTakeFlight and "|cff4ade80enabled|r." or "|cfff87171disabled|r."))
        else
            RA:Print(("Automation: %s | scope=%s | rewards=%s | compareBags=%s | autoFly=%s"):format(
                a.enabled and "ON" or "OFF", tostring(a.questScope), tostring(a.rewardMode),
                tostring(a.compareBags), tostring(a.autoTakeFlight)))
        end
    elseif cmd == "lock" then
        local locked = not RA.db.profile.general.locked
        RA.db.profile.general.locked = locked
        RA.db.profile.arrow.locked = locked
        RA:Print(locked and "Window and arrow locked." or "Window and arrow unlocked.")
    elseif cmd == "rxp" then
        if not RA.RXPAdapter:IsRXPLoaded() then
            RA:Print("RXPGuides is not installed (running in standalone mode).")
        else
            RA.RXPAdapter:ToggleNativeRXP()
        end
    elseif cmd == "settings" or cmd == "config" or cmd == "options" then
        if RA.Settings then RA.Settings:Toggle() end
    elseif cmd == "reset" then
        local gk = RA.SyncEngine:GetActiveGuideKey()
        if arg == "all" then
            RA.SavedVars:ResetCharacterProgress(nil)
            RA:Print("Reset all character progress and skipped quests.")
        elseif gk then
            RA.SavedVars:ResetCharacterProgress(gk)
            RA:Print("Reset progress for current guide.")
        end
        RA.SyncEngine:SmartSyncCurrentGuide(true)
        RA:RequestRefresh("SLASH_RESET", true)
    elseif cmd == "debug" then
        RA.db.profile.general.debug = not RA.db.profile.general.debug
        RA:Print("Debug logging " .. (RA.db.profile.general.debug and "ON" or "OFF"))
    elseif cmd == "status" then
        local g = RA.SyncEngine:GetActiveGuide()
        local done, total, pct = RA.SyncEngine:GetGuideProgressStats()
        local rxpTxt = RA.RXPAdapter:IsRXPLoaded()
            and ("OK (" .. RA.RXPAdapter:GetGuideCount() .. " guides)")
            or "Not installed (standalone)"
        local qdbTxt = RA.QuestDBBridge.GetBackendLabel and RA.QuestDBBridge:GetBackendLabel()
            or (RA.QuestDBBridge:IsAvailable() and "OK" or "Not loaded")
        RA:Print(("v%s | RXPGuides: %s | QuestieDB: %s | Source: %s | Route: %s"):format(
            RA.VERSION,
            rxpTxt,
            qdbTxt,
            RA.SyncEngine:GetGuideSource(),
            RA.SyncEngine:GetRouteMode()
        ))
        if g and g.isStandalone then
            local rSum = RA.SyncEngine:GetRouteSummary()
            local nStops = rSum and rSum.stops and #rSum.stops or 0
            local nQ = rSum and rSum.totalQuests or 0
            local idxNote = (rSum and rSum.indexing) and " | Indexing QuestieDB..." or ""
            local hbdTxt = RA.HBD and (RA.HBD.isBuiltin and "Built-in" or "OK") or "C_Map fallback"
            RA:Print(("Active: %s (%d stops, %d quests, %d%% progress%s) | HBD: %s"):format(
                g.name, nStops, nQ, pct, idxNote, hbdTxt
            ))
        elseif g then
            local audit = RA.SyncEngine:GetActiveAudit()
            local low = RA.SyncEngine:GetLowQuestSummary()
            local rSum = RA.SyncEngine:GetRouteSummary()
            local rInfo = (RA.SyncEngine:IsSmartRouteActive() and rSum)
                and string.format(" | Batch: %d stops (%d quests, %d log)", #rSum.stops, rSum.totalQuests or 0, rSum.extraLogCount or 0)
                or ""
            RA:Print(("Active: %s (Step %d/%d, %d%% done%s) | Gray: %d | Green: %d | Missing prereqs: %d"):format(
                g.name, RA.SyncEngine:GetCurrentStepIndex(), total, pct, rInfo,
                #(low.gray or {}), #(low.green or {}), audit and #audit.missing or 0
            ))
        else
            RA:Print("No active guide loaded. Type /ra pick to choose one.")
        end
        if RA.GuideArrow and RA.GuideArrow.GetStatusSummary then
            RA:Print("Arrow: " .. RA.GuideArrow:GetStatusSummary())
        end
    else
        PrintHelp()
    end
end

function SC:Initialize()
    _G.SLASH_RESTEDARROW1 = "/ra"
    _G.SLASH_RESTEDARROW2 = "/restedarrow"
    _G.SlashCmdList["RESTEDARROW"] = HandleCommand
end
