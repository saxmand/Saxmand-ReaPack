-- @noindex
-- Keeps an articulation script working while REAPER is in low-latency monitoring.
--
-- That mode switches off effects which report latency, and an articulation script using
-- PDC reports plenty -- so the script goes quiet and the track stops responding. Nothing
-- needs to change in the script. It only needs to not be switched off.
--
-- ReaLLM can be told to leave an effect alone by name -- Llm_SetSafed takes a name rather
-- than a track and an index, and measured in REAPER it renames nothing. It is still not
-- used, for two reasons found by testing it:
--
--   * the list does not survive closing and reopening the project, so something would
--     have to re-register it on every load -- which is the background script, the very
--     thing being registered by name was meant to avoid depending on;
--   * with a name registered, switching low-latency monitoring on after reopening a
--     project crashed REAPER more often than not.
--
-- So nothing here writes to ReaLLM's state. The bypass is simply undone instead.
--
-- Telling that apart from a bypass the user wanted is the whole difficulty, and there is
-- no API that says who did it. So the enabled state is watched while low-latency
-- monitoring is OFF -- the only time it reflects what the user wants -- and only a script
-- that was on then, and is off now, is switched back.

local export = {}

local default_settings = require("default_settings")

-- track GUID and fx index -> whether the user had it on, seen while low latency was off.
local userEnabled = {}
-- How many times each has been switched back on during this spell of low latency, so a
-- disagreement with ReaLLM cannot turn into an endless flicker.
local restored = {}

local MAX_RESTORES = 5

-- Whether low-latency monitoring is on. ReaLLM provides the toggle; asking for its state
-- reads it and changes nothing. Without the extension there is nothing to answer, and
-- nothing for this file to do.
local SECTION = "ArticulationScripts"
local KEY = "lowLatencyCommandId"
local DEFAULT_COMMAND = "_AK5K_REALLM"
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
    if state == -1 then return nil end
    return state == 1
end

function export.enabled()
    local defaults = default_settings.app or {}
    local value
    if appSettings ~= nil then value = appSettings.keepScriptsInLowLatency end
    if value == nil then value = defaults.keepScriptsInLowLatency end
    if value == nil then return true end
    return value == true
end

local function namedConfig(track, fx, key)
    local ok, value = reaper.TrackFX_GetNamedConfigParm(track, fx, key)
    return ok and value or nil
end

-- Earlier versions asked ReaLLM to manage these effects, and it renames what it manages.
-- Nothing asks it any more, but a project worked on while that was in place still carries
-- the names. Only a rename that is clearly its doing is undone: one beginning "llm ", or
-- one that has turned into a path.
local function undoReaLlmRename(track, fx)
    local renamed = namedConfig(track, fx, "renamed_name")
    if not renamed or renamed == "" then return end

    local looksLikeReaLlm = renamed:lower():match("^llm%s") ~= nil
        or renamed:find("/", 1, true) ~= nil
        or renamed:find("\\", 1, true) ~= nil
    if not looksLikeReaLlm then return end

    reaper.TrackFX_SetNamedConfigParm(track, fx, "renamed_name", "")
end

-- Anything this script ever marked safe in ReaLLM, unmarked. Done once per session, and
-- only for our own effects.
local releasedSafed = false
local function releaseSafed()
    if releasedSafed then return end
    releasedSafed = true
    if not (reaper.Llm_GetSafed and reaper.Llm_SetSafed) then return end

    local ok, list = pcall(reaper.Llm_GetSafed)
    if not ok or type(list) ~= "string" then return end
    for name in list:gmatch("[^|;]+") do
        if name:find("(Articulation Script)", 1, true) then
            pcall(reaper.Llm_SetSafed, name, false)
        end
    end
end

local function eachArticulationFx(track, fn)
    for fx = 0, reaper.TrackFX_GetCount(track) - 1 do
        local _, fxName = reaper.TrackFX_GetFXName(track, fx)
        if fxName and fxName:find("(Articulation Script)", 1, true) then
            fn(fx, fxName)
        end
    end
end

-- Called from the background server's loop. Only the selected tracks are looked at.
function export.update()
    if not export.enabled() then return end

    local on = export.lowLatencyOn()
    if on == nil then return end          -- no ReaLLM: nothing to watch, nothing to do

    releaseSafed()

    for i = 0, reaper.CountSelectedTracks(0) - 1 do
        local track = reaper.GetSelectedTrack(0, i)
        if track then
            local guid = reaper.GetTrackGUID(track)
            eachArticulationFx(track, function(fx)
                undoReaLlmRename(track, fx)

                local key = guid .. "/" .. fx
                local isOn = reaper.TrackFX_GetEnabled(track, fx)

                if not on then
                    if restored[key] then
                        -- We had to switch this one back on during low latency. Now the
                        -- reason for it being off has gone, so it goes on and stays on --
                        -- taking its current state as the user's wish would record the
                        -- bypass we were fighting as something they asked for.
                        if isOn == false then reaper.TrackFX_SetEnabled(track, fx, true) end
                        userEnabled[key] = true
                        restored[key] = nil
                    else
                        -- Low latency is off, so this is the user's own doing: remember it.
                        userEnabled[key] = isOn
                    end
                elseif isOn == false and userEnabled[key] ~= false then
                    -- Off, though the user had it on. Switch it back, up to a point: if
                    -- it keeps going off, something means it to and flicking it on every
                    -- pass would be worse than leaving it.
                    local count = (restored[key] or 0)
                    if count < MAX_RESTORES then
                        restored[key] = count + 1
                        reaper.TrackFX_SetEnabled(track, fx, true)
                    end
                end
            end)
        end
    end
end

return export
