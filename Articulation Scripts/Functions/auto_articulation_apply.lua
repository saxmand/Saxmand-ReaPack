-- @noindex
-- Giving a recorded note the articulation its length calls for.
--
-- auto_articulation.lua answers which articulation a note of a given length should have.
-- This is the part that notices there are notes to ask about, and writes the answer onto
-- them.
--
-- Which notes:
--
--   * the ones in an item that was not on the track a moment ago -- a recording, or notes
--     dropped in from retrospective MIDI. Those are the notes whose length was played.
--   * and only once the transport has stopped recording. An item being recorded into
--     grows, and a note's length is not its length until the key has been let go.
--
-- Not notes drawn or stepped into an item that was already there: their length is
-- whatever the grid said, which means nothing about how they are to be played. "Add
-- current articulation to new notes" goes on deciding those.
--
-- And not a take where any note already carries an articulation: that is the user's own
-- doing -- keyswitches played into the take, live articulations, the current articulation
-- being put on new notes -- and once they have named anything in that pass themselves,
-- this is ignored and their naming stands. A take is taken whole here, not note by note:
-- naming the gaps between what they did would be a third system nobody asked for.

local export = {}
local auto = require("auto_articulation")
local file_handling = require("file_handling")

-- The items the track already had, so that only ones that appear after this are asked
-- about. Kept per track, and thrown away when the track changes: an item that was there
-- before is not new, whichever track you came from.
local seenOn = nil
local seenItems = {}
-- Items that turned up while the transport was recording, waiting for it to stop.
local pending = {}

-- An item by name rather than by pointer: a pointer is reused once the item it stood for
-- is gone, and an item that takes a dead one's place would then read as one already seen.
local function guidOf(item)
    local ok, guid = reaper.GetSetMediaItemInfo_String(item, "GUID", "", false)
    if ok and guid ~= "" then return guid end
    return tostring(item)
end

-- What a note already says, if anything. The same read change_articulation does, kept
-- here rather than borrowed: this has to answer before anything is written, and a module
-- that is not loaded would answer "nothing" and let a take be renamed over.
local function textOnNote(take, channel, ppq, pitch)
    local index = 0
    while true do
        local ok, _, _, at, kind, msg = reaper.MIDI_GetTextSysexEvt(take, index)
        if not ok then return nil end
        if kind == 15 then
            local what, onChannel, onPitch, said =
                msg:match('(%S+) (%d+) (%d+) text%s+"?([^"]+)"?')
            if what == "NOTE" and tonumber(onChannel) == channel
               and tonumber(at) == ppq and tonumber(onPitch) == pitch then
                return said
            end
        end
        index = index + 1
    end
end

local function recording()
    return reaper.GetPlayState() & 4 == 4
end

-- Whether anything in this take already says what it is.
local function alreadyNamed(take)
    local _, notes = reaper.MIDI_CountEvts(take)
    for index = 0, notes - 1 do
        local ok, _, _, ppq, _, channel, pitch = reaper.MIDI_GetNote(take, index)
        if ok and textOnNote(take, channel, ppq, pitch) then return true end
    end
    return false
end

-- One take's notes, each given the articulation the playing calls for.
--
-- nameFor is given the articulation and the layer it is in, and answers the text the note
-- should carry -- every other layer as the sliders have it, this one as it was chosen.
--
-- All of the notes are read before any of them is named: a note's own length is not the
-- whole of what was played. Notes held into one another are a legato phrase, and whether
-- this note is one of them is a question about the notes around it.
local function nameTake(take, arts, nameFor, slots, names, chordWithin, joinWithin)
    if alreadyNamed(take) then return 0 end

    local _, notes = reaper.MIDI_CountEvts(take)
    local read = {}
    for index = 0, notes - 1 do
        local ok, selected, muted, ppq, endPpq, channel, pitch = reaper.MIDI_GetNote(take, index)
        if ok then
            read[#read + 1] = { selected = selected, muted = muted, ppq = ppq,
                                endPpq = endPpq, channel = channel, pitch = pitch,
                                -- Where it starts and where it stops, in seconds as they
                                -- are heard: the chord window and the gap that still counts
                                -- as a phrase are spans of time, and ticks are not.
                                at = reaper.MIDI_GetProjTimeFromPPQPos(take, ppq),
                                ends = reaper.MIDI_GetProjTimeFromPPQPos(take, endPpq) }
        end
    end
    local held = auto.overlaps(read, chordWithin, joinWithin)

    local written = 0
    for index, note in ipairs(read) do
        -- In seconds as they are heard: project time takes the tempo and the take's own
        -- play rate with it, which ticks do not.
        local seconds = note.ends - note.at
        local row = auto.forLength(arts, seconds, slots, names, nil, held[index])
        local art = row and arts[row]
        local name = art and nameFor(art.articulation, art.layer)
        if name and name ~= "" then
            reaper.MIDI_InsertTextSysexEvt(take, note.selected, note.muted, note.ppq, 15,
                file_handling.noteText(note.channel, note.pitch, name), true)
            written = written + 1
        end
    end
    if written > 0 then
        reaper.MIDI_Sort(take)
        -- The same tidying every other writer of note text does, so a take named here
        -- shows in the text lane like one named any other way.
        local mirror = _G.mirror_notation_to_unique_text_events
        if type(mirror) == "function" then mirror(take) end
    end
    return written
end

local function nameItem(item, arts, nameFor, slots, names, chordWithin, joinWithin)
    local written = 0
    for t = 0, reaper.CountTakes(item) - 1 do
        local take = reaper.GetTake(item, t)
        if take and reaper.TakeIsMIDI(take) then
            written = written + nameTake(take, arts, nameFor, slots, names,
                                          chordWithin, joinWithin)
        end
    end
    return written
end

-- Called once a loop with whatever the server is looking at.
--
-- arts is the script's articulations in order, as the reader built them; nameFor composes
-- the text for one of them. runs says whether this track wants any of this -- asked by
-- the caller, which is the one holding the map's own setting.
--
-- legatoMs is the script's own "Max time to reset legato", in milliseconds, which is how
-- far apart two notes may be and still be one phrase. The caller has the map's settings
-- and this does not; a map that carries none leaves it nil. See auto.joinWithin.
--
-- Answers how many notes were named, which is nothing nearly every time it is called.
function export.watch(track, arts, nameFor, runs, legatoMs)
    if not track or type(arts) ~= "table" or #arts == 0 then
        seenOn = nil
        return 0
    end

    local count = reaper.CountTrackMediaItems(track)

    -- A track just come to: everything on it was there before this was looking, so none
    -- of it is new. Without this, switching tracks would name a whole take at a time.
    if track ~= seenOn then
        seenOn = track
        seenItems = {}
        pending = {}
        for i = 0, count - 1 do
            seenItems[guidOf(reaper.GetTrackMediaItem(track, i))] = true
        end
        return 0
    end

    for i = 0, count - 1 do
        local item = reaper.GetTrackMediaItem(track, i)
        local guid = guidOf(item)
        if not seenItems[guid] then
            seenItems[guid] = true
            pending[#pending + 1] = item
        end
    end

    -- An item being recorded into is still being played: its last note has no length yet.
    if #pending == 0 or recording() then return 0 end

    -- Asked after the items have been noticed, not before: with this off, what is already
    -- on the track still has to stop counting as new, or switching it on would name
    -- everything recorded while it was off.
    local waiting = pending
    pending = {}
    if not runs then return 0 end

    local slots, names = auto.storedSlots(), auto.storedNames()
    local chordWithin = auto.storedChord()
    local joinWithin = auto.joinWithin(legatoMs)
    local written = 0
    for _, item in ipairs(waiting) do
        if reaper.ValidatePtr2(0, item, "MediaItem*") then
            written = written + nameItem(item, arts, nameFor, slots, names, chordWithin,
                                         joinWithin)
        end
    end
    return written
end

-- Forgetting what it has seen, for a test or for a script that has just been loaded.
function export.forget()
    seenOn = nil
    seenItems = {}
    pending = {}
end

return export
