-- @noindex

local retval, filename, sectionID, cmdID, mode, resolution, val = reaper.get_action_context()

-- If cmdID is non-zero → script was triggered as an action (user)
-- If cmdID is 0 → usually run via another script (Main_OnCommandEx / NamedCommandLookup)

if cmdID == 70708 then 
    --reaper.ShowConsoleMsg(tostring(reaper.GetToggleCommandState(reaper.NamedCommandLookup("_RSeedd38f0dcb0bb0f0e04e3a6ce2c2d0769246386"), 0)).." hej\n")
    
    if 1 == reaper.GetToggleCommandState(reaper.NamedCommandLookup("_RSe0e3c64b11a0b783bee7e405e51707f05d939cab")) then --Script: Saxmand_Articulation_Background Server.lua
    --    reaper.Main_OnCommand(reaper.NamedCommandLookup("_RSeedd38f0dcb0bb0f0e04e3a6ce2c2d0769246386"), 0) --Script: Saxmand_Articulation_Background Server.lua
    end
    
    if 0 == reaper.GetToggleCommandState(reaper.NamedCommandLookup("_RS9c9b11b6e95ed7ae5468db8ab8bda801dcf7a587"), 0) then --Script: Saxmand_Articulation_Background Server.lua
        reaper.Main_OnCommand(reaper.NamedCommandLookup("_RS9c9b11b6e95ed7ae5468db8ab8bda801dcf7a587"), 0) --Script: Saxmand_Articulation_Keyboard Trigger Surface.lua
    end
    
    reaper.Main_OnCommand(reaper.NamedCommandLookup("_RSe0e3c64b11a0b783bee7e405e51707f05d939cab"), 0) --Script: Saxmand_Articulation_Background Server.lua
    reaper.SetToggleCommandState(reaper.NamedCommandLookup("_RSe0e3c64b11a0b783bee7e405e51707f05d939cab"), 0, 1)
    return
else

end
    
local ImGui = require 'imgui' '0.10'
    
local contextName = "Articulation_Scripts"
--[[ 
local scriptPath = debug.getinfo(1, 'S').source:match("@(.*[/\\])")

package.path = package.path .. ";" .. scriptPath .. "Functions/Helpers/?.lua"
 ]]
-- Load the keyboard tables
local keyboard_functions = require("keyboard_tables")
local keyboard_tables = keyboard_functions.getKeyboardTables()
local keyboardTableKeys = keyboard_tables.keys
local keyboardTableKeysOrder = keyboard_tables.order

local allRows = keyboard_tables.table

-- Which physical key each place on the surface is, whatever the label on it says.
--
-- ImGui names a key by where it is on a US keyboard -- "LeftBracket", "Comma" -- while the
-- surface's labels are whatever the keyboard in front of the user types there: "[" on a US
-- one, "Å" on a Danish one. Matching the label against the name only ever worked for the
-- letters and the digits, where the two happen to read the same; every other key on the
-- surface answered to nothing the keyboard sent.
--
-- Laid out as the keyboard is, so the key is found by where it sits rather than by what it
-- is called. The labels can be changed and swapped around; the place on the keyboard
-- cannot.
local imguiKeyAt = {
    { "1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "Minus", "Equal" },
    { "Q", "W", "E", "R", "T", "Y", "U", "I", "O", "P", "LeftBracket", "RightBracket" },
    { "A", "S", "D", "F", "G", "H", "J", "K", "L", "Semicolon", "Apostrophe", "Backslash" },
    -- The key between the left shift and Z, which a keyboard without one does not have.
    { "Oem102", "Z", "X", "C", "V", "B", "N", "M", "Comma", "Period", "Slash" },
}

-- Which keys the keyboard has down, under the name ImGui gives a key and under the
-- character it types -- including the keys a US keyboard has not got, which ImGui does not
-- name at all and which arrive as nothing but a character. Both are asked of every key
-- below: the label catches a key moved somewhere else on the surface, the place catches a
-- keyboard that types something else there.
local key_presses = require("key_presses")
local keyState = key_presses.newState()

-- Load the pass through function of keycommands
local pass_through = require("pass_through_command")
local passThroughCommand = pass_through.passThroughCommand
local buttons = require("special_buttons")
local dynamic_layers = require("dynamic_layers")
-- Which articulation is sounding, as against which one was chosen.
local last_selected = require("last_selected")
-- The same two things the List Overview shows beside an articulation: the colour it
-- was given and the notation icon for it.
local articulation_colors = require("articulation_colors")
local articulation_icons = require("articulation_icons")
-- For the "LT: " a live articulation is named with, which is one definition shared by the
-- surfaces and by the text written onto a note.
local live_articulations = require("live_articulations")
require("imgui_colors")

function getExtState(name, default)
    local state = reaper.HasExtState(contextName,name) and reaper.GetExtState(contextName,name) or default
    if state == "true" then return true end
    if state == "false" then return flase end
    return state
end

local buttonSizes = {60, 80, 100}
local margin = 10
--local buttonWidth = getExtState("keyboard_trigger_buttonWidth", 100)-- , textHeight = reaper.ImGui_CalcTextSize(ctx,"SELECTE PROJECT FOLDER: 12345",0,0)
--local windowColorBgTransparency = getExtState("keyboard_trigger_windowColorBgTransparency", 0.5)

local startPosX = 10    --
local startPosY = 10    --
local firstFrame = true 
local waitForFocused = 0
local hoverDifference = 0x30
--local ctx

function pulsatingColor(colorIn, speed)
    local time = reaper.time_precise() * (speed and speed or 6)
    local pulsate = (math.sin(time * 2) + 1) / 2 -- range: 0 to 1
    local alpha = math.floor(0x55 + (0xFF - 0x55) * pulsate)
    return colorIn & (0xFFFFFF00 + alpha)        -- combine alpha and RGB
end

function setupLocalSurface()    
    firstFrame = true
    -- What REAPER answers about a shortcut is remembered while the surface is up, so a
    -- shortcut assigned in REAPER since last time is picked up here.
    pass_through.clearShortcutCache()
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

function toggleButtonColor(on)

    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), on and theme.button_active or theme.button)
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonActive(), color)
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonHovered(), on and theme.button)
end

function selectedButton(on)
    if on then
        return 0x666666FF
    else
        return 0x222222FF
    end
end

function selectedButtonBlue(on)
    if on then
        return 0x222288FF
    else
        return 0x222222FF
    end
end

function buttenSelectedColor(on)
    if on then
        return theme.button
    else
        return 0x222222FF
    end
end

function colorToggleWhiteBlack(on)
    if on then
        return 0x111111FF
    else
        return 0xFFFFFFFF
    end
end

local colorGreen = 0x00FF00FF

local edit_keyboard_layout
local edit_key_index
local edit_key_row
local resetNeeded = false
local cache = {}

local export = {}
local windowName = "Keyboard Trigger Articulation Control"
function export.keyboardTriggerSurface(focusIsOn, focusHwnd)
    EnsureValidContext(ctx)
    modern_ui.apply(ctx)
    local buttonWidth = settings.keyboardTrigger_size
    local buttonHeight = buttonWidth 
    local buttonSpacer = math.ceil(buttonWidth/10)

    -- The margins and the gap under the menu, in the keys' own units.
    --
    -- The window has no size of its own -- it is sized to what is drawn in it -- so the
    -- room around the keys is part of its shape. Left at a fixed number of pixels, that
    -- room is a large share of a small surface and a small share of a large one, and the
    -- window changed proportion as the Size slider moved: wider and wider as the keys
    -- grew. Scaled with the keys, every part of the picture grows together and the surface
    -- keeps its shape wherever the slider is left.
    --
    -- 100 is the size the surface was drawn at, which is what the numbers below were
    -- chosen against. Floored rather than rounded, and never under a couple of pixels: at
    -- the smallest sizes the margin is there to keep the keys off the frame, and nothing
    -- more is wanted.
    local keyScale = buttonWidth / 100
    startPosX = math.max(2, math.floor(10 * keyScale))
    startPosY = math.max(2, math.floor(10 * keyScale))
    local underMenu = math.max(6, math.floor(36 * keyScale))
    local fontSize = math.ceil(buttonWidth/100 * 16)
    local keep_open = settings.keyboard_trigger_keep_open --getExtState("keyboard_trigger_keep_open", "false")
    local keep_focused = settings.keyboard_trigger_keep_focused--getExtState("keyboard_trigger_keep_focused", "true")
    draw_list = reaper.ImGui_GetWindowDrawList(ctx)
    reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_Alpha(), (100 - settings.keyboardTrigger_transparency)/100)
    
    --local windowColorBg = reaper.ImGui_ColorConvertDouble4ToU32(0,0,0, (100 - settings.keyboardTrigger_transparency)/100)
    
    --reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_WindowBg(), windowColorBg)
    
    reaper.ImGui_PushFont(ctx, fontFat,  13)
    reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_FrameBorderSize(), 1)

    local visible, open =  reaper.ImGui_Begin(ctx, windowName, true,
                --reaper.ImGui_WindowFlags_NoDecoration() |
                reaper.ImGui_WindowFlags_NoDocking() |
                reaper.ImGui_WindowFlags_TopMost()                 -- | reaper.ImGui_WindowFlags_NoMove()
            -- | reaper.ImGui_WindowFlags_NoBackground()
            -- | reaper.ImGui_FocusedFlags_None()
            | reaper.ImGui_WindowFlags_MenuBar()
            | reaper.ImGui_WindowFlags_AlwaysAutoResize()
            )
    reaper.ImGui_PopFont(ctx)    
    reaper.ImGui_PopStyleVar(ctx)

    if visible then    
        local isWindowFocused = reaper.ImGui_IsWindowFocused(ctx)
        
        --reaper.ImGui_SetWindowSize(ctx, 0, 0)
        --windowHeight = buttonHeight * (#(allRows) + 0.5) + margin * 1
        
        local foregroundPopupWindow = reaper.JS_Window_GetForeground()
        local foregroundPopupWindow_Name = reaper.JS_Window_GetTitle(foregroundPopupWindow)
        if not focusedPopupWindow and foregroundPopupWindow_Name == windowName then
            focusedPopupWindow = foregroundPopupWindow
        end
            
        local windowW, windowH = reaper.ImGui_GetWindowSize(ctx)
        local windowX, windowY = reaper.ImGui_GetWindowPos(ctx)
        


        reaper.ImGui_SetNextFrameWantCaptureKeyboard(ctx, 1)
        retval, unicode_char = reaper.ImGui_GetInputQueueCharacter(ctx, 0)
        unicode_char = unicode_char or 0
        -- A search field of ours is open: what is typed into it is a search, not a
        -- trigger. The field is drawn at the end of this window and the keys are read at
        -- the top of it, so the question is asked here rather than there.
        if require("instrument_picker").showing() then retval, unicode_char = false, 0 end
        -- A character past Latin-1 is not in the list below, and one byte of it is not the
        -- character at all: utf8.char is what it is.
        keyInput = unicode_char > 255 and utf8.char(unicode_char)
                   or string.char(unicode_char & 0xFF)
        --keyInput = (utf8.char(unicode_char)):upper()--string.char(unicode_char & 0xFF):upper()
        
        ctrl = reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Mod_Super())
        cmd = reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Mod_Ctrl())
        alt = reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Mod_Alt())
        shift = reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Mod_Shift())
        
        backspace = reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Backspace())
        delete = reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Delete())
        enter = reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Enter())
        
        local imgui_key_pressed
        local imgui_key_released
        if not keyname_pressed_send then keyname_pressed_send = {} end

        keyname_pressed, imgui_key_pressed, imgui_key_released =
            key_presses.scan(keyState, ctx)

        
        if retval then 
            if unicode_char == 32 then keyInput = " "
            elseif unicode_char == 33 then keyInput = "!"
            elseif unicode_char == 34 then keyInput = "\""
            elseif unicode_char == 35 then keyInput = "#"
            elseif unicode_char == 36 then keyInput = "$"
            elseif unicode_char == 37 then keyInput = "%"
            elseif unicode_char == 38 then keyInput = "&"
            elseif unicode_char == 39 then keyInput = "'"
            elseif unicode_char == 40 then keyInput = "("
            elseif unicode_char == 41 then keyInput = ")"
            elseif unicode_char == 42 then keyInput = "*"
            elseif unicode_char == 43 then keyInput = "+"
            elseif unicode_char == 44 then keyInput = ","
            elseif unicode_char == 45 then keyInput = "-"
            elseif unicode_char == 46 then keyInput = "."
            elseif unicode_char == 47 then keyInput = "/"

            elseif unicode_char >= 48 and unicode_char <= 57 then
                keyInput = string.char(unicode_char) -- 0–9

            elseif unicode_char == 58 then keyInput = ":"
            elseif unicode_char == 59 then keyInput = ";"
            elseif unicode_char == 60 then keyInput = "<"
            elseif unicode_char == 61 then keyInput = "="
            elseif unicode_char == 62 then keyInput = ">"
            elseif unicode_char == 63 then keyInput = "?"
            elseif unicode_char == 64 then keyInput = "@"

            elseif unicode_char >= 65 and unicode_char <= 90 then
                keyInput = string.char(unicode_char) -- A–Z

            elseif unicode_char == 91 then keyInput = "["
            elseif unicode_char == 92 then keyInput = "\\"
            elseif unicode_char == 93 then keyInput = "]"
            elseif unicode_char == 94 then keyInput = "^"
            elseif unicode_char == 95 then keyInput = "_"
            elseif unicode_char == 96 then keyInput = "`"

            elseif unicode_char >= 97 and unicode_char <= 122 then
                keyInput = string.char(unicode_char) -- a–z
            
            elseif unicode_char == 167 then keyInput = "§"
            elseif unicode_char == 192 then keyInput = "À"
            elseif unicode_char == 193 then keyInput = "Á"
            elseif unicode_char == 194 then keyInput = "Â"
            elseif unicode_char == 195 then keyInput = "Ã"
            elseif unicode_char == 196 then keyInput = "Ä"
            elseif unicode_char == 197 then keyInput = "Å"
            elseif unicode_char == 198 then keyInput = "Æ"
            elseif unicode_char == 199 then keyInput = "Ç"
            elseif unicode_char == 200 then keyInput = "È"
            elseif unicode_char == 201 then keyInput = "É"
            elseif unicode_char == 202 then keyInput = "Ê"
            elseif unicode_char == 203 then keyInput = "Ë"
            elseif unicode_char == 204 then keyInput = "Ì"
            elseif unicode_char == 205 then keyInput = "Í"
            elseif unicode_char == 206 then keyInput = "Î"
            elseif unicode_char == 207 then keyInput = "Ï"
            
            elseif unicode_char == 208 then keyInput = "Ð"
            elseif unicode_char == 209 then keyInput = "Ñ"
            elseif unicode_char == 210 then keyInput = "Ò"
            elseif unicode_char == 211 then keyInput = "Ó"
            elseif unicode_char == 212 then keyInput = "Ô"
            elseif unicode_char == 213 then keyInput = "Õ"
            elseif unicode_char == 214 then keyInput = "Ö"
            elseif unicode_char == 216 then keyInput = "Ø"
            elseif unicode_char == 217 then keyInput = "Ù"
            elseif unicode_char == 218 then keyInput = "Ú"
            elseif unicode_char == 219 then keyInput = "Û"
            elseif unicode_char == 220 then keyInput = "Ü"
            elseif unicode_char == 221 then keyInput = "Ý"
            elseif unicode_char == 222 then keyInput = "Þ"
            elseif unicode_char == 223 then keyInput = "ß"
            
            elseif unicode_char == 224 then keyInput = "à"
            elseif unicode_char == 225 then keyInput = "á"
            elseif unicode_char == 226 then keyInput = "â"
            elseif unicode_char == 227 then keyInput = "ã"
            elseif unicode_char == 228 then keyInput = "ä"
            elseif unicode_char == 229 then keyInput = "å"
            elseif unicode_char == 230 then keyInput = "æ"
            elseif unicode_char == 231 then keyInput = "ç"
            elseif unicode_char == 232 then keyInput = "è"
            elseif unicode_char == 233 then keyInput = "é"
            elseif unicode_char == 234 then keyInput = "ê"
            elseif unicode_char == 235 then keyInput = "ë"
            elseif unicode_char == 236 then keyInput = "ì"
            elseif unicode_char == 237 then keyInput = "í"
            elseif unicode_char == 238 then keyInput = "î"
            elseif unicode_char == 239 then keyInput = "ï"
            
            elseif unicode_char == 240 then keyInput = "ð"
            elseif unicode_char == 241 then keyInput = "ñ"
            elseif unicode_char == 242 then keyInput = "ò"
            elseif unicode_char == 243 then keyInput = "ó"
            elseif unicode_char == 244 then keyInput = "ô"
            elseif unicode_char == 245 then keyInput = "õ"
            elseif unicode_char == 246 then keyInput = "ö"
            elseif unicode_char == 248 then keyInput = "ø"
            elseif unicode_char == 249 then keyInput = "ù"
            elseif unicode_char == 250 then keyInput = "ú"
            elseif unicode_char == 251 then keyInput = "û"
            elseif unicode_char == 252 then keyInput = "ü"
            elseif unicode_char == 253 then keyInput = "ý"
            elseif unicode_char == 254 then keyInput = "þ"
            elseif unicode_char == 255 then keyInput = "ÿ"
            end
            
            if not imgui_key_pressed then 
                imgui_key_pressed = keyInput
            end
        end
        keyInput = keyInput:upper()
        --[[
      if retval and key then
          if triggerTableKeys[key].title and tonumber(key) then
            colorGradient = key
          elseif triggerTableKeys[key].title then
            buttonTitle = triggerTableKeys[key].title .. " " .. colorGradient
            color = colorTable[buttonTitle]
            doColor(color)
            finish = true
          elseif key == "K" then
            keep_open = not keep_open
          else
            finish = true
          end
      end
      ]] --
      
      


        reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_Alpha(), 1)
        reaper.ImGui_PushFont(ctx, font,  13)
        if reaper.ImGui_BeginMenuBar(ctx) then 
            --reaper.ImGui_PushFont(ctx, font,  12)
            
            --reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_FramePadding(), 0, 4)
            
            notation_events.options()
            
            
            --local posX1 = reaper.ImGui_GetCursorPosX(ctx)
            if reaper.ImGui_BeginMenu(ctx, "Settings") then
                -- This surface's own settings first, under its name; what every surface
                -- shares is under Others, below (notation_events.others).
                reaper.ImGui_SeparatorText(ctx, "Keyboard trigger layout")

                -- The web surface draws by the same switches, so it is said once here
                -- rather than set twice in two places.
                reaper.ImGui_TextDisabled(ctx, "Also used by the web surface")
                setToolTipFunc("The colours, the group's name and the icons are drawn the\n" ..
                    "same way on the web surface, from these same settings.")
                reaper.ImGui_Separator(ctx)

                -- Read as "not false" rather than plainly: these are on by default, so
                -- settings written before they existed have to read as on.
                local showIcons = settings.keyboardTrigger_showIcons ~= false
                if reaper.ImGui_Checkbox(ctx, "Show icons", showIcons) then
                    settings.keyboardTrigger_showIcons = not showIcons
                    saveSettings()
                end
                setToolTipFunc("Draw the notation icon on the key, above the name.\n" ..
                    "Only has an effect on a map that uses icons.")

                if not showIcons then reaper.ImGui_BeginDisabled(ctx) end
                reaper.ImGui_Indent(ctx)
                    reaper.ImGui_SetNextItemWidth(ctx, 150)
                    ret, settings.keyboardTrigger_iconSize = reaper.ImGui_SliderInt(ctx, "Icon size",
                        settings.keyboardTrigger_iconSize or 150, 50, 300)
                    if ret then saveSettings() end
                    setToolTipFunc("How big the icon is drawn, against the text under it.")
                reaper.ImGui_Unindent(ctx)
                if not showIcons then reaper.ImGui_EndDisabled(ctx) end

                -- One switch each, because they are three different things on three
                -- different parts of the key, and a map may want any of them without the
                -- others. They replace a single "Show colors": one answer cannot say that
                -- the layers matter here and the articulations do not.
                for _, each in ipairs({
                    { key = "showLayerColor", label = "Layer color",
                      tip = "The border round each key is its layer's colour." },
                    { key = "showGroupColor", label = "Group color",
                      tip = "A strip across the top of the key is its group's colour.\n" ..
                            "A group with no colour of its own is given one from its name." },
                    { key = "showArticulationColor", label = "Articulation color",
                      tip = "A strip along the bottom of the key is the articulation's own colour.\n" ..
                            "Only has an effect on a map that uses articulation colours." },
                }) do
                    local on = settings["keyboardTrigger_" .. each.key] ~= false
                    if reaper.ImGui_Checkbox(ctx, each.label, on) then
                        settings["keyboardTrigger_" .. each.key] = not on
                        saveSettings()
                    end
                    setToolTipFunc(each.tip)
                end

                if reaper.ImGui_Checkbox(ctx, "Show group name", settings.keyboardTrigger_showGroupText) then
                    settings.keyboardTrigger_showGroupText = not settings.keyboardTrigger_showGroupText
                    saveSettings()
                end

                -- The name and the strip are now two separate things, so a group can have
                -- its colour on the name, on the strip, or on both.
                reaper.ImGui_Indent(ctx)
                    -- Nothing to say while the name is not shown, and nothing to say it
                    -- with while the group's colour is not being used: this settles where
                    -- a group's colour goes, not whether the key carries one.
                    local canName = settings.keyboardTrigger_showGroupText
                        and settings.keyboardTrigger_showGroupColor ~= false
                    if not canName then reaper.ImGui_BeginDisabled(ctx) end
                    local namedInColor = settings.keyboardTrigger_groupNameUsesGroupColor ~= false
                    if reaper.ImGui_Checkbox(ctx, "Group name use group color", namedInColor) then
                        settings.keyboardTrigger_groupNameUsesGroupColor = not namedInColor
                        saveSettings()
                    end
                    setToolTipFunc("The group's name is written in the group's colour.\n" ..
                        "Off, it is written in the same colour as the articulation's name.\n" ..
                        "Needs Group color: with that off, no group colour is drawn at all.")
                    if not canName then reaper.ImGui_EndDisabled(ctx) end
                reaper.ImGui_Unindent(ctx)


                if reaper.ImGui_Checkbox(ctx, "Passthrough keys that don't have articulations", settings.keyboardTrigger_passthroughKeys) then
                    settings.keyboardTrigger_passthroughKeys = not settings.keyboardTrigger_passthroughKeys
                    saveSettings()
                end
                
                reaper.ImGui_Indent(ctx)
                    if reaper.ImGui_Checkbox(ctx, "Only non articulations keys", settings.keyboardTrigger_passthroughKeys_only_non) then
                        settings.keyboardTrigger_passthroughKeys_only_non = not settings.keyboardTrigger_passthroughKeys_only_non
                        saveSettings()
                    end
                    setToolTipFunc("This will omit any keys that can be used as articulation triggers.\nYou can which keys to use in the settings.")
                reaper.ImGui_Unindent(ctx)

                reaper.ImGui_Separator(ctx)
                
                if reaper.ImGui_Button(ctx, "Edit keyboard layout") then
                    edit_keyboard_layout = not edit_keyboard_layout 
                    if not edit_keyboard_layout then
                        --reaper.SetExtState(contextName, "ReloadArticulation", "1", true)
                        resetNeeded = true
                    end
                    reaper.ImGui_CloseCurrentPopup(ctx)
                end
                
                reaper.ImGui_SameLine(ctx) 
                reaper.ImGui_Text(ctx, "Reset to default:")
                reaper.ImGui_SameLine(ctx) 
                if reaper.ImGui_Button(ctx, "US") then
                    keyboard_functions.resetKeyboard("US")
                    --reaper.SetExtState(contextName, "ReloadArticulation", "1", true)
                    reaper.ImGui_CloseCurrentPopup(ctx)
                    resetNeeded = true
                end
                reaper.ImGui_SameLine(ctx) 
                if reaper.ImGui_Button(ctx, "DA") then
                    keyboard_functions.resetKeyboard("DA")
                    --reaper.SetExtState(contextName, "ReloadArticulation", "1", true)
                    reaper.ImGui_CloseCurrentPopup(ctx)
                    resetNeeded = true
                end
                reaper.ImGui_SameLine(ctx) 
                if reaper.ImGui_Button(ctx, "AZERTY") then
                    keyboard_functions.resetKeyboard("AZERTY")
                    --reaper.SetExtState(contextName, "ReloadArticulation", "1", true)
                    reaper.ImGui_CloseCurrentPopup(ctx)
                    resetNeeded = true
                end
                
                
                ret, settings.keyboardTrigger_size = reaper.ImGui_SliderInt(ctx, "Size", settings.keyboardTrigger_size, 10, 200)
                if ret then  
                    saveSettings()
                end
                
                ret, settings.keyboardTrigger_transparency = reaper.ImGui_SliderInt(ctx, "Window transparency", settings.keyboardTrigger_transparency, 0, 80)
                if ret then
                    saveSettings()
                end
                
                
                ret, settings.keyboardTrigger_textSize = reaper.ImGui_SliderInt(ctx, "Text Size", settings.keyboardTrigger_textSize, 4, 40)
                if ret then
                    saveSettings()
                end
                
                
                ret, settings.keyboardTrigger_unfocus_dimming = reaper.ImGui_SliderInt(ctx, "Unfocus dimming", settings.keyboardTrigger_unfocus_dimming, 0, 90)
                if ret then  
                    saveSettings()
                end 
                
                --[[
                ret, settings.keyboardTrigger_close_window_shortcut = reaper.ImGui_Button(ctx, "Close window shortcut user")
                if ret then  
                      
                --    saveSettings()
                end
                ]]

                notation_events.others()
                
                

                reaper.ImGui_EndMenu(ctx)
            end

            ---------- OTHER BUTTONS ON MENU LINE
            ---
            reaper.ImGui_AlignTextToFramePadding(ctx)   
            reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_FrameRounding(), 0)

            -- The label rather than the name the code uses: "take" is an item to the eye
            -- looking at it, and the web surface says the same words in the same places.
            reaper.ImGui_Text(ctx, (focusIsOn and
                (" [" .. (track_depending_on_selection.focusLabel(focusIsOn)) .. "]") or ""))

            local trackColor = modern_ui.getTrackColor(track) or 0x222222FF 
            local textColor = GetTextColorForBackground(trackColor)
            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), textColor)
            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), trackColor )
            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonHovered(), trackColor)
            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonActive(), trackColor)
            --reaper.ImGui_Text(ctx, tostring(trackName))
            if reaper.ImGui_Button(ctx,trackName) then 
                -- Nothing to show on a track whose articulations are an Instrument X
                -- track's: there is no script on it to open.
                if fxNumber then
                    local val = reaper.TrackFX_GetFloatingWindow(track, fxNumber)
                    reaper.TrackFX_Show(track, fxNumber, not val and 3 or 2)
                end
            end
            reaper.ImGui_PopStyleColor(ctx,4)


            if resetNeeded or edit_keyboard_layout then 
                reaper.ImGui_Text(ctx, "Edit keyboard layout   |   Press key on your keyboard to remap the selected key   |   Use arrows to navigate   |   Delete or backspace to remove   |   Press escape to finish")            
            else      
                reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), keep_open and theme.accent or theme.button)
                if reaper.ImGui_Button(ctx,"Keep open: " .. (keep_open and "On" or "Off")) then        
                    settings.keyboard_trigger_keep_open = not settings.keyboard_trigger_keep_open
                    saveSettings()
                end
                reaper.ImGui_PopStyleColor(ctx, 1)
                
                reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), keep_focused and theme.accent or theme.button)
                if reaper.ImGui_Button(ctx,"Keep focused: " .. (keep_focused and "On" or "Off")) then        
                    settings.keyboard_trigger_keep_focused = not settings.keyboard_trigger_keep_focused
                    saveSettings()                
                end
                reaper.ImGui_PopStyleColor(ctx, 1)

                if reaper.ImGui_IsWindowFocused(ctx) then 
                     --reaper.ImGui_Text(ctx, (focusIsOn and " [" .. focusIsOn .. "]" or ""))
                end
                
                if lastChar and lastCommand then
                    reaper.ImGui_SameLine(ctx)
                    reaper.ImGui_Text(ctx, "Passthrough: " .. lastChar .. " (" .. lastCommand .. ")")
                end
            end
            reaper.ImGui_PopStyleVar(ctx)

            
            --local posX2 = reaper.ImGui_GetCursorPosX(ctx)
            --reaper.ImGui_SetCursorPosX(ctx, 4)
            --if buttons.cogwheel(ctx, "listOverview_settings",  math.ceil(settings.listOverview_size/100 * 18), colorGrey, "Settings", colorGrey, colorWhite, colorTransparent, colorDarkGrey, colorDarkGrey, colorBlack) then
                --reaper.ImGui_OpenPopup(ctx, "listOverview_settings")
            --end
            --reaper.ImGui_SetCursorPosX(ctx, posX2)

            --reaper.ImGui_PopStyleVar(ctx)
            --reaper.ImGui_PopFont(ctx)
            
            if windowW then 
                reaper.ImGui_SameLine(ctx)
                reaper.ImGui_SetCursorPosX(ctx, windowW - 14)
                reaper.ImGui_SetCursorPosY(ctx, reaper.ImGui_GetCursorPosY(ctx) + 4)
                reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_FrameRounding(), 10) 
                reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonHovered(), isWindowFocused and colorGreen or colorGrey )
                reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonActive(), isWindowFocused and colorGreen or colorGrey )
                reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), isWindowFocused and colorGreen or colorGrey )
                if reaper.ImGui_Button(ctx,"##ISFOCUSED", 6, 6) then                                 
                end
                reaper.ImGui_PopStyleColor(ctx, 3)
                reaper.ImGui_PopStyleVar(ctx)
            end
            
            reaper.ImGui_EndMenuBar(ctx)
        end


        --reaper.ImGui_PopStyleColor(ctx,1)
        reaper.ImGui_PopFont(ctx)
        
        reaper.ImGui_PopStyleVar(ctx)
                
        modern_ui.bypassed_begin(ctx)
        posX = startPosX
        posY = startPosY
        --if buttons.cogwheel(ctx, "keyboardTriggerSettings",  math.ceil(buttonWidth/100 * 30), colorGrey, "Settings", colorGrey, colorWhite, colorTransparent, colorDarkGrey, colorDarkGrey, colorBlack) then
        --    reaper.ImGui_OpenPopup(ctx, "keyboardTriggerSettings")
        --end
        
        --if reaper.ImGui_BeginPopup(ctx, "keyboardTriggerSettings") then
            
            
           -- reaper.ImGui_EndPopup(ctx)
       -- end

        if edit_keyboard_layout and (not edit_key_row or not edit_key_index) then 
            edit_key_row = 1
            edit_key_index = 1
        end
        --reaper.ImGui_SameLine(ctx)
        

        mainText = (resetNeeded or edit_keyboard_layout) and "Edit keyboard layout" or "Keyboard Trigger Articulation Control"
        --mainText = mainText -- .. " - click a letter to color"
        -- reaper.ImGui_DrawList_AddTextEx(draw_list,font,font_size,posX, posY, 0xFFFFFFFF, mainText, 0.0)

        

        --reaper.ImGui_PushFont(ctx, font,  math.ceil(buttonWidth/100 * 20))
        --reaper.ImGui_SetCursorPos(ctx, posX, posY)
        --reaper.ImGui_Text(ctx, mainText)
        --reaper.ImGui_PopFont(ctx)
        
        
        posY = posY + underMenu

        
        
        reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Border(), colorDarkGrey)
        reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_FrameBorderSize(), 1)
        -- Evaluate the JSFX slider value
        --
        -- A script's articulations, or the Instrument X track this one is linked to:
        -- either way there is something to draw. A track with neither has an empty table
        -- and draws nothing, which is what it did when only a script could fill this.
        if track and (fxNumber or (triggerTables and #triggerTables > 0)) then
            --selectedArticulationIdx, minval, maxval = reaper.TrackFX_GetParam(track, fxNumber, 0) -- 0 is the parameter index, 0 is the parameter value

            
            local nextRow = false
            local counter = 1
            finish = false 

            -- The keys whose layer the arrangement is showing, for what the script is
            -- set to right now. A key on a hidden layer reads as a key with nothing on
            -- it: the key is still there on the keyboard, it just has nothing to send.
            --
            -- The same question the List Overview and the web surface ask, asked in the
            -- one place all three share.
            local visibleKeys = triggerTableKeys or {}
            if triggerTableLayers then
                local shown = dynamic_layers.visibleFor(
                    triggerTableLayers, artSelected, articulationLayerInfo)
                visibleKeys = {}
                -- Built from the articulations rather than from the one-entry-per-key
                -- table the script hands over.
                --
                -- Two faces of one layer share their keys -- that is what joining them
                -- means, and what Auto fill lays out -- but that table keeps only the last
                -- articulation written to a key. Asked of it, a key shared by two faces
                -- answered with whichever face was written last, so the other face's
                -- articulations were on no key at all: half a map missing, and nothing on
                -- the keyboard to say why.
                --
                -- In layer order, so a key that really is on two showing layers at once --
                -- which the Creator marks red -- answers with the same one every frame
                -- rather than flickering between them.
                local numbers = {}
                for number in pairs(triggerTableLayers) do numbers[#numbers + 1] = number end
                table.sort(numbers)
                for _, number in ipairs(numbers) do
                    for _, art in ipairs(triggerTableLayers[number] or {}) do
                        local keyName = art.trigger
                        -- A layer the arrangement says nothing about is shown, as a key
                        -- with no layer of its own has always been.
                        if keyName and keyName ~= "" and keyName ~= "nil"
                            and shown[art.layer] ~= false then
                            visibleKeys[keyName] = art
                        end
                    end
                end
            end

            -- Read as "not false": all of these are on by default, so settings written
            -- before they existed read as on. Asked once a frame rather than per key.
            local showLayerColor = settings.keyboardTrigger_showLayerColor ~= false
            local showGroupColor = settings.keyboardTrigger_showGroupColor ~= false
            local showArtColor = settings.keyboardTrigger_showArticulationColor ~= false
            local groupNameInColor = settings.keyboardTrigger_groupNameUsesGroupColor ~= false
            local showKeyIcons = settings.keyboardTrigger_showIcons ~= false
                and articulation_icons.available()
            -- The key's own corners, so anything drawn on it follows them.
            local keyRounding = reaper.ImGui_GetStyleVar(ctx, reaper.ImGui_StyleVar_FrameRounding())

            for r, row in ipairs(allRows) do
                for k, key in ipairs(row) do
                    -- Whether the keyboard has this key down: asked of the label on it and
                    -- of the place it sits, since the two agree only on letters and digits.
                    local physicalKey = imguiKeyAt[r] and imguiKeyAt[r][k]
                    local keyIsDown = keyname_pressed[key] == true
                        or (physicalKey ~= nil and keyname_pressed[physicalKey] == true)
                    reaper.ImGui_SetCursorPos(ctx, posX, posY)
                    -- currentFont = reaper.ImGui_GetFont(ctx)
                    -- currentFont.FontSize = font_size
                    
                    buttonTitle = ""
                    color = 0x00000040
                    textColor = 0x444444FF
                    if resetNeeded or edit_keyboard_layout then
                        buttonTitle = key
                        textColor = colorWhite
                        fontSize = math.ceil(buttonWidth/100 * 24)
                        if edit_key_row == r and edit_key_index == k then 
                            color = pulsatingColor(colorGrey, speed)
                        end
                    else

                        if visibleKeys[key] then
                            if #visibleKeys[key].group > 0 and lol then
                                buttonTitle = visibleKeys[key].group ..
                                ":\n" ..
                                visibleKeys[key].title:gsub("+ ", "+"):gsub(" ", "\n")                                                    -- .. " " .. colorGradient
                            else
                                buttonTitle = visibleKeys[key].title--:gsub("+ ", "+"):gsub(" ", "\n")                                      -- .. " " .. colorGradient
                            end
                            if visibleKeys[key].live then 
                                -- The same name a note carries for it, rather than a mark
                                -- of its own: one thing, called one thing, everywhere.
                                buttonTitle = live_articulations.nameOnNote(buttonTitle) or buttonTitle
                            end
                            colorTitle = buttonTitle
                            -- A key that carries its own answer gives it, and one from a
                            -- script is compared against what its layer has chosen.
                            -- Instrument X's articulations are the first kind: a note
                            -- holds any number of them at once, so there is no one chosen
                            -- key for the layer to name. Such a key always has a true or
                            -- a false here, so a nil still means "ask the layer".
                            if visibleKeys[key].on ~= nil then
                                isSelected = visibleKeys[key].on or keyIsDown
                            else
                                isSelected = not visibleKeys[key].live and visibleKeys[key].artInLayer == artSelected[visibleKeys[key].layer] or keyIsDown
                            end
                            color = buttenSelectedColor(isSelected) -- 0x222222FF or 0
                            textColor = 0xFFFFFFFF

                            -- The three colours a key can carry are drawn on it rather
                            -- than filling it: the layer is the border, the articulation a
                            -- strip along the bottom, and the group the name at the top or,
                            -- where that name is not shown, a strip there. Filling the key
                            -- with the articulation's colour left nothing to say which
                            -- layer it was on, and the chosen key read as one colour among
                            -- many rather than as the chosen one.
                            --
                            -- Which is why the fill is still the plain selected colour:
                            -- that is what says which articulation the script is on.
                        else
                            buttonTitle = " "
                            color = 0x00000040
                            textColor = 0x444444FF
                        end
                    
                    end
                    
                    reaper.ImGui_PushFont(ctx, font, fontSize)

                    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), color)
                    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonHovered(), color - hoverDifference)
                    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), textColor)

                    buttonSizeW = buttonWidth - buttonSpacer
                    buttonSizeH = buttonHeight - buttonSpacer

                    -- if visibleKeys[key].title  or key == "K" or key == "<"   or key == "J" or key == "I"  or key == "0" or key == "+" or key == "-" then
                    function clickingArticulation(liveArticulationOff)
                        if edit_keyboard_layout then
                            edit_key_row = r
                            edit_key_index = k
                        else
                            if visibleKeys[key] then
                                changeArticulation(visibleKeys[key], visibleKeys[key].articulation, focusIsOn, nil, liveArticulationOff)
                                finish = true                                
                                reaper.SetExtState(contextName, "lastClickedArticulation", buttonTitle, true)                            
                            end
                        end
                    end
                        --if (key == keyInput) or
                    if (reaper.ImGui_Button(ctx,  "##" .. r .. ":" .. k, buttonSizeW, buttonSizeH)) then
                        clickingArticulation(true)
                    end
                    --liveArticulationOff
                    if visibleKeys[key] and reaper.ImGui_IsItemHovered(ctx) then
                        local edited = reaper.ImGui_IsItemActivated( ctx )
                        if edited then 
                            clickingArticulation()
                        end
                    end
                    if (not resetNeeded and not edit_keyboard_layout and visibleKeys[key]) then 
                        --if (retval and (imgui_key_pressed and key == imgui_key_pressed)) or (imgui_key_released and key == imgui_key_released) then
                        -- Sent once while the key is held, rather than every frame it is
                        -- down.
                        if keyIsDown and not keyname_pressed_send[key] then 
                            clickingArticulation()
                            keyname_pressed_send[key] = true
                        end
                        -- Let go, and the key is ready to be pressed again.
                        --
                        -- Only a live articulation sends anything as the key comes up -- the
                        -- note it is holding has to stop -- but every key has to be
                        -- forgotten here. Forgetting only the live ones meant an ordinary
                        -- articulation was sent the first time its key was pressed and
                        -- never again, for as long as the surface stayed open.
                        if keyname_pressed_send[key] and not keyIsDown then 
                            if visibleKeys[key].live then
                                clickingArticulation(true)
                            end
                            keyname_pressed_send[key] = false
                        end
                    end

                    if not edit_keyboard_layout then 
                        notation_events.buttons_tooltip()   
                    end

                    btnX1, btnY1 = reaper.ImGui_GetItemRectMin(ctx)
                    btnW, btnH = reaper.ImGui_GetItemRectSize(ctx)
                    -- The key itself, before the inset the text wrapping wants: the marks
                    -- below are drawn on the key, not inside the text's margins.
                    local keyX, keyY, keyW, keyH = btnX1, btnY1, btnW, btnH
                    btnX1 = btnX1 + 8
                    btnW = btnW - 16
                    
                    -- The icon sits above the name, centred, rather than before it: a key
                    -- is nearly square and has room above the text, where the List
                    -- Overview's row has room beside it.
                    local iconName = showKeyIcons and visibleKeys[key] and visibleKeys[key].icon
                    local hasKeyIcon = type(iconName) == "string" and articulation_icons.has(iconName)
                    local keyIconHeight = 0
                    if hasKeyIcon then
                        -- Against the key rather than against the text: the key is what the
                        -- Size slider sets, and an icon that stayed the same while the keys
                        -- grew ended up a speck on a big keyboard. The 0.14 is what the old
                        -- sum worked out to at the defaults, so a surface already set up
                        -- looks as it did.
                        keyIconHeight = math.ceil(buttonHeight * 0.14
                            * (settings.keyboardTrigger_iconSize or 150) / 100)
                    end

                    reaper.ImGui_PushFont(ctx, font, settings.keyboardTrigger_textSize)
                    local btnGroupTextW = 0
                    local btnGroupTextH = 0
                    local groupText = visibleKeys[key] and visibleKeys[key].group or ""
                    if settings.keyboardTrigger_showGroupText then 
                        if groupText ~= "" then 
                            groupText = groupText .. ":"
                            btnGroupTextW, btnGroupTextH = reaper.ImGui_CalcTextSize(ctx, groupText, 0, 0, nil, btnW) 
                        end
                    end
                    local btnTextW, btnTextH = reaper.ImGui_CalcTextSize(ctx, buttonTitle, 0, 0, nil, btnW)
                    reaper.ImGui_PopFont(ctx)
                    
                    -- The icon is part of what is centred, so adding one moves the text
                    -- down rather than landing on top of it.
                    local blockTop = btnY1 + btnH/2 - (btnTextH + btnGroupTextH + keyIconHeight) / 2

                    -- A group's colour, where the map gives the group one: on the group's
                    -- own name, which is the thing it names. A group always has a colour --
                    -- worked out from its name where nobody chose one -- so this is asked of
                    -- the group rather than of the row.
                    local groupColor
                    if showGroupColor and visibleKeys[key] then
                        groupColor = articulation_colors.rgba(
                            articulation_colors.forGroup(visibleKeys[key].group,
                                visibleKeys[key].groupColor), 1)
                    end

                    -- The marks, drawn on the key and under everything written on it: the
                    -- articulation along the bottom, the group across the top where its
                    -- name is not shown to carry it, and the layer as the border around the
                    -- lot. A strip is a marker; the name and the icon are what the key is
                    -- read by, so on a small key, where the text reaches the edges, it is
                    -- the strip that goes behind.
                    if visibleKeys[key] then
                        -- Thin, and at least two pixels: a strip is a marker beside the
                        -- name, not a thing to read, and it has to read as a strip at any
                        -- key size.
                        local strip = math.max(2, math.floor(keyH * 0.08))

                        local artColor = showArtColor
                            and articulation_colors.rgba(visibleKeys[key].color, 1)
                        if artColor then
                            reaper.ImGui_DrawList_AddRectFilled(draw_list,
                                keyX, keyY + keyH - strip, keyX + keyW, keyY + keyH, artColor,
                                keyRounding, reaper.ImGui_DrawFlags_RoundCornersBottom())
                        end

                        -- Beside the name rather than instead of it: the two are separate
                        -- switches now, so a group can be said by its name, by this, or by
                        -- both.
                        if groupColor then
                            reaper.ImGui_DrawList_AddRectFilled(draw_list,
                                keyX, keyY, keyX + keyW, keyY + strip, groupColor,
                                keyRounding, reaper.ImGui_DrawFlags_RoundCornersTop())
                        end

                        local layerColor = showLayerColor and visibleKeys[key].layerColor
                        if layerColor then
                            reaper.ImGui_DrawList_AddRect(draw_list,
                                keyX, keyY, keyX + keyW, keyY + keyH, layerColor,
                                keyRounding, nil, 2)
                        end

                        -- A bar down each side of the key that is sounding.
                        --
                        -- The fill says which articulation was chosen and this says which
                        -- one is being played, which with "Stay on last selected
                        -- articulation" switched on are two different questions: the
                        -- keyboard goes on playing the chosen one while a recording plays
                        -- something else underneath. Drawn over the strips and under the
                        -- name, with the rest of the marks. See last_selected.lua.
                        if last_selected.isPlaying(artPlaying, visibleKeys[key].layer,
                                visibleKeys[key].artInLayer, visibleKeys[key].live) then
                            last_selected.drawBars(draw_list, keyX, keyY,
                                keyX + keyW, keyY + keyH, textColor)
                        end
                    end

                    if hasKeyIcon then
                        articulation_icons.draw(draw_list, iconName,
                            btnX1 + btnW/2 - articulation_icons.widthFor(keyIconHeight) / 2,
                            blockTop, keyIconHeight, textColor)
                    end

                    if settings.keyboardTrigger_showGroupText then 
                        reaper.ImGui_DrawList_AddTextEx(draw_list, font, settings.keyboardTrigger_textSize, 
                        btnX1 + btnW/2 - btnGroupTextW/2, 
                        blockTop + keyIconHeight, 
                        (groupNameInColor and groupColor) or textColor, groupText, btnW) 
                    end
                    
                    reaper.ImGui_DrawList_AddTextEx(draw_list, font, settings.keyboardTrigger_textSize, 
                      btnX1 + btnW/2 - btnTextW/2, 
                      blockTop + keyIconHeight + btnGroupTextH, 
                      textColor, buttonTitle, btnW) 

                    reaper.ImGui_PopFont(ctx)
                    reaper.ImGui_PopStyleColor(ctx, 3)
                    
                    if edit_keyboard_layout and reaper.ImGui_IsItemHovered(ctx) then 
                        reaper.ImGui_SetTooltip(ctx, "Click to edit key")
                    end
  
                    
                    
                        -- end
                        
                    if resetNeeded or edit_keyboard_layout then
                        
                    else
                        if (visibleKeys[key]) then --or key == "<" then --or key == "K" then
                            textColor = 0x444444FF
                        else
                            -- reaper.ImGui_SetCursorPos(ctx,posX+ buttonWidth/2 - textWidth/2 -4,posY + buttonHeight / 2 - textHeight/2)
                            textColor = 0x444444FF
                        end
                        reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), textColor)
                        
                        reaper.ImGui_SetCursorPos(ctx, posX + 5, posY + 4) -- + buttonWidth - buttonSpacer- textWidth -4,posY + buttonHeight / 2 - textHeight/2)
                        reaper.ImGui_PushFont(ctx, font, fontSize)
                        -- reaper.ImGui_DrawList_AddTextEx(draw_list,font,25,posX, posY, textColor, buttonTitle)
                        keyTitle = key
                        textWidth, textHeight = reaper.ImGui_CalcTextSize(ctx, keyTitle, 0, 0)
    
                        reaper.ImGui_Text(ctx, keyTitle)
    
    
                        reaper.ImGui_PopFont(ctx)
                        reaper.ImGui_PopStyleColor(ctx)
                    end
                    

                    reaper.ImGui_Spacing(ctx)
                    posX = posX + buttonWidth
                end
                counter = counter + 1
                if counter == 1 then
                    posX = startPosX
                elseif counter == 2 then
                    posX = startPosX + buttonWidth / 2
                elseif counter == 3 then
                    posX = startPosX + buttonWidth / 4 * 3
                elseif counter == 4 then
                    posX = startPosX + buttonWidth / 4
                end
                posY = posY + buttonHeight
            end
            -- As the surface spells it, where the surface has this key: a press of "æ"
            -- types the lower case and the surface is labelled "Æ", and asking whether the
            -- key is one of ours has to find it under the label it was given -- or a key
            -- the surface does use is passed on to REAPER as if it were spare.
            key = keyInput
            if not keyboardTableKeys[key] then
                local other = key_presses.CASES[key] or key_presses.LOWER[key]
                if other and keyboardTableKeys[other] then key = other end
            end

            if settings.keyboardTrigger_passthroughKeys and (not settings.keyboardTrigger_passthroughKeys_only_non or not keyboardTableKeys[key]) then
                if reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_LeftArrow()) then
                    unicode_char = 1
                    key = "Left"
                end
                if reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_UpArrow()) then
                    unicode_char = 1
                    key = "Up"
                end
                if reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_RightArrow()) then
                    unicode_char = 1
                    key = "Right"
                end
                if reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_DownArrow()) then
                    unicode_char = 1
                    key = "Down"
                end
                if reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Enter()) then
                    unicode_char = 1
                    key = "Return"
                end
                
                if key == " " then key = "Space" end
                  
                if not resetNeeded and not edit_keyboard_layout then 
                    if unicode_char > 0 then
                        lastCommand = passThroughCommand(key, cmd, alt, shift, ctrl)
                        --passThroughCommand(unicode_char)
                        finish = false
                    end
                end
            end
            
            if edit_key_row and edit_key_index then
                if key == "Space" or key == "Right" then 
                    nextRow = true
                elseif key == "Down" then 
                    edit_key_row = edit_key_row + 1 
                    if edit_key_row > #allRows then
                        edit_key_row = 1
                    end
                elseif key == "Up" then 
                    edit_key_row = edit_key_row - 1 
                    if edit_key_row < 1 then
                        edit_key_row = #allRows 
                    end     
                elseif key == "Left" then 
                    edit_key_index = edit_key_index - 1
                    if edit_key_index < 1 then
                        edit_key_row = edit_key_row - 1 
                        if edit_key_row < 1 then
                            edit_key_row = #allRows 
                        end
                        
                        edit_key_index = #allRows[edit_key_row]  
                    end
                elseif retval and (last_key ~= key) and key then 
                    allRows[edit_key_row][edit_key_index] = key
                    reaper.SetExtState(contextName, "keyboardTable:" .. edit_key_row .. ":" .. edit_key_index, key, true)
                    last_key = key
                    nextRow = true
                elseif backspace or delete then 
                    allRows[edit_key_row][edit_key_index] = "" 
                    reaper.SetExtState(contextName, "keyboardTable:" .. edit_key_row .. ":" .. edit_key_index, key, true)
                    nextRow = true
                end 
                
            end 
            
            
            if nextRow then
                edit_key_index = edit_key_index + 1
                if edit_key_index > #allRows[edit_key_row] then
                    edit_key_index = 1
                    edit_key_row = edit_key_row + 1
                    
                    if edit_key_row > #allRows then
                        edit_key_row = 1
                    end
                end
            end
        end
        reaper.ImGui_PopStyleVar(ctx)
        reaper.ImGui_PopStyleColor(ctx)
        --reaper.ImGui_PopStyleColor(ctx)
        --[[
      -- fix for arrows
      if reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_LeftArrow()) then
          passThroughCommand(9996)
      end
      if reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_UpArrow()) then
          passThroughCommand(9997)
      end
      if reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_RightArrow()) then
          passThroughCommand(9998)
      end
      if reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_DownArrow()) then
          passThroughCommand(9999)
      end
      ]]
        if resetNeeded then  
            reaper.ImGui_OpenPopup(ctx, "Reset Needed")
            edit_key_row = nil 
        end
        
        local closeWindow = false
        local center_x, center_y = reaper.ImGui_Viewport_GetCenter(reaper.ImGui_GetWindowViewport(ctx))
        reaper.ImGui_SetNextWindowPos(ctx, center_x, center_y, reaper.ImGui_Cond_Appearing(), 0.5, 0.5)
        reaper.ImGui_SetNextWindowSize(ctx, 300, 100, reaper.ImGui_Cond_Appearing())
        
        if reaper.ImGui_BeginPopupModal(ctx, "Reset Needed", true) then
             reaper.ImGui_Text(ctx, "Press enter or click ok to close the keyboard trigger")
             reaper.ImGui_Text(ctx, "Open again yourself afterwards!")
             if reaper.ImGui_Button(ctx, 'OK', 100, 0) or enter then   
                 reaper.ImGui_CloseCurrentPopup(ctx)  
                 closeWindow = true
             end
             reaper.ImGui_SetItemDefaultFocus(ctx)
            
            reaper.ImGui_EndPopup(ctx)
        end

        
        --keyboard_trigger_is_focusing_main = false
        if not isWindowFocused and keep_focused then
            --local main_hwnd = reaper.GetMainHwnd()  
            --local focused_hwnd = reaper.JS_Window_GetForeground()
            reaper.JS_Window_SetFocus(focusedPopupWindow)
            --keyboard_trigger_is_focusing_main = main_hwnd == focused_hwnd
        end

                
        if not open then closeWindow = true end
        if edit_keyboard_layout then
            if reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Escape()) then 
                edit_keyboard_layout = false
                edit_key_row = nil 
                --reaper.SetExtState(contextName, "ReloadArticulation", "1", true) 
                resetNeeded = true
            end
        else 
            if closeWindow or reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Escape()) or (finish and not keep_open and key ~= "<") or (cmd and reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_W())) then 
                reaper.SetToggleCommandState(0, keyboardTrigger_command_id, 0)
                if resetNeeded then
                    reaper.SetExtState("articulationMap", "stopScript", "1", true)
                    --reaper.SetToggleCommandState(0, background_server_command_id, 0)
                    resetNeeded = false
                end
                reaper.RefreshToolbar(0)
                reaper.JS_Window_SetFocus(focusHwnd)
            end
        end
        
        if not isWindowFocused and windowX then 
            reaper.ImGui_DrawList_AddRectFilled(draw_list, windowX, windowY, windowX + windowW, windowY + windowH, 0x000000FF & math.floor(0xFF / 100 * settings.keyboardTrigger_unfocus_dimming), nil, nil)
        end
        
        -- The Instrument X menu, if the Options menu asked for it. Here, at the end of the
        -- window, because that is where it stands on its own: opened from inside the
        -- Options menu it would belong to it and close when it did.
        require("instrument_x_setup").imguiFrame(ctx)

        modern_ui.bypassed_end(ctx)
        --if key == "<" then
        --    keep_open = not keep_open
        --    reaper.SetExtState(contextName, "keep_open", tostring(keep_open), true)
        --end
    end

    -- Outside the window, both of them, because the window may not be open.
    --
    -- Rolled up into its title bar, Begin says there is nothing to draw and everything
    -- between here and there is skipped -- but End pairs with Begin whatever it said, and
    -- the transparency was pushed before Begin and so is still on the stack. Popped in
    -- there with the border, as it used to be, a window somebody collapsed left one style
    -- behind on every frame, and ImGui says so against a window of its own:
    -- "In window Debug##Default: Missing PopStyleVar()".
    reaper.ImGui_End(ctx)
    reaper.ImGui_PopStyleVar(ctx)
    modern_ui.ending(ctx)
end

return export
