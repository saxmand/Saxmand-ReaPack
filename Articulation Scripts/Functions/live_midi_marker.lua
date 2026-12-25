-- @noindex
-- The "Live MIDI marker" input-FX effect, and installing it.
--
-- An articulation script cannot otherwise tell a note played live from a note coming off
-- the timeline, and it has to: a timeline note has been pulled early by PDC and must be
-- put back, while a live note arrived when it arrived and must go straight out. Guessing
-- from "no articulation text recently" gets playback wrong.
--
-- Input FX only ever see live input -- never the track's own items -- so an effect there
-- can note what was really played. It writes each event, with the time, into a ring in
-- shared memory for its own track, and the articulation script in the same track's FX
-- chain looks the incoming event up. Same idea as IX Link's live MIDI marker.
--
-- The source lives here rather than as a packaged effect so that installing it is the
-- same act as writing a generated articulation script: into REAPER/Effects/Articulation
-- Scripts, by the code that needs it.

local export = {}

-- The file it is written to.
export.name = "Saxmand_Articulation - Live MIDI marker (input FX)"

export.gmem = "SaxmandArticulationLive"

-- Kept in step with the reader the generator emits. Raise it when the layout changes, and
-- an older copy on disk is replaced.
--
-- 2: the marker says it is running, every block, in the slot after the counter. A script
--    reads the marker when it is there and falls back to the transport when it is not,
--    and before this there was nothing to tell those two apart -- a region nobody has
--    written to and a region whose marker has simply not been played yet look the same.
export.version = 2

export.source = [[
desc:Saxmand Articulation - Live MIDI marker (input FX)
//version:2
// Put this in the track's INPUT FX chain, with an articulation script in the track's own
// FX chain. Input FX only see live input, never the track's items, so what passes through
// here is by definition played rather than played back.
//
// Every event goes through unchanged, and a copy is noted with the time in shared memory
// for this track. The articulation script looks each incoming event up: one it finds was
// played live and goes straight out, one it does not came off the timeline and is put back
// where it belongs, undoing the shift PDC applied to it.
//
// The pair find each other by the track they sit on. There is nothing to set up.

options:no_meter gmem=SaxmandArticulationLive

in_pin:none
out_pin:none

@init
// One region per track. Within a region:
//   base+0     how many events have been noted
//   base+1     the last time this marker ran, so a script can tell it is there
//   base+4...  a ring of RING entries: status, data1, data2, time in seconds
RING = 255;
REGION = 1024;
REGIONS = 1024;
ext_noinit = 1;
next_check = 0;
trk = -3;

function region_of(t) ( ((t + 3) % REGIONS) * REGION; );

@block
now = time_precise();
now >= next_check ? (
  trk = get_host_placement();        // follows the track if tracks are moved
  base = region_of(trk);
  next_check = now + 0.25;
);
// Every block, whether anything was played or not: this is how the script on the track
// knows there is a marker in front of it at all. Without it an unplayed marker and no
// marker look exactly alike, and the script would guess when it had no need to.
gmem[base + 1] = now;
while (midirecv(ofs, m1, m2, m3)) (
  w = gmem[base];
  p = base + 4 + (w % RING) * 4;
  gmem[p] = m1;
  gmem[p + 1] = m2;
  gmem[p + 2] = m3;
  gmem[p + 3] = now;
  gmem[base] = w + 1;
  midisend(ofs, m1, m2, m3);
);

@gfx 300 30
gfx_clear = 0;
gfx_r = gfx_g = gfx_b = 0.85;
gfx_x = 8; gfx_y = 8;
trk >= 0 ? gfx_printf("Articulation live MIDI marker - track %d", trk + 1)
         : gfx_drawstr(trk == -1 ? "Articulation live MIDI marker - master track"
                                 : "Articulation live MIDI marker - not on a track");
]]

-- What to look for in a track's FX list.
--
-- REAPER reports an effect by its desc line, not by its file name, and those differ here
-- by the underscore -- so matching on the file name found nothing, and the marker was
-- neither recognised as already there nor ever removed.
--
-- Taken out of the desc itself rather than written again here, so the two cannot drift
-- apart. It has to be the WHOLE desc: this is not the only live MIDI marker there is.
-- IX Link ships one called "IX Link - Live MIDI marker (input FX)", and matching on the
-- tail the two share meant finding IX Link's and calling it ours -- so a track carrying
-- it never got ours, and, far worse, the sweep below deleted IX Link's input FX from any
-- selected track that had no articulation script on it. Selecting such a track with the
-- Background Server running was enough.
export.match = export.source:match("desc:%s*(.-)%s*\n")
assert(export.match and export.match ~= "", "the marker's desc line could not be read")

-- Where the generated articulation scripts go, so the marker sits beside them.
local function effectsFolder()
    local seperator = package.config:sub(1, 1)
    return reaper.GetResourcePath() .. seperator .. "Effects" .. seperator ..
           "Articulation Scripts" .. seperator
end

function export.path()
    return effectsFolder() .. export.name .. ".jsfx"
end

-- The name TrackFX_AddByName wants, relative to the Effects folder.
function export.fxName()
    return "Articulation Scripts/" .. export.name
end

-- Writes it if it is missing, or if the copy on disk is older than this one. Returns
-- true when the file is there afterwards.
function export.ensureInstalled()
    local path = export.path()
    local existing = io.open(path, "r")
    if existing then
        local head = existing:read(400) or ""
        existing:close()
        local onDisk = tonumber(head:match("//version:(%d+)")) or 0
        if onDisk >= export.version then return true end
    end

    reaper.RecursiveCreateDirectory(effectsFolder(), 0)
    local file, err = io.open(path, "w")
    if not file then
        reaper.ShowMessageBox(
            "Could not write the live MIDI marker effect.\n\n" .. path .. "\n\n" .. tostring(err),
            "Articulation Scripts", 0)
        return false
    end
    file:write(export.source)
    file:close()
    return true
end

-- Input FX are addressed by their index plus this.
local INPUT_FX = 0x1000000

-- REAPER's "Auto-float UI for FX created via FX browser" (Preferences > Plug-ins; the
-- reaper.ini setting fxfloat_focus, bit 4). Held off while the marker is added, or its
-- window opens over whatever the user was doing -- it is a thing that works in the
-- background and has nothing to show.
--
-- Put back to what it was afterwards, read fresh rather than writing the old number back
-- in case something else changed another bit meanwhile. Without SWS, whose config
-- functions these are, nothing is touched either way.
local function withoutAutoFloat(add)
    local get, set = reaper.SNM_GetIntConfigVar, reaper.SNM_SetIntConfigVar
    if not (get and set) then return add() end

    local value = get("fxfloat_focus", -1)
    local wasOn = (value & 4) == 4
    if wasOn then set("fxfloat_focus", value & ~4) end

    local ok, result = pcall(add)

    if wasOn then set("fxfloat_focus", get("fxfloat_focus", -1) | 4) end
    if not ok then error(result, 0) end
    return result
end

-- Where it sits in the track's input FX chain, or nil. Walked by name rather than asked
-- for by TrackFX_AddByName, whose return for an input FX is not worth depending on.
function export.indexOnTrack(track)
    if not track then return nil end
    local count = reaper.TrackFX_GetRecCount and reaper.TrackFX_GetRecCount(track) or 0
    for i = 0, count - 1 do
        local _, name = reaper.TrackFX_GetFXName(track, INPUT_FX + i)
        -- The whole desc, so another plug-in whose name ends the same way is not
        -- mistaken for this one and deleted.
        if name and name:find(export.match, 1, true) then return i end
    end
    return nil
end

-- Puts it in the track's input FX chain, if it is not already there. Input FX is what the
-- true flag on TrackFX_AddByName asks for.
function export.addToTrack(track)
    if not track then return false end
    if export.indexOnTrack(track) then return true end
    if not export.ensureInstalled() then return false end

    return withoutAutoFloat(function()
        -- A positive instantiate adds it only if it is not already there, so this cannot
        -- stack up a second copy even if the walk above missed one.
        return reaper.TrackFX_AddByName(track, export.fxName(), true, 1) >= 0
    end)
end

-- Whether anything on the track reads what the marker writes.
--
-- An articulation script does. So does "Live MIDI only", which is the other half of the
-- marker and is how a track linked to Instrument X hears what is played in on it -- such a
-- track has no script and never will, and taking the marker off it would leave the
-- blocker letting nothing through at all.
local function anythingReadsTheMarker(track)
    for fx = 0, reaper.TrackFX_GetCount(track) - 1 do
        local _, name = reaper.TrackFX_GetFXName(track, fx)
        if name and name:find("(Articulation Script)", 1, true) then return true end
    end
    -- Required here rather than at the top of the file: live_midi_only takes the name of
    -- the shared memory from this module, so the two cannot both ask for each other as
    -- they load.
    return require("live_midi_only").indexOnTrack(track) ~= nil
end

-- A track with nothing on it that reads the marker has no use for one, so the marker
-- goes. Assigning a script takes care of the case where one is there but does not want
-- it; this is for the one left behind after a script was simply deleted.
--
-- Only the selected tracks, which is where the user is working, and not on every pass.
local lastSweep = 0
function export.sweepSelectedTracks()
    local now = reaper.time_precise()
    if now - lastSweep < 0.5 then return end
    lastSweep = now

    for i = 0, reaper.CountSelectedTracks(0) - 1 do
        local track = reaper.GetSelectedTrack(0, i)
        if track and export.indexOnTrack(track) and not anythingReadsTheMarker(track) then
            export.removeFromTrack(track)
        end
    end
end

-- Taken off again when a script that does not use it is put on the track, so turning the
-- setting off and reassigning is enough to be rid of it.
function export.removeFromTrack(track)
    local index = export.indexOnTrack(track)
    if not index then return false end
    return reaper.TrackFX_Delete(track, INPUT_FX + index) and true or false
end

return export
