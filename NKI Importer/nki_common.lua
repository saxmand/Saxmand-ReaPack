-- @noindex
-- NKI Importer - shared code (macOS and Windows).
-- Usage: local C = dofile(script_dir .. "nki_common.lua")
--
-- Loading an .nki (instrument) or .nkm (multi) = clicking Kontakt's File > Load... and filling
-- in its open dialog:
--   macOS:   nki_helper.js (JXA) in the background - real clicks, System Events for the dialog
--   Windows: js_ReaScriptAPI from a defer loop - Kontakt (Qt) takes posted mouse messages as
--            long as the real cursor is on the target, and the dialog is a standard #32770

local C = {}

C.dir = debug.getinfo(1, "S").source:match("^@?(.*[/\\])")
C.helper = C.dir .. "nki_helper.js"
C.section = "Saxmand_NKI_Importer"
C.workDir = (os.getenv("TMPDIR") or "/tmp/") .. "nki_importer/"
C.isMac = reaper.GetOS():match("OSX") ~= nil or reaper.GetOS():match("macOS") ~= nil
C.isWindows = reaper.GetOS():match("Win") ~= nil

-- Tells the extension where the import script lives (ReaPack may install it anywhere).
do
  local importScript = C.dir .. "Saxmand_NKI Importer - Import dropped files.lua"
  if reaper.GetExtState(C.section, "importScript") ~= importScript then
    reaper.SetExtState(C.section, "importScript", importScript, true)
  end
end

-- Persistent settings (ExtState), with defaults.
C.defaults = {
  fxName = "", -- chosen on first use (C.ensureKontakt)
  -- Fallback click offsets for a Kontakt without its own (see C.getOffset):
  clickX = 180, -- Kontakt "Files" icon, relative to the floating FX window's top-left (incl. title bar)
  clickY = 74,
  loadX = -1, -- "Load..." item in the Files menu, same reference; -1 = use menuKeys instead (macOS)
  loadY = -1,
  menuKeys = "125,36", -- macOS key codes sent after the click: down, return ("Load...")
  menuDelay = 0.25, -- Windows: seconds between clicking Files and Load...
  dialogTitle = "Load",
  openButton = "Open",
  guiDelay = 0, -- extra seconds to let Kontakt's GUI settle before clicking
  closeWindowAfter = false,
  collectMode = false, -- true: files wait in the list until "Load" (folders always do)
  captureChunks = true, -- save each loaded patch's state to the chunk database (instant reloads)
  hideImport = true, -- keep Kontakt's window near-invisible while the importer works on it
  -- The Load dialog closing only means the dialog closed. Kontakt goes on reading
  -- samples on its own threads afterwards, and anything done to it in that window --
  -- destroying its editor view, constructing the next instance -- can take it down.
  -- There is nothing to poll for "finished", so these two are waits. Raise them if
  -- loading several files still crashes; lower them on fast storage with light patches.
  loadSettle = 1.0,   -- seconds after the dialog closes before the file counts as loaded
  betweenFiles = 0.5, -- seconds between one file finishing and the next instance
}

function C.get(key)
  local default = C.defaults[key]
  if not reaper.HasExtState(C.section, key) then return default end
  local v = reaper.GetExtState(C.section, key)
  if type(default) == "number" then return tonumber(v) or default end
  if type(default) == "boolean" then return v == "true" end
  return v
end

function C.set(key, value)
  reaper.SetExtState(C.section, key, tostring(value), true)
end

-- Calls fn once `seconds` have passed, on the defer loop rather than by blocking: a
-- busy wait here would stop REAPER servicing the plugin we are waiting for, which is
-- the opposite of what these waits are for.
function C.after(seconds, fn)
  if not seconds or seconds <= 0 then return fn() end
  local due = reaper.time_precise() + seconds
  local function tick()
    if reaper.time_precise() >= due then return fn() end
    reaper.defer(tick)
  end
  tick()
end

---------------------------------------------------------------- Kontakt version

-- Hardcoded click offsets per platform and Kontakt major version (the calibrator is gone).
-- The Files icon sits at the same offset in Kontakt 7 and 8. macOS Kontakt 8 deliberately
-- has no loadX/loadY: "Load..." is reached with menuKeys, which no header redesign can
-- move - but Kontakt 8's Files menu starts with "New", so its menuKeys take one more
-- Down than the default. Windows Kontakt 8's loadY is still the screenshot estimate.
C.kontaktOffsets = {
  mac = {
    ["7"] = { clickX = 176, clickY = 77, loadX = 182, loadY = 105 }, -- verified in use
    ["8"] = { clickX = 176, clickY = 77, menuKeys = "125,125,36" }, -- Down, Down, Return
  },
  win = { -- measured at 100% display scaling
    ["7"] = { clickX = 181, clickY = 75, loadX = 183, loadY = 104 },
    ["8"] = { clickX = 181, clickY = 75, loadX = 183, loadY = 127 }, -- estimated from macOS
  },
}

-- clickX/clickY/loadX/loadY for the chosen Kontakt. A known version answers from its
-- table row; a key the row leaves out falls back to the hardcoded default (macOS
-- loadX/loadY default -1 = menuKeys), never to stored globals, so an old calibration
-- cannot shadow the version table. An unknown Kontakt still uses the stored settings.
function C.getOffset(name)
  local platform = C.kontaktOffsets[C.isMac and "mac" or "win"]
  local versioned = platform[C.get("fxName"):match("Kontakt (%d+)") or ""]
  if versioned then
    if versioned[name] ~= nil then return versioned[name] end
    return C.defaults[name]
  end
  return C.get(name)
end

-- Installed Kontakt instruments as TrackFX_AddByName names, VST3 preferred.
function C.installedKontakts()
  local all, vst3, seen = {}, {}, {}
  local i = 0
  while true do
    local ok, name = reaper.EnumInstalledFX(i)
    if not ok then break end
    i = i + 1
    name = name:gsub("%s*%(%d+ out%)$", "")
    if name:match("^%w+i: Kontakt") and not seen[name] then
      seen[name] = true
      all[#all + 1] = name
      if name:match("^VST3i:") then vst3[#vst3 + 1] = name end
    end
  end
  local list = #vst3 > 0 and vst3 or all
  table.sort(list)
  return list
end

-- Popup menu at the mouse to pick the Kontakt to use. Returns false when cancelled.
function C.chooseKontakt()
  local list = C.installedKontakts()
  if #list == 0 then
    reaper.ShowMessageBox("No Kontakt instrument plug-in found.", "NKI Importer", 0)
    return false
  end
  local current = C.get("fxName")
  local menu = { "#Which Kontakt should NKI Importer use?", "" }
  for _, name in ipairs(list) do menu[#menu + 1] = (name == current and "!" or "") .. name end

  local x, y = reaper.GetMousePosition()
  gfx.init("", 0, 0, 0, x, y)
  gfx.x, gfx.y = 0, 0
  -- the grayed header counts as item 1, the separator doesn't count
  local choice = gfx.showmenu(table.concat(menu, "|")) - 1
  gfx.quit()
  if choice < 1 then return false end
  C.set("fxName", list[choice])
  return true
end

-- Makes sure a Kontakt is chosen: picks the only one installed, or asks once.
function C.ensureKontakt()
  if C.get("fxName") ~= "" then return true end
  local list = C.installedKontakts()
  if #list == 1 then
    C.set("fxName", list[1])
    return true
  end
  return C.chooseKontakt()
end

function C.checkRequirements()
  if not C.isMac and not C.isWindows then
    reaper.ShowMessageBox("NKI Importer runs on macOS and Windows only.", "NKI Importer", 0)
    return false
  end
  if not reaper.JS_Window_GetTitle then
    reaper.ShowMessageBox("Requires js_ReaScriptAPI (ReaPack).", "NKI Importer", 0)
    return false
  end
  return true
end

---------------------------------------------------------------- macOS helper process

local function shellQuote(s)
  return "'" .. s:gsub("'", "'\\''") .. "'"
end

local function jsonString(s)
  return '"' .. s:gsub('[%c"\\]', function(c)
    if c == '"' then return '\\"' end
    if c == "\\" then return "\\\\" end
    return string.format("\\u%04x", c:byte())
  end) .. '"'
end

local function jsonEncode(t)
  local parts = {}
  for k, v in pairs(t) do
    local value = type(v) == "string" and jsonString(v) or tostring(v)
    parts[#parts + 1] = jsonString(k) .. ":" .. value
  end
  return "{" .. table.concat(parts, ",") .. "}"
end

local function readFile(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local text = f:read("*a")
  f:close()
  return text
end

local function writeFile(path, text)
  local f = assert(io.open(path, "w"))
  f:write(text)
  f:close()
end

local runCounter = 0

-- Runs the JXA helper in the background and polls its status file via defer.
-- onLine(line) is called for each new status line, onDone(ok, lines) once at the end.
--
-- originFn, where given, answers "where is Kontakt's picture now" once per poll cycle,
-- and its answer is left in a file the helper reads just before it clicks. It has to be
-- asked again and again rather than once into the job, because the job is written in the
-- same defer cycle the window opened in -- before anything else has had a turn in which
-- to take the window anywhere. See "Where the window is".
function C.runHelper(mode, job, onLine, onDone, timeoutSec, originFn)
  reaper.RecursiveCreateDirectory(C.workDir, 0)
  runCounter = runCounter + 1
  local base = C.workDir .. string.format("%s_%d_%d", mode, os.time(), runCounter)
  local jobPath, statusPath, errPath = base .. ".json", base .. ".status", base .. ".err"
  local originPath = base .. ".origin"

  -- Renamed into place rather than written over where it lies: the helper reads this file
  -- at a moment of its own choosing, and a rename is the one way it cannot catch it half
  -- written. Unchanged answers are not rewritten, which is nearly all of them.
  local lastOrigin
  local function writeOrigin()
    if not originFn then return end
    local line = originFn()
    if line == lastOrigin then return end
    writeFile(originPath .. ".tmp", line)
    os.rename(originPath .. ".tmp", originPath)
    if onLine and line ~= "0" and (lastOrigin == nil or lastOrigin == "0") then
      onLine("STEP the plugin window is embedded in another window (origin " .. line .. ")")
    end
    lastOrigin = line
  end

  if originFn then job.originPath = originPath end
  writeOrigin()
  writeFile(jobPath, jsonEncode(job))

  os.execute(string.format("/usr/bin/osascript -l JavaScript %s %s %s %s > %s 2>&1 &",
    shellQuote(C.helper), mode, shellQuote(jobPath), shellQuote(statusPath), shellQuote(errPath)))

  local started = reaper.time_precise()
  local seen = 0
  local lines = {}

  local function finish(ok)
    os.remove(jobPath)
    os.remove(statusPath)
    os.remove(errPath)
    os.remove(originPath)
    onDone(ok, lines)
  end

  local function poll()
    writeOrigin()
    local text = readFile(statusPath) or ""
    local i = 0
    for line in text:gmatch("[^\n]+") do
      i = i + 1
      if i > seen then
        seen = i
        lines[#lines + 1] = line
        if onLine then onLine(line) end
        if line == "DONE" then return finish(true) end
        if line:match("^ERROR") then return finish(false) end
      end
    end
    -- osascript itself failed (syntax error, killed, ...)
    local err = readFile(errPath)
    if err and err:match("%S") then
      lines[#lines + 1] = "ERROR: osascript: " .. err
      return finish(false)
    end
    if reaper.time_precise() - started > (timeoutSec or 60) then
      lines[#lines + 1] = "ERROR: timed out waiting for helper"
      return finish(false)
    end
    reaper.defer(poll)
  end
  reaper.defer(poll)
end

-- Turns helper error numbers into something actionable.
function C.permissionHint(lines)
  local all = table.concat(lines, "\n")
  if all:match("%-1743") then
    return "\n\nREAPER is not allowed to control System Events.\nSystem Settings > Privacy & Security > Automation > REAPER > System Events."
  end
  if all:match("%-1719") or all:match("%-25211") or all:match("AXIsProcessTrusted false")
    or all:match("PostEventAccess false") or all:match("Mouse events are blocked") then
    return "\n\nREAPER needs Accessibility access.\nSystem Settings > Privacy & Security > Accessibility > add/enable REAPER, then restart REAPER."
  end
  return ""
end

---------------------------------------------------------------- Where the window is

-- The click offsets are measured from the top-left of Kontakt's floating window, title
-- bar included -- a reference that only exists while the window is the one REAPER opened.
-- Anything that takes a plugin's window into a layout of its own re-parents it, drops its
-- frame and puts the picture somewhere else: ReaFXtive embedding FX windows, a device
-- rack, any script doing the same. "Window top-left plus 180,75" then lands in the host's
-- own controls rather than on Kontakt's Files button.
--
-- So the reference is kept as a point in *client* coordinates and converted back through
-- the client area when it is wanted. Client coordinates are upper-left origin on every
-- platform, which screen coordinates are not -- macOS counts up from the bottom of the
-- primary display -- so this needs no per-platform arithmetic. The frame's top-left in
-- client coordinates is about (-border, -titleBar), so while the window is untouched the
-- conversion gives back exactly the frame's top-left and nothing changes; once the frame
-- has gone it gives the point the offsets were measured from, because wherever the
-- picture is put, its client area goes with it.
--
-- The reference is read the moment the window opens, which is always before a host can
-- have taken it: TrackFX_Show and TrackFX_GetFloatingWindow are two calls in one defer
-- cycle, and anything doing this runs on the defer loop as we do. That cuts both ways --
-- it is also why "has it been taken?" cannot be answered then and written down. Nothing
-- else has had a turn yet, so the answer at that instant is always no, and on macOS the
-- job is serialized in that same cycle. The question is therefore asked again every poll
-- cycle while the helper runs, and the answer left in a file for it (C.originLine).

local function handleAddress(hwnd)
  if not hwnd or not reaper.JS_Window_AddressFromHandle then return nil end
  return reaper.JS_Window_AddressFromHandle(hwnd)
end

local function sameHandle(a, b)
  if not a or not b then return false end
  return handleAddress(a) == handleAddress(b)
end

function C.frameRef(hwnd)
  if not hwnd or not reaper.JS_Window_GetRect or not reaper.JS_Window_ScreenToClient then
    return nil
  end
  local ok, left, top = reaper.JS_Window_GetRect(hwnd)
  if not ok then return nil end
  local x, y = reaper.JS_Window_ScreenToClient(hwnd, left, top)
  if not x then return nil end
  return { x = x, y = y, parent = handleAddress(reaper.JS_Window_GetParent(hwnd)) }
end

-- The screen point the offsets are measured from, as things stand now. Without a
-- reference to convert, the window's own frame -- which is what every version until now
-- used, and is still right whenever nothing has moved the window.
function C.clickOrigin(hwnd, ref)
  if ref and reaper.JS_Window_ClientToScreen then
    local x, y = reaper.JS_Window_ClientToScreen(hwnd, ref.x, ref.y)
    if x then return x, y end
  end
  local _, left, top = reaper.JS_Window_GetRect(hwnd)
  return left, top
end

-- Whether the window has been taken out of the frame it opened in. Asked of the geometry
-- rather than of any host by name, so it holds for whatever did it: a window that has
-- lost its frame has a different inset between frame and client area, and one that has
-- been re-parented has a different parent. Either way the reference has moved, and the
-- picture is now inside something that can clip it.
function C.frameChanged(hwnd, ref)
  if not ref then return false end
  local now = C.frameRef(hwnd)
  if not now then return false end
  return now.x ~= ref.x or now.y ~= ref.y or now.parent ~= ref.parent
end

-- The above as one line for the macOS helper: "0" while the window is in the frame it
-- opened in -- the helper then asks the window itself, as it always has -- or "1 x y" with
-- the point to measure the offsets from, in macOS screen coordinates (counted up from the
-- bottom of the primary display, which the helper flips into the space clicks are made in).
function C.originLine(hwnd, ref)
  if not hwnd or not ref then return "0" end
  if reaper.JS_Window_IsWindow and not reaper.JS_Window_IsWindow(hwnd) then return "0" end
  if not C.frameChanged(hwnd, ref) then return "0" end
  local x, y = C.clickOrigin(hwnd, ref)
  if not x then return "0" end
  return string.format("1 %d %d", math.floor(x + 0.5), math.floor(y + 0.5))
end

---------------------------------------------------------------- Hidden imports

-- The importer can work on a Kontakt window that is, for all practical purposes,
-- invisible (hideImport): its opacity - and the Load dialog's, when one is used - is
-- dropped to 2% for the duration. Not 0: Windows takes a fully transparent layered
-- window out of hit-testing, and the click fallback needs JS_Window_FromPoint to keep
-- answering with Kontakt. The window cannot be moved off-screen instead: the click
-- fallback works at screen positions with the real cursor on the target (macOS clicks
-- are routed by the window server; Kontakt's Qt checks the cursor on Windows), and the
-- cursor cannot leave the screen. With the extension's synthetic drop (NKI_DropFile)
-- there are no clicks at all, so nothing needs to hit-test the window and it can be
-- fully invisible: state "full" = 0.0 (drop path), true = 0.02 (click path),
-- false = restore.
function C.setImportHidden(hwnd, state)
  if not C.get("hideImport") or not reaper.JS_Window_SetOpacity then return end
  if not hwnd or (reaper.JS_Window_IsWindow and not reaper.JS_Window_IsWindow(hwnd)) then return end
  local alpha = 1.0
  if state == "full" then alpha = 0.0 elseif state then alpha = 0.02 end
  reaper.JS_Window_SetOpacity(hwnd, "ALPHA", alpha)
end

-- Best effort for dialogs found by title (macOS: the open panel is one of REAPER's own
-- windows, looked for while the helper runs). REAPER's main window is skipped - the
-- project's name sits in its title and could carry the word.
function C.hideDialogNamed(title)
  if not C.get("hideImport") or not reaper.JS_Window_SetOpacity then return end
  if not (reaper.JS_Window_ListAllTop and reaper.JS_Window_HandleFromAddress) then return end
  local main = reaper.GetMainHwnd()
  local _, list = reaper.JS_Window_ListAllTop()
  for address in list:gmatch("[^,]+") do
    local hwnd = reaper.JS_Window_HandleFromAddress(tonumber(address))
    if hwnd and not sameHandle(hwnd, main) and reaper.JS_Window_IsVisible(hwnd)
        and reaper.JS_Window_GetTitle(hwnd):find(title, 1, true) then
      reaper.JS_Window_SetOpacity(hwnd, "ALPHA", 0.02)
    end
  end
end

---------------------------------------------------------------- Windows automation

-- The top-level window a child sits in. Only asked while embedded: on Windows GetParent
-- answers with the owner for an ordinary top-level window, so walking up from an
-- untouched floating FX window would arrive at REAPER's main window.
local function winTopLevel(hwnd)
  local top = hwnd
  for _ = 1, 16 do
    local parent = reaper.JS_Window_GetParent(top)
    if not parent then return top end
    top = parent
  end
  return top
end

-- Posted click: Kontakt (Qt) only accepts it with the real cursor on the target.
--
-- Returns the window the click went to, and whether that window is Kontakt's. Embedded,
-- a point that belongs to the host instead is not clicked at all: the host's controls are
-- right there around the picture, and a posted click would press one of them. Floating,
-- the same point is only something lying over the spot, which the posted click goes
-- under, so it stays a warning as it always was.
local function winClick(fxHwnd, x, y, embedded)
  -- A child window cannot be brought to the front; the window holding it can.
  reaper.JS_Window_SetForeground(embedded and winTopLevel(fxHwnd) or fxHwnd)
  local target = reaper.JS_Window_FromPoint(x, y)
  if not target then return nil, "nothing on screen at that point" end
  local onKontakt = sameHandle(target, fxHwnd) or reaper.JS_Window_IsChild(fxHwnd, target)
  if not onKontakt and embedded then
    local host = reaper.JS_Window_GetParent(fxHwnd)
    -- Kontakt is itself a child of the host, so this is only asked once the point has
    -- been ruled out as Kontakt's own.
    if host and (sameHandle(target, host) or reaper.JS_Window_IsChild(host, target)) then
      return nil, "that spot belongs to the window Kontakt is embedded in"
    end
  end
  local cx, cy = reaper.JS_Window_ScreenToClient(target, x, y)
  reaper.JS_Mouse_SetPosition(x, y)
  reaper.JS_Window_SetFocus(target)
  reaper.JS_WindowMessage_Post(target, "WM_MOUSEMOVE", 0, 0, cx, cy)
  reaper.JS_WindowMessage_Post(target, "WM_LBUTTONDOWN", 1, 0, cx, cy)
  reaper.JS_WindowMessage_Post(target, "WM_LBUTTONUP", 0, 0, cx, cy)
  return target, onKontakt and nil or "something covers Kontakt at that spot"
end

local function winHandles(list)
  local result = {}
  for address in list:gmatch("[^,]+") do
    result[#result + 1] = reaper.JS_Window_HandleFromAddress(tonumber(address))
  end
  return result
end

local function winFindDialog(title)
  local _, list = reaper.JS_Window_ListAllTop()
  for _, hwnd in ipairs(winHandles(list)) do
    if reaper.JS_Window_IsVisible(hwnd) and reaper.JS_Window_GetClassName(hwnd) == "#32770"
      and reaper.JS_Window_GetTitle(hwnd):find(title, 1, true) then
      return hwnd
    end
  end
end

-- The "File name" field of the standard open dialog: the Edit with ID 1148 (cmb13).
-- (The address bar is also an Edit inside a ComboBox, ID 41477.)
local function winFileNameEdit(dialog)
  local _, list = reaper.JS_Window_ListAllChild(dialog)
  for _, hwnd in ipairs(winHandles(list)) do
    if reaper.JS_Window_GetClassName(hwnd) == "Edit" and reaper.JS_Window_GetLong(hwnd, "ID") == 1148 then
      return hwnd
    end
  end
end

-- Runs a defer-driven step function until it returns true (done) or a string (error).
-- Same reporting as C.runHelper: onLine(line) per status line, onDone(ok, lines).
local function winRun(steps, onLine, onDone, timeoutSec)
  local lines = {}
  local started = reaper.time_precise()
  local step, stepStart = 1, started
  local mouseX, mouseY = reaper.GetMousePosition()

  local ctx = {}
  function ctx.status(line)
    if line:match("^STEP") then line = line .. string.format("  [%.2fs]", reaper.time_precise() - started) end
    lines[#lines + 1] = line
    if onLine then onLine(line) end
  end
  function ctx.elapsed() return reaper.time_precise() - stepStart end
  function ctx.restoreMouse() reaper.JS_Mouse_SetPosition(mouseX, mouseY) end

  local function finish(ok, err)
    lines[#lines + 1] = ok and "DONE" or "ERROR: " .. err
    if onLine then onLine(lines[#lines]) end
    onDone(ok, lines)
  end

  local function poll()
    local result = steps[step](ctx)
    if type(result) == "string" then return finish(false, result) end
    if result then
      step = step + 1
      stepStart = reaper.time_precise()
      if not steps[step] then return finish(true) end
    end
    if reaper.time_precise() - started > timeoutSec then return finish(false, "timed out") end
    reaper.defer(poll)
  end
  poll()
end

-- Why the embedded case cannot be clicked: the picture is clipped to the host's own
-- layout, so the row the Files button is on may be scrolled out of sight even though the
-- window still reports it.
local EMBEDDED_HINT =
  ".\n\nKontakt's window has been taken into another window (ReaFXtive's embedded FX " ..
  "windows, a device rack, something similar). That works, but only while the top of " ..
  "Kontakt's picture is actually in view: scroll it into view, or turn embedding off " ..
  "for the import."

local function winLoad(job, frameRef, fxHwnd, onLine, onDone, timeoutSec)
  local dialog
  -- Read per click rather than once up front: a host that has taken the window moves it
  -- whenever its own layout moves, and the menu opened by the first click is drawn
  -- wherever the window is by the time of the second.
  local function origin() return C.clickOrigin(fxHwnd, frameRef) end
  winRun({
    function(ctx)
      if ctx.elapsed() < job.guiDelay then return false end
      if job.loadX < 0 then return "No \"Load...\" position for this Kontakt - expected Kontakt 7 or 8 (see C.kontaktOffsets)" end
      local embedded = C.frameChanged(fxHwnd, frameRef)
      if embedded then
        ctx.status("STEP the plugin window is embedded in another window")
      end
      local left, top = origin()
      ctx.status(string.format("STEP click Files button (offset %d,%d)", job.clickX, job.clickY))
      local target, problem = winClick(fxHwnd, left + job.clickX, top + job.clickY, embedded)
      if not target then
        return "Could not click Kontakt's Files button: " .. problem .. EMBEDDED_HINT
      end
      if problem then ctx.status("STEP warning: " .. problem) end
      return true
    end,
    function(ctx)
      if ctx.elapsed() < job.menuDelay then return false end
      local embedded = C.frameChanged(fxHwnd, frameRef)
      local left, top = origin()
      ctx.status(string.format("STEP click Load... (offset %d,%d)", job.loadX, job.loadY))
      local target, problem = winClick(fxHwnd, left + job.loadX, top + job.loadY, embedded)
      if not target then
        return "Could not click \"Load...\": " .. problem .. EMBEDDED_HINT
      end
      if problem then ctx.status("STEP warning: " .. problem) end
      ctx.restoreMouse()
      ctx.status('STEP wait for dialog containing "' .. job.dialogTitle .. '"')
      return true
    end,
    function(ctx)
      dialog = winFindDialog(job.dialogTitle)
      if not dialog then
        return ctx.elapsed() > 10 and "Load dialog did not appear - check C.kontaktOffsets for this Kontakt version"
      end
      C.setImportHidden(dialog, true)
      local edit = winFileNameEdit(dialog)
      if not edit then return "File name field not found in the Load dialog" end
      ctx.status("STEP open file")
      reaper.JS_Window_SetTitle(edit, job.path)
      reaper.JS_WindowMessage_Post(dialog, "WM_COMMAND", 1, 0, 0, 0) -- IDOK
      return true
    end,
    function(ctx)
      -- Kontakt loads the instrument on REAPER's main thread, so this resumes after loading
      if not reaper.JS_Window_IsWindow(dialog) or not reaper.JS_Window_IsVisible(dialog) then return true end
      if ctx.elapsed() > 5 then
        reaper.JS_WindowMessage_Post(dialog, "WM_COMMAND", 2, 0, 0, 0) -- IDCANCEL
        return "Load dialog did not accept the file"
      end
      return false
    end,
  }, onLine, onDone, timeoutSec)
end

---------------------------------------------------------------- REAPER side

-- Kontakt files NKI Importer loads: instruments (.nki) and multis (.nkm).
function C.isKontaktFile(path)
  local ext = path:lower():match("%.(%w+)$")
  return ext == "nki" or ext == "nkm"
end

function C.nameFromPath(path)
  return path:match("([^/\\]+)%.[nN][kK][iImM]$") or path:match("([^/\\]+)$")
end

-- Folder search limits: library folders hold huge Samples folders and deep trees.
local FOLDER_MAX_DEPTH = 8
local FOLDER_SKIP = { samples = true }

-- "Strings 2" before "Strings 10".
local function naturalKey(name)
  return name:lower():gsub("%d+", function(digits) return string.format("%012d", tonumber(digits)) end)
end

local function sortedListing(dir, enumerate)
  enumerate(dir, -1) -- re-read the folder instead of REAPER's cached listing
  local names = {}
  local i = 0
  while true do
    local name = enumerate(dir, i)
    if not name then break end
    names[#names + 1] = name
    i = i + 1
  end
  table.sort(names, function(a, b) return naturalKey(a) < naturalKey(b) end)
  return names
end

-- The Kontakt files in a folder and its subfolders, in folder order: { path, group }, where
-- group = the folder names from the given folder down, outermost first. Empty for a file.
function C.expandFolder(dir)
  dir = dir:gsub("[/\\]+$", "")
  local sep = C.isWindows and "\\" or "/"
  local found = {}
  local function walk(path, group, depth)
    for _, name in ipairs(sortedListing(path, reaper.EnumerateFiles)) do
      if C.isKontaktFile(name) then found[#found + 1] = { path = path .. sep .. name, group = group } end
    end
    if depth >= FOLDER_MAX_DEPTH then return end
    for _, sub in ipairs(sortedListing(path, reaper.EnumerateSubdirectories)) do
      if not FOLDER_SKIP[sub:lower()] and sub:sub(1, 1) ~= "." then
        local subGroup = { table.unpack(group) }
        subGroup[#subGroup + 1] = sub
        walk(path .. sep .. sub, subGroup, depth + 1)
      end
    end
  end
  walk(dir, { dir:match("([^/\\]+)$") }, 1)
  return found
end

-- Where a batch of new tracks goes: below the last selected track, else at the end.
function C.insertIndexBelowSelection()
  local selected = reaper.CountSelectedTracks(0)
  if selected == 0 then return reaper.CountTracks(0) end
  return math.floor(reaper.GetMediaTrackInfo_Value(reaper.GetSelectedTrack(0, selected - 1), "IP_TRACKNUMBER"))
end

-- Inserts tracks one after another from `index`, inside REAPER folder tracks named after each
-- track's group (folder names, outermost first) - folder tracks are added as needed. After
-- every insert the last track closes all open folders, so the block is valid at any point
-- (e.g. when loading is stopped halfway).
function C.trackPlacer(index)
  local P = { stack = {} }
  local last, lastOwnDepth -- the last inserted track, and its depth without the closing part
  local closing = 0 -- folders closed since the last insert

  local function place(name, isFolder)
    if last and reaper.ValidatePtr(last, "MediaTrack*") then
      reaper.SetMediaTrackInfo_Value(last, "I_FOLDERDEPTH", lastOwnDepth - closing)
      index = math.floor(reaper.GetMediaTrackInfo_Value(last, "IP_TRACKNUMBER")) -- tracks may have moved
    end
    closing = 0
    reaper.InsertTrackAtIndex(index, true)
    local track = reaper.GetTrack(0, index)
    index = index + 1
    reaper.GetSetMediaTrackInfo_String(track, "P_NAME", name, true)
    if isFolder then P.stack[#P.stack + 1] = name end
    last, lastOwnDepth = track, isFolder and 1 or 0
    reaper.SetMediaTrackInfo_Value(track, "I_FOLDERDEPTH", lastOwnDepth - #P.stack)
    return track
  end

  -- Inserts the track `name` inside the folder tracks for `group`.
  function P.insert(name, group)
    local shared = 0
    while shared < #P.stack and shared < #group and P.stack[shared + 1] == group[shared + 1] do
      shared = shared + 1
    end
    closing = closing + #P.stack - shared
    for i = #P.stack, shared + 1, -1 do P.stack[i] = nil end
    for i = shared + 1, #group do place(group[i], true) end
    return place(name, false)
  end

  return P
end

-- Inserts a track with Kontakt, floats the plugin window. `insert(name)` creates the named,
-- empty track (e.g. inside folder tracks); without it: "Track: Insert new track" below the
-- selection. Returns track, fxIndex, window title, window  -or-  nil, error message.
function C.createKontaktTrack(name, insert)
  reaper.Undo_BeginBlock()
  local track
  if insert then
    track = insert(name)
  else
    reaper.Main_OnCommand(40001, 0) -- Track: Insert new track
    track = reaper.GetSelectedTrack(0, 0)
    reaper.GetSetMediaTrackInfo_String(track, "P_NAME", name, true)
  end

  local fxName = C.get("fxName")
  local fx = reaper.TrackFX_AddByName(track, fxName, false, -1)
  if fx < 0 then
    reaper.Undo_EndBlock("NKI Importer: insert track", -1)
    return nil, "Could not add FX: " .. fxName
  end

  reaper.Undo_EndBlock("NKI Importer: insert " .. name, -1)

  reaper.TrackFX_Show(track, fx, 3)
  local hwnd = reaper.TrackFX_GetFloatingWindow(track, fx)
  if not hwnd then return nil, "Plugin window did not open" end
  -- The frame reference comes from here, in the same breath as the window: nothing has
  -- run in between that could have taken it anywhere (see "Where the window is").
  return track, fx, reaper.JS_Window_GetTitle(hwnd), hwnd, C.frameRef(hwnd)
end

function C.loadJob(path, fxTitle)
  return {
    path = path,
    fxTitle = fxTitle,
    clickX = C.getOffset("clickX"),
    clickY = C.getOffset("clickY"),
    loadX = C.getOffset("loadX"),
    loadY = C.getOffset("loadY"),
    menuKeys = C.getOffset("menuKeys"),
    menuDelay = C.get("menuDelay"),
    dialogTitle = C.get("dialogTitle"),
    openButton = C.get("openButton"),
    guiDelay = C.get("guiDelay"),
    restoreMouse = true,
  }
end

-- Clicks File > Load... in the floating Kontakt window and opens job.path.
-- onLine(line) gets progress, onDone(ok, lines) is called at the end.
function C.runLoad(job, frameRef, fxHwnd, onLine, onDone)
  if C.isMac then
    C.addOrigin(job, frameRef, fxHwnd)
    C.runHelper("load", job, onLine, onDone, 180,
                function()
                  C.hideDialogNamed(job.dialogTitle) -- the open panel is REAPER's window too
                  return C.originLine(fxHwnd, frameRef)
                end)
  else
    winLoad(job, frameRef, fxHwnd, onLine, onDone, 180)
  end
end

-- A starting value for the above, for the case where the window had already been taken
-- before the job was written. The live file is what the helper actually reads; this is
-- only what it falls back on if it cannot read one. While the frame is intact nothing is
-- passed and the helper goes on asking the window, exactly as before.
function C.addOrigin(job, frameRef, fxHwnd)
  if not C.frameChanged(fxHwnd, frameRef) then return end
  local x, y = C.clickOrigin(fxHwnd, frameRef)
  if not x then return end
  job.frameChanged = true
  job.originX = x
  -- macOS screen coordinates count upwards from the bottom of the primary display, which
  -- is not the space clicks are posted in. The helper has the screen height to flip it.
  job.originYUp = y
end

---------------------------------------------------------------- Chunk database

-- Captured Kontakt states, keyed by the loaded file's path. A patch that has gone
-- through the importer once loads afterwards straight from its chunk: headless,
-- instant, no window. The same database the NKI browser and chunk harvester use.
C.dbDir = reaper.GetResourcePath() .. "/KontaktChunkDB"

local function dbHash(s)
  local h = 5381
  for i = 1, #s do h = (h * 33 + s:byte(i)) & 0xFFFFFFFF end
  return string.format("%08x", h)
end

local function dbSanitize(name)
  name = name:gsub('[/\\:%*%?"<>|]', "-"):gsub("^%s+", ""):gsub("%s+$", "")
  return name ~= "" and name or "untitled"
end

-- chunk text for `path`, or nil
function C.dbLookup(path)
  local index = readFile(C.dbDir .. "/index.tsv") or ""
  for line in index:gmatch("[^\n]+") do
    local _, p, file = line:match("^(%x+)\t(.-)\t(.+)$")
    if p == path then return readFile(C.dbDir .. "/" .. file) end
  end
end

function C.dbSave(path, chunk)
  if C.dbLookup(path) then return end
  reaper.RecursiveCreateDirectory(C.dbDir, 0)
  local file = string.format("%s [%s].chunk", dbSanitize(C.nameFromPath(path)), dbHash(path))
  writeFile(C.dbDir .. "/" .. file, chunk)
  local f = io.open(C.dbDir .. "/index.tsv", "a")
  if f then
    f:write(string.format("%s\t%s\t%s\n", dbHash(path), path, file))
    f:close()
  end
end

function C.chunkLen(track, fx)
  local ok, chunk = reaper.TrackFX_GetNamedConfigParm(track, fx, "vst_chunk")
  return ok and #chunk or 0
end

-- Kontakt 7 keeps the patch name as plain UTF-16 in the state's metadata; the name
-- turning up there proves the load. Kontakt 8 compresses that block, so for it the
-- check never succeeds and growth + stability is the proof instead (see C.waitLoaded).
local B64 = {}
do
  local abc = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
  for i = 1, 64 do B64[abc:byte(i)] = i - 1 end
end

local function b64decode(s)
  local out, n, bits = {}, 0, 0
  for i = 1, #s do
    local v = B64[s:byte(i)]
    if v then
      n = (n << 6) | v
      bits = bits + 6
      if bits >= 8 then
        bits = bits - 8
        out[#out + 1] = string.char((n >> bits) & 0xFF)
      end
    end
  end
  return table.concat(out)
end

local function utf16(s)
  local t = {}
  for i = 1, #s do t[#t + 1] = s:sub(i, i) .. "\0" end
  return table.concat(t)
end

function C.chunkHasName(chunk, name)
  local bin = b64decode(chunk)
  if bin:find(utf16(name:sub(1, 24)), 1, true) then return true end
  return bin:find(utf16(name:sub(1, 12)), 1, true) ~= nil
end

-- Polls the plugin state until the patch shows in it, then hands the chunk on:
-- done(chunk) on a verified load, done(nil, grew) otherwise - grew says whether the
-- state ever grew past the empty instance at all (false: the file never loaded).
-- Verified means the patch name was found in the state (Kontakt 7), or the grown
-- state sat unchanged for two seconds (Kontakt 8, which compresses the name away).
-- Polled four times a second: every poll serializes the whole plugin state, and the
-- name check base64-decodes it, so faster is not free. Replaces the blind loadSettle
-- wait; loadSettle stays as the floor.
function C.waitLoaded(track, fx, path, emptyLen, onLine, done)
  local name = C.nameFromPath(path)
  local floorT = reaper.time_precise() + C.get("loadSettle")
  local deadline = reaper.time_precise() + 120
  local nextPoll = 0
  local lastLen, stable, grew = -1, 0, false
  local function poll()
    local now = reaper.time_precise()
    if now < nextPoll then return reaper.defer(poll) end
    nextPoll = now + 0.25
    if not reaper.ValidatePtr(track, "MediaTrack*") then return done(nil, grew) end
    local ok, chunk = reaper.TrackFX_GetNamedConfigParm(track, fx, "vst_chunk")
    if ok and #chunk > emptyLen + 3000 then
      grew = true
      stable = (#chunk == lastLen) and stable + 1 or 0
      lastLen = #chunk
      if now >= floorT and stable >= 2 then
        if (stable == 2 or stable == 5) and C.chunkHasName(chunk, name) then return done(chunk) end
        if stable >= 8 then return done(chunk) end -- two seconds unchanged
      end
    end
    if now > deadline then
      if onLine then onLine("STEP the state never settled - nothing captured") end
      return done(nil, grew)
    end
    reaper.defer(poll)
  end
  poll()
end

-- A track whose Kontakt plays a captured chunk: no window, no clicks, instant.
-- Nothing was loaded through Kontakt's UI on the chunk path, so nothing belongs on screen -
-- but applying a state can still raise the editor, and Kontakt raises it on its own threads a
-- moment later, so one hide is not enough. Same rule as the importer's own ending: a hidden
-- import leaves nothing up, a visible one may.
local function hideChunkWindow(track, fx)
  if not (C.get("hideImport") or C.get("closeWindowAfter")) then return end
  local until_ = reaper.time_precise() + 1.5
  local function sweep()
    if not reaper.ValidatePtr2(0, track, "MediaTrack*") then return end
    if reaper.TrackFX_GetFloatingWindow(track, fx) then reaper.TrackFX_Show(track, fx, 2) end
    if reaper.time_precise() < until_ then reaper.defer(sweep) end
  end
  sweep()
end

function C.loadFromChunk(name, chunk, insert)
  reaper.Undo_BeginBlock()
  local track
  if insert then
    track = insert(name)
  else
    reaper.Main_OnCommand(40001, 0) -- Track: Insert new track
    track = reaper.GetSelectedTrack(0, 0)
    reaper.GetSetMediaTrackInfo_String(track, "P_NAME", name, true)
  end
  local fx = reaper.TrackFX_AddByName(track, C.get("fxName"), false, -1)
  local ok = fx >= 0 and reaper.TrackFX_SetNamedConfigParm(track, fx, "vst_chunk", chunk)
  reaper.Undo_EndBlock("NKI Importer: " .. name .. " (from chunk)", -1)
  if not ok then return nil end
  hideChunkWindow(track, fx)
  return track, fx
end

-- Imports one file: new track with Kontakt, then File > Load... with the .nki/.nkm.
-- onLine(line) gets progress, onDone(ok, message, track, fx) is called at the end; on
-- failure message is the error plus a permission hint where one applies. `insert`: see
-- C.createKontaktTrack.
--
-- A file is not called loaded the moment its Load dialog closes. The dialog is a
-- Windows common dialog; Kontakt dismisses it when it has accepted the path, and then
-- reads the instrument on its own threads. Treating that as "done" is what let the
-- caller close the editor view and build the next instance while the sampler was still
-- working, and Kontakt 8 answers that by fast-failing the whole process.
function C.importFile(path, onLine, onDone, insert)
  -- Fast path: captured before - the chunk carries the whole state, no window needed.
  if C.get("captureChunks") then
    local chunk = C.dbLookup(path)
    if chunk then
      if onLine then onLine("STEP load from captured chunk (instant)") end
      local track, fx = C.loadFromChunk(C.nameFromPath(path), chunk, insert)
      if track then return onDone(true, nil, track, fx) end
      -- chunk would not apply (plugin missing?): fall through to the importer
    end
  end

  local track, fx, title, hwnd, frameRef = C.createKontaktTrack(C.nameFromPath(path), insert)
  if not track then return onDone(false, fx) end
  local emptyLen = C.chunkLen(track, fx)

  local function settle()
    if onLine then onLine("STEP wait for the patch to show in Kontakt's state") end
    C.waitLoaded(track, fx, path, emptyLen, onLine, function(chunk, grew)
      if not chunk and not grew then
        C.setImportHidden(hwnd, false) -- show what Kontakt actually did
        return onDone(false, "Kontakt's state never changed - the file did not load", track, fx)
      end
      if chunk and C.get("captureChunks") then C.dbSave(path, chunk) end
      -- A hidden import ends with nothing on screen; the window only stays when
      -- imports are visible and closing was not asked for.
      if C.get("hideImport") or C.get("closeWindowAfter") then
        reaper.TrackFX_Show(track, fx, 2)
      else
        C.setImportHidden(hwnd, false)
      end
      onDone(true, nil, track, fx)
    end)
  end

  local function clicks()
    C.setImportHidden(hwnd, true) -- clicks need hit-testing: near-invisible, not invisible
    C.runLoad(C.loadJob(path, title), frameRef, hwnd, onLine, function(ok, lines)
      if not ok then
        C.setImportHidden(hwnd, false)
        return onDone(false, lines[#lines] .. C.permissionHint(lines), track, fx)
      end
      settle()
    end)
  end

  -- Synthetic drop (NKI Importer extension 1.3+): the file lands on Kontakt's hidden
  -- window the way a Finder/Explorer drop would, delivered in-process. No menu, no
  -- Load dialog, no cursor, no Accessibility. Whatever the drop call answers, the
  -- plugin state is the referee: Kontakt has loaded drops it reported refusing, and
  -- clicking on top of one loads the patch twice. So an unconfirmed drop gets a grace
  -- period, and the clicks only run once the state has sat unchanged through it.
  if reaper.NKI_DropFile then
    C.setImportHidden(hwnd, "full") -- no clicks coming: fully invisible
    if reaper.NKI_DropFile(track, fx, path) then
      if onLine then onLine("STEP synthetic drop onto Kontakt") end
      return settle()
    end
    if onLine then onLine("STEP drop not confirmed - watching the state before clicking") end
    local graceEnd = reaper.time_precise() + 3.0
    local nextPoll = 0
    local function dropCheck()
      local now = reaper.time_precise()
      if now < nextPoll then return reaper.defer(dropCheck) end
      nextPoll = now + 0.25
      if not reaper.ValidatePtr(track, "MediaTrack*") then
        return onDone(false, "the track disappeared during the import")
      end
      if C.chunkLen(track, fx) > emptyLen + 3000 then
        if onLine then onLine("STEP the drop took after all - no clicks needed") end
        return settle()
      end
      if now > graceEnd then
        if onLine then onLine("STEP the drop did not take - falling back to clicks") end
        return clicks()
      end
      reaper.defer(dropCheck)
    end
    return dropCheck()
  elseif onLine then
    onLine("STEP no drop API (restart REAPER after updating the extension) - using clicks")
  end

  clicks()
end

-- Adds files to the import queue (same one the extension fills on drops). Returns true when
-- the import script is already running and will pick them up.
function C.enqueue(files)
  local queue = reaper.GetExtState(C.section, "dropQueue")
  for _, path in ipairs(files) do
    queue = queue == "" and path or queue .. "\n" .. path
  end
  reaper.SetExtState(C.section, "dropQueue", queue, false)
  return reaper.GetExtState(C.section, "busy") == "1"
end

-- Lists the selection of every open Explorer window into a UTF-8 file (console output would
-- go through the OEM code page and mangle non-ASCII paths).
local EXPLORER_PS1 = [==[
param([string]$out)
$paths = @()
$shell = New-Object -ComObject Shell.Application
foreach ($w in $shell.Windows()) {
  try { foreach ($i in $w.Document.SelectedItems()) { $paths += $i.Path } } catch {}
}
[IO.File]::WriteAllLines($out, [string[]]$paths)
]==]

-- Paths of the Kontakt files, and folders holding some, selected in Finder (macOS) or in open
-- Explorer windows (Windows). Also returns what the Finder/Explorer query printed, for
-- diagnosing an empty result.
function C.selectedKontaktFiles()
  local text, output
  if C.isMac then
    output = reaper.ExecProcess("/usr/bin/osascript -e " .. shellQuote([[
tell application "Finder" to set sel to selection as alias list
set out to ""
repeat with f in sel
  set out to out & POSIX path of f & linefeed
end repeat
return out]]), 10000) or ""
    text = output
  else
    local temp = os.getenv("TEMP") or C.dir
    local ps1, outFile = temp .. "\\nki_importer_explorer.ps1", temp .. "\\nki_importer_explorer.txt"
    writeFile(ps1, EXPLORER_PS1)
    os.remove(outFile)
    output = reaper.ExecProcess(string.format(
      'powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%s" "%s"', ps1, outFile), 15000) or ""
    text = readFile(outFile) or ""
    os.remove(outFile)
  end

  local files = {}
  -- (on macOS the ExecProcess output starts with the exit code line - not a path)
  for line in text:gmatch("[^\r\n]+") do
    local path = line:gsub("[/\\]+$", "")
    local absolute = path:match("^/") or path:match("^%a:[/\\]")
    if absolute and (C.isKontaktFile(path) or #C.expandFolder(path) > 0) then files[#files + 1] = path end
  end
  return files, output
end

-- The "Import selected NKI files in Finder/Explorer" actions: queue the selection and run
-- the import script (or let the already running one pick the files up).
function C.importSelectedFiles()
  local files, output = C.selectedKontaktFiles()
  if #files == 0 then
    local where = C.isMac and "Finder" or "Explorer"
    local msg = "No .nki or .nkm files, or folders with them, selected in " .. where .. "."
    if output:match("%S") and not output:match("^%s*0%s*$") then
      msg = msg .. "\n\n" .. where .. " query returned:\n" .. output:sub(1, 1000)
    end
    reaper.ShowMessageBox(msg, "NKI Importer", 0)
    return
  end
  if C.enqueue(files) then return end
  dofile(C.dir .. "Saxmand_NKI Importer - Import dropped files.lua")
end

return C
