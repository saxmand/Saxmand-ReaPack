-- @noindex

local export = {}

local features = require("features")

local function minifyJSON(json)
    local out = {}
    local in_string = false
    local escape = false

    for i = 1, #json do
        local c = json:sub(i,i)

        if in_string then
            out[#out+1] = c
            if escape then
                escape = false
            elseif c == "\\" then
                escape = true
            elseif c == '"' then
                in_string = false
            end
        else
            if c == '"' then
                in_string = true
                out[#out+1] = c
            elseif not c:match("%s") then
                out[#out+1] = c
            end
        end
    end

    return table.concat(out)
end

function export.clearForKeyswitchInfo(tableInfo)
    local tmp = {}
    for i, art in ipairs(tableInfo) do
        art.keyswitchInfo = nil
    end
end

-- A string that changes when the map changes, and not otherwise.
--
-- Used to tell whether there is anything to lose before a map is replaced or the window
-- is closed, so that a map nobody has touched goes quietly.
--
-- Not export.get(): that stamps the time it was called, so two calls a second apart
-- differ while nothing about the map has. And not a plain encode either -- Lua makes no
-- promise about the order it walks a table in, so the same map could come out two ways
-- and read as changed. The keys are walked in order here.
--
-- modifierSettings is left out on purpose: which modifier a column is set to is how the
-- table is being edited, not what the map says, and a map does not become unsaved
-- because a drop-down was moved.
local function writeSorted(out, value)
    if type(value) == "table" then
        local keys = {}
        for key in pairs(value) do keys[#keys + 1] = key end
        table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
        out[#out + 1] = "{"
        for _, key in ipairs(keys) do
            out[#out + 1] = tostring(key)
            out[#out + 1] = "="
            writeSorted(out, value[key])
            out[#out + 1] = ","
        end
        out[#out + 1] = "}"
    else
        -- the type goes in as well as the value, so the number 1 and the text "1" are
        -- not the same map
        out[#out + 1] = type(value) .. ":" .. tostring(value)
    end
end

function export.signature(state)
    state = state or {}
    local out = {}
    writeSorted(out, {
        mapName = state.mapName,
        tableInfo = state.tableInfo,
        mapping = state.mapping,
        instrumentSettings = state.instrumentSettings,
        layerInfo = state.layerInfo,
        columnNames = state.columnNames,
        columnOptions = state.columnOptions,
    })
    return table.concat(out)
end

function export.get(importer)    
    --reaper.ShowConsoleMsg(os.time().."\n")
    local genTime = os.time()
    local allSettings = {
        creatorVersion = importer and importer.creatorVersion or articulationScriptCreatorVersionNumber,
        genTime = importer and importer.genTime or genTime,
        mapName = importer and importer.mapName or mapName,
        modifierSettings = importer and importer.modifierSettings or modifierSettings, -- maybe we omit this..
        tableInfo = importer and importer.tableInfo or tableInfo,
        mapping = importer and importer.mapping or mapping,
        instrumentSettings = importer and importer.instrumentSettings or instrumentSettings,
        layerInfo = importer and importer.layerInfo or layerInfo,
        -- What the map calls its Note and CC columns, where it calls them anything.
        columnNames = importer and importer.columnNames or columnNames,
        -- What each Note column shows: its velocity, and the box for holding the note.
        columnOptions = importer and importer.columnOptions or columnOptions,
    }
    features.clearRetired(allSettings.tableInfo, allSettings.mapping)
    --text = "//Exported from Articulation Map Creator version: " .. version
    return "//json:" .. minifyJSON(json.encodeToJson(allSettings))
end

function export.getSimple()
    local allSettings = {
        fromLibrary = true,
        creatorVersion = articulationScriptCreatorVersionNumber,
        genTime = os.time(),
        mapName = mapName,
        tableInfo = tableInfo,
        mapping = mapping,
        instrumentSettings = instrumentSettings,
        layerInfo = layerInfo,
        columnNames = columnNames,
        columnOptions = columnOptions,
    }
    features.clearRetired(allSettings.tableInfo, allSettings.mapping)
    --text = "//Exported from Articulation Map Creator version: " .. version
    return "//json:" .. minifyJSON(json.encodeToJson(allSettings))
end

return export
