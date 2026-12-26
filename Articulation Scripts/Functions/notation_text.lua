-- @noindex
--
-- Reading and writing REAPER's own notation text events.
--
-- A note's notation and a staff's notation are MIDI text events of type 15, and everything
-- about their shape is in dev/notes/articulation-text.md. This module is that shape and
-- nothing else: it parses an event into fields, puts it back together in REAPER's own field
-- order, and says which field a score marking belongs in. What a marking then MEANS to a map
-- is notation_grid's business, and converting a take is notation_convert's.
--
-- Two things it is careful about, both of which have cost an evening before:
--
--   Quoting. A `text` field is wrapped in a quote character the text does not contain --
--   see file_handling.noteText, which is the one place that rule lives. This module calls it
--   rather than restating it, because an articulation called `Cymbal 20"` is the test of it.
--
--   Everything else on the note. A notation event can carry stems, beams, noteheads and
--   display lengths somebody set by hand. Parsing to a field list, changing the two or three
--   fields that are about articulation, and building the list back leaves all of that
--   exactly as it was -- which is the only reason a converter may touch these events at all.
--
-- instrument_x_core has a parser of its own. It is not shared, and deliberately: that one
-- reads Instrument X's `custom`-or-`text` styles and writes with Instrument X's quoting,
-- which is not this package's. The two agree about REAPER's field order because REAPER
-- decides it, not because either copied the other.

local export = {}

local musicxml = require("musicxml")
local file_handling = require("file_handling")

--------------------------------------------------------------------------------
-- The shape of an event
--------------------------------------------------------------------------------

-- REAPER's own field order. A field it does not know goes after the lot of them, in the
-- order it was found, so an event from a newer REAPER survives a round trip.
export.FIELD_ORDER = {
    custom = 1, text = 2, articulation = 3, ornament = 4, phrase = 5,
    technique = 6, phrase_yoffset = 7, notehead = 8, accidental = 9, staff = 10,
    stem = 11, voice = 12, octave = 13, beam = 14, tie = 15, dot = 16,
    disp_pos = 17, disp_len = 18, user = 19,
}

-- How many values a field takes. One unless it says otherwise.
export.ARITY = { phrase = 3 }

-- The fields whose value is a quoted string.
export.QUOTED = { text = true, custom = true, user = true }

-- The fields this package's converting may rewrite. Every other field is somebody's
-- engraving and is carried through untouched.
export.OURS = { text = true, articulation = true, ornament = true, phrase = true }

-- What REAPER engraves on a note of its own accord, and what its MusicXML export carries on
-- every note of a part: a staff and a stem. Converting to notation puts these on every note
-- it touches, so a take that has been through it looks like one REAPER wrote.
--
-- They also make the note visible to the generated script, which reads notation events and
-- not notes: a note carrying only these has said nothing about its articulation, and saying
-- nothing is exactly what the grid's Default row answers.
export.ENGRAVING_FLOOR = {
    { k = "staff", a = { "1" } },
    { k = "stem", a = { "1" } },
}

--------------------------------------------------------------------------------
-- Parsing
--------------------------------------------------------------------------------

-- REAPER wraps a quoted value in whichever of " ' ` the value itself does not contain, so
-- all three open a quoted token. Reading only the double quote left a name like `Cymbal 20"`
-- arriving still wrapped in single quotes, which then matched nothing.
local QUOTES = { ['"'] = true, ["'"] = true, ["`"] = true }

local function tokenize(s)
    local toks, i, n = {}, 1, #s
    while i <= n do
        local c = s:sub(i, i)
        if c:match("%s") then
            i = i + 1
        elseif QUOTES[c] then
            local j = s:find(c, i + 1, true) or (n + 1)
            toks[#toks + 1] = s:sub(i + 1, j - 1)
            i = j + 1
        else
            local j = s:find("%s", i) or (n + 1)
            toks[#toks + 1] = s:sub(i, j - 1)
            i = j
        end
    end
    return toks
end

-- "NOTE <chan> <pitch> <fields>" -> { chan, pitch, fields = { { k = key, a = { values } } } }
--
-- Nil for anything that is not a note event, so a caller can offer it every text event in a
-- take and act on what comes back.
function export.parseNote(msg)
    local chan, pitch, rest = tostring(msg or ""):match("^NOTE%s+(%d+)%s+(%d+)(.*)$")
    if not chan then return nil end
    local toks = tokenize(rest)
    local fields, i = {}, 1
    while i <= #toks do
        local key = toks[i]
        local arity = export.ARITY[key] or 1
        local values = {}
        for j = 1, arity do
            if toks[i + j] ~= nil then values[#values + 1] = toks[i + j] end
        end
        fields[#fields + 1] = { k = key, a = values }
        i = i + 1 + arity
    end
    return { chan = tonumber(chan), pitch = tonumber(pitch), fields = fields }
end

-- "TRAC <kind> <value> [ypos <f>] [len <f>]" -> { kind, value, ypos, len }
--
-- A staff event has no channel and no pitch: it is about the staff from its position on.
function export.parseTrack(msg)
    local rest = tostring(msg or ""):match("^TRAC%s+(.*)$")
    if not rest then return nil end
    local toks = tokenize(rest)
    if #toks < 1 then return nil end
    local out = { kind = toks[1], value = toks[2] }
    local i = 3
    while i <= #toks do
        if toks[i] == "ypos" then out.ypos = tonumber(toks[i + 1])
        elseif toks[i] == "len" then out.len = tonumber(toks[i + 1]) end
        i = i + 2
    end
    return out
end

-- One field of a parsed note, or nil.
function export.field(note, key)
    for _, f in ipairs(note and note.fields or {}) do
        if f.k == key then return f end
    end
    return nil
end

-- A field's first value, or nil.
function export.value(note, key)
    local f = export.field(note, key)
    return f and f.a[1] or nil
end

--------------------------------------------------------------------------------
-- Changing fields
--------------------------------------------------------------------------------
--
-- Both of these work on the field list in place and return the note, so a caller can chain
-- them. A field set to nothing is removed rather than left empty, because REAPER writes no
-- key at all for a field that is not set and an empty one reads back as a field that is.

function export.removeField(note, key)
    if not note then return note end
    for i = #note.fields, 1, -1 do
        if note.fields[i].k == key then table.remove(note.fields, i) end
    end
    return note
end

-- Values may be a string or a list of them.
--
-- Replaces the first field of that key and removes nothing else, so it is the wrong tool for
-- `articulation` and `ornament` -- a note may carry several of each, and a caller that means
-- to add one appends to the field list itself. See notation_convert.planToNotation.
function export.setField(note, key, values)
    if not note then return note end
    if values == nil or values == "" then return export.removeField(note, key) end
    if type(values) ~= "table" then values = { values } end
    local existing = export.field(note, key)
    if existing then
        existing.a = values
    else
        note.fields[#note.fields + 1] = { k = key, a = values }
    end
    return note
end

--------------------------------------------------------------------------------
-- Building
--------------------------------------------------------------------------------

-- A quoted value, wrapped the way REAPER wraps one.
--
-- `text` goes through file_handling.noteText so the quote rule is stated once; the other
-- quoted fields are not this package's to write and get the same treatment by the same
-- function, which is the point of asking it rather than restating it.
local function quoted(value)
    -- noteText builds the whole event; the value is what comes after ` text `, wrapper and
    -- all. Taking it from there rather than reimplementing the choice of wrapper is what
    -- keeps the two from drifting.
    return (file_handling.noteText(0, 0, value):gsub("^NOTE 0 0 text ", ""))
end

-- A field list back into a message, in REAPER's field order. Nil where nothing is left,
-- which is the caller's cue to delete the event rather than write an empty one.
function export.buildNote(chan, pitch, fields)
    fields = fields or {}
    if #fields == 0 then return nil end
    -- Stable: a note can carry the same key more than once -- a score importer writes
    -- `articulation staccato articulation accent` for a note marked both -- and Lua's sort
    -- is not stable, so two of one key could come back the other way round.
    local order = {}
    for i, f in ipairs(fields) do
        order[i] = { f = f, at = export.FIELD_ORDER[f.k] or (100 + i), was = i }
    end
    table.sort(order, function(a, b)
        if a.at ~= b.at then return a.at < b.at end
        return a.was < b.was
    end)

    local out = { "NOTE " .. tostring(chan) .. " " .. tostring(pitch) }
    for _, entry in ipairs(order) do
        out[#out + 1] = entry.f.k
        for _, value in ipairs(entry.f.a) do
            out[#out + 1] = export.QUOTED[entry.f.k] and quoted(value) or tostring(value)
        end
    end
    return table.concat(out, " ")
end

-- The whole note back together, from a parsed one.
function export.rebuild(note)
    if not note then return nil end
    return export.buildNote(note.chan, note.pitch, note.fields)
end

-- A staff event.
--
-- The ypos is not decoration: the JSFX matches a staff text with
-- `match("*text %s ypos %f*", ...)`, so an event written without one is invisible to the
-- generated script. Zero unless a caller means otherwise.
function export.buildTrack(kind, value, ypos, len)
    local out = { "TRAC", tostring(kind), tostring(value) }
    out[#out + 1] = "ypos"
    out[#out + 1] = tostring(ypos or 0)
    if len then
        out[#out + 1] = "len"
        out[#out + 1] = tostring(len)
    end
    return table.concat(out, " ")
end

--------------------------------------------------------------------------------
-- Which field a marking belongs in
--------------------------------------------------------------------------------
--
-- REAPER sorts its note marks into two keys, `articulation` and `ornament`, and a note may
-- carry several of each: a note marked staccato and accent arrives as
-- `articulation staccato articulation accent`, which is what the MusicXML importer in
-- Jesper/Dorico writes and therefore what a score really looks like. Which key a marking
-- goes in follows from the registry's group, not from the marking's name, so a marking added
-- to a group is placed without anything here being touched.

-- The registry groups REAPER writes under `ornament`. Everything else note-scoped is an
-- `articulation`.
local ORNAMENT_GROUPS = { ornament = true, tremolo = true }

-- Marking name -> the key it is written under, or nil where REAPER has nowhere to put it.
--
--   "articulation" / "ornament"  a note mark
--   "phrase"                     a slur, which is a phrase and not a mark
--   "track"                      a staff state, which is a TRAC event and not on the note
--
-- Nil for a marking the registry has no word for -- a fingered tremolo, a glissando, most
-- of the staff states. notation_grid.linkable is the list of those, and a caller that means
-- to write one has nothing to write.
function export.keyFor(marking)
    local art = musicxml.find(marking)
    if not art then return nil end
    if art.name == "Slur" then return "phrase" end
    if (art.text or "") == "" then return nil end
    if art.area == "track" then return "track" end
    if art.area ~= "note" then return nil end
    return ORNAMENT_GROUPS[art.group or ""] and "ornament" or "articulation"
end

-- The word REAPER writes for a marking, or nil.
function export.tokenFor(marking)
    local art = musicxml.find(marking)
    local token = art and art.text or ""
    return token ~= "" and token or nil
end

-- Words REAPER or a score importer may write that are not the registry's own spelling.
-- MusicXML's `strong-accent` is a marcato and its `trill-mark` is a trill.
export.TOKEN_ALIAS = {
    ["strong-accent"] = "marcato",
    ["trill-mark"]    = "trill",
    ["inverted-mordent"] = "inverted_mordent",
    ["inverted-turn"] = "inverted_turn",
    ["whole-note-trill"] = "whole_note_trill",
    ["snap_pizzicato"] = "snap-pizzicato",
    ["soft_accent"]   = "soft-accent",
    ["up_bow"]        = "up-bow",
    ["down_bow"]      = "down-bow",
}

-- token under a key -> marking name, or nil.
--
-- Built once off the registry and kept, because this is asked for every note of a take.
local byToken
local function tokenIndex()
    if byToken then return byToken end
    byToken = {}
    for _, art in ipairs(musicxml.articulations) do
        local token = art.text or ""
        if token ~= "" then
            local key = export.keyFor(art.name)
            if key then byToken[key .. "\0" .. token] = art.name end
        end
    end
    return byToken
end

function export.markingFor(key, token)
    if not key or not token then return nil end
    token = export.TOKEN_ALIAS[token] or token
    return tokenIndex()[key .. "\0" .. token]
end

-- Every marking a parsed note carries, in the order REAPER's keys come.
--
-- A slur is a `phrase` field and every note under it has one -- begin, continue and end
-- alike -- so each of them reads as Slur, which is what the grid means by a span.
-- The keys a score marking arrives under, and nothing else.
--
-- This is what makes a field "notation text" rather than engraving. A stem, a beam, a
-- notehead, a voice, a display length -- somebody set those by hand for a part to be read
-- from, and nothing here has any business touching them. markingsOn below reads exactly
-- these three, so the two have to agree: a key added there and not here would be read as a
-- marking and left behind by everything that takes markings off.
export.MARKING_KEYS = { articulation = true, ornament = true, phrase = true }

function export.isMarkingKey(key)
    return key ~= nil and export.MARKING_KEYS[key] == true
end

function export.markingsOn(note)
    local out = {}
    for _, f in ipairs(note and note.fields or {}) do
        if f.k == "articulation" or f.k == "ornament" then
            local marking = export.markingFor(f.k, f.a[1])
            if marking then out[#out + 1] = marking end
        elseif f.k == "phrase" then
            out[#out + 1] = "Slur"
        end
    end
    return out
end

-- This package's own articulation name off a note, or nil. See §3 of the note: the key is
-- what tells the package's writing apart from a score's, and it is never guessed at.
function export.articulationTextOn(note)
    local text = export.value(note, "text")
    if text == nil or text == "" then return nil end
    return text
end

return export
