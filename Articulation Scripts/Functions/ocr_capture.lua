-- @noindex

--[[
  Reading a list of articulation names off the screen.

  The user drags a box around the articulation list in whatever is showing it -- a sampler's
  own window, a PDF of a manual, a picture -- and that region is run through Tesseract. What
  comes back is a line per name, which the mapping table is then filled from.

  Two parts differ by platform and nothing else does:

    the capture   macOS has screencapture, Windows has the screen snip that Shift-Win-S
                  puts up, and Linux has whichever of half a dozen tools is installed.
    Tesseract     the same program everywhere, in a different place on each, and installed
                  a different way -- so when it is missing, what is said depends on where
                  this is running.

  Tesseract is not shipped with the system: it is a 30-odd megabyte install of its own, and
  on macOS and Linux the package managers already have it.
--]]

local run = require("run_script")

local export = {}

--------------------------------------------------------------------------------
-- What is kept out of what was read
--------------------------------------------------------------------------------

-- The reading keeps everything unless it is told not to.
--
-- It used to throw digits away without being asked, which is wrong twice over: a sampler
-- whose articulations are numbered -- "1 Staccato", "Sustain 2" -- loses the one thing
-- telling two of them apart, and nothing on screen says that is what happened. So the
-- reading is faithful by default and anything it drops is a filter somebody turned on.
--
-- A list rather than a flag, because the next one of these is a question of the same kind
-- -- bracketed notes, a key range printed after the name, the "(v)" a few libraries put on
-- everything -- and each of them is one entry here, one line in the menu and one line in
-- the stripping below. The menu is on the right button of the OCR button in the Creator.
export.SECTION = "ArticulationScriptsOCR"

export.FILTERS = {
    { key = "numbers", label = "Numbers", on = true,
      tip = "Keep digits in what is read, so \"1 Staccato\" and \"Sustain 2\" come back\n" ..
            "whole.\n\n" ..
            "Turn it off where a list is numbered and the numbers are not part of the\n" ..
            "names: the digits at each end of a line are then dropped, and \"1 Staccato\"\n" ..
            "comes back as \"Staccato\". A digit inside a name is kept either way." },
}

function export.filter(key)
    for _, filter in ipairs(export.FILTERS) do
        if filter.key == key then return filter end
    end
end

-- Whether a filter is on. Stored only once it has been turned away from what it ships as,
-- so a filter added later arrives the way it was written rather than off because an older
-- REAPER never wrote it down.
function export.filterOn(key)
    local filter = export.filter(key)
    if not filter then return false end
    local stored = reaper.GetExtState(export.SECTION, "filter_" .. key)
    if stored == "1" then return true end
    if stored == "0" then return false end
    return filter.on == true
end

function export.setFilter(key, on)
    if not export.filter(key) then return end
    reaper.SetExtState(export.SECTION, "filter_" .. key, on and "1" or "0", true)
end

-- What every filter says at once, for a caller that is about to read.
function export.filters()
    local out = {}
    for _, filter in ipairs(export.FILTERS) do
        out[filter.key] = export.filterOn(filter.key)
    end
    return out
end

--------------------------------------------------------------------------------
-- Where Tesseract is
--------------------------------------------------------------------------------

local TESSERACT_PLACES = {
    [run.MAC] = {
        "/opt/homebrew/bin/tesseract",      -- Apple Silicon Homebrew
        "/usr/local/bin/tesseract",         -- Intel Homebrew, and MacPorts' /opt/local
        "/opt/local/bin/tesseract",
        "/usr/bin/tesseract",
    },
    [run.LINUX] = {
        "/usr/bin/tesseract",
        "/usr/local/bin/tesseract",
        "/snap/bin/tesseract",
        "/var/lib/flatpak/exports/bin/tesseract",
    },
    [run.WIN] = {
        "C:\\Program Files\\Tesseract-OCR\\tesseract.exe",
        "C:\\Program Files (x86)\\Tesseract-OCR\\tesseract.exe",
    },
}

-- Named per platform, because "install it" is not an instruction anybody can follow.
local HOW_TO_INSTALL = {
    [run.MAC] = "Tesseract is what reads the text.\n\nInstall it with:\n    brew install tesseract",
    [run.LINUX] = "Tesseract is what reads the text.\n\nInstall it with your package manager:\n"
        .. "    sudo apt install tesseract-ocr        (Debian, Ubuntu)\n"
        .. "    sudo dnf install tesseract            (Fedora)\n"
        .. "    sudo pacman -S tesseract tesseract-data-eng   (Arch)",
    [run.WIN] = "Tesseract is what reads the text.\n\nInstall it from:\n"
        .. "    https://github.com/UB-Mannheim/tesseract/wiki\n\n"
        .. "Take the default folder it offers, and this will find it.",
}

local function fileExists(path)
    local file = io.open(path, "r")
    if not file then return false end
    file:close()
    return true
end

-- Windows puts a per-user install under AppData, whose place is only known from the
-- environment, so it is asked for rather than written down.
local function windowsPlaces()
    local places = {}
    for _, path in ipairs(TESSERACT_PLACES[run.WIN]) do places[#places + 1] = path end
    for _, variable in ipairs({ "LOCALAPPDATA", "PROGRAMFILES", "PROGRAMW6432" }) do
        local root = os.getenv(variable)
        if root then
            places[#places + 1] = root .. "\\Tesseract-OCR\\tesseract.exe"
            places[#places + 1] = root .. "\\Programs\\Tesseract-OCR\\tesseract.exe"
        end
    end
    return places
end

-- The program, or nil and what to tell the user.
--
-- Only a path that is really there is handed back. Falling back to the bare name and
-- hoping it is on PATH is what this used to do, and it turned "Tesseract is not installed"
-- into a command that failed with nothing to show for it.
function export.findTesseract()
    local system = run.osName()
    local places = system == run.WIN and windowsPlaces() or TESSERACT_PLACES[system]
    for _, path in ipairs(places or {}) do
        if fileExists(path) then return path end
    end

    -- Not where it is usually put, which does not mean it is not installed: it may be
    -- somewhere of the user's own choosing, and on PATH.
    local code, printed = run.run(
        system == run.WIN
            and "$found = Get-Command tesseract -ErrorAction SilentlyContinue\n"
                .. "if ($found) { Write-Output $found.Source; exit 0 }\nexit 1\n"
            or "command -v tesseract || exit 1\n",
        10000, "find_tesseract")
    if code == 0 and printed then
        local path = printed:match("[^\r\n]+")
        if path and fileExists(path) then return path end
    end

    return nil, HOW_TO_INSTALL[system] or HOW_TO_INSTALL[run.LINUX]
end

--------------------------------------------------------------------------------
-- Capturing a region of the screen
--------------------------------------------------------------------------------

-- Windows has had the screen snip since Windows 10's 1809, and it is the one every
-- Windows user already knows: the same thing Shift-Win-S puts up. It has no way of
-- writing to a file, only to the clipboard, so the clipboard is emptied first and then
-- watched -- which is also how the snip being cancelled is noticed, by it never filling.
local WINDOWS_CAPTURE = [[
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Clipboard]::Clear()
Start-Process 'ms-screenclip:'
$deadline = (Get-Date).AddSeconds({SECONDS})
while ((Get-Date) -lt $deadline) {
    Start-Sleep -Milliseconds 200
    $image = [System.Windows.Forms.Clipboard]::GetImage()
    if ($image -ne $null) {
        $image.Save({PATH}, [System.Drawing.Imaging.ImageFormat]::Png)
        $image.Dispose()
        exit 0
    }
}
exit 98
]]

-- Whichever of these is installed, in the order a desktop is likely to have them: the two
-- Wayland ones first, since a Wayland session is where the X11 ones quietly capture
-- nothing. The shell is left to find which, rather than being asked once per tool from
-- here, which would be a process for every question.
local LINUX_CAPTURE = [[
if command -v grim >/dev/null 2>&1 && command -v slurp >/dev/null 2>&1; then
    grim -g "$(slurp)" {PATH}
elif command -v spectacle >/dev/null 2>&1; then
    spectacle -r -b -n -o {PATH}
elif command -v maim >/dev/null 2>&1; then
    maim -s {PATH}
elif command -v scrot >/dev/null 2>&1; then
    scrot -s {PATH}
elif command -v gnome-screenshot >/dev/null 2>&1; then
    gnome-screenshot -a -f {PATH}
elif command -v import >/dev/null 2>&1; then
    import {PATH}
elif command -v magick >/dev/null 2>&1; then
    magick import {PATH}
else
    exit 97
fi
]]

local NO_CAPTURE_TOOL =
    "Nothing installed here can capture a region of the screen.\n\n"
    .. "Install one of these:\n"
    .. "    grim and slurp        (Wayland)\n"
    .. "    maim, or scrot        (X11)\n"
    .. "    spectacle             (KDE)\n"
    .. "    gnome-screenshot      (GNOME)"

local NO_SNIP =
    "Windows' screen snip did not hand anything back.\n\n"
    .. "It is the same tool Shift-Win-S opens. If that does nothing either,\n"
    .. "this version of Windows is older than the snip, and there is no\n"
    .. "region capture here to use."

local function shellQuote(text)
    return '"' .. (tostring(text):gsub('(["\\$`])', "\\%1")) .. '"'
end

local function powershellQuote(text)
    return "'" .. (tostring(text):gsub("'", "''")) .. "'"
end

-- Puts a picture of a region the user draws at `path`. Returns true, or false and what to
-- say about it -- false with nothing to say being the user changing their mind, which is
-- not something to put a window up about.
function export.captureRegion(path)
    local system = run.osName()
    -- A picture left from last time would be read again as though it were this one.
    os.remove(path)

    if system == run.MAC then
        -- Through the runner rather than os.execute for the one reason os.execute is
        -- avoided everywhere here: a console flashing over REAPER on the platform that
        -- has consoles. macOS does not, but one path is better than two.
        run.run("/usr/sbin/screencapture -i " .. shellQuote(path) .. "\n", 300000, "ocr_capture")
    elseif system == run.WIN then
        local code = run.run(run.fill(WINDOWS_CAPTURE, {
            PATH = powershellQuote(path), SECONDS = 180,
        }), 300000, "ocr_capture")
        if code == 98 then return false, NO_SNIP end
    else
        local code = run.run(run.fill(LINUX_CAPTURE, { PATH = shellQuote(path) }),
                             300000, "ocr_capture")
        if code == 97 then return false, NO_CAPTURE_TOOL end
    end

    if not fileExists(path) then return false end
    return true
end

--------------------------------------------------------------------------------
-- Reading the names out of it
--------------------------------------------------------------------------------

-- What Tesseract prints about itself rather than about the picture. Its own messages go to
-- stderr, which is folded in with the text here so that a real failure has something to
-- show; a screenshot carries no resolution, so the first of these is on nearly every run.
--
-- This used to drop the first line whatever it was, which is right while that message is
-- there and eats an articulation name on the runs where it is not.
local function isToolNoise(line)
    local lowered = line:lower()
    return lowered:find("^estimating resolution") ~= nil
        or lowered:find("^warning") ~= nil
        or lowered:find("^error") ~= nil
        or lowered:find("^detected %d+ diacritic") ~= nil
        or lowered:find("^too few characters") ~= nil
        or lowered:find("^empty page") ~= nil
        or lowered:find("^image too large") ~= nil
        or lowered:find("tesseract open source ocr engine") ~= nil
end

-- One articulation name per line, tidied.
--
-- OCR puts a stray mark at the start or the end of a line often enough that leaving them
-- in would mean hand-editing most of what comes back. A closing bracket is kept where the
-- line has the opening one, because "Sustain (vib)" is a name and "Sustain (vib" is not.
--
-- What counts as a stray mark is the only thing the filters change here: with Numbers on,
-- which is how it ships, a digit is part of a name like any letter and only punctuation is
-- taken off the ends. With it off, a digit at either end goes the way punctuation does, so
-- a numbered list comes back as the names alone -- and a digit inside a name is left there
-- either way, since "Legato 2 slow" is one name and not a name with a number beside it.
--
-- filters is for a caller that wants to say; left out, what is stored is read.
function export.cleanLines(raw, filters)
    filters = filters or export.filters()
    local keep = filters.numbers ~= false and "%w" or "%a"
    local leading = "^[^" .. keep .. "]+"
    local trailing = "[^" .. keep .. "]+$"
    local trailingKeepingBracket = "[^" .. keep .. "%)]+$"

    local lines = {}
    for line in tostring(raw or ""):gmatch("[^\r\n]+") do
        line = line:match("^%s*(.-)%s*$")
        if line ~= "" and not isToolNoise(line) then
            line = line:gsub(leading, "")

            local lastChar = line:sub(-1)
            if lastChar == ")" and line:sub(1, -2):find("%(") == nil then
                line = line:sub(1, -2)
                line = line:gsub(trailing, "")
            else
                line = line:gsub(trailingKeepingBracket, "")
            end

            if line ~= "" then lines[#lines + 1] = line end
        end
    end
    return lines
end

-- The menu on the right button of the OCR button: one line per filter, ticked where it is
-- on. Drawn here rather than in the Creator so that adding a filter above is the whole of
-- adding a filter -- the Creator asks for the menu and does not know what is in it.
--
-- tick is how the caller draws a ticked line (the Creator's popupCheckbox), and tip how it
-- shows a tooltip; both are passed in because they are the caller's own look.
function export.filterMenu(tick, tip)
    for _, filter in ipairs(export.FILTERS) do
        local on = export.filterOn(filter.key)
        local pressed, now = tick(filter.label, on)
        if pressed then export.setFilter(filter.key, now) end
        if tip then tip(filter.tip) end
    end
end

--------------------------------------------------------------------------------

-- Somewhere to put the screenshot while tesseract reads it.
--
-- It used to be written next to this file, inside the installed package. That left a
-- picture of whatever had last been captured sitting in everybody's Scripts folder, it
-- showed up as a modified file in the repository the package is built from, and whatever
-- the author had captured last went out with the release. The temp folder is where a file
-- that lives for the length of one run belongs, and run_script already knows where that
-- is on each platform.
local function capturePath()
    return run.tempPath("ocr_capture", ".png")
end

function export.main()
    local tesseract, problem = export.findTesseract()
    if not tesseract then
        reaper.ShowMessageBox(problem, "OCR Setup Required", 0)
        return {}
    end

    local path = capturePath()
    local captured, why = export.captureRegion(path)
    if not captured then
        if why then reaper.ShowMessageBox(why, "Screen Capture", 0) end
        return {}
    end

    local command = run.isWindows()
        and ("& " .. powershellQuote(tesseract) .. " " .. powershellQuote(path) .. " stdout 2>&1\n")
        or (shellQuote(tesseract) .. " " .. shellQuote(path) .. " stdout 2>&1\n")
    local code, printed = run.run(command, 120000, "ocr_read")
    -- The capture has been read by now, and it is a picture of the user's screen. It does
    -- not need to outlive the reading of it.
    os.remove(path)
    if code == nil then
        reaper.ShowMessageBox("Tesseract could not be run at:\n" .. tesseract, "OCR Error", 0)
        return {}
    end

    local lines = export.cleanLines(printed)
    if #lines == 0 and code ~= 0 then
        reaper.ShowMessageBox("Tesseract read nothing out of the capture.\n\n"
            .. tostring(printed or ""), "OCR Error", 0)
    end
    return lines
end

return export
