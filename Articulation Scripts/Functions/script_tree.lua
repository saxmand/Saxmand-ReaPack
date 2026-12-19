-- @noindex
-- The script browser's folder view: Vendor, then Product, then the scripts.
--
-- Two of the browser's three view modes are built from this. The List mode walks it as a
-- Finder list, with folders that open and close; the Columns mode shows one level per
-- column, as Finder's column view does.
--
-- A script with a vendor but no product sits in the vendor's folder itself, beside the
-- product folders rather than inside one -- which is what Finder does with a file next to
-- a folder, and what was asked for.
--
-- WORTH KNOWING BEFORE READING THE REST: of the 196 scripts on the machine this was
-- written against, 33 have a vendor and 32 a product. So for now this view puts most of
-- a library in one bucket. That is not a fault in the grouping, it is what the scripts
-- say about themselves, and the browser's batch editor is how it gets better.

local export = {}

-- The folder a script with no vendor goes in. Named rather than left blank so it reads as
-- a place rather than as an error, and sorted last wherever folders are listed.
export.noVendor = "(No vendor)"

local function trimmed(value)
    if type(value) ~= "string" then return "" end
    return (value:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function nameOf(script)
    return script.name or script.mapName or ""
end

-- Folders before files, then by name, with the no-vendor folder last. The same order
-- Finder shows, which is the point of the whole view.
local function byName(a, b)
    return a:lower() < b:lower()
end

-- The tree. `scripts` is the list the browser is showing, in any order.
--
--   { vendors = { { name, products = { { name, scripts = {...} } }, scripts = {...} } } }
--
-- `scripts` on a vendor are the ones with no product of their own. Every script in the
-- input appears exactly once.
function export.build(scripts)
    local byVendor, vendorOrder = {}, {}

    for _, script in ipairs(scripts or {}) do
        local settings = script.instrumentSettings or {}
        local vendor = trimmed(settings.Vendor)
        if vendor == "" then vendor = export.noVendor end
        local product = trimmed(settings.Product)

        local entry = byVendor[vendor]
        if not entry then
            entry = { name = vendor, products = {}, scripts = {}, byProduct = {}, productOrder = {} }
            byVendor[vendor] = entry
            vendorOrder[#vendorOrder + 1] = vendor
        end

        if product == "" then
            entry.scripts[#entry.scripts + 1] = script
        else
            local folder = entry.byProduct[product]
            if not folder then
                folder = { name = product, scripts = {} }
                entry.byProduct[product] = folder
                entry.productOrder[#entry.productOrder + 1] = product
            end
            folder.scripts[#folder.scripts + 1] = script
        end
    end

    table.sort(vendorOrder, function(a, b)
        -- the scripts that say nothing about themselves go last, not among the Vs
        if a == export.noVendor then return false end
        if b == export.noVendor then return true end
        return byName(a, b)
    end)

    local vendors = {}
    for _, vendor in ipairs(vendorOrder) do
        local entry = byVendor[vendor]
        table.sort(entry.productOrder, byName)
        for _, product in ipairs(entry.productOrder) do
            local folder = entry.byProduct[product]
            table.sort(folder.scripts, function(a, b) return byName(nameOf(a), nameOf(b)) end)
            entry.products[#entry.products + 1] = folder
        end
        table.sort(entry.scripts, function(a, b) return byName(nameOf(a), nameOf(b)) end)
        entry.byProduct, entry.productOrder = nil, nil
        vendors[#vendors + 1] = entry
    end

    return { vendors = vendors }
end

-- Which folders a script sits in, named the way the tree names them.
--
-- The one place that answers it, so that showing a script in the List view and showing
-- the same script in the Columns view agree about where it lives.
function export.locate(script)
    local settings = (script or {}).instrumentSettings or {}
    local vendor = trimmed(settings.Vendor)
    if vendor == "" then vendor = export.noVendor end
    local product = trimmed(settings.Product)
    if product == "" then product = nil end
    return vendor, product
end

--------------------------------------------------------------------------------
-- The List mode
--------------------------------------------------------------------------------

-- A folder's id, which is what the open/closed state is keyed by. Two vendors cannot
-- share a name, and a product only has to be unique within its vendor.
function export.vendorId(vendor) return "v:" .. vendor end
function export.productId(vendor, product) return "p:" .. vendor .. "/" .. product end

-- Whether a folder counts as open. Everything starts open, which is what was asked for, so
-- the state records what has been CLOSED rather than what has been opened: a new vendor
-- appearing in the list is then open like the rest of them without anything having to
-- notice it arrived.
function export.isOpen(closed, id)
    return (closed or {})[id] ~= true
end

-- The rows to draw, in order, with the closed folders' contents left out.
--
-- Each row is { kind = "vendor" | "product" | "script", id, name, depth, script, parent }.
-- `parent` is the id of the folder it sits in, which is what the left arrow key walks to.
function export.rows(tree, closed)
    local out = {}
    for _, vendor in ipairs((tree or {}).vendors or {}) do
        local vendorId = export.vendorId(vendor.name)
        local vendorOpen = export.isOpen(closed, vendorId)
        out[#out + 1] = {
            kind = "vendor", id = vendorId, name = vendor.name, depth = 0,
            open = vendorOpen, count = export.countIn(vendor),
        }
        if vendorOpen then
            for _, product in ipairs(vendor.products) do
                local productId = export.productId(vendor.name, product.name)
                local productOpen = export.isOpen(closed, productId)
                out[#out + 1] = {
                    kind = "product", id = productId, name = product.name, depth = 1,
                    open = productOpen, parent = vendorId, count = #product.scripts,
                }
                if productOpen then
                    for _, script in ipairs(product.scripts) do
                        out[#out + 1] = {
                            kind = "script", id = "s:" .. tostring(script.index),
                            name = script.name or script.mapName or "", depth = 2,
                            script = script, parent = productId,
                        }
                    end
                end
            end
            -- A script with no product of its own sits in the vendor's folder, after the
            -- product folders, the way a file sits after the folders beside it.
            for _, script in ipairs(vendor.scripts) do
                out[#out + 1] = {
                    kind = "script", id = "s:" .. tostring(script.index),
                    name = script.name or script.mapName or "", depth = 1,
                    script = script, parent = vendorId,
                }
            end
        end
    end
    return out
end

-- How many scripts are under a vendor, products and loose ones together.
function export.countIn(vendor)
    local count = #(vendor.scripts or {})
    for _, product in ipairs(vendor.products or {}) do
        count = count + #product.scripts
    end
    return count
end

-- Every folder id in the tree, so that "open all" and "close all" have something to act
-- on. `which` is "vendor", "product", or nothing for both.
function export.folderIds(tree, which)
    local out = {}
    for _, vendor in ipairs((tree or {}).vendors or {}) do
        if which ~= "product" then out[#out + 1] = export.vendorId(vendor.name) end
        if which ~= "vendor" then
            for _, product in ipairs(vendor.products) do
                out[#out + 1] = export.productId(vendor.name, product.name)
            end
        end
    end
    return out
end

-- Whether every one of those folders is open, and whether any is. What the two toggle
-- buttons need in order to say which way they will go.
function export.openState(tree, closed, which)
    local all, any = true, false
    for _, id in ipairs(export.folderIds(tree, which)) do
        if export.isOpen(closed, id) then any = true else all = false end
    end
    return all, any
end

-- Opens or closes all of them at once.
function export.setAll(closed, tree, which, open)
    closed = closed or {}
    for _, id in ipairs(export.folderIds(tree, which)) do
        closed[id] = (not open) or nil
    end
    return closed
end

--------------------------------------------------------------------------------
-- Moving about with the arrow keys
--------------------------------------------------------------------------------

local function indexOfRow(rows, id)
    for i, row in ipairs(rows) do
        if row.id == id then return i end
    end
    return nil
end

-- What an arrow key does, as Finder's list view does it.
--
--   down   the next row that is showing
--   up     the one before
--   right  a closed folder opens; an open one steps into its first child; a script does
--          nothing, there being nothing to its right
--   left   an open folder closes; anything else steps out to the folder it sits in
--
-- Answers the id to be on and the new closed-state. Both are answered even when only one
-- of them changed, so the caller has one thing to do with the result.
function export.arrow(rows, currentId, key, closed, tree)
    closed = closed or {}
    if #rows == 0 then return currentId, closed end

    local at = currentId and indexOfRow(rows, currentId)
    if not at then
        -- Nothing is on, or what was on is no longer showing: either arrow starts at an
        -- end of the list rather than doing nothing.
        if key == "down" then return rows[1].id, closed end
        if key == "up" then return rows[#rows].id, closed end
        return currentId, closed
    end
    local row = rows[at]

    if key == "down" then
        return rows[math.min(at + 1, #rows)].id, closed
    elseif key == "up" then
        return rows[math.max(at - 1, 1)].id, closed
    elseif key == "right" then
        if row.kind == "script" then return currentId, closed end
        if not row.open then
            closed[row.id] = nil
            return currentId, closed
        end
        -- Already open: step into it, if there is anything in it to step into.
        local next = rows[at + 1]
        if next and next.parent == row.id then return next.id, closed end
        return currentId, closed
    elseif key == "left" then
        if row.kind ~= "script" and row.open then
            closed[row.id] = true
            return currentId, closed
        end
        if row.parent then return row.parent, closed end
        return currentId, closed
    end
    return currentId, closed
end

--------------------------------------------------------------------------------
-- The Columns mode
--------------------------------------------------------------------------------

-- The three columns: the vendors, then what is in the chosen vendor, then what is in the
-- chosen product.
--
-- The middle column holds the chosen vendor's product folders AND the scripts it has that
-- are in no product, which is the same thing the List mode shows under a vendor. The third
-- holds the chosen product's scripts, and is empty when what is chosen in the middle is a
-- script rather than a folder -- a file has no column to its right.
function export.columns(tree, chosenVendor, chosenProduct)
    local vendors, middle, right = {}, {}, {}

    local vendorEntry
    for _, vendor in ipairs((tree or {}).vendors or {}) do
        vendors[#vendors + 1] = { name = vendor.name, count = export.countIn(vendor) }
        if vendor.name == chosenVendor then vendorEntry = vendor end
    end

    if vendorEntry then
        for _, product in ipairs(vendorEntry.products) do
            middle[#middle + 1] = { kind = "product", name = product.name, count = #product.scripts }
            if product.name == chosenProduct then
                for _, script in ipairs(product.scripts) do
                    right[#right + 1] = { kind = "script", name = nameOf(script), script = script }
                end
            end
        end
        for _, script in ipairs(vendorEntry.scripts) do
            middle[#middle + 1] = { kind = "script", name = nameOf(script), script = script }
        end
    end

    return vendors, middle, right
end

-- Moving about the columns with the arrow keys, as Finder does it.
--
--   up / down     move within the column you are in
--   right         step into the column to the right, if there is anything in it
--   left          step back to the column on the left
--
-- A position is { column = 1, 2 or 3, index = which row of it }. The caller turns that
-- into what is chosen: a vendor in the first column, a product or a script in the second,
-- a script in the third.
--
-- `home` says which row each column is currently pointing at, so that stepping left goes
-- back to the vendor you came out of rather than to the top of the list.
--
-- Stepping right onto a column that is empty does nothing, which is what a folder with
-- nothing in it does in Finder. Stepping right from the second column onto a script has
-- nowhere to go either, since a script has no column of its own.
function export.columnMove(sizes, pos, key, home)
    pos = pos or { column = 1, index = 1 }
    local column = math.max(1, math.min(pos.column or 1, 3))
    local index = pos.index or 1
    local count = sizes[column] or 0

    if key == "down" then
        if count == 0 then return pos end
        return { column = column, index = math.min(index + 1, count) }
    elseif key == "up" then
        if count == 0 then return pos end
        return { column = column, index = math.max(index - 1, 1) }
    elseif key == "right" then
        if column >= 3 then return pos end
        local next = sizes[column + 1] or 0
        if next == 0 then return pos end
        -- Onto the row that column is already pointing at, the same way left goes back
        -- to one: stepping out of a product and back in should return to that product,
        -- not to the first one in the folder.
        local into = (home and home[column + 1]) or 1
        return { column = column + 1, index = math.max(1, math.min(into, next)) }
    elseif key == "left" then
        if column <= 1 then return pos end
        -- Back to the row that column is already pointing at -- the vendor you came out
        -- of, not the first one in the list. `home` says which that is; without it,
        -- stepping out of a product landed on whichever vendor happened to share the
        -- row number you were standing on.
        local back = (home and home[column - 1]) or 1
        return { column = column - 1, index = math.max(1, math.min(back, sizes[column - 1] or 1)) }
    end
    return pos
end

return export
