-- @noindex

-- Live articulation switching: broadcasts the currently selected articulation of every
-- layer as Bank Select (CC0) + Program Change on one MIDI channel per layer (channel =
-- layer number), so a normal MIDI recording (or "Insert recent retroactive recorded midi")
-- captures which articulation was active. That data can then be converted back into the
-- same per-note articulation notation events change_articulation.lua writes.
--
-- Encoding: within a layer, articulation index N (0-based, position in triggerTableLayers)
-- is sent as CC0 = floor(N / 128), Program Change = N % 128, on MIDI channel = layer number
-- (1-16). This gives up to 16 layers of up to 128 x 128 articulations each.
--
-- When a layer actually changes, the layer it changed FROM is re-sent first (with a one
-- defer-tick gap so it lands at an earlier, distinct ppq position), followed by the layer it
-- changed TO. This lets the read-back side recover the articulation that was active before
-- the first captured change in a take, even though that earlier state was never announced
-- when it actually began (it may have been selected long before recording/buffering started).

-- For visible(), which says which layers the dynamic-layer rules leave on show.
local dynamic_layers = require("dynamic_layers")
-- For which columns are Note columns and which are CC columns, which is the one place
-- that answers it.
local features = require("features")

local export = {}

-- A live articulation named on a note is written with this in front of it.
--
-- It is not one of the layers: it has no slider, and no place in the list of layer parts
-- the rest of the name is made of. Without something to tell it apart, a name read back
-- out of a note would be looked for among the layers' articulations and found nowhere --
-- and a layer that happens to have an articulation of the same name would claim it.
export.prefix = "LT: "

-- The name as it goes onto a note.
function export.nameOnNote(articulation)
    if type(articulation) ~= "string" or articulation == "" then return nil end
    return export.prefix .. articulation
end

-- The live articulation one part of a note's text names, or nil when that part is not
-- one of these at all.
function export.nameFromNote(part)
    if type(part) ~= "string" then return nil end
    if part:sub(1, #export.prefix) ~= export.prefix then return nil end
    local name = part:sub(#export.prefix + 1)
    if name == "" then return nil end
    return name
end

-- The MIDI a live articulation sends, as a list of {status, data1, data2}.
--
-- Read off the row's own columns, so the same question has the same answer wherever it is
-- asked: on a track, in the Creator, and in the script the generator writes.
--
-- Every CC column that has a value, then every Note column that has one, each in column
-- order. The order used to be whatever pairs() handed back, which in Lua 5.4 differs from
-- one run to the next, so a live articulation that sets a CC and plays a note sent them
-- in either order.
function export.triggers(art)
    local ccs, notes = {}, {}
    if type(art) ~= "table" then return {} end

    for key, value in pairs(art) do
        if value ~= nil and value ~= "" then
            local ccNumber = features.numberIn(key, "CC")
            local noteNumber = features.numberIn(key, "Note")
            if ccNumber then
                local amount = tonumber(value)
                if amount then
                    ccs[#ccs + 1] = { at = ccNumber, msg = { 0xB0, ccNumber, amount } }
                end
            elseif noteNumber then
                local note = tonumber(value)
                if note then
                    -- 127 when the column carries no velocity, which is what a Note column
                    -- with its velocity box turned off means.
                    local velocity = tonumber(art[key .. "Velocity"]) or 127
                    notes[#notes + 1] = { at = noteNumber, msg = { 0x90, note, velocity } }
                end
            end
        end
    end

    table.sort(ccs, function(a, b) return a.at < b.at end)
    table.sort(notes, function(a, b) return a.at < b.at end)

    local triggers = {}
    for _, entry in ipairs(ccs) do triggers[#triggers + 1] = entry.msg end
    for _, entry in ipairs(notes) do triggers[#triggers + 1] = entry.msg end
    return triggers
end

-- (1) Build a lookup table of {channel, bank, program} for every articulation in every layer
-- of the currently read articulation script (triggerTableLayers, as returned by
-- readArticulationScript).
-- One place for the encoding, so the program change a live articulation sends on its own
-- carries the same thing as the one a layer sends.
local function encode(layer, artIndex)
    return {
        channel = layer,
        bank = math.floor(artIndex / 128),
        program = artIndex % 128,
        layer = layer,
        artIndex = artIndex,
    }
end

function export.buildArticulationMidiMap(triggerTableLayers)
    local byLayer = {}
    local byArticulation = {}

    for layer, artList in pairs(triggerTableLayers) do
        local indexed = {}
        for i, art in ipairs(artList) do
            local artIndex = i - 1
            local entry = encode(layer, artIndex)
            entry.articulation = art.articulation
            indexed[artIndex] = entry
            byArticulation[art.articulation] = entry
        end
        byLayer[layer] = indexed
    end

    return { byLayer = byLayer, byArticulation = byArticulation }
end

local function sendPair(mode, channel, bank, program)
    local channelOffset = channel - 1
    reaper.StuffMIDIMessage(mode, 0xB0 + channelOffset, 0, bank)
    reaper.StuffMIDIMessage(mode, 0xC0 + channelOffset, program, 0)
end

-- (2) Send CC0 + Program Change for the currently selected articulation of every layer.
-- All layers are re-sent every time (not just the layer that changed), so the recording
-- always captures the full cross-layer state at the moment of any single change.
--
-- If changedLayer/fromIdx are given, that layer is sent as a from/to pair: the articulation
-- it changed FROM goes out now, and the one it changed TO goes out a defer-tick later, so a
-- recording captures both at distinct ppq positions.
function export.sendArticulationProgramChanges(track, artSliders, midiMap, changedLayer, fromIdx, mode)
    if not track or not artSliders or not midiMap then return end
    mode = mode or 0

    for _, slider in ipairs(artSliders) do
        local layerMap = midiMap.byLayer[slider.layer]
        if layerMap then
            local selectedIdx = math.floor(reaper.TrackFX_GetParam(track, slider.fxNumber, slider.param))
            local toEntry = layerMap[selectedIdx]
            if toEntry and toEntry.channel <= 16 then
                local fromEntry = slider.layer == changedLayer and fromIdx and fromIdx ~= selectedIdx
                    and layerMap[fromIdx]
                if fromEntry then
                    sendPair(mode, fromEntry.channel, fromEntry.bank, fromEntry.program)
                    reaper.defer(function()
                        sendPair(mode, toEntry.channel, toEntry.bank, toEntry.program)
                    end)
                else
                    sendPair(mode, toEntry.channel, toEntry.bank, toEntry.program)
                end
            end
        end
    end
end

-- (2b) The program change for one live articulation, by itself.
--
-- A live articulation has no slider to read, so sendArticulationProgramChanges has nothing
-- to say about it: what identifies it is where it sits in the live layer, which is on the
-- entry itself. Sent before the trigger, so in a recording it lands at or before the note
-- the trigger plays -- which is how the note it belongs to is found again afterwards.
function export.sendLiveTriggerProgramChange(art, mode)
    if type(art) ~= "table" then return false end
    local layer, artIndex = art.layer, art.artIndex
    if type(layer) ~= "number" or type(artIndex) ~= "number" then return false end
    if layer < 1 or layer > 16 or artIndex < 0 then return false end
    local entry = encode(layer, artIndex)
    sendPair(mode or 0, entry.channel, entry.bank, entry.program)
    return true
end

-- returns the last item in a list sorted ascending by ppqpos whose ppqpos <= ppqpos
local function findLatestAtOrBefore(sortedList, ppqpos)
    local found
    for _, item in ipairs(sortedList) do
        if item.ppqpos <= ppqpos then
            found = item
        else
            break
        end
    end
    return found
end

-- (3) Read Bank Select (CC0) / Program Change events out of a MIDI take, convert the ones
-- that match the take's track articulation script into per-note articulation notation events
-- (the same "NOTE ch pitch text "name"" events change_articulation.lua writes), applied to
-- every note that follows until the next matching change. The consumed CC0/Program Change
-- events are then removed from the take.
function export.convertProgramChangesToArticulations(take)
    if not take or not reaper.TakeIsMIDI(take) then return end

    local track = reaper.GetMediaItemTake_Track(take)
    if not track then return end

    local _, triggerTableLayers, _, artSliders, _, _, layerInfo = readArticulationScript(track)
    if not triggerTableLayers or not next(triggerTableLayers) then return end

    local midiMap = export.buildArticulationMidiMap(triggerTableLayers)

    -- Collect Bank Select (CC0) and Program Change events, grouped by MIDI channel (=layer).
    local banksByChannel = {}
    local programsByChannel = {}

    local _, noteCount, ccCount = reaper.MIDI_CountEvts(take)
    for i = 0, ccCount - 1 do
        local retval, _, _, ppqpos, chanmsg, chan, msg2, msg3 = reaper.MIDI_GetCC(take, i)
        if retval then
            local channel = chan + 1
            if chanmsg == 0xB0 and msg2 == 0 then
                banksByChannel[channel] = banksByChannel[channel] or {}
                table.insert(banksByChannel[channel], { ppqpos = ppqpos, value = msg3, idx = i })
            elseif chanmsg == 0xC0 then
                programsByChannel[channel] = programsByChannel[channel] or {}
                table.insert(programsByChannel[channel], { ppqpos = ppqpos, value = msg2, idx = i })
            end
        end
    end

    -- For each layer, turn its bank/program events into a sorted list of articulation changes,
    -- keeping track of which CC events were actually matched against the script.
    local changesByLayer = {}
    local ccIndicesToDelete = {}

    for layer in pairs(triggerTableLayers) do
        local programs = programsByChannel[layer]
        if programs then
            local banks = banksByChannel[layer] or {}
            table.sort(programs, function(a, b) return a.ppqpos < b.ppqpos end)
            table.sort(banks, function(a, b) return a.ppqpos < b.ppqpos end)

            local changes = {}
            for _, prg in ipairs(programs) do
                local bank = findLatestAtOrBefore(banks, prg.ppqpos)
                local artIndex = (bank and bank.value or 0) * 128 + prg.value
                local entry = midiMap.byLayer[layer] and midiMap.byLayer[layer][artIndex]
                if entry then
                    table.insert(changes, { ppqpos = prg.ppqpos, articulation = entry.articulation })
                    ccIndicesToDelete[prg.idx] = true
                    if bank then ccIndicesToDelete[bank.idx] = true end
                end
            end

            if #changes > 0 then
                changesByLayer[layer] = changes
            end
        end
    end

    if not next(changesByLayer) then return end

    -- Fallback for a layer with NO captured change anywhere in the take: use the FX's current
    -- slider selection, same as change_articulation.lua does for notes with no text yet.
    local function fallbackArticulation(layer)
        for _, slider in ipairs(artSliders) do
            if slider.layer == layer then
                local idx = math.floor(reaper.TrackFX_GetParam(track, slider.fxNumber, slider.param))
                local artList = triggerTableLayers[layer]
                return artList and artList[idx + 1] and artList[idx + 1].articulation
            end
        end
    end

    local layerNumbers = {}
    local liveLayers = {}
    for layer, layerArts in pairs(triggerTableLayers) do
        if layerArts[1] then
            if layerArts[1].live then
                table.insert(liveLayers, layer)
            else
                table.insert(layerNumbers, layer)
            end
        end
    end
    table.sort(layerNumbers)
    table.sort(liveLayers)

    -- A live articulation is momentary. A layer's choice stands until the next change, so
    -- every note after it is named for it; a live articulation is played at one moment and
    -- names the note it was played with, and nothing after that.
    --
    -- How close that has to be: the program change and the trigger go out together, so
    -- the window only has to cover the gap a recording puts between them. A 32nd note is
    -- far wider than that and far narrower than the distance to a note it was not meant
    -- for. Where the take will not say what a quarter note is, the fallback is a 32nd at
    -- REAPER's usual 960 ticks.
    local function liveWindow()
        local atZero = reaper.MIDI_GetPPQPosFromProjQN(take, 0)
        local atOne = reaper.MIDI_GetPPQPosFromProjQN(take, 1)
        local quarter = (tonumber(atOne) or 0) - (tonumber(atZero) or 0)
        if quarter <= 0 then return 120 end
        return quarter / 8
    end
    local window = liveWindow()

    -- The nearest live articulation to a note, where one was played close enough to it.
    local function liveNameFor(notePpqpos)
        local nearest, closest
        for _, layer in ipairs(liveLayers) do
            for _, change in ipairs(changesByLayer[layer] or {}) do
                local gap = math.abs(change.ppqpos - notePpqpos)
                if gap <= window and (not closest or gap < closest) then
                    nearest, closest = change.articulation, gap
                end
            end
        end
        return nearest
    end

    -- Where each articulation sits in its layer, so a name read out of the take can be
    -- turned back into the number the dynamic-layer rules are written in terms of.
    local positionInLayer = {}
    local layerList = {}
    for _, layer in ipairs(layerNumbers) do
        positionInLayer[layer] = {}
        for i, art in ipairs(triggerTableLayers[layer]) do
            positionInLayer[layer][art.articulation] = i
        end
        layerList[#layerList + 1] = { number = layer }
    end

    for n = 0, noteCount - 1 do
        local retval, selected, muted, notePpqpos, _, noteChannel, notePitch = reaper.MIDI_GetNote(take, n)
        if retval then
            -- A note is one thing or the other.
            --
            -- Either it fired a live articulation, in which case it did not sound -- the
            -- generated script swallows the note the trigger is made of -- or it is a note
            -- that was played, with whatever the layers were set to on it. A note named
            -- both ways says it was a trigger AND was playing, which is not something that
            -- can happen, and the trigger it names would fire again every time the text was
            -- read back.
            --
            -- So the live articulation is the whole of the name where there is one, and the
            -- layers are not asked. Which is what naming one by hand already does: it
            -- replaces whatever the note said before.
            local liveName = export.nameOnNote(liveNameFor(notePpqpos))
            if liveName then
                local text = "NOTE " .. noteChannel .. " " .. notePitch .. " text "
                    .. '"' .. liveName .. '"'
                reaper.MIDI_InsertTextSysexEvt(take, selected, muted, notePpqpos, 15, text, true)
                goto continue
            end

            local arts, chosen = {}, {}
            for _, layer in ipairs(layerNumbers) do
                local changes = changesByLayer[layer]
                local articulation
                if changes then
                    -- note is before the earliest captured change for this layer: look
                    -- backwards and use that earliest entry rather than the live FX state,
                    -- since it may have been selected long before this take started.
                    local active = findLatestAtOrBefore(changes, notePpqpos)
                    articulation = (active or changes[1]).articulation
                else
                    articulation = fallbackArticulation(layer)
                end
                table.insert(arts, articulation or "")
                chosen[layer] = positionInLayer[layer][articulation]
            end

            -- Worked out per note, because each note can sit after a different set of
            -- program changes and so have a different layer switched off.
            local shown = dynamic_layers.visible(layerList, chosen, layerInfo,
                function(number)
                    local info = layerInfo and (layerInfo[number] or layerInfo[tostring(number)])
                    local name = info and info.name
                    if type(name) == "string" and name ~= "" then return name end
                    return "Layer " .. number
                end)
            local parts = {}
            for i, layer in ipairs(layerNumbers) do
                if shown[layer] ~= false then parts[#parts + 1] = arts[i] end
            end
            local newName = table.concat(parts, " / ")
            if newName ~= "" then
                local text = "NOTE " .. noteChannel .. " " .. notePitch .. " text " .. '"' .. newName .. '"'
                reaper.MIDI_InsertTextSysexEvt(take, selected, muted, notePpqpos, 15, text, true)
            end
        end
        ::continue::
    end

    reaper.MIDI_Sort(take)

    -- delete highest index first so earlier indices stay valid
    local idxs = {}
    for idx in pairs(ccIndicesToDelete) do table.insert(idxs, idx) end
    table.sort(idxs, function(a, b) return a > b end)
    for _, idx in ipairs(idxs) do
        reaper.MIDI_DeleteCC(take, idx)
    end
end

return export
