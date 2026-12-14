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

export.name = "Saxmand_Articulation - Live MIDI marker (input FX)"
export.gmem = "SaxmandArticulationLive"

-- Kept in step with the reader the generator emits. Raise it when the layout changes, and
-- an older copy on disk is replaced.
export.version = 1

export.source = [[
desc:Saxmand Articulation - Live MIDI marker (input FX)
//version:1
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

-- Puts it last in the track's input FX chain, once. Input FX is what the true flag on
-- TrackFX_AddByName asks for.
function export.addToTrack(track)
    if not track then return false end
    if not export.ensureInstalled() then return false end

    local existing = reaper.TrackFX_AddByName(track, export.fxName(), true, 0)
    if existing >= 0 then return true end          -- already on the track's input FX

    return reaper.TrackFX_AddByName(track, export.fxName(), true, -1) >= 0
end

return export
