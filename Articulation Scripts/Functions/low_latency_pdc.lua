-- @noindex
-- Keeps an articulation script usable while REAPER is in low-latency monitoring.
--
-- Low-latency monitoring bypasses FX that report latency, and an articulation script using
-- PDC reports plenty -- so the script itself gets bypassed and the track stops responding
-- to articulations at all. Turning the script's own "Use PDC" off instead costs the
-- negative delay and keeps everything else working, which is the better half of the trade
-- while you are playing in.
--
-- Only tracks that are selected are touched, because that is the track being played, and
-- the setting is put back the moment low latency goes off or the selection moves on.

local export = {}

-- What was turned off, so it can be put back exactly as it was: GUID -> { value, fxGuid }.
local suspended = {}

-- The slider the generated scripts expose. Matched by name so it survives the slider
-- block being added to.
local PDC_PARAM_NAME = "Use PDC"

-- REAPER has no API for "is low-latency monitoring on"; it is an action toggle, so it is
-- asked for by command id. Stored rather than hard-coded because the id is not something
-- that can be looked up by name, and a wrong one would leave this quietly doing nothing.
-- Set it with export.setCommandId, or from the action's "Copy selected action command ID".
local SECTION = "ArticulationScripts"
local KEY = "lowLatencyCommandId"

function export.commandId()
    local stored = tonumber(reaper.GetExtState(SECTION, KEY) or "")
    return stored and stored > 0 and stored or nil
end

function export.setCommandId(id)
    reaper.SetExtState(SECTION, KEY, tostring(tonumber(id) or 0), true)
end

-- nil when we have not been told which action to watch, so the caller can say so once
-- rather than behaving as though low latency were simply off.
function export.lowLatencyOn()
    local id = export.commandId()
    if not id then return nil end
    local state = reaper.GetToggleCommandState(id)
    if state == -1 then return nil end          -- not a toggle, or not a known action
    return state == 1
end

local function trackGuid(track)
    return reaper.GetTrackGUID(track)
end

-- Every articulation script on the track, as { fxIndex, paramIndex } for its Use PDC.
local function pdcParams(track)
    local found = {}
    for fx = 0, reaper.TrackFX_GetCount(track) - 1 do
        local _, fxName = reaper.TrackFX_GetFXName(track, fx, "")
        if fxName:find("(Articulation Script)", 1, true) then
            for param = 0, reaper.TrackFX_GetNumParams(track, fx) - 1 do
                local _, paramName = reaper.TrackFX_GetParamName(track, fx, param, "")
                if paramName == PDC_PARAM_NAME then
                    found[#found + 1] = { fx = fx, param = param }
                    break
                end
            end
        end
    end
    return found
end

local function suspendTrack(track)
    local guid = trackGuid(track)
    if suspended[guid] then return end

    local params = pdcParams(track)
    if #params == 0 then return end

    local saved = {}
    for _, p in ipairs(params) do
        local value = reaper.TrackFX_GetParam(track, p.fx, p.param)
        if value and value > 0 then
            saved[#saved + 1] = { fx = p.fx, param = p.param, value = value }
            reaper.TrackFX_SetParam(track, p.fx, p.param, 0)
        end
    end
    if #saved > 0 then suspended[guid] = saved end
end

local function restoreTrack(track, guid)
    local saved = suspended[guid]
    if not saved then return end
    suspended[guid] = nil
    if not track or not reaper.ValidatePtr2(0, track, "MediaTrack*") then return end
    for _, p in ipairs(saved) do
        reaper.TrackFX_SetParam(track, p.fx, p.param, p.value)
    end
end

-- Called from the background server's loop. Cheap when nothing has changed: it only looks
-- at the selected tracks, and only touches a track whose state needs to differ.
function export.update()
    local on = export.lowLatencyOn()
    if on == nil then return end                -- not configured; leave everything alone

    local wanted = {}
    if on then
        for i = 0, reaper.CountSelectedTracks(0) - 1 do
            local track = reaper.GetSelectedTrack(0, i)
            if track then
                wanted[trackGuid(track)] = track
                suspendTrack(track)
            end
        end
    end

    -- Anything we turned off that is no longer wanted goes back, whether because low
    -- latency went off or because the selection moved to another track.
    for guid in pairs(suspended) do
        if not wanted[guid] then
            local track = reaper.BR_GetMediaTrackByGUID and reaper.BR_GetMediaTrackByGUID(0, guid)
            if not track then
                -- Without SWS, find it the plain way.
                for i = 0, reaper.CountTracks(0) - 1 do
                    local t = reaper.GetTrack(0, i)
                    if t and trackGuid(t) == guid then track = t break end
                end
            end
            restoreTrack(track, guid)
        end
    end
end

-- On the way out, so a project is never left with PDC switched off behind the user's back.
function export.restoreAll()
    for guid in pairs(suspended) do
        local track
        for i = 0, reaper.CountTracks(0) - 1 do
            local t = reaper.GetTrack(0, i)
            if t and trackGuid(t) == guid then track = t break end
        end
        restoreTrack(track, guid)
    end
end

return export
