-- @noindex

-- The surfaces' Settings entry for CC feedback: which MIDI output the selected track's
-- CCs go to, or none. One setting for both surfaces, kept by the device's name; see
-- cc_feedback.lua for what is sent and when.

local cc_feedback = require("cc_feedback")

local export = {}

export.LABEL = "CC feedback to a controller"

-- REAPER's Preferences > Audio > MIDI Devices, the same number on every system.
export.MIDI_DEVICES_PAGE = 0x099

-- What the channel dropdown says for a setting: 0 is each CC on its own channel.
function export.channelLabel(setting)
    local channel = cc_feedback.channelOf(setting)
    return channel and ("Channel " .. channel) or "The channel it was played on"
end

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

        reaper.ImGui_Separator(ctx)
        reaper.ImGui_TextDisabled(ctx, "Sent on")
        local channel = cc_feedback.channelOf(settings.ccFeedbackChannel) or 0
        reaper.ImGui_SetNextItemWidth(ctx, 200)
        if reaper.ImGui_BeginCombo(ctx, "##ccFeedbackChannel", export.channelLabel(channel)) then
            for c = 0, 16 do
                if reaper.ImGui_Selectable(ctx, export.channelLabel(c) .. "##ccFeedbackChannel" .. c,
                                           c == channel) then
                    settings.ccFeedbackChannel = c
                    opts.save()
                end
            end
            reaper.ImGui_EndCombo(ctx)
        end

        reaper.ImGui_Separator(ctx)
        reaper.ImGui_TextDisabled(ctx, "Device must be enabled for output")
        if reaper.ImGui_Button(ctx, "MIDI device settings##ccFeedbackDevices") then
            reaper.ViewPrefs(export.MIDI_DEVICES_PAGE, "")
        end
        reaper.ImGui_EndMenu(ctx)
    end
    if opts.tip then
        opts.tip("Motorised faders follow the music: selecting a track sends the last value\n" ..
            "of every CC its articulation script has played, and each change is sent as\n" ..
            "it plays. Grab a fader while recording in touch-replace and only what you\n" ..
            "move is replaced.\n\n" ..
            "Sent on the channel each CC was played on, or all on the one chosen. The\n" ..
            "output has to be enabled in REAPER's Preferences > MIDI Devices. Scripts\n" ..
            "made before this need saving again in the Creator before they keep their CCs.")
    end
end

return export
