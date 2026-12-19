--@noindex

-- Which articulation a note gets from how long it is.
--
-- Four kinds, shortest first: spiccato, staccato, portato or tenuto, legato or sustained.
-- A note shorter than the first length is the first kind, and so on down; anything longer
-- than the last length is the fourth.
--
-- Which articulation of a map is which kind is asked three ways, in this order:
--
--   1. the map says so -- the Creator's Auto articulation column, holding 1 to 4, one of
--      each. A map that says is never guessed at.
--   2. the notation icon it was given. An icon is something the user set deliberately, and
--      it says what the articulation is in one word.
--   3. the name, looked for under the words in export.NAMES. The user can add to those and
--      take from them, which is what the surface's Auto articulation settings are for.
--
-- Nothing here knows how a note is played or measured, or what is done with the answer. It
-- answers which articulation of a list to use, and the caller does the rest.
--
-- When the caller is to ask at all:
--
--   * notes that arrive as a recording, and notes dropped in from retrospective MIDI --
--     the ones whose length was played rather than drawn. Those are the notes that have a
--     length to go by.
--   * and ahead of "Add articulation to new notes", where that is on as well: a note long
--     enough to be a legato is given the legato, not the articulation the track happened
--     to be on. Length is the more particular answer, so it wins.
--
-- Not notes entered by hand or by step input. Their length is whatever the grid or the
-- step says and means nothing about how they are to be played, so "Add articulation to
-- new notes" goes on deciding those by itself.

local export = {}

-- The lengths, in seconds, that divide the four kinds. Three lengths for four kinds: the
-- last one has no end.
export.SLOTS = { 0.15, 0.4, 1 }

-- What each kind is called, for a surface to show. Two names where either articulation will
-- do, which is how they are looked for: the first of either.
export.LABELS = { "Spiccato", "Staccato", "Portato / Tenuto", "Legato / Sustain" }

-- The words each kind is looked for under, in a name. Lower case, and matched against the
-- start of a word, so "spicc" finds "Spicc." and "Spiccato" while "sustain" does not find
-- "unsustainable". A library's own abbreviations are here beside the full words, because a
-- map imported from one is full of them.
--
-- These are the defaults, and what Default in the surface's settings puts back.
export.NAMES = {
    { "spiccato", "spicc", "spizzicato", "spizz" },
    { "staccato", "stacc", "staccatissimo", "short" },
    { "portato", "tenuto", "port", "ten", "marcato", "marc" },
    { "legato", "sustain", "sustains", "sus", "long", "leg" },
}

-- The icons each kind is drawn with, matched against the start of the icon's name: the
-- sheet names a whole family after what it is -- spiccato-brushed, legato-con-sord,
-- tenuto-half -- so the family answers for every one of its members.
--
-- note-whole and note-tied are here because that is what the icon guesser answers for
-- "sustain" and for a slurred legato; a map whose icons were filled in by it should read
-- the same way as one whose icons were chosen by hand.
export.ICONS = {
    { "spiccato", "spizzicato" },
    { "staccato", "staccatissimo" },
    { "portato", "tenuto", "marcato" },
    { "legato", "note-tied", "note-whole" },
}

-- The column a map says it in, and how many kinds there are.
export.FIELD = "AutoArt"
export.KINDS = #export.LABELS

--------------------------------------------------------------------------------
-- The wire form
--------------------------------------------------------------------------------

-- The lengths and the words travel between the script and a surface as text, because that
-- is all an ExtState holds. Colons between the lengths, as everything else the surface is
-- sent uses; a bar between the kinds and commas within them, neither of which can appear
-- in the command that carries them.

function export.writeSlots(slots)
    local out = {}
    for _, seconds in ipairs(slots or export.SLOTS) do out[#out + 1] = tostring(seconds) end
    return table.concat(out, ":")
end

-- Anything that is not as many lengths as there are, shortest first, answers nothing: a
-- surface showing lengths the script is not using would be worse than one showing none.
function export.readSlots(text)
    local read = {}
    for piece in tostring(text or ""):gmatch("[^:]+") do
        local seconds = tonumber(piece)
        if not seconds or seconds <= 0 then return nil end
        if #read > 0 and seconds < read[#read] then return nil end
        read[#read + 1] = seconds
    end
    if #read ~= #export.SLOTS then return nil end
    return read
end

function export.writeNames(names)
    local kinds = {}
    for _, words in ipairs(names or export.NAMES) do
        kinds[#kinds + 1] = table.concat(words, ",")
    end
    return table.concat(kinds, "|")
end

-- A kind with no words at all is allowed -- that is how a kind is switched off -- but the
-- text has to hold all four of them.
function export.readNames(text)
    local read = {}
    for piece in (tostring(text or "") .. "|"):gmatch("([^|]*)|") do
        local words = {}
        for word in piece:gmatch("[^,]+") do
            word = word:match("^%s*(.-)%s*$"):lower()
            if word ~= "" then words[#words + 1] = word end
        end
        read[#read + 1] = words
    end
    if #read ~= export.KINDS then return nil end
    return read
end

-- One length changed, with the others moved out of its way.
--
-- The lengths divide the four kinds in order, so a length typed past the one after it
-- would leave a kind no note can be: the later ones are pushed up and the earlier ones
-- down instead of the typing being refused. Both places this is edited -- the surface's
-- settings and the Creator's AA heading -- go through this, so they behave alike.
function export.withSlot(slots, which, seconds)
    local out = {}
    for i, value in ipairs(slots or export.SLOTS) do out[i] = value end
    seconds = tonumber(seconds)
    if not seconds or seconds <= 0 or not out[which] then return out end
    out[which] = seconds
    for later = which + 1, #out do out[later] = math.max(out[later], seconds) end
    for earlier = which - 1, 1, -1 do out[earlier] = math.min(out[earlier], seconds) end
    return out
end

-- A kind's words as they are typed into a field: separated by commas, lower case, and
-- without the spaces around them. An empty list is a kind that is never found by name,
-- which is how a kind is switched off.
function export.wordList(text)
    local words = {}
    for word in tostring(text or ""):gmatch("[^,]+") do
        word = word:match("^%s*(.-)%s*$"):lower()
        if word ~= "" then words[#words + 1] = word end
    end
    return words
end

--------------------------------------------------------------------------------
-- Where they are kept
--------------------------------------------------------------------------------

-- One home for the lengths and the words: the ExtState the web surface already reads
-- them out of. The surface can hold nothing else -- an ExtState is the only thing the
-- page can be told -- and the Creator writing somewhere else would mean two sets of
-- lengths that each looked like the one the script uses.
--
-- Persisted, so they outlive the REAPER session, as the surface's own writes are.
export.SECTION = "articulationMapOnDevice"
export.ON_KEY = "autoArticulation"
export.SLOTS_KEY = "autoArticulationSlots"
export.NAMES_KEY = "autoArticulationNames"

-- The switch itself, which every surface shows and any of them can move: the web page's
-- menu, the list overview's options, and whatever comes next. Off until it is asked for --
-- it changes what a recording comes out as, so it is not something to meet by surprise.
function export.storedOn()
    if not (reaper and reaper.GetExtState) then return false end
    return reaper.GetExtState(export.SECTION, export.ON_KEY) == "1"
end

function export.storeOn(on)
    if not (reaper and reaper.SetExtState) then return end
    reaper.SetExtState(export.SECTION, export.ON_KEY, on and "1" or "0", true)
end

-- Whatever is stored, or the defaults where nothing is or what is there does not read.
-- Never nothing: every caller wants lengths to divide by and words to look under, and
-- the defaults are what the feature means by them.
function export.storedSlots()
    if not (reaper and reaper.GetExtState) then return export.SLOTS end
    return export.readSlots(reaper.GetExtState(export.SECTION, export.SLOTS_KEY))
        or export.SLOTS
end

function export.storedNames()
    if not (reaper and reaper.GetExtState) then return export.NAMES end
    return export.readNames(reaper.GetExtState(export.SECTION, export.NAMES_KEY))
        or export.NAMES
end

function export.storeSlots(slots)
    if not (reaper and reaper.SetExtState) then return end
    reaper.SetExtState(export.SECTION, export.SLOTS_KEY, export.writeSlots(slots), true)
end

function export.storeNames(names)
    if not (reaper and reaper.SetExtState) then return end
    reaper.SetExtState(export.SECTION, export.NAMES_KEY, export.writeNames(names), true)
end

--------------------------------------------------------------------------------
-- Whether it runs at all
--------------------------------------------------------------------------------

-- Three say so, and they are not the same question:
--
--   * the surface's own toggle, kept in the ExtState above. Off, nothing is chosen by
--     length anywhere -- it is the switch for the feature itself.
--   * the script, in its instrument settings. On unless the script says otherwise: a map
--     whose articulations are not about note length (a map of mutes, a map of mic
--     positions) can say so once rather than on every track it is on.
--   * the track, which can say either and beats both. A track is where someone notices
--     they want it or do not, so it is where saying so has to be possible -- including
--     switching it on for one track with the surface's toggle off, which is the only way
--     the two switches above can be overruled.
--
-- A track that has not said anything follows the other two, and the script cannot turn the
-- feature on by itself: with the surface's toggle off nothing happens on a track that has
-- not asked for it, however the script is set.
export.TRACK_EXT = "P_EXT:autoArticulation"

-- What the track says: true, false, or nothing where it has not said.
function export.trackSetting(track)
    if not (track and reaper and reaper.GetSetMediaTrackInfo_String) then return nil end
    local ok, said = reaper.GetSetMediaTrackInfo_String(track, export.TRACK_EXT, "", false)
    if not ok or said == nil or said == "" then return nil end
    return said == "1"
end

-- Saying it, or taking back what was said: nil puts the track back to following the
-- script and the surface.
function export.setTrackSetting(track, value)
    if not (track and reaper and reaper.GetSetMediaTrackInfo_String) then return end
    local said = value == nil and "" or (value and "1" or "0")
    reaper.GetSetMediaTrackInfo_String(track, export.TRACK_EXT, said, true)
end

-- Whether a note on this track gets an articulation chosen for it.
--
-- Each of the three is read as "not false", so a setting written before it existed, or
-- not written at all, is the one that was there before: on.
function export.runs(surfaceSays, scriptSays, trackSays)
    if trackSays ~= nil then return trackSays and true or false end
    return surfaceSays ~= false and scriptSays ~= false
end

--------------------------------------------------------------------------------
-- Which kind an articulation is
--------------------------------------------------------------------------------

-- The words of a name, lower case, letters and digits only: a name is written "Spicc.",
-- "Staccato (short)", "Long/Sus" -- the punctuation between the words is not part of them.
local function wordsOf(text)
    local words = {}
    for word in tostring(text or ""):lower():gmatch("[%a%d]+") do
        words[#words + 1] = word
    end
    return words
end

-- Which kind an icon belongs to, or nothing where it belongs to none.
function export.kindFromIcon(icon)
    icon = tostring(icon or ""):lower()
    if icon == "" then return nil end
    for kind, family in ipairs(export.ICONS) do
        for _, name in ipairs(family) do
            if icon == name or icon:sub(1, #name + 1) == name .. "-" then return kind end
        end
    end
    return nil
end

-- Which kind a name reads as, by the words it is looked for under. The group is asked only
-- where the name says nothing, the same way the icon guesser asks it: half a library is in
-- a group called "Long", which is a fair answer for an articulation called "Nr. 3" and a
-- poor one for one called "Spiccato".
function export.kindFromName(title, group, names)
    names = names or export.NAMES
    for _, text in ipairs({ title or "", group or "" }) do
        for _, word in ipairs(wordsOf(text)) do
            for kind, looked in ipairs(names) do
                for _, under in ipairs(looked) do
                    if word:sub(1, #under) == under then return kind end
                end
            end
        end
    end
    return nil
end

-- Which kind one row of a map is: what it says, then its icon, then its name.
-- Read either way round: the Creator holds a map as the rows the user typed, with the
-- column names on them -- Title, Group, Icon, AutoArt -- and the script holds the same
-- articulations as the reader built them, named in lower case. One function answers for
-- both, rather than the script getting a second one that could answer differently.
function export.kindOf(row, names)
    return export.kindSaid(row) or export.kindGuessed(row, names)
end

-- Only what the column says, which is the user's own answer and is never overruled.
function export.kindSaid(row)
    if type(row) ~= "table" then return nil end
    local said = tonumber(row[export.FIELD] or row.autoArt)
    if said and said >= 1 and said <= export.KINDS then return math.floor(said) end
    return nil
end

-- Only the guess: the icon, then the name. What a row with nothing in the column is
-- worth, which is a good deal less than what one with something in it is worth.
function export.kindGuessed(row, names)
    if type(row) ~= "table" then return nil end
    return export.kindFromIcon(row.Icon or row.icon)
        or export.kindFromName(row.Title or row.title, row.Group or row.group, names)
end

--------------------------------------------------------------------------------
-- The answer
--------------------------------------------------------------------------------

-- Which kind a note of this length is, 1 to 4.
function export.kindForLength(seconds, slots)
    slots = slots or export.SLOTS
    for kind, under in ipairs(slots) do
        if seconds < under then return kind end
    end
    return #slots + 1
end

-- The articulation to give a note of this length: the first of its own kind the map has,
-- or failing that the first of the nearest longer kind.
--
-- Falling to a longer kind rather than to nothing is the point of the whole feature: a map
-- with no spiccato in it still has to play a short note with something, and the next kind
-- up is the nearest thing to what was asked for. A map with nothing of any kind at or above
-- the one asked for answers nothing, and the caller leaves the articulation alone.
-- Two passes, not one: a number in the column beats a guess wherever the two sit in the
-- table. Walking once and taking the first row of each kind meant a row further up that
-- was only guessed at won over the row the user had actually numbered -- a map whose
-- Marcato Spizz is drawn with the spiccato icon handed every short note its Marcato
-- Spizz, while the Spiccato with a 1 against it sat further down and was never reached.
function export.forLength(rows, seconds, slots, names, isArticulation)
    local said, guessed = {}, {}
    for row = 1, #(rows or {}) do
        local entry = rows[row]
        if type(entry) == "table" and (not isArticulation or isArticulation(row)) then
            local kind = export.kindSaid(entry)
            if kind then
                if not said[kind] then said[kind] = row end
            else
                kind = export.kindGuessed(entry, names)
                if kind and not guessed[kind] then guessed[kind] = row end
            end
        end
    end
    for kind = export.kindForLength(seconds, slots), export.KINDS do
        local at = said[kind] or guessed[kind]
        if at then return at, kind end
    end
    return nil
end

--------------------------------------------------------------------------------
-- Filling the column in
--------------------------------------------------------------------------------

-- What the column should say for a map that has never said it: the first articulation of
-- each kind, by its icon or its name, one of each.
--
-- Answers row -> number for the rows to write, which is what the Creator writes when the
-- column is added. Rows that already say a number keep it, and a number already spoken for
-- is not handed out twice.
function export.fill(rows, isArticulation, names)
    local taken, filled = {}, {}
    for row = 1, #(rows or {}) do
        local entry = rows[row]
        if type(entry) == "table" and (not isArticulation or isArticulation(row)) then
            local said = tonumber(entry[export.FIELD])
            if said and said >= 1 and said <= export.KINDS then taken[math.floor(said)] = true end
        end
    end
    for row = 1, #(rows or {}) do
        local entry = rows[row]
        if type(entry) == "table" and (not isArticulation or isArticulation(row)) then
            local said = tonumber(entry[export.FIELD])
            if not said then
                local kind = export.kindFromIcon(entry.Icon)
                    or export.kindFromName(entry.Title, entry.Group, names)
                if kind and not taken[kind] then
                    taken[kind] = true
                    filled[row] = kind
                end
            end
        end
    end
    return filled
end

-- Which other rows hold a number, so that giving it to one takes it from them.
--
-- One of each is the whole of this column: four numbers for four kinds, and a number on two
-- articulations would leave one of them unreachable. The Stream Deck index and the Keyboard
-- Trigger move a clashing one along to the next free slot instead (unique_slots.lua), which
-- there are only four of here -- so it is taken away rather than moved.
function export.heldBy(rows, number, except, isArticulation)
    local holders = {}
    number = tonumber(number)
    if not number then return holders end
    for row = 1, #(rows or {}) do
        local entry = rows[row]
        if row ~= except and type(entry) == "table"
           and (not isArticulation or isArticulation(row))
           and tonumber(entry[export.FIELD]) == number then
            holders[#holders + 1] = row
        end
    end
    return holders
end

return export
