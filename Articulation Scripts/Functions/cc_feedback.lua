-- @noindex

-- CC feedback to a controller with motorised faders.
--
-- Every articulation script keeps the last value of each CC it has been handed, by
-- channel. When a track is selected the background server sends that track's values to
-- the MIDI output chosen in the surfaces' Settings, so the faders jump to where the
-- music is; while the track stays selected each change is sent as it passes, so the
-- faders follow playback. Grab one, record in touch-replace, and only the stretch you
-- move is replaced -- Reaticulate's CC feedback, sent from here instead of through a
-- hidden track.
--
-- The two sides talk through the scripts' shared memory (gmem SaxmandArticulationLive),
-- in a block after the live MIDI marker's regions. The server says which script it
-- wants by its track and its place in the chain, as the script's get_host_placement()
-- gives them; that script writes a copy of everything it has seen, then each change.
-- The generator writes the script's side from the numbers here, so there is one layout.

local export = {}

export.NAMESPACE = "SaxmandArticulationLive"

-- After the live marker's 1024 regions of 1024 slots each (live_midi_marker.lua).
export.BASE = 1048576

-- Slots from BASE. The server writes the first four, the script the rest.
export.SLOT = {
    focusTrack = 0,   -- the track the server wants, as get_host_placement gives it
    focusPlace = 1,   -- and the script's place in that track's chain
    serial     = 2,   -- up by one whenever the server asks afresh
    enabled    = 3,   -- 1 while an output is chosen: no script does anything otherwise
    answered   = 4,   -- the serial the copy below answers
    count      = 5,   -- how many changes have ever been written into the ring
    answeredBy = 6,   -- who wrote the copy
    countAtCopy = 7,  -- the count when the copy was written: the changes after it
}

-- 16 channels of 128 CCs, -1 for one never seen. Channel mode messages (120 and up) are
-- not kept: what stops a transport is not something a fader should move to.
export.KEYS = 16 * 128
export.COPY = 16
export.RING = export.COPY + export.KEYS
-- Each change two slots: who wrote it, and key * 128 + value.
export.RING_SIZE = 1024

-- Who a script is, in one number: its track (from -3) and its place.
export.WHO_STRIDE = 4096
function export.who(trackIndex, place)
    return (trackIndex + 3) * export.WHO_STRIDE + place
end

-- The track as get_host_placement counts it: from 0, with the master -1.
function export.placementOf(track)
    local n = math.floor(reaper.GetMediaTrackInfo_Value(track, "IP_TRACKNUMBER"))
    return n < 0 and -1 or n - 1
end

-- The MIDI outputs there are, as { index =, name = }.
function export.outputs()
    local list = {}
    for i = 0, (reaper.GetNumMIDIOutputs() or 0) - 1 do
        local present, name = reaper.GetMIDIOutputName(i, "")
        if present then list[#list + 1] = { index = i, name = name } end
    end
    return list
end

-- Kept by name, because that is what stays put: a device unplugged and plugged back in
-- can come back at another index. Looked up again every few seconds, so one that comes
-- back is found without anybody touching the setting.
local LOOKUP_EVERY = 3
local found = { name = nil, index = nil, at = -math.huge }
local function outputIndex(name, now)
    if name ~= found.name or now - found.at >= LOOKUP_EVERY then
        found.name, found.index, found.at = name, nil, now
        for _, out in ipairs(export.outputs()) do
            if out.name == name then found.index = out.index break end
        end
    end
    return found.index
end

local state = {}
local function forget()
    state = { enabled = state.enabled }
end
forget()

local function at(slot) return export.BASE + slot end
local function read(slot) return reaper.gmem_read(at(slot)) or 0 end
local function write(slot, value) reaper.gmem_write(at(slot), value) end

-- The channel everything is sent on, 1 to 16, or nil for each CC on the one it was played
-- on. The setting keeps 0 for that, and anything it cannot be is read as 0 too.
function export.channelOf(setting)
    local channel = type(setting) == "number" and setting or tonumber(setting or "")
    if not channel or channel ~= math.floor(channel) or channel < 1 or channel > 16 then
        return nil
    end
    return math.floor(channel)
end

-- forced, from channelOf, wins over the channel the key was kept under.
local function send(output, key, value, forced)
    key, value = math.floor(key), math.floor(value)
    local channel = forced and forced - 1 or key // 128
    reaper.SendMIDIMessageToHardware(output,
        string.char(0xB0 + channel, key % 128, value))
end

-- Once a pass, from the background server: the track the surfaces are on, its
-- articulation script (nil for none), the name of the output chosen ("" for none) and
-- the channel setting (0 or nil for each CC on its own channel, 1 to 16 for that one).
function export.update(track, fxNumber, outputName, now, channelSetting)
    now = now or reaper.time_precise()
    reaper.gmem_attach(export.NAMESPACE)
    local forced = export.channelOf(channelSetting)

    local output = outputName and outputName ~= "" and outputIndex(outputName, now) or nil
    if not output then
        -- Off, or the device is not there: the scripts stop writing, and everything is
        -- sent afresh once it is back.
        if state.enabled then write(export.SLOT.enabled, 0) end
        state.enabled = false
        forget()
        return
    end
    if not state.enabled then write(export.SLOT.enabled, 1) end
    state.enabled = true

    -- Only a script in a track's own chain: an input FX is numbered from 0x1000000, and
    -- answers get_host_placement with flags the script refuses.
    local trackIndex, place
    if track and fxNumber and fxNumber >= 0 and fxNumber < 0x1000000 then
        trackIndex, place = export.placementOf(track), fxNumber
    end

    -- Another channel asks afresh too: the faders are sent where everything is, on it.
    if state.ask or trackIndex ~= state.track or place ~= state.place or output ~= state.output
        or forced ~= state.forced then
        -- Never a serial used before, even by a server that has been restarted: the
        -- scripts remember the last one they answered.
        local serial = read(export.SLOT.serial) + 1
        write(export.SLOT.focusTrack, trackIndex or -100)
        write(export.SLOT.focusPlace, place or -1)
        write(export.SLOT.serial, serial)
        state.track, state.place, state.output, state.forced = trackIndex, place, output, forced
        state.waiting = trackIndex and serial or nil
        state.from, state.ask = nil, nil
    end
    if not state.track then return end
    local who = export.who(state.track, state.place)

    -- Everything the script has seen, once it has answered.
    if state.waiting then
        if read(export.SLOT.answered) ~= state.waiting or read(export.SLOT.answeredBy) ~= who then
            return
        end
        -- On one channel, a CC played on several is sent once, as it was on the lowest of
        -- them: one fader, one value.
        local done = {}
        for key = 0, export.KEYS - 1 do
            local value = read(export.COPY + key)
            local sentAs = forced and key % 128 or key
            if value >= 0 and not done[sentAs] then
                done[sentAs] = true
                send(output, key, value, forced)
            end
        end
        state.waiting = nil
        state.from = read(export.SLOT.countAtCopy)
        return
    end

    -- Then each change, the last one only where a CC moved more than once since the pass
    -- before: a fader cannot show a value it is handed and taken off again in a frame. On
    -- one channel, the same CC from two channels is one fader, so the later change wins.
    local count = read(export.SLOT.count)
    if count - state.from > export.RING_SIZE then
        -- Fallen behind and some are written over. A fresh copy says where everything is.
        state.ask = true
        return
    end
    local latest, order = {}, {}
    for n = state.from, count - 1 do
        local slot = export.RING + (n % export.RING_SIZE) * 2
        if read(slot) == who then
            local packed = read(slot + 1)
            local key, value = packed // 128, packed % 128
            if forced then key = key % 128 end
            if latest[key] == nil then order[#order + 1] = key end
            latest[key] = value
        end
    end
    for _, key in ipairs(order) do send(output, key, latest[key], forced) end
    state.from = count
end

-- The server stopping: no script goes on writing for nobody.
function export.stop()
    if state.enabled then
        reaper.gmem_attach(export.NAMESPACE)
        write(export.SLOT.enabled, 0)
    end
    state.enabled = false
    forget()
end

return export
