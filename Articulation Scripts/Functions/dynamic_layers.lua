-- @noindex
-- Which layers a script shows, given what is selected in the layers before them.
--
-- Layers are a chain, not a grid. Layer 1 is always there; every layer after it can be
-- switched off by an articulation in a layer before it, and never by one after. That is
-- what makes the whole thing resolvable in a single pass from the top, and what keeps the
-- table small: a layer's row only needs a column for the layers that follow it.
--
-- An articulation stores only the layers it HIDES. Nothing stored means nothing hidden,
-- which is the behaviour every existing script already has, so a map that has never been
-- near this tab reads exactly as it did.
--
-- A hidden layer has no say in what follows it: only the layers actually on screen vote.
-- Without that, switching a layer off would still let it reach past itself and hide things,
-- which is not what anyone drawing the table would expect.

local export = {}

--------------------------------------------------------------------------------
-- Reading the map
--------------------------------------------------------------------------------

-- The layers in a table, in order, with the articulations each of them holds.
--
-- Rows with no Layer belong to layer 1, which is what a map written before layers existed
-- amounts to. Lane rows are not articulations and are skipped.
function export.layersFrom(tableInfo)
    local seen, order = {}, {}
    for row = 1, #(tableInfo or {}) do
        local info = tableInfo[row]
        if type(info) == "table" and not info.isLane then
            local layer = tonumber(info.Layer) or 1
            if not seen[layer] then
                seen[layer] = { number = layer, articulations = {} }
                order[#order + 1] = seen[layer]
            end
            local list = seen[layer].articulations
            list[#list + 1] = { row = row, title = info.Title or "" }
        end
    end
    table.sort(order, function(a, b) return a.number < b.number end)
    return order
end

--------------------------------------------------------------------------------
-- The stored setting
--------------------------------------------------------------------------------
--
-- It lives on layerInfo, beside each layer's name and colour, so it is saved with the map
-- by the same path those already take:
--
--   layerInfo[layer].hides[articulation][laterLayer] = true
--
-- Two key shapes have to be tolerated. The Creator indexes layerInfo by number, while a
-- map read back out of json has string keys, and layerInfo[1] and layerInfo["1"] are not
-- the same entry -- writing one while the Creator writes the other would give a layer two
-- records and emit both. So reads try either, and writes use whichever the entry already
-- has, defaulting to the number the Creator would use.

local function entry(layerInfo, layer)
    if not layerInfo then return nil end
    return layerInfo[layer] or layerInfo[tostring(layer)]
end

local function lookup(tbl, n)
    if not tbl then return nil end
    local value = tbl[n]
    if value == nil then value = tbl[tostring(n)] end
    return value
end

function export.hides(layerInfo, layer, articulation, later)
    local perLayer = entry(layerInfo, layer)
    local perArticulation = lookup(perLayer and perLayer.hides, articulation)
    return lookup(perArticulation, later) == true
end

-- Returns layerInfo, so the caller can keep it on the map. Showing a layer again removes
-- the record, so a map that hides nothing stores nothing at all.
function export.setHides(layerInfo, layer, articulation, later, hidden)
    layerInfo = layerInfo or {}
    -- keep the key shape this layer already uses, so a layer never ends up with two records
    local layerKey = (layerInfo[tostring(layer)] ~= nil and layerInfo[layer] == nil)
        and tostring(layer) or layer
    if hidden then
        layerInfo[layerKey] = layerInfo[layerKey] or {}
        local record = layerInfo[layerKey]
        record.hides = record.hides or {}
        local artKey = (record.hides[tostring(articulation)] ~= nil
            and record.hides[articulation] == nil) and tostring(articulation) or articulation
        record.hides[artKey] = record.hides[artKey] or {}
        record.hides[artKey][later] = true
    else
        local record = layerInfo[layerKey]
        local hides = record and record.hides
        if hides then
            for _, artKey in ipairs({ articulation, tostring(articulation) }) do
                local perArticulation = hides[artKey]
                if perArticulation then
                    perArticulation[later] = nil
                    perArticulation[tostring(later)] = nil
                    if next(perArticulation) == nil then hides[artKey] = nil end
                end
            end
            if next(hides) == nil then
                record.hides = nil
                -- a layer that holds nothing else need not be kept either
                if next(record) == nil then layerInfo[layerKey] = nil end
            end
        end
    end
    return layerInfo
end

--------------------------------------------------------------------------------
-- Resolving
--------------------------------------------------------------------------------

-- Which layers are on show, given the articulation selected in each.
--
--   layers    as layersFrom returned them
--   selected  layer number -> the articulation number chosen in it, 1-based
--   stored    the saved setting
--
-- Returns a set keyed by layer number. Walked from the top, so by the time a layer is
-- asked about, every layer that could hide it has already been decided.
function export.visible(layers, selected, stored)
    local shown = {}
    for i, layer in ipairs(layers) do
        local visible = true
        for j = 1, i - 1 do
            local earlier = layers[j]
            if shown[earlier.number] then
                local chosen = (selected or {})[earlier.number] or 1
                if export.hides(stored, earlier.number, chosen, layer.number) then
                    visible = false
                    break
                end
            end
        end
        shown[layer.number] = visible
    end
    return shown
end

-- The layers an articulation is allowed to speak about: the ones after it.
function export.laterThan(layers, layerNumber)
    local later = {}
    for _, layer in ipairs(layers) do
        if layer.number > layerNumber then later[#later + 1] = layer end
    end
    return later
end

return export
