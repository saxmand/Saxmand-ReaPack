-- @noindex
-- The "Live MIDI only" track-FX effect, and installing it.
--
-- The other half of live_midi_marker. The marker sits in a track's INPUT FX chain and
-- notes every event that was really played; this sits in the track's own FX chain, in
-- front of an instrument, and lets through only what the marker has just seen. Everything
-- else -- which is to say the track's own items -- is dropped before it reaches the
-- instrument.
--
-- That is what a linked track needs. The notes on a linked track belong to Instrument X,
-- which plays them itself; an instrument on the same track would play them a second time.
-- But playing the part in from the keyboard still has to be heard, and the one way to
-- tell the two apart is the marker's account of what came in live.
--
-- It began as IX Link's own pair of effects, which carried their own shared memory. Both
-- halves are the articulation system's now, so there is one marker on a track rather than
-- two doing the same job, and this reads the ring the articulation marker writes.
--
-- The source lives here rather than as a packaged effect for the same reason the marker's
-- does: installing it is the same act as writing a generated articulation script, into
-- REAPER/Effects/Articulation Scripts, by the code that needs it.

local live_midi_marker = require("live_midi_marker")

local export = {}

-- The file it is written to.
export.name = "Saxmand_Articulation - Live MIDI only (track FX)"

-- Raise it when the layout changes, and an older copy on disk is replaced.
export.version = 1

-- The ring is the marker's, so the name of it is asked of the marker rather than written
-- again here: two effects that have to agree about a region of shared memory should not
-- be able to disagree about which region.
export.source = ([[
desc:Saxmand Articulation - Live MIDI only (track FX)
//version:1
// Put this in the track's FX chain where only live-played MIDI should get through --
// first in a container, in front of an instrument -- with "Saxmand Articulation - Live
// MIDI marker (input FX)" in the same track's INPUT FX chain.
//
// It passes only the events the marker has just seen arrive live, and drops everything
// else, so the track's own items never reach the instrument. That is what lets a track
// whose notes belong to Instrument X still be played in from the keyboard.
//
// The pair find each other by the track they sit on. There is nothing to set up.
//
// Match window: how long after the marker saw an event it may arrive here. Live input
// reaches the track FX in the same audio block, so the default is plenty; raise it only
// if live notes get lost.
//
// An item event identical to a live one (the same message) within the window could slip
// through once. In practice that is very rare.

slider1:100<10,1000,1>Match window (ms)

options:no_meter gmem=__GMEM__

in_pin:none
out_pin:none

@init
// The marker's layout, which this only reads. One region per track; within a region:
//   base+0     how many events have been noted
//   base+4...  a ring of RING entries: status, data1, data2, time in seconds
RING = 255;
REGION = 1024;
REGIONS = 1024;
rd = -1;          // oldest ring entry still worth checking (-1 = start)
next_check = 0;
trk = -3;
base = -1;

function region_of(t) ( ((t + 3) % REGIONS) * REGION; );

@slider
win = slider1 / 1000;

@block
now = time_precise();
now >= next_check ? (
  trk = get_host_placement();          // follows the track when tracks move
  nb = region_of(trk);
  nb != base ? (base = nb; rd = -1;);
  next_check = now + 0.25;
);
w = gmem[base];
rd < 0 ? (rd = max(w - RING, 0));      // start: the time window skips old entries
rd < w - RING ? (rd = w - RING);       // overwritten entries are gone

while (midirecv(ofs, m1, m2, m3)) (
  found = 0;
  i = rd;
  while (i < w && !found) (
    p = base + 4 + (i % RING) * 4;
    t = gmem[p + 3];
    (t > 0 && now - t <= win && gmem[p] == m1 && gmem[p + 1] == m2 && gmem[p + 2] == m3) ? (
      found = 1;
      gmem[p + 3] = -1;                // used: one live event lets one through
    );
    i += 1;
  );
  found ? midisend(ofs, m1, m2, m3);
);

// skip entries that are used or too old
loop_on = 1;
while (loop_on && rd < w) (
  t = gmem[base + 4 + (rd % RING) * 4 + 3];
  (t < 0 || now - t > win) ? (rd += 1) : (loop_on = 0);
);

@gfx 300 30
gfx_clear = 0;
gfx_r = gfx_g = gfx_b = 0.85;
gfx_x = 8; gfx_y = 8;
trk >= 0 ? gfx_printf("Articulation live MIDI only - track %d", trk + 1)
         : gfx_drawstr(trk == -1 ? "Articulation live MIDI only - master track"
                                 : "Articulation live MIDI only - not on a track");
]]):gsub("__GMEM__", live_midi_marker.gmem)

-- What to look for in a track's FX list.
--
-- REAPER reports an effect by its desc line rather than by its file name, and the two
-- differ here by an underscore. Taken out of the desc itself so the two cannot drift
-- apart, and matched whole: IX Link ships an effect of its own whose name ends the same
-- way, and matching on the tail they share would find that one and call it this.
export.match = export.source:match("desc:%s*(.-)%s*\n")
assert(export.match and export.match ~= "", "the blocker's desc line could not be read")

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
            "Could not write the live MIDI only effect.\n\n" .. path .. "\n\n" .. tostring(err),
            "Articulation Scripts", 0)
        return false
    end
    file:write(export.source)
    file:close()
    return true
end

-- The address of a container's nth effect (both one-based), the way REAPER addresses one.
--
-- A container's contents are not part of TrackFX_GetCount and cannot be reached by index:
-- each level is a digit in a number whose base is how many slots the level above it has.
function export.inContainer(track, container, child)
    return 0x2000000 + container + (reaper.TrackFX_GetCount(track) + 1) * child
end

-- How many effects a container holds, or nil when that address is not a container.
function export.containerCount(track, at)
    local ok, count = reaper.TrackFX_GetNamedConfigParm(track, at, "container_count")
    if not ok then return nil end
    return tonumber(count)
end

-- Walks a track's FX chain, containers and all, calling fn(address, name) for each
-- effect. Stops and returns what fn returns as soon as fn returns something.
--
-- Only one level deep into a container, which is as deep as anything here puts one.
function export.walkTrack(track, fn)
    if not track then return nil end
    local top = reaper.TrackFX_GetCount(track)
    for i = 0, top - 1 do
        local _, name = reaper.TrackFX_GetFXName(track, i)
        local answer = fn(i, name or "")
        if answer ~= nil then return answer end

        local held = export.containerCount(track, i)
        for child = 1, held or 0 do
            local at = export.inContainer(track, i + 1, child)
            local _, inner = reaper.TrackFX_GetFXName(track, at)
            answer = fn(at, inner or "")
            if answer ~= nil then return answer end
        end
    end
    return nil
end

-- Where it sits in a track's FX chain, or nil. Walked by name rather than asked for by
-- TrackFX_AddByName, because this is meant to live inside a container: an effect in one
-- has an address of its own that no plain index would reach.
function export.indexOnTrack(track)
    return export.walkTrack(track, function(at, name)
        if name:find(export.match, 1, true) then return at end
        return nil
    end)
end

return export
