-- @noindex

-- Setting an articulation script's parameters without recording them as automation.
--
-- REAPER records a parameter a script sets the way it records one moved by hand: on a
-- track in Touch, Write or Latch -- or under a global override that is one of them -- it
-- writes an envelope for it. The articulation script's sliders are how the surfaces talk
-- to the script, and once a lane of them exists it plays back over whatever the notes and
-- the surfaces say. So every write to one is made with its track in Trim/Read for as long
-- as the write takes, with an override that writes lifted, and both are put back the
-- moment it is done. Reaticulate does the same, for the same reason.
--
-- A track that is not writing is not touched, and neither is an override that is not.

local export = {}

-- I_AUTOMODE: 0 trim/read, 1 read, 2 touch, 3 write, 4 latch, 5 latch preview. Latch
-- preview writes nothing there and then, but it is the mode that captures a touched value
-- to be written later, so it is held as well.
local function trackWrites(mode) return mode ~= nil and mode >= 2 and mode <= 5 end
-- The global override: -1 none, 0 trim/read, 1 read, 2 touch, 3 write, 4 latch, 5 bypass.
local function overrideWrites(mode) return mode ~= nil and mode >= 2 and mode <= 4 end
export.trackWrites, export.overrideWrites = trackWrites, overrideWrites

-- One span however deeply writes are nested: a write made while another is under way
-- joins it, and everything is put back once, when the outermost one ends.
local depth = 0
local held = {}          -- { track =, mode = } for each track put in trim/read, in order
local heldOverride = nil -- the override that was lifted, if one was

local function open()
    depth = depth + 1
    if depth > 1 then return end
    reaper.PreventUIRefresh(1)
    local override = reaper.GetGlobalAutomationOverride()
    if overrideWrites(override) then
        heldOverride = override
        reaper.SetGlobalAutomationOverride(-1)
    end
end

-- A track already held reads back as trim/read, so it is never held a second time.
local function hold(track)
    if not track then return end
    local mode = reaper.GetMediaTrackInfo_Value(track, "I_AUTOMODE")
    if trackWrites(mode) then
        held[#held + 1] = { track = track, mode = mode }
        reaper.SetMediaTrackInfo_Value(track, "I_AUTOMODE", 0)
    end
end

local function close()
    depth = depth - 1
    if depth > 0 then return end
    depth = 0
    for i = #held, 1, -1 do
        reaper.SetMediaTrackInfo_Value(held[i].track, "I_AUTOMODE", held[i].mode)
        held[i] = nil
    end
    if heldOverride then
        reaper.SetGlobalAutomationOverride(heldOverride)
        heldOverride = nil
    end
    reaper.PreventUIRefresh(-1)
end

-- Runs fn as one span: every setParam inside it holds its track until fn is done. What
-- fn returns is returned. An error in fn is raised again, but only after the modes are
-- back: a failed write must never leave somebody's track out of Write without a word.
function export.run(fn, ...)
    open()
    local results = table.pack(pcall(fn, ...))
    close()
    if not results[1] then error(results[2], 0) end
    return table.unpack(results, 2, results.n)
end

-- reaper.TrackFX_SetParam, recorded as nothing.
function export.setParam(track, fxNumber, param, value)
    return export.run(function()
        hold(track)
        return reaper.TrackFX_SetParam(track, fxNumber, param, value)
    end)
end

return export
