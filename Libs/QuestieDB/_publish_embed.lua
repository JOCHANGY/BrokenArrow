-- Materialize the embedded baked database strictly inside RA.EmbeddedQuestieDB
-- without publishing _G.LibQuestieDB / _G.GetLibQuestieDB / _G.QuestDB globals,
-- because unused fields (l10n, objectivesText, NPC waypoints, pet food, drop
-- tables) are stripped from this embedded bundle.
local _, RA = ...
if RA._skipEmbeddedQDB then return end

local config = RA.config
local shared = RA.shared
local mode = RA.mode or "baked"
local backendFactory = RA.read and RA.read[mode]
if not (config and shared and backendFactory and RA.flavor) then
    return
end

for _, entityType in ipairs(config.entityTypes) do
    local meta = RA.Meta and RA.Meta[entityType.name]
    if meta then
        local ok, backend = pcall(backendFactory.CreateBackend, meta)
        if not (ok and backend) then
            return
        end
        RA[entityType.name] = shared.CreateEntity(meta, backend)
    end
end

for _, entityType in ipairs(config.entityTypes) do
    local meta = RA.Meta[entityType.name]
    if meta then
        local lower = entityType.name:sub(1, 1):lower() .. entityType.name:sub(2)
        RA.Meta[entityType.name .. "Meta"] = {
            [lower .. "Keys"] = meta.keys,
            names = meta.names,
            types = meta.types,
            structures = meta.structures,
            compilerTypes = meta.compilerTypes,
            fieldCount = meta.fieldCount,
            l10nFields = meta.l10nFields,
        }
    end
end

local flavor = RA.flavor
local byExpansion = RA.Enum and RA.Enum.byExpansion
local flavorEnums = byExpansion and byExpansion[flavor.expansion]
local rulesEnums = byExpansion and flavor.rules and byExpansion[flavor.rules]
if flavorEnums and flavorEnums.raceKeys then
    RA.Enum.factionRaceMasks = {
        Alliance = flavorEnums.raceKeys.ALL_ALLIANCE,
        Horde = flavorEnums.raceKeys.ALL_HORDE,
    }
end
if flavorEnums or rulesEnums then
    RA.Enum.classKeys = (flavorEnums and flavorEnums.classKeys) or (rulesEnums and rulesEnums.classKeys)
    RA.Enum.npcFlags = (flavorEnums and flavorEnums.npcFlags) or (rulesEnums and rulesEnums.npcFlags)
end

if RA.Corrections and RA.Corrections.ApplyRegisteredCorrections then
    pcall(RA.Corrections.ApplyRegisteredCorrections, RA.Corrections.OWNER)
end

RA.EmbeddedQuestieDB = {
    Quest = RA.Quest,
    Npc = RA.Npc,
    Item = RA.Item,
    Object = RA.Object,
    Support = RA.Support,
    readMode = "embedded-baked",
}
