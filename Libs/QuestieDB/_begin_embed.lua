-- Skip initializing the private embedded database when the standalone QuestieDB
-- addon (or global QuestDB / legacy Questie) is already loaded, or when WoW's
-- native C_EncodingUtil API (required for baked CBOR TOC rows) is unavailable.
local _, RA = ...
local hasExternal = (type(_G.GetLibQuestieDB) == "function")
    or (type(_G.LibQuestieDB) == "table" and _G.LibQuestieDB.Quest ~= nil)
    or (type(_G.QuestDB) == "table" and _G.QuestDB.Get ~= nil)
local enc = _G.C_EncodingUtil
if hasExternal or not (enc and enc.DeserializeCBOR and enc.DecodeBase64 and enc.DecompressString) then
    RA._skipEmbeddedQDB = true
end
