-- @noindex
-- How the web surface is laid out, a script at a time.
--
-- The layout -- which way the keys run, whether they keep their size, where the lines are
-- cut and whether they are named -- used to belong to the device: one setting for whatever
-- map happened to be on screen, kept in the browser. It belongs to the map instead. A map
-- is laid out the way its own articulations want to be read, so every track carrying that
-- script should look the same, and the second track somebody opens should not have to be
-- set up again.
--
-- In REAPER rather than in the browser for the same reason the map's own settings are: a
-- browser is one device's memory, clearing it is a thing people do, and a phone is not the
-- only thing that will ever show the surface.
--
-- What the layout MEANS is the page's. This stores a line of text under a map's name and
-- hands it back, which is all the two sides need to agree about -- so a switch added to
-- the page later is not also a change here.

local export = {}

local r = reaper

-- Where they live. Written to persist, so they are still there next time REAPER starts.
export.SECTION = "articulationMapSurface"

-- A surface showing no map at all. One layout between all of them, which is the only thing
-- they have to share.
export.NO_MAP = "(no map)"

-- A map's name as a key an ini file can hold, and a web address can carry.
--
-- Anything outside letters, digits and a few marks is dropped, so a name carrying an "="
-- or a line break cannot write itself into the file as something else. Dropping on its own
-- would join two maps whose names differ only in what was dropped, so the name's own length
-- and a sum over its bytes go on the end: for two names to reach one key they would have to
-- agree about both.
--
-- Spaces go with the rest. The page sends this key back when it asks for a layout to be
-- stored -- see the server's serveSurfaceLayout -- and it travels as part of a web address,
-- where a space is not a character but the end of one. Every character left here can be
-- written in an address as it stands.
function export.keyFor(mapName)
    local name = (mapName == nil or mapName == "") and export.NO_MAP or tostring(mapName)
    local sum = 0
    for i = 1, #name do sum = (sum * 31 + name:byte(i)) % 0x7FFFFFFF end
    local kept = name:gsub("[^%w%-_%.~]", ""):sub(1, 48)
    return kept .. "~" .. #name .. "~" .. sum
end

-- Whether something that came back from the page is a key this made.
--
-- The page is handed a key and hands it back, but what comes back arrives over a web
-- address that anything can type, so it is read rather than trusted: a key is what keyFor
-- writes and nothing else, and anything else is a layout filed under whatever the server
-- is showing instead.
function export.isKey(key)
    if type(key) ~= "string" then return false end
    return key:match("^[%w%-_%.~]*~%d+~%d+$") ~= nil
end

-- The modes the page offers, and the surface the way it arrives.
--
-- What the layout MEANS is still the page's; these are here because the Creator and the
-- browser can now DRAW the web surface's layout -- see surface_preview.lua -- and a
-- preview that falls back differently from the page is a picture of a surface nobody has.
-- The page holds the same two under LAYOUTS and LAYOUT_DEFAULTS, and a test holds the two
-- copies to each other so neither can be changed alone.
export.MODES = { "horizontal", "vertical", "rows-horizontal", "rows-vertical" }

export.DEFAULTS = { mode = "horizontal", size = "1", layer = "0", group = "1",
                    names = "0", namecolor = "0" }

-- What each mode is called where somebody picks one. The page's LAYOUTS carries the same
-- names beside the same ids, and a test holds the two lists together.
export.MODE_NAMES = {
    ["horizontal"] = "Horizontally",
    ["vertical"] = "Vertically",
    ["rows-horizontal"] = "Rows horizontally",
    ["rows-vertical"] = "Rows vertically",
}

-- The switches, in the order the page's menu offers them, with the field each is read
-- back under and the word it is written as. Here because the layout can now be set from
-- REAPER as well as from the page, and a switch worded differently in the two places is
-- two switches as far as anybody reading them is concerned.
export.SWITCHES = {
    { field = "onGroup",  key = "group", label = "New row/column on new group" },
    { field = "onLayer",  key = "layer", label = "New row/column on new layer" },
    { field = "names",    key = "names", label = "Write group/layer names next to row/column" },
    -- Under the one above, and nothing on its own: it says how those names are written,
    -- not whether they are.
    { field = "nameColors", key = "namecolor", under = "names",
      label = "Use group/layer colors on the names" },
    { field = "keepSize", key = "size",  label = "Keep size on dynamic layers" },
}

function export.isMode(id)
    for _, mode in ipairs(export.MODES) do
        if mode == id then return true end
    end
    return false
end

-- What is stored for a map, or "" where nothing is -- which the page reads as the surface
-- the way it arrives.
function export.stored(mapName)
    return export.storedKey(export.keyFor(mapName))
end

-- The same, by the key itself. The server files what the page asks for under the key the
-- page names, which is the map the page was SHOWING when the switch was moved -- not the
-- map the server happens to be looking at by the time the ask arrives. The two are the
-- same almost always and differ exactly when it matters: a track changed while a finger
-- was on the menu would otherwise lay out the map that just arrived.
function export.storedKey(key)
    local text = r.GetExtState(export.SECTION, key)
    return text or ""
end

-- The layout a map was laid out with, read the way the page reads it.
--
-- Named rather than ordered, exactly as the page writes it, and what the line says nothing
-- about falls back to what the page falls back to -- its readLayout and the "asked"
-- alongside it. A mode the page has not got is not a mode: a layout outlives the version
-- of the page that wrote it.
--
-- Here rather than in whoever draws it, because two things read it now: the preview that
-- draws the surface and the options that set it.
function export.read(mapName)
    local said = {}
    for pair in tostring(export.stored(mapName) or ""):gmatch("[^,]+") do
        local at = pair:find("=", 1, true)
        if at and at > 1 then said[pair:sub(1, at - 1)] = pair:sub(at + 1) end
    end
    local function asked(name)
        local value = said[name]
        if value == nil then return export.DEFAULTS[name] end
        return value
    end
    local mode = asked("mode")
    if not export.isMode(mode) then mode = export.DEFAULTS.mode end
    return {
        mode = mode,
        keepSize = asked("size") == "1",
        onLayer = asked("layer") == "1",
        onGroup = asked("group") == "1",
        names = asked("names") == "1",
        nameColors = asked("namecolor") == "1",
    }
end

-- And back into a line, in the page's own order and spelling, so a layout set in REAPER is
-- a layout the page reads. The page's layoutText is the other copy of this, and a test
-- holds the two together.
function export.text(layout)
    local function flag(on) return on and "1" or "0" end
    return table.concat({
        "mode=" .. tostring((layout or {}).mode or export.DEFAULTS.mode),
        "size=" .. flag((layout or {}).keepSize),
        "layer=" .. flag((layout or {}).onLayer),
        "group=" .. flag((layout or {}).onGroup),
        "names=" .. flag((layout or {}).names),
        "namecolor=" .. flag((layout or {}).nameColors),
    }, ",")
end

-- Stores it. An empty line takes the key away instead of writing one: a map laid out and
-- then put back has nothing to say, and a key saying nothing is a key to read and ignore
-- every time REAPER starts.
function export.store(mapName, text)
    return export.storeKey(export.keyFor(mapName), text)
end

function export.storeKey(key, text)
    if text == nil or text == "" then
        r.DeleteExtState(export.SECTION, key, true)
    else
        r.SetExtState(export.SECTION, key, text, true)
    end
end

return export
