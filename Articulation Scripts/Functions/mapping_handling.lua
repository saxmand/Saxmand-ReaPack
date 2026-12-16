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

function export.getVisualColumnName(column_name)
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
function export.getTableSizes(fontSize, tableSizeTitle, tableSizeGroup, longestValues, longestPadding)
    local function measure(text)
        return (reaper.ImGui_CalcTextSize(ctx, text, 0, 0))
    end
    local function scale(n)
        return math.ceil(fontSize / 100 * n)
    end
    local settings = { tableSizeTitle = tableSizeTitle, tableSizeGroup = tableSizeGroup,
                       longestValues = longestValues, longestPadding = longestPadding }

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

    local tableWidth = 0
    for _, mappingName in ipairs(mappingType) do
        tableWidth = tableWidth + features.widthOf(mappingName, measure, scale, settings)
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
