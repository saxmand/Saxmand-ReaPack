-- @noindex
-- A dummy instrument on a track linked to Instrument X.
--
-- Instrument X plays a linked track's notes itself, so the track does not need an
-- instrument and must not have a plain one: the part would sound twice. But a part still
-- has to be playable in from the keyboard, and that is what this is for.
--
-- The instrument goes in a container with "Live MIDI only" in front of it, and the track
-- gets "Live MIDI marker" in its input FX. The marker notes every event that really
-- arrived from the keyboard; the blocker lets only those through. So the instrument hears
-- what is played and never what is written: the items on the track reach Instrument X and
-- nothing else.
--
-- Both halves are the articulation system's own, the same pair an articulation script
-- uses, so a track carries one marker rather than one for each thing that wants one.
--
-- "Add dummy instrument" asks which instrument first (instrument_picker.lua: a search
-- field in the surface's own window, instruments only), then builds the whole thing in one
-- go and leaves one window open -- the instrument's. The container and the blocker are
-- plumbing and nobody wants to look at them.
--
-- watch() keeps the arrangement right afterwards, which is also what repairs it: delete
-- the blocker, or add a second effect above it, and it goes back where it belongs. It is
-- what an empty container built the old way relies on too (add() with no instrument, which
-- is REAPER's own Add FX browser), and that path is still there for a REAPER too old to
-- list what is installed.

local export = {}

local r = reaper
local live_midi_only = require("live_midi_only")
local live_midi_marker = require("live_midi_marker")
local C = require("instrument_x_setup").core

-- What the container is called. REAPER names a new one "Container"; this is written over
-- it so the track's chain says what the thing is for, and so this can find it again.
export.containerName = "Dummy instrument"

-- An effect's name as the chain shows it, which for a renamed one is the new name.
local function nameOf(track, at)
    local ok, renamed = r.TrackFX_GetNamedConfigParm(track, at, "renamed_name")
    if ok and renamed and renamed ~= "" then return renamed end
    local _, name = r.TrackFX_GetFXName(track, at)
    return name or ""
end

-- Where the dummy instrument's container sits in the track's chain, or nil.
function export.containerOn(track)
    if not track then return nil end
    for i = 0, r.TrackFX_GetCount(track) - 1 do
        if live_midi_only.containerCount(track, i) and nameOf(track, i) == export.containerName then
            return i
        end
    end
    return nil
end

-- Where the instrument sits inside the container, or nil while the container is still
-- empty. Looked for inside the container rather than anywhere on the track: a track can
-- already be carrying effects of its own, and the first of those is not this.
function export.instrumentIn(track)
    local at = export.containerOn(track)
    if not at then return nil end
    for child = 1, live_midi_only.containerCount(track, at) or 0 do
        local address = live_midi_only.inContainer(track, at + 1, child)
        local _, name = r.TrackFX_GetFXName(track, address)
        if not (name or ""):find(live_midi_only.match, 1, true) then return address end
    end
    return nil
end

-- Brings it up: the instrument, floating. Not the container it sits in -- that window is
-- a list of two things, one of which is the blocker, and neither is what anybody opened
-- it to see.
--
-- While the container is still empty there is no instrument to show, and that window IS
-- the question: it is REAPER's Add FX browser, which is how one gets in there.
function export.show(track)
    local at = export.instrumentIn(track) or export.containerOn(track)
    if not at then return false end
    r.TrackFX_Show(track, at, 3)
    return true
end

-- Whether a track can be given one. A track running Instrument X is already hearing the
-- part, so a second instrument on it would play everything twice -- and that is exactly
-- the track somebody is most likely to link, because it is the one in front of them.
function export.allowedOn(track)
    if not track then return false, "No track" end
    if C.has_ix_plugin(track) then
        return false, "Instrument X is on this track and already plays the part"
    end
    if export.containerOn(track) then
        return false, "This track already has one"
    end
    return true
end

-- Makes the container, puts `instrument` in it behind the blocker, and floats it.
--
-- `instrument` is a row from instrument_picker: { add, ident, format } -- `add` is the
-- name REAPER knows it by, and `ident` is its file, which is what a JSFX answers to when
-- its name does not.
--
-- With no instrument the container is left empty on purpose and opened: an empty FX chain
-- is what makes REAPER show its own Add FX browser, so opening it is that browser. The
-- blocker goes in once there is something to block, which is watch()'s job either way.
function export.add(track, instrument)
    local allowed, why = export.allowedOn(track)
    if not allowed then return false, why end

    -- Written to disk before anything is added, so a container is never opened for an
    -- instrument whose blocker then turns out not to exist.
    if not live_midi_only.ensureInstalled() then return false, "could not write the blocker" end
    if not live_midi_marker.addToTrack(track) then return false, "could not add the live MIDI marker" end

    local at = r.TrackFX_AddByName(track, "Container", false, -1)
    if at < 0 then return false, "could not add a container" end
    r.TrackFX_SetNamedConfigParm(track, at, "renamed_name", export.containerName)

    if not instrument then
        r.TrackFX_Show(track, at, 3)
        return true
    end

    -- Added at the top of the chain and moved in, which is how the blocker gets in as
    -- well: an effect inside a container has an address of its own, and nothing adds
    -- straight to one.
    local added = r.TrackFX_AddByName(track, instrument.add, false, -1)
    if added < 0 and instrument.ident and instrument.ident ~= "" then
        added = r.TrackFX_AddByName(track,
            instrument.format == "JS" and ("JS:" .. instrument.ident) or instrument.ident,
            false, -1)
    end
    if added < 0 then
        r.TrackFX_Delete(track, at)
        return false, "REAPER would not add '" .. tostring(instrument.add) .. "'"
    end
    -- Adding at the top level left the container where it was, and made the chain one
    -- longer -- which is what a container address is counted in.
    at = export.containerOn(track) or at
    r.TrackFX_CopyToTrack(track, added, track, live_midi_only.inContainer(track, at + 1, 1), true)

    -- And the blocker in front of it.
    export.watch(track)

    -- One window left open: the instrument's. Everything that went in before it is
    -- plumbing, and REAPER opens a window for a plugin as it is added.
    at = export.containerOn(track) or at
    local instrumentAt = export.instrumentIn(track)
    r.TrackFX_Show(track, at, 0)        -- the chain window
    r.TrackFX_Show(track, at, 2)        -- the container's own
    local blocker = live_midi_only.indexOnTrack(track)
    if blocker then r.TrackFX_Show(track, blocker, 2) end
    if instrumentAt then r.TrackFX_Show(track, instrumentAt, 3) end
    return true
end

-- Keeps the arrangement right once there is an instrument in the container: the blocker
-- first inside it, and the marker in the track's input FX.
--
-- Does nothing while the container is still empty -- that is the user picking an
-- instrument, and an effect appearing in front of the browser would be in the way.
-- Returns true when it changed something.
function export.watch(track)
    local at = export.containerOn(track)
    if not at then return false end
    local held = live_midi_only.containerCount(track, at) or 0
    if held == 0 then return false end

    local first = live_midi_only.inContainer(track, at + 1, 1)
    if nameOf(track, first):find(live_midi_only.match, 1, true) then
        -- Already in front. The marker is still worth asking about: it lives in the input
        -- FX chain, which is a different list and can be emptied on its own.
        if not live_midi_marker.indexOnTrack(track) then
            return live_midi_marker.addToTrack(track)
        end
        return false
    end

    local where = live_midi_only.indexOnTrack(track)
    if not where then
        if not live_midi_only.ensureInstalled() then return false end
        where = r.TrackFX_AddByName(track, live_midi_only.fxName(), false, -1)
        if where < 0 then return false end
        -- Adding at the top level moved nothing else, so the container is where it was --
        -- but the chain is one longer, which is what a container address is counted in.
        at = export.containerOn(track) or at
        first = live_midi_only.inContainer(track, at + 1, 1)
    end

    local moved = r.TrackFX_CopyToTrack(track, where, track, first, true)
    live_midi_marker.addToTrack(track)
    return moved ~= false
end

-- Takes it off again: the container with whatever is in it, and the marker when nothing
-- else on the track reads it. The marker is swept by live_midi_marker itself, so it is
-- left for that rather than guessed at here.
function export.remove(track)
    local at = export.containerOn(track)
    if not at then return false end
    return r.TrackFX_Delete(track, at) and true or false
end

-- What the container holds, for a menu to say. nil when there is none.
function export.describe(track)
    local at = export.containerOn(track)
    if not at then return nil end
    local held = live_midi_only.containerCount(track, at) or 0
    local names = {}
    for child = 1, held do
        local name = nameOf(track, live_midi_only.inContainer(track, at + 1, child))
        if not name:find(live_midi_only.match, 1, true) then
            -- Without the format in front of it or the maker after it, the way the
            -- picker lists it: the menu line is already long enough.
            local short = name:gsub("^%S+:%s*", "")
            names[#names + 1] = (short:gsub("%s*%([^()]*%)%s*$", ""))
        end
    end
    if #names == 0 then return "nothing in it yet" end
    return table.concat(names, ", ")
end

return export
