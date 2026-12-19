-- @noindex
-- The lengths and the words, drawn.
--
-- Two menus open these -- the Creator's AA heading and the surfaces' Options -- and they
-- are the same four rows reading and writing the same ExtState, so they are written once
-- here rather than twice and left to drift.
--
-- Nothing here holds the settings: auto_articulation.lua does, and this reads them back
-- out of it after every change. What it does hold is what is in the fields, which is not
-- the same thing: refilled from what is stored on every frame, a length typed as "0.2"
-- would be read as 0 at the decimal point and written back as "0", and the point could
-- never be typed at all.

local export = {}
local auto = require("auto_articulation")

local lengthText, wordsText
local opening = true

-- Called when the menu holding these is closed, so the fields are filled from what is
-- stored the next time it opens rather than keeping what was half-typed.
function export.closed()
    opening = true
end

local function fill(slots, names, exceptLength)
    lengthText = lengthText or {}
    wordsText = wordsText or {}
    for kind = 1, auto.KINDS do
        if kind ~= exceptLength and slots[kind] then
            lengthText[kind] = tostring(slots[kind])
        end
        wordsText[kind] = table.concat(names[kind] or {}, ", ")
    end
end

-- The four rows. `o` carries what differs between the two places this is drawn:
--   grey    a colour for the words that are not the setting itself
--   tip     a function taking the tooltip text, where there is one
--   field   a function called before each input and after it, to put a background behind
--           it: in a popup nothing draws one, and a field with no frame reads as text
--   width   a scale for the fields, 100 being the size they were drawn at
function export.rows(ctx, o)
    o = o or {}
    local grey = o.grey or 0x777777FF
    local tip = o.tip or function() end
    local pushField = o.pushField or function() end
    local popField = o.popField or function() end
    local scale = (o.width or 100) / 100

    local slots = auto.storedSlots()
    local names = auto.storedNames()
    if opening or not lengthText then
        opening = false
        fill(slots, names)
    end

    reaper.ImGui_TextColored(ctx, grey,
        "A note is given the first articulation of its kind the map has:")

    local lengthWidth = math.ceil(scale * 70)
    local wordsWidth = math.ceil(scale * 300)
    for kind = 1, auto.KINDS do
        -- The number this row's kind is, so the column and these read as one thing: put 2
        -- in the AA column and this is the row that says what 2 is.
        reaper.ImGui_TextColored(ctx, grey, tostring(kind))
        reaper.ImGui_SameLine(ctx)
        reaper.ImGui_Text(ctx, auto.LABELS[kind])
        reaper.ImGui_SameLine(ctx)

        if slots[kind] then
            reaper.ImGui_TextColored(ctx, grey, "under")
            reaper.ImGui_SameLine(ctx)
            reaper.ImGui_SetNextItemWidth(ctx, lengthWidth)
            pushField()
            local typed, text = reaper.ImGui_InputText(ctx,
                "##autoLength" .. kind, lengthText[kind] or "",
                reaper.ImGui_InputTextFlags_CharsDecimal()
                | reaper.ImGui_InputTextFlags_AutoSelectAll())
            popField()
            if text ~= nil then lengthText[kind] = text end
            if typed then
                local seconds = tonumber(lengthText[kind])
                if seconds and seconds > 0 then
                    slots = auto.withSlot(slots, kind, seconds)
                    auto.storeSlots(slots)
                    -- The lengths run in order, so a length typed past the one after it
                    -- moves that one too -- which the field it is in has to be told.
                    fill(slots, names, kind)
                end
            end
            reaper.ImGui_SameLine(ctx)
            reaper.ImGui_TextColored(ctx, grey, "s")
        else
            -- The last kind has no end: every note the ones above it leave over.
            reaper.ImGui_TextColored(ctx, grey, "and longer")
        end

        -- The words this kind is looked for under where the map does not say and the
        -- articulation has no icon. Commas between them: that is how a word is added and
        -- how one is taken away, with no buttons to find room for.
        reaper.ImGui_SetNextItemWidth(ctx, wordsWidth)
        pushField()
        local said, words = reaper.ImGui_InputTextWithHint(ctx,
            "##autoWords" .. kind, "no name is read as this kind", wordsText[kind] or "")
        popField()
        if words ~= nil then wordsText[kind] = words end
        if said then
            names[kind] = auto.wordList(wordsText[kind])
            auto.storeNames(names)
        end
        tip("The words an articulation's name is looked for under,\n" ..
            "where it has no icon. Matched against the start of a word,\n" ..
            'so "spicc" finds "Spicc." and "Spiccato".')
    end

    reaper.ImGui_Separator(ctx)
    -- The one thing in here that does not close the menu: it puts the fields back, which
    -- is worth seeing it do.
    if reaper.ImGui_Selectable(ctx, "Default##autoDefaults", false,
       reaper.ImGui_SelectableFlags_NoAutoClosePopups()) then
        auto.storeSlots(auto.SLOTS)
        auto.storeNames(auto.NAMES)
        fill(auto.storedSlots(), auto.storedNames())
    end
    tip("Puts the lengths and the words back to what they were.")
end

-- The switch for one track, under the switch for all of them.
--
-- The tick is what will happen on this track, wherever that was decided; the track's own
-- answer, where it has given one, is what the button beside it takes back. Three states
-- in one tickbox would be a riddle, and two of them with a way out of the third is not.
function export.trackSwitch(ctx, track, o)
    if not track then return end
    o = o or {}
    local tip = o.tip or function() end
    local scriptWants = (o.instrumentSettings or {}).autoArticulation ~= false
    local says = auto.trackSetting(track)
    local runs = auto.runs(auto.storedOn(), scriptWants, says)
    local _, name = reaper.GetTrackName(track)

    reaper.ImGui_Indent(ctx)
    if reaper.ImGui_Checkbox(ctx, "Auto articulation for " .. (name or "this track"), runs) then
        auto.setTrackSetting(track, not runs)
    end
    tip("Whether a recorded note on this track is given an articulation by its length.\n\n" ..
        "Ticking or unticking this is the track's own answer, and it beats both the\n" ..
        "switch above and the script's own setting -- so a track can have this on\n" ..
        "with the switch above it off.")

    if says ~= nil then
        reaper.ImGui_SameLine(ctx)
        if reaper.ImGui_SmallButton(ctx, "Follow script##autoTrackFollow") then
            auto.setTrackSetting(track, nil)
        end
        tip("Takes this track's own answer away, so it follows the switch\n" ..
            "above and the script's own setting again.")
    end
    reaper.ImGui_Unindent(ctx)
end

return export
