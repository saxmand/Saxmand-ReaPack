-- @noindex
-- Reading a Logic articulation set, .plist.
--
-- An Apple property list, so the extension says nothing about what is inside: a .plist is
-- as likely to be a preference file. What makes one an articulation set is an
-- Articulations key, and that is what `peek` below has the caller check before claiming
-- a dropped file as a map.
--
-- Two arrays, joined by ID. Articulations says what is sent; Switches says what selects
-- it from a keyboard. Only the first is used -- this system's keyboard trigger is a
-- computer key, not a MIDI note -- and Switches is where all 221 Poly Pressure entries
-- live, which is Logic's own way of being remote-controlled.
--
--   Articulations
--     ArticulationID, ID             ID joins to Switches
--     Name                           what the articulation is called
--     Symbol                         the notation symbol Logic prints, where there is one
--     Output                         a dict, or an ARRAY of them where it sends several
--       Status                       "Note On", "Controller", "Program"
--       MB1                          the note or controller number
--       ValueLow                     the velocity, which is as often 1 as 127
--   Switches                         read and dropped; see above
--   MidiChannel                      665 throughout, which is Logic's "any"

local export = {}

local xml = require("xml_text")
local rows = require("articulation_rows")
local values = require("map_values")

export.ext = "plist"
export.label = "Logic articulation set"
export.program = "Logic"
export.order = 80
-- Every other extension of the seven belongs to one program and means one thing. This one
-- is Apple's general property list, so a file dropped on the Creator has to be looked at
-- before it is claimed as a map. This is what makes one an articulation set.
export.peek = "<key>Articulations</key>"

-- An Apple property list, as Lua. <dict> is a list of alternating <key> and value, which
-- is the one thing about the format that needs saying.
function export.plistValue(node)
    if not node then return nil end
    local tag = node.tag
    if tag == "dict" then
        local out = {}
        local key = nil
        for _, child in ipairs(node.children) do
            if child.tag == "key" then
                key = child.text
            elseif key ~= nil then
                out[key] = export.plistValue(child)
                key = nil
            end
        end
        return out
    elseif tag == "array" then
        local out = {}
        for _, child in ipairs(node.children) do
            out[#out + 1] = export.plistValue(child)
        end
        return out
    elseif tag == "integer" or tag == "real" then
        return tonumber(node.text)
    elseif tag == "true" then
        return true
    elseif tag == "false" then
        return false
    end
    return node.text
end

function export.read(text)
    local document = xml.parse(text)
    local plist = xml.childOf(document, "plist")
    local root = plist and export.plistValue(xml.childOf(plist, "dict"))
    if type(root) ~= "table" or type(root.Articulations) ~= "table" then
        return nil, "This is not a Logic articulation set: there are no articulations in it."
    end
    if #root.Articulations == 0 then
        return nil, "This Logic articulation set has no articulations in it."
    end

    local articulations = {}
    for _, art in ipairs(root.Articulations) do
        local title = tostring(art.Name or "")
        local messages = {}

        -- One keyswitch is a dict; several are an array of them. 42 of the 67 files have
        -- articulations that send two, and reading only the dict shape loses the second.
        local outputs = art.Output
        if type(outputs) == "table" and outputs.Status ~= nil then outputs = { outputs } end
        for _, out in ipairs(type(outputs) == "table" and outputs or {}) do
            local status = out.Status
            if status == "Note On" then
                messages[#messages + 1] = {
                    status = rows.STATUS_NOTE_ON, data1 = tonumber(out.MB1),
                    -- Logic articulation sets keyswitch at velocity 1 as often as 127,
                    -- so the velocity is taken from the file rather than assumed.
                    data2 = tonumber(out.ValueLow) or rows.DEFAULT_VELOCITY,
                }
            elseif status == "Controller" then
                messages[#messages + 1] = {
                    status = rows.STATUS_CONTROLLER, data1 = tonumber(out.MB1),
                    data2 = tonumber(out.ValueLow) or 0,
                }
            elseif status == "Program" then
                messages[#messages + 1] = {
                    status = rows.STATUS_PROGRAM, data1 = tonumber(out.MB1), data2 = 0,
                }
            end
        end

        local kept = {}
        for _, message in ipairs(messages) do
            if message.data1 then kept[#kept + 1] = message end
        end

        articulations[#articulations + 1] = {
            title = title,
            messages = kept,
            -- Logic also names the notation symbol it draws -- "Staccatissimo",
            -- "Flageolet" -- which looked like the better thing to pick an icon from. It
            -- is not. The symbol is what Logic prints on the page, and it is coarser than
            -- the articulation: 18 slots named "Spiccato" carry a staccatissimo wedge,
            -- and taking the symbol gave them the wedge's icon instead of the spiccato
            -- one. Of the 45 articulations where the two hints disagree, the name is the
            -- better answer in 44.
            --
            -- The symbol still earns its place behind the name, for the one that is left:
            -- "FX Rip" tells the guesser nothing, and its symbol, "Doit Short", finds the
            -- rip. A name the guesser is unsure of falls through to the symbol by itself.
            iconHints = values.hints(title, art.Symbol),
        }
    end

    -- Logic keeps the file's own name here, usually with the extension on it.
    local name = root.Name
    if type(name) == "string" then name = name:gsub("%.plist$", "") else name = nil end
    return { name = name, articulations = articulations }
end

function export.toMap(parsed, icons)
    return rows.toMap(parsed, icons)
end

return export
