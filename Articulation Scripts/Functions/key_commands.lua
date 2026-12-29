-- @noindex
--
-- The Creator's key commands: what each key does, where it is listed, and what the user has
-- made of it.
--
-- Every key the Creator answers to is a command here, with the section it is listed under
-- and the keys it is pressed with by default. Three things read it, and the reason it is one
-- file is that they can no longer disagree: the code that runs a command asks pressed(); the
-- grey "(cmd+s)" beside a button asks shortcutText(); and the key commands window lists the
-- commands, records new keys and takes keys off. Before this, each button carried its own key
-- and wrote out its own label, and a play shortcut whose condition asked for cmd held and not
-- held at once went on being advertised in its tooltip.
--
-- Modelled on ReaFXtive's (reafxtive/core/keymap.lua): a key is a CHORD -- the modifiers held
-- and one key -- and a command has a list of them, the first being the one a label shows.
-- What the user changes is kept per command beside the defaults rather than instead of them,
-- so a command added later arrives with its default, and resetting is forgetting the changes.

local M = {}

--------------------------------------------------------------------------------
-- Modifiers and the platform
--------------------------------------------------------------------------------

-- The modifiers, as REAPER's mouse_cap bits, which are what ReaFXtive keeps its keys in.
-- 4 and 32 are what ImGui calls Mod_Ctrl and Mod_Super, and ImGui swaps those on macOS:
--
--   4   Cmd on macOS; Ctrl on Windows and Linux
--   8   Shift
--   16  Option on macOS; Alt elsewhere
--   32  Ctrl on macOS; the Windows key on Windows, Super on Linux
--
-- So a chord is the same keys pressed in the same places on either system -- the Creator's
-- cmd+s is Ctrl+S on Windows without anything here having to translate it.
M.CMD, M.SHIFT, M.ALT, M.CTRL = 4, 8, 16, 32

function M.platformOf(os)
    os = tostring(os or "")
    if os:find("OSX", 1, true) or os:find("macOS", 1, true) then return "mac" end
    if os:find("Win", 1, true) then return "windows" end
    return "linux"
end

M.platform = M.platformOf(reaper and reaper.GetOS and reaper.GetOS())

-- How each platform names the modifiers, in the order they are written. The Mac's is the
-- order the Creator always wrote them in.
local MODIFIER_NAMES = {
    mac     = { { M.CTRL, "ctrl" }, { M.SHIFT, "shift" }, { M.ALT, "alt" }, { M.CMD, "cmd" } },
    windows = { { M.CMD, "ctrl" }, { M.SHIFT, "shift" }, { M.ALT, "alt" }, { M.CTRL, "win" } },
    linux   = { { M.CMD, "ctrl" }, { M.SHIFT, "shift" }, { M.ALT, "alt" }, { M.CTRL, "super" } },
}

-- The words a chord is read from, per platform. "opt" is the Mac's own name for alt.
local MODIFIER_WORDS = {
    mac     = { cmd = M.CMD, ctrl = M.CTRL, alt = M.ALT, opt = M.ALT, shift = M.SHIFT },
    windows = { ctrl = M.CMD, win = M.CTRL, alt = M.ALT, shift = M.SHIFT },
    linux   = { ctrl = M.CMD, super = M.CTRL, alt = M.ALT, shift = M.SHIFT },
}

-- What a key is called where it is written, by its ImGui name. A letter or a digit is itself.
local KEY_NAMES = {
    UpArrow = "up", DownArrow = "down", LeftArrow = "left", RightArrow = "right",
    Delete = "delete", Backspace = "backspace", Enter = "enter", KeypadEnter = "keypad enter",
    Space = "space", Tab = "tab", Insert = "insert", Home = "home", End = "end",
    PageUp = "page up", PageDown = "page down",
    Minus = "minus", Equal = "equal", KeypadSubtract = "keypad minus", KeypadAdd = "keypad plus",
    KeypadMultiply = "keypad *", KeypadDivide = "keypad /", KeypadDecimal = "keypad .",
    Comma = ",", Period = ".", Slash = "/", Semicolon = ";", Apostrophe = "'",
    LeftBracket = "[", RightBracket = "]", Backslash = "\\", GraveAccent = "`",
}

function M.keyName(key)
    if KEY_NAMES[key] then return KEY_NAMES[key] end
    local pad = tostring(key):match("^Keypad(%d)$")
    if pad then return "keypad " .. pad end
    return tostring(key):lower()
end

-- A chord as the Creator writes it: "cmd+shift+v", "ctrl+alt+up".
function M.chordText(chord, platform)
    if not chord or not chord.k then return "" end
    local parts = {}
    for _, modifier in ipairs(MODIFIER_NAMES[platform or M.platform] or MODIFIER_NAMES.linux) do
        if ((chord.m or 0) & modifier[1]) ~= 0 then parts[#parts + 1] = modifier[2] end
    end
    parts[#parts + 1] = M.keyName(chord.k)
    return table.concat(parts, "+")
end

-- A chord as it is written in a file and in the list of defaults: the platform's words for
-- the modifiers and ImGui's name for the key, so it reads back exactly. "cmd+shift+V".
function M.chordSpec(chord, platform)
    local parts = {}
    for _, modifier in ipairs(MODIFIER_NAMES[platform or M.platform] or MODIFIER_NAMES.linux) do
        if ((chord.m or 0) & modifier[1]) ~= 0 then parts[#parts + 1] = modifier[2] end
    end
    parts[#parts + 1] = chord.k
    return table.concat(parts, "+")
end

-- The other way: "cmd+shift+V" read with one platform's words. nil for anything that is not
-- exactly a chord -- no key, two keys, or a word that is no modifier.
function M.parse(text, platform)
    local words = MODIFIER_WORDS[platform or "mac"]
    if type(text) ~= "string" or not words then return nil end
    local m, key = 0, nil
    for part in text:gmatch("[^+]+") do
        local bit = words[part:lower()]
        if bit then
            m = m | bit
        elseif key then
            return nil
        else
            key = part
        end
    end
    if not key or not key:match("^[%w]+$") then return nil end
    return { m = m, k = key }
end

local function sameChord(a, b)
    return a and b and a.m == b.m and a.k == b.k
end

--------------------------------------------------------------------------------
-- The commands
--------------------------------------------------------------------------------

-- Every command, in the sections the window lists them under. The defaults are written as a
-- Mac user presses them; see defaultsFor for what Windows and Linux are given.
--
-- `scope` is where a command can be pressed, and decides which commands may share a key:
--
--   global          anywhere in the Creator's window
--   mappings        the Mappings tab
--   settings        the Settings tab
--   iconPicker      while the icon picker is up -- and then nothing else is (see frame)
--   saveDialog, overwriteDialog, importDialog   inside that dialog
--
-- Two commands meet when they can be pressed at the same time, and a key is only ever one
-- command's where they meet: the same scope; a tab's and a global one; and a dialog's and
-- the window's, as the window behind a dialog goes on answering its keys. Two dialogs are
-- never up at once, and nothing but the picker answers while it is up.
local SECTIONS = {
    { name = "Window", scope = "global", commands = {
        { id = "window.close",      label = "Close the Creator",              keys = { "cmd+W" } },
        { id = "window.autoResize", label = "Auto resize the window to the table", keys = { "cmd+shift+R" } },
        -- The tabs, numbered in the order they sit. Notation is a development tab nobody
        -- else has, so it comes after the rest rather than pushing Sharing's number along
        -- for a tab that is not there.
        { id = "tab.mappings",      label = "Mappings tab",                   keys = { "cmd+alt+1" } },
        { id = "tab.settings",      label = "Instrument settings tab",        keys = { "cmd+alt+2" } },
        { id = "tab.dynamicLayers", label = "Dynamic layers tab",             keys = { "cmd+alt+3" } },
        { id = "tab.sharing",       label = "Sharing tab",                    keys = { "cmd+alt+4" } },
        { id = "tab.notation",      label = "Notation tab",                   keys = { "cmd+alt+5" } },
    } },
    { name = "Map", scope = "global", commands = {
        { id = "map.rename",            label = "Rename the map",             keys = { "cmd+R" } },
        { id = "map.new",               label = "New map",                    keys = { "cmd+shift+N" } },
        { id = "map.editFirstSelected", label = "Edit the map on the first selected track", keys = { "cmd+E" } },
        { id = "map.open",              label = "Open a map",                 keys = { "cmd+O" } },
        { id = "map.folder",            label = "Show the maps folder",       keys = { "cmd+F" } },
        { id = "map.save",              label = "Save the map",               keys = { "cmd+S" } },
        { id = "map.importClipboard",   label = "Import the clipboard",       keys = { "cmd+shift+V" } },
    } },
    { name = "Articulations", scope = "mappings", commands = {
        -- On Windows the Mac's ctrl is alt (defaultsFor), which would make this and the
        -- single one the same key. It keeps its own with shift.
        { id = "art.add",         label = "Add an articulation",               keys = { "cmd+ctrl+A" } },
        { id = "art.addMultiple", label = "Add several articulations",         keys = { "cmd+ctrl+alt+A" },
          other = { "ctrl+alt+shift+A" } },
        { id = "art.duplicate",   label = "Duplicate",                         keys = { "cmd+D" } },
        { id = "art.addLane",     label = "Add a filter lane",                 keys = { "cmd+L" } },
        { id = "art.toggleLane",  label = "Articulation <> lane",              keys = { "cmd+ctrl+L" } },
        { id = "art.play",        label = "Play the selected articulation",    keys = { "cmd+ctrl+P" } },
        { id = "art.ocr",         label = "Read text off the screen (OCR)",    keys = { "cmd+shift+O" } },
    } },
    { name = "Rows", scope = "mappings", commands = {
        { id = "rows.selectAll",     label = "Select all rows",               keys = { "cmd+shift+A" } },
        { id = "rows.moveUp",        label = "Move the selected rows up",     keys = { "cmd+alt+UpArrow" } },
        { id = "rows.moveDown",      label = "Move the selected rows down",   keys = { "cmd+alt+DownArrow" } },
        -- Delete is forward delete, fn+delete on a Mac laptop, and on purpose: Backspace
        -- is taken by too much else in the window. There is no command for deleting a
        -- column; the X on its heading and the cross in its panel do that.
        { id = "rows.delete",        label = "Delete the selected rows",      keys = { "cmd+Delete" } },
        { id = "edit.undo",          label = "Undo",                          keys = { "cmd+ctrl+Z" } },
        { id = "edit.redo",          label = "Redo",                          keys = { "cmd+ctrl+shift+Z" } },
    } },
    -- The options a selection is filled in with, by where they are in the list: a column's
    -- first option is option 1 whatever it is called. Notes held is never in a list with six
    -- options in it -- it is the Note column's, which has five -- so it may share the sixth.
    { name = "Options for a selection", scope = "mappings", commands = {
        { id = "options.1", label = "Option 1", keys = { "cmd+1" } },
        { id = "options.2", label = "Option 2", keys = { "cmd+2" } },
        { id = "options.3", label = "Option 3", keys = { "cmd+3" } },
        { id = "options.4", label = "Option 4", keys = { "cmd+4" } },
        { id = "options.5", label = "Option 5", keys = { "cmd+5" } },
        { id = "options.6", label = "Option 6", keys = { "cmd+6" }, shares = { "options.notesHeld" } },
        { id = "options.notesHeld", label = "Notes held on or off", keys = { "cmd+6" },
          shares = { "options.6" } },
    } },
    -- The buttons that add a column, read from the column registry (features.lua) where each
    -- column keeps its button. One section per panel, named as the panel is.
    { name = "Mappings",          scope = "mappings", panel = "mappings" },
    { name = "Filter incoming",   scope = "mappings", panel = "filters" },
    { name = "Extras",            scope = "mappings", panel = "extras" },
    { name = "Organize and look", scope = "mappings", panel = "look" },
    { name = "Realtime (Settings tab)", scope = "settings", commands = {
        { id = "realtime.controller", label = "Realtime controller", keys = { "ctrl+C" } },
        { id = "realtime.note",       label = "Realtime note",       keys = { "ctrl+N" } },
        { id = "realtime.velocity",   label = "Realtime velocity",   keys = { "ctrl+V" } },
        { id = "realtime.channel",    label = "Realtime channel",    keys = { "ctrl+X" } },
    } },
    { name = "Tracks", scope = "global", commands = {
        { id = "tracks.addScript", label = "Add the script to the selected tracks", keys = { "cmd+P" } },
        { id = "tracks.update",    label = "Update the script on its tracks",      keys = { "cmd+U" } },
        { id = "tracks.embedUi",   label = "Embed the UI in the TCP",              keys = { "cmd+T" } },
        { id = "tracks.uiSmaller", label = "Embedded UI text smaller",
          keys = { "cmd+Minus", "cmd+KeypadSubtract" } },
        { id = "tracks.uiBigger",  label = "Embedded UI text bigger",              keys = { "cmd+KeypadAdd" } },
    } },
    { name = "Icon picker", scope = "iconPicker", commands = {
        { id = "icon.find", label = "Find the icon the name asks for", keys = { "cmd+F" } },
        { id = "icon.none", label = "No icon",                          keys = { "cmd+N" } },
    } },
    -- Enter and escape answer every dialog as well, and are not listed: they are what a
    -- dialog is answered with anywhere.
    { name = "Dialogs", commands = {
        { id = "dialog.save",         label = "Save, when asked about unsaved changes",
          keys = { "S", "cmd+Enter" }, scope = "saveDialog" },
        { id = "dialog.overwrite",    label = "Overwrite the file",            keys = { "O" },
          scope = "overwriteDialog" },
        { id = "dialog.uniqueFile",   label = "Save it as a file of its own",  keys = { "U" },
          scope = "overwriteDialog" },
        { id = "dialog.cancel",       label = "Cancel",                        keys = { "C" },
          scope = { "overwriteDialog", "importDialog" } },
        { id = "dialog.openSelected", label = "Open the selected bank",        keys = { "Enter" },
          scope = "importDialog" },
        { id = "dialog.generateAll",  label = "Generate scripts for every bank", keys = { "cmd+Enter" },
          scope = "importDialog" },
    } },
}

-- The column registry, asked for lazily: it is a module of its own and the tests hand in
-- one of their own.
local featuresModule
function M.setFeatures(features) featuresModule = features; M.reload() end
local function features()
    if featuresModule == nil then
        local ok, loaded = pcall(require, "features")
        featuresModule = ok and loaded or false
    end
    return featuresModule or nil
end

-- A column button's own key, written the way the defaults are.
local function buttonSpec(button)
    local parts = {}
    if button.ctrl then parts[#parts + 1] = "ctrl" end
    if button.shift then parts[#parts + 1] = "shift" end
    if button.alt then parts[#parts + 1] = "alt" end
    if button.cmd then parts[#parts + 1] = "cmd" end
    parts[#parts + 1] = button.key
    return table.concat(parts, "+")
end

-- The id a column's button is pressed through. The same in features.buttons, which hands it
-- to the Creator with the rest of the button.
function M.columnCommand(columnKey)
    return "columns." .. tostring(columnKey)
end

local sectionsCache, byId

function M.reload()
    sectionsCache, byId = nil, nil
end

-- The sections, with the column sections filled in from the registry.
function M.sections()
    if sectionsCache then return sectionsCache end
    local out = {}
    byId = {}
    for _, section in ipairs(SECTIONS) do
        local copy = { name = section.name, commands = {} }
        local list = section.commands or {}
        if section.panel then
            -- In the order the panel draws them, which buttons() is the one to say.
            list = {}
            local registry = features()
            local buttons = registry and registry.buttons and registry.buttons(section.panel) or {}
            for _, button in ipairs(buttons) do
                list[#list + 1] = {
                    id = M.columnCommand(button.triggerName),
                    label = "Add " .. tostring(button.name),
                    keys = button.key and { buttonSpec(button) } or {},
                }
            end
        end
        for _, command in ipairs(list) do
            local one = {
                id = command.id, label = command.label, keys = command.keys, other = command.other,
                shares = command.shares, section = section.name,
                scope = command.scope or section.scope or "global",
            }
            if type(one.scope) ~= "table" then one.scope = { one.scope } end
            copy.commands[#copy.commands + 1] = one
            byId[one.id] = one
        end
        out[#out + 1] = copy
    end
    sectionsCache = out
    return out
end

function M.command(id)
    if not byId then M.sections() end
    return byId[id]
end

-- What a command is pressed with by default, on this platform.
--
-- The Mac's own, on the Mac. Elsewhere the Mac's ctrl -- the 32 bit -- would be the Windows
-- key, and Windows keeps most of those for itself: win+l locks the machine, win+d shows the
-- desktop, win+e opens Explorer. So it is alt there instead, which is what Windows has for a
-- third modifier, and cmd is Ctrl with no help from here. A command whose two would come
-- out the same says what it is given instead (`other`, written in Windows' words).
function M.defaultsFor(command, platform)
    platform = platform or M.platform
    local out = {}
    if platform ~= "mac" and command.other then
        for _, spec in ipairs(command.other) do
            out[#out + 1] = M.parse(spec, "windows")
        end
        return out
    end
    for _, spec in ipairs(command.keys or {}) do
        local chord = M.parse(spec, "mac")
        if chord and platform ~= "mac" and (chord.m & M.CTRL) ~= 0 then
            chord.m = (chord.m & ~M.CTRL) | M.ALT
        end
        out[#out + 1] = chord
    end
    return out
end

--------------------------------------------------------------------------------
-- What the user has made of them
--------------------------------------------------------------------------------

-- Where the changes are kept, and who is told when they change. The Creator keeps them in
-- appSettings.keyCommands and saves them with the rest of its settings: a function returning
-- the table, because appSettings itself is read again now and then.
local storeOf = function() return {} end
local changed = function() end

function M.use(getStore, onChange)
    storeOf = getStore or storeOf
    changed = onChange or changed
end

local function store()
    local s = storeOf()
    return type(s) == "table" and s or {}
end

-- A stored list as chords, leaving out anything that is not one.
local function cleanList(list)
    local out = {}
    for _, chord in ipairs(type(list) == "table" and list or {}) do
        -- An integer however it was read back: 4.0 is 4, and 4.5 is nothing. A number, too:
        -- math.tointeger would make the text "4" one, and no file of ours says that.
        local m = type(chord) == "table" and type(chord.m) == "number" and math.tointeger(chord.m)
        if m and type(chord.k) == "string" then
            out[#out + 1] = { m = m, k = chord.k }
        end
    end
    return out
end

-- The keys a command is pressed with now: what the user gave it, or its defaults.
function M.get(id)
    local command = M.command(id)
    if not command then return {} end
    local own = store()[id]
    if own ~= nil then return cleanList(own) end
    return M.defaultsFor(command)
end

function M.first(id)
    return M.get(id)[1]
end

local function sameList(a, b)
    if #a ~= #b then return false end
    for i = 1, #a do
        if not sameChord(a[i], b[i]) then return false end
    end
    return true
end

-- A command's keys, kept only where they differ from its defaults -- so a command whose
-- defaults change later goes on getting them unless somebody chose otherwise.
local function keep(id, list)
    local s = storeOf()
    if type(s) ~= "table" then return end
    local command = M.command(id)
    if command and sameList(list, M.defaultsFor(command)) then
        s[id] = nil
    else
        s[id] = list
    end
end

local function contains(list, value)
    for _, one in ipairs(list or {}) do
        if one == value then return true end
    end
    return false
end

-- Whether two commands can be pressed at the same time, and so cannot share a key.
local TAB_SCOPES = { mappings = true, settings = true }
local WINDOW_SCOPES = { global = true, mappings = true, settings = true }
local DIALOG_SCOPES = { saveDialog = true, overwriteDialog = true, importDialog = true }

local function scopesMeet(sa, sb)
    if sa == sb then return true end
    if sa == "global" and TAB_SCOPES[sb] then return true end
    if sb == "global" and TAB_SCOPES[sa] then return true end
    if DIALOG_SCOPES[sa] and WINDOW_SCOPES[sb] then return true end
    if DIALOG_SCOPES[sb] and WINDOW_SCOPES[sa] then return true end
    return false
end

function M.meet(a, b)
    if not a or not b or a.id == b.id then return false end
    if contains(a.shares, b.id) or contains(b.shares, a.id) then return false end
    for _, sa in ipairs(a.scope) do
        for _, sb in ipairs(b.scope) do
            if scopesMeet(sa, sb) then return true end
        end
    end
    return false
end

-- Whether a command can be pressed in a scope.
local function inScope(command, scope)
    return command ~= nil and contains(command.scope, scope)
end

-- A key for a command. Taken off every command it meets that had it, the way ReaFXtive
-- does: the newest answer is the one meant, and two commands on one key would each be
-- half-pressed.
function M.add(id, chord)
    local command = M.command(id)
    if not command or not chord or not chord.k then return false end
    for _, section in ipairs(M.sections()) do
        for _, other in ipairs(section.commands) do
            if M.meet(command, other) then
                local list = M.get(other.id)
                local kept = {}
                for _, c in ipairs(list) do
                    if not sameChord(c, chord) then kept[#kept + 1] = c end
                end
                if #kept ~= #list then keep(other.id, kept) end
            end
        end
    end
    -- A key the command has already stays where it is in its list: moved to the end, the
    -- first key -- the one its label shows -- would change for asking for one it had.
    local list, had = M.get(id), false
    for _, c in ipairs(list) do
        if sameChord(c, chord) then had = true end
    end
    if not had then list[#list + 1] = { m = chord.m, k = chord.k } end
    keep(id, list)
    changed()
    return true
end

function M.remove(id, index)
    local list = M.get(id)
    if not list[index] then return false end
    table.remove(list, index)
    keep(id, list)
    changed()
    return true
end

-- Every command back to its defaults.
function M.resetAll()
    local s = storeOf()
    if type(s) == "table" then
        for id in pairs(s) do s[id] = nil end
    end
    changed()
end

-- Which commands that meet this one have one of its keys: { { id, label, chord } }. Only
-- possible through an import, or a default that clashes -- adding a key takes it off the
-- others -- and said in the window where it is.
function M.conflicts(id)
    local command = M.command(id)
    local out = {}
    if not command then return out end
    local mine = M.get(id)
    for _, section in ipairs(M.sections()) do
        for _, other in ipairs(section.commands) do
            if M.meet(command, other) then
                for _, c in ipairs(M.get(other.id)) do
                    for _, m in ipairs(mine) do
                        if sameChord(c, m) then
                            out[#out + 1] = { id = other.id, label = other.label, chord = c }
                        end
                    end
                end
            end
        end
    end
    return out
end

--------------------------------------------------------------------------------
-- The labels
--------------------------------------------------------------------------------

-- The grey "(cmd+s)" beside a button: the command's first key, or nil with none.
function M.shortcutText(id)
    local chord = M.first(id)
    return chord and ("(" .. M.chordText(chord) .. ")") or nil
end

-- Text with the command's first key after it in brackets, or the text alone with none.
function M.withShortcut(text, id)
    local shortcut = M.shortcutText(id)
    return shortcut and (text .. " " .. shortcut) or text
end

-- The first key, bare -- for a sentence that says it: "Use cmd+alt+1 to select the tab".
-- nil with none, so the sentence can be left out rather than naming nothing.
function M.firstText(id)
    local chord = M.first(id)
    return chord and M.chordText(chord) or nil
end

-- "Use cmd+alt+1 to select tab", or nil when the command has no key to name.
function M.useText(id, what)
    local first = M.firstText(id)
    return first and ("Use " .. first .. " to " .. what) or nil
end

-- A dialog button's tip: "Press o or enter on the keyboard" -- the command's first key, and
-- the key the dialog answers to whatever the commands say (enter, escape). nil with neither.
function M.pressTip(id, also)
    local keys = {}
    keys[#keys + 1] = M.firstText(id)
    keys[#keys + 1] = also
    if #keys == 0 then return nil end
    return "Press " .. table.concat(keys, " or ") .. " on the keyboard"
end

--------------------------------------------------------------------------------
-- Pressing them
--------------------------------------------------------------------------------

local frameState = { ctx = nil, mods = 0, typed = false }
local keyValues = {}

local function keyValue(name)
    if keyValues[name] == nil then
        local fn = reaper["ImGui_Key_" .. tostring(name)]
        local ok, value = false, nil
        if type(fn) == "function" then ok, value = pcall(fn) end
        keyValues[name] = (ok and type(value) == "number") and value or false
    end
    return keyValues[name] or nil
end

local function modsNow(ctx)
    local m = 0
    if reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Mod_Ctrl()) then m = m | M.CMD end
    if reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Mod_Shift()) then m = m | M.SHIFT end
    if reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Mod_Alt()) then m = m | M.ALT end
    if reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Mod_Super()) then m = m | M.CTRL end
    return m
end

-- Once a frame, before anything asks whether a command was pressed.
--
-- A key that typed a character into a field this frame was typing, and is no command. That
-- is what keeps AltGr off the commands on Windows: AltGr is ctrl and alt held together, so
-- typing @ on a Danish keyboard is ctrl+alt+2 to ImGui, and would select the Settings tab
-- from the middle of a name. On the Mac cmd types nothing, so nothing there is lost.
--
-- `only` is a scope that has the keyboard to itself this frame: the icon picker, while it is
-- up. Its own commands answer and nothing else does -- it reads plain letters into its
-- search and has keys of its own, and the table underneath would answer them as well.
function M.frame(ctx, only)
    frameState.ctx = ctx
    frameState.mods = modsNow(ctx)
    frameState.only = only
    local typed = false
    if reaper.ImGui_IsAnyItemActive(ctx) then
        local ok, char = reaper.ImGui_GetInputQueueCharacter(ctx, 0)
        typed = (ok and tonumber(char) and tonumber(char) >= 32) and true or false
    end
    frameState.typed = typed
end

-- Whether a command may answer this frame at all. Not while the window is recording a key
-- or listening for one: the key is the window's then, and finding out what cmd+w does must
-- not close the Creator.
local function answering(id)
    if M.recording or M.listening or frameState.typed then return false end
    return not frameState.only or inScope(M.command(id), frameState.only)
end

-- Whether the command was pressed this frame: one of its keys went down with exactly its
-- modifiers held. Exactly, so cmd+ctrl+shift+z is redo and not undo as well.
function M.pressed(id)
    local ctx = frameState.ctx
    if not ctx or not answering(id) then return false end
    for _, chord in ipairs(M.get(id)) do
        if chord.m == frameState.mods then
            local key = keyValue(chord.k)
            if key and reaper.ImGui_IsKeyPressed(ctx, key, false) then return true end
        end
    end
    return false
end

-- The same for a key coming up, for the commands that have always gone on release.
function M.released(id)
    local ctx = frameState.ctx
    if not ctx or not answering(id) then return false end
    for _, chord in ipairs(M.get(id)) do
        if chord.m == frameState.mods then
            local key = keyValue(chord.k)
            if key and reaper.ImGui_IsKeyReleased(ctx, key) then return true end
        end
    end
    return false
end

-- Whether a key of the command came up, whatever is held: what ends a command that lasts as
-- long as its key is down. The modifiers are often let go first, and an articulation that
-- played until its exact chord came up again would go on playing.
function M.keyReleased(id)
    local ctx = frameState.ctx
    if not ctx then return false end
    for _, chord in ipairs(M.get(id)) do
        local key = keyValue(chord.k)
        if key and reaper.ImGui_IsKeyReleased(ctx, key) then return true end
    end
    return false
end

--------------------------------------------------------------------------------
-- Recording a key
--------------------------------------------------------------------------------

M.recording = nil

-- The keys a command can be given: every key ImGui knows, but the modifiers, the mouse and
-- the gamepad -- and escape, which is how a recording is called off.
local allKeysCache
local function bindable(name)
    return not (name:find("Ctrl", 1, true) or name:find("Shift", 1, true)
        or name:find("Alt", 1, true) or name:find("Super", 1, true)
        or name:find("Mod", 1, true) or name:find("Menu", 1, true)
        or name:find("^Mouse") or name:find("^Gamepad")
        or name == "None" or name == "Escape")
end

function M.allKeys()
    if allKeysCache then return allKeysCache end
    allKeysCache = {}
    for fname, fn in pairs(reaper) do
        local name = type(fname) == "string" and fname:match("^ImGui_Key_(.+)$")
        if name and type(fn) == "function" and bindable(name) then
            local ok, value = pcall(fn)
            if ok and type(value) == "number" then
                allKeysCache[#allKeysCache + 1] = { name = name, value = value }
            end
        end
    end
    table.sort(allKeysCache, function(a, b) return a.name < b.name end)
    return allKeysCache
end

function M.startRecording(id)
    if M.command(id) then
        M.listening = nil
        M.recording = { id = id }
    end
end

function M.cancelRecording()
    M.recording = nil
end

-- Every frame while recording: the first key to go down, with whatever is held at that
-- moment, is the command's new key. Escape calls it off.
function M.updateRecording(ctx)
    local rec = M.recording
    if not rec then return end
    if reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Escape(), false) then
        M.recording = nil
        return
    end
    local mods = modsNow(ctx)
    for _, key in ipairs(M.allKeys()) do
        if reaper.ImGui_IsKeyPressed(ctx, key.value, false) then
            M.recording = nil
            M.add(rec.id, { m = mods, k = key.name })
            return
        end
    end
end

--------------------------------------------------------------------------------
-- Listening for a key
--------------------------------------------------------------------------------

-- Which command a key is, found by pressing it: what REAPER's action list does with Find
-- shortcut. Recording the other way round -- the key is looked up rather than given to a
-- command, and every command that has it is lit up in the window. It goes on listening,
-- key after key, until escape or the button stops it, so a keyboard can be gone through
-- without a click between keys.
--
-- No command answers while it listens (see answering): finding out what cmd+w does must
-- not close the Creator.
M.listening = nil

function M.startListening()
    M.recording = nil
    M.listening = {}
end

function M.stopListening()
    M.listening = nil
end

-- Every command that has the key, in the order the window lists them, whatever their
-- scope: a key can be the window's in one place and a dialog's in another, and both are
-- what it does.
function M.commandsWith(chord)
    local found = {}
    if not chord or not chord.k then return found end
    for _, section in ipairs(M.sections()) do
        for _, command in ipairs(section.commands) do
            for _, c in ipairs(M.get(command.id)) do
                -- Once a command, however many times it has the key: an imported file
                -- can give it the same key twice.
                if sameChord(c, chord) then
                    found[#found + 1] = command
                    break
                end
            end
        end
    end
    return found
end

-- Every frame while listening: the key that went down, with whatever is held at that moment,
-- and every command that has it. Escape stops it.
function M.updateListening(ctx)
    local listen = M.listening
    if not listen then return end
    if reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Escape(), false) then
        M.listening = nil
        return
    end
    local pressed
    for _, key in ipairs(M.allKeys()) do
        if reaper.ImGui_IsKeyPressed(ctx, key.value, false) then
            pressed = { m = modsNow(ctx), k = key.name }
            break
        end
    end
    if pressed then listen.chord = pressed end
    -- Looked up every frame rather than once, so a key taken off a command, or given to
    -- one, while it listens is shown as it is now.
    listen.found = M.commandsWith(listen.chord)
    -- Brought into view on the frame it is found, and then left wherever the list is
    -- scrolled to.
    if pressed then listen.scroll = #listen.found > 0 end
end

-- Whether a command is one the last key listened for belongs to.
function M.found(id)
    local listen = M.listening
    for _, command in ipairs(listen and listen.found or {}) do
        if command.id == id then return true end
    end
    return false
end

--------------------------------------------------------------------------------
-- Export and import
--------------------------------------------------------------------------------

M.FORMAT = "Saxmand Articulation Script Creator key commands"

local function jsonModule()
    local ok, json = pcall(require, "json")
    return ok and json or nil
end

-- Every command's keys, in the words of the platform they were written on -- the file says
-- which -- so cmd+s written on a Mac is ctrl+s read on Windows: the same place on the
-- keyboard, which is how the bits already are.
function M.exportTable()
    local commands = {}
    for _, section in ipairs(M.sections()) do
        for _, command in ipairs(section.commands) do
            local list = {}
            for _, chord in ipairs(M.get(command.id)) do
                list[#list + 1] = M.chordSpec(chord, M.platform)
            end
            commands[command.id] = list
        end
    end
    return { format = M.FORMAT, version = 1, platform = M.platform, commands = commands }
end

function M.exportText()
    local json = jsonModule()
    return json and json.encodeToJson(M.exportTable()) or nil
end

-- A file read back. Every command it names gets exactly the keys it says; a command it does
-- not name is one added after it was written, and has its defaults. Returns ok, and what to
-- say about it.
function M.importTable(data)
    if type(data) ~= "table" or data.format ~= M.FORMAT or type(data.commands) ~= "table" then
        return false, "That is not a key commands file from the Creator."
    end
    local platform = MODIFIER_WORDS[data.platform] and data.platform or "mac"
    local lists, unknown, unread = {}, 0, 0
    for id, specs in pairs(data.commands) do
        if M.command(id) then
            local list = {}
            for _, spec in ipairs(type(specs) == "table" and specs or {}) do
                local chord = M.parse(spec, platform)
                if chord then list[#list + 1] = chord else unread = unread + 1 end
            end
            lists[id] = list
        else
            unknown = unknown + 1
        end
    end
    local s = storeOf()
    if type(s) == "table" then
        for id in pairs(s) do s[id] = nil end
    end
    for id, list in pairs(lists) do keep(id, list) end
    changed()
    local said = "Key commands imported."
    if unknown > 0 then said = said .. " " .. unknown .. " command(s) the Creator no longer has were left out." end
    if unread > 0 then said = said .. " " .. unread .. " key(s) could not be read." end
    return true, said
end

function M.importText(text)
    local json = jsonModule()
    if not json then return false, "The json module is missing." end
    local ok, data = pcall(json.decodeFromJson, text or "")
    if not ok then return false, "That file could not be read." end
    return M.importTable(data)
end

--------------------------------------------------------------------------------
-- The window
--------------------------------------------------------------------------------

M.FILE_NAME = "articulation_creator_key_commands"

local windowSaid

local function exportToFile()
    local folder = reaper.GetResourcePath() .. "/Scripts/"
    local _, path = reaper.JS_Dialog_BrowseForSaveFile("Export key commands", folder,
        M.FILE_NAME, "JSON\0*.json\0All files\0*.*\0")
    if not path or path == "" then return end
    if not path:match("%.json$") then path = path .. ".json" end
    local text = M.exportText()
    local file = text and io.open(path, "w")
    if not file then
        windowSaid = "Could not write " .. path
        return
    end
    file:write(text)
    file:close()
    windowSaid = "Exported to " .. path
end

local function importFromFile()
    local folder = reaper.GetResourcePath() .. "/Scripts/"
    local _, path = reaper.JS_Dialog_BrowseForOpenFiles("Import key commands", folder, "",
        "JSON\0*.json\0All files\0*.*\0", false)
    if not path or path == "" then return end
    local file = io.open(path, "r")
    if not file then
        windowSaid = "Could not read " .. path
        return
    end
    local text = file:read("a")
    file:close()
    M.cancelRecording()
    local _, said = M.importText(text)
    windowSaid = said
end

M.CONFLICT_COLOR = 0xE05050FF
M.DIM_COLOR = 0x777777FF
-- What listening found: the row of each command the key is, and what is said above the list.
M.FOUND_COLOR = 0x6FA8FFFF
M.FOUND_ROW_COLOR = 0x3D6FD666

-- One command's keys: each a button that takes it off, then + to record another.
local function keyButtons(ctx, command, tip)
    for i, chord in ipairs(M.get(command.id)) do
        if reaper.ImGui_SmallButton(ctx, M.chordText(chord) .. "##key" .. command.id .. i) then
            M.remove(command.id, i)
            return
        end
        if tip then tip("Click to take this key off") end
        reaper.ImGui_SameLine(ctx)
    end
    local rec = M.recording
    if rec and rec.id == command.id then
        local blink = (reaper.time_precise() * 2) % 2 < 1
        reaper.ImGui_TextColored(ctx, blink and 0xFFFFFFFF or M.DIM_COLOR, "Press a key...")
        reaper.ImGui_SameLine(ctx)
        if reaper.ImGui_SmallButton(ctx, "Cancel##keyCancel" .. command.id) then M.cancelRecording() end
    else
        if reaper.ImGui_SmallButton(ctx, "+##keyAdd" .. command.id) then M.startRecording(command.id) end
        if tip then tip("Add a key: press it with the modifiers it needs. Escape calls it off.") end
    end
    local clashes = M.conflicts(command.id)
    if #clashes > 0 then
        local names = {}
        for _, clash in ipairs(clashes) do
            names[#names + 1] = M.chordText(clash.chord) .. " is also " .. clash.label
        end
        reaper.ImGui_SameLine(ctx)
        reaper.ImGui_TextColored(ctx, M.CONFLICT_COLOR, table.concat(names, ", "))
    end
end

-- The bar above the list: the button that listens, and what the last key turned out to be.
local function listenBar(ctx, tip)
    local listen = M.listening
    if not listen then
        if reaper.ImGui_Button(ctx, "Listen##keyCommandsListen") then M.startListening() end
        if tip then
            tip("Press a key to find the command it is, the way REAPER's action list finds a " ..
                "shortcut.\nNo command answers while it listens. Escape stops it.")
        end
        return
    end
    -- A button of its own rather than Listen relabelled, so that a key pressed to be found
    -- -- space, enter -- has no button under the keyboard's focus to press.
    if reaper.ImGui_Button(ctx, "Stop listening##keyCommandsStopListening") then
        M.stopListening()
        return
    end
    if tip then tip("Escape stops it as well.") end
    reaper.ImGui_SameLine(ctx)
    if not listen.chord then
        local blink = (reaper.time_precise() * 2) % 2 < 1
        reaper.ImGui_TextColored(ctx, blink and 0xFFFFFFFF or M.DIM_COLOR,
            "Press a key to find its command...")
    elseif #listen.found == 0 then
        reaper.ImGui_TextColored(ctx, M.DIM_COLOR, M.chordText(listen.chord) .. " is no command's key")
    else
        local names = {}
        for _, command in ipairs(listen.found) do names[#names + 1] = command.label end
        reaper.ImGui_TextColored(ctx, M.FOUND_COLOR,
            M.chordText(listen.chord) .. ": " .. table.concat(names, ", "))
    end
end

-- How tall the buttons under the list were when last drawn, for the list to stop above them.
-- Guessed at two rows of buttons until they have been drawn once.
local footerHeight

-- The window. Returns whether it is still open.
--
--   opts.tip       the Creator's tooltip function
--   opts.font      the font to draw in, and opts.fontSize its size: pushed inside the window,
--                  the way the Creator's own window does it
function M.drawWindow(ctx, opts)
    opts = opts or {}
    local tip = opts.tip
    M.updateRecording(ctx)
    M.updateListening(ctx)
    reaper.ImGui_SetNextWindowSize(ctx, 640, 720, reaper.ImGui_Cond_FirstUseEver())
    local visible, open = reaper.ImGui_Begin(ctx, "Key commands##creatorKeyCommands", true)
    if visible then
        if opts.font then reaper.ImGui_PushFont(ctx, opts.font, opts.fontSize) end
        reaper.ImGui_TextDisabled(ctx, "Click a key to take it off, + to give a command another. " ..
            "A key another command has moves to the new one.")
        reaper.ImGui_TextDisabled(ctx, "The first key of a command is the one written beside its button.")
        listenBar(ctx, tip)

        -- The list scrolls between the bar above it and the buttons below, so what a key was
        -- found to be, and the way to stop listening, stay in sight while the list goes to
        -- the command.
        local below = footerHeight or reaper.ImGui_GetFrameHeightWithSpacing(ctx) * 2
        if reaper.ImGui_BeginChild(ctx, "##keyCommandsList", 0, -below) then
            for _, section in ipairs(M.sections()) do
                if #section.commands > 0 then
                    reaper.ImGui_SeparatorText(ctx, section.name)
                    if reaper.ImGui_BeginTable(ctx, "keyCommands" .. section.name, 2) then
                        reaper.ImGui_TableSetupColumn(ctx, "Command", reaper.ImGui_TableColumnFlags_WidthFixed(), 260)
                        reaper.ImGui_TableSetupColumn(ctx, "Keys")
                        for _, command in ipairs(section.commands) do
                            reaper.ImGui_TableNextRow(ctx)
                            if M.found(command.id) then
                                -- Marked the way REAPER's list marks what it found, and the
                                -- first of them brought to the middle of the list.
                                reaper.ImGui_TableSetBgColor(ctx, reaper.ImGui_TableBgTarget_RowBg1(),
                                    M.FOUND_ROW_COLOR)
                                local listen = M.listening
                                if listen.scroll then
                                    reaper.ImGui_SetScrollHereY(ctx, 0.5)
                                    listen.scroll = false
                                end
                            end
                            reaper.ImGui_TableNextColumn(ctx)
                            reaper.ImGui_AlignTextToFramePadding(ctx)
                            reaper.ImGui_Text(ctx, command.label)
                            reaper.ImGui_TableNextColumn(ctx)
                            keyButtons(ctx, command, tip)
                        end
                        reaper.ImGui_EndTable(ctx)
                    end
                end
            end
            reaper.ImGui_EndChild(ctx)
        end

        local footerTop = reaper.ImGui_GetCursorPosY(ctx)
        reaper.ImGui_Separator(ctx)
        if reaper.ImGui_Button(ctx, "Reset all to defaults##keyCommandsReset") then
            M.cancelRecording()
            M.resetAll()
            windowSaid = "Every key command is back to its default."
        end
        if tip then tip("Puts every command back on its default keys. Export first to keep yours.") end
        reaper.ImGui_SameLine(ctx)
        if reaper.ImGui_Button(ctx, "Export...##keyCommandsExport") then exportToFile() end
        if tip then tip("Writes every command's keys to a file, to keep or to take to another machine.") end
        reaper.ImGui_SameLine(ctx)
        if reaper.ImGui_Button(ctx, "Import...##keyCommandsImport") then importFromFile() end
        if tip then tip("Reads the keys back from an exported file. Every command it names gets its keys from it.") end
        if windowSaid then reaper.ImGui_TextDisabled(ctx, windowSaid) end
        footerHeight = reaper.ImGui_GetCursorPosY(ctx) - footerTop
        if opts.font then reaper.ImGui_PopFont(ctx) end
        reaper.ImGui_End(ctx)
    end
    if not open then
        M.cancelRecording()
        M.stopListening()
    end
    return open
end

return M
