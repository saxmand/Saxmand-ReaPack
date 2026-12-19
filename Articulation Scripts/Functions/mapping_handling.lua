-- @noindex
-- The table's columns: their order, their headings, their widths, and whether lanes apply.
--
-- All of it now comes from features.lua, which describes each column once. This file is
-- what the rest of the Creator already calls, so it keeps the same functions and answers
-- exactly what it answered before -- proved column by column in features_test.lua against
-- a copy of the version this replaced.

local features = require("features")

local export = {}

function export.columnsToNotUseLanes()
    local notLanes = {}
    for _, entry in ipairs(features.list) do
        if not entry.lanes then
            notLanes[entry.key or entry.family] = true
        end
    end
    return notLanes
end

function export.getNoteNumber(str)
    return features.numberIn(str, "Note")
end

function export.getCCNumber(str)
    return features.numberIn(str, "CC")
end

-- What a column's heading shows.
--
-- A Note or CC column can be given a name of its own, kept in columnNames and written
-- into the map, because "CC11" says which controller the value goes out on and nothing
-- about what it is for in this instrument. The name given is what shows; the registry's
-- own label is what shows when there is none, and is still what the column is called
-- everywhere else.
--
-- columnNames is read as a global, which is how the rest of the map reaches this file.
function export.getVisualColumnName(column_name)
    local custom = columnNames and columnNames[column_name]
    if type(custom) == "string" and custom:match("%S") then
        return custom
    end
    return features.label(column_name)
end

-- What a Note column shows beside its note.
--
-- Velocity is shown unless a map says otherwise, because every map written before this
-- existed showed it. The box for holding the note is shown only when a map asks for it:
-- most instruments never hold a keyswitch, and a column of boxes nobody uses is noise.
--
-- Read as "not false" and "is true" for exactly that reason -- the two have opposite
-- defaults, and a map with nothing stored has to get each of them right.
function export.columnShowsVelocity(column_name)
    local options = columnOptions and columnOptions[column_name]
    return not (options and options.velocity == false)
end

function export.columnShowsHeld(column_name)
    local options = columnOptions and columnOptions[column_name]
    return (options and options.held) == true
end

-- The name a column would go back to if its own name were taken away.
function export.getDefaultColumnName(column_name)
    return features.label(column_name)
end

function export.createTableOrderFromUsedMappings(mapping)
    return features.order(mapping)
end

function export.createMappingsFromTable(tableInfo)
    local mappings = {}
    for _, t in ipairs(tableInfo) do
        for _, v in ipairs(export.createTableOrderFromUsedMappings(t)) do
            mappings[v] = true
        end
    end
    return mappings
end

-- Widths, and the total for the columns currently on show.
--
-- The returned table is indexed by column name, with the two numbered families under
-- their family name -- tableSizes.Note and tableSizes.CC -- because that is how the rest
-- of the Creator reads it.
--
-- longestValues is { ColumnName = { "value", ... } } for the columns that size themselves
-- to what they hold, and longestPadding is what a field puts around its text. Leaving them
-- out gives every column the width it had before.
-- colorSwatch says whether articulation colours are switched on, which is the one thing
-- outside this file that changes a column's width rather than its contents: Title grows
-- by a colour box. Left out, nothing grows, which is what every caller written before
-- the colours existed expects.
-- columnNamesIn is the map's own names for its Note and CC columns. A column named by
-- hand has to be wide enough to show that name: the registry sizes CC columns to fit
-- "CC127" and a column called "Expression" does not fit in that.
-- groupSwatch comes last rather than beside colorSwatch, which is where it belongs: the
-- arguments are positional and every caller passes columnNamesIn in the seventh place.
function export.getTableSizes(fontSize, tableSizeTitle, tableSizeGroup, longestValues, longestPadding, colorSwatch, columnNamesIn, groupSwatch)
    local function measure(text)
        return (reaper.ImGui_CalcTextSize(ctx, text, 0, 0))
    end
    local function scale(n)
        return math.ceil(fontSize / 100 * n)
    end
    local settings = { tableSizeTitle = tableSizeTitle, tableSizeGroup = tableSizeGroup,
                       longestValues = longestValues, longestPadding = longestPadding,
                       colorSwatch = colorSwatch, groupSwatch = groupSwatch }

    local tableSizes = {}
    for _, entry in ipairs(features.list) do
        if entry.family then
            tableSizes[entry.family] = features.widthOf(entry.family .. "1", measure, scale, settings)
        else
            tableSizes[entry.key] = features.widthOf(entry.key, measure, scale, settings)
        end
    end
    for name in pairs(features.furniture) do
        tableSizes[name] = features.widthOf(name, measure, scale, settings)
    end
    tableSizes.Others = features.widthOf("\0unknown", measure, scale, settings)


    -- How much room the table is given.
    --
    -- A renamed column is the one case where a column is wider than the registry says.
    -- tableSizes is no use for that -- it is keyed by family, so every CC column shares
    -- one entry and widening it would widen them all -- but the table sizes each column
    -- to its widest item, and a heading is an item, so a long name widens its own
    -- column by itself. All that is needed here is to ask for the room, or the table
    -- comes up too narrow and scrolls.
    local tableWidth = 0
    for _, mappingName in ipairs(mappingType) do
        local width = features.widthOf(mappingName, measure, scale, settings)
        local given = (columnNamesIn or {})[mappingName]
        if type(given) == "string" and given:match("%S") and features.renameable(mappingName) then
            local needed = measure(given) + (longestPadding or 0)
            if needed > width then width = needed end
        end
        tableWidth = tableWidth + width
    end
    return tableWidth, tableSizes
end

function export.getMainLaneRow(tableInfo, columnName, row)
    local columnsToNotUseLanes = export.columnsToNotUseLanes()
    if tableInfo[row] and tableInfo[row].isLane and columnsToNotUseLanes and columnsToNotUseLanes[columnName] then
        for r = row, 1, -1 do
            if not tableInfo[r].isLane then
                return r
            end
        end
    end
    return nil
end

return export
