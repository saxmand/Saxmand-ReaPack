-- @noindex
-- Reading a Cubase or Nuendo expression map, .expressionmap.
--
-- Named for the program rather than the format, because Dorico calls its own maps
-- expression maps too and has its own reader beside this one.
--
-- An .expressionmap file is Steinberg's general preset XML: everything is <obj>, <int>,
-- <float>, <string>, <list> and <member>, each carrying a name, and the classes say what
-- the objects are. The same serialiser writes Logical Editor presets and everything else
-- Steinberg saves, so the reader below is about that shape rather than about expression
-- maps, and the part that knows what an expression map IS sits on top of it.
--
-- What a map holds:
--
--   InstrumentMap
--     string  name                     what the map is called
--     int     fileVersion              2 in Cubase 12 and later
--     member  slotvisuals  -> USlotVisuals, one per articulation symbol:
--                              description ("Long"), group (0-3), techniqueID
--                              ("pt.legato"), the notation symbol
--     member  slots        -> PSoundSlot, one per playable slot:
--                              name            what the slot is called
--                              PSlotThruTrigger "remote"  the key that selects it
--                              PSlotMidiAction  "action"
--                                preDelayMs            <- the per-articulation delay
--                                midiMessages -> POutputEvent (status, data1, data2)
--                                offMidiMessages -> the same, sent on the way out
--                                transpose, min/maxVelocity, min/maxPitch, channel
--                              sv              which visuals this slot shows
--
-- A slot is ATOMIC and is imported as one articulation.
--
-- It is tempting to read Cubase's articulation groups as this system's layers -- both
-- mean "one at a time, and combinable across groups" -- and to import four slots as two
-- layers of two. It does not work. In the map this was written against, "Long Sus." and
-- "Long Leg." send the same three keyswitches and differ only in their VELOCITIES, and
-- in their delays (100ms against 150ms). The legato part is not a message that could sit
-- on a layer of its own; it is encoded in the velocity of the shared keyswitches. So
-- every slot becomes one row, which is what the file actually says.

local export = {}

export.ext = "expressionmap"
export.label = "Cubase expression map"
export.program = "Cubase"
export.order = 20

--------------------------------------------------------------------------------
-- The XML
--------------------------------------------------------------------------------

-- The reader itself lives in xml_text.lua: Studio One, Dorico and Logic save their
-- articulations as XML too, and all four wanted the same tree and the same questions
-- asked of it. What stays here is the part that knows Steinberg's shape -- every value
-- is an <int>, <float> or <string> carrying a name -- which none of the others use.
local xml = require("xml_text")
-- What a row looks like is the same for every format this system reads; see there.
local rows = require("articulation_rows")
-- The "pt." names, which Dorico uses too.
local playing_techniques = require("playing_techniques")

export.parseXml = xml.parse

--------------------------------------------------------------------------------
-- Asking the tree things
--------------------------------------------------------------------------------

local childrenOf, childOf, descendantsOf = xml.childrenOf, xml.childOf, xml.descendantsOf

local function valueOf(node, tag, name)
    local found = childOf(node, tag, { name = name })
    return found and found.attrs.value or nil
end

local function intOf(node, name, fallback)
    return tonumber(valueOf(node, "int", name)) or fallback
end

local function textOf(node, name, fallback)
    local value = valueOf(node, "string", name)
    if value == nil then return fallback end
    return value
end

-- A member's list of objects. Every list in this format is a <member> holding a <list>.
local function listOf(node, memberName, class)
    local member = childOf(node, "member", { name = memberName })
    if not member then return {} end
    local list = childOf(member, "list")
    if not list then return {} end
    if class then return childrenOf(list, "obj", { class = class }) end
    return childrenOf(list, "obj")
end

export.childOf, export.childrenOf = childOf, childrenOf
export.intOf, export.textOf, export.listOf = intOf, textOf, listOf

--------------------------------------------------------------------------------
-- What an expression map says
--------------------------------------------------------------------------------

export.STATUS_NOTE_ON = rows.STATUS_NOTE_ON
export.STATUS_NOTE_OFF = rows.STATUS_NOTE_OFF
export.STATUS_CONTROLLER = rows.STATUS_CONTROLLER
export.STATUS_PROGRAM = rows.STATUS_PROGRAM

local function messagesIn(node, memberName)
    local member = childOf(node, "member", { name = memberName })
    local out = {}
    for _, event in ipairs(descendantsOf(member, "obj", { class = "POutputEvent" })) do
        out[#out + 1] = {
            status = intOf(event, "status", 0),
            data1 = intOf(event, "data1", 0),
            data2 = intOf(event, "data2", 0),
        }
    end
    return out
end

-- Reads a map. Answers nothing, and why, when the text is not one.
function export.read(text)
    local document = export.parseXml(text)
    local map = childOf(document, "InstrumentMap")
    if not map then
        return nil, "This is not a Cubase expression map: no InstrumentMap in it."
    end

    -- The symbols, by the id the slots refer to them by.
    local visuals = {}
    for _, visual in ipairs(listOf(map, "slotvisuals", "USlotVisuals")) do
        visuals[visual.attrs.ID or ""] = {
            text = textOf(visual, "text", ""),
            description = textOf(visual, "description", ""),
            group = intOf(visual, "group", 0),
            techniqueID = textOf(visual, "techniqueID", ""),
            symbol = intOf(visual, "smuflSymbol", -1),
        }
    end

    local slots = {}
    for _, slot in ipairs(listOf(map, "slots", "PSoundSlot")) do
        local nameMember = childOf(slot, "member", { name = "name" })
        local action = childOf(slot, "obj", { class = "PSlotMidiAction" })
        local remote = childOf(slot, "obj", { class = "PSlotThruTrigger" })

        local shown = {}
        local svMember = childOf(slot, "member", { name = "sv" })
        local svList = svMember and childOf(svMember, "list")
        for _, item in ipairs(childrenOf(svList, "item")) do
            local visual = visuals[item.attrs.value or ""]
            if visual then shown[#shown + 1] = visual end
        end

        slots[#slots + 1] = {
            name = nameMember and textOf(nameMember, "s", "") or "",
            -- The delay is per slot, in milliseconds, and is the whole reason recent
            -- maps are worth importing rather than retyping.
            delayMs = action and intOf(action, "preDelayMs", 0) or 0,
            separationMs = action and intOf(action, "actionSeparationMs", 0) or 0,
            channel = action and intOf(action, "channel", 0) or 0,
            transpose = action and intOf(action, "transpose", 0) or 0,
            minVelocity = action and intOf(action, "minVelocity", 0) or 0,
            maxVelocity = action and intOf(action, "maxVelocity", 127) or 127,
            minPitch = action and intOf(action, "minPitch", 0) or 0,
            maxPitch = action and intOf(action, "maxPitch", 127) or 127,
            messages = action and messagesIn(action, "midiMessages") or {},
            offMessages = action and messagesIn(action, "offMidiMessages") or {},
            remoteKey = remote and intOf(remote, "data1", -1) or -1,
            visuals = shown,
        }
    end

    if #slots == 0 then
        return nil, "This expression map has no articulations in it."
    end

    return {
        name = textOf(map, "name", ""),
        fileVersion = intOf(map, "fileVersion", 0),
        slots = slots,
    }
end

--------------------------------------------------------------------------------
-- Turning it into a map for the Creator
--------------------------------------------------------------------------------

-- Cubase names the playing technique of a symbol as "pt.conSordino". Dorico names it
-- the same way, so the reading of it lives in playing_techniques.lua and both ask.
export.techniqueWords = playing_techniques.words

-- A slot's articulation, in the shape articulation_rows builds a row from.
--
-- icons is articulation_icons, passed in rather than required: this file is about
-- reading a format, and the Creator is where the two are put together.
local function articulationFor(slot)
    local art = {
        title = slot.name,
        -- The whole reason a recent map is worth importing rather than retyping.
        delayMs = slot.delayMs,
        transpose = slot.transpose,
        messages = slot.messages,
        iconHints = {},
    }

    -- The symbol from Cubase's own first group is the closest thing it has to a group
    -- name, and it reads well as one: "Long", "Marcato".
    for _, visual in ipairs(slot.visuals or {}) do
        if visual.group == 0 and visual.description ~= "" then
            art.group = visual.description
            break
        end
    end

    -- The symbols a slot carries, most specific first.
    --
    -- A slot that combines two -- "Long" plus "Legato" -- is drawn with the second of
    -- them, because that is the part that tells it from its neighbour: "Long Sus." and
    -- "Long Leg." sit next to each other and share the first. The group name already
    -- says the Long part.
    for i = #(slot.visuals or {}), 1, -1 do
        art.iconHints[#art.iconHints + 1] = export.techniqueWords(slot.visuals[i].techniqueID)
    end
    -- and the slot's own name as a last resort, for a map whose symbols say nothing
    art.iconHints[#art.iconHints + 1] = slot.name

    return art
end

-- The whole map, as the Creator holds one.
--
-- Answers the rows and the name; the Creator works out which columns are in play from
-- the rows themselves, as it does for every other way a map arrives.
function export.toMap(parsed, icons)
    if not parsed then return nil end
    local articulations = {}
    for _, slot in ipairs(parsed.slots or {}) do
        articulations[#articulations + 1] = articulationFor(slot)
    end
    return rows.toMap({ name = parsed.name, articulations = articulations }, icons)
end

return export
