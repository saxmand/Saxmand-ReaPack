-- @noindex
-- Instrument X's own tracks, made in REAPER.
--
-- This is the other end of the link from everything else here. The rest of the system
-- assumes Instrument X is already running with a project in it and the bridge reporting
-- its tracks; this is for the moment before that, when there is nothing to link to yet
-- because Instrument X has not been put on a track at all.
--
-- Two plugins come in the box, and they do different things:
--
--   the ARA plugin   edits the audio of the items on the track it sits on
--   the plugin       an instrument: plays MIDI, and can hand each of its instruments
--                    out on its own pair of channels
--
-- "ARA+Plugin" is both, in that order, which is the arrangement Instrument X's own
-- documentation asks for: the ARA plugin first so it sees the items, the instrument after
-- it in the chain.
--
-- Multi out is the instrument's: each of its instruments comes out on its own stereo
-- pair, 1/2, 3/4, 5/6 and so on, and each wants a track of its own in REAPER so it can be
-- mixed, linked and named by itself. Three things make that work, and all three are done
-- here: the main track is given enough channels to carry them, its own send to the parent
-- is switched off so pair 1/2 is not heard twice, and each instrument track takes its pair
-- as a receive.
--
-- How many instruments actually come out of those channels is Instrument X's own setting,
-- inside the plugin. This lays the tracks out for it; it cannot turn multi out on from
-- out here.

local export = {}

local r = reaper

-- Required where it is used rather than here: this module is loaded by the setup menu,
-- which is what holds the core, and asking for it at the top would be the two of them
-- loading each other.
local function core() return require("instrument_x_setup").core end

-- The two plugins, as REAPER's FX list has them. Dreamtonics' own names, with the
-- vendor's, which is what the browser shows.
export.ARA = "Instrument X ARA Plugin"
export.PLUGIN = "Instrument X Plugin"

-- What the main track is called before anything knows better. Linking it to an Instrument
-- X track renames it, if "Rename REAPER track to the same name" is on.
export.MAIN_NAME = "Instrument X"

-- Adds one of them, trying each spelling REAPER might answer to -- most exact first, so
-- the vendor's own entry is taken over anything else called the same.
--
-- The names here do not overlap: "Instrument X Plugin" is not part of "Instrument X ARA
-- Plugin", so asking for one never lands the other.
local function add_fx(track, name)
    for _, spelling in ipairs({
        "VST3: " .. name .. " (Dreamtonics Co., Ltd.)",
        "VST3: " .. name,
        name,
    }) do
        local at = r.TrackFX_AddByName(track, spelling, false, -1)
        if at >= 0 then return at end
    end
    return nil
end

local function new_track(at, name)
    r.InsertTrackAtIndex(at, true)
    local track = r.GetTrack(0, at)
    if track and name then r.GetSetMediaTrackInfo_String(track, "P_NAME", name, true) end
    return track
end

-- opts = { ara = true, plugin = true, instruments = 4 | 8 | 16 | nil }
--
-- Returns true, or false and what went wrong. Nothing is left behind by a failure: a
-- plugin that is not installed takes its half-built track with it.
function export.add(opts)
    opts = opts or {}
    local count = tonumber(opts.instruments)

    r.Undo_BeginBlock2(0)
    r.PreventUIRefresh(1)

    local at = r.CountTracks(0)
    local main = new_track(at, export.MAIN_NAME)
    if not main then
        r.PreventUIRefresh(-1)
        r.Undo_EndBlock2(0, "Instrument X: add track", -1)
        return false, "REAPER would not make a track."
    end

    -- The chain, in the order Instrument X wants it.
    local chain = {}
    if opts.ara then chain[#chain + 1] = export.ARA end
    if opts.plugin then chain[#chain + 1] = export.PLUGIN end
    local plugin_at
    for _, which in ipairs(chain) do
        local fx = add_fx(main, which)
        if not fx then
            -- REAPER does not have it after all, whatever its plugin list said when that
            -- was last read: asked again next time, so a rescan is enough to put the
            -- offers back without restarting anything.
            core().forget_installed()
            r.DeleteTrack(main)
            r.PreventUIRefresh(-1)
            r.Undo_EndBlock2(0, "Instrument X: add track", -1)
            return false, "'" .. which .. "' is not in REAPER's FX list.\n\n" ..
                "Install Instrument X, then rescan the plugin folders in\n" ..
                "Preferences > Plug-ins > VST."
        end
        if which == export.PLUGIN then plugin_at = fx end
    end

    local made = { main }
    if count and count > 0 then
        -- Room for every pair, and the main track's own output out of the way: its
        -- channels 1/2 are instrument 1, which has a track of its own below.
        r.SetMediaTrackInfo_Value(main, "I_NCHAN", count * 2)
        r.SetMediaTrackInfo_Value(main, "B_MAINSEND", 0)
        for i = 1, count do
            local child = new_track(at + i, ("%s %d"):format(export.MAIN_NAME, i))
            if child then
                local send = r.CreateTrackSend(main, child)
                -- The pair this instrument comes out on, counted from zero: 0 is 1/2, 2
                -- is 3/4, and the channel count left at zero means stereo.
                r.SetTrackSendInfo_Value(main, 0, send, "I_SRCCHAN", (i - 1) * 2)
                r.SetTrackSendInfo_Value(main, 0, send, "I_DSTCHAN", 0)
                made[#made + 1] = child
            end
        end
    end

    r.PreventUIRefresh(-1)
    r.Undo_EndBlock2(0, count and ("Instrument X: add track with %d instruments"):format(count)
                        or "Instrument X: add track", -1)

    -- The track that was just made is the one in front of the user now, and the surfaces
    -- follow the selection, so this is also what they come back showing.
    r.SetOnlyTrackSelected(main)
    r.TrackList_AdjustWindows(false)
    r.UpdateArrange()

    -- The instrument's own window, which is where multi out is turned on and the
    -- instruments are chosen. Nothing to show for the ARA plugin on its own: it has
    -- nothing to work on until there is an item on the track.
    if plugin_at then r.TrackFX_Show(main, plugin_at, 3) end

    return true, nil, made
end

return export
