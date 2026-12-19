-- @noindex
-- Filling a whole column of keyboard triggers in at once, in the order the keys are laid
-- out on the keyboard rather than in the order they happen to be free.
--
-- unique_slots fills the GAPS in a column: each articulation that has no key takes the
-- first free one, which keeps what is already there and is the right answer for a map
-- somebody has been setting up by hand. This is the other thing: laying the whole column
-- out from scratch, so the keys read as a shape under the fingers.
--
-- TWO WAYS ROUND
--
-- Horizontally is the way the keys are written: 1 2 3 ... along the top row, then Q W E
-- along the next. Vertically is the way they sit under one finger: 1 Q A Z, then 2 W S X.
-- Which one is wanted depends on how the player thinks about the keyboard, so both are
-- offered and neither is a setting -- each is a thing to do, once.
--
-- A LINE EACH
--
-- Either way, a layer starts on a line of its own: a row of keys going across, a column
-- of keys going down. A layer running on from wherever the one before it stopped puts the
-- second layer in the middle of a row, which is neither readable nor reachable, and a
-- layer longer than one line is the only reason to run on at all.
--
-- FACES OF ONE SET SHARE
--
-- Layers joined by their names -- "Type:1" and "Type:2" -- are two faces of one thing and
-- are never on screen together, so they have no reason to take two blocks of keys: the
-- first articulation of each face is on the first key of the set's block, the second of
-- each on the second, and so on. That is why an item carries both the set it is in and the
-- face it is on. Working out which layers are joined is the caller's: this file is the
-- geometry and knows nothing about dynamic layers.

local export = {}

-- Lays the items out along the given lines of keys.
--
-- lines: lists of keys, each list one line, in the order the lines are filled.
-- items: the articulations in the order they appear in the table, each
--        { row = <table row>, set = <joined set>, layer = <the layer itself> }
--
-- Answers { [row] = key } for every item it could place. The keyboard has as many keys as
-- it has: the items past the last one are answered for with nothing.
local function place(lines, items)
    -- One list of keys, line after line, and where each line begins in it. A set that
    -- outgrows its line runs on into the next, which is why these are one list.
    local flat, lineStarts = {}, {}
    for _, line in ipairs(lines or {}) do
        lineStarts[#lineStarts + 1] = #flat + 1
        for _, key in ipairs(line) do flat[#flat + 1] = key end
    end

    -- Where the next set begins: the first line that starts at or after here. A set that
    -- ended exactly at the end of a line therefore leaves none of it unused.
    local function lineAt(at)
        for _, start in ipairs(lineStarts) do
            if start >= at then return start end
        end
        return nil
    end

    local given = {}
    local set, blockStart, blockEnd, placedOnFace = nil, 1, 0, nil

    for _, item in ipairs(items or {}) do
        if item.set ~= set then
            set = item.set
            blockStart = lineAt(blockEnd + 1) or (blockEnd + 1)
            blockEnd = blockStart - 1
            placedOnFace = {}
        end

        -- Where in the set's block this one sits: how many of its own face came before
        -- it. Two faces of one set therefore land on the same keys.
        local face = item.layer
        placedOnFace[face] = (placedOnFace[face] or 0) + 1
        local at = blockStart + placedOnFace[face] - 1

        if flat[at] then
            given[item.row] = flat[at]
            if at > blockEnd then blockEnd = at end
        end
    end

    return given
end

-- The lines the keys are written in: the top row across, then the one below it.
local function rowsAcross(keyboard)
    local lines = {}
    for _, row in ipairs(keyboard or {}) do
        local line = {}
        for _, key in ipairs(row) do line[#line + 1] = key end
        lines[#lines + 1] = line
    end
    return lines
end

-- The lines the keys sit in under one finger: 1 Q A Z, then 2 W S X.
--
-- The rows are not all the same length -- the bottom row of a keyboard is a key short --
-- so a column stops wherever the rows do rather than carrying a hole.
local function columnsDown(keyboard)
    keyboard = keyboard or {}
    local widest = 0
    for _, row in ipairs(keyboard) do
        if #row > widest then widest = #row end
    end
    local lines = {}
    for x = 1, widest do
        local line = {}
        for y = 1, #keyboard do
            if keyboard[y][x] then line[#line + 1] = keyboard[y][x] end
        end
        lines[#lines + 1] = line
    end
    return lines
end

function export.horizontal(keyboard, items)
    return place(rowsAcross(keyboard), items)
end

function export.vertical(keyboard, items)
    return place(columnsDown(keyboard), items)
end

-- Offered for the Creator's tooltips and for testing: how the lines come out.
export.rowsAcross = rowsAcross
export.columnsDown = columnsDown

return export
