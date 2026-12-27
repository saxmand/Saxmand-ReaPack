-- @noindex

-- The surfaces' Settings entry for CC feedback: which MIDI output the selected track's
-- CCs go to, or none. One setting for both surfaces, kept by the device's name; see
-- cc_feedback.lua for what is sent and when.

local cc_feedback = require("cc_feedback")

local export = {}

export.LABEL = "CC feedback to a controller"

-- opts.settings is the surfaces' settings table, opts.save writes it, and opts.tip, where
-- there is one, puts a tooltip on the entry.
function export.menu(ctx, opts)
    local settings = opts.settings
    local chosen = settings.ccFeedbackOutput or ""
    if reaper.ImGui_BeginMenu(ctx, export.LABEL) then
        reaper.ImGui_TextDisabled(ctx, "Send the selected track's CCs to")
        if reaper.ImGui_Selectable(ctx, "None##ccFeedbackNone", chosen == "") then
            settings.ccFeedbackOutput = ""
            opts.save()
        end
        local listed = false
        for _, out in ipairs(cc_feedback.outputs()) do
            if out.name == chosen then listed = true end
            -- By index as well as name: two of one model of device answer to one name.
            if reaper.ImGui_Selectable(ctx, out.name .. "##ccFeedback" .. out.index,
                                       out.name == chosen) then
                settings.ccFeedbackOutput = out.name
                opts.save()
            end
        end
        -- Chosen and not there now, but still the setting, and sent to again the moment
        -- it is plugged back in. Shown, so nobody wonders where it went.
        if chosen ~= "" and not listed then
            reaper.ImGui_Selectable(ctx, chosen .. " (not connected)##ccFeedbackGone", true)
        end
        reaper.ImGui_EndMenu(ctx)
    end
    if opts.tip then
        opts.tip("Motorised faders follow the music: selecting a track sends the last value\n" ..
            "of every CC its articulation script has played, and each change is sent as\n" ..
            "it plays. Grab a fader while recording in touch-replace and only what you\n" ..
            "move is replaced.\n\n" ..
            "Sent on the channel each CC was played on. The output has to be enabled in\n" ..
            "REAPER's Preferences > MIDI Devices. Scripts made before this need saving\n" ..
            "again in the Creator before they keep their CCs.")
    end
end

return export
