-- @noindex

local scriptPath = debug.getinfo(1, 'S').source:match("@(.*[/\\])")

-- Load the reaper sections id number
local reaper_sections = dofile(scriptPath .. "/Helpers/reaper_sections.lua")

local export = {}

function export.findArticulationScript(track)
    if track and track ~= true and reaper.ValidatePtr(track, "MediaTrack*") then 
        local fxAmount = reaper.TrackFX_GetCount(track)
        for i = 0, fxAmount - 1 do
            local _, fxName = reaper.TrackFX_GetFXName(track, i)
            if fxName:find(" (Articulation Script)", 1, true) then
                local name = fxName:gsub(" %(Articulation Script%)", ""):gsub("JS: ", "")
                local fxNumber = i
                return fxNumber, name
            end
        end
    else 
        return false
    end
end

function isMainWindowInFocus()
    if keyboard_trigger_is_focusing_main then 
        return true
    end
    -- Get the main REAPER window
    local main_hwnd = reaper.GetMainHwnd()
    
    -- Get the currently focused window
    local focused_hwnd = reaper.JS_Window_GetForeground()
    -- Check if the focused window is the main window
    if focused_hwnd == main_hwnd then
        return true
    end
    
    -- Check if the focused window is a child of the main window
    --local parent_hwnd = focused_hwnd
    --while parent_hwnd do
    --    parent_hwnd = reaper.JS_Window_GetParent(parent_hwnd)
       -- if parent_hwnd == main_hwnd then
       --     return true
       -- end
    --end
    
    return false
end

-- Where the mouse is, as SWS reports it, and the take of the inline editor it is in.
--
-- The capturing read first, then the two that report on whatever it last looked at. This
-- is the only thing that can see an inline editor at all: REAPER hands that editor its
-- keys by where the mouse is -- which is what the "MIDI Inline Editor" section of the
-- action list is bound against -- and the editor is drawn inside the arrange view rather
-- than being a window of its own, so the JS_Window reads the rest of this file is built on
-- cannot find it.
--
-- SWS answers this and nothing else does. It is not one of the package's dependencies --
-- only js_ReaScriptAPI and ReaImGui are -- so without it this answers nothing for ever and
-- the focus stays what it was before inline was known about. Nothing breaks; the inline
-- editor simply reads as the item it is drawn in, which is where it read as before.
local function mouseContext()
    if not reaper.BR_GetMouseCursorContext_MIDI then return nil end

    local window = reaper.BR_GetMouseCursorContext()
    local _, inlineEditor = reaper.BR_GetMouseCursorContext_MIDI()
    if not inlineEditor then return window end

    local take = reaper.BR_GetMouseCursorContext_Take()
    if not take or not reaper.ValidatePtr(take, "MediaItem_Take*") then return window end
    if not reaper.TakeIsMIDI(take) then return window end
    return window, take
end

local function inlineTakeUnderMouse()
    local _, take = mouseContext()
    return take
end
export.inlineTakeUnderMouse = inlineTakeUnderMouse

-- The mouse buttons, read once a pass whatever else happens.
--
-- Read up here rather than down where it is used, so that it is read even on the passes
-- the work below is skipped on -- a surface of this package's own having the focus, say.
-- A button that goes down on one of those passes is a button never seen to go down, and
-- the next real press is then not seen to go down either, because as far as this read is
-- concerned it never went up.
--
-- Both buttons, because a right-click in an inline editor opens that editor's own menu,
-- which is as much a click in it as a left one is.
local mouseButtonsWere, mouseWentDown = 0, false
local function readMouseButtons()
    local buttons = reaper.JS_Mouse_GetState and reaper.JS_Mouse_GetState(3) or 0
    mouseWentDown = buttons ~= 0 and mouseButtonsWere == 0
    mouseButtonsWere = buttons
end

-- The inline editor's focus: a click, and not a hover.
--
-- Where the mouse is, is all there is to read -- see mouseContext -- but hovering is not
-- focus. A mouse crossing an inline editor on its way to a surface would otherwise rename
-- what every surface is showing and then rename it back, and an articulation chosen a
-- moment later would land on the notes the mouse had merely passed over on the way. So the
-- mouse is read once, as a button goes down, and what it found there is held until
-- something else takes the focus away.
local inlineFocusTake

-- What was selected when the focus was taken. The arrow keys stepping to the next track
-- and an action jumping to the next item are as much a change of focus as a click is, and
-- nothing reports either of them, so they are noticed by watching what they move.
local inlineMarkTrack, inlineMarkItem

-- Passes to let a click settle before that mark is believed. REAPER acts on the click in
-- the same pass this sees the button go down in, so whatever selection the click moves may
-- not have moved yet; compared straight away, the focus would drop itself on the very
-- click that took it.
local inlineSettlePasses = 0
local inlineSettleFor = 3

-- Which windows a click in is a change of focus. Where the mouse is, not which window holds
-- the focus: the surfaces this package draws are windows of REAPER's own, and choosing an
-- articulation on the List Overview is not a change of what it is being chosen for. SWS
-- reports those -- and floating FX windows, and open menus, and other programs -- as
-- "unknown", which is the whole set to leave alone. So are the ruler and the transport:
-- those move the play cursor, not the focus.
local clickMovesFocus = { arrange = true, tcp = true, mcp = true, midi_editor = true }

-- Let go of the inline editor, for a focus set from somewhere REAPER cannot be asked about.
function export.dropInlineFocus()
    inlineFocusTake = nil
end

local function inlineFocus(mainWindowIsInFront, midiEditorHasFocus)
    -- Let go of a stale one first, and only then look at the click. A click that takes the
    -- focus must not be undone on the same pass by a read of where the keys were going
    -- before it landed: the focus read happens at the top of the pass, and REAPER has not
    -- necessarily moved it by the time we get here.
    if inlineFocusTake then
        -- Gone, or shut. SWS answers for a take whose inline editor has been closed as
        -- readily as for one still open, so being asked is the only way to know.
        if not reaper.ValidatePtr(inlineFocusTake, "MediaItem_Take*")
            or (reaper.BR_IsMidiOpenInInlineEditor
                and not reaper.BR_IsMidiOpenInInlineEditor(inlineFocusTake))
            or midiEditorHasFocus then
            inlineFocusTake = nil
        end
    end

    if mouseWentDown and mainWindowIsInFront then
        -- Only while REAPER's own window is the one in front. SWS answers from where the
        -- mouse is on screen and not from which window is on top of it, so a click in some
        -- other program that happens to be sitting over the arrange view reads as a click
        -- in the arrange view.
        local window, take = mouseContext()
        if take then
            inlineFocusTake = take
        elseif clickMovesFocus[window or ""] then
            inlineFocusTake = nil
        end
    end

    local selectedTrack = reaper.GetSelectedTrack(0, 0)
    local selectedItem = reaper.CountSelectedMediaItems(0) > 0
        and reaper.GetSelectedMediaItem(0, 0) or nil
    if mouseButtonsWere ~= 0 then inlineSettlePasses = inlineSettleFor end
    if inlineSettlePasses > 0 then
        -- Held level with the selection while the button is down and for a moment after:
        -- the click that takes the focus can move the selection itself, and a drag inside
        -- the editor keeps moving it.
        inlineSettlePasses = inlineSettlePasses - 1
        inlineMarkTrack, inlineMarkItem = selectedTrack, selectedItem
    elseif inlineFocusTake
        and (selectedTrack ~= inlineMarkTrack or selectedItem ~= inlineMarkItem) then
        inlineFocusTake = nil
    end

    return inlineFocusTake
end

-- The razor areas on one track, as REAPER keeps them: space-separated triples of a start
-- time, an end time, and the GUID of the envelope the area belongs to.
--
-- Only the ones with no GUID are of any use here. An area drawn on an envelope lane is
-- about that envelope's points, and an articulation is written on notes; a razor area that
-- happens to be sitting on a volume envelope has nothing to say about which notes are being
-- named.
--
-- Fixed item lanes are read as the whole track. The lane an area is in is in
-- P_RAZOREDITS_EXT and not in this, so an area in one lane of a track reaches the items in
-- all of them. Worth knowing; not worth a second parse until somebody is working that way.
local function razorAreasOn(track)
    if not track or not reaper.ValidatePtr(track, "MediaTrack*") then return nil end
    local got, packed = reaper.GetSetMediaTrackInfo_String(track, "P_RAZOREDITS", "", false)
    if not got or packed == "" then return nil end

    local areas, field = nil, {}
    for one in packed:gmatch("%S+") do
        field[#field + 1] = one
        if #field == 3 then
            local from, to = tonumber(field[1]), tonumber(field[2])
            -- The GUID comes back in quotes, so an empty one is a pair of them.
            local onEnvelope = field[3]:gsub('"', "") ~= ""
            if from and to and to > from and not onEnvelope then
                areas = areas or {}
                areas[#areas + 1] = { from = from, to = to }
            end
            field = {}
        end
    end
    return areas
end

-- Every razor area in the project, track by track, in the order REAPER keeps the tracks in.
--
-- Read afresh on every pass. There is no asking the project whether it has any areas at
-- all, so this walks the track list -- one cheap string read a track -- rather than
-- cacheing against the project's change count, which is one more thing to be wrong about
-- than it is worth while a focus is what hangs on it.
function export.razorAreas()
    local found
    for i = 0, reaper.CountTracks(0) - 1 do
        local track = reaper.GetTrack(0, i)
        local areas = razorAreasOn(track)
        if areas then
            found = found or {}
            found[#found + 1] = { track = track, areas = areas }
        end
    end
    return found
end

-- Whether a stretch of time overlaps any of the areas. Touching at a boundary is not
-- overlapping: an area that ends where an item begins contains none of it.
local function overlapsAnArea(areas, from, to)
    for _, area in ipairs(areas) do
        if from < area.to and to > area.from then return true end
    end
    return false
end

-- Every MIDI take a razor area reaches, with the areas on that take's own track beside it --
-- which is what the notes are then measured against.
--
-- The active take only. A razor area is about what is heard, and an item plays the one take
-- that is active; naming the notes of a take nobody is playing would be a change with
-- nothing to show for it.
function export.razorTakes()
    local byTrack = export.razorAreas()
    if not byTrack then return nil end

    local found
    for _, each in ipairs(byTrack) do
        for i = 0, reaper.CountTrackMediaItems(each.track) - 1 do
            local item = reaper.GetTrackMediaItem(each.track, i)
            local from = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
            local to = from + reaper.GetMediaItemInfo_Value(item, "D_LENGTH")
            if overlapsAnArea(each.areas, from, to) then
                local take = reaper.GetActiveTake(item)
                if take and reaper.TakeIsMIDI(take) then
                    found = found or {}
                    found[#found + 1] =
                        { track = each.track, item = item, take = take, areas = each.areas }
                end
            end
        end
    end
    return found
end

-- Where a razor area puts the focus: the first item it reaches, and failing that the first
-- track it is drawn on.
--
-- "First" is the order the areas are read in, which is down the track list and then along
-- each track -- the order they are in on screen. The item has to be one with MIDI in it,
-- because an articulation is written on notes; where the areas reach nothing but audio the
-- track is the same answer either way.
function export.razorFocus()
    local reached = export.razorTakes()
    if reached then
        return reached[1].track, reached[1].item, reached[1].take
    end
    local byTrack = export.razorAreas()
    if byTrack then return byTrack[1].track end
    return nil
end

-- What a surface puts on screen for each focus. The names the code uses are not the names
-- to read: "take" is the item to anyone looking at it, and the editors want telling apart.
local focusLabels = {
    track  = "Track",
    take   = "Item",
    editor = "Editor",
    inline = "Inline",
    razor  = "Razor",
}
function export.focusLabel(focusIsOn)
    if not focusIsOn then return nil end
    return focusLabels[focusIsOn] or focusIsOn
end

-- Whether a focus means "the notes that are SELECTED", as against the whole item or the
-- track. The editor and the inline editor are both of them that: what is chosen lands on
-- the notes that are selected, and the only difference is where the take is found.
--
-- A razor area is note-level too, but it is not this. It picks its notes by where they
-- start and across every take it reaches, which is neither of the two things the callers of
-- this know how to do -- so it is left to read as the item it is drawn over, which for the
-- Converter means the whole of the first take the area reaches.
function export.focusIsOnNotes(focusIsOn)
    return focusIsOn == "editor" or focusIsOn == "inline"
end

function export.trackDependingOnSelectionSimple()
    local midiEditor = reaper.MIDIEditor_GetActive()
    local forgroundHwnd = reaper.JS_Window_GetForeground()
    if forgroundHwnd == midiEditor then 
        local selectedMediaItemsCount = reaper.CountSelectedMediaItems(0)
        if selectedMediaItemsCount > 0 then
            item = reaper.GetSelectedMediaItem(0, 0)
            take = reaper.GetActiveTake(item)
            track = reaper.GetMediaItemTrack(item)
        else
            take = reaper.MIDIEditor_GetTake(midiEditor)            
            track = reaper.GetMediaItemTake_Track(take)
        end
    else

    end
end

-- A track taken from somewhere other than REAPER's own focus: the web surface's track
-- arrows, which step the selection from a phone or a tablet.
--
-- Two things are needed, and the read below does neither on its own. REAPER is asked to
-- put its cursor on the track panel, so that when its window does have the focus the read
-- answers with the selected track rather than with whatever item happens to be selected;
-- and what the fallback at the end of that read remembers is set here, because while the
-- surface is being used REAPER's window is not the one in the foreground, so the read
-- takes the fallback every time. Without this a step would move REAPER's selection and
-- leave every surface showing the track it was already on.
function export.focusOnTrack(track)
    if not track then return end
    reaper.SetCursorContext(0)
    -- Asking for a track by name is asking for the track, so the inline editor lets go.
    -- Nothing else would make it: a step from a phone moves no mouse and presses no button.
    export.dropInlineFocus()
    last_focusIsOn = "track"
    last_focusHwnd = nil
    last_track = track
    last_section_id = reaper_sections["Main"]
    last_item = nil
    last_take = nil
    last_GetCursorContext = 0
end

function export.trackDependingOnSelection()
    readMouseButtons()
    local midiEditor = reaper.MIDIEditor_GetActive()
    local midiEditor_is_docked, midiEditor_is_docked_id, midiEditor_is_docked_floating, midiEditor_parent, midiEditor_parent_title, midiEditor_is_focused
    if midiEditor then        
        --midiEditor_parent = reaper.JS_Window_GetParent(midiEditor)
        --midiEditor_parent_title = reaper.JS_Window_GetTitle(midiEditor_parent)
        midiEditor_is_docked_id, midiEditor_is_docked_floating = reaper.DockIsChildOfDock(midiEditor)--midiEditor_parent_title == "REAPER_dock"
        midiEditor_is_docked = midiEditor_is_docked_id ~= -1
    end
    local track, section_id, fxName, fxNumber, item, take, trackIsFocused
    local isRecording = reaper.GetPlayState() & 4 == 4 
    local firstSelectedTrack = reaper.GetSelectedTrack(0, 0)

    local focusIsOn, focusHwnd
    local forgroundHwnd = reaper.JS_Window_GetForeground()
    --local forgroundHwnd_parent = reaper.JS_Window_GetParent(forgroundHwnd)
    --local forgroundHwnd_parent_title = reaper.JS_Window_GetTitle(forgroundHwnd_parent)
    local focusHwnd = reaper.JS_Window_GetFocus()
    local focusHwnd_title = reaper.JS_Window_GetTitle(focusHwnd)
    local focusHwnd_parent = reaper.JS_Window_GetParent(focusHwnd)
    local focusHwnd_parent_title = reaper.JS_Window_GetTitle(focusHwnd_parent)
    
    -- ensure we do not change focus when we focus our list overview 
    if focusHwnd_title == "Articulation_Scripts" or focusHwnd_parent_title == "Articulation_Scripts" then 

    else
        if midiEditor_is_docked and focusHwnd_parent_title:match("MIDI ") ~= nil then 
            midiEditor_is_focused = true
        end
        
        local mainHwnd = reaper.GetMainHwnd()
        -- Asked once, and used both for the focus here and for the take below. Asked on
        -- every pass and not only when it might answer something, because this is what
        -- notices the click: a press gone unread is a focus that never moved.
        local inlineTake = inlineFocus(forgroundHwnd == mainHwnd,
            midiEditor_is_focused or (midiEditor ~= nil and forgroundHwnd == midiEditor))

        -- While recording the track wins regardless. Held rather than dropped, so that
        -- stopping leaves the focus where it was before the take was rolled.
        if isRecording then inlineTake = nil end

        -- A razor area, which is a focus of its own.
        --
        -- Above the inline editor and above the item, and not held back while REAPER is
        -- behind something else, because unlike either of those a razor area is drawn on
        -- the screen. Anyone looking at it can see why the surfaces say Razor, which is not
        -- true of a click made in an inline editor five minutes ago; and clearing the area
        -- gives the focus straight back to whatever it was.
        --
        -- Below the editor window and below recording, both of which are somewhere else
        -- entirely: an area left lying in the arrange is not what is being typed into.
        local razorTrack, razorItem, razorTake
        if not isRecording and not midiEditor_is_focused
            and not (midiEditor and forgroundHwnd == midiEditor) then
            razorTrack, razorItem, razorTake = export.razorFocus()
        end
        if razorTrack then
            -- And the inline editor lets go. A razor area is drawn by dragging across the
            -- arrange view, which on a track being edited inline is a drag inside that
            -- editor as far as SWS is concerned -- so without this, clearing the area would
            -- hand the focus back to an inline editor nobody chose.
            export.dropInlineFocus()
        end

        -- Before the item, because the inline editor is drawn inside the main window: the
        -- read below is true of it as well, and taken first it would call every inline
        -- editor an item and the notes under the mouse would never be reached.
        if razorTrack then
            focusIsOn = "razor"
            focusHwnd = focusHwnd
        elseif inlineTake then
            focusIsOn = "inline"
            focusHwnd = focusHwnd
        elseif not midiEditor_is_focused and (forgroundHwnd == mainHwnd) then-- or focusHwnd_parent == mainHwnd) then
            focusIsOn = "take"
            focusHwnd = focusHwnd
        elseif midiEditor and (forgroundHwnd == midiEditor or midiEditor_is_focused) then 
            focusIsOn = "editor"
            if midiEditor_is_focused then             
                focusHwnd = focusHwnd
            else
                focusHwnd = midiEditor
            end
        end

        if isRecording then
            if firstSelectedTrack then 
                track = firstSelectedTrack
                section_id = reaper_sections["Main"] 
                focusIsOn = "track"
            end
        else
            if midiEditor and (forgroundHwnd == midiEditor or midiEditor_is_focused) then
                take = reaper.MIDIEditor_GetTake(midiEditor)
                if take then 
                    item = reaper.GetMediaItemTake_Item(take)
                    track = reaper.GetMediaItemTrack(item)
                    section_id = reaper_sections["MIDI Editor"]

                    if settings.add_current_articulation_to_new_notes and isMouseReleased then 

                        local _, numNotes = reaper.MIDI_CountEvts(take)
                        if take and (not last_numNotes or numNotes - last_numNotes >= 1) then
                            changeArticulation(nil, nil, "editor", true)
                        elseif last_numNotes and last_numNotes > numNotes then 
                            mirror_notation_to_unique_text_events(take)
                        end
                        last_numNotes = numNotes
                    end
                end
            end
            -- A razor area: the first item it reaches, which is the one whose track carries
            -- the script the surfaces then show. Where the areas reach no MIDI at all the
            -- track stands on its own, with no item to go with it.
            --
            -- A section of its own would be the arrange view's, which is Main -- the keys
            -- go where they went before, because a razor area is made and worked with in
            -- the arrange view and not in an editor.
            --
            -- Setting a section here is also what keeps the item read below off it: that
            -- read answers with whatever item happens to be selected, and a razor area is
            -- very often drawn across items that are not.
            if razorTrack then
                track = razorTrack
                item = razorItem
                take = razorTake
                section_id = reaper_sections["Main"]

            -- The inline editor: a take edited inside the arrange view. Its take is the
            -- one that was clicked in rather than one the selection points at, and because a
            -- section_id is set here the item read below is skipped, which is the point --
            -- that read answers with whatever item happens to be selected, which on a
            -- track being edited inline is very often not the one being worked on.
            elseif inlineTake then
                take = inlineTake
                item = reaper.GetMediaItemTake_Item(take)
                track = item and reaper.GetMediaItemTrack(item)
                section_id = reaper_sections["MIDI Inline Editor"]
            end

            if not section_id and forgroundHwnd == mainHwnd then
                local selectedMediaItemsCount = reaper.CountSelectedMediaItems(0)
                if selectedMediaItemsCount > 0 then
                    item = reaper.GetSelectedMediaItem(0, 0)
                    take = reaper.GetActiveTake(item)
                    track = reaper.GetMediaItemTrack(item)
                end
                section_id = reaper_sections["Main"]
                
                
                local GetCursorContext = reaper.GetCursorContext()
                if GetCursorContext == -1 then 
                    GetCursorContext = last_GetCursorContext
                else
                    last_GetCursorContext = GetCursorContext
                end

                local trackIsFocused = GetCursorContext == 0
                
                if (not track or trackIsFocused) and firstSelectedTrack then 
                    track = firstSelectedTrack
                    take = nil
                    trackIsFocused = true    
                    focusIsOn = "track"
                end
                
                --[[
                if cursorContext ~= last_cursorContext then
                    last_cursorContext = cursorContext
                    if cursorContext == 0 then 
                        last_firstSelectedTrack = nil
                    elseif cursorContext == 1 then
                        last_take_selection = nil                    
                    end
                end
                    -- if last defer track was focused, we stay here, by keep reseting last selected track
                    if trackIsFocused then 
                        -- unless we have a different take than last time
                        if last_take_selection ~= take then                    
                            last_take_selection = take
                            if take then 
                                takeIsFocused = true
                                trackIsFocused = false
                            end
                        else
                            if not takeIsFocused then 
                                last_firstSelectedTrack = nil
                            end
                        end
                    end
                    
                    if firstSelectedTrack and last_firstSelectedTrack ~= firstSelectedTrack then
                        track = firstSelectedTrack
                        last_firstSelectedTrack = firstSelectedTrack
                        trackIsFocused = true
                        takeIsFocused = false
                    end
                    ]]
            end
        end
    end

    if focusIsOn then 
        last_focusIsOn = focusIsOn
        last_focusHwnd = focusHwnd
        last_track = track
        last_section_id = section_id
        last_item = item
        last_take = take
        last_midiEditor = midiEditor
    elseif last_focusIsOn then
        -- What is remembered can have gone while REAPER was behind a surface: an item
        -- deleted by a key the surface passed on, an undo, a script taking its own items
        -- away again. Handed out as it was, the next thing to ask REAPER about it faults --
        -- TakeIsMIDI on a take that is not there any more stops the script. So each is
        -- asked about first, and one that has gone is let go of for good: REAPER hands a
        -- freed address out again, and whatever lands on it next is something else. A
        -- take is in its item and an item on its track, so where the one holding it has
        -- gone, so has it, whatever its own address answers.
        if last_track and not reaper.ValidatePtr(last_track, "MediaTrack*") then
            last_track, last_item, last_take = nil, nil, nil
        end
        if last_item and not reaper.ValidatePtr(last_item, "MediaItem*") then
            last_item, last_take = nil, nil
        end
        if last_take and not reaper.ValidatePtr(last_take, "MediaItem_Take*") then
            last_take = nil
        end
        focusIsOn = last_focusIsOn
        focusHwnd = last_focusHwnd
        track = last_track
        section_id = last_section_id
        item = last_item
        take = last_take
        midiEditor = last_midiEditor
    end
    
    fxNumber, fxName = export.findArticulationScript(track)
    return track, section_id, fxName, fxNumber, item, take, midiEditor, focusIsOn, focusHwnd
end

return export