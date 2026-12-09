local _, RA = ...

RA.RewardAdvisor = {}
local Advisor = RA.RewardAdvisor

local ITEM_CLASS_WEAPON = (Enum and Enum.ItemClass and Enum.ItemClass.Weapon) or 2
local ITEM_CLASS_ARMOR  = (Enum and Enum.ItemClass and Enum.ItemClass.Armor)  or 4

local EQUIPPED_SLOTS = { 1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18 }

local SINGLE_ARMOR_SLOT = {
    INVTYPE_HEAD     = 1,
    INVTYPE_NECK     = 2,
    INVTYPE_SHOULDER = 3,
    INVTYPE_CHEST    = 5,
    INVTYPE_ROBE     = 5,
    INVTYPE_WAIST    = 6,
    INVTYPE_LEGS     = 7,
    INVTYPE_FEET     = 8,
    INVTYPE_WRIST    = 9,
    INVTYPE_HAND     = 10,
    INVTYPE_CLOAK    = 15,
}

local RANGED_EQUIP_LOCS = {
    INVTYPE_RANGED      = true,
    INVTYPE_RANGEDRIGHT = true,
    INVTYPE_THROWN      = true,
    INVTYPE_RELIC       = true,
}

local WEAPON_EQUIP_LOCS = {
    INVTYPE_WEAPON         = true,
    INVTYPE_2HWEAPON       = true,
    INVTYPE_WEAPONMAINHAND = true,
    INVTYPE_WEAPONOFFHAND  = true,
    INVTYPE_SHIELD         = true,
    INVTYPE_HOLDABLE       = true,
}

-- Weapon subClassID eligibility by class token (Classic / TBC / WoW Forever)
-- 0:1HAxe 1:2HAxe 2:Bow 3:Gun 4:1HMace 5:2HMace 6:Polearm 7:1HSword 8:2HSword
-- 10:Staff 13:Fist 15:Dagger 16:Thrown 18:Crossbow 19:Wand
local CLASS_WEAPONS = {
    WARRIOR     = { [0]=true,[1]=true,[2]=true,[3]=true,[4]=true,[5]=true,[6]=true,[7]=true,[8]=true,[10]=true,[13]=true,[15]=true,[16]=true,[18]=true },
    PALADIN     = { [0]=true,[1]=true,[4]=true,[5]=true,[6]=true,[7]=true,[8]=true },
    HUNTER      = { [0]=true,[1]=true,[2]=true,[3]=true,[6]=true,[7]=true,[8]=true,[10]=true,[13]=true,[15]=true,[18]=true },
    ROGUE       = { [2]=true,[3]=true,[4]=true,[7]=true,[13]=true,[15]=true,[16]=true,[18]=true },
    PRIEST      = { [4]=true,[10]=true,[15]=true,[19]=true },
    DEATHKNIGHT = { [0]=true,[1]=true,[4]=true,[5]=true,[6]=true,[7]=true,[8]=true },
    SHAMAN      = { [0]=true,[1]=true,[4]=true,[5]=true,[10]=true,[13]=true,[15]=true },
    MAGE        = { [7]=true,[10]=true,[15]=true,[19]=true },
    WARLOCK     = { [7]=true,[10]=true,[15]=true,[19]=true },
    MONK        = { [0]=true,[4]=true,[6]=true,[7]=true,[10]=true,[13]=true },
    DRUID       = { [4]=true,[5]=true,[6]=true,[10]=true,[13]=true,[15]=true },
}

-- Armor subClassID: 0:Misc 1:Cloth 2:Leather 3:Mail 4:Plate 6:Shield 7:Libram 8:Idol 9:Totem 10:Sigil
local CLASS_SHIELD = { WARRIOR = true, PALADIN = true, SHAMAN = true }
local CLASS_RELIC = { PALADIN = 7, DRUID = 8, SHAMAN = 9, DEATHKNIGHT = 10 }
local PHYSICAL_NO_CLOTH = { WARRIOR = true, ROGUE = true, HUNTER = true, DEATHKNIGHT = true, MONK = true }

-- Stat weight profiles keyed by "<CLASS>" (default leveling) and "<CLASS>_<TAB>" (talent specialization)
local STAT_WEIGHTS = {
    WARRIOR = {
        meleeDps = 9.5, rangedDps = 0.4, wandDps = 0, armor = 0.08,
        ITEM_MOD_STRENGTH_SHORT = 2.6, ITEM_MOD_AGILITY_SHORT = 1.6, ITEM_MOD_STAMINA_SHORT = 1.9,
        ITEM_MOD_SPIRIT_SHORT = 0.35, ITEM_MOD_INTELLECT_SHORT = 0,
        ITEM_MOD_ATTACK_POWER_SHORT = 1.15, ITEM_MOD_CRIT_RATING_SHORT = 1.8, ITEM_MOD_HIT_RATING_SHORT = 2.0,
        ITEM_MOD_HASTE_RATING_SHORT = 1.2, ITEM_MOD_ARMOR_PENETRATION_RATING_SHORT = 1.4,
        ITEM_MOD_DEFENSE_SKILL_RATING_SHORT = 0.6, ITEM_MOD_DODGE_RATING_SHORT = 0.6,
        ITEM_MOD_PARRY_RATING_SHORT = 0.6, ITEM_MOD_BLOCK_VALUE_SHORT = 0.35,
    },
    WARRIOR_3 = { -- Protection
        meleeDps = 7.0, rangedDps = 0.3, wandDps = 0, armor = 0.16,
        ITEM_MOD_STRENGTH_SHORT = 2.0, ITEM_MOD_AGILITY_SHORT = 1.5, ITEM_MOD_STAMINA_SHORT = 2.8,
        ITEM_MOD_ATTACK_POWER_SHORT = 0.9, ITEM_MOD_HIT_RATING_SHORT = 1.8, ITEM_MOD_CRIT_RATING_SHORT = 1.2,
        ITEM_MOD_DEFENSE_SKILL_RATING_SHORT = 2.1, ITEM_MOD_DODGE_RATING_SHORT = 1.7,
        ITEM_MOD_PARRY_RATING_SHORT = 1.7, ITEM_MOD_BLOCK_RATING_SHORT = 1.2, ITEM_MOD_BLOCK_VALUE_SHORT = 0.9,
    },
    PALADIN = {
        meleeDps = 8.5, rangedDps = 0, wandDps = 0, armor = 0.09,
        ITEM_MOD_STRENGTH_SHORT = 2.5, ITEM_MOD_AGILITY_SHORT = 1.3, ITEM_MOD_STAMINA_SHORT = 1.9,
        ITEM_MOD_INTELLECT_SHORT = 1.0, ITEM_MOD_SPIRIT_SHORT = 0.45,
        ITEM_MOD_ATTACK_POWER_SHORT = 1.1, ITEM_MOD_SPELL_POWER_SHORT = 0.9,
        ITEM_MOD_SPELL_DAMAGE_DONE_SHORT = 0.9, ITEM_MOD_HOLY_DAMAGE_DONE_SHORT = 0.85,
        ITEM_MOD_CRIT_RATING_SHORT = 1.7, ITEM_MOD_HIT_RATING_SHORT = 1.9, ITEM_MOD_POWER_REGEN0_SHORT = 0.8,
    },
    PALADIN_1 = { -- Holy
        meleeDps = 0.4, rangedDps = 0, wandDps = 0, armor = 0.06, isCaster = true,
        ITEM_MOD_INTELLECT_SHORT = 2.6, ITEM_MOD_STAMINA_SHORT = 1.6, ITEM_MOD_SPIRIT_SHORT = 1.1,
        ITEM_MOD_SPELL_HEALING_DONE_SHORT = 2.2, ITEM_MOD_SPELL_POWER_SHORT = 2.1,
        ITEM_MOD_SPELL_DAMAGE_DONE_SHORT = 1.3, ITEM_MOD_HOLY_DAMAGE_DONE_SHORT = 1.4,
        ITEM_MOD_CRIT_SPELL_RATING_SHORT = 1.8, ITEM_MOD_CRIT_RATING_SHORT = 1.4, ITEM_MOD_POWER_REGEN0_SHORT = 2.2,
    },
    PALADIN_2 = { -- Protection
        meleeDps = 6.2, rangedDps = 0, wandDps = 0, armor = 0.16,
        ITEM_MOD_STAMINA_SHORT = 2.7, ITEM_MOD_STRENGTH_SHORT = 1.8, ITEM_MOD_INTELLECT_SHORT = 1.3,
        ITEM_MOD_AGILITY_SHORT = 1.2, ITEM_MOD_SPELL_POWER_SHORT = 1.4, ITEM_MOD_SPELL_DAMAGE_DONE_SHORT = 1.4,
        ITEM_MOD_DEFENSE_SKILL_RATING_SHORT = 2.0, ITEM_MOD_DODGE_RATING_SHORT = 1.6,
        ITEM_MOD_PARRY_RATING_SHORT = 1.6, ITEM_MOD_BLOCK_RATING_SHORT = 1.4, ITEM_MOD_BLOCK_VALUE_SHORT = 1.0,
    },
    HUNTER = {
        meleeDps = 1.0, rangedDps = 10.0, wandDps = 0, armor = 0.05,
        ITEM_MOD_AGILITY_SHORT = 2.8, ITEM_MOD_STAMINA_SHORT = 1.5, ITEM_MOD_INTELLECT_SHORT = 1.1,
        ITEM_MOD_SPIRIT_SHORT = 0.5, ITEM_MOD_STRENGTH_SHORT = 0.4,
        ITEM_MOD_RANGED_ATTACK_POWER_SHORT = 1.3, ITEM_MOD_ATTACK_POWER_SHORT = 1.15,
        ITEM_MOD_CRIT_RATING_SHORT = 1.9, ITEM_MOD_HIT_RATING_SHORT = 2.0, ITEM_MOD_HASTE_RATING_SHORT = 1.3,
    },
    ROGUE = {
        meleeDps = 9.5, rangedDps = 0.4, wandDps = 0, armor = 0.05,
        ITEM_MOD_AGILITY_SHORT = 2.8, ITEM_MOD_STRENGTH_SHORT = 1.6, ITEM_MOD_STAMINA_SHORT = 1.6,
        ITEM_MOD_SPIRIT_SHORT = 0.2, ITEM_MOD_INTELLECT_SHORT = 0,
        ITEM_MOD_ATTACK_POWER_SHORT = 1.25, ITEM_MOD_CRIT_RATING_SHORT = 1.9, ITEM_MOD_HIT_RATING_SHORT = 2.1,
        ITEM_MOD_HASTE_RATING_SHORT = 1.3, ITEM_MOD_ARMOR_PENETRATION_RATING_SHORT = 1.4,
    },
    PRIEST = {
        meleeDps = 0.1, rangedDps = 0, wandDps = 3.2, armor = 0.04, isCaster = true,
        ITEM_MOD_SPIRIT_SHORT = 2.3, ITEM_MOD_INTELLECT_SHORT = 2.2, ITEM_MOD_STAMINA_SHORT = 1.5,
        ITEM_MOD_SPELL_POWER_SHORT = 2.3, ITEM_MOD_SPELL_DAMAGE_DONE_SHORT = 2.2,
        ITEM_MOD_SHADOW_DAMAGE_DONE_SHORT = 2.0, ITEM_MOD_HOLY_DAMAGE_DONE_SHORT = 1.3,
        ITEM_MOD_SPELL_HEALING_DONE_SHORT = 1.1, ITEM_MOD_POWER_REGEN0_SHORT = 2.0,
        ITEM_MOD_CRIT_SPELL_RATING_SHORT = 1.4, ITEM_MOD_HIT_SPELL_RATING_SHORT = 1.6,
    },
    PRIEST_2 = { -- Holy
        meleeDps = 0.1, rangedDps = 0, wandDps = 2.6, armor = 0.04, isCaster = true,
        ITEM_MOD_SPIRIT_SHORT = 2.4, ITEM_MOD_INTELLECT_SHORT = 2.3, ITEM_MOD_STAMINA_SHORT = 1.5,
        ITEM_MOD_SPELL_HEALING_DONE_SHORT = 2.3, ITEM_MOD_SPELL_POWER_SHORT = 2.2,
        ITEM_MOD_SPELL_DAMAGE_DONE_SHORT = 1.4, ITEM_MOD_HOLY_DAMAGE_DONE_SHORT = 1.6,
        ITEM_MOD_POWER_REGEN0_SHORT = 2.2, ITEM_MOD_CRIT_SPELL_RATING_SHORT = 1.5,
    },
    SHAMAN = {
        meleeDps = 8.0, rangedDps = 0, wandDps = 0, armor = 0.07,
        ITEM_MOD_STRENGTH_SHORT = 2.3, ITEM_MOD_AGILITY_SHORT = 1.8, ITEM_MOD_STAMINA_SHORT = 1.8,
        ITEM_MOD_INTELLECT_SHORT = 1.4, ITEM_MOD_SPIRIT_SHORT = 0.6,
        ITEM_MOD_ATTACK_POWER_SHORT = 1.1, ITEM_MOD_SPELL_POWER_SHORT = 1.1,
        ITEM_MOD_SPELL_DAMAGE_DONE_SHORT = 1.0, ITEM_MOD_CRIT_RATING_SHORT = 1.6, ITEM_MOD_HIT_RATING_SHORT = 1.8,
    },
    SHAMAN_1 = { -- Elemental
        meleeDps = 0.3, rangedDps = 0, wandDps = 0, armor = 0.05, isCaster = true,
        ITEM_MOD_INTELLECT_SHORT = 2.5, ITEM_MOD_STAMINA_SHORT = 1.6, ITEM_MOD_SPIRIT_SHORT = 1.0,
        ITEM_MOD_SPELL_POWER_SHORT = 2.4, ITEM_MOD_SPELL_DAMAGE_DONE_SHORT = 2.4,
        ITEM_MOD_NATURE_DAMAGE_DONE_SHORT = 2.1, ITEM_MOD_FIRE_DAMAGE_DONE_SHORT = 1.4,
        ITEM_MOD_CRIT_SPELL_RATING_SHORT = 1.9, ITEM_MOD_HIT_SPELL_RATING_SHORT = 1.9, ITEM_MOD_POWER_REGEN0_SHORT = 1.7,
    },
    SHAMAN_3 = { -- Restoration
        meleeDps = 0.2, rangedDps = 0, wandDps = 0, armor = 0.05, isCaster = true,
        ITEM_MOD_INTELLECT_SHORT = 2.4, ITEM_MOD_STAMINA_SHORT = 1.6, ITEM_MOD_SPIRIT_SHORT = 1.4,
        ITEM_MOD_SPELL_HEALING_DONE_SHORT = 2.3, ITEM_MOD_SPELL_POWER_SHORT = 2.2,
        ITEM_MOD_POWER_REGEN0_SHORT = 2.4, ITEM_MOD_CRIT_SPELL_RATING_SHORT = 1.5,
    },
    MAGE = {
        meleeDps = 0.1, rangedDps = 0, wandDps = 2.6, armor = 0.04, isCaster = true,
        ITEM_MOD_INTELLECT_SHORT = 2.6, ITEM_MOD_STAMINA_SHORT = 1.5, ITEM_MOD_SPIRIT_SHORT = 1.5,
        ITEM_MOD_SPELL_POWER_SHORT = 2.4, ITEM_MOD_SPELL_DAMAGE_DONE_SHORT = 2.4,
        ITEM_MOD_FROST_DAMAGE_DONE_SHORT = 2.0, ITEM_MOD_FIRE_DAMAGE_DONE_SHORT = 1.8,
        ITEM_MOD_ARCANE_DAMAGE_DONE_SHORT = 1.4, ITEM_MOD_CRIT_SPELL_RATING_SHORT = 1.7,
        ITEM_MOD_HIT_SPELL_RATING_SHORT = 1.9, ITEM_MOD_POWER_REGEN0_SHORT = 1.2,
    },
    WARLOCK = {
        meleeDps = 0.1, rangedDps = 0, wandDps = 2.6, armor = 0.04, isCaster = true,
        ITEM_MOD_STAMINA_SHORT = 2.2, ITEM_MOD_INTELLECT_SHORT = 2.1, ITEM_MOD_SPIRIT_SHORT = 1.1,
        ITEM_MOD_SPELL_POWER_SHORT = 2.5, ITEM_MOD_SPELL_DAMAGE_DONE_SHORT = 2.5,
        ITEM_MOD_SHADOW_DAMAGE_DONE_SHORT = 2.2, ITEM_MOD_FIRE_DAMAGE_DONE_SHORT = 1.6,
        ITEM_MOD_CRIT_SPELL_RATING_SHORT = 1.5, ITEM_MOD_HIT_SPELL_RATING_SHORT = 1.8, ITEM_MOD_POWER_REGEN0_SHORT = 1.0,
    },
    DRUID = {
        meleeDps = 1.6, rangedDps = 0, wandDps = 0, armor = 0.07,
        ITEM_MOD_AGILITY_SHORT = 2.4, ITEM_MOD_STRENGTH_SHORT = 2.3, ITEM_MOD_STAMINA_SHORT = 1.9,
        ITEM_MOD_INTELLECT_SHORT = 1.0, ITEM_MOD_SPIRIT_SHORT = 0.9,
        ITEM_MOD_FERAL_ATTACK_POWER_SHORT = 1.2, ITEM_MOD_ATTACK_POWER_SHORT = 1.15,
        ITEM_MOD_CRIT_RATING_SHORT = 1.7, ITEM_MOD_HIT_RATING_SHORT = 1.8,
    },
    DRUID_1 = { -- Balance
        meleeDps = 0.2, rangedDps = 0, wandDps = 0, armor = 0.05, isCaster = true,
        ITEM_MOD_INTELLECT_SHORT = 2.5, ITEM_MOD_STAMINA_SHORT = 1.6, ITEM_MOD_SPIRIT_SHORT = 1.5,
        ITEM_MOD_SPELL_POWER_SHORT = 2.4, ITEM_MOD_SPELL_DAMAGE_DONE_SHORT = 2.4,
        ITEM_MOD_NATURE_DAMAGE_DONE_SHORT = 2.0, ITEM_MOD_ARCANE_DAMAGE_DONE_SHORT = 2.0,
        ITEM_MOD_CRIT_SPELL_RATING_SHORT = 1.7, ITEM_MOD_HIT_SPELL_RATING_SHORT = 1.8,
    },
    DRUID_3 = { -- Restoration
        meleeDps = 0.2, rangedDps = 0, wandDps = 0, armor = 0.05, isCaster = true,
        ITEM_MOD_SPIRIT_SHORT = 2.3, ITEM_MOD_INTELLECT_SHORT = 2.3, ITEM_MOD_STAMINA_SHORT = 1.6,
        ITEM_MOD_SPELL_HEALING_DONE_SHORT = 2.3, ITEM_MOD_SPELL_POWER_SHORT = 2.2,
        ITEM_MOD_POWER_REGEN0_SHORT = 2.1, ITEM_MOD_CRIT_SPELL_RATING_SHORT = 1.4,
    },
    DEATHKNIGHT = {
        meleeDps = 9.5, rangedDps = 0, wandDps = 0, armor = 0.10,
        ITEM_MOD_STRENGTH_SHORT = 2.8, ITEM_MOD_STAMINA_SHORT = 2.1, ITEM_MOD_AGILITY_SHORT = 1.0,
        ITEM_MOD_ATTACK_POWER_SHORT = 1.2, ITEM_MOD_CRIT_RATING_SHORT = 1.7, ITEM_MOD_HIT_RATING_SHORT = 2.0,
        ITEM_MOD_HASTE_RATING_SHORT = 1.4,
    },
    MONK = {
        meleeDps = 9.0, rangedDps = 0, wandDps = 0, armor = 0.06,
        ITEM_MOD_AGILITY_SHORT = 2.7, ITEM_MOD_STAMINA_SHORT = 1.8, ITEM_MOD_STRENGTH_SHORT = 0.6,
        ITEM_MOD_ATTACK_POWER_SHORT = 1.2, ITEM_MOD_CRIT_RATING_SHORT = 1.7, ITEM_MOD_HIT_RATING_SHORT = 1.9,
        ITEM_MOD_HASTE_RATING_SHORT = 1.5,
    },
}

local FALLBACK_WEIGHTS = {
    meleeDps = 5.0, rangedDps = 2.0, wandDps = 1.0, armor = 0.06,
    ITEM_MOD_STRENGTH_SHORT = 1.5, ITEM_MOD_AGILITY_SHORT = 1.5, ITEM_MOD_STAMINA_SHORT = 1.8,
    ITEM_MOD_INTELLECT_SHORT = 1.5, ITEM_MOD_SPIRIT_SHORT = 1.0,
    ITEM_MOD_ATTACK_POWER_SHORT = 0.9, ITEM_MOD_SPELL_POWER_SHORT = 1.4,
    ITEM_MOD_SPELL_DAMAGE_DONE_SHORT = 1.4, ITEM_MOD_SPELL_HEALING_DONE_SHORT = 1.2,
}

--------------------------------------------------------------------------------
-- Formatting & safe item API wrappers
--------------------------------------------------------------------------------

function Advisor:FormatCopper(copper)
    copper = math.max(0, math.floor(tonumber(copper) or 0))
    local g = math.floor(copper / 10000)
    local s = math.floor((copper % 10000) / 100)
    local c = copper % 100
    if g > 0 then
        return string.format("|cffffd700%dg|r |cffc7c7cf%ds|r |cffeda55f%dc|r", g, s, c)
    elseif s > 0 then
        return string.format("|cffc7c7cf%ds|r |cffeda55f%dc|r", s, c)
    end
    return string.format("|cffeda55f%dc|r", c)
end

local function GetItemInfoSafe(linkOrId)
    if not linkOrId then return nil end
    local fn = (C_Item and C_Item.GetItemInfo) or _G.GetItemInfo
    if not fn then return nil end
    local name, link, quality, iLevel, reqLevel, _, _, _, equipLoc, _, sellPrice, classID, subClassID = fn(linkOrId)
    if not name then return nil end
    return {
        name = name,
        link = link or linkOrId,
        quality = RA:SafeNum(quality) or 0,
        itemLevel = RA:SafeNum(iLevel) or 0,
        reqLevel = RA:SafeNum(reqLevel) or 0,
        equipLoc = RA:SafeStr(equipLoc) or "",
        sellPrice = RA:SafeNum(sellPrice) or 0,
        classID = RA:SafeNum(classID) or 0,
        subClassID = RA:SafeNum(subClassID) or 0,
    }
end

local function RequestItemLoad(linkOrId)
    local id = type(linkOrId) == "number" and linkOrId
        or (type(linkOrId) == "string" and tonumber(linkOrId:match("item:(%d+)")))
    if id and C_Item and C_Item.RequestLoadItemDataByID then
        pcall(C_Item.RequestLoadItemDataByID, id)
    end
end

local function GetItemStatsSafe(link)
    if not link then return nil end
    local fn = (C_Item and C_Item.GetItemStats) or _G.GetItemStats
    if not fn then return nil end
    local ok, stats = pcall(fn, link)
    if ok and type(stats) == "table" then
        return stats
    end
    return nil
end

local scanTip
local function EnsureScanTooltip()
    if scanTip then return scanTip end
    scanTip = CreateFrame("GameTooltip", "RestedArrowRewardScanTooltip", nil, "GameTooltipTemplate")
    scanTip:SetOwner(WorldFrame, "ANCHOR_NONE")
    return scanTip
end

local function PassesClassTooltipRestriction(link, localizedClass)
    if not (link and localizedClass and _G.ITEM_CLASSES_ALLOWED) then return true end
    local prefix = _G.ITEM_CLASSES_ALLOWED:gsub("%%s", "")
    if prefix == "" then return true end
    local tip = EnsureScanTooltip()
    tip:ClearLines()
    local ok = pcall(tip.SetHyperlink, tip, link)
    if not ok then return true end
    local n = tip:NumLines() or 0
    for i = 2, math.min(n, 25) do
        local fs = _G["RestedArrowRewardScanTooltipTextLeft" .. i]
        local txt = fs and RA:SafeStr(fs:GetText())
        if txt and txt:find(prefix, 1, true) then
            return txt:find(localizedClass, 1, true) ~= nil
        end
    end
    return true
end

local function ParseBagSlotCapacity(link)
    if not link then return nil end
    local tip = EnsureScanTooltip()
    tip:ClearLines()
    if not pcall(tip.SetHyperlink, tip, link) then return nil end
    local n = tip:NumLines() or 0
    for i = 2, math.min(n, 8) do
        local fs = _G["RestedArrowRewardScanTooltipTextLeft" .. i]
        local txt = fs and RA:SafeStr(fs:GetText())
        if txt then
            local slots = txt:match("(%d+)%s+[Ss]lot")
            if slots then
                return tonumber(slots)
            end
        end
    end
    return nil
end

--------------------------------------------------------------------------------
-- Player profile (class, dominant talent tree, proficiency, dual-wield)
--------------------------------------------------------------------------------

local function GetDominantTalentTab()
    if not (_G.GetNumTalentTabs and _G.GetTalentTabInfo) then return nil end
    local okN, numTabs = pcall(_G.GetNumTalentTabs)
    if not okN or type(numTabs) ~= "number" or numTabs <= 0 then return nil end
    local bestTab, bestPts = nil, 4 -- require at least 5 spent points before specializing
    for t = 1, numTabs do
        local ok, a, b, c, d, e = pcall(_G.GetTalentTabInfo, t)
        if ok then
            -- Classic Era returns (name, texture, pointsSpent, ...); Cata/later returns (id, name, desc, icon, pointsSpent, ...)
            local pts = (type(c) == "number" and c) or (type(e) == "number" and e) or 0
            if pts > bestPts then
                bestPts = pts
                bestTab = t
            end
        end
    end
    return bestTab
end

function Advisor:GetPlayerProfile(strictArmorType)
    local localizedClass, classToken
    if UnitClass then
        localizedClass, classToken = UnitClass("player")
    end
    local level = (UnitLevel and UnitLevel("player")) or 1
    local tab = GetDominantTalentTab()
    local weights = (classToken and tab and STAT_WEIGHTS[classToken .. "_" .. tostring(tab)])
        or (classToken and STAT_WEIGHTS[classToken])
        or FALLBACK_WEIGHTS

    local canPlate = (classToken == "DEATHKNIGHT")
        or ((classToken == "WARRIOR" or classToken == "PALADIN") and (level >= 40 or RA:IsSpellKnown(750)))
    local canMail = (classToken == "WARRIOR" or classToken == "PALADIN" or classToken == "DEATHKNIGHT")
        or ((classToken == "HUNTER" or classToken == "SHAMAN") and (level >= 40 or RA:IsSpellKnown(8737)))

    local primaryArmor = 1
    if canPlate then
        primaryArmor = 4
    elseif canMail then
        primaryArmor = 3
    elseif classToken == "ROGUE" or classToken == "DRUID" or classToken == "MONK" or classToken == "HUNTER" or classToken == "SHAMAN" then
        primaryArmor = 2
    end

    local canDualWield = RA:IsSpellKnown(674) or RA:IsSpellKnown(30798) or (classToken == "MONK") or (classToken == "DEATHKNIGHT")

    return {
        localizedClass = localizedClass,
        classToken = classToken,
        level = level,
        weights = weights,
        canPlate = canPlate,
        canMail = canMail,
        primaryArmor = primaryArmor,
        canDualWield = canDualWield,
        strictArmorType = strictArmorType == true,
    }
end

function Advisor:IsEquippableByProfile(info, profile, allowLowerArmor)
    if not (info and profile and info.equipLoc ~= "") then return false end
    local loc = info.equipLoc
    if loc == "INVTYPE_BODY" or loc == "INVTYPE_TABARD" or loc == "INVTYPE_NON_EQUIP"
        or loc == "INVTYPE_NON_EQUIP_IGNORE" or loc == "INVTYPE_AMMO" or loc == "INVTYPE_QUIVER" then
        return false
    end
    if loc == "INVTYPE_BAG" then
        return true
    end

    local cls = profile.classToken
    local cID, sID = info.classID, info.subClassID

    if cID == ITEM_CLASS_WEAPON then
        if sID == 20 or sID == 14 then return false end -- fishing poles & misc novelty tools
        local allowed = cls and CLASS_WEAPONS[cls]
        if allowed and not allowed[sID] then
            return false
        end
    elseif cID == ITEM_CLASS_ARMOR then
        -- Cloaks carry armor subClassID 1 (Cloth) internally in WoW but are usable by every class
        if loc == "INVTYPE_CLOAK" or loc == "INVTYPE_HOLDABLE" or sID == 0 then
            -- always usable across classes
        elseif loc == "INVTYPE_SHIELD" or sID == 6 then
            if cls and not CLASS_SHIELD[cls] then return false end
        elseif loc == "INVTYPE_RELIC" or sID == 7 or sID == 8 or sID == 9 or sID == 10 then
            if cls and CLASS_RELIC[cls] ~= sID then return false end
        elseif sID == 4 then
            if not profile.canPlate then return false end
        elseif sID == 3 then
            if not profile.canMail then return false end
        elseif sID == 2 then
            if profile.primaryArmor < 2 then return false end
            if not allowLowerArmor and profile.strictArmorType and profile.primaryArmor > 2 then
                return false
            end
        elseif sID == 1 then
            if not allowLowerArmor then
                if cls and PHYSICAL_NO_CLOTH[cls] then return false end
                if profile.primaryArmor >= 3 and not profile.weights.isCaster then return false end
                if profile.strictArmorType and profile.primaryArmor > 1 then return false end
            end
        end
        if not allowLowerArmor and profile.strictArmorType and (sID >= 1 and sID <= 4) and loc ~= "INVTYPE_CLOAK" then
            if sID < profile.primaryArmor then
                return false
            end
        end
    else
        return false
    end

    if info.link and not PassesClassTooltipRestriction(info.link, profile.localizedClass) then
        return false
    end
    return true
end

function Advisor:ScoreItem(info, profile)
    if not (info and profile) then return 0 end
    local w = profile.weights or FALLBACK_WEIGHTS
    local stats = GetItemStatsSafe(info.link)
    local score = 0

    if stats then
        for statKey, val in pairs(stats) do
            local num = RA:SafeNum(val)
            if num and num ~= 0 then
                if statKey == "ITEM_MOD_DAMAGE_PER_SECOND_SHORT" then
                    if info.subClassID == 19 then
                        score = score + num * (w.wandDps or 0)
                    elseif RANGED_EQUIP_LOCS[info.equipLoc] then
                        score = score + num * (w.rangedDps or 0)
                    else
                        score = score + num * (w.meleeDps or 0)
                    end
                elseif statKey == "RESISTANCE0_NAME" then
                    score = score + num * (w.armor or 0.05)
                else
                    local wt = w[statKey]
                    if wt and wt ~= 0 then
                        score = score + num * wt
                    end
                end
            end
        end
    end

    -- Subtle tiebreaker on item level so statless low-level starter armor compares cleanly
    if info.itemLevel and info.itemLevel > 0 then
        score = score + info.itemLevel * 0.02
    end

    return score
end

--------------------------------------------------------------------------------
-- Baseline builder across equipped gear AND bags
--------------------------------------------------------------------------------

local function InsertDesc(list, score, tag)
    local entry = { score = score, tag = tag }
    for i = 1, #list do
        if score > list[i].score then
            table.insert(list, i, entry)
            return
        end
    end
    list[#list + 1] = entry
end

local function BuildOwnedBaseline(profile, includeBags)
    local baseline = {
        single = {},      -- [invSlot] = bestScore
        rings = {},       -- sorted desc { score, tag }
        trinkets = {},    -- sorted desc { score, tag }
        ranged = 0,
        twoHand = 0,
        mainHand = {},    -- INVTYPE_WEAPONMAINHAND or INVTYPE_WEAPON
        offHand = {},     -- INVTYPE_WEAPONOFFHAND, SHIELD, HOLDABLE, or INVTYPE_WEAPON (if DW)
        bags = {},        -- sorted desc capacity for the 4 equipped bag slots
        uncached = false,
    }

    local seq = 0
    local function RecordLink(link)
        if not link then return end
        local info = GetItemInfoSafe(link)
        if not info then
            RequestItemLoad(link)
            baseline.uncached = true
            return
        end
        local loc = info.equipLoc
        if loc == "INVTYPE_BAG" then
            local cap = ParseBagSlotCapacity(info.link)
            if cap and cap > 0 then
                seq = seq + 1
                InsertDesc(baseline.bags, cap, seq)
            end
            return
        end
        -- Allow already-owned lower armor (e.g. a warrior currently wearing starter leather) as baseline
        if not Advisor:IsEquippableByProfile(info, profile, true) then
            return
        end
        local score = Advisor:ScoreItem(info, profile)
        seq = seq + 1

        local singleSlot = SINGLE_ARMOR_SLOT[loc]
        if singleSlot then
            if score > (baseline.single[singleSlot] or 0) then
                baseline.single[singleSlot] = score
            end
        elseif loc == "INVTYPE_FINGER" then
            InsertDesc(baseline.rings, score, seq)
        elseif loc == "INVTYPE_TRINKET" then
            InsertDesc(baseline.trinkets, score, seq)
        elseif RANGED_EQUIP_LOCS[loc] then
            if score > baseline.ranged then
                baseline.ranged = score
            end
        elseif loc == "INVTYPE_2HWEAPON" then
            if score > baseline.twoHand then
                baseline.twoHand = score
            end
        elseif loc == "INVTYPE_WEAPONMAINHAND" then
            InsertDesc(baseline.mainHand, score, seq)
        elseif loc == "INVTYPE_WEAPONOFFHAND" or loc == "INVTYPE_SHIELD" or loc == "INVTYPE_HOLDABLE" then
            InsertDesc(baseline.offHand, score, seq)
        elseif loc == "INVTYPE_WEAPON" then
            InsertDesc(baseline.mainHand, score, seq)
            if profile.canDualWield then
                InsertDesc(baseline.offHand, score, seq)
            end
        end
    end

    -- 1. Currently equipped gear
    if _G.GetInventoryItemLink then
        for i = 1, #EQUIPPED_SLOTS do
            RecordLink(_G.GetInventoryItemLink("player", EQUIPPED_SLOTS[i]))
        end
    end

    -- Equipped container bag sizes (bag indices 1..NUM_BAG_SLOTS)
    local numBags = _G.NUM_BAG_SLOTS or 4
    local numSlotsFn = (C_Container and C_Container.GetContainerNumSlots) or _G.GetContainerNumSlots
    local itemLinkFn = (C_Container and C_Container.GetContainerItemLink) or _G.GetContainerItemLink
    if numSlotsFn then
        for bag = 1, numBags do
            local slots = RA:SafeNum(numSlotsFn(bag)) or 0
            if slots > 0 then
                seq = seq + 1
                InsertDesc(baseline.bags, slots, seq)
            end
        end
    end

    -- 2. Items sitting inside player bags (backpack 0 through bag 4)
    if includeBags and numSlotsFn and itemLinkFn then
        for bag = 0, numBags do
            local slots = RA:SafeNum(numSlotsFn(bag)) or 0
            for slot = 1, slots do
                local link = itemLinkFn(bag, slot)
                if link then
                    RecordLink(link)
                end
            end
        end
    end

    return baseline
end

local function BestExcludingTag(list, excludeTag)
    for i = 1, #list do
        if list[i].tag ~= excludeTag then
            return list[i].score
        end
    end
    return 0
end

local function BestMainPlusOff(baseline)
    local best = 0
    local mhList = baseline.mainHand
    local ohList = baseline.offHand
    local mhTop = math.min(2, #mhList)
    for i = 1, mhTop do
        local m = mhList[i]
        local oScore = BestExcludingTag(ohList, m.tag)
        if m.score + oScore > best then
            best = m.score + oScore
        end
    end
    if mhTop == 0 and ohList[1] then
        best = ohList[1].score
    end
    return best
end

function Advisor:ComputeUpgradeDelta(info, score, baseline, profile)
    local loc = info.equipLoc
    if loc == "INVTYPE_BAG" then
        local cap = ParseBagSlotCapacity(info.link)
        if not cap or cap <= 0 then return 0, 0, "bag" end
        local numBags = _G.NUM_BAG_SLOTS or 4
        local smallest = (baseline.bags[numBags] and baseline.bags[numBags].score) or 0
        if cap > smallest then
            -- Scale bag slot upgrade cleanly so larger bags win without eclipsing huge weapons
            return (cap - smallest) * 4.0, smallest, "bag"
        end
        return 0, smallest, "bag"
    end

    local singleSlot = SINGLE_ARMOR_SLOT[loc]
    if singleSlot then
        local base = baseline.single[singleSlot] or 0
        return score - base, base, "slot"
    elseif loc == "INVTYPE_FINGER" then
        local base = (baseline.rings[2] and baseline.rings[2].score) or 0
        return score - base, base, "ring"
    elseif loc == "INVTYPE_TRINKET" then
        local base = (baseline.trinkets[2] and baseline.trinkets[2].score) or 0
        return score - base, base, "trinket"
    elseif RANGED_EQUIP_LOCS[loc] then
        return score - baseline.ranged, baseline.ranged, "ranged"
    elseif WEAPON_EQUIP_LOCS[loc] then
        -- Evaluate exact net delta (bestAfter - bestBefore) against the best 2H or non-overlapping MH+OH owned
        local bestMH = (baseline.mainHand[1] and baseline.mainHand[1].score) or 0
        local bestOH = (baseline.offHand[1] and baseline.offHand[1].score) or 0
        local bestBefore = math.max(baseline.twoHand, BestMainPlusOff(baseline))
        if loc == "INVTYPE_2HWEAPON" then
            return score - bestBefore, bestBefore, "2H"
        elseif loc == "INVTYPE_WEAPONMAINHAND" then
            return (score + bestOH) - bestBefore, bestBefore, "main hand"
        elseif loc == "INVTYPE_WEAPONOFFHAND" or loc == "INVTYPE_SHIELD" or loc == "INVTYPE_HOLDABLE" then
            return (bestMH + score) - bestBefore, bestBefore, "off hand"
        elseif loc == "INVTYPE_WEAPON" then
            local asMH = score + bestOH
            local asOH = profile.canDualWield and (bestMH + score) or -1
            if asOH > asMH then
                return asOH - bestBefore, bestBefore, "off hand"
            end
            return asMH - bestBefore, bestBefore, "main hand"
        end
    end

    return 0, 0, nil
end

--------------------------------------------------------------------------------
-- Public quest-reward evaluation (for QUEST_COMPLETE automation & button badges)
--------------------------------------------------------------------------------

function Advisor:EvaluateQuestChoices(opts)
    opts = opts or {}
    local numChoices = (_G.GetNumQuestChoices and _G.GetNumQuestChoices()) or 0
    if numChoices <= 0 then
        return { numChoices = 0, uncached = false }
    end

    local profile = self:GetPlayerProfile(opts.strictArmorType)
    local includeBags = (opts.compareBags ~= false)
    local mode = opts.rewardMode or "upgrade_then_vendor"
    local guideIndex = opts.guideRewardIndex
    local baseline = (mode ~= "vendor" or opts.alwaysFindUpgrade) and BuildOwnedBaseline(profile, includeBags) or { uncached = false }
    local uncached = baseline.uncached == true

    local bestUpgrade = nil
    local bestVendor = nil

    for i = 1, numChoices do
        local link = _G.GetQuestItemLink and _G.GetQuestItemLink("choice", i)
        local name, _, numItems, _, isUsable, itemID
        if _G.GetQuestItemInfo then
            name, _, numItems, _, isUsable, itemID = _G.GetQuestItemInfo("choice", i)
        end
        local qty = math.max(1, RA:SafeNum(numItems) or 1)
        local info = GetItemInfoSafe(link or itemID)
        if not info then
            RequestItemLoad(link or itemID)
            uncached = true
        else
            local totalVendor = (info.sellPrice or 0) * qty
            if not bestVendor or totalVendor > bestVendor.vendorValue then
                bestVendor = {
                    index = i,
                    link = info.link,
                    name = info.name or name,
                    vendorValue = totalVendor,
                }
            end

            if baseline.single then
                local usable = self:IsEquippableByProfile(info, profile, false)
                -- Also reject items marked unusable when player already meets required level (non-weapon class/rep lock)
                if usable and isUsable == false and info.classID ~= ITEM_CLASS_WEAPON and info.reqLevel <= profile.level then
                    -- Allow mail/plate only if player already has proficiency check passed above
                    if not (info.classID == ITEM_CLASS_ARMOR and (info.subClassID == 3 or info.subClassID == 4)) then
                        usable = false
                    end
                end
                if usable then
                    local score = self:ScoreItem(info, profile)
                    local delta, baseScore, slotLabel = self:ComputeUpgradeDelta(info, score, baseline, profile)
                    local minDelta = math.max(0.5, baseScore * 0.02)
                    if delta >= minDelta then
                        if not bestUpgrade
                            or delta > bestUpgrade.delta + 0.01
                            or (math.abs(delta - bestUpgrade.delta) <= 0.01 and totalVendor > bestUpgrade.vendorValue) then
                            bestUpgrade = {
                                index = i,
                                link = info.link,
                                name = info.name or name,
                                score = score,
                                baseline = baseScore,
                                delta = delta,
                                slotLabel = slotLabel,
                                vendorValue = totalVendor,
                            }
                        end
                    end
                end
            end
        end
    end

    local pickIndex, pickReason, pickEntry = nil, nil, nil
    if opts.preferGuideReward and guideIndex and guideIndex >= 1 and guideIndex <= numChoices then
        pickIndex = guideIndex
        pickReason = "GUIDE"
        local link = _G.GetQuestItemLink and _G.GetQuestItemLink("choice", guideIndex)
        pickEntry = { index = guideIndex, link = link }
    elseif mode == "upgrade_then_vendor" then
        if bestUpgrade then
            pickIndex, pickReason, pickEntry = bestUpgrade.index, "UPGRADE", bestUpgrade
        elseif bestVendor and bestVendor.vendorValue > 0 then
            pickIndex, pickReason, pickEntry = bestVendor.index, "VENDOR", bestVendor
        end
    elseif mode == "upgrade_only" then
        if bestUpgrade then
            pickIndex, pickReason, pickEntry = bestUpgrade.index, "UPGRADE", bestUpgrade
        end
    elseif mode == "vendor" then
        if bestVendor and bestVendor.vendorValue > 0 then
            pickIndex, pickReason, pickEntry = bestVendor.index, "VENDOR", bestVendor
        end
    end

    return {
        numChoices = numChoices,
        uncached = uncached,
        bestUpgrade = bestUpgrade,
        bestVendor = bestVendor,
        pickIndex = pickIndex,
        pickReason = pickReason,
        pickEntry = pickEntry,
        comparedBags = includeBags,
    }
end
