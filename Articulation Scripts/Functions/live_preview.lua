-- @noindex
-- The Creator's table, in front of the surfaces.
--
-- With Live preview on, what the List Overview, the Keyboard Trigger and the web surface
-- show is the map being edited rather than whatever is on the selected track -- and it
-- follows the table as it is typed, so a renamed articulation is renamed on the surfaces.
--
-- Nothing is generated and nothing is written to a track. The map goes across as the same
-- JSON a script carries at the top of it, which is what the reader already reads a map out
-- of, so the preview is laid out by exactly the rules the real script would be laid out by
-- -- layers, groups, colours, keyboard triggers, live articulations, dynamic layers and
-- all. What it is NOT is a script: there are no sliders to move, so clicking an
-- articulation is handed back to the Creator, which plays it the way its own play button
-- does, with whatever is on the track bypassed while it sounds.
--
-- The Creator writes, the background server reads, and the answer comes back the same way.
-- Two scripts, so everything here is an ExtState and the keys are named once, here.
local export = {}

export.SECTION = "articulationMapOnDevice"
-- The map itself, as JSON, and what to call it on the surfaces.
export.MAP_KEY = "livePreviewMap"
export.NAME_KEY = "livePreviewName"
-- Bumped by the Creator every time the map is written, so the server can tell a map that
-- has changed from the same map read again without comparing the whole of it.
export.STAMP_KEY = "livePreviewStamp"
-- Which articulation is chosen in each layer, counting from zero, as a script's sliders
-- would hold it: "0;2;1". The server owns this -- it is the one with the surfaces.
export.CHOSEN_KEY = "livePreviewChosen"
-- A surface asking for an articulation to be played. Bumped by the server, read and
-- cleared by the Creator.
export.PLAY_KEY = "livePreviewPlay"

local function get(key)
    if not (reaper and reaper.GetExtState) then return "" end
    return reaper.GetExtState(export.SECTION, key)
end

local function set(key, value)
    if not (reaper and reaper.SetExtState) then return end
    reaper.SetExtState(export.SECTION, key, value, false)
end

--------------------------------------------------------------------------------
-- The Creator's side
--------------------------------------------------------------------------------

-- Hand the map over. Returns true when anything was actually written: the same map again
-- is not news, and the surfaces rebuild their tables on every change.
function export.publish(json, name)
    if type(json) ~= "string" or json == "" then return false end
    if get(export.MAP_KEY) == json and get(export.NAME_KEY) == (name or "") then
        return false
    end
    set(export.MAP_KEY, json)
    set(export.NAME_KEY, name or "")
    set(export.STAMP_KEY, tostring((tonumber(get(export.STAMP_KEY)) or 0) + 1))
    return true
end

-- Take it away again: the tickbox went off, or the Creator closed. The surfaces go back to
-- the selected track on their next pass.
function export.withdraw()
    if get(export.MAP_KEY) == "" then return false end
    set(export.MAP_KEY, "")
    set(export.NAME_KEY, "")
    set(export.STAMP_KEY, tostring((tonumber(get(export.STAMP_KEY)) or 0) + 1))
    set(export.CHOSEN_KEY, "")
    set(export.PLAY_KEY, "")
    return true
end

-- What a surface has asked to hear, or nil. Read once: the Creator plays it and the
-- question is answered, so asking again is a new click and not this one over.
function export.asked()
    local play = get(export.PLAY_KEY)
    if play == "" then return nil end
    set(export.PLAY_KEY, "")
    -- Kept in place, empties and all: an empty is a layer the arrangement is not showing,
    -- and dropping it would shift every layer after it onto the wrong articulation. It
    -- comes back as false rather than as nothing, so the list has no hole in it and the
    -- layer still has to be passed over on purpose.
    local chosen, at = {}, 0
    for each in (get(export.CHOSEN_KEY) .. ";"):gmatch("([^;]*);") do
        at = at + 1
        chosen[at] = tonumber(each) or false
    end
    -- Which layer the click was in, so a surface that moved one layer is not read as
    -- having re-chosen every other one.
    return { chosen = chosen, layer = tonumber(play) }
end

--------------------------------------------------------------------------------
-- The server's side
--------------------------------------------------------------------------------

-- The map the Creator is showing, as JSON, or nil for none.
function export.offered()
    local json = get(export.MAP_KEY)
    if json == "" then return nil end
    return json
end

function export.offeredName()
    local name = get(export.NAME_KEY)
    if name == "" then return nil end
    return name
end

-- What the Creator has written, as one string: the stamp alone is enough to tell a changed
-- map from the same one, and comparing a stamp is not comparing a map.
-- Whether a preview is what the surfaces are showing.
--
-- Asked by the surfaces as well as by the server, out of the one place, so the two cannot
-- disagree about it. A surface showing the Creator's table has nothing to say about the
-- selected track -- no script of its own to open, no map to start, no link to make -- and
-- this is how it knows not to offer any of that.
function export.showing()
    return export.offered() ~= nil
end

function export.signature()
    if export.offered() == nil then return nil end
    return get(export.STAMP_KEY) .. ":" .. (get(export.NAME_KEY) or "")
end

-- What each layer is on, for the Creator to play. artSelected counts from zero and so does
-- this, and a layer the arrangement is not showing goes across empty rather than missing:
-- the Creator plays what the list says, so a hidden layer must say nothing and still hold
-- its place. Which is also the whole of "it respects dynamic layers" -- the arrangement is
-- worked out once, by the server, where every surface already reads it from.
function export.storeChosen(artSelected, triggerTableLayers, shown)
    local out = {}
    for layer in ipairs(triggerTableLayers or {}) do
        if shown and not shown[layer] then
            out[#out + 1] = ""
        else
            out[#out + 1] = tostring(math.floor(tonumber((artSelected or {})[layer]) or 0))
        end
    end
    set(export.CHOSEN_KEY, table.concat(out, ";"))
end

-- A surface has been clicked. The choice is already stored; this is the asking.
function export.ask(layer)
    set(export.PLAY_KEY, tostring(layer or 0))
end

return export
