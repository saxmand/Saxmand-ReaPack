-- @noindex
-- Selecting several scripts in the browser.
--
-- The conventions are the ones every file manager uses, so there is nothing to learn:
--
--   click              select just this one, and remember it as the anchor
--   cmd/ctrl + click   add this one, or take it out if it is already in
--   shift + click      select everything from the anchor to here
--   cmd + shift click  add everything from the anchor to here to what is already in
--
-- On a Mac the modifier is cmd and on Windows ctrl; the browser passes whichever it saw,
-- so this file calls it `toggle` and does not care which key it was.
--
-- The anchor is what shift measures from. A plain or toggling click moves it; a shift
-- click does not, so shift-clicking twice re-measures from the same place rather than
-- walking the selection down the list.

local export = {}

-- A fresh selection holding one thing.
function export.only(id)
    return { [id] = true }, id
end

function export.count(selected)
    local count = 0
    for _ in pairs(selected or {}) do count = count + 1 end
    return count
end

-- The selected ids in the order they appear in `order`, which is the order the browser
-- is showing them in.
function export.inOrder(selected, order)
    local out = {}
    for _, id in ipairs(order or {}) do
        if (selected or {})[id] then out[#out + 1] = id end
    end
    return out
end

local function indexOf(order, id)
    for i, each in ipairs(order or {}) do
        if each == id then return i end
    end
    return nil
end

-- What a click does. Answers the new selection and the new anchor.
--
-- `order` is the ids as shown, which is what makes a range mean what the eye expects: a
-- range is everything BETWEEN two rows on screen, so re-sorting the list changes what
-- shift selects, exactly as it does in a file manager.
function export.click(selected, anchor, id, order, mods)
    mods = mods or {}
    local shift, toggle = mods.shift == true, mods.toggle == true

    if shift and anchor ~= nil then
        local from, to = indexOf(order, anchor), indexOf(order, id)
        if from and to then
            if from > to then from, to = to, from end
            -- Without the toggling key a range replaces what was selected; with it, the
            -- range is added to it.
            local out = {}
            if toggle then
                for each in pairs(selected or {}) do out[each] = true end
            end
            for i = from, to do out[order[i]] = true end
            -- The anchor stays where it was, so shift-clicking again measures from the
            -- same row rather than from the last one clicked.
            return out, anchor
        end
        -- The anchor is no longer in the list -- it was deleted, or the search hid it --
        -- so there is no range to take, and this behaves as a plain click.
    end

    if toggle then
        local out = {}
        for each in pairs(selected or {}) do out[each] = true end
        if out[id] then
            out[id] = nil
            -- Taking the anchor out of the selection leaves it as the anchor: a range
            -- from it is still what the eye expects.
            return out, id
        end
        out[id] = true
        return out, id
    end

    return export.only(id)
end

-- The selection after the list has changed under it, keeping only what is still there.
--
-- A script can go because it was deleted, or because the search no longer matches it.
-- Either way a selection holding things that are not on screen is a selection the user
-- cannot see or undo.
function export.keepExisting(selected, order)
    local present, out = {}, {}
    for _, id in ipairs(order or {}) do present[id] = true end
    for id in pairs(selected or {}) do
        if present[id] then out[id] = true end
    end
    return out
end

return export
