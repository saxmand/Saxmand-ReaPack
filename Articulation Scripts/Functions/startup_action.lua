-- @noindex

-- Starting the Background Server with REAPER.
--
-- REAPER runs the __startup.lua in its Scripts folder as it starts, so the server is started
-- from there -- by its action, the way a surface starts it. Run as a file instead, it would
-- not be itself: it finds its own folder, and tells the surfaces it is running, through the
-- action it was started as.
--
-- The file is not ours alone. Other scripts put lines in it too, and so may the user, so
-- only the server's own line and the comment above it are ever added or taken out, and
-- everything else is written back as it was found.

local M = {}

-- Above the line, so that whoever opens the file can see what it is and where it came from.
M.marker = "-- Saxmand Articulation Scripts: start the Background Server with REAPER"

-- The file REAPER runs as it starts.
function M.file()
    local sep = package.config:sub(1, 1)
    return reaper.GetResourcePath() .. sep .. "Scripts" .. sep .. "__startup.lua"
end

-- The server's action as a line in the file names it: "_RS" and the hash REAPER gave the
-- script when it was installed, which is different on every machine. Asked of REAPER the
-- way the surfaces ask it when they start the server. Nil where REAPER has no action for it.
function M.commandName(serverPath)
    local id = reaper.AddRemoveReaScript(true, 0, serverPath, false)
    if type(id) ~= "number" or id == 0 then return nil end
    local name = reaper.ReverseNamedCommandLookup(id)
    if type(name) ~= "string" or name == "" then return nil end
    return "_" .. name
end

-- What the line leaves for the server as it starts it, so the server can tell REAPER
-- starting it from a surface starting it: only then does it open again what was open when
-- REAPER last closed -- the Articulations List. Not kept on disk, so it is gone by the next
-- time REAPER starts, and the server takes it as it reads it.
M.startedSection = "articulationMapOnDevice"
M.startedKey = "startedWithReaper"

-- The line that starts it. It asks for the action before running it, so a server that has
-- since been uninstalled leaves REAPER starting as it always did, rather than running
-- action 0. In a block of its own, so its local is nobody else's.
function M.line(command)
    return 'do local id = reaper.NamedCommandLookup("' .. command ..
        '") if id ~= 0 then reaper.SetExtState("' .. M.startedSection .. '", "' ..
        M.startedKey .. '", "1", false) reaper.Main_OnCommand(id, 0) end end'
end

-- Whether REAPER started the server just now, as the line says. Asked once, as the server
-- starts: the answer is taken as it is read, so a later start in the same session is a
-- surface's.
function M.takeStartedWithReaper()
    if reaper.GetExtState(M.startedSection, M.startedKey) ~= "1" then return false end
    reaper.DeleteExtState(M.startedSection, M.startedKey, false)
    return true
end

-- The file's lines. A file ending in a newline gives an empty last line, which is what
-- puts that newline back when they are joined again.
local function lines(text)
    local out = {}
    for line in (text .. "\n"):gmatch("([^\n]*)\n") do out[#out + 1] = line end
    return out
end

-- A line that runs the command: one that names it and is not a comment. A line the user
-- has commented out starts nothing, and counts for nothing.
local function runs(line, command)
    return line:find(command, 1, true) ~= nil and not line:match("^%s*%-%-")
end

-- Whether the file's text starts the server.
function M.has(text, command)
    if type(text) ~= "string" or not command then return false end
    for _, line in ipairs(lines(text)) do
        if runs(line, command) then return true end
    end
    return false
end

-- Whether a line of the file is this one, a line ending of Windows' aside.
local function isLine(line, wanted)
    return (line:gsub("\r$", "")) == wanted
end

-- Whether the file's text has the line as it is written now.
function M.isCurrent(text, command)
    if type(text) ~= "string" or not command then return false end
    local current = M.line(command)
    for _, line in ipairs(lines(text)) do
        if isLine(line, current) then return true end
    end
    return false
end

-- The line as it was written before it said it was REAPER starting the server. It starts
-- the server all the same, but the server cannot tell it from a surface starting it, and
-- so opens nothing it had open: see M.bringUpToDate.
local function isEarlier(line, command)
    return isLine(line, 'do local id = reaper.NamedCommandLookup("' .. command ..
        '") if id ~= 0 then reaper.Main_OnCommand(id, 0) end end')
end

-- The text with the server started at the end of it. Unchanged where it is started already.
-- Our line from before is put right where it stands -- the first of them; a second would
-- start the server twice, and goes. A line of the user's own that starts it is theirs, and
-- is left as it is.
function M.with(text, command)
    text = text or ""
    if M.isCurrent(text, command) then return text end
    if M.has(text, command) then
        local kept, replaced = {}, false
        for _, line in ipairs(lines(text)) do
            if not isEarlier(line, command) then
                kept[#kept + 1] = line
            elseif not replaced then
                kept[#kept + 1] = M.line(command) .. (line:match("\r$") or "")
                replaced = true
            end
        end
        return table.concat(kept, "\n")
    end
    if text ~= "" and text:sub(-1) ~= "\n" then text = text .. "\n" end
    return text .. M.marker .. "\n" .. M.line(command) .. "\n"
end

-- The text with every line that starts the server taken out, and the comment over ours.
-- A line of the user's own that starts it goes too: the box was unticked to have it not
-- start, whoever wrote the line.
function M.without(text, command)
    text = text or ""
    local kept = {}
    for _, line in ipairs(lines(text)) do
        local trimmed = line:gsub("%s+$", "")
        if trimmed ~= M.marker and not runs(line, command) then kept[#kept + 1] = line end
    end
    return table.concat(kept, "\n")
end

local function read(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local text = f:read("a")
    f:close()
    return text
end

-- Whether REAPER starts the server: whether its startup file has a line that runs it.
function M.isOn(command, path)
    if not command then return false end
    return M.has(read(path or M.file()) or "", command)
end

-- Puts the line in, or takes it out. Answers whether the file now does what was asked.
--
-- With no file and nothing to start there is nothing to write: a file is only made to put
-- the line in.
function M.set(command, on, path)
    if not command then return false end
    path = path or M.file()
    local before = read(path)
    if before == nil and not on then return true end
    local after
    if on then
        after = M.with(before or "", command)
    else
        after = M.without(before or "", command)
    end
    if after ~= before then
        local f = io.open(path, "w")
        if not f then return false end
        f:write(after)
        f:close()
    end
    return M.isOn(command, path) == on
end

-- Puts right our line from before, which started the server without saying it was REAPER
-- starting it. Asked as the server starts and as the menu reads the box, so a line written
-- before is put right without the box having to be ticked again. A file that does not start
-- the server is not touched, nor one that is as it should be, nor a line of the user's own.
-- Answers whether the file has the line as it is written now.
function M.bringUpToDate(command, path)
    if not command then return false end
    path = path or M.file()
    local before = read(path)
    if not M.has(before, command) or M.isCurrent(before, command) then
        return M.isCurrent(before, command)
    end
    local after = M.with(before, command)
    if after == before then return false end
    local f = io.open(path, "w")
    if not f then return false end
    f:write(after)
    f:close()
    return M.isCurrent(read(path), command)
end

return M
