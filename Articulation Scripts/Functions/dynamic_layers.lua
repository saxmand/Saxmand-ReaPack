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

-- One tick per set, along one row.
--
-- Only one face of a set is ever on show, so an articulation can let one of them through or
-- none of them, never two. The first it lets through stands and the rest are put back --
-- the first, because the faces come in the order the table shows them and the one nearest
-- the top is the one somebody chose first.
--
-- Every sweep that ticks boxes finishes through here, and so does tidy(): a row that says
-- "show Beater and Bow" is not a setting the surfaces can carry out, so it is not a row the
-- table is allowed to hold. targets must be in layer order.
function export.oneTickPerSet(layerInfo, layer, articulation, targets, nameOf)
    if not nameOf then return layerInfo, 0 end
    local taken, standing = 0, {}
    for _, target in ipairs(targets or {}) do
        local number = numberOf(target)
        local set = export.baseName(nameOf(number))
        if set and not export.hides(layerInfo, layer, articulation, number) then
            if standing[set] then
                layerInfo = export.setHides(layerInfo, layer, articulation, number, true)
                taken = taken + 1
            else
                standing[set] = number
            end
        end
    end
    return layerInfo, taken
end

-- Every later layer, for one articulation. nameOf, where the caller has it, keeps a set of
-- faces down to the one tick it is allowed.
function export.setRow(layerInfo, layer, articulation, laterLayers, hidden, nameOf)
    for _, later in ipairs(laterLayers) do
        layerInfo = export.setHides(layerInfo, layer, articulation, numberOf(later), hidden)
    end
    if not hidden then
        layerInfo = export.oneTickPerSet(layerInfo, layer, articulation, laterLayers, nameOf)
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
-- Who has a say over whom
--------------------------------------------------------------------------------

-- Whether this map's layers are one-dimensional: each layer settling only the step after
-- it, the way most of the Synchron libraries are built.
--
-- Kept with the layers rather than as a preference of the Creator's, because it changes
-- what the map MEANS -- which layers are on show for a given articulation -- and every
-- surface has to read it the same way the table was filled in. A map that says nothing is
-- not one-dimensional, which is how every map written before this already behaves.
function export.oneDimensional(layerInfo)
    return layerInfo ~= nil and layerInfo.oneDimensional == true
end

-- Which layers each layer has a say over: the boxes its rows hold in the Creator's table,
-- and the layers it can turn off on a surface. The two must be the same question asked
-- once, or a box would be ticked where nothing reads it.
--
-- Two rules always. A layer speaks only about the layers after it, and never about another
-- face of its own set -- which of those is on show is settled by a layer before them all,
-- never by each other, so there is nothing to offer between them.
--
-- One-dimensional adds a third: no further than the end of the step after its own. That is
-- the rule that makes an untick mean something. Without it, Vel. range would still hold a
-- box for Type three steps down, and its tick -- the one nobody set, because there was
-- nothing to set it for -- would let Type through over the untick in the step that
-- actually settles it.
--
-- Returns says[from][to] = true.
function export.says(layers, nameOf, oneDimensional)
    local groups = oneDimensional and export.groups(layers, nameOf) or nil
    local says = {}

    for _, layer in ipairs(layers or {}) do
        local reach
        if oneDimensional then
            reach = {}
            for _, number in ipairs(export.oneDimensionalTargets(layers, groups, layer.number)) do
                reach[number] = true
            end
        end
        local mine = {}
        for _, target in ipairs(layers or {}) do
            if target.number > layer.number
                and not (nameOf and export.joined(nameOf(layer.number), nameOf(target.number)))
                and (reach == nil or reach[target.number]) then
                mine[target.number] = true
            end
        end
        says[layer.number] = mine
    end

    return says
end

-- Whether anything at all has a say over a layer.
--
-- The steps can thread through one another -- XF vibrato:1 sitting between Type:2 and
-- Type:3 -- and a one-dimensional reach counted to the end of the next step can leave a
-- layer out: XF vibrato is the step that ends last, so it reaches nothing, and the Type:3
-- just after it is then reached by nobody. A layer nobody decides is not a layer that is
-- off for good, so visible() falls back to the plain rule for it.
--
-- Asked of the whole table rather than of the layers above it, so the answer does not move
-- about as layers come on and off show.
function export.decided(says, layers, layerNumber)
    for _, earlier in ipairs(layers or {}) do
        if earlier.number < layerNumber and (says[earlier.number] or {})[layerNumber] then
            return true
        end
    end
    return false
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
--
-- A layer is shown when one layer with a say over it lets it through -- one, not all of
-- them: a tick wins over an untick. Which layers HAVE a say is says() above, and is where
-- two faces of one set, and one-dimensional layers, are accounted for. nameOf, where the
-- caller has it, is what tells one face from another; without it, nothing here can know
-- that Vibrato:1 and Vibrato:2 are two faces of one thing and both would be on screen at
-- once.
function export.visible(layers, selected, stored, nameOf)
    local oneDimensional = export.oneDimensional(stored)
    local says = export.says(layers, nameOf, oneDimensional)
    -- The plain reach, for a layer the one-dimensional reach leaves undecided. Worked out
    -- only where it can be needed.
    local plain = oneDimensional and export.says(layers, nameOf, false) or says

    local shown = {}
    for i, layer in ipairs(layers) do
        -- The first layer has nothing above it and is always there; after that it takes
        -- one layer above letting it through, not all of them.
        local visible = (i == 1)
        local deciders = says
        if oneDimensional and not export.decided(says, layers, layer.number) then
            deciders = plain
        end
        for j = 1, i - 1 do
            local earlier = layers[j]
            if shown[earlier.number] and (deciders[earlier.number] or {})[layer.number] then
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

-- A layer's name, in the parts it is made of.
--
-- A name with a colon in it says two or three things at once:
--
--     Type:1          the set this layer is a face of, and which face it is
--     Extra:Beater    the set, and what this face is called
--     Extra:Beater:1  all three
--
-- The first part is always the SET -- what joins these layers into one thing, of which
-- only one is ever on show. A number on the end is WHICH face, which is for the person
-- reading the Creator's table and nothing else. Whatever is left between the two is what
-- that face is CALLED; with nothing left, a face is called by the set, which is how
-- "Type:1" and "Type:2" both read as "Type" on every surface.
--
-- So Extra:Beater:1, Extra:Type:1, Extra:Type:2, Extra:Beater:2 are four faces of one set,
-- called Beater, Type, Type and Beater -- one of them on show at a time, each saying what
-- it is rather than all four saying "Extra".
--
-- Returns the set, what the face is called, and the face's number. Nothing at all for a
-- name with no colon in it, which is a layer joined to nothing -- and for a layer that was
-- never named, since what it is shown by is then its number.
function export.nameParts(name)
    if type(name) ~= "string" then return nil end
    if not name:find(":", 1, true) then return nil end

    local parts = {}
    for part in (name .. ":"):gmatch("([^:]*):") do
        parts[#parts + 1] = part:match("^%s*(.-)%s*$")
    end

    local set = parts[1]
    if not set or not set:match("%S") then return nil end

    -- The face's number comes off the end, where there is one. Only a part that is nothing
    -- but digits: "Mic 2" is what a face is called and "2" is which face it is.
    local index
    if #parts > 1 and parts[#parts]:match("^%d+$") then
        index = tonumber(parts[#parts])
        table.remove(parts)
    end

    local called = {}
    for i = 2, #parts do
        if parts[i] ~= "" then called[#called + 1] = parts[i] end
    end

    -- A colon with nothing on the far side of it says neither which face this is nor what
    -- it is called, so it says nothing: "Type:" is a name somebody was partway through
    -- typing, and joining it to anything would move layers about while they typed.
    if index == nil and #called == 0 then return nil end

    return set, (#called > 0 and table.concat(called, ":") or set), index
end

-- The set a layer is a face of, and which face: what joins layers into one thing. Nothing
-- where the layer is joined to nothing.
function export.baseName(name)
    local set, _, index = export.nameParts(name)
    return set, index
end

-- What a surface calls the layer: what this face is called, which for a set whose faces
-- are told apart only by number is the set's own name -- only one of them is ever on show,
-- so they all stand for the same thing.
function export.shownName(name)
    local _, called = export.nameParts(name)
    return called or name
end

-- Which layers a surface should draw, for what the script is set to right now.
--
-- Every surface asks the same question of the same three things -- the layers as the
-- script reports them, what each one is set to, and the arrangement the Creator made --
-- so it is asked once here rather than put together again on each of them. The List
-- Overview, the keyboard trigger and the web surface all come through this.
--
-- Nothing arranged means everything shows, which is what every script written before the
-- arrangement existed already does.
-- The name a layer was given, as it was typed, joins and all: the ":N" is the part that
-- says which layers are two faces of one thing, so nothing that asks about joins may drop
-- it. A layer that was never named has only its number to go by. Keys can come back as
-- either a number or text, since they went through json on the way.
function export.storedName(layerInfo, number)
    local info = layerInfo and (layerInfo[number] or layerInfo[tostring(number)])
    local name = info and info.name
    if type(name) == "string" and name ~= "" then return name end
    return "Layer " .. number
end

function export.visibleFor(triggerTableLayers, artSelected, layerInfo)
    local layers, selected = {}, {}
    for number, articulations in ipairs(triggerTableLayers or {}) do
        layers[#layers + 1] = { number = number, articulations = articulations }
        -- artSelected counts from zero, as the slider it comes from does
        selected[number] = ((artSelected and artSelected[number]) or 0) + 1
    end
    local function rawName(number)
        return export.storedName(layerInfo, number)
    end
    return export.visible(layers, selected, layerInfo, rawName)
end

-- The most layers that can be on show at once.
--
-- Only one of a joined set is ever shown -- "Bow:1" and "Bow:2" are two faces of one thing
-- -- so a set counts once however many faces it has. A surface that lays its articulations
-- out in a row or a column per layer is sized by this rather than by what is showing right
-- now, so the keys keep their size and their places as layers come and go.
function export.maxShown(triggerTableLayers, layerInfo)
    local seen, count = {}, 0
    for number in ipairs(triggerTableLayers or {}) do
        local base = export.baseName(export.storedName(layerInfo, number))
        if base == nil then
            count = count + 1
        elseif not seen[base] then
            seen[base] = true
            count = count + 1
        end
    end
    return count
end

-- The same answer for a surface that is not drawn in Lua: nought or one per layer, in
-- layer order, for the web surface to read.
--
-- The page is sent the whole map once -- a hundred kilobytes of it for a big one -- and
-- told which layers to draw, rather than being sent the map again every time a layer
-- goes on or off show. A few bytes can then go in its recurring poll, and an
-- articulation keeps the number it is pressed by whichever layers are showing.
-- The most articulations each line can hold, in layer order. A line is a set of faces of
-- which only one is ever on show, so the faces of one set count once, by the fullest of
-- them. A surface that gives a layer rows of its own, or that keeps its keys the same size
-- as the layers come and go, is laid out from this rather than from what is on show.
function export.maxPerLayer(triggerTableLayers, layerInfo)
    local most, order = {}, {}
    for number, articulations in ipairs(triggerTableLayers or {}) do
        local base = export.baseName(export.storedName(layerInfo, number))
        -- A layer joined to nothing stands for itself, keyed by its number: a number and
        -- a name are never the same key, so a layer whose name happens to be "2" is not
        -- counted as the second layer.
        local key = base or number
        if most[key] == nil then
            order[#order + 1] = key
            most[key] = 0
        end
        if #articulations > most[key] then most[key] = #articulations end
    end
    local out = {}
    for _, key in ipairs(order) do out[#out + 1] = most[key] end
    return out
end

-- The same answer again for a surface that puts each group on a line of its own: the
-- lines of every layer in turn, one per group, in the order the groups appear.
--
-- A set of faces counts once, as above, but a group at a time: the faces of one set can
-- hold different groups, so the set's lines are every group any of its faces has, each as
-- full as the fullest face makes it. The over-count that gives is the point -- a surface
-- laid out from this does not resize when the fuller face comes on show.
function export.maxPerGroup(triggerTableLayers, layerInfo)
    local sets, order = {}, {}
    for number, articulations in ipairs(triggerTableLayers or {}) do
        local base = export.baseName(export.storedName(layerInfo, number))
        -- Keyed as maxPerLayer keys it: a name where the layer has one, else the number,
        -- which a name can never collide with.
        local key = base or number
        local set = sets[key]
        if not set then
            set = { most = {}, order = {} }
            sets[key] = set
            order[#order + 1] = key
        end
        -- This face's groups, counted, then taken against what the set already has.
        local here = {}
        for _, art in ipairs(articulations or {}) do
            local group = art.group or ""
            if here[group] == nil then
                here[group] = 0
                if set.most[group] == nil then
                    set.most[group] = 0
                    set.order[#set.order + 1] = group
                end
            end
            here[group] = here[group] + 1
        end
        for group, count in pairs(here) do
            if count > set.most[group] then set.most[group] = count end
        end
    end
    local out = {}
    for _, key in ipairs(order) do
        local set = sets[key]
        for _, group in ipairs(set.order) do out[#out + 1] = set.most[group] end
    end
    return out
end

-- What each layer is called, in layer order, for a surface that writes the name beside
-- the line. Without the part that joins a layer to the others, since only one of a joined
-- set is ever on show and they all stand for the same thing.
--
-- Semicolons and tabs are taken out rather than escaped: this travels as one value of the
-- web interface's own reply, where a tab ends a field, and the names are read rather than
-- matched on.
function export.namesText(triggerTableLayers, layerInfo)
    local out = {}
    for number in ipairs(triggerTableLayers or {}) do
        local name = export.shownName(export.storedName(layerInfo, number)) or ""
        out[#out + 1] = (tostring(name):gsub("[;\t\r\n]", " "))
    end
    return table.concat(out, ";")
end

-- The most that can be on show at once, and the most any one line of them can hold: the
-- same count as above, added up and taken the largest of, so the three answers cannot
-- disagree about what a line is.
function export.maxArticulations(triggerTableLayers, layerInfo)
    local total, widest = 0, 0
    for _, count in ipairs(export.maxPerLayer(triggerTableLayers, layerInfo)) do
        total = total + count
        if count > widest then widest = count end
    end
    return total, widest
end

function export.visibleText(triggerTableLayers, artSelected, layerInfo)
    local shown = export.visibleFor(triggerTableLayers, artSelected, layerInfo)
    local out = {}
    for number in ipairs(triggerTableLayers or {}) do
        out[#out + 1] = shown[number] and "1" or "0"
    end
    return table.concat(out, ":")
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

    -- Who has a say over whom, asked exactly as visible() asks it: a note's text is read
    -- back against the layers that are on show, so a reading of its own would put the parts
    -- of a name onto layers no surface is showing.
    local oneDimensional = export.oneDimensional(stored)
    local says = export.says(layers, nameOf, oneDimensional)
    local plain = oneDimensional and export.says(layers, nameOf, false) or says

    for i, layer in ipairs(layers or {}) do
        -- One layer above letting it through is enough, the same as everywhere else.
        local visible = (i == 1)
        local deciders = says
        if oneDimensional and not export.decided(says, layers, layer.number) then
            deciders = plain
        end
        for j = 1, i - 1 do
            local earlier = layers[j]
            local chose = selected[earlier.number]
            if shown[earlier.number] and chose
                and (deciders[earlier.number] or {})[layer.number]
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
function export.setLayerRow(layerInfo, layer, articulationCount, targets, hidden, nameOf)
    for articulation = 1, articulationCount do
        layerInfo = export.setRow(layerInfo, layer, articulation, targets, hidden, nameOf)
    end
    return layerInfo
end

--------------------------------------------------------------------------------
-- Putting the arrangement right
--------------------------------------------------------------------------------

-- Everything the arrangement holds that cannot be true, put right.
--
-- Two things can leave a map saying something no surface can carry out. A row can hold
-- more ticks in one set than the one the set allows -- a sweep across the row ticked every
-- face of it, or the layers were given their names after the row was filled in. And a row
-- can hold a box about a layer it has no say over at all: a face of its own set, or a layer
-- before it, which happens when layers are renamed or reordered under an arrangement that
-- was right when it was made.
--
-- Neither is read by the surfaces, so this changes nothing about how the map behaves. What
-- it changes is what the table SHOWS: a tick nothing acts on reads exactly like a tick that
-- works, and the one place to find out is here.
--
-- Run when the Dynamic layers tab is opened, which is the moment before somebody reads it.
-- The always-true rules only -- a layer speaks only forwards, and never about its own set
-- -- so a one-dimensional map keeps the boxes outside its reach: they are not read while it
-- is one-dimensional, and they are the arrangement again the moment it is not.
--
-- Returns layerInfo and how many things it put right.
function export.tidy(layerInfo, layers, nameOf)
    local says = export.says(layers, nameOf, false)
    local fixed = 0

    for _, layer in ipairs(layers or {}) do
        local allowed = says[layer.number] or {}
        local order = {}
        for _, target in ipairs(layers or {}) do
            if allowed[target.number] then order[#order + 1] = target.number end
        end

        for articulation = 1, #(layer.articulations or {}) do
            -- The boxes about layers this one has nothing to say about. Collected before
            -- any of them is taken away: the record is being walked.
            local record = entry(layerInfo, layer.number)
            local perArticulation = record and record.hides and lookup(record.hides, articulation)
            if perArticulation then
                local dead = {}
                for later in pairs(perArticulation) do
                    local number = tonumber(later)
                    if not number or not allowed[number] then dead[#dead + 1] = later end
                end
                for _, later in ipairs(dead) do
                    local number = tonumber(later)
                    if number then
                        layerInfo = export.setHides(layerInfo, layer.number, articulation,
                                                    number, false)
                    else
                        perArticulation[later] = nil
                    end
                    fixed = fixed + 1
                end
            end

            local taken
            layerInfo, taken = export.oneTickPerSet(layerInfo, layer.number, articulation,
                                                    order, nameOf)
            fixed = fixed + taken
        end
    end

    return layerInfo, fixed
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
        -- What layerInfo holds about the layers as a whole rather than about one of them --
        -- whether they are one-dimensional -- is not a layer and is not renumbered. Carried
        -- across rather than left out: this builds the table afresh, so anything not copied
        -- here is a setting that disappears the first time two rows change places.
        if tonumber(old) == nil then
            renumbered[old] = entry
        end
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
