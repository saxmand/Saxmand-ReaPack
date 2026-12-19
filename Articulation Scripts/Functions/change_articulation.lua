-- @noindex

local export = {}

-- For noteText, which picks the quote character REAPER wraps a note's text in.
local file_handling = require("file_handling")
-- For visible(), which says which layers the dynamic-layer rules leave on show.
local dynamic_layers = require("dynamic_layers")
-- For the "LT: " a live articulation is written with on a note, the MIDI it sends, and
-- the program change that lets a recording of it be named afterwards.
local live_articulations = require("live_articulations")

local takeClickState = { name = nil, time = 0, count = 0 }

local function findParamWithNameAndSetTo(track, fx_index, name, val)
    if not track or not fx_index or not name or not val then 
        return false
    end
    -----------------------------------------------------------
    -- Find parameter
    -----------------------------------------------------------
    local param_count = reaper.TrackFX_GetNumParams(track, fx_index)
    local param_index = nil

    for p = 0, param_count - 1 do
        local retval, param_name = reaper.TrackFX_GetParamName(track, fx_index, p, "")
        if retval and param_name:lower():find(name:lower(), 1, true) then
            param_index = p
            break
        end
    end

    -----------------------------------------------------------
    -- Set value
    -----------------------------------------------------------
    if param_index and val then
        reaper.TrackFX_SetParam(track, fx_index, param_index, val)
    end
end


function export.findParamWithNameValue(track, fx_index, name)
    if not track or not fx_index or not name then 
        return false
    end
    -----------------------------------------------------------
    -- Find parameter
    -----------------------------------------------------------
    local param_count = reaper.TrackFX_GetNumParams(track, fx_index)
    local param_index = nil

    for p = 0, param_count - 1 do
        local retval, param_name = reaper.TrackFX_GetParamName(track, fx_index, p, "")
        if retval and param_name:lower():find(name:lower(), 1, true) then
            param_index = p
            break
        end
    end

    -----------------------------------------------------------
    -- Get value
    -----------------------------------------------------------
    if param_index then
        local val, min, max = reaper.TrackFX_GetParam(track, fx_index, param_index)
        return val, min, max
    end
end

function export.setSliderOnArticulationScripts(track, slider_name, value)
    local fx_index = track_depending_on_selection.findArticulationScript(track)
    if fx_index and value then
        findParamWithNameAndSetTo(track, fx_index, slider_name, value)
    end
end

function export.setSliderOnArticulationScripts_allTracks(slider_name, value)
    reaper.Undo_BeginBlock()
    for i = 0, reaper.CountTracks(0) - 1 do
        local track = reaper.GetTrack(0, i)
        export.setSliderOnArticulationScripts(track, slider_name, value)
    end
    reaper.Undo_EndBlock(string.format("Set FX slider '%s'", slider_name), -1)
end


function getNoteText(take, noteChannel, notePpqpos, notePitch)
    local i = 0
    local notationTexts = {}
    while true do
        local retval, selected, muted, ppqpos, _type, msg = reaper.MIDI_GetTextSysexEvt(take, i)
        if not retval then break end -- Stop if no more events
        -- Check if it's a notation text event (type -1)
        if _type == 15 then
            local eventType, channel, pitch, articulation = msg:match('(%S+) (%d+) (%d+) text%s+"?([^"]+)"?')
            if eventType == "NOTE" and tonumber(channel) == noteChannel and tonumber(ppqpos) == notePpqpos and tonumber(pitch) == notePitch then
                return articulation
            end
        end
        i = i + 1 -- Move to the next event
    end
end

function split_exact(str, sep)
    sep = sep or " / "
    local t = {}
    local pattern = "(.-)" .. sep:gsub("(%p)", "%%%1") -- escape special chars
    local last_end = 1
    local s, e, cap = str:find(pattern, 1)
    while s do
        table.insert(t, cap)
        last_end = e + 1
        s, e, cap = str:find(pattern, last_end)
    end
    table.insert(t, str:sub(last_end))

    if t[#t] == "" then t[#t] = nil end

    return t
end

-- A note's text, split into the layer parts and the live articulation named at the end of
-- it, if there is one.
--
-- Everything that reads the text back counts the parts off against the layers in order. A
-- live articulation is not one of them, so it has to come out first -- left in, it would
-- be read as the part belonging to whichever layer it lines up with, and that layer would
-- then be reported as naming an articulation it does not have.
local function splitNoteText(currentText)
    local parts, live = {}, nil
    for _, part in ipairs(split_exact(currentText)) do
        local name = live_articulations.nameFromNote(part)
        if name then
            live = name
        else
            parts[#parts + 1] = part
        end
    end
    return parts, live
end

-- A layer's name as it was typed, joins and all. Not what a surface shows -- that drops
-- the ":N", which is exactly the part that says which layers are faces of one thing.
local function rawNameOf(layerInfo)
    return function(number)
        local info = layerInfo and (layerInfo[number] or layerInfo[tostring(number)])
        local name = info and info.name
        if type(name) == "string" and name ~= "" then return name end
        return "Layer " .. number
    end
end

-- Which layers the script is showing, as its sliders stand right now.
--
-- A layer the dynamic-layer rules have switched off is not part of what the instrument
-- is set to. Its slider keeps whatever it last held, so naming it in a note would claim
-- an articulation the player is not on -- and reading that text back would select it.
--
-- Layers a map says nothing about are shown, which is every map written before the
-- Dynamic Layers tab existed, so this answers "all of them" unless a map says otherwise.
local function shownLayers(track, artSliders, layerInfo)
    local layers, selected = {}, {}
    for i, slider in ipairs(artSliders or {}) do
        local number = slider.layer or i
        layers[#layers + 1] = { number = number }
        if slider.fxNumber then
            -- The slider counts from zero and a layer's articulations from one.
            local idx = reaper.TrackFX_GetParam(track, slider.fxNumber, slider.param)
            selected[number] = math.floor(idx) + 1
        end
    end
    return dynamic_layers.visible(layers, selected, layerInfo, rawNameOf(layerInfo))
end

local function getArtNameFromSliders(track, artSliders, layerInfo)
    local shown = shownLayers(track, artSliders, layerInfo)
    -- Built as a list rather than joined as it goes: a skipped layer used to leave the
    -- separator behind it, which with layers being switched off is no longer a corner case.
    local parts = {}
    for i, slider in ipairs(artSliders) do
        local selectedArticulationIdx, min, max = reaper.TrackFX_GetParam(track, slider.fxNumber, slider.param) -- 0 is the parameter index, 0 is the parameter value
        if selectedArticulationIdx > -1 and selectedArticulationIdx <= max and not slider.live
            and shown[slider.layer or i] ~= false then
            local artNameFromSlider = triggerTableLayers[i][selectedArticulationIdx + 1].articulation
            parts[#parts + 1] = artNameFromSlider
        end
    end
    return table.concat(parts, " / ")
end


-- The name a note gets when one layer's articulation was chosen for that note rather than
-- taken from the slider -- which is what auto articulation does, every note of a take
-- getting the one its own length calls for.
--
-- Every other layer reads as it stands, so a note named this way says the same about the
-- rest of the map as a note named any other way does.
function export.nameWithArticulation(track, artSliders, layerInfo, layerNumber, articulation)
    local shown = shownLayers(track, artSliders, layerInfo)
    local parts = {}
    for i, slider in ipairs(artSliders or {}) do
        local layer = slider.layer or i
        if layer == layerNumber then
            parts[#parts + 1] = articulation
        elseif not slider.live and shown[layer] ~= false then
            local idx, min, max = reaper.TrackFX_GetParam(track, slider.fxNumber, slider.param)
            local inLayer = triggerTableLayers and triggerTableLayers[i]
            if idx > -1 and idx <= max and inLayer and inLayer[math.floor(idx) + 1] then
                parts[#parts + 1] = inLayer[math.floor(idx) + 1].articulation
            end
        end
    end
    return table.concat(parts, " / ")
end

-- wanted is the articulation the caller means, where it knows: the entry a surface was
-- clicking, which carries the layer it is in.
--
-- A name can be in more than one layer -- Synchron's "Soft" is in three of them -- and
-- matching on the name alone took whichever came first, so clicking one of them moved a
-- different layer's slider. With the layer to go on there is no guessing.
-- The script's layers in order, as dynamic_layers wants them.
local function layerListOf(triggerTableLayers)
    local list = {}
    for number = 1, #(triggerTableLayers or {}) do
        if triggerTableLayers[number] then list[#list + 1] = { number = number } end
    end
    return list
end

-- Where a name sits in one layer. Asked of that layer alone, which is what keeps a name
-- that is in several layers from being taken for the wrong one.
local function nameFinderFor(triggerTableLayers)
    return function(layerNumber, name)
        if name == nil then return nil end
        for index, art in ipairs((triggerTableLayers or {})[layerNumber] or {}) do
            if not art.live and art.articulation == name then return index end
        end
        return nil
    end
end

local function updateSliderFromArticulation(track, articulation, wanted)
    local triggerTables, triggerTableLayers, triggerTableKeys, artSliders, articulationNotFoundParam,
        _, layerInfo = readArticulationScript(track, name)


    if articulation then
        local existsInScript
        local isAToggle = false
        local isToggleOn = false
        local wantedLayer = wanted and wanted.layer
        for i, art in ipairs(triggerTables) do
            if art.articulation == articulation
                and (not wantedLayer or art.layer == wantedLayer) then
                local selectedArticulationIdx, artMin, artMax = reaper.TrackFX_GetParam(track,
                    artSliders[art.layer].fxNumber, artSliders[art.layer].param)
                isAToggle = math.floor(artMax) == 0
                isToggleOn = math.floor(selectedArticulationIdx) == math.floor(artMin)
                local sliderVal = isAToggle and (isToggleOn and 1 or 0) or art.artInLayer
                reaper.TrackFX_SetParam(track, artSliders[art.layer].fxNumber, artSliders[art.layer].param, sliderVal)

                local liveArticulationMidiMap = live_articulations.buildArticulationMidiMap(triggerTableLayers)
                live_articulations.sendArticulationProgramChanges(track, artSliders, liveArticulationMidiMap,
                    art.layer, math.floor(selectedArticulationIdx))

                existsInScript = art
                break;
            end
        end
        return existsInScript, triggerTableLayers, artSliders, isAToggle, isToggleOn, layerInfo
    else
        return {}, triggerTableLayers, artSliders, false, false, layerInfo
    end
end

local function updateSlidersOnAllTrack(articulation, wanted)
    for t = 0, reaper.CountSelectedTracks(0) - 1 do
        local track = reaper.GetSelectedTrack(0, t)
        updateSliderFromArticulation(track, articulation, wanted)
    end
end

-- Function to set notation text for selected notes
local function setNotationText(take, articulation, allNotes, forceInsert, wanted)
    local takeTrack = reaper.GetMediaItemTake_Track(take)
    local existsInScript, triggerTableLayers, artSliders, isAToggle, isToggleOn, layerInfo =
        updateSliderFromArticulation(takeTrack, articulation, wanted)
    -- After the sliders have been set, so this is the state the note is being named for.
    local shown = shownLayers(takeTrack, artSliders, layerInfo)
    
    local noArticaultionProvided = articulation == nil 
    if (existsInScript and existsInScript.articulation) or noArticaultionProvided then
        local _, numNotes = reaper.MIDI_CountEvts(take)
        local nothingSelected = reaper.MIDI_EnumSelNotes(take, 0) == -1
        for noteidx = 0, numNotes - 1 do
            local retval, selected, muted, notePpqpos, endppqpos, noteChannel, notePitch, vel = reaper.MIDI_GetNote(take, noteidx)
            if allNotes or selected then
                local newName = ""
                local artLayer
                -- look more at this
                local currentText = getNoteText(take, noteChannel, notePpqpos, notePitch)
                
                if not cmd and not forceInsert then
                    if currentText then
                        local arts, liveOnNote = splitNoteText(currentText)
                        --[[ for i, a in ipairs(arts) do
                            for _, t in ipairs(triggerTableLayers[existsInScript.layer]) do
                                if a == t.articulation then
                                    if isAToggle then
                                        --table.remove(arts, i)
                                        arts[i] = ""
                                    else
                                        arts[i] = articulation
                                    end
                                    break
                                end
                            end
                        end ]]
                        -- Read once for the whole rebuild, off the text as it stands.
                        local wasOn = dynamic_layers.readParts(
                            layerListOf(triggerTableLayers), arts, layerInfo,
                            nameFinderFor(triggerTableLayers), rawNameOf(layerInfo))

                        local newArtsTbl = {}
                        for layerIndex, layer in ipairs(triggerTableLayers) do
                            -- A layer the rules have switched off is left out of the name
                            -- altogether, rather than named with whatever its slider still holds.
                            if shown[layerIndex] ~= false then
                                local found = false
                                if existsInScript and existsInScript.layer == layerIndex then
                                    if not isAToggle or not isToggleOn and not existsInScript.live then
                                        table.insert(newArtsTbl, articulation)
                                    end
                                    --newArtsTbl[layerIndex] = (not isAToggle or not isToggleOn) and articulation or ""
                                else
                                    -- What this layer was on, according to the text as it
                                    -- stands. Which part of the text belongs to which layer is
                                    -- settled from the top rather than counted off in step: the
                                    -- text names only the layers that were on show, so the nth
                                    -- part is not the nth layer, and a name that is in more than
                                    -- one layer would otherwise be taken for whichever came
                                    -- first.
                                    local index = wasOn[layerIndex]
                                    local was = index and layer[index]
                                    if was and not was.live then
                                        table.insert(newArtsTbl, was.articulation)
                                        found = true
                                    end
                                    if not found then
                                        if #layer > 1 then
                                            if not layer[1].live then                                         
                                                table.insert(newArtsTbl, layer[1].articulation)
                                            end
                                            --newArtsTbl[layerIndex] = layer[1].articulation
                                        else
                                            if #triggerTableLayers == layerIndex and not layer[1].live then
                                                table.insert(newArtsTbl, "")
                                                --newArtsTbl[layerIndex] = ""
                                            end
                                        end
                                    end
                                end
                            end
                        end

                        --if not isToggleOn and isAToggle then
                        --    local insertIndex = existsInScript.layer--#arts + 1 <= existsInScript.layer and #arts+1 or existsInScript.layer
                        --table.insert(arts, insertIndex, articulation)
                        --end
                        --if #arts < #artSliders then
                        --    for i = 1, #artSliders - #arts do
                        -- table.insert(arts, "")
                        --    end
                        --end

                        -- A live articulation already named on this note is not
                        -- one of the layers and so was not rebuilt with them. Choosing an
                        -- articulation does not take it off the note.
                        if liveOnNote then
                            newArtsTbl[#newArtsTbl + 1] = live_articulations.nameOnNote(liveOnNote)
                        end

                        newName = table.concat(newArtsTbl, " / ")
                    else
                        newName = getArtNameFromSliders(takeTrack, artSliders, layerInfo)
                    end
                else
                    -- incase we force an articulation on a new note, we do not do it if it already has a note on it.
                    if forceInsert and currentText then
                        newName = nil
                    else
                        newName = getArtNameFromSliders(takeTrack, artSliders, layerInfo)
                    end
                end
                if newName then
                    local text = file_handling.noteText(noteChannel, notePitch, newName)
                    reaper.MIDI_InsertTextSysexEvt(take, selected, muted, notePpqpos, 15, text, true)
                end
            end
        end
        -- Resync the MIDI editor to update the changes
        reaper.MIDI_Sort(take)

        mirror_notation_to_unique_text_events(take)
    end
end

local function selectArticulationContaining(take, articulation)
    local takeTrack = reaper.GetMediaItemTake_Track(take)
    local triggerTables, triggerTableLayers, triggerTableKeys, artSliders, articulationNotFoundParam =
        readArticulationScript(track, name)
    local _, numNotes = reaper.MIDI_CountEvts(take)
    local nothingSelected = reaper.MIDI_EnumSelNotes(take, 0) == -1
    local selectedAmount = 0
    local deselected = 0
    local curSelectedAmount = 0
    local selectIfNothingSelected = {}
    for noteidx = 0, numNotes - 1 do
        local retval, selected, muted, notePpqpos, endppqpos, noteChannel, notePitch, vel = reaper.MIDI_GetNote(take,
            noteidx)
        local currentText = getNoteText(take, noteChannel, notePpqpos, notePitch)
        if currentText then
            local arts = split_exact(currentText)
            for i, a in ipairs(arts) do
                if selected then
                    curSelectedAmount = curSelectedAmount + 1
                end
                if a == articulation then
                    table.insert(selectIfNothingSelected, noteidx)
                    if selected then
                        selectedAmount = selectedAmount + 1
                        reaper.MIDI_SetNote(take, noteidx, true, nil, nil, nil, nil, nil, nil, true)
                        break
                    end
                elseif not ctrl and selected then
                    deselected = deselected + 1
                    reaper.MIDI_SetNote(take, noteidx, false, nil, nil, nil, nil, nil, nil, true)
                end
            end
        end
    end
    if (selectedAmount == 0 and #selectIfNothingSelected > 0) or (deselected == 0 and #selectIfNothingSelected > selectedAmount) then
        for _, noteidx in ipairs(selectIfNothingSelected) do
            reaper.MIDI_SetNote(take, noteidx, true, nil, nil, nil, nil, nil, nil, true)
        end
    end

    reaper.MIDI_Sort(take)
end

local function setNotationOrSelectNotes(take, articulation, allNotes, forceInsert, wanted)
    if shift and not forceInsert then
        selectArticulationContaining(take, articulation)
    else
        setNotationText(take, articulation, allNotes, forceInsert, wanted)
    end
end

-- Function to set notation text for selected notes
local function setNotationText_OLD(take, articulation, allNotes, isOff)
    local takeTrack = reaper.GetMediaItemTake_Track(take)
    local triggerTables, triggerTableLayers, triggerTableKeys, artSliders, articulationNotFoundParam =
        readArticulationScript(track, name)


    local _, numNotes = reaper.MIDI_CountEvts(take)
    local nothingSelected = reaper.MIDI_EnumSelNotes(take, 0) == -1
    for noteidx = 0, numNotes - 1 do
        local retval, selected, muted, notePpqpos, endppqpos, noteChannel, notePitch, vel = reaper.MIDI_GetNote(take,
            noteidx)
        if allNotes or selected then
            local newName = ""
            local artLayer
            -- look more at this
            if not cmd and #triggerTableLayers > 1 and fxNumber then
                -- find what layer the articulation belongs in, as I do not think the sliders update before we check here
                for i, art in ipairs(triggerTables) do
                    if articulation == art.articulation then
                        artLayer = art.layer
                        break
                    end
                end

                local currentText = getNoteText(take, noteChannel, notePpqpos, notePitch)
                local replacedName = false
                if currentText then
                    -- find and replace the current layer articulation
                    --[[
                    local arts = {}


                    for part in currentText:gmatch("([^/]+)") do
                        table.insert(arts, part:match("^%s*(.-)%s*$")) -- trim whitespace
                    end
                    ]]
                    local arts = split_exact(currentText)

                    if arts[artLayer] then
                        if isOff and arts[artLayer] == articulation then
                            table.remove(arts, artLayer)
                        else
                            arts[artLayer] = articulation
                        end
                        newName = table.concat(arts, " / ")
                        replacedName = true
                    end
                    --[[
                    for i, art in ipairs(triggerTableLayers[artLayer]) do
                        if currentText:match(art.articulation) ~= nil then
                            newName = currentText:gsub(art.articulation, articulation)
                            artLayer = art.layer
                            replacedName = true
                            break
                        end
                    end
                    ]]
                end

                if not replacedName then
                    -- updates all articulations based on the slider settings
                    for i, slider in ipairs(artSliders) do
                        --if slider.layer == artLayer then
                        --    newName = newName .. (i > 1 and " / " or "") .. articulation
                        --else
                        local selectedArticulationIdx, min, max = reaper.TrackFX_GetParam(track, fxNumber, slider.param) -- 0 is the parameter index, 0 is the parameter value
                        if selectedArticulationIdx > -1 and selectedArticulationIdx <= max then
                            artNameFromSlider = triggerTableLayers[i][selectedArticulationIdx + 1].articulation
                            newName = newName .. (i > 1 and " / " or "") .. artNameFromSlider
                        end
                        --end
                    end
                end
                newName = newName      --.. " / "
            else
                newName = articulation --.. " / "
            end

            local text = file_handling.noteText(noteChannel, notePitch, newName)
            reaper.MIDI_InsertTextSysexEvt(take, selected, muted, notePpqpos, 15, text, true)
        end
    end
    -- Resync the MIDI editor to update the changes
    reaper.MIDI_Sort(take)

    mirror_notation_to_unique_text_events(take)
end

local function setArticulationOnAllSelectedTakes(articulation)
    -- Get the number of selected media items
    local itemCount = reaper.CountSelectedMediaItems(0)
    if itemCount > 0 then
        -- Iterate through selected media items
        for i = 0, itemCount - 1 do
            local item = reaper.GetSelectedMediaItem(0, i)

            -- Get the active take on the item
            local take = reaper.GetActiveTake(item)

            -- Check if the active take is a MIDI take
            if take and reaper.TakeIsMIDI(take) then
                setNotationOrSelectNotes(take, articulation, true)
            end
        end
    end
end

function setArticulationOnTrack(track, prg)
    local fxNumber, fxName = track_depending_on_selection.findArticulationScript(track)
    if fxNumber then
        local countArts = 0
        for i, slider in ipairs(artSliders) do
            local selectedArticulationIdx, artMin, artMax = reaper.TrackFX_GetParam(track, fxNumber, slider.param)
            if countArts + artMax < tonumber(prg) then
                countArts = countArts + artMax + 1
            else
                local newVal = prg - countArts
                if tonumber(selectedArticulationIdx) == 0 and artMin == 0 and artMax == 0 then
                    reaper.TrackFX_SetParam(track, fxNumber, slider.param, 1)
                    return true
                else
                    reaper.TrackFX_SetParam(track, fxNumber, slider.param, newVal)
                end
                break
            end
        end
    end
end


-- update when selected new notes in midi editor
function export.updateArticulationJSFX(take)
    if not take then return end

    local selIdx = reaper.MIDI_EnumSelNotes(take, 0)
    if selIdx == -1 then
        lastSelectedNote = nil
        return
    end

    local _, _, _, notePpqpos, endppqpos, noteChannel, notePitch, vel = reaper.MIDI_GetNote(take, selIdx)

    if lastSelectedNote
        and lastSelectedNote.pos    == notePpqpos
        and lastSelectedNote.endpos == endppqpos
        and lastSelectedNote.chan   == noteChannel
        and lastSelectedNote.pitch  == notePitch
        and lastSelectedNote.vel    == vel
    then
        return
    end

    lastSelectedNote = {
        pos    = notePpqpos,
        endpos = endppqpos,
        chan   = noteChannel,
        pitch  = notePitch,
        vel    = vel,
    }

    local currentText = getNoteText(take, noteChannel, notePpqpos, notePitch)
    if currentText then
        local arts = splitNoteText(currentText)
        -- Which part belongs to which layer, settled from the top: the text leaves out the
        -- layers that were not on show, so counting parts off against layers in step does
        -- not work, and a name that is in two layers would land in whichever came first.
        local chosen, shown = dynamic_layers.readParts(
            layerListOf(triggerTableLayers), arts, articulationLayerInfo,
            nameFinderFor(triggerTableLayers), rawNameOf(articulationLayerInfo))

        local allLayersFound = true
        for layerNumber = 1, #triggerTableLayers do
            local index = chosen[layerNumber]
            if index then
                if math.floor(artSelected[layerNumber]) ~= math.floor(index - 1) then
                    reaper.TrackFX_SetParam(track, fxNumber, artSliders[layerNumber].param, index - 1)
                end
                if articulationNotFoundParam then
                    reaper.TrackFX_SetParam(track, fxNumber, articulationNotFoundParam, 0)
                end
            elseif shown[layerNumber] then
                -- named by the text, but not by a name this layer has
                allLayersFound = false
            end
        end
        if not allLayersFound and articulationNotFoundParam then
            reaper.TrackFX_SetParam(track, fxNumber, articulationNotFoundParam, 1)
        end
    end
end

-- Every MIDI take the editor is working on, which is the selected items when there are
-- any and the editor's own take when there are not. The same takes the articulation of a
-- layer is written to; pulled out so a live articulation reaches exactly those.
local function forEachEditorTake(fn)
    local midiEditor = reaper.MIDIEditor_GetActive()
    if not midiEditor then return end

    local numItems = reaper.CountSelectedMediaItems(0)
    if numItems > 0 then
        for i = 0, numItems - 1 do
            local item = reaper.GetSelectedMediaItem(0, i)
            if reaper.IsMediaItemSelected(item) then
                for j = 0, reaper.CountTakes(item) - 1 do
                    local take = reaper.GetMediaItemTake(item, j)
                    if take and reaper.TakeIsMIDI(take) then fn(take) end
                end
            end
        end
    else
        local editor_take = reaper.MIDIEditor_GetTake(midiEditor)
        if editor_take then fn(editor_take) end
    end
end

-- Naming a live articulation on the notes that are selected.
--
-- It is not one of the layers, so it does not take one of their places in the name: it is
-- written as an extra part at the end with "LT: " in front of it, which is what tells it
-- apart when the text is read back. A note that already names one has that one replaced,
-- rather than ending up naming two.
local function nameLiveArticulationOnNotes(take, articulation)
    if not take or not reaper.TakeIsMIDI(take) then return end
    local onNote = live_articulations.nameOnNote(articulation)
    if not onNote then return end

    local takeTrack = reaper.GetMediaItemTake_Track(take)
    if not takeTrack then return end
    local _, _, _, artSliders, _, _, layerInfo = readArticulationScript(takeTrack)

    local _, numNotes = reaper.MIDI_CountEvts(take)
    local wrote = false
    for noteidx = 0, numNotes - 1 do
        local retval, selected, muted, notePpqpos, _, noteChannel, notePitch =
            reaper.MIDI_GetNote(take, noteidx)
        if retval and selected then
            -- The live articulation alone, with no layer named beside it.
            --
            -- A note that fires a live articulation is not playing an articulation of the
            -- layers: it is not sounding at all -- see the generated script, which sends
            -- the trigger and swallows the note -- so naming a layer on it would claim
            -- something that is not happening. Whatever the note said before is replaced.
            local text = file_handling.noteText(noteChannel, notePitch, onNote)
            reaper.MIDI_InsertTextSysexEvt(take, selected, muted, notePpqpos, 15, text, true)
            wrote = true
        end
    end

    if wrote then
        reaper.MIDI_Sort(take)
        mirror_notation_to_unique_text_events(take)
    end
end

function export.changeArticulation(art, articulation, focusIsOn, forceInsert, liveArticulationOff)
    --trackArticulationScripts = {}
    -- make this only happen if the selected track and item is the same
    --for i = 0, 15 do
    -- use this if in recording mode
    -- change this with keyswitches etc
    -- make auto articaultion naming after recording stops
    -- An articulation of the Instrument X track this one is linked to. Nothing is sent to
    -- an instrument and no slider moves: it is a mark on the selected notes, which
    -- Instrument X reads back. Answered here rather than at each surface's click, so
    -- every one of them -- the List Overview, the Keyboard Trigger, the web surface and
    -- the Stream Deck, which all come through here -- does the same thing.
    --
    -- On the press only. A surface calls this twice for one click, once as the mouse goes
    -- down and again as it comes up (which is what lets a live articulation stop its
    -- note), and a toggle asked twice is a toggle that never happened.
    if art and art.ix then
        if liveArticulationOff then return end
        -- The track the surfaces are showing, which is what the rest of this file reads
        -- it from as well.
        require("instrument_x_articulations").apply(art.track or track, art)
        return
    end

    if art and art.live then
        -- this is a live articulation, and we just need to send the articulation.
        --
        -- With a program change in front of it, which is the only thing that says which
        -- live articulation a recording of this was: the trigger itself is whatever MIDI
        -- the instrument wants, and says nothing about what it is for.
        if not liveArticulationOff then
            live_articulations.sendLiveTriggerProgramChange(art)
        end
        for key, val in ipairs(art.liveTriggers) do
            local msg1, msg2, msg3 = val[1], val[2], val[3]
            if liveArticulationOff then 
                if msg1 == 0x90 then
                    msg1 = 0x80
                    msg3 = 64
                    reaper.StuffMIDIMessage(0, msg1, msg2, msg3 )    
                    reaper.StuffMIDIMessage(0, msg1, msg2, msg3 )    
                    --reaper.ShowConsoleMsg(msg1 .. " - ".. msg2 .. " - ".. msg3 .. "\n")
                end
            else
                reaper.StuffMIDIMessage(0, msg1, msg2, msg3 )    
                --reaper.ShowConsoleMsg(msg1 .. " - ".. msg2 .. " - ".. msg3 .. "\n")
            end
        end
        -- And where the focus is on the music rather than on the track, the selected
        -- notes are named for it as well, so it can be played back from where it is
        -- written instead of only by hand.
        if not liveArticulationOff and focusIsOn == "editor" then
            forEachEditorTake(function(take)
                nameLiveArticulationOnNotes(take, articulation)
            end)
        end
        return 
    end
    -- we ensure to not continue on live articulation off, in case it's not triggered from a live articulation
    if liveArticulationOff then 
        return 
    end

    if focusIsOn == "track" then
        updateSlidersOnAllTrack(articulation, art)
    else
        --end
        -- Get the active MIDI editor
        local midiEditor = reaper.MIDIEditor_GetActive()
        if midiEditor and focusIsOn == "editor" then
            -- Get the active take in the MIDI editor
            -- local activeTake = reaper.MIDIEditor_GetTake(midiEditor)
            local numItems = reaper.CountSelectedMediaItems(0)
            if numItems > 0 then
                for i = 0, numItems - 1 do
                    local item = reaper.GetSelectedMediaItem(0, i)
                    if reaper.IsMediaItemSelected(item) then
                        local numTakes = reaper.CountTakes(item)
                        for j = 0, numTakes - 1 do
                            local take = reaper.GetMediaItemTake(item, j)
                            if take and reaper.TakeIsMIDI(take) then
                                -- MAYBE ENSURE THAT TAKE IS SELECTED
                                setNotationOrSelectNotes(take, articulation, false, forceInsert, art)
                            end
                        end
                    end
                end
            else
                local editor_take = reaper.MIDIEditor_GetTake(midiEditor)
                setNotationOrSelectNotes(editor_take, articulation, false, forceInsert, art)
            end
            -- if activeTake then
            -- Run the function to set notation text for selected notes
            --  setNotationOrSelectNotes(activeTake, articulation, false)
            -- end
        elseif focusIsOn == "take" then
            local threshold = settings and settings.clicks_to_set_take_articulations or 1
            if threshold <= 1 then
                setArticulationOnAllSelectedTakes(articulation)
            else
                local now = reaper.time_precise()
                if takeClickState.name == articulation and (now - takeClickState.time) <= 1.0 then
                    takeClickState.count = takeClickState.count + 1
                else
                    takeClickState.name  = articulation
                    takeClickState.count = 1
                end
                takeClickState.time = now
                if takeClickState.count >= threshold then
                    setArticulationOnAllSelectedTakes(articulation)
                    takeClickState.count = 0
                end
            end
        end
    end
end

local function isArticulationNotationMsg(msg)
    return msg:match("^NOTE %d+ %d+ text") ~= nil
end

-- Add the currently selected articulation (from the FX sliders) to any note in the take that
-- doesn't already have articulation text.
function export.addCurrentArticulationToNotesWithoutArticulations(take)
    if not take or not reaper.TakeIsMIDI(take) then return end

    local takeTrack = reaper.GetMediaItemTake_Track(take)
    if not takeTrack then return end

    local _, triggerTableLayers, _, artSliders, _, _, layerInfo = readArticulationScript(takeTrack)
    if not artSliders or #artSliders == 0 then return end
    local shown = shownLayers(takeTrack, artSliders, layerInfo)

    local _, noteCount = reaper.MIDI_CountEvts(take)
    local addedAny = false
    for noteidx = 0, noteCount - 1 do
        local retval, selected, muted, notePpqpos, _, noteChannel, notePitch = reaper.MIDI_GetNote(take, noteidx)
        if retval and not getNoteText(take, noteChannel, notePpqpos, notePitch) then
            local parts = {}
            for i, slider in ipairs(artSliders) do
                local idx = math.floor(reaper.TrackFX_GetParam(takeTrack, slider.fxNumber, slider.param))
                local layerList = triggerTableLayers[slider.layer]
                local art = layerList and layerList[idx + 1]
                -- art is nil when the slider points past the end of the layer, so it is
                -- asked about before it is indexed. A live articulation is left out of the
                -- name entirely; a missing one still contributes its empty slot, as before.
                -- So is a layer the dynamic-layer rules are not showing.
                if not (art and art.live) and shown[slider.layer or i] ~= false then
                    table.insert(parts, art and art.articulation or "")
                end
            end
            local newName = table.concat(parts, " / ")
            if newName ~= "" then
                local text = file_handling.noteText(noteChannel, notePitch, newName)
                reaper.MIDI_InsertTextSysexEvt(take, selected, muted, notePpqpos, 15, text, true)
                addedAny = true
            end
        end
    end

    if addedAny then
        reaper.MIDI_Sort(take)
    end
end

-- Remove all articulation notation text events from every MIDI take on a track. Used when an
-- articulation script FX is removed from the track entirely.
function export.removeArticulationTextFromTrack(track)
    if not track then return end

    local itemCount = reaper.CountTrackMediaItems(track)
    for i = 0, itemCount - 1 do
        local item = reaper.GetTrackMediaItem(track, i)
        local takeCount = reaper.CountTakes(item)
        for j = 0, takeCount - 1 do
            local take = reaper.GetMediaItemTake(item, j)
            if take and reaper.TakeIsMIDI(take) then
                local _, _, _, textCount = reaper.MIDI_CountEvts(take)
                local removedAny = false
                for k = textCount - 1, 0, -1 do
                    local retval, _, _, _, _type, msg = reaper.MIDI_GetTextSysexEvt(take, k)
                    if retval and _type == 15 and isArticulationNotationMsg(msg) then
                        reaper.MIDI_DeleteTextSysexEvt(take, k)
                        removedAny = true
                    end
                end
                if removedAny then
                    reaper.MIDI_Sort(take)
                    mirror_notation_to_unique_text_events(take)
                end
            end
        end
    end
end

-- Remove a take's articulation notation text wherever it no longer matches the track's current
-- articulation script (this also covers the track having no articulation script at all, since
-- nothing can match in that case).
function export.removeNonMatchingArticulationText(take)
    if not take or not reaper.TakeIsMIDI(take) then return end

    local takeTrack = reaper.GetMediaItemTake_Track(take)
    if not takeTrack then return end

    local _, triggerTableLayers = readArticulationScript(takeTrack)

    local _, _, _, textCount = reaper.MIDI_CountEvts(take)
    local removedAny = false
    for i = textCount - 1, 0, -1 do
        local retval, _, _, _, _type, msg = reaper.MIDI_GetTextSysexEvt(take, i)
        if retval and _type == 15 then
            local text = msg and msg:match('^NOTE %d+ %d+ text%s+"?([^"]*)"?$')
            if text then
                local matches = text ~= ""
                for layerIndex, articulationName in ipairs(split_exact(text)) do
                    local layerList = triggerTableLayers[layerIndex]
                    local found = false
                    if layerList then
                        for _, art in ipairs(layerList) do
                            if art.articulation == articulationName then
                                found = true
                                break
                            end
                        end
                    end
                    if not found then
                        matches = false
                        break
                    end
                end
                if not matches then
                    reaper.MIDI_DeleteTextSysexEvt(take, i)
                    removedAny = true
                end
            end
        end
    end

    if removedAny then
        reaper.MIDI_Sort(take)
    end
end

return export
