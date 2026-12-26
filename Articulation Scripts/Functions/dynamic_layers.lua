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

-- How many articulations a layer offers.
--
-- A live articulation is not one of them: it has no place on the layer's slider, and the
-- generator leaves live rows out of the layers entirely. So a layer holding one
-- articulation and a live trigger still offers one choice.
--
-- An entry that is not a table counts, so a caller holding plain rows is not an error.
function export.articulationsIn(inLayer)
    local count = 0
    for _, art in ipairs(inLayer or {}) do
        if type(art) ~= "table" or not art.live then count = count + 1 end
    end
    return count
end

-- A layer offering one articulation is a switch, not a choice: its slider's second
-- position is nothing chosen at all, and sitting there is the switch being off.
--
-- The generator writes a layer's slider as 0 .. the number of rows in the layer, so every
-- layer has a position past its last articulation; the script's own menu puts a layer of
-- one straight onto it (`Idx = Idx == 0 ? 1 : 0`), and the text reads a part it does not
-- know back as it. Which makes this the rule the surfaces have to agree with, and the
-- reason it is here: the server and the articulation changer both ask it.
function export.layerIsASwitch(layers, layer)
    return export.articulationsIn(layers and layers[layer]) == 1
end

-- Whether a layer has an articulation to speak for it.
--
-- A layer's positions run one PAST its last articulation, and sitting there is nothing
-- chosen in that layer -- which is how a layer holding a single articulation is switched
-- off. Such a layer has no articulation to be asked about, so it says nothing about the
-- layers it has a say over.
--
-- Saying nothing is not the same as letting everything through, which is what it used to
-- come to. A layer is shown when ONE layer above it lets it through -- a tick wins over an
-- untick -- so a switched-off toggle was a permissive voice that overrode every other
-- layer's hiding: switching a toggle off brought back every layer the articulation above
-- it had put away, and the ones that depended on the toggle showed whatever was chosen.
--
-- Which is also what a toggle ought to mean. A layer of two rows, "on" and "off", with the
-- arrangement set on "on" alone, hides on "off" -- and a toggle layer is that layer with
-- the second row left implicit, so it answers the same way.
--
-- chosen counts from one, as the stored arrangement does. count is how many articulations
-- the layer holds, or nothing from a caller that does not know -- there being no "past the
-- last" to be past, the question does not arise and the answer is yes.
function export.speaksFor(count, chosen)
    if type(count) ~= "number" or count < 1 then return true end
    return (tonumber(chosen) or 1) <= count
end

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

-- A row that is a live trigger rather than an articulation.
--
-- The generated script gives every one of them a single layer of its own, after all the
-- articulation layers -- see export.lua -- so they are one layer here too, whatever each
-- of them is called.
local function isLiveArticulation(info)
    return type(info) == "table" and not info.isLane
        and info.Title ~= nil and tostring(info.Title):match("%S") ~= nil
        and info.LiveArticulation == "Live"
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
                -- Only where the caller said how many articulations the layer holds; see
                -- speaksFor. A layer sitting past its last one says nothing at all.
                local count = earlier.articulations
                    and export.articulationsIn(earlier.articulations) or nil
                if export.speaksFor(count, chosen)
                    and not export.hides(stored, earlier.number, chosen, layer.number) then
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
local function writtenName(layerInfo, number)
    local info = layerInfo and (layerInfo[number] or layerInfo[tostring(number)])
    local name = info and info.name
    if type(name) == "string" and name ~= "" then return name end
    return nil
end

function export.storedName(layerInfo, number)
    return writtenName(layerInfo, number) or ("Layer " .. number)
end

-- The surfaces' own shape as visible() wants it: a list in layer order, each layer carrying
-- its number and the articulations it holds.
local function layersOf(triggerTableLayers)
    local layers = {}
    for number, articulations in ipairs(triggerTableLayers or {}) do
        layers[#layers + 1] = { number = number, articulations = articulations }
    end
    return layers
end

function export.visibleFor(triggerTableLayers, artSelected, layerInfo)
    local layers, selected = layersOf(triggerTableLayers), {}
    for number in ipairs(triggerTableLayers or {}) do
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
--------------------------------------------------------------------------------
-- The most that can be on show at once
--------------------------------------------------------------------------------
--
-- A surface told to keep its keys the same size as the layers come and go is laid out for
-- the most it will ever have to hold. Counting every layer answers that only for a map with
-- no arrangement at all: where one is set, most maps can never show every layer at once,
-- and laying the surface out for all of them makes every key smaller than it ever needed to
-- be. On a map of nine layers that can show six, the rows came out half again as many as
-- the surface will ever draw.
--
-- So the arrangement is walked. A layer is shown when one layer above it lets it through,
-- and which layers that one lets through depends on what is chosen in it -- so the question
-- is the most that any ONE set of choices can put on show. The layers are gone down once,
-- carrying every "already let through" the choices so far can reach: what was chosen above
-- a layer matters from there on only through which later layers it has opened, so two sets
-- of choices that have opened the same layers are one state from there.
--
-- Two things keep that small. A choice whose reach sits inside another choice's reach is
-- dropped -- showing more layers can only add to the count, so the smaller reach can never
-- be the answer -- and a switched-off place is left out for the same reason, reaching
-- nothing at all.
--
-- What a state is worth is read off the state itself at the end rather than added up on the
-- way down, which is what lets a joined set be counted once however many of its faces the
-- state holds -- the same way maxPerLayer and maxPerGroup count it. The three answers are
-- about the same lines, and a walk that counted faces one by one made them disagree: a set
-- whose second face can never be let through came back smaller than the one line the lists
-- say that set is.
--
-- Capped even so, a state being a set of layers. Past the cap the answer goes back to being
-- every layer, which is what it has always been and is never too small.
local MOST_STATES = 4096
local MOST_LAYERS = 40

-- Every set of layers the arrangement can put on show, each as a set of bits by the layers'
-- places in the list. Nothing at all where the map is past the cap.
local function reachable(layers, stored, nameOf)
    local n = #(layers or {})
    if n == 0 then return {} end
    if n > MOST_LAYERS then return nil end

    local oneDimensional = export.oneDimensional(stored)
    local says = export.says(layers, nameOf, oneDimensional)
    local plain = oneDimensional and export.says(layers, nameOf, false) or says
    -- Which of the two reaches each layer is read against, as visible() reads it: the
    -- question is asked of the layer being let through, not of the one letting it.
    local readAgainst = {}
    for j = 1, n do
        readAgainst[j] = says
        if oneDimensional and not export.decided(says, layers, layers[j].number) then
            readAgainst[j] = plain
        end
    end

    -- Each layer's reach from each place its slider has, as a set of the layers after it.
    -- One place past its last articulation, as the generated script writes the slider: that
    -- place is nothing chosen in the layer, and a layer with nothing chosen in it says
    -- nothing -- which is what switching a toggle off comes to.
    local reach = {}
    for i = 1, n do
        local count = export.articulationsIn(layers[i].articulations)
        local seen, masks = {}, {}
        for chosen = 1, math.max(1, count) + 1 do
            local mask = 0
            if export.speaksFor(count, chosen) then
                for j = i + 1, n do
                    if (readAgainst[j][layers[i].number] or {})[layers[j].number]
                        and not export.hides(stored, layers[i].number, chosen, layers[j].number) then
                        mask = mask | (1 << (j - 1))
                    end
                end
            end
            if not seen[mask] then seen[mask] = true; masks[#masks + 1] = mask end
        end
        -- Only the reaches no other reach of this layer covers.
        local keep = {}
        for _, a in ipairs(masks) do
            local covered = false
            for _, b in ipairs(masks) do
                if b ~= a and (a & b) == a then covered = true break end
            end
            if not covered then keep[#keep + 1] = a end
        end
        reach[i] = keep
    end

    -- Every "already let through" the choices can reach, the layers walked once. A layer
    -- not in the state is a layer nothing let through, so it is passed over: what is not on
    -- show has no say in what follows it.
    local states = { [0] = true }
    for i = 1, n do
        local bit = 1 << (i - 1)
        local onward, howMany = {}, 0
        for mask in pairs(states) do
            -- The first layer has nothing above it and is always there.
            if i == 1 or (mask & bit) ~= 0 then
                for _, add in ipairs(reach[i]) do
                    local to = mask | add
                    if onward[to] == nil then
                        howMany = howMany + 1
                        onward[to] = true
                    end
                end
            elseif onward[mask] == nil then
                howMany = howMany + 1
                onward[mask] = true
            end
        end
        if howMany > MOST_STATES then return nil end
        states = onward
    end

    -- The first layer is in every state: nothing reaches back to it, so no reach ever sets
    -- its bit, and every state is read with it put back.
    local out = {}
    for mask in pairs(states) do out[#out + 1] = mask | 1 end
    return out
end

-- Worked out once per map rather than once a frame: every surface asks these on every pass,
-- and the answers change only when the arrangement does.
--
-- Kept by what the two tables SAY rather than by which tables they are: the Creator ticks
-- its boxes into the layerInfo it is already holding, so the same table is a different
-- arrangement a moment later, and an answer kept by identity would be the answer to the
-- arrangement before the tick. What the walk reads is written down here instead -- the
-- layers, their names, their groups and every box that is ticked -- which is a few hundred
-- bytes to put together against a walk that is the thing worth not doing twice.
--
-- One walk answers all of them. What a state is worth is read off the state, so the states
-- are the map's and the weighing is the question's.
-- Folded into one number rather than written out as text: this is asked on every pass of
-- every surface, and a map of nine layers has a hundred and fifty boxes ticked in it --
-- strings built and thrown away for all of them came to more than the walk they stand in
-- front of. A name goes in as an id of its own, which is one table lookup.
local nameIds, nameCount = {}, 0
local function idOf(text)
    local id = nameIds[text]
    if id == nil then
        nameCount = nameCount + 1
        id = nameCount
        nameIds[text] = id
    end
    return id
end

local function stamp(triggerTableLayers, layerInfo)
    local h = export.oneDimensional(layerInfo) and 1 or 2
    -- The boxes added and exclusive-ored rather than folded in order: what a table hands
    -- back in pairs() is not an order, and the same arrangement has to come to the same
    -- number however it is walked.
    local boxes, mixed = 0, 0
    for number, articulations in ipairs(triggerTableLayers or {}) do
        h = h * 1000003 + number
        h = h * 1000003 + idOf(tostring(export.storedName(layerInfo, number) or ""))
        -- The groups as well as the count: a line is one group of one layer where the
        -- surface is cut that way, so renaming a group is a different count of lines.
        for _, art in ipairs(articulations or {}) do
            h = h * 1000003 + idOf((type(art) == "table" and tostring(art.group or "")) or "")
        end
        local held = entry(layerInfo, number)
        local hides = held and held.hides
        if hides then
            for art, targets in pairs(hides) do
                -- Either key shape, as lookup() takes either: a record read back out of
                -- json is keyed by text where the Creator keys it by number.
                local a = tonumber(art) or idOf(tostring(art))
                for later, hidden in pairs(targets or {}) do
                    if hidden then
                        local b = tonumber(later) or idOf(tostring(later))
                        boxes = boxes + 1
                        mixed = mixed ~
                            ((number * 0x100000 + a * 0x400 + b) * 2654435761)
                    end
                end
            end
        end
    end
    return (h * 1000003 + boxes) ~ mixed
end

local mostMemo = {}
local function walkOf(triggerTableLayers, layerInfo)
    local mark = stamp(triggerTableLayers, layerInfo)
    if mostMemo.mark ~= mark then
        local layers = layersOf(triggerTableLayers)
        local nameOf = function(number) return export.storedName(layerInfo, number) end
        -- The set a layer is a face of, keyed the way maxPerLayer and maxPerGroup key it:
        -- the name the faces are joined under, or the layer's own number where it is joined
        -- to nothing, a number and a name never being one key.
        local set = {}
        for i, layer in ipairs(layers) do
            set[i] = export.baseName(nameOf(layer.number)) or layer.number
        end
        mostMemo = {
            mark = mark, answers = {},
            -- false stands in for "there is no answer", so a map past the cap is not walked
            -- again on every pass only to give up again.
            states = reachable(layers, layerInfo, nameOf) or false,
            set = set, list = layers,
        }
    end
    return mostMemo
end

-- The most a state can be worth, the layers of a set counted once between them.
local function mostFor(triggerTableLayers, layerInfo, kind, worthOf)
    local walk = walkOf(triggerTableLayers, layerInfo)
    if not walk.states then return nil end
    if walk.answers[kind] == nil then
        local worth = worthOf(walk.list, walk.set)
        local best = 0
        for _, mask in ipairs(walk.states) do
            local here, counted = 0, {}
            for i = 1, #walk.list do
                if (mask & (1 << (i - 1))) ~= 0 and not counted[walk.set[i]] then
                    counted[walk.set[i]] = true
                    here = here + (worth[walk.set[i]] or 0)
                end
            end
            if here > best then best = here end
        end
        walk.answers[kind] = best
    end
    return walk.answers[kind]
end

-- Whether the arrangement can ever put a layer on show at all, by its number. Nothing at
-- all where the map is past the walk's cap, which is to say "no telling".
--
-- A line nothing can show is room a surface keeping its key size would hold open for ever:
-- a layer of one articulation that hides the layer after it is off when it is not hiding
-- it, and says nothing then -- so nothing ever lets that layer through.
local function everShown(triggerTableLayers, layerInfo)
    local walk = walkOf(triggerTableLayers, layerInfo)
    if not walk.states then return nil end
    if walk.answers.ever == nil then
        local ever, union = {}, 0
        for _, mask in ipairs(walk.states) do union = union | mask end
        for i, layer in ipairs(walk.list) do
            ever[layer.number] = (union & (1 << (i - 1))) ~= 0
        end
        walk.answers.ever = ever
    end
    return walk.answers.ever
end

-- A line of layers is one line per set, whatever each set holds.
local function worthOne(layers, set)
    local worth = {}
    for i = 1, #layers do worth[set[i]] = 1 end
    return worth
end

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
    -- Or rather, as many as the arrangement can ever put on show at once, which is never
    -- more than that: the walk counts the sets a state holds, and a state holds some of
    -- them. The count above stands where the walk cannot answer -- a map past its cap --
    -- and is then an answer that is too large rather than too small, which is the way round
    -- a surface keeping its key size needs it. Too small is keys that resize, which is the
    -- thing the mode is for.
    return mostFor(triggerTableLayers, layerInfo, "layers", worthOne) or count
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
    local most, order, canShow = {}, {}, {}
    -- A line the arrangement can never put on show holds nothing: it keeps its place in
    -- the list, so the lines after it are still the lines they were, but a surface keeping
    -- its key size holds no room for it.
    --
    -- Asked of the line, not of each face: only one face of a set is ever on show, and
    -- which of them that is belongs to the layer above them. A set with a face that can
    -- come on show is a line, and the line is as full as its fullest face makes it --
    -- which is the same answer whichever face is on.
    local ever = everShown(triggerTableLayers, layerInfo)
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
        if ever == nil or ever[number] then canShow[key] = true end
        if #articulations > most[key] then most[key] = #articulations end
    end
    local out = {}
    for _, key in ipairs(order) do
        out[#out + 1] = canShow[key] and most[key] or 0
    end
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
    -- As maxPerLayer leaves it out: a face that can never be on show brings the set no
    -- lines, and a set no face of which can show brings none at all.
    local ever = everShown(triggerTableLayers, layerInfo)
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
        if ever == nil or ever[number] then set.canShow = true end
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
        for _, group in ipairs(set.order) do
            out[#out + 1] = set.canShow and set.most[group] or 0
        end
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
    -- The same bound as maxShown's, counted in keys rather than in layers: a map whose
    -- arrangement never shows every layer at once never shows every key either, and a grid
    -- laid out for all of them is a grid of keys smaller than the surface ever needs.
    --
    -- Only the total is asked of the walk. The widest line is one line's own count, and the
    -- walk has nothing to add to it: a line that can never be on show holds nothing by the
    -- time it is counted above, so it is never the widest.
    local most = mostFor(triggerTableLayers, layerInfo, "keys", function(layers, set)
        -- A set is one line, as full as its fullest face makes it, whichever face is
        -- actually on show -- the line does not shrink when the thinner one arrives, so
        -- neither does the room kept for it. Counted by rows, as maxPerLayer counts them,
        -- so the total here and the lines there cannot disagree.
        local worth = {}
        for i, layer in ipairs(layers) do
            local here = #(layer.articulations or {})
            if (worth[set[i]] or -1) < here then worth[set[i]] = here end
        end
        return worth
    end)
    return most or total, widest
end

-- The most LINES that can be on show at once, for a surface that gives each layer, or each
-- group within a layer, a line of its own.
--
-- maxPerLayer and maxPerGroup say how full each line can be, one entry per line; this says
-- how many of those lines can be on show together. The two are asked side by side: a
-- surface laid out for every line of every layer, on a map whose arrangement shows six
-- layers of nine, draws every key at two thirds of the size it could.
function export.maxLines(triggerTableLayers, layerInfo, byGroup)
    if byGroup then
        local most = mostFor(triggerTableLayers, layerInfo, "groups", function(layers, set)
            -- A set's lines are every group any of its faces holds, as maxPerGroup counts
            -- them: the faces can hold different groups, and a surface laid out for all of
            -- them does not resize when the face with the extra group comes on show.
            local seen, worth = {}, {}
            for i, layer in ipairs(layers) do
                local key = set[i]
                seen[key] = seen[key] or {}
                worth[key] = worth[key] or 0
                for _, art in ipairs(layer.articulations or {}) do
                    local group = (type(art) == "table" and art.group) or ""
                    if not seen[key][group] then
                        seen[key][group] = true
                        worth[key] = worth[key] + 1
                    end
                end
            end
            return worth
        end)
        -- The list stands where the walk cannot answer, as it does for the layers. Every
        -- line of it counts there: a line holds nothing only where the walk said it can
        -- never be on show, and where there is no walk there is no such line.
        return most or #export.maxPerGroup(triggerTableLayers, layerInfo)
    end
    return export.maxShown(triggerTableLayers, layerInfo)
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

-- Every layer that stands for the same thing as this one.
--
-- connected answers about a SET: "Type:1" and "Type:2" are faces of one thing, and a name
-- with no colon in it is a face of nothing. That leaves the plainest case out -- two
-- layers both called "Dynamics". They read as one name on every surface, so they are one
-- thing there, and two of anything that follows the name would be two answers to the same
-- question: a layer sat in a colour of its own while another one with its name sat in a
-- different one.
--
-- So this is what anything about how a layer LOOKS asks. connected stays what it was, and
-- is what the arrangement asks, where a set's faces take turns and two layers that merely
-- share a name do not.
function export.sameThing(layers, layerNumber, nameOf)
    local own = nameOf and nameOf(layerNumber)
    local out, seen = {}, {}
    for _, number in ipairs(export.connected(layers, layerNumber, nameOf)) do
        if not seen[number] then
            seen[number] = true
            out[#out + 1] = number
        end
    end
    if type(own) == "string" and own:match("%S") then
        for _, layer in ipairs(layers or {}) do
            if not seen[layer.number] and nameOf(layer.number) == own then
                seen[layer.number] = true
                out[#out + 1] = layer.number
            end
        end
    end
    table.sort(out)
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

-- A layer's name, as the Mappings table shows it: what was typed, or its number.
--
-- An unnamed layer answers to its own number, which is what lets one rule cover a table
-- where nothing has been named and one where everything has: see export.renumbering.
-- storedName is the same answer written out for somewhere there is room for it.
function export.nameOf(layerInfo, layerNumber)
    return writtenName(layerInfo, layerNumber) or tostring(layerNumber)
end

-- A layer IS its name. Its number is only where that name first appears, from the top.
--
-- This is what lets the Mappings table hold a layer's NAME: the number stops being
-- something to type and becomes something that follows from the order of the rows.
--
-- And because it is the NAMES that are counted, a name cannot be two layers. "Type"
-- being layer 3 here and layer 5 there would be one thing asked about twice, with two
-- colours and two places in the hiding to answer for it, so two layers answering to one
-- name are one layer -- wherever in the table each of them was named, and whether they
-- were named just now or came off the disk that way.
--
-- Returns old -> new, whether anything actually moves, and the old numbers in the order
-- they were met. Counted over the same rows layersFrom uses, so the Creator's tabs and
-- this agree on what the layers are -- and then over the live triggers, which are a layer
-- the tabs have nothing to say about but the Layer column still shows a number for.
function export.renumbering(tableInfo, layerInfo)
    local seen, order = {}, {}
    local numberFor, count = {}, 0
    local map, moved = {}, false
    for row = 1, #(tableInfo or {}) do
        local info = tableInfo[row]
        if isArticulation(info) then
            local layer = tonumber(info.Layer) or 1
            if not seen[layer] then
                seen[layer] = true
                order[#order + 1] = layer
                local name = export.nameOf(layerInfo, layer)
                if not numberFor[name] then
                    count = count + 1
                    numberFor[name] = count
                end
                map[layer] = numberFor[name]
                if layer ~= numberFor[name] then moved = true end
            end
        end
    end

    -- The live articulations, pinned to the layer the generated script gives them: the one
    -- after every articulation layer.
    --
    -- Numbered here for the same reason the rest are. Left out, the number they happen to
    -- sit on is never brought down and never dropped, so layerForName puts every new layer
    -- after it and the Layer cell climbs away from the layers the map really has --
    -- Emotional Violin's live rows sat on layer 10 of a map with two, and naming anything
    -- else made layer 11, then 12. It is also how a name typed on them went missing:
    -- renumber drops a layer no row mentions, and as far as it could tell no row mentioned
    -- layer 10.
    --
    -- Not counted by name, because the script does not count them by name either -- one
    -- layer, one slider, however many of them there are and whatever they are called.
    --
    -- And only where the number is theirs alone: a live row sharing a number with
    -- articulation rows cannot be moved off it without taking that layer's name and colour
    -- with it, and one row carries one number.
    local liveTarget = count + 1
    for row = 1, #(tableInfo or {}) do
        local info = tableInfo[row]
        if isLiveArticulation(info) then
            local layer = tonumber(info.Layer) or 1
            if not seen[layer] then
                seen[layer] = true
                order[#order + 1] = layer
                map[layer] = liveTarget
                if layer ~= liveTarget then moved = true end
            end
        end
    end
    return map, moved, order
end

-- Two layers that turn out to be one name, made one.
--
-- The one nearer the top of the table answers for both, and the other is asked only
-- where the first has nothing to say -- the name is counted from the top, so what it
-- carries is counted from there too.
--
-- A colour somebody picked is the exception: it beats one that was merely handed out by
-- the numbering, whichever of the two was first, because only one of them was meant.
-- And the arrangement is the union of the two, since each articulation in it speaks only
-- for itself and the two layers cannot have spoken for the same one.
local function mergeLayerEntry(into, entry, map)
    for key, value in pairs(entry) do
        -- hidesNames is not carried over either. It says which articulation each place in
        -- the arrangement was set on, and the merged layer's places are both layers' rows
        -- end to end -- so the first layer's answer is not the merged layer's answer, and
        -- inheriting it would have every later move followed by the wrong titles.
        -- followTitles writes the merged layer's own the moment this returns.
        if key ~= "hides" and key ~= "hidesNames" and into[key] == nil then
            into[key] = value
        end
    end
    if entry.color and not entry.autoColor and into.autoColor then
        into.color = entry.color
        into.autoColor = nil
    end
    if type(entry.hides) == "table" then
        into.hides = into.hides or {}
        for articulation, laterLayers in pairs(entry.hides) do
            local remapped = into.hides[articulation] or {}
            for later, hidden in pairs(laterLayers) do
                local newLater = map[tonumber(later)]
                if newLater and remapped[newLater] == nil then remapped[newLater] = hidden end
            end
            into.hides[articulation] = remapped
        end
    end
end

-- The articulations of one layer, by their titles, in the order the table shows them.
local function titlesIn(tableInfo, layerNumber)
    local titles = {}
    for row = 1, #(tableInfo or {}) do
        local info = tableInfo[row]
        if isArticulation(info) and (tonumber(info.Layer) or 1) == layerNumber then
            titles[#titles + 1] = tostring(info.Title or "")
        end
    end
    return titles
end

-- The arrangement follows the articulation it was set on, when that articulation moves.
--
-- hides is keyed by an articulation's PLACE in its layer, which is the one thing about it
-- that a move changes. Two rows changing places inside a layer, or a row inserted above
-- one, moved everything the layer had been told onto whichever articulation had taken that
-- place -- silently, since the ticks still looked right, just against the wrong names.
--
-- So each layer that has been told something remembers the titles it was told it about,
-- and the places are answered against those:
--
--   * The title still at that place answers for it. A row RENAMED in place keeps what it
--     was told -- the place is what did not change, so the place is what is matched on.
--   * Otherwise the place now holding that title takes it, which is a row that MOVED: the
--     title is what did not change, so the title is what is matched on. Where several hold
--     it, the nearest to where it was.
--   * A title that has gone, with its place still there, leaves what it was told where it
--     is: that is a row RENAMED, which a deleted row cannot be told from here, and a
--     rename must not move anything.
--   * A title that has gone along with its place is a row that has LEFT the layer, and
--     what the layer was told about it goes with it. Left behind it would come back the
--     moment the layer grew that place again, on whatever row happened to take it --
--     which is the thing this is here to stop.
--
-- Which is the same rule the layers themselves are numbered by, one level down: a layer is
-- its name, and so is an articulation within its layer.
--
-- A layer told nothing remembers nothing, so a map that hides nothing still stores nothing.
local function followTitles(tableInfo, layerInfo)
    local changed = false
    for key, record in pairs(layerInfo or {}) do
        local layerNumber = tonumber(key)
        if layerNumber and type(record) == "table" then
            if type(record.hides) ~= "table" or next(record.hides) == nil then
                if record.hidesNames ~= nil then record.hidesNames = nil; changed = true end
            else
                local now = titlesIn(tableInfo, layerNumber)
                local was = record.hidesNames
                if type(was) == "table" then
                    -- Where each place has gone, by the rule above.
                    local to = {}
                    for old = 1, #was do
                        local title = tostring(was[old])
                        if now[old] == title then
                            to[old] = old
                        else
                            local best
                            for new = 1, #now do
                                if now[new] == title then
                                    if not best or math.abs(new - old) < math.abs(best - old) then
                                        best = new
                                    end
                                end
                            end
                            -- false, not nil: pairs would not walk a nil, and this has to
                            -- be told from a place that was never asked about.
                            to[old] = best or (old <= #now and old or false)
                        end
                    end
                    -- Rebuilt rather than moved in place: a place's new number is often one
                    -- another place is still sitting on. Two places that answer to one
                    -- place have their layers put together, which can only happen where a
                    -- title went missing and another took its old place.
                    local moved = false
                    for old in pairs(to) do if to[old] ~= old then moved = true end end
                    if moved then
                        local rebuilt = {}
                        for artKey, laterLayers in pairs(record.hides) do
                            local old = tonumber(artKey)
                            -- A place this layer was never told the title of is left where
                            -- it is: there is nothing to follow it by.
                            local new = old == nil and artKey or (to[old] == nil and old or to[old])
                            if new ~= false then
                                local into = rebuilt[new] or {}
                                for later, hidden in pairs(laterLayers) do
                                    if into[later] == nil then into[later] = hidden end
                                end
                                rebuilt[new] = into
                            end
                        end
                        record.hides = next(rebuilt) ~= nil and rebuilt or nil
                        changed = true
                    end
                end
                -- What the layer has now been told its places are, for the next move to be
                -- answered against.
                local same = type(was) == "table" and #was == #now
                if same then
                    for i = 1, #now do
                        if was[i] ~= now[i] then same = false; break end
                    end
                end
                if not same then record.hidesNames = now; changed = true end
            end
        end
    end
    return layerInfo, changed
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
    local map, moved, order = export.renumbering(tableInfo, layerInfo)
    -- A layer's number and an articulation's place inside it move for different reasons:
    -- rows changing places within one layer move nobody's number at all. So the places are
    -- answered whether or not the numbers did, and afterwards in the branch below, where
    -- the rows' Layer values have been rewritten and the layer keys have settled.
    if not moved then
        local _, reindexed = followTitles(tableInfo, layerInfo)
        return layerInfo, reindexed
    end

    for row = 1, #(tableInfo or {}) do
        local info = tableInfo[row]
        if isArticulation(info) or isLiveArticulation(info) then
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
    end

    -- The notation grid rides here too, and it is not a layer -- so the loop above carried it
    -- across whole, keys and all. Its keys ARE layer numbers, though, so they have to be
    -- followed the same way the arrangement's are, or every cell would point at whichever
    -- layer happened to take its old number. Kept out of notation_grid's own reach of this
    -- file to avoid a require cycle: it requires this module, not the other way about.
    if type(renumbered.notation) == "table" then
        local followed = {}
        for marking, perMarking in pairs(renumbered.notation) do
            if type(perMarking) == "table" then
                local into = {}
                for key, title in pairs(perMarking) do
                    local was = tonumber(key)
                    local now = was and map[was]
                    if now and into[now] == nil then into[now] = title end
                end
                if next(into) ~= nil then followed[marking] = into end
            end
        end
        renumbered.notation = next(followed) ~= nil and followed or nil
    end

    -- The layers themselves, in the order they were met rather than in whatever order
    -- pairs hands them over: where two of them turn out to be one name, which of the two
    -- answers for it is the whole question, and the answer is the one nearer the top.
    for _, old in ipairs(order) do
        local entry = (layerInfo or {})[old] or (layerInfo or {})[tostring(old)]
        local new = map[old]
        if new and type(entry) == "table" then
            renumbered[new] = renumbered[new] or {}
            mergeLayerEntry(renumbered[new], entry, map)
        end
    end
    followTitles(tableInfo, renumbered)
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
