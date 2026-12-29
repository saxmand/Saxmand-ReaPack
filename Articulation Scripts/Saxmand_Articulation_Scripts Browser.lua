-- @noindex

local is_new_value, filename, sectionID, cmdID, mode, resolution, val, contextstr = reaper.get_action_context()

seperator = package.config:sub(1, 1) -- path separator: '/' on Unix, '\\' on Windows
scriptPath = debug.getinfo(1, 'S').source:match("@(.*[/\\])")
scriptPathSubfolder = scriptPath .. "Functions" .. seperator

local functionsFilePath = ""
local functionsFileExtension = ""
local devMode = scriptPath:match("jesperankarfeldt") ~= nil
if devMode then
    local devFilesPath = reaper.GetResourcePath() .. "/Scripts/Saxmand-ReaPack-Private/Articulation Scripts/Functions/"
    package.path = package.path .. ";" .. devFilesPath .. "?.lua"
else
    package.path = package.path .. ";" .. scriptPathSubfolder .. "?.dat"
end
package.path = package.path .. ";" .. scriptPathSubfolder .. "?.lua"
package.path = package.path .. ";" .. scriptPathSubfolder .. "Helpers" .. seperator .. "?.lua"

if not require("dependencies").main() then return end

local ctx = reaper.ImGui_CreateContext('Articulation_Script_Browser')
-- The icons are hung on the context, or ReaImGui lets go of them on a frame that
-- draws none -- which here is every frame the preview is showing the table.
require("articulation_icons").useContext(ctx)

local addMapToInstruments = require("add_script_to_instrument").addMapToInstruments
local modern_ui = require("modern_ui")

-- Load pathes
require("pathes")
-- load list of articulation scripts
local get_articulation_scripts = require("get_articulation_scripts").get_articulation_scripts
local articulation_scripts_list = get_articulation_scripts(articulationScriptsPath)
local file_handling = require("file_handling")
local mapping_handling = require("mapping_handling")
local midi_note_names = require("midi_note_names")
json = require("json")
local export = require("export")
require("imgui_colors")
local articulation_scripts_library = require("articulation_scripts_library")
local listOverviewSurface = require("list_overview")
local script_search = require("script_search")
local script_selection = require("script_selection")
local script_metadata = require("script_metadata")
local script_tree = require("script_tree")
local browser_focus = require("browser_focus")
local articulation_colors = require("articulation_colors")
-- Showing a map as one of its surfaces rather than as a table. The maps here are on no
-- track and most of them are not loaded at all, which is exactly what it is for.
local surface_preview = require("surface_preview")
local export = require("export")

track_depending_on_selection = require("track_depending_on_selection")
default_settings = require("default_settings")

appSettings = default_settings.getAppSettings()
saveAppSettings = default_settings.saveAppSettings



local columnsToNotUseLanes = mapping_handling.columnsToNotUseLanes()

-- Note numbers as the names the Creator shows, sharps only, which is what it uses too.
local allNoteValuesMap = midi_note_names.createAllMidiNotesArray()

local articulation_scripts_list_currentVersion = {}

-- The list above is out of date and has to be read off the disk again.
--
-- Declared up here, before anything that sets it, and not beside clearSearch where it
-- used to be: a local reaches forward from where it is written, not back, so
-- applyMetadataToSelection -- which is defined above that line -- was setting a global of
-- the same name that the loop never read. Writing a vendor onto fifty scripts changed the
-- files and left the browser showing what it had read when it opened, and closing and
-- reopening it was the only way to see the change. Deleting a script refreshed properly
-- the whole time, because that one is set from inside the loop.
local reloadLocalScript = true

local function date_string_to_seconds(str)
    local year, month, day, hour, min, sec = str:match("(%d+)%.(%d+)%.(%d+) (%d+):(%d+):(%d+)")
    if not year then return nil end
    return os.time({
        year  = tonumber(year),
        month = tonumber(month),
        day   = tonumber(day),
        hour  = tonumber(hour),
        min   = tonumber(min),
        sec   = tonumber(sec)
    })
end

function readLocalScripts()
    articulation_scripts_list_currentVersion = {}
    for i, script in ipairs(articulation_scripts_list) do
        local jsonString = file_handling.readFileForJsonLine(script.path)
        if jsonString then
            local foundJson, tbl = file_handling.importJsonString(jsonString)
            if foundJson then -- file_handling.importJsonString(jsonString) then
                --[[local s = {instrumentSettings = tbl.instrumentSettings}
                s.mapName = script.name
                s.path = script.path
                s.index = #articulation_scripts_list_currentVersion + 1
                s.json = "//json:" .. jsonString

                s.name = mapName or " "
                s.creator = s.instrumentSettings.Creator or " "
                s.vendor = s.instrumentSettings.Vendor or " "
                if s.mapName == "test 3 layers" then
                    reaper.ShowConsoleMsg(s.mapName)
                    aa = tbl
                end
                s.time = tbl.time or " "
                s.id = s.index]]
                tbl.path = script.path

                -- testing if performance is better not having tableInfo loaded
                tbl.tableInfo = nil

                if not tbl.genTime then
                    ret, _, _, modifiedTime = reaper.JS_File_Stat(script.path)
                    if ret then
                        tbl.genTime = date_string_to_seconds(modifiedTime)
                    end
                end


                tbl.index = #articulation_scripts_list_currentVersion + 1
                tbl.json = "//json:" .. jsonString

                tbl.name = script.name or "" --tbl.mapName or ""
                tbl.creator = tbl.instrumentSettings.Creator or ""
                tbl.vendor = tbl.instrumentSettings.Vendor or ""
                tbl.product = tbl.instrumentSettings.Product or ""
                tbl.time = tbl.genTime and tostring(tbl.genTime) or "0"
                table.insert(articulation_scripts_list_currentVersion, tbl)
            end
        end
    end
end

local database_path = scriptPath .. "articulation_scripts_library.txt"
local database_articulation_scripts = {}

local function readCloudDatabase()
    local lines = file_handling.readFileLines(database_path, "//json:")
    database_articulation_scripts = {}
    if lines then
        for _, line in ipairs(lines) do
            local foundJson, tbl = file_handling.importJsonString(line)
            if foundJson then
                tbl.index = #database_articulation_scripts + 1
                tbl.json = "//json:" .. line

                tbl.name = tbl.mapName or ""
                tbl.creator = tbl.instrumentSettings.Creator or ""
                tbl.vendor = tbl.instrumentSettings.Vendor or ""
                tbl.product = tbl.instrumentSettings.Product or ""
                tbl.time = tbl.genTime and tostring(tbl.genTime) or "0"
                table.insert(database_articulation_scripts, tbl)
            end
        end
    end
end

-- What is selected, and what shift measures a range from.
--
-- focusedScriptIndex is still here and still means one script: the last one clicked, and
-- the one the preview shows. selectedScripts is what the buttons act on, and holds that
-- one too.
selectedScripts = {}
selectionAnchor = nil

function redoFilter()
    focusedScriptIndex = nil
    searchForPatches = true
    patchesFound = nil
    focusedScript = nil
    selectedScripts = {}
    selectionAnchor = nil
end

-- The scripts selected, as the tables themselves, in the order the list is showing them.
function selectedScriptsInOrder()
    local out = {}
    for _, tbl in ipairs(patchesFound or {}) do
        if selectedScripts[tbl.index] then out[#out + 1] = tbl end
    end
    return out
end

function selectedCount()
    return script_selection.count(selectedScripts)
end

-- One cell of the preview, shown the way the Creator shows it.
--
-- The preview used to print whatever was stored, which for a keyswitch is a note number
-- and for an articulation's colour is the word "legato". These are the four places where
-- what is stored and what the Creator shows are not the same thing.
function previewCell(columnName, row, text, drawList)
    local entry = tableInfo[row]

    -- A keyswitch is stored as a number and shown as a note, with the velocity it is sent
    -- at beside it and an H when the note is held down rather than tapped.
    if mapping_handling.getNoteNumber(columnName) and tonumber(text) then
        reaper.ImGui_Text(ctx, allNoteValuesMap[tonumber(text)] or tostring(text))
        if mapping_handling.columnShowsVelocity(columnName) then
            reaper.ImGui_SameLine(ctx)
            local velocity = entry[columnName .. "Velocity"] or 127
            reaper.ImGui_TextColored(ctx, colorGrey, tostring(velocity))
        end
        if entry[columnName .. "Held"] then
            reaper.ImGui_SameLine(ctx)
            reaper.ImGui_TextColored(ctx, colorWhite, "H")
            setToolTipFunc("This note is held down for as long as the articulation lasts.")
        end
        return
    end

    -- The articulation's own colour, as the square the Creator draws before the name.
    if columnName == "Title" and articulation_colors.has(entry.Color) then
        local x, y = reaper.ImGui_GetCursorScreenPos(ctx)
        local height = reaper.ImGui_GetTextLineHeight(ctx)
        local side = math.max(4, math.floor(height * 0.3))
        reaper.ImGui_DrawList_AddRectFilled(drawList, x, y + 1, x + side, y + height - 1,
            articulation_colors.rgba(entry.Color, 1))
        reaper.ImGui_Dummy(ctx, side + 4, height)
        reaper.ImGui_SameLine(ctx)
        reaper.ImGui_Text(ctx, tostring(text or ""))
        setToolTipFunc("Colour: " .. tostring(entry.Color))
        return
    end

    -- A layer carries its own colour, and its name where it was given one.
    if columnName == "Layer" then
        local shown = tostring(text or "")
        local info = layerInfo and (layerInfo[text] or layerInfo[tostring(text)])
        if info and type(info.name) == "string" and info.name ~= "" then
            shown = info.name
        end
        local colour = tonumber(entry.LayerColor)
        if colour then
            reaper.ImGui_TextColored(ctx, (colour & 0xFFFFFF00) | 0xFF, shown)
        else
            reaper.ImGui_Text(ctx, shown)
        end
        return
    end

    reaper.ImGui_Text(ctx, text)
end

-- Writes what has been typed into the preview onto every selected script.
--
-- Only the five fields, and only by rewriting the one //json: line in each file: see
-- script_metadata.lua for why that is safe where regenerating the script would not be.
-- Nothing is written until this runs, so a half-typed vendor never reaches a file.
function applyMetadataToSelection()
    local chosen = selectedScriptsInOrder()
    if #chosen == 0 and focusedScript then chosen = { focusedScript } end
    local changes = pendingMetadata or {}
    if next(changes) == nil then return end

    local written, failed = 0, {}
    for _, script in ipairs(chosen) do
        local name = script.name or script.mapName or "?"
        local file = script.path and io.open(script.path, "r")
        if not file then
            failed[#failed + 1] = name
        else
            local text = file:read("a")
            file:close()
            local rebuilt, why, didChange = script_metadata.withFields(
                text, changes, json.decodeFromJson, json.encodeToJson)
            if not rebuilt then
                failed[#failed + 1] = name .. " (" .. tostring(why) .. ")"
            elseif didChange == false then
                -- already said exactly this; nothing to write
            else
                -- Written here rather than through export.writeFile: that answers false
                -- both when it could not write and when it replaced a file that was
                -- already there, which is every file this touches.
                local out, err = io.open(script.path, "w")
                if not out then
                    failed[#failed + 1] = name .. " (" .. tostring(err) .. ")"
                else
                    out:write(rebuilt)
                    out:close()
                    written = written + 1
                end
            end
        end
    end

    pendingMetadata = nil
    reloadLocalScript = true
    metadataWritten, metadataFailed = written, failed
    metadataReported = true
end

--------------------------------------------------------------------------------
-- The List and Columns views
--------------------------------------------------------------------------------

-- Which folders are shut. Everything starts open, so this records what has been closed
-- rather than what has been opened: a vendor appearing in the list for the first time is
-- then open like the rest without anything having to notice it arrived.
scriptFoldersClosed = {}
-- The row the arrow keys are on, which is not the same as what is selected: in Finder you
-- can walk onto a folder without that folder becoming your selection.
scriptFolderCursor = nil
-- What the Columns view is pointing at, and where its arrow keys are.
columnVendor, columnProduct = nil, nil
columnPos = nil

-- The tree for whatever the search has left, rebuilt each frame. Cheap enough: it is one
-- pass over a few hundred rows, and it is always right, which a cached one would not be
-- after an edit.
function currentScriptTree()
    return script_tree.build(patchesFound or {})
end

-- One script row, in the List view: its name, who made it, and when it was generated.
local function listScriptRow(row, order)
    local script = row.script
    reaper.ImGui_TableNextRow(ctx)
    reaper.ImGui_TableNextColumn(ctx)

    local selected = selectedScripts[script.index] == true or scriptFolderCursor == row.id
    browserTakeScroll(row.id)
    reaper.ImGui_Dummy(ctx, row.depth * 14, 1)
    reaper.ImGui_SameLine(ctx)
    if reaper.ImGui_Selectable(ctx, row.name .. "##list" .. row.id, selected,
                               reaper.ImGui_SelectableFlags_SpanAllColumns()) then
        pickScript(script.index, order)
        scriptFolderCursor = row.id
    end
    if reaper.ImGui_IsItemHovered(ctx) and isDoubleClick then
        activateFocusedScript()
    end
    -- The outline that used to be drawn round the row the arrows were on has gone: the
    -- row the arrows are on is now lit like any other selected row, folders included, so
    -- there is nothing left for a second marker to say.

    reaper.ImGui_TableNextColumn(ctx)
    reaper.ImGui_TextColored(ctx, colorGrey, (script.instrumentSettings or {}).Creator or "")
    reaper.ImGui_TableNextColumn(ctx)
    reaper.ImGui_TextColored(ctx, colorGrey, script.genTime and script.genTime ~= " "
        and os.date("%Y-%m-%d %H:%M", script.genTime) or "")
end

-- One folder row: a triangle, its name, and how many scripts are under it.
local function listFolderRow(row)
    reaper.ImGui_TableNextRow(ctx)
    reaper.ImGui_TableNextColumn(ctx)
    browserTakeScroll(row.id)
    reaper.ImGui_Dummy(ctx, row.depth * 14, 1)
    reaper.ImGui_SameLine(ctx)
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(),
        row.kind == "vendor" and colorWhite or colorAlmostWhite)
    -- A folder is selected like anything else, so it is lit while you are on it. Nothing
    -- is selected WITH it, though: a folder is not a script, so the preview beside it has
    -- nothing to show, which is the honest answer rather than leaving the last script up.
    if reaper.ImGui_Selectable(ctx, (row.open and "v  " or ">  ") .. row.name .. "##list" .. row.id,
                               scriptFolderCursor == row.id,
                               reaper.ImGui_SelectableFlags_SpanAllColumns()) then
        scriptFoldersClosed[row.id] = row.open and true or nil
        scriptFolderCursor = row.id
        browserFocusTheList()
        selectedScripts, selectionAnchor, focusedScriptIndex = {}, nil, nil
        pendingMetadata = nil
    end
    reaper.ImGui_PopStyleColor(ctx)
    reaper.ImGui_TableNextColumn(ctx)
    reaper.ImGui_TableNextColumn(ctx)
    reaper.ImGui_TextColored(ctx, colorGrey, row.count .. (row.count == 1 and " script" or " scripts"))
end

-- One button for the vendors and one for the products, each saying which way it will
-- go, since with some open and some shut there is no telling otherwise.
--
-- Drawn up on the row of view buttons rather than above the list they act on. They are
-- one line of two short buttons and that row has room to spare, while the list is what
-- the window is for: a line spent on two buttons is a line of scripts not shown.
function folderOpenButtons()
    local tree = currentScriptTree()
    for _, which in ipairs({ "vendor", "product" }) do
        if which ~= "vendor" then reaper.ImGui_SameLine(ctx) end
        local all = script_tree.openState(tree, scriptFoldersClosed, which)
        local label = (all and "Close all " or "Open all ") .. which .. "s"
        if reaper.ImGui_Button(ctx, label) then
            scriptFoldersClosed = script_tree.setAll(scriptFoldersClosed, tree, which, not all)
        end
        setToolTipFunc(all and ("Close every " .. which .. " folder.")
            or ("Open every " .. which .. " folder."))
    end
end

-- A rule between two groups of buttons standing on the same row.
--
-- ImGui's own Separator is a horizontal rule: it fills the width and puts whatever comes
-- next on a new line, which is the opposite of what a row of buttons wants. This is that
-- rule stood up -- a line as tall as a button, in the colour the theme gives a separator
-- -- and it claims the space it is drawn in, so SameLine works on either side of it.
function verticalRule()
    local height = reaper.ImGui_GetFrameHeight(ctx)
    reaper.ImGui_Dummy(ctx, 1, height)
    local x, y = reaper.ImGui_GetItemRectMin(ctx)
    local _, y2 = reaper.ImGui_GetItemRectMax(ctx)
    reaper.ImGui_DrawList_AddLine(reaper.ImGui_GetWindowDrawList(ctx), x, y + 2, x, y2 - 2,
        reaper.ImGui_GetStyleColor(ctx, reaper.ImGui_Col_Separator()))
end

-- The whole List view: the folders, and the scripts in them.
function drawScriptsAsList()
    local tree = currentScriptTree()

    -- Coming from another view: open the folders the selected script sits in, so it is
    -- in front of you rather than hidden inside something that happened to be shut.
    if revealFocusedScript then
        revealFocusedScript = nil
        if focusedScript then
            local vendor, product = script_tree.locate(focusedScript)
            scriptFoldersClosed[script_tree.vendorId(vendor)] = nil
            if product then
                scriptFoldersClosed[script_tree.productId(vendor, product)] = nil
            end
            scriptFolderCursor = "s:" .. tostring(focusedScriptIndex)
            browserScrollTo(scriptFolderCursor)
        end
    end

    local rows = script_tree.rows(tree, scriptFoldersClosed)

    -- The scripts as they appear, which is what a shift range is taken from.
    local order = {}
    for _, row in ipairs(rows) do
        if row.kind == "script" then order[#order + 1] = row.script.index end
    end
    selectedScripts = script_selection.keepExisting(selectedScripts, order)

    -- Where the arrows start from.
    --
    -- The row they are on and the row that is selected are not the same thing -- in Finder
    -- you can walk onto a folder without selecting it -- but they start as the same thing:
    -- arrowing after clicking a script carries on from that script, rather than from the
    -- top of the list, which is what it used to do.
    if not scriptFolderCursor and focusedScriptIndex then
        for _, row in ipairs(rows) do
            if row.kind == "script" and row.script.index == focusedScriptIndex then
                scriptFolderCursor = row.id
                break
            end
        end
    end
    -- A row that has gone -- its folder was closed, or the search hid it -- is no longer
    -- somewhere to walk from.
    if scriptFolderCursor then
        local stillThere = false
        for _, row in ipairs(rows) do
            if row.id == scriptFolderCursor then stillThere = true break end
        end
        if not stillThere then scriptFolderCursor = nil end
    end

    -- Finder's arrow keys. Taken here rather than per row, because a key press belongs to
    -- the list and not to whichever row happens to be drawn when it arrives. Which of them
    -- are the list's at all was settled before the window was drawn.
    if browserArrow then
        local moved, closed = script_tree.arrow(rows, scriptFolderCursor, browserArrow,
            scriptFoldersClosed, tree)
        scriptFoldersClosed = closed
        if moved ~= scriptFolderCursor then
            scriptFolderCursor = moved
            browserScrollTo(moved)
            -- Walking onto a script selects it, as it does in Finder, so the preview
            -- follows the arrows. Walking onto a folder selects nothing: a folder is not
            -- a script, so what the preview showed a moment ago is not what is on now.
            for _, row in ipairs(rows) do
                if row.id == moved then
                    if row.kind == "script" then
                        selectedScripts, selectionAnchor = script_selection.only(row.script.index)
                        focusedScriptIndex = row.script.index
                    else
                        selectedScripts, selectionAnchor, focusedScriptIndex = {}, nil, nil
                    end
                    pendingMetadata = nil
                end
            end
        end
    end

    local flags = reaper.ImGui_TableFlags_ScrollY() | reaper.ImGui_TableFlags_RowBg()
        | reaper.ImGui_TableFlags_BordersOuter()
    if reaper.ImGui_BeginTable(ctx, "scriptsList", 3, flags) then
        reaper.ImGui_TableSetupColumn(ctx, "Name")
        reaper.ImGui_TableSetupColumn(ctx, "Creator", reaper.ImGui_TableColumnFlags_WidthFixed(), 110)
        reaper.ImGui_TableSetupColumn(ctx, "Time", reaper.ImGui_TableColumnFlags_WidthFixed(), 110)
        reaper.ImGui_TableHeadersRow(ctx)
        for _, row in ipairs(rows) do
            if row.kind == "script" then listScriptRow(row, order) else listFolderRow(row) end
        end
        reaper.ImGui_EndTable(ctx)
    end
end

-- The Columns view: vendors, then that vendor's products and loose scripts, then that
-- product's scripts.
function drawScriptsAsColumns()
    local tree = currentScriptTree()

    -- Coming from another view: point the columns at the selected script, so the same
    -- thing is in front of you as was before.
    if revealFocusedScript then
        revealFocusedScript = nil
        if focusedScript then
            columnVendor, columnProduct = script_tree.locate(focusedScript)
            -- Forgotten, so that the block below works out where the script is now
            -- rather than leaving the columns standing where they were last time.
            columnPos = nil
        end
    end

    local vendors, middle, right = script_tree.columns(tree, columnVendor, columnProduct)

    -- And standing on it, in whichever column it ended up in.
    if columnPos == nil and focusedScriptIndex then
        for i, entry in ipairs(right) do
            if entry.script.index == focusedScriptIndex then columnPos = { column = 3, index = i } end
        end
        if not columnPos then
            for i, entry in ipairs(middle) do
                if entry.kind == "script" and entry.script.index == focusedScriptIndex then
                    columnPos = { column = 2, index = i }
                end
            end
        end
        if columnPos then
            browserScrollTo("col:" .. columnPos.column .. ":" .. columnPos.index)
        end
    end

    local width, height = reaper.ImGui_GetContentRegionAvail(ctx)
    -- Three columns with a gap between each pair, so the thirds are worked out after the
    -- gaps are taken off rather than before: otherwise the third column is pushed out of
    -- the pane by exactly the width of the two gaps.
    local spacing = reaper.ImGui_GetStyleVar(ctx, reaper.ImGui_StyleVar_ItemSpacing())
    local each = math.max(80, (width - (spacing or 8) * 2) / 3)

    local order = {}
    for _, entry in ipairs(middle) do
        if entry.kind == "script" then order[#order + 1] = entry.script.index end
    end
    for _, entry in ipairs(right) do order[#order + 1] = entry.script.index end

    -- The arrow keys, as Finder works its columns: up and down within a column, left and
    -- right between them. Done before the columns are drawn, so what moves is what is
    -- about to be shown.
    if browserArrow then
        -- Which row each column is already pointing at, so that stepping left goes back
        -- to the vendor you came out of rather than to the first one in the list.
        local home = {}
        for i, vendor in ipairs(vendors) do
            if vendor.name == columnVendor then home[1] = i end
        end
        for i, entry in ipairs(middle) do
            if entry.kind == "product" and entry.name == columnProduct then home[2] = i end
            if entry.kind == "script" and entry.script.index == focusedScriptIndex then home[2] = i end
        end
        for i, entry in ipairs(right) do
            if entry.script.index == focusedScriptIndex then home[3] = i end
        end

        columnPos = script_tree.columnMove({ #vendors, #middle, #right }, columnPos,
            browserArrow, home)
        browserScrollTo("col:" .. columnPos.column .. ":" .. columnPos.index)

        -- What the position points at becomes what is chosen. Moving in the first column
        -- picks a vendor and forgets the product, since it belonged to the last one;
        -- moving in the other two picks a product or selects a script.
        if columnPos.column == 1 and vendors[columnPos.index] then
            if columnVendor ~= vendors[columnPos.index].name then
                columnVendor, columnProduct = vendors[columnPos.index].name, nil
                selectedScripts, selectionAnchor, focusedScriptIndex = {}, nil, nil
                pendingMetadata = nil
            end
        elseif columnPos.column == 2 then
            -- Read again: choosing a vendor a moment ago changed what is in this column.
            local _, nowMiddle = script_tree.columns(tree, columnVendor, columnProduct)
            local entry = nowMiddle[columnPos.index]
            if entry then
                if entry.kind == "product" then
                    columnProduct = entry.name
                    selectedScripts, selectionAnchor, focusedScriptIndex = {}, nil, nil
                    pendingMetadata = nil
                else
                    columnProduct = nil
                    selectedScripts, selectionAnchor = script_selection.only(entry.script.index)
                    focusedScriptIndex = entry.script.index
                    pendingMetadata = nil
                end
            end
            middle = nowMiddle
            _, _, right = script_tree.columns(tree, columnVendor, columnProduct)
        elseif columnPos.column == 3 and right[columnPos.index] then
            local entry = right[columnPos.index]
            selectedScripts, selectionAnchor = script_selection.only(entry.script.index)
            focusedScriptIndex = entry.script.index
            pendingMetadata = nil
        end
    end

    -- Each column is bordered and scrolls on its own, which is what makes the line
    -- between two of them, and puts each column's scrollbar at its own right edge the way
    -- Finder does rather than one bar for the lot.
    local columnFlags = reaper.ImGui_ChildFlags_Borders()

    -- A folder says so with a chevron at its right edge, as Finder's columns do: it is
    -- the only thing telling a folder from a file once they are in the same column.
    local function columnRow(label, isFolder, selected, id)
        local picked = reaper.ImGui_Selectable(ctx, label .. "##" .. id, selected)
        if isFolder then
            local x, y = reaper.ImGui_GetItemRectMin(ctx)
            local x2, y2 = reaper.ImGui_GetItemRectMax(ctx)
            local chevron = ">"
            local w = reaper.ImGui_CalcTextSize(ctx, chevron)
            reaper.ImGui_DrawList_AddText(reaper.ImGui_GetWindowDrawList(ctx),
                x2 - w - 4, y + (y2 - y - reaper.ImGui_GetTextLineHeight(ctx)) / 2,
                selected and colorWhite or colorGrey, chevron)
        end
        return picked
    end

    if reaper.ImGui_BeginChild(ctx, "colVendors", each, height, columnFlags) then
        for i, vendor in ipairs(vendors) do
            browserTakeScroll("col:1:" .. i)
            if columnRow(vendor.name, true, columnVendor == vendor.name, "cv") then
                columnVendor, columnProduct = vendor.name, nil
                columnPos = { column = 1, index = i }
                browserFocusTheList()
                -- A vendor is a folder, not a script, so nothing is selected and the
                -- preview has nothing to show.
                selectedScripts, selectionAnchor, focusedScriptIndex = {}, nil, nil
                pendingMetadata = nil
            end
            setToolTipFunc(vendor.count .. (vendor.count == 1 and " script" or " scripts"))
        end
        reaper.ImGui_EndChild(ctx)
    end

    reaper.ImGui_SameLine(ctx)
    if reaper.ImGui_BeginChild(ctx, "colProducts", each, height, columnFlags) then
        for i, entry in ipairs(middle) do
            browserTakeScroll("col:2:" .. i)
            if entry.kind == "product" then
                if columnRow(entry.name, true, columnProduct == entry.name, "cp") then
                    columnProduct = entry.name
                    columnPos = { column = 2, index = i }
                    browserFocusTheList()
                    selectedScripts, selectionAnchor, focusedScriptIndex = {}, nil, nil
                    pendingMetadata = nil
                end
                setToolTipFunc(entry.count .. (entry.count == 1 and " script" or " scripts"))
            else
                -- A script in no product sits beside the product folders, as a file sits
                -- beside a folder, and has no chevron because there is nothing to its right.
                local selected = selectedScripts[entry.script.index] == true
                if columnRow(entry.name, false, selected, "cs") then
                    columnProduct = nil
                    columnPos = { column = 2, index = i }
                    pickScript(entry.script.index, order)
                end
                if reaper.ImGui_IsItemHovered(ctx) and isDoubleClick then
                    activateFocusedScript()
                end
            end
        end
        reaper.ImGui_EndChild(ctx)
    end

    reaper.ImGui_SameLine(ctx)
    if reaper.ImGui_BeginChild(ctx, "colScripts", each, height, columnFlags) then
        for i, entry in ipairs(right) do
            browserTakeScroll("col:3:" .. i)
            local selected = selectedScripts[entry.script.index] == true
            if columnRow(entry.name, false, selected, "cs2") then
                columnPos = { column = 3, index = i }
                pickScript(entry.script.index, order)
            end
            if reaper.ImGui_IsItemHovered(ctx) and isDoubleClick then
                activateFocusedScript()
            end
        end
        reaper.ImGui_EndChild(ctx)
    end
end

-- Which of the selected scripts can be shared, and what to say about it.
--
-- Answers the list that can go, and one line for the tooltip covering the ones that
-- cannot: a script with no Creator, Vendor or Product is one nobody could attribute or
-- find, which is the same bar the Creator's own share button sets.
-- All of them or none of them.
--
-- A batch that quietly shares eleven of twelve is a batch nobody can tell went wrong, so
-- one script missing its vendor stops the lot, and the tooltip says which scripts and
-- which field -- that being the only thing that tells somebody what to type where.
function scriptsReadyToUpload()
    local chosen = selectedScriptsInOrder()
    if #chosen == 0 then
        return {}, "Select a script to share it to the database."
    end

    local ready, notReady = script_metadata.shareable(chosen)
    if #notReady == 0 then
        return ready, (#ready == 1)
            and "Share this script to the database, for anyone to find."
            or ("Share these " .. #ready .. " scripts to the database, for anyone to find.")
    end

    -- Which fields are missing, and from how many, rather than a list of every script:
    -- with fifty selected the fields are the part that can be acted on.
    local shortBy, order = {}, {}
    for _, each in ipairs(notReady) do
        for field in each.missing:gmatch("[^,%s]+") do
            if not shortBy[field] then shortBy[field] = 0; order[#order + 1] = field end
            shortBy[field] = shortBy[field] + 1
        end
    end
    local parts = {}
    for _, field in ipairs(order) do
        parts[#parts + 1] = (#chosen == 1) and field
            or (field .. " (" .. shortBy[field] .. ")")
    end

    local tip
    if #chosen == 1 then
        tip = "This script cannot be shared yet.\n\nIt has no " ..
            table.concat(parts, ", ") .. ".\n\nFill it in above and apply it first."
    else
        tip = #notReady .. " of these " .. #chosen .. " scripts cannot be shared yet.\n\nMissing:\n  " ..
            table.concat(parts, "\n  ") ..
            "\n\nFill them in above and apply, then share them all together."
    end
    return {}, tip
end

-- Sends them, one at a time. Answers how many went and how many did not.
--
-- One at a time because the server collects chunks until it is told the text has ended,
-- so two scripts in flight at once would arrive as one.
function uploadSelectedScripts()
    local ready = scriptsReadyToUpload()
    local sent, failed = 0, {}
    for _, script in ipairs(ready) do
        local jsonString = script.path and file_handling.readFileForJsonLine(script.path)
        local payload = jsonString and script_metadata.sharePayload(
            jsonString, json.decodeFromJson, json.encodeToJson)
        if payload and articulation_scripts_library.appendSharedLibraryInChunks(payload) then
            sent = sent + 1
        else
            failed[#failed + 1] = script.name or script.mapName or "?"
        end
    end
    return sent, failed
end

-- A click on a row. `order` is the indexes as the list is showing them, which is what
-- makes a shift range mean the rows between two rows on screen.
-- Hands the keyboard to whichever list is showing.
--
-- Everything that counts as touching the list goes through here: clicking a script, a
-- folder, a vendor or a product, and arrowing into any of them. Until the list has the
-- keyboard the left and right arrows belong to the search box, and a column that forgot
-- to say so was a column whose arrows did not work.
-- Brings the row that was just moved to into view.
--
-- Set when the arrows move the selection, and consumed by whichever row recognises
-- itself while it is being drawn. One-shot, because scrolling to the selection on every
-- frame would stop the list being scrolled by hand at all.
function browserScrollTo(id)
    browserScrollToRow = id
end

-- Called by a row as it is drawn. Answers whether it was the one asked for, having
-- scrolled the list to it.
function browserTakeScroll(id)
    if browserScrollToRow == nil or browserScrollToRow ~= id then return false end
    browserScrollToRow = nil
    -- A quarter of the way down rather than centred: following a selection down a list
    -- reads better when there is more of the list ahead of it than behind.
    reaper.ImGui_SetScrollHereY(ctx, 0.25)
    return true
end

function browserFocusTheList()
    browserListFocused = true
    browserActiveField = nil
    browserFocusField = "sink"
end

function pickScript(index, order)
    browserFocusTheList()
    local mods = { shift = shift == true, toggle = cmd == true }
    selectedScripts, selectionAnchor = script_selection.click(
        selectedScripts, selectionAnchor, index, order, mods)
    -- The preview shows one script: the one just clicked, unless that click took it out
    -- of the selection, in which case it shows whatever is left.
    if selectedScripts[index] then
        focusedScriptIndex = index
    else
        focusedScriptIndex = nil
        for _, each in ipairs(order) do
            if selectedScripts[each] then focusedScriptIndex = each break end
        end
    end
    -- Anything staged against the old selection is not about this one.
    pendingMetadata = nil
end

-- The copy on disk is only replaced by something that is a library. A download that did not
-- get through (no network, or the server answering with an error page) used to leave the
-- Database list empty until an update that did. Asked for with the button, a failed update
-- says so; switching to the Database view keeps quiet, so working offline does not bring up
-- a popup every time.
function updateCloudLibrary(sayIfNot)
    local text = articulation_scripts_library.readSharedText()
    if not (text and text:find("//json:", 1, true)) then
        if sayIfNot then libraryUpdateFailed = true end
        return
    end
    export.writeFile(database_path, text)
    database_articulation_scripts = {}
    readCloudDatabase()
    redoFilter()
end

--if reaper.file_exists(database_path) then
--updateCloudLibrary()
readCloudDatabase()
--end

-- Function to set the toolbar icon state
local function setToolbarState(isActive)
    -- Set the command state to 1 for active, 0 for inactive
    reaper.SetToggleCommandState(sectionID, cmdID, isActive and 1 or 0)
    reaper.RefreshToolbar2(sectionID, cmdID) -- Refresh the toolbar to update the icon
end

local function exit()
    setToolbarState(false)
    -- If closed while in converter selection mode, cancel the pending operation
    if reaper.GetExtState("articulationMapConverter", "browserMode") ~= "" then
        reaper.SetExtState("articulationMapConverter", "browserMode", "", false)
    end
end

-- Clicking a cell searches for what it holds. The value goes into the box as a quoted
-- term so that a name with spaces in it stays one term rather than becoming several.
function formatSearchStringForAnyNonLetters(string)
    local text = tostring(string or ""):match("^%s*(.-)%s*$")
    if text == "" then return "" end
    if text:find("[%s,]") then return '"' .. text:gsub('"', "") .. '"' end
    return text
end

-- What there is to search in one script: its name and the four things the list shows
-- about it. Patch is in there too, though the list has no column for it, because it is
-- one of the things a script says about itself.
local searchableFields = { "Creator", "Vendor", "Product", "Patch" }
local function fieldsOf(tbl)
    local fields = { tbl.name and tbl.name or tbl.mapName or "" }
    local settings = tbl.instrumentSettings or {}
    for _, name in ipairs(searchableFields) do
        fields[#fields + 1] = settings[name] or ""
    end
    return fields
end

function findPatchesMatching(patchesObject)
    local patchesMatching = {}
    -- Read once for the whole list rather than once per script.
    local terms = script_search.parse(searchFieldAll)
    for patchNumber = 1, #patchesObject do
        local tbl = patchesObject[patchNumber]

        local isInSearchAll = script_search.matches(terms, fieldsOf(tbl))
        --local isInSearchPatch = searchThroughString(searchFieldPatch,patch)
        --local isInSearchCompany = searchThroughString(searchFieldCompany,currentCompany)
        --local isInSearchLibrary = searchThroughString(searchFieldLibrary,currentLibrary)
        --local isInSearchTags = searchThroughString(searchFieldTags,currentTagsStr)
        --local isInSearchInstruments = searchThroughString(searchFieldInstruments,currentInstrumentsStr)
        --if not searchIncludeFolders and currentIsFolder then includeFolder = false else includeFolder = true end
        --if not searchIncludePresets and currentIsPreset then includePreset = false else includePreset = true end
        --reaper.ShowConsoleMsg(tostring(isInSearchAll) .. " - " .. allFieldsText .. "\n")
        if isInSearchAll
        --[[and isInSearchPatch and
    isInSearchCompany and
    isInSearchLibrary and
    isInSearchTags and
    isInSearchInstruments and
    includeFolder and
    includePreset]]
        then
            table.insert(patchesMatching, tbl)
        end
    end
    return patchesMatching
end

colorTransparent = reaper.ImGui_ColorConvertDouble4ToU32(0, 0, 0, 0)
colorBlack = reaper.ImGui_ColorConvertDouble4ToU32(0.0, 0, 0, 1)
colorDarkGrey = reaper.ImGui_ColorConvertDouble4ToU32(0.2, 0.2, 0.2, 1)
colorGrey = theme.text_dim -- reaper.ImGui_ColorConvertDouble4ToU32(0.4,0.4,0.4,1)
colorLightGrey = reaper.ImGui_ColorConvertDouble4ToU32(0.6, 0.6, 0.6, 1)
colorWhite = reaper.ImGui_ColorConvertDouble4ToU32(1, 1, 1, 1)
colorBlue = reaper.ImGui_ColorConvertDouble4ToU32(0.2, 0.2, 1, 1)
colorAlmostWhite = reaper.ImGui_ColorConvertDouble4ToU32(0.8, 0.8, 0.8, 1)
-- Orange means "this is why something cannot be shared". It is used for a field that is
-- missing from a script that needs one, and never merely for scripts that differ.
colorMissing = reaper.ImGui_ColorConvertDouble4ToU32(1, 0.62, 0.15, 1)


function setToolTipFunc(text, color)
    if text then
        reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), color and color or colorWhite)
        reaper.ImGui_SetItemTooltip(ctx, text)
        reaper.ImGui_PopStyleColor(ctx)
    end
end

local database_focus = "Local"
if not appSettings.scriptBrowser_database_focus then
    appSettings.scriptBrowser_database_focus = database_focus
    saveAppSettings()
end
local clearSearch = true
local reloadLocalScript_count = 10

function findPatchIndex(idx, prev)
    -- Nothing matched the search, so there is no script to move to. Answering nothing is
    -- what every caller already handles; indexing the first of none is not.
    if not patchesFound or #patchesFound == 0 then return nil end
    if not idx then return patchesFound[1].index end
    local closest
    for i, p in ipairs(patchesFound) do
        if p.index == idx then
            if i == #patchesFound and not prev then
                return patchesFound[1].index
            elseif i == 1 and prev then
                return patchesFound[#patchesFound].index
            else
                if prev then
                    return patchesFound[i - 1].index
                else
                    return patchesFound[i + 1].index
                end
            end
        end
    end
end

function findPatchMatching(patch)
    for i, p in ipairs(patchesFound) do
        if p.name == patch.name and patch.time == p.time then
            return p.index
        end
    end
end

function findPrevPath(idx, prev)
    -- Nothing matched the search, so there is no script to move to. Answering nothing is
    -- what every caller already handles; indexing the first of none is not.
    if not patchesFound or #patchesFound == 0 then return nil end
    if not idx then return patchesFound[1].index end
    local closest
    for i, p in ipairs(patchesFound) do
        if p.index == idx then
            if i == #patchesFound and not prev then
                return patchesFound[1].index
            elseif i == 1 and prev then
                return patchesFound[#patchesFound].index
            else
                if prev then
                    return patchesFound[i - 1].index
                else
                    return patchesFound[i + 1].index
                end
            end
        end
    end
end

--reaper.parse_timestr(
--local focusedScript, focusedScriptIndex
------------------------------------------------------------
-- UI loop
------------------------------------------------------------
local function loop()
    if reloadLocalScript then
        searchForPatches = true
        readLocalScripts()
        reloadLocalScript = nil
        if deletedScript then
            -- What the list lands on after a delete is worked out when the delete
            -- happens, and taken up as scriptAfterDeleting once the list has been read
            -- again. findPrevIndex was set here and never read by anything, and three
            -- commented-out attempts at the same thing sat above it.
            deletedScript = nil
        end
        --[[
            if reloadLocalScript_count >= 4 then
                reloadLocalScript = false
                reloadLocalScript_count = 0
            else
                reloadLocalScript_count = reloadLocalScript_count + 1
            end
            ]]
    end

    local browserMode = reaper.GetExtState("articulationMapConverter", "browserMode")

    modern_ui.apply(ctx)
    reaper.ImGui_SetNextWindowSize(ctx, 600, 456, reaper.ImGui_Cond_FirstUseEver())

    local windowFlags = reaper.ImGui_WindowFlags_TopMost()
    --| reaper.ImGui_WindowFlags_AlwaysAutoResize()

    if reaper.GetExtState("articulationMapConverter", "browserShouldFocus") == "1" then
        reaper.SetExtState("articulationMapConverter", "browserShouldFocus", "", false)
        reaper.ImGui_SetNextWindowFocus(ctx)
    end

    local visible, open = reaper.ImGui_Begin(ctx, 'Articulation Scripts Browser Window', true, windowFlags


    --| reaper.ImGui_WindowFlags_NoCollapse()
    )
    if visible then
        windowW, windowH = reaper.ImGui_GetWindowSize(ctx)
        isWindowFocused = reaper.ImGui_IsWindowFocused(ctx)
        if isWindowFocused then
            focused_hwnd = reaper.JS_Window_GetForeground()
        end

        ctrl = reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Mod_Super())
        cmd = reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Mod_Ctrl())
        alt = reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Mod_Alt())
        shift = reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Mod_Shift())
        enterDown = reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Key_Enter())
        enter = reaper.ImGui_IsKeyReleased(ctx, reaper.ImGui_Key_Enter())
        escape = reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Escape(), false)
        delete = reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Delete(), false)
        mouseDown = reaper.ImGui_IsAnyMouseDown(ctx)
        isDoubleClick = reaper.ImGui_IsMouseDoubleClicked(ctx, 0)
        mouseReleased = reaper.ImGui_IsMouseReleased(ctx, 0)
        mousePosX, mousePosY = reaper.ImGui_GetMousePos(ctx)

        popupOpen = reaper.ImGui_IsPopupOpen(ctx, "Delete articulation script")

        searchFieldAll = appSettings.scriptBrowserSearch and tostring(appSettings.scriptBrowserSearch) or ""

        modifierSettings = nil
        --local isEscape = reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Escape())

        -- Escape in converter selection mode: cancel and refocus converter
        if escape and not popupOpen and browserMode ~= "" and searchFieldAll == "" then
            local wasOpen = reaper.GetExtState("articulationMapConverter", "browserWasOpen")
            reaper.SetExtState("articulationMapConverter", "browserMode", "", false)
            reaper.SetExtState("articulationMapConverter", "converterShouldFocus", "1", false)
            if wasOpen == "0" then open = false end
            escape = false
        end

        if ((escape and not popupOpen) and (searchFieldAll == "")) or (cmd and reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_W(), false)) then
            open = false
        end

        local btns = { "Local", "Database" }
        local btnsNames = { "Local", "Database" }
        -- No key of their own. cmd+1, cmd+2 and cmd+3 used to pick between these two and
        -- now pick the view -- Table, List, Columns -- which is the thing on this window
        -- that is changed often enough to be worth a key. Two of the three did both, and
        -- a key that does two things does neither.
        database_focus = appSettings.scriptBrowser_database_focus
        for i, b in ipairs(btns) do
            if reaper.ImGui_RadioButton(ctx, btnsNames[i], database_focus == b) then
                database_focus = b
                redoFilter()
                appSettings.scriptBrowser_database_focus = b
                saveAppSettings()

                if b == "Database" and appSettings.scriptBrowser_auto_update_cloud then
                    updateCloudLibrary()
                end
                -- reload scripts overview
                if b == "Local" then
                    articulation_scripts_list = get_articulation_scripts(articulationScriptsPath)
                    readLocalScripts()
                end
            end
            setToolTipFunc(b == "Local"
                and "The scripts on this machine."
                or "The scripts everyone has shared.")

            if b == "Local" then
                reaper.ImGui_SameLine(ctx)
                -- cmd+shift+F, because cmd+F on its own now goes to the search box:
                -- that is what it means in every other window, and it is what it was
                -- asked to mean here.
                if reaper.ImGui_Button(ctx, "Folder")
                   or (cmd and shift and reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_F(), false)) then
                    file_handling.openFolderInExplorer(articulationScriptsPath)
                end
                setToolTipFunc("Open the articulation scripts folder.\n - Press cmd+shift+f")
            end

            if database_focus == "Database" and b == "Database" then
                reaper.ImGui_SameLine(ctx)
                if reaper.ImGui_Button(ctx, "update database") or (cmd and reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_U(), false)) then
                    updateCloudLibrary(true)
                end
                setToolTipFunc("Update to latest online database.\n - Press cmd+u to update")

                reaper.ImGui_SameLine(ctx)
                ret, val = reaper.ImGui_Checkbox(ctx, "auto update", appSettings.scriptBrowser_auto_update_cloud)
                if ret then
                    appSettings.scriptBrowser_auto_update_cloud = val
                    saveAppSettings()
                end
                setToolTipFunc("Auto update the cloud whenever you open the browser.")
            end
--[[ 
            if database_focus == "Local" and b == "Database" then
                reaper.ImGui_SameLine(ctx)
                if reaper.ImGui_Button(ctx, 'Batch update all scripts installed') then                 
                    articulation_scripts_list = get_articulation_scripts(articulationScriptsPath)
                    export.batchUpdateAllArticulationsScripts(articulation_scripts_list) 
                end                      
                setToolTipFunc("This will update all articulation scripts (jsfx) installed using the latest script version.\nThis will NOT update the articulation scripts in the session.")
            end
             ]]

            if i < #btns then reaper.ImGui_SameLine(ctx) end
        end

        if windowW then
            reaper.ImGui_AlignTextToFramePadding(ctx)
            reaper.ImGui_SameLine(ctx, windowW - 44)
            reaper.ImGui_TextColored(ctx, colorGrey, "(" .. tostring(articulationScriptCreatorVersionText) .. ")")
        end

        local isLocal = database_focus == "Local"
        local scripts_to_use = isLocal and articulation_scripts_list_currentVersion or database_articulation_scripts
        if not patchesFound then
            patchesFound = findPatchesMatching(scripts_to_use)
            sort_manually = true
        end
        --if focusedScriptIndex and scripts_to_use[focusedScriptIndex]
        --if not focusedScriptIndex and not searchForPatches and  patchesFound[1] then focusedScriptIndex = patchesFound[1].index end

        -- Nothing selected is nothing to show.
        --
        -- This was only ever assigned, never cleared, so the last script stayed in the
        -- preview after the selection had gone -- which is what standing on a vendor in
        -- the first column, with no script chosen at all, looked like.
        if not focusedScriptIndex then focusedScript = nil end

        if focusedScriptIndex and scripts_to_use[focusedScriptIndex] then
            focusedScript = scripts_to_use[focusedScriptIndex]
            -- on local we only read the file if we have it selected
            if database_focus == "Local" then
                local jsonString = file_handling.readFileForJsonLine(scripts_to_use[focusedScriptIndex].path)

                if jsonString then
                    local foundJson, tbl = file_handling.importJsonString(jsonString)
                    if foundJson then
                        focusedScript.tableInfo = tbl.tableInfo
                        -- What this map calls its columns, and what it calls its layers.
                        -- The rows were the only thing read back before, so a renamed Note
                        -- column showed up here under the name it was given in features.
                        focusedScript.columnNames = tbl.columnNames
                        focusedScript.columnOptions = tbl.columnOptions
                        focusedScript.layerInfo = tbl.layerInfo
                    end
                end
            end
            --end
            focusedScriptJson = scripts_to_use[focusedScriptIndex].json or ""
        end

        if focusedScript then
            mapping = focusedScript.mapping
            tableInfo = focusedScript.tableInfo
            instrumentSettings = focusedScript.instrumentSettings
            mapName = focusedScript.mapName
            genTime = focusedScript.genTime
            -- mapping_handling reads these two from globals, the way the Creator leaves
            -- them, so the preview says what this map says rather than what the registry
            -- would call a column by default.
            columnNames = focusedScript.columnNames
            columnOptions = focusedScript.columnOptions
            layerInfo = focusedScript.layerInfo
        else
            columnNames, columnOptions, layerInfo = nil, nil, nil
        end

        reaper.ImGui_Separator(ctx)


        reaper.ImGui_SetNextFrameWantCaptureKeyboard(ctx, 1)
        retval, unicode_char = reaper.ImGui_GetInputQueueCharacter(ctx, 0)

        -- Nothing here takes the keyboard because the mouse moved.
        --
        -- This used to call SetKeyboardFocusHere on any character typed AND on any mouse
        -- release, which is how typing reached the search box before there was anywhere
        -- else for the keyboard to go. Both are wrong now. A click anywhere at all --
        -- on the list, on a button, on a box in the preview -- put the keyboard in the
        -- search box, and a character typed while another box had it was dragged out of
        -- it. Typing with no box focused is handled by the queue below, cmd+F asks for
        -- the box outright, and clearing the search puts the keyboard back.
        if clearSearch and not popupOpen then
            browserFocusField = browser_focus.search
            clearSearch = nil
        end

        -- Where the keyboard is, and where it is being sent.
        --
        -- browserActiveField is set by whichever box has it, each frame, by asking ImGui
        -- after the box is drawn. browserFocusField is a request for the next frame: ImGui
        -- gives the keyboard to the item drawn after SetKeyboardFocusHere, so it has to be
        -- asked for just before the box rather than when the key was pressed.
        local metadataFieldsShowing = {}
        if isLocal and focusedScript then
            metadataFieldsShowing = script_metadata.fields
        end
        local focusOrder = browser_focus.fields(metadataFieldsShowing)

        -- Which box had the keyboard last frame, and a fresh slate for this one.
        --
        -- Each box says so while it is drawn, and the drawing happens after this, so the
        -- decisions here are made on last frame's answer. It used to be set and never
        -- cleared, which meant a box that had been used once went on claiming the
        -- keyboard long after it had lost it.
        local activeField = browserActiveField
        browserActiveField = nil

        -- Which arrows the list gets this frame. Up and down always, even while the
        -- search box has the keyboard; left and right once the list has it.
        local typingInAField = reaper.ImGui_IsAnyItemActive(ctx)
        browserArrow = nil
        for key, imguiKey in pairs({ down = reaper.ImGui_Key_DownArrow(), up = reaper.ImGui_Key_UpArrow(),
                                     right = reaper.ImGui_Key_RightArrow(), left = reaper.ImGui_Key_LeftArrow() }) do
            if reaper.ImGui_IsKeyPressed(ctx, imguiKey)
               and browser_focus.listTakesArrow(key, activeField, browserListFocused) then
                browserArrow = key
            end
        end
        if browserArrow and not browserListFocused then
            -- Arrowing into the list is one of the two ways it takes the keyboard.
            browserFocusTheList()
        end

        -- Tab walks the boxes, shift-tab walks them backwards.
        if reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Tab()) then
            browserFocusField = browser_focus.step(focusOrder, activeField, shift)
        end

        -- cmd+F goes to the search box, as it does everywhere else. Without shift: that
        -- is the Folder button's, which this took the plain one from.
        if cmd and not shift and reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_F(), false) then
            browserFocusField = browser_focus.search
        end

        -- And so does typing, when the keyboard is in no box: start typing and you are
        -- searching. The character is put in by hand, because the frame it arrived in is
        -- the frame before the box has the keyboard, so the box would never see it.
        -- Both accounts have to agree that no box has the keyboard. ImGui's own answer
        -- can be false for a frame while a box is being taken up, and a character typed
        -- in that frame used to be appended to the search and drag the keyboard with it,
        -- which is what pulled the focus out of a box in the preview the moment it was
        -- typed into.
        if not typingInAField and not activeField then
            -- Bounded, because this runs every frame of a window: a queue that never
            -- said it had ended would stop REAPER responding rather than give a wrong
            -- answer, and nobody types sixteen characters in one frame.
            for index = 0, 15 do
                local got, char = reaper.ImGui_GetInputQueueCharacter(ctx, index)
                if not got then break end
                if browser_focus.typingStartsSearch(char, false, cmd or ctrl or alt) then
                    browserFocusField = browser_focus.search
                    searchFieldAll = (searchFieldAll or "") .. string.char(char)
                    searchForPatches = true
                    -- Taking the keyboard selects everything in the box, so the next
                    -- letter typed would replace what was just typed. Two frames of
                    -- clearing the selection: the one the box takes the keyboard in, and
                    -- the one after, by which time it has settled.
                    clearSearchSelection = 2
                end
            end
        end

        reaper.ImGui_AlignTextToFramePadding(ctx)
        reaper.ImGui_TextColored(ctx, colorGrey, "Search")
        reaper.ImGui_SameLine(ctx)
        reaper.ImGui_SetNextItemWidth(ctx, 300 - 20)

        if browserFocusField == browser_focus.search then
            -- Asked for here rather than when the key was pressed: ImGui gives the
            -- keyboard to the item drawn after this call. It was commented out while the
            -- block above focused the box on every click, which did the same job by
            -- accident and a great deal more besides.
            reaper.ImGui_SetKeyboardFocusHere(ctx)
            browserFocusField = nil
            browserListFocused = false
        end

        -- The caret is put at the end of what is there rather than over it, for the
        -- frames just after the box takes the keyboard by somebody typing. cmd+F is left
        -- alone: selecting the old search so a new one replaces it is what a find bar
        -- does everywhere, and is what somebody pressing cmd+F is asking for.
        local searchCallback = nil
        if clearSearchSelection and clearSearchSelection > 0 then
            clearSearchSelection = clearSearchSelection - 1
            if not reaper.ImGui_ValidatePtr(keepTypedSearch, 'ImGui_Function*') then
                keepTypedSearch = reaper.ImGui_CreateFunctionFromEEL(
                    "InputTextCallback_ClearSelection();")
                -- Left unattached it would be destroyed after the first frame without
                -- typing, and made again at the next key.
                reaper.ImGui_Attach(ctx, keepTypedSearch)
            end
            searchCallback = keepTypedSearch
        end
        inputAll, filterAll = reaper.ImGui_InputText(ctx, "##All", searchFieldAll,
            searchCallback and reaper.ImGui_InputTextFlags_CallbackAlways() or nil,
            searchCallback)
        local searchBoxActive = reaper.ImGui_IsItemActive(ctx)
        if searchBoxActive then
            browserActiveField = browser_focus.search
            -- However it got the keyboard, including by being clicked, the list no longer
            -- has it. Without this, clicking into the box left the list still thinking it
            -- was focused, so the first arrow down never took the keyboard off the box.
            browserListFocused = false
        end

        if inputAll then --or #filterAll == 0 then
            searchFieldAll = filterAll
            --reaper.SetExtState("Sound Browser", "searchFieldAll", searchFieldAll,true)
            searchForPatches = true
        end
        reaper.ImGui_SameLine(ctx)
        reaper.ImGui_SameLine(ctx, reaper.ImGui_GetCursorPosX(ctx) - 8)


        --reaper.ImGui_SetCursorPos(ctx, posX, posY)
        if reaper.ImGui_Button(ctx, "X") or (searchFieldAll and searchFieldAll ~= "" and escape and not popupOpen) then
            searchFieldAll = ""
            --reaper.SetExtState("Sound Browser", "searchFieldAll", "",true)
            searchForPatches = true
            clearSearch = true
            escape = false
        end
        setToolTipFunc("Clear search.\n - Press escape to clear")

        -- Somewhere for the keyboard to go when the list wants it.
        --
        -- There is no call that says "focus nothing": a text box keeps the keyboard until
        -- something else takes it. So the something else is this, a button of no size.
        -- It sits at the end of the row, after the box and its cross, so that nothing
        -- visible is pushed about by something that cannot be seen.
        reaper.ImGui_SameLine(ctx)
        if browserFocusField == "sink" then
            reaper.ImGui_SetKeyboardFocusHere(ctx)
            browserFocusField = nil
        end
        reaper.ImGui_InvisibleButton(ctx, "##focusSink", 1, 1)

        function addScript()
            addMapToInstruments(mapName, isLocal and true or nil, { genTime = genTime, overwrite = true })
            if not isLocal then
                --  reloadLocalScript = true
            end

            --reaper.ImGui_SetWindowFocus(ctx)
            setFocusAfterAdding = true
            if focused_hwnd then
                reaper.JS_Window_SetFocus(focused_hwnd)
            end
            if not cmd then
                open = false
            end
        end

        -- Builds triggerTableLayers from the focused script's tableInfo rows and writes
        -- the result to ExtState for the Background Server to pick up.
        -- The Creator asked for a script to open. The handover is the one the Edit
        -- button already uses -- the Creator reads openJson and loads it -- so this only
        -- has to say which script, and get out of the way again.
        function openForCreator()
            local wasOpen = reaper.GetExtState("articulationMapConverter", "browserWasOpen")
            listOverviewSurface.openCreatorWindow()
            reaper.SetExtState("articulationMap", "openJson", focusedScriptJson, false)
            reaper.SetExtState("articulationMapConverter", "browserMode", "", false)
            if wasOpen == "0" then open = false end
        end

        -- What the one button in a selection mode does.
        function useForMode()
            if browserMode == "creatorOpen" then
                openForCreator()
            else
                useForConverter()
            end
        end

        -- What double-clicking a script does, wherever it is double-clicked.
        --
        -- Defined here rather than written out at each row, because `browserMode` is a
        -- local of this function: the List and Columns views draw their rows from
        -- functions at the top of the file, where that name means the global of the same
        -- name, which is nil. `nil ~= ""` is true, so those two views read every
        -- double-click as a selection mode and handed the script to the converter
        -- instead of adding it to the track -- while the Table view, drawn inline here,
        -- saw the real value and worked. One place that can see the real value, called
        -- from all three.
        function activateFocusedScript()
            if browserMode ~= "" then useForMode() else addScript() end
        end

        function useForConverter()
            if not focusedScript or not focusedScript.tableInfo then return end
            local layers = {}
            for _, t in ipairs(focusedScript.tableInfo) do
                if not t.isLane then
                    local layerNum = t.Layer or 1
                    layers[layerNum] = layers[layerNum] or {}
                    table.insert(layers[layerNum], {
                        articulation = t.Title,
                        live         = t.LiveArticulation == true,
                    })
                end
            end
            -- The arrangement goes along, because it is where the layers' names are kept
            -- and the converter heads its lists with them rather than with "Layer 3".
            local data = { mapName = focusedScript.mapName, triggerTableLayers = layers,
                           layerInfo = focusedScript.layerInfo }
            local wasOpen = reaper.GetExtState("articulationMapConverter", "browserWasOpen")
            reaper.SetExtState("articulationMapConverter", "selectedScriptData", json.encodeToJson(data), false)
            reaper.SetExtState("articulationMapConverter", "selectedFor", browserMode, false)
            reaper.SetExtState("articulationMapConverter", "browserMode", "", false)
            reaper.SetExtState("articulationMapConverter", "converterShouldFocus", "1", false)
            if wasOpen == "0" then open = false end
        end

        --reaper.ImGui_SameLine(ctx)
        if not focusedScript then reaper.ImGui_BeginDisabled(ctx) end
        local addMap = false

        if browserMode ~= "" then
            -- A selection mode: whatever asked for a script gets one button to give it,
            -- in place of the usual three.
            local modeLabel
            local modeTip
            if browserMode == "creatorOpen" then
                modeLabel = "Open articulation script in Creator"
                modeTip = "Open this articulation script in the Script Creator.\n" ..
                          "Double-click a script to do the same."
            else
                modeLabel = browserMode == "input"
                    and "Use articulation script for converter Input"
                    or  "Use articulation script for converter Output"
                modeTip = "Select this articulation script as converter "
                    .. (browserMode == "input" and "input" or "output")
                    .. " source. Double-click a script to do the same."
            end
            if reaper.ImGui_Button(ctx, modeLabel) or (enter and not popupOpen and focusedScript) then
                useForMode()
            end
            setToolTipFunc(modeTip)
        else
            -- Normal mode: track add, edit, delete/import, upload.
            --
            -- Adding to tracks and editing are about ONE script -- a track takes one map,
            -- and the Creator holds one -- so with several selected they are not offered
            -- at all rather than offered and quietly acting on one of them.
            local many = selectedCount() > 1
            if not many then
                local hasTrackSelection = reaper.CountSelectedTracks(0) > 0
                if not hasTrackSelection then reaper.ImGui_BeginDisabled(ctx) end
                if reaper.ImGui_Button(ctx, "Add to selected tracks") or (enter and not popupOpen and focusedScript and hasTrackSelection) then
                    addScript()
                end
                if not hasTrackSelection then reaper.ImGui_EndDisabled(ctx) end

                setToolTipFunc(
                "Press enter to add selected articulation script to selected tracks\n - Add cmd to keep Browser window open")

                reaper.ImGui_SameLine(ctx)
                if reaper.ImGui_Button(ctx, "Edit Articulation script") or (cmd and reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_E(), false) and not popupOpen and focusedScript) then
                    listOverviewSurface.openCreatorWindow()
                    reaper.SetExtState("articulationMap", "openJson", focusedScriptJson, false)
                end
                setToolTipFunc("Press cmd+e to open selected articulation script in the Script Creator")

                reaper.ImGui_SameLine(ctx)
            end

            if isLocal then
                local deleteLabel = many and ("Delete " .. selectedCount() .. " scripts") or "Delete script"
                if reaper.ImGui_Button(ctx, deleteLabel) or (cmd and delete and not popupOpen and focusedScript) then
                    reaper.ImGui_OpenPopup(ctx, "Delete articulation script")
                end
                setToolTipFunc(many
                    and ("Delete the " .. selectedCount() .. " selected scripts from your hard drive.")
                    or "Delete this script from your hard drive.\n - press cmd+delete")
            else
                if reaper.ImGui_Button(ctx, "Import script") or (cmd and reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_I()) and not popupOpen and focusedScript) then
                    export.createObjectForExport({ genTime = genTime, overwrite = true})
                    --reloadLocalScript = true
                end
                setToolTipFunc("Import script to harddrive. This will use the latest creator version.\n - press cmd+i to import")
            end

            -- Sharing to the database. One or many: the same thing happens to each, so
            -- this is the one button that says how many it will act on.
            if isLocal then
                reaper.ImGui_SameLine(ctx)
                local uploadable, why = scriptsReadyToUpload()
                local blocked = #uploadable == 0
                if blocked then reaper.ImGui_BeginDisabled(ctx) end
                local uploadLabel = "Upload script" .. (selectedCount() > 1 and "s" or "")
                if reaper.ImGui_Button(ctx, uploadLabel) then
                    reaper.ImGui_OpenPopup(ctx, "Upload articulation scripts")
                end
                -- Asked before the disabled state is taken off, and with the flag that
                -- lets a greyed item answer a hover at all: without it ImGui reports no
                -- hover for a disabled button, so the one explanation of why it is greyed
                -- would never be shown.
                local hovered = reaper.ImGui_IsItemHovered(ctx,
                    reaper.ImGui_HoveredFlags_AllowWhenDisabled())
                if blocked then reaper.ImGui_EndDisabled(ctx) end
                if hovered and why then
                    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(),
                        (blocked and selectedCount() > 0) and colorMissing or colorWhite)
                    reaper.ImGui_SetTooltip(ctx, why)
                    reaper.ImGui_PopStyleColor(ctx)
                end
            end
        end

        if not focusedScript then reaper.ImGui_EndDisabled(ctx) end
        reaper.ImGui_Separator(ctx)



        reaper.ImGui_BeginGroup(ctx)

        local txt = "ARTICULATION SCRIPTS " ..
        (isLocal and "LOCAL" or "DATABASE") .. "  (" .. #patchesFound .. "/" .. #scripts_to_use .. ")"
        if posXOfScriptsTable then
            local textW = reaper.ImGui_CalcTextSize(ctx, txt)
            local startPos = posXOfScriptsTable / 2 - textW / 2 - 8
            if startPos > 8 then
                reaper.ImGui_NewLine(ctx)
                reaper.ImGui_SameLine(ctx, startPos)
            end
        end

        reaper.ImGui_TextColored(ctx, colorGrey, txt)

        -- How the scripts are shown. Three ways, and the choice is remembered.
        --
        -- Table is the list as it always was, sorted by whichever heading is clicked.
        -- List and Columns group them by Vendor and then Product, the way Finder shows a
        -- folder as a list or as columns.
        appSettings.scriptBrowserViewMode = appSettings.scriptBrowserViewMode or "Table"
        local viewModes = { "Table", "List", "Columns" }

        -- cmd+1, cmd+2, cmd+3 pick the view, in the order the buttons are in.
        for number, mode in ipairs(viewModes) do
            if cmd and reaper.ImGui_IsKeyPressed(ctx, _G["reaper"]["ImGui_Key_" .. number](), false) then
                appSettings.scriptBrowserViewMode = mode
                saveAppSettings()
                -- As with the buttons: whatever was selected comes with you.
                revealFocusedScript = true
            end
        end

        -- Where the row of controls begins, so how far it reaches can be worked out once
        -- it has been drawn. See controlsWidth below.
        local controlsLeftX = reaper.ImGui_GetCursorScreenPos(ctx)

        for number, mode in ipairs(viewModes) do
            if mode ~= "Table" then reaper.ImGui_SameLine(ctx) end
            local chosen = appSettings.scriptBrowserViewMode == mode
            if not chosen then
                reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), colorTransparent)
                reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), colorGrey)
            end
            if reaper.ImGui_Button(ctx, mode) then
                appSettings.scriptBrowserViewMode = mode
                saveAppSettings()
                -- Whatever was selected should still be in front of you in the new view,
                -- which for the folder views means opening the folders it sits in.
                revealFocusedScript = true
            end
            if not chosen then reaper.ImGui_PopStyleColor(ctx, 2) end
            setToolTipFunc((mode == "Table"
                and "Every script in one list, sorted by whichever heading you click."
                or (mode == "List"
                    and "Grouped into folders by Vendor, then Product.\nArrow keys move about and open folders, as in Finder."
                    or "Vendors, then that vendor's products, then that product's scripts."))
                .. "\n - Press cmd+" .. number)
        end

        -- Only in the List view: it is the only one with folders to open and shut. Columns
        -- shows them side by side, and Table has none at all.
        if appSettings.scriptBrowserViewMode == "List" then
            reaper.ImGui_SameLine(ctx)
            verticalRule()
            reaper.ImGui_SameLine(ctx)
            folderOpenButtons()
        end

        -- How far that row reaches, which is the least the list below it may be.
        --
        -- The heading, the row and the list are one group, and a group is as wide as the
        -- widest thing in it: with the folder buttons on the row, the group is wider than
        -- the 300 the list asks for, and the difference showed as empty window between
        -- the list and the preview beside it. Giving the list the row's width closes it.
        local controlsRight = reaper.ImGui_GetItemRectMax(ctx)
        local controlsWidth = (controlsRight or 0) - (controlsLeftX or 0)

        -- Read after the buttons, not before them.
        --
        -- Taken before, a click on Columns still drew the view you were leaving for one
        -- frame -- and that view consumed revealFocusedScript, so by the time Columns was
        -- drawn there was nothing left telling it where to stand. Going from List to
        -- Columns landed on whatever the columns held last time; from Table it happened to
        -- look right because the table's own reveal only scrolls.
        local viewMode = appSettings.scriptBrowserViewMode

        reaper.ImGui_Separator(ctx)



        function compareTableItems(a, b)
            for next_id = 0, math.huge do
                local ok, col_idx, col_user_id, sort_direction = reaper.ImGui_TableGetColumnSortSpecs(ctx, next_id)
                if not ok then break end

                -- Here we identify columns using the ColumnUserID value that we ourselves passed to TableSetupColumn()
                -- We could also choose to identify columns based on their index (col_idx), which is simpler!
                local key
                if col_user_id == tableId_Name then
                    key = 'mapName'
                elseif col_user_id == tableId_Creator then
                    key = 'creator'
                elseif col_user_id == tableId_Vendor then
                    key = 'vendor'
                elseif col_user_id == tableId_Product then
                    key = 'product'
                elseif col_user_id == tableId_Time then
                    key = 'time'
                    --elseif col_idx == 3 then -- col_user_id == tableId_Library then
                    --  key = 'library'
                    --elseif col_idx == 4 then -- col_user_id == tableId_Instruments then
                    --  key = 'instrumentsStr'
                else
                    error('unknown user column ID' .. col_user_id)
                end

                local is_ascending = sort_direction == reaper.ImGui_SortDirection_Ascending()

                if a and b and a[key] and b[key] then
                    if a[key]:lower() < b[key]:lower() then
                        return is_ascending
                    elseif a[key]:lower() > b[key]:lower() then
                        return not is_ascending
                    end
                else
                    return true
                --    aa = a
                --   reaper.ShowConsoleMsg(tostring(sort_direction) .. " - " .. tostring(col_user_id) .. " - " .. tableId_Vendor .. "\n")
                end
            end

            -- table.sort is unstable so always return a way to differentiate items.
            -- Your own compare function may want to avoid fallback on implicit sort specs e.g. a Name compare if it wasn't already part of the sort specs.
            return a.index < b.index
        end

        local columns = 3
        local columnsTbl = { "Name", "Creator", "Vendor", "Product", "Time" }

        for i, v in ipairs(columnsTbl) do
            _G["tableId_" .. v] = i - 0
        end

        local childFlags = reaper.ImGui_ChildFlags_ResizeX()
        -- Where the scripts begin, so the preview beside them can begin at the same
        -- height. The left pane carries a heading, a row of view buttons and a line above
        -- its list, and the preview carries only its own heading, so without this the two
        -- start a row and a half apart.
        local _, scriptsTopY = reaper.ImGui_GetCursorScreenPos(ctx)
        scriptsListTopY = scriptsTopY
        if reaper.ImGui_BeginChild(ctx, "Script name", math.max(300, math.ceil(controlsWidth)),
                                   nil, childFlags) then
            -- The list as it always was: every script, sorted by whichever heading
            -- is clicked.
            if viewMode == "Table" then
                tableFlags = reaper.ImGui_TableFlags_ScrollX()      |
                    reaper.ImGui_TableFlags_ScrollY()      |
                    reaper.ImGui_TableFlags_RowBg()        |
                    reaper.ImGui_TableFlags_BordersOuter() |
                    reaper.ImGui_TableFlags_BordersV()     |
                    reaper.ImGui_TableFlags_Resizable()    |
                    reaper.ImGui_TableFlags_Reorderable()  |
                    reaper.ImGui_TableFlags_Sortable()        |
                    reaper.ImGui_TableFlags_SortMulti()       |
                    reaper.ImGui_TableFlags_Hideable()
                freeze_cols = 1
                freeze_rows = 1
                if reaper.ImGui_BeginTable(ctx, 'scriptsTbl', #columnsTbl, tableFlags) then
                    reaper.ImGui_TableSetupScrollFreeze(ctx, freeze_cols, freeze_rows)
                    for i, v in ipairs(columnsTbl) do
                        local flags
                        if v == "Name" then
                            flags = reaper.ImGui_TableColumnFlags_NoHide() | reaper.ImGui_TableColumnFlags_DefaultSort()
                        end

                        reaper.ImGui_TableSetupColumn(ctx, v, flags, 0.0, _G["tableId_" .. v])
                    end

                    reaper.ImGui_TableHeadersRow(ctx)


                    showPatches = {}
                    patchesShowing = 0
                    librariesShowing = {}
                    companiesShowing = {}


                    local specs_dirty, has_specs = reaper.ImGui_TableNeedSort(ctx)
                    if specs_dirty or sort_manually then
                        table.sort(patchesFound, compareTableItems)
                        sort_manually = nil
                    end

                    -- The rows as the eye sees them, after sorting and searching. A shift
                    -- range is taken from this, so re-sorting the list changes what shift
                    -- selects -- which is what it does in a file manager too.
                    local displayOrder = {}
                    for _, each in ipairs(patchesFound) do
                        displayOrder[#displayOrder + 1] = each.index
                    end
                    -- A script the search has hidden, or that was deleted, cannot be seen or
                    -- unselected, so it stops being selected.
                    selectedScripts = script_selection.keepExisting(selectedScripts, displayOrder)

                    if revealFocusedScript then
                    revealFocusedScript = nil
                    if focusedScriptIndex then
                        browserScrollTo("table:" .. tostring(focusedScriptIndex))
                    end
                end

                -- Up and down, walking from whatever is selected.
                    --
                    -- This view had no arrow handling of its own, so the keys fell to
                    -- ImGui's own navigation, which walks the five Selectables of a row
                    -- rather than the rows: pressing down lit the next row and then put
                    -- the selection back where it was.
                    if browserArrow == "down" or browserArrow == "up" then
                        local moved = browser_focus.flatStep(displayOrder, focusedScriptIndex,
                            browserArrow == "up")
                        if moved then
                            if shift and selectionAnchor then
                                selectedScripts = script_selection.click(
                                    selectedScripts, selectionAnchor, moved, displayOrder,
                                    { shift = true })
                            else
                                selectedScripts, selectionAnchor = script_selection.only(moved)
                            end
                            focusedScriptIndex = moved
                            pendingMetadata = nil
                            browserScrollTo("table:" .. tostring(moved))
                        end
                    end
                    if focusedScriptIndex and not selectedScripts[focusedScriptIndex] then
                        -- The one the preview was showing has gone, so it shows the first of
                        -- whatever is still selected, or nothing.
                        focusedScriptIndex = nil
                        for _, each in ipairs(displayOrder) do
                            if selectedScripts[each] then focusedScriptIndex = each break end
                        end
                    end

                    for patchNumber = 1, #patchesFound do
                        reaper.ImGui_TableNextRow(ctx)
                        --for column = 0, columns-1 do
                        reaper.ImGui_TableNextColumn(ctx)
                        --for i, tbl in ipairs(scripts_to_use) do
                        --reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), 0xAAAAAAFF)
                        --reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_HeaderHovered(), 0x222222FF )
                        --reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Header(), 0x000000FF)
                        --reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_HeaderActive(), 0x000000FF)
                        local tbl = patchesFound[patchNumber]
                        for i, v in ipairs(columnsTbl) do
                            local index = tbl.index
                            -- Every selected row is lit, not only the last one clicked.
                            local isFocused = selectedScripts[index] == true
                            if v ~= "Name" then reaper.ImGui_TableNextColumn(ctx) end

                            local shown
                            if v == "Name" then
                                shown = (tbl.name and tbl.name or tbl.mapName)
                            elseif v == "Time" then
                                shown = tbl.genTime and tbl.genTime ~= " " and
                                    os.date("%Y-%m-%d %H:%M:%S", tbl.genTime) or ""
                            else
                                shown = tbl.instrumentSettings[v] or ""
                            end

                            -- The first column is enough to scroll by: the whole row moves
                        -- with it, and asking five times would scroll five times.
                        if v == "Name" then browserTakeScroll("table:" .. tostring(index)) end
                        if reaper.ImGui_Selectable(ctx, shown .. "##" .. patchNumber .. v, isFocused) then
                                pickScript(index, displayOrder)
                                -- Clicking one of the four columns that says something about
                                -- the script searches for what it says, which is how the list
                                -- is narrowed without typing. Only on a plain click: with a
                                -- modifier held the click is about the selection.
                                if v ~= "Name" and v ~= "Time" and shown ~= "" and not cmd and not shift then
                                    local asTerm = formatSearchStringForAnyNonLetters(shown)
                                    if searchFieldAll == asTerm then
                                        searchFieldAll = ""
                                    else
                                        searchFieldAll = asTerm
                                    end
                                    searchForPatches = true
                                end
                            end

                            if (v == "Name" or v == "Time") and reaper.ImGui_IsItemHovered(ctx) and isDoubleClick then
                                activateFocusedScript()
                            end
                        end

                        --reaper.ImGui_PopStyleColor(ctx,4)
                    end
                    reaper.ImGui_EndTable(ctx)
                end

            elseif viewMode == "List" then
                drawScriptsAsList()

            else
                drawScriptsAsColumns()
            end

            reaper.ImGui_EndChild(ctx)
        end

        reaper.ImGui_EndGroup(ctx)





        if searchForPatches then
            appSettings.scriptBrowserSearch = searchFieldAll
            saveAppSettings()
            patchesFound = findPatchesMatching(scripts_to_use)
            searchForPatches = false
            sort_manually = true
            if focusedScriptIndex then
                --findPatchIndex(focusedScriptIndex, false)
            end
        end



        reaper.ImGui_SameLine(ctx)
        posXOfScriptsTable = reaper.ImGui_GetCursorPosX(ctx)
        local widthOfChild = windowW - posXOfScriptsTable - 8

        if reaper.ImGui_BeginChild(ctx, "preview name", widthOfChild) then
            --reaper.ImGui_BeginGroup(ctx)

            local textW = reaper.ImGui_CalcTextSize(ctx, "PREVIEW")
            reaper.ImGui_SameLine(ctx, widthOfChild / 2 - textW / 2 - 8)
            reaper.ImGui_TextColored(ctx, colorGrey, "PREVIEW")

            -- What the preview is showing: the map as a table, or the map as one of its
            -- surfaces. Under the heading, because it says what everything below it is.
            --
            -- Remembered, like the view the scripts themselves are shown in: whoever is
            -- looking at maps to see how they are laid out is looking at every one of
            -- them that way, and picking it again for each script is a click per script.
            appSettings.scriptBrowserPreviewView =
                surface_preview.isView(appSettings.scriptBrowserPreviewView)
                and appSettings.scriptBrowserPreviewView or surface_preview.DEFAULT
            local chosenPreview = surface_preview.buttons(
                ctx, appSettings.scriptBrowserPreviewView,
                { grey = colorGrey, transparent = colorTransparent, tip = setToolTipFunc })
            if chosenPreview ~= appSettings.scriptBrowserPreviewView then
                appSettings.scriptBrowserPreviewView = chosenPreview
                saveAppSettings()
            end

            -- How the web surface lays a script out, where that is what is being looked
            -- at. Set on every script SELECTED rather than on the one the preview shows:
            -- somebody laying out a library picks the lot and lays them out together,
            -- which is a click instead of a click per script. The layout belongs to the
            -- script and is stored with it, so a track opened later looks the same.
            --
            -- Handed to the preview rather than drawn here, so it ends up in the corner of
            -- the tablet the surface keeps it in. See drawWeb.
            local laidOutScripts = nil
            if chosenPreview == "web" then
                laidOutScripts = {}
                for _, script in ipairs(selectedScriptsInOrder()) do
                    if script.mapName and script.mapName ~= "" then
                        laidOutScripts[#laidOutScripts + 1] = script.mapName
                    end
                end
                if #laidOutScripts == 0 and focusedScript and focusedScript.mapName then
                    laidOutScripts[1] = focusedScript.mapName
                end
            end

            -- Down to where the scripts start on the other side, so that the first thing
            -- said about a script sits level with the first script in the list.
            --
            -- Taken up by an item of that height rather than by moving the cursor: moving
            -- it past the bottom of a child does not grow the child, and ImGui says so at
            -- EndChild -- "code uses SetCursorPos() to extend window boundaries, submit an
            -- item e.g. Dummy() afterwards". A Dummy IS that item, so the space is claimed
            -- and the boundary grows with it.
            if scriptsListTopY then
                local _, previewTopY = reaper.ImGui_GetCursorScreenPos(ctx)
                local gap = scriptsListTopY - previewTopY
                if gap > 0 then reaper.ImGui_Dummy(ctx, 1, gap) end
            end

            if focusedScript then
                local mapping = focusedScript.mapping
                local tableInfo = focusedScript.tableInfo
                local instrumentSettings = focusedScript.instrumentSettings
                local mapName = focusedScript.mapName
                local creatorVersion = focusedScript.creatorVersion
                local time = focusedScript.genTime
                --reaper.ShowConsoleMsg(tostring(time) .. "\n")
                local readable_time = time and time ~= " " and os.date("%Y-%m-%d %H:%M:%S", time) or ""

                function infoButtons(value, forceText)
                    reaper.ImGui_TextColored(ctx, colorGrey, value .. ":")
                    reaper.ImGui_SameLine(ctx)
                    reaper.ImGui_TextWrapped(ctx,
                        forceText and forceText or (instrumentSettings and instrumentSettings[value]))
                end

                reaper.ImGui_AlignTextToFramePadding(ctx)

                -- What the scripts in the selection say about themselves, and what has
                -- been typed over it but not yet written.
                local chosen = selectedScriptsInOrder()
                if #chosen == 0 then chosen = { focusedScript } end
                local common, mixed, missingField = script_metadata.common(chosen)
                local requiredToShare = {}
                for _, name in ipairs(script_metadata.requiredToShare) do requiredToShare[name] = true end
                pendingMetadata = pendingMetadata or {}

                --reaper.ImGui_Separator(ctx)
                local tblFlags = nil --reaper.ImGui_TableFlags_SizingFixedFit()
                local previewNames = { "Name", "Creator", "Vendor", "Product", "Patch", "Info", "Creator Version", "Date" }
                if reaper.ImGui_BeginTable(ctx, 'tablenames', 2, tblFlags, widthOfChild) then
                    reaper.ImGui_TableSetupColumn(ctx, 'name', reaper.ImGui_TableColumnFlags_WidthFixed())
                    for column, name in ipairs(previewNames) do
                        local forceText
                        if name == "Name" then
                            forceText = (#chosen > 1) and (#chosen .. " scripts selected") or mapName
                        end
                        if name == "Creator Version" then
                            forceText = (#chosen > 1) and "" or creatorVersion
                        end
                        if name == "Date" then
                            forceText = (#chosen > 1) and "" or readable_time
                        end

                        reaper.ImGui_TableNextRow(ctx)

                        reaper.ImGui_TableNextColumn(ctx)

                        reaper.ImGui_TextColored(ctx, colorGrey, name .. ":")
                        reaper.ImGui_TableNextColumn(ctx)

                        if script_metadata.isField[name] and isLocal then
                            -- The five a script says about itself and the generated code
                            -- never reads, so they can be changed without regenerating
                            -- anything. Everything else here is either the map's own name
                            -- or something only the generator can say.
                            local staged = pendingMetadata[name]
                            -- What these scripts say between them, and whether saying it
                            -- should be a warning: "Multiple" where they differ,
                            -- "Multiple, some missing" where one of them has nothing, and
                            -- that second one in orange when the field is needed to share.
                            local value, hint, warn = script_metadata.fieldSummary(
                                name, common, mixed, missingField, requiredToShare[name])
                            local shown = staged or value
                            if staged then hint = "" end

                            reaper.ImGui_SetNextItemWidth(ctx, -1)
                            if browserFocusField == "meta:" .. name then
                                reaper.ImGui_SetKeyboardFocusHere(ctx)
                                browserFocusField = nil
                            end
                            local pushedText = false
                            if staged then
                                reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), colorWhite)
                                pushedText = true
                            elseif warn then
                                -- The hint is what is being coloured, since the box itself
                                -- is empty when there is nothing they agree on.
                                reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_TextDisabled(), colorMissing)
                                pushedText = true
                            end
                            local ret, typed = reaper.ImGui_InputTextWithHint(
                                ctx, "##meta" .. name, hint or "", shown)
                            if pushedText then reaper.ImGui_PopStyleColor(ctx) end
                            if reaper.ImGui_IsItemActive(ctx) then
                                browserActiveField = "meta:" .. name
                            end
                            if warn then
                                setToolTipFunc(mixed[name]
                                    and ("Some of these scripts have no " .. name .. ".\n" ..
                                         "They cannot be shared until they do. Type one here to\n" ..
                                         "give it to all of them.")
                                    or ("No " .. name .. " yet. A script cannot be shared without one."),
                                    colorMissing)
                            end
                            if ret then
                                -- Typing it back to what every one of them already says is
                                -- not a change, so the Apply button goes away again.
                                if typed == (common[name] or "") and not mixed[name] then
                                    pendingMetadata[name] = nil
                                else
                                    pendingMetadata[name] = typed
                                end
                            end
                        else
                            reaper.ImGui_TextWrapped(ctx,
                                forceText and forceText or (instrumentSettings and instrumentSettings[name]))
                        end
                    end
                    reaper.ImGui_EndTable(ctx)
                end

                -- Nothing is written until this is pressed, so a half-typed vendor name is
                -- never saved to fifty files.
                --
                -- What is waiting is read before the button is drawn rather than after it.
                -- Pressing it writes them and then forgets them -- applyMetadataToSelection
                -- clears this -- and the tooltip beside it used to ask what was waiting
                -- after that had happened, which stopped the browser on the press.
                local changedNames = {}
                for _, name in ipairs(script_metadata.fields) do
                    if pendingMetadata[name] then changedNames[#changedNames + 1] = name end
                end
                if #changedNames > 0 then
                    -- Pulsing, because it is the one thing on this pane with work waiting
                    -- behind it and it is easy to type into a box and walk away.
                    local pulse = 0.5 + 0.5 * math.sin(reaper.ImGui_GetTime(ctx) * 4)
                    local shade = math.floor(0x44 + pulse * 0x66)
                    local colour = (shade << 24) | (math.floor(0x22 + pulse * 0x33) << 16) | 0x0000FF
                    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), colour)
                    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonHovered(), 0xCC8800FF)
                    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonActive(), 0xFFAA00FF)
                    local label = (#chosen > 1)
                        and ("APPLY NEW DATA TO " .. #chosen .. " SCRIPTS")
                        or "APPLY NEW DATA"
                    if reaper.ImGui_Button(ctx, label, -1, 0) then
                        applyMetadataToSelection()
                    end
                    reaper.ImGui_PopStyleColor(ctx, 3)
                    setToolTipFunc("Write " .. table.concat(changedNames, ", ") .. " to " ..
                        (#chosen > 1 and (#chosen .. " scripts") or "this script") .. ".\n" ..
                        "Nothing else in them is touched.")
                    reaper.ImGui_SameLine(ctx)
                    if reaper.ImGui_Button(ctx, "Revert") then
                        pendingMetadata = nil
                    end
                    setToolTipFunc("Forget what has been typed and show what the scripts say.")
                end
                --[[
                infoButtons("Name", mapName)
                infoButtons("Creator")
                infoButtons("Vendor")
                infoButtons("Product")
                infoButtons("Patch")
                infoButtons("Info")
                ]]

                mappingType = mapping_handling.createTableOrderFromUsedMappings(mapping)
                local columnAmount = #mappingType
                totalItemAmount = (#tableInfo) * (columnAmount)

                local totalArticulations = 0
                local totalLayers = 0
                local layersUsed = {}
                -- WE COULD ADD FILTERS, KEYSWITCHES ETC HERE
                for _, t in ipairs(tableInfo) do
                    if t.Layer and not layersUsed[t.Layer] then
                        layersUsed[t.Layer] = true
                        totalLayers = totalLayers + 1
                    elseif not layersUsed[1] then
                        layersUsed[1] = true
                        totalLayers = totalLayers + 1
                    end
                    if not t.isLane then
                        totalArticulations = totalArticulations + 1
                    end
                end


                --reaper.ImGui_TextColored(ctx, colorGrey, "Articulations: " .. totalArticulations .. " / Layers: " .. totalLayers)

                --if reaper.ImGui_BeginChild(ctx, "tablechild2") then

                tableFlags = --

                    reaper.ImGui_TableFlags_RowBg()
                    | reaper.ImGui_TableFlags_ScrollX()
                    | reaper.ImGui_TableFlags_ScrollY()
                    | reaper.ImGui_TableFlags_Borders()
                    | reaper.ImGui_TableFlags_NoHostExtendX()
                    | reaper.ImGui_TableFlags_NoHostExtendY()
                --| reaper.ImGui_TableFlags_SizingFixedFit()
                --| reaper.ImGui_TableFlags_Resizable()

                -- One of the surfaces in the table's place.
                --
                -- The script is not loaded and is on no track, so what it would look like
                -- is worked out from the map itself -- by the same pass the running script
                -- goes through, so the keys and the layers are the ones it would really
                -- have. Keyed by the file and the time it was generated: the map cannot
                -- change while it is being looked at here, so it is built once per script
                -- rather than once per frame.
                local previewData
                if chosenPreview ~= "table" then
                    previewData = surface_preview.tablesFor(
                        { tableInfo = tableInfo, mapping = mapping, layerInfo = layerInfo,
                          instrumentSettings = instrumentSettings, mapName = mapName,
                          creatorVersion = creatorVersion },
                        tostring(focusedScript.path or mapName) .. "|" ..
                            tostring(focusedScript.genTime), false)
                end

                if previewData then
                    surface_preview.draw(ctx, chosenPreview, previewData,
                        { grey = colorGrey, text = colorWhite,
                          layoutNames = laidOutScripts, tip = setToolTipFunc })
                elseif reaper.ImGui_BeginTable(ctx, 'table1', columnAmount, tableFlags) then
                    reaper.ImGui_TableSetupScrollFreeze(ctx, 1, 1)

                    for _, mappingName in ipairs(mappingType) do
                        local tbSize = _G["tableSize" .. mappingName]
                        if not tbSize then
                            if mapping_handling.getNoteNumber(mappingName) then
                                tbSize = tableSizeNote
                            elseif mapping_handling.getCCNumber(mappingName) then
                                tbSize = tableSizeCC
                                --else
                                --    tbSize = tableSizeOthers
                            end
                        end

                        --reaper.ImGui_TableSetupColumn(ctx, mappingName, reaper.ImGui_TableColumnFlags_WidthFixed(), tbSize)
                    end


                    --reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_TableBgTarget_CellBg(), colorGrey)
                    reaper.ImGui_TableNextRow(ctx) --, reaper.ImGui_TableRowFlags_Headers())
                    --reaper.ImGui_TableHeadersRow(ctx)
                    for column = 1, columnAmount do
                        reaper.ImGui_TableSetColumnIndex(ctx, column - 1)
                        local column_name = mappingType[column]

                        visualColumnName = mapping_handling.getVisualColumnName(column_name)

                        reaper.ImGui_Text(ctx, visualColumnName)
                        reaper.ImGui_TableSetBgColor(ctx, reaper.ImGui_TableBgTarget_CellBg(), colorDarkGrey)
                    end

                    --reaper.ImGui_PopStyleColor(ctx)

                    local previewDrawList = reaper.ImGui_GetWindowDrawList(ctx)
                    for row = 1, #tableInfo do
                        reaper.ImGui_TableNextRow(ctx)
                        for column = 1, columnAmount do
                            reaper.ImGui_TableSetColumnIndex(ctx, column - 1)
                            local columnName = mappingType[column]
                            local text = tableInfo[row][columnName]
                            if tostring(text):match("!!Lane") ~= nil then
                                if columnsToNotUseLanes[columnName] then
                                    local mainLaneRow = mapping_handling.getMainLaneRow(tableInfo, columnName, row)
                                    if tableInfo[mainLaneRow][columnName] then
                                        reaper.ImGui_TextColored(ctx, colorGrey, tableInfo[mainLaneRow][columnName])
                                    end
                                end
                            else
                                previewCell(columnName, row, text, previewDrawList)
                            end
                        end
                    end



                    reaper.ImGui_EndTable(ctx)
                    --end
                    --reaper.ImGui_EndChild(ctx)
                end
            end

            reaper.ImGui_EndChild(ctx)
        end

        --reaper.ImGui_EndGroup(ctx)
        local viewport = false --reaper.ImGui_GetWindowViewport(ctx)
        if viewport then
            local center_x, center_y = reaper.ImGui_Viewport_GetCenter(viewport)
            reaper.ImGui_SetNextWindowPos(ctx, center_x, center_y, reaper.ImGui_Cond_Appearing(), 0.5, 0.5)
        end

        if reaper.ImGui_BeginPopupModal(ctx, "Upload articulation scripts", nil, reaper.ImGui_WindowFlags_AlwaysAutoResize()) then
            local ready = scriptsReadyToUpload()
            reaper.ImGui_TextColored(ctx, colorGrey, #ready == 1
                and "This will share one script to the database:"
                or ("This will share " .. #ready .. " scripts to the database:"))
            for i, script in ipairs(ready) do
                if i <= 12 then
                    reaper.ImGui_Text(ctx, "  " .. (script.name or script.mapName or "?"))
                elseif i == 13 then
                    reaper.ImGui_TextColored(ctx, colorGrey, "  and " .. (#ready - 12) .. " more")
                end
            end
            reaper.ImGui_NewLine(ctx)
            reaper.ImGui_TextColored(ctx, colorGrey,
                "Anyone using the Articulation Scripts can then find them.")
            reaper.ImGui_Separator(ctx)

            if reaper.ImGui_Button(ctx, #ready == 1 and 'Share' or 'Share all', 120, 0) or enter then
                uploadCount, uploadFailed = uploadSelectedScripts()
                uploadReported = true
                reaper.ImGui_CloseCurrentPopup(ctx)
            end
            reaper.ImGui_SetItemDefaultFocus(ctx)
            reaper.ImGui_SameLine(ctx)
            if reaper.ImGui_Button(ctx, 'Cancel', 120, 0) or escape then
                reaper.ImGui_CloseCurrentPopup(ctx)
            end
            reaper.ImGui_EndPopup(ctx)
        end

        if metadataReported then
            metadataReported = nil
            popupOkTitle = "Saved"
            local said = (metadataWritten == 1) and "One script was updated."
                or (metadataWritten .. " scripts were updated.")
            if metadataWritten == 0 then said = "Nothing needed changing." end
            if metadataFailed and #metadataFailed > 0 then
                said = said .. "\n\n" .. #metadataFailed .. " could not be written:\n  " ..
                    table.concat(metadataFailed, "\n  ", 1, math.min(#metadataFailed, 8))
            end
            popupOkDescription = said
            reaper.ImGui_OpenPopup(ctx, popupOkTitle)
        end

        -- What happened, said after the popup has closed rather than inside it.
        if uploadReported then
            uploadReported = nil
            popupOkTitle = "Shared to the database"
            local said = (uploadCount == 1) and "One script was shared."
                or (uploadCount .. " scripts were shared.")
            if uploadFailed and #uploadFailed > 0 then
                said = said .. "\n\n" .. #uploadFailed .. " could not be sent:\n  " ..
                    table.concat(uploadFailed, "\n  ", 1, math.min(#uploadFailed, 8))
            end
            popupOkDescription = said
            reaper.ImGui_OpenPopup(ctx, popupOkTitle)
        end
        -- Set by updateCloudLibrary when the button's update did not get the library.
        if libraryUpdateFailed then
            libraryUpdateFailed = nil
            popupOkTitle = "Database not updated"
            popupOkDescription = "The online database could not be read, so the list is as it was."
            reaper.ImGui_OpenPopup(ctx, popupOkTitle)
        end
        if popupOkTitle then
            local center_x, center_y = reaper.ImGui_Viewport_GetCenter(reaper.ImGui_GetWindowViewport(ctx))
            reaper.ImGui_SetNextWindowPos(ctx, center_x, center_y, reaper.ImGui_Cond_Appearing(), 0.5, 0.5)
            if reaper.ImGui_BeginPopupModal(ctx, popupOkTitle, nil, reaper.ImGui_WindowFlags_AlwaysAutoResize()) then
                reaper.ImGui_Text(ctx, popupOkDescription or "")
                reaper.ImGui_Separator(ctx)
                if reaper.ImGui_Button(ctx, 'OK', 120, 0) or enter or escape then
                    popupOkTitle, popupOkDescription = nil, nil
                    reaper.ImGui_CloseCurrentPopup(ctx)
                end
                reaper.ImGui_EndPopup(ctx)
            end
        end

        if reaper.ImGui_BeginPopupModal(ctx, "Delete articulation script", nil, reaper.ImGui_WindowFlags_AlwaysAutoResize()) then
            local doomed = selectedScriptsInOrder()
            reaper.ImGui_TextColored(ctx, colorGrey, #doomed == 1
                and "This will remove:" or ("This will remove " .. #doomed .. " scripts:"))
            for i, script in ipairs(doomed) do
                if i <= 12 then
                    reaper.ImGui_Text(ctx, "  " .. (script.name or script.mapName or "?"))
                elseif i == 13 then
                    reaper.ImGui_TextColored(ctx, colorGrey, "  and " .. (#doomed - 12) .. " more")
                end
            end
            reaper.ImGui_Text(ctx, "Are you sure? This can not be undone")
            reaper.ImGui_Separator(ctx)

            --static int unused_i = 0;
            --ImGui.Combo("Combo", &unused_i, "Delete\0Delete harder\0");

            --ImGui.PushStyleVar(ctx, ImGui.StyleVar_FramePadding, 0, 0)
            --rv,popups.modal.dont_ask_me_next_time =
            --  ImGui.Checkbox(ctx, "Don't ask me next time", popups.modal.dont_ask_me_next_time)
            --ImGui.PopStyleVar(ctx)

            local deleteLabel = (#doomed == 1) and 'Delete' or ('Delete ' .. #doomed)
            if reaper.ImGui_Button(ctx, deleteLabel, 120, 0) or enter then
                -- The one after the last of them is what the list lands on afterwards.
                local focusedScriptIndexAfterDeleting = findPatchIndex(focusedScriptIndex, false)
                scriptAfterDeleting = scripts_to_use[focusedScriptIndexAfterDeleting]
                for _, script in ipairs(doomed) do
                    if script.path then os.remove(script.path) end
                end
                -- The list is read again from disk rather than patched here: removing
                -- several by index shifts the ones after each of them.
                selectedScripts = {}
                selectionAnchor = nil
                focusedScriptIndex = nil
                reloadLocalScript = true
                deletedScript = true
                reaper.ImGui_CloseCurrentPopup(ctx)
            end
            reaper.ImGui_SetItemDefaultFocus(ctx)
            reaper.ImGui_SameLine(ctx)
            if reaper.ImGui_Button(ctx, 'Cancel', 120, 0) or escape then
                reaper.ImGui_CloseCurrentPopup(ctx)
            end
            reaper.ImGui_EndPopup(ctx)
        end


        --reaper.ImGui_PopStyleColor(ctx,3)
        --[[ local docked  = reaper.ImGui_IsWindowDocked(ctx)
        if docked then 
            local hwnd = reaper.JS_Window_Find('Articulation_Script_Browser', true) 
            local isVisible = reaper.JS_Window_IsVisible(hwnd )
            if hwnd and not isVisible then
                if not count_visible_time then count_visible_time = reaper.time_precise() end
                if reaper.time_precise() - count_visible_time > 2 then 
                    open = false
                end
            end
        end
 ]]
        reaper.ImGui_End(ctx)
    end

    modern_ui.ending(ctx)


    if not popupOpen then
        -- The up and down arrows used to be read here as well, at the end of the frame
        -- and whatever was on screen. Each view now reads them itself, against the rows
        -- it is actually showing, and two handlers for one key press fought: the view
        -- moved the selection to the next script and this moved it again, which is why
        -- pressing down lit the next row and then put the selection back. It also indexed
        -- the first of the matching scripts without looking, so a search that matched
        -- nothing stopped the script.
        if scriptAfterDeleting then 
            focusedScriptIndex = findPatchMatching(scriptAfterDeleting)
            scriptAfterDeleting = nil
        end
    end

    if not toolbarSet then
        setToolbarState(true)
        toolbarSet = true
    end

    if open then
        reaper.defer(loop)
    end
end

loop()

reaper.atexit(exit)