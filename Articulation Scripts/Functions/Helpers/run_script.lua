-- @noindex

--[[
  Running a little script outside REAPER, on whichever of the three this is.

  Used by the parts of the system that ask the desktop for something REAPER cannot do
  itself: taking a colour off the screen, and capturing a region of it to read text out of.
  Both need the same two things -- to know which platform this is, and to run a few lines
  of shell or PowerShell and read what they printed -- so both ask here.

  The script is written out and the interpreter pointed at the file, rather than built up
  as one command line. These scripts carry quotes, dollars, braces and percent signs, and
  a file needs none of them escaped.
--]]

local export = {}

export.WIN, export.MAC, export.LINUX = "win", "mac", "linux"

-- Windows answers "Win32" or "Win64". An Intel Mac answers "OSX64" and an Apple Silicon
-- one "macOS-arm64", so both spellings are asked for: neither contains the other. Linux
-- answers "Other", so anything left over is taken for it.
function export.osName()
    local name = reaper.GetOS() or ""
    if name:find("Win") then return export.WIN end
    if name:find("OSX") or name:find("mac") then return export.MAC end
    return export.LINUX
end

function export.isWindows() return export.osName() == export.WIN end
function export.isMac()     return export.osName() == export.MAC end
function export.isLinux()   return export.osName() == export.LINUX end

-- A writable place for the script itself, which lives for as long as the run takes.
function export.tempPath(name, extension)
    local dir = os.getenv("TEMP") or os.getenv("TMPDIR") or "/tmp"
    dir = dir:gsub("[/\\]+$", "")
    return dir .. "/saxmand_" .. name .. "_" .. tostring(os.time())
        .. "_" .. tostring(math.random(100000)) .. extension
end

-- Runs the script and gives back its exit code and whatever it printed, or nil when it
-- could not be run at all.
--
-- Everything goes through ExecProcess rather than os.execute so that Windows gets a hidden
-- console rather than one flashing over REAPER.
function export.run(text, timeoutMs, name)
    local system = export.osName()
    local path = export.tempPath(name or "script", system == export.WIN and ".ps1" or ".sh")
    local file = io.open(path, "w")
    if not file then return nil end
    file:write(text)
    file:close()

    local command
    if system == export.WIN then
        -- -STA because the clipboard and the common dialogs want a single-threaded
        -- apartment, and powershell.exe is the one that is on every Windows.
        command = 'powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "' .. path .. '"'
    else
        command = '/bin/sh "' .. path .. '"'
    end

    local out = reaper.ExecProcess(command, timeoutMs or 30000)
    os.remove(path)
    if not out then return nil end
    -- ExecProcess hands back the exit code, a newline, and then the output. Either kind
    -- of line ending is taken for that newline: whether a Windows build writes one
    -- character for it or two is not something that can be found out from here, and read
    -- too strictly every run on Windows would come back as nothing at all.
    local code, printed = out:match("^%s*(-?%d+)\r?\n(.*)$")
    if not code then return nil end
    return tonumber(code), printed
end

-- Fills {X}, {Y} and the like in a script, so a caller never builds one by concatenation
-- and never has to think about what a shell makes of a stray brace.
function export.fill(text, values)
    for key, value in pairs(values) do
        text = text:gsub("{" .. key .. "}", (tostring(value):gsub("%%", "%%%%")))
    end
    return text
end

return export
