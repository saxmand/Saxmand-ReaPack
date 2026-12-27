-- @noindex

local export = {}

-- For noteText, which picks the quote character REAPER wraps a note's text in.
local file_handling = require("file_handling")
-- For visible(), which says which layers the dynamic-layer rules leave on show.
local dynamic_layers = require("dynamic_layers")
-- For the "LT: " a live articulation is written with on a note, the MIDI it sends, and
-- the program change that lets a recording of it be named afterwards.
local live_articulations = require("live_articulations")
-- For handing a click on the Creator's own table back to the Creator, which is the only
-- one that can play a map that is on no track.
local live_preview = require("live_preview")
-- Every write to the script goes through this, so a track in Touch, Write or Latch does
-- not get an automation lane of articulations for it. See automation_guard.lua.
local automation_guard = require("automation_guard")

local takeClickState = { name = nil, time = 0, count = 0 }

-- Choosing an articulation, as against a note carrying one into the script.
--
-- The script keeps the two apart, so that a note played live comes out as the articulation
-- that was CHOSEN however a recording has moved what is playing -- see last_selected.lua.
-- Which of the two a write is, only the thing doing the writing can say: @slider runs for
-- every slider in the script, so the script cannot tell a surface choosing an articulation
-- from a layer being collapsed while a recording rolls. So the choice is written here, with
-- it. A script generated before any of this has no slider for it and goes on as it was.
local function chooseInLayer(track, fxNumber, slider, value)
    automation_guard.run(function()
        automation_guard.setParam(track, fxNumber, slider.param, value)
        if slider.chosenParam then
            automation_guard.setParam(track, fxNumber, slider.chosenParam, value)
        end
    end)
end
export.chooseInLayer = chooseInLayer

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
        automation_guard.setParam(track, fx_index, param_index, val)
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

-- A note's text as the layers' parts, with any live articulation taken out of it.
--
-- Everything that reads the text back counts the parts off against the layers in order. A
-- live articulation is not one of them, so it has to come out -- left in, it would be read
-- as the part belonging to whichever layer it lines up with, and that layer would then be
-- reported as naming an articulation it does not have.
--
-- Taken out rather than handed back: a note is one thing or the other, so a text being
-- rebuilt with the layers in it is a text that is no longer a trigger's.
local function splitNoteText(currentText)
    local parts = {}
    for _, part in ipairs(split_exact(currentText)) do
        if not live_articulations.nameFromNote(part) then
            parts[#parts + 1] = part
        end
    end
    return parts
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
        -- What the layer holds, so the arrangement can tell a layer sitting past its last
        -- articulation -- a toggle switched off -- from one that is on something. Without
        -- it such a layer reads as letting everything through; see dynamic_layers.speaksFor.
        layers[#layers + 1] = { number = number,
                                articulations = triggerTableLayers
                                    and triggerTableLayers[number] or nil }
        if slider.fxNumber then
            -- The slider counts from zero and a layer's articulations from one.
            local idx = reaper.TrackFX_GetParam(track, slider.fxNumber, slider.param)
            selected[number] = math.floor(idx) + 1
        end
    end
    return dynamic_layers.visible(layers, selected, layerInfo, rawNameOf(layerInfo))
end

-- How many choices a layer offers, and whether that makes it a switch. Both live with the
-- rest of what a layer is; the background server asks the same questions.
local articulationsIn = dynamic_layers.articulationsIn
local layerIsASwitch = dynamic_layers.layerIsASwitch

-- The parts of a name, joined the way the script reads them back.
--
-- A layer with nothing chosen in it leaves an EMPTY part, not no part. The script takes
-- the parts by position -- part one is layer one -- so a layer that drops out of the
-- middle of the name has every layer after it read as the wrong one. Empty parts at the
-- end are dropped, since there is nothing after them to shift and a name should not
-- trail off in separators.
local function joinParts(parts)
    local last = 0
    for i, part in ipairs(parts) do
        if part ~= "" then last = i end
    end
    return table.concat(parts, " / ", 1, last)
end

local function getArtNameFromSliders(track, artSliders, layerInfo)
    local shown = shownLayers(track, artSliders, layerInfo)
    -- Built as a list rather than joined as it goes: a skipped layer used to leave the
    -- separator behind it, which with layers being switched off is no longer a corner case.
    local parts = {}
    for i, slider in ipairs(artSliders) do
        local layer = slider.layer or i
        if not slider.live and shown[layer] ~= false then
            local idx = reaper.TrackFX_GetParam(track, slider.fxNumber, slider.param)
            -- Asked by layer, not by where the slider sits: a live articulation has a
            -- slider of its own, so the two stopped lining up as soon as a map had one.
            local inLayer = triggerTableLayers and triggerTableLayers[layer]
            -- Nothing chosen in this layer -- the position past its last articulation,
            -- where a layer of one articulation sits when it is switched off -- has no
            -- entry to name. It still takes its place in the name; see joinParts.
            local art = inLayer and idx and idx > -1 and inLayer[math.floor(idx) + 1]
            parts[#parts + 1] = art and art.articulation or ""
        end
    end
    return joinParts(parts)
end

-- The same name, as the Creator's live preview holds it.
--
-- A preview is not a script: there is nothing on the track to read, no sliders to ask, and
-- what each layer is on lives in artSelected instead -- counting from zero, exactly as a
-- slider does, which is what lets the rest of the naming work either way. The rules it is
-- built by are the ones above: a layer the arrangement is not showing takes no place in
-- the name at all, a layer with nothing chosen in it takes an empty place rather than
-- none, and a live articulation is never part of a played note's name.
local function getArtNameFromPreview(layers, shown)
    local parts = {}
    for layer = 1, #(layers or {}) do
        local inLayer = layers[layer]
        local isLive = inLayer and inLayer[1] and inLayer[1].live
        if inLayer and not isLive and shown[layer] ~= false then
            local idx = math.floor(tonumber((artSelected or {})[layer]) or 0)
            local art = idx > -1 and inLayer[idx + 1]
            parts[#parts + 1] = art and not art.live and art.articulation or ""
        end
    end
    return joinParts(parts)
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
            local idx = reaper.TrackFX_GetParam(track, slider.fxNumber, slider.param)
            -- By layer rather than by slider, as above.
            local inLayer = triggerTableLayers and triggerTableLayers[layer]
            local art = inLayer and idx and idx > -1 and inLayer[math.floor(idx) + 1]
            -- An empty place rather than none, so the layers after it are still read as
            -- themselves. This used to drop the part, which moved every one after it.
            parts[#parts + 1] = art and art.articulation or ""
        end
    end
    return joinParts(parts)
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
        if triggerTableLayers[number] then
            -- With what the layer holds, as shownLayers passes it: a layer with nothing
            -- chosen in it says nothing, and that cannot be known from the number alone.
            list[#list + 1] = { number = number,
                                articulations = triggerTableLayers[number] }
        end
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
                local selectedArticulationIdx, artMin = reaper.TrackFX_GetParam(track,
                    artSliders[art.layer].fxNumber, artSliders[art.layer].param)
                -- One articulation in the layer, not a slider whose top is zero. The
                -- slider's range is the layer's row count, so a layer of one articulation
                -- reads 0..1 and never satisfied that -- which is why clicking one of
                -- these never switched anything: the click asked for the articulation it
                -- was already on, no slider moved, and the script sent nothing.
                isAToggle = layerIsASwitch(triggerTableLayers, art.layer)
                isToggleOn = math.floor(selectedArticulationIdx) == math.floor(artMin)
                local sliderVal = isAToggle and (isToggleOn and 1 or 0) or art.artInLayer
                chooseInLayer(track, artSliders[art.layer].fxNumber, artSliders[art.layer], sliderVal)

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

-- The state a note is about to be named against: what the layers are, which of them the
-- arrangement is showing, what each is on, and -- where a surface was clicked -- which
-- entry it was clicking.
--
-- Two places keep that state. A script on the track keeps it in its sliders, and asking it
-- is also the act of setting it: the slider is read as it was, then moved. The Creator's
-- live preview keeps it in artSelected and has no script anywhere, so there is nothing to
-- move and the click has already moved it. Both are answered here, in the same order, so
-- that everything below names a note by one set of rules whichever of the two is in front
-- of the surfaces.
local function articulationStateFor(takeTrack, articulation, wanted)
    if wanted and wanted.preview and not wanted.live then
        local layers = triggerTableLayers or {}
        local info = articulationLayerInfo
        local shown = dynamic_layers.visibleFor(layers, artSelected, info)
        local isAToggle = layerIsASwitch(layers, wanted.layer)
        -- Read the other way round from the slider path. There the slider still holds what
        -- it held before the click, so "on" is where it sits; here the click has already
        -- gone through artSelected, so a switch now sitting past its only articulation is
        -- one that WAS on and has just been switched off.
        local isToggleOn = isAToggle
            and math.floor(tonumber((artSelected or {})[wanted.layer]) or 0) ~= 0
        return wanted, layers, nil, isAToggle, isToggleOn, info, shown,
            function() return getArtNameFromPreview(layers, shown) end
    end
    local existsInScript, layers, artSliders, isAToggle, isToggleOn, info =
        updateSliderFromArticulation(takeTrack, articulation, wanted)
    -- After the sliders have been set, so this is the state the note is being named for.
    local shown = shownLayers(takeTrack, artSliders, info)
    return existsInScript, layers, artSliders, isAToggle, isToggleOn, info, shown,
        function() return getArtNameFromSliders(takeTrack, artSliders, info) end
end

-- Whether a note starting here is one a razor area asked for.
--
-- Half a tick's grace at either end, because the bounds have been through project seconds
-- and back and a note written exactly on the grid can come back a hair off it. Both ends
-- are nudged the same way, so a note sitting on a boundary belongs to the area that starts
-- there and not to the one that ends there.
local function startsWithin(ticks, position)
    for _, range in ipairs(ticks) do
        if position >= range.from - 0.5 and position < range.to - 0.5 then return true end
    end
    return false
end

-- Which notes a write is for.
--
-- A razor area names them by where they START. A note whose tail runs into the area was
-- played before the area began, and renaming it would change a note whose beginning the
-- area does not cover -- which is exactly the note somebody drawing an area around a
-- phrase is not asking about. Everything else names the selected ones, or takes the lot.
local function writesThisNote(selected, allNotes, withinTicks, position)
    if withinTicks then return startsWithin(withinTicks, position) end
    return allNotes or selected
end

-- Function to set notation text for selected notes
local function setNotationText(take, articulation, allNotes, forceInsert, wanted, withinTicks)
    local takeTrack = reaper.GetMediaItemTake_Track(take)
    local existsInScript, triggerTableLayers, artSliders, isAToggle, isToggleOn, layerInfo,
        shown, fullName = articulationStateFor(takeTrack, articulation, wanted)
    
    local noArticaultionProvided = articulation == nil 
    if (existsInScript and existsInScript.articulation) or noArticaultionProvided then
        local _, numNotes = reaper.MIDI_CountEvts(take)
        local nothingSelected = reaper.MIDI_EnumSelNotes(take, 0) == -1
        for noteidx = 0, numNotes - 1 do
            local retval, selected, muted, notePpqpos, endppqpos, noteChannel, notePitch, vel = reaper.MIDI_GetNote(take, noteidx)
            if writesThisNote(selected, allNotes, withinTicks, notePpqpos) then
                local newName = ""
                local artLayer
                -- look more at this
                local currentText = getNoteText(take, noteChannel, notePpqpos, notePitch)
                
                if not cmd and not forceInsert then
                    if currentText then
                        local arts = splitNoteText(currentText)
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
                                    -- A switch that was on has just been switched off, so
                                    -- this layer names nothing. It still takes its place:
                                    -- the script reads the parts by position, and leaving
                                    -- no place had every layer after it read as the wrong
                                    -- one. See joinParts.
                                    local names = not isAToggle
                                        or (not isToggleOn and not existsInScript.live)
                                    table.insert(newArtsTbl, names and articulation or "")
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
                                        -- The text said nothing about this layer.
                                        --
                                        -- A layer offering a choice is on something, so it
                                        -- falls back to its first articulation. A layer
                                        -- offering one articulation is a switch, and
                                        -- nothing said about it means off -- an empty place
                                        -- in the name, not no place.
                                        --
                                        -- The empty place used to be left only where the
                                        -- switch happened to be the last layer. Anywhere
                                        -- else the layer dropped out of the name and every
                                        -- layer after it was read back as the wrong one,
                                        -- which is why a switch that was not last never
                                        -- seemed to be recognised at all.
                                        if not layer[1].live then
                                            table.insert(newArtsTbl,
                                                articulationsIn(layer) > 1
                                                    and layer[1].articulation or "")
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

                        -- A live articulation already named on this note is taken off it.
                        --
                        -- A note is one thing or the other: either it fires a live
                        -- articulation, in which case it does not sound at all -- the
                        -- generated script swallows it -- or it is a note being played
                        -- with the layers' articulations on it. Naming both said the note
                        -- was a trigger AND was playing, which is not something that can
                        -- happen, and the trigger it named would fire again every time the
                        -- note was read back.
                        --
                        -- So choosing an articulation for a note is choosing which of the
                        -- two it is. The other way round is already this way: naming a live
                        -- articulation on a note replaces whatever it said before.
                        newName = joinParts(newArtsTbl)
                    else
                        newName = fullName()
                    end
                else
                    -- incase we force an articulation on a new note, we do not do it if it already has a note on it.
                    if forceInsert and currentText then
                        newName = nil
                    else
                        newName = fullName()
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

local function setNotationOrSelectNotes(take, articulation, allNotes, forceInsert, wanted,
                                        withinTicks)
    if shift and not forceInsert then
        selectArticulationContaining(take, articulation)
    else
        setNotationText(take, articulation, allNotes, forceInsert, wanted, withinTicks)
    end
end

-- Function to set notation text for selected notes
-- Not called from anywhere, and kept only as the record of what the one above replaced.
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
                            -- Emptied, not taken out. Taking the part out moved every
                            -- layer after it up one, so switching a middle layer off
                            -- renamed the layers below it. See joinParts.
                            arts[artLayer] = ""
                        else
                            arts[artLayer] = articulation
                        end
                        newName = joinParts(arts)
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
                    local parts = {}
                    for i, slider in ipairs(artSliders) do
                        local idx = reaper.TrackFX_GetParam(track, fxNumber, slider.param)
                        -- By layer rather than by where the slider sits, and asked whether
                        -- there is an entry there at all: past a layer's last articulation
                        -- -- where a switch sits when it is off -- there is none, and this
                        -- used to index straight into it.
                        local inLayer = triggerTableLayers and triggerTableLayers[slider.layer or i]
                        local art = inLayer and idx and idx > -1 and inLayer[math.floor(idx) + 1]
                        parts[#parts + 1] = art and art.articulation or ""
                    end
                    newName = joinParts(parts)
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

local function setArticulationOnAllSelectedTakes(articulation, wanted)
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
                setNotationOrSelectNotes(take, articulation, true, nil, wanted)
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
                    chooseInLayer(track, fxNumber, slider, 1)
                    return true
                else
                    chooseInLayer(track, fxNumber, slider, newVal)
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
                    chooseInLayer(track, fxNumber, artSliders[layerNumber], index - 1)
                end
                if articulationNotFoundParam then
                    automation_guard.setParam(track, fxNumber, articulationNotFoundParam, 0)
                end
            elseif shown[layerNumber] then
                -- named by the text, but not by a name this layer has
                allLayersFound = false
            end
        end
        if not allLayersFound and articulationNotFoundParam then
            automation_guard.setParam(track, fxNumber, articulationNotFoundParam, 1)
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
local function nameLiveArticulationOnNotes(take, articulation, allNotes, withinTicks)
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
        if retval and writesThisNote(selected, allNotes, withinTicks, notePpqpos) then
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

-- What a razor area is asking to be named: every MIDI take it reaches, and in each of them
-- the notes to write on.
--
-- Two shapes, by the option. Off -- which is how it starts -- each take comes with the
-- areas in its own ticks, so that only the notes starting inside one of them are named; see
-- writesThisNote. On, the area picks the items and then stops mattering, and each take it
-- picked is named whole.
local function razorReach()
    local reached = track_depending_on_selection.razorTakes()
    if not reached then return {}, false end

    local whole = (settings and settings.razor_sets_articulations_on_all_notes_in_items)
        and true or false
    local out = {}
    for _, each in ipairs(reached) do
        local ticks
        if not whole then
            ticks = {}
            for _, area in ipairs(each.areas) do
                -- The areas are kept in project seconds and a note's position is in ticks
                -- from the start of its take, so one has to be put in terms of the other.
                -- This way round because it is done once a take rather than once a note,
                -- and because the conversion carries the item's own offset and every tempo
                -- change between the two along with it.
                ticks[#ticks + 1] = {
                    from = reaper.MIDI_GetPPQPosFromProjTime(each.take, area.from),
                    to   = reaper.MIDI_GetPPQPosFromProjTime(each.take, area.to),
                }
            end
        end
        out[#out + 1] = { take = each.take, ticks = ticks }
    end
    return out, whole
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
    -- An articulation of the map the Creator is showing, which is on no track and has no
    -- script of its own: there is no slider to move. What was chosen is kept where the
    -- surfaces read it from and the click is handed back to the Creator, which plays it
    -- with whatever is on the track bypassed, exactly as its own play button does.
    --
    -- On the press only, as below: a surface calls this twice for one click, and a layer
    -- asked to switch twice is a layer that never switched. See live_preview.lua.
    -- A live articulation is not one of these: it is MIDI of its own that goes straight
    -- out, which the branch below already sends, press and release and all.
    if art and art.preview and not art.live then
        if liveArticulationOff then return end
        artSelected = artSelected or {}
        if layerIsASwitch(triggerTableLayers, art.layer) then
            -- One articulation in a layer is a switch and not a choice, which is how the
            -- script's own menu treats it too. Counted the way the rest of the file counts
            -- it -- a live articulation in the layer is not one of its choices.
            artSelected[art.layer] = (math.floor(artSelected[art.layer] or 0) == 0) and 1 or 0
        else
            artSelected[art.layer] = art.artInLayer
        end
        live_preview.ask(art.layer)
        -- And on to name the notes, which a preview was not doing at all: the choice was
        -- stored, the articulation was played, and the music it was being chosen for was
        -- left as it was. The naming below reads the preview's layers rather than a
        -- track's sliders; see articulationStateFor.
        --
        -- With the focus on the track there is nothing further to do -- what that means is
        -- "move the sliders on every selected track", and a preview has none.
        if focusIsOn == "track" then return end
    end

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
        elseif not liveArticulationOff and focusIsOn == "inline" then
            -- The inline editor has one take and no window to ask for it, so it is the one
            -- the focus read put here. Not re-read from under the mouse: by the time a
            -- surface has been clicked the mouse is on the surface, not on the editor.
            nameLiveArticulationOnNotes(take, articulation)
        elseif not liveArticulationOff and focusIsOn == "razor" then
            -- Every take the areas reach, rather than the one the focus is showing: the
            -- focus names the first of them so that the surfaces have a track to read a
            -- script off, and the area is about all of them.
            local reach, whole = razorReach()
            for _, one in ipairs(reach) do
                nameLiveArticulationOnNotes(one.take, articulation, whole, one.ticks)
            end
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
        elseif focusIsOn == "inline" then
            -- The inline editor, named on its selected notes exactly as the editor window's
            -- take is named above. The take comes from the focus read rather than from the
            -- mouse, for the reason given against the live articulation branch, and rather
            -- than from the selected items, because the item being edited inline is often
            -- not the item that happens to be selected.
            setNotationOrSelectNotes(take, articulation, false, forceInsert, art)
        elseif focusIsOn == "razor" then
            -- Every MIDI take a razor area reaches, named as the area asks: the notes that
            -- start inside it, or the whole take when the option says the area is only
            -- there to pick the items. See razorReach.
            --
            -- No click threshold. That one is there because the item focus has no way of
            -- saying which notes are meant, so naming a whole take by accident is easy; an
            -- area has been drawn around the notes on purpose and says so on the screen.
            local reach, whole = razorReach()
            for _, one in ipairs(reach) do
                setNotationOrSelectNotes(one.take, articulation, whole, forceInsert, art,
                    one.ticks)
            end
        elseif focusIsOn == "take" then
            local threshold = settings and settings.clicks_to_set_take_articulations or 1
            if threshold <= 1 then
                setArticulationOnAllSelectedTakes(articulation, art)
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
                    setArticulationOnAllSelectedTakes(articulation, art)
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
            local newName = joinParts(parts)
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
-- The name out of a note's text event.
--
-- The quote is whichever character the name itself does not contain: a double quote
-- normally, a single one for a name like `Cymbal 20"`, a backtick for a name holding both.
-- So the closing quote is the next copy of whichever one opened. See file_handling.noteText,
-- which is the other end of this.
--
-- Not anchored at the end either: REAPER writes a note's other fields after this one, so a
-- note that also carries a staff, a stem or a score marking still carries a name -- and
-- converting a take to notation leaves exactly that behind.
local function nameFromNoteMsg(msg)
    if not msg then return nil end
    local quote, rest = msg:match('^NOTE %d+ %d+ text%s+(["\'`])(.*)$')
    if not quote then
        -- Unquoted: an event written by hand, or by something that is not us.
        return msg:match('^NOTE %d+ %d+ text%s+(%S+)')
    end
    return rest:match('^([^' .. quote .. ']*)')
end

-- Which layers a name's parts can belong to, in the order the parts are written in.
--
-- A live articulation never takes a place in a name, so a live layer is not one of them.
-- Every other layer is -- INCLUDING one the dynamic-layer rules are not showing right now.
-- That is the whole point: the text was written while the sliders stood somewhere else, and
-- what is on show moves every time a toggle does. Checking a note against today's
-- arrangement would delete its text for having been written yesterday, which is not what
-- this setting offers to do.
local function nameableLayers(artSliders)
    local numbers = {}
    for i, slider in ipairs(artSliders or {}) do
        if not slider.live then numbers[#numbers + 1] = slider.layer or i end
    end
    return numbers
end

-- Whether a name is one this script could have written.
--
-- The parts are counted off against those layers in order, and a layer may be skipped: a
-- layer switched off when the note was written left no part behind, so part two can belong
-- to layer three. This is the part that was wrong -- part N was read as layer N, so the
-- first map with a live layer or a folded one had every note it had written itself deleted.
--
-- An EMPTY part is a layer that was on show with nothing chosen in it, which the script
-- writes and which names no articulation. It takes a layer without naming one.
--
-- Aligned rather than asked "is this word anywhere in the map", so that a name whose parts
-- belong to the right layers in the wrong order is still refused. What the setting is for
-- is a take that came off another instrument, where no part names anything here at all --
-- and with no script on the track there are no layers, so nothing matches, which is the
-- behaviour it has always promised.
local function nameMatchesScript(name, triggerTableLayers, artSliders)
    local numbers = nameableLayers(artSliders)
    local at = 1
    for _, part in ipairs(splitNoteText(name)) do
        if part == "" then
            if at > #numbers then return false end
            at = at + 1
        else
            local found = false
            while at <= #numbers and not found do
                for _, art in ipairs((triggerTableLayers or {})[numbers[at]] or {}) do
                    if art.articulation == part then
                        found = true
                        break
                    end
                end
                at = at + 1
            end
            if not found then return false end
        end
    end
    return true
end

function export.removeNonMatchingArticulationText(take)
    if not take or not reaper.TakeIsMIDI(take) then return end

    local takeTrack = reaper.GetMediaItemTake_Track(take)
    if not takeTrack then return end

    local _, triggerTableLayers, _, artSliders = readArticulationScript(takeTrack)

    local _, _, _, textCount = reaper.MIDI_CountEvts(take)
    local removedAny = false
    for i = textCount - 1, 0, -1 do
        local retval, _, _, _, _type, msg = reaper.MIDI_GetTextSysexEvt(take, i)
        if retval and _type == 15 then
            local text = nameFromNoteMsg(msg)
            if text then
                -- An empty name says nothing about any layer and nothing writes one, so it
                -- goes the way it always has.
                local matches = text ~= ""
                    and nameMatchesScript(text, triggerTableLayers, artSliders)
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
