-- @noindex
-- The articulations of the Instrument X track a REAPER track is linked to, as a trigger
-- table the surfaces can draw.
--
-- A linked track has no articulation script and never will -- Instrument X plays the
-- notes itself, and the articulations are its own -- so there is nothing for the reader
-- to read. This builds the same thing the reader builds out of what the link knows: one
-- layer holding the instrument's articulations, each with a guessed icon and a keyboard
-- trigger, so the List Overview, the Keyboard Trigger and the web surface all draw a
-- linked track the way they draw a mapped one.
--
-- Two things about Instrument X's articulations do not fit the shape a script has, and
-- both are answered here rather than in the surfaces:
--
--  * A note carries any NUMBER of them at once (Staccato and Con Sordino together), where
--    a script's layer has exactly one articulation selected. So a row says whether it is
--    on in `row.on`, which the surfaces read in place of comparing against the layer's
--    chosen index. Every row has it, true or false, never nil: nil is what a row from a
--    script has, and it means "ask the layer".
--
--  * Choosing one is a toggle on the selected notes, not a program change on a track. So
--    changeArticulation hands a row carrying `ix` straight back here.
--
-- Auto and None are the first two rows. They are states a note can be in rather than
-- articulations -- Instrument X choosing for itself, and nothing at all -- and without
-- them on the surface there would be no way back to either.

local export = {}

local r = reaper
local articulation_icons = require("articulation_icons")
local keyboard_tables = require("keyboard_tables")

-- The link's own code. Taken from the setup menu's copy rather than loaded again: the
-- List Overview already has that one open, and two copies of a module that caches what it
-- has read from disk is two answers to the same question.
local C = require("instrument_x_setup").core

----------------------------------------------------------------------------
-- Icons
----------------------------------------------------------------------------

-- Instrument X names the icon guesser gets wrong or cannot reach, by the name in lower
-- case. Everything else is guessed, which already answers most of them -- Pizz., Harmonics,
-- Tremolo, Trill Major/Minor, Staccato, Tenuto, Accent, Fall, Scoop, Doit, Stopped,
-- Portamento, Slur and C. Legno all land on the right cell by themselves.
--
-- These are the ones where Instrument X's word for something and the sheet's word for the
-- same thing have no letters in common, so no amount of guessing could join them up:
-- a bow at the bridge is ponticello, over the fingerboard is sul tasto, in between is
-- normal, and arco is simply bowed. The three brass mutes share the mute icon; which one
-- it is, is in the name beside it.
export.icons = {
    ["bridge"]   = "sul-pont",        -- bow position: at the bridge = ponticello
    ["fingerb."] = "sul-tasto",       -- over the fingerboard
    ["center"]   = "normal",          -- neither: the ordinary bow position
    ["arco"]     = "legato-bowed",    -- arco = bowed, the plain playing technique
    ["cup"]      = "con-sord",        -- cup mute
    ["stem"]     = "con-sord",        -- stem (harmon) mute
    ["straight"] = "con-sord",        -- straight mute
    ["marcato"]  = "marcato-quarter", -- the quarter, like the rest of the marks here
    ["portato"]  = "portato-quarter",
}

-- The icon for one Instrument X articulation.
function export.iconFor(name)
    local said = export.icons[tostring(name):lower()]
    if said and articulation_icons.has(said) then return said end
    return articulation_icons.guess(name, "")
end

----------------------------------------------------------------------------
-- Which notes the surfaces are talking about
----------------------------------------------------------------------------

-- The MIDI editor's editable takes that belong to this track. The same notes the
-- Instrument X Articulations action works on, narrowed to the one track a surface is
-- showing: a surface is a track's surface, and an item on another track is not its to
-- change.
local function takesFor(track)
    local out, seen = {}, {}
    local ed = r.MIDIEditor_GetActive()
    if not ed then return out end
    local function add(take)
        if take and not seen[take] and r.ValidatePtr2(0, take, "MediaItem_Take*")
           and r.TakeIsMIDI(take) and r.GetMediaItemTake_Track(take) == track then
            seen[take] = true
            out[#out + 1] = take
        end
    end
    add(r.MIDIEditor_GetTake(ed))
    if r.MIDIEditor_EnumTakes then
        local i = 0
        while true do
            local take = r.MIDIEditor_EnumTakes(ed, i, true)
            if not take then break end
            add(take)
            i = i + 1
        end
    end
    return out
end

-- The selected notes with the articulations each one carries:
--   notes  = { { take, idx, art, set } }
--   counts = total, auto, none
--   held   = lower-case name -> how many of the selected notes have it
--
-- A note's articulations live in its notation event, which is found by position, channel
-- and pitch -- the same way the Articulations action finds them.
local function selection(track, vmap, mode)
    local notes, held = {}, {}
    local total, auto, none = 0, 0, 0
    for _, take in ipairs(takesFor(track)) do
        local _, _, _, textEvents = r.MIDI_CountEvts(take)
        local byNote = {}
        for t = 0, textEvents - 1 do
            local ok, _, _, ppq, kind, msg = r.MIDI_GetTextSysexEvt(take, t)
            if ok and kind == 15 then
                local chan, pitch = msg:match("^NOTE%s+(%d+)%s+(%d+)")
                if chan then byNote[C.round(ppq) .. "|" .. chan .. "|" .. pitch] = msg end
            end
        end
        local idx = r.MIDI_EnumSelNotes(take, -1)
        while idx ~= -1 do
            local _, _, _, startPpq, _, chan, pitch = r.MIDI_GetNote(take, idx)
            local msg = byNote[C.round(startPpq) .. "|" .. math.floor(chan) .. "|" .. math.floor(pitch)]
            local art = C.fields_art(msg and C.parse_notation(msg), mode, vmap)
            local set = {}
            total = total + 1
            if art == "!" then
                auto = auto + 1
            elseif art == "=" then
                none = none + 1
            else
                for _, name in ipairs(C.art_split(art)) do
                    set[name] = true
                    local key = name:lower()
                    held[key] = (held[key] or 0) + 1
                end
            end
            notes[#notes + 1] = { take = take, idx = idx, art = art, set = set }
            idx = r.MIDI_EnumSelNotes(take, idx)
        end
    end
    return notes, held, total, auto, none
end

----------------------------------------------------------------------------
-- The trigger table
----------------------------------------------------------------------------

-- The Instrument X track this track's notes belong to, or nil.
function export.linkOf(track)
    if not track then return nil end
    local name = C.get_link(track)
    if not name or name == "" then return nil end
    return name
end

-- What a linked track says when nothing in Instrument X is listening.
--
-- Without the bridge there is no articulation list to show and no way for a choice made
-- here to reach the instrument, so the surfaces say that instead of offering rows that
-- would go nowhere.
export.BRIDGE_MESSAGE = "Run 'Articulation System Bridge' in Instrument X"

-- Whether the bridge is running, which is the roster file having been written in the last
-- few seconds. Asked at most twice a second: signature() below is asked every frame and
-- this reads a file.
local bridgeAt, bridgeOn = -math.huge, false
function export.bridgeRunning(now)
    now = now or r.time_precise()
    if now - bridgeAt >= 0.5 then
        bridgeAt = now
        bridgeOn = C.fresh_roster() ~= nil
    end
    return bridgeOn
end

-- What the rows are built from, so the server can tell when they have gone stale. The
-- articulation list arrives late -- the bridge only learns it once the track has been the
-- current one in Instrument X -- so a track that had no list a moment ago may have one now.
function export.signature(track)
    local name = export.linkOf(track)
    if not name then return nil end
    local _, raw = C.get_vocab(name)
    -- The bridge going up or down changes what the rows are, so it belongs in here: the
    -- list is remembered between sessions, so a track with a known list would otherwise
    -- look the same running and not running.
    return name .. "\n" .. (export.bridgeRunning() and "1" or "0") .. "\n" .. (raw or "")
end

-- Keys laid out the way the reader lays them out: four rows, filled across, so a short
-- list sits under the number row and a long one reaches down the keyboard.
local function keysFor(count)
    local rows = {}
    for _, row in ipairs(keyboard_tables.getKeyboardTables().table) do
        local filled = {}
        for _, key in ipairs(row) do
            if key ~= "" then filled[#filled + 1] = key end
        end
        if #filled > 0 then rows[#rows + 1] = filled end
    end

    local out = {}
    local perRow = math.max(1, math.ceil(count / math.max(1, #rows)))
    for i = 1, count do
        local x = (i - 1) % perRow + 1
        local y = math.floor((i - 1) / perRow) + 1
        out[i] = rows[y] and rows[y][x] or nil
    end
    return out
end

local function row(index, title, articulation, icon, mode)
    return {
        ix = true,
        ixMode = mode,
        layer = 1,
        artIndex = index - 1,
        artInLayer = index - 1,
        articulation = articulation,
        programChange = index - 1,
        title = title,
        icon = icon,
        group = "",
        sd = index - 1,
        -- Every row carries its own state, so none of them is ever nil. The surfaces read
        -- a nil here as "this row came from a script, ask the layer which one is chosen".
        on = false,
    }
end

-- The trigger table for a linked track, in the shape readArticulationScript returns:
--   triggerTables, triggerTableLayers, triggerTableKeys, artSliders,
--   articulationNotFoundParam, delay_map, layerInfo
-- Returns nil when the track is not linked.
function export.rowsFor(track)
    local ixname = export.linkOf(track)
    if not ixname then return nil end

    -- Old projects: notation written under an older meaning, or in the other style.
    pcall(C.ensure_notation)

    local rows
    if not export.bridgeRunning() then
        -- One row saying so, rather than none: a surface with nothing on it looks like a
        -- surface that has not finished loading.
        rows = { row(1, export.BRIDGE_MESSAGE, "", nil, "message") }
    else
        rows = {
            row(1, "Auto", "!", nil, "auto"),
            row(2, "No articulations", "=", nil, "none"),
        }
        for _, name in ipairs(C.get_vocab(ixname)) do
            local at = #rows + 1
            rows[at] = row(at, name, name, export.iconFor(name))
        end
    end

    local keys = keysFor(#rows)
    local triggerTableKeys = {}
    for i, entry in ipairs(rows) do
        -- The track these belong to, carried on the row itself: a row reaches
        -- changeArticulation from four different surfaces, and whose notes it is for is
        -- not a thing any of them passes.
        entry.track = track
        entry.kt = keys[i]
        entry.trigger = tostring(keys[i])
        if keys[i] then triggerTableKeys[tostring(keys[i])] = entry end
    end

    local layerInfo = { [1] = { name = C.display_name(ixname), number = 1 } }
    -- No slider: there is no script to hold one. The surfaces use artSliders to ask a
    -- script what is selected, and for these rows the answer is on the row itself.
    return rows, { [1] = rows }, triggerTableKeys, {}, nil, {}, layerInfo
end

----------------------------------------------------------------------------
-- What is on right now
----------------------------------------------------------------------------

-- Reads the selected notes and marks the rows that are on. Walking a take's notation
-- events is not free, so it is asked a few times a second rather than every frame; the
-- rows keep the answer in between.
local lastLook, lastFor = 0, nil
function export.refresh(track, rows, now)
    if not (track and type(rows) == "table") then return end
    now = now or r.time_precise()
    if lastFor == track and now - lastLook < 0.2 then return end
    lastLook, lastFor = now, track

    local ixname = export.linkOf(track)
    if not ixname then return end
    -- The message row is not an articulation, so there is nothing in the notes to read.
    if rows[1] and rows[1].ixMode == "message" then return end
    local vmap = C.vocab_map(C.get_vocab(ixname))
    local _, held, total, auto, none = selection(track, vmap, C.untagged_mode())

    for _, entry in ipairs(rows) do
        if entry.ix then
            if entry.ixMode == "auto" then
                entry.on = total > 0 and auto == total
            elseif entry.ixMode == "none" then
                entry.on = total > 0 and none == total
            else
                entry.on = (held[tostring(entry.articulation):lower()] or 0) > 0
            end
        end
    end
end

-- The row the surfaces should draw as chosen, where only one can be. Nothing on the web
-- surface can show more than one at a time, so it gets the first.
function export.firstOn(rows)
    for _, entry in ipairs(rows or {}) do
        if entry.on then return entry end
    end
    return nil
end

----------------------------------------------------------------------------
-- Choosing one
----------------------------------------------------------------------------

-- Give the notes new articulations and write the track's notation again.
-- newArtOf(note) returns the token a note should carry, or nil to leave it alone.
local function commit(track, vmap, mode, notes, label, newArtOf)
    local want, any = {}, false
    for _, note in ipairs(notes) do
        local art = newArtOf(note)
        if art then
            want[note.take] = want[note.take] or {}
            want[note.take][note.idx] = art
            any = true
        end
    end
    if not any then return false end
    r.Undo_BeginBlock2(0)
    C.render_track(track, mode, vmap, want)
    r.Undo_EndBlock2(0, "Instrument X: " .. label, -1)
    return true
end

-- A note's articulations with fn's changes applied, back as a token. Order is art_join's
-- to decide -- it sorts, so that one set of articulations is always written one way.
local function rewritten(note, fn)
    local names = {}
    if note.art ~= "!" then
        for name in pairs(note.set) do names[#names + 1] = name end
    end
    fn(names)
    return C.art_join(names)
end

-- Put one of the rows on the selected notes, or take it off them again.
--
-- A name goes on unless every note that could have it already has it, in which case it
-- comes off -- the same question the Instrument X Articulations action asks, so clicking a
-- row and ticking the same name in that menu do the same thing.
function export.apply(track, entry)
    if not (track and type(entry) == "table" and entry.ix) then return false end
    local ixname = export.linkOf(track)
    if not ixname then return false end

    local vocab = C.get_vocab(ixname)
    local vmap = C.vocab_map(vocab)
    local mode = C.untagged_mode()
    local notes = selection(track, vmap, mode)
    if #notes == 0 then return false end

    if entry.ixMode == "message" then
        return false
    elseif entry.ixMode == "auto" then
        return commit(track, vmap, mode, notes, "auto articulations", function() return "!" end)
    elseif entry.ixMode == "none" then
        return commit(track, vmap, mode, notes, "no articulations", function() return "=" end)
    end

    -- The name as this instrument spells it. An instrument whose list has not arrived yet
    -- takes any name, so a surface is never stuck.
    local name = #vocab == 0 and entry.articulation or vmap[tostring(entry.articulation):lower()]
    if not name then return false end

    local all = true
    for _, note in ipairs(notes) do
        if not note.set[name] then all = false end
    end

    return commit(track, vmap, mode, notes, (all and "remove " or "add ") .. name, function(note)
        return rewritten(note, function(names)
            if all then
                for i = #names, 1, -1 do
                    if names[i] == name then table.remove(names, i) end
                end
            else
                -- Either-or sets -- playing technique, bow position, mute, trill: adding
                -- one takes the others of its set off.
                local rivals = C.exclusive_rivals(name)
                for i = #names, 1, -1 do
                    if rivals[names[i]:lower()] then table.remove(names, i) end
                end
                if not note.set[name] then names[#names + 1] = name end
            end
        end)
    end)
end

-- Forget what was read, so the next refresh asks again. Used when the surfaces stop
-- showing a track, so a track that comes back is not told what the one before it held.
function export.forget()
    lastLook, lastFor = 0, nil
end

return export
