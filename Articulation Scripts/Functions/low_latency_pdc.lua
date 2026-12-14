-- @noindex
-- Keeps an articulation script working while REAPER is in low-latency monitoring.
--
-- That mode bypasses effects which report latency, and an articulation script using PDC
-- reports plenty -- so the script itself gets switched off and the track stops responding
-- to articulations at all. Nothing needs to be done to the script: it only needs to not
-- be bypassed.
--
-- ReaLLM is asked to leave it alone, by name, which is what Llm_SetSafed is for. Telling
-- it once is better than switching the effect back on afterwards: there is no cycle of it
-- bypassing and us undoing, and no guessing at who bypassed what.
--
-- Without ReaLLM there is nothing to do. It installs through ReaPack, which anyone
-- running these scripts already has.

local export = {}

local default_settings = require("default_settings")

-- Names already given to ReaLLM, so each is given once.
local safed = {}

local function reaLlmAvailable()
    return reaper.Llm_SetSafed ~= nil
end

-- The options menu writes this; the default is what it is when the menu never has.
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

-- An earlier version asked ReaLLM to move the script's Use PDC parameter instead of
-- bypassing it, and ReaLLM renames an effect it manages that way -- to "llm js: ...".
-- Nothing registers a parameter change any more, so no new ones appear, but a project
-- worked on while that was in place still carries them. A name the user chose themselves
-- is left alone; only one beginning "llm " is treated as ReaLLM's.
local function undoReaLlmRename(track, fx)
    local renamed = namedConfig(track, fx, "renamed_name")
    if not renamed or renamed == "" then return end
    if not renamed:lower():match("^llm%s") then return end

    if reaper.Llm_SetParameterChange then
        local original = namedConfig(track, fx, "original_name")
        reaper.Llm_SetParameterChange(renamed, -666, 0, 0)   -- -666 clears every change
        if original and original ~= "" then
            reaper.Llm_SetParameterChange(original, -666, 0, 0)
        end
    end
    reaper.TrackFX_SetNamedConfigParm(track, fx, "renamed_name", "")
end

-- Called from the background server's loop. Only the selected tracks are looked at, and a
-- name already given to ReaLLM is not given again.
function export.update()
    if not export.enabled() then return end
    if not reaLlmAvailable() then return end

    for i = 0, reaper.CountSelectedTracks(0) - 1 do
        local track = reaper.GetSelectedTrack(0, i)
        if track then
            for fx = 0, reaper.TrackFX_GetCount(track) - 1 do
                local _, fxName = reaper.TrackFX_GetFXName(track, fx)
                if fxName and fxName:find("(Articulation Script)", 1, true) then
                    undoReaLlmRename(track, fx)

                    if not safed[fxName] then
                        reaper.Llm_SetSafed(fxName, true)
                        safed[fxName] = true

                        -- Already switched off before we got here, on a track selected
                        -- while low latency was running. Safing it stops that happening
                        -- again, so this is done once and its state left alone after.
                        if reaper.TrackFX_GetEnabled(track, fx) == false then
                            reaper.TrackFX_SetEnabled(track, fx, true)
                        end
                    end
                end
            end
        end
    end
end

return export
