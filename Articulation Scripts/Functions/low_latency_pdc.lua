-- @noindex
-- Keeps an articulation script usable while REAPER is in low-latency monitoring.
--
-- Low-latency monitoring bypasses effects that report latency, and an articulation script
-- using PDC reports plenty -- so the script itself gets bypassed and the track stops
-- responding to articulations at all. Turning the script's own "Use PDC" off instead keeps
-- everything working.
--
-- On its own that moves the music: with PDC off the script still schedules by
-- trackDelay + delay and nothing compensates for it, so notes come out late by up to the
-- script's longest delay. The track's own media playback offset does the same job as PDC
-- without reporting latency, so it is set to match while PDC is off -- which is the second
-- option here and why it is on by default.
--
-- Only selected tracks are touched, and everything taken is put back when low latency
-- goes off, the selection moves on, or the server exits.

local export = {}

local default_settings = require("default_settings")

-- GUID -> what was changed, so it can all be put back exactly as it was.
local suspended = {}

-- Per FX, the enabled state last seen while low latency was OFF. That is the user's own
-- intent, and it is the only way to tell an effect they bypassed themselves from one
-- low-latency monitoring bypassed for them.
local userEnabled = {}

local PDC_PARAM_NAME   = "Use PDC"
local PDC_DELAY_PARAM  = "PDC delay"

-- REAPER has no API for "is low-latency monitoring on"; it is an action toggle, so it is
-- asked for by command id.
--
-- The default is ReaLLM, ak5k's low-latency monitoring extension, which is what provides
-- the toggle. It is a named command, so it resolves itself and nothing needs configuring
-- -- and when the extension is not installed the lookup simply fails and this leaves
-- every track alone. Override it with export.setCommandId for a different action, by name
-- ("_SOMETHING") or by number.
local SECTION = "ArticulationScripts"
local KEY = "lowLatencyCommandId"
local DEFAULT_COMMAND = "_AK5K_REALLM"

-- Re-resolved now and then rather than once: the extension may not have registered its
-- action yet the first time this runs.
local resolved, resolvedFrom, resolvedAt = nil, nil, 0

function export.setCommandId(id)
    reaper.SetExtState(SECTION, KEY, tostring(id or ""), true)
    resolved, resolvedFrom, resolvedAt = nil, nil, 0
end

function export.commandId()
    local want = reaper.GetExtState(SECTION, KEY)
    if not want or want == "" then want = DEFAULT_COMMAND end

    local now = reaper.time_precise()
    if resolved and resolvedFrom == want and now - resolvedAt < 5 then return resolved end

    local id
    if want:sub(1, 1) == "_" then
        id = reaper.NamedCommandLookup(want)    -- 0 when the extension is not installed
    else
        id = tonumber(want)
    end
    if not id or id == 0 then id = nil end

    resolved, resolvedFrom, resolvedAt = id, want, now
    return id
end

-- nil when there is no such action, so the caller leaves everything alone rather than
-- behaving as though low latency were simply off.
function export.lowLatencyOn()
    local id = export.commandId()
    if not id then return nil end
    local state = reaper.GetToggleCommandState(id)
    if state == -1 then return nil end          -- known, but it does not report a state
    return state == 1
end

--------------------------------------------------------------------------------
-- Settings
--------------------------------------------------------------------------------

-- The options menu writes these; the defaults are what they are when it never has.
local function setting(name)
    local defaults = default_settings.app or {}
    local value
    if appSettings ~= nil then value = appSettings[name] end
    if value == nil then value = defaults[name] end
    if value == nil then return true end         -- both of these default to on
    return value == true
end

function export.enabled() return setting("adaptivePdc") end
function export.usesPlaybackOffset() return setting("adaptivePdcUsePlaybackOffset") end

--------------------------------------------------------------------------------

local function trackGuid(track) return reaper.GetTrackGUID(track) end

local function paramNamed(track, fx, wanted)
    for param = 0, reaper.TrackFX_GetNumParams(track, fx) - 1 do
        local _, name = reaper.TrackFX_GetParamName(track, fx, param)
        if name == wanted then return param end
    end
end

-- Every articulation script on the track, with where its PDC controls are.
local function articulationFx(track)
    local found = {}
    for fx = 0, reaper.TrackFX_GetCount(track) - 1 do
        local _, fxName = reaper.TrackFX_GetFXName(track, fx)
        if fxName:find("(Articulation Script)", 1, true) then
            local pdc = paramNamed(track, fx, PDC_PARAM_NAME)
            if pdc then
                found[#found + 1] = {
                    fx = fx,
                    pdcParam = pdc,
                    delayParam = paramNamed(track, fx, PDC_DELAY_PARAM),
                }
            end
        end
    end
    return found
end

local function fxKey(guid, fx) return guid .. "/" .. fx end

-- While low latency is off, whatever state the effects are in is the state the user put
-- them in. Remembered so that a bypass appearing later can be attributed correctly.
local function noteUserIntent(track, guid)
    for _, f in ipairs(articulationFx(track)) do
        userEnabled[fxKey(guid, f.fx)] = reaper.TrackFX_GetEnabled(track, f.fx)
    end
end

--------------------------------------------------------------------------------
-- ReaLLM's own hook
--------------------------------------------------------------------------------

-- Llm_SetParameterChange tells ReaLLM to move a parameter instead of disabling the
-- effect. That is a better answer than anything done from out here: ReaLLM decides when
-- latency has to come down and flips "Use PDC" itself, so the script is never bypassed,
-- there is no polling race, and nothing has to work out who bypassed what.
--
-- Registered per effect name because that is how ReaLLM identifies them, and the slider's
-- index differs between generated scripts.
local registered = {}

-- Defined below, but called from above it.
local restoreTrack

local function reaLlmAvailable()
    return reaper.Llm_SetParameterChange ~= nil
end

local function registerParameterChange(track, fxName, pdcParam)
    local key = fxName .. "/" .. pdcParam
    if registered[key] then return end
    registered[key] = true
    -- val1 is the value it is left at normally, val2 the one it takes when latency has to
    -- come down: on, then off.
    reaper.Llm_SetParameterChange(fxName, pdcParam, 1, 0)
end

local function clearParameterChanges()
    if not reaLlmAvailable() then registered = {} return end
    for key in pairs(registered) do
        local fxName = key:match("^(.*)/%-?%d+$")
        if fxName then
            -- -666 clears every change registered for that name.
            reaper.Llm_SetParameterChange(fxName, -666, 0, 0)
        end
    end
    registered = {}
end

-- With ReaLLM moving the parameter, all that is left out here is the compensation: when
-- it has switched PDC off, the track's playback offset has to do PDC's job, and when it
-- switches back the offset has to go. Driven by what the parameter actually reads, so it
-- follows ReaLLM rather than guessing at the same time as it.
local function followParameter(track, guid)
    local list = articulationFx(track)
    if #list == 0 then return end

    local anyOff, longestDelayMs = false, 0
    for _, f in ipairs(list) do
        registerParameterChange(track, select(2, reaper.TrackFX_GetFXName(track, f.fx)), f.pdcParam)
        local pdc = reaper.TrackFX_GetParam(track, f.fx, f.pdcParam)
        if pdc and pdc <= 0 then
            anyOff = true
            if f.delayParam then
                local ms = reaper.TrackFX_GetParam(track, f.fx, f.delayParam)
                if ms and ms < 0 and -ms > longestDelayMs then longestDelayMs = -ms end
            end
        end
    end

    local held = suspended[guid]
    if anyOff and export.usesPlaybackOffset() and longestDelayMs > 0 then
        if not held then
            suspended[guid] = {
                fx = {},
                offsetFlag = reaper.GetMediaTrackInfo_Value(track, "I_PLAY_OFFSET_FLAG"),
                offsetValue = reaper.GetMediaTrackInfo_Value(track, "D_PLAY_OFFSET"),
            }
            reaper.SetMediaTrackInfo_Value(track, "I_PLAY_OFFSET_FLAG", 0)
            reaper.SetMediaTrackInfo_Value(track, "D_PLAY_OFFSET", -longestDelayMs / 1000)
        end
    elseif held then
        restoreTrack(track, guid)
    end
end

local function suspendTrack(track, guid)
    if suspended[guid] then return end

    local list = articulationFx(track)
    if #list == 0 then return end

    local saved = { fx = {} }
    local useOffset = export.usesPlaybackOffset()
    local longestDelayMs = 0

    for _, f in ipairs(list) do
        local entry = { fx = f.fx, pdcParam = f.pdcParam }

        -- Bypassed, but the user did not do it: low-latency monitoring got there first.
        -- Switching PDC off removes its reason to, so the effect is put back on.
        local enabledNow = reaper.TrackFX_GetEnabled(track, f.fx)
        if not enabledNow and userEnabled[fxKey(guid, f.fx)] ~= false then
            reaper.TrackFX_SetEnabled(track, f.fx, true)
            entry.reenabled = true
        end

        local pdc = reaper.TrackFX_GetParam(track, f.fx, f.pdcParam)
        if pdc and pdc > 0 then
            entry.pdcValue = pdc
            reaper.TrackFX_SetParam(track, f.fx, f.pdcParam, 0)

            -- "PDC delay" holds the compensation in milliseconds, negative. The track
            -- offset has to cover the longest of them.
            if f.delayParam then
                local ms = reaper.TrackFX_GetParam(track, f.fx, f.delayParam)
                if ms and ms < 0 and -ms > longestDelayMs then longestDelayMs = -ms end
            end
        end

        if entry.pdcValue or entry.reenabled then saved.fx[#saved.fx + 1] = entry end
    end

    if #saved.fx == 0 then return end

    -- Same compensation, by a route that reports no latency, so nothing moves.
    if useOffset and longestDelayMs > 0 then
        saved.offsetFlag = reaper.GetMediaTrackInfo_Value(track, "I_PLAY_OFFSET_FLAG")
        saved.offsetValue = reaper.GetMediaTrackInfo_Value(track, "D_PLAY_OFFSET")
        reaper.SetMediaTrackInfo_Value(track, "I_PLAY_OFFSET_FLAG", 0)
        reaper.SetMediaTrackInfo_Value(track, "D_PLAY_OFFSET", -longestDelayMs / 1000)
    end

    suspended[guid] = saved
end

function restoreTrack(track, guid)
    local saved = suspended[guid]
    if not saved then return end
    suspended[guid] = nil
    if not track or not reaper.ValidatePtr2(0, track, "MediaTrack*") then return end

    for _, entry in ipairs(saved.fx) do
        if entry.pdcValue then
            reaper.TrackFX_SetParam(track, entry.fx, entry.pdcParam, entry.pdcValue)
        end
    end
    if saved.offsetFlag ~= nil then
        reaper.SetMediaTrackInfo_Value(track, "D_PLAY_OFFSET", saved.offsetValue)
        reaper.SetMediaTrackInfo_Value(track, "I_PLAY_OFFSET_FLAG", saved.offsetFlag)
    end
end

local function trackByGuid(guid)
    for i = 0, reaper.CountTracks(0) - 1 do
        local t = reaper.GetTrack(0, i)
        if t and trackGuid(t) == guid then return t end
    end
end

-- Called from the background server's loop. Only looks at the selected tracks, and only
-- touches one whose state needs to differ.
function export.update()
    if not export.enabled() then
        if next(suspended) then export.restoreAll() end
        if next(registered) then clearParameterChanges() end
        return
    end

    -- ReaLLM can move the parameter itself, which is better than anything done from here:
    -- the effect is never bypassed, so there is no race to win and no question of who
    -- bypassed it. All that is left is making the playback offset follow.
    if reaLlmAvailable() then
        local seen = {}
        for i = 0, reaper.CountSelectedTracks(0) - 1 do
            local track = reaper.GetSelectedTrack(0, i)
            if track then
                local guid = trackGuid(track)
                seen[guid] = true
                followParameter(track, guid)
            end
        end
        for guid in pairs(suspended) do
            if not seen[guid] then restoreTrack(trackByGuid(guid), guid) end
        end
        return
    end

    -- Without it, watch the toggle and do the switching here instead.
    local on = export.lowLatencyOn()
    if on == nil then return end                -- nothing to watch; leave everything alone

    local wanted = {}
    for i = 0, reaper.CountSelectedTracks(0) - 1 do
        local track = reaper.GetSelectedTrack(0, i)
        if track then
            local guid = trackGuid(track)
            if on then
                wanted[guid] = true
                suspendTrack(track, guid)
            else
                noteUserIntent(track, guid)
            end
        end
    end

    for guid in pairs(suspended) do
        if not wanted[guid] then restoreTrack(trackByGuid(guid), guid) end
    end
end

-- On the way out, so a project is never left with PDC switched off behind the user's back.
function export.restoreAll()
    for guid in pairs(suspended) do
        restoreTrack(trackByGuid(guid), guid)
    end
end

-- Leaves ReaLLM as it was found, so a project is not left with changes registered by a
-- script that is no longer running.
function export.releaseReaLlm()
    clearParameterChanges()
end

return export
