-- @noindex

local ex = {}

local file_handling = require("file_handling")
local json = require("json")
local embed_ui = require("embed_ui").main
local export = require("export")

local contextName = "Articulation_Scripts"
 
local function getLuaTable(mapName)
    local specificFilePath = articulationScriptsPath .. seperator .. mapName .. ".jsfx"
    local jsonString = file_handling.readFileForJsonLine(specificFilePath)
    if jsonString then
        local luaTable = json.decodeFromJson(jsonString)
        return luaTable or {}
    end
    return {}
end

local function findLargestDelay(luaTable)
    local largestDelay = 0
    if luaTable and luaTable.tableInfo and luaTable.tableInfo.Delay then
        for _, value in pairs(luaTable.tableInfo.Delay) do
            if value < largestDelay then
                largestDelay = value
            end
        end
    end
    return largestDelay 
end


--[[ 

local stateName = "ArticulationScripts"
if not appSettings then 
    if reaper.HasExtState(stateName, "appSettings") then 
        local settingsStr = reaper.GetExtState(stateName,"appSettings") 
        appSettings = json.decodeFromJson(settingsStr)
    else    
        appSettings = {}
    end
end
 ]]



function export.addMapToTrack(track, mapName, forceFxIndex)
    if not track then return end
    local fxNumber = forceFxIndex and forceFxIndex or track_depending_on_selection.findArticulationScript(track)
    if fxNumber then 
        reaper.TrackFX_Delete(track, fxNumber)
    end

    --local fxIndex = reaper.TrackFX_AddByName(track, (mapName), false, -1)
    local fxIndex = reaper.TrackFX_AddByName(track, ("JS: " .. mapName .. " (Articulation Script)"), false, -1)
    if fxIndex == -1 then
        --fxIndex = reaper.TrackFX_AddByName(track, "MIDI Note Filter", false, -1)
        fxIndex = reaper.TrackFX_AddByName(track, mapName, false, -1)
        if fxIndex ~= -1 then 
            reaper.TrackFX_Delete(track, fxIndex)
            fxIndex = reaper.TrackFX_AddByName(track, ("JS: " .. mapName .. " (Articulation Script)"), false, -1)
        end
    end
    if fxIndex ~= -1 then
        -- in case the articulation map is auto floating
        local val = reaper.TrackFX_GetFloatingWindow(track, fxIndex)
        if val then reaper.TrackFX_Show(track, fxIndex, 2) end

        if not fxNumber then fxNumber = 0 end
        reaper.TrackFX_CopyToTrack(track, fxIndex, track, fxNumber, true)
        
        if appSettings and appSettings.alwaysEmbedUi then
            embed_ui(track, fxNumber)
        end
    end

    local luaTable = getLuaTable(mapName)
    
    if luaTable and luaTable.instrumentSettings then 
        if not luaTable.instrumentSettings.usePDC then
            local largestDelay = findLargestDelay(luaTable)
            if largestDelay and largestDelay < 0 then 
                --local offsetFlag = reaper.GetMediaTrackInfo_Value(track, "I_PLAY_OFFSET_FLAG" )            
                reaper.SetMediaTrackInfo_Value(track, "I_PLAY_OFFSET_FLAG", 0)
                reaper.SetMediaTrackInfo_Value(track, "D_PLAY_OFFSET", largestDelay < 0 and largestDelay/1000 or 0)
            end
        else
            reaper.SetMediaTrackInfo_Value(track, "I_PLAY_OFFSET_FLAG", 1)
        end

        -- The script can only tell a played note from a played-back one if something in
        -- the input FX chain notes what was played, so the pair is installed together --
        -- and taken apart again, so a track that used to carry a script wanting the
        -- marker is not left with one nothing reads.
        local live_midi_marker = require("live_midi_marker")
        if luaTable.instrumentSettings.useLiveMidiMarker then
            live_midi_marker.addToTrack(track)
        else
            live_midi_marker.removeFromTrack(track)
        end

        if luaTable.instrumentSettings.addKeyswitchNamesToPianoRoll then
            -- What an articulation is called depends on this map's own settings, and
            -- the name builder reads them as a global. It holds whatever map was read
            -- last, which on a fresh session is nothing at all -- so it is set from the
            -- map being added, the same way reading a script off a track sets it.
            instrumentSettings = luaTable.instrumentSettings or {}

            -- The live articulations come back separately, because they are not in any
            -- layer. They are played from the keyboard like a keyswitch is, so the notes
            -- that trigger them are named in the piano roll alongside them.
            local articulationLayers, _, liveArticulations = export.getArticulationsLayers(luaTable.tableInfo)

            local overwrite = luaTable.instrumentSettings.addKeyswitchNamesOverwriteAllNotes --reaper.ShowMessageBox("Overwrite old MIDI note and cc names", "SELECT",1) == 1
            for t = 0, reaper.CountSelectedTracks(0)- 1 do
                track = reaper.GetSelectedTrack(0,t)
                if overwrite then
                    for n = 0, 255 do
                        if luaTable.instrumentSettings.addKeyswitchNamesOverwriteAllNotes and n < 128 then 
                            reaper.SetTrackMIDINoteNameEx( 0, track, n, 0, "" )
                        end
                        if luaTable.instrumentSettings.addKeyswitchNamesOverwriteAllCC and n >= 128 then 
                            reaper.SetTrackMIDINoteNameEx( 0, track, n, 0, "" )
                        end
                    end
                end
            end

            -- number = numberStr:gsub("CC","") + 128
            local usedKeyswitches = {}
            local usedCCswitches = {}
            for layerCounter, artLayer in pairs(articulationLayers) do        
                for i, art in ipairs(artLayer) do
                    if art.keyswitchInfo and #art.keyswitchInfo == 1 and not usedKeyswitches[art.keyswitchInfo[1].key] then   
                        local key = art.keyswitchInfo[1].key                            
                        reaper.SetTrackMIDINoteNameEx( 0, track, key, 0, luaTable.instrumentSettings.addKeyswitchNamesToPianoRollOnlyUseTitle and art.Title or art.articulation )                            
                        usedKeyswitches[art.keyswitchInfo[1].key] = true
                    end
                    --if art.ccswitchInfo and not usedCCswitches[art.ccswitchInfo.key]  then
                    --    reaper.SetTrackMIDINoteNameEx( 0, track, art.ccswitchInfo.number + 128, 0, art.articulation )
                    --    usedCCswitches[art.ccswitchInfo.number]
                    --end
                end
            end                

            -- A live articulation has no keyswitch: nothing selects it, so it is not in
            -- usedKeys and never got a keyswitchInfo. What it does have is the MIDI it
            -- sends, and a note in there is a key on the keyboard exactly as a keyswitch
            -- is -- the one that plays it. Named after the keyswitches and only where
            -- nothing is named already, so a key that is both keeps the articulation it
            -- selects.
            local live_articulations = require("live_articulations")
            for _, art in ipairs(liveArticulations or {}) do
                local name = luaTable.instrumentSettings.addKeyswitchNamesToPianoRollOnlyUseTitle
                    and art.Title or art.articulation
                if name and tostring(name):match("%S") then
                    for _, trigger in ipairs(live_articulations.triggers(art)) do
                        local key = trigger[1] == 0x90 and trigger[2]
                        -- Asked for as a number and as text both: a Note column is
                        -- stored as a number in nearly every map, but not in all of them,
                        -- and the keyswitches above marked the key in whichever form the
                        -- map holds it.
                        if key and key >= 0 and key < 128
                            and not usedKeyswitches[key] and not usedKeyswitches[tostring(key)] then
                            reaper.SetTrackMIDINoteNameEx( 0, track, key, 0, name )
                            usedKeyswitches[key] = true
                        end
                    end
                end
            end
        end

        if luaTable.instrumentSettings.addCCNamesToTrack then
            for num, name in pairs(luaTable.instrumentSettings.ccNamesOnTrack) do
                if name ~= "" then
                    reaper.SetTrackMIDINoteNameEx( 0, track, num + 128, 0, name )                            
                end
            end
        end
    end
end


local function getArticulationScriptSettings(track, fxIndex)
    local articulationScriptSettings = {}
    
    local param_count = reaper.TrackFX_GetNumParams(track, fxIndex)
    
    for p = 0, param_count - 1 do
        local retval, param_name = reaper.TrackFX_GetParamName(track, fxIndex, p)
        local value = reaper.TrackFX_GetParam(track, fxIndex, p)
        articulationScriptSettings[param_name] = value
    end
    return articulationScriptSettings
end

local function setArticulationScriptSettings(track, fxIndex, articulationScriptSettings)    
    local param_count = reaper.TrackFX_GetNumParams(track, fxIndex)
    for p = 0, param_count - 1 do
        local retval, param_name = reaper.TrackFX_GetParamName(track, fxIndex, p)
        if articulationScriptSettings[param_name] and param_name ~= "PDC delay" then
            reaper.TrackFX_SetParam(track, fxIndex, p, articulationScriptSettings[param_name])
        end
    end
end

function ex.updateOrAddMapAfterWait()   
    if overWriteFile_Wait == "UpdateMap" then 
        ex.updateMapOnInstrumentsWithMap(overWriteFile_Wait_Name)
    elseif overWriteFile_Wait == "AddMap" then
        ex.addMapToInstruments(overWriteFile_Wait_Name)
    end
end

-- importerVals is handed to the generator as it is. The one thing anybody passes in it is
-- overwrite, which Live preview needs: without it the generator stops to ask whether to
-- overwrite the file, and a question asked twice a second is not a question.
function ex.updateMapOnInstrumentsWithMap(mapName, importerVals)       
    if not overWriteFile_Wait then 
        export.createObjectForExport(importerVals) -- generate script
    else
        overWriteFile_Wait = false
    end
    
    if not overWriteFile_Wait then 
        local somethingAdded = false
        for i = 0, reaper.GetNumTracks() - 1 do
            local track = reaper.GetTrack(0, i)
            local fxFound = false
            local fxAmount = reaper.TrackFX_GetCount(track)
            for fxIndex = 0, fxAmount - 1 do
                local _, fxName = reaper.TrackFX_GetFXName(track, fxIndex)
                if fxName:find(" (Articulation Script)", 1, true) and fxName:find(mapName, 1, true) ~= nil then
                    local articulationScriptSettings = getArticulationScriptSettings(track, fxIndex)
                    export.addMapToTrack(track, mapName, fxIndex)
                    setArticulationScriptSettings(track, fxIndex, articulationScriptSettings) 
                    --break
                    somethingAdded = true
                end
            end
        end
        --if somethingAdded then
        reaper.SetExtState(contextName, "ReloadArticulation", "1", true) 
        --end
        return somethingAdded
    else
        overWriteFile_Wait_Name = mapName
        overWriteFile_Wait = "UpdateMap"
    end
end

function ex.addMapToInstruments(mapName, doNotOverwrite, importerVals)          
    if not overWriteFile_Wait and not doNotOverwrite then 
        export.createObjectForExport(importerVals) -- generate script
    else
        overWriteFile_Wait = false
    end

    if not overWriteFile_Wait then         
        local midiEditor = reaper.MIDIEditor_GetActive()
        local forgroundHwnd = reaper.JS_Window_GetForeground()
        if forgroundHwnd == midiEditor then 
            local take = reaper.MIDIEditor_GetTake(midiEditor)            
            local track = reaper.GetMediaItemTake_Track(take)
            export.addMapToTrack(track, mapName)-- .. " (Articulation script)")
        else        
            local somethingAdded = false
            for i = 0, reaper.GetNumTracks() - 1 do
                local track = reaper.GetTrack(0, i)
                if reaper.IsTrackSelected(track) then
                    export.addMapToTrack(track, mapName)-- .. " (Articulation script)")
                end
            end        
        end
        reaper.SetExtState(contextName, "ReloadArticulation", "1", true) 
        --return somethingAdded
    else                
        overWriteFile_Wait_Name = mapName
        overWriteFile_Wait = "AddMap"
    end
end



return ex