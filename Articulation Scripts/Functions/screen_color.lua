-- @noindex

--[[
  Taking a colour off the screen -- the eyedropper beside a colour picker.

  The three platforms do not offer the same thing, and this does not pretend they do:

    macOS    The system Colours panel, whose magnifier takes a colour from anywhere on
             the screen. The panel is modal, so a pick is one call that comes back with
             the colour in it.

    Windows  The extension reads the screen itself, so the pointer is followed and the
             colour under it shown as it moves, until a click or Enter takes it. That
             runs a frame at a time, out of the caller's own drawing loop.

    Linux    The extension cannot read the screen there, so the colour is read with
             whatever the desktop has for taking a picture of it -- one reading, when the
             click lands, rather than one every frame. Otherwise the same as Windows.

  So a pick comes in two shapes and mode() says which this platform has: "panel" is one
  blocking call, "dropper" runs a frame at a time. A caller serves both, which is three
  branches rather than one but is the honest number: a modal panel cannot follow the
  pointer, and a pointer being followed cannot be waited on.

  Colours go in and come out packed the way the rest of the system holds one, 0xRRGGBBAA.
--]]

local run = require("run_script")

local export = {}

local WIN, MAC = run.WIN, run.MAC

function export.osName() return run.osName() end

local function rgba(r, g, b)
    local function channel(v) return math.max(0, math.min(255, math.floor(tonumber(v) or 0))) end
    return (channel(r) << 24) | (channel(g) << 16) | (channel(b) << 8) | 255
end

--------------------------------------------------------------------------------
-- macOS: the Colours panel
--------------------------------------------------------------------------------

-- Opens the panel on the colour it is being asked to replace, so the magnifier is a step
-- away from where the user already is. Comes back with nil when the panel was closed
-- without choosing.
local function pickWithColourPanel(current)
    local r, g, b = (current >> 24) & 0xFF, (current >> 16) & 0xFF, (current >> 8) & 0xFF
    -- AppleScript works in 16-bit channels.
    local script = table.concat({
        "set c to choose color default color {" ..
            (r * 257) .. ", " .. (g * 257) .. ", " .. (b * 257) .. "}",
        'return ((item 1 of c) as text) & "," & ((item 2 of c) as text)' ..
            ' & "," & ((item 3 of c) as text)',
    }, "\n")
    local path = run.tempPath("colour_panel", ".applescript")
    local file = io.open(path, "w")
    if not file then return nil end
    file:write(script)
    file:close()

    -- Hidden rather than through os.execute, which would flash a terminal. The panel is
    -- modal, so this waits for it.
    local out = reaper.ExecProcess('/usr/bin/osascript "' .. path .. '"', 300000)
    os.remove(path)
    if not out then return nil end
    local red, green, blue = out:match("(%d+),%s*(%d+),%s*(%d+)")
    if not red then return nil end
    return rgba(tonumber(red) / 257 + 0.5, tonumber(green) / 257 + 0.5, tonumber(blue) / 257 + 0.5)
end

--------------------------------------------------------------------------------
-- Windows: the extension reads the screen
--------------------------------------------------------------------------------

local EXTENSION_CALLS = {
    "JS_GDI_GetScreenDC", "JS_GDI_Blit", "JS_LICE_CreateBitmap",
    "JS_LICE_GetDC", "JS_LICE_GetPixel", "JS_Mouse_GetState",
}

local function windowsCanRead()
    for _, name in ipairs(EXTENSION_CALLS) do
        if type(reaper[name]) ~= "function" then return false end
    end
    return true
end

-- The screen's device context, the one-pixel bitmap and its own context are made once and
-- kept for as long as the script runs: making and freeing them every frame would leak
-- every time a free failed.
local screenDC, pixelBitmap, pixelDC

-- The colour of the screen at (x, y), or nil.
--
-- The extension has no way of reading a screen pixel directly, so the pixel is copied into
-- a bitmap of our own and read there. It comes back as 0xAARRGGBB, which is how LICE holds
-- a pixel on Windows; if a build ever hands it over the other way round, red and blue will
-- have traded places and this is where that is.
local function windowsPixel(x, y)
    if not screenDC then
        local got, dc = pcall(reaper.JS_GDI_GetScreenDC)
        if not got or not dc then return nil end
        screenDC = dc
    end
    if not pixelBitmap then
        local got, bitmap = pcall(reaper.JS_LICE_CreateBitmap, true, 1, 1)
        if not got or not bitmap then return nil end
        local gotDC, dc = pcall(reaper.JS_LICE_GetDC, bitmap)
        if not gotDC or not dc then return nil end
        pixelBitmap, pixelDC = bitmap, dc
    end
    if not pcall(reaper.JS_GDI_Blit, pixelDC, 0, 0, screenDC,
                 math.floor(x), math.floor(y), 1, 1) then
        return nil
    end
    local got, colour = pcall(reaper.JS_LICE_GetPixel, pixelBitmap, 0, 0)
    if not got or type(colour) ~= "number" then return nil end
    colour = math.floor(colour)
    return rgba((colour >> 16) & 0xFF, (colour >> 8) & 0xFF, colour & 0xFF)
end

--------------------------------------------------------------------------------
-- Linux: whatever the desktop has for taking a picture of the screen
--------------------------------------------------------------------------------

-- grim on Wayland, ImageMagick's import on X11 -- the shell is left to find which, since
-- it can do that in one go where asking from here would be a process for every question.
-- A one-pixel picture is asked for as a PPM, whose last three bytes are the colour; od
-- turns those into numbers, because bytes themselves do not survive the trip back (the
-- boundary into Lua stops at the first zero, and a dark pixel is full of them).
local LINUX_PIXEL = [[
if command -v grim >/dev/null 2>&1; then
    grim -g "{X},{Y} 1x1" -t ppm - | tail -c 3 | od -An -v -tu1
elif command -v import >/dev/null 2>&1; then
    import -silent -window root -crop 1x1+{X}+{Y} +repage -depth 8 ppm:- \
        | tail -c 3 | od -An -v -tu1
elif command -v magick >/dev/null 2>&1; then
    magick import -silent -window root -crop 1x1+{X}+{Y} +repage -depth 8 ppm:- \
        | tail -c 3 | od -An -v -tu1
else
    exit 97
fi
]]

local LINUX_PROBE = [[
command -v grim >/dev/null 2>&1 && exit 0
command -v import >/dev/null 2>&1 && exit 0
command -v magick >/dev/null 2>&1 && exit 0
exit 97
]]

-- Asked once: the answer cannot change while REAPER is running, and the button that asks
-- is drawn every frame.
local linuxRead
local function linuxCanRead()
    if linuxRead == nil then
        local code = run.run(LINUX_PROBE, 10000, "colour_probe")
        linuxRead = code == 0
    end
    return linuxRead
end

local function linuxPixel(x, y)
    local script = run.fill(LINUX_PIXEL, { X = math.floor(x), Y = math.floor(y) })
    local code, printed = run.run(script, 15000, "colour_pixel")
    if code ~= 0 or not printed then return nil end
    local r, g, b = printed:match("(%d+)%s+(%d+)%s+(%d+)")
    if not r then return nil end
    return rgba(r, g, b)
end

--------------------------------------------------------------------------------
-- Which of the two shapes this platform has
--------------------------------------------------------------------------------

function export.mode()
    local system = export.osName()
    if system == MAC then return "panel" end
    if system == WIN then return windowsCanRead() and "dropper" or nil end
    return linuxCanRead() and "dropper" or nil
end

function export.available() return export.mode() ~= nil end

-- Whether the colour under the pointer is known before it is taken. False on Linux, where
-- knowing it costs a process, which is not something to spend sixty times a second.
function export.livePreview() return export.osName() == WIN end

-- Said on the button when there is no way to do this here, so the button says why rather
-- than going missing.
function export.whyNot()
    if export.available() then return nil end
    if export.osName() == WIN then
        return "The js_ReaScriptAPI extension is what reads the screen for this.\n"
            .. "Install it from ReaPack and restart REAPER."
    end
    return "Nothing installed here can read a pixel off the screen.\n"
        .. "Install grim (Wayland) or ImageMagick (X11)."
end

function export.hint()
    if export.mode() == "panel" then
        return "Opens the macOS Colours panel, whose magnifier takes a\n"
            .. "colour from anywhere on the screen."
    end
    if export.livePreview() then
        return "Follows the pointer and shows the colour under it.\n"
            .. "Click to take that colour, from anywhere on any screen.\n"
            .. "Esc or a right-click puts it away."
    end
    return "Click the colour you want, anywhere on any screen.\n"
        .. "It is read where you click, so there is nothing to see\n"
        .. "until then. Esc or a right-click puts it away."
end

--------------------------------------------------------------------------------
-- A pick, in one call
--------------------------------------------------------------------------------

function export.pick(current)
    if export.mode() ~= "panel" then return nil end
    return pickWithColourPanel(current or 0)
end

--------------------------------------------------------------------------------
-- A pick, a frame at a time
--------------------------------------------------------------------------------

-- Which colour box the eyedropper was started from, so that two of them on screen do not
-- both think it is theirs, and so a box that goes away takes it with it.
local drop = { owner = nil, rgb = nil, waitUp = false }

function export.start(owner)
    drop.owner = owner or true
    drop.rgb = nil
    -- The click that pressed the button is still down. Taken as a pick it would take the
    -- colour of the button.
    drop.waitUp = true
end

function export.cancel() drop.owner, drop.rgb, drop.waitUp = nil, nil, false end

function export.active(owner)
    if owner == nil then return drop.owner ~= nil end
    return drop.owner == owner
end

-- For a colour box that has closed while the eyedropper was out of it.
function export.cancelFor(owner)
    if drop.owner == owner then export.cancel() end
end

-- What is under the pointer, for a caller that wants to show it.
function export.showing() return drop.rgb end

-- One frame of it. Returns the colour when it is taken, and nil the rest of the time.
--
-- The mouse is read through the extension rather than through ImGui because the point is
-- to click on something that is not REAPER, and ImGui is told nothing about a click that
-- lands in another window. Enter is there for the other way round: a click inside REAPER
-- but outside the box closes the box, so the colour is taken on that same frame, while
-- Enter needs no click at all.
function export.frame(ctx)
    if not drop.owner then return nil end
    local mx, my = reaper.GetMousePosition()
    if export.livePreview() then drop.rgb = windowsPixel(mx, my) or drop.rgb end

    local buttons = reaper.JS_Mouse_GetState and reaper.JS_Mouse_GetState(3) or 0
    local taken = false
    if drop.waitUp then
        if (buttons & 1) == 0 then drop.waitUp = false end
    elseif (buttons & 1) ~= 0 then
        taken = true
    end
    if reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Enter())
        or reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_KeypadEnter()) then
        taken = true
    end

    if taken then
        local colour = export.livePreview() and drop.rgb or linuxPixel(mx, my)
        export.cancel()
        return colour
    end
    if (buttons & 2) ~= 0 or reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Escape()) then
        export.cancel()
        return nil
    end
    return nil
end

return export
