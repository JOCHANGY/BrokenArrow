local _, RA = ...

RA.TextFormatter = {}
local TF = RA.TextFormatter

-- Soft, high-contrast colors tuned for dark slate backgrounds
local RXP_COLOR_MAP = {
    ["RXP_FRIENDLY_"] = "FF4ADE80", -- crisp emerald for friendly NPCs
    ["RXP_ENEMY_"]    = "FFF87171", -- warm coral-red for hostile mobs
    ["RXP_LOOT_"]     = "FF38BDF8", -- sky cyan for loot/items
    ["RXP_WARN_"]     = "FFFACC15", -- clean gold for warnings
    ["RXP_PICK_"]     = "FFE879F9", -- orchid for world objects/pickups
    ["RXP_BUY_"]      = "FF34D399", -- mint for vendor buys
}

function TF:ReplaceRXPColors(text)
    if type(text) ~= "string" or text == "" then return "" end
    local out = text:gsub("|c(RXP_[A-Z]+_)", function(token)
        local mapped = RXP_COLOR_MAP[token]
        if mapped then
            return "|c" .. mapped
        end
        local rxp = _G.RXP
        if rxp and rxp.guideTextColors and rxp.guideTextColors.default and rxp.guideTextColors.default[token] then
            return "|c" .. rxp.guideTextColors.default[token]
        end
        return "|cFFE2E8F0"
    end)
    -- Clamp oversized inline icons like |Tpath:20|t down to 13px for clean compact rows
    out = out:gsub("(|T[^:|]+):(%d+)|t", function(prefix, sz)
        local n = tonumber(sz)
        if n and n > 14 then
            return prefix .. ":13:13|t"
        elseif n == 0 then
            return prefix .. ":13:13|t"
        end
        return prefix .. ":" .. sz .. "|t"
    end)
    return out
end

function TF:StripMarkup(text)
    if type(text) ~= "string" then return "" end
    local out = text
    out = out:gsub("|T.-|t", "")
    out = out:gsub("|cRXP_[A-Z]+_", "")
    out = out:gsub("|c%x%x%x%x%x%x%x%x", "")
    out = out:gsub("|r", "")
    out = out:gsub("%s+", " ")
    out = out:gsub("^%s+", ""):gsub("%s+$", "")
    return out
end

function TF:Truncate(text, maxChars)
    if type(text) ~= "string" then return "" end
    maxChars = maxChars or 48
    if #text <= maxChars then return text end
    return text:sub(1, maxChars - 3) .. "..."
end

function TF:FormatDistance(yards)
    if not yards then return "" end
    yards = math.floor(yards + 0.5)
    if yards >= 1000 then
        return string.format("%.1fky", yards / 1000)
    end
    return string.format("%d yd", yards)
end

function TF:FormatETA(yards, speedYps)
    if not yards or yards < 10 then return nil end
    if not speedYps or speedYps < 1.5 then return nil end
    local secs = math.floor(yards / speedYps + 0.5)
    if secs < 1 then return nil end
    if secs < 60 then
        return string.format("%ds", secs)
    end
    local mins = math.floor(secs / 60)
    local rem = secs % 60
    if mins >= 60 then
        return string.format("%dh %dm", math.floor(mins / 60), mins % 60)
    end
    return string.format("%d:%02d", mins, rem)
end

function TF:FormatDifficultyHex(diff)
    if diff == "gray" then return "FF94A3B8" end
    if diff == "green" then return "FF4ADE80" end
    if diff == "yellow" then return "FFFACC15" end
    if diff == "orange" then return "FFFB923C" end
    if diff == "red" then return "FFF87171" end
    return "FFCBD5E1"
end

function TF:ResolveQuestPlaceholder(text, questId)
    if type(text) ~= "string" then return "" end
    if questId and text:find("%*quest%*") then
        local qName = RA.QuestState:GetQuestName(questId) or ("Quest #" .. tostring(questId))
        text = text:gsub("%*quest%*", qName)
    end
    return text
end

function TF:ParseLevelRange(guideName)
    if type(guideName) ~= "string" then return nil, nil end
    local lo, hi = guideName:match("(%d+)%s*%-%s*(%d+)")
    lo, hi = tonumber(lo), tonumber(hi)
    if lo and hi and lo >= 1 and lo <= 80 and hi >= lo and hi <= 80 then
        return lo, hi
    end
    local single = guideName:match("^%s*(%d+)%s+")
    single = tonumber(single)
    if single and single >= 1 and single <= 80 then
        return single, single + 2
    end
    return nil, nil
end

function TF:FormatSegmentText(seg, state)
    local raw = seg.text or ""
    if seg.questId then
        raw = self:ResolveQuestPlaceholder(raw, seg.questId)
    end

    if seg.kind == "OBJECTIVE" and seg.questId then
        local qName = RA.QuestState:GetQuestName(seg.questId)
        if raw == "" or raw == " " then
            if state and state.objText and state.objText ~= "" then
                raw = state.objText
            elseif qName then
                raw = "Complete " .. qName
            else
                raw = "Complete Quest #" .. seg.questId
            end
        end
    elseif seg.kind == "ACCEPT" and seg.questId and raw == "" then
        local qName = RA.QuestState:GetQuestName(seg.questId) or ("Quest #" .. seg.questId)
        raw = "Accept " .. qName
    elseif seg.kind == "TURNIN" and seg.questId and raw == "" then
        local qName = RA.QuestState:GetQuestName(seg.questId) or ("Quest #" .. seg.questId)
        raw = "Turn in " .. qName
    elseif seg.kind == "COLLECT" and seg.itemId then
        local itemName = RA:GetItemName(seg.itemId) or seg.itemName or ("Item #" .. seg.itemId)
        if raw == "" then
            raw = string.format("Collect %s", itemName)
        end
    elseif seg.kind == "TRAIN" and seg.spellId and raw == "" then
        local spellName = RA:GetSpellName(seg.spellId) or ("Spell #" .. seg.spellId)
        raw = "Train " .. spellName
    elseif seg.kind == "FLY" and raw == "" then
        raw = "Fly to " .. (seg.location or "destination")
    elseif seg.kind == "FP" and raw == "" then
        raw = "Discover flight path" .. (seg.location and (": " .. seg.location) or "")
    elseif seg.kind == "HOME" and raw == "" then
        raw = "Set Hearthstone" .. (seg.location and (" at " .. seg.location) or "")
    elseif seg.kind == "HEARTH" and raw == "" then
        raw = "Use Hearthstone"
    elseif seg.kind == "VENDOR" and raw == "" then
        raw = "Vendor trash / restock"
    elseif seg.kind == "TRAINER" and raw == "" then
        raw = "Visit your class trainer"
    elseif seg.kind == "TRAVEL" and raw == "" then
        if seg.mapID and C_Map and C_Map.GetMapInfo then
            local mi = C_Map.GetMapInfo(seg.mapID)
            if mi and mi.name and seg.x and seg.y then
                raw = string.format("Go to %s (%.1f, %.1f)", mi.name, seg.x, seg.y)
            else
                raw = "Travel to waypoint"
            end
        else
            raw = "Travel to waypoint"
        end
    end

    return self:ReplaceRXPColors(raw)
end

function TF:Plural(count, singular, plural)
    return count == 1 and singular or plural
end
