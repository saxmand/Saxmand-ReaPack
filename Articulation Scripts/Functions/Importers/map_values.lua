-- @noindex
-- Reading the values that articulation maps are made of.
--
-- Seven programs save the same handful of things in different ways, and these are the
-- conversions that get them to what this system holds. Each one is here rather than in a
-- reader because more than one reader wants it, and every number in the comments was
-- measured against the 361 files Art Conductor 26 ships for all of them.

local export = {}

function export.trim(text)
    if type(text) ~= "string" then return nil end
    return (text:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- The icon hints, best first, with the ones that are not there left out.
--
-- Built rather than written as a table because a nil in the middle of a table
-- constructor ends it: { art.Symbol, title } with no Symbol is a table whose first
-- element is nil, which ipairs reads as empty, and the icon is silently never guessed.
-- That is exactly what happened to Logic's articulations without a notation symbol.
--
-- Every reader passes the title first, so the nil can only fall at the end, where ipairs
-- stops of its own accord. This stays as insurance for the next one that does not.
function export.hints(...)
    local out = {}
    for i = 1, select("#", ...) do
        local hint = select(i, ...)
        if type(hint) == "string" and hint ~= "" then out[#out + 1] = hint end
    end
    return out
end

-- AARRGGBB or RRGGBB, as Cakewalk and Studio One write a colour, into the "#RRGGBB" that
-- articulation_colors reads. The alpha is dropped: every one of the 894 colours measured
-- was fully opaque, and this system has nowhere to keep it.
function export.colorFromHex(value)
    if type(value) ~= "string" then return nil end
    local hex = value:match("^%s*#?(%x+)%s*$")
    if not hex then return nil end
    if #hex == 8 then hex = hex:sub(3) end
    if #hex ~= 6 then return nil end
    return "#" .. hex:upper()
end

-- Three numbers from 0 to 255, as Digital Performer writes a colour.
function export.colorFromBytes(r, g, b)
    r, g, b = tonumber(r), tonumber(g), tonumber(b)
    if not (r and g and b) then return nil end
    local function byte(value)
        return math.floor(math.max(0, math.min(255, value)))
    end
    return string.format("#%02X%02X%02X", byte(r), byte(g), byte(b))
end

-- 0..1, as Digital Performer writes a velocity or a controller value, into 0..127.
-- Measured against Cakewalk's own numbers for the same articulations: 0.5 is 64 there,
-- which is why this rounds rather than truncating -- 0.5 x 127 is 63.5.
function export.from01(value)
    if type(value) ~= "number" then return nil end
    return math.floor(math.max(0, math.min(1, value)) * 127 + 0.5)
end

local noteNumbers

-- "Db0" and "C-2", as Digital Performer spells a note, into its number.
--
-- Checked against Cakewalk's raw note numbers for the same 67 instruments: all 699
-- keyswitches agreed on C-2 as nought and on no other reading. That is the map
-- midi_note_names already builds, sharps and flats both.
function export.noteNumber(name)
    if type(name) ~= "string" then return nil end
    if not noteNumbers then
        noteNumbers = require("midi_note_names").createMidiNotesMap()
    end
    return noteNumbers[export.trim(name) or ""]
end

-- The JSON reader the Creator keeps in a global.
--
-- Cakewalk's format is not strictly JSON -- 36 of its 67 files put a comma before a
-- closing bracket and four write a note number as "01" -- and the decoder this repo
-- already carries accepts both, which is why it is used rather than a new one.
local function decoder()
    if _G.json and _G.json.decodeFromJson then return _G.json.decodeFromJson end
    local ok, module = pcall(require, "json")
    if ok and type(module) == "table" and module.decodeFromJson then return module.decodeFromJson end
    return nil
end

-- Answers the document, or nothing and why. The decoder throws on a file that is not
-- JSON at all, and answers something that is not a table for one that is JSON but not a
-- map, so both are turned away here.
function export.decodeJson(text, whatItIsNot)
    local decode = decoder()
    if not decode then return nil, "No JSON reader is loaded, so this cannot be read." end
    local ok, doc = pcall(decode, text)
    if not ok or type(doc) ~= "table" then return nil, whatItIsNot end
    return doc
end

return export
