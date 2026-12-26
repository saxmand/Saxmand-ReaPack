-- @noindex
--
-- Which articulations a score marking asks for.
--
-- The grid is markings down the side and layers across the top, and a cell says: when this
-- marking is on the note, put this layer on this articulation. A marking that says nothing
-- about a layer leaves that layer where it was, which is what makes the grid additive --
-- "marcato in a slurred phrase" is two markings naming two different layers, and nothing has
-- to be done to make them agree.
--
-- Nothing is attached to start with. A map that has never been near this tab stores an empty
-- table, reads back as one, and behaves exactly as it did.
--
--------------------------------------------------------------------------------
-- What a cell holds
--------------------------------------------------------------------------------
--
--   notation[marking][layer] = title
--
-- The layer is its number, as everything else here counts layers. The articulation is its
-- TITLE rather than its place in the layer, and that is the one place this differs from the
-- arrangement table next door.
--
-- The arrangement is keyed by place because a place is what the generated script's slider
-- sits on, so it has to carry a snapshot of the titles (`hidesNames`) and walk them whenever
-- rows move. A notation cell is read in the Creator and by whatever sets an articulation
-- from a score, never off a slider, so it can hold the title itself -- and then a row moving
-- within its layer moves nothing here at all, because the title went with it. A title that
-- stops existing resolves to nothing, which is both the honest answer and self-cleaning.
--
-- The layer number still has to be followed when layers are renumbered, and that is done in
-- dynamic_layers.renumber, right beside where it remaps the arrangement's keys -- not here.
-- Two reasons: renumber is the only caller and it is the only thing holding the map of old
-- numbers to new, and this module requires dynamic_layers, so dynamic_layers cannot require
-- it back.

local export = {}

local musicxml = require("musicxml")
local dynamic_layers = require("dynamic_layers")

-- The row above the markings: what the layers go to when the score says nothing.
--
-- Stored in the same table as the markings, under its own key, because everything a
-- marking's row can do it can do too -- be filled in, be cleared, switch a layer off by
-- what it chose further left. It is only the reading that differs: it is not looked for in
-- a score, it is the floor every marking is laid on top of. See resolve.
export.DEFAULT = "Default"

--------------------------------------------------------------------------------
-- Reading and writing one cell
--------------------------------------------------------------------------------
--
-- A map read back out of json has string keys where the Creator wrote numbers, so reads try
-- either and writes keep whichever shape the entry already has -- the same two-shape problem
-- the arrangement has, and the same answer, so a layer never ends up with two records.

-- Only the LAYER key needs this. A marking is named by a string whichever side wrote it, so
-- there is no second shape of it to try.
local function byLayer(perMarking, layer)
    if type(perMarking) ~= "table" then return nil end
    local value = perMarking[layer]
    if value == nil and layer ~= nil then value = perMarking[tostring(layer)] end
    return value
end

-- Whether this marking names an articulation in this layer, and which.
function export.chosen(notation, marking, layer)
    local title = byLayer(type(notation) == "table" and notation[marking] or nil, layer)
    if type(title) ~= "string" or title == "" then return nil end
    return title
end

-- Returns the table, so a caller can keep it on the map. Clearing a cell removes the record,
-- and the last cell of a marking removes the marking: a grid with nothing in it stores
-- nothing at all, so an untouched map is not made bigger by this tab existing.
function export.setChosen(notation, marking, layer, title)
    notation = notation or {}
    if marking == nil then return notation end

    local perMarking = notation[marking]

    if title == nil or title == "" then
        if type(perMarking) ~= "table" then return notation end
        perMarking[layer] = nil
        perMarking[tostring(layer)] = nil
        if next(perMarking) == nil then notation[marking] = nil end
        return notation
    end

    if type(perMarking) ~= "table" then
        perMarking = {}
        notation[marking] = perMarking
    end
    local layerKey = (perMarking[layer] == nil and perMarking[tostring(layer)] ~= nil)
        and tostring(layer) or layer
    perMarking[layerKey] = title
    return notation
end

-- Everything one marking says, as layer number -> title.
function export.rowOf(notation, marking)
    local perMarking = type(notation) == "table" and notation[marking] or nil
    local out = {}
    if type(perMarking) ~= "table" then return out end
    for key, title in pairs(perMarking) do
        local layer = tonumber(key)
        if layer and type(title) == "string" and title ~= "" then out[layer] = title end
    end
    return out
end

-- Whether a marking has anything attached at all. What the grid greys a row by.
function export.attached(notation, marking)
    return next(export.rowOf(notation, marking)) ~= nil
end

-- How many markings have something attached. What the tab can show as a count.
--
-- The Default row is left out of it. It is in the same table but it is not a marking, and
-- "1 marking attached" for a map that has only said what it plays by default would be
-- counting the wrong thing.
function export.attachedCount(notation)
    local count = 0
    for marking in pairs(notation or {}) do
        if marking ~= export.DEFAULT and export.attached(notation, marking) then
            count = count + 1
        end
    end
    return count
end

-- Whether the Default row says anything at all.
function export.hasDefault(notation)
    return export.attached(notation, export.DEFAULT)
end

function export.clear(notation, marking)
    notation = notation or {}
    notation[marking] = nil
    return notation
end

function export.clearAll()
    return {}
end

--------------------------------------------------------------------------------
-- Turning titles back into places
--------------------------------------------------------------------------------

-- Where a title sits in its layer, counting from one as the arrangement does, or nil where
-- the layer no longer holds it.
--
-- The first match, where a layer holds the title twice: two rows of one name in one layer are
-- the same articulation as far as anybody reading the table is concerned, and the grid has no
-- way to have meant the second one.
function export.placeOf(layers, layer, title)
    for _, entry in ipairs(layers or {}) do
        if entry.number == layer then
            for place, articulation in ipairs(entry.articulations or {}) do
                if articulation.title == title then return place end
            end
        end
    end
    return nil
end

-- One marking's row as the layer-number -> place table that dynamic_layers.visible takes.
--
-- A cell naming a title the map no longer has is left out rather than guessed at.
function export.selectionFor(notation, marking, layers)
    local selected = {}
    for layer, title in pairs(export.rowOf(notation, marking)) do
        local place = export.placeOf(layers, layer, title)
        if place then selected[layer] = place end
    end
    return selected
end

--------------------------------------------------------------------------------
-- Which columns a row may even fill in
--------------------------------------------------------------------------------

-- The layers a marking can speak about, given what it has already chosen.
--
-- This is where the dynamic-layer rules apply to the grid, and they apply by being asked the
-- same question the surfaces ask: a layer switched off by what is chosen above it is not on
-- screen, so it is not a column this row can fill in either. Which also means a row fills in
-- from the left: choosing in layer 1 can open or close layers after it, exactly as it does on
-- a surface.
--
-- Returns a set keyed by layer number, and the layers in order, so a caller can draw either.
function export.columnsFor(notation, marking, layers, layerInfo, nameOf)
    local selected = export.selectionFor(notation, marking, layers)
    local shown = dynamic_layers.visible(layers, selected, layerInfo, nameOf)

    -- visible() answers `false` for a layer it has switched off rather than leaving the key
    -- out, so pairs() over its table walks hidden layers too. Copied into a set that holds
    -- only what is on screen, so a caller can index it OR walk it and get the same answer --
    -- otherwise every caller has to know, and one of them will not.
    local columns, inOrder = {}, {}
    for _, layer in ipairs(layers or {}) do
        if shown[layer.number] then
            columns[layer.number] = true
            inOrder[#inOrder + 1] = layer
        end
    end
    return columns, inOrder
end

-- A cell that is set in a layer the row has since switched off. Nothing is deleted for it --
-- putting the layer above back restores the whole row -- but the grid wants to show it as
-- not counting, and a caller wants to know before it acts on the row.
function export.strandedIn(notation, marking, layers, layerInfo, nameOf)
    local shown = export.columnsFor(notation, marking, layers, layerInfo, nameOf)
    local stranded = {}
    for layer in pairs(export.rowOf(notation, marking)) do
        if not shown[layer] then stranded[#stranded + 1] = layer end
    end
    table.sort(stranded)
    return stranded
end

--------------------------------------------------------------------------------
-- Several markings on one note
--------------------------------------------------------------------------------
--
-- Ordinary, not an edge case: a note can be marcato, slurred to the next one, and in a
-- pizzicato passage all at once. Each of those names its own layers and the three are simply
-- added together.
--
-- Where two of them name the SAME layer, one has to win, and it is the more specific one --
-- which here means the later group. The groups are listed roughly from what a note is to what
-- the staff is doing, so a note marking beats a staff state: a map whose Pizz. row puts the
-- Type layer on "pizzicato" and whose Snap Pizzicato row puts it on "bartok" plays bartok on
-- the note that asked for it, and plain pizzicato on the rest of the passage. That is the way
-- round a score means it.
--
-- A marking in no group, or one this registry does not know, is weakest: it cannot displace
-- something the registry can account for.

-- How specific a marking is, which is what decides a collision.
--
-- A note marking is about one note; a span is about a passage; a staff state is about
-- everything until it is cancelled. So the note wins -- a map whose Pizz. row puts the Type
-- layer on "pizzicato" and whose Snap Pizzicato row puts it on "bartok" plays bartok on the
-- note that asked for it and plain pizzicato on the rest of the passage, which is the way
-- round a score means it.
--
-- Not by group order: which group is listed first is a question about how the grid reads
-- top to bottom, and it has no business settling what a note sounds like.
local rankOf = { note = 3, span = 2, staff = 1 }

local function specificity(marking)
    return rankOf[musicxml.scopeOf(marking) or ""] or 0
end

-- Returns the merged selection, and what it had to overrule, as
-- { layer = n, kept = marking, over = marking }.
function export.resolve(notation, markings, layers)
    local selected, from, overruled = {}, {}, {}

    -- The Default row first, and under everything. It is never passed in -- it is not found
    -- in a score, it is what the map plays where the score says nothing -- so it is laid
    -- down here and then written over by whatever the note does carry.
    --
    -- Rank below zero, so even a marking this registry has never heard of beats it: a thing
    -- somebody wrote in the score beats a thing nobody wrote. And being written over is the
    -- whole point of it, so it is not reported as a clash -- a note with a marking on it
    -- would otherwise report one every time.
    for layer, place in pairs(export.selectionFor(notation, export.DEFAULT, layers)) do
        selected[layer] = place
        from[layer] = { marking = export.DEFAULT, rank = -1, isDefault = true }
    end

    for _, marking in ipairs(markings or {}) do
        local mine = marking ~= export.DEFAULT
            and export.selectionFor(notation, marking, layers) or {}
        local myRank = specificity(marking)
        for layer, place in pairs(mine) do
            local held = from[layer]
            if held == nil then
                selected[layer], from[layer] = place, { marking = marking, rank = myRank }
            elseif myRank > held.rank then
                if not held.isDefault then
                    overruled[#overruled + 1] = { layer = layer, kept = marking, over = held.marking }
                end
                selected[layer], from[layer] = place, { marking = marking, rank = myRank }
            else
                -- Either the one already standing is the more specific, or the two are equally
                -- so and the map has said something it cannot mean -- two lengths on one note,
                -- or two markings of one scope pointing the same layer different ways. The
                -- first listed stands and the clash is reported rather than quietly resolved,
                -- because a caller that wanted to warn about it otherwise could not.
                overruled[#overruled + 1] = { layer = layer, kept = held.marking, over = marking }
            end
        end
    end

    table.sort(overruled, function(a, b) return a.layer < b.layer end)
    return selected, overruled
end

--------------------------------------------------------------------------------
-- Reading the grid the other way round
--------------------------------------------------------------------------------

-- Which rows already point at this articulation, in the order the grid shows them.
--
-- The layer is part of the question. A title is only unique within its layer -- Synchron has
-- a Marcato in the Type layer and a Marcato in the Attack layer, and they are two different
-- articulations -- so asking "what is this title assigned to" without saying which layer
-- would answer about both.
--
-- Grid order rather than pairs() order because this is read while a popup is open: a list
-- that rearranged itself between frames would be unreadable.
function export.markingsFor(notation, layer, title)
    local out = {}
    if title == nil or title == "" then return out end
    for _, row in ipairs(export.rows()) do
        if not row.heading and export.chosen(notation, row.name, layer) == title then
            out[#out + 1] = row.name
        end
    end
    return out
end

-- The attached markings split by whether a script can ever see them.
--
-- A marking is only readable off a note or a staff if REAPER has a word for it, and for a
-- good many of them it has none -- a fingered tremolo, a slur, half the staff states. Those
-- can be filled in here and mean something to a person reading the grid, and the generated
-- script will never match one, because there is nothing coming in to match.
--
-- Said out loud rather than quietly dropped: a cell that does nothing and does not say so is
-- the kind of thing somebody spends an evening on.
--
-- Default is in neither list. It is not matched against anything, so having no word for it
-- costs nothing.
function export.linkable(notation)
    local linked, unlinked = {}, {}
    for _, row in ipairs(export.rows()) do
        if not row.heading and not row.default and export.attached(notation, row.name) then
            local art = musicxml.find(row.name)
            local token = art and art.text or ""
            if token ~= "" then
                linked[#linked + 1] = { name = row.name, token = token,
                                        scope = musicxml.scopeOf(row.name) }
            else
                unlinked[#unlinked + 1] = row.name
            end
        end
    end
    return linked, unlinked
end

-- Whether a set of markings can be on one note at all, by the registry's own rule.
function export.conflicts(markings)
    local clashes = {}
    for i = 1, #(markings or {}) do
        for j = i + 1, #markings do
            if not musicxml.combines(markings[i], markings[j]) then
                clashes[#clashes + 1] = { markings[i], markings[j] }
            end
        end
    end
    return clashes
end

--------------------------------------------------------------------------------
-- Filling it in from what the map already says
--------------------------------------------------------------------------------
--
-- The same shape as the icon column's "auto fill": it proposes, it does not write, so the
-- caller can show what it would do and so one button can be undone in one step.
--
-- An articulation is read for a marking by its icon first and its name second -- see
-- musicxml.guessFor. Where two articulations in one layer guess the same marking the first
-- stands, because a cell holds one title and the one nearer the top is the one somebody
-- entered first.

-- Returns proposals as { marking = name, layer = n, title = t, by = "icon"|"name" }, in table
-- order, leaving out anything already set unless `overwrite`.
function export.guessFrom(tableInfo, layers, notation, overwrite)
    local proposals, taken = {}, {}

    for _, layer in ipairs(layers or {}) do
        for _, articulation in ipairs(layer.articulations or {}) do
            local info = (tableInfo or {})[articulation.row] or {}
            local marking, by = musicxml.guessFor(info.Icon, articulation.title)
            if marking then
                local key = marking .. "\0" .. tostring(layer.number)
                local already = export.chosen(notation, marking, layer.number)
                if not taken[key] and (overwrite or already == nil) then
                    taken[key] = true
                    proposals[#proposals + 1] = {
                        marking = marking,
                        layer = layer.number,
                        title = articulation.title,
                        by = by,
                    }
                end
            end
        end
    end

    return proposals
end

-- Writes what guessFrom proposed. Separate so the caller can commit an undo point around it.
function export.apply(notation, proposals)
    notation = notation or {}
    for _, proposal in ipairs(proposals or {}) do
        notation = export.setChosen(notation, proposal.marking, proposal.layer, proposal.title)
    end
    return notation
end

--------------------------------------------------------------------------------
-- The rows the grid draws
--------------------------------------------------------------------------------

-- The markings in group order, with a heading before each group, and the Default row above
-- the lot of them.
--
-- Built off musicxml rather than kept here, so a marking added there turns up in the grid
-- without anything else being touched. Default is not in musicxml's groups and is put here
-- instead: it is not a marking somebody writes in a score, it is the row that says what the
-- layers go to when nothing is written, so it belongs above the groups rather than in one.
function export.rows()
    local out = {
        { name = export.DEFAULT, default = true },
    }
    -- No guard against a group with nothing in it. A heading with no rows under it is a
    -- group somebody added and forgot to fill, and skipping it quietly is how that stays
    -- unnoticed -- the suite asks every group for its markings instead, so the mistake comes
    -- out there rather than as a gap in the grid.
    for _, group in ipairs(musicxml.groups) do
        out[#out + 1] = { heading = true, key = group.key, label = group.label,
                          scope = group.scope }
        for _, art in ipairs(musicxml.inGroup(group.key)) do
            out[#out + 1] = {
                name  = art.name,
                group = group.key,
                scope = musicxml.scopeOf(art.name),
                alias = art.alias,
            }
        end
    end
    return out
end

return export
