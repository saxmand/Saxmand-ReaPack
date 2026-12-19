-- @noindex
-- Reading a Cakewalk articulation map, .artmap.
--
-- Not JSON, although it looks like it: of the 67 files measured, 36 put a comma before a
-- closing bracket and four write a note number as "01". A strict reader refuses both.
-- map_values.decodeJson uses the lenient decoder this repo already carries.
--
-- The only one of the seven formats with group names, which is worth having: this system
-- has a Group column and nothing else being imported fills it.
--
--   ArticulationMaps                 the key is plural; see otherMapCount below
--     name                           what the map is called
--     groups        id, name         the group names, referred to by id
--     articulations
--       name                         what the articulation is called
--       index                        where it sits, counting from nought
--       groupId                      which group it is in
--       color                        AARRGGBB
--       duration                     120 in every one measured; nothing reads it
--       events        b1, b2, b3     status, data1, data2, as raw MIDI bytes

local export = {}

local xml = require("xml_text")
local rows = require("articulation_rows")
local values = require("map_values")

export.ext = "artmap"
export.label = "Cakewalk articulation map"
export.program = "Cakewalk"
export.order = 40

function export.read(text)
    local doc, why = values.decodeJson(text, "This is not a Cakewalk articulation map.")
    if not doc then return nil, why end

    local maps = doc.ArticulationMaps
    if type(maps) ~= "table" or type(maps[1]) ~= "table" then
        return nil, "This is not a Cakewalk articulation map: there are no maps in it."
    end
    local map = maps[1]
    if type(map.articulations) ~= "table" or #map.articulations == 0 then
        return nil, "This Cakewalk map has no articulations in it."
    end

    local groups = {}
    for _, group in ipairs(map.groups or {}) do
        -- Every group name in the set ends in a space -- "Violas " -- which would show up
        -- in the Group column exactly as written.
        if group.id ~= nil then groups[group.id] = values.trim(tostring(group.name or "")) end
    end

    local articulations = {}
    for _, art in ipairs(map.articulations) do
        -- The names hold XML entities although the file is JSON: the same vendor writes
        -- "Tremolo > Marcato" in the Digital Performer file and "Tremolo &gt; Marcato"
        -- here, so the entity is an escaping slip in their exporter, not part of the name.
        local title = xml.unescape(tostring(art.name or ""))
        local messages = {}
        for _, event in ipairs(art.events or {}) do
            messages[#messages + 1] = { status = event.b1, data1 = event.b2, data2 = event.b3 }
        end
        articulations[#articulations + 1] = {
            title = title,
            group = groups[art.groupId],
            color = values.colorFromHex(art.color),
            messages = messages,
            iconHints = values.hints(title),
            order = tonumber(art.index),
        }
    end

    -- The articulations carry their own index, and the file lists them in that order in
    -- all 447 measured. Sorting by it costs nothing and means the order in the file wins
    -- if the two ever disagree.
    local ordered = true
    for _, art in ipairs(articulations) do
        if art.order == nil then ordered = false break end
    end
    if ordered then
        table.sort(articulations, function(a, b) return a.order < b.order end)
    end

    return {
        name = values.trim(tostring(map.name or "")),
        articulations = articulations,
        -- The key is plural and the format allows several maps in a file, though none of
        -- the 67 measured has more than one. Said here so the caller can mention it
        -- rather than quietly opening the first of five.
        otherMapCount = #maps - 1,
    }
end

function export.toMap(parsed, icons)
    return rows.toMap(parsed, icons)
end

return export
