-- @noindex
-- Reading a Digital Performer articulation map, .dpartmap.
--
-- Strict JSON, and the tidiest of the seven. Two things need converting: notes are
-- spelled "Db0" rather than numbered, and velocities and controller values run 0 to 1.
--
--   _bwid                            the vendor's own id; nothing reads it
--   articulations
--     name                           what the articulation is called
--     color         r, g, b          0 to 255, as numbers
--     mode                           "permanent" is tapped once and left
--     retrigger                      false in every one measured
--     outputs
--       type                         "noteon" or "controller"
--       pitch, velocity              a spelled note, and 0 to 1
--       index, value                 a controller number, and 0 to 1
--     remote        pitch, ...       the note that selects it: read and dropped, as
--                                    this system's keyboard trigger is a computer key

local export = {}

local rows = require("articulation_rows")
local values = require("map_values")

export.ext = "dpartmap"
export.label = "Digital Performer articulation map"
export.program = "Digital Performer"
export.order = 50
-- The file holds no name for the map, only a vendor's id, so the file's own name is the
-- only one there is.
export.nameFromFile = true

function export.read(text)
    local doc, why = values.decodeJson(text, "This is not a Digital Performer articulation map.")
    if not doc then return nil, why end
    if type(doc.articulations) ~= "table" then
        return nil, "This is not a Digital Performer articulation map: there are no articulations in it."
    end
    if #doc.articulations == 0 then
        return nil, "This Digital Performer map has no articulations in it."
    end

    local articulations = {}
    for _, art in ipairs(doc.articulations) do
        local title = tostring(art.name or "")
        local messages = {}
        for _, out in ipairs(art.outputs or {}) do
            if out.type == "noteon" then
                messages[#messages + 1] = {
                    status = rows.STATUS_NOTE_ON,
                    data1 = values.noteNumber(out.pitch),
                    data2 = values.from01(out.velocity) or rows.DEFAULT_VELOCITY,
                    -- "permanent" is a keyswitch tapped once and left; the other kind is
                    -- held for as long as the note sounds. Every one of the 447 measured
                    -- is permanent, so the held case is read but has never been seen.
                    held = art.mode ~= nil and art.mode ~= "permanent" or nil,
                }
            elseif out.type == "controller" then
                messages[#messages + 1] = {
                    status = rows.STATUS_CONTROLLER,
                    data1 = tonumber(out.index),
                    data2 = values.from01(out.value) or 0,
                }
            end
        end

        -- A message whose note name was not understood would otherwise arrive as a row
        -- with an empty keyswitch, which reads as "no keyswitch" rather than as a fault,
        -- and would push the keyswitches after it along by one.
        local kept = {}
        for _, message in ipairs(messages) do
            if message.data1 then kept[#kept + 1] = message end
        end

        local color = nil
        if type(art.color) == "table" then
            color = values.colorFromBytes(art.color.r, art.color.g, art.color.b)
        end

        articulations[#articulations + 1] = {
            title = title,
            color = color,
            messages = kept,
            iconHints = values.hints(title),
        }
    end

    return { name = nil, articulations = articulations }
end

function export.toMap(parsed, icons)
    return rows.toMap(parsed, icons)
end

return export
