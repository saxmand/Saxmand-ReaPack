-- @noindex

package.path = reaper.ImGui_GetBuiltinPath() .. '/?.lua'
--local ImGui = require 'imgui' '0.9.3'

local is_new_value, filename, sectionID, cmdID, mode, resolution, val, contextstr = reaper.get_action_context()
-- Check where we load from
local toolbarSet
-- Function to set the toolbar icon state
local function setToolbarState(isActive)
    -- Set the command state to 1 for active, 0 for inactive
    if sectionID ~= -1 and cmdID then
        reaper.SetToggleCommandState(0, cmdID, isActive and 1 or 0)
        reaper.RefreshToolbar(0) -- Refresh the toolbar to update the icon
    end
end




if contextstr and #contextstr > 0 then
    --reaper.ShowConsoleMsg("from key command\n")
    --reaper.SetExtState("articulationMapOnDevice", "useOnlyOnDevice", "0", true)
    --showSurface = true
    --notShowingSurface = true
else
    --reaper.ShowConsoleMsg("from surface\n")
    --showSurface = false
    --notShowingSurface = true
end

-- load dependencies

local function isWindows()
    return reaper.GetOS():match("Win")
end

local seperator = package.config:sub(1,1)  -- path separator: '/' on Unix, '\\' on Windows
local scriptPath = debug.getinfo(1, 'S').source:match("@(.*[/\\])")
local scriptPathSubfolder = scriptPath .. "Functions" .. seperator   

isWin = isWindows()

local devMode = scriptPath:match("jesperankarfeldt") ~= nil
if devMode then
    local devFilesPath = reaper.GetResourcePath() .. "/Scripts/Saxmand-ReaPack-Private/Articulation Scripts/Functions/"
    package.path = package.path .. ";" .. devFilesPath .. "?.lua"
    --functionsFilePath = reaper.GetResourcePath() .. "/Scripts/Saxmand-ReaPack-Private/Articulation Scripts/Functions/"
    --functionsFileExtension  = "lua"
else
    --functionsFilePath = scriptPathSubfolder
    package.path = package.path .. ";" .. scriptPathSubfolder .. "?.dat"
    --functionsFileExtension  = "dat"
end
package.path = package.path .. ";" .. scriptPathSubfolder .. "?.lua"
package.path = package.path .. ";" .. scriptPathSubfolder .. "Helpers" .. seperator  .. "?.lua"

if not require("dependencies").main() then return end

-- Load the json functions
json = require("json")

file_handling = require("file_handling")
-- Load the articulation map export function
exportFunc = require("export")
modern_ui = require("modern_ui")
docking = require("imgui_docking")

-- Load the articulation map export function
track_depending_on_selection = require("track_depending_on_selection")
notation_events = require("notation_events")
streamdeck = require("streamdeck")
sd_installed, plugin_installed = streamdeck.check()

--add_script_to_instrument = require("add_script_to_instrument")
-- Load pathes
require("pathes")

readArticulationScript = require("read_articulation_script").readArticulationScript
if not readArticulationScript then
    reaper.ShowConsoleMsg("Somethings wrong!")
    --return
end
change_articulation = require("change_articulation")
changeArticulation = change_articulation.changeArticulation
updateArticulationJSFX = change_articulation.updateArticulationJSFX

local keyboardTriggerSurface = require("keyboard_trigger").keyboardTriggerSurface

local listOfArticulationsScripts = require("scripts_list").listOfArticulationsScripts

local listOverviewModule  = require("list_overview")
local listOverviewSurface = listOverviewModule.listOverviewSurface
openBrowserForConverterMode = listOverviewModule.openBrowserForConverterMode
converter = require("converter")





mirror_notation_to_unique_text_events = require("mirror_notation_to_unique_text_events").mirror_notation_to_unique_text_events

live_articulations = require("live_articulations")
-- Keeps an articulation script usable while REAPER is in low-latency monitoring, by
-- turning the script's own PDC off rather than letting REAPER bypass the whole effect.
local low_latency_pdc = require("low_latency_pdc")
convertProgramChangesToArticulations = live_articulations.convertProgramChangesToArticulations


-- Load the reaper sections id number, used for
local reaper_sections = dofile(scriptPath .. "/Functions/Helpers/reaper_sections.lua")


local defaultSettings = { 
    listOverview_onlyShowOnMidiEditor = false,
    listOverview_onlyShowWhenTheresAMap = false,
    listOverview_showLayerText = true,
    listOverview_showLayerTextWithSingleArticulation = true,
    listOverview_organizeButtonsInGroupNames = true,
    listOverview_showGroupNameAsHeader = true,
    listOverview_size = 100,
    listOverview_transparency = 20,
    keyboardTrigger_size = 100,
    keyboardTrigger_transparency = 30,
    keyboardTrigger_textSize = 14,
    keyboardTrigger_showGroupText = true,
    keyboardTrigger_passthroughKeys = true,
    keyboardTrigger_passthroughKeys_only_non = true,
    keyboardTrigger_unfocus_dimming = 40,
    show_tooltip_for_articaultion_buttons = true,
    draw_delay_lines_on_piano_roll = false,
    add_current_articulation_to_new_notes = true,
    add_current_articulation_to_notes_without_articulations = true,
    clicks_to_set_take_articulations = 1,

    streamdeck_fontSize = 32,
    streamdeck_borderWidth = 6,

    converter_auto_convert = false,
    converter_auto_open = false,
    converter_close_when_applying = true,
    converter_horizontal_layout = false,
    converter_show_transpose_column = false,
    converter_show_velocity_column  = false,
    converter_fuzzy_threshold = 0.3,
    converter_show_matching = true,
}

serverScriptPath = scriptPath  -- expose root path to loaded modules
local articulationServerExtState = "articulationServerExtState"

function saveSettings()
    local settingsStr = json.encodeToJson(settings)
    reaper.SetExtState(articulationServerExtState,"settings", settingsStr, true)
end

function resetToDefaultSettings()
    reaper.DeleteExtState(articulationServerExtState, "settings", true)
    settings = json.decodeFromJson(json.encodeToJson(defaultSettings))
    saveSettings()
end


if reaper.HasExtState(articulationServerExtState, "settings") then 
    local settingsStr = reaper.GetExtState(articulationServerExtState,"settings") 
    settings = json.decodeFromJson(settingsStr)
elseif reaper.HasExtState("", "settings") then -- will delete later!!
    local settingsStr = reaper.GetExtState("","settings") 
    settings = json.decodeFromJson(settingsStr)
else    
    settings = defaultSettings
    saveSettings()
end


-- BACKWARDS COMPATABILITY
for key, value in pairs(defaultSettings) do
    if type(value) == "table" then 
        if settings[key] == nil then
            settings[key] = {}
        end
        
        for subKey, subValue in pairs(value) do
            if settings[key][subKey] == nil then
                settings[key][subKey] = subValue
            end
        end
    else  
        if settings[key] == nil then
            settings[key] = value
        end
    end
end



-- SURFACES
keyboardTrigger_name = "Saxmand_Articulation_Keyboard Trigger Surface.lua"
keyboardTrigger_script_path = scriptPath .. keyboardTrigger_name
-- Register (or just retrieve if already added)
keyboardTrigger_command_id = reaper.AddRemoveReaScript(true, 0, keyboardTrigger_script_path, false)


converter_name = "Saxmand_Articulation_Converter.lua"
converter_script_path = scriptPath .. converter_name
converter_command_id = reaper.AddRemoveReaScript(true, 0, converter_script_path, false)

listOverview_name = "Saxmand_Articulation_List Overview Surface.lua"
listOverview_script_path = scriptPath .. listOverview_name
-- Register (or just retrieve if already added)
listOverview_command_id = reaper.AddRemoveReaScript(true, 0, listOverview_script_path, false)

popupListOverview_name = "Saxmand_Articulation_Popup List Overview Surface.lua"
popupListOverview_script_path = scriptPath .. popupListOverview_name
-- Register (or just retrieve if already added)
popupListOverview_command_id = reaper.AddRemoveReaScript(true, 0, popupListOverview_script_path, false)
popupListOverview_command_id_MIDI = reaper.AddRemoveReaScript(true, 32060, popupListOverview_script_path, false)

scriptsList_name = "Saxmand_Articulation_Scripts List.lua"
scriptsList_script_path = scriptPath .. scriptsList_name
-- Register (or just retrieve if already added)
scriptsList_command_id = reaper.AddRemoveReaScript(true, 0, scriptsList_script_path, false)

browserWindow_name = "Saxmand_Articulation_Scripts Browser"
browserWindow_script_path = scriptPath .. browserWindow_name
-- Register (or just retrieve if already added)
browserWindow_command_id = reaper.AddRemoveReaScript(true, 0, browserWindow_script_path, false)

background_server_command_id = cmdID

contextName = "Articulation_Scripts"

function setupLocalSurface()
    firstFrame = true
    ctx = reaper.ImGui_CreateContext(contextName)
    -- font = reaper.ImGui_CreateFont('Arial', 30, reaper.ImGui_FontFlags_Bold())
    font = reaper.ImGui_CreateFont('Arial')
    fontFat = reaper.ImGui_CreateFont('Arial', reaper.ImGui_FontFlags_Bold())

    reaper.ImGui_SetConfigVar(ctx, reaper.ImGui_ConfigVar_DragClickToInputText(), 1)
    -- imgui_font
    reaper.ImGui_Attach(ctx, font)
    reaper.ImGui_Attach(ctx, fontFat)
    return false
end

function EnsureValidContext(ctx)
    if not ctx or type(ctx) ~= "userdata" or not reaper.ImGui_ValidatePtr(ctx, "ImGui_Context*") then
        return setupLocalSurface()
    end
    return true
end

function setToggleCommandState(commandID, forceState, ensureBackgroundServer)
    local state = reaper.GetToggleCommandState(commandID)
    local enabled = state == 1
    if forceState ~= nil then
        enabled = not forceState
    end
    -- Toggle state
    if enabled then
        -- Turn off
        --ensureBackgroundServerIsRunning(true)
        reaper.SetToggleCommandState(0, commandID, 0)
        reaper.RefreshToolbar2(0, commandID)
    else
        if ensureBackgroundServer then
            ensureBackgroundServerIsRunning()
        end
        -- Turn on
        reaper.SetToggleCommandState(0, commandID, 1)
        reaper.RefreshToolbar2(0, commandID)
    end
end

local showToolTip = true
function setToolTipFunc(text, color)
    if showToolTip and text then  
        reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(),color and color or colorWhite) 
        reaper.ImGui_SetItemTooltip(ctx, text) 
        reaper.ImGui_PopStyleColor(ctx)
    end
end

-- RUN

--reaper.ImGui_ValidatePtr(
--finish = false
--unfocused = 0A
--lastKeyInput = ""

--lastClickedColor = reaper.GetExtState(contextName, "lastClickedColor") or ""

local refocusTimer = 100
local isMouseWasReleased_Timer = 0
local refocusBasedOnTimer = false
local timeSinceMouseRelease = 0
local lastTrack
local last_toolbar_state = nil  -- Track the previous toolbar button state
local PreDelayEngine  = require("pre_delay_lib.pre_delay_engine")
local engine
if settings.draw_delay_lines_on_piano_roll then
    engine = PreDelayEngine.new()
end
--local art_maps = {}

-- While the mouse is held down (e.g. dragging an item across tracks), a take's articulation
-- text shouldn't be re-validated/re-filled against whatever track it's transiently passing
-- over - only against where it actually ends up. So if the mouse is down, defer settling the
-- take's articulation text until release.
local pendingArticulationTextSettleTake = nil
local pendingAutoConvert = false
local pendingAutoOpen    = false
local function settleArticulationText(take)
    if not take then return end
    if isMouseDown then
        pendingArticulationTextSettleTake = take
        return
    end
    if settings.remove_non_matching_articulation_text then
        change_articulation.removeNonMatchingArticulationText(take)
    end
    if settings.add_current_articulation_to_notes_without_articulations then
        change_articulation.addCurrentArticulationToNotesWithoutArticulations(take)
    end
end

local function loop()
    low_latency_pdc.update()
    -- A live MIDI marker left on a track whose articulation script has gone.
    require("live_midi_marker").sweepSelectedTracks()

    state            = reaper.JS_Mouse_GetState(-1)
    isShiftPressed   = (state & 0x08) ~= 0
    isSuperPressed   = (state & (isWin and 0x20 or 0x04)) ~= 0
    isAltPressed     = (state & 0x10) ~= 0
    isCtrlPressed    = (state & (isWin and 0x04 or 0x20)) ~= 0
    isMouseDown      = (state & 0x01) ~= 0
    isMouseReleased  = (state & 0x01) == 0
    isMouseRightDown = (state & 0x02) ~= 0

    if pendingArticulationTextSettleTake and not isMouseDown then
        local pendingTake = pendingArticulationTextSettleTake
        pendingArticulationTextSettleTake = nil
        if reaper.ValidatePtr2(0, pendingTake, "MediaItem_Take*") then
            settleArticulationText(pendingTake)
            mirror_notation_to_unique_text_events(pendingTake)
        end
    end

    local time       = reaper.time_precise()
    isMouseClick     = isMouseDown and not isMouseDownStart
    if isMouseDown then isMouseDownStart = true end
    if isMouseReleased then
        isMouseWasReleased = false
        if isMouseDownStart then
            isMouseWasReleased = true
            isMouseWasReleased_Timer = time
        end
        isMouseDownStart = false
    end
    if isMouseWasReleased then
        timeSinceMouseRelease = time - isMouseWasReleased_Timer
        refocusBasedOnTimer = timeSinceMouseRelease > refocusTimer / 1000
    end

    isAnyMouseDown = isMouseDown or isMouseRightDown


    local ReloadArticulation = reaper.GetExtState(contextName, "ReloadArticulation") == "1"
    if ReloadArticulation then
        reaper.SetExtState(contextName, "ReloadArticulation", "0", true)
        lastTrack = nil
    end
    
    
    --if not isMouseDown then -- we only update on mouse release, in case we a dragging a region around
        track, section_id, fxName, fxNumber, item, take, midi_editor, focusIsOn, focusHwnd = track_depending_on_selection.trackDependingOnSelection()
    --end

    if settings.draw_delay_lines_on_piano_roll and midi_editor and fxNumber then 
        max_time_to_reset_legato = change_articulation.findParamWithNameValue(track, fxNumber, "Max time to reset legato") or 0
        if last_max_time_to_reset_legato and last_max_time_to_reset_legato ~= max_time_to_reset_legato then
            refreshEngine = true
        end
        if refreshEngine then
            engine:triggerDelayMapRefreshForTrack(track)
            refreshEngine = false
        end
        last_max_time_to_reset_legato = max_time_to_reset_legato
    end

    -- Flush deferred converter actions once the mouse is released and track is settled
    if not isMouseDown then
        if pendingAutoConvert and take then
            pendingAutoConvert = false
            converter.applyConversionToTake(take, converterStoredOnlyMappings, nil, true)
        end
        if pendingAutoOpen then
            pendingAutoOpen = false
            if #converterOriginalNames > 0 and (converterHasUnmapped or not settings.converter_auto_convert) then
                if reaper.GetToggleCommandState(converter_command_id) ~= 1 then
                    setToggleCommandState(converter_command_id, true, false)
                end
            end
        end
    end

    -- Poll browser script selection (browser writes this when user picks a script for converter)
    local selectedScriptData = reaper.GetExtState("articulationMapConverter", "selectedScriptData")
    if selectedScriptData ~= "" then
        local selectedFor = reaper.GetExtState("articulationMapConverter", "selectedFor")
        reaper.SetExtState("articulationMapConverter", "selectedScriptData", "", false)
        reaper.SetExtState("articulationMapConverter", "selectedFor", "", false)
        local data = json.decodeFromJson(selectedScriptData)
        if data and data.triggerTableLayers then
            -- JSON encodes integer-keyed tables with string keys; convert back to numbers for ipairs
            local intLayers = {}
            for k, v in pairs(data.triggerTableLayers) do
                local n = tonumber(k)
                if n then intLayers[n] = v end
            end
            data.triggerTableLayers = intLayers
            if selectedFor == "input" then
                local layerCount = 0
                for _ in pairs(data.triggerTableLayers) do layerCount = layerCount + 1 end
                if layerCount > 1 then
                    converter.setPendingInputData(data)
                    reaper.SetExtState("articulationMapConverter", "converterShouldFocus", "1", false)
                else
                    converter.setManualInput(data)
                    reaper.SetExtState("articulationMapConverter", "converterShouldFocus", "1", false)
                end
            elseif selectedFor == "output" then
                converter.setManualOutput(data)
                reaper.SetExtState("articulationMapConverter", "converterShouldFocus", "1", false)
            end
        end
    end

    if not lastTrack or lastTrack ~= track or (last_fxNumber ~= fxNumber) then
        if settings.remove_articulation_text_on_script_removal and lastTrack and lastTrack == track and last_fxNumber and not fxNumber then
            change_articulation.removeArticulationTextFromTrack(lastTrack)
        end

        -- Clear manual converter scripts when focus changes; cancel any active browser selection mode
        if converterManualInputTriggerTableLayers or converterManualOutputTriggerTableLayers then
            converterManualInputTriggerTableLayers  = nil
            converterManualInputMapName             = nil
            converterManualOutputTriggerTableLayers = nil
            converterManualOutputMapName            = nil
            converterLastFxName                     = nil
        end
        if reaper.GetExtState("articulationMapConverter", "browserMode") ~= "" then
            reaper.SetExtState("articulationMapConverter", "browserMode", "", false)
        end

        triggerTables, triggerTableLayers, triggerTableKeys, artSliders, articulationNotFoundParam, delay_map, articulationLayerInfo = readArticulationScript(track, fxName)

        lastTrack = track
        last_fxNumber = fxNumber

        converter.refreshOriginals()
        if fxNumber and settings.converter_auto_open and #converterOriginalNames > 0 and (converterHasUnmapped or not settings.converter_auto_convert) then
            if isMouseDown then
                pendingAutoOpen = true
            elseif reaper.GetToggleCommandState(converter_command_id) ~= 1 then
                setToggleCommandState(converter_command_id, true, false)
            end
        end

        if track then
            trackNameRet, trackName = reaper.GetTrackName(track)
            if trackNameRet then
                reaper.SetExtState("articulationMapOnDevice", "trackName", trackName, false)
            end

            
            --
            if settings.draw_delay_lines_on_piano_roll and delay_map and midi_editor then 
                engine:setDelayMapProvider(function(track)
                    return delay_map
                end)
            end
        end
    end

    --reaper.StuffMIDIMessage(0, 0xF0, msgBytes)
    
    fx_is_bypassed = (track and fxNumber) and not reaper.TrackFX_GetEnabled(track, fxNumber) or false
    reaper.SetExtState("articulationMapOnDevice", "fx_is_bypassed", fx_is_bypassed and "1" or "0", false)
    
    if track and triggerTables then
        if fxNumber then
            local enableFxVal = reaper.GetExtState("articulationMapOnDevice", "enable_fx")
            if enableFxVal == "1" then
                reaper.SetExtState("articulationMapOnDevice", "enable_fx", "0", false)
                reaper.TrackFX_SetEnabled(track, fxNumber, true)
            end
            artSelected = {}
            layerCollabsed = {}
            groupCollabsed = {}
            
            local selectedArticulationsInLayers = {}
            for i, sl in ipairs(artSliders) do
                local selectedArtNumber = reaper.TrackFX_GetParam(track, fxNumber, sl.param)
                artSelected[sl.layer] = math.floor(selectedArtNumber)
                local collabsed = math.floor(reaper.TrackFX_GetParam(track, fxNumber, sl.param + 1)) == 1
                layerCollabsed[sl.layer] = collabsed
                
                --if artSelected[1] then
                --reaper.ShowConsoleMsg(triggerTableLayers[sl.layer][artSelected[sl.layer]+1].programChange .. " - " .. sl.layer .. "  art\n")
                --if triggerTableLayers[sl.layer] and triggerTableLayers[sl.layer][artSelected[sl.layer]+1] then 
                local prgNumber = triggerTableLayers[sl.layer] and triggerTableLayers[sl.layer][artSelected[sl.layer]+1] and triggerTableLayers[sl.layer][artSelected[sl.layer]+1].programChange or ""
                table.insert(selectedArticulationsInLayers, prgNumber)
                
                --reaper.SetExtState("articulationMapOnDevice", "selectedArticulationIdx" .. sl.layer, triggerTableLayers[sl.layer][artSelected[sl.layer]+1].programChange, false)
                --end
                --[[ 
                    local retval, newArtFromDevice = reaper.GetExtState("articulationMapOnDevice", "setArticulationFromDevice" .. sl.layer)                
                    if (retval == 1 and newArtFromDevice) and (newArtFromDevice ~= "") then 
                        reaper.ShowConsoleMsg(newArtFromDevice .. "  art\n")
                        if triggerTableLayers and triggerTableLayers[sl.layer] and triggerTableLayers[sl.layer][newArtFromDevice + 1] then
                            -- The entry, not just its name: a name can be in more than one layer, and without
                            -- the layer to go on the first one found is the one that moves.
                            changeArticulation(triggerTableLayers[sl.layer][newArtFromDevice + 1],
                                triggerTableLayers[sl.layer][newArtFromDevice + 1].articulation, focusIsOn)
                        end
                        reaper.SetExtState("articulationMapOnDevice", "setArticulationFromDevice" .. sl.layer, "", false)
                    end ]]                    
            end
            if #selectedArticulationsInLayers == #artSliders then 
                local selectedArticulationsInLayersText = table.concat(selectedArticulationsInLayers, ";")  
                --reaper.ShowConsoleMsg(selectedArticulationsInLayersText .. "\n")
                reaper.SetExtState("articulationMapOnDevice", "selectedArticulationIdx", selectedArticulationsInLayersText, false)
            end
            
            
            
            local articulationPressedFromDevice = reaper.GetExtState("articulationMapOnDevice", "setArticulationFromDevicePressed")
            if articulationPressedFromDevice ~= "" then
                if triggerTables and triggerTables[articulationPressedFromDevice + 1] then
                    changeArticulation(triggerTables[articulationPressedFromDevice + 1], triggerTables[articulationPressedFromDevice + 1].articulation, focusIsOn)
                end
                reaper.SetExtState("articulationMapOnDevice", "setArticulationFromDevicePressed", "", false)
            end

            local articulationReleasedFromDevice = reaper.GetExtState("articulationMapOnDevice", "setArticulationFromDeviceReleased")
            if articulationReleasedFromDevice ~= "" then
                if triggerTables and triggerTables[articulationReleasedFromDevice + 1] then
                    changeArticulation(triggerTables[articulationReleasedFromDevice + 1], triggerTables[articulationReleasedFromDevice + 1].articulation, focusIsOn, nil, true)
                end
                reaper.SetExtState("articulationMapOnDevice", "setArticulationFromDeviceReleased", "", false)
            end

            --selectedArticulationIdx, minval, maxval = reaper.TrackFX_GetParam(track, fxNumber, 0) -- 0 is the parameter index, 0 is the parameter value
        end
    else
        reaper.SetExtState("articulationMapOnDevice", "trackName", "", false)
        reaper.SetExtState("articulationMapOnDevice", "articulations", "", false)
        reaper.SetExtState("articulationMapOnDevice", "mapName", "", false)
    end

 
    
    
    --useOnlyOnDevice = reaper.GetExtState("articulationMapOnDevice", "useOnlyOnDevice") == "1"
    
    
    --[[
        if useOnlyOnDevice then
            --notShowingSurface = true
            showSurface = false
        else
            showSurface = true
            --notShowingSurface = true
        end
        ]]
    if not track then trackName = "[No Track]"; triggerTableLayers = {} end

    local listOverview_command_state = reaper.GetToggleCommandState(listOverview_command_id) == 1
    if listOverview_command_state and (not settings.listOverview_onlyShowWhenTheresAMap or fxNumber) then
        if midi_editor or not settings.listOverview_onlyShowOnMidiEditor then

            local windowIsFocused, closeWindow = listOverviewSurface(focusIsOn, false) -- show the list overview
            if windowIsFocused and focusHwnd and not keyboardTrigger_command_state then
                reaper.JS_Window_SetFocus(focusHwnd)
            end
            if closeWindow then 
                setToggleCommandState(listOverview_command_id, false, false)
            end
            --[[
            if midi_editor then
                -- trying is mouse not down to make sure we focus midi editor even when opening the window
                if (windowIsFocused) and not isMouseDown then -- and isMouseWasReleased) then
                    reaper.JS_Window_SetFocus(midi_editor)
                end
            else
                if windowIsFocused and isMouseWasReleased then
                    reaper.JS_Window_SetFocus(reaper.GetMainHwnd())
                end
            end
            ]]
        end
    end

    last_listOverview_command_state = listOverview_command_state

    local converter_command_state = reaper.GetToggleCommandState(converter_command_id) == 1
    if converter_command_state then
        local closeConverter = converter.converterSurface(focusIsOn)
        if closeConverter then
            setToggleCommandState(converter_command_id, false, false)
        end
    end

    -- POPUP
    local poupListOverview_command_state = reaper.GetToggleCommandState(popupListOverview_command_id) == 1
    if (poupListOverview_command_state) and (fxNumber) then
        local windowIsFocused, closeWindow = listOverviewSurface(focusIsOn, true) -- show the list overview
        --[[ if windowIsFocused and focusHwnd and not keyboardTrigger_command_state then
            reaper.JS_Window_SetFocus(focusHwnd)
        end ]]
        if closeWindow then 
            setToggleCommandState(popupListOverview_command_id, false, false)
        end
    end

    last_poupListOverview_command_state = poupListOverview_command_state


    if track and triggerTables then            

        local keyboardTrigger_command_state = reaper.GetToggleCommandState(keyboardTrigger_command_id) == 1
        --if not last_listOverview_command_state then last_listOverview_command_state = listOverview_command_state end 
        if keyboardTrigger_command_state then
            if fxNumber then
                keyboardTriggerSurface(focusIsOn, focusHwnd)
            --else
                --local keyboardTrigger_command_state = reaper.GetToggleCommandState(keyboardTrigger_command_id) == 1
                --if settings.showScriptsListIfNoArticulations then
                --keyboard_trigger_is_focusing_main = false
            end
        end
        
        local scriptsList_command_state = reaper.GetToggleCommandState(scriptsList_command_id) == 1
        if scriptsList_command_state and not fxNumber then
            if not listOfArticulationsScripts() then
                setToggleCommandState(scriptsList_command_id, false, false)
            end
        end

        last_keyboardTrigger_command_state = keyboardTrigger_command_state

        --last_focused_hwnd = reaper.JS_Window_GetForeground()
        --reaper.JS_Window_SetFocus(reaper.GetMainHwnd())

        if take  then
            
            --[[ convertProgramChangesToArticulations(take)
            settleArticulationText(last_take)
            mirror_notation_to_unique_text_events(last_take) ]]
            --[[ if last_take and not midi_editor then        
                convertProgramChangesToArticulations(last_take)
                settleArticulationText(last_take)
                mirror_notation_to_unique_text_events(last_take)
            end ]]         
            if (not last_take_convert or last_take_convert ~= take) or (not last_track_convert or last_track_convert ~= track) or (not last_focusIsOn_convert or last_focusIsOn_convert ~= focusIsOn) then                    
                
                if settings.converter_auto_convert then
                    if isMouseDown then
                        pendingAutoConvert = true
                    else
                        converter.applyConversionToTake(take, converterStoredOnlyMappings, nil, true)
                    end
                end

                convertProgramChangesToArticulations(take)
                settleArticulationText(take)
                mirror_notation_to_unique_text_events(take)

                last_take_convert = take
                last_focusIsOn_convert = focusIsOn
                last_track_convert = track
            end
        end

        if midi_editor and take then
            if not isMouseDown then 
                updateArticulationJSFX(take)     
            end
            --last_midi_editor = midi_editor       
        end
    end
    ---------------
    -- FINISHED ---
    ---------------

    if settings.draw_delay_lines_on_piano_roll then 
        if not engine then 
            engine = PreDelayEngine.new()
            if delay_map and midi_editor then 
                engine:setDelayMapProvider(function(track)
                    return delay_map
                end)
            end            
        else
            engine:tick()
        end
    else    
        if engine then 
            engine:destroy()    
            engine = nil
        end
    end
    --last_settings_draw_delay_lines_on_piano_roll = settings.draw_delay_lines_on_piano_roll

    if reaper.GetExtState("articulationMap", "stopScript") == "1" then
        stopScript = true
    end
    

    ----------------------
    -- toolbar settings --
    ----------------------
    --HIPOX CHANGE: maybe overkill, but it's better to be sure the button was previously on
    local toolbar_state = reaper.GetToggleCommandStateEx(sectionID, background_server_command_id)

    if toolbar_state ~= -1 then
        if last_toolbar_state == nil then
            last_toolbar_state = toolbar_state
        elseif last_toolbar_state == 1 and toolbar_state == 0 then
            stopScript = true
        end
        last_toolbar_state = toolbar_state
    end

    if stopScript then
        reaper.JS_Window_SetFocus(focusedWindow)        
        reaper.DeleteExtState("articulationMap", "stopScript", true)
        --return
    else
        reaper.SetExtState("articulationMap", "running", "1", false)
        reaper.defer(loop)
    end
end

--HIPOX CHANGE: moved before the loop
setToolbarState(true)
toolbarSet = true
reaper.defer(loop)

local function exit()
    if engine then engine:destroy() end
    reaper.SetExtState("articulationMapOnDevice", "trackName", "", false)
    reaper.SetExtState("articulationMapOnDevice", "articulations", "", false)
    reaper.SetExtState("articulationMap", "running", "0", true)
    setToolbarState(false)
end

reaper.atexit(exit)
