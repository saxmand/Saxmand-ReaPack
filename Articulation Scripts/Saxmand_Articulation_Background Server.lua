-- @noindex

package.path = reaper.ImGui_GetBuiltinPath() .. '/?.lua'
--local ImGui = require 'imgui' '0.9.3'

local is_new_value, filename, sectionID, cmdID, mode, resolution, val, contextstr = reaper.get_action_context()

-- The web surface's start button has to name an action to press, and REAPER settles the
-- name of a script's action when the script is installed: a name written into the page is
-- right on the machine it was taken from and nothing at all on the next, which is why the
-- button did nothing. The script writes its own name down where the page can read it, and
-- REAPER keeps it on disk, so it is still there when the script is not running -- which is
-- the only time the button is on the surface.
local ownCommandName = cmdID and reaper.ReverseNamedCommandLookup(cmdID)
if ownCommandName and ownCommandName ~= "" then
    reaper.SetExtState("articulationMapOnDevice", "startCommand", "_" .. ownCommandName, true)
end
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

dynamic_layers = require("dynamic_layers")
-- Which articulation a note's length calls for. The server only carries the switch for
-- one track here; the choosing itself is the reader's and the engine's.
auto_articulation = require("auto_articulation")
-- Whether a note carrying an articulation moves what was chosen, or only what is playing.
last_selected = require("last_selected")
-- And the part that notices there are recorded notes to ask about.
auto_articulation_apply = require("auto_articulation_apply")
articulation_reader = require("read_articulation_script")
readArticulationScript = articulation_reader.readArticulationScript
if not readArticulationScript then
    reaper.ShowConsoleMsg("Somethings wrong!")
    --return
end
change_articulation = require("change_articulation")
-- Writes to the articulation script go through this, so a track in Touch, Write or
-- Latch does not get an automation lane for them. See automation_guard.lua.
local automation_guard = require("automation_guard")
-- The selected track's CCs to a controller with motorised faders, when an output is
-- chosen in the surfaces' Settings. See cc_feedback.lua.
local cc_feedback = require("cc_feedback")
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


-- How the surfaces look, which is declared beside every other default the system has.
-- The Creator and the browser draw a preview of these same surfaces and read it from
-- there too, so there is one answer rather than two that have to agree.
local default_settings = require("default_settings")
local defaultSettings = default_settings.surface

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
    -- A copy, not the table itself. The back-compatibility pass below writes into
    -- settings, and settings being the defaults would write into the defaults -- which
    -- every other reader of this system, the preview included, would then be given.
    settings = json.decodeFromJson(json.encodeToJson(defaultSettings))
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
    -- The icons are hung on the context, or ReaImGui lets go of them on a frame that
    -- draws none and the next one that wants them makes them again. Said again on every
    -- context this makes, since the old one's pictures went with it.
    require("articulation_icons").useContext(ctx)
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

-- Started by REAPER as it starts -- the line the "Start the Background Server with REAPER"
-- box puts in REAPER's startup file says so -- the server opens the Articulations List (the
-- List Overview Surface) again if it was open when REAPER was last closed. Started by a
-- surface, it opens nothing the surface did not ask for. The list's state is kept as it
-- changes: see the loop.
local startup_action = require("startup_action")
local listOverviewWasOnKey = "listOverviewWasOn"
if ownCommandName and ownCommandName ~= "" then
    -- A line put there before it said so is put right, so the next start is known for
    -- what it is. Only ours: a file that does not start the server is not touched.
    startup_action.bringUpToDate("_" .. ownCommandName)
end
if startup_action.takeStartedWithReaper()
        and reaper.GetExtState("articulationMapOnDevice", listOverviewWasOnKey) == "1" then
    setToggleCommandState(listOverview_command_id, true, false)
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

-- The Instrument X link, mirrored from in here rather than from an always-on action of
-- its own. Asked for only once a track is actually linked: the module polls a folder
-- every 150 ms, which is not a thing to have running in a project that has never heard
-- of Instrument X.
--
-- Whether any track is linked is a walk of the track list, so it is asked a couple of
-- times a second rather than every frame; the answer only changes when somebody links
-- or unlinks one.
local instrument_x = require("instrument_x_service")
local instrumentXAskedAt, instrumentXWanted, instrumentXFolderMissing = 0, false, false
local INSTRUMENT_X_ASK_EVERY = 0.5

local function mirrorInstrumentX()
    -- Held back until the link is part of a release: nothing can be linked, so there is
    -- nothing to mirror and no folder to watch. (instrument_x_core.is_enabled)
    if not instrument_x.enabled() then return end
    local now = reaper.time_precise()
    if now - instrumentXAskedAt >= INSTRUMENT_X_ASK_EVERY then
        instrumentXAskedAt = now
        local wanted = instrument_x.anyLinked()
        if instrumentXWanted and not wanted then
            -- The last one was unlinked: let the sessions go rather than leave them
            -- holding tracks that are no longer anybody's.
            instrument_x.shutdown()
            instrumentXFolderMissing = false
        end
        instrumentXWanted = wanted
    end
    if not instrumentXWanted or instrumentXFolderMissing then return end
    -- False means the link folder could not be reached. Asking again every frame would
    -- be a message box every frame, so it is left alone until something links again.
    if not instrument_x.tick() then instrumentXFolderMissing = true end
end

-- A linked track's articulations, in place of a script's
--
-- A track whose notes belong to Instrument X has no articulation script to read, so the
-- trigger table the surfaces draw from is built out of what the link knows instead. Built
-- on the same terms the script's is: once, when the track changes -- and again when the
-- articulation list itself changes, which it does late, because the bridge only learns it
-- once that track has been the current one in Instrument X.
local instrument_x_articulations = require("instrument_x_articulations")
local instrument_x_instrument = require("instrument_x_instrument")
local instrumentXSignature, instrumentXCheckedAt, instrumentXWatchedAt = nil, 0, 0

-- Whether the surfaces are showing Instrument X's articulations right now.
local function instrumentXIsShowing()
    return instrumentXSignature ~= nil
end

local function mirrorInstrumentXArticulations(theTrack, theFxName)
    -- As above. The signature stays nil, so instrumentXIsShowing() stays false and every
    -- surface reads the track as a track with no link.
    if not instrument_x.enabled() then return end
    local now = reaper.time_precise()
    local signature = (theTrack and not theFxName) and instrument_x_articulations.signature(theTrack) or nil

    if signature ~= instrumentXSignature then
        local wasShowing = instrumentXSignature ~= nil
        instrumentXSignature = signature
        instrument_x_articulations.forget()
        if signature then
            triggerTables, triggerTableLayers, triggerTableKeys, artSliders,
                articulationNotFoundParam, delay_map, articulationLayerInfo =
                    instrument_x_articulations.rowsFor(theTrack)
            -- These three say what a script's sliders are set to, and there is no script.
            -- Left as they were they would be the last track's answers, read against this
            -- track's rows.
            artSelected, layerCollabsed, groupCollabsed = {}, {}, {}
        elseif wasShowing then
            -- The link has gone while the track stayed: back to whatever the track really
            -- has, which on a track with no script is nothing at all. Only then -- on any
            -- other change the read above has already done it.
            triggerTables, triggerTableLayers, triggerTableKeys, artSliders,
                articulationNotFoundParam, delay_map, articulationLayerInfo =
                    readArticulationScript(theTrack, theFxName)
        end
        instrumentXCheckedAt = now
        return
    end
    if not signature then return end

    -- Whether it is on is asked of the notes, which is the only place it is written. Not
    -- every frame: the list itself does not move, and reading it is a walk through each
    -- item's notation events.
    if now - instrumentXCheckedAt >= 0.1 then
        instrumentXCheckedAt = now
        instrument_x_articulations.refresh(theTrack, triggerTables, now)
    end

    -- And a dummy instrument put on this track gets its blocker in front of it. Only a
    -- linked track can have one, so this is the only place it needs asking, and twice a
    -- second is often enough for something that follows the user picking an instrument
    -- out of REAPER's own browser.
    if now - instrumentXWatchedAt >= 0.5 then
        instrumentXWatchedAt = now
        instrument_x_instrument.watch(theTrack)
    end
end

-- What the web surface is told about a linked track. The same four things the script
-- branch below sends, with the one difference that there is no layer to switch: an
-- Instrument X track has one list and it is always on show.
-- The two things the web surface is told about its lines that the reader does not clear
-- for itself: they were added here rather than there, so they are emptied here too. Left
-- behind, a map that has gone would go on saying how wide the lines of the next one are.
-- The web surface's layout, which belongs to the articulation script rather than to the
-- device showing it: every track carrying that script is laid out the same way, and so is
-- every device that opens one.
--
-- Which map that is, is read back off what has just been published rather than worked out
-- again here. Whatever name the surface is showing is the name the layout is filed under,
-- and that is true of a map, of an Instrument X track, and of a track with neither.
--
-- The page asks for a layout to be stored rather than storing it itself, because the page
-- does not know which map its keys came from -- it is sent the name to write in its title,
-- not a thing to file under. The ask is taken away as it is answered, so a layout set once
-- is not filed again on every pass.
local surface_layout = require("surface_layout")

local function serveSurfaceLayout()
    local mapName = reaper.GetExtState("articulationMapOnDevice", "mapName")
    local key = surface_layout.keyFor(mapName)
    local asked = reaper.GetExtState("articulationMapOnDevice", "surfaceLayoutSet")
    if asked ~= "" then
        reaper.DeleteExtState("articulationMapOnDevice", "surfaceLayoutSet", false)
        -- "<key>|<layout>": which map the page was SHOWING when the switch was moved, and
        -- what it was moved to. Filed under that rather than under whatever map this pass
        -- is looking at, because the two differ exactly when it matters -- a track changed
        -- while a finger was on the menu, or an ask that arrived a pass late, would
        -- otherwise lay out the map that has just come in and leave the one that was
        -- actually being set as it was.
        --
        -- A page from before this said only the layout, and a web address can be typed by
        -- anything, so what comes back is read rather than trusted: a key is what keyFor
        -- writes and nothing else, and anything else falls back to the map on screen.
        local said, text = asked:match("^([^|]*)|(.*)$")
        if said and surface_layout.isKey(said) then
            surface_layout.storeKey(said, text)
        else
            surface_layout.storeKey(key, asked)
        end
    end
    -- The key goes to the page so it has something to hand back. Written as the map's own
    -- name would not do: it travels in a web address, where a space ends a word.
    if reaper.GetExtState("articulationMapOnDevice", "surfaceLayoutKey") ~= key then
        reaper.SetExtState("articulationMapOnDevice", "surfaceLayoutKey", key, false)
    end
    local stored = surface_layout.storedKey(key)
    if reaper.GetExtState("articulationMapOnDevice", "surfaceLayout") ~= stored then
        reaper.SetExtState("articulationMapOnDevice", "surfaceLayout", stored, false)
    end
end

local function clearWebLineInfo()
    reaper.SetExtState("articulationMapOnDevice", "maxPerGroup", "", false)
    reaper.SetExtState("articulationMapOnDevice", "layerNames", "", false)
end

local function publishInstrumentXToWeb()
    local articulations, styles = {}, {}
    for _, art in ipairs(triggerTables or {}) do
        articulations[#articulations + 1] = table.concat({
            art.group, art.title, art.layer, art.sd or 0 }, ":")
        styles[#styles + 1] = articulation_reader.webStyle(art)
    end
    articulation_reader.publishWebSurface(table.concat(articulations, ";"),
        table.concat(styles, ";"), articulationLayerInfo and articulationLayerInfo[1]
            and articulationLayerInfo[1].name or "Instrument X", settings)

    reaper.SetExtState("articulationMapOnDevice", "visibleLayers", "1", false)
    reaper.SetExtState("articulationMapOnDevice", "maxLayers", "1", false)
    reaper.SetExtState("articulationMapOnDevice", "maxArticulations",
        #(triggerTables or {}) .. ":" .. #(triggerTables or {}), false)
    reaper.SetExtState("articulationMapOnDevice", "maxPerLayer",
        tostring(#(triggerTables or {})), false)
    -- A group at a time, for a surface laid out that way. One list and all of it on show,
    -- so the lines are simply the groups in the order they come.
    reaper.SetExtState("articulationMapOnDevice", "maxPerGroup",
        table.concat(dynamic_layers.maxPerGroup({ triggerTables or {} },
            articulationLayerInfo), ":"), false)
    reaper.SetExtState("articulationMapOnDevice", "layerNames",
        dynamic_layers.namesText({ triggerTables or {} }, articulationLayerInfo), false)
    -- The page draws one chosen articulation and a note can carry several, so it is told
    -- about the first of them. The List Overview and the Keyboard Trigger show them all.
    local first = instrument_x_articulations.firstOn(triggerTables)
    reaper.SetExtState("articulationMapOnDevice", "selectedArticulationIdx",
        first and tostring(first.programChange) or "", false)
end

-- What every surface is told about the map they are holding, wherever it came from.
--
-- The layer questions are the same three the keyboard trigger and the List Overview
-- ask, answered here because only the server knows what the map is set to from one
-- moment to the next, and the presses come back the same way. None of it reads a
-- script: a map the Creator is showing has no script and is laid out by the same
-- rules. See live_preview.lua.
local function serveMapToSurfaces(focusIsOn)
    -- Which layers the arrangement is letting through, for the web surface to
    -- draw by: the same question the keyboard trigger and the List Overview ask,
    -- asked here because only the server knows what the script is set to from one
    -- moment to the next. A few bytes, so it goes every loop like the rest.
    reaper.SetExtState("articulationMapOnDevice", "visibleLayers",
        dynamic_layers.visibleText(triggerTableLayers, artSelected, articulationLayerInfo),
        false)
    -- And the most that can ever be on show at once, which a surface laying out a
    -- row or a column per layer has to know before it can size anything. Only the
    -- script can say it: which layers are two faces of one thing is in the names
    -- it carries, not in what the page is sent -- and so is which layers the
    -- arrangement can put on show together, which is the other half of the answer.
    --
    -- Counted both ways, lines that are layers and lines that are groups, since a
    -- surface put to one or the other needs its own count. The lists below say how
    -- full each line can be; these say how many of them there can be.
    reaper.SetExtState("articulationMapOnDevice", "maxLayers",
        dynamic_layers.maxLines(triggerTableLayers, articulationLayerInfo) .. ":" ..
        dynamic_layers.maxLines(triggerTableLayers, articulationLayerInfo, true),
        false)
    -- And how many keys that is: the most that can be on show at once, and the
    -- most any one line of them can hold. A surface told to keep its keys the
    -- same size as the layers come and go is sized from these.
    local maxKeys, widestLayer =
        dynamic_layers.maxArticulations(triggerTableLayers, articulationLayerInfo)
    reaper.SetExtState("articulationMapOnDevice", "maxArticulations",
        maxKeys .. ":" .. widestLayer, false)
    -- And line by line, for a surface that gives a layer rows or columns of its
    -- own: how many rows a line needs cannot be worked out from a total.
    reaper.SetExtState("articulationMapOnDevice", "maxPerLayer",
        table.concat(dynamic_layers.maxPerLayer(triggerTableLayers,
            articulationLayerInfo), ":"), false)
    -- And the same again a group at a time, for a surface that gives each group a
    -- line rather than each layer. Counted here for the same reason: which layers
    -- are two faces of one thing is in the names the script carries.
    reaper.SetExtState("articulationMapOnDevice", "maxPerGroup",
        table.concat(dynamic_layers.maxPerGroup(triggerTableLayers,
            articulationLayerInfo), ":"), false)
    -- What the layers are called, for a surface that writes the name beside the
    -- line. The page is told the group of every articulation already; the layer's
    -- name is the script's, and nothing else on the page carries it.
    reaper.SetExtState("articulationMapOnDevice", "layerNames",
        dynamic_layers.namesText(triggerTableLayers, articulationLayerInfo), false)
    
    
    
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
end

-- The Creator's own table, in place of whatever is on the track
--
-- With Live preview on, the surfaces show the map being edited and follow it as it is
-- typed. Nothing has been generated and nothing has been put on a track: the map comes
-- across as the JSON a script carries at the top of it and is read by the same two
-- functions a script's read uses, so it is laid out by exactly the rules the real script
-- would be. See live_preview.lua.
local live_preview = require("live_preview")
local livePreviewSignature = nil

local function livePreviewIsShowing()
    return livePreviewSignature ~= nil
end

-- Said when something else has written over the tables, so that the mirror below reads the
-- preview again rather than leaving the surfaces on whatever replaced it.
function forgetLivePreview()
    livePreviewSignature = nil
end

-- Read when the Creator says it has written something, and not otherwise: the stamp
-- changes once per edit, where the map itself is a few hundred lines of JSON.
local function mirrorLivePreview()
    local signature = live_preview.signature()
    if signature == livePreviewSignature then return end
    local wasShowing = livePreviewSignature ~= nil
    livePreviewSignature = signature

    if signature then
        triggerTables, triggerTableLayers, triggerTableKeys, artSliders,
            articulationNotFoundParam, delay_map, articulationLayerInfo =
                articulation_reader.readMapTable(live_preview.offered(),
                    live_preview.offeredName())
        -- What is chosen in each layer is the server's own answer here, because there is no
        -- script holding it. It stands across an edit -- renaming an articulation is not
        -- choosing another one -- but a layer that has lost the row that was chosen goes
        -- back to its first, and a layer that is new starts on it.
        artSelected = artSelected or {}
        layerCollabsed, groupCollabsed = {}, {}
        for layer, chosenIn in pairs(artSelected) do
            local inLayer = triggerTableLayers[layer]
            -- One past a layer's last articulation is nothing chosen in it, which is how a
            -- layer holding one articulation is switched off. It is a position rather than
            -- a row, so it is not asked to be one: asking for the row put every switch
            -- that had just been switched off straight back on again.
            local count = dynamic_layers.articulationsIn(inLayer)
            if not inLayer or math.floor(chosenIn) > count then
                artSelected[layer] = nil
            end
        end
        for layer in ipairs(triggerTableLayers) do
            if artSelected[layer] == nil then
                -- A layer holding one articulation is a switch, and a switch starts off --
                -- the position past its only articulation. The same answer the generated
                -- script's slider starts on, so the preview and the real thing agree about
                -- a map nobody has touched yet. See initIndex in export.lua.
                artSelected[layer] =
                    dynamic_layers.layerIsASwitch(triggerTableLayers, layer) and 1 or 0
            end
        end
    elseif wasShowing then
        -- Back to whatever the track really has. Asked for rather than done here: the read
        -- is in one place, and it knows about the converter and the rest of what a track
        -- changing means.
        lastTrack = nil
        artSelected, artPlaying = {}, {}
    end
end

-- What the surfaces are told about the map the Creator is showing. The same as a script's
-- branch, with the one difference that nothing is read off a script: what is chosen is
-- what the surfaces have been clicking, and it is handed back so the Creator can play it.
local function publishLivePreviewToWeb(focusIsOn)
    artSelected = artSelected or {}
    local chosen = {}
    for _, sl in ipairs(artSliders or {}) do
        local inLayer = triggerTableLayers and triggerTableLayers[sl.layer]
        local at = inLayer and inLayer[math.floor(artSelected[sl.layer] or 0) + 1]
        chosen[#chosen + 1] = at and at.programChange or ""
    end
    reaper.SetExtState("articulationMapOnDevice", "selectedArticulationIdx",
        table.concat(chosen, ";"), false)
    -- Nothing is sounding a preview on its own: there is no script for a note to move, so
    -- what was chosen is all there is to mark. See last_selected.lua.
    reaper.SetExtState("articulationMapOnDevice", "playingArticulationIdx", "", false)
    reaper.SetExtState("articulationMapOnDevice", "stayOnLastSelected", "0", false)
    live_preview.storeChosen(artSelected, triggerTableLayers,
        dynamic_layers.visibleFor(triggerTableLayers, artSelected, articulationLayerInfo))
    serveMapToSurfaces(focusIsOn)
end

-- The web surface's track arrows
--
-- REAPER has already moved the selection by the time this is read: the action and this
-- word about it travel in one request. What is left is to make that track the one every
-- surface is showing, which is not something REAPER does by itself here -- it reads the
-- selection off its own window, and only while that window has the focus, and a surface
-- on a phone means it has not. Nothing is forced on the next read: the track is handed to
-- the module that answers that question, which also puts REAPER's cursor on the track
-- panel, so the answer is the same whichever way it comes to be asked.
local function followSelectedTrackIfAsked()
    if reaper.GetExtState("articulationMap", "followSelectedTrack") ~= "1" then return end
    reaper.DeleteExtState("articulationMap", "followSelectedTrack", false)
    local selected = reaper.GetSelectedTrack(0, 0)
    -- The step ran into the end of the track list, or there are no tracks at all.
    if not selected then return end
    track_depending_on_selection.focusOnTrack(selected)
end

local function loop()
    low_latency_pdc.update()
    -- A live MIDI marker left on a track whose articulation script has gone.
    require("live_midi_marker").sweepSelectedTracks()
    mirrorInstrumentX()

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
    
    
    followSelectedTrackIfAsked()

    --if not isMouseDown then -- we only update on mouse release, in case we a dragging a region around
        track, section_id, fxName, fxNumber, item, take, midi_editor, focusIsOn, focusHwnd = track_depending_on_selection.trackDependingOnSelection()
    --end

    -- Every pass: a track newly in front of the surfaces has its CCs sent, and the one
    -- that stays there each change as it plays. Nothing at all with no output chosen.
    cc_feedback.update(track, fxNumber, settings.ccFeedbackOutput, nil, settings.ccFeedbackChannel)

    if settings.draw_delay_lines_on_piano_roll and midi_editor and fxNumber then 
        max_time_to_reset_legato = change_articulation.findParamWithNameValue(track, fxNumber, "Max time to reset legato") or 0
        -- Whether a note with no articulation of its own plays the last one. The delay
        -- overlay draws a line under such a note only where the script delays it, which
        -- is only with this on. A script from before the setting has no such slider, and
        -- plays a bare note undelayed. The value is taken on its own first: the lookup
        -- answers the slider's range after it, which tonumber would read as a number base,
        -- and it answers nothing at all for a missing slider, which tonumber throws on too.
        local usesLast = change_articulation.findParamWithNameValue(track, fxNumber,
            "Notes with no articulation uses last")
        no_articulation_uses_last = (tonumber(usesLast) or 0) >= 0.5
        -- With it on, the notes ahead of the first named one play what the sliders are on,
        -- so choosing another articulation moves their lines too.
        local delayChosen = no_articulation_uses_last and table.concat(artSelected or {}, ",") or ""
        if last_max_time_to_reset_legato and (last_max_time_to_reset_legato ~= max_time_to_reset_legato
            or last_no_articulation_uses_last ~= no_articulation_uses_last
            or last_delay_chosen ~= delayChosen) then
            refreshEngine = true
        end
        if refreshEngine then
            engine:triggerDelayMapRefreshForTrack(track)
            refreshEngine = false
        end
        last_max_time_to_reset_legato = max_time_to_reset_legato
        last_no_articulation_uses_last = no_articulation_uses_last
        last_delay_chosen = delayChosen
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
            converterManualOutputLayerInfo          = nil
            converterLastFxName                     = nil
        end
        if reaper.GetExtState("articulationMapConverter", "browserMode") ~= "" then
            reaper.SetExtState("articulationMapConverter", "browserMode", "", false)
        end

        triggerTables, triggerTableLayers, triggerTableKeys, artSliders, articulationNotFoundParam, delay_map, articulationLayerInfo = readArticulationScript(track, fxName)
        -- A map read again -- saved in the Creator, or another track's -- is drawn with at
        -- once, and not only the next time the MIDI editor's view moves.
        refreshEngine = true

        -- That has just put the selected track's script where a preview was. Forgetting
        -- what is showing makes the mirror below read it again, in this same pass, so a
        -- track being selected does not take the Creator's map off the surfaces.
        forgetLivePreview()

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
            --
            if settings.draw_delay_lines_on_piano_roll and delay_map and midi_editor then 
                engine:setDelayMapProvider(function(track)
                    return delay_map
                end)
            end
        end
    end

    --reaper.StuffMIDIMessage(0, 0xF0, msgBytes)

    -- After the read above, which has just put a script's table in place (or an empty one
    -- for a track with no script): a linked track's articulations go in its stead.
    mirrorInstrumentXArticulations(track, fxName)

    -- And the Creator's table in place of either of them. Last, so it wins: somebody
    -- watching their own map asked to see it, and what happens to be on the selected
    -- track is not what they asked for.
    mirrorLivePreview()

    -- Whether to grey the surfaces out and write "Articulation Script Bypassed" across
    -- them.
    --
    -- Not while a preview is showing. A preview is the Creator's table and not the track's
    -- script, and the Creator switches the track's script off for as long as the preview is
    -- up -- so reading the track's bypass greyed out the very thing that had been asked
    -- for, over a script the preview is deliberately standing in for.
    if livePreviewIsShowing() then
        fx_is_bypassed = false
    else
        fx_is_bypassed = (track and fxNumber) and not reaper.TrackFX_GetEnabled(track, fxNumber) or false
    end
    reaper.SetExtState("articulationMapOnDevice", "fx_is_bypassed", fx_is_bypassed and "1" or "0", false)
    
    -- Or a preview, which belongs to the Creator and not to a track: with nothing selected
    -- there is still a map to show. See live_preview.lua.
    if (track or livePreviewIsShowing()) and triggerTables then
        -- A recording, or notes dropped in from retrospective MIDI, each note given the
        -- articulation its own length calls for. Asked every pass: it is a count of the
        -- track's items until one of them is new, and does nothing at all until then.
        auto_articulation_apply.watch(track, triggerTables,
            function(articulation, layer)
                return change_articulation.nameWithArticulation(
                    track, artSliders, articulationLayerInfo, layer, articulation)
            end,
            auto_articulation.runs(auto_articulation.storedOn(),
                (instrumentSettings or {}).autoArticulation ~= false,
                auto_articulation.trackSetting(track))
            -- Never on a linked track. Its articulations belong to Instrument X and are
            -- written as notation rather than as note text, so naming a note for one of
            -- them here would write something nothing reads. And never against a preview,
            -- which is a map that is on no track and has nothing to play what it names.
            and not instrumentXIsShowing() and not livePreviewIsShowing(),
            -- How far apart two notes may be and still be one phrase: the script's own
            -- answer, so the naming and the playing agree about where a phrase stops.
            (instrumentSettings or {}).maxLegatoSpacingInMiliseconds)

        -- A script's sliders say what is chosen, and a preview has none: read anyway, the
        -- whole block below would overwrite the preview's answer with the track's.
        if fxNumber and not livePreviewIsShowing() then
            local enableFxVal = reaper.GetExtState("articulationMapOnDevice", "enable_fx")
            if enableFxVal == "1" then
                reaper.SetExtState("articulationMapOnDevice", "enable_fx", "0", false)
                reaper.TrackFX_SetEnabled(track, fxNumber, true)
            end
            artSelected = {}
            artPlaying = {}
            layerCollabsed = {}
            groupCollabsed = {}

            -- The script is told whether to stay on the articulation that was chosen, so
            -- that it and the surfaces answer to one switch rather than two. Only on a
            -- change: writing a parameter every pass would fill the undo history with a
            -- setting nobody touched. See last_selected.lua.
            if artSliders.stayOnLastSelectedParam then
                local wanted = last_selected.storedOn() and 1 or 0
                local says = reaper.TrackFX_GetParam(track, fxNumber,
                    artSliders.stayOnLastSelectedParam)
                if math.floor(says + 0.5) ~= wanted then
                    automation_guard.setParam(track, fxNumber,
                        artSliders.stayOnLastSelectedParam, wanted)
                end
            end

            local selectedArticulationsInLayers = {}
            local playingArticulationsInLayers = {}
            for i, sl in ipairs(artSliders) do
                local selectedArtNumber = reaper.TrackFX_GetParam(track, fxNumber, sl.param)
                -- Two questions on a script new enough to tell them apart: which
                -- articulation the person CHOSE, which is the one the surfaces highlight
                -- and the one a note played live comes out as, and which one is SOUNDING,
                -- which a recording moves as it rolls. On an older map there is only the
                -- one number, and nothing to mark as playing. See last_selected.lua.
                artSelected[sl.layer] = sl.chosenParam
                    and math.floor(reaper.TrackFX_GetParam(track, fxNumber, sl.chosenParam))
                    or math.floor(selectedArtNumber)
                artPlaying[sl.layer] = sl.chosenParam and math.floor(selectedArtNumber) or nil
                local collabsed = math.floor(reaper.TrackFX_GetParam(track, fxNumber, sl.param + 1)) == 1
                layerCollabsed[sl.layer] = collabsed
                
                --if artSelected[1] then
                --reaper.ShowConsoleMsg(triggerTableLayers[sl.layer][artSelected[sl.layer]+1].programChange .. " - " .. sl.layer .. "  art\n")
                --if triggerTableLayers[sl.layer] and triggerTableLayers[sl.layer][artSelected[sl.layer]+1] then 
                local prgNumber = triggerTableLayers[sl.layer] and triggerTableLayers[sl.layer][artSelected[sl.layer]+1] and triggerTableLayers[sl.layer][artSelected[sl.layer]+1].programChange or ""
                table.insert(selectedArticulationsInLayers, prgNumber)
                local playingPrg = artPlaying[sl.layer] and triggerTableLayers[sl.layer]
                    and triggerTableLayers[sl.layer][artPlaying[sl.layer] + 1]
                    and triggerTableLayers[sl.layer][artPlaying[sl.layer] + 1].programChange or ""
                table.insert(playingArticulationsInLayers, playingPrg)
                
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

            -- Marked only where the mark can be trusted. The surfaces are laid out for
            -- what was chosen, so what is playing is only pointed at while the two put the
            -- same layers on screen -- see last_selected.playingFits.
            if next(artPlaying) ~= nil
                and not last_selected.playingFits(triggerTableLayers, artSelected,
                                                  artPlaying, articulationLayerInfo) then
                artPlaying = {}
                for at = 1, #playingArticulationsInLayers do
                    playingArticulationsInLayers[at] = ""
                end
            end

            if #selectedArticulationsInLayers == #artSliders then 
                local selectedArticulationsInLayersText = table.concat(selectedArticulationsInLayers, ";")  
                --reaper.ShowConsoleMsg(selectedArticulationsInLayersText .. "\n")
                reaper.SetExtState("articulationMapOnDevice", "selectedArticulationIdx", selectedArticulationsInLayersText, false)
                -- And what is sounding, for the page to draw the bars against. Written
                -- beside the chosen one rather than instead of it: the surfaces show both.
                reaper.SetExtState("articulationMapOnDevice", "playingArticulationIdx",
                    table.concat(playingArticulationsInLayers, ";"), false)
                reaper.SetExtState("articulationMapOnDevice", "stayOnLastSelected",
                    last_selected.storedOn() and "1" or "0", false)
            end

            serveMapToSurfaces(focusIsOn)

            --selectedArticulationIdx, minval, maxval = reaper.TrackFX_GetParam(track, fxNumber, 0) -- 0 is the parameter index, 0 is the parameter value
        elseif livePreviewIsShowing() then
            publishLivePreviewToWeb(focusIsOn)
        elseif instrumentXIsShowing() then
            publishInstrumentXToWeb()
        end
    else
        reaper.SetExtState("articulationMapOnDevice", "trackName", "", false)
        articulation_reader.clearWebSurface()
        clearWebLineInfo()
    end

    -- After the publishing above, whichever branch did it: the name the layout is filed
    -- under is the one that has just been written, and a track with nothing on it has a
    -- layout of its own too.
    serveSurfaceLayout()

 
    
    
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
    -- The name of the track being shown, kept current.
    --
    -- It can change without the focus changing -- somebody renames the track that is
    -- already selected -- and the name used to be read only where the focus is picked up,
    -- so a rename reached no surface until the selection moved away and came back.
    --
    -- One GetTrackName a pass, which is among the cheapest things REAPER answers, and
    -- nothing written unless the answer has actually moved: the surfaces in here read the
    -- global, the page reads the ext state, and a name sitting still touches neither.
    -- A preview first, whatever is selected. The surfaces are showing the Creator's table,
    -- so naming them after a track would say that the track's own map is what is on them --
    -- and the one thing somebody looking at a preview has to be able to tell is that this
    -- is not that. Its layers are not the selected track's to be thrown away either.
    if livePreviewIsShowing() then
        if trackName ~= "LIVE PREVIEW" then
            trackName = "LIVE PREVIEW"
            reaper.SetExtState("articulationMapOnDevice", "trackName", trackName, false)
        end
    elseif track then
        local named, name = reaper.GetTrackName(track)
        if named and name ~= trackName then
            trackName = name
            reaper.SetExtState("articulationMapOnDevice", "trackName", name, false)
        end
    else
        trackName = "[No Track]"; triggerTableLayers = {}
    end

    -- Where the focus is, for the page to put in its corner, as the label rather than the
    -- name the code uses. Written only when it moves, for the same reason as the name
    -- above: it is worked out every pass and it changes rarely.
    local focusPublished = track_depending_on_selection.focusLabel(focusIsOn) or ""
    if focusPublished ~= last_published_focus then
        last_published_focus = focusPublished
        reaper.SetExtState("articulationMapOnDevice", "focus", focusPublished, false)
    end

    local listOverview_command_state = reaper.GetToggleCommandState(listOverview_command_id) == 1
    -- A linked track counts as having something to show: its articulations are
    -- Instrument X's rather than a map's, but they are there.
    if listOverview_command_state and (not settings.listOverview_onlyShowWhenTheresAMap
            or fxNumber or instrumentXIsShowing() or livePreviewIsShowing()) then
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

    -- Kept on disk as it changes -- the first pass too -- so that the next time REAPER
    -- starts the server, the list is opened again if it was open: see where the server starts.
    if listOverview_command_state ~= last_listOverview_command_state then
        reaper.SetExtState("articulationMapOnDevice", listOverviewWasOnKey,
            listOverview_command_state and "1" or "0", true)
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
            -- Or a linked track, whose articulations come from Instrument X instead of
            -- from a script on the track -- or a preview, which comes from the Creator.
            if fxNumber or instrumentXIsShowing() or livePreviewIsShowing() then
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
    -- The link's sessions hold tracks and write a heartbeat; nothing else will let them
    -- go once this stops deferring.
    instrument_x.shutdown()
    -- With nobody to read them, the scripts stop writing their CCs out.
    cc_feedback.stop()
    if engine then engine:destroy() end
    reaper.SetExtState("articulationMapOnDevice", "trackName", "", false)
    reaper.SetExtState("articulationMapOnDevice", "focus", "", false)
    articulation_reader.clearWebSurface()
    clearWebLineInfo()
    reaper.SetExtState("articulationMap", "running", "0", true)
    setToolbarState(false)
end

reaper.atexit(exit)
