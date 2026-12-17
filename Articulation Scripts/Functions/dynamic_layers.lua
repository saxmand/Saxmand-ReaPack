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
-- A tick wins over an untick: a layer is shown when ANY layer above it that is itself
-- shown lets it through, and hidden only when every one of them shuts it out. The layer
-- that decides which of the Types applies is the Articulation layer, and the velocity
-- range above it has no business overruling that by sitting there unticked -- so it does
-- not. Hiding something means unticking it everywhere above it that can reach it.
--
-- A hidden layer has no say in what follows it: only the layers actually on screen vote.
-- Without that, switching a layer off would still let it reach past itself and hide things,
-- which is not what anyone drawing the table would expect.

local export = {}

-- A later layer, given either as the layer itself or as just its number. Indexing a number
-- is an error in Lua rather than nil, so this cannot be written as `later.number or later`.
local function numberOf(later)
    if type(later) == "table" then return later.number end
    return later
end

-- A row with no title is not an articulation. The generator reserves no layer for one,
-- so neither does this: otherwise the Creator counts a layer the script does not have,
-- and every layer after it is numbered one too high -- which would point the whole
-- arrangement at the wrong layers.
local function isArticulation(info)
    return type(info) == "table" and not info.isLane
        and info.Title ~= nil and tostring(info.Title):match("%S") ~= nil
        -- A live articulation goes in a layer of its own, past the others, so it is not
        -- one of these: counting it here would number every articulation after it one too
        -- high as far as the generated script is concerned.
        and info.LiveArticulation ~= "Live"
end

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
        if isArticulation(info) then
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
-- Setting several at once
--------------------------------------------------------------------------------
--
-- The table is mostly filled in sweeps -- a whole row, or a whole column of a layer -- so
-- those are here rather than in the tab, where they could not be checked.

-- Every later layer, for one articulation.
function export.setRow(layerInfo, layer, articulation, laterLayers, hidden)
    for _, later in ipairs(laterLayers) do
        layerInfo = export.setHides(layerInfo, layer, articulation, numberOf(later), hidden)
    end
    return layerInfo
end

-- Show exactly one of the later layers and hide the rest.
function export.only(layerInfo, layer, articulation, laterLayers, keep)
    for _, later in ipairs(laterLayers) do
        local number = numberOf(later)
        layerInfo = export.setHides(layerInfo, layer, articulation, number, number ~= keep)
    end
    return layerInfo
end

-- Whether any articulation in a layer shows a given later layer. This is what the layer's
-- own box reads: one way through is enough for it to read as on.
function export.anyShows(layerInfo, layer, articulationCount, later)
    for articulation = 1, articulationCount do
        if not export.hides(layerInfo, layer, articulation, later) then return true end
    end
    return false
end

-- Whether EVERY articulation of a layer shows a later one. With anyShows, this is what
-- tells "all of them" from "some of them", which the layer's own box is drawn differently
-- for.
function export.allShow(layerInfo, layer, articulationCount, later)
    if articulationCount < 1 then return false end
    for articulation = 1, articulationCount do
        if export.hides(layerInfo, layer, articulation, later) then return false end
    end
    return true
end

-- One later layer shown by a single articulation of a layer and by none of the others:
-- the column's answer to only(), which does the same along a row.
function export.onlyArticulation(layerInfo, layer, articulationCount, keep, later)
    for articulation = 1, articulationCount do
        layerInfo = export.setHides(layerInfo, layer, articulation, later, articulation ~= keep)
    end
    return layerInfo
end

-- One later layer, for every articulation in a layer. What the layer's box writes.
function export.setLayer(layerInfo, layer, articulationCount, later, hidden)
    for articulation = 1, articulationCount do
        layerInfo = export.setHides(layerInfo, layer, articulation, later, hidden)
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
-- nameOf, where the caller has it, is what tells two faces of one thing apart. They have
-- nothing to say about each other -- the table offers no box between them -- so neither
-- may let the other through, or Vibrato:1 would carry Vibrato:2 along with it and both
-- would be on screen at once.
function export.visible(layers, selected, stored, nameOf)
    local shown = {}
    for i, layer in ipairs(layers) do
        -- The first layer has nothing above it and is always there; after that it takes
        -- one layer above letting it through, not all of them.
        local visible = (i == 1)
        for j = 1, i - 1 do
            local earlier = layers[j]
            if shown[earlier.number]
                and not (nameOf and export.joined(nameOf(earlier.number), nameOf(layer.number))) then
                local chosen = (selected or {})[earlier.number] or 1
                if not export.hides(stored, earlier.number, chosen, layer.number) then
                    visible = true
                    break
                end
            end
        end
        shown[layer.number] = visible
    end
    return shown
end

--------------------------------------------------------------------------------
-- Layers joined by their names
--------------------------------------------------------------------------------

-- A name of the form "Type:2" joins a layer to the others called "Type:N".
--
-- Returns the part before the colon and the number after it, or nothing when the name is
-- not of that form. A layer with no name of its own falls here too, since what it is shown
-- by is its number.
function export.baseName(name)
    if type(name) ~= "string" then return nil end
    local base, index = name:match("^(.-):%s*(%d+)%s*$")
    if base and base:match("%S") then
        return (base:gsub("%s+$", "")), tonumber(index)
    end
    return nil
end

-- What a surface calls the layer: the name without the part that joins it to the others.
-- Only one of a joined set is ever on show, so they all read as the same thing.
function export.shownName(name)
    return export.baseName(name) or name
end

-- The layers joined to this one, this one included, in the order they appear. A layer
-- that is not joined to anything answers with just itself.
function export.connected(layers, layerNumber, nameOf)
    local base = export.baseName(nameOf and nameOf(layerNumber))
    if not base then return { layerNumber } end
    local out = {}
    for _, layer in ipairs(layers or {}) do
        if export.baseName(nameOf(layer.number)) == base then
            out[#out + 1] = layer.number
        end
    end
    return out
end

-- Whether two layers are two faces of the same thing.
--
-- One of a joined set has no say over the others: which of them is on show is settled by a
-- layer before them, never by each other, so there is nothing to offer between them.
function export.joined(nameA, nameB)
    local a = export.baseName(nameA)
    return a ~= nil and a == export.baseName(nameB)
end

-- Showing one of a joined set hides the others.
--
-- "Type:1" and "Type:2" are two faces of one thing, so an articulation can be on one of
-- them or on none of them, never on two. Hiding one says nothing about the rest.
function export.setHidesExclusive(layerInfo, layer, articulation, later, hidden, connected)
    layerInfo = export.setHides(layerInfo, layer, articulation, later, hidden)
    if not hidden then
        for _, sibling in ipairs(connected or {}) do
            if sibling ~= later and sibling > layer then
                layerInfo = export.setHides(layerInfo, layer, articulation, sibling, true)
            end
        end
    end
    return layerInfo
end

-- The same, for a whole layer's worth of articulations at once.
function export.setLayerExclusive(layerInfo, layer, articulationCount, later, hidden, connected)
    layerInfo = export.setLayer(layerInfo, layer, articulationCount, later, hidden)
    if not hidden then
        for _, sibling in ipairs(connected or {}) do
            if sibling ~= later and sibling > layer then
                layerInfo = export.setLayer(layerInfo, layer, articulationCount, sibling, true)
            end
        end
    end
    return layerInfo
end

-- Reading a note's text back onto the layers.
--
-- The text names only the layers that were on show, in order, so the nth part is not the
-- nth layer: which layer a part belongs to depends on what the parts before it chose. It
-- is read the way the layers themselves are settled -- from the top, each choice deciding
-- what comes after it.
--
-- Before layers could be hidden the nth part was the nth layer, and every part was matched
-- against every layer's articulations. That is what made a name appearing in two layers
-- ambiguous: the part belonging to one of them could be found in the other.
--
-- findIn(layerNumber, name) answers where that name sits in that layer, counting from one,
-- or nothing. Returns what each layer was set to, and which layers the text was naming.
function export.readParts(layers, parts, stored, findIn, nameOf)
    local selected, shown, taken = {}, {}, 0
    -- A text that names as many things as there are layers is read straight across. It was
    -- written when nothing was hidden, or before layers could be hidden at all, and in
    -- either case counting it off against what is on show NOW would put every part after
    -- the first hidden layer onto the wrong layer. Where nothing is hidden the two readings
    -- are the same, so this only takes over where they would differ.
    local namesEveryLayer = #(parts or {}) == #(layers or {})
    for i, layer in ipairs(layers or {}) do
        -- One layer above letting it through is enough, the same as everywhere else.
        local visible = (i == 1)
        for j = 1, i - 1 do
            local earlier = layers[j]
            local chose = selected[earlier.number]
            if shown[earlier.number] and chose
                and not (nameOf and export.joined(nameOf(earlier.number), nameOf(layer.number)))
                and not export.hides(stored, earlier.number, chose, layer.number) then
                visible = true
                break
            end
        end
        shown[layer.number] = visible
        if visible or namesEveryLayer then
            taken = taken + 1
            local part = namesEveryLayer and (parts or {})[i] or (parts or {})[taken]
            selected[layer.number] = findIn(layer.number, part)
        end
    end
    return selected, shown
end

--------------------------------------------------------------------------------
-- Steps
--------------------------------------------------------------------------------

-- The layers in order, gathered into steps: a joined set is one step, and a layer joined
-- to nothing is a step of its own.
--
-- Most of the Synchron libraries are built this way -- a velocity range, then an
-- articulation, then a type -- where each layer settles only the one after it. A step is
-- what "the one after it" means once a set of layers counts as one thing.
function export.groups(layers, nameOf)
    local groups, seen = {}, {}
    for _, layer in ipairs(layers or {}) do
        local base = export.baseName(nameOf and nameOf(layer.number))
        local key = base and ("base\0" .. base) or ("layer\0" .. layer.number)
        local group = seen[key]
        if not group then
            group = { base = base, numbers = {} }
            seen[key] = group
            groups[#groups + 1] = group
        end
        group.numbers[#group.numbers + 1] = layer.number
    end
    return groups
end

-- Which step a layer is in, counting from one.
function export.groupIndexOf(groups, layerNumber)
    for i, group in ipairs(groups or {}) do
        for _, number in ipairs(group.numbers) do
            if number == layerNumber then return i end
        end
    end
    return nil
end

-- What a layer settles when layers are one-dimensional: everything after it, but no
-- further than the end of the step that follows its own.
--
-- Not simply "the next step", because a step can run through the middle of an earlier one.
-- Take Type:1, Type:2, XF vibrato:1, Type:3, Vibrato:1, Vibrato:2, XF vibrato:2 -- XF
-- vibrato is threaded through Type and runs past Vibrato.
--
-- A step is placed by where it ENDS, not where it begins, so the order here is Type (ends
-- at Type:3), Vibrato, XF vibrato -- XF vibrato is the last step because its last layer is
-- the last in the table, whatever position its first one took. So Type:3 reaches Vibrato
-- and no XF vibrato at all, while Type:1 and Type:2 still reach the XF vibrato:1 sitting
-- between them and Type:3, that being simply one of the layers between them and the end of
-- the next step. And Vibrato reaches XF vibrato, rather than falling off the end.
--
-- The layers of a layer's own step are in the range too; the caller drops them, since one
-- face of a set never speaks about another whatever this says.
function export.oneDimensionalTargets(layers, groups, layerNumber)
    local positionOf, atPosition = {}, {}
    for i, layer in ipairs(layers or {}) do
        positionOf[layer.number] = i
        atPosition[i] = layer.number
    end
    local mine = positionOf[layerNumber]
    local index = export.groupIndexOf(groups, layerNumber)
    if not mine or not index then return {} end

    -- where each step begins and ends
    local spans = {}
    for i, group in ipairs(groups or {}) do
        local first, last
        for _, number in ipairs(group.numbers) do
            local at = positionOf[number]
            if at then
                if not first or at < first then first = at end
                if not last or at > last then last = at end
            end
        end
        spans[i] = { first = first, last = last }
    end

    local mySpan = spans[index]
    if not mySpan or not mySpan.last then return {} end

    -- The step that ends soonest after this one ends. Nothing past it is reached, and a
    -- step with nothing ending after it is the last one and reaches nothing.
    local limit
    for _, span in ipairs(spans) do
        if span.last and span.last > mySpan.last then
            if not limit or span.last < limit then limit = span.last end
        end
    end
    if not limit then return {} end

    local out = {}
    for at = mine + 1, limit do
        if atPosition[at] then out[#out + 1] = atPosition[at] end
    end
    return out
end

--------------------------------------------------------------------------------
-- A row at a time
--------------------------------------------------------------------------------

-- Whether an articulation shows any of the layers it speaks about, and whether it shows
-- all of them. The two together are what tells a full box from a half-filled one.
function export.rowState(layerInfo, layer, articulation, targets)
    local any, all = false, #(targets or {}) > 0
    for _, later in ipairs(targets or {}) do
        if export.hides(layerInfo, layer, articulation, numberOf(later)) then
            all = false
        else
            any = true
        end
    end
    return any, all
end

-- The same across every articulation of a layer.
function export.layerRowState(layerInfo, layer, articulationCount, targets)
    local any, all = false, (articulationCount > 0 and #(targets or {}) > 0)
    for articulation = 1, articulationCount do
        local rowAny, rowAll = export.rowState(layerInfo, layer, articulation, targets)
        if rowAny then any = true end
        if not rowAll then all = false end
    end
    return any, all
end

-- And setting every articulation of a layer at once.
function export.setLayerRow(layerInfo, layer, articulationCount, targets, hidden)
    for articulation = 1, articulationCount do
        layerInfo = export.setRow(layerInfo, layer, articulation, targets, hidden)
    end
    return layerInfo
end

--------------------------------------------------------------------------------
-- Numbering
--------------------------------------------------------------------------------

-- A layer's number is where it first appears, counting from the top.
--
-- This is what lets the Mappings table hold a layer's NAME: the number stops being
-- something to type and becomes something that follows from the order of the rows.
--
-- Returns old -> new, and whether anything actually moves. Counted over the same rows
-- layersFrom uses, so the Creator's tabs and this agree on what the layers are.
function export.renumbering(tableInfo)
    local seen, order = {}, {}
    for row = 1, #(tableInfo or {}) do
        local info = tableInfo[row]
        if isArticulation(info) then
            local layer = tonumber(info.Layer) or 1
            if not seen[layer] then
                seen[layer] = true
                order[#order + 1] = layer
            end
        end
    end
    local map, moved = {}, false
    for new, old in ipairs(order) do
        map[old] = new
        if old ~= new then moved = true end
    end
    return map, moved
end

-- Applies a renumbering to the rows and to the stored arrangement.
--
-- The arrangement is keyed by layer number on both sides --
-- layerInfo[layer].hides[articulation][later] -- so both have to move. It is rebuilt
-- rather than moved in place, because a layer's new number can be one another layer is
-- still sitting on.
--
-- A layer no row mentions any more is dropped. Keeping it would mean its name and colour
-- reappearing later on an unrelated layer that happened to take its number.
--
-- Returns the new layerInfo and whether anything moved.
function export.renumber(tableInfo, layerInfo)
    local map, moved = export.renumbering(tableInfo)
    if not moved then return layerInfo, false end

    for row = 1, #(tableInfo or {}) do
        local info = tableInfo[row]
        if isArticulation(info) then
            local layer = tonumber(info.Layer) or 1
            if map[layer] then info.Layer = map[layer] end
        end
    end

    local renumbered = {}
    for old, entry in pairs(layerInfo or {}) do
        local new = map[tonumber(old)]
        if new and type(entry) == "table" then
            local copy = {}
            for key, value in pairs(entry) do
                if key ~= "hides" then copy[key] = value end
            end
            if type(entry.hides) == "table" then
                copy.hides = {}
                for articulation, laterLayers in pairs(entry.hides) do
                    local remapped = {}
                    for later, hidden in pairs(laterLayers) do
                        local newLater = map[tonumber(later)]
                        if newLater then remapped[newLater] = hidden end
                    end
                    copy.hides[articulation] = remapped
                end
            end
            renumbered[new] = copy
        end
    end
    return renumbered, true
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
