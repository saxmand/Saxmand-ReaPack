-- @noindex
-- Reading a Studio One keyswitch list, .keyswitch.
--
-- The smallest of the seven: one element per articulation, everything in its attributes.
--
--   Music.KeySwitchList  name         what the list is called
--     Attributes
--       name                          what the articulation is called
--       color                         AARRGGBB, from Studio One's own palette of ten
--       id                            Studio One's internal sound-variation id
--       pitch                         the note that selects it, read and dropped
--       activation                    the keyswitch: parts joined by "|", each either
--                                     "note25" or "cc3.127", the number after the dot
--                                     being the controller's value

local export = {}

local xml = require("xml_text")
local rows = require("articulation_rows")
local values = require("map_values")

export.ext = "keyswitch"
export.label = "Studio One keyswitch list"
export.program = "Studio One"
export.order = 60

function export.messagesFor(activation)
    local messages = {}
    for part in tostring(activation or ""):gmatch("[^|]+") do
        part = values.trim(part) or ""
        local note = part:match("^note(%-?%d+)$")
        local cc, value = part:match("^cc(%d+)%.(%d+)$")
        if note then
            messages[#messages + 1] = {
                status = rows.STATUS_NOTE_ON, data1 = tonumber(note),
                data2 = rows.DEFAULT_VELOCITY,
            }
        elseif cc then
            messages[#messages + 1] = {
                status = rows.STATUS_CONTROLLER, data1 = tonumber(cc), data2 = tonumber(value),
            }
        end
    end
    return messages
end

function export.read(text)
    local document = xml.parse(text)
    local list = xml.childOf(document, "Music.KeySwitchList")
    if not list then
        return nil, "This is not a Studio One keyswitch list: no Music.KeySwitchList in it."
    end
    local attributes = xml.childrenOf(list, "Attributes")
    if #attributes == 0 then
        return nil, "This Studio One keyswitch list has no articulations in it."
    end

    local articulations = {}
    for _, node in ipairs(attributes) do
        local title = node.attrs.name or ""
        articulations[#articulations + 1] = {
            title = title,
            color = values.colorFromHex(node.attrs.color),
            messages = export.messagesFor(node.attrs.activation),
            iconHints = values.hints(title),
        }
    end

    return { name = list.attrs.name, articulations = articulations }
end

function export.toMap(parsed, icons)
    return rows.toMap(parsed, icons)
end

return export
