-- @noindex

local export = {}

-- Which articulation a note's length calls for. The switch for it lives here as well as
-- on the web surface, out of the one ExtState both read, so a map does not have one
-- answer on the page and another in here.
local auto_articulation = require("auto_articulation")
local auto_articulation_ui = require("auto_articulation_ui")

-- Whether a note carrying an articulation moves what was chosen, or only what is playing.
-- Read out of the same ExtState the script is told it from, so there is one answer.
local last_selected = require("last_selected")




local function notation_events_settings()    
    reaper.ImGui_SeparatorText(ctx, "Assigning articulation")

    -- First, because it is asked first: a note long enough to be a legato is given the
    -- legato, and only a note this has nothing to say about falls to the one below.
    local autoOn = auto_articulation.storedOn()
    if reaper.ImGui_Checkbox(ctx, "Auto articulation", autoOn) then
        auto_articulation.storeOn(not autoOn)
    end
    setToolTipFunc("Gives a recorded note the articulation its length calls for:\n" ..
        "the short one for a short note, the long one for a long one.\n\n" ..
        "The map's AA column says which articulation is which, and the Creator's\n" ..
        "instrument settings can turn this off for one script. Asked before\n" ..
        '"Add current articulation to new notes", which decides the notes this\n' ..
        "leaves alone -- and notes drawn or stepped in, whose length was never played.")

    -- The same switch for the track in front of you, which beats both this one and the
    -- script's own setting. instrumentSettings is the map on the track, as the reader
    -- last read it.
    auto_articulation_ui.trackSwitch(ctx, track, {
        tip = setToolTipFunc,
        instrumentSettings = instrumentSettings,
    })

    if reaper.ImGui_BeginMenu(ctx, "Auto articulation settings") then
        auto_articulation_ui.rows(ctx, { tip = setToolTipFunc })
        reaper.ImGui_EndMenu(ctx)
    else
        auto_articulation_ui.closed()
    end
    setToolTipFunc("The note lengths the four kinds are divided by, and the words an\n" ..
        "articulation's name is looked for under where it has no icon.")

    -- What a note played live comes out as. A note off the timeline carries its own
    -- articulation and is unaffected either way; this is about the ones that do not.
    local stayOn = last_selected.storedOn()
    if reaper.ImGui_Checkbox(ctx, "Stay on last selected articulation", stayOn) then
        last_selected.storeOn(not stayOn)
    end
    setToolTipFunc("A note played live comes out as the articulation you chose, whatever\n" ..
        "the recording playing under it is on.\n\n" ..
        "Choose Legato, play a phrase that ends on a Staccato, then play the\n" ..
        "keyboard: with this on you get the Legato. With it off the recording\n" ..
        "leaves the script wherever it ended, which is what it used to do.\n\n" ..
        "The surfaces mark the two apart: the articulation you chose is the\n" ..
        "highlighted one, and bars either side of a button show what is playing.")

    if reaper.ImGui_Checkbox(ctx, "Add current articulation to new notes", settings.add_current_articulation_to_new_notes) then
        settings.add_current_articulation_to_new_notes = not settings.add_current_articulation_to_new_notes
        saveSettings()
    end
    setToolTipFunc("This will automatically add notation events to notes that are being added.\nThis only affects the midi editor.")
    
    if reaper.ImGui_Checkbox(ctx, "Add current articulation to notes without articulations", settings.add_current_articulation_to_notes_without_articulations) then
        settings.add_current_articulation_to_notes_without_articulations = not settings.add_current_articulation_to_notes_without_articulations
        saveSettings()
    end
    setToolTipFunc("When focus moves away from an item, this adds the currently selected articulation (from the FX sliders) to any note that doesn't already have articulation text.")

    if reaper.ImGui_Checkbox(ctx, "Remove articulation text when articulation script is removed", settings.remove_articulation_text_on_script_removal) then
        settings.remove_articulation_text_on_script_removal = not settings.remove_articulation_text_on_script_removal
        saveSettings()
    end
    setToolTipFunc("When the articulation script FX is removed from a track, this removes the articulation text from every note on every item on that track.")

    if reaper.ImGui_Checkbox(ctx, "Remove articulation text not matching the articulation script", settings.remove_non_matching_articulation_text) then
        settings.remove_non_matching_articulation_text = not settings.remove_non_matching_articulation_text
        saveSettings()
    end
    setToolTipFunc("When focus moves away from an item, this removes any articulation text that no longer matches the track's articulation script (including when the track has no articulation script at all).")

    reaper.ImGui_SetNextItemWidth(ctx, 60)
    local clicksChanged, newClicks = reaper.ImGui_SliderInt(ctx, "Clicks to set all notes when take is focused", settings.clicks_to_set_take_articulations or 1, 1, 3)
    if clicksChanged then
        settings.clicks_to_set_take_articulations = newClicks
        saveSettings()
    end
    setToolTipFunc("Number of consecutive clicks on the same articulation (within 1 second) required to overwrite all notes in a take.\n1 = immediate (default).")

    if reaper.ImGui_Checkbox(ctx, "Razor sets articulations on all notes in items", settings.razor_sets_articulations_on_all_notes_in_items) then
        settings.razor_sets_articulations_on_all_notes_in_items = not settings.razor_sets_articulations_on_all_notes_in_items
        saveSettings()
    end
    setToolTipFunc("With this off, a razor area sets the articulation on the notes that START inside it, so a note whose tail reaches into the area is left alone.\nWith it on, the area only picks which items are meant and every note in those items is set.")

    reaper.ImGui_SeparatorText(ctx, "Text events")
    if reaper.ImGui_Checkbox(ctx, "Mirror notation articulations to text events", settings.mirror_notation_articulations_to_text_events) then
        settings.mirror_notation_articulations_to_text_events = not settings.mirror_notation_articulations_to_text_events
        saveSettings()
    end
    setToolTipFunc("This will generate text events that shows in their own lane, whenever there's a new notation articulation (so you won't see repeated ones).\nThe text events can also be shown on the media item in the main window and offers a simpler overview")

    if reaper.ImGui_Checkbox(ctx, "Mirror notation dynamics to text events", settings.mirror_notation_dynamics_to_text_events) then
        settings.mirror_notation_dynamics_to_text_events = not settings.mirror_notation_dynamics_to_text_events
        saveSettings()
    end
    setToolTipFunc("This will generate text events that shows in their own lane, whenever there's a new notation dynamic (so you won't see repeated ones).\nThe text events can also be shown on the media item in the main window and offers a simpler overview")

    reaper.ImGui_SeparatorText(ctx, "Overlays")
    if reaper.ImGui_Checkbox(ctx, "Draw delay lines on Piano Roll", settings.draw_delay_lines_on_piano_roll) then
        settings.draw_delay_lines_on_piano_roll = not settings.draw_delay_lines_on_piano_roll
        saveSettings()
    end
    setToolTipFunc("This will draw custom lines showing the delay amount of a note, if the articulation attached uses a delay.")
end



-- What Options holds for a track whose notes belong to Instrument X.
--
-- Everything below this is about an articulation script, and a linked track has none --
-- its articulations are the instrument's, over there. So this stands in place of it
-- rather than beside it, and the one thing both have is a way out to the full settings.
local function instrumentXOptions(linked, instrumentX)
    local core = instrumentX.core
    reaper.ImGui_SeparatorText(ctx, "Instrument X")

    local status = reaper.GetExtState(core.SECTION, "status_" .. reaper.GetTrackGUID(track))
    reaper.ImGui_TextWrapped(ctx, status ~= "" and status
        or ("Linked to '" .. core.display_name(linked) .. "'"))

    reaper.ImGui_Spacing(ctx)

    -- The two directions, which is what anybody opens this for. Left as the words the
    -- link itself uses -- the service reads them straight off this track's own command.
    local function send(command)
        reaper.SetExtState(core.SECTION, "cmd_" .. reaper.GetTrackGUID(track),
            command .. "|" .. linked, false)
    end
    if reaper.ImGui_Selectable(ctx, "Pull from Instrument X") then send("pull") end
    setToolTipFunc("Replace this track's notes with what Instrument X has.")
    if reaper.ImGui_Selectable(ctx, "Push to Instrument X") then send("push") end
    setToolTipFunc("Replace Instrument X's notes with what is on this track.")

    reaper.ImGui_Separator(ctx)
    if reaper.ImGui_Selectable(ctx, "Instrument X settings...") then
        -- Asked for here and drawn at the end of the surface's own window: a menu opened
        -- from inside this one would belong to it and close with it.
        instrumentX.request()
    end
    setToolTipFunc("The link's own menu: which track it is linked to, the offset,\nwhat new notes get, and the lanes that are mirrored.")
end

function export.options()
    if reaper.ImGui_BeginMenu(ctx, "Options") then
        menuOpen = true
        local midi_editor = reaper.MIDIEditor_GetActive()

        local instrumentX = require("instrument_x_setup")
        -- No link is read where the link is held back (core.is_enabled), so Options is
        -- the script's own menu and nothing else.
        local linked = instrumentX.core.is_enabled() and track and instrumentX.core.get_link(track)
        if linked and linked ~= "" then
            instrumentXOptions(linked, instrumentX)
            reaper.ImGui_EndMenu(ctx)
            return
        end
        
        if midi_editor then
            if reaper.ImGui_BeginMenu(ctx, "View") then
                
                local show = reaper.GetToggleCommandStateEx(32060, 42101) == 1
                if reaper.ImGui_Checkbox(ctx, "Show notation text on notes", show) then
                    reaper.MIDIEditor_OnCommand(midi_editor, 42101) --View: Show notation text on notes 
                end
                
                local show = reaper.GetToggleCommandStateEx(32060, 40040) == 1
                if reaper.ImGui_Checkbox(ctx, "Show velocity handles on notes", show) then
                    reaper.MIDIEditor_OnCommand(midi_editor, 40040) --View: Show velocity handles on notes
                end
                
                local show = reaper.GetToggleCommandStateEx(32060, 40045) == 1
                if reaper.ImGui_Checkbox(ctx, "Show note names on notes", show) then
                    reaper.MIDIEditor_OnCommand(midi_editor, 40045) --View: Show note names on notes
                end
                
                
                local show = reaper.GetToggleCommandStateEx(32060, 40632) == 1
                if reaper.ImGui_Checkbox(ctx, "Show velocity numbers on notes", show) then
                    reaper.MIDIEditor_OnCommand(midi_editor, 40632) --View: Show velocity numbers on notes
                end
                
                reaper.ImGui_Separator(ctx)
                
                
                local show = reaper.GetToggleCommandStateEx(32060, 42472) == 1
                if reaper.ImGui_Checkbox(ctx, "Only show CCs on channels of selected notes (MPE mode)", show) then
                    reaper.MIDIEditor_OnCommand(midi_editor, 42472) --Options: only show CCs on channels of selected notes (MPE mode) 
                end
            
            
                reaper.ImGui_EndMenu(ctx)
            end
        
        
            if reaper.ImGui_BeginMenu(ctx, "Notation") then   
                if reaper.ImGui_Selectable(ctx, "Remove all notation for selected notes", false) then
                    reaper.MIDIEditor_OnCommand(midi_editor, 41298) --Notation: Remove all notation for selected notes 
                end
                
                reaper.ImGui_EndMenu(ctx)
            end
        else
            reaper.ImGui_Text(ctx, "Open midi editor to see midi editor options")
        end


        notation_events_settings()    
                    
        reaper.ImGui_EndMenu(ctx)
    end
end

function export.others()
    reaper.ImGui_SeparatorText(ctx, "Set all Articulation Scripts")
    
    local sliderName = "Trigger articulation on every note" --"Negative delay when not enough time"
    local firstSelectedTrackValue = change_articulation.findParamWithNameValue(track, fxNumber, sliderName)
    reaper.ImGui_TextColored(ctx, 0x777777FF, sliderName)
    local selectionTypes = {"Off", "On"}
    for i, s in ipairs(selectionTypes) do
        if reaper.ImGui_RadioButton(ctx, s .. "##"..sliderName, firstSelectedTrackValue == i - 1) then
            change_articulation.setSliderOnArticulationScripts_allTracks(sliderName, i - 1)
        end
        setToolTipFunc("You can choose to trigger articulation on every note input. Might be useful for some articulations.")
        if i < #selectionTypes then reaper.ImGui_SameLine(ctx) end                                
    end 

    local sliderName = "Force Delay" --"Negative delay when not enough time"
    local firstSelectedTrackValue = change_articulation.findParamWithNameValue(track, fxNumber, sliderName)
    reaper.ImGui_TextColored(ctx, 0x777777FF, sliderName)
    local selectionTypes = {"Off", "On"}
    for i, s in ipairs(selectionTypes) do
        if reaper.ImGui_RadioButton(ctx, s .. "##"..sliderName, firstSelectedTrackValue == i - 1) then
            change_articulation.setSliderOnArticulationScripts_allTracks(sliderName, i - 1)
        end
        setToolTipFunc("You can force the delay on all plugins")
        if i < #selectionTypes then reaper.ImGui_SameLine(ctx) end                                
    end 

    -- Hidden for now: the full negative delay is always used, and the generator writes
    -- the slider out commented, so there is nothing here to set. Left commented so it can
    -- come back with it.
    --[[
    local sliderName = "enough time" --"Negative delay when not enough time"
    local firstSelectedTrackValue = change_articulation.findParamWithNameValue(track, fxNumber, sliderName)
    reaper.ImGui_TextColored(ctx, 0x777777FF, "Negative delay when start playing too close to note")
    local selectionTypes = {"Full negative delay", "Use playstart to note, amount", "Do not delay"}
    for i, s in ipairs(selectionTypes) do
        if reaper.ImGui_RadioButton(ctx, s, firstSelectedTrackValue == i - 1) then
            change_articulation.setSliderOnArticulationScripts_allTracks(sliderName, i - 1)
        end
        setToolTipFunc("If your articulation is using Negative Delay, and you play closer to the note than the negative delay, choose what amount should delay.\nThis option is only relevant if you script contains Delay. This also affects rendering if there's no 'pre-roll' before notes with negative delay.\nThis will set all Articulation scripts")
        if i < #selectionTypes then reaper.ImGui_SameLine(ctx) end                                
    end
    ]]

    reaper.ImGui_NewLine(ctx)
    if sd_installed then 
        reaper.ImGui_SeparatorText(ctx, "Streamdeck")

        reaper.ImGui_SetNextItemWidth(ctx, 150)
        ret, settings.streamdeck_fontSize = reaper.ImGui_SliderInt(ctx, "Font size", settings.streamdeck_fontSize, 10, 60)
        if ret then     
            reaper.SetExtState("articulationMap", "streamdeck_fontSize", settings.streamdeck_fontSize, true)            
            saveSettings()
        end

        reaper.ImGui_SetNextItemWidth(ctx, 150)
        ret, settings.streamdeck_borderWidth = reaper.ImGui_SliderInt(ctx, "Border width", settings.streamdeck_borderWidth, 2, 20)
        if ret then     
            reaper.SetExtState("articulationMap", "streamdeck_borderWidth", settings.streamdeck_borderWidth, true)            
            saveSettings()
        end
        
        if reaper.ImGui_Button(ctx, (plugin_installed and "Update" or "Install") .. " stream deck plugin") then
            streamdeck.install_plugin()
        end
    
    end
    --reaper.ImGui_NewLine(ctx)
    reaper.ImGui_SeparatorText(ctx, "Others")
    if reaper.ImGui_Checkbox(ctx, "Show tooltip for articulation buttons", settings.show_tooltip_for_articaultion_buttons) then
        settings.show_tooltip_for_articaultion_buttons = not settings.show_tooltip_for_articaultion_buttons
        saveSettings()
    end
    setToolTipFunc("Disable to not see tooltip when hovering an articulation buttons")

    reaper.ImGui_SeparatorText(ctx, "App settings")

    local sep = package.config:sub(1,1)
    local settingsFolder = serverScriptPath .. "settings" .. sep

    if reaper.ImGui_Button(ctx, "Export settings") then
        reaper.RecursiveCreateDirectory(settingsFolder, 0)
        local dateStr = os.date("%Y%m%d_%H%M%S")
        local filename = settingsFolder .. "articulation_server_settings_" .. dateStr .. ".json"
        local f = io.open(filename, "w")
        if f then f:write(json.encodeToJson(settings)); f:close() end
    end
    setToolTipFunc("Saves the current settings to a JSON file in the 'settings' subfolder next to the background server script.")

    reaper.ImGui_SameLine(ctx)

    if reaper.ImGui_Button(ctx, "Import settings") then
        local _, filepath = reaper.JS_Dialog_BrowseForOpenFiles(
            "Import Settings", settingsFolder, "",
            "JSON\0*.json\0All files\0*.*\0", false)
        if filepath and filepath ~= "" then
            local f = io.open(filepath, "r")
            if f then
                local content = f:read("*a"); f:close()
                local imported = json.decodeFromJson(content)
                if imported and type(imported) == "table" then
                    settings = imported
                    saveSettings()
                end
            end
        end
    end
    setToolTipFunc("Load a previously exported settings JSON file from the 'settings' subfolder.")

    reaper.ImGui_SameLine(ctx)

    if reaper.ImGui_Button(ctx, "Reset settings") then
        resetToDefaultSettings()
    end
    setToolTipFunc("Removes all stored settings and restores every option to its default value.")

end

function export.buttons_tooltip()
    if settings.show_tooltip_for_articaultion_buttons then 
        reaper.ImGui_PushFont(ctx, font, 12)
        setToolTipFunc("- Hold Super to set all selected articulations to the same\n- Hold Shift to select articulations containing name exclusively.\n- Hold Shift + Ctrl to add articulations containing name to selection")
        reaper.ImGui_PopFont(ctx)
    end
end

return export