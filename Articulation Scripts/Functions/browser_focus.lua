-- @noindex
-- Which text field the script browser's keyboard is in.
--
-- The browser has one search box and, when a script on this machine is selected, five
-- boxes in the preview for what the script says about itself. Three things depend on
-- knowing which of them the keyboard is in, or that it is in none of them:
--
--   the arrow keys   belong to the list of scripts, but a text box eats them to move its
--                    caret, so they are only the list's while no box has the keyboard
--   tab              steps to the next box, and shift-tab to the one before
--   typing a letter  with no box focused goes to the search box, as it does in Finder
--
-- ImGui moves between items with tab by itself, but only within one window, and these
-- boxes are in two: the search box is in the browser's own window and the five are in the
-- preview pane beside it. So the order is written down here instead.

local export = {}

export.search = "search"

-- The boxes, in the order tab walks them. The five from the preview are only there when
-- the preview is showing them, which it does for a script on this machine and not for one
-- in the database.
function export.fields(metadataFields)
    local out = { export.search }
    for _, name in ipairs(metadataFields or {}) do
        out[#out + 1] = "meta:" .. name
    end
    return out
end

-- The box after `current`, or the one before it when going backwards. Wraps at both ends,
-- the way tab does everywhere else.
--
-- With the keyboard in no box at all, tab goes to the first -- which is the search box,
-- and is what somebody pressing tab to start typing wants.
function export.step(order, current, backwards)
    if #order == 0 then return nil end
    local at
    for i, id in ipairs(order) do
        if id == current then at = i break end
    end
    if not at then return backwards and order[#order] or order[1] end
    if backwards then
        return order[at == 1 and #order or (at - 1)]
    end
    return order[at == #order and 1 or (at + 1)]
end

-- Whether a typed character should send the keyboard to the search box.
--
-- Anything printable does, which is what makes a browser feel like Finder: start typing
-- and you are searching. A character arriving while a box already has the keyboard is
-- that box's to deal with, and the modifiers are left alone -- cmd+S is not an S.
function export.typingStartsSearch(char, anyFieldActive, modifierHeld)
    if anyFieldActive or modifierHeld then return false end
    if type(char) ~= "number" then return false end
    -- Printable, and not the space bar: space is how a list is usually acted on rather
    -- than a thing to search for, and a search never starts with one anyway.
    return char > 32 and char < 127
end

--------------------------------------------------------------------------------
-- Which arrows belong to the list
--------------------------------------------------------------------------------

-- Up and down belong to the list even while the search box has the keyboard.
--
-- That is how a search box above a list behaves everywhere it exists: you type, then
-- arrow down into the results without reaching for the mouse. Left and right do not,
-- because in a text box they move the caret, and taking them away would stop you editing
-- what you had typed. They become the list's once the list has the keyboard, which
-- happens by clicking a row or by arrowing down into it.
--
-- A box in the preview is different: it is not above the list and arrowing out of it into
-- the list would be surprising, so while one of those is being edited the arrows are all
-- its own.
function export.listTakesArrow(key, activeField, listHasFocus)
    if activeField and activeField ~= export.search then return false end
    if key == "up" or key == "down" then return true end
    return listHasFocus == true
end

-- The next thing in a flat list, which is what the Table view needs.
--
-- Walking starts from whatever is selected rather than from the top, which is the bug
-- this replaced: the arrows moved from the beginning of the list each time and the
-- selection appeared to jump back.
function export.flatStep(order, current, backwards)
    if #order == 0 then return nil end
    local at
    for i, id in ipairs(order) do
        if id == current then at = i break end
    end
    if not at then
        -- Nothing selected, or what was selected is no longer in the list.
        return backwards and order[#order] or order[1]
    end
    if backwards then return order[math.max(at - 1, 1)] end
    return order[math.min(at + 1, #order)]
end

return export
