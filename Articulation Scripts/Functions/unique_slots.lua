-- @noindex
-- One slot each: which button, or which key, an articulation sits on.
--
-- Two columns ask this same question. The Stream Deck index says which button of the
-- deck an articulation is on; the Keyboard Trigger says which key of the computer
-- keyboard plays it. In both, two articulations in one slot means only the first of them
-- can be reached -- hence the red ring the Creator draws round the later cell -- and in
-- both there is one exception, which is what this file is mostly about.
--
-- The two differ only in what a slot is called. A button is a number, counting up without
-- end; a key is one of the keys the keyboard layout actually has, in the order they are
-- laid out. That is the whole of what a spec says -- see export.numbers and export.keys.
--
-- WHEN SHARING IS FINE
--
-- Dynamic layers can make two articulations impossible to see at the same time, and two
-- things never on screen together can have the same button or the same key. The case that
-- matters is JOINED layers: a layer named "Type:1" and one named "Type:2" are two faces of
-- one thing, and whatever is on show, at most one of them is. So an articulation on Type:1
-- and one on Type:2 may share a slot, and the Creator should not call that a clash.
--
-- Two articulations on the SAME layer always clash, joined or not: a layer shows all of
-- its articulations at once, each on its own button and its own key.
--
-- WHAT THIS DOES NOT TRY TO DO
--
-- It does not work out every arrangement of hides that could keep two layers apart. Only
-- joined layers are read as exclusive, because that is the one case where the answer does
-- not depend on which articulation happens to be chosen somewhere above.

local export = {}

local dynamic_layers = require("dynamic_layers")

-- The Stream Deck's buttons: the counting numbers, which never run out.
export.numbers = { field = "SD" }

-- The keyboard's keys, in the order the layout lays them out. Unlike the numbers these do
-- run out, and a map can hold a key that this layout does not have -- someone else's
-- keyboard -- which still occupies a slot of its own but is never handed out.
function export.keys(order)
    return { field = "KT", order = order or {} }
end

local function specOf(spec)
    return spec or export.numbers
end

-- What a row holds, as something comparable: a whole number for a button, the key itself
-- for a key. Nothing when the cell is empty, which is what "no slot yet" means.
local function slotOf(row, spec)
    spec = specOf(spec)
    local value = row and row[spec.field]
    if spec.order then
        if type(value) ~= "string" or value:match("%S") == nil then return nil end
        return value
    end
    local number = tonumber(value)
    if not number or number < 1 then return nil end
    return math.floor(number)
end

-- The slots that may be handed out, in the order they are tried. For the numbers that is
-- 1, 2, 3 and on; for the keys it is the layout, and it ends.
local function candidates(spec)
    spec = specOf(spec)
    if spec.order then return spec.order end
    return nil
end

-- Which layer a row belongs to. A row with none is its own layer, numbered 1, which is
-- what the rest of the system takes an unnumbered row to mean.
local function layerOf(row)
    local layer = row and tonumber(row.Layer)
    return layer or 1
end

-- Whether two rows could ever be on screen together, and so need different buttons.
--
-- nameOf answers a layer's name, which is what says whether two layers are joined. Without
-- it nothing is joined and every pair clashes, which is the behaviour this had before
-- layers could be joined at all.
function export.mayShare(rowA, rowB, nameOf)
    local layerA, layerB = layerOf(rowA), layerOf(rowB)
    if layerA == layerB then return false end
    if not nameOf then return false end
    return dynamic_layers.joined(nameOf(layerA), nameOf(layerB)) == true
end

-- Every row that shares its index with an earlier row it cannot share with.
--
-- Answers a set keyed by row number, and how many there are. The set holds the LATER row
-- of each clashing pair: the earlier one keeps the number it has, which is what "look from
-- the top and go down" means.
function export.conflicts(tableInfo, nameOf, isArticulation, spec)
    local clashing, count = {}, 0
    local holders = {}
    for row = 1, #(tableInfo or {}) do
        local entry = tableInfo[row]
        if type(entry) == "table" and (not isArticulation or isArticulation(row)) then
            local index = slotOf(entry, spec)
            if index then
                for _, earlier in ipairs(holders[index] or {}) do
                    if not export.mayShare(tableInfo[earlier], entry, nameOf) then
                        if not clashing[row] then
                            clashing[row] = true
                            count = count + 1
                        end
                        break
                    end
                end
                holders[index] = holders[index] or {}
                table.insert(holders[index], row)
            end
        end
    end
    return clashing, count
end

-- The first slot that may be handed out, and the one after a given slot.
--
-- Without an order these are the counting numbers. With one they are positions in that
-- order, and both answer nothing once the order runs out -- a keyboard has as many keys
-- as it has.
local function firstCandidate(order)
    if not order then return 1 end
    return order[1]
end

local function nextAfter(value, order)
    if not order then return value + 1 end
    for i, candidate in ipairs(order) do
        if candidate == value then return order[i + 1] end
    end
    -- A key this layout does not have: there is nowhere in the order to go on from, so
    -- the search starts at the beginning instead of answering nothing.
    return order[1]
end

-- The rows this works on, in the order they appear.
local function rowsOf(tableInfo, isArticulation)
    local rows = {}
    for row = 1, #(tableInfo or {}) do
        local entry = tableInfo[row]
        if type(entry) == "table" and (not isArticulation or isArticulation(row)) then
            rows[#rows + 1] = row
        end
    end
    return rows
end

-- Whether `index` is free for `row`, given what the rows in `against` have been given.
local function freeFor(tableInfo, assigned, against, row, index, nameOf)
    for _, other in ipairs(against) do
        if other ~= row and assigned[other] == index
           and not export.mayShare(tableInfo[other], tableInfo[row], nameOf) then
            return false
        end
    end
    return true
end

-- Gives every clashing articulation the next free number, from the top down.
--
-- Answers a table of row -> new index for the rows that changed, so the caller can write
-- them and know whether anything happened at all. Rows with no index are left alone; that
-- is what fillMissing is for.
--
-- The trickle happens by itself. Each row is placed against the rows ABOVE it, which are
-- already settled, and never pushes one of them aside -- an articulation that was in the
-- clear does not move because of something below it. So when a clashing row takes the
-- next number, the row that was on that number meets the same test when its own turn
-- comes, and moves up in its turn: 1,1,2,3 settles to 1,2,3,4 one row at a time. An
-- earlier version pushed the occupant out of the way instead, which put three
-- articulations sharing one button into the order 1,3,2.
function export.resolve(tableInfo, nameOf, isArticulation, spec)
    local rows = rowsOf(tableInfo, isArticulation)
    local order = candidates(spec)
    local assigned = {}
    local changed = {}

    -- Only the rows above have been given a number at this point, so asking about all of
    -- them asks about exactly those: a row further down has nothing assigned yet and
    -- cannot be in the way. That is what keeps a settled row from being pushed aside by
    -- something below it, and so what makes the trickle run downwards.
    for _, row in ipairs(rows) do
        local index = slotOf(tableInfo[row], spec)
        assigned[row] = index
        if index then
            if not freeFor(tableInfo, assigned, rows, row, index, nameOf) then
                -- The next slot it can have, which is the first after the one it wanted
                -- that nothing it clashes with is already on.
                --
                -- "After" is the counting numbers for a button and the layout order for a
                -- key. A key the layout does not have starts from the beginning, since
                -- there is nowhere in the order to start from. The keys run out, and a row
                -- with nowhere left to go keeps what it has rather than losing it.
                local target = nextAfter(index, order)
                while target and not freeFor(tableInfo, assigned, rows, row, target, nameOf) do
                    target = nextAfter(target, order)
                end
                if target then
                    assigned[row] = target
                    changed[row] = target
                end
            end
        end
    end

    return changed
end

-- Gives a number to every articulation that has none, from the top down.
--
-- Each takes the lowest number no articulation it clashes with is using, so the gaps left
-- by a map that was numbered by hand are filled before anything new is added at the end.
-- Rows that already have a number keep it, clash or no clash.
function export.fillMissing(tableInfo, nameOf, isArticulation, spec)
    local rows = rowsOf(tableInfo, isArticulation)
    local order = candidates(spec)
    local assigned = {}
    for _, row in ipairs(rows) do
        assigned[row] = slotOf(tableInfo[row], spec)
    end

    local changed = {}
    for _, row in ipairs(rows) do
        if not assigned[row] then
            local index = firstCandidate(order)
            while index and not freeFor(tableInfo, assigned, rows, row, index, nameOf) do
                index = nextAfter(index, order)
            end
            -- The keys run out. A row there is left with none rather than given one that
            -- another articulation is already on.
            if index then
                assigned[row] = index
                changed[row] = index
            end
        end
    end
    return changed
end

-- How many articulations have no number yet.
function export.missingCount(tableInfo, isArticulation, spec)
    local count = 0
    for _, row in ipairs(rowsOf(tableInfo, isArticulation)) do
        if not slotOf(tableInfo[row], spec) then count = count + 1 end
    end
    return count
end

return export
