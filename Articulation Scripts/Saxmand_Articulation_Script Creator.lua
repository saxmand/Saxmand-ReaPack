-- @noindex

local is_new_value, filename, sectionID, cmdID, mode, resolution, val, contextstr = reaper.get_action_context()

local function setToolbarState(isActive)
    -- Set the command state to 1 for active, 0 for inactive
    reaper.SetToggleCommandState(0, cmdID, isActive and 1 or 0)
    reaper.RefreshToolbar(0) -- Refresh the toolbar to update the icon
end
local function exit()
    reaper.DeleteExtState("articulationMap", "scriptThatIsOpen", true)
    setToolbarState(false)
end

local inDevMappings = {
    --["Position (Legato)"] = true,
    --["Trills Trigger"] = true,
    ["Live Articulation"] = true,
    ["Filter Channel"] = true,
    ["Filter Pitch"] = true,
    ["Notation"] = true,
    --["Undo"] = true,
    --["Redo"] = true,
    --["Filter Velocity"] = true,
    --["Transpose"] = true, -- would need to keep track of notes, to know proper note off
}

seperator = package.config:sub(1,1)  -- path separator: '/' on Unix, '\\' on Windows
scriptPath = debug.getinfo(1, 'S').source:match("@(.*[/\\])")
scriptPathSubfolder = scriptPath .. "Functions" .. seperator  

local functionsFilePath = ""
local functionsFileExtension = ""
local devMode = scriptPath:match("jesperankarfeldt") ~= nil
if devMode then
    local devFilesPath = reaper.GetResourcePath() .. "/Scripts/Saxmand-ReaPack-Private/Articulation Scripts/Functions/"
    package.path = package.path .. ";" .. devFilesPath .. "?.lua"
else
    package.path = package.path .. ";" .. scriptPathSubfolder .. "?.dat"
end

package.path = package.path .. ";" .. scriptPathSubfolder .. "?.lua"
package.path = package.path .. ";" .. scriptPathSubfolder .. "Helpers" .. seperator  .. "?.lua"



if not require("dependencies").main() then return end
json = require("json")
require("pathes")
local export = require("export")
local file_handling = require("file_handling")
local mapping_handling = require("mapping_handling")
local features = require("features")
local dynamic_layers = require("dynamic_layers")
local musicxml = require("musicxml")
local addMap = require("add_script_to_instrument")
local buttons = require("special_buttons")
local midi_note_names = require("midi_note_names")
local articulation_scripts_library = require("articulation_scripts_library")
local json_text = require("json_text")
local modern_ui = require("modern_ui")
local ocr_capture = require('ocr_capture')
track_depending_on_selection = require("track_depending_on_selection")
local docking = require("imgui_docking")
local get_articulation_scripts = require("get_articulation_scripts").get_articulation_scripts


local embed_ui = require("embed_ui")
local columnsToNotUseLanes = mapping_handling.columnsToNotUseLanes()

local undo_redo = require("undo_redo")
local reabank_converter = require("reabank_converter")

-- Load the keyboard tables
--local keyboard_tables = require(scriptPath .."/Functions/Helpers/keyboard_tables")
local keyboard_tables = require("keyboard_tables")
local kt = keyboard_tables.getKeyboardTables()
local keyboardTableXY = kt.xy
local keyboardTableKeys = kt.keys
local keyboardTableKeysOrder = kt.keysOrder 

function deepcopy(orig, copies)
  copies = copies or {}
  if type(orig) ~= 'table' then
    return orig
  elseif copies[orig] then
    return copies[orig]  -- handle circular references
  end

  local copy = {}
  copies[orig] = copy
  for k, v in next, orig, nil do
    copy[deepcopy(k, copies)] = deepcopy(v, copies)
  end
  setmetatable(copy, deepcopy(getmetatable(orig), copies))
  return copy
end

function GenerateSpectrumColors(count, saturation, value)
  local colors = {}
  saturation = saturation or 1
  value = value or 1

  for i = 1, count do
    local hue = (i - 1) / count
    local r, g, b = reaper.ImGui_ColorConvertHSVtoRGB(hue, saturation, value)
    local R = math.floor(r * 255 + 0.5)
    local G = math.floor(g * 255 + 0.5)
    local B = math.floor(b * 255 + 0.5)
    local A = 255
    local color = (R << 24) | (G << 16) | (B << 8) | A
    table.insert(colors, color)
  end

  return colors
end

local colors = GenerateSpectrumColors(10)


function readLicense()
    -- LICENSE
    local license = require("check_license")
    
    local email, code = license.registered_license()

    if email and code then
        --reaper.SetExtState("ArticualtionScripts", "LicenseCode", "reset", false)
        
        if license.verify_code(email, code) then        
            return true
        else
            license.openLicenseWindow(true)
            return false
        end        
    else            
        if not license.check_articulation_script_list() then
            license.openLicenseWindow(true)
            return false
        else
            return true
        end        
    end
end

readLicense()

-- Load pathes
--require(scriptPath .."/Functions/pathes")


default_settings = require("default_settings")

--- SETTINGS STUFF

saveAppSettings = default_settings.saveAppSettings

appSettings = default_settings.getAppSettings()


-------------------------------------------------
------------------ HELPERS ----------------------
-------------------------------------------------
local function batchUpdateAlljsfxInSession()    
    local store = deepcopy({tableInfo = tableInfo, mapName = mapName, instrumentSettings = instrumentSettings, mapping = mapping})
    
    local alreadyUpdated = {}                    
    local trackCount = reaper.CountTracks(0)
    for t = 0, trackCount - 1 do
        local track = reaper.GetTrack(0, t)        
        local fx_index, fx_name = track_depending_on_selection.findArticulationScript(track)
        if fx_index and fx_name and not alreadyUpdated[fx_name] then
            resetCreator()
            if importTable(articulationScriptsPath .. seperator .. fx_name .. ".jsfx") then 
                addMap.updateMapOnInstrumentsWithMap(fx_name) 
                alreadyUpdated[fx_name] = true
            end
        end
    end
    resetCreator()
    tableInfo = store.tableInfo
    mapName = store.mapName
    instrumentSettings = store.instrumentSettings
    mapping = store.mapping
end



local function changeArticulationScriptEmbedUiTextSize(bigger)
    local sameSize
    local trackCount = reaper.CountSelectedTracks(0)
    for t = 0, trackCount - 1 do
        local track = reaper.GetSelectedTrack(0, t)
        local fxAmount = reaper.TrackFX_GetCount(track) 
        for i = 0, fxAmount - 1 do
            local ret, fxName = reaper.TrackFX_GetFXName(track, i)
            if ret and fxName:match("Articulation Script") ~= nil then
                local numParams = reaper.TrackFX_GetNumParams(track, i)
                for p = 0, numParams - 1 do 
                    local ret, paramName = reaper.TrackFX_GetParamName(track, i, p) 
                    if ret and paramName == "Text Size" then
                        local size, sizeMin, sizeMax = reaper.TrackFX_GetParam(track, i, p) 
                        if size then
                            if shift then
                                if not sameSize then sameSize = size end
                                size = sameSize
                            end
                            
                            if bigger then 
                                if size < sizeMax then
                                    reaper.TrackFX_SetParam(track, i, p, size + 1)
                                end
                            else
                                if size > sizeMin then
                                    reaper.TrackFX_SetParam(track, i, p, size - 1)
                                end
                            end
                        end
                    end
                end
            end
        end
    end
end

local function getFirstArticulationMapFX()
    local track = reaper.GetSelectedTrack(0, 0)
    if track then
        fxAmount = reaper.TrackFX_GetCount(track)
        for i = 0, fxAmount - 1 do
            _, fxName = reaper.TrackFX_GetFXName(track, i)
            if fxName:match("Articulation Script") ~= nil then    
                fxFound, articulationMap = reaper.TrackFX_GetNamedConfigParm( track, i, "fx_ident" )
                fxNumber = i
                break
            end
        end
        if fxFound then          
            return effectsPath .. seperator .. articulationMap
        end
    end
end


function getFirstArticulationMapFXJsonLine(returnPath)
    local path = getFirstArticulationMapFX()
    if path then 
        local jsonStr = file_handling.readFileForJsonLine(path)
        if jsonStr then
            if returnPath then 
                return path 
            else
                return jsonStr
            end
        end
    end
    return false 
end



-------------------------------
-------------------------------
-------------------------------
-------------------------------
-------------------------------
-------------------------------
-------------------------------
-------------------------------
-------------------------------
-------------------------------




local noteNameValues = midi_note_names.createMidiNotesMap()
local allNoteValuesMap = midi_note_names.createAllMidiNotesArray()
local allWhiteNoteValuesMap = midi_note_names.createAllWhiteMidiNotesArray()

function createAllBlackMidiNotesArray()
    local notes = {}
    local noteNames = { '-', 'C#', '-', 'D#', '-', '-', 'F#', '-', 'G#', '-', 'A#', '-' }
    counter = 0
    for i = 0, 11 do
        for _, noteName in ipairs(noteNames) do
            if noteName == '-' then
                table.insert(notes, false)
            else
                table.insert(notes, noteName .. (i - 2))
            end
        end
    end
    local limitedNotes = {}
    for i = 1, 128 do limitedNotes[i - 1] = notes[i] end
    return limitedNotes
end
local allBlackNoteValuesMap = createAllBlackMidiNotesArray()

function getArrayOfSubarray(origArray, arrayName)
    local newArray = {}
    for _, ar in ipairs(origArray) do
        table.insert(newArray, ar[arrayName]) 
    end
    return newArray
end


function getLargestDelay(specificFilePath)
    jsonString = file_handling.readFileForJsonLine(specificFilePath)
    if jsonString then
        luaTable = json.decodeFromJson(jsonString)

    end
end


function importTable(specificFilePath)
    if not specificFilePath then
        retval, filePath = reaper.GetUserFileNameForRead( articulationScriptsPath .. seperator, "Select an jsfx Articulation Script", "")
    else
        retval = true
        filePath = specificFilePath
    end
    if retval then
        file = io.open(filePath)
        if not file then
            print("Error: Unable to read file " .. filename)
            return nil
        end
        local jsonString = file_handling.readFileForJsonLine(filePath)
        
        if jsonString then
            -- we add an undo point.
            undo_redo.commit({tableInfo, mapping})
            if not file_handling.importJsonString(jsonString) then
                -- in case we could not import the json, we remove the undo point.
                undo_redo.undo()
            else
                json_text.clearForKeyswitchInfo(tableInfo)
                return true
            end
        end
        -- modifierSettings,mappingType,mapping.CC, mapping.NoteH, mapping.NoteM, tableInfo, #tableInfo, mapName = unpickle(fileText)
    end
end



function openArticulationFolder() 
    file_handling.openFolderInExplorer(articulationScriptsPath) 
end


function importOCR()
    local row = selectedArticulationsCountKeys and (#selectedArticulationsCountKeys > 1 and selectedArticulationsCountKeys[#selectedArticulationsCountKeys] + 1 or (focusedRow and focusedRow or 1)) or 1
    local lines = ocr_capture.main()
    if #lines > 0 then 
        selectedArticulations = {}
        selectedArticulationsCountKeys = {}
        for i, name in ipairs(lines) do                                 
            local useRow = row + i - 1
            local focusedColumnName = focusedColumn and mappingType[focusedColumn] or "Title"
            if focusedColumnName then
                if not tableInfo[useRow] then tableInfo[useRow] = {} end                        
                tableInfo[useRow][focusedColumnName] = name     
                
                selectedArticulations[useRow] = true
                table.insert(selectedArticulationsCountKeys, useRow)
                focusedRow = useRow
            end            
        end        
    end
end


function start_importOCR()
    if first_ocr_run < 2 then 
        first_ocr_run = first_ocr_run + 1
    else
        run_ocr = false
        importOCR()
    end
end

-- FROM CLIPBOARD
function importArticulationSet(onlyJson, openJson)
    function splitString(inputstr, sep)
        sep = sep or "%s"
    
        local t = {}
        local pattern = "%s*([^" .. sep .. "]+)%s*"
    
        for str in inputstr:gmatch(pattern) do
            t[#t+1] = str
        end
    
        return t
    end
    

    clipboard = openJson and openJson or reaper.CF_GetClipboard()
    if clipboard then
        if clipboard:match("//json") ~= nil then 
            local jsonString = clipboard:gsub("//json:", "") 
            -- we add an undo point.
            undo_redo.commit({tableInfo, mapping})
            if not file_handling.importJsonString(jsonString) then
                -- in case we could not import the json, we remove the undo point.
                undo_redo.undo()
            end
        elseif focusedColumn and not onlyJson then
            local row = focusedRow and focusedRow or 0
            for line in string.gmatch(clipboard, "([^\n]*)\n?") do
                if line ~= "" then -- To avoid adding empty strings if the string ends with a newline
                    parts = splitString(line, line:match("\t") ~= nil and "\t" or ";")
                    
                    for i, name in ipairs(parts) do
                        columnToInsertTo = focusedColumn + i - 1
                        focusedColumnName = mappingType[columnToInsertTo]
                        if focusedColumnName then
                            if mapping_handling.getNoteNumber(focusedColumnName) then
                                nameNumber = tonumber(name)
                                if not nameNumber then
                                    nameNumber = tonumber(noteNameValues[name])
                                end
                                name = nameNumber
                            end
                            if not tableInfo[row] then tableInfo[row] = {} end
                            
                            tableInfo[row][focusedColumnName] = name
                            
                        end
                    end
                    -- reaper.ShowConsoleMsg()
                    row = row + 1
                    --if #tableInfo < lineCount then
                        --#tableInfo = inputLine
                    --end
                end
            end
        end
    end
end

-- TO CLIPBOARD (Google Sheets / TSV format)
-- includeHeaders: prepend a header row with column names
-- onlySelected:   export only selected rows; falls back to all rows if nothing is selected
function exportArticulationSetToClipboard(includeHeaders, onlySelected)
    local lines = {}

    if includeHeaders then
        local header = {}
        for _, col in ipairs(mappingType) do
            table.insert(header, tostring(col))
        end
        table.insert(lines, table.concat(header, "\t"))
    end

    local hasSelection = selectedArticulationsCountKeys and #selectedArticulationsCountKeys > 0
    local rowIndices
    if onlySelected and hasSelection then
        rowIndices = selectedArticulationsCountKeys
    else
        rowIndices = {}
        for i = 1, #tableInfo do table.insert(rowIndices, i) end
    end

    for _, rowIdx in ipairs(rowIndices) do
        local rowData = tableInfo[rowIdx] or {}
        local cols = {}
        for _, col in ipairs(mappingType) do
            local val = rowData[col]
            table.insert(cols, val ~= nil and tostring(val) or "")
        end
        table.insert(lines, table.concat(cols, "\t"))
    end

    reaper.CF_SetClipboard(table.concat(lines, "\n"))
end

function deleteRowsStart()
    reaper.ImGui_SetKeyboardFocusHere(ctx, 0)
    deleteRowsAction = 1
end

function moveRowStart(direction) --if reaper.ImGui_IsAnyItemFocused(ctx) then
    if not moveRowsAction then 
        reaper.ImGui_SetKeyboardFocusHere(ctx, 0)
        moveRowsAction = 1
        moveRowsDirection = direction
    end
end

function deleteRows()
    if selectedArticulationsCountKeys and #selectedArticulationsCountKeys > 0 then  
        undo_redo.commit({tableInfo, mapping})
        for i = #selectedArticulationsCountKeys, 1, -1 do
            local rowKey = selectedArticulationsCountKeys[i]
            table.remove(tableInfo, rowKey) 
        end
    end 
end

function makeArticulationALaneOrNot()
    if selectedArticulationsCountKeys and #selectedArticulationsCountKeys > 0 then  
        undo_redo.commit({tableInfo, mapping})
        for i = #selectedArticulationsCountKeys, 1, -1 do
            local rowKey = selectedArticulationsCountKeys[i]
            if tableInfo[rowKey].isLane then
                tableInfo[rowKey].isLane = nil
            else
                tableInfo[rowKey].isLane = true
            end
        end
    end 
end

function duplicateRows() 
    if (selectedArticulationsCountKeys and #selectedArticulationsCountKeys > 0) then  
        undo_redo.commit({tableInfo, mapping})
        local rowsToDuplicate = {}
        for i, row in ipairs(selectedArticulationsCountKeys) do
            rowsToDuplicate[i] = {}
            for k, v in pairs(tableInfo[row]) do
                rowsToDuplicate[i][k] = v
            end
        end
        
        local newSelectedArticulationsCountKeys = {}
        local newSelectedArticulations = {}
        if #selectedArticulationsCountKeys > 0 then 
            for i = #selectedArticulationsCountKeys, 1, -1 do
                local rowKey = selectedArticulationsCountKeys[i]
                table.insert(tableInfo, rowKey + 1, rowsToDuplicate[selectedArticulations[rowKey]]) 
                newSelectedArticulations[rowKey + i] = i
                newSelectedArticulationsCountKeys[i] = rowKey + i
            end
        end
        selectedArticulations = newSelectedArticulations
        selectedArticulationsCountKeys = newSelectedArticulationsCountKeys
        focusNextRow = true
        setFocusOnNewMapping = true
    end
end


function addArticulation(multi)
    undo_redo.commit({tableInfo, mapping})
    local insertRowFromSelection = (selectedArticulationsCountKeys and #selectedArticulationsCountKeys > 0)
    local insertRow =  (insertRowFromSelection and selectedArticulationsCountKeys[#selectedArticulationsCountKeys] + 1 and (tableInfo and selectedArticulationsCountKeys[#selectedArticulationsCountKeys]) <= #tableInfo) and selectedArticulationsCountKeys[#selectedArticulationsCountKeys] + 1 or #tableInfo + 1
    
    if not multi then
        table.insert(tableInfo, insertRow, {})
    else
        for i = 1, multi do
            table.insert(tableInfo, insertRow, {}) 
        end
    end
    
    if not insertRowFromSelection then 
        selectNewArt = true  -- fix to not select last only
    else
        focusNextRow = true
    end
    
    --selectedArticulations = {}
    --lastSelectedRow = nil 
    --updateItemFocus(insertRow, focusedColumn, 0, 0)
    addNewArticulation = true
end


function addLane()
    undo_redo.commit({tableInfo, mapping})
    local insertRow = (selectedArticulationsCountKeys and #selectedArticulationsCountKeys > 0) and selectedArticulationsCountKeys[#selectedArticulationsCountKeys] + 1 or #tableInfo + 1
    table.insert(tableInfo, insertRow, {["isLane"] = true}) 
    selectSpecificArt = insertRow
    selectNewArt = true -- fix to not select last only
    addNewArticulation = true
end



function deleteColumn()
    reaper.ShowConsoleMsg("NOT YET IMPLEMENTED\n")
end

function moveRows(up)
    local firstRow = firstSelectedArticulation
    local lastRow = firstSelectedArticulation
    local direction
    if firstRow then
        -- Extract keys
        local keys = {}
        for k in pairs(selectedArticulations) do table.insert(keys, k) end
        -- Sort keys
        table.sort(keys)
    
        if up then
            direction = -1
        else
            direction = 1
        end
        
        if (up and firstRow > 1) or (not up and lastRow < #tableInfo) then
            if not up then
                local reversedTable = {}
                for i = #keys, 1, -1 do
                    table.insert(reversedTable, keys[i])
                end
                keys = reversedTable
            end
            selectedArticulations = {}
            for i, rowKey in ipairs(keys) do
                rowKeyToMove = tonumber(rowKey)
                --for _, map in pairs(mappingType) do
                    --if tableInfo[map][rowKeyToMove] then
                        local tempMappingInfo = tableInfo[rowKeyToMove + direction]
                        tableInfo[rowKeyToMove + direction] = tableInfo[rowKeyToMove]
                        tableInfo[rowKeyToMove] = tempMappingInfo
                    --end
                --end
                selectedArticulations[rowKeyToMove + direction] = i
            end
    
            setFocus = (firstRow + direction - 1) * columnAmount + focusedColumn - 1
            if setFocus < 1 then
                setFocus = 1
                adjust = -1
            end
            moveRow = true
        end
    end

end
-----------------------------------------------------------------
-- RUN
-- ---
contextName = "Articulation_Scripts"
focusedWindow = reaper.JS_Window_GetFocus()
ctx = reaper.ImGui_CreateContext(contextName)
-- font = reaper.ImGui_CreateFont('Arial', 30, reaper.ImGui_FontFlags_Bold())
font = reaper.ImGui_CreateFont('Arial', 16)
reaper.ImGui_Attach(ctx, font)
font30 = reaper.ImGui_CreateFont('Arial', 30)
reaper.ImGui_Attach(ctx, font30)
reaper.ImGui_SetConfigVar(ctx, reaper.ImGui_ConfigVar_KeyRepeatDelay(), 0.5)
reaper.ImGui_SetConfigVar(ctx, reaper.ImGui_ConfigFlags_NavEnableKeyboard(), 0)
--reaper.ImGui_SetConfigVar(ctx, reaper.ImGui_ConfigVar_KeyRepeatRate(), 0.2)

--reaper.ImGui_SetConfigVar(ctx,reaper.ImGui_ConfigVar_MacOSXBehaviors(),0)


function resetCreator()
    --#tableInfo = 0
    mapName = nil
    mapping = {}
    selectedArticulations = {}  
    modifierSettings = default_settings.column_modifiers
    mappingType = {}
    tableInfo = {}
    instrumentSettings = default_settings.getSettings("InstrumentSettings") 
    mapName = nil
end
resetCreator()

waitTimeBeforeRetrigger = 0.2
--[[
tableInfo["Title"] = {}
tableInfo["Group"] = {}
tableInfo["Velocity"] = {}
tableInfo["VelocityType"] = {}
tableInfo["Channel"] = {}
tableInfo["Delay"] = {}
tableInfo["Layer"] = {}
tableInfo["Legato"] = {}
tableInfo["Transpose"] = {}
tableInfo["KT"] = {}
]]
loading = true

-- APP SETTINGS
showToolTip = true
autoFitWindow = true



colorTransparent = reaper.ImGui_ColorConvertDouble4ToU32(0,0,0,0)
colorBlack = reaper.ImGui_ColorConvertDouble4ToU32(0.0,0,0,1)
colorDarkGrey = reaper.ImGui_ColorConvertDouble4ToU32(0.2,0.2,0.2,1)
colorGrey = theme.text_dim -- reaper.ImGui_ColorConvertDouble4ToU32(0.4,0.4,0.4,1)
colorLightGrey = reaper.ImGui_ColorConvertDouble4ToU32(0.6,0.6,0.6,1)
-- The bar behind the row the mouse is in. Lighter than colorDarkGrey, which at 0.2 is too
-- near the row behind it to read as anything.
colorRowHighlight = reaper.ImGui_ColorConvertDouble4ToU32(0.34,0.34,0.34,1)
colorWhite = reaper.ImGui_ColorConvertDouble4ToU32(1, 1, 1,1)
colorBlue = reaper.ImGui_ColorConvertDouble4ToU32(0.2, 0.2, 1,1)
colorRed = reaper.ImGui_ColorConvertDouble4ToU32(1, 0.2, 0.2,1)
colorAlmostWhite = reaper.ImGui_ColorConvertDouble4ToU32(0.8, 0.8, 0.8,1)

colorTabSelected = reaper.ImGui_ColorConvertDouble4ToU32(0.3,0.1,0.4,1)
colorTabHovered = reaper.ImGui_ColorConvertDouble4ToU32(0.4,0.2,0.6,1)
colorTab = reaper.ImGui_ColorConvertDouble4ToU32(0.3,0.1,0.4,0.6)
--[[
mapping.CC[4] = {}
modifierSettings.CC4 = "Same"
modifierSettings.CC4Increment = 1
tableInfo["CC4"] = {}
kts = {"1","2","q","w"}
for i = 1, 4 do 
  tableInfo["CC4"][i] = 20 + i*20
  tableInfo["Title"][i] = "Hej " .. i 
  tableInfo["Group"][i] = "Short"
  tableInfo["KT"][i] = kts[i]
end
]]

-- local number = 7
-- aasqrt_value = math.sqrt(number)
function redCross(id, size)
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), colorTransparent)
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), 0xFF0000FF)
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonHovered(), 0x880000FF)
    reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_FrameRounding(),math.ceil(size/20 * 6))
    local buttonValue = reaper.ImGui_Button(ctx, "##" .. id, size, size) 
    
    local posX, posY = reaper.ImGui_GetItemRectMin(ctx)
    local sizeW, sizeH = reaper.ImGui_GetItemRectSize(ctx)
    local marg = math.ceil(size/20 * 5)
    local x1 = posX + marg
    local x2 = posX + sizeW - marg
    local y1 = posY + marg
    local y2 = posY + sizeH - marg
    
    local lineThickness = math.ceil(size/20)
    reaper.ImGui_DrawList_AddLine(draw_list, x1 , y1, x2, y2, 0xFF0000FF, lineThickness)
    reaper.ImGui_DrawList_AddLine(draw_list, x1 , y2, x2, y1, 0xFF0000FF, lineThickness)
    
    
    reaper.ImGui_PopStyleColor(ctx, 3)
    reaper.ImGui_PopStyleVar(ctx)
    return buttonValue
end

function expandIcon(id, size, enabled)
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), enabled and 0x444444FF or colorTransparent)
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), 0x666666FF)
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonHovered(), 0x444444FF)
    reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_FrameRounding(),math.ceil(size/20 * 6))
    
    local buttonValue = reaper.ImGui_Button(ctx, "##" .. id, size, size) 
    local posX, posY = reaper.ImGui_GetItemRectMin(ctx)
    local sizeW, sizeH = reaper.ImGui_GetItemRectSize(ctx)
    
    local marg = math.ceil(size/20 * 3)
    local x1 = posX + marg
    local x2 = posX + sizeW -marg
    local x3 = x1 + marg
    local x4 = x2 - marg
    local y1 = posY + sizeH / 2
    local y2 = posY + sizeH / 2 - marg
    local y3 = posY + sizeH / 2 + marg
    local lineThickness = math.ceil(size/20)
    reaper.ImGui_DrawList_AddLine(draw_list, x1 , y1, x2, y1, colorLightGrey, lineThickness)
    reaper.ImGui_DrawList_AddLine(draw_list, x1 , y1, x3, y2, colorLightGrey, lineThickness)
    reaper.ImGui_DrawList_AddLine(draw_list, x1 , y1, x3, y3, colorLightGrey, lineThickness)
    reaper.ImGui_DrawList_AddLine(draw_list, x2 , y1, x4, y2, colorLightGrey, lineThickness)
    reaper.ImGui_DrawList_AddLine(draw_list, x2 , y1, x4, y3, colorLightGrey, lineThickness)
    
    
    reaper.ImGui_PopStyleColor(ctx, 3)
    reaper.ImGui_PopStyleVar(ctx)
    return buttonValue
end

function setToolTipFunc(text, color)
    if showToolTip and text then  
        reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(),color and color or colorWhite) 
        reaper.ImGui_SetItemTooltip(ctx, text) 
        reaper.ImGui_PopStyleColor(ctx)
    end
end

function createActionButton(data)  
    if data.sameLine then reaper.ImGui_SameLine(ctx) end
    local keyTrigger = nil
    if #data.key > 1 then
        keys = {["up"] = reaper.ImGui_Key_UpArrow(), ["down"] = reaper.ImGui_Key_DownArrow(), ["delete"] = reaper.ImGui_Key_Delete()}
        keyTrigger = keys[data.key]
    else
        keyTrigger = _G["reaper"]["ImGui_Key_" .. data.key]()
    end
    
    if reaper.ImGui_Button(ctx, data.name) or ((not data.ctrl or data.ctrl == ctrl) and (not data.shift or data.shift == shift) and (not data.alt or data.alt == alt) and (not data.cmd or data.cmd == cmd) and reaper.ImGui_IsKeyReleased(ctx, keyTrigger)) then  
        data.func()
    end
    
    setToolTipFunc(data.tip)
    reaper.ImGui_SameLine(ctx)
    local shortcut = (data.ctrl and "ctrl+" or "") .. (data.shift and "shift+" or "") .. (data.alt and "alt+" or "") .. (data.cmd and "cmd+" or "") .. string.lower(data.key)
    reaper.ImGui_TextColored(ctx, 0x777777FF, "(".. shortcut .. ")")
    setToolTipFunc(data.tip)
    
end

        
----------------------------------------------------------------------
----------------------------------------------------------------------
----------------------------------------------------------------------
----------------------------------------------------------------------
function multipleSelectionOptionsInfo(title, modifierNames, modifierKeys, modifierInfo, compact)
    reaper.ImGui_TextColored(ctx, 0x777777FF, "Options for " .. title .. ":")
    --if not modifierSettings[title] then
    --    modifierSettings[title] = modifierNames[1]
    --end
    for i, name in ipairs(modifierNames) do
        --isSelected = modifierSettings[title] == name
        --if not isSelected then
            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), colorTransparent)
            -- reaper.ImGui_PushStyleColor(ctx,reaper.ImGui_Col_Text(),0xFF0000FF)
        --end
        local btnName = modifierKeys and modifierKeys[i] .. " = " .. name or name
        if reaper.ImGui_Button(ctx, btnName) then
            modifierSettings[title] = name
            changeValue = true
        end
        if modifierInfo then 
            setToolTipFunc(modifierInfo[i])
        end

        --if not isSelected then
            reaper.ImGui_PopStyleColor(ctx, 1)
        --end
        
        if changeValue then
            --reaper.ImGui_SetKeyboardFocusHere(ctx, 0)
            for rowKey, counter in pairs(selectedArticulations) do
                tableInfo[rowKey][mappingType[focusedColumn]] = name
            end 
            changeValue = false 
        end 
        
        if i < #modifierNames and i ~= 24 then 
            if compact then
                reaper.ImGui_SameLine(ctx) 
                local posX = reaper.ImGui_GetCursorPosX(ctx) - 8--16
                reaper.ImGui_SameLine(ctx, posX) 
            else
                reaper.ImGui_SameLine(ctx) 
            end
        end
    end
end

function uniqueNumberOption(title, compact)
    reaper.ImGui_TextColored(ctx, 0x777777FF, "Options for " .. title .. ":")
    reaper.ImGui_TextColored(ctx, 0x777777FF, "Use any number")

    --[[ 
    local max = 40
    for i = 1, max do
        --isSelected = modifierSettings[title] == name
        --if not isSelected then
            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), colorTransparent)
            -- reaper.ImGui_PushStyleColor(ctx,reaper.ImGui_Col_Text(),0xFF0000FF)
        --end
        local btnName = i
        if reaper.ImGui_Button(ctx, btnName) then
            changeValue = true
        end

        --if not isSelected then
            reaper.ImGui_PopStyleColor(ctx, 1)
        --end
        
        if changeValue then
            setUniqueNumberTrigger(columnName, i)      
        end 
        
        local w = reaper.ImGui_CalcTextSize(ctx, tostring(i), 0, 0)
        reaper.ImGui_SameLine(ctx) 
        local posX = reaper.ImGui_GetCursorPosX(ctx) - 4
        if posX + w + 20 > windowW then 
            reaper.ImGui_NewLine(ctx)
        else
            reaper.ImGui_SameLine(ctx, posX)         
        end
    end ]]
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), colorTransparent)
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonActive(), colorTransparent)
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonHovered(), colorTransparent)
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), colorTransparent)
    reaper.ImGui_SameLine(ctx)     
    reaper.ImGui_Button(ctx,"dummy1")
    reaper.ImGui_Button(ctx,"dummy2")
    reaper.ImGui_PopStyleColor(ctx, 4)
end

function multipleSelectionOptionsDropDown(title, array)
    reaper.ImGui_TextColored(ctx, 0x777777FF, "Options for " .. title .. ":")
    --if not modifierSettings[title] then
    --    modifierSettings[title] = modifierNames[1]
    --end
    
    local comboText = "\0"
    local selected = 0
    for i, ar in ipairs(array) do
        comboText = comboText .. ar.name.. "\0"
        if tableInfo[focusedRow] and tableInfo[focusedRow][mappingType[focusedColumn]] == ar.name then
            selected = i
        end
    end
    while not tableInfo[focusedRow] do
        focusedRow = focusedRow - 1
    end
    
    reaper.ImGui_SetNextItemWidth(ctx, 200)
    if tableInfo[focusedRow] then 
        if reaper.ImGui_BeginCombo(ctx, "Articulations", tableInfo[focusedRow][mappingType[focusedColumn]]) then --, reaper.ImGui_ComboFlags_WidthFitPreview()) then 
        --ret, val = reaper.ImGui_Combo(ctx, "Articulations", selected, comboText, reaper.ImGui_ComboFlags_WidthFitPreview())
            
            for i, ar in ipairs(array) do
                local isSelected = ar.name == tableInfo[focusedRow][mappingType[focusedColumn]]
                local ret = reaper.ImGui_Selectable(ctx, ar.name, isSelected)
                if ret then
                    tableInfo[focusedRow][mappingType[focusedColumn]] = ar.name
                    for row, val in pairs(tableInfo) do
                        if row ~= focusedRow and tableInfo[row][mappingType[focusedColumn]] == ar.name then
                            tableInfo[row][mappingType[focusedColumn]] = nil
                        end
                    end
                end
            end
            reaper.ImGui_EndCombo(ctx)
        end
    end
end



function multipleSelectionOptions(title, modifierNames)
    --reaper.ImGui_SetCursorPosX(ctx, 200)
    if title:match("Note") ~= nil then
        shownTitle = "Note"
    elseif title:match("CC") ~= nil then
        shownTitle = "Controller"
    else
        shownTitle = title
    end
    reaper.ImGui_TextColored(ctx, 0x777777FF, "Fill in options for " .. shownTitle .. ":")
    if not modifierSettings[title] then
        modifierSettings[title] = modifierNames[1]
    end
    for i, name in ipairs(modifierNames) do
        isSelected = modifierSettings[title] == name
        if not isSelected then
            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), colorTransparent)
            -- reaper.ImGui_PushStyleColor(ctx,reaper.ImGui_Col_Text(),0xFF0000FF)
        end
        if not modifierSettings[title .. "Increment"] then
            modifierSettings[title .. "Increment"] = 1
        end
        if cmd and
            reaper.ImGui_IsKeyReleased(ctx, _G["reaper"]["ImGui_Key_" .. i]()) then
            modifierSettings[title] = name
            if isSelected and name == "Increment" then
                popup = name
                modifierSettingsPopupName = title .. name
                modifierSettingsPopupMin = 1
                modifierSettingsPopupMax = 127
            end
        end
        if name == "Increment" then
            isPositive = modifierSettings[title .. name] >= 0
            extendedName = isPositive and "+" or ""
            if reaper.ImGui_Button(ctx, name .. ": " .. extendedName .. modifierSettings[title .. name]) then
                if isSelected then
                    popup = name
                    modifierSettingsPopupName = title .. name
                    modifierSettingsPopupMin = 1
                    modifierSettingsPopupMax = 127
                else
                    modifierSettings[title] = name
                end
            end
        else
            if reaper.ImGui_Button(ctx, name) then
                modifierSettings[title] = name
            end
        end

        if not isSelected then
            reaper.ImGui_PopStyleColor(ctx, 1)
        end

        reaper.ImGui_SameLine(ctx)
        reaper.ImGui_TextColored(ctx, 0x777777FF, "(cmd+" .. i .. ")")
        
        
        if i ~= 3 and i < #modifierNames then reaper.ImGui_SameLine(ctx) end
    end
end

function multipleSelectionVelocity(title, modifierNames, defaultType)
    reaper.ImGui_TextColored(ctx, 0x777777FF, "Options for " .. title)

    if not firstSelectedArticulation then
        firstSelectedArticulation = focusedRow
    end
    
    if not tableInfo[firstSelectedArticulation][title .. "Type"] then
        tableInfo[firstSelectedArticulation][title .. "Type"] = defaultType and defaultType or modifierNames[1]
    end
    for i, name in ipairs(modifierNames) do
    
        isSelected = tableInfo[firstSelectedArticulation][title .. "Type"] == name
        if not isSelected then
            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), colorTransparent)
            -- reaper.ImGui_PushStyleColor(ctx,reaper.ImGui_Col_Text(),0xFF0000FF)
        end

        if cmd and
            reaper.ImGui_IsKeyReleased(ctx, _G["reaper"]["ImGui_Key_" .. i]()) then
            for rowKey, counter in pairs(selectedArticulations) do
                tableInfo[rowKey][title .. "Type"] = name
            end
        end

        if reaper.ImGui_Button(ctx, name) then
            for rowKey, counter in pairs(selectedArticulations) do
                tableInfo[rowKey][title .. "Type"] = name
            end
        end

        if not isSelected then
            reaper.ImGui_PopStyleColor(ctx, 1)
        end

        reaper.ImGui_SameLine(ctx)
        reaper.ImGui_TextColored(ctx, 0x777777FF, "(cmd+" .. i .. ")")
        
        
        if i % 3 ~= 0 and i < #modifierNames then reaper.ImGui_SameLine(ctx) end
    end
end

-------------------------------------------------------------------------------------------
-------------------------------------------------------------------------------------------
-------------------------------------------------------------------------------------------

local keyNameTranslation = {
["up"] = reaper.ImGui_Key_UpArrow(), 
["down"] = reaper.ImGui_Key_DownArrow(), 
["delete"] = reaper.ImGui_Key_Delete(),
["minus"] = reaper.ImGui_Key_Minus(),
["keypadMinus"] = reaper.ImGui_Key_KeypadSubtract(),
["plus"] = reaper.ImGui_Key_KeypadAdd(),
}

-- How much room the row of buttons along the bottom of the window needs.
--
-- It used to be two rows and the figure was written out at each of the five places that
-- leave space for it. It is one row now, so the row sits at the bottom and the tables have
-- the rest -- and everything that reserves space asks here, or they drift apart again.
--
-- Measured from the frame height rather than the font size, so it follows the style.
-- The room kept beside the Layer field, for the colour box drawn there.
--
-- The box is 16 wide with a little air after it, and the cell pads both sides of whatever
-- is in it, so the field has to stop short of all of that: a field given the whole column
-- puts the box past the column's right edge.
function layerSwatchSpace()
    local cellPadX = reaper.ImGui_GetStyleVar(ctx, reaper.ImGui_StyleVar_CellPadding())
    return 20 + math.ceil((cellPadX or 4) * 2)
end

function bottomRowSpace()
    return math.ceil(reaper.ImGui_GetFrameHeight(ctx)) + 10
end

-- What the columns that size themselves to their contents are holding right now.
--
-- The Layer column shows a layer's name rather than its number, so it has to be wide
-- enough for the longest name in the map; UI Text is free text and does the same. Every
-- other column keeps the fixed width it has always had, and so do these two whenever
-- nothing in them is longer than that.
function longestColumnValues()
    local layerNames = {}
    for _, info in pairs(layerInfo or {}) do
        if type(info) == "table" and type(info.name) == "string" and info.name ~= "" then
            layerNames[#layerNames + 1] = info.name
        end
    end
    local uiTexts = {}
    for row = 1, #(tableInfo or {}) do
        local text = tableInfo[row] and tableInfo[row].UIText
        if type(text) == "string" and text ~= "" then
            uiTexts[#uiTexts + 1] = text
        end
    end
    return { Layer = layerNames, UIText = uiTexts }
end

function createMappingButton(data, dontCreateButtons)   
    local disable = (not devMode and inDevMappings[data.name]) or data.disabled
    if disable then 
        reaper.ImGui_BeginDisabled(ctx) 
    end
    
    if disable and inDevMappings[data.name] then
        data.tip = "IN DEVELOPEMENT: " .. data.tip
    end
     
    if disable and data.disabledText then
        data.tip = data.disabledText
    end
    
    if refocusActionData and refocusActionData.name == data.name then  
        refocusActionData.func()
        refocusActionData = false
    end
    
    if not data.hide then
        if data.sameLine and not dontCreateButtons then reaper.ImGui_SameLine(ctx) end
        local triggerName = data.triggerName and data.triggerName or data.name:gsub("%s", "")
        
        local keyTrigger = nil 
        if not data.key or data.key == "" or data.noKeyTrigger then
            keyTrigger = false
        elseif #data.key > 1 then 
            keyTrigger = keyNameTranslation[data.key]
        else
            keyTrigger = _G["reaper"]["ImGui_Key_" .. data.key]()
        end
        
        if keyTrigger and not reaper.ImGui_IsKeyReleased(ctx, keyTrigger) and data.key2 then
            local keyTrigger2 = nil
            if #data.key2 > 1 then 
                keyTrigger2 =  keyNameTranslation[data.key2]
            else
                keyTrigger = _G["reaper"]["ImGui_Key_" .. data.ke2]()
            end
            if keyTrigger2 then
                keyTrigger = keyTrigger2
            end
        end
        
        
        local keyTriggerTrigger = not disable and keyTrigger and reaper.ImGui_IsKeyPressed(ctx, keyTrigger, false) -- (data.quickKeyTrigger and reaper.ImGui_IsKeyPressed(ctx, keyTrigger) or reaper.ImGui_IsKeyReleased(ctx, keyTrigger)) or nil
        
        local doTrigger
        if data.func then
            if not dontCreateButtons then 
                if reaper.ImGui_Button(ctx, data.name) then 
                    doTrigger = true
                end
            end
            if (keyTrigger and (not data.ctrl and not ctrl or data.ctrl == ctrl) and (not data.shift and not shift or data.shift == shift) and (not data.alt and not alt or data.alt == alt) and (not data.cmd and not cmd or data.cmd == cmd) and keyTriggerTrigger) then 
                doTrigger = true
            end
            if doTrigger then 
                if data.refocus then 
                    reaper.ImGui_SetKeyboardFocusHere(ctx)
                    refocusActionData = data 
                    refocusButtonFirst = true
                else
                    data.func()
                end
            end
        --elseif data.buttonType == "articulation" then
        --    if reaper.ImGui_Button(ctx, data.name) or ((not data.ctrl and not ctrl or data.ctrl == ctrl) and (not data.shift and not shift or data.shift == shift) and (not data.alt and not alt or data.alt == alt) and (not data.cmd and not cmd or data.cmd == cmd) and keyTriggerTrigger) then 
        --        selectNewArt = true 
        --       #tableInfo = #tableInfo + 1
        --    end
        elseif data.buttonType == "popup" then
            if not dontCreateButtons then 
                if reaper.ImGui_Button(ctx, data.name) then                     
                    doTrigger = true                    
                end
            end
            if ((not data.ctrl and not ctrl or data.ctrl == ctrl) and (not data.shift and not shift or data.shift == shift) and (not data.alt and not alt or data.alt == alt) and (not data.cmd and not cmd or data.cmd == cmd) and keyTriggerTrigger) then 
                doTrigger = true                    
            end
            if doTrigger then 
                popup = triggerName
            end
        elseif data.buttonType == "multi" then
            if not dontCreateButtons then 
                if reaper.ImGui_Button(ctx, data.name) then 
                    doTrigger = true                    
                end
            end
            if ((not data.ctrl and not ctrl or data.ctrl == ctrl) and (not data.shift and not shift or data.shift == shift) and (not data.alt and not alt or data.alt == alt) and (not data.cmd and not cmd or data.cmd == cmd) and keyTriggerTrigger) then 
                doTrigger = true
            end
            if doTrigger then 
                if triggerName == "Note realtime" then
                    table.insert(instrumentSettings.realtimeTrigger, {"Note", "", "", ""})
                elseif triggerName == "Channel realtime" then 
                    table.insert(instrumentSettings.realtimeTrigger, {"Channel", nil, "", ""})
                elseif triggerName == "Velocity realtime" then 
                    table.insert(instrumentSettings.realtimeTrigger, {"Velocity", nil, "", ""})
                elseif triggerName == "Note" then
                    local nextNoteNumber = 1
                    for k, v in pairs(mapping) do
                        local noteNumber = mapping_handling.getNoteNumber(k)
                        if noteNumber then
                            if  noteNumber >= nextNoteNumber then
                                nextNoteNumber = noteNumber + 1
                            end
                        end
                    end
                    mapping[triggerName .. nextNoteNumber] = true
                    setFocusOnNewMapping = triggerName .. nextNoteNumber
                    modifierSettings[setFocusOnNewMapping] = "Same"
                    tableInfo[setFocusOnNewMapping] = {}
                else
                    table.insert(mapping[triggerName], #mapping[triggerName] + 1)
                    setFocusOnNewMapping = triggerName .. #mapping[triggerName]
                    modifierSettings[setFocusOnNewMapping] = "Same"
                    tableInfo[setFocusOnNewMapping] = {}
                end
            end
        else
            if not mapping[triggerName] then
                if not dontCreateButtons then 
                    if reaper.ImGui_Button(ctx, data.name) then
                        doTrigger = true
                    end
                end
                if ((not data.ctrl and not ctrl or data.ctrl == ctrl) and (not data.shift and not shift or data.shift == shift) and (not data.alt and not alt or data.alt == alt) and (not data.cmd and not cmd or data.cmd == cmd) and keyTriggerTrigger) then 
                    doTrigger = true
                end
                if doTrigger then 
                    mapping[triggerName] = true
                    setFocusOnNewMapping = data.focusName and data.focusName or data.name
                end
            else
                if not dontCreateButtons then 
                    if redCross(triggerName .. "Remove", 20) then
                        undo_redo.commit({tableInfo, mapping})
                        mapping[triggerName] = nil
                    end 
                    setToolTipFunc("Remove " .. data.name .. " from mapping")
                    reaper.ImGui_SameLine(ctx, 20)
                    reaper.ImGui_Text(ctx, data.name)
                end
            end  
        end
        if not dontCreateButtons then 
            setToolTipFunc(data.tip)    
        end
        
        if keyTrigger and not data.doNotshowShortCut and not dontCreateButtons then
            reaper.ImGui_SameLine(ctx)  
            local shortcut = (data.ctrl and "ctrl+" or "") .. (data.shift and "shift+" or "") .. (data.alt and "alt+" or "") .. (data.cmd and "cmd+" or "") .. string.lower(data.key)  
            reaper.ImGui_TextColored(ctx, 0x777777FF, "(".. shortcut .. ")")
            setToolTipFunc(data.tip) 
        end
    end 
    if disable then 
        reaper.ImGui_EndDisabled(ctx)
    end
end

local firstLoop = true
--local shift, cmd, ctrl, alt


function checkShortCut(shortcut_key, isCmd, isShift, isCtrl, isAlt)
    
    if (isCmd == nil or isCmd == cmd) and (isShift == nil or isShift == shift) and (isCtrl == nil or isCtrl == ctrl) and (isAlt == nil or isAlt == alt) then  
        --if reaper.ImGui_IsKeyReleased(ctx, reaper["ImGui_Key_" .. shortcut_key]()) then
        if reaper.ImGui_IsKeyPressed(ctx, reaper["ImGui_Key_" .. shortcut_key](), false) then
        
            return true
        end 
    end
end

function editFirstSelected(firstArticulationScriptOnFirstSelectedTrack)
    if firstArticulationScriptOnFirstSelectedTrack then
        if #tableInfo > 0 then   
            popupOkCancelTitle = 'Edit other articulation script?'
            popupOkCancelDescription = 'Edit articulation script from first selected track?\n\nAll non-saved settings will be lost!!'
            popupOkCancelFunc = importTable
            popupOkCancelFuncVal = firstArticulationScriptOnFirstSelectedTrack
            reaper.ImGui_OpenPopup(ctx, popupOkCancelTitle) 
        else
            importTable(firstArticulationScriptOnFirstSelectedTrack)
        end
    end
end


function addmapToSelectedTracks()
    --local focusedWindow = reaper.JS_Window_GetFocus() 
    --addMap.updateMapOnInstrumentsWithMap(mapName, true)  
    --if not overWriteFile_Wait then 
        addMap.addMapToInstruments(mapName) 
    --end
    --reaper.JS_Window_SetFocus(focusedWindow)
end

function updateMapOnTracks()
    --local focusedWindow = reaper.JS_Window_GetFocus() 
    if not imgui_window then
        imgui_window = reaper.JS_Window_GetFocus() 
    end
    --if not overWriteFile_Wait then 
        if addMap.updateMapOnInstrumentsWithMap(mapName) then 
            
            reaper.JS_Window_SetFocus(imgui_window)
        end
    --end
    -- RESET TRACK SELECTION HERE TO ENSURE WE UPDATE MAP. MAYBE VIA EXT STATE
end

function closeApp()
    closeAppWindow = true -- workaround for some reason needed
end

function getReabankMapName(bank)
    local name = ""
    if bank.instrumentSettings.Vendor then 
        name = name .. bank.instrumentSettings.Vendor .. " - "
    end
    if bank.instrumentSettings.Product then 
        name = name .. bank.instrumentSettings.Product .. " - "
    end
    name = name .. bank.mapName
    return name
end

function importReabankFromTbl(bank)
    mapName = getReabankMapName(bank)
    instrumentSettings = bank.instrumentSettings
    tableInfo = bank.tableInfo
    mapping = mapping_handling.createMappingsFromTable(tableInfo)
end

function importReabank(pathes)
    local banks = {}
    for _, path in ipairs(pathes) do
        local newBanks = reabank_converter.ConvertReabank(path)        
        for _, bank in ipairs(newBanks) do
            table.insert(banks, bank)                
        end
    end
    aaa = banks

    if #banks == 0 then 
        return false
    else
        if #banks == 1 then 
            local bank = banks[1]
            importReabankFromTbl(bank)
        else
            banksForImport = banks
            ImportScripts = true
            popup = "Import Articulation Scripts"
        end
        return true
    end
end

function dropFiles(whereToInsert, rowStart)
    if reaper.ImGui_BeginDragDropTarget(ctx) then
        local rv, peak = reaper.ImGui_AcceptDragDropPayloadFiles(ctx, 0, reaper.ImGui_DragDropFlags_AcceptBeforeDelivery())
        local rv, firstPath = reaper.ImGui_GetDragDropPayloadFile(ctx, 0)
        local ext = firstPath:match("^.+%.(.+)$") or ""
        
        reaper.ImGui_PushFont(ctx, font, math.ceil(appSettings.fontSize/100 * 16))
        if not whereToInsert and ext == "jsfx" then 
            local jsonString = file_handling.readFileForJsonLine(firstPath)        
            if jsonString then
                whereToInsert = "jsfx"
                reaper.ImGui_SetTooltip(ctx,"Release to edit Articulation Script.")
            end
        elseif not whereToInsert and ext == "reabank" then 
            whereToInsert = ext
            reaper.ImGui_SetTooltip(ctx,"Release to import and convert reabank file.")        
        elseif whereToInsert == "mapName" then
            reaper.ImGui_SetTooltip(ctx,"Release to add map name.\n - Hold down Super to add to exisiting file name.\n - Add Shift to add to before file name.\n - Hold Ctrl to use folder content as articulations.")
        elseif whereToInsert == "articulation" then
            reaper.ImGui_SetTooltip(ctx,"Release to use files as articulations names.")
        end
        reaper.ImGui_PopFont(ctx)

        local rv, count = reaper.ImGui_AcceptDragDropPayloadFiles(ctx)
        if rv then
            local filePathes = {}
            for i = 0, count - 1 do 
                local rv, fileName = reaper.ImGui_GetDragDropPayloadFile(ctx, i)
                if rv and fileName then
                    if whereToInsert == "jsfx" then 
                        importTable(fileName)
                        break
                    elseif whereToInsert == "reabank" then 
                        local ext = fileName:match("^.+%.(.+)$") or ""
                        if ext ==  "reabank" then 
                            table.insert(filePathes, fileName)
                        end
                    elseif whereToInsert == "mapName" then 
                        if not mapName then mapName = "" end
                        if cmd then  
                            if shift then
                                mapName = file_handling.get_last_path_component(fileName) .. " - " .. mapName  
                            else
                                mapName = mapName .. " - " .. file_handling.get_last_path_component(fileName)
                            end
                        else
                            mapName = file_handling.get_last_path_component(fileName)
                        end
                        
                        if ctrl then 
                            if file_handling.path_is_directory(fileName) then 
                                whereToInsert = "articulation" 
                                tableInfo = {}
                            end
                        else
                            break;
                        end
                    end
                    if whereToInsert == "articulation" then
                        if file_handling.path_is_directory(fileName) then 
                            local i = 0 
                            while true do
                                local file = reaper.EnumerateFiles(fileName, i)
                                if not file then break end
                                if not file_handling.path_is_directory(file) then 
                                    table.insert(filePathes, file)
                                end
                                i = i + 1
                            end
                        else
                            table.insert(filePathes, file_handling.get_last_path_component(fileName)) 
                        end
                    end 
                end
                --table.insert(widgets.dragdrop.files, filename)
            end
            if whereToInsert == "articulation" then 
                if not rowStart then rowStart = 1 end
                local simpleFileNames = file_handling.strip_common_parts(filePathes)
                for i, p in ipairs(simpleFileNames) do
                    if #simpleFileNames > 1 then 
                        tableInfo[i + rowStart - 1] = {["Title"] = p, ["Channel"] = i}
                    else
                        tableInfo[i + rowStart - 1] = {["Title"] = p}
                    end
                end
                mapping.Channel = true
            end

            if whereToInsert == "reabank" and #filePathes > 0 then 
                importReabank(filePathes)                        
            end
        end
        reaper.ImGui_EndDragDropTarget(ctx)
    end
end


local function loop()
    -- The row of buttons along the bottom is on one line, so the window can never be
    -- narrower than that row; bottomRowWidth is measured as it is drawn.
    local minimumsWidth = math.max(math.ceil(appSettings.fontSize/100 * 704), bottomRowWidth or 0)
    reaper.ImGui_SetNextWindowBgAlpha(ctx, 1) -- Transparent background
    
    modern_ui.apply(ctx)
    --modern_ui.ApplyReaperThemeToImGui()
    
    reaper.SetExtState("articulationMap", "currentMapName", mapName and mapName or "", false)
    openPath = reaper.GetExtState("articulationMap", "openScript")
    if openPath and openPath ~= "" then 
        reaper.DeleteExtState("articulationMap", "openScript", true)        
        tableInfo = {}
        local track = reaper.GetSelectedTrack(0, 0)
        if track then 
            trackNameRet, trackName = reaper.GetTrackName(track)
        end
        if trackNameRet then 
            mapName = trackName
        end
        if openPath ~= "[EMPTY]" then 
            editFirstSelected(openPath)
        end
    end

    openJson = reaper.GetExtState("articulationMap", "openJson")
    if openJson and openJson ~= "" then 
        reaper.DeleteExtState("articulationMap", "openJson", true)        
        importArticulationSet(true, openJson)
    end

    -- A layer's number is where it appears, counting from the top, so it is worked out
    -- here rather than typed: adding a row, deleting one, or naming a layer all change it
    -- at once. After the first pass there is nothing to move and this does nothing, so it
    -- costs one walk of the rows.
    layerInfo = dynamic_layers.renumber(tableInfo, layerInfo)

    saveScript = reaper.GetExtState("articulationMap", "saveScript")
    if saveScript and saveScript ~= "" then 
        reaper.DeleteExtState("articulationMap", "saveScript", true)
        addmapToSelectedTracks()
        closeApp()
    end
    
    if windowW and windowH and minimumsWidth and not mouseDown then
        local set = false
        local min_tableHeight = math.ceil(appSettings.fontSize / 100 * 130)
        --[[ 
        if appSettings.autoResizeWindowHeight then
            if tableEndPosY and tableHeight and math.abs(tableHeight - tableEndPosY) > min_tableHeight then
                set = true 
                windowH = windowH - (tableHeight - tableEndPosY)  + 8
            end
        else 
        end
         ]]
        if not hideTableButtons and tableHeight and tableHeight < min_tableHeight then 
            set = true
            windowH = windowH + (min_tableHeight - tableHeight)
        end
        
        if windowH and windowH < minimumsWidth then 
            set = true
            windowH = minimumsWidth
        end
        
        
        if appSettings.autoResizeWindowWidth then 
            if tableWidth and tableWidth > minimumsWidth then
                set = true 
                windowW = tableWidth+16+4
            elseif windowW < minimumsWidth + 8 then
                set = true 
                windowW = minimumsWidth + 8
            end
        else
            if windowW < minimumsWidth + 8 then
                set = true 
                windowW = minimumsWidth + 8
            end
        end
        
        if set then
            reaper.ImGui_SetNextWindowSize(ctx, windowW, windowH +8) 
        end 
    end
    
    docking.update(ctx)
    
    --reaper.ImGui_SetNextWindowSize(ctx, minimumsWidth + 8, minimumsWidth*1.5, reaper.ImGui_Cond_FirstUseEver())
    local visible, open = reaper.ImGui_Begin(ctx, 'Articulation Creator', true,
    -- reaper.ImGui_WindowFlags_NoDecoration() |
                                             reaper.ImGui_WindowFlags_TopMost() -- | reaper.ImGui_WindowFlags_NoMove()
    -- | reaper.ImGui_WindowFlags_NoBackground()
    -- | reaper.ImGui_FocusedFlags_None()
    | reaper.ImGui_WindowFlags_NoDocking()
    | reaper.ImGui_WindowFlags_NoTitleBar() -- | reaper.ImGui_WindowFlags_AlwaysAutoResize()
    --| reaper.ImGui_WindowFlags_MenuBar()
    )
    
    
    
    if visible then
        reaper.ImGui_BeginChild(ctx, "entireApp")
        ctrl = reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Mod_Super())
        cmd = reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Mod_Ctrl())
        alt = reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Mod_Alt())
        shift = reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Mod_Shift())
        enterDown = reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Key_Enter())
        enter = reaper.ImGui_IsKeyReleased(ctx, reaper.ImGui_Key_Enter())
        escape = reaper.ImGui_IsKeyReleased(ctx, reaper.ImGui_Key_Escape())
        mouseDown = reaper.ImGui_IsMouseClicked(ctx, 0, false)
        mouseRelease = reaper.ImGui_IsMouseReleased(ctx, 0) 
        isMouseDoubleClickImgui = reaper.ImGui_IsMouseDoubleClicked( ctx,0 )
        downArrow = reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Key_DownArrow())
        upArrow = reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Key_UpArrow())

        downArrow_pressed = reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_DownArrow())
        upArrow_pressed = reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_UpArrow())

        leftArrow = reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Key_LeftArrow())
        rightArrow = reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Key_RightArrow())
        tab = reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Key_Tab())
        mouse_pos_x, mouse_pos_y = reaper.ImGui_GetMousePos(ctx)
        
        draw_list = reaper.ImGui_GetWindowDrawList(ctx)

        --windowWidth = reaper.ImGui_GetWindowSize(ctx) 
        
        reaper.ImGui_PushFont(ctx, font, math.ceil(appSettings.fontSize/100 * 16))
        
        reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_FrameRounding(),math.ceil(appSettings.fontSize/100 * 4))
        reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_ItemSpacing(),math.ceil(appSettings.fontSize/100 * 4), math.ceil(appSettings.fontSize/100 * 4))
        reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_CellPadding(),math.ceil(appSettings.fontSize/100 * 3), math.ceil(appSettings.fontSize/100 * 2))
        
        local varAmount = 3
        --reaper.ImGui_SetCursorPosX(ctx,windowWidth / 2 - 440/2)


        if not windowW then 
            windowW, windowH = reaper.ImGui_GetWindowSize(ctx)
        end
        
        
        
        reaper.ImGui_BeginGroup(ctx)
        
        reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_ItemSpacing(),math.ceil(appSettings.fontSize/100 * 4), math.ceil(appSettings.fontSize/100 * 2))
        if redCross("CloseApp", math.ceil(appSettings.fontSize/100 * 20)) or checkShortCut("W", true) then 
            popupOkCancelTitle = 'Close app?'
            popupOkCancelDescription = 'Do you want to close this window.\n\nAll non saved settings will be lost!!' 
            popupOkCancelFunc = closeApp
            reaper.ImGui_OpenPopup(ctx, popupOkCancelTitle)  
        end 
        setToolTipFunc("Close Articulation Map Creator (cmd+w)")
        
        
        if expandIcon("autoResizeWindowWidth", math.ceil(appSettings.fontSize/100 * 20), appSettings.autoResizeWindowWidth) or checkShortCut("R", true, true) then
            appSettings.autoResizeWindowWidth = not appSettings.autoResizeWindowWidth
            saveAppSettings()
        end
        setToolTipFunc("Auto resize window to table (cmd+shift+r)")
        reaper.ImGui_PopStyleVar(ctx)
        
        reaper.ImGui_EndGroup(ctx)
        
        
        reaper.ImGui_SameLine(ctx) 
        --reaper.ImGui_SameLine(ctx, reaper.ImGui_GetCursorPosX(ctx) - 6) 
        if buttons.cogwheel(ctx, "settings", math.ceil(appSettings.fontSize/100 * 44), showSettings, "Show app settings",colorWhite,  colorGrey, colorTransparent, colorDarkGrey, colorTransparent, colorBlack) then
            --showSettings = not showSettings
            reaper.ImGui_OpenPopup(ctx, "App settings")
        end
        setToolTipFunc("Show app settings")
        
        
        reaper.ImGui_SameLine(ctx)
        
        --reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_WindowBg(), 100000)
        
        
        reaper.ImGui_PushFont(ctx, font, math.ceil(appSettings.fontSize/100 * 34))
        reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), colorTransparent)
        reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonHovered(), colorTransparent)
        reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonActive(), colorTransparent)
        reaper.ImGui_Text(ctx, 'ARTICULATION SCRIPT CREATOR')
        --if reaper.ImGui_Button(ctx, 'ARTICULATION SCRIPT CREATOR') then
            --showSettings = not showSettings 
        --end
        reaper.ImGui_PopStyleColor(ctx, 3)
        reaper.ImGui_PopFont(ctx)
        --if devMode then 
        reaper.ImGui_SameLine(ctx)
        reaper.ImGui_TextColored(ctx, colorGrey, "(" .. tostring(articulationScriptCreatorVersionText) .. ")")
        --end
        
        function appSettingsButtons() 
            local license = require("check_license")
            local email = license.registered_license()
            local licenseText = email and ("Licensed to: " .. email) or "No license"
            
            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), colorTransparent)
            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), colorGrey)
            if reaper.ImGui_Button(ctx, licenseText) then
                license.openLicenseWindow(true)  
            end 
            reaper.ImGui_PopStyleColor(ctx, 2)
            
            ret, val = reaper.ImGui_Checkbox(ctx, "Always overwrite maps", appSettings.alwaysOverwriteApps)
            if ret then 
                appSettings.alwaysOverwriteApps = val
                saveAppSettings()
            end 
            ret, val = reaper.ImGui_Checkbox(ctx, "Always embed UI in TCP", appSettings.alwaysEmbedUi)
            if ret then 
                appSettings.alwaysEmbedUi = val
                saveAppSettings()
            end

            -- Low-latency monitoring bypasses effects that report latency, which switches
            -- an articulation script off entirely and the track stops responding.
            if appSettings.keepScriptsInLowLatency == nil then appSettings.keepScriptsInLowLatency = true end
            ret, val = reaper.ImGui_Checkbox(ctx, "Keep articulation scripts working in low latency mode", appSettings.keepScriptsInLowLatency)
            if ret then
                appSettings.keepScriptsInLowLatency = val
                saveAppSettings()
            end
            setToolTipFunc("Low-latency monitoring switches off effects that report latency, which includes an articulation script using PDC -- the track then stops responding to articulations.\n\nThis asks ReaLLM to leave those scripts alone. Nothing is changed in the script itself.\n\nWithout ReaLLM installed this does nothing.") 
            setToolTipFunc("When adding a script to a track, embed the UI in the TCP")
            
            reaper.ImGui_SetNextItemWidth(ctx, 127)
            ret, appSettings.auditionNote = reaper.ImGui_SliderInt(ctx, "Audition Note", appSettings.auditionNote or 64, 0, 127, allNoteValuesMap[appSettings.auditionNote])
            if ret then 
                saveAppSettings()
            end 
            setToolTipFunc("Select which note to send when auditioning articulations")
             
            reaper.ImGui_SetNextItemWidth(ctx, 127)
            ret, appSettings.auditionVelocity = reaper.ImGui_SliderInt(ctx, "Audition Velocity", appSettings.auditionVelocity or 64, 0, 127)
            if ret then 
                saveAppSettings()
            end 
            setToolTipFunc("Select which note to send when auditioning articulations")
            
            reaper.ImGui_SetNextItemWidth(ctx, 127)
            ret, appSettings.tableSizeTitle = reaper.ImGui_SliderInt(ctx, "Title column size", appSettings.tableSizeTitle or 120, 60, 300)
            if ret then 
                saveAppSettings()
            end 
            setToolTipFunc("Set the width of the Title column. If you use long names you might want it wider")
            
            reaper.ImGui_SetNextItemWidth(ctx, 127)
            ret, appSettings.tableSizeGroup = reaper.ImGui_SliderInt(ctx, "Group column size", appSettings.tableSizeGroup or 120, 60, 300)
            if ret then 
                saveAppSettings()
            end 
            setToolTipFunc("Set the width of the Group column. If you use long names you might want it wider")
            
            reaper.ImGui_Separator(ctx)
            
            
            reaper.ImGui_SetNextItemWidth(ctx, 150)
            ret, appSettings.fontSize = reaper.ImGui_SliderInt(ctx, "Size", appSettings.fontSize, 50, 200)
            if ret then  
                saveAppSettings()
            end
            
            ret, val = reaper.ImGui_Checkbox(ctx, "Auto resize window width", appSettings.autoResizeWindowWidth)
            if ret then 
                appSettings.autoResizeWindowWidth = val
                saveAppSettings()
            end 
            --[[ 
            ret, val = reaper.ImGui_Checkbox(ctx, "Auto resize window height", appSettings.autoResizeWindowHeight)
            if ret then 
                appSettings.autoResizeWindowHeight = val
                saveAppSettings()
            end 
             ]]
            reaper.ImGui_Separator(ctx)

            
            if reaper.ImGui_Button(ctx, 'Batch update all jsfx used in session.') then  
                batchUpdateAlljsfxInSession() 
            end                      
            setToolTipFunc("This will re-export all jsfx used in the focused session, using the latest script version, and update them on all the tracks.")
            
            
            if reaper.ImGui_Button(ctx, 'Batch update all articulation scripts installed.') then                 
                articulation_scripts_list = get_articulation_scripts(articulationScriptsPath)
                export.batchUpdateAllArticulationsScripts(articulation_scripts_list) 
            end                      
            setToolTipFunc("This will update all articulation scripts (jsfx) installed using the latest script version.\nThis will NOT update the articulation scripts in the session.")

            reaper.ImGui_Separator(ctx)

            if reaper.ImGui_BeginMenu(ctx, "Export") then
                local exportTip = "Copies rows as tab-separated values (TSV) to the clipboard.\nPaste directly into Google Sheets or Excel: each column becomes a cell, each row becomes a new line."
                if reaper.ImGui_MenuItem(ctx, "Export selected rows") then
                    exportArticulationSetToClipboard(false, true)
                end
                setToolTipFunc(exportTip)
                if reaper.ImGui_MenuItem(ctx, "Export selected rows with headers") then
                    exportArticulationSetToClipboard(true, true)
                end
                setToolTipFunc(exportTip)
                if reaper.ImGui_MenuItem(ctx, "Export all rows") then
                    exportArticulationSetToClipboard(false, false)
                end
                setToolTipFunc(exportTip)
                if reaper.ImGui_MenuItem(ctx, "Export all rows with headers") then
                    exportArticulationSetToClipboard(true, false)
                end
                setToolTipFunc(exportTip)
                reaper.ImGui_EndMenu(ctx)
            end
            setToolTipFunc("Copy rows as tab-separated values (TSV) to the clipboard, ready to paste into Google Sheets or Excel.")

            reaper.ImGui_Separator(ctx)

            if reaper.ImGui_BeginMenu(ctx, "Extra") then
                if reaper.ImGui_MenuItem(ctx, "Reset server settings") then
                    reaper.DeleteExtState("articulationServerExtState", "settings", true)
                end
                setToolTipFunc("Removes all stored background server settings. The server will revert to defaults on next restart.")
                reaper.ImGui_EndMenu(ctx)
            end

            reaper.ImGui_Separator(ctx)
            docking.dropdown(ctx)
        end
        
        
        
        if reaper.ImGui_BeginPopup(ctx, "App settings") then
            appSettingsButtons() 
            reaper.ImGui_EndPopup(ctx)
        end
        
        
        --if reaper.ImGui_BeginMenu(ctx, "Options") then
            
            
        --    reaper.ImGui_EndMenu(ctx)
        --end
        
        
        --reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_TabSelected(), colorTabSelected)
        --reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_TabHovered(), colorTabHovered)
        --reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Tab(), colorTab)

        --reaper.ImGui_SameLine(ctx)
        --reaper.ImGui_InvisibleButton(ctx, "close", 30, 30) 
        --reaper.ImGui_SameLine(ctx)  
        --headerWidth = reaper.ImGui_GetCursorPosX(ctx) 
        --reaper.ImGui_NewLine(ctx)
        
        --windowW, windowH = reaper.ImGui_GetWindowSize(ctx)
        --if not lastWindowW or lastWindowW ~= windowW then
        --    lastWindowW = windowW
        --end
        --reaper.ImGui_SameLine(ctx, lastWindowW - 30)
        function separatorLine(name, var)
            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), _G[var] and colorGrey or colorWhite)
            reaper.ImGui_SeparatorText(ctx, name .. (_G[var] and  " [ click to unfold]" or ""))
            if reaper.ImGui_IsItemClicked(ctx) and var then 
                _G[var] = not _G[var]
            end
            reaper.ImGui_PopStyleColor(ctx)
        end


        local importClipboardButton = {
                name = "Import clipboard", refocus = true, key = "V", cmd = true, shift = true, sameLine = true, func = function() importArticulationSet() end,
                tip = 'Import clipboard.\n - A new line is a new row.\n - tabs separates columns (like copying from google sheet) and if no tab is used we look for ";" as columns seperator.\n\n-Example:\nShort;C0;10\nLong;D0;11\nFX;E0;12\n\nCan also import "//json:{...}" string from Articulation Script JSFX'
                }
        
        
        

        local separatorText = (hideInstrumentButtons and mapName) and mapName or "Instruments"
        separatorLine(separatorText, "hideInstrumentButtons")
        
        if true then 
            -- mapName = "test"
            -- reaper.ImGui_Text(ctx, 'Map name: ' .. mapName) 
            -- Infinite Brass Trumpet
            if not mapName then
                reaper.ImGui_Text(ctx, "Write a name for a new map:")
                if not focusNameInput or focusNameInput > 10 then
                    reaper.ImGui_SetKeyboardFocusHere(ctx);
                    focusNameInput = 0
                end
                reaper.ImGui_SetNextItemWidth(ctx, math.ceil(appSettings.fontSize/100 * 540))
                if not initialMapName then initialMapName = "" end
                ret, initialMapName = reaper.ImGui_InputText(ctx, "##nameinput", initialMapName)--, reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                
                dropFiles("mapName")
                
                local disable = not initialMapName or initialMapName == ""
                if disable then reaper.ImGui_BeginDisabled(ctx) end
                if reaper.ImGui_Button(ctx, 'Continue##name') or (enter and not popup and initialMapName ~= "") then  
                    mapName = initialMapName; 
                    initialMapName = nil
                    enter = false
                end
                reaper.ImGui_SameLine(ctx)
                reaper.ImGui_TextColored(ctx, colorGrey, "(enter)")
                if disable then reaper.ImGui_EndDisabled(ctx) end
            
                
                if not reaper.ImGui_IsItemFocused(ctx) and not popupOkCancelTitle and focusNameInput then
                    --focusNameInput = focusNameInput + 1
                end
            elseif not hideInstrumentButtons then 
                -- reaper.ImGui_TextColored(ctx,0x777777FF,"Map name:")
                -- reaper.ImGui_SameLine(ctx)
                
                reaper.ImGui_PushFont(ctx, font, math.ceil(appSettings.fontSize/100 * 30))
                if reaper.ImGui_Button(ctx, mapName .. "##mapname", math.ceil(appSettings.fontSize/100 * 540)) or checkShortCut("R", true) then
                    popup = "Name"
                    mapNameButton = ""
                    popupStringName = mapName or ""
                end 
                dropFiles("mapName")
                reaper.ImGui_PopFont(ctx)
                
                setToolTipFunc("Click to rename map")
                reaper.ImGui_SameLine(ctx)
                reaper.ImGui_TextColored(ctx, 0x777777FF, "(cmd+r)")
              
            end
    
            function newMap()
                if #tableInfo > 0 then   
                    popupOkCancelTitle = 'Create new script?'
                    popupOkCancelDescription = 'Do you want to create a new articualtion script.\n\nAll settings will be reset!!'
                    popupOkCancelFunc = resetCreator
                    reaper.ImGui_OpenPopup(ctx, popupOkCancelTitle) 
                else
                    resetCreator()  
                end
            end
    

            
            function popupOkCancel(title, message, func, funcVal)
                -- Always center this window when appearing
                local center_x, center_y = reaper.ImGui_Viewport_GetCenter(reaper.ImGui_GetWindowViewport(ctx))
                reaper.ImGui_SetNextWindowPos(ctx, center_x, center_y, reaper.ImGui_Cond_Appearing(), 0.5, 0.5)
                
                if reaper.ImGui_BeginPopupModal(ctx, title, nil, reaper.ImGui_WindowFlags_AlwaysAutoResize()) then
                  reaper.ImGui_Text(ctx, message)
                  reaper.ImGui_NewLine(ctx)
                  reaper.ImGui_Separator(ctx)
                
                  --static int unused_i = 0;
                  --ImGui.Combo("Combo", &unused_i, "Delete\0Delete harder\0");
                
                  --ImGui.PushStyleVar(ctx, ImGui.StyleVar_FramePadding, 0, 0)
                  --rv,popups.modal.dont_ask_me_next_time =
                  --  ImGui.Checkbox(ctx, "Don't ask me next time", popups.modal.dont_ask_me_next_time)
                  --ImGui.PopStyleVar(ctx)
                
                  if reaper.ImGui_Button(ctx, 'OK', 120, 0) or enter then  
                      func(funcVal)
                      reaper.ImGui_CloseCurrentPopup(ctx)  
                      popupOkCancelTitle = nil
                  end
                  reaper.ImGui_SetItemDefaultFocus(ctx)
                  reaper.ImGui_SameLine(ctx)
                  if reaper.ImGui_Button(ctx, 'Cancel', 120, 0) or escape then 
                      reaper.ImGui_CloseCurrentPopup(ctx) 
                      popupOkCancelTitle = nil
                  end
                  reaper.ImGui_EndPopup(ctx)
                end
            end
            
            
            
            function popupOk(title, message)
                -- Always center this window when appearing
                local center_x, center_y = reaper.ImGui_Viewport_GetCenter(reaper.ImGui_GetWindowViewport(ctx))
                reaper.ImGui_SetNextWindowPos(ctx, center_x, center_y, reaper.ImGui_Cond_Appearing(), 0.5, 0.5)
                
                if reaper.ImGui_BeginPopupModal(ctx, title, nil, reaper.ImGui_WindowFlags_AlwaysAutoResize()) then
                  reaper.ImGui_Text(ctx, message)
                  reaper.ImGui_NewLine(ctx)
                  reaper.ImGui_Separator(ctx)
                
                  if reaper.ImGui_Button(ctx, 'OK', 120, 0) or enter then  
                      reaper.ImGui_CloseCurrentPopup(ctx)  
                      popupOkCancelTitle = nil
                  end
                  reaper.ImGui_SetItemDefaultFocus(ctx)
                  reaper.ImGui_EndPopup(ctx)
                end
            end
            
            
            
            local firstArticulationPath = getFirstArticulationMapFXJsonLine(true)
            
             
            local buttonsData = {
            {
              name = "New", key = "N", shift = true, cmd = true, sameLine = false, func = function() newMap() end, tip = 'Create a new map', hide = not mapName 
            },{
              name = "Edit first selected", key = "E", cmd = true, sameLine = true, func = function() editFirstSelected(firstArticulationPath) end,
              tip = "Edit articulation map on first selected track.", 
              disabled = not firstArticulationPath, 
              disabledText = "No articulation map matching this format on selected track"
            },{
              name = "Open", key = "O", cmd = true, sameLine = false, func = function() importTable() end,
              tip = "Open an existing articulation map."
            },{
              name = "Folder", key = "F", cmd = true, sameLine = true, func = function() openArticulationFolder() end,
              tip = "Show folder containing articulation maps."
            },{
              name = "Save", key = "S", cmd = true, sameLine = true, func = function() export.createObjectForExport() end,
              tip = "Save the current map", hide = #tableInfo == 0, buttonType = "action"
            }}
            for _, data in ipairs(buttonsData) do
                createMappingButton(data, hideInstrumentButtons and mapName) 
            end

            
            if devMode then 
                if not mapName or #tableInfo == 0 then 
                    reaper.ImGui_SameLine(ctx)
                    
                    createMappingButton(importClipboardButton, hideInstrumentButtons and mapName) 
                end
            end

            -- OLD EEL
            --strlen(#Buf) > 3 ? ( 
            --    c = str_getchar(#Buf, 3);
            --    str_setchar(#first, 0, c);
            --    InputTextCallback_DeleteChars(0, strlen(#Buf));
            --    InputTextCallback_InsertChars(0, #first);
            --);

            -- NOW WE ARE ABLE TO LOOK THROUGH AND ENSURE IT's only one character. It would be great to be able to match it to a string specifically
            if not reaper.ImGui_ValidatePtr(filterFunction3Characters, 'ImGui_Function*') then
                filterFunction3Characters = reaper.ImGui_CreateFunctionFromEEL([[                
                    len = strlen(#Buf);
                    len > 3 ? (
                        c = str_getchar(#Buf, 3);
                        str_setchar(#first, 0, c);
                        InputTextCallback_DeleteChars(0, strlen(#Buf));
                        InputTextCallback_InsertChars(0, #first);
                    ) : (
                        len > 0 ? (
                            // ---- manual integer parse ----
                            val = 0;
                            i = 0;

                            loop(len,
                                c = str_getchar(#Buf, i, 'cu');
                                (c >= 48 && c <= 57) ? (
                                    val = val * 10 + (c - 48);
                                    i += 1;
                                ) : (
                                    i = len; // break loop
                                );
                            );

                            // ---- clamp ----
                            val > 127 ? (
                                InputTextCallback_DeleteChars(0, len);
                                InputTextCallback_InsertChars(0, "127");
                            );
                        );
                    );
                ]])
                reaper.ImGui_Function_SetValue_String(filterFunction3Characters, '#allowed', reaper.ImGui_InputTextFlags_CallbackEdit())
            end

            -- NOW WE ARE ABLE TO LOOK THROUGH AND ENSURE IT's only one character. It would be great to be able to match it to a string specifically
            if not reaper.ImGui_ValidatePtr(filterFunction4Characters, 'ImGui_Function*') then
                filterFunction4Characters = reaper.ImGui_CreateFunctionFromEEL([[
                    len = strlen(#Buf);

len > 0 ? (
    c0 = str_getchar(#Buf, 0);  // raw, no case conversion
    isDigit = (c0 >= 48) && (c0 <= 57);

    isDigit ? (
        // ---- manual integer parse ----
        val = 0;
        i = 0;

        loop(len,
            c = str_getchar(#Buf, i, 'cu');
            (c >= 48 && c <= 57) ? (
                val = val * 10 + (c - 48);
                i += 1;
            ) : (
                i = len; // break loop
            );
        );

        // ---- clamp ----
        val > 127 ? (
            InputTextCallback_DeleteChars(0, len);
            InputTextCallback_InsertChars(0, "127");
        );
        val < 10 && len > 1 ? (
            InputTextCallback_DeleteChars(0, len);
            InputTextCallback_InsertChars(0, sprintf(#, "%d", val));
        );
    )
    : (
        // ---- text mode: note name validation ----
        tmp = #;
        strcpy(tmp, "");
        valid = 1;
        complete = 0;

        // --- Character 0: must be A-G (force uppercase) ---
        c0u = str_getchar(#Buf, 0, 'cu');  // uppercase version for comparison
        (c0u >= 97 && c0u <= 122) ? c0u -= 32;
        (c0u == 65 || c0u == 67 || c0u == 68 || c0u == 69 || c0u == 70 || c0u == 71 ||  // A,C,D,E,F,G
         c0u == 66) ? (  // B
            strcat(tmp, sprintf(#, "%c", c0u));  // append uppercase
        ) : (
            valid = 0;
        );

        // --- Character 1: '#', 'b', '-', or digit 0-8 ---
        (valid && len >= 2) ? (
            c1 = str_getchar(#Buf, 1);  // raw

            (c1 >= 48 && c1 <= 56) ? (  // digit 0-8 => complete
                strcat(tmp, sprintf(#, "%c", c1));                 
                complete = 1;
            ) :
            ((c1 == 35 || c1 == 83 || c1 == 115) && // '#'
            (c0u == 65 || c0u == 67 || c0u == 68 || c0u == 70 || c0u == 71) // A,C,D,F,G              
            ) ? (  
                strcat(tmp, "#"); 
            ) :
            ((c1 == 98 || c1 == 66 || c1 == 70 || c1 == 102) && // 'b' or 'B' => force lowercase
            (c0u == 65 || c0u == 66 || c0u == 68 || c0u == 69 || c0u == 71) // A,B,D,E,G              
            ) ? (  
                strcat(tmp, "b");
                c1 = 98;  // normalize c1 so char 2 check works correctly
            ) :
            (c1 == 45) ? (  // '-'
                strcat(tmp, "-");
            ) : (
                valid = 0;
            );
        );

        // --- Character 2: digit 0-8, or '-' if c1 was '#' or 'b' ---
        (valid && !complete && len >= 3) ? (
            c2 = str_getchar(#Buf, 2);  // raw

            (c2 >= 48 && c2 <= 56) ? (  // digit 0-8 => complete
                strcat(tmp, sprintf(#, "%c", c2));
                complete = 1;
            ) :
            (c2 == 45 && (c1 == 35 || c1 == 98)) ? (  // '-' after '#' or 'b'
                strcat(tmp, "-");
            ) : (
                valid = 0;
            );
        );

        // --- Character 3: digit 0-8 only ---
        (valid && !complete && len >= 4) ? (
            c3 = str_getchar(#Buf, 3);  // raw

            (c3 >= 48 && c3 <= 56) ? (  // digit 0-8 => complete
                strcat(tmp, sprintf(#, "%c", c3));
                complete = 1;
            ) : (
                valid = 0;
            );
        );

        // --- If complete and user typed more, start over with new char ---
        (complete && len > strlen(tmp)) ? (
            newc = str_getchar(#Buf, len - 1, 'cu');  // uppercase for comparison
            (newc == 65 || newc == 66 || newc == 67 || newc == 68 || newc == 69 || newc == 70 || newc == 71) ? (
                InputTextCallback_DeleteChars(0, len);
                strcpy(tmp, "");
                tmp += newc;
                InputTextCallback_InsertChars(0, tmp);
            ) : (
                // not a valid note start, truncate back to completed note
                InputTextCallback_DeleteChars(0, len);
                InputTextCallback_InsertChars(0, tmp);
            );
        ) : (
            // Normal case: replace buffer with validated/corrected string
            valid ? (
                //strlen(tmp) != len ? (
                    InputTextCallback_DeleteChars(0, len);
                    InputTextCallback_InsertChars(0, tmp);
                //);
            ) : (
                // Invalid: truncate to what was valid so far
                InputTextCallback_DeleteChars(0, len);
                InputTextCallback_InsertChars(0, tmp);
            );
        );
    );
);
                ]])
                reaper.ImGui_Function_SetValue_String(filterFunction4Characters, '#allowed', reaper.ImGui_InputTextFlags_CallbackEdit())
            end
        end
        
        local legatoSelection = {"First", "Legato", "Repeated", "First+Repeated", "Any"}
        local legatoInfo = {"Trigger on the first note of a phrase.\nThis is only useful for monophonic material.", "Trigger on notes connected to the first note, eg the legato note after.", "Trigger if a note is repeated by being connected to the previous note", "Trigger if a note is the first note or repeated by being connected to the previous note", "Trigger anytime. This might be useful when using layers"}
        local legatoKeys = {"F", "L", "R", "X", "A"}

        local liveArticulationSelection = {"Live"}
        local liveArticulationInfo = {""}
        local liveArticulationKeys = {"L"}

        if mapName then
            -- for bidirectional call to articualtion list
            local path = reaper.GetResourcePath() .. "/Effects/Articulation Scripts/" .. mapName .. ".jsfx"
            reaper.SetExtState("articulationMap", "scriptThatIsOpen", path, false)

            --reaper.ImGui_Separator(ctx)
            reaper.ImGui_Spacing(ctx)
            if #tableInfo == 0 then
                reaper.ImGui_Text(ctx, "Amount of new articaultions to add:")
                if not focusTrackAmountInput then
                    reaper.ImGui_SetKeyboardFocusHere(ctx);
                    focusTrackAmountInput = true
                end
                if not initialArticulationAmount then initialArticulationAmount = 1 end
                ret, initialArticulationAmount = reaper.ImGui_InputText(ctx, "##art", initialArticulationAmount, reaper.ImGui_InputTextFlags_CharsDecimal())-- | reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                
                dropFiles("articulation")
                if reaper.ImGui_Button(ctx, 'Continue##artAmount') or (enter) then  
                   if initialArticulationAmount and initialArticulationAmount ~= "" and tonumber(initialArticulationAmount) then
                        --#tableInfo = tonumber(stringInput)
                        addArticulation(tonumber(initialArticulationAmount))
                        initialArticulationAmount = nil
                    end
                end

                reaper.ImGui_SameLine(ctx)
                reaper.ImGui_TextColored(ctx, colorGrey, "(enter)")

                

                

            else  
                if reaper.ImGui_BeginTabBar(ctx, 'MyTabBar') then  
                    
                    
                    
                    -- The filter band of the table, from the registry: the band decides whether
                    -- filter lanes are on offer, and it was written out here by hand as well.
                    local filterNames = features.inGroup("filter")
                    local hasFilterMapping = false
                    for _, filterMappings in ipairs(filterNames) do
                        if mappingType then
                            for _, exisitingMappings in ipairs(mappingType) do
                                if filterMappings == exisitingMappings then
                                    hasFilterMapping = true
                                    break
                                end
                            end
                        end
                    end
                    
                    --mappingsFlag = reaper.ImGui_TabItemFlags_SetSelected()
                    tipTable = {}
                    openMappingsTab = checkShortCut("1", true, false, false, true)
                    settingsTabFlag = openMappingsTab and reaper.ImGui_TabItemFlags_SetSelected() or nil
                    if reaper.ImGui_BeginTabItem(ctx, 'Mappings', openMappingsTab, settingsTabFlag) then
                        setToolTipFunc("Use cmd+alt+1 to select tab")
                        scriptShared = false
                        
                        reaper.ImGui_BeginGroup(ctx)
                        --
                        separatorLine("Mappings & filters", "hideMappingsButtons")
                        
                        --if not hideMappingsButtons then 
                            --reaper.ImGui_Separator(ctx)
                            --if reaper.ImGui_BeginChild(ctx, 'mappingChild', 300, 320, reaper.ImGui_ChildFlags_Border() | reaper.ImGui_ChildFlags_ResizeY()) then
                            mappingX, MappingY = reaper.ImGui_GetCursorPos(ctx)
                            buttonsData = features.buttons("mappings")
                            
                            
                            if not hideMappingsButtons then 
                                reaper.ImGui_BeginGroup(ctx)
                                reaper.ImGui_TextColored(ctx, 0x777777FF, "Mappings:")
                            end
                            
                            for _, data in ipairs(buttonsData) do
                                createMappingButton(data, hideMappingsButtons) 
                                tipTable[data.triggerName] = data.tip
                            end
                            
                                
                            if not hideMappingsButtons then 
                                reaper.ImGui_EndGroup(ctx)
                                reaper.ImGui_SameLine(ctx)
                                MappingEndsX, MappingEndsY = reaper.ImGui_GetCursorPos(ctx)
                            end
                            
                            --reaper.ImGui_SameLine(ctx)
                            --reaper.ImGui_SetCursorPos(ctx, mappingX + 160, MappingY)
                            
                            --reaper.ImGui_Separator(ctx) 
                            if not hideMappingsButtons then 
                                reaper.ImGui_BeginGroup(ctx)
                                reaper.ImGui_TextColored(ctx, 0x777777FF, "Filter incoming:")  
                            end
                            
                            local buttonsData = features.buttons("filters")

                            for _, data in ipairs(buttonsData) do
                                createMappingButton(data, hideMappingsButtons) 
                                --table.insert(filterNames, data.triggerName)
                                tipTable[data.triggerName] = data.tip
                            end 
                            
                            
                            function findMainRowForArticulationLane(laneName)
                                local newTable = {}
                                local laneAmount = 0
                                local typeTable = tableInfo.Title 
                                rowFromName = laneName:gsub("!!Lane:","")
                                for i = 1, #tableInfo do
                                    if typeTable[i] and typeTable[i]:match("!!Lane") ~= nil then
                                        laneAmount = laneAmount + 1
                                    end
                                    if tostring(i - laneAmount) == tostring(rowFromName) then
                                        return i
                                    end
                                end
                            end
                                
                                
                                
                            if not hideMappingsButtons then 
                                reaper.ImGui_EndGroup(ctx)
                                reaper.ImGui_SameLine(ctx) 
                                reaper.ImGui_BeginGroup(ctx)
                                reaper.ImGui_TextColored(ctx, 0x777777FF, "Extras:")  
                            end
                            --reaper.ImGui_SetCursorPos(ctx, mappingX + 430, MappingY)
                            
                            --reaper.ImGui_Separator(ctx) 
                                
                                
                            local buttonsData = features.buttons("extras")
                            
                            for _, data in ipairs(buttonsData) do
                                createMappingButton(data, hideMappingsButtons) 
                                tipTable[data.triggerName] = data.tip
                            end
                                
                            if not hideMappingsButtons then 
                                reaper.ImGui_EndGroup(ctx)
                            end
                            
                            --reaper.ImGui_SameLine(ctx)
                            --headerWidth = reaper.ImGui_GetCursorPosX(ctx)
                            --reaper.ImGui_NewLine(ctx)
                            
                            
                            --reaper.ImGui_SetCursorPos(ctx, mappingX, MappingEndsY + 50)
                        --end
                        
                        reaper.ImGui_EndGroup(ctx)
                        
                        
                        
                        separatorLine("Edit", "hideEditButtons")
                        
                        --if not hideEditButtons then 
                        function selectAllRows()
                            for r = 1, #tableInfo do
                                selectedArticulations[r] = r
                            end
                        end
        
        
                        if deleteRowsAction then
                            if deleteRowsAction > 4 then
                                deleteRows()
                                deleteRowsAction = nil
                            else
                                deleteRowsAction = deleteRowsAction + 1
                            end
                        end
                        
                        if moveRowsAction then
                            if moveRowsAction > 4 then
                                moveRows(moveRowsDirection)
                                moveRowsAction = nil
                            else
                                moveRowsAction = moveRowsAction + 1
                            end
                        end
                        
                        --reaper.ImGui_Spacing(ctx)
                        local buttonsData = {{
                            name = "Add Articulation", key = "A", cmd = true, ctrl = true, func = function() addArticulation() end,
                        },{
                            name = "Add Multiple Articulations", triggerName = "Art", key = "A",cmd = true, ctrl = true, alt = true, buttonType = "popup", sameLine = true
                        },{
                            name = "Duplicate", key = "D",cmd = true, func = function() duplicateRows() end, sameLine = false
                        }}
                        
                        if hasFilterMapping then
                            table.insert(buttonsData, {
                                name = "Add Filter Lane", key = "L",cmd = true, func = function() addLane() end, sameLine = true
                            })
                            table.insert(buttonsData, {
                                name = "Articulation <> Lane", key = "L", cmd = true, ctrl = true, func = function()  makeArticulationALaneOrNot() end, sameLine = true, 
                                tip = "Swap row between being an articulation or lane"
                            })
                        end
                        
                        
                        for _, data in ipairs(buttonsData) do
                            createMappingButton(data, hideEditButtons) 
                        end
                        
                        if not hideEditButtons then 
                            reaper.ImGui_Separator(ctx) 
                        end
                        
                        local buttonsData = {{
                        name = "Select all rows", key = "A", cmd = true, shift = true, sameLine = false, func = function() selectAllRows(true) end,
                        tip = 'Select all rows'
                        },{
                        name = "Move up rows", key = "up", cmd = true, alt = true, sameLine = false, func = function() moveRowStart(true) end,
                        tip = "Move selected articulations rows up"
                        },{
                        name = "Move down rows", key = "down", cmd = true, alt = true, sameLine = true, func = function() moveRowStart(false) end,
                        tip = "Move selected articulations rows up"
                        },{
                        name = "Delete rows", key = "delete", cmd = true, sameLine = false, func = function() deleteRowsStart() end,
                        tip = "Deleted selected articulations rows"
                        },{
                        name = "Delete column", key = "delete",shift = true, cmd = true, sameLine = true, func = function() deleteColumn() end,
                        tip = "Deleted selected focused column"
                        },{
                        name = "Undo", cmd = true, ctrl = true, key = "Z",
                        tip = "Undo last action", sameLine = false,
                        func = function() 
                            local t = undo_redo.undo({tableInfo, mapping}) 
                            tableInfo = t[1]
                            mapping = t[2]
                        end, quickKeyTrigger = true
                        },{
                        name = "Redo", cmd = true, ctrl = true, shift = true, key = "Z",
                        tip = "Redo last action", sameLine = true,
                        func = function() 
                            local t = undo_redo.redo({tableInfo, mapping}) 
                            tableInfo = t[1]
                            mapping = t[2]
                        end, quickKeyTrigger = true
                        }}

                        table.insert(buttonsData, 2, importClipboardButton)

                        if reaper.GetOS():find("OS") then 
                            table.insert(buttonsData, 3, {
                                name = "OCR", refocus = true, key = "O", cmd = true, shift = true, sameLine = true, func = function() run_ocr = true; first_ocr_run = 0 end,
                                tip = 'Read screen text. This is a new experimental feature, only for MacOS. You need to install tesseract via the terminal.\nIf you are unsure how to do this, first ask AI for help. Else reach out on the forum.'
                                })
                        end

                        if run_ocr then      
                            local ocrHeaderText = "Select area on screen to read"
                            reaper.ImGui_OpenPopup(ctx, ocrHeaderText)

                            local center_x, center_y = reaper.ImGui_Viewport_GetCenter(reaper.ImGui_GetWindowViewport(ctx))
                            reaper.ImGui_SetNextWindowPos(ctx, center_x, center_y, reaper.ImGui_Cond_Appearing(), 0.5, 0.5)
                            
                            if reaper.ImGui_BeginPopupModal(ctx, ocrHeaderText, nil, reaper.ImGui_WindowFlags_AlwaysAutoResize()) then
                                reaper.ImGui_Button(ctx, "Press escape to stop OCR", 300, 20)
                                reaper.ImGui_EndPopup(ctx)
                            end
                            start_importOCR()
                        end


                        for _, data in ipairs(buttonsData) do
                            createMappingButton(data, hideEditButtons) 
                        end
                        --end

                        --reaper.ImGui_Separator(ctx) 
                        
                        separatorLine("Articulation table") 
                        
                        if not lol or not hideTableButtons then  
                            ------------ INPUTS -------------------
                            
                            --if focusedColumn then reaper.ShowConsoleMsg(mappingType[focusedColumn]  .. "\n") end
                            reaper.ImGui_BeginGroup(ctx)
                            -- What the options popup offers for the focused column now comes from
                            -- the registry, next to that column's heading, width, editor and
                            -- button. It replaced a chain of 24 branches, the last of which was
                            -- reached only after every earlier name test had failed -- two of them
                            -- substring tests, so the order they sat in mattered and nothing said
                            -- so. Proved branch by branch against a copy of that chain.
                            local function renderNotesHeldToggle(columnName, modifierCount)
                                reaper.ImGui_SameLine(ctx)
                                local isHeld = false
                                for row, v in ipairs(tableInfo) do
                                    if tableInfo[row][columnName .. "Held"] then
                                        isHeld = true
                                    end
                                end

                                reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), isHeld and 0x22AA2299 or colorTransparent)
                                local buttenName = "Notes Held: " .. (isHeld and "On" or "Off") .. "##mappingsettings"
                                if reaper.ImGui_Button(ctx, buttenName) or (cmd and reaper.ImGui_IsKeyReleased(ctx, _G["reaper"]["ImGui_Key_" .. 6]())) then
                                    for row, v in ipairs(tableInfo) do
                                        tableInfo[row][columnName .. "Held"] = not isHeld and true or nil
                                    end
                                end

                                reaper.ImGui_PopStyleColor(ctx, 1)
                                reaper.ImGui_SameLine(ctx)
                                reaper.ImGui_TextColored(ctx, 0x777777FF, "(cmd+" .. modifierCount + 1 .. ")")
                            end

                            local function renderSelectionOptions(columnName)
                                local entry = features.find(columnName)
                                local selection = entry and entry.selection
                                if not selection then return end

                                if selection.kind == "options" then
                                    multipleSelectionOptions(columnName, selection.modifiers)
                                    if entry.heldToggle then
                                        renderNotesHeldToggle(columnName, #selection.modifiers)
                                    end
                                elseif selection.kind == "velocity" then
                                    multipleSelectionVelocity(columnName, selection.modifiers)
                                elseif selection.kind == "info" then
                                    if selection.options == "legato" then
                                        multipleSelectionOptionsInfo(columnName, legatoSelection, legatoKeys, legatoInfo)
                                    elseif selection.options == "live" then
                                        multipleSelectionOptionsInfo(columnName, liveArticulationSelection, liveArticulationKeys, liveArticulationInfo)
                                    end
                                elseif selection.kind == "keyboardTriggers" then
                                    multipleSelectionOptionsInfo(selection.label, keyboardTableKeysOrder, nil, nil, true)
                                elseif selection.kind == "uniqueNumber" then
                                    uniqueNumberOption(selection.label, true)
                                elseif selection.kind == "dropDown" then
                                    multipleSelectionOptionsDropDown(selection.label, musicxml.articulations)
                                end
                            end
                            if focusedColumn and mappingType[focusedColumn] 
                                --and (mappingType[focusedColumn] ~= "KT") 
                                --and (mappingType[focusedColumn] ~= "Layer") 
                                then
                                --reaper.ImGui_SameLine(ctx)
                                
                                --
                                
                                -- #selectedArticulationsCountKeys = 0 
                                -- for _,_ in ipairs(selectedArticulations) do #selectedArticulationsCountKeys = #selectedArticulationsCountKeys + 1 end
                                -- if not focusedColumn then focusedColumn = 1 end
                                mappingTypeName = mappingType[focusedColumn]
                                --reaper.ImGui_SetCursorPosY(ctx, artY)
                                renderSelectionOptions(mappingTypeName)
                            
                                if mappingTypeName and features.hasSpacer(mappingTypeName) then
                                    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), colorTransparent)
                                    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonActive(), colorTransparent)
                                    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonHovered(), colorTransparent)
                                    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), colorTransparent)
                                    reaper.ImGui_Button(ctx,"dummy1")
                                    reaper.ImGui_PopStyleColor(ctx, 4)
                                end
                            else 
                                reaper.ImGui_TextColored(ctx, 0x777777FF, "Fill in options..")
                                reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), colorTransparent)
                                reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonActive(), colorTransparent)
                                reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonHovered(), colorTransparent)
                                reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), colorTransparent)
                                reaper.ImGui_Button(ctx,"dummy1")
                                reaper.ImGui_Button(ctx,"dummy2")
                                reaper.ImGui_PopStyleColor(ctx, 4)
                                --
                            end
                            reaper.ImGui_EndGroup(ctx)
                        
                
                        
                            tableX, tableY = reaper.ImGui_GetCursorPos(ctx)
                
                            

                            
                            mappingType = mapping_handling.createTableOrderFromUsedMappings(mapping) 
                            
                            columnAmount = #mappingType
                            
                            totalItemAmount = (#tableInfo) * (columnAmount)
                    
                            function waitTimer()
                                if not lastTime or reaper.time_precise() - lastTime > waitTimeBeforeRetrigger then
                                    lastTime = reaper.time_precise()
                                    return true
                                end
                            end
                
                            if reaper.ImGui_IsKeyReleased(ctx, reaper.ImGui_Key_DownArrow()) or
                                reaper.ImGui_IsKeyReleased(ctx, reaper.ImGui_Key_UpArrow()) or
                                reaper.ImGui_IsKeyReleased(ctx, reaper.ImGui_Key_RightArrow()) or
                                reaper.ImGui_IsKeyReleased(ctx, reaper.ImGui_Key_LeftArrow()) then
                                lastTime = nil
                            end
                            
                            
                            ----------------------------------------------------------------------
                            ----------------------------------------------------------------------
                            --------------------------NAVIGATION----------------------------------
                            ----------------------------------------------------------------------
                            ----------------------------------------------------------------------
                        
                            local movingRows = cmd and alt
                            if movingRows then
                                reaper.ImGui_SetKeyboardFocusHere(ctx)
                            end
                            
                            if not movingRows then 
                                if (downArrow) or (not popup and not (shift or cmd or alt) and (enter)) or focusNextRow then 
                                    if waitTimer() then
                                        if popupGone or focusNextRow then
                                            if not focusedItem then
                                                setFocus = 1
                                                adjust = -1
                                            else 
                                                if #tableInfo > 1 then
                                                    if ctrl and shift then
                                                        if not focusedColumn then
                                                            setFocus = 0
                                                            adjust = -1
                                                        else
                                                            setFocus = (#tableInfo - 1) * columnAmount + focusedColumn - 1
                                                        end
                                                    else
                                                        if focusedRow == #tableInfo then
                                                            setFocus = focusedColumn
                                                            adjust = -1
                                                        else
                                                            setFocus = math.floor(focusedItem) + columnAmount - 1
                                                            
                                                            -- TODO: Needs more work, to jump to the next thing that's not a lane
                                                            local adjustFocusABit = nil
                                                            
                        
                                                            if mapping_handling.getNoteNumber(mappingType[focusedColumn]) and focusedOnVel then 
                                                                adjust = -1
                                                                setFocus = setFocus + 1
                                                            end
                                                            
                                                            if adjustFocusABit  then
                                                                setFocus = setFocus + (focusedColumn - 1)
                                                            end
                                                            --reaper.ShowConsoleMsg(math.floor((setFocus) / columnAmount) .. " - " .. focusedColumn .. " - " .. tostring(tableInfo[mappingType[focusedColumn]][math.floor((setFocus) / columnAmount) + 1]) .. "\n")
                                                        end
                                                    end
                                                end
                                                focusNextRow = nil
                                            end
                                        else
                                            setFocus = focusedItem and math.floor(focusedItem)
                                            adjust = -1
                                            -- setFocusOnNewMapping = focusBack
                                            popupGone = true
                                        end
                                    end
                                end
                        
                                if upArrow then
                                    if waitTimer() then
                                        if not focusedItem then
                                            setFocus = 1
                                            adjust = -1
                                        else
                                            if #tableInfo > 1 then
                                                if ctrl and shift then
                                                    setFocus = focusedColumn
                                                    adjust = -1
                                                else
                                                    if focusedRow == 1 then 
                                                        setFocus = ((#tableInfo - 1) * columnAmount) + focusedColumn - 1 -- totalItemAmount - columnAmount + focusedItem - 1
                                                        -- setFocus = (columnAmount)-(totalItemAmount%focusedItem) 
                                                        
                                                    else
                                                        setFocus = math.floor(focusedItem) - (columnAmount)
                                                        
                                                        if mapping_handling.getNoteNumber(mappingType[focusedColumn]) and not focusedOnVel then 
                                                            --adjustFocusABit = true 
                                                            adjust = nil
                                                            setFocus = setFocus - 1
                                                        else
                                                            adjust = -1
                                                        end
                                                    end
                                                end
                                            end
                                        end
                                    end
                                end
                            end
                            
                            if ctrl and rightArrow then
                                if shift then 
                                    setFocus = focusedRow * columnAmount - 1
                                else
                                    --if not lastTime or reaper.time_precise() - lastTime > 0.2 then
                                    if waitTimer() then
                                        if not focusedItem then
                                            setFocus = 1
                                            adjust = -1
                                        else
                                            if focusedItem == totalItemAmount then
                                                setFocus = 1
                                                adjust = -1
                                            else
                                                setFocus = math.floor(focusedItem)
                                            end
                                        end
                                        lastTime = reaper.time_precise()
                                    end
                                end
                            end
                    
                            if ctrl and leftArrow then
                                if shift then
                                    setFocus = (focusedRow - 1) * columnAmount + 1
                                    adjust = -1
                                else
                                    if waitTimer() then
                                        if not focusedItem then
                                            setFocus = 0
                                            adjust = -1
                                        else
                                            if focusedItem == 1 then
                                                setFocus = totalItemAmount - 1
                                            else
                                                setFocus = math.floor(focusedItem) - 1
                                                adjust = -1
                                            end
                                        end
                                    end
                                end
                            end
                    
                            
                            
                    
                            if (cmd or alt) and enter then
                                toggleSelectArticulationRow = true
                                setFocus = math.floor(focusedItem)
                                adjust = -1
                            end
                    
                            -- this is kind of a hack for the mouse to select toggle select a selected field
                            if cmd and mouseDown then toggleSelectMouse = true end
                    
                            if selectNewArt then
                                if selectSpecificArt then 
                                    setFocus = (selectSpecificArt - 1) * columnAmount
                                    selectSpecificArt = nil
                                else
                                    setFocus = (#tableInfo - 1) * columnAmount
                                end
                                selectNewArt = false
                            end
                    
                            if selectNewArts then
                                if newRowsAmount then
                                    setFocus = (lastRowsAmount) * columnAmount - 1
                                    -- selectedArticulations = {}
                                    -- for k = #tableInfo-1, #tableInfo - newRowsAmount + 2, -1  do
                                    --  selectedArticulations[k] = true
                                    -- end 
                                    selectNewArts = false
                                else
                                    -- setFocus = focusedItem
                                    -- adjust = -1
                                end
                            end
                    
                            -- NOT SURE WHAT THIS WAS USED FOR
                            --[[
                            if cmd and reaper.ImGui_IsKeyReleased(ctx, reaper.ImGui_Key_D()) then
                                -- setFocus = 0
                                reaper.ImGui_SetKeyboardFocusHere(ctx, 0)
                                -- reaper.ImGui_InputText(ctx,"dummy","",nil)
                                firstRow = firstSelectedArticulation
                                lastRow = firstSelectedArticulation
                                for rowKey, counter in pairs(selectedArticulations) do
                                    for _, mapping in pairs(mappingType) do
                                        if tableInfo[mapping][rowKey] then
                                            -- tableInfo[mapping][rowKey] = nil
                                        end
                                    end
                                    lastRow = rowKey
                                end
                    
                                amountDeleted = lastRow - firstRow + 1
                                for rowAfter = lastRow + 1, #tableInfo do
                                    for _, mapping in pairs(mappingType) do
                                        if tableInfo[mapping][rowAfter] then
                                            tableInfo[mapping][rowAfter - amountDeleted] =
                                                tableInfo[mapping][rowAfter]
                                            tableInfo[mapping][rowAfter] = nil
                                        end
                                    end
                                end
                                -- tableInfo[mappingType[focusedColumn]]  --[[[firstRow] = currentString
                                #tableInfo = #tableInfo - amountDeleted
                            end
                            ]]
                            
                            ----------------------------------------------------------------------
                            ----------------------------------------------------------------------
                            ----------------------------------------------------------------------
                            ----------------------------------------------------------------------
                            function updateItemFocus(row, column, itemNumber, itemOffset)
                                if reaper.ImGui_IsItemFocused(ctx) then
                                    focusedItem = itemNumber + (itemOffset and itemOffset or 0)
                                    focusedRow = row
                                    focusedColumn = column
                                    focusedColumnName = mappingType[focusedColumn]
                                    addRemoveToSelection(focusedRow)
                                    lastSelectedRow = focusedRow
                                    lastSelectedItem = focusedItem  -- probably not used
                                    return true
                                end 
                            end
                            
                            -- What a cell is worth once the typing stops.
                            --
                            -- cleared is what an emptied cell becomes. Without one it stays the empty string,
                            -- which is right for a column where empty means "nothing here" and wrong for one
                            -- that is a number: the value is typed into every selected row and sent as a MIDI
                            -- byte, so an empty string both blanks the selection and arrives at
                            -- StuffMIDIMessage as text.
                            function numberWithinMinMax(stringInput, min, max, cleared)
                                if stringInput and tonumber(stringInput) ~= nil and min and max then 
                                    local newNumber = tonumber(stringInput)
                                    if newNumber < min then
                                        return min
                                    elseif newNumber > max then
                                        return max
                                    else
                                        return newNumber
                                    end
                                elseif not stringInput or stringInput == "" then 
                                    -- This used to read a global named default, which nothing ever set, so
                                    -- every column's answer to this was thrown away and an emptied cell always
                                    -- came back as "". Spelt out rather than folded into an and/or so that a
                                    -- column could say false and still be heard.
                                    if cleared ~= nil then return cleared end
                                    return stringInput
                                else
                                    return stringInput
                                end
                            end
                            
                            
                            
                            -- NOW WE ARE ABLE TO LOOK THROUGH AND ENSURE IT's only one character. It would be great to be able to match it to a string specifically
                            if not reaper.ImGui_ValidatePtr(filterFunctionSingleCharacter, 'ImGui_Function*') then
                                filterFunctionSingleCharacter = reaper.ImGui_CreateFunctionFromEEL([[
                                    strlen(#Buf) > 1 ? ( 
                                        c = str_getchar(#Buf, 1);
                                        str_setchar(#first, 0, c);
                                        InputTextCallback_DeleteChars(0, strlen(#Buf));
                                        InputTextCallback_InsertChars(0, #first);
                                    );
                                    
                                ]])
                                reaper.ImGui_Function_SetValue_String(filterFunctionSingleCharacter, '#allowed', reaper.ImGui_InputTextFlags_CallbackEdit())
                            end
                            
                            
                            
                            function getArticulationTextFromLane(columnName, row, defaultValue)
                                if not tableInfo[row] then
                                    tableInfo[row] = {}
                                end 
                                local value, mainLane
                                if tableInfo[row].isLane and columnsToNotUseLanes[columnName] then
                                    for r = row, 1, -1 do
                                        if not tableInfo[r].isLane then
                                            value = tableInfo[r][columnName]
                                            mainLane = r
                                            break
                                        end
                                    end
                                else
                                    if tableInfo[row][columnName] then
                                        value = tableInfo[row][columnName]
                                    end
                                end 
                                
                                
                                if not value then 
                                    value = defaultValue and defaultValue or ""
                                end
                                return value, mainLane
                            end
                            
                            function setNewTableValue(row, columnName, newValue)
                                local mainLaneRow = mapping_handling.getMainLaneRow(tableInfo, columnName, row)
                                if mainLaneRow then 
                                    if not tableInfo[mainLaneRow] then tableInfo[row] = {} end
                                    tableInfo[mainLaneRow][columnName] = newValue
                                else
                                    if not tableInfo[row] then tableInfo[row] = {} end
                                    tableInfo[row][columnName] = newValue
                                end
                                undo_redo.commit({tableInfo, mapping})
                            end
                        
                            -- defaultValue is what an empty cell SHOWS; clearedTo is what it BECOMES when
                            -- the user empties it. They are the same thing for a plain number column and not
                            -- for UI Text, whose placeholder is the Position in brackets and must never be
                            -- stored as the text itself.
                            function modifyIncrement(id, columnName, row, column, same, notNumber, min, max, defaultValue, clearedTo)
                                
                                local title, mainLaneRow = getArticulationTextFromLane(columnName, row, defaultValue) 
                            
                                if mainLaneRow then reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), colorGrey) end
                                
                                local inputFlags = notNumber and reaper.ImGui_InputTextFlags_AutoSelectAll() or (reaper.ImGui_InputTextFlags_AutoSelectAll() | reaper.ImGui_InputTextFlags_CharsDecimal())
                                ret, stringInput = reaper.ImGui_InputText(ctx, "##" .. id, title, inputFlags) -- | reaper.ImGui_InputTextFlags_EnterReturnsTrue()) 
                                
                                if mainLaneRow then reaper.ImGui_PopStyleColor(ctx) end
                                
                                if ret and not mainLaneRow then  
                                    stringFix = numberWithinMinMax(stringInput, min, max, clearedTo)
                                    local counter = notNumber and 1 or 0
                                    
                                    for _, rowKey in ipairs(selectedArticulationsCountKeys) do
                                        if same or #selectedArticulationsCountKeys == 1 then
                                            setNewTableValue(rowKey, columnName, stringFix)
                                        else
                                            if notNumber then
                                                local newNumber = stringFix .. " " .. math.floor(counter * (modifierSettings and modifierSettings[columnName .. "Increment"] or 1))  
                                                setNewTableValue(rowKey, columnName, newNumber)
                                            else
                                                if stringInput and stringInput ~= "" then 
                                                    newNumber = stringFix + math.floor(modifierSettings[columnName .. "Increment"] * (counter)) 
                                                    newNumber = numberWithinMinMax(newNumber,min,max)  
                                                    setNewTableValue(rowKey, columnName, newNumber)
                                                end
                                            end
                                            if not tableInfo[rowKey].isLane then
                                                counter = counter + 1
                                            end
                                        end
                                    end
                                end
                            end
                            
                            -- A layer's colour follows its number, unless someone has picked one.
                            --
                            -- Stored rather than worked out where it is drawn, because the generated script
                            -- carries layerInfo as it stands and the surfaces read the colour back out of it.
                            -- autoColor marks the ones assigned here, so they keep following the numbering
                            -- while a colour picked in the popup stays where it was put. A colour already
                            -- stored without that mark is left alone: a map written before this cannot say
                            -- which of the two it was, and leaving it is the answer that changes nothing.
                            function layerColorFor(layerNumber)
                                if not layerInfo then layerInfo = {} end
                                local info = layerInfo[layerNumber]
                                if not info then info = {}; layerInfo[layerNumber] = info end
                                if info.color == nil or info.autoColor then
                                    info.color = colors[(layerNumber - 1) % 10 + 1]
                                    info.autoColor = true
                                end
                                return info.color
                            end

                            -- Setting a colour sets it for every layer joined to this one.
                            --
                            -- Type:1 and Type:2 are faces of one thing and only one of them is ever on
                            -- show, so two colours would be two answers to the same question.
                            function setLayerColor(layerNumber, colour)
                                if not layerInfo then layerInfo = {} end
                                local joined = dynamic_layers.connected(
                                    dynamic_layers.layersFrom(tableInfo), layerNumber, layerDisplayName)
                                for _, number in ipairs(joined) do
                                    layerInfo[number] = layerInfo[number] or {}
                                    layerInfo[number].color = colour
                                    -- Picked, so it stops following the numbering.
                                    layerInfo[number].autoColor = nil
                                end
                            end

                            -- macOS opens a colour panel with a magnifier in it, which takes a colour
                            -- from anywhere on the screen. Windows has nothing of the sort without
                            -- shipping something extra, so the button is only offered here.
                            function screenColorPickerAvailable()
                                return reaper.GetOS():find("OSX") ~= nil or reaper.GetOS():find("mac") ~= nil
                            end

                            -- Returns the colour packed the way the rest of this file holds one, or nil
                            -- when the panel was closed without choosing.
                            function pickColorFromScreen(current)
                                local r = (current >> 24) & 0xFF
                                local g = (current >> 16) & 0xFF
                                local b = (current >> 8) & 0xFF
                                -- AppleScript works in 16-bit channels
                                local script = table.concat({
                                    "set c to choose color default color {" ..
                                        (r * 257) .. ", " .. (g * 257) .. ", " .. (b * 257) .. "}",
                                    'return ((item 1 of c) as text) & "," & ((item 2 of c) as text)' ..
                                        ' & "," & ((item 3 of c) as text)',
                                }, "\n")
                                local path = os.tmpname()
                                local f = io.open(path, "w")
                                if not f then return nil end
                                f:write(script); f:close()

                                -- Hidden rather than through os.execute, which would flash a terminal.
                                -- The panel is modal, so this waits for it.
                                local out = reaper.ExecProcess('/usr/bin/osascript "' .. path .. '"', 120000)
                                os.remove(path)
                                if not out then return nil end
                                local red, green, blue = out:match("(%d+),%s*(%d+),%s*(%d+)")
                                if not red then return nil end
                                local function channel(v)
                                    return math.max(0, math.min(255, math.floor(tonumber(v) / 257 + 0.5)))
                                end
                                return (channel(red) << 24) | (channel(green) << 16) | (channel(blue) << 8) | 255
                            end

                            -- What sits behind a layer's colour box: its name, its colour, and on macOS a
                            -- way to take one off the screen. The same from the Mappings table and from
                            -- the Dynamic Layers tab, so a layer is set up the same way wherever it is met.
                            function layerSettingsPopup(id, layerNumber)
                                if not reaper.ImGui_BeginPopup(ctx, "layerSettings" .. id) then return end
                                reaper.ImGui_PushFont(ctx, font, math.ceil(appSettings.fontSize/100 * 20))
                                reaper.ImGui_Text(ctx, "Layer " .. layerNumber)
                                reaper.ImGui_PopFont(ctx)

                                if not layerInfo then layerInfo = {} end
                                layerInfo[layerNumber] = layerInfo[layerNumber] or {}

                                reaper.ImGui_TextColored(ctx, colorGrey, "Name:")
                                local shown = layerInfo[layerNumber].name or layerNumber
                                local ret, typed = reaper.ImGui_InputText(ctx, "##layerName" .. id, shown,
                                    reaper.ImGui_InputTextFlags_AutoSelectAll())
                                if ret then layerInfo[layerNumber].name = typed end

                                reaper.ImGui_TextColored(ctx, colorGrey, "Color:")
                                local colour = layerColorFor(layerNumber)
                                if screenColorPickerAvailable() then
                                    if reaper.ImGui_Button(ctx, "Pick from screen##" .. id) then
                                        local picked = pickColorFromScreen(colour)
                                        if picked then setLayerColor(layerNumber, picked) end
                                    end
                                    setToolTipFunc("Opens the macOS colour panel, whose magnifier takes a\n" ..
                                        "colour from anywhere on the screen.")
                                end

                                local gotColour, col = reaper.ImGui_ColorPicker4(ctx, "##color" .. id, colour,
                                    reaper.ImGui_ColorEditFlags_PickerHueWheel() |
                                    reaper.ImGui_ColorEditFlags_AlphaBar())
                                if gotColour and col then
                                    if col < 0 then col = col + 0x100000000 end
                                    setLayerColor(layerNumber, col)
                                end

                                if escape then reaper.ImGui_CloseCurrentPopup(ctx) end
                                reaper.ImGui_EndPopup(ctx)
                            end

                            -- Whether the selection is the whole of one layer and nothing else.
                            --
                            -- That is the case where there is nothing to move: the layer itself is what is
                            -- being renamed, so it can be renamed as it is typed.
                            function layerIsWhollySelected(layerNumber, rows)
                                local any = false
                                for r = 1, #(tableInfo or {}) do
                                    local info = tableInfo[r]
                                    if type(info) == "table" and not info.isLane
                                        and info.Title ~= nil and tostring(info.Title):match("%S") then
                                        local number = tonumber(info.Layer) or 1
                                        if number == layerNumber then
                                            any = true
                                            if not rows[r] then return false end
                                        elseif rows[r] then
                                            return false
                                        end
                                    end
                                end
                                return any
                            end

                            -- What a layer answers to in the Mappings table.
                            --
                            -- A layer with no name of its own is shown, and matched, by its number. So a map
                            -- written before layers could be named reads exactly as it did, and typing "2"
                            -- still puts a row in layer 2.
                            function layerDisplayName(layerNumber)
                                local info = layerInfo and layerInfo[layerNumber]
                                local name = info and info.name
                                if type(name) == "string" and name ~= "" then return name end
                                return tostring(layerNumber)
                            end

                            -- The layer a typed name means: the one that already answers to it, or a new one.
                            --
                            -- A new layer is put after the last number in use and renumbered into place
                            -- afterwards, so its number is where it ends up in the table rather than when it
                            -- was made.
                            function layerForName(text)
                                local layers = dynamic_layers.layersFrom(tableInfo)
                                for _, layer in ipairs(layers) do
                                    if layerDisplayName(layer.number) == text then return layer.number end
                                end

                                local highest = 0
                                for _, layer in ipairs(layers) do
                                    if layer.number > highest then highest = layer.number end
                                end
                                for key in pairs(layerInfo or {}) do
                                    local number = tonumber(key)
                                    if number and number > highest then highest = number end
                                end

                                local new = highest + 1
                                if not layerInfo then layerInfo = {} end
                                layerInfo[new] = layerInfo[new] or {}
                                layerInfo[new].name = text
                                -- No colour: it follows the number, and the number is not settled until
                                -- the rows have moved and been renumbered.
                                layerInfo[new].color = nil
                                layerInfo[new].autoColor = nil
                                return new
                            end

                            -- The Layer cell: the layer's name, not its number.
                            --
                            -- Typing a name another layer already answers to moves the row into that layer;
                            -- typing anything else starts one. A layer that had a single row therefore reads
                            -- as a rename, since the layer it leaves behind has nothing in it and goes. To
                            -- rename a layer that has several rows, use the Name field in the colour popup,
                            -- which renames the layer itself and so every row carrying it.
                            --
                            -- Taken up when the field is left rather than on each keystroke: resolving as the
                            -- user types would start a layer for every prefix of the name.
                            function modifyLayerName(id, row, column)
                                if not tableInfo[row] then tableInfo[row] = {} end
                                local layerNumber = tonumber(tableInfo[row].Layer) or 1
                                local shown = layerDisplayName(layerNumber)

                                -- Every row the name is going to apply to shows it as it is typed, so a
                                -- selection changes together instead of one cell at a time. Not the cell
                                -- being typed in: while that one is active the field owns what is in it.
                                if layerNameEditing and layerNameEditing.id ~= id
                                    and layerNameEditing.rows[row] then
                                    shown = layerNameEditing.text
                                end

                                local ret, stringInput = reaper.ImGui_InputText(ctx, "##" .. id, shown,
                                    reaper.ImGui_InputTextFlags_AutoSelectAll())

                                if ret then
                                    local rows = { [row] = true }
                                    for _, rowKey in ipairs(selectedArticulationsCountKeys) do
                                        if not tableInfo[rowKey].isLane then rows[rowKey] = true end
                                    end
                                    -- Increment is an instruction to put the selected rows in successive
                                    -- layers, so it is a move however much of a layer is selected.
                                    local whole = modify ~= "Increment"
                                        and layerIsWhollySelected(layerNumber, rows)
                                    layerNameEditing = { id = id, text = stringInput, rows = rows,
                                                         whole = whole }

                                    -- Nothing to move, so the layer is renamed as it is typed, the same as
                                    -- the Name field in the colour popup does it.
                                    if whole then
                                        local text = stringInput:match("^%s*(.-)%s*$")
                                        if text ~= "" then
                                            if not layerInfo then layerInfo = {} end
                                            layerInfo[layerNumber] = layerInfo[layerNumber] or {}
                                            layerInfo[layerNumber].name = text
                                        end
                                    end
                                end

                                if reaper.ImGui_IsItemDeactivatedAfterEdit(ctx) then
                                    local done = layerNameEditing
                                    layerNameEditing = nil
                                    if done and done.whole then
                                        undo_redo.commit({tableInfo, mapping})
                                    elseif done then
                                        -- Rows are moved only once the field is left: resolving as the name
                                        -- is typed would start a layer for every prefix of it.
                                        local text = done.text:match("^%s*(.-)%s*$")
                                        if text ~= "" and text ~= shown then
                                            local target = layerForName(text)
                                            local counter = 0
                                            for _, rowKey in ipairs(selectedArticulationsCountKeys) do
                                                if not tableInfo[rowKey].isLane then
                                                    local number = target
                                                    if modify == "Increment" and #selectedArticulationsCountKeys > 1 then
                                                        local step = (modifierSettings and modifierSettings.LayerIncrement) or 1
                                                        number = target + math.floor(step * counter)
                                                    end
                                                    setNewTableValue(rowKey, "Layer", number)
                                                    counter = counter + 1
                                                end
                                            end
                                            layerInfo = dynamic_layers.renumber(tableInfo, layerInfo)
                                            undo_redo.commit({tableInfo, mapping})
                                        end
                                    end
                                end
                            end

                            function modifyVelocity(id, columnName, row, column, min, max, itemWidth, lane, defaultModifyType)
                                local prefix
                                local modify
                                if not tableInfo[row] then
                                    tableInfo[row] = {}
                                end
                                
    
                                if tableInfo[row][columnName] then
                                    title = tableInfo[row][columnName]
                                else
                                    title = ""
                                end
                                if tableInfo[row] and tableInfo[row][columnName .. "Type"] and tableInfo[row][columnName .. "Type"] ~= "" then
                                    modify = tableInfo[row][columnName .. "Type"]
                                else
                                    modify = defaultModifyType and defaultModifyType or "Fixed"
                                end
                            
                                if modify == "Fixed" then
                                    prefix = "="
                                elseif modify == "Minimum" then
                                    prefix = ">"
                                elseif modify == "Maximum" then
                                    prefix = "<" 
                                end
                            
                                
                                
                                -- add value to both values
                                if modify == "Within" or modify == "Outside" then 
                                    if tableInfo[row][columnName .. "2"] then 
                                        title2 = tableInfo[row][columnName .. "2"]
                                    else
                                        title2 = title 
                                        tableInfo[row][columnName .. "2"] = title2
                                    end 
                                end
                                local _20 = math.ceil(appSettings.fontSize/100 * 20)
                                local _10 = math.ceil(appSettings.fontSize/100 * 10)
                                local _8 = math.ceil(appSettings.fontSize/100 * 8)
                                local _4 = math.ceil(appSettings.fontSize/100 * 4)
                                local _16 = math.ceil(appSettings.fontSize/100 * 16)
                                local _14 = math.ceil(appSettings.fontSize/100 * 14)
                                local _2 = math.ceil(appSettings.fontSize/100 * 2)
                                local callback = max == 127 and filterFunction3Characters or nil
                                
                                if modify == "Within" then -- or modify == "Outside" then 
                                    reaper.ImGui_SetNextItemWidth(ctx, itemWidth/2)
                                    ret, stringInput = reaper.ImGui_InputText(ctx, "##1 - " .. id, title, reaper.ImGui_InputTextFlags_AutoSelectAll() | reaper.ImGui_InputTextFlags_CharsDecimal() | reaper.ImGui_InputTextFlags_CallbackEdit(), callback) -- | reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                                    updateItemFocus(row, column, itemNumber,0.1) 
                                    
                                    reaper.ImGui_SameLine(ctx,itemWidth/2 - _8)
                                    reaper.ImGui_SetNextItemWidth(ctx, _20)
                                    reaper.ImGui_Text(ctx, "<>")
                                    reaper.ImGui_SameLine(ctx, itemWidth/2+_14) 
                                    
                                    reaper.ImGui_SetNextItemWidth(ctx, itemWidth/2 - _10)
                                    ret2, stringInput2 = reaper.ImGui_InputText(ctx, "##2 - " .. id, title2, reaper.ImGui_InputTextFlags_AutoSelectAll() | reaper.ImGui_InputTextFlags_CharsDecimal() | reaper.ImGui_InputTextFlags_CallbackEdit(), callback) -- | reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                                elseif modify == "Outside" then 
                                    reaper.ImGui_SetNextItemWidth(ctx, _8)
                                    reaper.ImGui_Text(ctx, "<")
                                    reaper.ImGui_SameLine(ctx, _8)
                                    
                                    reaper.ImGui_SetNextItemWidth(ctx, itemWidth/2 - _8)
                                    ret, stringInput = reaper.ImGui_InputText(ctx, "##1 - " .. id, title, reaper.ImGui_InputTextFlags_AutoSelectAll() | reaper.ImGui_InputTextFlags_CharsDecimal() | reaper.ImGui_InputTextFlags_CallbackEdit(), callback) -- | reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                                    updateItemFocus(row, column, itemNumber, 0.1)
                                    
                                    --reaper.ImGui_SameLine(ctx,tableSizes.Velocity/2)
                                    --reaper.ImGui_SetNextItemWidth(ctx, 5)
                                    --reaper.ImGui_Text(ctx, "-")
                                    
                                    reaper.ImGui_SameLine(ctx,itemWidth-_8)
                                    reaper.ImGui_SetNextItemWidth(ctx, _8)
                                    reaper.ImGui_Text(ctx, ">") 
                                    
                                    reaper.ImGui_SameLine(ctx, itemWidth/2 - _2) 
                                    reaper.ImGui_TextColored(ctx, 0x555555FF, "|")
                                    
                                    reaper.ImGui_SameLine(ctx, itemWidth/2) 
                                    reaper.ImGui_SetNextItemWidth(ctx, itemWidth/2)
                                    ret2, stringInput2 = reaper.ImGui_InputText(ctx, "##2 - " .. id, title2, reaper.ImGui_InputTextFlags_AutoSelectAll() | reaper.ImGui_InputTextFlags_CharsDecimal() | reaper.ImGui_InputTextFlags_CallbackEdit(), callback) -- | reaper.ImGui_InputTextFlags_EnterReturnsTrue()) 
                                    
                                else  
                                    reaper.ImGui_SetNextItemWidth(ctx, _10)
                                    reaper.ImGui_Text(ctx, prefix)
                                    reaper.ImGui_SameLine(ctx, _10)
                                    reaper.ImGui_SetNextItemWidth(ctx, itemWidth)
                                    ret, stringInput = reaper.ImGui_InputText(ctx, "##1 - " .. id, title, reaper.ImGui_InputTextFlags_AutoSelectAll() | reaper.ImGui_InputTextFlags_CharsDecimal() | reaper.ImGui_InputTextFlags_CallbackEdit(), callback) -- | reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                                end
                            
                                if ret then 
                                    local newNumber = numberWithinMinMax(stringInput,min,max)
                                    for rowKey, counter in pairs(selectedArticulations) do  
                                        setNewTableValue(rowKey, columnName, newNumber)
                                    end
                                end
                                if ret2 then
                                    local newNumber = numberWithinMinMax(stringInput2,min,max) 
                                    for rowKey, counter in pairs(selectedArticulations) do
                                        setNewTableValue(rowKey, columnName .. "2", newNumber or "") 
                                    end
                                end
                                if modify == "Within" or modify == "Outside" then 
                                    return true
                                end
                            end
                            
                            function parenteseTitleOverlay(column, row, ret, stringInput, title, parenteseTitle, inputX, inputY)
                                if column == focusedColumn and row == focusedRow and parenteseTitle and parenteseTitle ~= "" then
                                    if ret and stringInput then  
                                        if stringInput ~= title then 
                                            if title and tonumber(stringInput) then
                                                local offsetX = reaper.ImGui_CalcTextSize(ctx, title, 0,0)
                                                local stringW, stringH = reaper.ImGui_CalcTextSize(ctx, parenteseTitle, 0,0)
                                                offsetX = offsetX + 8
                                                stringW = stringW + 6
                                                inputY = inputY + 2
                                                --reaper.ImGui_SameLine(ctx, stringSize + 8)
                                                --reaper.ImGui_TextColored(ctx,colorGrey, parenteseTitle)
                                                reaper.ImGui_DrawList_AddRectFilled(draw_list, inputX + offsetX, inputY, inputX + offsetX + stringW, inputY + stringH + 2, theme.overlay, theme.rounding)
                                                reaper.ImGui_DrawList_AddText(draw_list, inputX + offsetX + 2, inputY, theme.text, parenteseTitle)
                                            end
                                        
                                        end
                                    end
                                end
                            end
                            
                            function modifyPitchRange(id, columnName, row, column, min, max, itemWidth, lane, defaultModifyType)
                                local title = getArticulationTextFromLane(columnName, row, defaultValue) 
                                
                                textInputIsFocused = (column == focusedColumn and row == focusedRow)
                                
                                visualTitle = allNoteValuesMap[title] -- Only using sharps 
                                
                                parenteseTitle = ""
                                if not visualTitle then 
                                else
                                    parenteseTitle = "(" .. visualTitle .. ")"
                                end
                                
                                local prefix
                                local modify
                                if not tableInfo[row] then
                                    tableInfo[row] = {}
                                end
                                
                             
                                if tableInfo[row] and tableInfo[row][columnName .. "Type"] and tableInfo[row][columnName .. "Type"] ~= "" then
                                    modify = tableInfo[row][columnName .. "Type"]
                                else
                                    modify = defaultModifyType and defaultModifyType or "Fixed"
                                end
                            
                                if modify == "Fixed" then
                                    prefix = "="
                                elseif modify == "Minimum" then
                                    prefix = ">"
                                elseif modify == "Maximum" then
                                    prefix = "<" 
                                end
                            
                                
                                
                                -- add value to both values
                                if modify == "Within" or modify == "Outside" then 
                                    title2 = getArticulationTextFromLane(columnName .. "2", row, defaultValue)  
                                    visualTitle2 = allNoteValuesMap[title2]
                                    parenteseTitle2 = ""
                                    if not visualTitle2 then 
                                    else
                                        parenteseTitle2 = "(" .. visualTitle2 .. ")"
                                    end
                                end
                                local _20 = math.ceil(appSettings.fontSize/100 * 20)
                                local _10 = math.ceil(appSettings.fontSize/100 * 10)
                                local _8 = math.ceil(appSettings.fontSize/100 * 8)
                                local _4 = math.ceil(appSettings.fontSize/100 * 4)
                                local _16 = math.ceil(appSettings.fontSize/100 * 16)
                                local _14 = math.ceil(appSettings.fontSize/100 * 14)
                                local _2 = math.ceil(appSettings.fontSize/100 * 2)
                                local callback = max == 127 and filterFunction3Characters or nil
                                local input1X, input1Y
                                local input2X, input2Y
                                
                                if modify == "Within" then -- or modify == "Outside" then 
                                    reaper.ImGui_SetNextItemWidth(ctx, itemWidth/2)
                                    ret, stringInput = reaper.ImGui_InputText(ctx, "##1 - " .. id, visualTitle, reaper.ImGui_InputTextFlags_AutoSelectAll() | reaper.ImGui_InputTextFlags_CallbackEdit(), filterFunction4Characters) -- | reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                                    input1X, input1Y = reaper.ImGui_GetItemRectMin(ctx)
                                    updateItemFocus(row, column, itemNumber,0.1) 
                                    
                                    reaper.ImGui_SameLine(ctx,itemWidth/2 - _8)
                                    reaper.ImGui_SetNextItemWidth(ctx, _20)
                                    reaper.ImGui_Text(ctx, "<>")
                                    reaper.ImGui_SameLine(ctx, itemWidth/2+_14) 
                                    
                                    reaper.ImGui_SetNextItemWidth(ctx, itemWidth/2 - _10)
                                    ret2, stringInput2 = reaper.ImGui_InputText(ctx, "##2 - " .. id, visualTitle2, reaper.ImGui_InputTextFlags_AutoSelectAll() | reaper.ImGui_InputTextFlags_CallbackEdit(), filterFunction4Characters) -- | reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                                    input2X, input2Y = reaper.ImGui_GetItemRectMin(ctx)
                                elseif modify == "Outside" then 
                                    reaper.ImGui_SetNextItemWidth(ctx, _8)
                                    reaper.ImGui_Text(ctx, "<")
                                    reaper.ImGui_SameLine(ctx, _8)
                                    
                                    reaper.ImGui_SetNextItemWidth(ctx, itemWidth/2 - _8)
                                    ret, stringInput = reaper.ImGui_InputText(ctx, "##1 - " .. id, visualTitle, reaper.ImGui_InputTextFlags_AutoSelectAll() | reaper.ImGui_InputTextFlags_CallbackEdit(), filterFunction4Characters) -- | reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                                    input1X, input1Y = reaper.ImGui_GetItemRectMin(ctx) 
                                    updateItemFocus(row, column, itemNumber, 0.1)
                                    
                                    --reaper.ImGui_SameLine(ctx,tableSizes.Velocity/2)
                                    --reaper.ImGui_SetNextItemWidth(ctx, 5)
                                    --reaper.ImGui_Text(ctx, "-")
                                    
                                    reaper.ImGui_SameLine(ctx,itemWidth-_8)
                                    reaper.ImGui_SetNextItemWidth(ctx, _8)
                                    reaper.ImGui_Text(ctx, ">") 
                                    
                                    reaper.ImGui_SameLine(ctx, itemWidth/2 - _2) 
                                    reaper.ImGui_TextColored(ctx, 0x555555FF, "|")
                                    
                                    reaper.ImGui_SameLine(ctx, itemWidth/2) 
                                    reaper.ImGui_SetNextItemWidth(ctx, itemWidth/2)
                                    ret2, stringInput2 = reaper.ImGui_InputText(ctx, "##2 - " .. id, visualTitle2, reaper.ImGui_InputTextFlags_AutoSelectAll() | reaper.ImGui_InputTextFlags_CallbackEdit(), filterFunction4Characters) -- | reaper.ImGui_InputTextFlags_EnterReturnsTrue()) 
                                    input2X, input2Y = reaper.ImGui_GetItemRectMin(ctx)
                                else  
                                    reaper.ImGui_SetNextItemWidth(ctx, _10)
                                    reaper.ImGui_Text(ctx, prefix)
                                    reaper.ImGui_SameLine(ctx, _10)
                                    reaper.ImGui_SetNextItemWidth(ctx, itemWidth)
                                    ret, stringInput = reaper.ImGui_InputText(ctx, "##1 - " .. id, visualTitle, reaper.ImGui_InputTextFlags_AutoSelectAll() | reaper.ImGui_InputTextFlags_CallbackEdit(), filterFunction4Characters) -- | reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                                    input1X, input1Y = reaper.ImGui_GetItemRectMin(ctx)
                                end
                                
                                
                                parenteseTitleOverlay(column, row, ret, stringInput, title, parenteseTitle, input1X, input1Y)
                                parenteseTitleOverlay(column, row, ret2, stringInput2, title2, parenteseTitle2, input2X, input2Y)
                            
                                if ret then 
                                    if tonumber(stringInput) ~= nil and
                                        allNoteValuesMap[tonumber(stringInput)] then
                                        startNote = tonumber(stringInput)
                                    elseif noteNameValues[stringInput] then
                                        startNote = tonumber(noteNameValues[stringInput])
                                    else
                                        startNote = nil
                                    end
                                    local newNumber = numberWithinMinMax(startNote,min,max)
                                    for rowKey, counter in pairs(selectedArticulations) do  
                                        setNewTableValue(rowKey, columnName, newNumber)
                                    end
                                end
                                if ret2 then
                                    if tonumber(stringInput2) ~= nil and
                                        allNoteValuesMap[tonumber(stringInput2)] then
                                        startNote2 = tonumber(stringInput2)
                                    elseif noteNameValues[stringInput2] then
                                        startNote2 = tonumber(noteNameValues[stringInput2])
                                    else
                                        startNote2 = nil
                                    end
                                    
                                    local newNumber = numberWithinMinMax(startNote2,min,max) 
                                    for rowKey, counter in pairs(selectedArticulations) do
                                        setNewTableValue(rowKey, columnName .. "2", newNumber or "") 
                                    end
                                end
                                if modify == "Within" or modify == "Outside" then 
                                    return true
                                end
                            end
                            
                            function makeNoteInputFit(input)
                                output = ""
                                if not isNumber(input:sub(1,2)) then 
                                    output = input:sub(1,2):upper()
                                    if not isNumber(input:sub(2,3)) and (input:sub(2,3) == "#" or input:sub(2,3):lower() == "b") then 
                                        output = output .. input:sub(2,3):lower()
                                        output = output .. input:sub(3)
                                    else
                                        output = output .. input:sub(2)
                                    end
                                else
                                    return input
                                end
                                return output 
                            end
                            
                            function modifyNotes(id, columnName, row, column, modify, defaultValue) 
                                local title = getArticulationTextFromLane(columnName, row, defaultValue) 
                                
                                textInputIsFocused = (column == focusedColumn and row == focusedRow)
                                
                                visualTitle = allNoteValuesMap[title] -- Only using sharps
                                velocityValue = visualTitle and visualTitle ~= "" and (tableInfo[row][columnName .. "Velocity"] and tableInfo[row][columnName .. "Velocity"] or 127) or nil
                                
                                
                                parenteseTitle = ""
                                if not visualTitle then 
                                else
                                    parenteseTitle = "(" .. visualTitle .. ")"
                                end
                                
                                reaper.ImGui_SetNextItemWidth(ctx, tableSizes.Note / 2)
                                --if tableInfo[row][columnName .. "Velocity"] then -- and #tableInfo[columnName .. "Velocity"] > 0 then 
                                    --reaper.ImGui_SetNextItemWidth(ctx, velocityValue and tableSizes.Note or tableSizes.Note) 
                                --else
                                --    reaper.ImGui_SetNextItemWidth(ctx, tableSizes.Note)
                                --end
                                

                                ret, stringInput = reaper.ImGui_InputText(ctx, "##" .. id, visualTitle, reaper.ImGui_InputTextFlags_AutoSelectAll() | reaper.ImGui_InputTextFlags_CallbackEdit(), filterFunction4Characters) -- ,reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                                updateItemFocus(row, column, itemNumber, 0.1)
                                
                                if focusedRow == row and focusedColumn == column and reaper.ImGui_IsItemFocused(ctx) then
                                   focusedOnVel = false
                                end
                                
                                --if velocityValue then
                                    if not (column == focusedColumn and row == focusedRow and tonumber(stringInput) ~= nil and parenteseTitle ~= "") then
                                        reaper.ImGui_SameLine(ctx,tableSizes.Note/2 - 6)
                                        reaper.ImGui_SetNextItemWidth(ctx, 20)
                                        reaper.ImGui_TextColored(ctx, colorGrey, "vel:")
                                    end
                                    reaper.ImGui_SameLine(ctx, tableSizes.Note/2+18) 
                                    reaper.ImGui_SetNextItemWidth(ctx, tableSizes.Note/2-18)
                                    velocityValueRet, velocityValueString = reaper.ImGui_InputText(ctx, "##2 - " .. id, velocityValue, reaper.ImGui_InputTextFlags_AutoSelectAll() | reaper.ImGui_InputTextFlags_CharsDecimal() | reaper.ImGui_InputTextFlags_CallbackEdit(), filterFunction3Characters) -- | reaper.ImGui_InputTextFlags_EnterReturnsTrue()) 
                                     
                                    if focusedRow == row and focusedColumn == column and reaper.ImGui_IsItemFocused(ctx) then
                                       focusedOnVel = true 
                                    end
                                    
                                    if visualTitle ~= "" and velocityValue then
                                      --  visualTitle = visualTitle .. " (" .. velocityValue .. ")"
                                    end
                                    if velocityValueRet and velocityValueString then 
                                        local velNumber = velocityValueString and tonumber(velocityValueString)
                                        if velNumber then 
                                            if velNumber < 1 then velNumber = 1 end
                                            if velNumber > 127 then velNumber = 127 end
                                        end
                                        for rowKey, counter in pairs(selectedArticulations) do                                            
                                            setNewTableValue(rowKey, columnName .. "Velocity", velNumber)
                                            --tableInfo[rowKey][columnName .. "Velocity"] = tonumber(velocityValueString)
                                        end
                                    end
                                --end
                                
                                if column == focusedColumn and row == focusedRow then
                                    if ret and stringInput then  
                                        if stringInput ~= title then 
                                            if title and tonumber(stringInput) then
                                                local stringSize = reaper.ImGui_CalcTextSize(ctx, stringInput, 0,0)
                                                reaper.ImGui_SameLine(ctx, stringSize + 8)
                                                reaper.ImGui_TextColored(ctx,colorGrey, parenteseTitle)
                                            end
                                        
                                        end
                                    end
                                end
                            
                                if ret then
                                    if tonumber(stringInput) ~= nil and
                                        allNoteValuesMap[tonumber(stringInput)] then
                                        startNote = tonumber(stringInput)
                                    elseif noteNameValues[stringInput] then
                                        startNote = tonumber(noteNameValues[stringInput])
                                    else
                                        startNote = nil
                                    end
                                    if startNote then 
                                        extraCounter = 0
                                        for rowKey, counter in pairs(selectedArticulations) do
                                            if modify == "Same" or not startNote then
                                                noteIndexValue = startNote
                                            elseif modify == "Increment" then
                                                noteIndexValue = startNote + math.floor((counter - 1) * modifierSettings[columnName .. "Increment"])
                                            elseif modify == "Chromatic" then
                                                noteIndexValue = startNote + (counter - 1)
                                            elseif modify == "White Keys" then
                                                noteIndexValue = startNote + (counter - 1) + extraCounter
                                                if allWhiteNoteValuesMap[noteIndexValue] ==
                                                    false then
                                                    extraCounter = extraCounter + 1
                                                    noteIndexValue = noteIndexValue + 1
                                                end
                                            elseif modify == "Black Keys" then
                                                noteIndexValue = startNote + (counter - 1) + extraCounter
                                                while allBlackNoteValuesMap[noteIndexValue] == false do
                                                    extraCounter = extraCounter + 1
                                                    noteIndexValue = noteIndexValue + 1
                                                end
                                            end
                                            if noteIndexValue and noteIndexValue > 127 then
                                                noteIndexValue = 127
                                            end
                                            if noteIndexValue and noteIndexValue < 0 then
                                                noteIndexValue = 0
                                            end
                                            
                                            setNewTableValue(rowKey, columnName, tonumber( noteIndexValue))
                                        end
                                    else
                                        for rowKey, counter in pairs(selectedArticulations) do  
                                            setNewTableValue(rowKey, columnName, nil)
                                        end
                                    end
                                end
                            end
                            
                            -- clearedTo is what emptying the field is worth, as in modifyIncrement: the
                            -- division is a number from 0 up, so an emptied field is the bottom of it
                            -- rather than nothing at all.
                            function evenDivided(id, columnName, row, column, clearedTo)
                                local title = getArticulationTextFromLane(columnName, row, defaultValue) 
                            
                                -- reaper.ImGui_SetNextItemWidth(ctx,50)
                                -- if tableInfo[row][columnName] then noteName = allNoteValuesMap[title] else noteName = "" end
                                -- reaper.ImGui_Text(ctx,noteName)
                                -- reaper.ImGui_SameLine(ctx,50) 
                                -- reaper.ImGui_SetNextItemWidth(ctx,40)
                                if #selectedArticulationsCountKeys == 1 then
                                    local ret, stringInput = reaper.ImGui_InputText(ctx, "##" .. id, title, reaper.ImGui_InputTextFlags_CharsDecimal()) -- | reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                                    local typed = tonumber(stringInput)
                                    if typed == nil and stringInput == "" then typed = clearedTo end
                                    if ret and typed then
                                        newNumber = typed
                                        if newNumber > 127 then
                                            newNumber = 127
                                        end
                                        if newNumber < 0 then
                                            newNumber = 0
                                        end
                                        --tableInfo[row][columnName] = newNumber
                                        setNewTableValue(row, columnName, newNumber)
                                    end
                                else
                                    if row == focusedRow and column == focusedColumn then
                                        reaper.ImGui_Text(ctx, title)
                                        reaper.ImGui_SameLine(ctx, 30)
                                        reaper.ImGui_SetNextItemWidth(ctx, 60)
                                        local ret, stringInput =
                                            reaper.ImGui_InputText(ctx, "##" .. id, nil, reaper.ImGui_InputTextFlags_CharsDecimal()) -- | reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                                        if stringInput ~= title and tonumber(stringInput) and
                                            firstSelectedArticulation == focusedRow then
                                            offset = tonumber(stringInput)
                                            maxNumber = 127 - offset
                                        elseif stringInput ~= title and tonumber(stringInput) and
                                            tonumber(stringInput) > 0 then
                                            offset = 0
                                            maxNumber = (tonumber(stringInput) / (focusedArticulationRelative - 1)) * (#selectedArticulationsCountKeys - 1)
                                        else
                                            offset = 0
                                            maxNumber = 127
                                        end
                                    else
                                        reaper.ImGui_InputText(ctx, "##" .. id, title, reaper.ImGui_InputTextFlags_CharsDecimal()) -- | reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                                    end
                            
                                    if not maxNumber then
                                        maxNumber = 127
                                    end
                            
                                    if not offset then offset = 0 end
                                    for rowKey, counter in pairs(selectedArticulations) do
                                        newNumber = math.floor((maxNumber / (#selectedArticulationsCountKeys - 1)) * (counter - 1)) + offset
                                        if newNumber > 127 then
                                            newNumber = 127
                                        end
                                        if newNumber < 0 then
                                            newNumber = 0
                                        end
                                        --tableInfo[rowKey][columnName] = newNumber
                                        setNewTableValue(rowKey, columnName, newNumber)
                                    end
                                end
                            end
                            
                            function modifyKeyboardTrigger(id, columnName, row, column)
                                if not keyboardTriggerTitles then keyboardTriggerTitles = {} end
                                
                                local title, mainLaneRow = getArticulationTextFromLane(columnName, row, defaultValue)
                                
                                if mainLaneRow then reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), colorGrey) end 
                                
                                ret, stringInput = reaper.ImGui_InputText(ctx, "##" .. id, title, reaper.ImGui_InputTextFlags_CharsUppercase() | reaper.ImGui_InputTextFlags_AutoSelectAll() | reaper.ImGui_InputTextFlags_CallbackEdit(), filterFunctionSingleCharacter) -- ,reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                                if mainLaneRow then reaper.ImGui_PopStyleColor(ctx) end
                                
                                if ret and (not lastInput or lastInput ~= stringInput) then
                                    if keyboardTableKeys[stringInput] then
                                        usedKeyboardTriggers = {}
                                        posInKeyboard = keyboardTableKeys[stringInput] 
                                        
                                        local counter = 0
                                        for _, rowKey in ipairs(selectedArticulationsCountKeys) do 
                                            addKey = keyboardTableKeysOrder[posInKeyboard+counter] 
                                            if not tableInfo[rowKey].isLane then
                                                usedKeyboardTriggers[addKey] = true  
                                                counter = counter + 1
                                            end
                                        end
                                        
                                        for rowKey = 1, #tableInfo do
                                            if usedKeyboardTriggers[tableInfo[rowKey][columnName]] then 
                                                --tableInfo[rowKey][columnName] = nil 
                                                setNewTableValue(rowKey, columnName, nil)
                                            end
                                        end
                                        
                                        local counter = 0
                                        for _, rowKey in ipairs(selectedArticulationsCountKeys) do 
                                            --tableInfo[rowKey][columnName] = addKey
                                            if not tableInfo[rowKey].isLane then  
                                                addKey = keyboardTableKeysOrder[posInKeyboard+counter] 
                                                setNewTableValue(rowKey, columnName, addKey)
                                                counter = counter + 1
                                            end
                                        end
                                    elseif stringInput == "" or stringInput == " " then 
                                        for rowKey, counter in pairs(selectedArticulations) do 
                                            --tableInfo[rowKey][columnName] = ""
                                            setNewTableValue(rowKey, columnName, "") 
                                        end
                                    end
                                    
                                    lastInput = stringInput
                                end
                            end
                            
                            function setUniqueNumberTrigger(columnName, number)
                                local usedNumbers = {}

                                if number then 
                                    if number > 0 then 
                                        local counter = 0
                                        for _, rowKey in ipairs(selectedArticulationsCountKeys) do 
                                            addKey = number + counter
                                            if not tableInfo[rowKey].isLane then
                                                usedNumbers[addKey] = true  
                                                counter = counter + 1
                                            end
                                        end
                                        
                                        for rowKey = 1, #tableInfo do
                                            if usedNumbers[tableInfo[rowKey][columnName]] then 
                                                setNewTableValue(rowKey, columnName, nil)
                                            end
                                        end
                                    end

                                    for rowKey = 1, #tableInfo do
                                        if tableInfo[rowKey][columnName] then 
                                            usedNumbers[tableInfo[rowKey][columnName]] = true
                                        end
                                    end
                                
                                    
                                    local counter = 0
                                    for _, rowKey in ipairs(selectedArticulationsCountKeys) do 
                                        if not tableInfo[rowKey].isLane then  
                                            addKey = (number and number > 0) and number+counter or 0
                                            setNewTableValue(rowKey, columnName, addKey)
                                            if number then 
                                                usedNumbers[addKey] = true
                                            end
                                            counter = counter + 1
                                        end
                                    end
                                end

                                -- fill up the rest that are missing.
                                for rowKey, art in ipairs(tableInfo) do 
                                    if not tableInfo[rowKey].isLane and not tableInfo[rowKey][columnName] then                                          
                                        for rk = 1, #tableInfo do
                                            if not usedNumbers[rk] then                                                 
                                                setNewTableValue(rowKey, columnName, rk)
                                                usedNumbers[rk] = true
                                                break
                                            end
                                        end                                        
                                    end
                                end
                            end

                            function getConflicts(columnName, row, number)
                                for rowKey = 1, #tableInfo do
                                    if rowKey ~= row and tableInfo[rowKey][columnName] == number then 
                                        return true
                                    end
                                end
                                return false
                            end

                            function getUsed(columnName)
                                local used = {}
                                for rowKey = 1, #tableInfo do
                                    if tableInfo[rowKey][columnName] then 
                                        if used[tableInfo[rowKey][columnName]] then                                     
                                            used[tableInfo[rowKey][columnName]] = used[tableInfo[rowKey][columnName]] + 1
                                        else 
                                            used[tableInfo[rowKey][columnName]] = 1
                                        end
                                    end
                                end
                                return used
                            end

                            function setNumberTrigger(columnName, number)
                                local counter = 0
                                for _, rowKey in ipairs(selectedArticulationsCountKeys) do 
                                    if not tableInfo[rowKey].isLane then  
                                        addKey = (number and number > 0) and number+counter
                                        setNewTableValue(rowKey, columnName, addKey)
                                        counter = counter + 1
                                    end
                                end
                            end

                            function modifyUniqueNumberTrigger(id, columnName, row, column)
                                
                                local title, mainLaneRow = getArticulationTextFromLane(columnName, row)
                                
                                if mainLaneRow then reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), colorGrey) end 
                                
                                ret, stringInput = reaper.ImGui_InputText(ctx, "##" .. id, title, reaper.ImGui_InputTextFlags_CharsDecimal() | reaper.ImGui_InputTextFlags_AutoSelectAll()) -- ,reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                                if mainLaneRow then reaper.ImGui_PopStyleColor(ctx) end
                                
                                if ret then 
                                    local num = stringInput
                                    if (tonumber(stringInput) and tonumber(stringInput) > 0) then
                                        num = tonumber(stringInput)
                                    else
                                        num = nil
                                    end
                                    
                                    --if (not lastInput or lastInput ~= stringInput) then

                                    setNumberTrigger(columnName, num) 
                                    
                                    --lastInput = stringInput                                    
                                end
                                return title
                            end
                            
                            -- One cell's editor, chosen by what the registry says about the column.
                            --
                            -- This replaced a chain of twenty-one branches that each named a column and
                            -- called one of the functions above with its own numbers. The numbers live in
                            -- features.lua now, beside everything else about that column.
                            --
                            -- usedStreamdeckIds is passed in rather than read: it is a local of the row
                            -- loop, so a function defined up here cannot see it.
                            function renderCellEditor(id, columnName, row, column, usedStreamdeckIds)
                                local entry = features.find(columnName)
                                local editor = entry and entry.editor
                                if not editor then return false end
                            
                                -- Numbered columns share one width, under the family name.
                                local size = tableSizes[entry.family or entry.key]
                                if editor.width == "set" then reaper.ImGui_SetNextItemWidth(ctx, size) end
                            
                                local kind = editor.kind
                                if kind == "increment" then
                                    if editor.evenDivided then
                                        if modify == "Increment" then
                                            modifyIncrement(id, columnName, row, column, false, false, editor.min, editor.max, nil, editor.default)
                                        elseif modify == "Even Divided" then
                                            evenDivided(id, columnName, row, column, editor.default)
                                        else -- same or default
                                            modifyIncrement(id, columnName, row, column, true, false, editor.min, editor.max, nil, editor.default)
                                        end
                                    elseif editor.text then
                                        local position = tableInfo[row].Position
                                        local defaultText = (position and position ~= "" and position ~= "Any")
                                            and ("(" .. position .. ")") or ""
                                        modifyIncrement(id, columnName, row, column, true, true, nil, nil, defaultText)
                                    elseif editor.sameOnly then
                                        if modify == "Same" then
                                            modifyIncrement(id, columnName, row, column, true, false, editor.min, editor.max)
                                        end
                                    else
                                        if modify == "Same" then
                                            modifyIncrement(id, columnName, row, column, true, false, editor.min, editor.max, editor.default, editor.default)
                                        elseif modify == "Increment" then
                                            modifyIncrement(id, columnName, row, column, false, false, editor.min, editor.max, editor.default, editor.default)
                                        end
                                    end
                            
                                elseif kind == "velocity" then
                                    modifyVelocity(id, columnName, row, column, editor.min, editor.max, size)
                            
                                elseif kind == "pitchRange" then
                                    modifyPitchRange(id, columnName, row, column, editor.min, editor.max, size)
                            
                                elseif kind == "notes" then
                                    modifyNotes(id, columnName, row, column, modify)
                            
                                elseif kind == "exact" then
                                    if editor.options == "legato" then
                                        modifyExact(id, columnName, row, column, legatoSelection, legatoKeys)
                                    elseif editor.options == "live" then
                                        modifyExact(id, columnName, row, column, liveArticulationSelection, liveArticulationKeys)
                                    end
                            
                                elseif kind == "exactFromTable" then
                                    modifyExactFromTable(id, columnName, row, column, getArrayOfSubarray(musicxml.articulations, "name"))
                            
                                elseif kind == "keyboardTrigger" then
                                    modifyKeyboardTrigger(id, columnName, row, column)
                            
                                elseif kind == "uniqueNumber" then
                                    local number = modifyUniqueNumberTrigger(id, columnName, row, column)
                                    -- Two rows sharing a Stream Deck number: only the first shows, so say so.
                                    if number and tonumber(number) and number > 0
                                       and usedStreamdeckIds and usedStreamdeckIds[number] and usedStreamdeckIds[number] > 1 then
                                        local x, y = reaper.ImGui_GetItemRectMin(ctx)
                                        local x2, y2 = reaper.ImGui_GetItemRectMax(ctx)
                                        reaper.ImGui_DrawList_AddRect(draw_list, x, y, x2, y2, colorRed, nil, nil, 2)
                                        setToolTipFunc("Make numbers unique, to ensure they show as expected\n.When two shares the same number, the first one will be shown")
                                    end
                                end
                                return true
                            end

                            function modifyExact(id, columnName, row, column, selections, keys, storeAsBoolean)
                                local title, mainLaneRow = getArticulationTextFromLane(columnName, row, defaultValue)
                                if storeAsBoolean then
                                    title = (title == true) and keys[1] or ""
                                end

                                if mainLaneRow then reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), colorGrey) end


                                local ret2, stringInput = reaper.ImGui_InputText(ctx, "##" .. id, title, reaper.ImGui_InputTextFlags_CharsUppercase() | reaper.ImGui_InputTextFlags_AutoSelectAll() | reaper.ImGui_InputTextFlags_CallbackEdit(), filterFunctionSingleCharacter) -- ,reaper.ImGui_InputTextFlags_EnterReturnsTrue())

                                if mainLaneRow then reaper.ImGui_PopStyleColor(ctx) end

                                if ret2 then
                                    for i, key in ipairs(keys) do
                                        if stringInput == key then
                                            local name = selections[i]
                                            for rowKey, counter in pairs(selectedArticulations) do
                                                setNewTableValue(rowKey, columnName, storeAsBoolean and true or name)
                                            end
                                            if column == focusedColumn and row == focusedRow then
                                                local width = reaper.ImGui_CalcTextSize(ctx, key,0,0)
                                                reaper.ImGui_SameLine(ctx, width+4)
                                                reaper.ImGui_Text(ctx, name:sub(2))
                                            end
                                        elseif stringInput == "" then
                                            for rowKey, counter in pairs(selectedArticulations) do
                                                setNewTableValue(rowKey, columnName, storeAsBoolean and nil or "")
                                            end
                                        end
                                    end
                                end
                                --[[
                                for i, key in ipairs(keys) do
                                    if tableInfo[row][columnName] == key then
                                        name = selections[i]
                                        local width = reaper.ImGui_CalcTextSize(ctx, key,0,0)
                                        reaper.ImGui_SameLine(ctx, width+4)
                                        reaper.ImGui_Text(ctx, name:sub(2))
                                    end
                                end]]
                            end
                            
                            function modifyExactFromTable(id, columnName, row, column, keys) 
                                
                                local title, mainLaneRow = getArticulationTextFromLane(columnName, row, defaultValue)
                                
                                if mainLaneRow then reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), colorGrey) end
                                
                                local ret2, stringInput = reaper.ImGui_InputText(ctx, "##" .. id, title, reaper.ImGui_InputTextFlags_AutoSelectAll()) -- ,reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                                
                                if mainLaneRow then reaper.ImGui_PopStyleColor(ctx) end
                                
                                if ret2 then
                                    if stringInput == "" then
                                        for rowKey, counter in pairs(selectedArticulations) do
                                            setNewTableValue(rowKey, columnName, nil)
                                            --tableInfo[row][columnName] = ""
                                        end
                                    else
                                        local matching
                                        local moreMatches
                                        for i, key in ipairs(keys) do
                                            if key:sub(0, #stringInput):lower() == stringInput:lower() then      
                                                if matching then 
                                                    moreMatches = true
                                                else
                                                    matching = key 
                                                end
                                            end
                                        end
                                        
                                        if matching and column == focusedColumn and row == focusedRow then
                                            local width = reaper.ImGui_CalcTextSize(ctx, stringInput,0,0)
                                            reaper.ImGui_SameLine(ctx, width+4)
                                            reaper.ImGui_Text(ctx, matching:sub(#stringInput + 1))
                                        end
                                        
                                        if matching and enterDown then
                                            tableInfo[row][columnName] = matching
                                            
                                            for r, val in pairs(tableInfo[row]) do
                                                if val == matching then --and row ~= r then
                                                    setNewTableValue(row, columnName, nil)
                                                    --tableInfo[row][r] = nil
                                                end
                                            end
                                        end
                                    
                                    
                                        for i, key in ipairs(keys) do
                                            if stringInput:lower() == key:lower() and (not moreMatches or (not moreMatches and enter)) then 
                                                --tableInfo[row][columnName] = key
                                                setNewTableValue(row, columnName, key)
                                                if not moreMatches then 
                                                    for k, val in pairs(tableInfo[row]) do
                                                        if val == matching then -- and row ~= k then
                                                            setNewTableValue(row, columnName, nil)
                                                            --tableInfo[row][r] = nil
                                                        end
                                                    end
                                                end
                                            end
                                        end
                                    end
                                end
                                --[[
                                for i, key in ipairs(keys) do
                                    if tableInfo[row][columnName] == key then
                                        name = selections[i]
                                        local width = reaper.ImGui_CalcTextSize(ctx, key,0,0)
                                        reaper.ImGui_SameLine(ctx, width+4)
                                        reaper.ImGui_Text(ctx, name:sub(2))
                                    end
                                end]]
                            end
                            
                            
                            ------------------------------------------------------------------------------------------
                            ------------------------------------------------------------------------------------------
                            ------------------------------------------------------------------------------------------
                            
                            -- Both sides of the text, twice over: the field pads it, and so
                            -- does the cell the field sits in.
                            local framePadX = reaper.ImGui_GetStyleVar(ctx, reaper.ImGui_StyleVar_FramePadding())
                            local cellPadX = reaper.ImGui_GetStyleVar(ctx, reaper.ImGui_StyleVar_CellPadding())
                            tableWidth, tableSizes = mapping_handling.getTableSizes(appSettings.fontSize,
                                appSettings.tableSizeTitle, appSettings.tableSizeGroup,
                                longestColumnValues(),
                                math.ceil((framePadX or 0) * 2) + math.ceil((cellPadX or 4) * 2))
                            
                    
                            tableWidth = tableWidth + ((#mappingType - 1) * 13) + (tableSizes.Play + 9) +20--+ 10 --+ 26-- + 24 + 24
    
                            --reaper.ImGui_SetCursorPosY(ctx, tableY)
                            --reaper.ImGui_SetCursorPosX(ctx, tableX + 30)
                            
                            --if not windowW then windowW = 200; windowH = 1 end
                            local childSizeW = windowW - 20 < tableWidth and windowW - 20 or tableWidth
                            tableHeight = windowH - tableY - (bottomRowSpace() + 10)
                            if reaper.ImGui_BeginChild(ctx, "tablechild2", childSizeW, tableHeight) then

                                tableFlags =
                                                reaper.ImGui_TableFlags_ScrollY()
                                                | reaper.ImGui_TableFlags_ScrollX()
                                                | reaper.ImGui_TableFlags_RowBg()
                                                | reaper.ImGui_TableFlags_NoHostExtendX()
                                                | reaper.ImGui_TableFlags_NoHostExtendY()

                                                | reaper.ImGui_TableFlags_Borders()

                                if reaper.ImGui_BeginTable(ctx, 'table1', columnAmount + 1, tableFlags) then --, tableWidth - 10, windowH - tableY - 40) then -- ,reaper.ImGui_GetTextLineHeightWithSpacing(ctx) * 20) then
                                    -- Group and Title both stay put when there is a Group
                                    -- column; it used to freeze a fixed two, so Group took
                                    -- the slot and the name scrolled away.
                                    reaper.ImGui_TableSetupScrollFreeze(ctx, features.frozenColumnCount(mappingType), 1)
                                    -- Display headers so we can inspect their interaction with borders.
                                    -- (Headers are not the main purpose of this section of the demo, so we are not elaborating on them too much. See other sections for details)
                                    reaper.ImGui_TableSetupColumn(ctx, "play", reaper.ImGui_TableColumnFlags_WidthFixed(), tableSizes.Play)
                                    
                                    for _, mappingName in ipairs(mappingType) do 
                                        local tbSize = tableSizes[mappingName]
                                        if not tbSize then                                             
                                            if mapping_handling.getNoteNumber(mappingName) then                                                
                                                tbSize = tableSizes.Note                                                                                
                                            elseif mapping_handling.getCCNumber(mappingName) then                                                
                                                tbSize = tableSizes.CC   
                                            --else
                                            --    tbSize = tableSizes.Others 
                                            end
                                        end
                                        
                                        --reaper.ImGui_TableSetupColumn(ctx, mappingName, reaper.ImGui_TableColumnFlags_WidthFixed(), tbSize)
                                    end
                                    
        
                                    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_FrameBg(), 0)
        
                                    -- reaper.ImGui_TableHeadersRow(ctx)
                                    -- Instead of calling TableHeadersRow() we'll submit custom headers ourselves
                                    reaper.ImGui_TableNextRow(ctx)--, reaper.ImGui_TableRowFlags_Headers())
        
                                    for column = 1, columnAmount  do
                                        reaper.ImGui_TableSetColumnIndex(ctx, column)
                                        -- Where this cell's content starts on screen, so the
                                        -- line between this column and the next can be found.
                                        local cellStartX, cellStartY = reaper.ImGui_GetCursorScreenPos(ctx)
                                        local column_name = mappingType[column] -- reaper.ImGui_TableGetColumnName(ctx, column) -- Retrieve name passed to TableSetupColumn()

                                        -- Drag the line at the right-hand end of a Group
                                        -- or Title heading to set its width.
                                        --
                                        -- Positioned from this column's own cell, which is
                                        -- frozen, so it holds still however far the table
                                        -- is scrolled. Taking it from the cell after this
                                        -- one did not: that cell scrolls, and the zone
                                        -- slid out from under the line with it.
                                        --
                                        -- Placed by screen position rather than by SameLine
                                        -- so it sits across the line instead of stopping
                                        -- short of it, and the cursor is put back before
                                        -- the heading is drawn.
                                        local widthSetting = features.widthSetting(column_name)
                                        local resizeWidth = tableSizes[column_name]
                                        if widthSetting and resizeWidth then
                                            local reach = 4
                                            local cellPadX = reaper.ImGui_GetStyleVar(ctx, reaper.ImGui_StyleVar_CellPadding())
                                            local lineX = cellStartX + resizeWidth + (cellPadX or 0)

                                            reaper.ImGui_SetCursorScreenPos(ctx, lineX - reach, cellStartY)
                                            reaper.ImGui_InvisibleButton(ctx, "##width" .. column_name,
                                                reach * 2, reaper.ImGui_GetFrameHeight(ctx))

                                            if reaper.ImGui_IsItemHovered(ctx) or reaper.ImGui_IsItemActive(ctx) then
                                                reaper.ImGui_SetMouseCursor(ctx, reaper.ImGui_MouseCursor_ResizeEW())
                                            end
                                            if reaper.ImGui_IsItemActive(ctx) then
                                                resizingColumn = column_name
                                                local dragX = reaper.ImGui_GetMouseDragDelta(ctx, nil, nil, reaper.ImGui_MouseButton_Left(), 0)
                                                if dragX and math.abs(dragX) >= 1 then
                                                    -- The setting is unscaled; the column is
                                                    -- drawn at fontSize per cent of it, so the
                                                    -- pixels dragged are converted back.
                                                    local perCent = (appSettings.fontSize and appSettings.fontSize > 0) and appSettings.fontSize or 100
                                                    local stored = appSettings[widthSetting] or 100
                                                    appSettings[widthSetting] = math.max(40, math.min(600, stored + dragX * 100 / perCent))
                                                    reaper.ImGui_ResetMouseDragDelta(ctx, reaper.ImGui_MouseButton_Left())
                                                end
                                            end

                                            -- Back to where the heading goes. The heading is
                                            -- drawn straight after, so the cursor is not left
                                            -- moved with nothing submitted behind it.
                                            reaper.ImGui_SetCursorScreenPos(ctx, cellStartX, cellStartY)
                                        end

                                        visualColumnName = mapping_handling.getVisualColumnName(column_name)
                                        
                                        reaper.ImGui_AlignTextToFramePadding(ctx)
                                        
                                        reaper.ImGui_Text(ctx, visualColumnName)
                                        --reaper.ImGui_TextWrapped(ctx, visualColumnName)
                                        setToolTipFunc(tipTable[column_name])
                                        
                                        -- for note held system
                                        if mapping_handling.getNoteNumber(column_name) then 
                                            local clean = mapping_handling.getNoteNumber(column_name)
                                            reaper.ImGui_SameLine(ctx)--, 38)
                                            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), colorTransparent) 
                                            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonHovered(), colorGrey)
                                            local isHeld = false
                                            for row, v in ipairs(tableInfo) do
                                                if tableInfo[row][column_name .. "Held"] then
                                                    isHeld = true
                                                end
                                            end
                                            
                                            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), isHeld and colorWhite or colorLightGrey)
                                            if reaper.ImGui_Button(ctx, "Held##" .. clean) then  
                                                for row, v in ipairs(tableInfo) do
                                                    tableInfo[row][column_name .. "Held"] = not isHeld and true or nil
                                                end
                                            end
                                            reaper.ImGui_PopStyleColor(ctx, 3)
                                            
                                            visualColumnName = visualColumnName .. " Held "
                                        end
                                        
                                        -- Title is part of every map, so it has no remove
                                        -- button; the registry is what says so now.
                                        if features.removable(column_name) then 
                                            local textSize = reaper.ImGui_CalcTextSize(ctx, visualColumnName,0,0)
                                            reaper.ImGui_SameLine(ctx, textSize)
                                            -- if reaper.ImGui_InvisibleButton(ctx, "X##"..column,xSizeW+10, xSizeH) then
                                            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), colorTransparent)
                                            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), 0xFF0000FF)
                                            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonHovered(), 0x880000FF)
                                            if reaper.ImGui_SmallButton(ctx, "X##" .. column) then
                                                undo_redo.commit({tableInfo, mapping})
                                                -- Every branch of the chain that used to
                                                -- be here did this, naming one column each.
                                                mapping[column_name] = nil
                                            end
                                            reaper.ImGui_PopStyleColor(ctx, 3)
                                        end

                                        -- Drag the right edge of the heading to set the
                                        -- column's width. Only Group and Title: their
                                        -- width is kept in a setting, which is what the
                                        -- drag writes, where every other column is sized
                                        -- to fit its contents and would have nowhere to
                                        -- keep a dragged width.
                                        -- reaper.ImGui_PopID(ctx)
                                                                        
                                        reaper.ImGui_TableSetBgColor(ctx, reaper.ImGui_TableBgTarget_CellBg(), colorDarkGrey)
                                    end

    
                                    function rowIsALane(row)
                                        return tableInfo[row] and tableInfo[row].isLane
                                    end
                                
                                    function isNotALane(typeColumn, row, defaultValue)
                                        if tableInfo[row] and tableInfo[row].isLane then
                                            reaper.ImGui_AlignTextToFramePadding(ctx)
                                            local value
                                            for r = row, 1, -1 do
                                                if not tableInfo[r].isLane then
                                                    value = tableInfo[r][typeColumn]
                                                    break
                                                end
                                            end
                                            if not value and defaultValue then value = defaultValue end
                                            if not value then value = "" end 
                                            reaper.ImGui_TextColored(ctx, colorGrey," " .. value)
                                        else
                                            return true
                                        end 
                                    end
                                    
                                    
                                    
                                    
                                    function bypassAnyArticulationScriptOnSelectedTracks(bypass)
                                        anyArticulationScriptOnSelectedTrackHasBeenBypassed = false
                                        for i = 0, reaper.CountSelectedTracks(0) - 1 do
                                            local track = reaper.GetSelectedTrack(0, i)
                                            
                                            local fxIndex
                                            local fxAmount = reaper.TrackFX_GetCount(track)
                                            for i = 0, fxAmount - 1 do
                                                _, fxName = reaper.TrackFX_GetFXName(track, i)
                                                if fxName:match("Articulation Script") ~= nil then
                                                    fxIndex = i
                                                    break
                                                end
                                            end
                                            if fxIndex then
                                                anyArticulationScriptOnSelectedTrackHasBeenBypassed = bypass
                                                reaper.TrackFX_SetEnabled(track, fxIndex, not bypass)
                                            end
                                        end 
                                    end
                                    
                                    function findNoteToPlay(row) 
                                        local sendNote = appSettings.auditionNote 
                                        local msg2 = sendNote
                                        if (tableInfo[row] and tableInfo[row]["Pitch"] and tableInfo[row]["Pitch"] ~= "") then
                                            if not tableInfo[row]["PitchType"] or tableInfo[row]["PitchType"] == "" or tableInfo[row]["PitchType"] == "Fixed" then 
                                            elseif tableInfo[row]["PitchType"] == "Minimum" then
                                                if msg2 < tableInfo[row]["Pitch"] then 
                                                    msg2 = tableInfo[row]["Pitch"]
                                                end
                                            elseif tableInfo[row]["PitchType"] == "Maximum" then
                                                if msg2 > tableInfo[row]["Pitch"] then 
                                                    msg2 = tableInfo[row]["Pitch"]
                                                end
                                            elseif tableInfo[row]["PitchType"] == "Within" then
                                                if msg2 < tableInfo[row]["Pitch"] or msg2 > tableInfo[row]["Pitch2"] then 
                                                    if msg2 < tableInfo[row]["Pitch"] then
                                                        msg2 = tableInfo[row]["Pitch"]
                                                    elseif msg2 > tableInfo[row]["Pitch2"] then
                                                        msg2 = tableInfo[row]["Pitch2"]
                                                    end
                                                end
                                            elseif tableInfo[row]["PitchType"] == "Outside" then
                                                if msg2 > tableInfo[row]["Pitch"] or msg2 < tableInfo[row]["Pitch2"] then 
                                                    if msg2 > tableInfo[row]["Pitch"] then
                                                        msg2 = tableInfo[row]["Pitch"]
                                                    elseif msg2 < tableInfo[row]["Pitch2"] then
                                                        msg2 = tableInfo[row]["Pitch2"]
                                                    end
                                                end
                                            end
                                        end
                                        return msg2
                                    end
                                    
                                    function sendANoteArticulation(row, channelOffset, triggerType) 
                                        playingArticulationId = row
                                        playingArticulationTime = reaper.time_precise() 
                                        mouseOrKeyHasTriggeredArticulation = triggerType
                                        reaper.StuffMIDIMessage(0, 0x90 + channelOffset, findNoteToPlay(row) , appSettings.auditionVelocity)
                                    end
                                    
                                    function findChannelOffset(row) 
                                        return tableInfo[row]["Channel"] and (tableInfo[row]["Channel"] - 1) or 0
                                    end
                                    
                                    if playingArticulationTime and reaper.ImGui_IsMouseReleased(ctx, 0) and mouseOrKeyHasTriggeredArticulation == "mouse" then 
                                        mouseOrKeyHasTriggeredArticulation = nil
                                    end
                                    
                                    if playingArticulationTime and reaper.ImGui_IsKeyReleased(ctx, reaper.ImGui_Key_P()) and mouseOrKeyHasTriggeredArticulation == "key" then 
                                        mouseOrKeyHasTriggeredArticulation = nil
                                    end
                                    
                                    if playingArticulationTime and reaper.time_precise() - playingArticulationTime > 1 then
                                        if not mouseOrKeyHasTriggeredArticulation then
                                            if playingArticulationTime then 
                                                reaper.StuffMIDIMessage(0, 0x80 + findChannelOffset(playingArticulationId), findNoteToPlay(playingArticulationId) , 64) 
                                                playingArticulationId = nil
                                                playingArticulationTime = nil 
                                                unbypassAnyArticulationMapTime = reaper.time_precise()
                                            end 
                                        end
                                    end
                                    
                                    if anyArticulationScriptOnSelectedTrackHasBeenBypassed and unbypassAnyArticulationMapTime then
                                        if reaper.time_precise() - unbypassAnyArticulationMapTime > 0.1 then
                                            bypassAnyArticulationScriptOnSelectedTracks(false)
                                            unbypassAnyArticulationMapTime = nil
                                        end
                                    end
                                    
                                    function sendArticulation(row, triggerType)
                                        
                                        bypassAnyArticulationScriptOnSelectedTracks(true)
                                        if playingArticulationId then
                                            reaper.StuffMIDIMessage(0, 0x80 + findChannelOffset(playingArticulationId) , findNoteToPlay(playingArticulationId) , 64)
                                        end
                                        
                                        local channelOffset = findChannelOffset(row) 
                                        for column = 1, columnAmount do 
                                            columnName = mappingType[column]
                                            if mapping_handling.getNoteNumber(columnName) then  
                                                -- Asked of the value rather than of the cell: a cell emptied before
                                                -- this was fixed holds "", which is true in Lua and is not a byte.
                                                local msg2 = tonumber(tableInfo[row][columnName])
                                                local heldNote = tableInfo[row][columnName .. "Held"]
                                                if msg2 then 
                                                    local msg3 = tonumber(tableInfo[row] and tableInfo[row][columnName.. "Velocity"]) or 127
                                                    reaper.StuffMIDIMessage(0, 0x90 + channelOffset, msg2, msg3)
                                                    if not heldNote then 
                                                        reaper.StuffMIDIMessage(0, 0x80 + channelOffset, msg2, msg3)
                                                    end
                                                end
                                            elseif mapping_handling.getCCNumber(columnName) then 
                                                local msg2 = mapping_handling.getCCNumber(columnName)
                                                local msg3 = tonumber(tableInfo[row][columnName])
                                                if msg2 and msg3 then 
                                                    reaper.StuffMIDIMessage(0, 0xB0 + channelOffset, msg2, msg3)
                                                end
                                            end
                                        end
                                        
                                        sendANoteArticulation(row, channelOffset, triggerType)
                                        
                                        for column = 1, columnAmount do 
                                            columnName = mappingType[column]
                                            if mapping_handling.getNoteNumber(columnName) then  
                                                local msg2 = tonumber(tableInfo[row][columnName])
                                                if msg2 then 
                                                    reaper.StuffMIDIMessage(0, 0x80 + channelOffset, msg2, 64) 
                                                end
                                            end
                                        end
                                        
                                    end
                                    
                                    
                                    for row = 1, #tableInfo do
                                        
                                        --reaper.ImGui_TableNextRow(ctx) 
                                        
                                        reaper.ImGui_TableNextRow(ctx)
                                        
                                        
                                        reaper.ImGui_TableSetColumnIndex(ctx, 0)
                                        reaper.ImGui_InvisibleButton(ctx, "play" .. row, tableSizes.Play ,tableSizes.Play)
                                        local isHovered = reaper.ImGui_IsItemHovered(ctx)
                                        
                                        if not mouseOrKeyHasTriggeredArticulation then 
                                            if (isHovered and reaper.ImGui_IsMouseClicked(ctx, 0)) then 
                                                sendArticulation(row, "mouse")
                                            end
                                            
                                            if (row == focusedRow and cmd and ctrl and reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_P()) and not shift and not cmd) then
                                                sendArticulation(focusedRow, "key") 
                                            end
                                        end
                                        setToolTipFunc("Play articulation by pressing with mouse or super+ctrl+p for the top selected articulation.")
                                        
                                        
                                        local color = isHovered and colorLightGrey or colorGrey
                                        if playingArticulationId and playingArticulationId == row then
                                            color = colorWhite
                                        end
                              
                                        
                                        posX, posY = reaper.ImGui_GetItemRectMin(ctx)
                                        posXFix = posX + math.ceil(tableSizes.Play/20 * 10)
                                        posYFix = posY + math.ceil(tableSizes.Play/20 * 12)
                                        
                                        reaper.ImGui_DrawList_AddCircle(draw_list, posXFix, posYFix, math.ceil(tableSizes.Play/20 * 8), color, 3, math.ceil(tableSizes.Play/20 * 2))
                                        --reaper.ImGui_DrawList_AddText(draw_list, posXFix, posYFix, colorLightGrey,row)
                                        
                                        local usedStreamdeckIds = getUsed("SD")
                                        
                                        for column = 1, columnAmount do
                                        
                                        
                                        
                                            id = row .. ":" .. column
                                            itemNumber = (row - 1) * (columnAmount) + column
                                            reaper.ImGui_TableSetColumnIndex(ctx, column)
                                            columnName = mappingType[column]
                                            modify = modifierSettings[columnName] and modifierSettings[columnName] or "same"
                                            --modify = tableInfo[row][columnName .. "Type"] and tableInfo[row][columnName .. "Type"] or "Same"
                                            if columnName == "Title" then 
                                                reaper.ImGui_SetNextItemWidth(ctx, tableSizes.Title)
                                                --if isNotALane(columnName, row) then
                                                    if modify == "Same" then
                                                        modifyIncrement(id, columnName, row, column, true, true)
                                                    elseif modify == "Increment" then
                                                        modifyIncrement(id, columnName, row, column, false, true)
                                                    end
                                                --end
                                                
                                                dropFiles("articulation", row)
                                            elseif columnName == "Group" then
                                                reaper.ImGui_SetNextItemWidth(ctx, tableSizes.Group)
                                                --if isNotALane(columnName, row) then
                                                    if modify == "Same" then
                                                        modifyIncrement(id, columnName, row, column, true, true)
                                                    elseif modify == "Increment" then
                                                        modifyIncrement(id, columnName, row, column, false, true)
                                                    end
                                                --end
                                            elseif columnName == "Layer" then
                                                
                                                -- we insert color picker before to ensure navigation works
                                                --if not tableInfo[row] then tableInfo[row] = {} end
                                                --if not tableInfo[row][columnName] then tableInfo[row][columnName] = 1 end
                                                
                                                --reaper.ShowConsoleMsg(tableSizes.Layer .. "\n")
                                                reaper.ImGui_SetNextItemWidth(ctx, tableSizes.Layer - layerSwatchSpace())
                                                --if isNotALane(columnName, row, 1) then 
                                                    
                                                    if not tableInfo[row] then tableInfo[row] = {} end
                                                    local layerNumber = tonumber(tableInfo[row][columnName]) or 1 
                                                    
                                                    if not layerInfo then layerInfo = {} end
                                                    if not layerInfo[layerNumber] then layerInfo[layerNumber] = {} end
                                                    local layerColor = layerColorFor(layerNumber)
                                                    local layerName = layerInfo[layerNumber].name or layerNumber
                                                    
                                                    modifyLayerName(id, row, column)

                                                    local w, h = reaper.ImGui_GetItemRectSize(ctx)
                                                    local x, y = reaper.ImGui_GetItemRectMin(ctx)

                                                    -- The box is drawn, not laid out, so it takes up no
                                                    -- room of its own and the column -- which sizes itself
                                                    -- to the widest item in it -- stopped at the end of the
                                                    -- field, leaving the box hanging over the next column.
                                                    -- This claims the space it is drawn in.
                                                    reaper.ImGui_SameLine(ctx, 0, 0)
                                                    reaper.ImGui_Dummy(ctx, 20, 1)
                                                    local posX = x + w
                                                    local posY = y + 3
                                                    local posX2 = posX + 16
                                                    local posY2 = posY + 16
    
                                                    reaper.ImGui_DrawList_AddRectFilled(draw_list, posX, posY, posX2, posY2, layerColor, 4)
                                                    if mouse_pos_x >= posX and mouse_pos_x <= posX2 and mouse_pos_y >= posY and mouse_pos_y <= posY2 and mouseRelease then 
                                                        reaper.ImGui_OpenPopup(ctx, "layerSettings" .. id)
                                                    end
                                                    
                                                    layerSettingsPopup(id, layerNumber)
                                                    
                                                    
                                                
                                                --end
                                                
                                                
                                            
                                            else
                                                renderCellEditor(id, columnName, row, column, usedStreamdeckIds)
                                            end
                                            -- elseif column > 3 then 
                                            --  reaper.ImGui_SetNextItemWidth(ctx,90)
                                            -- reaper.ImGui_InputText(ctx, "##"..id, nil,reaper.ImGui_InputTextFlags_CharsDecimal() | reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                                            -- end 
        
                                            if setFocus then 
                                                if not setFocus or setFocus == itemNumber then
                                                --reaper.ShowConsoleMsg(setFocus .. " - " .. tostring(adjust) .. "\n")
                                                    reaper.ImGui_SetKeyboardFocusHere(ctx, 0)
                                                    if adjust then
                                                        reaper.ImGui_SetKeyboardFocusHere(ctx, -1)
                                                        
                                                        adjust = nil
                                                    end
                                                    setFocus = nil
                                                end
                                            end
                                            
                                            
        
                                            function addRemoveToSelection(newKey)
                                                if setFocusOnNewMapping then
                                                    setFocusOnNewMapping = nil
                                                elseif moveRow then
                                                    moveRow = nil
                                                elseif not lastSelectedRow then
                                                    selectedArticulations[newKey] = true
                                                elseif toggleSelectArticulationRow then
                                                    selectedArticulations[newKey] = not selectedArticulations[newKey]
                                                    toggleSelectArticulationRow = false
                                                elseif toggleSelectMouse then
                                                    if mouseRelease then
                                                        if lastSelectedRow == newKey then
                                                            selectedArticulations[newKey] = not selectedArticulations[newKey]
                                                        end
                                                        toggleSelectMouse = false
                                                    end
                                                elseif lastSelectedRow ~= newKey then
                                                    if ctrl and alt then
                                                    elseif cmd and not addNewArticulation then
                                                        selectedArticulations[newKey] = not selectedArticulations[newKey]
                                                    elseif shift then
                                                        if tab then
                                                            if not selectedArticulations[newKey] then
                                                                selectedArticulations[lastSelectedRow] = false
                                                                selectedArticulations[newKey] = true
                                                            end
                                                        else
                                                            if lastSelectedRow > newKey then
                                                                for k = newKey, lastSelectedRow do
                                                                    selectedArticulations[k] = true
                                                                end
                                                            else
                                                                for k = lastSelectedRow, newKey do
                                                                    selectedArticulations[k] = true
                                                                end
                                                            end
                                                        end
                                                    else 
                                                        if tab and selectedArticulations[newKey] then
                                                            -- We do nothing as we want the current articulations to be selected
                                                        else
                                                            selectedArticulations = {}
                                                            selectedArticulations[newKey] = true
                                                            -- if adding multiple new articulations, then select all of them
                                                            -- BUG: The above seems to not work
                                                            if newRowsAmount then
                                                                for k = newKey + 1, newKey +
                                                                    newRowsAmount do
                                                                    selectedArticulations[k] = true
                                                                end
                                                                newRowsAmount = false
                                                            end
                                                            
                                                            addNewArticulation = nil
                                                        end
                                                    end
                                                end
                                                
        
                                                local sortedKeys = {}
                                                for key, value in pairs(selectedArticulations) do
                                                    if value then
                                                        table.insert(sortedKeys, key)
                                                    end
                                                end
                                                table.sort(sortedKeys)
                                                selectedArticulationsCountKeys = {}
                                                for counter, rowKey in pairs(sortedKeys) do
                                                    selectedArticulations[rowKey] = counter
                                                    selectedArticulationsCountKeys[counter] = rowKey
                                                end
        
                                                for rowKey, i in pairs(selectedArticulations) do
                                                    if i == 1 then
                                                        firstSelectedArticulation = rowKey -- used for velocity
                                                    elseif rowKey == focusedRow then
                                                        focusedArticulationRelative = i -- used for velocity
                                                    end
                                                end
        
                                                if #sortedKeys == 0 then
                                                    selectedArticulations[focusedRow] = 1
                                                    --#selectedArticulationsCountKeys = 1
                                                else
                                                    --#selectedArticulationsCountKeys = #sortedKeys
                                                end
                                                if focusedRow and focusedColumn then
                                                    if tableInfo[mappingType[focusedColumn]] and tableInfo[focusedRow][mappingType[focusedColumn]] then
                                                        currentString = tableInfo[focusedRow][mappingType[focusedColumn]]
                                                    end
                                                end
                                            end
        
                                            if reaper.ImGui_IsItemFocused(ctx) then 
                                                focusedItem = itemNumber
                                                focusedRow = row
                                                focusedColumn = column
                                                focusedColumnName = mappingType[focusedColumn]
                                                addRemoveToSelection(focusedRow)
                                                lastSelectedRow = focusedRow
                                                lastSelectedItem = focusedItem -- probably not used
                                            end
                                            
                                            
        
                                            if setFocusOnNewMapping then
                                                if focusedRow == row and setFocusOnNewMapping == mappingType[column + 1] then
                                                    reaper.ImGui_SetKeyboardFocusHere(ctx, 0)
                                                    reaper.ImGui_SetKeyboardFocusHere(ctx, -1)
                                                end
                                            end
        
                                            if selectedArticulations[row] then
                                                reaper.ImGui_TableSetBgColor(ctx, reaper.ImGui_TableBgTarget_CellBg(), 0x4d4db366)
                                            end
                                        end
        
                                    end
                                    reaper.ImGui_PopStyleColor(ctx)
                                    
                                    tableEndPosY = reaper.ImGui_GetCursorPosY(ctx) 
                                    reaper.ImGui_EndTable(ctx)

                                    -- Letting go, handled here rather than in the heading
                                    -- being dragged: a column removed mid-drag takes its
                                    -- own heading with it, and the drag would never end.
                                    if resizingColumn and not reaper.ImGui_IsMouseDown(ctx, reaper.ImGui_MouseButton_Left()) then
                                        local setting = features.widthSetting(resizingColumn)
                                        if setting and appSettings[setting] then
                                            appSettings[setting] = math.floor(appSettings[setting] + 0.5)
                                            saveAppSettings()
                                        end
                                        resizingColumn = nil
                                    end
                                end
                              reaper.ImGui_EndChild(ctx)
                            end 
                        else
                            tableHeight = 0
                            --reaper.ShowConsoleMsg("hej\n")
                            --tableEndPosY = reaper.ImGui_GetCursorPosY(ctx) 
                        end
                        
                        reaper.ImGui_SameLine(ctx)
                        tableWidthFromTable = reaper.ImGui_GetCursorPosX(ctx)
                        --tableWidth = reaper.ImGui_GetCursorPosX(ctx)
                        reaper.ImGui_NewLine(ctx)

                        
                        reaper.ImGui_EndTabItem(ctx)
                    else
                        setToolTipFunc("Use cmd+alt+1 to select tab")
                    end

                    -----------------------------------------------------------------
                    -------------------------NEW TAB---------------------------------
                    -----------------------------------------------------------------

                    -- Which layers each articulation lets through.
                    --
                    -- Layers are a chain: layer 1 is always there, and every layer after it
                    -- can be switched off by an articulation in a layer before it, never by
                    -- one after. So a row only needs a column for the layers that follow it,
                    -- and the lower left of the table is empty on purpose.
                    --
                    -- Everything starts on, which is what every script already does, so a map
                    -- that never comes here behaves exactly as before.
                    openDynamicLayersTab = checkShortCut("5", true, false, false, true)
                    settingsTabFlag = openDynamicLayersTab and reaper.ImGui_TabItemFlags_SetSelected() or nil
                    if reaper.ImGui_BeginTabItem(ctx, 'Dynamic Layers', openDynamicLayersTab, settingsTabFlag) then
                        setToolTipFunc("Use cmd+alt+5 to select tab")
                        scriptShared = false

                        -- The boxes are drawn rather than taken from ImGui_Checkbox.
                        --
                        -- A checkbox only reports a click once the button is let go, so a
                        -- value could never be dragged across its neighbours: by the time
                        -- the first box answered, the drag was already over. This reserves
                        -- the space, draws the box, and says whether the mouse is over it,
                        -- leaving the clicking to the caller -- which acts on mouse down.
                        local function dynamicLayerBox(id, ticked, grey, border, partial, faded)
                            local size = 16
                            local x, y = reaper.ImGui_GetCursorScreenPos(ctx)
                            reaper.ImGui_InvisibleButton(ctx, id, size, size)
                            -- AllowWhenBlockedByActiveItem, or the drag cannot work at all:
                            -- once the first box is pressed ImGui holds it active, and every
                            -- other item reads as not hovered until the button is let go --
                            -- which is exactly the span a drag happens in.
                            local hovered = reaper.ImGui_IsItemHovered(ctx,
                                reaper.ImGui_HoveredFlags_AllowWhenBlockedByActiveItem())
                            local frame = hovered and colorDarkGrey or colorBlack
                            reaper.ImGui_DrawList_AddRectFilled(draw_list, x, y, x + size, y + size, frame, 3)
                            -- The border is the layer's own colour, so the rows belonging to
                            -- one layer read as a block. The layer's own box is drawn dimmer
                            -- throughout, so it reads as a summary of the column rather than
                            -- another thing to set.
                            reaper.ImGui_DrawList_AddRect(draw_list, x, y, x + size, y + size,
                                border or (grey and colorDarkGrey or colorLightGrey), 3)
                            if not ticked and faded then
                                -- Off for this articulation, but another in the same layer
                                -- still shows the column, so the layer is not done away
                                -- with -- just not available here.
                                reaper.ImGui_DrawList_AddRectFilled(draw_list,
                                    x + 4, y + 4, x + size - 4, y + size - 4, colorDarkGrey, 2)
                            end
                            if ticked then
                                local mark = grey and colorGrey or colorWhite
                                if partial then
                                    -- Half the square, cut corner to corner: some of the
                                    -- articulations in this layer show the column and some
                                    -- of them do not.
                                    reaper.ImGui_DrawList_AddTriangleFilled(draw_list,
                                        x + 4, y + 4, x + size - 4, y + 4, x + 4, y + size - 4, mark)
                                else
                                    reaper.ImGui_DrawList_AddRectFilled(draw_list,
                                        x + 4, y + 4, x + size - 4, y + size - 4, mark, 2)
                                end
                            end
                            return hovered
                        end

                        -- The layer's colour, next to its name, and a picker behind it.
                        local function dynamicLayerColorButton(id, layerNumber)
                            local size = 14
                            local x, y = reaper.ImGui_GetCursorScreenPos(ctx)
                            reaper.ImGui_InvisibleButton(ctx, id, size + 4, size)
                            local hovered = reaper.ImGui_IsItemHovered(ctx)
                            local color = layerColorFor(layerNumber)
                            reaper.ImGui_DrawList_AddRectFilled(draw_list, x, y + 1, x + size, y + size + 1,
                                color, 4)
                            if hovered then
                                reaper.ImGui_DrawList_AddRect(draw_list, x, y + 1, x + size, y + size + 1,
                                    colorWhite, 4)
                                setToolTipFunc("Colour of this layer")
                            end
                            if hovered and mouseRelease then
                                reaper.ImGui_OpenPopup(ctx, "layerSettings" .. id)
                            end
                            layerSettingsPopup(id, layerNumber)
                            return color
                        end

                        -- What a box says when the mouse is over it: the layer it lets
                        -- through, by its colour and its name, and then what is in it.
                        local function dynamicLayerTip(layerNumber, name, colour, articulations)
                            if reaper.ImGui_BeginTooltip(ctx) then
                                local size = 12
                                local x, y = reaper.ImGui_GetCursorScreenPos(ctx)
                                reaper.ImGui_Dummy(ctx, size, size)
                                reaper.ImGui_DrawList_AddRectFilled(draw_list,
                                    x, y + 2, x + size, y + size + 2, colour, 3)
                                reaper.ImGui_SameLine(ctx)
                                reaper.ImGui_TextColored(ctx, colorGrey, name)
                                for _, title in ipairs(articulations) do
                                    reaper.ImGui_Text(ctx, title)
                                end
                                reaper.ImGui_EndTooltip(ctx)
                            end
                        end

                        -- The box at the right of the first column, for a whole row at once.
                        --
                        -- Put at a fixed place in the cell rather than after the name, so the
                        -- boxes of every row line up down the edge of the column. The column
                        -- is made wide enough for the longest name and this besides.
                        local function dynamicLayerRowBox(id, any, all, at)
                            reaper.ImGui_SameLine(ctx, at)
                            return dynamicLayerBox(id, any, true, nil, any and not all)
                        end

                        -- Which row the mouse was over. Column 0 is drawn before the boxes
                        -- of its own row, so the name cannot know yet whether one of them is
                        -- about to be hovered: it goes by what was hovered last frame, which
                        -- at frame rate is not something you can see.
                        local hoveredRowWas = dynamicLayersHoveredRow
                        dynamicLayersHoveredRow = nil

                        -- A bar behind a row's name, for the row the mouse is in. Drawn
                        -- before the text so the text lands on top of it.
                        local function dynamicLayerRowName(label, key, draw)
                            local lit = (hoveredRowWas == key)
                            if lit then
                                -- across the rest of the column, not just the text, so the
                                -- row reads as one thing all the way to its box
                                local tx, ty = reaper.ImGui_GetCursorScreenPos(ctx)
                                local across = reaper.ImGui_GetContentRegionAvail(ctx) or 0
                                local _, th = reaper.ImGui_CalcTextSize(ctx, label, 0, 0)
                                reaper.ImGui_DrawList_AddRectFilled(draw_list,
                                    tx - 4, ty - 2, tx + across, ty + th + 2, colorRowHighlight, 3)
                            end
                            draw(label, lit)
                        end

                        if not dynamicLayersCollapsed then dynamicLayersCollapsed = {} end

                        -- A tick can be dragged across the boxes that follow it. The value
                        -- being applied is the one the first box was set to, and it lasts
                        -- until the button is let go, wherever that happens.
                        if dynamicLayersPainting and not reaper.ImGui_IsMouseDown(ctx, 0) then
                            dynamicLayersPainting = false
                        end

                        local layers = dynamic_layers.layersFrom(tableInfo)
                        if #layers < 2 then
                            reaper.ImGui_TextColored(ctx, colorGrey,
                                "Add a Layer column and give articulations more than one layer to use this.")
                        else
                            reaper.ImGui_TextColored(ctx, colorGrey,
                                "Tick a layer to let an articulation show it. Everything starts ticked.")

                            if reaper.ImGui_Checkbox(ctx, "One dimensioned layers",
                                    appSettings.dynamicLayersOneDimensional) then
                                appSettings.dynamicLayersOneDimensional =
                                    not appSettings.dynamicLayersOneDimensional
                                saveAppSettings()
                            end
                            setToolTipFunc("A layer settles only the step after it, the way most of the\n" ..
                                "Synchron libraries are built. Off, it speaks about everything that follows it.")

                            reaper.ImGui_SameLine(ctx)
                            if reaper.ImGui_Checkbox(ctx, "Hide last layer from table",
                                    appSettings.dynamicLayersHideLastLayer) then
                                appSettings.dynamicLayersHideLastLayer =
                                    not appSettings.dynamicLayersHideLastLayer
                                saveAppSettings()
                            end
                            setToolTipFunc("The last step has nothing after it to speak about, so its rows\n" ..
                                "hold no boxes at all.")

                            reaper.ImGui_NewLine(ctx)

                            -- One column per layer that can be spoken about, which is every
                            -- layer but the first: nothing can hide layer 1.
                            local columns = {}
                            for i = 2, #layers do columns[#columns + 1] = layers[i] end

                            local flags = reaper.ImGui_TableFlags_RowBg() |
                                          reaper.ImGui_TableFlags_Borders() |
                                          reaper.ImGui_TableFlags_ScrollX() |
                                          reaper.ImGui_TableFlags_ScrollY() |
                                          reaper.ImGui_TableFlags_NoHostExtendX()
                            -- Stop short of the row of buttons at the bottom of the window,
                            -- the way the mappings table does, so they are never pushed off.
                            local dynamicLayersHeight = math.max(60,
                                (windowH or 0) - reaper.ImGui_GetCursorPosY(ctx) - (bottomRowSpace() + 10))
                            -- Every column is as wide as the longest thing in it, so a name
                            -- is never cut off and a short one takes no more room than it
                            -- needs. A collapsed layer's articulations are not on screen, so
                            -- they are not measured either.
                            local function textW(text)
                                return (reaper.ImGui_CalcTextSize(ctx, text, 0, 0))
                            end
                            local cellPad = reaper.ImGui_GetStyleVar(ctx, reaper.ImGui_StyleVar_CellPadding())
                            local pad = math.ceil((cellPad or 4) * 2) + 4
                            local nameOf = function(number)
                                local info = layerInfo and (layerInfo[number] or layerInfo[tostring(number)])
                                return (info and info.name) or ("Layer " .. number)
                            end

                            -- Worked out once, not per cell: every cell asks about them.
                            local groups = dynamic_layers.groups(layers, nameOf)


                            -- Which layers a given layer is allowed to speak about at all.
                            --
                            -- Two rules always: only the layers after it, and never another
                            -- face of its own set. One-dimensional adds a third -- no further
                            -- than the end of the step that follows its own.
                            -- Asked once per layer per frame and then remembered: the walk
                            -- below asks for the same layers again and again.
                            local targetsCache = {}
                            local function targetsFor(layerNumber)
                                if targetsCache[layerNumber] then return targetsCache[layerNumber] end
                                local reach
                                if appSettings.dynamicLayersOneDimensional then
                                    reach = {}
                                    for _, number in ipairs(dynamic_layers.oneDimensionalTargets(
                                            layers, groups, layerNumber)) do
                                        reach[number] = true
                                    end
                                end
                                local allowed = {}
                                for _, target in ipairs(columns) do
                                    if target.number > layerNumber
                                        and not dynamic_layers.joined(nameOf(layerNumber), nameOf(target.number))
                                        and (reach == nil or reach[target.number]) then
                                        allowed[target.number] = true
                                    end
                                end
                                targetsCache[layerNumber] = allowed
                                return allowed
                            end

                            local articulationCountOf = {}
                            for _, entry in ipairs(layers) do
                                articulationCountOf[entry.number] = #entry.articulations
                            end

                            -- Whether the column can still be got at from this articulation
                            -- along some path of ticks, which makes an untick here count for
                            -- nothing: a tick wins over an untick.
                            --
                            -- The whole way down, not one layer at a time. Vel. range lets the
                            -- Articulation layer through, whose Long notes lets Type:2 through,
                            -- whose Cantabile lets Vibrato:1 through, whose XF vibrato lets XF
                            -- vibrato:2 through -- so Vel. range unticking XF vibrato:2 settles
                            -- nothing at all, four layers up the chain, and its boxes in that
                            -- column are shaded to say so.
                            --
                            -- The first step is this articulation's own ticks. After that it is
                            -- any articulation of the layer reached, since which one will be
                            -- picked is not a thing the table knows.
                            local function overriddenBetween(fromLayer, articulation, target)
                                local reached, queue = {}, {}
                                local fromHere = targetsFor(fromLayer)
                                for _, candidate in ipairs(layers) do
                                    local step = candidate.number
                                    if step ~= target and fromHere[step]
                                        and not dynamic_layers.hides(layerInfo, fromLayer,
                                            articulation, step) then
                                        reached[step] = true
                                        queue[#queue + 1] = step
                                    end
                                end

                                local at = 1
                                while at <= #queue do
                                    local step = queue[at]
                                    at = at + 1
                                    local onward = targetsFor(step)
                                    for _, candidate in ipairs(layers) do
                                        local next_ = candidate.number
                                        if onward[next_] and not reached[next_]
                                            and dynamic_layers.anyShows(layerInfo, step,
                                                articulationCountOf[step] or 0, next_) then
                                            if next_ == target then return true end
                                            reached[next_] = true
                                            queue[#queue + 1] = next_
                                        end
                                    end
                                end
                                return false
                            end

                            -- What each layer holds, for the tooltips. A box says whether a
                            -- layer gets through; this says what that layer is, which is the
                            -- one thing the table never shows -- the column heading gives the
                            -- name and a folded layer gives nothing at all.
                            local articulationsIn = {}
                            for _, layer in ipairs(layers) do
                                local names = {}
                                for _, art in ipairs(layer.articulations) do
                                    if #names == 15 then
                                        names[#names + 1] = "and " ..
                                            (#layer.articulations - 15) .. " more"
                                        break
                                    end
                                    names[#names + 1] = art.title ~= "" and art.title
                                        or ("(row " .. art.row .. ")")
                                end
                                articulationsIn[layer.number] = names
                            end

                            local namesWidth = textW("Layers")
                            for _, layer in ipairs(layers) do
                                -- the colour button and the name
                                namesWidth = math.max(namesWidth, 22 + textW(nameOf(layer.number)))
                                if not dynamicLayersCollapsed[layer.number] then
                                    for _, art in ipairs(layer.articulations) do
                                        local title = art.title ~= "" and art.title or ("(row " .. art.row .. ")")
                                        namesWidth = math.max(namesWidth, textW("    " .. title))
                                    end
                                end
                            end

                            -- The row boxes line up down the edge of the column, so the column
                            -- holds the longest name and that besides. Both come off the one
                            -- number, or the boxes would sit over the names or past the edge.
                            local rowBoxAt = namesWidth + 14
                            local firstWidth = rowBoxAt + 16

                            if reaper.ImGui_BeginTable(ctx, 'dynamicLayersTable', #columns + 1, flags,
                                    0, dynamicLayersHeight) then
                                reaper.ImGui_TableSetupScrollFreeze(ctx, 1, 1)
                                reaper.ImGui_TableSetupColumn(ctx, "Layers",
                                    reaper.ImGui_TableColumnFlags_WidthFixed(), firstWidth + pad)
                                for _, layer in ipairs(columns) do
                                    local heading = nameOf(layer.number)
                                    -- Never narrower than the box it has to hold.
                                    reaper.ImGui_TableSetupColumn(ctx, heading,
                                        reaper.ImGui_TableColumnFlags_WidthFixed(),
                                        math.max(textW(heading), 16) + pad)
                                end
                                -- Drawn a column at a time rather than with TableHeadersRow,
                                -- so the first header can be clicked: it folds every layer
                                -- away, or opens every one of them if any is folded.
                                reaper.ImGui_TableNextRow(ctx, reaper.ImGui_TableRowFlags_Headers())
                                for column = 0, #columns do
                                    reaper.ImGui_TableSetColumnIndex(ctx, column)
                                    -- Parenthesised: the name comes back with more beside it,
                                    -- and Lua would hand every one of them to TableHeader.
                                    reaper.ImGui_TableHeader(ctx,
                                        (reaper.ImGui_TableGetColumnName(ctx, column)))
                                    if column == 0 and reaper.ImGui_IsItemHovered(ctx) then
                                        local anyFolded = false
                                        for _, layer in ipairs(layers) do
                                            if dynamicLayersCollapsed[layer.number] then anyFolded = true end
                                        end
                                        setToolTipFunc(anyFolded
                                            and "Click to open every layer"
                                            or "Click to fold every layer away")
                                        if mouseRelease then
                                            for _, layer in ipairs(layers) do
                                                dynamicLayersCollapsed[layer.number] = not anyFolded
                                            end
                                        end
                                    end
                                end

                                for _, layer in ipairs(layers) do
                                    local info = layerInfo and (layerInfo[layer.number] or layerInfo[tostring(layer.number)])
                                    local layerName = (info and info.name) or ("Layer " .. layer.number)
                                    local articulationCount = #layer.articulations

                                    local collapsed = dynamicLayersCollapsed[layer.number]
                                    local allowed = targetsFor(layer.number)
                                    local allowedList = {}
                                    for _, target in ipairs(columns) do
                                        if allowed[target.number] then
                                            allowedList[#allowedList + 1] = target.number
                                        end
                                    end

                                  -- A layer that reaches nothing has a row of empty cells: the
                                  -- last step, and with one-dimensional layers on, any step
                                  -- whose own next step has run out. That is what "the last
                                  -- layer" amounts to, so that is what is left out.
                                  if not (appSettings.dynamicLayersHideLastLayer
                                      and #allowedList == 0) then

                                    reaper.ImGui_TableNextRow(ctx)
                                    reaper.ImGui_TableSetColumnIndex(ctx, 0)
                                    local layerColor = dynamicLayerColorButton(
                                        "_" .. layer.number, layer.number)
                                    reaper.ImGui_SameLine(ctx)
                                    -- Clicking the name folds the layer's articulations away.
                                    -- A layer with a lot of them is mostly in the way once it
                                    -- has been set up.
                                    dynamicLayerRowName(layerName, "layer:" .. layer.number,
                                        function(text, lit)
                                            reaper.ImGui_TextColored(ctx,
                                                lit and colorWhite or colorGrey, text)
                                        end)
                                    if reaper.ImGui_IsItemHovered(ctx) then
                                        setToolTipFunc(collapsed
                                            and "Click to show this layer's articulations"
                                            or "Click to fold this layer's articulations away")
                                        if mouseRelease then
                                            dynamicLayersCollapsed[layer.number] = not collapsed
                                        end
                                    end

                                    if #allowedList > 0 and articulationCount > 0 then
                                        local rowAny, rowAll = dynamic_layers.layerRowState(
                                            layerInfo, layer.number, articulationCount, allowedList)
                                        local hoveredRow = dynamicLayerRowBox(
                                            "##dlrow_" .. layer.number, rowAny, rowAll, rowBoxAt)
                                        if hoveredRow then
                                            dynamicLayersHoveredRow = "layer:" .. layer.number
                                        end
                                        if hoveredRow and mouseDown then
                                            layerInfo = dynamic_layers.setLayerRow(layerInfo,
                                                layer.number, articulationCount, allowedList, rowAny)
                                        end
                                        if hoveredRow then
                                            setToolTipFunc(rowAny
                                                and "Click to hide every layer this one can reach"
                                                or "Click to show every layer this one can reach")
                                        end
                                    end

                                    -- The layer's own box, for the whole column at once. It
                                    -- is on while any one articulation shows the layer, and
                                    -- half filled while only some of them do, so the three
                                    -- answers -- all, some, none -- are told apart at a
                                    -- glance. Drawn grey to keep it apart from the
                                    -- articulation boxes under it.
                                    for column, target in ipairs(columns) do
                                        reaper.ImGui_TableSetColumnIndex(ctx, column)
                                        local speaksAbout = allowed[target.number] == true
                                        if speaksAbout and articulationCount > 0 then
                                            local anyShows = dynamic_layers.anyShows(
                                                layerInfo, layer.number, articulationCount, target.number)
                                            local allShow = dynamic_layers.allShow(
                                                layerInfo, layer.number, articulationCount, target.number)
                                            local hoveredAll = dynamicLayerBox(
                                                string.format("##dlall_%d_%d", layer.number, target.number),
                                                anyShows, true, layerColor, anyShows and not allShow)
                                            local joined = dynamic_layers.connected(
                                                columns, target.number, nameOf)
                                            if hoveredAll and mouseDown then
                                                layerInfo = dynamic_layers.setLayerExclusive(layerInfo,
                                                    layer.number, articulationCount, target.number, anyShows,
                                                    joined)
                                                -- and that value follows the mouse from here,
                                                -- the same as it does from an articulation box
                                                dynamicLayersPainting = true
                                                dynamicLayersPaintTo = anyShows
                                            elseif dynamicLayersPainting and hoveredAll then
                                                -- Already there if every articulation agrees
                                                -- with what is being painted; checked so a drag
                                                -- over an untouched layer writes nothing.
                                                local already
                                                if dynamicLayersPaintTo then
                                                    already = not anyShows
                                                else
                                                    already = allShow
                                                end
                                                if not already then
                                                    layerInfo = dynamic_layers.setLayerExclusive(layerInfo,
                                                        layer.number, articulationCount, target.number,
                                                        dynamicLayersPaintTo, joined)
                                                end
                                            end
                                            if hoveredAll then
                                                dynamicLayersHoveredRow = "layer:" .. layer.number
                                                dynamicLayerTip(target.number, nameOf(target.number),
                                                    layerColorFor(target.number),
                                                    articulationsIn[target.number])
                                            end
                                        end
                                    end

                                    for articulation, art in ipairs(collapsed and {} or layer.articulations) do
                                        reaper.ImGui_TableNextRow(ctx)
                                        reaper.ImGui_TableSetColumnIndex(ctx, 0)
                                        dynamicLayerRowName(
                                            "    " .. (art.title ~= "" and art.title
                                                or ("(row " .. art.row .. ")")),
                                            layer.number .. ":" .. articulation,
                                            function(text, lit)
                                                if lit then
                                                    reaper.ImGui_TextColored(ctx, colorWhite, text)
                                                else
                                                    reaper.ImGui_Text(ctx, text)
                                                end
                                            end)

                                        if #allowedList > 0 then
                                            local rowAny, rowAll = dynamic_layers.rowState(
                                                layerInfo, layer.number, articulation, allowedList)
                                            local hoveredRow = dynamicLayerRowBox(
                                                string.format("##dlrow_%d_%d", layer.number, articulation),
                                                rowAny, rowAll, rowBoxAt)
                                            if hoveredRow then
                                                dynamicLayersHoveredRow = layer.number .. ":" .. articulation
                                            end
                                            if hoveredRow and mouseDown then
                                                layerInfo = dynamic_layers.setRow(layerInfo,
                                                    layer.number, articulation, allowedList, rowAny)
                                            end
                                            if hoveredRow then
                                                setToolTipFunc(rowAny
                                                    and "Click to hide every layer this articulation can reach"
                                                    or "Click to show every layer this articulation can reach")
                                            end
                                        end

                                        for column, target in ipairs(columns) do
                                            reaper.ImGui_TableSetColumnIndex(ctx, column)
                                            if allowed[target.number] then
                                                local hidden = dynamic_layers.hides(
                                                    layerInfo, layer.number, articulation, target.number)
                                                -- Unticked here, but a layer in between still
                                                -- lets the column through, so the untick does
                                                -- nothing.
                                                local elsewhere = hidden and overriddenBetween(
                                                    layer.number, articulation, target.number)
                                                local hovered = dynamicLayerBox(
                                                    string.format("##dl_%d_%d_%d",
                                                        layer.number, articulation, target.number),
                                                    not hidden, false, layerColor, false, elsewhere)
                                                if hovered then
                                                    dynamicLayersHoveredRow = layer.number .. ":" .. articulation
                                                end

                                                if hovered then
                                                    dynamicLayerTip(target.number, nameOf(target.number),
                                                        layerColorFor(target.number),
                                                        articulationsIn[target.number])
                                                end

                                                if hovered and mouseDown then
                                                    if cmd and shift then
                                                        -- the only layer this articulation shows
                                                        layerInfo = dynamic_layers.only(layerInfo,
                                                            layer.number, articulation,
                                                            dynamic_layers.laterThan(layers, layer.number),
                                                            target.number)
                                                    elseif cmd then
                                                        -- the only articulation in this layer that
                                                        -- shows this column
                                                        layerInfo = dynamic_layers.onlyArticulation(layerInfo,
                                                            layer.number, articulationCount, articulation, target.number)
                                                    else
                                                        layerInfo = dynamic_layers.setHidesExclusive(layerInfo,
                                                            layer.number, articulation, target.number, not hidden,
                                                            dynamic_layers.connected(columns, target.number, nameOf))
                                                        -- and that value follows the mouse from here
                                                        dynamicLayersPainting = true
                                                        dynamicLayersPaintTo = not hidden
                                                    end
                                                elseif dynamicLayersPainting and hovered
                                                        and hidden ~= dynamicLayersPaintTo then
                                                    -- dragged across: take the value the drag began with
                                                    layerInfo = dynamic_layers.setHidesExclusive(layerInfo,
                                                        layer.number, articulation, target.number,
                                                        dynamicLayersPaintTo,
                                                        dynamic_layers.connected(columns, target.number, nameOf))
                                                end
                                            end
                                        end
                                    end
                                  end
                                end

                                -- Running into the edge of the table while dragging scrolls
                                -- it, so a drag can reach past what is on screen. The speed is
                                -- the square of how far into the margin the mouse has come, so
                                -- it starts gently -- near enough to the edge to be deliberate
                                -- and still slow -- and only runs away at the very edge.
                                if dynamicLayersPainting then
                                    local wx, wy = reaper.ImGui_GetWindowPos(ctx)
                                    local ww, wh = reaper.ImGui_GetWindowSize(ctx)
                                    local mx, my = reaper.ImGui_GetMousePos(ctx)
                                    local margin, fastest = 48, 24
                                    local function push(distance)
                                        if distance >= margin then return 0 end
                                        local into = (margin - math.max(distance, 0)) / margin
                                        return fastest * into * into
                                    end
                                    local dx = push(mx - wx) - push((wx + ww) - mx)
                                    local dy = push(my - wy) - push((wy + wh) - my)
                                    if dx ~= 0 then
                                        reaper.ImGui_SetScrollX(ctx, reaper.ImGui_GetScrollX(ctx) - dx)
                                    end
                                    if dy ~= 0 then
                                        reaper.ImGui_SetScrollY(ctx, reaper.ImGui_GetScrollY(ctx) - dy)
                                    end
                                end

                                reaper.ImGui_EndTable(ctx)
                            end

                            -- A layer that every articulation of layer 1 hides can never be
                            -- reached, because layer 1 is always on screen. Deeper dead ends
                            -- are not worked out here.
                            local unreachable = {}
                            for i = 2, #layers do
                                local target = layers[i]
                                local everyOne = #layers[1].articulations > 0
                                for articulation in ipairs(layers[1].articulations) do
                                    if not dynamic_layers.hides(layerInfo, layers[1].number,
                                            articulation, target.number) then
                                        everyOne = false
                                        break
                                    end
                                end
                                if everyOne then unreachable[#unreachable + 1] = target.number end
                            end
                            if #unreachable > 0 then
                                reaper.ImGui_NewLine(ctx)
                                reaper.ImGui_TextColored(ctx, colorRed,
                                    "Never shown, because every articulation in the first layer hides it: layer "
                                    .. table.concat(unreachable, ", "))
                            end
                        end

                        reaper.ImGui_EndTabItem(ctx)
                    else
                        setToolTipFunc("Use cmd+alt+5 to select tab")
                    end

                    ----------------------------------------------------------------------
                    ----------------------------------------------------------------------
                    ----------------------------------------------------------------------
                    
                    
                    
                    ----------------------------------------------------------------------
                    -------------------------NEW TAB--------------------------------------
                    ----------------------------------------------------------------------
                    
                    openSettingsTab = checkShortCut("2", true, false, false, true)
                    settingsTabFlag = openSettingsTab and reaper.ImGui_TabItemFlags_SetSelected() or nil
                    if reaper.ImGui_BeginTabItem(ctx, 'Instrument Settings',openSettingsTab, settingsTabFlag) then
                        setToolTipFunc("Use cmd+alt+2 to select tab")
                        scriptShared = false

                        local childSizeW = windowW - 16
                        if reaper.ImGui_BeginChild(ctx, "instrument settings", childSizeW, windowH - reaper.ImGui_GetCursorPosY(ctx) - (bottomRowSpace() + 8)) then 
                            local width = 200
                            

                            reaper.ImGui_TextColored(ctx, 0x777777FF, 'Instrument settings')
                            
                            
                            reaper.ImGui_SetNextItemWidth(ctx, width)
                            _, instrumentSettings.globalTranspose = reaper.ImGui_SliderInt(ctx, "Global transpose", instrumentSettings.globalTranspose or 0, -48, 48)
                            setToolTipFunc("Transpose playing notes globally.\nArticulation notes are not affected")
                            

                            _, instrumentSettings.useFilterInputChannel = reaper.ImGui_Checkbox(ctx, "Use input midi bus and channel filter", instrumentSettings.useFilterInputChannel)
                            setToolTipFunc("To make the articulation script simpler, you need to activate filter channel in order to use it")
                            if instrumentSettings.useFilterInputChannel then 
                                reaper.ImGui_SetNextItemWidth(ctx, width)
                                _, instrumentSettings.filterInputBus = reaper.ImGui_SliderInt(ctx, "Filter bus to", instrumentSettings.filterInputBus or 0, 0, 16)
                                setToolTipFunc("Filter to a specific midi bus and let everything else pass through.\nYou might want to leave this as 0, and then set the filter bus when loading the scripts\n0 = off")
                                
                                reaper.ImGui_SetNextItemWidth(ctx, width)
                                _, instrumentSettings.filterInputChannel = reaper.ImGui_SliderInt(ctx, "Filter channel to", instrumentSettings.filterInputChannel or 0, 0, 16)
                                setToolTipFunc("Filter input channel to a specific midi channel and let everything else pass through.\nYou might want to leave this as 0, and then set the filter channel when loading the scripts\n0 = off")                                
                            end
                            
                            
                            reaper.ImGui_SetNextItemWidth(ctx, width)
                            _, instrumentSettings.forceChannel = reaper.ImGui_SliderInt(ctx, "Force channel", instrumentSettings.forceChannel or 0, 0, 16)
                            setToolTipFunc("Force output to a specific midi channel.\nThis overwrites any channel settings in the mappings page.\n0 = off")
                            
                            
                            reaper.ImGui_NewLine(ctx) 
                            reaper.ImGui_TextColored(ctx, 0x777777FF, 'Instrument performance')
                            
                            if instrumentSettings.sustainPedalForcesLegato == nil then instrumentSettings.sustainPedalForcesLegato = true end 
                            _, instrumentSettings.sustainPedalForcesLegato = reaper.ImGui_Checkbox(ctx, "Sustain pedal forces legato", instrumentSettings.sustainPedalForcesLegato)
                            setToolTipFunc("This is useful for instruments like Cinematic Studio Series, that will consider notes with large space a legato line when sustain pedal (CC64) is pressed.\nOnly relevant when using position filter")
                            
                            
                             
                            if instrumentSettings.maxLegatoSpacingInMiliseconds == nil then instrumentSettings.maxLegatoSpacingInMiliseconds = 1 end
                            reaper.ImGui_SetNextItemWidth(ctx, width)
                            _, instrumentSettings.maxLegatoSpacingInMiliseconds = reaper.ImGui_SliderInt(ctx, "Max time to reset legato", instrumentSettings.maxLegatoSpacingInMiliseconds, 1, 2000)
                            setToolTipFunc("Some instruments register legato even when notes are not connected.\nYou can obtain this behavior by setting this value higher")
                             
                            _, instrumentSettings.enableSustainPedalOnRepeatedNotes = reaper.ImGui_Checkbox(ctx, "Enable Sustain pedal on repeated notes", instrumentSettings.enableSustainPedalOnRepeatedNotes)
                            setToolTipFunc("This is useful for instruments like Cinematic Studio Series, that triggers a repeat sample when sustain pedal (CC64) is pressed")
                            
                            
                            
                            reaper.ImGui_NewLine(ctx)
                            reaper.ImGui_TextColored(ctx, 0x777777FF, 'Track settings')
                            
                            
                            _, instrumentSettings.addKeyswitchNamesToPianoRoll = reaper.ImGui_Checkbox(ctx, "Add keyswitch names to piano roll keys", instrumentSettings.addKeyswitchNamesToPianoRoll)
                            setToolTipFunc("Show key switch names on the piano roll keys.\nThis will only show for keyswitches that uses a single keyswitch")
                            
                            reaper.ImGui_Indent(ctx)
                            if instrumentSettings.addKeyswitchNamesToPianoRoll then
                                _, instrumentSettings.addKeyswitchNamesToPianoRollOnlyUseTitle = reaper.ImGui_Checkbox(ctx, "Only use title", instrumentSettings.addKeyswitchNamesToPianoRollOnlyUseTitle)
                                setToolTipFunc("For simpler names, only use the Title and not include group on the piano roll keys") 
                             
                                _, instrumentSettings.addKeyswitchNamesOverwriteAllNotes = reaper.ImGui_Checkbox(ctx, "Overwrite all piano roll keys", instrumentSettings.addKeyswitchNamesOverwriteAllNotes)
                                setToolTipFunc("Overwrite all key names on the piano roll")
                            end
                            reaper.ImGui_Unindent(ctx)
                            
                            --if instrumentSettings.addCCNamesToTrack == nil then instrumentSettings.addCCNamesToTrack = true end 
                            _, instrumentSettings.addCCNamesToTrack = reaper.ImGui_Checkbox(ctx, "Add CC names to track", instrumentSettings.addCCNamesToTrack)
                            setToolTipFunc("Show specific names on CC lanes in the piano roll")
                            
                            if instrumentSettings.addCCNamesToTrack then
                                
                                if not instrumentSettings.ccNamesOnTrack then instrumentSettings.ccNamesOnTrack = {} end
                                tableFlags = reaper.ImGui_TableFlags_ScrollY() |
                                                --reaper.ImGui_TableFlags_ScrollX() |
                                                reaper.ImGui_TableFlags_NoHostExtendX() |
                                                reaper.ImGui_TableFlags_RowBg() |
                                                reaper.ImGui_TableFlags_Borders() 
                                                 --| reaper.ImGui_TableFlags_ScrollY()      
                                                                
                                                                --ImGui.TableFlags_BordersOuter |
                                                                --ImGui.TableFlags_BordersV     |
                                if reaper.ImGui_BeginTable(ctx, 'table3', 2, tableFlags, 500, 160) then --, tableWidth - 10, windowH - tableY - 40) then -- ,reaper.ImGui_GetTextLineHeightWithSpacing(ctx) * 20) then 
                                    reaper.ImGui_TableSetupColumn(ctx, "CC", reaper.ImGui_TableColumnFlags_WidthFixed(), 30)
                                    reaper.ImGui_TableSetupColumn(ctx, "Name", reaper.ImGui_TableColumnFlags_WidthFixed())
                                    reaper.ImGui_TableHeadersRow(ctx)
                                    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_FrameBg(), 0)
                                
                                    for n = 0, 127 do
                                        reaper.ImGui_TableNextRow(ctx)
                                        
                                        reaper.ImGui_TableSetColumnIndex(ctx, 0)
                                        reaper.ImGui_Text(ctx, n)
                                        reaper.ImGui_TableSetColumnIndex(ctx, 1)
                                        reaper.ImGui_SetNextItemWidth(ctx, 110)
                                        ret, stringInput = reaper.ImGui_InputText(ctx, "##ccnaming" .. n,  instrumentSettings.ccNamesOnTrack[n], reaper.ImGui_InputTextFlags_AutoSelectAll()) -- ,reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                                        if ret then 
                                            instrumentSettings.ccNamesOnTrack[n] = stringInput
                                        end
                                        
                                    end
                                    
                                    reaper.ImGui_PopStyleColor(ctx)
                                    
                                  reaper.ImGui_EndTable(ctx)
                                end
                                
                            end
                            
                            
                            
                            
                            
                            reaper.ImGui_NewLine(ctx)
                            reaper.ImGui_TextColored(ctx, 0x777777FF, 'Script settings')                                
                            
                            if instrumentSettings.recognizeArticulationsKeyswitches == nil then instrumentSettings.recognizeArticulationsKeyswitches = true end
                            
                            _, instrumentSettings.recognizeArticulationsKeyswitches = reaper.ImGui_Checkbox(ctx, "Recognize articulation triggers", instrumentSettings.recognizeArticulationsKeyswitches)
                            setToolTipFunc("If you want to the script to update when pressing articulations keyswitches or CC's manually")
                            
                            --reaper.ImGui_Indent(ctx)
                               -- _, instrumentSettings.organizeGroupsInFolders = reaper.ImGui_Checkbox(ctx, "Organize Groups with header in list overview surface", instrumentSettings.organizeGroupsInFolders)
                               -- setToolTipFunc("Enabling this will use Groups only on the surfaces, and not as notation data.\nYou can use this for organizing, but without making notation data longer")
                            --reaper.ImGui_Unindent(ctx)

                            _, instrumentSettings.onlyUseGroupsVisually = reaper.ImGui_Checkbox(ctx, "Only use Groups visually and not in note names", instrumentSettings.onlyUseGroupsVisually)
                            setToolTipFunc("Enabling this will use Groups only on the surfaces, and not as notation data.\nYou can use this for organizing, but without making notation data longer")
                            

                            if instrumentSettings.usePDC == nil then instrumentSettings.usePDC = true end                             
                            _, instrumentSettings.usePDC = reaper.ImGui_Checkbox(ctx, "Use PDC", instrumentSettings.usePDC)
                            setToolTipFunc("Use script PDC timer delay instead of Track's media playback offset.\nThis option is only relevant if you script contains Delay")
                            
                            -- "Drop PDC when a note has no articulation" was here. It
                            -- dropped PDC for a bare note to undo the early arrival PDC had
                            -- given it, but PDC only drops at the next block, so the note
                            -- sounded early anyway and REAPER delivered it again at its real
                            -- position once pdc_delay changed. The marker below answers the
                            -- same question properly -- it knows what was played and what
                            -- came off the timeline -- so that is the only answer offered.
                            -- Left commented, and its slider is written out commented too,
                            -- so no slider is renumbered.
                            --[[
                            -- Two answers to the same question, so only one of them is
                            -- live at a time: what should happen to a note that carries no
                            -- articulation. The script treats such a note as played rather
                            -- than played back and sends it straight out, but PDC has
                            -- already pulled its arrival earlier, so it lands early.
                            if instrumentSettings.pdcOffWithoutArticulation == nil then instrumentSettings.pdcOffWithoutArticulation = false end
                            -- Both of these answer a question that only arises because PDC
                            -- has moved a note's arrival, so neither means anything with
                            -- PDC switched off.
                            local pdcOff = instrumentSettings.usePDC == false
                            -- Indented, because they belong to the checkbox above and mean
                            -- nothing without it.
                            reaper.ImGui_Indent(ctx)
                            if pdcOff then reaper.ImGui_BeginDisabled(ctx, true) end
                            local markerOn = instrumentSettings.useLiveMidiMarker == true
                            if markerOn then reaper.ImGui_BeginDisabled(ctx, true) end
                            _, instrumentSettings.pdcOffWithoutArticulation = reaper.ImGui_Checkbox(ctx, "Drop PDC when a note has no articulation", instrumentSettings.pdcOffWithoutArticulation)
                            if markerOn then reaper.ImGui_EndDisabled(ctx) end
                            setToolTipFunc(markerOn
                                and "Not needed while the live MIDI marker is used: a note off the timeline is recognised as one and put back by the script instead."
                                or "A note with no articulation is sent out the moment it arrives, but PDC has already moved that arrival earlier, so the note plays early.\nThis drops PDC while that is the case.\n\nWhere articulated and unarticulated notes are mixed, PDC then changes once per note and always a note late. Use the live MIDI marker instead for those.")
                            ]]
                            -- The marker belongs to Use PDC above and is indented under it.
                            local pdcOff = instrumentSettings.usePDC == false
                            reaper.ImGui_Indent(ctx)
                            if pdcOff then reaper.ImGui_BeginDisabled(ctx, true) end
                            local markerChanged
                            markerChanged, instrumentSettings.useLiveMidiMarker = reaper.ImGui_Checkbox(ctx, "Use JSFX on input FX to register MIDI input", instrumentSettings.useLiveMidiMarker)
                            setToolTipFunc("Adds a small effect to the track's INPUT FX chain that notes what is actually played.\nInput FX never see the track's own items, so the script can tell a live note from one off the timeline instead of guessing.\n\nA live note goes straight out with no added latency; a note off the timeline is put back where it was written.\n\nThe effect is added for you when the script is assigned to a track.")
                            if pdcOff then reaper.ImGui_EndDisabled(ctx) end
                            reaper.ImGui_Unindent(ctx)

                            if instrumentSettings.usePDC == nil then instrumentSettings.usePDC = true end                             
                            _, instrumentSettings.triggerArticulationOnEveryNote = reaper.ImGui_Checkbox(ctx, "Trigger articulation on every note", instrumentSettings.triggerArticulationOnEveryNote)
                            setToolTipFunc("Send out mapped articulation trigger on every note played")
                            
                            
                            -- Which position a generated script's own display starts on.
                            -- A negative delay is the attack, so a note is only really heard
                            -- once it reaches the position it was written at. The script
                            -- carries a slider of its own; this sets where that starts.
                            reaper.ImGui_NewLine(ctx)
                            reaper.ImGui_TextColored(ctx, 0x777777FF, "Show articulation on the script's display at")
                            if instrumentSettings.showArticulationAt == nil then
                                instrumentSettings.showArticulationAt = default_settings.InstrumentSettings.showArticulationAt
                            end
                            local displayPositions = { "Original position", "Play position" }
                            for i, position in ipairs(displayPositions) do
                                if reaper.ImGui_RadioButton(ctx, position .. "##showArticulationAt",
                                        instrumentSettings.showArticulationAt == position) then
                                    instrumentSettings.showArticulationAt = position
                                end
                                setToolTipFunc(position == "Original position"
                                    and "Where the note is written. A negative delay is the attack, so the note is only really heard once it reaches that position."
                                    or "The moment the note leaves the script. An articulation asking for less delay than the track carries is held back, so its text would change before the note is heard.")
                                if i < #displayPositions then reaper.ImGui_SameLine(ctx) end
                            end

                            -- Hidden for now: the full negative delay is always used. Left
                            -- here commented so it can come back, and the generator writes
                            -- its slider out commented too, so no slider is renumbered.
                            --[[
                            reaper.ImGui_NewLine(ctx)
                            reaper.ImGui_TextColored(ctx, 0x777777FF, "Negative delay when start playing too close to note with delay")
                            if instrumentSettings.onlyDelayPrePlayAmount == nil then instrumentSettings.onlyDelayPrePlayAmount = "Off" end 
                            local selectionTypes = {"Full negative delay", "Use playstart to note, amount", "Do not delay"}
                            for i, s in ipairs(selectionTypes) do
                                if reaper.ImGui_RadioButton(ctx, s, instrumentSettings.onlyDelayPrePlayAmount== s) then
                                    instrumentSettings.onlyDelayPrePlayAmount = s
                                end
                                setToolTipFunc("If your articulation is using Negative Delay, and you play closer to the note than the negative delay, choose what amount should delay.\nThis option is only relevant if you script contains Delay. This also affects rendering if there's no 'pre-roll' before notes with negative delay")
                                if i < #selectionTypes then reaper.ImGui_SameLine(ctx) end                                
                            end
                            ]]
                            
                            
                            reaper.ImGui_NewLine(ctx)
                            
                            
                            
                            reaper.ImGui_TextColored(ctx, 0x777777FF, 'Realtime / Articulation triggers')
                            
                            local alreadyHaveChannel
                            local alreadyHaveVelocity
                            if instrumentSettings.realtimeTrigger then 
                                for i, c in ipairs(instrumentSettings.realtimeTrigger) do
                                    if c[1] == "Channel" then
                                        alreadyHaveChannel = true
                                    elseif c[1] == "Velocity" then
                                        alreadyHaveVelocity = true
                                    end
                                end
                            end
                            
                            buttonsData = {{
                            name = "Controller", triggerName = "CC realtime", key = "C", ctrl = true, buttonType = "popup",
                            tip = "Send a CC switch on realtime / articulation playing"
                            },{
                            name = "Note", triggerName = "Note realtime", key = "N", ctrl = true, buttonType = "multi",
                            tip = "Send a note keyswitch on realtime / articulation playing"
                            },{
                            name = "Velocity", key = "V", ctrl = true, triggerName = "Velocity realtime", buttonType = "multi",
                            tip = "Make notes a specific velocity on realtime / articulation playing", disabled = alreadyHaveVelocity,
                            },{
                            name = "Channel",key = "X", ctrl = true, triggerName = "Channel realtime", buttonType = "multi",
                            tip = "Set global channel on realtime / articulation playing", disabled = alreadyHaveChannel,
                            }}
                            
                            for _, data in ipairs(buttonsData) do
                                createMappingButton(data) 
                                tipTable[data.triggerName] = data.tip
                            end
                            
                            if not instrumentSettings.realtimeTrigger then instrumentSettings.realtimeTrigger = {} end
                            
                            local rowAmount = #instrumentSettings.realtimeTrigger + 1
                            
                            
                            --if reaper.ImGui_BeginChild(ctx, "tablechild", 400, 30 * rowAmount) then
                                tableFlags = --reaper.ImGui_TableFlags_ScrollY() |
                                                --reaper.ImGui_TableFlags_ScrollX() |
                                                reaper.ImGui_TableFlags_NoHostExtendX() |
                                                reaper.ImGui_TableFlags_RowBg() |
                                                reaper.ImGui_TableFlags_Borders()
                                if reaper.ImGui_BeginTable(ctx, 'table2', 4, tableFlags, 600) then --, tableWidth - 10, windowH - tableY - 40) then -- ,reaper.ImGui_GetTextLineHeightWithSpacing(ctx) * 20) then
                                    reaper.ImGui_TableSetupScrollFreeze(ctx, 1, 1)
                                    -- Display headers so we can inspect their interaction with borders.
                                    -- (Headers are not the main purpose of this section of the demo, so we are not elaborating on them too much. See other sections for details)
                                
                                    reaper.ImGui_TableSetupColumn(ctx, "Type", reaper.ImGui_TableColumnFlags_WidthFixed(), 120)
                                    reaper.ImGui_TableSetupColumn(ctx, "Number", reaper.ImGui_TableColumnFlags_WidthFixed(), 120)
                                    reaper.ImGui_TableSetupColumn(ctx, "Realtime", reaper.ImGui_TableColumnFlags_WidthFixed(), 120)
                                    reaper.ImGui_TableSetupColumn(ctx, "Articulation", reaper.ImGui_TableColumnFlags_WidthFixed(), 120)
                                
                                    reaper.ImGui_TableHeadersRow(ctx)
                                    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_FrameBg(), 0)
                                
                                    -- reaper.ImGui_TableHeadersRow(ctx)
                                    -- Instead of calling TableHeadersRow() we'll submit custom headers ourselves
                                    --reaper.ImGui_TableNextRow(ctx, reaper.ImGui_TableRowFlags_Headers())
                                
                                    --for column = 1, 3 do
                                    --    reaper.ImGui_TableSetColumnIndex(ctx, column - 1) 
                                    --end
                                    for n, t in ipairs(instrumentSettings.realtimeTrigger) do
                                        reaper.ImGui_TableNextRow(ctx)
                                        
                                        reaper.ImGui_TableSetColumnIndex(ctx, 0)
                                        if reaper.ImGui_Button(ctx, t[1] .. "##realtime" .. n .. ":0") then
                                            table.remove(instrumentSettings.realtimeTrigger, n)
                                        end
                                        
                                        
                                        for i = 1, 3 do
                                            local id = "##realtime" .. n .. ":" .. i
                                            reaper.ImGui_TableSetColumnIndex(ctx, i)
                                            reaper.ImGui_SetNextItemWidth(ctx, 112)
                                            if (t[1] == "Channel" or t[1] == "Velocity") and i == 1 then
                                            elseif t[1] == "Note" and i == 1 then
                                            
                                                if instrumentSettings.realtimeTrigger[n] and instrumentSettings.realtimeTrigger[n][i+1] then
                                                    title = instrumentSettings.realtimeTrigger[n][i+1]
                                                else
                                                    title = ""
                                                end  
                                                
                                                visualTitle = allNoteValuesMap[title] -- Only using sharps
                                                 
                                                parenteseTitle = ""
                                                if not visualTitle then 
                                                else
                                                    parenteseTitle = "(" .. visualTitle .. ")"
                                                end
                                                
                                                ret, stringInput = reaper.ImGui_InputText(ctx, "##" .. id, visualTitle, reaper.ImGui_InputTextFlags_AutoSelectAll() | reaper.ImGui_InputTextFlags_CharsUppercase() | reaper.ImGui_InputTextFlags_CallbackEdit(), filterFunction4Characters) -- ,reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                                                
                                                --if column == focusedColumn and row == focusedRow then
                                                    if ret and stringInput then  
                                                        if stringInput ~= title then 
                                                            if title and tonumber(stringInput) then
                                                                local stringSize = reaper.ImGui_CalcTextSize(ctx, stringInput, 0,0)
                                                                reaper.ImGui_SameLine(ctx, stringSize + 8)
                                                                reaper.ImGui_TextColored(ctx,colorGrey, parenteseTitle)
                                                            end
                                                        
                                                        end
                                                    end
                                                --end
                                                
                                                if ret then
                                                    if tonumber(stringInput) ~= nil and
                                                        allNoteValuesMap[tonumber(stringInput)] then
                                                        startNote = tonumber(stringInput)
                                                    elseif noteNameValues[stringInput] then
                                                        startNote = tonumber(noteNameValues[stringInput])
                                                    else
                                                        startNote = nil
                                                    end                                                   
                                                    
                                                    instrumentSettings.realtimeTrigger[n][i+1] = tonumber(startNote)                                                    
                                                end
                                            else
                                                newInput, inputString = reaper.ImGui_InputText(ctx, id, t[ i + 1], reaper.ImGui_InputTextFlags_AutoSelectAll() | reaper.ImGui_InputTextFlags_CharsDecimal())
                                                if newInput and (inputString == "" or (tonumber(inputString) >= 0 and (t[1] == "Channel" and tonumber(inputString) <= 16 or tonumber(inputString) <= 127))) then 
                                                    instrumentSettings.realtimeTrigger[n][i + 1] = tonumber(inputString)
                                                end
                                            end
                                        end
                                        
                                    end
                                    
                                    reaper.ImGui_PopStyleColor(ctx)
                                    
                                  reaper.ImGui_EndTable(ctx)
                                end

                                reaper.ImGui_NewLine(ctx)
                                if reaper.ImGui_Button(ctx, "Save as default for new instruments##scriptsettings") then
                                    default_settings.saveSettings("instrumentSettings", instrumentSettings)
                                end
                                setToolTipFunc("You can change the default instrument setting to your liking, by clicking this button")
                                --if reaper.ImGui_Button(ctx, "Clear realtime triggers") then
                                --    instrumentSettings.realtimeTrigger = {}
                                --end
                            reaper.ImGui_EndChild(ctx)
                        end
                        
                            
                        reaper.ImGui_EndTabItem(ctx)
                    else
                        setToolTipFunc("Use cmd+alt+2 to select tab")
                    end  
                    
                    
                    
                    ----------------------------------------------------------------------
                    -------------------------NEW TAB--------------------------------------
                    ----------------------------------------------------------------------
                    
                    if devMode then 
                        openNotationTab = checkShortCut("3", true, false, false, true)
                        settingsTabFlag = openNotationTab and reaper.ImGui_TabItemFlags_SetSelected() or nil
                        if reaper.ImGui_BeginTabItem(ctx, 'Notation',openNotationTab, settingsTabFlag) then
                            setToolTipFunc("Use cmd+alt+3 to select tab")
                            scriptShared = false

                            reaper.ImGui_TextColored(ctx, 0x777777FF, 'Notation is in developement and will be updated soon')
                            
                            reaper.ImGui_EndTabItem(ctx)
                        else
                            setToolTipFunc("Use cmd+alt+3 to select tab")
                        end  
                    end
                    
                    local textInputWidth = math.ceil(appSettings.fontSize/100 * minimumsWidth)
                    local infoTextOffset = 0--130
                    function textInputsForSharingAppSettings(value, info)
                        local text = appSettings[value]
                        
                        reaper.ImGui_TextColored(ctx, colorGrey,value)
                        --reaper.ImGui_SameLine(ctx, infoTextOffset)
                        reaper.ImGui_SetNextItemWidth(ctx, textInputWidth)
                        ret, appSettings[value] = reaper.ImGui_InputText(ctx, "##"..value, text)
                        if ret then 
                            saveAppSettings()
                        end
                        if info then 
                            --reaper.ImGui_SameLine(ctx, textInputWidth + infoTextOffset + 10)
                            --reaper.ImGui_TextColored(ctx, colorGrey, info)
                            setToolTipFunc(info)
                        end
                    end
                    
                    
                    function textInputsForSharingInstrumentSettings(value, info, multiline, defaultValue, alsoAppSettings, required)
                        local hasValue = instrumentSettings[value] ~= "" and instrumentSettings[value] ~= nil
                        reaper.ImGui_TextColored(ctx, colorGrey, value)
                        if not hasValue and required then 
                            reaper.ImGui_SameLine(ctx)
                            reaper.ImGui_TextColored(ctx, colorGrey, "(required)")
                        end
                        value = value:gsub(" ", "")
                        --reaper.ImGui_SameLine(ctx, infoTextOffset)
                        local text = instrumentSettings[value]
                        reaper.ImGui_SetNextItemWidth(ctx, textInputWidth)
                        if multiline then 
                            ret, instrumentSettings[value] = reaper.ImGui_InputTextMultiline(ctx, "##"..value, text)
                        else
                            ret, instrumentSettings[value] = reaper.ImGui_InputText(ctx, "##"..value, text)
                        end
                        
                        if alsoAppSettings and ret then 
                            appSettings[value] = instrumentSettings[value]
                            saveAppSettings()
                        end
                        
                        if info then 
                            --reaper.ImGui_SameLine(ctx, textInputWidth + infoTextOffset + 10)
                            --reaper.ImGui_TextColored(ctx, colorGrey, info)
                            setToolTipFunc(info)
                        end
                        return hasValue
                    end
                    
                    ----------------------------------------------------------------------
                    -------------------------NEW TAB--------------------------------------
                    ----------------------------------------------------------------------
                    
                    openSharingTab = checkShortCut("4", true, false, false, true)
                    settingsTabFlag = openSharingTab and reaper.ImGui_TabItemFlags_SetSelected() or nil
                    if reaper.ImGui_BeginTabItem(ctx, 'Sharing',openSharingTab, settingsTabFlag) then
                        setToolTipFunc("Use cmd+alt+4 to select tab")
                        local childSizeW = windowW - 16
                        if reaper.ImGui_BeginChild(ctx, "instrument settings", childSizeW, windowH - reaper.ImGui_GetCursorPosY(ctx) - (bottomRowSpace() + 8)) then 
                            reaper.ImGui_NewLine(ctx) 
                            reaper.ImGui_NewLine(ctx) 
                            reaper.ImGui_SameLine(ctx, infoTextOffset)
                            reaper.ImGui_Text(ctx, 'Share your script with others!')
                            
                            reaper.ImGui_NewLine(ctx) 
                            reaper.ImGui_SameLine(ctx, infoTextOffset)
                            reaper.ImGui_TextColored(ctx, colorGrey, 'Add info to make it easier to find in the Articulations Scripts Browser')
                            
                            reaper.ImGui_NewLine(ctx) 
                            
                            if not instrumentSettings.Creator and appSettings.Creator then instrumentSettings.Creator = appSettings.Creator end
                            local creator = textInputsForSharingInstrumentSettings("Creator", "Your user name", nil, nil, true, true) -- your name
                            reaper.ImGui_Spacing(ctx)
                            local vendor = textInputsForSharingInstrumentSettings("Vendor", "Library manefactor", nil, nil, nil, true) -- g[1]
                            reaper.ImGui_Spacing(ctx)
                            local product = textInputsForSharingInstrumentSettings("Product", "Name of the library", nil, nil, nil, true) -- g[2]
                            reaper.ImGui_Spacing(ctx)
                            local hasPatchName = instrumentSettings.Patch and instrumentSettings.Patch or mapName
                            textInputsForSharingInstrumentSettings("Patch", "Name of the patch. Script name if empty", nil, hasPatchName) -- n, if not N then after Bank 
                            reaper.ImGui_Spacing(ctx)
                            local info = textInputsForSharingInstrumentSettings("Info", "Describe the patch, how to use it or other info", true) -- m
                            if instrumentSettings.ConvertedFrom then 
                                textInputsForSharingInstrumentSettings("Converted From", "Info about where the patch might come from. Remove this if the info is no longer relevant") -- m
                            end

                            reaper.ImGui_NewLine(ctx)
                            reaper.ImGui_NewLine(ctx)
                            reaper.ImGui_SameLine(ctx, infoTextOffset)
                            
                            local disable = scriptShared --last_shared_text and text == last_shared_text
                            local missingInfo = false
                            if not disable then 
                                missingInfo = not vendor or not product or not creator
                            end

                            if disable or missingInfo then reaper.ImGui_BeginDisabled(ctx) end
                            local btnName = disable and "SCRIPT SHARED!" or "SHARE SCRIPT TO DATABASE"
                            if reaper.ImGui_Button(ctx, btnName, textInputWidth, textInputWidth / 7) then
                                local text = json_text.getSimple()
                                export.createObjectForExport() -- saves the file
                                if articulation_scripts_library.appendSharedLibraryInChunks(text) then
                                    scriptShared = true
                                    --last_shared_text = text
                                end
                            end 
                            if disable or missingInfo then 
                                reaper.ImGui_EndDisabled(ctx)                              
                            end
                            if missingInfo then 
                                setToolTipFunc("Please fill in all required fields")
                            end
                        
                            reaper.ImGui_EndChild(ctx)
                        end
                        
                        reaper.ImGui_EndTabItem(ctx)
                    else
                        setToolTipFunc("Use cmd+alt+4 to select tab")
                    end  
                    
                    
                    --[[
                    openSettingsTab = cmd and reaper.ImGui_IsKeyReleased(ctx, reaper.ImGui_Key_X())
                    settingsTabFlag = openSettingsTab and reaper.ImGui_TabItemFlags_SetSelected() or nil
                    if reaper.ImGui_BeginTabItem(ctx, 'App Settings (cmd+x)',openSettingsTab, settingsTabFlag) then
                       
                    
                        reaper.ImGui_EndTabItem(ctx)
                    end  
                    ]]
                    
                    openMappingsTab = false
                    openSettingsTab = false
                    openNotationTab = false
                    openSharingTab = false
                    reaper.ImGui_EndTabBar(ctx)           
                end
                
                
                
                local hasTrackSelection = reaper.CountSelectedTracks(0) > 0
            
                reaper.ImGui_SetCursorPosY(ctx, windowH - bottomRowSpace())
                buttonsData = {{
                name = "Add script to selected tracks", key = "P", cmd = true, func = function() addmapToSelectedTracks() end,
                disabled = not hasTrackSelection,
                },{
                name = "Update script", key = "U", cmd = true, sameLine = true, func = function() updateMapOnTracks() end, tip = "Update script on all tracks that already have the script", sameLine = true,
                },{
                name = "Embed UI in TCP", triggerName = "Position", key = "T", cmd = true,
                tip = "UI from articulation script can be shown next to the track name.", sameLine = true,
                func = function() embed_ui.on_selected_tracks() end, -- FX: Show next single FX embedded UI in TCP (selected tracks)
                disabled = not hasTrackSelection,
                },{
                name = "-", triggerName = "EmbedUISize", key = "minus", key2 = "keypadMinus" ,cmd = true, doNotshowShortCut = true, sameLine = true,
                tip = "Make embedded UI text smaller.\nHold shift to make all the same size.\nUse 'cmd+minus' or 'cmd+keypad minus' to change with keyboard shortcut", sameLine = true,
                func = function() changeArticulationScriptEmbedUiTextSize(false) end, 
                },{
                name = "+", triggerName = "EmbedUISize", key = "plus", cmd = true, doNotshowShortCut = true, sameLine = true,
                tip = "Make embedded UI text bigger.\nHold shift to make all the same size.\nUse ''cmd+keypad plus' to change with keyboard shortcut", sameLine = true,
                func = function() changeArticulationScriptEmbedUiTextSize(true) end, 
                }}
                
                for _, data in ipairs(buttonsData) do
                    createMappingButton(data) 
                end

                -- The row is on one line now, so it is the widest thing the window always
                -- has to hold: its end decides the smallest the window may be. Measured
                -- after drawing, so it takes effect on the next frame, which is when the
                -- window is sized anyway.
                local rowEndX = reaper.ImGui_GetItemRectMax(ctx)
                local windowX = reaper.ImGui_GetWindowPos(ctx)
                if rowEndX and windowX then
                    bottomRowWidth = math.ceil(rowEndX - windowX)
                end
                
                
                
            end
        end
        
        if popupOkCancelTitle then
            popupOkCancel(popupOkCancelTitle, popupOkCancelDescription,popupOkCancelFunc,popupOkCancelFuncVal)
        end
        
        
        if popupOkTitle then
            popupOk(popupOkTitle, popupOkDescription)
        end
        
        if popup and popup ~= "Import Articulation Scripts" then 
            reaper.ImGui_OpenPopup(ctx, "popup")
            popupFocus = true
            posX, posY = reaper.ImGui_GetWindowPos(ctx)
            sizeW, sizeH = reaper.ImGui_GetWindowSize(ctx)
            cursorX, cursorY = reaper.ImGui_GetCursorPos(ctx)

            reaper.ImGui_SetNextWindowBgAlpha(ctx, 0.8) -- Transparent background
            reaper.ImGui_SetNextWindowPos(ctx, posX + sizeW / 2 - 120, posY + sizeH / 2 - 10)
            reaper.ImGui_SetNextWindowSize(ctx, 300, 80)

            if reaper.ImGui_BeginPopupContextItem(ctx, "popup", reaper.ImGui_PopupFlags_NoReopen()) then

                -- reaper.ImGui_SetCursorPos(ctx,10, cursorY)
                reaper.ImGui_SetNextItemWidth(ctx, 180)
                if popup == "Name" then
                    reaper.ImGui_Text(ctx, "Write a name for the map:")
                elseif popup == "Art" then
                    reaper.ImGui_Text(ctx, "Amount of new Articulations:")
                elseif popup == "CC" or popup == "CC realtime" then
                    reaper.ImGui_Text(ctx, "Add CC with number:")
                elseif popup == "Increment" then
                    reaper.ImGui_Text(ctx, "Increment value or string with:")
                elseif popup == "Set Velocity" then
                    reaper.ImGui_Text(ctx, "Set velocity for notes to:")
                end
                if popupFocus then
                    reaper.ImGui_SetKeyboardFocusHere(ctx, 0)
                    popupFocus = false
                end

                reaper.ImGui_SetNextItemWidth(ctx, 220)
                if popup == "Name" then
                    newInput, inputString = reaper.ImGui_InputText(ctx, "##cc", popupStringName, reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                else
                    newInput, inputString = reaper.ImGui_InputText(ctx, "##cc", popupStringValue, reaper.ImGui_InputTextFlags_CharsDecimal() | reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                end
                if not reaper.ImGui_IsItemFocused(ctx) then
                    if not firstPopupFocus then 
                        firstPopupFocus = true
                    else
                        --popupGone = false
                        popup = false
                        firstPopupFocus = false
                    end 
                end

                if newInput and inputString == "" then
                    popup = false
                elseif newInput then
                    inputStringNumber = tonumber(inputString)
                    if popup == "Name" then
                        if newInput and inputString ~= "" then
                            mapName = inputString
                        end
                    elseif popup == "Art" then
                        if newInput and inputStringNumber > 0 and inputStringNumber < 128 then 
                            lastRowsAmount = #tableInfo + 1
                            addArticulation(inputStringNumber)
                        end
                    elseif popup == "CC" or popup == "CC realtime" then
                        -- ensure to not add the same CC twice
                        --[[for _, cc in ipairs(mapping.CC) do
                            if inputStringNumber == cc then
                                newInput = false
                            end
                        end]]
                        local setFocusOnNewMapping = "CC" .. inputStringNumber
                        
                        if popup == "CC" then 
                            if mapping[setFocusOnNewMapping] then
                                newInput = false
                            end
                            if newInput and inputStringNumber >= 0 and inputStringNumber < 128 then
                                mapping[setFocusOnNewMapping] = true
                                modifierSettings[setFocusOnNewMapping] = "Same"
                                tableInfo[setFocusOnNewMapping] = {}
                            end
                        elseif popup == "CC realtime" then
                            if not instrumentSettings.realtimeTrigger then instrumentSettings.realtimeTrigger = {} end
                            
                            if instrumentSettings.realtimeTrigger[setFocusOnNewMapping] then
                                newInput = false
                            end
                            
                            if newInput and inputStringNumber >= 0 and inputStringNumber < 128 then
                                table.insert(instrumentSettings.realtimeTrigger, {"CC", inputStringNumber, 0, 127})
                            end
                        end
                    elseif popup == "Increment" then
                        if newInput then
                            if inputStringNumber < -modifierSettingsPopupMax then
                                inputStringNumber = -modifierSettingsPopupMax
                            end
                            if inputStringNumber > modifierSettingsPopupMax then
                                inputStringNumber = modifierSettingsPopupMax
                            end
                            modifierSettings[modifierSettingsPopupName] = inputStringNumber
                        end
                    elseif popup == "Set Velocity" then
                        if newInput then
                            if inputStringNumber < modifierSettingsPopupMin then
                                inputStringNumber = modifierSettingsPopupMin
                            end
                            if inputStringNumber > modifierSettingsPopupMax then
                                inputStringNumber = modifierSettingsPopupMax
                            end
                            if not tableInfo[modifierSettingsPopupName] then
                                tableInfo[modifierSettingsPopupName] = {}
                            end
                            for rowKey, _ in pairs(selectedArticulations) do
                                tableInfo[modifierSettingsPopupName][rowKey] = inputStringNumber
                            end
                        end
                    end

                    popupGone = false
                    popup = false
                end
                reaper.ImGui_EndPopup(ctx)
                
            end 
        end
        
        
        local center_x, center_y = reaper.ImGui_Viewport_GetCenter(reaper.ImGui_GetWindowViewport(ctx))
        reaper.ImGui_SetNextWindowPos(ctx, center_x, center_y, reaper.ImGui_Cond_Appearing(), 0.5, 0.5)
        
        if reaper.ImGui_BeginPopupModal(ctx, "Overwrite file", nil, reaper.ImGui_WindowFlags_AlwaysAutoResize()) then
            reaper.ImGui_Text(ctx, "Articulation map already exists!\n\nDo you want to create it with a new name?")
            
            if reaper.ImGui_Button(ctx, 'Overwrite', 120, 30) or enter or reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_O(), false) then 
                export.writeFile(overWriteFile_filePath, overWriteFile_text)
                addMap.updateOrAddMapAfterWait()
                reaper.ImGui_CloseCurrentPopup(ctx) 
            end
            reaper.ImGui_SameLine(ctx)
            setToolTipFunc("Press O or enter on keyboard")
            
            if reaper.ImGui_Button(ctx, 'Unique file', 120, 30) or reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_U(), false) then 
                export.writeFile(overWriteFile_uniqueFilePath, overWriteFile_text)
                addMap.updateOrAddMapAfterWait()
                reaper.ImGui_CloseCurrentPopup(ctx) 
            end 
            reaper.ImGui_SameLine(ctx)
            setToolTipFunc("Press U on keyboard")
            
            if reaper.ImGui_Button(ctx, 'Cancel', 120, 30) or escape or reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_C(), false) then
                reaper.ImGui_CloseCurrentPopup(ctx) 
            end 
            setToolTipFunc("Press C or escape on keyboard")
            
            reaper.ImGui_EndPopup(ctx)
        end

        if popup == "Import Articulation Scripts" then 
            reaper.ImGui_OpenPopup(ctx, "Import Articulation Scripts")
        end

        local center_x, center_y = reaper.ImGui_Viewport_GetCenter(reaper.ImGui_GetWindowViewport(ctx))
        reaper.ImGui_SetNextWindowPos(ctx, center_x, center_y, reaper.ImGui_Cond_Appearing(), 0.5, 0.5)
        if reaper.ImGui_BeginPopupModal(ctx, "Import Articulation Scripts", nil, reaper.ImGui_WindowFlags_AlwaysAutoResize()) then
            local openSelected
            if not focusedBankToImport then focusedBankToImport = 1 end
            local w = windowW - 32
            
            if reaper.ImGui_BeginChild(ctx, "banksTable", w, 400) then
                for i, bank in ipairs(banksForImport) do
                    if reaper.ImGui_Selectable(ctx, getReabankMapName(bank) .. "##" .. i, i == focusedBankToImport, reaper.ImGui_SelectableFlags_AllowDoubleClick()) then
                        focusedBankToImport = i
                        
                        if focusedBankToImport_lasttime_sel and reaper.time_precise() - focusedBankToImport_lasttime_sel < 0.3 then 
                            openSelected = true
                        end
                        focusedBankToImport_lasttime_sel = reaper.time_precise()
                    end
                    focusedBank = bank
                end
                
                reaper.ImGui_EndChild(ctx)
            end

            if downArrow_pressed then
                focusedBankToImport = focusedBankToImport + 1
                if focusedBankToImport > #banksForImport then 
                    focusedBankToImport = 1 
                end
            end
            if upArrow_pressed then
                focusedBankToImport = focusedBankToImport - 1
                if focusedBankToImport < 1 then 
                    focusedBankToImport = #banksForImport
                end
            end

            if reaper.ImGui_Button(ctx, 'Open selected', 120, 30) or (not cmd and reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Enter(), false)) or openSelected then 
                importReabankFromTbl(banksForImport[focusedBankToImport])
                reaper.ImGui_CloseCurrentPopup(ctx) 
                ImportScripts = false
                focusedBankToImport = nil
                popup = false
            end 
            reaper.ImGui_SameLine(ctx)
            setToolTipFunc("Press Enter to open selected")


            if reaper.ImGui_Button(ctx, 'Cancel', 120, 30) or escape or reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_C(), false) then
                reaper.ImGui_CloseCurrentPopup(ctx) 
                ImportScripts = false
                focusedBankToImport = nil
                popup = false
            end 
            setToolTipFunc("Press C or escape on keyboard")            
            reaper.ImGui_SameLine(ctx)
            

            
            if reaper.ImGui_Button(ctx, 'Generate Articulation Scripts for all', 240, 30) or (cmd and reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Enter(), false)) then                
                local store = deepcopy({tableInfo = tableInfo, mapName = mapName, instrumentSettings = instrumentSettings, mapping = mapping})

                for _, bank in ipairs(banksForImport) do
                    importReabankFromTbl(bank)
                    export.createObjectForExport()
                end
                resetCreator()
                openArticulationFolder()
                ImportScripts = false
                focusedBankToImport = nil
                popup = false

                tableInfo = store.tableInfo
                mapName = store.mapName
                instrumentSettings = store.instrumentSettings
                mapping = store.mapping
                
                reaper.ImGui_CloseCurrentPopup(ctx) 
            end 
            setToolTipFunc("Press Super+enter on keyboard")
                
            reaper.ImGui_EndPopup(ctx)
        end
        
        
        counter = 0
        for _, _ in pairs(selectedArticulations) do counter = counter + 1 end
        multipleSelected = counter > 1
               
               
        --windowW, windowH = reaper.ImGui_GetWindowSize(ctx)
        --reaper.ImGui_PopStyleColor(ctx, 4)
        reaper.ImGui_PopStyleVar(ctx, varAmount)
        reaper.ImGui_PopFont(ctx)

        reaper.ImGui_EndChild(ctx)
        dropFiles()

        windowW, windowH = reaper.ImGui_GetWindowSize(ctx)
        windowH = windowH - 8
        docking.setCurrent(ctx)
        reaper.ImGui_End(ctx)
    end


        

    if reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Escape()) then
        -- reaper.JS_Window_SetFocus(focusedWindow)
        if popup then
            popup = false 
            setFocus = focusedItem and math.floor(focusedItem)
            adjust = -1
        else
            -- CONSIDER: MAYBE I'll CHANGE THIS BEHAVIOR
            setFocus = focusedItem and math.floor(focusedItem)
            adjust = -1
        end
    end
    
    --[[
    if reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Z()) and cmd and ctrl then
        tableInfo = undo_redo.undo(tableInfo)
    end
    if reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Z()) and cmd and shift and ctrl then
        tableInfo = undo_redo.redo(tableInfo)
    end
    ]]

    --modern_ui.ApplyReaperThemeToImGui_end()
    modern_ui.ending(ctx)
    
    if firstLoop then 
        --editFirstSelected()
        firstLoop = false
    end
    ----------------------
    -- toolbar settings --
    ----------------------
    if not toolbarSet then
        setToolbarState(true)
        toolbarSet = true
    end

    if open and not closeAppWindow then 
        reaper.defer(loop) 
    else
    end
end

reaper.defer(loop)

reaper.atexit(exit)
