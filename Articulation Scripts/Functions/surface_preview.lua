-- @noindex
-- What a map will look like on the surfaces, without putting it on a track.
--
-- WHY THIS EXISTS
--
-- A map's surfaces could only be seen by generating the script, putting it on a track and
-- opening the Background Server -- which is a long way round for the question "is this
-- laid out right?". The browser holds maps that are on no track at all, and the Creator
-- holds one that may never have been written out, and both of them already show the map
-- as a table. This shows the same map as its surfaces instead.
--
-- WHAT IT IS AND IS NOT
--
-- A likeness. It is not the surfaces themselves: each of those owns a window and reads what
-- the Background Server knows about the track in front of it. Nothing here opens a window
-- -- it draws into whatever the caller has open -- and nothing here has a track.
--
-- It does answer a press. Clicking an articulation chooses it, as pressing it on a surface
-- would, and the layers the arrangement hangs on that choice go on and off show just as
-- they would there. That is most of what the preview is for: whether a map's layering reads
-- right cannot be told from a still picture of its first articulations.
--
-- A press chooses and nothing more. It does not sound the articulation: the only window
-- that draws these shows maps that are on no track at all, and reading a map should not
-- play notes at whatever instrument happens to be loaded. The Creator, whose map IS on a
-- track, has no preview to press -- it writes the script out instead, and the real surfaces
-- answer a press as they always did.
--
-- What it does share is every rule that decides how a map reads: which articulations are
-- on which layer and which of those are showing (dynamic_layers), what colour a group or
-- an articulation is (articulation_colors), which icon sits before a name
-- (articulation_icons), which computer key answers to an articulation
-- (read_articulation_script, the same pass the running script goes through), and how the
-- web surface is laid out for this map (surface_layout). A preview drawn to its own rules
-- would be a picture of a surface that does not exist.
--
-- The web surface is the one that cannot be reused: it is a web page, and a page cannot be
-- drawn into an ImGui window. What is drawn for it is its LAYOUT -- the lines the keys fall
-- into for the mode and the switches this map was last laid out with, with the names beside
-- them where it asks for those -- and each key in the colours the page gives it. That is
-- the question the mode switches are there to answer.

local export = {}

local articulation_colors = require("articulation_colors")
local articulation_icons  = require("articulation_icons")
local dynamic_layers      = require("dynamic_layers")
local live_articulations  = require("live_articulations")
local surface_layout      = require("surface_layout")
local default_settings    = require("default_settings")

-- The four things the preview can show, in the order they are offered.
--
-- "Setup table" first, because it is what the preview showed before any of this and what
-- is wanted most of the time; the three surfaces after it in the order a map is usually
-- met -- the web surface on a tablet, the keyboard under the hands, the list beside the
-- arrangement.
export.VIEWS = {
    { id = "table", label = "Setup table",
      tip = "The map as a table: every column it uses, every articulation in it." },
    { id = "web", label = "Web surface",
      tip = "How the web surface lays this map out, in the mode and with the switches\n" ..
            "this map was last laid out with, and in the colours it gives each key." },
    { id = "keyboard", label = "Keyboard trigger",
      tip = "Which computer key each articulation answers to, and what the key carries:\n" ..
            "the layer round it, the group across the top, the articulation along the\n" ..
            "bottom." },
    { id = "list", label = "List overview",
      tip = "The map as the list beside the arrangement shows it: a heading per layer\n" ..
            "and per group, and the articulations under them." },
}

export.DEFAULT = "table"

-- Whether an id is one of the four. A view remembered in the settings outlives the name
-- it was remembered under, so what is read back is checked rather than trusted.
function export.isView(id)
    for _, view in ipairs(export.VIEWS) do
        if view.id == id then return true end
    end
    return false
end

-- =================================================================================
-- The map, as the surfaces see it
-- =================================================================================

-- The surface tables for a map: its articulations in order, a layer at a time, and under
-- the computer key each one answers to.
--
-- Built by the same pass the running script goes through -- see
-- read_articulation_script.artsFromMap and tablesFromArts -- so the keys an unset map is
-- given here are the keys it would be given on a track, and not a second guess at them.
--
-- creatorVersion has to be past 0.5, which is where the map's own description became the
-- thing a script is read from: a map in the Creator has not been written out and has no
-- version of its own yet, so it is told it is this one.
local function build(map)
    local reader = require("read_articulation_script")
    local described = {
        creatorVersion = tonumber(map.creatorVersion) or
            tonumber(articulationScriptCreatorVersionNumber) or 1,
        tableInfo = map.tableInfo or {},
        mapping = map.mapping or {},
        layerInfo = map.layerInfo or {},
        instrumentSettings = map.instrumentSettings or {},
    }
    if described.creatorVersion <= 0.5 then described.creatorVersion = 1 end

    -- The reading pass asks the map's own instrument settings for one thing -- whether a
    -- group is only a way of arranging the table or part of what an articulation is
    -- called -- and it asks the global the system keeps them in, because every other
    -- caller of it is working on the map that global belongs to.
    --
    -- This caller is not: the browser previews a map that is on no track, which may not be
    -- the map whose settings are loaded, and need not be any map at all. So the map's own
    -- are put there for the length of the build and whatever was there is put back. Both
    -- halves matter: without the first, a preview would name its articulations by somebody
    -- else's rule, and without the second, looking at a map in the browser would change
    -- how the Creator writes the one it has open.
    local held = instrumentSettings
    instrumentSettings = described.instrumentSettings
    local ok, arts = pcall(reader.artsFromMap, described)
    local tables, layers, keys
    if ok then ok, tables, layers, keys = pcall(reader.tablesFromArts, arts) end
    instrumentSettings = held

    -- A map that cannot be read is shown as empty rather than taking the window down with
    -- it. The preview is a convenience, and a half-written map in the Creator -- a column
    -- added and not yet filled in -- is a thing people have open while they work.
    if not ok then return { arts = {}, layers = {}, keys = {},
                            layerInfo = described.layerInfo, mapName = map.mapName,
                            instrumentSettings = described.instrumentSettings,
                            unreadable = true } end

    return { arts = tables, layers = layers, keys = keys,
             layerInfo = described.layerInfo, mapName = map.mapName,
             instrumentSettings = described.instrumentSettings }
end

-- How long a build is kept before it is worked out again.
--
-- The build walks every row against every column the map uses, which is too much to do
-- sixty times a second on a map of any size. The browser's map does not change at all
-- while it is being looked at, and the Creator's changes as it is typed into, so a token
-- that changes rebuilds at once and everything else is picked up within this.
local REFRESH = 0.35

local cached, cachedToken, cachedAt = nil, nil, nil
-- Putting every layer back to where it starts, which belongs with the choice further down
-- and is named here because the build is where a different map is first noticed.
local unpress

-- token says which map this is: a rebuild happens the moment it changes, whatever the
-- clock says. live says the map can change without the token changing, which is true of
-- the one being edited and false of one being looked at.
function export.tablesFor(map, token, live)
    local now = reaper.time_precise()
    local stale = cached == nil or cachedToken ~= token
        or (live and (now - (cachedAt or 0)) > REFRESH)
    if stale then
        -- A different map is a different set of layers, so what was pressed on the last one
        -- means nothing here: its layer 2 is not this one's. Only on a different map -- the
        -- same one rebuilt as it is edited keeps what was pressed, which is what forget()
        -- below is about. Put back to where each layer starts, which for a switch is off.
        if cachedToken ~= token then unpress() end
        cached = build(map or {})
        cachedToken = token
        cachedAt = now
    end
    return cached
end

-- Forgets what was built, so the next ask builds again. For a caller that has just
-- changed the map and wants the preview to say so now rather than within REFRESH.
--
-- The choice is not forgotten with it: this is the same map, a row of it just changed, and
-- somebody pressing their way through a map's layers while editing it is not asking to be
-- put back to the top on every keystroke. A choice that no longer fits a shortened layer is
-- dealt with where it is read, below.
function export.forget()
    cached, cachedToken, cachedAt = nil, nil, nil
end

-- =================================================================================
-- What is chosen on it
-- =================================================================================

-- Which articulation is chosen in each layer:
--
--   chosen[layerNumber] = its index in that layer, counting from ZERO
--
-- From zero because that is what dynamic_layers.visibleFor takes: on a real surface the
-- number comes off a slider, and the preview asks the same question with the same numbers
-- rather than keeping a second convention of its own and converting at the boundary.
--
-- One table for the module, not one per view, so switching between the keyboard and the
-- list shows the same map in the same state rather than resetting what was pressed.
local chosen = {}

-- Nothing pressed anywhere, which is every layer back at the place it starts from. Emptied
-- rather than filled in: where a layer starts is worked out as it is read, so it is one
-- answer rather than two that could differ.
function unpress()
    chosen = {}
end

-- Where a layer stands before anything has been pressed.
--
-- The first articulation, unless the layer holds only that one -- which makes it a switch
-- rather than a choice, and a switch starts off. That is what the generated script does
-- with it (initIndex in export.lua), so it is what the preview has to show: a map whose
-- toggles all came up on would show the layers they govern when the script would not.
--
-- Off is the one place a layer's slider has past its last articulation, which is nothing
-- chosen in that layer. Counting from zero as the slider does, that is the count itself.
local function startsAt(data, number)
    if dynamic_layers.layerIsASwitch(data and data.layers, number) then
        return dynamic_layers.articulationsIn((data.layers or {})[number])
    end
    return 0
end

-- The choice, per layer, as visibleFor wants it, with anything that no longer fits put back
-- to where the layer starts.
--
-- A map is edited while it is previewed: an articulation deleted leaves an index pointing
-- past the end of its layer, and nothing downstream would fault on that -- it would simply
-- find no arrangement for an articulation that is not there and show everything. Which is a
-- preview quietly telling the wrong story, so it is clamped here instead.
--
-- The slider runs one place past the last articulation, and that place is allowed: it is
-- where a layer with nothing chosen in it sits, which is a switch switched off.
local function selection(data)
    local out = {}
    for number, articulations in ipairs(data.layers or {}) do
        local start = startsAt(data, number)
        local want = chosen[number] or start
        local count = #(articulations or {})
        if count == 0 or want < 0 or want > count then want = start end
        out[number] = want
    end
    return out
end

-- Taking a press on an articulation: it becomes the chosen one in its layer.
--
-- Unless its layer holds only that one. There is nothing to choose between, so the press is
-- a switch being thrown: on if it was off, and off again if it was on. Pressing the only
-- articulation of a layer and having nothing happen is the one thing the preview could do
-- with it that says nothing at all about the map.
local function take(data, art)
    if type(art) ~= "table" or not art.layer or not art.artIndex then return end
    if dynamic_layers.layerIsASwitch(data and data.layers, art.layer)
        and chosen[art.layer] == art.artIndex then
        chosen[art.layer] = art.artIndex + 1
        return
    end
    chosen[art.layer] = art.artIndex
end

-- Whether a press landed on something that was drawn rather than laid out.
--
-- The keyboard and the tablet are drawn straight into the window's draw list, so there is
-- no ImGui item to ask IsItemClicked about and the press is answered from where the mouse
-- is. Guarded by the window being hovered, which is what keeps a popup standing over the
-- preview from being clicked through, and by an optional clip -- a key that fell off the
-- bottom of the tablet is not on the tablet and cannot be pressed.
--
-- Answers both whether it was pressed and whether it is merely under the mouse, the second
-- being what the drawing needs to show that a thing can be pressed at all.
local function pressed(ctx, x1, y1, x2, y2, clip)
    if not reaper.ImGui_IsWindowHovered(ctx) then return false, false end
    local mx, my = reaper.ImGui_GetMousePos(ctx)
    if clip and not (mx >= clip[1] and mx < clip[3] and my >= clip[2] and my < clip[4]) then
        return false, false
    end
    local over = mx >= x1 and mx < x2 and my >= y1 and my < y2
    if not over then return false, false end
    return reaper.ImGui_IsMouseClicked(ctx, 0), true
end

-- The surfaces' own settings, so a preview is drawn the way the surfaces are set up
-- rather than the way they ship. Read once a second: these change in another script's
-- window, and reading an ExtState on every frame of every preview is work for nothing.
local settingsCache, settingsAt
function export.settings()
    local now = reaper.time_precise()
    if not settingsCache or (now - (settingsAt or 0)) > 1 then
        settingsCache = default_settings.getSurfaceSettings()
        settingsAt = now
    end
    return settingsCache
end

-- =================================================================================
-- The row of buttons
-- =================================================================================

-- The four buttons, drawn as one row, with the chosen one lit.
--
-- Answers the id that is chosen after the row has been drawn, which is the one that was
-- chosen before it unless a button was pressed. Drawn the way the browser's view buttons
-- are -- the chosen one is a button, the rest are their labels -- because that is what
-- picking between views already looks like in this system.
function export.buttons(ctx, chosen, opts)
    opts = opts or {}
    local grey = opts.grey or 0x777777FF
    local transparent = opts.transparent or 0x00000000
    if not export.isView(chosen) then chosen = export.DEFAULT end
    for number, view in ipairs(export.VIEWS) do
        if number > 1 then reaper.ImGui_SameLine(ctx) end
        local isChosen = view.id == chosen
        if not isChosen then
            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), transparent)
            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), grey)
        end
        if reaper.ImGui_Button(ctx, view.label .. "###preview" .. view.id) then
            chosen = view.id
        end
        if not isChosen then reaper.ImGui_PopStyleColor(ctx, 2) end
        if opts.tip then opts.tip(view.tip) end
    end
    return chosen
end

-- =================================================================================
-- What the surfaces share
-- =================================================================================

-- Which layers are on show, for what is chosen on the preview.
--
-- The arrangement in the Creator hides a layer depending on what is chosen on the ones
-- before it. Nothing chosen anywhere is the first articulation of each, which is the
-- surface as it arrives; pressing one changes the answer here, and the layers it governs
-- come and go in the drawing, which is the whole of what makes this worth pressing.
local function showing(data)
    return dynamic_layers.visibleFor(data.layers, selection(data), data.layerInfo)
end

-- Whether this is the articulation chosen in its layer, which is what the surfaces light.
-- Given the choice rather than the map: each draw works it out once and asks this of every
-- articulation it draws, and building the table per key would be a walk of the map per key.
local function isChosen(chose, art)
    if type(art) ~= "table" or not art.layer then return false end
    return chose[art.layer] == art.artIndex
end

-- What a layer is called here, which is what the surfaces call it: the name given in the
-- Creator, without the part that joins it to the layers standing for the same thing, and
-- its number where it was never named.
local function layerTitle(data, number)
    local info = data.layerInfo
        and (data.layerInfo[number] or data.layerInfo[tostring(number)])
    local name = info and info.name
    if type(name) == "string" and name ~= "" then
        return dynamic_layers.shownName(name)
    end
    return "Layer " .. number
end

-- The name an articulation is shown under, which for a live one is the name a note
-- carries for it rather than a mark of its own.
local function artTitle(art)
    local title = art.title or ""
    if art.live then title = live_articulations.nameOnNote(title) or title end
    return title
end

-- A map with nothing in it, said once rather than three times.
local function sayEmpty(ctx, grey)
    reaper.ImGui_TextColored(ctx, grey or 0x777777FF,
        "Nothing to show yet: this map has no articulations.")
end

-- The articulations that are on show, in layer order, which is what every surface here
-- walks. A layer the arrangement hides is left out, as it is on the surfaces.
local function visibleArts(data)
    local shown = showing(data)
    local out = {}
    for number, articulations in ipairs(data.layers or {}) do
        if shown[number] ~= false then
            for _, art in ipairs(articulations or {}) do
                out[#out + 1] = art
            end
        end
    end
    return out
end

-- =================================================================================
-- The List Overview
-- =================================================================================

local function drawList(ctx, data, opts)
    local settings = export.settings()
    local grey = opts.grey or 0x777777FF
    local drawListHandle = reaper.ImGui_GetWindowDrawList(ctx)
    local shown = showing(data)
    local chose = selection(data)
    local layers = data.layers or {}
    local manyLayers = #layers > 1

    if #(data.arts or {}) == 0 then return sayEmpty(ctx, grey) end

    -- A line round the whole of it, as the tablet has round its screen. Without one the
    -- list runs to the edge of whatever panel it is in and there is nothing to say where
    -- the surface stops and the window holding it begins. Drawn first, at the full width,
    -- and closed off at the bottom once the rows have said how tall they were.
    local frameX, frameY = reaper.ImGui_GetCursorScreenPos(ctx)
    local frameW = reaper.ImGui_GetContentRegionAvail(ctx)
    local pad = 4
    reaper.ImGui_Dummy(ctx, 1, pad)
    reaper.ImGui_Indent(ctx, pad)

    -- The same three questions the surface asks once a frame rather than per row.
    local showGroupColor = settings.listOverview_showGroupColor ~= false
    local showGroupHeader = settings.listOverview_showGroupNameAsHeader ~= false
    local showLayerText = settings.listOverview_showLayerText ~= false
    local showLayerTextAlone = settings.listOverview_showLayerTextWithSingleArticulation ~= false
    local colorFull = settings.listOverview_colorFull == true
    local showIcons = settings.listOverview_showIcons ~= false
        and articulation_icons.available()

    local textHeight = reaper.ImGui_GetTextLineHeight(ctx)
    local iconHeight = math.ceil(textHeight * (settings.listOverview_iconSize or 150) / 100)
    local iconWidth = articulation_icons.widthFor(iconHeight)

    for number, articulations in ipairs(layers) do
        if shown[number] ~= false then
            local layerColor = articulations[1] and tonumber(articulations[1].layerColor)
            local layerTop

            if manyLayers and showLayerText
               and (#articulations > 1 or showLayerTextAlone) then
                reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), 0xAAAAAAFF)
                reaper.ImGui_PushStyleVar(ctx,
                    reaper.ImGui_StyleVar_SeparatorTextAlign(), 0.5, 0.5)
                reaper.ImGui_SeparatorText(ctx, layerTitle(data, number))
                reaper.ImGui_PopStyleVar(ctx)
                reaper.ImGui_PopStyleColor(ctx)
            end

            -- A heading per group, but only where there is more than one group to tell
            -- apart: a layer whose articulations are all in one group is already headed
            -- by the layer.
            local groupCount, counted = 0, {}
            for _, art in ipairs(articulations) do
                local group = art.group or ""
                if group ~= "" and not counted[group] then
                    counted[group] = true
                    groupCount = groupCount + 1
                end
            end

            local headed = {}
            for _, art in ipairs(articulations) do
                local group = art.group or ""
                if showGroupHeader and group ~= "" and not headed[group] and groupCount > 1 then
                    headed[group] = true
                    local headingColor = showGroupColor and articulation_colors.rgba(
                        articulation_colors.forGroup(group, art.groupColor), 1)
                    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(),
                        headingColor or 0xAAAAAAFF)
                    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Separator(),
                        headingColor or 0x4D4D4DFF)
                    reaper.ImGui_PushStyleVar(ctx,
                        reaper.ImGui_StyleVar_SeparatorTextAlign(), 0.5, 0.5)
                    reaper.ImGui_SeparatorText(ctx, group)
                    reaper.ImGui_PopStyleVar(ctx)
                    reaper.ImGui_PopStyleColor(ctx, 2)
                end

                local artColor = articulation_colors.rgba(art.color, 1)
                local label = artTitle(art)
                local x, y = reaper.ImGui_GetCursorScreenPos(ctx)
                local rowHeight = math.max(textHeight,
                    showIcons and articulation_icons.has(art.icon) and iconHeight or 0)
                -- Short of the room there is by what the frame takes on the left, so the
                -- rows sit inside it on both sides rather than running out to meet it.
                local width = math.max(1, reaper.ImGui_GetContentRegionAvail(ctx) - pad)

                -- A row filled with the articulation's colour, or a square of it beside
                -- the name: the same two ways the surface draws it, under the same switch.
                if artColor and colorFull then
                    reaper.ImGui_DrawList_AddRectFilled(drawListHandle, x, y,
                        x + width, y + rowHeight, artColor, 3)
                end

                local gutter = 0
                if showIcons and articulation_icons.has(art.icon) then
                    articulation_icons.draw(drawListHandle, art.icon, x + 2,
                        y + (rowHeight - iconHeight) / 2, iconHeight,
                        opts.text or 0xFFFFFFFF)
                    gutter = math.ceil(iconWidth) + 6
                elseif artColor and not colorFull then
                    local chip = math.max(4, math.ceil(textHeight * 0.28))
                    reaper.ImGui_DrawList_AddRectFilled(drawListHandle, x + 2,
                        y + (rowHeight - textHeight) / 2, x + 2 + chip,
                        y + (rowHeight + textHeight) / 2, artColor, 2)
                    gutter = chip + 6
                end

                -- A button rather than a space: the rows are laid out, not drawn, so this
                -- one can be asked whether it was pressed and need not be hit-tested the
                -- way the drawn surfaces are.
                if reaper.ImGui_InvisibleButton(ctx,
                        "##previewListRow" .. number .. "_" .. tostring(art.artIndex),
                        math.max(1, width), math.max(1, rowHeight)) then
                    take(data, art)
                end
                local hovered = reaper.ImGui_IsItemHovered(ctx)

                reaper.ImGui_DrawList_AddText(drawListHandle, x + gutter + 2,
                    y + (rowHeight - textHeight) / 2,
                    (artColor and colorFull) and articulation_colors.textOn(art.color)
                        or (opts.text or 0xFFFFFFFF),
                    label)

                -- The chosen one marked, and whatever is under the mouse marked more
                -- faintly, so it reads as something that can be pressed before it is.
                if isChosen(chose, art) then
                    reaper.ImGui_DrawList_AddRect(drawListHandle, x, y, x + width,
                        y + rowHeight, opts.text or 0xFFFFFFFF, 3, nil, 1)
                elseif hovered then
                    reaper.ImGui_DrawList_AddRect(drawListHandle, x, y, x + width,
                        y + rowHeight, grey, 3, nil, 1)
                end

                if not layerTop then layerTop = y end
            end

            -- The layer's own colour as a line round everything on it, which is where the
            -- surface puts it.
            if layerColor and layerTop then
                local _, bottom = reaper.ImGui_GetItemRectMax(ctx)
                local left = reaper.ImGui_GetCursorScreenPos(ctx)
                local width = math.max(1, reaper.ImGui_GetContentRegionAvail(ctx) - pad)
                reaper.ImGui_DrawList_AddRect(drawListHandle, left, layerTop,
                    left + width, bottom, layerColor, 6)
                reaper.ImGui_Spacing(ctx)
            end
        end
    end

    reaper.ImGui_Unindent(ctx, pad)
    reaper.ImGui_Dummy(ctx, 1, pad)
    local _, frameBottom = reaper.ImGui_GetItemRectMax(ctx)
    reaper.ImGui_DrawList_AddRect(drawListHandle, frameX, frameY,
        frameX + math.max(1, frameW), frameBottom, grey, 6, nil, 1)
end

-- =================================================================================
-- The Keyboard Trigger
-- =================================================================================

local function drawKeyboard(ctx, data, opts)
    local settings = export.settings()
    local grey = opts.grey or 0x777777FF
    local drawListHandle = reaper.ImGui_GetWindowDrawList(ctx)

    if #(data.arts or {}) == 0 then return sayEmpty(ctx, grey) end

    -- The keys as they are labelled on this computer's keyboard, which is the same table
    -- the surface itself is drawn from.
    local rows = require("keyboard_tables").getKeyboardTables().table

    -- Which articulation answers to each key, taking only the layers that are on show --
    -- and in layer order, so a key two faces of one set share answers with the same one
    -- every frame. The surface asks exactly this.
    local shown = showing(data)
    local chose = selection(data)
    local onKey = {}
    local numbers = {}
    for number in pairs(data.layers or {}) do numbers[#numbers + 1] = number end
    table.sort(numbers)
    for _, number in ipairs(numbers) do
        for _, art in ipairs(data.layers[number] or {}) do
            local key = art.trigger
            if key and key ~= "" and key ~= "nil" and shown[art.layer] ~= false then
                onKey[key] = art
            end
        end
    end

    local showLayerColor = settings.keyboardTrigger_showLayerColor ~= false
    local showGroupColor = settings.keyboardTrigger_showGroupColor ~= false
    local showArtColor = settings.keyboardTrigger_showArticulationColor ~= false
    local showGroupText = settings.keyboardTrigger_showGroupText ~= false
    local groupNameInColor = settings.keyboardTrigger_groupNameUsesGroupColor ~= false
    local showIcons = settings.keyboardTrigger_showIcons ~= false
        and articulation_icons.available()

    -- The keyboard fills the width it is given, as it does on the surface: the widest row
    -- decides the key, and every row is laid out to that same key so the rows line up.
    local avail = reaper.ImGui_GetContentRegionAvail(ctx)
    local widest = 0
    for _, row in ipairs(rows) do widest = math.max(widest, #row) end
    local gap = 2
    local keyW = math.max(18, math.floor((avail - gap) / math.max(1, widest)) - gap)
    local keyH = keyW

    -- The text, at the size the surface would have it on a key this size.
    --
    -- The surface's own keys are keyboardTrigger_size pixels across and its text is
    -- keyboardTrigger_textSize points, whatever the window does -- so the two stand in a
    -- proportion, and that proportion is what a picture of the surface has to keep. The
    -- preview used to take the window's own text height instead, which is a fixed size on
    -- a key whose size is whatever room the panel had: a narrow panel got names three
    -- times too big for their keys and a wide one got names lost on them.
    --
    -- Floored at 5, below which nothing is a word any more and the key reads better with
    -- its name simply too small to make out than with a row of grey mush on it.
    local font = reaper.ImGui_GetFont(ctx)
    local fontSize = reaper.ImGui_GetFontSize(ctx)
    local surfaceKeyW = tonumber(settings.keyboardTrigger_size) or 100
    local surfaceText = tonumber(settings.keyboardTrigger_textSize) or 14
    local textSize = math.max(5, surfaceText * keyW / math.max(1, surfaceKeyW))
    local textHeight = textSize
    -- CalcTextSize measures at the window's size, not at the one being drawn at, so what
    -- it answers is scaled by the ratio between the two.
    local function widthOf(text)
        local w = reaper.ImGui_CalcTextSize(ctx, text)
        return w * textSize / math.max(1, fontSize)
    end

    local startX, startY = reaper.ImGui_GetCursorScreenPos(ctx)
    -- A line round the keyboard, as the tablet has round its screen, so the keys read as
    -- one surface rather than as a block of squares ending wherever the panel ends. Its
    -- room is taken off the keys rather than added to them, or the preview would be wider
    -- than the panel holding it.
    local pad = 5
    local keyboardH = #rows * (keyH + gap) + math.floor(keyW / 4) * (#rows - 1) / 2
    reaper.ImGui_DrawList_AddRect(drawListHandle, startX, startY,
        startX + math.max(1, avail), startY + keyboardH + pad * 2, grey, 6, nil, 1)
    startX, startY = startX + pad, startY + pad
    local clip = { startX - pad, startY - pad,
                   startX - pad + math.max(1, avail), startY + keyboardH + pad }

    for r, row in ipairs(rows) do
        -- Each row is set in by half a key more than the one above it, which is how a
        -- keyboard is staggered and how the surface draws it.
        local inset = (r - 1) * math.floor(keyW / 4)
        for k, key in ipairs(row) do
            local art = onKey[key]
            local x = startX + inset + (k - 1) * (keyW + gap)
            local y = startY + (r - 1) * (keyH + gap)
            local x2, y2 = x + keyW, y + keyH

            local press, over = false, false
            if art then
                press, over = pressed(ctx, x, y, x2, y2, clip)
                if press then take(data, art) end
            end

            reaper.ImGui_DrawList_AddRectFilled(drawListHandle, x, y, x2, y2,
                art and (over and 0x3A3A3AFF or 0x2A2A2AFF) or 0x00000040, 4)

            if art then
                local strip = math.max(2, math.floor(keyH * 0.08))
                local groupColor = showGroupColor and articulation_colors.rgba(
                    articulation_colors.forGroup(art.group, art.groupColor), 1)
                local artColor = showArtColor and articulation_colors.rgba(art.color, 1)
                if artColor then
                    reaper.ImGui_DrawList_AddRectFilled(drawListHandle,
                        x, y2 - strip, x2, y2, artColor, 4,
                        reaper.ImGui_DrawFlags_RoundCornersBottom())
                end
                if groupColor then
                    reaper.ImGui_DrawList_AddRectFilled(drawListHandle,
                        x, y, x2, y + strip, groupColor, 4,
                        reaper.ImGui_DrawFlags_RoundCornersTop())
                end
                local layerColor = showLayerColor and art.layerColor
                if layerColor then
                    reaper.ImGui_DrawList_AddRect(drawListHandle, x, y, x2, y2,
                        tonumber(layerColor), 4, nil, 2)
                end

                -- The icon above the name, centred, and the group's name above both,
                -- which is the order the key is read in.
                local iconHeight = 0
                if showIcons and articulation_icons.has(art.icon) then
                    iconHeight = math.ceil(keyH * 0.14
                        * (settings.keyboardTrigger_iconSize or 150) / 100)
                end
                local group = (showGroupText and (art.group or "") ~= "")
                    and (art.group .. ":") or nil
                local lines = (group and 1 or 0) + 1
                local top = y + keyH / 2 - (lines * textHeight + iconHeight) / 2
                if iconHeight > 0 then
                    articulation_icons.draw(drawListHandle, art.icon,
                        x + keyW / 2 - articulation_icons.widthFor(iconHeight) / 2,
                        top, iconHeight, opts.text or 0xFFFFFFFF)
                end
                if group then
                    local w = widthOf(group)
                    reaper.ImGui_DrawList_AddTextEx(drawListHandle, font, textSize,
                        x + keyW / 2 - w / 2, top + iconHeight,
                        (groupNameInColor and groupColor) or (opts.text or 0xFFFFFFFF),
                        group)
                end
                local label = artTitle(art)
                local w = widthOf(label)
                -- Clipped to the key: a long name on a small key would otherwise run
                -- across the keys beside it.
                reaper.ImGui_DrawList_PushClipRect(drawListHandle, x, y, x2, y2, true)
                reaper.ImGui_DrawList_AddTextEx(drawListHandle, font, textSize,
                    x + keyW / 2 - w / 2, top + iconHeight + (group and textHeight or 0),
                    opts.text or 0xFFFFFFFF, label)
                reaper.ImGui_DrawList_PopClipRect(drawListHandle)

                -- The chosen one lit, which is what the surface does with it: a brighter
                -- line round the key, drawn after the layer's own so it is the one seen.
                if isChosen(chose, art) then
                    reaper.ImGui_DrawList_AddRect(drawListHandle, x - 1, y - 1, x2 + 1,
                        y2 + 1, opts.text or 0xFFFFFFFF, 4, nil, 2)
                end
            else
                -- An empty key still says which key it is, which is what makes the
                -- keyboard readable as a keyboard.
                local w = widthOf(key)
                reaper.ImGui_DrawList_AddTextEx(drawListHandle, font, textSize,
                    x + keyW / 2 - w / 2,
                    y + keyH / 2 - textHeight / 2, 0x555555FF, key)
            end
        end
    end

    -- The room the keyboard took, claimed so the window scrolls to it: everything above
    -- was drawn rather than laid out, and a drawing claims nothing. The frame's padding is
    -- in it, top and bottom, or the line round the bottom row would fall outside.
    reaper.ImGui_Dummy(ctx, avail, keyboardH + pad * 2)
end

-- =================================================================================
-- The web surface
-- =================================================================================

-- The layout this map was last laid out with on the web surface, as the page reads it.
-- surface_layout.read is the whole of it: what a layout MEANS is shared between the page,
-- the preview that draws it and the options that set it, so it is read in one place.
local function webLayout(mapName)
    return surface_layout.read(mapName)
end

-- The device the surface is looked at on.
--
-- Four across to three down, which is an iPad and the shape the page is nearly always
-- open on. The preview is drawn to that shape rather than to the shape of the panel it
-- sits in, because the shape is what decides the layout: the keys wrap at the edge of the
-- screen, and a panel twice as wide as it is tall would wrap them where no surface does.
--
-- The layout is worked out in the device's own pixels and drawn at whatever scale those
-- fit the panel at, so every figure in webGrid is the page's own figure and can be read
-- against the page.
export.DEVICE = { width = 1024, height = 768 }

-- The room the page keeps above the keys for the track's name and the stop button.
local HEADER = 80

-- The keys the page lays out, gathered into the lines it puts them in.
--
-- A line is a row where the page fills across and a column where it fills down. This is
-- the page's own three questions, in the page's own order -- see layerBreaksApply,
-- groupLines and lineBreaks there, and perLine, which these build the same way:
--
--   * The two Rows modes ARE a line per layer; the switch that says so has nothing to add
--     there, which is why the page shows it but does not offer it.
--   * A group cuts a line only in the other two modes, and the cut is made INSIDE the
--     layer, so a group never reaches across two layers.
--   * Either cut being on is what gives the surface lines at all. With neither, the keys
--     are one flow and there is nothing to name.
--
-- A line, once there are lines, is always a layer or a group of a layer -- never a run of
-- keys that happened to sit together. A group split in two down the table comes out as one
-- line here, as it does on the page, which is what its runs are keyed by group for.
local function webLines(data, layout)
    local rowsMode = layout.mode == "rows-horizontal" or layout.mode == "rows-vertical"
    local layerBreaksApply = not rowsMode
    local groupLines = layout.onGroup and layerBreaksApply
    local lineBreaks = layerBreaksApply and (layout.onGroup or layout.onLayer)
    local hasLines = rowsMode or lineBreaks

    local arts = visibleArts(data)
    if not hasLines then
        if #arts == 0 then return {}, false end
        return { { keys = arts, layer = arts[1].layer, group = arts[1].group or "" } }, false
    end

    local lines = {}
    local lineOf = {}
    for _, art in ipairs(arts) do
        -- Keyed by the layer, and by the group within it where groups cut: what decides
        -- which line a key belongs to, rather than where it happens to fall.
        local at = tostring(art.layer)
        if groupLines then at = at .. "\0" .. (art.group or "") end
        local line = lineOf[at]
        if not line then
            line = { keys = {}, layer = art.layer, group = art.group or "" }
            lineOf[at] = line
            lines[#lines + 1] = line
        end
        line.keys[#line.keys + 1] = art
    end
    return lines, true, groupLines
end

-- The same, for a caller that wants to know how a map falls out without drawing it.
function export.lines(data, layout)
    return webLines(data, layout or webLayout(data and data.mapName))
end

-- The grid the page lays this map out on: how many keys go across the screen and how many
-- down it, how big each is, and how much room the lines' names take off the front.
--
-- Every figure is in the device's pixels and every one of them is the page's -- see the
-- sizing in "Articulation Scripts Web Surface.html", which this follows step for step. A
-- line longer than the grid is wide WRAPS, as it does in the browser, and the rows a
-- wrapped line needs are counted into the grid before anything is sized: that is what
-- keeps the keys the size the page draws them at.
--
-- The maxima a surface keeping its key size is laid out from are the script's own answer
-- -- which layers are two faces of one thing is in the names the map carries, not in what
-- the page is sent -- and they are worked out here from the three functions the
-- Background Server sends them from.
local function webGrid(data, layout, lines, broken, groupLines)
    local inner = export.DEVICE
    local rowsMode = layout.mode == "rows-horizontal" or layout.mode == "rows-vertical"
    local lineBreaks = not rowsMode and (layout.onGroup or layout.onLayer)
    local keeping = layout.keepSize

    local sent = groupLines
        and dynamic_layers.maxPerGroup(data.layers, data.layerInfo)
        or dynamic_layers.maxPerLayer(data.layers, data.layerInfo)
    -- A line holding nothing is a line the arrangement can never put on show, and the page
    -- drops it where it reads the list: it is no line, so it keeps no room.
    local maxLine = {}
    for _, count in ipairs(sent) do
        if count > 0 then maxLine[#maxLine + 1] = count end
    end
    local maxKeys, maxInLayer = dynamic_layers.maxArticulations(data.layers, data.layerInfo)
    -- How many of those lines can be on show AT ONCE, which is not the length of the list:
    -- the list holds a line for every layer, and a map with an arrangement set can rarely
    -- show every layer together. Laying the surface out for all of them is the whole
    -- overshoot -- a row kept for a line that only ever appears in another line's place.
    local maxLineCount = dynamic_layers.maxLines(data.layers, data.layerInfo, groupLines)

    local maxInOneLine = 0
    for _, count in ipairs(maxLine) do maxInOneLine = math.max(maxInOneLine, count) end
    -- The widest line the script counts is only an answer to lines that are layers. Taken
    -- alongside the list rather than instead of it, as the page takes it.
    if not groupLines or #maxLine == 0 then
        maxInOneLine = math.max(maxInOneLine, maxInLayer or 0)
    end

    local onShow = 0
    for _, line in ipairs(lines) do onShow = onShow + #line.keys end

    -- A line for every line that can ever be on show, not only the ones on show now, so
    -- the keys keep their size and their places as layers come and go.
    local lineCount = keeping and math.max(1, maxLineCount, #lines) or math.max(1, #lines)
    local lineSizes = {}
    local sized = keeping and math.max(#lines, #maxLine) or #lines
    for l = 1, sized do
        lineSizes[l] = math.max(lines[l] and #lines[l].keys or 0,
                                keeping and (maxLine[l] or 0) or 0, 1)
    end
    local longest = keeping and math.max(1, maxInOneLine) or 1
    for _, line in ipairs(lines) do longest = math.max(longest, #line.keys) end

    -- As square a grid as the count allows, or a line per layer.
    local columns, rows
    if layout.mode == "rows-horizontal" then
        columns, rows = longest, lineCount
    elseif layout.mode == "rows-vertical" then
        columns, rows = lineCount, longest
    else
        local count = keeping and math.max(onShow, maxKeys or 0) or onShow
        columns = math.max(1, math.ceil(math.sqrt(count)))
        rows = math.max(1, math.ceil(count / columns))
        -- A line taking rows of its own leaves part of its last row empty, so the surface
        -- needs as many rows as the lines need between them -- and as many columns, where
        -- it is laid out down rather than across.
        if lineBreaks then
            -- Only as many lines as can be on show at once, the fullest of them first.
            -- Every line of every layer is more lines than the surface ever draws, and
            -- each of them asks for a row of its own.
            local fullest = {}
            for _, size in ipairs(lineSizes) do fullest[#fullest + 1] = size end
            table.sort(fullest, function(a, b) return a > b end)
            local howMany = math.max(#lines, math.min(maxLineCount, #fullest))
            local need = 0
            for l = 1, howMany do
                need = need + math.ceil(fullest[l]
                    / (layout.mode == "vertical" and rows or columns))
            end
            if layout.mode == "vertical" then columns = math.max(1, need)
            else rows = math.max(1, need) end
        end
    end

    local down = layout.mode == "vertical" or layout.mode == "rows-vertical"
    local naming = layout.names and broken
    -- The room the lines' names take, off the front of each line: a gutter down the left
    -- of the rows, or a strip across the top of the columns. Taken off before the keys
    -- are sized, so asking for the names shrinks the keys rather than pushing the last of
    -- them off the screen.
    local nameW = (naming and not down)
        and math.max(38, math.min(110, math.floor(inner.width * 0.17 + 0.5))) or 0
    local nameH = (naming and down)
        and math.max(11, math.min(22,
            math.floor((inner.height - HEADER) * 0.035 + 0.5))) or 0

    -- Four pixels either side of a key six pixels high is more gap than key, so on the
    -- biggest maps the gap gives way to the keys.
    local roughHeight = (inner.height - HEADER - nameH) / rows - 8
    local gap = math.max(1, math.min(4, math.floor(roughHeight * 0.06 + 0.5)))
    -- Nothing held back across the width beyond a pixel, which is what keeps the browser
    -- from fitting one more key on a row than the page sized the rows for.
    local keyW = (inner.width - 2 - nameW) / columns - 2 * gap
    local keyH = (inner.height - HEADER - nameH) / rows - 2 * gap

    return { columns = columns, rows = rows, lines = lineCount, lineSizes = lineSizes,
             down = down, naming = naming, nameW = nameW, nameH = nameH, gap = gap,
             keyW = keyW, keyH = keyH,
             -- How many keys a line holds before it wraps onto the next row or column.
             across = down and rows or columns }
end

-- The grid for a map, for a caller that wants the layout without the drawing.
function export.grid(data, layout)
    layout = layout or webLayout(data and data.mapName)
    local lines, broken, groupLines = webLines(data, layout)
    return webGrid(data, layout, lines, broken, groupLines), lines, broken, groupLines
end

local function drawWeb(ctx, data, opts)
    local grey = opts.grey or 0x777777FF
    local settings = export.settings()
    local drawListHandle = reaper.ImGui_GetWindowDrawList(ctx)
    if #(data.arts or {}) == 0 then return sayEmpty(ctx, grey) end

    local layout = webLayout(data.mapName)
    local lines, broken, groupLines = webLines(data, layout)
    local grid = webGrid(data, layout, lines, broken, groupLines)
    local chose = selection(data)

    -- The device, as big as it goes in the room there is and no bigger than its own shape
    -- allows: the shape is the whole point of drawing one, so the shorter side decides.
    --
    -- The SCREEN is the thing that is four to three. It is the page's viewport -- every
    -- figure the grid works out is in its pixels -- so the case is drawn around it and the
    -- bezel is added to the outside. It used to be taken out of a case that was itself
    -- four to three, which left the glass a little wider than that while the keys were
    -- still scaled by its width: the layout then wanted DEVICE.height * (sw / DEVICE.width)
    -- of height and the glass had half a bezel less, so the last row of keys was drawn
    -- below the bottom of the screen and clipped away. Half a bezel is one key's worth of
    -- nothing on a small map and the whole last row on a map that fills the tablet.
    local availW, availH = reaper.ImGui_GetContentRegionAvail(ctx)
    local ratio = export.DEVICE.width / export.DEVICE.height
    local BEZEL = 0.022
    local roomW = math.max(200, (availW or 0) - 2)
    local roomH = math.max(150, (availH or 0) - 2)
    -- The case is the screen plus a bezel either side, and the bezel is a share of the
    -- screen, so this is the biggest screen whose case still fits either way round.
    local sh = math.max(100, math.min(roomH / (1 + 2 * BEZEL), roomW / (ratio + 2 * BEZEL)))
    local sw = sh * ratio
    local bezel = math.max(3, math.floor(sh * BEZEL))
    local boxW, boxH = sw + bezel * 2, sh + bezel * 2

    local textHeight = reaper.ImGui_GetTextLineHeight(ctx)
    local x, y = reaper.ImGui_GetCursorScreenPos(ctx)
    local x2, y2 = x + boxW, y + boxH

    -- The case, with the screen inset in it, so this reads as a picture of a tablet
    -- rather than as a block of keys that happens to stop where it stops.
    reaper.ImGui_DrawList_AddRectFilled(drawListHandle, x, y, x2, y2, 0x0A0A0AFF, bezel * 2)
    reaper.ImGui_DrawList_AddRect(drawListHandle, x, y, x2, y2, grey, bezel * 2, nil, 2)
    local sx, sy = x + bezel, y + bezel
    reaper.ImGui_DrawList_AddRectFilled(drawListHandle, sx, sy, sx + sw, sy + sh,
                                        0x1A1A1AFF, bezel)

    -- Everything the grid worked out is in the device's pixels; this is what they are
    -- drawn at.
    local scale = sw / export.DEVICE.width
    local header = HEADER * scale
    local gap = grid.gap * scale
    local keyW = math.max(1, grid.keyW * scale)
    local keyH = math.max(1, grid.keyH * scale)
    local stepX = keyW + 2 * gap
    local stepY = keyH + 2 * gap
    local nameW = grid.nameW * scale
    local nameH = grid.nameH * scale
    local keysX = sx + 1 + nameW
    local keysY = sy + header + nameH

    -- The track's name across the top, which is the room the page keeps up there. Across
    -- the whole width and centred on it, as the page has it: the buttons stand over the
    -- left of it rather than pushing it along, so the name is in the middle of the surface
    -- whatever is beside it.
    local title = data.mapName
    if type(title) == "string" and title ~= "" then
        local titleW = reaper.ImGui_CalcTextSize(ctx, title)
        reaper.ImGui_DrawList_PushClipRect(drawListHandle, sx, sy, sx + sw,
                                           sy + header, true)
        reaper.ImGui_DrawList_AddText(drawListHandle, sx + sw / 2 - titleW / 2,
            sy + header / 2 - textHeight / 2, grey, title)
        reaper.ImGui_DrawList_PopClipRect(drawListHandle)
    end

    -- And the layout, in the corner the surface keeps it in. Here rather than above the
    -- device, which is where it was: the point of the preview is that it is a picture of
    -- the thing, and a control sitting outside the picture also pushed the keys down by
    -- its own height, so what was being looked at was never quite what the tablet shows.
    --
    -- Drawn over the case after it, so the button takes the press rather than the picture.
    if opts.layoutNames then
        local backX, backY = reaper.ImGui_GetCursorScreenPos(ctx)
        reaper.ImGui_SetCursorScreenPos(ctx, sx + bezel, sy + bezel)
        export.layoutOptions(ctx, opts.layoutNames, opts)
        reaper.ImGui_SetCursorScreenPos(ctx, backX, backY)
    end

    -- Everything below is clipped to the screen: a map too big for the grid the page
    -- sized it on is a map whose last keys fall off the bottom of the tablet, and that is
    -- exactly the thing worth seeing before anybody picks the tablet up.
    reaper.ImGui_DrawList_PushClipRect(drawListHandle, sx, sy, sx + sw, sy + sh, true)

    local across = math.max(1, grid.across)
    local place = 0
    for index, line in ipairs(lines) do
        if grid.naming then
            -- The name of what this line holds: the group where the lines are groups,
            -- else the layer. A key in no group at all is still in a layer, and the layer
            -- is what its line is called then -- the page's lineLabel falls back the same
            -- way. Centred over the column it heads, or across the gutter beside the row.
            local label = (groupLines and line.group ~= "") and line.group
                or layerTitle(data, line.layer)
            local labelW = reaper.ImGui_CalcTextSize(ctx, label)
            -- In the colour of what it names, where that was asked for: the group's where
            -- the lines are groups, the layer's where they are layers -- and only as far
            -- as the script allows. A map with its group colours turned off has no group
            -- colour to write a name in, and what it would fall back to belongs to
            -- another group. The page's lineColor is the other copy of this.
            local nameColor = grey
            if layout.nameColors then
                local first = line.keys and line.keys[1]
                local of
                if first and groupLines and line.group ~= "" then
                    of = settings.keyboardTrigger_showGroupColor ~= false
                        and articulation_colors.rgba(
                            articulation_colors.forGroup(first.group, first.groupColor), 1)
                elseif first then
                    of = settings.keyboardTrigger_showLayerColor ~= false
                        and tonumber(first.layerColor)
                end
                if of then nameColor = of end
            end
            local nx, ny, room
            if grid.down then
                room = stepX
                nx = keysX + place * stepX
                ny = keysY - nameH
            else
                room = math.max(8, nameW - 4)
                nx = sx
                ny = keysY + place * stepY + keyH / 2 - textHeight / 2
            end
            reaper.ImGui_DrawList_PushClipRect(drawListHandle, nx, ny, nx + room,
                ny + math.max(nameH, textHeight) + 2, true)
            reaper.ImGui_DrawList_AddText(drawListHandle, nx + room / 2 - labelW / 2, ny,
                nameColor, label)
            reaper.ImGui_DrawList_PopClipRect(drawListHandle)
        end

        local used = 0
        for i, art in ipairs(line.keys) do
            -- Where this key falls in its line, and how far the line has wrapped to get
            -- there: a line longer than the grid is wide goes on in the next row, which is
            -- what the browser does with it and what the grid counted rows for.
            local slot = (i - 1) % across
            local wrapped = math.floor((i - 1) / across)
            local cellX, cellY
            if grid.down then
                cellX = keysX + (place + wrapped) * stepX
                cellY = keysY + slot * stepY
            else
                cellX = keysX + slot * stepX
                cellY = keysY + (place + wrapped) * stepY
            end
            local kx, ky = cellX + gap, cellY + gap
            local kx2, ky2 = kx + keyW, ky + keyH
            if wrapped + 1 > used then used = wrapped + 1 end

            -- A press on the key, held to the screen: a key that wrapped off the bottom
            -- of the tablet is drawn clipped away, and what cannot be seen cannot be
            -- pressed.
            local press, over = pressed(ctx, kx, ky, kx2, ky2, { sx, sy, sx + sw, sy + sh })
            if press then take(data, art) end

            -- The three colours the page gives a key: the layer round it, the group
            -- across the top, the articulation along the bottom.
            local layerColor = tonumber(art.layerColor)
            reaper.ImGui_DrawList_AddRectFilled(drawListHandle, kx, ky, kx2, ky2,
                over and 0x3A3A3AFF or 0x2A2A2AFF, 4)
            local strip = math.max(1, math.floor(keyH * 0.1))
            local groupColor = articulation_colors.rgba(
                articulation_colors.forGroup(art.group, art.groupColor), 1)
            if groupColor and (art.group or "") ~= "" then
                reaper.ImGui_DrawList_AddRectFilled(drawListHandle, kx, ky, kx2, ky + strip,
                    groupColor, 4, reaper.ImGui_DrawFlags_RoundCornersTop())
            end
            local artColor = articulation_colors.rgba(art.color, 1)
            if artColor then
                reaper.ImGui_DrawList_AddRectFilled(drawListHandle, kx, ky2 - strip,
                    kx2, ky2, artColor, 4, reaper.ImGui_DrawFlags_RoundCornersBottom())
            end
            if layerColor then
                reaper.ImGui_DrawList_AddRect(drawListHandle, kx, ky, kx2, ky2, layerColor,
                    4, nil, 2)
            end

            local iconHeight = 0
            if articulation_icons.available() and articulation_icons.has(art.icon) then
                iconHeight = math.ceil(keyH * 0.3)
                articulation_icons.draw(drawListHandle, art.icon,
                    kx + keyW / 2 - articulation_icons.widthFor(iconHeight) / 2,
                    ky + keyH / 2 - (iconHeight + textHeight) / 2, iconHeight,
                    opts.text or 0xFFFFFFFF)
            end
            local label = artTitle(art)
            local labelW = reaper.ImGui_CalcTextSize(ctx, label)
            reaper.ImGui_DrawList_PushClipRect(drawListHandle, kx, ky, kx2, ky2, true)
            reaper.ImGui_DrawList_AddText(drawListHandle, kx + keyW / 2 - labelW / 2,
                ky + keyH / 2 - (iconHeight + textHeight) / 2 + iconHeight,
                opts.text or 0xFFFFFFFF, label)
            reaper.ImGui_DrawList_PopClipRect(drawListHandle)

            -- The chosen one lit, as the page lights the key last pressed on it.
            if isChosen(chose, art) then
                reaper.ImGui_DrawList_AddRect(drawListHandle, kx, ky, kx2, ky2,
                    opts.text or 0xFFFFFFFF, 4, nil, 2)
            end
        end

        -- Where the size is being kept, a line takes the room its fullest version needs
        -- whether it is that full now or not, so a layer coming on show does not move the
        -- lines under it.
        if layout.keepSize then
            used = math.max(used, math.ceil((grid.lineSizes[index] or 1) / across))
        end
        place = place + used
    end

    reaper.ImGui_DrawList_PopClipRect(drawListHandle)

    -- The keys were drawn rather than laid out, and a drawing claims nothing: the device
    -- is claimed here or the window has nothing to scroll to.
    reaper.ImGui_Dummy(ctx, boxW, boxH)
end

-- =================================================================================
-- The web surface's view options
-- =================================================================================

-- The page's own view menu, in ImGui, so a map can be laid out without opening it on the
-- tablet at all.
--
-- names is every map what is chosen here is written to, and the first of them is the map
-- the switches are shown from. A browser can have a dozen scripts selected, and somebody
-- laying out a library is laying out the library rather than one script of it -- while a
-- selection already laid out differently has no one answer, so the first of them answers.
--
-- The list and the wording are surface_layout's, which is where the page's copy of them
-- is held to: a switch worded one way here and another way on the tablet is two switches
-- as far as anybody reading them is concerned.
--
-- Answers whether anything was changed, so a caller can forget what it had built.
function export.layoutOptions(ctx, names, opts)
    opts = opts or {}
    local grey = opts.grey or 0x777777FF
    names = names or {}
    local layout = surface_layout.read(names[1])
    local changed = false

    local function put(field, value)
        layout[field] = value
        local text = surface_layout.text(layout)
        for _, name in ipairs(names) do surface_layout.store(name, text) end
        changed = true
    end

    if reaper.ImGui_Button(ctx, (surface_layout.MODE_NAMES[layout.mode] or layout.mode)
                                .. "###previewLayout") then
        reaper.ImGui_OpenPopup(ctx, "previewLayoutMenu")
    end
    if opts.tip then
        opts.tip(#names > 1
            and ("How the web surface lays these " .. #names .. " scripts out.\n" ..
                 "What is chosen here is set on every one of them.")
            or "How the web surface lays this script out.\nKept with the script, so every "
               .. "track carrying it looks the same.")
    end

    if reaper.ImGui_BeginPopup(ctx, "previewLayoutMenu") then
        if #names > 1 then
            reaper.ImGui_TextColored(ctx, grey, #names .. " scripts")
            reaper.ImGui_Separator(ctx)
        end
        for _, mode in ipairs(surface_layout.MODES) do
            if reaper.ImGui_Selectable(ctx, surface_layout.MODE_NAMES[mode] or mode,
                                       layout.mode == mode) then
                put("mode", mode)
            end
        end
        reaper.ImGui_Separator(ctx)
        for _, switch in ipairs(surface_layout.SWITCHES) do
            -- The two cuts are the page's own answer in the Rows modes, where a layer
            -- already has a line: shown, so the menu does not change shape, but there is
            -- nothing for them to do there.
            local idle = (switch.field == "onGroup" or switch.field == "onLayer")
                and (layout.mode == "rows-horizontal" or layout.mode == "rows-vertical")
            if idle then reaper.ImGui_BeginDisabled(ctx) end
            local pressed, value = reaper.ImGui_Checkbox(ctx, switch.label,
                                                         layout[switch.field] == true)
            if pressed then put(switch.field, value) end
            if idle then reaper.ImGui_EndDisabled(ctx) end
        end
        if escape then reaper.ImGui_CloseCurrentPopup(ctx) end
        reaper.ImGui_EndPopup(ctx)
    end
    return changed
end

-- =================================================================================
-- Drawing whichever is chosen
-- =================================================================================

-- Draws one of the three surfaces into whatever window the caller has open.
--
-- "table" is not drawn here: the table is the caller's own -- the browser and the Creator
-- each have one already, and they are not the same table -- so a caller showing that view
-- draws it itself and only asks this for the other three. Answers whether it drew
-- anything, so a caller can tell the two apart without knowing the ids.
--
-- opts:
--   grey, text    the colours to draw in
--   layoutNames   the maps the web surface's view menu writes to, where it is offered
--   tip           a tooltip function
function export.draw(ctx, view, data, opts)
    opts = opts or {}
    if not data then return false end
    if view == "list" then
        drawList(ctx, data, opts)
    elseif view == "keyboard" then
        drawKeyboard(ctx, data, opts)
    elseif view == "web" then
        drawWeb(ctx, data, opts)
    else
        return false
    end
    return true
end

return export
