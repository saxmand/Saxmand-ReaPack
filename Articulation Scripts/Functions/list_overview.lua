-- @noindex

 retval, filename, sectionID, cmdID, mode, resolution, val = reaper.get_action_context()

if cmdID == 70667 then 
    
    if 1 == reaper.GetToggleCommandState(reaper.NamedCommandLookup("_RSeedd38f0dcb0bb0f0e04e3a6ce2c2d0769246386")) then --Script: Saxmand_Articulation_Background Server.lua
    --    reaper.Main_OnCommand(reaper.NamedCommandLookup("_RSeedd38f0dcb0bb0f0e04e3a6ce2c2d0769246386"), 0) --Script: Saxmand_Articulation_Background Server.lua
    else
    
    --if reaper.GetExtState("articulationMap", "running") == "1" then 
        reaper.JS_Window_SetFocus(reaper.GetMainHwnd())
    --end
    end
    
    if 0 == reaper.GetToggleCommandState(reaper.NamedCommandLookup("_RS841db956c42cd98894e1219da2c9184f5909a15e"), 0) then --Script: Saxmand_Articulation_Background Server.lua
        reaper.Main_OnCommand(reaper.NamedCommandLookup("_RS841db956c42cd98894e1219da2c9184f5909a15e"), 0) --Script: Saxmand_Articulation_Keyboard Trigger Surface.lua
    end
    
    reaper.Main_OnCommand(reaper.NamedCommandLookup("_RSeedd38f0dcb0bb0f0e04e3a6ce2c2d0769246386"), 0) --Script: Saxmand_Articulation_Background Server.lua
    reaper.SetToggleCommandState(reaper.NamedCommandLookup("_RSeedd38f0dcb0bb0f0e04e3a6ce2c2d0769246386"), 0, 1)
    
    return
else

end

local contextName = "ArticulationControls_ListOverview"
--[[ 
local scriptPath = debug.getinfo(1, 'S').source:match("@(.*[/\\])")
package.path = package.path .. ";" .. scriptPath .. "Functions/Helpers/?.lua"
package.path = package.path .. ";" .. scriptPath .. "Helpers/?.lua"
 ]]
-- Load pathes
require("pathes")
-- load list of articulation scripts
local articulation_scripts_list = require("get_articulation_scripts").get_articulation_scripts(articulationScriptsPath)
local buttons = require("special_buttons")
local articulation_icons = require("articulation_icons")
local articulation_colors = require("articulation_colors")
require("imgui_colors")
--[[ 
function setupLocalSurface()    
    ctx = reaper.ImGui_CreateContext(contextName)
    -- font = reaper.ImGui_CreateFont('Arial', 30, reaper.ImGui_FontFlags_Bold())
    font = reaper.ImGui_CreateFont('Arial')
    -- imgui_font
    reaper.ImGui_Attach(ctx, font)
    --return ctx, font
end

function EnsureValidContext(ctx)
  if not ctx or type(ctx) ~= "userdata" or not reaper.ImGui_ValidatePtr(ctx, "ImGui_Context*") then
    return setupLocalSurface()    
  end
end
 ]]
local dynamic_layers = require("dynamic_layers")
-- Writes to the articulation script go through this, so a track in Touch, Write or
-- Latch does not get an automation lane for them. See automation_guard.lua.
local automation_guard = require("automation_guard")
-- Which articulation is sounding, as against which one was chosen.
local last_selected = require("last_selected")
local live_preview = require("live_preview")

local export = {}

function getScriptId(scriptName)
    --[[ local sep = package.config:sub(1,1)
    local scriptPath = debug.getinfo(1, 'S').source:match("@(.*[/\\])")
    local devMode = scriptPath:match("jesperankarfeldt") ~= nil
    local creatorScriptPath = reaper.GetResourcePath()
    .. sep .. "Scripts"
    .. sep .. "Saxmand ReaPack"
    .. sep .. "Articulation Scripts"
    .. sep .. scriptName
     ]]
    local creatorScriptPath = articulatioScriptsPath .. scriptName
    local command_id = reaper.AddRemoveReaScript(true, 0, creatorScriptPath, false)
    local scriptIsOpen = reaper.GetToggleCommandState(command_id) > 0
    return command_id, scriptIsOpen
end

function export.openCreatorWindow(path, save)    
    local command_id, scriptIsOpen = getScriptId("Saxmand_Articulation_Script Creator.lua")

    if save then 
        reaper.SetExtState("articulationMap", "saveScript", "1", false)
        --if reaper.GetToggleCommandState(command_id) == 1 then 
        --    reaper.Main_OnCommand(command_id, 0)  
        --end
    else
        if path then 
            reaper.SetExtState("articulationMap", "openScript", path, false)  
        end

        if not scriptIsOpen then 
            reaper.Main_OnCommand(command_id, 0)    
        end
    end
end

-- What a "there is no script yet" click hands the Creator: an empty map, named after the
-- track it is for.
--
-- The name travels with it rather than being looked up over there, because the track this
-- surface is showing is not always the selected one -- a MIDI editor open on an item from
-- another track is enough for the two to differ, and the map would come out named after
-- whichever track happened to be selected.
function export.newScriptFor(trackName)
    if trackName and trackName ~= "" then return "[EMPTY]\t" .. trackName end
    return "[EMPTY]"
end

function export.openBrowserWindow()
    local command_id, scriptIsOpen = getScriptId("Saxmand_Articulation_Scripts Browser.lua")
    --if not scriptIsOpen then
        reaper.Main_OnCommand(command_id, 0)
    --end
end

-- Opens the browser in converter selection mode. Sets ExtState so the browser knows
-- which role (input/output) it's selecting for. Records whether browser was already
-- open so it can be closed again after the user makes a selection.
function export.openBrowserForConverterMode(mode)
    local command_id, scriptIsOpen = getScriptId("Saxmand_Articulation_Scripts Browser.lua")
    reaper.SetExtState("articulationMapConverter", "browserWasOpen", scriptIsOpen and "1" or "0", false)
    reaper.SetExtState("articulationMapConverter", "browserMode", mode, false)
    if scriptIsOpen then
        reaper.SetExtState("articulationMapConverter", "browserShouldFocus", "1", false)
    else
        reaper.Main_OnCommand(command_id, 0)
    end
end

function setToolTipFunc(text, color)
    if text then
        reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), color and color or colorWhite)
        reaper.ImGui_SetItemTooltip(ctx, text)
        reaper.ImGui_PopStyleColor(ctx)
    end
end

function GetTextColorForBackground(u32_color)
    -- Extract 8-bit R, G, B from U32 (ImGui format: 0xAABBGGRR)
    r, g, b, a = reaper.ImGui_ColorConvertU32ToDouble4(u32_color)

    -- Calculate relative luminance (W3C standard)
    local luminance = 0.4 * r * 256 + 0.8 * g * 256 + 0.4 * b * 256

    -- Use black if background is bright, white if it's dark
    if luminance > 186 then
        return reaper.ImGui_ColorConvertDouble4ToU32(0, 0, 0, 1) -- black
    else
        return reaper.ImGui_ColorConvertDouble4ToU32(1, 1, 1, 1) -- white
    end
end

-- What is held -- cmd, ctrl, alt, shift -- asked of the system rather than of ImGui.
--
-- Clicked, this window gives the keyboard straight back to the MIDI editor or the
-- arrangement (the Background Server does it, so their own shortcuts go on working), and a
-- key let go of after that is let go of over there. ImGui never hears it come up and goes on
-- saying it is held: shift-click an articulation to select its notes, let go of shift, and
-- every click after that selected notes instead of setting the articulation, until the
-- window was made again. The system knows what is held whichever window has the keyboard.
--
-- The bits are gfx.mouse_cap's, and they name the keys the way this window's ImGui does: 4 is
-- cmd on the Mac and Ctrl elsewhere, 32 the Mac's ctrl and the Windows key elsewhere. ImGui
-- is asked only without js_ReaScriptAPI to ask instead.
local function heldModifiers(ctx)
    if reaper.JS_Mouse_GetState then
        local held = reaper.JS_Mouse_GetState(4 | 8 | 16 | 32) or 0
        return (held & 4) ~= 0, (held & 32) ~= 0, (held & 16) ~= 0, (held & 8) ~= 0
    end
    return reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Mod_Ctrl()),
        reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Mod_Super()),
        reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Mod_Alt()),
        reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Mod_Shift())
end

function export.listOverviewSurface(focusIsOn, popup)
    local close
    EnsureValidContext(ctx)    
    draw_list = reaper.ImGui_GetWindowDrawList(ctx)
    modern_ui.apply(ctx)
    
    local windowName = popup and "Popup Articulation List" or "Articulations List"
    
    local windowIsFocused      
    local menuOpen = false
    local articulationChange = false
    
    
    reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_Alpha(), (120 - settings.listOverview_transparency)/100)
    --local windowColorBg = reaper.ImGui_ColorConvertDouble4ToU32(0,0,0, (100 - settings.listOverview_transparency)/100)
    --reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_WindowBg(), windowColorBg)
    --reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_TitleBgActive(), colorBlack)
    
    reaper.ImGui_PushFont(ctx, fontFat,  13)
    reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_FrameBorderSize(), 1)
    --reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_FramePadding(), 8, 7)
    
    
    reaper.ImGui_SetNextWindowSize(ctx, 200, 600, reaper.ImGui_Cond_FirstUseEver())
    
    -- if we use a popup list view, we move it to the mouse. 
    if popup then 
        --
        if not focusedPopupWindowList then 
            local mouseX, mouseY = reaper.GetMousePosition()
            local popupW, popupH = reaper.ImGui_GetWindowSize(ctx)
            local posY = mouseY
            -- attempt to fix mac os offset
            if reaper.GetOS():match("mac") then 
                local _, avTopMain, _, avBottomMain = reaper.JS_Window_GetViewportFromRect(0, 0, 0, 0, false)
                local _, avTopHover, _, avBottomHover = reaper.JS_Window_GetViewportFromRect(mouseX, mouseY, mouseX, mouseY, false)
                posY = avTopMain - posY 
                --reaper.ShowConsoleMsg(avTopHover .. " - " .. avBottomHover .. " - " .. posY .. " - " .. popupW .. " - " .. popupH .. "\n")
            end
            reaper.ImGui_SetNextWindowPos(ctx,  mouseX + 10, posY, reaper.ImGui_Cond_Appearing(), nil, 0.5)
        end
    end
        
    docking.update(ctx)

    local visible, open =  reaper.ImGui_Begin(ctx, windowName, true,
            --    reaper.ImGui_WindowFlags_NoDecoration() |
                reaper.ImGui_WindowFlags_TopMost()                 -- | reaper.ImGui_WindowFlags_NoMove()
            -- | reaper.ImGui_WindowFlags_NoBackground()
            -- | reaper.ImGui_FocusedFlags_None()
            | reaper.ImGui_WindowFlags_MenuBar()                    
            | reaper.ImGui_WindowFlags_NoFocusOnAppearing()
            
            )
    --reaper.ImGui_PopStyleVar(ctx)
    reaper.ImGui_PopFont(ctx)
    

    reaper.ImGui_PopStyleVar(ctx)
    if visible then    
        local isWindowFocused = reaper.ImGui_IsWindowFocused(ctx)
        
        -- if using popup list view we store the forground, so it will automatically close when clicking outside
        if popup then
            local foregroundPopupWindow = reaper.JS_Window_GetForeground()
            local foregroundPopupWindow_Name = reaper.JS_Window_GetTitle(foregroundPopupWindow)
            if not focusedPopupWindowList and foregroundPopupWindow_Name == windowName then
                focusedPopupWindowList = foregroundPopupWindow
                reaper.JS_Window_SetFocus(focusedPopupWindowList)
            end
        end

      --[[
        if waitForFocused > 10 then
            focusedPopupWindowList = reaper.JS_Window_GetFocus()
            waitForFocused = -1
        end
        if waitForFocused > -1 then waitForFocused = waitForFocused + 1 end

]]      
        
        --reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_FramePadding(), 8, 4)
        --reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_HeaderHovered(), colorDarkGrey)

        reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_Alpha(), 1)
        reaper.ImGui_PushFont(ctx, font,  13)
        if reaper.ImGui_BeginMenuBar(ctx) then 
            --reaper.ImGui_PushFont(ctx, font,  12)
            
            --reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_FramePadding(), 0, 4)
            
            notation_events.options()
            
            
            --local posX1 = reaper.ImGui_GetCursorPosX(ctx)
            if reaper.ImGui_BeginMenu(ctx, "Settings") then
                menuOpen = true
                -- This surface's own settings first, under its name; what every surface
                -- shares is under Others, below (notation_events.others).
                reaper.ImGui_SeparatorText(ctx, "List overview layout")
                if reaper.ImGui_Checkbox(ctx, "Show Layer text", settings.listOverview_showLayerText) then
                    settings.listOverview_showLayerText = not settings.listOverview_showLayerText
                    saveSettings()
                end

                reaper.ImGui_Indent(ctx)
                if reaper.ImGui_Checkbox(ctx, "Show Layer text on layers with a single articulation", settings.listOverview_showLayerTextWithSingleArticulation) then
                    settings.listOverview_showLayerTextWithSingleArticulation = not settings.listOverview_showLayerTextWithSingleArticulation
                    saveSettings()
                end
                reaper.ImGui_Unindent(ctx)

                if reaper.ImGui_Checkbox(ctx, "Organize buttons in group names", settings.listOverview_organizeButtonsInGroupNames) then
                    settings.listOverview_organizeButtonsInGroupNames = not settings.listOverview_organizeButtonsInGroupNames
                    saveSettings()
                end
                
                reaper.ImGui_Indent(ctx)
                    if reaper.ImGui_Checkbox(ctx, "Show group name as header", settings.listOverview_showGroupNameAsHeader) then
                        settings.listOverview_showGroupNameAsHeader = not settings.listOverview_showGroupNameAsHeader
                        if settings.listOverview_showGroupNameAsHeader then 
                            settings.listOverview_organizeButtonsInGroupNames = true
                        end
                        saveSettings()
                    end

                    -- The group's colour is on the heading and on the rule beside it, so
                    -- there is nowhere for it to go while the heading is not shown, and it
                    -- is offered under the tick box that shows it. Read as "not false":
                    -- on by default, so settings written before it existed read as on.
                    reaper.ImGui_Indent(ctx)
                        if not settings.listOverview_showGroupNameAsHeader then
                            reaper.ImGui_BeginDisabled(ctx)
                        end
                        local showGroupColorSetting = settings.listOverview_showGroupColor ~= false
                        if reaper.ImGui_Checkbox(ctx, "Show group color", showGroupColorSetting) then
                            settings.listOverview_showGroupColor = not showGroupColorSetting
                            saveSettings()
                        end
                        setToolTipFunc("The group's heading, and the rule beside it, are drawn in the\n" ..
                            "group's colour. A group with no colour of its own is given one\n" ..
                            "from its name, so every group has one.\n" ..
                            "Off, a heading is drawn in the list's own colours.")
                        if not settings.listOverview_showGroupNameAsHeader then
                            reaper.ImGui_EndDisabled(ctx)
                        end
                    reaper.ImGui_Unindent(ctx)
                reaper.ImGui_Unindent(ctx)

                reaper.ImGui_SetNextItemWidth(ctx, 150)
                ret, settings.listOverview_textSize = reaper.ImGui_SliderInt(ctx, "Text size",
                    settings.listOverview_textSize or 100, 50, 300)
                if ret then
                    saveSettings()
                end
                setToolTipFunc("How big the articulation names are drawn.\n" ..
                    "A row with no icon is as tall as its name, so this sets the height of the list.")

                -- Read as "not false" rather than plainly: the setting is on by default,
                -- so a copy of the settings written before it existed has to read as on.
                -- The server back-fills it, but this is the surface and it should not be
                -- the thing that turns the icons off if that ever stops happening.
                local showIcons = settings.listOverview_showIcons ~= false
                if reaper.ImGui_Checkbox(ctx, "Show icons", showIcons) then
                    settings.listOverview_showIcons = not showIcons
                    saveSettings()
                end
                setToolTipFunc("Draw the notation icon before each articulation name.\n" ..
                    "Only has an effect on a map that uses icons.")

                -- The size is about the icons, so it is not offered while they are off,
                -- and it is indented under the tick box that switches them on.
                if not showIcons then reaper.ImGui_BeginDisabled(ctx) end
                reaper.ImGui_Indent(ctx)
                    reaper.ImGui_SetNextItemWidth(ctx, 150)
                    ret, settings.listOverview_iconSize = reaper.ImGui_SliderInt(ctx, "Icon size",
                        settings.listOverview_iconSize or 150, 50, 300)
                    if ret then
                        saveSettings()
                    end
                    setToolTipFunc("How big the articulation icons are drawn, against the text beside them.\n" ..
                        "A row grows to hold its icon, so this is also what gives the list its height.\n" ..
                        "Only has an effect on a map that uses icons.")
                reaper.ImGui_Unindent(ctx)
                if not showIcons then reaper.ImGui_EndDisabled(ctx) end

                if reaper.ImGui_Checkbox(ctx, "Color articulation full",
                                         settings.listOverview_colorFull == true) then
                    settings.listOverview_colorFull = not (settings.listOverview_colorFull == true)
                    saveSettings()
                end
                setToolTipFunc("On, an articulation's colour fills its whole row.\n" ..
                    "Off, it is a small square before the name, or around the icon\n" ..
                    "when there is one, and the row keeps the theme's own highlight.\n" ..
                    "Only has an effect on a map that uses articulation colours.")


                reaper.ImGui_Separator(ctx)
                if reaper.ImGui_Checkbox(ctx, "Only show list overview when there's a map", settings.listOverview_onlyShowWhenTheresAMap) then
                    settings.listOverview_onlyShowWhenTheresAMap = not settings.listOverview_onlyShowWhenTheresAMap
                    saveSettings()
                end
                if reaper.ImGui_Checkbox(ctx, "Only show list overview when MIDI editor is open", settings.listOverview_onlyShowOnMidiEditor) then
                    settings.listOverview_onlyShowOnMidiEditor = not settings.listOverview_onlyShowOnMidiEditor
                    saveSettings()
                end

                
                reaper.ImGui_SetNextItemWidth(ctx, 150)
                ret, settings.listOverview_size = reaper.ImGui_SliderInt(ctx, "Size", settings.listOverview_size, 50, 300)
                if ret then  
                    saveSettings()
                end
                

                reaper.ImGui_SetNextItemWidth(ctx, 150)
                ret, settings.listOverview_transparency = reaper.ImGui_SliderInt(ctx, "Window transparency", settings.listOverview_transparency, 0, 80)
                if ret then                 
                    saveSettings()
                end

                notation_events.others()
                
                docking.dropdown(ctx)
                reaper.ImGui_EndMenu(ctx)
            end
            
            -- The label rather than the name the code uses: "take" is an item to the eye
            -- looking at it, and the web surface says the same words in the same places.
            reaper.ImGui_Text(ctx, (focusIsOn and
                (" [" .. (track_depending_on_selection.focusLabel(focusIsOn)) .. "]") or ""))
            --local posX2 = reaper.ImGui_GetCursorPosX(ctx)
            --reaper.ImGui_SetCursorPosX(ctx, 4)
            --if buttons.cogwheel(ctx, "listOverview_settings",  math.ceil(settings.listOverview_size/100 * 18), colorGrey, "Settings", colorGrey, colorWhite, colorTransparent, colorDarkGrey, colorDarkGrey, colorBlack) then
                --reaper.ImGui_OpenPopup(ctx, "listOverview_settings")
            --end
            --reaper.ImGui_SetCursorPosX(ctx, posX2)

            --reaper.ImGui_PopStyleVar(ctx)
            --reaper.ImGui_PopFont(ctx)
            reaper.ImGui_EndMenuBar(ctx)
        end


        --reaper.ImGui_PopStyleColor(ctx,1)
        reaper.ImGui_PopFont(ctx)
        
        reaper.ImGui_PopStyleVar(ctx)
        --if reaper.ImGui_BeginPopup(ctx, "listOverview_settings") then
            
        
        --    reaper.ImGui_EndPopup(ctx)
        --end
        --[[
        windowIsFocused = reaper.ImGui_IsWindowFocused(ctx)
        local forgroundHwnd = reaper.JS_Window_GetForeground()
        local mainHwnd = reaper.GetMainHwnd()
        
        if reaper.ImGui_IsWindowHovered(ctx) and not windowIsFocused then
            if forgroundHwnd == mainHwnd then 
                last_window_focus = forgroundHwnd
            end
        end
        ]]
        modern_ui.bypassed_begin(ctx)
        
        -- Two scales, because they answer different questions: Size is the whole window,
        -- Text size is the names within it. A row with no icon takes its height from
        -- this font, so this is also what sets how tight the list is.
        reaper.ImGui_PushFont(ctx, font,  math.ceil(settings.listOverview_size/100 * 12
            * (settings.listOverview_textSize or 100)/100))


        reaper.ImGui_SetNextFrameWantCaptureKeyboard(ctx, 1)
        retval, unicode_char = reaper.ImGui_GetInputQueueCharacter(ctx, 0)
        -- A search field of ours is open: what is typed into it is a search, not a
        -- trigger. The field is drawn at the end of this window and the keys are read at
        -- the top of it, so the question is asked here rather than there.
        if require("instrument_picker").showing() then retval, unicode_char = false, 0 end
        keyInput = string.char(unicode_char & 0xFF):upper()
        -- reaper.ShowConsoleMsg(unicode_char)


        -- Globals, as the articulation is changed through them (change_articulation reads
        -- shift to select rather than set, ctrl and cmd for how). See heldModifiers.
        cmd, ctrl, alt, shift = heldModifiers(ctx)
        escape = reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Key_Escape())
        
        
        reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_SelectableTextAlign(), isLayerCollabsed and 0 or 0.5, 0) 
        local trackColor = track and modern_ui.getTrackColor(track) or 0x222222FF
        local textColor = GetTextColorForBackground(trackColor)
        -- Kept before the push below, because what is under the track name's own row is
        -- the window again and wants the window's writing colour back.
        local windowTextColor = reaper.ImGui_GetStyleColor(ctx, reaper.ImGui_Col_Text())
        reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), textColor)
        reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_HeaderHovered(), trackColor )
        reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Header(), trackColor)
        reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_HeaderActive(), trackColor)
        --reaper.ImGui_Text(ctx, tostring(trackName))
        local btnName = trackName
        local path, scriptAlreadyOpen, scriptIsOpen

        -- Asked every frame rather than only while hovered, because what this button
        -- does depends on it and cmd+E can press it without hovering.
        _, scriptIsOpen = getScriptId("Saxmand_Articulation_Script Creator.lua")

        if fxName then 
            --local fxNumber, fxName = track_depending_on_selection.findArticulationScript(track) 
            path = reaper.GetResourcePath() .. "/Effects/Articulation Scripts/" .. fxName .. ".jsfx"

            -- Whether the Creator is holding THIS track's script right now.
            --
            -- Both halves are needed. The path says which script that window last had,
            -- and the window has to actually be running for it to mean anything: a
            -- Creator that stopped without getting to tidy up -- which is what an error
            -- in the middle of generating does -- leaves the path behind, and this button
            -- would go on offering to save a script nothing is holding.
            local scriptThatIsOpen = reaper.GetExtState("articulationMap", "scriptThatIsOpen")
            scriptAlreadyOpen = scriptIsOpen and scriptThatIsOpen ~= "" and scriptThatIsOpen == path
        end
        -- The other place a track's articulations can come from. Read here because the
        -- track name's own button turns on it: a linked track has no script to open, and
        -- what is behind that name is Instrument X instead.
        local instrumentX = require("instrument_x_setup")
        -- Held back until the link is part of a release: no link is read, so the name
        -- stays the Creator's and the line below is not offered. (core.is_enabled)
        local instrumentXOn = instrumentX.core.is_enabled()
        local linkedTo = instrumentXOn and track and instrumentX.core.get_link(track) or nil
        if linkedTo == "" then linkedTo = nil end
        -- A linked track with no script: the name opens Instrument X rather than the
        -- Creator. A track with a script keeps the script, link or no link -- the script
        -- is what the surface is drawing.
        local nameOpensInstrumentX = linkedTo ~= nil and not path

        -- A preview is the Creator's table, not a script on the selected track: there is
        -- nothing here to open, to start or to link, so the name says what is being looked
        -- at and the ways into all three are left out. See live_preview.lua.
        local previewing = live_preview.showing()

        btnName = (not previewing) and trackNameIsHovered and (scriptAlreadyOpen and "Save script and update" or (path and "Click to edit script" or (nameOpensInstrumentX and "Open Instrument X" or (scriptIsOpen and "Create new script" or "Open script creator")))) or trackName
        local nameClicked = reaper.ImGui_Selectable(ctx,btnName, true)
            or (path and cmd and reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_E()))
        if nameClicked and not previewing then
            if nameOpensInstrumentX then
                -- Not necessarily on this track: a linked track usually runs nothing at
                -- all, because Instrument X plays its notes somewhere else.
                if not instrumentX.core.show_ix_window(track) then
                    reaper.MB("Instrument X is not in this project.\n\n" ..
                        "Add it to a track from the link's own menu below.", "Instrument X", 0)
                end
            else
                -- No script on this track: the name is the start of one. The Creator opens on
                -- an empty map already called after the track, which is the name it would
                -- have been given anyway -- the same thing "Create new articulation script"
                -- below does, because clicking the name is the other way of saying it.
                export.openCreatorWindow(path or export.newScriptFor(trackName), scriptAlreadyOpen)
            end
            --if track and fxNumber then
                --local val = reaper.TrackFX_GetFloatingWindow(track, fxNumber)
                --reaper.TrackFX_Show(track, fxNumber, not val and 3 or 2)
            --end
        end
        setToolTipFunc(previewing
            and "The Creator's table, as the surfaces see it.\n\n" ..
                "Switch Live preview off in the Creator to go back\nto the selected track."
            or (nameOpensInstrumentX
                and "Open the Instrument X window this track's notes are played by."
                or "Use cmd+e to open script creator"))
        trackNameIsHovered = (not previewing) and reaper.ImGui_IsItemHovered(ctx)

        if not path and not previewing then
            -- The ways out of "there is nothing here yet", as lines of centred writing.
            --
            -- Not buttons: none of the three is the obvious one, so none of them should be
            -- dressed as the one to press, and three buttons of three widths down the
            -- middle of a narrow window read as a form rather than as a choice. What each
            -- one is is answered by the pointer instead -- the line under it lights up
            -- across the whole width, and its tooltip says what it does.
            --
            -- The window's own writing colour comes back here. The colours pushed above
            -- are a pair chosen to be read against the track's colour, and everything in
            -- this block is drawn on the window's background instead: on a light track
            -- that pair is black writing on a dark window, which cannot be read at all.
            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), windowTextColor)
            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_HeaderHovered(),
                reaper.ImGui_ColorConvertDouble4ToU32(1, 1, 1, 0.10))
            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_HeaderActive(),
                reaper.ImGui_ColorConvertDouble4ToU32(1, 1, 1, 0.20))
            -- Centred whatever the layers above are doing: the row that is pushed for
            -- them follows the collapsed state, which has nothing to do with this.
            reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_SelectableTextAlign(), 0.5, 0)

            -- The air before each row. Measured against a line of writing rather than set
            -- in pixels, because this window is scaled by its own Size and Text size
            -- settings: a gap of so many pixels reads as a wide gap in a small list and
            -- as no gap at all in a large one, while a gap of so much of a line reads the
            -- same at every size. Three quarters of a line, which is enough that the
            -- rows read as separate offers and not as a paragraph.
            local optionGap = math.ceil(reaper.ImGui_GetTextLineHeight(ctx) * 0.75)

            -- One row. The id is kept off the screen with ###, so a row can be renamed by
            -- what it would do without becoming a different row to ImGui.
            -- Each on a line of its own with air around it, so three lines of writing
            -- down the middle of the window read as separate offers rather than as a
            -- paragraph. The gap goes before the row rather than after it, so the last
            -- one does not push the articulations below away from them.
            local function row(id, label, tip, pressed, fn)
                reaper.ImGui_Dummy(ctx, 1, optionGap)
                if reaper.ImGui_Selectable(ctx, label .. "###" .. id) or pressed then fn() end
                setToolTipFunc(tip)
            end

            -- A linked track is not short of a script: Instrument X plays its notes and
            -- has the articulations, so a script would be a second answer to a question
            -- already answered. The two ways to a script are left out there, and the link
            -- itself is the only line.
            if not linkedTo then
                row("newScript", "Create new articulation script",
                    "Open the Script Creator on a new map, already named after this track.",
                    false,
                    function() export.openCreatorWindow(export.newScriptFor(trackName)) end)

                local _, scriptIsOpen = getScriptId("Saxmand_Articulation_Scripts Browser.lua")
                row("browser", scriptIsOpen and "Close script browser" or "Open script browser",
                    "Pick a script that already exists.\nUse cmd+o to open the browser window",
                    cmd and reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_O()),
                    export.openBrowserWindow)
            end

            -- The other way a track can have articulations: its notes belong to a track
            -- in Instrument X, which has its own set of them. Such a track has no
            -- articulation script and never will, so this sits with the other two -- they
            -- are the answers to the same question.
            --
            -- Not where Instrument X is not on the computer: a way in to a program nobody
            -- here has is one line of the three saying nothing. A track that is already
            -- linked keeps it whatever REAPER's plugin list says, because the link still
            -- has settings and still has a way off.
            if instrumentXOn and (linkedTo or instrumentX.core.is_installed()) then
                row("instrumentX", linkedTo
                        and ("Instrument X: " .. instrumentX.core.display_name(linkedTo))
                        or "Link track to Instrument X",
                    linkedTo
                        and ("The notes on this track are mirrored to '" .. linkedTo ..
                             "' in Instrument X.\n - Click for the link's settings")
                        or "Link this track to a track in Instrument X, and take its articulations from there.",
                    false,
                    instrumentX.request)
            end

            reaper.ImGui_PopStyleVar(ctx)
            reaper.ImGui_PopStyleColor(ctx, 3)
        end
        
        reaper.ImGui_PopStyleColor(ctx,4)
        reaper.ImGui_PopStyleVar(ctx)

        -- The line between the name and the list. Above the list rather than in it, so
        -- it stays with the name and says where the scrolling starts. Drawn whatever the
        -- map holds: it used to be only for a map of one layer, where there is no layer
        -- heading below to make the break by itself, and with the name held still there
        -- is a join to show in either case.
        reaper.ImGui_Separator(ctx)
        reaper.ImGui_Spacing(ctx)

        -- The list scrolls; the track's name above it does not.
        --
        -- A window of its own for the articulations, taking whatever height is left under
        -- the name, so the list moves and the name stays. The name is the one thing on
        -- here that says which track any of this belongs to, and on a map long enough to
        -- scroll it was the first thing to leave the screen.
        --
        -- The drawing is taken from this window rather than from the one around it. The
        -- icons, the colour squares and the box round a layer are drawn by hand at screen
        -- positions: on the outer window's list they would be painted over the name and
        -- past the bottom edge, where the rows themselves are clipped to the list.
        --
        -- Keeping the window's own padding, which a child window drops unless it is asked
        -- for. Without it the rows ran the full width of the list, which is where the list
        -- stops drawing, so the box round a layer was laid exactly on that edge and
        -- clipped away -- the rows had grown wider by the padding and the border had
        -- nowhere left to go.
        --
        -- A child flag, which is BeginChild's fifth argument: the window flag that used to
        -- say this is gone from ReaImGui.
        if reaper.ImGui_BeginChild(ctx, "##articulations", 0, 0,
                reaper.ImGui_ChildFlags_AlwaysUseWindowPadding()) then
            local draw_list = reaper.ImGui_GetWindowDrawList(ctx)
            local posX, posY = reaper.ImGui_GetItemRectMin(ctx)
            --reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_HeaderHovered(), 0x444444FF )
            --reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Header(), 0x555555FF)
            --reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_HeaderActive(), 0x666666FF)
        

            local colorText = true
            local layerColor

            -- Which layers the arrangement in the Creator lets through, for what is selected
            -- right now. The same question the keyboard trigger and the web surface ask, so
            -- it is asked in the one place all three share.
            local dynamicLayersVisible = dynamic_layers.visibleFor(
                triggerTableLayers, artSelected, articulationLayerInfo)

            -- What a layer is called here. The script carries the name given in the Creator, so
            -- the surface says the same thing the table does; a layer that was never named has
            -- only its number to go by. Keys can come back as either, since they went through
            -- json on the way.
            local function layerTitle(number)
                local info = articulationLayerInfo
                    and (articulationLayerInfo[number] or articulationLayerInfo[tostring(number)])
                local name = info and info.name
                -- Without the part that joins it to the layers called the same: only one of
                -- those is ever on show, so they all read as the one thing.
                if type(name) == "string" and name ~= "" then
                    return dynamic_layers.shownName(name)
                end
                return "Layer " .. number
            end

            -- Whether this map uses icons at all. A map with none is never given room for
            -- them, however far up the size is turned: the slider is about the icons, and a
            -- list with no icons should look exactly as it did before they existed.
            local anyIcon = false
            if settings.listOverview_showIcons ~= false and articulation_icons.available() then
                for _, layerArts in ipairs(triggerTableLayers) do
                    for _, art in ipairs(layerArts) do
                        if articulation_icons.has(art.icon) then anyIcon = true break end
                    end
                    if anyIcon then break end
                end
            end
            -- The sheet is white with an alpha channel, so an icon comes out the colour it is
            -- tinted: the text colour, so it belongs to the name beside it and follows the
            -- theme without a second sheet.
            local iconTint = reaper.ImGui_GetStyleColor(ctx, reaper.ImGui_Col_Text())
            -- Against the text rather than in pixels, so the icons keep their proportion to
            -- the names when the window's own Size setting is moved.
            local textHeight = reaper.ImGui_GetTextLineHeight(ctx)
            local iconHeight = math.ceil(textHeight * (settings.listOverview_iconSize or 150) / 100)
            local iconWidth = articulation_icons.widthFor(iconHeight)
            -- How much of a colour square shows around the icon inside it.
            local chipPadding = 3
            -- The gutter is always wide enough for the icon AND the square that may go round
            -- it, so adding a colour to an articulation does not shift its name sideways.
            local gutterInset = 2
            local iconGap = math.ceil(iconWidth) + gutterInset + chipPadding * 2 + 4
            -- The label is pushed right by however many spaces clear the icon. The icon is
            -- drawn over the row afterwards rather than being part of the label, because a
            -- Selectable takes text and not pictures, and this keeps its hit area, its
            -- highlight and its selected state exactly as they were.
            local spaceWidth = reaper.ImGui_CalcTextSize(ctx, " ")
            local iconPad = string.rep(" ", spaceWidth > 0 and math.ceil(iconGap / spaceWidth) or 0)

            -- Whether the map uses colours at all, and which of the two ways they are shown.
            local colorFull = settings.listOverview_colorFull == true
            local anyColor = false
            for _, layerArts in ipairs(triggerTableLayers) do
                for _, art in ipairs(layerArts) do
                    if articulation_colors.has(art.color) then anyColor = true break end
                end
                if anyColor then break end
            end
            -- How much of a filled row's top edge is painted back to the window colour, to
            -- keep one row's colour from running into the next. Two pixels: enough to read as
            -- a gap at any text size, little enough not to look like a rule.
            local colorFullGap = 2
            -- The square a colour is shown as when it does not fill the row: as tall as the
            -- icons so the two line up, and narrow, because it is a marker beside the name
            -- and not a thing to read.
            local chipHeight = anyIcon and iconHeight or textHeight
            local chipWidth = math.max(4, math.ceil(textHeight * 0.28))
            local chipGap = chipWidth + gutterInset + 6
            local chipPad = string.rep(" ", spaceWidth > 0 and math.ceil(chipGap / spaceWidth) or 0)
            -- A row is given a height only when its icon wants more than a line of text, so
            -- turning the icons down leaves the list exactly as tight as it was without them.
            local rowHeight = 0
            if anyIcon and iconHeight > textHeight then
                rowHeight = math.ceil(iconHeight + 4)
            end

            for layerNumber, layer in ipairs(triggerTableLayers) do 
                -- A layer an earlier articulation hides is not drawn at all.
                if dynamicLayersVisible[layerNumber] then
                    local layerX, layerY, layerX2, layerY2
                    local isLayerCollabsed = #layer > 1 and layerCollabsed[layerNumber]
                    local isLive = layer[1].live
                    if #triggerTableLayers > 1 then
                        layerColor = layer[1].layerColor and tonumber(layer[1].layerColor) or  0x000000FF
                
                        if (isLayerCollabsed) or (settings.listOverview_showLayerText and (#layer > 1 or settings.listOverview_showLayerTextWithSingleArticulation))  then 
                            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), 0xAAAAAAFF)
                            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_HeaderHovered(), 0x222222FF )
                            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Header(), 0x000000FF)
                            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_HeaderActive(), 0x000000FF)
                    
                            reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_SelectableTextAlign(), isLayerCollabsed and 0 or 0.5, 0) 
                            local layerName = layerTitle(layerNumber) .. (isLayerCollabsed and (": " .. ((artSelected and artSelected[layerNumber] and layer[artSelected[layerNumber] + 1]) and layer[artSelected[layerNumber] + 1].articulation or "")) or "")
                            if isLive then layerName = "Live triggers" end
                            if reaper.ImGui_Selectable(ctx,layerName, true, selectflag) then 
                                -- Collapsing is a slider on the script. An Instrument X
                                -- track's articulations have no script behind them, so there
                                -- is nothing to set and the header is just a heading.
                                if artSliders[layerNumber] then
                                    automation_guard.setParam(track, fxNumber, artSliders[layerNumber].param + 1, layerCollabsed[layerNumber] and 0 or 1)
                                end
                            end
                            reaper.ImGui_PopStyleColor(ctx,4)
                            reaper.ImGui_PopStyleVar(ctx)
                            layerX, layerY = reaper.ImGui_GetItemRectMin(ctx) 

                            if isLayerCollabsed then
                                reaper.ImGui_Separator(ctx)
                            end
                        end             
                    end

                    if not isLayerCollabsed or #triggerTableLayers == 1 then

                        local sortedGroups = {}
                        local groupFound = {}
                        local groupIndexCount = 1
                        local layerOrganized = {}
                        if settings.listOverview_organizeButtonsInGroupNames then 
                            for artNum, key in ipairs(layer) do  
                                local group = (key.group and key.group ~= "") and key.group or "NOGROUPTAG"
                                if not groupFound[group] then 
                                    groupFound[group] = groupIndexCount
                                    sortedGroups[groupFound[group]] = {}
                                    groupIndexCount = groupIndexCount + 1
                                end
                                table.insert(sortedGroups[groupFound[group]], key)
                            end         
                            for artNum, gr in ipairs(sortedGroups) do
                                for _, art in ipairs(gr) do
                                    table.insert(layerOrganized, art)
                                end
                            end   
                        else
                            layerOrganized = layer
                        end
              

                        local groupHeaderShown = {}
                        local groupAmountTbl = {}
                        local groupAmount = 0
                        for artNum, key in ipairs(layerOrganized) do        
                            if key.group and not groupAmountTbl[key.group] then
                                groupAmountTbl[key.group] = true
                                groupAmount = groupAmount + 1
                            end                
                        end
                        -- Coloured articulations sitting flush against each other read as one
                        -- block of colour, so they are given a little air. At least two
                        -- pixels, rather than exactly two: the theme may already space them
                        -- further apart and closing that up is not what was asked for.
                        -- Read as "not false": on by default, so settings written before the
                        -- switch existed read as on. Asked once rather than per articulation.
                        local showGroupColor = settings.listOverview_showGroupColor ~= false
                        local spacedForColor = anyColor
                        if spacedForColor then
                            local spaceX, spaceY = reaper.ImGui_GetStyleVar(ctx, reaper.ImGui_StyleVar_ItemSpacing())
                            reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_ItemSpacing(),
                                spaceX or 0, math.max(spaceY or 0, 2))
                        end
                        for artNum, key in ipairs(layerOrganized) do        
                            if settings.listOverview_showGroupNameAsHeader then --#triggerTableLayers > 1 then
                                if key.group and not groupHeaderShown[key.group] and groupAmount > 1 then
                                    groupHeaderShown[key.group] = true

                                    -- The group's colour: the one chosen for it, or the one its name is
                                    -- given. Every map has the second -- see derivedGroupColor -- so a
                                    -- group heading reads as that group whether or not anyone set
                                    -- anything, and the same group is the same colour in every map.
                                    --
                                    -- On the heading's text and on the rule beside it, not as a filled
                                    -- bar: the articulations below carry their own colours, and a solid
                                    -- band above them competes with what it is heading.
                                    -- Only where the group's colour is being shown at all:
                                    -- with the switch off a heading falls back to the list's
                                    -- own colours, which is what the two "or"s below give it.
                                    local headingColor = showGroupColor and articulation_colors.rgba(
                                        articulation_colors.forGroup(key.group, key.groupColor), 1)

                                --if (layerCollabsed[layerNumber]) or (settings.listOverview_showLayerText and (#layer > 1 or settings.listOverview_showLayerTextWithSingleArticulation))  then 
                                    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), headingColor or 0xAAAAAAFF)
                                    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Separator(), headingColor or 0x4D4D4DFF)
                                    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_HeaderHovered(), 0x00000000 )
                                    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Header(), 0x00000000)
                                    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_HeaderActive(), 0x00000000)
                            
                                    reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_SeparatorTextAlign(), 0.5, 0.5) 
                                    local layerName = key.group
                            
                                    reaper.ImGui_SeparatorText(ctx, key.group)
                                    --if reaper.ImGui_Selectable(ctx,layerName, true) then 
                                        --reaper.TrackFX_SetParam(track, fxNumber, artSliders[layerNumber].param + 1, layerCollabsed[layerNumber] and 0 or 1) 
                                    --end
                                    reaper.ImGui_PopStyleColor(ctx,5)
                                    reaper.ImGui_PopStyleVar(ctx)
                                    groupX, groupY = reaper.ImGui_GetItemRectMin(ctx) 

                                    if not groupCollabsed[layerNumber] then
                                        --reaper.ImGui_Separator(ctx)
                                    end
                                end             
                            end      
                    
                            -- A row that carries its own answer gives it, and a row from a
                            -- script is compared against what its layer has chosen.
                            --
                            -- Instrument X's articulations are the first kind: a note holds
                            -- any number of them at once, so there is no one chosen row for
                            -- the layer to name. Every such row has a true or a false here,
                            -- never a nil, so nil still means "ask the layer".
                            isSelected = key.on
                            if isSelected == nil then
                                isSelected = not key.live and key.artInLayer == artSelected[layerNumber]
                            end
                            local buttonTitle
                            --if #key.group > 0 then
                                buttonTitle = ((not settings.listOverview_showGroupNameAsHeader and key.group and key.group ~= "") and (key.group .. ": " ) or "") 
                                .. key.title--:gsub("+ ", "+")--:gsub(" ", "\n")                                                    -- .. " " .. colorGradient
                            --else
                            ----    buttonTitle = key.title:gsub("+ ", "+")--:gsub(" ", "\n")                                      -- .. " " .. colorGradient
                            --end
                            if key.live and not settings.listOverview_showLayerText then 
                                buttonTitle = buttonTitle .. " [L]"
                            end

                            -- The gutter before the name holds the icon, or the colour square,
                            -- or the square around the icon.
                            --
                            -- Every name is indented by it, whether or not this articulation
                            -- has anything to put there: a list where some names start further
                            -- in than others reads as a ragged edge rather than as a column.
                            -- An articulation with neither simply has an empty gutter.
                            local hasIcon = anyIcon and articulation_icons.has(key.icon)
                            local hasChip = not colorFull and articulation_colors.has(key.color)
                            local gutter = anyIcon and iconPad or (anyColor and not colorFull and chipPad)
                            if gutter then buttonTitle = gutter .. buttonTitle end

                            -- A coloured articulation is drawn as a filled row, which is how
                            -- Reaticulate draws one and where an imported map's colours came
                            -- from. The fill is the Selectable's own Header colour rather
                            -- than a rectangle on the draw list: a draw list goes on top of
                            -- the row, so a rectangle would cover the name and the icon.
                            --
                            -- Telling the Selectable it is selected is what makes it paint
                            -- that Header at all. The chosen articulation is then told apart
                            -- by being drawn solid while the others are dimmed, so the colour
                            -- says which articulation it is and the strength says which one
                            -- is on.
                            -- Filling the row is one of the two ways a colour is shown, and the
                            -- settings say which. The other draws a square and leaves the row
                            -- alone, so the theme's own highlight goes on saying which
                            -- articulation is chosen.
                            local fill = colorFull
                                and articulation_colors.rgba(key.color, isSelected and 1 or 0.45)
                                or nil
                            local pushed = 0
                            if fill then
                                local hover = articulation_colors.rgba(key.color, isSelected and 1 or 0.7)
                                reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Header(), fill)
                                reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_HeaderHovered(), hover)
                                reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_HeaderActive(), articulation_colors.rgba(key.color, 1))
                                -- Black on a light colour, white on a dark one. The name has
                                -- to be readable on whatever was picked, and half of
                                -- Reaticulate's own palette is light enough to need black.
                                reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(),
                                    isSelected and articulation_colors.textOn(key.color) or 0xFFFFFFFF)
                                pushed = 4
                            end

                            -- A Selectable puts its label at the top of whatever height it is
                            -- given, so on a row grown to hold an icon the name floated above
                            -- it. The y half of this centres the name in the row, which is
                            -- where the icon is too. The x half is the left alignment it had.
                            reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_SelectableTextAlign(), 0, 0.5)
                            local picked = reaper.ImGui_Selectable(ctx, buttonTitle .. "##" .. layerNumber .. ":".. artNum,
                                fill and true or isSelected, 0, 0, rowHeight)
                            reaper.ImGui_PopStyleVar(ctx)
                            if pushed > 0 then reaper.ImGui_PopStyleColor(ctx, pushed) end
                            if picked then 
                                articulationChange = true                        
                                changeArticulation(key, key.articulation, focusIsOn, nil, true)
                            end

                            -- A gap between one filled row and the next.
                            --
                            -- Spacing them further apart does not make one: ImGui grows a
                            -- Selectable's rect by the item spacing on purpose, so that a
                            -- run of selected rows draws as one unbroken block. That is the
                            -- right default for a list and the wrong one here, where each
                            -- row is a different colour and they ran together.
                            --
                            -- So the top edge of the row is painted back to the window's own
                            -- colour, which is what a gap looks like. Only between rows, not
                            -- above the first: that edge belongs to the layer above it.
                            if fill and artNum > 1 then
                                local gapX, gapY = reaper.ImGui_GetItemRectMin(ctx)
                                local gapX2 = select(1, reaper.ImGui_GetItemRectMax(ctx))
                                reaper.ImGui_DrawList_AddRectFilled(draw_list, gapX, gapY,
                                    gapX2, gapY + colorFullGap,
                                    reaper.ImGui_GetStyleColor(ctx, reaper.ImGui_Col_WindowBg()))
                            end

                            -- A bar down each side of the row that is sounding.
                            --
                            -- The highlight says which articulation was chosen and this says
                            -- which one is being played, which with "Stay on last selected
                            -- articulation" switched on are two different questions: the
                            -- keyboard goes on playing the chosen one while a recording plays
                            -- something else underneath. See last_selected.lua.
                            if last_selected.isPlaying(artPlaying, layerNumber, key.artInLayer, key.live) then
                                local barX, barY = reaper.ImGui_GetItemRectMin(ctx)
                                local barX2, barY2 = reaper.ImGui_GetItemRectMax(ctx)
                                last_selected.drawBars(draw_list, barX, barY, barX2, barY2,
                                    reaper.ImGui_GetStyleColor(ctx, reaper.ImGui_Col_Text()))
                            end

                            if hasIcon or hasChip then
                                local itemX, itemY = reaper.ImGui_GetItemRectMin(ctx)
                                local _, itemY2 = reaper.ImGui_GetItemRectMax(ctx)
                                local middle = itemY + (itemY2 - itemY) / 2
                                -- One left edge for everything in the gutter, so the square,
                                -- the icon and the square around the icon all start together.
                                local gutterLeft = itemX + gutterInset

                                -- On a filled row the icon takes the text's colour, not the
                                -- theme's: a white icon on a light fill is as unreadable as
                                -- white text would be.
                                local tint = iconTint
                                if fill then
                                    tint = isSelected and articulation_colors.textOn(key.color) or 0xFFFFFFFF
                                end

                                if hasChip then
                                    local solid = articulation_colors.rgba(key.color, 1)
                                    if hasIcon then
                                        -- Around the icon: the square becomes the icon's
                                        -- background, so the two are one mark rather than two
                                        -- things competing for the gutter.
                                        local boxW = math.ceil(articulation_icons.widthFor(iconHeight)) + chipPadding * 2
                                        local boxH = math.ceil(iconHeight) + chipPadding * 2
                                        reaper.ImGui_DrawList_AddRectFilled(draw_list, gutterLeft,
                                            middle - boxH / 2, gutterLeft + boxW, middle + boxH / 2,
                                            solid, 4)
                                        -- and the icon has to be readable on it
                                        tint = articulation_colors.textOn(key.color)
                                    else
                                        reaper.ImGui_DrawList_AddRectFilled(draw_list, gutterLeft + 1,
                                            middle - chipHeight / 2, gutterLeft + 1 + chipWidth,
                                            middle + chipHeight / 2, solid, 2)
                                    end
                                end

                                if hasIcon then
                                    -- Inside the square when there is one, which means past
                                    -- its padding and no further: adding the gutter's own
                                    -- inset on top of that put the icon off to the right of
                                    -- the square it is supposed to sit in.
                                    local iconLeft = gutterLeft + (hasChip and chipPadding or 2)
                                    articulation_icons.draw(draw_list, key.icon, iconLeft,
                                        middle - iconHeight / 2, iconHeight, tint)
                                end
                            end
                            --liveArticulationOff
                            if reaper.ImGui_IsItemHovered(ctx) then
                                local edited = reaper.ImGui_IsItemActivated( ctx )
                                if edited then 
                                    changeArticulation(key, key.articulation, focusIsOn)
                                end
                            end
                            notation_events.buttons_tooltip()
                            if not layerX then 
                                layerX, layerY = reaper.ImGui_GetItemRectMin(ctx) 
                            end
                        end
                        if spacedForColor then reaper.ImGui_PopStyleVar(ctx) end
                
                    end
            
                    if layerColor and layerX then 
                        layerX2, layerY2 = reaper.ImGui_GetItemRectMax(ctx)
                        reaper.ImGui_DrawList_AddRect(draw_list, layerX, layerY, layerX2, layerY2, layerColor, 6)
                        reaper.ImGui_Spacing(ctx)
                    end
                end
            end 

            reaper.ImGui_EndChild(ctx)
        end
        
        if not isWindowFocused then
            --reaper.JS_Window_SetFocus(focusedPopupWindowList) 
        end
        
        
        -- if the popup list view is not focused or we change then we close the window
        -- could also close on articulation change, maybe it's an option
        if popup then
            if (not isWindowFocused and focusedPopupWindowList) then  --articulationChange or 
                close = true
            end
        end
        
        if not open or (isWindowFocused and escape or (cmd and reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_W()))) then 
            close = true
        end
        
        if close then  
            focusedPopupWindowList = nil
        end
        
        -- The Instrument X menu, if a row or the Options menu asked for it. Here, at the
        -- end of the window, because that is where it stands on its own: opened from
        -- inside either of those it would belong to them and close when they did.
        require("instrument_x_setup").imguiFrame(ctx)

        --reaper.ImGui_PopStyleColor(ctx,3)
        modern_ui.bypassed_end(ctx)
        reaper.ImGui_PopFont(ctx)
        
                
        docking.setCurrent(ctx)
        reaper.ImGui_End(ctx)
    end
    reaper.ImGui_PopStyleVar(ctx)
    --reaper.ImGui_PopStyleColor(ctx,2)
    modern_ui.ending(ctx)

    return articulationChange, close -- not menuOpen and windowIsFocused
end


return export
