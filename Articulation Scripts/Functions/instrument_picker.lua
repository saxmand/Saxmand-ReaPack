-- @noindex
-- Picking an instrument plugin out of a search field, as a popup.
--
-- REAPER's own Add FX browser is a window of its own: it takes the focus away from the
-- surface that asked for it, it lists everything rather than instruments, and whatever is
-- picked lands wherever REAPER thinks it should. A dummy instrument on a linked track is a
-- narrower question than that -- which instrument, and nothing else -- so it is asked
-- here, in the surface's own window, and the answer is handed back to the code that knows
-- where it goes (instrument_x_instrument.lua).
--
-- The shape is ReaFXtive's plugin browser, rebuilt without ReaFXtive around it: a field
-- with the keyboard as it opens, the list under it, and both worked with the same keys.
--
--   Typing              filters the list
--   Enter / Tab / Down  into the list
--   Up / Down           choose a row (Page Up / Down, Home / End too)
--   Enter               takes the chosen row
--   Tab, or typing      back to the field
--   A click             takes a row
--   Escape              closes
--
-- Only instruments are listed. REAPER says which an effect is in its own name -- the
-- format before the colon ends in "i" for one that plays notes: VSTi, VST3i, AUi, CLAPi,
-- LV2i -- so that is what is asked, rather than a list of names kept here.
--
-- Asked for with open() and drawn by every surface at the end of its window, the same way
-- the Instrument X menu is, and for the same reason: a popup belongs to the ID stack it is
-- opened against, so one opened from inside a menu would close with the menu.

local export = {}

local r = reaper

local POPUP = "articulationInstrumentPicker"
local WIDTH, HEIGHT = 460, 360
local NAME_W = 220   -- the names' column; the maker goes after it

----------------------------------------------------------------------------
-- What is installed
----------------------------------------------------------------------------

-- An effect's name without the format in front of it or the maker after it, which is what
-- the list is sorted and searched on. REAPER's own spelling is kept in `add`: that is what
-- it wants back when asked to add the thing.
local function shortName(full)
    local name = full:gsub("^[^:]+:%s*", "")
    name = name:gsub("%s*%([^()]*%)%s*$", "")
    return name
end

-- Whether REAPER calls this one an instrument. The format before the colon ends in "i" for
-- everything that plays notes, and in nothing else.
local function isInstrument(full)
    local format = full:match("^([^:]+):")
    return format ~= nil and format:sub(-1) == "i"
end

local installed

local function plugins()
    if installed then return installed end
    installed = {}
    if r.EnumInstalledFX then
        local i = 0
        while true do
            local ok, name, ident = r.EnumInstalledFX(i)
            if not ok or not name then break end
            if isInstrument(name) then
                installed[#installed + 1] = {
                    name = shortName(name),
                    full = name,
                    add = name,
                    ident = ident,
                    format = name:match("^([^:]+):") or "",
                    maker = name:match("%(([^()]*)%)%s*$") or "",
                }
            end
            i = i + 1
        end
    end
    table.sort(installed, function(a, b)
        local la, lb = a.name:lower(), b.name:lower()
        if la ~= lb then return la < lb end
        return a.format < b.format
    end)
    return installed
end

-- Read again next time. For after a plugin rescan.
function export.reload() installed = nil end

-- Every word of the query somewhere in the text, in any order and in any case. The same
-- rule the Script browser's search uses for its one-word terms.
function export.matches(query, text)
    if query == "" then return true end
    local low = text:lower()
    for word in query:lower():gmatch("%S+") do
        if not low:find(word, 1, true) then return false end
    end
    return true
end

local function rowsFor(query)
    local out = {}
    for _, p in ipairs(plugins()) do
        if export.matches(query, p.full) then out[#out + 1] = p end
    end
    return out
end

----------------------------------------------------------------------------
-- The popup
----------------------------------------------------------------------------

local state      -- the open popup's: query, which row, where the keyboard is
local wanted     -- a surface has asked for it and has not drawn it yet
local pending    -- what was picked, to hand back once the popup has gone
local title      -- the line above the field, saying what this is for
local onPick     -- what to do with the answer
local drawnAt    -- when a surface last drew us

-- Whether there is anything to draw it. A surface draws it every frame, so inside the
-- Background Server the answer is yes while a surface is open; the standalone actions run
-- in a state of their own where nothing ever draws it, and the answer there is always no.
--
-- A caller that gets false has to ask its question another way -- REAPER's own Add FX
-- browser, for the dummy instrument -- rather than wait for a popup nobody will show.
function export.available()
    return drawnAt ~= nil and (r.time_precise() - drawnAt) < 1
end

-- Asked for by a surface. `fn` is handed the plugin picked: { name, full, add, ident,
-- format, maker }. It runs once the popup has closed, so it is free to open a window of
-- its own.
--
-- False when nothing can draw it, having done nothing.
function export.open(prompt, fn)
    if not export.available() then return false end
    wanted = true
    title = prompt
    onPick = fn
    return true
end

-- Whether it is on screen, or about to be. The surfaces ask so that what is typed into the
-- field is not also read as an articulation trigger: they take the keyboard off the
-- context at the top of their window, long before this is drawn.
function export.showing()
    return wanted == true or state ~= nil
end

local function dimColor(ctx)
    return r.ImGui_GetStyleColor(ctx, r.ImGui_Col_TextDisabled())
end

-- The next row at or after `from` that can be taken, walking in `step`.
local function nextRow(rows, from, step)
    local i = from
    while rows[i] do
        if not rows[i].heading then return i end
        i = i + step
    end
    return nil
end

local function draw(ctx)
    local s = state

    -- The rows, read again whenever the query changes.
    if s.rows == nil or s.rowsKey ~= s.query then
        s.rows, s.rowsKey = rowsFor(s.query), s.query
        s.sel = nextRow(s.rows, 1, 1)
        s.scrollTo = true
    end
    local rows = s.rows
    local inList = s.mode == "list"

    if title then r.ImGui_TextDisabled(ctx, title) end

    -- The field. While the list has the keyboard the field is read-only and carries
    -- another id, so ImGui does not hold it active: what is typed then goes to the query
    -- here and the field reads it again when it comes back.
    local frameH = r.ImGui_GetFrameHeight(ctx)
    r.ImGui_SetNextItemWidth(ctx, WIDTH - frameH - 4)
    if s.focus then
        r.ImGui_SetKeyboardFocusHere(ctx)
        s.focus = false
    end
    local typedIn, query = r.ImGui_InputTextWithHint(ctx,
        inList and "##instrumentSearchHeld" or "##instrumentSearch",
        "Search instruments", s.query,
        inList and r.ImGui_InputTextFlags_ReadOnly() or 0)
    local fieldActive = r.ImGui_IsItemActive(ctx)
    if not inList and typedIn and query ~= s.query then s.query = query end

    -- Clearing it. Escape closes the popup, which is what Escape does to a popup, so the
    -- search has a button of its own instead.
    r.ImGui_SameLine(ctx, 0, 4)
    if r.ImGui_Button(ctx, "x##instrumentSearchClear", frameH, frameH) then
        s.query, s.mode, s.focus = "", "field", true
    end
    if r.ImGui_IsItemHovered(ctx) then r.ImGui_SetTooltip(ctx, "Clear the search") end

    -- Into the list.
    if not inList and (r.ImGui_IsKeyPressed(ctx, r.ImGui_Key_Enter(), false)
            or r.ImGui_IsKeyPressed(ctx, r.ImGui_Key_KeypadEnter(), false)
            or r.ImGui_IsKeyPressed(ctx, r.ImGui_Key_Tab(), false)
            or r.ImGui_IsKeyPressed(ctx, r.ImGui_Key_DownArrow(), false)) then
        s.mode = "list"
        s.sel = s.sel or nextRow(rows, 1, 1)
        s.scrollTo = true
    end
    -- Clicked back into the field.
    if inList and fieldActive and r.ImGui_IsMouseClicked(ctx, r.ImGui_MouseButton_Left()) then
        s.mode, s.focus = "field", true
    end

    local chosen
    if inList then
        local function move(step, count)
            local i = s.sel or 0
            for _ = 1, count or 1 do
                local next_ = nextRow(rows, i + step, step)
                if not next_ then break end
                i = next_
            end
            if i ~= 0 then s.sel, s.scrollTo = i, true end
        end
        if r.ImGui_IsKeyPressed(ctx, r.ImGui_Key_DownArrow(), true) then move(1) end
        if r.ImGui_IsKeyPressed(ctx, r.ImGui_Key_UpArrow(), true) then move(-1) end
        if r.ImGui_IsKeyPressed(ctx, r.ImGui_Key_PageDown(), true) then move(1, 10) end
        if r.ImGui_IsKeyPressed(ctx, r.ImGui_Key_PageUp(), true) then move(-1, 10) end
        if r.ImGui_IsKeyPressed(ctx, r.ImGui_Key_Home(), false) then
            s.sel, s.scrollTo = nextRow(rows, 1, 1), true
        end
        if r.ImGui_IsKeyPressed(ctx, r.ImGui_Key_End(), false) then
            s.sel, s.scrollTo = nextRow(rows, #rows, -1), true
        end
        if (r.ImGui_IsKeyPressed(ctx, r.ImGui_Key_Enter(), false)
                or r.ImGui_IsKeyPressed(ctx, r.ImGui_Key_KeypadEnter(), false))
                and rows[s.sel] then
            chosen = rows[s.sel]
        end
        if r.ImGui_IsKeyPressed(ctx, r.ImGui_Key_Tab(), false) then
            s.mode, s.focus = "field", true
        end
        -- Typing in the list is typing in the field: the search goes on from where it was.
        local typed, i = {}, 0
        while true do
            local ok, c = r.ImGui_GetInputQueueCharacter(ctx, i)
            if not ok or not c then break end
            -- The private-use block is where a function key arrives as a character.
            if c >= 32 and c ~= 127 and not (c >= 0xF700 and c <= 0xF8FF) then
                typed[#typed + 1] = utf8.char(c)
            end
            i = i + 1
        end
        if #typed > 0 then
            s.query = s.query .. table.concat(typed)
            s.mode, s.focus = "field", true
        end
        if r.ImGui_IsKeyPressed(ctx, r.ImGui_Key_Backspace(), true) then
            s.query = s.query:gsub("[%z\1-\127\194-\244][\128-\191]*$", "")
            s.mode, s.focus = "field", true
        end
    end

    -- The rows. Only those in view are drawn: a machine with a lot of instruments on it
    -- has a lot of rows, and all of them every frame is a lot of nothing.
    local rowH = math.floor(r.ImGui_GetTextLineHeightWithSpacing(ctx) + 2)
    if r.ImGui_BeginChild(ctx, "##instrumentRows", WIDTH, HEIGHT) then
        local list = r.ImGui_GetWindowDrawList(ctx)
        local avail = r.ImGui_GetContentRegionAvail(ctx)
        if #rows == 0 then
            r.ImGui_TextDisabled(ctx, s.query == "" and "No instrument plugins found"
                                     or "No instrument matches")
        end

        -- The chosen row kept in view.
        if s.scrollTo and s.sel then
            local y, top, h = (s.sel - 1) * rowH, r.ImGui_GetScrollY(ctx), HEIGHT - 8
            if y < top then r.ImGui_SetScrollY(ctx, y)
            elseif y + rowH > top + h then r.ImGui_SetScrollY(ctx, y + rowH - h) end
            s.scrollTo = false
        end

        local first = math.max(1, math.floor(r.ImGui_GetScrollY(ctx) / rowH))
        local last = math.min(#rows, first + math.ceil(HEIGHT / rowH) + 2)
        local ox, oy = r.ImGui_GetCursorScreenPos(ctx)
        local mdx, mdy = r.ImGui_GetMouseDelta(ctx)
        local mouseMoved = (mdx ~= 0 or mdy ~= 0)
        local text = r.ImGui_GetStyleColor(ctx, r.ImGui_Col_Text())
        local dim = dimColor(ctx)

        r.ImGui_PushStyleVar(ctx, r.ImGui_StyleVar_ItemSpacing(), 0, 0)
        for i = first, last do
            local row = rows[i]
            local y = oy + (i - 1) * rowH
            r.ImGui_SetCursorScreenPos(ctx, ox, y)
            local selected = s.sel == i
            if r.ImGui_Selectable(ctx, "##instrumentRow" .. i, selected and inList, 0,
                                  avail, rowH) then
                chosen = row
            end
            if r.ImGui_IsItemHovered(ctx) and mouseMoved then s.sel = i end
            -- Where Enter would go while the field still has the keyboard: outlined
            -- rather than filled, so it reads as the next step and not as a choice made.
            if selected and not inList then
                r.ImGui_DrawList_AddRect(list, ox + 0.5, y + 0.5, ox + avail - 0.5,
                                         y + rowH - 0.5, (text & 0xFFFFFF00) | 0x50, 3)
            end
            local tx = ox + 6
            local labelEnd = math.min(ox + avail - 12, tx + NAME_W)
            r.ImGui_PushClipRect(ctx, tx, y, labelEnd, y + rowH, true)
            r.ImGui_DrawList_AddText(list, tx, y + 2, text, row.name)
            r.ImGui_PopClipRect(ctx)
            -- What kind it is, at the right, and who made it in between.
            local kindW = r.ImGui_CalcTextSize(ctx, row.format)
            r.ImGui_DrawList_AddText(list, ox + avail - kindW - 6, y + 2, dim, row.format)
            if row.maker ~= "" then
                local mx = tx + NAME_W + 8
                r.ImGui_PushClipRect(ctx, mx, y, ox + avail - kindW - 12, y + rowH, true)
                r.ImGui_DrawList_AddText(list, mx, y + 2, dim, row.maker)
                r.ImGui_PopClipRect(ctx)
            end
        end
        r.ImGui_PopStyleVar(ctx)
        -- The scrollbar is told how long the list is by something standing at its end.
        r.ImGui_SetCursorScreenPos(ctx, ox, oy + #rows * rowH)
        r.ImGui_Dummy(ctx, 1, 1)
        r.ImGui_EndChild(ctx)
    end

    return chosen
end

-- Drawn by the surface at the end of its window, every frame.
function export.imguiFrame(ctx)
    drawnAt = r.time_precise()

    -- What was picked last frame, handed back now that the popup has gone: what happens
    -- next opens plugin windows of its own, which do not belong on top of a popup.
    if pending then
        local fn, row = pending[1], pending[2]
        pending = nil
        local ok, err = pcall(fn, row)
        if not ok then r.MB(tostring(err), "Articulation Scripts", 0) end
    end

    if wanted then
        wanted = nil
        state = { query = "", mode = "field", focus = true }
        r.ImGui_OpenPopup(ctx, POPUP)
    end

    if r.ImGui_BeginPopup(ctx, POPUP) then
        local chosen = draw(ctx)
        if chosen then
            if onPick then pending = { onPick, chosen } end
            r.ImGui_CloseCurrentPopup(ctx)
        end
        r.ImGui_EndPopup(ctx)
    elseif state then
        state = nil
    end
end

return export
