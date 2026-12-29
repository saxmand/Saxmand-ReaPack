-- @noindex

local export = {}


-- pairs() in a fixed, number-aware order.
--
-- Converting a map from an old creator version numbers the keyswitch columns in the order
-- they are first seen, and pairs() does not see them in the same order twice. The same old
-- map could therefore open with its keyswitches the other way round -- and, because a
-- note's velocity kept the number it had in the file while the note itself was renumbered,
-- with a velocity attached to the wrong note. Measured on a real 0.2 map: four of eight
-- imports came out one way and four the other.
--
-- A name ending in a number sorts by that number, so NoteM2 comes before NoteM10.
function export.orderedPairs(t)
    local keys = {}
    for k in pairs(t or {}) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b)
        local ta, tb = type(a), type(b)
        if ta ~= tb then return ta == "number" end
        if ta == "number" then return a < b end
        local prefixA, numberA = tostring(a):match("^(.-)(%d+)$")
        local prefixB, numberB = tostring(b):match("^(.-)(%d+)$")
        if prefixA and prefixB and prefixA == prefixB then
            return tonumber(numberA) < tonumber(numberB)
        end
        return tostring(a) < tostring(b)
    end)
    local i = 0
    return function()
        i = i + 1
        local k = keys[i]
        if k ~= nil then return k, t[k] end
    end
end

function export.path_is_directory(path)
    local ok = reaper.EnumerateFiles(path, 0)
    if ok then return true end

    ok = reaper.EnumerateSubdirectories(path, 0)
    if ok then return true end

    return false
end

function export.readFileLines(path, remove)
    local lines = {}

    local f = io.open(path, "r")
    if not f then
        return nil, "Could not open file: " .. path
    end

    for line in f:lines() do
        lines[#lines+1] = line:gsub(remove and remove or "", "")
    end

    f:close()
    return lines
end

function export.readFileForJsonLine(filePath)
    local file = io.open(filePath)
    if not file or export.path_is_directory(filePath) then
        return false
    end
    local jsonString = nil
    for line in file:lines() do
        if line:match "//json:" then
            jsonString = line:gsub("//json:", "") 
            break
        end
    end 
    file:close()
    return jsonString
end

function export.get_last_path_component(path)
    if not path or path == "" then return nil end

    -- normalize Windows backslashes to forward slashes
    path = path:gsub("\\", "/")

    -- remove trailing slash(es)
    path = path:gsub("/+$", "")

    -- extract everything after last slash
    local last = path:match("([^/]+)$")

    return last
end

local function common_prefix(strings)
    local prefix = strings[1]
    for i = 2, #strings do
        local s = strings[i]
        local j = 1
        local max = math.min(#prefix, #s)
        while j <= max and prefix:sub(j,j) == s:sub(j,j) do
            j = j + 1
        end
        prefix = prefix:sub(1, j-1)
        if prefix == "" then break end
    end
    return prefix
end

local function common_suffix(strings)
    local suffix = strings[1]
    for i = 2, #strings do
        local s = strings[i]
        local j = 0
        local max = math.min(#suffix, #s)
        while j < max and
              suffix:sub(-j-1, -j-1) == s:sub(-j-1, -j-1) do
            j = j + 1
        end
        suffix = suffix:sub(-j)
        if suffix == "" then break end
    end
    return suffix
end

function export.strip_common_parts(strings)
    if #strings < 2 then return strings end

    local prefix = common_prefix(strings)
    local suffix = common_suffix(strings)

    local out = {}

    for i, s in ipairs(strings) do
        local start = #prefix + 1
        local finish = #s - #suffix
        out[i] = s:sub(start, finish)
    end

    return out, prefix, suffix
end



function export.importJsonString(jsonString)
    if jsonString and jsonString ~= "" then 
        local luaTable, error = json.decodeFromJson(jsonString)
        if not luaTable then 
            reaper.ShowConsoleMsg("json parsing error: " .. error .. "\njsonString:\n" .. jsonString .. "\n")
        else
            creatorVersion = luaTable.creatorVersion

            --reaper.ShowConsoleMsg(tostring(creatorVersion) .. "\n")
            -- backward compatibale from 0.9.3
            if not creatorVersion then 
                creatorVersion = luaTable.articulationMapCreatorVersion and tonumber(luaTable.articulationMapCreatorVersion) or 0
            end

            creatorVersion = tonumber(creatorVersion)
            --reaper.ShowConsoleMsg(creatorVersion .. "\n")
            mapName = luaTable.mapName
            if mapName then 
                if creatorVersion < 0.4 then
                    mapping = {}
                    mapping.NoteM = {}
                    mapping.NoteH = {}
                    mapping.CC = {}
                end
                if creatorVersion > 0 and creatorVersion < 0.2 then 
                    modifierSettings = luaTable.modifierSettings or defaultModifierSettings
                    --mappingType = luaTable.mappingType or {}
                    --mapping.CC = luaTable.mapping.CC or {}
                    --mapping.NoteH = luaTable.mapping.NoteH or {}
                    --mapping.NoteM = luaTable.mapping.NoteM or {}
                    --mapping.Velocity = luaTable.mapping.Velocity or false
                    --mapping.Channel = luaTable.mapping.Channel or false
                    --mapping.Delay = luaTable.mapping.Delay or false
                    --aaa = luaTable.tableInfo.NoteM2
                    local noteCount = 0
                    --reaper.ShowConsoleMsg(creatorVersion .. "\n")
                    for key, value in export.orderedPairs(luaTable.tableInfo) do
                        
                        --reaper.ShowConsoleMsg(key .. "\n")
                        --
                        if key:match("Note") ~= nil then
                            if key:match("NoteM") ~= nil and key:match("Velocity") == nil then
                                local anyValues = false
                                for k, v in pairs(value) do
                                    if v and v ~= "" then 
                                        anyValues = true
                                        break
                                    end
                                end 
                                if not anyValues then
                                    luaTable.tableInfo[key] = nil
                                else
                                    noteCount = noteCount + 1
                                    mapping["Note" .. noteCount] = true
                                end
                            elseif key:match("NoteH") ~= nil and key:match("Velocity") == nil  then
                                local anyValues = false
                                for k, v in pairs(value) do
                                    if v and v ~= "" then 
                                        anyValues = true
                                        break
                                    end
                                end 
                                if not anyValues then
                                    luaTable.tableInfo[key] = nil
                                else
                                    noteCount = noteCount + 1
                                    mapping["Note" .. noteCount] = true
                                end
                            end
                        elseif key:match("CC") ~= nil then
                            local anyValues = false
                            for k, v in pairs(value) do
                                if v and v ~= "" then 
                                    anyValues = true
                                    break
                                end
                            end 
                            if not anyValues then
                                luaTable.tableInfo[key] = nil
                            else
                                mapping[key] = true
                            end
                        else
                            local anyValues = false
                            for k, v in pairs(value) do
                                if v and v ~= "" then 
                                    anyValues = true
                                    break
                                end
                            end 
                            if anyValues then
                                if key:match("Velocity") ~= nil and key:match("FilterVelocity") == nil then mapping.Velocity = true end
                                if key:match("Channel") ~= nil then mapping.Channel = true end
                                if key:match("Subtitle") ~= nil then mapping.Group = true end
                                if key:match("KT") ~= nil then mapping.KeyboardTrigger = true end
                                if key:match("Notation") ~= nil then mapping.Notation = true end
                                if key:match("UI Text") ~= nil then mapping.UIText = true end
                                if key:match("Delay") ~= nil then mapping.Delay = true end
                                if key:match("Pitch") ~= nil then mapping.Pitch = true end
                                if key:match("Layer") ~= nil or key:match("Group") ~= nil then mapping.Layer = true end
                                if key:match("Position") ~= nil then mapping.Position = true end
                                if key:match("Transpose") ~= nil then mapping.Transpose = true end
                                if key:match("FilterVelocity") ~= nil then mapping.FilterVelocity = true end
                                if key:match("FilterSpeed") ~= nil then mapping.FilterSpeed = true end
                                if key:match("Interval") ~= nil then mapping.Interval = true end
                            end
                        end
                    end
                    
                    tableInfo = {} 
                    for key, value in pairs(luaTable.tableInfo) do                   
                        for k, v in pairs(value) do                    
                            if not tableInfo[k] then tableInfo[k] = {} end
                            tableInfo[k][key] = v 
                            if key == "Title" and tostring(v):match("!!Lane:") ~= nil then
                                tableInfo[k].isLane = true
                            end
                        end                    
                    end
                    
                    --tableInfo = luaTable.tableInfo
                elseif creatorVersion == 0.25 then 
                    tableInfo = luaTable.tableInfo
                    if luaTable.mapping then
                        mapping = luaTable.mapping
                    else
                        local usedNoteMapping = {}
                        for _, a in ipairs(tableInfo) do
                            for k, v in export.orderedPairs(a) do
                                if v and v ~= "" then 
                                    if k:match("NoteM") ~= nil and k:match("Velocity") == nil then
                                        if not usedNoteMapping[k] then 
                                            table.insert(mapping.NoteM, true)
                                            usedNoteMapping[k] = true
                                        end
                                    elseif k:match("NoteH") ~= nil and k:match("Velocity") == nil  then
                                        if not usedNoteMapping[k] then 
                                            table.insert(mapping.NoteH, true)
                                                usedNoteMapping[k] = true
                                            end 
                                    elseif k:match("CC") ~= nil then
                                        mapping.CC[key:gsub("CC", "")] = true
                                    else
                                        if k:match("KT") ~= nil then 
                                            mapping.KeyboardTrigger = true 
                                        else
                                            mapping[k] = true
                                        end
                                    end
                                end
                            end
                        end
                    end
                elseif creatorVersion == 0.2 then   
                    tableInfo = luaTable.tableInfo
                    if luaTable.mapping then
                        mapping = luaTable.mapping
                    end
                    --if mapping.NoteM or mapping.NoteH then
                        mapping.NoteM = nil
                        mapping.NoteH = nil
                        mapping.Note = {}
                        local usedNoteMapping = {}
                        local newTable = {}
                        for i, a in ipairs(tableInfo) do
                            if not newTable[i] then newTable[i] = {} end
                            -- In order, so NoteM1 becomes Note1 rather than whichever of
                            -- them pairs() happened to reach first.
                            for k, v in export.orderedPairs(a) do
                                if v and v ~= "" then
                                    if k:match("Note") ~= nil and k:match("Velocity") == nil and k:match("Held") == nil then
                                        if not usedNoteMapping[k] then 
                                            table.insert(mapping.Note, #mapping.Note + 1)
                                            usedNoteMapping[k] = #mapping.Note
                                        end 
                                        
                                        newTable[i]["Note" .. usedNoteMapping[k]] = v 
                                    elseif k:match("Note") ~= nil and k:match("Velocity") ~= nil then
                                        newTable[i][k:gsub("M", ""):gsub("M", "")] = v 
                                    elseif k:match("CC") ~= nil then
                                        local ccNumberClean = k:gsub("CC", "")
                                        if tonumber(ccNumberClean) and not mapping.CC[tonumber(ccNumberClean)]  then 
                                            mapping.CC[tonumber(ccNumberClean)] = true
                                        end
                                        newTable[i][k] = v
                                    else
                                        newTable[i][k] = v
                                        if k:match("KT") ~= nil then 
                                            mapping.KeyboardTrigger = true 
                                        else
                                            mapping[k] = true
                                        end
                                    end
                                end
                            end
                        end
                        tableInfo = newTable
                    --end
                elseif creatorVersion == 0.3 then   
                    tableInfo = luaTable.tableInfo
                    if luaTable.mapping then 
                        mapping = {}
                        for k, v in pairs(luaTable.mapping) do
                            if (k == "Note" or k == "CC") then
                                for i, v2 in ipairs(v) do
                                    mapping[k .. i] = true -- k .. i
                                end
                            else
                                mapping[k] = v
                            end
                        end 
                    end 
                elseif creatorVersion >= 0.4 then   
                    tableInfo = luaTable.tableInfo
                    if luaTable.mapping then
                        if creatorVersion < 1 then 
                            if luaTable.mapping.KeyboardTrigger then 
                                --luaTable.mapping.KeyboardTrigger = nil
                                luaTable.mapping.KT = true
                            end
                        end

                        mapping = luaTable.mapping
                    end
                else
                    --reaper.ShowConsoleMsg("Script not supported from version: " .. tostring(creatorVersion) .. "\n")
                    return false, ("Script not supported from version: " .. tostring(creatorVersion))
                end
                
                -- for backwards compatability
                for i, t in ipairs(tableInfo) do
                    if creatorVersion <= 0.4 then   
                        if t.Delay then
                            tableInfo[i].Delay = math.abs(t.Delay)
                        end
                    end
                    if t.Subtitle then 
                        tableInfo[i].Group = t.Subtitle
                        tableInfo[i].Subtitle = nil
                    end
                    if creatorVersion <= 0.6 then   
                        if t.KT and not tonumber(t.KT) then 
                            tableInfo[i].KT = t.KT:upper()
                        end
                    end
                end

                --#tableInfo = #tableInfo -- luaTable.tableInfo.Title and #luaTable.tableInfo.Title or 0
                instrumentSettings = luaTable.instrumentSettings and luaTable.instrumentSettings or {}
                -- Before the defaults are filled in. A map saved without "Recognize
                -- articulation triggers" written on had no slider for it, so it gets one
                -- after all the others rather than in the middle, where it would renumber
                -- every slider after it in the projects using the map. Filled in as on from
                -- the defaults, it would read as having had one. The generator settles the
                -- rest the first time the map is saved: see settleRecognizeSliderPlace.
                if instrumentSettings.recognizeSliderAtEnd == nil
                    and instrumentSettings.recognizeArticulationsKeyswitches ~= true then
                    instrumentSettings.recognizeSliderAtEnd = true
                end
                for k, v in pairs(default_settings.InstrumentSettings) do
                    if instrumentSettings[k] == nil then 
                        instrumentSettings[k] = v
                    end
                end
                -- Each layer's name, its colour, and which layers its articulations let
                -- through. All three are written into the script and none of them was read
                -- back: a map reopened in the Creator came up with its layers unnamed,
                -- uncoloured and with nothing arranged. Set as a global, which is how
                -- everything else here reaches the Creator.
                layerInfo = luaTable.layerInfo or {}
                -- What this map calls its Note and CC columns. Set as a global, the same
                -- way layerInfo is, which is how the rest of the Creator reaches it.
                columnNames = luaTable.columnNames or {}
                -- What each Note column shows. Nothing stored means the defaults, which
                -- are worked out where they are read rather than filled in here: a map
                -- written before this existed should behave as it always did.
                columnOptions = luaTable.columnOptions or {}

                -- A column that has been retired: its data comes out of the map here, at
                -- the one point every import goes through -- a file, the clipboard, the
                -- library, an importer. Nothing reads it any more, and a map that keeps
                -- being handed a key nobody reads is how a retired column lives forever.
                require("features").clearRetired(tableInfo, mapping)

                genTime = luaTable.genTime or nil
                return true, {genTime = genTime, tableInfo = tableInfo, mapping = mapping, instrumentSettings = instrumentSettings, mapName = mapName, creatorVersion = creatorVersion, layerInfo = layerInfo, columnNames = columnNames, columnOptions = columnOptions}
            end
        end
    end
end

-- What this system calls the thing that shows files, for saying so on a button.
--
-- "Open from Finder" on a Mac and "Open from Explorer" on Windows: naming the actual
-- thing is what makes a menu item read as an instruction rather than as jargon.
function export.fileManagerName()
    local osName = reaper.GetOS() or ""
    if osName:find("OSX") or osName:find("macOS") or osName:find("mac") then
        return "Finder"
    end
    if osName:find("Win") then return "Explorer" end
    return "the file browser"
end

-- Function to open a folder in Finder (macOS) or File Explorer (Windows)
function export.openFolderInExplorer(folderPath)
    -- Check the operating system
    local osName = reaper.GetOS()

    reaper.RecursiveCreateDirectory(folderPath, 0)
    -- Construct and execute the appropriate command based on the OS
    if osName:find("OS") then
        -- macOS
        local command = 'open "' .. folderPath .. '"'
        os.execute(command)
    elseif osName:find("Win") then
        -- Windows. Through ExecProcess rather than os.execute: os.execute goes by way of
        -- a shell, and on Windows that shell gets a console window which flashes up over
        -- REAPER. ExecProcess runs it hidden, so it wants a plain executable and its
        -- arguments with no shell syntax. -1 means do not wait for it.
        reaper.ExecProcess('explorer.exe "' .. folderPath:gsub("/", "\\") .. '"', -1)
    else
        reaper.ShowMessageBox("Unsupported OS: " .. osName, "Error", 0)
    end
end

-- Characters a file name cannot carry. The union of every platform's rules, not just this
-- one's, because a script written on macOS is shared and opened on Windows: "/" is the
-- only one macOS rejects (and REAPER turns it into ":" on save), while Windows also
-- refuses \ : * ? " < > | and will not keep a trailing dot or space.
--
-- Three reports on the forum are this one bug: a title holding ">>HELLO<<" (VSL's series
-- label), a name holding a double quote (cymbal sizes, 14"), and a bank called
-- "Amber Violin/Viola". Each produced a file name the OS refused, io.open then returned
-- nil, and the write crashed the Creator with no indication of what it disliked.
function export.safeFileName(name)
    name = tostring(name or "")
    name = name:gsub('[/\\:%*%?"<>|]', "-")
    name = name:gsub("%c", "")            -- control characters, newlines included
    name = name:gsub("^%s+", ""):gsub("[%s%.]+$", "")  -- Windows keeps neither
    if name == "" then name = "Articulation Script" end
    return name
end

-- A JSFX slider states its options as `<min,max,inc{one,two,three}>Label`, so a name
-- carrying a comma or a curly bracket ends the list early and the whole plugin fails to
-- parse. Only the text shown on the slider is changed; the articulation keeps its real
-- name everywhere else, including in the JSON the script is rebuilt from.
--
-- Angle brackets go too. REAPER ends the slider definition at the first ">", so a name
-- holding one truncates the whole line and the script will not compile -- measured, with
-- VSL's ">>HELLO<<" series label. They are removed rather than swapped for parentheses,
-- because ">>Dimension Strings<< Sustain" reads correctly with them gone and reads
-- backwards as "))Dimension Strings(( Sustain".
--
-- Only what is shown on the slider changes. Selection is by index, so two names that
-- collide after this still pick out different articulations.
function export.safeSliderText(name)
    name = tostring(name or "")
    name = name:gsub(",", ";")
    name = name:gsub("{", "("):gsub("}", ")")
    name = name:gsub("[<>]", "")
    name = name:gsub("%c", " ")
    return name
end

-- Safe inside a generated EEL2 string literal. The name is written into the script as
-- `match("<name>", ...)`, `#articulationLayer1 = "<name>"` and the right-click menu, so an
-- unescaped double quote closes the literal early and the script will not compile -- the
-- half of the `14"` crash that a safe file name does not cover.
--
-- Escaped, not replaced: EEL2 takes \" inside a string and yields one character, measured
-- with ysfx (a literal "Cymbal 20\"" reports strlen 10). So `Cymbal 20"` keeps its inch
-- mark everywhere except the file name, where Windows will not have it at all.
-- The backslash has to go first, or the ones added here would be escaped in turn.
function export.safeCodeText(name)
    name = tostring(name or "")
    name = name:gsub("\\", "\\\\")
    name = name:gsub('"', '\\"')
    name = name:gsub("%c", " ")
    return name
end

-- The same, for REAPER's gfx_showmenu format, where "|" separates entries and a leading
-- ">", "<", "#" or "!" opens a submenu, closes one, greys an entry out or ticks it. A name
-- carrying those does not fail to compile; it quietly rearranges the menu.
function export.safeMenuText(name)
    name = export.safeCodeText(name)
    name = name:gsub("|", "/")
    name = name:gsub("^[><#!]+", "")
    return name
end

-- Opens a URL or a file with whatever the system has registered for it.
--
-- Windows gets ExecProcess rather than os.execute for the same reason as above: a console
-- window flashing over REAPER. "start" is a cmd builtin rather than a program, so cmd runs
-- it -- hidden, and with the empty "" where start expects a window title, or start treats
-- a quoted URL as the title and opens nothing.
function export.openExternally(target)
    local osName = reaper.GetOS()
    if osName:find("Win") then
        reaper.ExecProcess('cmd.exe /C start "" "' .. target .. '"', -1)
    elseif osName:find("OS") then
        os.execute('open "' .. target .. '"')
    else
        os.execute('xdg-open "' .. target .. '"')
    end
end

-- A note's text, in the form REAPER stores it.
--
-- REAPER wraps the text in a quote character the text itself does not contain: a double
-- quote normally, a single quote when the name holds a double one, a backtick when it
-- holds both. Writing a double quote around a name that contains one makes REAPER
-- truncate at the inner quote, which is how an articulation called `Cymbal 20"` lost its
-- inch mark on the way onto the note.
--
-- A backtick never reaches here: the generator takes it out of the name, because REAPER
-- turns a typed backtick into a single quote and because it is the last wrapper left.
function export.noteText(channel, pitch, name)
    name = tostring(name or "")
    local quote = '"'
    if name:find('"', 1, true) then
        quote = name:find("'", 1, true) and "`" or "'"
    end
    return "NOTE " .. channel .. " " .. pitch .. " text " .. quote .. name .. quote
end

return export